import AppKit
import Foundation
import OSLog
import WebKit

/// Configuration options for creating a `MinimalXWebEngine`.
public struct MinimalXEngineOptions: Sendable {
    public var initialMinimalModeEnabled: Bool
    public var initialHideInlineComposer: Bool
    public var healthCheckDelaySeconds: TimeInterval
    public var isInspectable: Bool
    public var presentPopupWindows: Bool
    public var ruleListIdentifier: String
    /// Seconds a covered page may take after commit before the app offers Full X and Reload
    /// (or reveals it when it already follows the user's settings). The page is never uncovered on a timer.
    public var revealStallSeconds: TimeInterval
    public var revealComposerGrace: TimeInterval
    public var startCovered: Bool
    public var autoRestoreMinimalAfterLogin: Bool
    /// Seconds after a finished full load that X may stay on its splash logo before recovery (0 disables).
    public var stallTimeoutSeconds: TimeInterval
    /// Plain clicks on a post's photos go to `onOpenPhotos` (the native viewer) instead of X's overlay.
    public var opensPhotosNatively: Bool
    /// A post's ⋯ and Repost menus go to `onNativeMenu` (a native menu) instead of showing in the page.
    public var opensMenusNatively: Bool

    public init(
        initialMinimalModeEnabled: Bool = true,
        initialHideInlineComposer: Bool = true,
        healthCheckDelaySeconds: TimeInterval = 8.0,
        isInspectable: Bool = false,
        presentPopupWindows: Bool = true,
        ruleListIdentifier: String = "local.minimalx.rules.v1",
        revealStallSeconds: TimeInterval = 12.0,
        revealComposerGrace: TimeInterval = 0.25,
        startCovered: Bool = true,
        autoRestoreMinimalAfterLogin: Bool = true,
        stallTimeoutSeconds: TimeInterval = 8.0,
        opensPhotosNatively: Bool = false,
        opensMenusNatively: Bool = false
    ) {
        self.initialMinimalModeEnabled = initialMinimalModeEnabled
        self.initialHideInlineComposer = initialHideInlineComposer
        self.healthCheckDelaySeconds = healthCheckDelaySeconds
        self.isInspectable = isInspectable
        self.presentPopupWindows = presentPopupWindows
        self.ruleListIdentifier = ruleListIdentifier
        self.revealStallSeconds = revealStallSeconds
        self.revealComposerGrace = revealComposerGrace
        self.startCovered = startCovered
        self.autoRestoreMinimalAfterLogin = autoRestoreMinimalAfterLogin
        self.stallTimeoutSeconds = stallTimeoutSeconds
        self.opensPhotosNatively = opensPhotosNatively
        self.opensMenusNatively = opensMenusNatively
    }
}

/// Core WebKit engine managing the persistent X session, CSP-safe content rules,
/// isolated-world minimal bridge, popup OAuth windows, and route/health state.
@MainActor
public final class MinimalXWebEngine: NSObject {
    public static let messageHandlerName = "minimalX"

    private static let logger = Logger(subsystem: "local.minimalx.app", category: "WebEngine")

    public let webView: MinimalXWebView
    public let websiteDataStore: WKWebsiteDataStore
    public let assets: MinimalXResourceLoader.Assets
    public let revealGate: RevealGate

    public private(set) var isMinimalModeEnabled: Bool
    public private(set) var hideInlineComposer: Bool
    public private(set) var currentURL: URL?
    public private(set) var lastPageState: MinimalXPageState?
    public private(set) var bannerState: MinimalXBannerState = .none
    public private(set) var isLoading: Bool = false
    public private(set) var canGoBack: Bool = false
    public private(set) var canGoForward: Bool = false
    public private(set) var estimatedProgress: Double = 0
    public private(set) var isAtTop: Bool = true
    public private(set) var isPullRefreshing: Bool = false
    public private(set) var pageThemeColor: NSColor?
    public private(set) var contentRuleListInstalled: Bool
    /// The X post URL under the user's most recent right-click, if any.
    public private(set) var lastContextPostURL: URL?
    /// The web link under the user's most recent right-click, if any.
    public private(set) var lastContextLinkURL: URL?
    /// The X photo under the user's most recent right-click, if any.
    public private(set) var lastContextPhotoURL: URL?

    public var isContentCovered: Bool { revealGate.isContentCovered }

    private func clearContextTarget() {
        lastContextPostURL = nil
        lastContextLinkURL = nil
        lastContextPhotoURL = nil
    }
    public var activePopupCount: Int { popupControllers.count }

    /// Called whenever navigation state, URL, minimal state, or telemetry changes.
    public var onStateChange: (() -> Void)?
    /// Called whenever the reveal curtain covers (`true`) or reveals (`false`) the web view.
    public var onRevealChange: ((Bool, String) -> Void)?
    /// Called whenever the banner state changes.
    public var onBannerChange: ((MinimalXBannerState) -> Void)?
    /// Called whenever the page's reported `themeColor` changes.
    public var onThemeColorChange: ((NSColor?) -> Void)?
    /// Called whenever pull-to-refresh visual progress or refreshing state changes.
    public var onPullVisualStateChange: ((PullToRefreshVisualState, Bool) -> Void)?
    /// Called when the web view commits a main-frame navigation.
    public var onDidCommitNavigation: (() -> Void)?
    /// Called when the web view finishes a main-frame navigation.
    public var onDidFinishNavigation: (() -> Void)?
    /// Called when an external URL should open in the system browser. Defaults to `NSWorkspace.shared.open`.
    public var onExternalOpenURL: (URL) -> Void
    /// Called when Minimal mode and Hide Composer are automatically restored after completing a sign-in flow.
    public var onPostLoginStateRestored: ((Bool, Bool) -> Void)?
    /// Called when WebKit opens a child in-app window (`window.open`, `target="_blank"`, or "Open Link in New Window").
    public var onCreateChildWindow: ((MinimalXWebEngine, WKWindowFeatures) -> Void)?
    /// Called when the user Command-clicks an internal X link to open it in a new identical window.
    /// Opens an X page "in a new window" (Cmd-click, Open Link in New Window, `target=_blank`); the app shows it as a new column.
    public var onOpenURLInNewWindow: ((URL) -> Void)?
    /// A post's Reply button was clicked (not on that post's own page). Return true when the post was
    /// opened as a new column for the reply; false lets X open its reply box here, as usual.
    public var onReplyInPanel: ((URL) -> Bool)?
    /// Called when `window.close()` requests closing this engine's window.
    public var onCloseRequested: (() -> Void)?
    /// A plain click on a post's photo (only with `opensPhotosNatively`).
    public var onOpenPhotos: ((XPhotoViewerRequest) -> Void)?
    /// A hover over a post's photo (only with `opensPhotosNatively`) so the app can prefetch before click.
    public var onPrefetchPhoto: ((URL) -> Void)?
    /// A post's ⋯ or Repost menu, hidden in the page, to show natively (only with `opensMenusNatively`).
    /// The app calls `beginNativeMenu` before showing it and `finishNativeMenu` after.
    public var onNativeMenu: ((XNativeMenuRequest) -> Void)?
    /// X's own Grok icon, read from its sidebar once per page (for the app's Grok tab).
    public var onGrokIcon: ((XNavIcon) -> Void)?
    public private(set) var accountNavigation = XAccountNavigation()
    public private(set) var hasAccountReport = false
    /// Whether post menus currently open natively (`setOpensMenusNatively` changes it).
    public private(set) var opensMenusNatively: Bool = false

    private let options: MinimalXEngineOptions
    private let compiledRuleList: WKContentRuleList?
    private var popupControllers: [MinimalXPopupWindowController] = []
    private var observations: [NSKeyValueObservation] = []
    private var healthCheckTask: Task<Void, Never>?
    private var stallWatchdogTask: Task<Void, Never>?
    /// URL already retried once after X stalled on its splash; a second stall shows a banner instead.
    private var stallRetriedURL: String?
    private static let stallBanner = MinimalXBannerState.navigationError("X did not finish loading this page.")
    /// The banner shown by `handleSlowCoveredPage`, cleared once the page reveals.
    private var isShowingSlowLoadBanner = false
    /// Performs the cache-bypassing recovery reload (tests replace it to avoid network loads).
    var stallReloadHandler: ((WKWebView) -> Void) = { webView in
        webView.reloadFromOrigin()
    }
    private var pullRefreshTimeoutTask: Task<Void, Never>?
    private var pullTracker = PullToRefreshTracker()
    private var bannerDismissedForURL: String?
    private var sawAuthOrSignedOutFlow: Bool = false
    /// While a sign-in flow is in progress, document-start scripts and the bridge are preloaded with
    /// Minimal mode and Hide Composer on, so the first logged-in page paints in its final state.
    /// The public flags are committed only once a logged-in page is confirmed.
    private var postLoginPreloadArmed: Bool = false
    private var effectiveMinimalEnabled: Bool { isMinimalModeEnabled || postLoginPreloadArmed }
    private var effectiveHideComposer: Bool { hideInlineComposer || postLoginPreloadArmed }
    private weak var userContentController: WKUserContentController?

    /// Builds a ready-to-navigate `MinimalXWebEngine` with compiled `WKContentRuleList` and bridge scripts.
    public static func make(
        frame: NSRect = NSRect(x: 0, y: 0, width: 760, height: 920),
        websiteDataStore: WKWebsiteDataStore = .default(),
        ruleListStore: WKContentRuleListStore? = nil,
        resourceLoader: MinimalXResourceLoader = MinimalXResourceLoader(),
        options: MinimalXEngineOptions = MinimalXEngineOptions(),
        onExternalOpenURL: @escaping (URL) -> Void = { url in
            NSWorkspace.shared.open(url)
        }
    ) async throws -> MinimalXWebEngine {
        let assets = try resourceLoader.loadAssets()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = websiteDataStore
        configuration.applicationNameForUserAgent = UserAgentProvider.safariApplicationNameForUserAgent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let contentController = WKUserContentController()
        let activeRuleStore = ruleListStore ?? WKContentRuleListStore.default()
        var compiledRuleList: WKContentRuleList?
        var ruleListInstalled = false
        var ruleCompileWarning: String?

        if let activeRuleStore {
            do {
                let compiled = try await compileRuleList(
                    in: activeRuleStore,
                    identifier: options.ruleListIdentifier,
                    json: assets.ruleListJSON
                )
                contentController.add(compiled)
                compiledRuleList = compiled
                ruleListInstalled = true
            } catch {
                ruleCompileWarning = "Could not compile content rules; showing Full X."
                logger.error("Failed to compile WKContentRuleList: \(error.localizedDescription, privacy: .public)")
            }
        }

        let initialConfigScriptSource = makeInitialConfigScript(
            minimalEnabled: options.initialMinimalModeEnabled && ruleListInstalled,
            hideComposer: options.initialHideInlineComposer,
            layoutCSS: assets.layoutCSS,
            opensPhotosNatively: options.opensPhotosNatively,
            opensMenusNatively: options.opensMenusNatively
        )
        contentController.addUserScript(
            WKUserScript(
                source: initialConfigScriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: assets.bridgeScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )

        configuration.userContentController = contentController

        let webView = MinimalXWebView(frame: frame, configuration: configuration)
        // Sideways swipes scroll the window's columns instead (see `MinimalXWebView`); Back and
        // Forward stay on the menu and X's own controls.
        webView.allowsBackForwardNavigationGestures = false
        webView.isInspectable = options.isInspectable

        let engine = MinimalXWebEngine(
            webView: webView,
            websiteDataStore: websiteDataStore,
            assets: assets,
            compiledRuleList: compiledRuleList,
            options: options,
            contentRuleListInstalled: ruleListInstalled,
            userContentController: contentController,
            onExternalOpenURL: onExternalOpenURL
        )

        let weakProxy = WeakScriptMessageHandler(target: engine)
        contentController.add(weakProxy, contentWorld: .defaultClient, name: Self.messageHandlerName)

        webView.navigationDelegate = engine
        webView.uiDelegate = engine
        webView.onScrollWheelSample = { [weak engine] sample in
            engine?.handleScrollWheelSample(sample)
        }
        engine.installObservers()

        if let warning = ruleCompileWarning {
            engine.isMinimalModeEnabled = false
            engine.revealGate.revealImmediately(reason: "ruleCompileFailed")
            engine.updateBanner(.resourceWarning(warning))
        }

        return engine
    }

    /// Synchronously builds a full child `MinimalXWebEngine` for a WebKit-supplied `WKWebViewConfiguration`
    /// (preserving `window.opener` and the shared persistent session while isolating its own user content controller).
    public func makeChildEngine(
        configuration: WKWebViewConfiguration,
        frame: NSRect = NSRect(x: 0, y: 0, width: 500, height: 900),
        startCovered: Bool = false
    ) -> MinimalXWebEngine {
        var childOptions = options
        childOptions.initialMinimalModeEnabled = isMinimalModeEnabled
        childOptions.initialHideInlineComposer = hideInlineComposer
        childOptions.isInspectable = webView.isInspectable
        childOptions.startCovered = startCovered
        // Popups (sign-in) keep X's own photo viewer: nothing listens for photos there.
        childOptions.opensPhotosNatively = false
        childOptions.opensMenusNatively = false

        let childContentController = WKUserContentController()
        if let compiledRuleList {
            childContentController.add(compiledRuleList)
        }
        let ruleListInstalled = compiledRuleList != nil
        let initialConfigScriptSource = Self.makeInitialConfigScript(
            minimalEnabled: childOptions.initialMinimalModeEnabled && ruleListInstalled,
            hideComposer: childOptions.initialHideInlineComposer,
            layoutCSS: assets.layoutCSS,
            opensPhotosNatively: childOptions.opensPhotosNatively
        )
        childContentController.addUserScript(
            WKUserScript(
                source: initialConfigScriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
        childContentController.addUserScript(
            WKUserScript(
                source: assets.bridgeScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
        configuration.userContentController = childContentController

        let childWebView = MinimalXWebView(frame: frame, configuration: configuration)
        childWebView.allowsBackForwardNavigationGestures = false
        childWebView.isInspectable = childOptions.isInspectable

        let childEngine = MinimalXWebEngine(
            webView: childWebView,
            websiteDataStore: configuration.websiteDataStore,
            assets: assets,
            compiledRuleList: compiledRuleList,
            options: childOptions,
            contentRuleListInstalled: ruleListInstalled,
            userContentController: childContentController,
            onExternalOpenURL: onExternalOpenURL
        )

        let weakProxy = WeakScriptMessageHandler(target: childEngine)
        childContentController.add(weakProxy, contentWorld: .defaultClient, name: Self.messageHandlerName)

        childWebView.navigationDelegate = childEngine
        childWebView.uiDelegate = childEngine
        childWebView.onScrollWheelSample = { [weak childEngine] sample in
            childEngine?.handleScrollWheelSample(sample)
        }
        childEngine.installObservers()
        return childEngine
    }

    private init(
        webView: MinimalXWebView,
        websiteDataStore: WKWebsiteDataStore,
        assets: MinimalXResourceLoader.Assets,
        compiledRuleList: WKContentRuleList?,
        options: MinimalXEngineOptions,
        contentRuleListInstalled: Bool,
        userContentController: WKUserContentController,
        onExternalOpenURL: @escaping (URL) -> Void
    ) {
        self.webView = webView
        self.websiteDataStore = websiteDataStore
        self.assets = assets
        self.compiledRuleList = compiledRuleList
        self.options = options
        self.opensMenusNatively = options.opensMenusNatively
        self.revealGate = RevealGate(
            startCovered: options.startCovered,
            stallAfterCommit: options.revealStallSeconds,
            composerGrace: options.revealComposerGrace
        )
        self.isMinimalModeEnabled = options.initialMinimalModeEnabled && contentRuleListInstalled
        self.hideInlineComposer = options.initialHideInlineComposer
        self.contentRuleListInstalled = contentRuleListInstalled
        self.userContentController = userContentController
        self.onExternalOpenURL = onExternalOpenURL
        super.init()
        self.revealGate.onRevealChange = { [weak self] covered, reason in
            guard let self else { return }
            if !covered {
                self.finishPullRefreshIndicator()
                if self.isShowingSlowLoadBanner {
                    self.isShowingSlowLoadBanner = false
                    self.updateBanner(.none)
                }
            }
            self.onRevealChange?(covered, reason)
            self.onStateChange?()
        }
        self.revealGate.onStall = { [weak self] in
            Task { [weak self] in
                await self?.handleSlowCoveredPage()
            }
        }
    }

    /// The page is still covered well after it committed. A page that already follows the user's
    /// settings (Minimal is on and the feed column is there) is just slow to fill in, so it shows now.
    /// Anything else stays covered, with Full X and Reload offered in the banner above it.
    private func handleSlowCoveredPage() async {
        guard revealGate.isContentCovered else { return }
        guard effectiveMinimalEnabled, XURLPolicy.isMinimalModeEligible(url: currentURL) else {
            revealGate.revealImmediately(reason: "notMinimalPage")
            return
        }
        let state = await evaluateMinimalBridge(trigger: "stall-reveal")
        guard revealGate.isContentCovered else { return }
        if let state, !revealGate.isStale(state), state.minimalActive, state.reason == .active {
            revealGate.revealImmediately(reason: "slowButReady")
            return
        }
        Self.logger.notice("Page still not ready after \(self.options.revealStallSeconds, privacy: .public)s; offering Full X")
        isShowingSlowLoadBanner = true
        updateBanner(.layoutDriftOffer("X is taking a long time to load this page."))
    }

    public func tearDown() {
        healthCheckTask?.cancel()
        healthCheckTask = nil
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        pullRefreshTimeoutTask?.cancel()
        pullRefreshTimeoutTask = nil
        revealGate.cancelTimers()
        observations.removeAll()
        for popup in popupControllers {
            popup.closeAndRelease()
        }
        popupControllers.removeAll()
        webView.onScrollWheelSample = nil
        webView.onWillOpenContextMenu = nil
        userContentController?.removeScriptMessageHandler(
            forName: Self.messageHandlerName,
            contentWorld: .defaultClient
        )
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    // MARK: - Navigation & Mode Controls

    /// Arms or refreshes the reveal curtain for an upcoming main-frame load or reload.
    public func beginCoveredNavigation() {
        if revealGate.isContentCovered {
            revealGate.startColdLoad()
        } else if effectiveMinimalEnabled {
            revealGate.armForLoad()
        }
    }

    public func loadHome() {
        bannerDismissedForURL = nil
        updateBanner(.none)
        beginCoveredNavigation()
        webView.load(URLRequest(url: XURLPolicy.homeURL))
    }

    public func loadURL(_ url: URL) {
        bannerDismissedForURL = nil
        updateBanner(.none)
        if XURLPolicy.isMinimalModeEligible(url: url) {
            beginCoveredNavigation()
        }
        webView.load(URLRequest(url: url))
    }

    /// Makes X's `night_mode` cookie match the app's appearance, then loads `/home`.
    public func loadHomeEnsuringThemeCookie(resolvedDark: Bool) async {
        _ = await XThemeCookieManager.alignNightModeCookie(
            in: websiteDataStore.httpCookieStore,
            resolvedDark: resolvedDark
        )
        loadHome()
    }

    /// Makes X's `night_mode` cookie match the app's appearance, then loads `url`.
    public func loadURLEnsuringThemeCookie(_ url: URL, resolvedDark: Bool) async {
        _ = await XThemeCookieManager.alignNightModeCookie(
            in: websiteDataStore.httpCookieStore,
            resolvedDark: resolvedDark
        )
        loadURL(url)
    }

    /// Explicitly updates X's `night_mode` cookie after a user Appearance menu change and reloads.
    public func updateAppearanceCookieAndReload(resolvedDark: Bool) async {
        await XThemeCookieManager.writeNightModeCookie(
            in: websiteDataStore.httpCookieStore,
            resolvedDark: resolvedDark
        )
        refreshFeed()
    }

    /// Updates X's `night_mode` cookie quietly (for OS theme changes in System mode, applied on next refresh).
    public func updateAppearanceCookieOnly(resolvedDark: Bool) async {
        await XThemeCookieManager.writeNightModeCookie(
            in: websiteDataStore.httpCookieStore,
            resolvedDark: resolvedDark
        )
    }

    public func reload() {
        refreshFeed()
    }

    /// Performs a clean reload tracked by the pull-to-refresh indicator with a 6-second timeout cap.
    public func refreshFeed() {
        bannerDismissedForURL = nil
        startPullRefreshIndicator()
        if webView.url == nil {
            loadHome()
        } else {
            beginCoveredNavigation()
            webView.reload()
        }
    }

    /// Opens X notifications through X's own in-page router when its link exists (instant, no full reload),
    /// falling back to a full load.
    public func openNotifications() async {
        await openInApp(XURLPolicy.notificationsURL, name: "Notifications")
    }

    /// Opens X's search page (`/explore`) the same way: in-page router first, full load as fallback.
    public func openSearch() async {
        await openInApp(XURLPolicy.searchURL, name: "Search")
    }

    public func openAccountPage(_ url: URL) async {
        guard XURLPolicy.isPrimaryXWebHost(url) else { return }
        await openInApp(url, name: "Account page")
    }

    private func openInApp(_ url: URL, name: String) async {
        let switched = try? await webView.callAsyncJavaScript(
            "return globalThis.__minimalXBridge?.navigateInApp(path) ?? false",
            arguments: ["path": url.path],
            in: nil,
            contentWorld: .defaultClient
        ) as? Bool
        Self.logger.notice("\(name, privacy: .public) opened via \(switched == true ? "in-app router" : "full load", privacy: .public)")
        if switched != true {
            loadURL(url)
        }
    }

    /// Shows another X page in this already loaded page: through X's own router when the page is
    /// signed in and renders it within a few seconds (no reload, so it appears at once), otherwise
    /// with a full load. Used when a new column takes over the hidden, preloaded Home page.
    public func showLoadedPage(_ url: URL) async {
        guard XURLPolicy.isXPage(url) else {
            loadURL(url)
            return
        }
        let switched = try? await webView.callAsyncJavaScript(
            "return globalThis.__minimalXBridge && globalThis.__minimalXBridge.navigateToPage ? await globalThis.__minimalXBridge.navigateToPage(href) : false",
            arguments: ["href": url.absoluteString],
            in: nil,
            contentWorld: .defaultClient
        ) as? Bool
        Self.logger.notice("Loaded page moved via \(switched == true ? "X's router" : "full load", privacy: .public)")
        if switched != true {
            // Someone is waiting for this page: cover now instead of keeping the old page in view until commit.
            revealGate.startColdLoad()
            loadURL(url)
        }
    }

    /// Context-aware Home action:
    /// - On `/home` and scrolled down: smooth-scroll to top.
    /// - On `/home` and already at top: refresh feed.
    /// - Elsewhere: jump back to nearest `/home` history entry to preserve scroll position, else load `/home`.
    public func smartHome() {
        if XURLPolicy.isHomeFeed(url: currentURL) {
            if isAtTop {
                refreshFeed()
            } else {
                Task { [weak self] in
                    await self?.scrollToTopSmart()
                }
            }
            return
        }

        if let homeItem = webView.backForwardList.backList.reversed().first(where: { XURLPolicy.isHomeFeed(url: $0.url) }) {
            webView.go(to: homeItem)
            return
        }

        loadHome()
    }

    /// Turns native post menus on or off at once in the loaded page and for later loads.
    public func setOpensMenusNatively(_ enabled: Bool) {
        guard enabled != opensMenusNatively else { return }
        opensMenusNatively = enabled
        reinstallUserScripts()
        Task { [weak self] in
            _ = try? await self?.webView.evaluateJavaScript(
                "globalThis.__minimalXBridge && globalThis.__minimalXBridge.setNativeMenus ? globalThis.__minimalXBridge.setNativeMenus(\(enabled)) : 0;",
                in: nil,
                contentWorld: .defaultClient
            )
        }
    }

    /// Call right before showing a native menu: true when the page's menu is still hidden and waiting.
    /// False means the page already shows its own menu; do not show the native one.
    public func beginNativeMenu(_ id: String) async -> Bool {
        let shown = try? await webView.callAsyncJavaScript(
            "return globalThis.__minimalXBridge && globalThis.__minimalXBridge.nativeMenuShown ? globalThis.__minimalXBridge.nativeMenuShown(id) : false",
            arguments: ["id": id],
            in: nil,
            contentWorld: .defaultClient
        )
        return shown as? Bool == true
    }

    /// Call when the native menu closes: picks item `choice` on the page's menu, or closes it (nil).
    public func finishNativeMenu(_ id: String, choice: Int?) async {
        _ = try? await webView.callAsyncJavaScript(
            "return globalThis.__minimalXBridge && globalThis.__minimalXBridge.nativeMenuChoose ? globalThis.__minimalXBridge.nativeMenuChoose(id, index) : null",
            arguments: ["id": id, "index": choice ?? -1],
            in: nil,
            contentWorld: .defaultClient
        )
    }

    /// Shows the page's own menu instead (the app cannot show a native one).
    /// Tells the bridge whether the reply went to a new column; if not, X opens its reply box here.
    private func answerReply(_ id: String, opened: Bool) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (globalThis.__minimalXBridge && globalThis.__minimalXBridge.replyAnswer) globalThis.__minimalXBridge.replyAnswer(id, opened);",
            arguments: ["id": id, "opened": opened],
            in: nil,
            contentWorld: .defaultClient
        )
    }

    /// The post whose reply box should get the focus once this page shows it, until when.
    private var pendingReplyFocus: (statusID: String, until: Date)?

    /// Focuses the reply box of the post at `url` as soon as this page shows that post (the page may
    /// still be loading or moving there). Gives up after a minute, or when the user clicks or types
    /// in the page first.
    public func focusReplyBox(forPost url: URL) {
        let parts = url.path.split(separator: "/")
        guard XPhotoViewerRequest.isPostURL(url), parts.count >= 3, parts[1] == "status" else { return }
        pendingReplyFocus = (String(parts[2]), Date().addingTimeInterval(60))
        Task { await tryFocusReplyBox() }
    }

    private func tryFocusReplyBox() async {
        guard let pending = pendingReplyFocus else { return }
        guard Date() < pending.until else {
            pendingReplyFocus = nil
            return
        }
        let result: Any?
        do {
            result = try await webView.callAsyncJavaScript(
                "return globalThis.__minimalXBridge && globalThis.__minimalXBridge.focusReply ? await globalThis.__minimalXBridge.focusReply(id) : 'unavailable';",
                arguments: ["id": pending.statusID],
                in: nil,
                contentWorld: .defaultClient
            )
        } catch {
            // The page was replaced while waiting (a load finishing); the next page tries again.
            return
        }
        let outcome = result as? String ?? "unavailable"
        // "replaced" is a newer request on the same page; it owns the outcome.
        guard outcome != "replaced", outcome != "unavailable" else { return }
        if pendingReplyFocus?.statusID == pending.statusID { pendingReplyFocus = nil }
        Self.logger.notice("Reply box focus: \(outcome, privacy: .public)")
    }

    public func cancelNativeMenu(_ id: String) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (globalThis.__minimalXBridge && globalThis.__minimalXBridge.nativeMenuCancel) globalThis.__minimalXBridge.nativeMenuCancel(id);",
            arguments: ["id": id],
            in: nil,
            contentWorld: .defaultClient
        )
    }

    public func scrollToTopSmart() async {
        _ = try? await webView.evaluateJavaScript(
            "globalThis.__minimalXBridge ? globalThis.__minimalXBridge.scrollToTopSmart() : window.scrollTo({ top: 0, behavior: 'smooth' });",
            in: nil,
            contentWorld: .defaultClient
        )
    }

    public func pauseAllMedia() async {
        _ = try? await webView.evaluateJavaScript(
            "globalThis.__minimalXBridge ? globalThis.__minimalXBridge.pauseAllMedia() : 0;",
            in: nil,
            contentWorld: .defaultClient
        )
    }

    public func goBack() {
        if webView.canGoBack {
            webView.goBack()
        }
    }

    public func goForward() {
        if webView.canGoForward {
            webView.goForward()
        }
    }

    public func setMinimalModeEnabled(_ enabled: Bool) {
        let effective = enabled && contentRuleListInstalled
        isMinimalModeEnabled = effective
        bannerDismissedForURL = nil
        if !effective {
            healthCheckTask?.cancel()
            healthCheckTask = nil
            if case .layoutDriftOffer = bannerState {
                updateBanner(.none)
            }
            revealGate.revealImmediately(reason: "minimalDisabled")
        }
        reinstallUserScripts()
        Task { [weak self] in
            await self?.pushConfigurationToBridge()
            self?.scheduleHealthCheckIfNeeded()
        }
        onStateChange?()
    }

    public func setHideInlineComposer(_ hidden: Bool) {
        hideInlineComposer = hidden
        reinstallUserScripts()
        let revealComposer = !hidden && XURLPolicy.isHomeFeed(url: currentURL)
        Task { [weak self] in
            let state = await self?.pushConfigurationToBridge()
            // The inline composer sits above the timeline: bring it into view when the user shows it.
            if revealComposer, state?.atTop == false {
                await self?.scrollToTopSmart()
            }
        }
        onStateChange?()
    }

    public func dismissBanner() {
        bannerDismissedForURL = currentURL?.absoluteString ?? ""
        updateBanner(.none)
    }

    public func applyAppearance(isDark: Bool, themeColor: NSColor? = nil) {
        webView.underPageBackgroundColor = themeColor ?? (isDark ? .black : .white)
    }

    /// Log Out can retain Google’s account chooser. Explicit resets and imports clear the whole store.
    public func clearLocalSession(
        reloadAfterClear: Bool = true, reseedDarkCookie: Bool = false, preservingGoogleSignIn: Bool = false
    ) async {
        healthCheckTask?.cancel()
        healthCheckTask = nil
        finishPullRefreshIndicator()
        for popup in popupControllers {
            popup.closeAndRelease()
        }
        popupControllers.removeAll()

        let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        if preservingGoogleSignIn {
            // Let WebKit retain the provider's records in place. Never copy account cookies.
            let records = await websiteDataStore.dataRecords(ofTypes: dataTypes)
            let toClear = records.filter {
                !XURLPolicy.matchesDomain($0.displayName.lowercased(), domain: "google.com", allowSubdomains: true)
            }
            await websiteDataStore.removeData(ofTypes: dataTypes, for: toClear)
        } else {
            await websiteDataStore.removeData(ofTypes: dataTypes, modifiedSince: .distantPast)
        }

        if reseedDarkCookie {
            _ = await XThemeCookieManager.seedNightModeCookieIfMissing(
                in: websiteDataStore.httpCookieStore,
                resolvedDark: true
            )
        }

        lastPageState = nil
        accountNavigation = XAccountNavigation()
        hasAccountReport = true
        clearContextTarget()
        isAtTop = true
        noteAuthOrSignedOutFlow()
        bannerDismissedForURL = nil
        updateBanner(.none)
        onStateChange?()
        if reloadAfterClear {
            loadHome()
        }
    }

    /// Replaces the local session with cookies copied from a signed-in browser, then loads `/home`.
    /// Old website data is cleared first so a stale or different account cannot mix in.
    public func importSession(_ cookies: [XImportedCookie], resolvedDark: Bool, loadHomeAfter: Bool = true) async {
        await clearLocalSession(reloadAfterClear: false, reseedDarkCookie: false)
        let store = websiteDataStore.httpCookieStore
        for cookie in cookies {
            if let httpCookie = XSessionImport.makeCookie(cookie) {
                await store.setCookie(httpCookie)
            }
        }
        if loadHomeAfter {
            await loadHomeEnsuringThemeCookie(resolvedDark: resolvedDark)
        }
    }

    public enum SessionStatus { case unknown, signedOut, signedIn }

    /// A redirect alone can be temporary. Match the current document before changing the window.
    public var sessionStatus: SessionStatus {
        guard let state = lastPageState, !revealGate.isStale(state),
              let url = currentURL, XURLPolicy.isPrimaryXWebHost(url),
              let reported = URL(string: state.url), reported.host == url.host,
              reported.scheme == url.scheme, reported.path == url.path else { return .unknown }
        if state.hasLoggedInMarker {
            return state.hasPrimaryColumn && !state.authOrChallengeDetected &&
                XURLPolicy.isMinimalModeEligible(url: url) ? .signedIn : .unknown
        }
        let login = url.path == "/login" || url.path == "/i/flow/login" ||
            (url.path == "/i/jf/onboarding/web" &&
                URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(
                    URLQueryItem(name: "mode", value: "login")) == true)
        if login || (state.hasSignedOutMarker && (url.path == "/" || url.path.isEmpty ||
            (XURLPolicy.isMinimalModeEligible(url: url) && !state.authOrChallengeDetected))) {
            return .signedOut
        }
        return .unknown
    }

    /// Whether the page is X's signed-out start page or its sign-in flow (not a security challenge),
    /// where importing a browser session is a useful offer.
    public var isSignedOutOrSigningIn: Bool {
        // Wait for the page to report, so a signed-in start does not flash the offer.
        guard let state = lastPageState, !state.hasLoggedInMarker else { return false }
        if let url = currentURL, url.host?.lowercased().hasSuffix("x.com") == true {
            let path = url.path.lowercased()
            if path.isEmpty || path == "/" || path.hasPrefix("/login") || path.hasPrefix("/i/flow/login")
                || path.hasPrefix("/i/flow/signup") {
                return true
            }
        }
        return state.hasSignedOutMarker || (state.reason == .notLoggedIn && !state.authOrChallengeDetected)
    }

    /// Evaluates the isolated-world bridge immediately and returns the latest structured page state.
    @discardableResult
    public func evaluateMinimalBridge(trigger: String = "native") async -> MinimalXPageState? {
        let escapedTrigger = jsonEncodeString(trigger)
        let script = "globalThis.__minimalXBridge ? globalThis.__minimalXBridge.evaluate(\(escapedTrigger)) : null;"
        return await runBridgeScript(script)
    }

    /// Pushes updated minimal/composer settings to the active page without reloading.
    @discardableResult
    public func pushConfigurationToBridge() async -> MinimalXPageState? {
        let configLiteral = Self.jsonConfigObject(
            minimalEnabled: effectiveMinimalEnabled,
            hideComposer: effectiveHideComposer,
            layoutCSS: assets.layoutCSS
        )
        let script = "globalThis.__minimalXBridge ? globalThis.__minimalXBridge.configure(\(configLiteral)) : null;"
        return await runBridgeScript(script)
    }

    // MARK: - Private Bridge & Observation Helpers

    private func installObservers() {
        observations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.handleObservedURLChange(self.webView.url)
                }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isLoading = self.webView.isLoading
                    self.onStateChange?()
                }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.canGoBack = self.webView.canGoBack
                    self.onStateChange?()
                }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.canGoForward = self.webView.canGoForward
                    self.onStateChange?()
                }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.estimatedProgress = self.webView.estimatedProgress
                    self.onStateChange?()
                }
            },
            // X writes its unread count into the title ("(3) Home / X"); the toolbar badge follows it.
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.onStateChange?()
                }
            },
            webView.observe(\.themeColor, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let nextColor = self.webView.themeColor
                    if self.pageThemeColor != nextColor {
                        self.pageThemeColor = nextColor
                        self.onThemeColorChange?(nextColor)
                        self.onStateChange?()
                    }
                }
            },
        ]
    }

    private func handleScrollWheelSample(_ sample: ScrollWheelSample) {
        let context = PullToRefreshContext(
            atTop: isAtTop,
            isRefreshing: isPullRefreshing,
            isDialogOpen: lastPageState?.hasOpenDialog ?? false,
            isAllowedRoute: XURLPolicy.isPullToRefreshEligible(url: currentURL)
        )
        let events = pullTracker.observe(sample, context: context)
        for event in events {
            switch event {
            case .didArm:
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            case .stateChanged(let visual):
                onPullVisualStateChange?(visual, isPullRefreshing)
            case .didTriggerRefresh:
                refreshFeed()
            }
        }
    }

    private func startPullRefreshIndicator() {
        pullRefreshTimeoutTask?.cancel()
        isPullRefreshing = true
        onPullVisualStateChange?(.idle, true)
        pullRefreshTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.finishPullRefreshIndicator()
        }
    }

    private func finishPullRefreshIndicator() {
        pullRefreshTimeoutTask?.cancel()
        pullRefreshTimeoutTask = nil
        if isPullRefreshing {
            isPullRefreshing = false
            onPullVisualStateChange?(pullTracker.visualState, false)
        }
    }

    private func reinstallUserScripts() {
        guard let contentController = userContentController else { return }
        contentController.removeAllUserScripts()
        let configSource = Self.makeInitialConfigScript(
            minimalEnabled: effectiveMinimalEnabled,
            hideComposer: effectiveHideComposer,
            layoutCSS: assets.layoutCSS,
            opensPhotosNatively: options.opensPhotosNatively,
            opensMenusNatively: opensMenusNatively
        )
        contentController.addUserScript(
            WKUserScript(
                source: configSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: assets.bridgeScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
    }

    private var canAutoRestoreAfterLogin: Bool {
        options.autoRestoreMinimalAfterLogin
            && contentRuleListInstalled
            && (!isMinimalModeEnabled || !hideInlineComposer)
    }

    /// Records a logout/auth/signed-out flow and preloads the post-login minimal state at document-start,
    /// so the page reached after sign-in (full load or SPA navigation) never paints X chrome first.
    private func noteAuthOrSignedOutFlow() {
        sawAuthOrSignedOutFlow = true
        guard !postLoginPreloadArmed, canAutoRestoreAfterLogin else { return }
        postLoginPreloadArmed = true
        reinstallUserScripts()
        Task { [weak self] in
            await self?.pushConfigurationToBridge()
        }
    }

    private func restoreMinimalModeAfterLoginIfNeeded() -> Bool {
        let wasArmed = postLoginPreloadArmed
        postLoginPreloadArmed = false
        guard sawAuthOrSignedOutFlow, canAutoRestoreAfterLogin else {
            if wasArmed {
                reinstallUserScripts()
            }
            return false
        }
        isMinimalModeEnabled = true
        hideInlineComposer = true
        bannerDismissedForURL = nil
        if !wasArmed {
            reinstallUserScripts()
        }
        onPostLoginStateRestored?(true, true)
        return true
    }

    private func handleObservedURLChange(_ url: URL?) {
        let previous = currentURL?.absoluteString
        currentURL = url

        if previous != url?.absoluteString {
            bannerDismissedForURL = nil
            clearContextTarget()
        }

        if let url {
            switch XURLPolicy.classify(url) {
            case .authOrChallenge:
                noteAuthOrSignedOutFlow()
                healthCheckTask?.cancel()
                healthCheckTask = nil
                if case .layoutDriftOffer = bannerState {
                    updateBanner(.none)
                }
            case .minimalHome:
                scheduleHealthCheckIfNeeded()
            case .minimalThread, .minimalBrowse, .overlayOnX:
                healthCheckTask?.cancel()
                healthCheckTask = nil
                if case .layoutDriftOffer = bannerState {
                    updateBanner(.none)
                }
            case .standardX:
                if url.path.isEmpty || url.path == "/" {
                    noteAuthOrSignedOutFlow()
                }
                healthCheckTask?.cancel()
                healthCheckTask = nil
                if case .layoutDriftOffer = bannerState {
                    updateBanner(.none)
                }
            case .external, .blocked:
                healthCheckTask?.cancel()
                healthCheckTask = nil
                if case .layoutDriftOffer = bannerState {
                    updateBanner(.none)
                }
            }
        }

        Task { [weak self] in
            await self?.pushConfigurationToBridge()
        }
        onStateChange?()
    }

    private func runBridgeScript(_ script: String) async -> MinimalXPageState? {
        do {
            let result = try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
            if let dictionary = result as? [String: Any],
               let parsed = MinimalXPageState.parse(from: dictionary) {
                applyPageState(parsed)
                return parsed
            }
        } catch {
            Self.logger.debug("Bridge evaluation skipped: \(error.localizedDescription, privacy: .public)")
        }
        // A failed check tells us nothing about the current document.
        return nil
    }

    private func applyPageState(_ state: MinimalXPageState) {
        lastPageState = state
        isAtTop = state.atTop

        let stateURL = URL(string: state.url)
        let isAuthOrRoot: (URL?) -> Bool = { url in
            guard let url else { return false }
            let kind = XURLPolicy.classify(url)
            return kind == .authOrChallenge || (kind == .standardX && (url.path.isEmpty || url.path == "/"))
        }
        let isEligibleNow = XURLPolicy.isMinimalModeEligible(url: stateURL)
            && XURLPolicy.isMinimalModeEligible(url: currentURL)

        // X can finish building a page without another WebKit navigation callback.
        if stallRetriedURL != nil, stateURL == currentURL, !revealGate.isStale(state),
           !isSplashCandidate(state) {
            stallRetriedURL = nil
            if bannerState == Self.stallBanner { updateBanner(.none) }
        }

        if isAuthOrRoot(stateURL)
            || isAuthOrRoot(currentURL)
            || state.authOrChallengeDetected
            || state.reason == .notLoggedIn
            || state.hasSignedOutMarker {
            noteAuthOrSignedOutFlow()
        } else if isEligibleNow && state.hasLoggedInMarker && state.hasPrimaryColumn {
            if restoreMinimalModeAfterLoginIfNeeded() {
                Task { [weak self] in
                    await self?.pushConfigurationToBridge()
                }
            }
            sawAuthOrSignedOutFlow = false
        }

        revealGate.handlePageState(
            state,
            currentURL: currentURL,
            minimalModeEnabled: effectiveMinimalEnabled,
            hideComposer: effectiveHideComposer
        )

        if state.authOrChallengeDetected {
            if !revealGate.isContentCovered {
                finishPullRefreshIndicator()
            }
        } else if state.minimalActive && state.tweetCount > 0 {
            if !revealGate.isContentCovered {
                finishPullRefreshIndicator()
            }
            healthCheckTask?.cancel()
            healthCheckTask = nil
            if case .layoutDriftOffer = bannerState {
                updateBanner(.none)
            }
        } else if state.reason == .notLoggedIn {
            if !revealGate.isContentCovered {
                finishPullRefreshIndicator()
            }
            healthCheckTask?.cancel()
            healthCheckTask = nil
        } else if !isLoading && !XURLPolicy.isHomeFeed(url: currentURL) && !revealGate.isContentCovered {
            finishPullRefreshIndicator()
        }

        Self.logger.debug(
            "State trigger=\(state.trigger, privacy: .public) active=\(state.minimalActive) reason=\(state.reason.rawValue, privacy: .public) tweets=\(state.tweetCount) composerHidden=\(state.composerHidden)"
        )
        onStateChange?()
    }

    // MARK: - Stalled Load Recovery

    /// X occasionally stays on its splash logo after a full load (stale cached app code). Detect that
    /// state after a quiet period, reload once bypassing caches, and surface a banner if it repeats.
    private func scheduleStallWatchdog() {
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        let timeout = options.stallTimeoutSeconds
        guard timeout > 0, let url = currentURL, XURLPolicy.isMinimalModeEligible(url: url) else { return }
        stallWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.checkForStalledLoad(at: url)
        }
    }

    private func isSplashCandidate(_ state: MinimalXPageState) -> Bool {
        !state.hasPrimaryColumn && !state.hasLoggedInMarker && !state.hasSignedOutMarker
            && !state.authOrChallengeDetected && !state.hasOpenDialog && state.tweetCount == 0
    }

    private func checkForStalledLoad(at url: URL) async {
        guard currentURL == url, !webView.isLoading,
              let state = await evaluateMinimalBridge(trigger: "stall-check"),
              !Task.isCancelled, currentURL == url, !webView.isLoading,
              URL(string: state.url) == url, !revealGate.isStale(state),
              isSplashCandidate(state) else { return }
        let key = url.absoluteString
        if stallRetriedURL != key {
            stallRetriedURL = key
            Self.logger.notice("X stalled on splash at \(url.path, privacy: .private); reloading from origin")
            beginCoveredNavigation()
            stallReloadHandler(webView)
        } else {
            Self.logger.notice("X stalled again at \(url.path, privacy: .private); showing reload banner")
            revealGate.revealImmediately(reason: "stalled")
            updateBanner(Self.stallBanner)
        }
    }

    private func scheduleHealthCheckIfNeeded() {
        healthCheckTask?.cancel()
        healthCheckTask = nil

        guard isMinimalModeEnabled,
              options.healthCheckDelaySeconds > 0,
              XURLPolicy.isHomeFeed(url: currentURL) else {
            return
        }

        let delay = options.healthCheckDelaySeconds
        healthCheckTask = Task { [weak self] in
            let nanoseconds = UInt64(max(0.05, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self else { return }
            await self.performHealthCheck()
        }
    }

    private func performHealthCheck() async {
        guard isMinimalModeEnabled, XURLPolicy.isHomeFeed(url: currentURL) else {
            return
        }
        guard let state = await evaluateMinimalBridge(trigger: "health-check") else {
            return
        }

        if state.authOrChallengeDetected || state.reason == .notLoggedIn {
            return
        }

        if state.hasLoggedInMarker && !state.hasPrimaryColumn {
            updateBanner(
                .layoutDriftOffer("X layout did not match minimal rules. Showing Full X until layout recovers.")
            )
            return
        }

        if state.minimalActive && state.tweetCount == 0 {
            updateBanner(
                .layoutDriftOffer("Feed posts have not appeared yet. Switch to Full X or reload if X changed its layout.")
            )
        }
    }

    private func updateBanner(_ next: MinimalXBannerState) {
        guard bannerState != next else { return }
        bannerState = next
        onBannerChange?(next)
        onStateChange?()
    }

    private static func compileRuleList(
        in store: WKContentRuleListStore,
        identifier: String,
        json: String
    ) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { ruleList, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let ruleList {
                    continuation.resume(returning: ruleList)
                } else {
                    continuation.resume(
                        throwing: MinimalXResourceError.unreadableResource(
                            path: identifier,
                            reason: "WKContentRuleListStore returned neither a rule list nor an error."
                        )
                    )
                }
            }
        }
    }

    private static func makeInitialConfigScript(
        minimalEnabled: Bool,
        hideComposer: Bool,
        layoutCSS: String,
        opensPhotosNatively: Bool,
        opensMenusNatively: Bool = false
    ) -> String {
        let literal = jsonConfigObject(
            minimalEnabled: minimalEnabled,
            hideComposer: hideComposer,
            layoutCSS: layoutCSS
        )
        return "globalThis.__minimalXInitialConfig = \(literal); globalThis.__minimalXInitialConfig.photoViewer = \(opensPhotosNatively); globalThis.__minimalXInitialConfig.nativeMenus = \(opensMenusNatively);"
    }

    private static func jsonConfigObject(
        minimalEnabled: Bool,
        hideComposer: Bool,
        layoutCSS: String
    ) -> String {
        let object: [String: Any] = [
            "minimalEnabled": minimalEnabled,
            "hideComposer": hideComposer,
            "layoutCSS": layoutCSS,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "{\"minimalEnabled\":false,\"hideComposer\":false,\"layoutCSS\":\"\"}"
        }
        return json
    }

    private func jsonEncodeString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              var encoded = String(data: data, encoding: .utf8),
              encoded.count >= 2 else {
            return "\"native\""
        }
        encoded.removeFirst()
        encoded.removeLast()
        return encoded
    }
}

// MARK: - WKScriptMessageHandler

extension MinimalXWebEngine: WKScriptMessageHandler {
    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == Self.messageHandlerName,
              message.webView === self.webView,
              message.frameInfo.isMainFrame,
              let dictionary = message.body as? [String: Any] else {
            return
        }

        if dictionary["kind"] as? String == "textFocus" {
            webView.pageTextFocus = dictionary["editing"] as? Bool
            return
        }

        if dictionary["kind"] as? String == "contextPost" {
            let post = (dictionary["post"] as? String).flatMap(URL.init(string:))
            lastContextPostURL = post.flatMap { XPhotoViewerRequest.isPostURL($0) ? $0 : nil }
            let link = (dictionary["link"] as? String).flatMap(URL.init(string:))
            lastContextLinkURL = link.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            let photo = (dictionary["image"] as? String).flatMap(URL.init(string:))
            lastContextPhotoURL = photo.flatMap { XMediaURL.isPhoto($0) ? $0 : nil }
            return
        }

        if dictionary["kind"] as? String == "nativeMenu" {
            let id = dictionary["id"] as? String ?? ""
            if opensMenusNatively, let onNativeMenu, let request = XNativeMenuRequest.parse(dictionary) {
                onNativeMenu(request)
            } else {
                Self.logger.notice("Post menu not shown natively; the page shows its own")
                Task { await self.cancelNativeMenu(id) }
            }
            return
        }

        if dictionary["kind"] as? String == "replyInPanel" {
            guard let id = dictionary["id"] as? String, !id.isEmpty, id.count <= 100 else { return }
            let post = (dictionary["post"] as? String).flatMap(URL.init(string:)).flatMap {
                XPhotoViewerRequest.isPostURL($0) ? $0 : nil
            }
            let opened = post.map { onReplyInPanel?($0) ?? false } ?? false
            Self.logger.notice("Reply \(opened ? "opens in a new column" : "stays here", privacy: .public)")
            Task { await self.answerReply(id, opened: opened) }
            return
        }

        if dictionary["kind"] as? String == "openPostInPanel" {
            if let raw = dictionary["post"] as? String, let url = URL(string: raw), XPhotoViewerRequest.isPostURL(url) {
                onOpenURLInNewWindow?(url)
            }
            return
        }

        if dictionary["kind"] as? String == "accountNavigation" {
            guard let url = message.frameInfo.request.url, XURLPolicy.isPrimaryXWebHost(url) else { return }
            let navigation = XAccountNavigation(dictionary)
            if !hasAccountReport || navigation != accountNavigation {
                hasAccountReport = true
                accountNavigation = navigation
                onStateChange?()
            }
            return
        }

        if dictionary["kind"] as? String == "grokIcon" {
            if let icon = XNavIcon.parse(dictionary) { onGrokIcon?(icon) }
            return
        }

        if dictionary["kind"] as? String == "nativeMenuFallback" {
            let reason = (dictionary["reason"] as? String).map { String($0.prefix(40)) } ?? "-"
            Self.logger.notice("Post menu fell back to the page's own: \(reason, privacy: .public)")
            return
        }

        if dictionary["kind"] as? String == "prefetchPhoto" {
            guard options.opensPhotosNatively else { return }
            if let raw = dictionary["url"] as? String,
               let url = URL(string: raw),
               XMediaURL.isPhoto(url) {
                onPrefetchPhoto?(url)
            }
            return
        }

        if dictionary["kind"] as? String == "openPhotos" {
            guard options.opensPhotosNatively else { return }
            if let request = XPhotoViewerRequest.parse(dictionary) {
                onOpenPhotos?(request)
            } else if let href = (dictionary["href"] as? String).flatMap(URL.init(string:)),
                      XURLPolicy.classify(href) != .external, XURLPolicy.classify(href) != .blocked {
                // The page's photo did not pass the checks: open it the way X would have.
                let count = (dictionary["photos"] as? [Any])?.count ?? 0
                Self.logger.notice("Photo click not viewable natively (photos=\(count)); opening X's viewer")
                loadURL(href)
            }
            return
        }

        if let kind = dictionary["kind"] as? String, kind == "scrollEdge" {
            if let atTop = dictionary["atTop"] as? Bool, atTop != isAtTop {
                isAtTop = atTop
                onStateChange?()
            }
            return
        }

        guard let parsed = MinimalXPageState.parse(from: dictionary) else {
            return
        }
        applyPageState(parsed)
    }
}

// MARK: - WKNavigationDelegate

extension MinimalXWebEngine: WKNavigationDelegate {
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let isPopupWindow = webView !== self.webView
        let decision = XURLPolicy.decideNavigation(
            url: navigationAction.request.url,
            isMainFrame: isMainFrame,
            isPopupWindow: isPopupWindow
        )

        switch decision {
        case .allowInApp:
            if !isPopupWindow,
               isMainFrame,
               navigationAction.navigationType == .linkActivated,
               navigationAction.modifierFlags.contains(.command),
               let url = navigationAction.request.url,
               let onOpenURLInNewWindow {
                onOpenURLInNewWindow(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        case .openExternally(let url):
            onExternalOpenURL(url)
            decisionHandler(.cancel)
        case .cancel:
            decisionHandler(.cancel)
        }
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        accountNavigation = XAccountNavigation()
        hasAccountReport = false
        isAtTop = true
        self.webView.pageTextFocus = nil // a new document: unknown until its bridge reports
        clearContextTarget()
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        if !effectiveMinimalEnabled && revealGate.isArmedForNextCommit {
            revealGate.revealImmediately(reason: "minimalDisabled")
        } else {
            revealGate.handleDidCommit()
        }
        onDidCommitNavigation?()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        if case .navigationError = bannerState {
            updateBanner(.none)
        }
        onDidFinishNavigation?()
        Task { [weak self] in
            await self?.pushConfigurationToBridge()
            self?.scheduleHealthCheckIfNeeded()
        }
        if pendingReplyFocus != nil {
            Task { [weak self] in await self?.tryFocusReplyBox() }
        }
        scheduleStallWatchdog()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        finishPullRefreshIndicator()
        handleNavigationError(error)
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        guard webView === self.webView else { return }
        finishPullRefreshIndicator()
        handleNavigationError(error)
    }

    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            // Frame load interrupted by policy change (e.g. external link opened in Safari).
            return
        }
        updateBanner(.navigationError("Could not load X: \(error.localizedDescription)"))
        revealGate.revealImmediately(reason: "navigationError")
    }
}

// MARK: - WKUIDelegate

extension MinimalXWebEngine: WKUIDelegate {
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        switch XURLPolicy.decidePopup(destinationURL: navigationAction.request.url) {
        case .openInNewColumn(let url) where onOpenURLInNewWindow != nil:
            // The host opens ordinary X pages as a new column; no popup web view is created.
            onOpenURLInNewWindow?(url)
            return nil

        case .createPopupWindow, .openInNewColumn:
            if let onCreateChildWindow {
                let startCovered = XURLPolicy.isMinimalModeEligible(url: navigationAction.request.url) && isMinimalModeEnabled
                let childEngine = makeChildEngine(
                    configuration: configuration,
                    frame: NSRect(x: 0, y: 0, width: 500, height: 900),
                    startCovered: startCovered
                )
                if startCovered {
                    childEngine.beginCoveredNavigation()
                }
                onCreateChildWindow(childEngine, windowFeatures)
                return childEngine.webView
            }

            let popup = MinimalXPopupWindowController(
                configuration: configuration,
                windowFeatures: windowFeatures,
                navigationDelegate: self,
                uiDelegate: self
            ) { [weak self] closed in
                self?.popupControllers.removeAll { $0 === closed }
                self?.onStateChange?()
            }
            popupControllers.append(popup)
            if options.presentPopupWindows {
                popup.showWindow(nil)
            }
            onStateChange?()
            return popup.webView

        case .openExternally(let url):
            onExternalOpenURL(url)
            return nil

        case .cancel:
            return nil
        }
    }

    public func webViewDidClose(_ webView: WKWebView) {
        if webView === self.webView {
            onCloseRequested?()
            return
        }
        guard let popup = popupControllers.first(where: { $0.webView === webView }) else {
            return
        }
        popup.closeAndRelease()
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = XURLPolicy.dialogTitle(forFrameOrigin: frame.securityOrigin.protocol, host: frame.securityOrigin.host)
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = webView.window {
            alert.beginSheetModal(for: window) { _ in completionHandler() }
        } else {
            alert.runModal()
            completionHandler()
        }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = XURLPolicy.dialogTitle(forFrameOrigin: frame.securityOrigin.protocol, host: frame.securityOrigin.host)
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window = webView.window {
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = XURLPolicy.dialogTitle(forFrameOrigin: frame.securityOrigin.protocol, host: frame.securityOrigin.host)
        alert.informativeText = prompt
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        textField.stringValue = defaultText ?? ""
        alert.accessoryView = textField
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window = webView.window {
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn ? textField.stringValue : nil)
            }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn ? textField.stringValue : nil)
        }
    }

    public func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let window = webView.window {
            panel.beginSheetModal(for: window) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }
}
