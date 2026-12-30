# Minimal X

Read your **For You** and **Following** feeds in a native macOS window. Minimal X runs X’s own website in WebKit. It hides the sidebars and keeps your feed, media, and conversations in view.

**[Download Minimal X 1.7.0](https://github.com/laikrodiz/minimal-x/releases/download/v1.7.0/Minimal-X-1.7.0-macOS-arm64.zip)** · Apple Silicon · macOS 14 or later · [Installation](#install) · [SHA-256 checksum](https://github.com/laikrodiz/minimal-x/releases/download/v1.7.0/Minimal-X-1.7.0-macOS-arm64.zip.sha256)

## What's New in 1.7.0

- **Account menu.** Click your avatar to open your profile, write a post, check messages, or find bookmarks. The menu replaces X’s left sidebar in Minimal Feed Mode.
- **A steadier feed.** The sidebar stays hidden while X loads pages and opens dialogs. Your avatar stays visible during a reload.
- **Sign in from the main window.** Start on X’s welcome page and select **Sign in** for the full form. After sign-in, your columns and tabs reopen.
- **Browser session import.** If Google or a passkey does not work in the app, you can [import your existing X session](#import-a-browser-session). Thanks to [@faeton](https://github.com/laikrodiz/minimal-x/pull/2) for this feature.
- **Log Out…** at the bottom of the avatar menu signs you out of X in every Minimal X window. Google may still remember your account.

<details>
<summary>Earlier releases</summary>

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

</details>

## Features

- **Distraction-free reading:** Hides the left sidebar, trends, recommendations, Direct Messages drawer, Grok drawer, and Grok/Premium/Verified prompts. You can also hide the home composer independently while keeping reply boxes on threads.
- **Side-by-side columns:** Open up to 5 X columns in one window (`⌘T` adds a column on the right; Option-click **New Column** adds one on the left). Each column keeps its own page, history, and scroll position.
- **Live tabs:** Switch between **Home**, **Grok**, **Alerts** (notifications), and **Search** without reloading or losing your scroll position. They load in the background after Home, Alerts shows your unread badge and refreshes quietly in the background.
- **Dark-first appearance:** Starts dark, syncs X's own theme with your **Dark**, **Light**, or **Use System Setting** choice, and keeps toolbar icons legible on any X theme.
- **Deliberate trackpad pull-to-refresh and Smart Home:** Pull down on a trackpad with haptic feedback to refresh without accidental triggers. Clicking **Home** (or pressing `⇧⌘H`) scrolls smoothly to the top, refreshes when already at the top, or returns to Home from a post.
- **Session restore:** Reopens your windows, columns, tabs, and settings on the next launch.
- **Instant Full X fallback:** Switch between Minimal mode and Full X at any time with `⇧⌘M` or **View ▸ Minimal Feed Mode**, or hold Option (`⌥`) while launching to start directly in Full X.

## Install

**Requirements:** macOS 14 (Sonoma) or newer. Prebuilt releases require an Apple Silicon Mac. Building from source requires Xcode or Xcode Command Line Tools (`xcode-select --install`).

### Install from a shared disk image

If you received a `.dmg` from a trusted source, open it and drag **Minimal X** into **Applications**. If the window stays closed, select **Minimal X** under **Locations** in Finder. Eject the image and open the copy in Applications. The included **Read Me** explains the first-launch warning.

### Download a Release

1. Download `Minimal-X-<version>-macOS-arm64.zip` from [GitHub Releases](https://github.com/laikrodiz/minimal-x/releases).
2. Unzip it and move `Minimal X.app` to `/Applications` (or `~/Applications`).

### First launch

Both packages use an ad-hoc signature and lack Apple notarization. If macOS cannot verify the developer, close the prompt. Only if you trust the copy, go to **System Settings ▸ Privacy & Security**, find **Minimal X**, and choose **Open Anyway**. If macOS reports damage or malware, delete the copy. [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445) explains these warnings.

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

- **Update:** Quit Minimal X (`⌘Q`). Replace `Minimal X.app` with the new release, or run `git pull && ./scripts/install.sh` from a source checkout. The first launch with the avatar menu starts in Minimal Feed Mode. Use **View ▸ Minimal Feed Mode** to change it.
- **Uninstall:** Use **Session ▸ Clear Local Session…** first if you want to remove local X data, then delete `Minimal X.app`.

## Using Minimal X

### First Launch and Sign-In

If you are signed out, Minimal X opens X’s welcome page in the main window. Select **Sign in** to see all available methods, including **Continue with Google**. X and your sign-in provider handle credentials and security checks.

If your session expires, one window shows the welcome page. After sign-in, Minimal X reopens your columns and tabs. Scroll positions and unsent drafts may be lost.

> [!NOTE]
> If Google shows an empty email field, enter your email on Google’s page. Google controls which accounts appear and can block sign-in in embedded browsers. You can also use your X username and password or import a browser session.

#### Import a Browser Session

> [!WARNING]
> A copied session can give someone access to your X account. Keep it private. Paste it only into Minimal X and replace the clipboard contents afterward. Import removes existing website data in Minimal X, including saved Google sign-ins.

To import an existing session, sign in to X in Chrome, Safari, or Firefox. In Minimal X, choose **Session ▸ Import Session from Browser…**.

1. In the browser, open x.com signed in, open the developer tools (`⌥⌘I`; in Safari first turn on **Settings ▸ Advanced ▸ Show features for web developers**) and choose **Network**.
2. Reload the page, right-click the first `x.com` request and choose **Copy as cURL** (Firefox: **Copy Value ▸ Copy as cURL**).
3. Paste it into Minimal X and click **Import**. If the clipboard already holds a session, it is filled in for you.

A copied `Cookie:` header, a cookie-extension JSON export, a `cookies.txt`, or just the `auth_token` value (**Application** (Safari: **Storage**) **▸ Cookies ▸ x.com**) work too. `auth_token` is HttpOnly, so a script running in the page cannot read it: it has to come from the developer tools.

Minimal X loads Home and warns you if X rejects the session. Signing out of X in that browser can end the imported session too.

### Columns and Toolbar

Each column has a compact toolbar:

- **Left:** **Close Column** (`×`, shown when 2+ columns are open) and your account avatar. Click the avatar for **My profile**, **New post**, **Messages**, **Bookmarks**, **Lists**, **Communities**, **Calls**, **Drafts**, **More on X**, **X settings**, and **Log Out…**. Log Out asks for confirmation, then signs you out of X in all Minimal X windows. Google may stay signed in. Calls requires a Calls link from X.
- **Center:** **Home**, **Grok**, **Alerts** (with unread badge), and **Search** live tabs.
- **Right:** **New Column** (`⌘T`, or Option-click to add on the left) and `•••` (**More**), which holds **Paste Link in New Panel** (or **This Panel** at 5 columns), **Open Current Page in Safari**, **Share…**, **Hide Composer**, **Notification Alerts**, **Appearance**, **Enable Web Inspector**, and **Clear Local Session…**.

The account menu opens pages in the selected column’s Home tab. A profile icon appears if the photo is unavailable. If you change your profile photo, reload to refresh the toolbar. On the first launch with this menu, the left panel stays hidden. Later launches remember your **View ▸ Minimal Feed Mode** setting.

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

- **Connections.** X and its sign-in providers load in WebKit. Minimal X fetches avatars and Quick Look photos without sending session cookies.
- **No API keys, scraping, or telemetry:** The real X web app runs inside macOS WebKit. Minimal X sends no analytics or usage data anywhere.
- **Local data only:** Sign-in cookies, cache, and settings stay on your Mac. Choose **Session ▸ Clear Local Session…** (or `•••` ▸ **Clear Local Session…**) to remove all website data in Minimal X, including saved Google sign-ins. This leaves other devices signed in.

## Troubleshooting

- **X layout looks broken:** X changes its web markup occasionally. Press `⇧⌘M` or choose **View ▸ Minimal Feed Mode** to switch to Full X without reloading, or hold Option (`⌥`) while launching to start directly in Full X.
- **Stuck on X's splash screen:** Minimal X automatically reloads a stalled page once, then shows a **Retry** banner if it stalls again.
- **Stuck sign-in.** Try your X username and password or [import a browser session](#import-a-browser-session). To start over, choose **Session ▸ Clear Local Session…**. This also removes remembered Google accounts from the app.
- **Promoted posts:** Minimal X does not hide promoted posts in the timeline so scrolling stays smooth.
- **Not affiliated with X:** Minimal X is an independent personal-use tool, not affiliated with or endorsed by X Corp.

## Documentation & License

For architecture, build scripts, and testing details, see [docs/PROJECT.md](docs/PROJECT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and [docs/OPERATIONS.md](docs/OPERATIONS.md).

MIT License. See [LICENSE](LICENSE).
