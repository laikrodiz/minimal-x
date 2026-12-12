#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Minimal X"
EXECUTABLE_NAME="MinimalX"
BUNDLE_ID="local.minimalx.app"
VERSION="1.7.0"
BUILD_NUMBER="13"

DIST_DIR="${ROOT_DIR}/dist"
FINAL_APP="${DIST_DIR}/${APP_NAME}.app"
RESOURCE_SRC_DIR="${ROOT_DIR}/Sources/MinimalXCore/Resources"

REQUIRED_RESOURCES=(
  "minimal-rules.json"
  "minimal-layout.css"
  "minimal-bridge.js"
)

fail() {
  echo "error: $*" >&2
  exit 1
}

# Preflight: fail early with a clear fix instead of a confusing compiler error.
[[ "$(uname -s)" == "Darwin" ]] || fail "Minimal X builds only on macOS."
OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
(( OS_MAJOR >= 14 )) || fail "macOS 14 (Sonoma) or newer is required; this Mac runs $(sw_vers -productVersion)."
for tool in swift sips iconutil plutil codesign; do
  command -v "${tool}" >/dev/null 2>&1 \
    || fail "'${tool}' was not found. Install the Xcode Command Line Tools: xcode-select --install"
done
SWIFT_MAJOR="$(swift --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+)\..*/\1/p' | head -n1 || true)"
[[ -n "${SWIFT_MAJOR}" ]] \
  || fail "'swift' did not run. Install the Xcode Command Line Tools (xcode-select --install) or accept the Xcode license (sudo xcodebuild -license)."
(( SWIFT_MAJOR >= 6 )) \
  || fail "Swift 6 or newer is required (found Swift ${SWIFT_MAJOR}). Update Xcode or the Command Line Tools."

for res in "${REQUIRED_RESOURCES[@]}"; do
  if [[ ! -f "${RESOURCE_SRC_DIR}/${res}" ]]; then
    echo "error: missing required resource ${RESOURCE_SRC_DIR}/${res}" >&2
    exit 1
  fi
done

echo "==> Building release binary (${EXECUTABLE_NAME})"
cd "${ROOT_DIR}"
swift build -c release --product "${EXECUTABLE_NAME}"
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${EXECUTABLE_NAME}"

if [[ ! -x "${BIN_PATH}" ]]; then
  echo "error: built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

mkdir -p "${DIST_DIR}"
STAGE_DIR="$(mktemp -d "${DIST_DIR}/.staging-XXXXXX")"
cleanup() {
  rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

STAGED_APP="${STAGE_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${STAGED_APP}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

for res in "${REQUIRED_RESOURCES[@]}"; do
  cp "${RESOURCE_SRC_DIR}/${res}" "${RESOURCES_DIR}/${res}"
done

echo "==> Generating AppIcon.icns"
ICON_PNG="${STAGE_DIR}/icon_1024.png"
ICONSET_DIR="${STAGE_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

swift - "${ICON_PNG}" <<'SWIFT'
import AppKit
import Foundation

let outputPath = CommandLine.arguments[1]
let size = CGSize(width: 1024, height: 1024)
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: 1024,
    pixelsHigh: 1024,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// macOS squircle canvas with subtle margin
let inset: CGFloat = 88
let rect = CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2)
let radius: CGFloat = 196
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

// Deep matte obsidian gradient background
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.17, alpha: 1.0),
    ending: NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.07, alpha: 1.0)
)!
gradient.draw(in: path, angle: -90)

// Subtle inner rim highlight
NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
path.lineWidth = 6
path.stroke()

// Minimalist geometric X mark (two crisp intersecting strokes)
cg.setLineCap(.round)
cg.setLineJoin(.round)

// Primary solid stroke (top-left to bottom-right)
let primaryStroke = NSBezierPath()
primaryStroke.lineWidth = 74
primaryStroke.lineCapStyle = .round
primaryStroke.move(to: NSPoint(x: 318, y: 714))
primaryStroke.line(to: NSPoint(x: 706, y: 310))
NSColor(calibratedWhite: 0.96, alpha: 1.0).setStroke()
primaryStroke.stroke()

// Secondary refined lighter stroke (bottom-left to top-right)
let secondaryStroke = NSBezierPath()
secondaryStroke.lineWidth = 42
secondaryStroke.lineCapStyle = .round
secondaryStroke.move(to: NSPoint(x: 326, y: 318))
secondaryStroke.line(to: NSPoint(x: 698, y: 706))
NSColor(calibratedWhite: 0.72, alpha: 0.92).setStroke()
secondaryStroke.stroke()

// Small calm accent dot below representing focused feed item
let dotRect = CGRect(x: 492, y: 204, width: 40, height: 40)
NSColor(calibratedRed: 0.35, green: 0.72, blue: 1.0, alpha: 0.9).setFill()
NSBezierPath(ovalIn: dotRect).fill()

NSGraphicsContext.restoreGraphicsState()

let pngData = rep.representation(using: .png, properties: [:])!
try pngData.write(to: URL(fileURLWithPath: outputPath))
SWIFT

sips -z 16 16     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_16x16.png"      >/dev/null
sips -z 32 32     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_16x16@2x.png"   >/dev/null
sips -z 32 32     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_32x32.png"      >/dev/null
sips -z 64 64     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_32x32@2x.png"   >/dev/null
sips -z 128 128   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_128x128.png"    >/dev/null
sips -z 256 256   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_256x256.png"    >/dev/null
sips -z 512 512   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_512x512.png"    >/dev/null
cp "${ICON_PNG}"                      "${ICONSET_DIR}/icon_512x512@2x.png"

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.social-networking</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

plutil -lint "${CONTENTS_DIR}/Info.plist"

echo "==> Ad-hoc signing ${APP_NAME}.app"
codesign --force --sign - "${STAGED_APP}"
codesign --verify --strict --verbose=2 "${STAGED_APP}"

rm -rf "${FINAL_APP}"
mv "${STAGED_APP}" "${FINAL_APP}"

echo "==> Built launchable app: ${FINAL_APP}"
