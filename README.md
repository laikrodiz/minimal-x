# Minimal X

A calm, native macOS reader for X (`x.com`) without browser clutter.

Minimal X wraps the real X web app in a clean, dark-first window. It hides sidebars, trends, and upsells while keeping your "For You" and "Following" feeds, infinite scroll, and media playback intact.

## What's New in 1.6.3

- **⌘V opens a copied X link:** with no text field selected, pressing **⌘V** opens an X link from the clipboard (copied in Telegram, Mail…) as a new column, just like **Paste Link in New Panel**. In the composer, search, DMs or any other text field, ⌘V pastes as always.
- **Copy link copies again:** **Copy link** in a post's Share menu now really puts the post's link on the clipboard.

## What's New in 1.6.2

- **Reply in a new column:** pressing **Reply** on a post opens it as a new column on the right with the reply box ready, so the column you're reading stays where it was. With 5 columns open, the reply opens in the current column, as before.
- **Tidier tab switcher:** the selected tab no longer runs into the switcher's right edge.
- **Website:** [minimal-x.laikrodiz.workers.dev](https://minimal-x.laikrodiz.workers.dev)

## What's New in 1.6.1

- **Open in New Panel on every post:** a small panel icon next to the post's Grok and **⋯** buttons opens that post as a new column on the right, leaving the column you are reading where it was. With 5 columns open, the last column makes way.

## What's New in 1.6.0

- **Grok tab:** the column switcher now reads **Home, Grok, Alerts, Search**. Grok opens X's own Grok page and keeps your conversation when you switch away; choosing it again (or `⇧⌘G`) starts a new chat. Its icon is the one X shows in its own sidebar. Notifications is now labeled **Alerts**, which keeps the switcher compact.
- **Instant tabs:** after Home appears, Grok, Alerts and Search load quietly in the background, one at a time and never while the page you are looking at is still loading, so switching to them is instant.
- **Native post menus:** a post's **⋯**, **Repost** and **Share** buttons open real Mac menus with icons. Picking an item does exactly what X's item does. If anything goes wrong, X's own menu appears instead. Turn it off with **View ▸ Native Post Menus**.
- **A cleaner right-click menu:** browser leftovers (Reload, Back, Open in New Window, Download…) are gone. Links offer **Open Link in New Column** or **Open Link in Browser**; photos offer **Save Image to Downloads** at full size.
- **One place for each action:** sharing a post lives in its **Share** menu (Send via Chat, Copy link, Share post via …, **Open Post in Safari**); sharing the open page lives in the column's `•••` menu. Right-click is only about what is under the pointer.

## What's New in 1.5.1

- **New columns load honestly:** a new column shows a small spinner until its own page is ready, instead of a picture of the old column followed by a reload. Opening a post waits for a slow connection rather than starting over.
- **No more flashing panels:** panels you turned off (sidebar, left navigation, drawers, the home composer) stay hidden from the first moment, however slow X is to load. A page appears only once it is ready; if X takes unusually long, the column offers **Switch to Full X** and **Reload**.

## What's New in 1.5.0

- **Native Quick Look photo viewer:**
  - Clicking a post photo opens macOS Quick Look at once, with a spinner while it loads.
  - Photos you hover or press are fetched ahead.
  - Carousels with up to 20 photos work, and the full original size swaps in when it is larger.
  - `⌘`-click, videos, and GIFs still go to X.
- **Swipe sideways between columns** with two fingers when they do not all fit on screen.
- **Share and Handoff:** **Share…** is in each column's `•••` menu for X pages, and Handoff works for X pages. (Since 1.6.0, a post's own sharing actions live in its **Share** menu.)
- **Dock badge and alerts:** X's unread count shows on the Dock icon, with optional count-only notification alerts (click an alert to open Notifications; toggle in **View** or `•••`).
- **Paste Link in New Panel (`⇧⌘V`):**
  - Copy an X link anywhere (Telegram, Mail…) and open it in Minimal X from the top of the `•••` menu or the **Navigate** menu.
  - Handles `x.com`/`twitter.com` links, `t.co` links that lead to X, and `fxtwitter`/`vxtwitter`/`fixupx`/`fixvx` preview links. Anything else on the clipboard is ignored.
  - With 5 columns open, the item becomes **Paste Link in This Panel** and opens the link in that column.
  - Minimal X never asks to become your default browser.
- **Links:** Links to other websites always open in your browser. A `t.co` link is checked first and opens as a column when it leads back to X. Opening an X link in a new column when 5 are already open replaces the last column, or the one before it if you clicked in the last one.
- **Faster new columns:** A hidden, already-loaded page is kept ready, so a new column appears without X starting up again.
- **Grok's "Edit image" button** opens Grok in your browser once and never opens a column.

## Features

- **Distraction-free reading:** Hides the left sidebar, trends, recommendations, Direct Messages drawer, Grok drawer, and Grok/Premium/Verified prompts. You can also hide the home composer independently while keeping reply boxes on threads.
- **Side-by-side columns:** Open up to 5 X columns in one window (`⌘T` adds a column on the right; Option-click **New Column** adds one on the left). Each column keeps its own page, history, and scroll position.
- **Live tabs:** Switch between **Home**, **Grok**, **Alerts** (notifications), and **Search** without reloading or losing your scroll position. They load in the background after Home, Alerts shows your unread badge and refreshes quietly in the background.
- **Dark-first appearance:** Starts dark, syncs X's own theme with your **Dark**, **Light**, or **Use System Setting** choice, and keeps toolbar icons legible on any X theme.
- **Deliberate trackpad pull-to-refresh and Smart Home:** Pull down on a trackpad with haptic feedback to refresh without accidental triggers. Clicking **Home** (or pressing `⇧⌘H`) scrolls smoothly to the top, refreshes when already at the top, or returns to Home from a post.
- **Session restore:** Reopens your windows, columns, tabs, and settings on the next launch.
- **Instant Full X fallback:** Switch between Minimal mode and Full X at any time with `⇧⌘M` (or the Left Panel button), or hold Option (`⌥`) while launching to start directly in Full X.

## Install

**Requirements:** macOS 14 (Sonoma) or newer. Prebuilt releases require an Apple Silicon Mac. Building from source requires Xcode or Xcode Command Line Tools (`xcode-select --install`).

### Download a Release

1. Download `Minimal-X-<version>-macOS-arm64.zip` from [GitHub Releases](https://github.com/laikrodiz/minimal-x/releases).
2. Unzip it and move `Minimal X.app` to `/Applications` (or `~/Applications`).

Release builds are ad-hoc signed and **not** notarized by Apple. Allow the app in macOS Gatekeeper in one of two ways:

- Open `Minimal X.app` once, then open **System Settings ▸ Privacy & Security** and click **Open Anyway**.
- Or remove the quarantine flag in Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/Minimal X.app"
```

### Build from Source

Building locally avoids macOS Gatekeeper quarantine:

```sh
xcode-select --install # if not already installed
git clone https://github.com/laikrodiz/minimal-x.git
cd minimal-x
./scripts/install.sh
```

This installs `Minimal X.app` into `/Applications` (or `~/Applications` if `/Applications` is not writable). You can pass `--dest DIR` to choose another folder or `--open` to launch right away.

### Update or Uninstall

- **Update:** Replace `Minimal X.app` with a newer release, or run `git pull && ./scripts/install.sh` from a source checkout. If Minimal X is running, quit (`⌘Q`) and reopen it. Your sign-in and settings stay intact.
- **Uninstall:** Use **Session ▸ Clear Local Session…** first if you want to remove local X data, then delete `Minimal X.app`.

## Using Minimal X

### First Launch and Sign-In

Open `Minimal X.app` and sign in with your X username and password. Two-factor authentication (2FA) and security challenges work inside the window. Minimal mode and **Hide Composer** stay off on login, challenge, and settings pages.

> [!NOTE]
> Google sign-in and platform passkeys are not supported in embedded macOS web views. Sign in with your X username and password, or import a session from your browser (below).

#### Import a Session from Your Browser (Passkeys, Google)

If you sign in to X with a passkey or Google, sign in in Chrome, Safari or Firefox and bring that session into Minimal X. On X's sign-in page, click **Import Session…** in the banner (or choose **Session ▸ Import Session from Browser…**, also in `•••`):

1. In the browser, open x.com signed in, open the developer tools (`⌥⌘I`; in Safari first turn on **Settings ▸ Advanced ▸ Show features for web developers**) and choose **Network**.
2. Reload the page, right-click the first `x.com` request and choose **Copy as cURL** (Firefox: **Copy Value ▸ Copy as cURL**).
3. Paste it into Minimal X and click **Import**. If the clipboard already holds a session, it is filled in for you.

A copied `Cookie:` header, a cookie-extension JSON export, a `cookies.txt`, or just the `auth_token` value (**Application** (Safari: **Storage**) **▸ Cookies ▸ x.com**) work too. `auth_token` is HttpOnly, so a script running in the page cannot read it: it has to come from the developer tools.

Minimal X replaces its local X data with those cookies and loads Home; it tells you if X does not accept them. The session is shared with that browser: signing out there signs Minimal X out too (closing the tab does not).

### Columns and Toolbar

Each column has a compact toolbar:

- **Left:** **Close Column** (`×`, shown when 2+ columns are open) and **Left Panel** (toggles Minimal mode and Full X).
- **Center:** **Home**, **Grok**, **Alerts** (with unread badge), and **Search** live tabs.
- **Right:** **New Column** (`⌘T`, or Option-click to add on the left) and `•••` (**More**), which holds **Paste Link in New Panel** (or **This Panel** at 5 columns), **Open Current Page in Safari**, **Share…**, **Hide Composer**, **Notification Alerts**, **Appearance**, **Enable Web Inspector**, and **Clear Local Session…**.

Each post's header has an **Open in New Panel** button (left of X's Grok and **⋯** buttons) that opens the post as a new column on the right.

Menu-bar commands and keyboard shortcuts act on the column you last clicked.

### Keyboard Shortcuts

| Shortcut | Action | Menu |
| --- | --- | --- |
| `⇧⌘M` | Toggle Minimal Feed Mode / Full X | **View ▸ Minimal Feed Mode** |
| `⇧⌘H` | Home (For You) / Smart Home | **Navigate ▸ Home (For You)** |
| `⇧⌘N` | Notifications | **Navigate ▸ Notifications** |
| `⇧⌘F` | Search | **Navigate ▸ Search** |
| `⌘R` | Refresh Feed | **View ▸ Refresh Feed** |
| `⌘[` / `⌘]` | Back / Forward (sideways swipes move between columns) | **Navigate ▸ Back** / **Forward** |
| `⌘T` | New Column (copy active column to its right) | **File ▸ New Column** |
| `⌘N` | New Window (open current page in a new window) | **File ▸ New Window** |
| `⇧⌘O` | Open Current Page in Safari | **Navigate ▸ Open Current Page in Safari** |
| `⇧⌘V` | Paste Link in New Panel | **Navigate ▸ Paste Link in New Panel** |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size | **View** |
| `⌘W` | Close active column (or window when one column remains) | **Window ▸ Close** |
| `⌘M` | Minimize window | **Window ▸ Minimize** |
| `⌘Q` | Quit Minimal X | **Minimal X ▸ Quit Minimal X** |

## Privacy

- **Direct to X only:** Minimal X talks only to X and fetches post photos without cookies.
- **No API keys, scraping, or telemetry:** The real X web app runs inside macOS WebKit. Minimal X sends no analytics or usage data anywhere.
- **Local data only:** Sign-in cookies, cache, and settings stay on your Mac. Choose **Session ▸ Clear Local Session…** (or `•••` ▸ **Clear Local Session…**) to wipe local X website data and return to sign-in without signing out other devices.

## Troubleshooting

- **X layout looks broken:** X changes its web markup occasionally. Press `⇧⌘M` (or click the Left Panel button) to switch to Full X without reloading, or hold Option (`⌥`) while launching to start directly in Full X.
- **Stuck on X's splash screen:** Minimal X automatically reloads a stalled page once, then shows a **Retry** banner if it stalls again.
- **Stuck sign-in:** Choose **Session ▸ Clear Local Session…** and sign in again, or import the session from a browser where you are signed in (**Session ▸ Import Session from Browser…**).
- **Promoted posts:** Minimal X does not hide promoted posts in the timeline so scrolling stays smooth.
- **Not affiliated with X:** Minimal X is an independent personal-use tool, not affiliated with or endorsed by X Corp.

## Documentation & License

For architecture, build scripts, and testing details, see [docs/PROJECT.md](docs/PROJECT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and [docs/OPERATIONS.md](docs/OPERATIONS.md).

MIT License. See [LICENSE](LICENSE).
