# Operations

## Status

Active

## Maintenance Owner

Lead

## Purpose and Target

Build, ad-hoc sign, verify, install, package, and launch the self-contained macOS application bundle `dist/Minimal X.app` from the repository root on macOS 14.0+.

## Canonical Command

Build and install from a clone (same as `make install`):

```sh
./scripts/install.sh            # into /Applications, or ~/Applications if not writable
./scripts/install.sh --dest DIR --open
```

Build the bundle only (same as `make`):

```sh
./scripts/bundle.sh
```

Build a release zip and SHA-256 checksum for GitHub Releases (same as `make package`):

```sh
./scripts/package.sh            # dist/Minimal-X-<version>-macOS-<arch>.zip(.sha256)
```

Launch the built app:

```sh
open "dist/Minimal X.app"
```

Run automated verification tests:

```sh
swift test
```

## Inputs and Defaults

- Repository root: current working directory containing `Package.swift`, `Sources/MinimalXCore/Resources/`, and `scripts/bundle.sh`.
- Default build configuration: SwiftPM `release` build for the host macOS architecture (`arm64`).
- Default bundle metadata: `CFBundleName = Minimal X`, `CFBundleIdentifier = local.minimalx.app`, version and build number from `scripts/bundle.sh`, `LSMinimumSystemVersion = 14.0`, ad-hoc code signature (`codesign --force --sign -`).
- Default runtime appearance: Dark (`MinimalXAppearance.dark`), configurable in **View ▸ Appearance** (Dark / Light / Use System Setting).

## Outputs and Artifacts

- Installed app (install script): `/Applications/Minimal X.app`, `~/Applications/Minimal X.app`, or `--dest DIR`. The script copies beside the target and then swaps, so a failed copy keeps the previous install.
- Release zip (package script): `dist/Minimal-X-<version>-macOS-<arch>.zip` made with `ditto` (keeps the signature) plus `.sha256`. The app is ad-hoc signed, not notarized: Gatekeeper blocks a downloaded copy until the user allows it in **System Settings ▸ Privacy & Security** or runs `xattr -dr com.apple.quarantine "/Applications/Minimal X.app"`. Builds from source are not quarantined.
- Launchable bundle: `dist/Minimal X.app`
  - Executable: `dist/Minimal X.app/Contents/MacOS/MinimalX`
  - Bundled web assets: `dist/Minimal X.app/Contents/Resources/minimal-rules.json`, `minimal-layout.css`, `minimal-bridge.js`
  - App icon: `dist/Minimal X.app/Contents/Resources/AppIcon.icns`
  - Bundle manifest: `dist/Minimal X.app/Contents/Info.plist`
  - Ad-hoc signature: `dist/Minimal X.app/Contents/_CodeSignature/CodeResources`
- Persistent runtime web session (created on first run by WebKit): `~/Library/WebKit/local.minimalx.app/`

## Prerequisites

- macOS 14.0 or newer with Xcode Command Line Tools / Xcode providing Swift 6+ (`swift`, `sips`, `iconutil`, `plutil`, `codesign`). `bundle.sh` checks these first and names the fix when one is missing.
- Graphical macOS user session for `WebKitIntegrationTests` and app launch verification.
- Network access to `https://x.com` for live X sign-in and smoke checks.

## Steps

1. Run automated unit, CSS lint, pull-to-refresh, cookie-seeding, and strict-CSP WebKit integration tests:
   ```sh
   swift test
   ```
2. Build, package, validate, and ad-hoc sign the release bundle:
   ```sh
   ./scripts/bundle.sh
   ```
3. Verify manifest and code signature directly on the output bundle:
   ```sh
   plutil -lint "dist/Minimal X.app/Contents/Info.plist"
   codesign --verify --strict --verbose=2 "dist/Minimal X.app"
   ```
4. Launch the app directly, or copy `dist/Minimal X.app` to `/Applications` (or a temporary folder outside the repository) and open it:
   ```sh
   open "dist/Minimal X.app"
   ```
5. Optional diagnostics: inspect runtime navigation logs via macOS unified logging (page paths and titles are redacted as `<private>`):
   ```sh
   log show --style compact --last 2m --predicate 'subsystem == "local.minimalx.app"'
   ```

## Success

- `swift test` exits `0` with all tests passing. The tests need a graphical login session (WebKit) but not network access.
- `./scripts/bundle.sh` exits `0` and prints `Built launchable app: .../dist/Minimal X.app`.
- `plutil -lint` reports `OK`.
- `codesign --verify --strict --verbose=2` reports `valid on disk` and `satisfies its Designated Requirement`.
- Opening an isolated copy outside the build directory launches `"Minimal X"` as a dark-default foreground Dock app, starts the WebKit engine with `appearance=dark` and `bundle=local.minimalx.app`, and loads `https://x.com` without an unsupported-browser error, logging `composerHidden=true` before `Reveal`.

## Failure and Recovery

- **Missing source asset or build error:** `./scripts/bundle.sh` stages into a temporary directory under `dist/.staging-*` and removes it on exit, leaving any previous `dist/Minimal X.app` intact. Fix the reported error and rerun `./scripts/bundle.sh`.
- **Signature verification failure:** Do not launch the bundle. Remove `dist/Minimal X.app` and rerun `./scripts/bundle.sh` so signing runs on a clean bundle.
- **X layout drift at runtime:** Press `⌘⇧M` (or click the Minimal toggle icon in the toolbar) to switch immediately to Full X without reloading. Hold the Option key (`⌥`) while launching to start directly in Full X.
- **Corrupted or stale login state:** Use **Session ▸ Clear Local Session…** (or the toolbar `...` menu) to delete local `WKWebsiteDataStore` data, re-seed dark `night_mode` when dark mode is active, and reload X sign-in.

## Last Verified

- Date: 2026-12-03
- Host: macOS 27.2.1 (arm64), Xcode 27.2, Swift 6.4.2
- Verified: Local build with native macOS Quick Look photo viewer (`QLPreviewPanel`, no open animation), Share & Handoff, Dock badge & count-only notification alerts, and restored non-glass draggable header bar. `swift test` (69/69 in 7 suites), `./scripts/bundle.sh`, `plutil -lint`, and `codesign --verify --strict`.
- Links and photo speed (TASK-041): clicked links to other sites open in a new column (`browsesWebInApp`), the 5-column limit replaces the last column, and photos open on the prefetched `large` size with per-size cache files. `swift test` (74 tests in 7 suites, including WebKit link-routing tests), bundle, and `codesign --verify --strict`. A by-hand pass on a signed-in feed (clicking links and photos) is still the user's.
- Grok Edit image (TASK-047): a signed-in off-screen probe (same bundle ID, nothing opened) showed the button is `<a href="/i/grok-redirect?redirect_after_login=/imagine?…action=img_edit">` opened as a popup; it is now external. `swift test` (77 tests in 7 suites).
- Paste Link (TASK-045, TASK-046 label, menu order, and This Panel at the 5-column limit): the default-browser mode (TASK-042) is removed; the bundle no longer declares `CFBundleURLTypes` (http/https) or HTML `CFBundleDocumentTypes`. `swift test` (76 tests in 7 suites, including pasted-link parsing), bundle, `plutil -lint`, `codesign --verify --strict`, `lsregister -f` on the dist app. Reading the clipboard by hand (and whether macOS shows its paste-permission prompt for it) is still the user's to try.
- Instant photo viewer (TASK-044): a click opens Quick Look at once with a spinner (looping GIF) for photos still loading. `swift test` (75 tests in 7 suites); a standalone Quick Look harness showed the spinner animating and the photo replacing it in place via `reloadData` + `refreshCurrentPreviewItem`. A click on a signed-in feed is still the user's to try.
- New Column spinner and no hidden-panel flashes (TASK-049): New Column shows a spinner until its own page is ready (no picture of the source, no second load after a router move); hiding stays on while X starts and the page is never uncovered on a timer (12 s later: shown if it already follows the settings, else **Switch to Full X** / **Reload**). `swift test` (78 tests in 7 suites). Live, off-screen against `https://x.com` (same bundle ID, run from scratch without registering): cold load, reload, router move to a post, Notifications, and back to Home showed no hidden panel in any uncovered sample, for both 1.5.0 and this build; X loaded in 1.3–2 s, so the slow case rests on the WebKit tests (a 3.5 s unhydrated Home keeps hiding on; a slow router move finishes without a reload).
- Other sites back to the browser, `t.co` resolution, copy placeholder (TASK-043): in-app web columns from TASK-041 removed at the user's request; `swift test` (74 tests in 7 suites).
- Carousel photos, preloaded column page, links from other apps (TASK-042): `swift test` (77 tests in 7 suites). Live, on a slow connection: a cold launch with an X link restored the window and opened the link as a column; a later link took over the preloaded page (falling back to a full load while X was still signing in); a launch with only a non-X link passed it on and quit without windows, leaving the saved session unchanged. Test copies share the bundle ID, so unregister them from LaunchServices afterwards (`lsregister -u`): macOS may otherwise launch a stale copy for links.
- Verified: V1.4 (`1.4.0`) `./scripts/bundle.sh`, `./scripts/package.sh`, `swift test` (56/56), `codesign --verify --strict` of the unzipped release app, and an isolated-copy live launch against `https://x.com` (shared Notifications preload, Search on first use, tab switching without new page loads).
- Verified: V1.3 (`1.3.0`) `./scripts/bundle.sh`, `swift test` (49/49), `plutil -lint`, `codesign --verify --strict --verbose=2`, and isolated-copy live launch smoke test against `https://x.com`.
- Verified: `./scripts/install.sh --dest <scratch>` and `./scripts/package.sh` from a copy of only the git-publishable files (fresh-clone equivalent); the unzipped release app passes `codesign --verify --strict`.
- App right-click menu and native post menus (TASK-051, TASK-052): `swift test`. A read-only, off-screen live check on x.com (signed in) opened a post's ⋯ and Repost menus by script: X's menu was hidden when first seen (about 17 ms after the click), all items were read, and dismissing closed X's menu without the fallback. No menu item was picked on the real account. Right-click menus cannot be opened in tests without a real click, so checking the cleaned menu itself is left to the user on the rebuilt app.
- Native Share menu (TASK-053): `swift test`; the WebKit test shows a picked item runs with user activation. Read-only live check on x.com: the Share menu (3 items) was hidden when first seen and closed on dismiss; nothing picked.
- One menu per action (TASK-054): right-click lost Share Post/Page, Copy Post/Page Link, Open Post/Page in Safari and WebKit's Share submenu; the post's native Share menu gained Open Post in Safari. `swift test` (87 tests in 9 suites).
- Grok tab (TASK-055): `swift test` (87 tests in 9 suites). Off-screen renders: X's `/i/grok` page fits a 500pt column in Minimal mode; the four-tab switcher is 220pt wide. Read-only: no Grok message was sent.
- Grok icon from X (TASK-056): `swift test` (90 tests in 10 suites); the bridge reads the single-path icon of X's sidebar Grok link at runtime and the app keeps it in its own preferences. Tests and render checks use a made-up shape only.
- Grok icon stays put; Alerts label (TASK-057, TASK-058): `swift test` (90 tests in 10 suites); switcher 186pt wide (was 220pt).
- Reply in a new panel (TASK-066): `swift test` (97 tests in 11 suites). WebKit tests: a feed Reply click is held and reported with the post URL and never reaches X's handler when the app opens a column; it reaches X's handler when the app declines (5 columns) or has no handler; the post's own page is untouched; the focus request skips another post's page and a dialog's box and focuses the post's box once it appears. A read-only, off-screen live check on the signed-in feed: the held click opened nothing; the declined click opened X's reply box at once (at column width X shows it as the `/compose/post` page; it was left empty, nothing typed or posted); moving the loaded Home page to the post with X's router showed the post with its inline reply box in about 4s, focused only with the request (a control run without it left the focus on a link). A full page load of a post took over a minute to start X on this connection, which is why new columns use the preloaded page.
- Native Copy link (TASK-068): `swift test` (98 tests in 11 suites); `linkToCopy` returns the post link only for Copy link with a known post, nothing for other items or no pick. The live clipboard is not touched by probes; checked by the user in the app.
- ⌘V opens a copied X link outside text (TASK-069): `swift test` (99 tests in 11 suites). WebKit test: the page reports text focus for a search field, a text area and an editable area, and none after blur, for a checkbox or button, or when the focused box is removed; moving between fields stays text; the web view refuses `paste:` only outside text (unknown counts as text) and the action then reaches the next responder. Pressing ⌘V in the app is the user's check (no synthetic keys on the user's screen).
- Switcher widths (TASK-064): `swift test` (95 tests in 11 suites); `XSwitcherLayout` counts a gap between every pair of the four segments (it counted two, from the three-tab switcher), so segments and gaps fill the track's inside exactly and the last segment keeps its 2pt inset. An off-screen render of `PageSwitcherView` with each tab current shows the Search highlight clear of the border.
- Open in New Panel post button (TASK-061): `swift test` (91 tests in 10 suites). The WebKit test copies x.com's header nesting (name line, column wrapper, icon row) and covers a post with Grok, Grok added after ⋯ (in front of the button), a post without Grok, a re-rendered header, no further moves once placed, and a click that opens the post as a new panel without reaching the post; it fails on the first version, which put the button on its own line. A read-only, off-screen live check of the signed-in Home feed found one button per post at x 411 next to Grok (438) and ⋯ (465), and just left of ⋯ on an ad; nothing was clicked.
- Shared tab preloads (TASK-059): Grok, Alerts and Search preload hidden one at a time after the first feed; `swift test` (90 tests in 10 suites). The queue was checked by reading the code; on the running app, `/usr/bin/log show --predicate 'subsystem == "local.minimalx.app"' --last 5m | grep 'Preloading the shared'` shows each step.

## Direct sharing on Apple silicon

The release maintainer can package a verified Apple silicon build as a read-only disk image for manual sharing. This step does not publish a release or install the app. It requires the build tools above, Python 3.12, and `uv` on the packaging Mac. Recipients need macOS 14 or later.

1. From the repository root, use the verified `dist/Minimal X.app` for the intended version. Quit any running copy before a launch test. Check the version and architecture. Use a new output name for a new build.
2. Build the image with the Finder layout and Read Me in [packaging](../packaging/). Keep the app extension setting unchanged. Adding Finder metadata to the app can invalidate its signature.

   ```sh
   APP="dist/Minimal X.app"
   VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
   DMG="Minimal-X-$VERSION-macOS-arm64.dmg"
   codesign --verify --strict "$APP"
   lipo -archs "$APP/Contents/MacOS/MinimalX"
   uvx --python 3.12 --from dmgbuild==1.6.7 dmgbuild -s packaging/dmg.json "Minimal X" "dist/$DMG"
   hdiutil verify "dist/$DMG"
   (cd dist && shasum -a 256 "$DMG" > "$DMG.sha256" && shasum -a 256 -c "$DMG.sha256")
   ```

3. Open the image. If Finder does not open a window, select **Minimal X** under **Locations**. Check the Applications link and Read Me. Copy the app to a fresh temporary folder, eject the disk image, and check the copy with `codesign --verify --strict`. Launch the copy and confirm that WebKit starts.
4. If the image or signature fails verification, discard the failed candidate and rebuild from the verified app. Never distribute a failed copy.

Verified with 1.7.0 (build 13) on macOS 27.2.1 using dmgbuild 1.6.7. The copied app matched the release and launched. The signature is ad hoc. Gatekeeper rejected it in a standalone assessment. Apple has not notarized the app. See [Apple’s first-launch instructions](https://support.apple.com/en-us/102445).

## Promo Site

`site/public/index.html` is the one-page promo site: one self-contained file (inline CSS, SVG and a small script; no external requests, no build). Open it in a browser to preview.

It is live at https://minimal-x.laikrodiz.workers.dev as the Cloudflare Worker `minimal-x`, which serves `site/public/` as static assets (no Worker code; `site/wrangler.jsonc`). `site/public/_headers` adds a Content-Security-Policy that allows only the page's inline CSS and script and its `data:` favicon, plus `nosniff`, a referrer policy and a permissions policy. To redeploy after a change (signed in with `npx wrangler login`):

```sh
cd site
npx wrangler deploy
curl -sI https://minimal-x.laikrodiz.workers.dev/ | head -1   # HTTP/2 200
```

A workers.dev address is always `<worker>.<account subdomain>.workers.dev`; a custom domain can be added to the Worker in the Cloudflare dashboard.

- The app window on the page is drawn in HTML/CSS with invented accounts; it uses no X or Grok logos, and the footer says the project is not affiliated with X Corp.
- Its column bars copy the app's sizes in points (`ColumnController`: 40pt bar, 28x24pt buttons, 76pt traffic-light inset; `PageSwitcherView`: 186x28pt track, 32pt icon segments, 40pt for Alerts with its badge, the current tab labelled in 12pt semibold), with 1pt = `--pt`. The Grok segment shows the app's own `sparkle` fallback, not X's icon. Change the page when those sizes change.
- On each release, update (and redeploy) the two **Download** links (they name the versioned zip, e.g. `v1.6.1/Minimal-X-1.6.1-macOS-arm64.zip`), the version and size in the hero badge and install card, and the "New in" badge.
- Claims on the page follow the README and the code (for example, "no analytics, no servers of its own" matches `LinkRouter`'s ephemeral t.co lookup and the absence of any other outbound requests).
