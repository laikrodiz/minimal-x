import AppKit
import MinimalXCore
import OSLog
import WebKit

/// The window that lays out columns and routes window-level actions.
@MainActor
protocol ColumnHost: AnyObject {
    var hostWindow: NSWindow? { get }
    var columnCount: Int { get }
    var canAddColumn: Bool { get }
    var appearanceSetting: MinimalXAppearance { get }
    func columnRequestsCopy(_ column: ColumnController, left: Bool)
    func columnRequestsClose(_ column: ColumnController)
    func columnPageRequestedClose(_ column: ColumnController)
    func columnDidBecomeActive(_ column: ColumnController)
    func columnStateDidChange(_ column: ColumnController)
    func columnUnreadStateDidChange(_ column: ColumnController)
    func columnThemeDidChange(_ column: ColumnController)
    func column(_ column: ColumnController, openChildEngine engine: MinimalXWebEngine, features: WKWindowFeatures)
    func column(_ column: ColumnController, openURLInNewWindow url: URL)
    /// Opens `post` as a new column for a reply and returns true; false when no column can be added
    /// (the reply then opens in `column`, as on X).
    func column(_ column: ColumnController, openReplyPanelFor post: URL) -> Bool
    func columnRequestsAppearance(_ appearance: MinimalXAppearance)
    func columnRequestsToggleNotificationAlerts()
    func columnDidClearLocalSession(_ column: ColumnController)
    func columnDidImportSession(_ column: ColumnController)
}

/// How a column's first page loads.
enum ColumnStartPage {
    /// The main window's first column: home with dark-cookie seeding and the one-time V1 migration,
    /// or a restored page with dark-cookie seeding.
    case mainWindowFirst(URL?)
    /// A restored main-window column: seeds the dark cookie when missing, then loads the page.
    case themed(URL)
    /// A secondary window or a new copy: loads the page directly.
    case plain(URL)
}

/// One 500pt X column: its own toolbar, banner, progress hairline, pull-to-refresh ring, and web engine.
@MainActor
final class ColumnController: NSObject {
    private static let logger = Logger(subsystem: "local.minimalx.app", category: "App")
    /// Room for the window's close, minimize, and zoom buttons at the left of the first column's bar.
    static let trafficLightInset: CGFloat = 76
    private static let barSideInset: CGFloat = 8

    private let accountMenu = AccountMenu()
    let view = ColumnContainerView()
    private let barView = ColumnBarView()
    private let bannerView = MinimalXBannerView()
    private let webContainer = NSView()
    private let progressHairlineView = ProgressHairlineView()
    private let pullIndicatorView = PullToRefreshIndicatorView()
    private let errorPlaceholder = NSTextField(wrappingLabelWithString: "")
    private let divider = NSBox()

    private var leadingInsetConstraint: NSLayoutConstraint?
    private var barHeightConstraint: NSLayoutConstraint?
    private var accountButton: BarIconButton!
    private var closeButton: BarIconButton!
    private var addColumnButton: BarIconButton!
    private var moreButton: BarIconButton!
    private let pageSwitcher = PageSwitcherView()

    private let preferences: MinimalXPreferences
    private let launchForcedFullX: Bool
    private weak var host: ColumnHost?
    private var startPage: ColumnStartPage?
    private var isTornDown = false
    private var lastLoggedNavigationSignature = ""
    private var lastLoggedBadge: String?
    private var nativeMenusObserver: NSObjectProtocol?
    private var contextMenuLinkURL: URL?
    private var contextMenuPhotoURL: URL?
    /// Keep a tab's last page when X redirects it to sign-in.
    private var readingPages: [XPageSection: URL] = [:]
    /// Set after a session import until Home reports whether X accepted it.
    private var importCheckDeadline: Date?
    private var documentBeforeImport: String?

    /// A page from the previous session can still report changes while Home reloads.
    var awaitingImportedPage: Bool {
        guard let documentBeforeImport else { return false }
        return engine?.lastPageState?.documentID == documentBeforeImport
    }

    // Tabs: switching shows an already-live page, so it never reloads and each tab keeps its scroll
    // position and history. Home is this column's own page. Notifications and Search are the app's
    // shared pages (`SharedTabPages`), borrowed while this column shows them.
    private var tabEngines: [XPageSection: MinimalXWebEngine] = [:]
    /// Pages restored from the last run for tabs that are not opened yet.
    private var pendingTabPages: [XPageSection: URL]
    private var startingTabs: Set<XPageSection> = []
    private(set) var activeTab: XPageSection
    private let sharedPages = SharedTabPages.shared
    /// The preloaded page this column took over is still moving to its page through X's router.
    private var isMovingPreloadedPage = false
    /// Shown over the column while the page on screen is not ready (`isWaiting`).
    private let loadingSpinner = NSProgressIndicator()
    private var spinnerShowGeneration = 0

    /// The engine of the tab on screen.
    var engine: MinimalXWebEngine? { tabEngines[activeTab] }
    /// A post this column was opened for, to reply to: its reply box gets the focus once the page
    /// shows it (kept here until the column's engine exists).
    private var pendingReplyPost: URL?

    init(
        preferences: MinimalXPreferences,
        launchForcedFullX: Bool,
        host: ColumnHost,
        existingEngine: MinimalXWebEngine? = nil,
        startPage: ColumnStartPage? = nil,
        tabs: MinimalXColumnTabs? = nil
    ) {
        self.preferences = preferences
        self.launchForcedFullX = launchForcedFullX
        self.host = host
        self.startPage = startPage
        let startURL = startPage.flatMap(Self.url(of:))
        let restored = tabs?.restorablePages ?? [:]
        let active = tabs?.activeTab ?? (existingEngine != nil ? .home : XPageSection.tab(for: startURL))
        self.activeTab = active
        self.readingPages = restored
        self.readingPages[active] = startURL ?? active.rootURL
        self.pendingTabPages = restored.filter { $0.key != active }
        super.init()
        buildViews()
        wireBannerActions()
        nativeMenusObserver = NotificationCenter.default.addObserver(
            forName: .minimalXNativeMenusDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for tabEngine in self.allEngines {
                    tabEngine.setOpensMenusNatively(self.preferences.nativeMenusEnabled)
                }
            }
        }
        if let existingEngine {
            attachEngine(existingEngine, tab: active)
        } else if SharedTabPages.isShared(active), let shared = sharedPages.take(active, for: self) {
            attachEngine(shared, tab: active)
        } else {
            startEngine(for: active, initial: true)
        }
    }

    private static func url(of startPage: ColumnStartPage) -> URL? {
        switch startPage {
        case .mainWindowFirst(let url): return url
        case .themed(let url), .plain(let url): return url
        }
    }

    // MARK: - State

    var currentURL: URL? { engine?.currentURL }
    var failedToStart: Bool { !errorPlaceholder.isHidden }

    /// Page to copy into a new column: the page on screen.
    var pageForCopy: URL {
        if let url = engine?.currentURL { return url }
        if activeTab == XPageSection.tab(for: startPage.flatMap(Self.url(of:))),
           let url = startPage.flatMap(Self.url(of:)) {
            return url
        }
        return pendingTabPages[activeTab] ?? activeTab.rootURL
    }

    /// Tabs to save for relaunch: the tab on screen and the page each opened (or restored) tab is on.
    var tabsSnapshot: MinimalXColumnTabs {
        var pages = pendingTabPages
        for (tab, tabEngine) in tabEngines {
            if let url = tabEngine.currentURL { pages[tab] = url }
        }
        pages[activeTab] = pageForCopy
        return MinimalXColumnTabs(active: activeTab, pages: pages)
    }

    var signInSnapshot: MinimalXColumnTabs {
        var pages = tabsSnapshot.restorablePages
        for (tab, engine) in tabEngines where XPageSection.needsRootReload(engine.currentURL) {
            pages[tab] = readingPages[tab] ?? tab.rootURL
        }
        return MinimalXColumnTabs(active: activeTab, pages: pages)
    }

    var isMinimalModeEnabled: Bool {
        engine?.isMinimalModeEnabled ?? (!launchForcedFullX && preferences.minimalModeEnabled)
    }

    var isHideInlineComposerEnabled: Bool {
        engine?.hideInlineComposer ?? preferences.hideInlineComposer
    }

    var isWebInspectorEnabled: Bool {
        engine?.webView.isInspectable ?? preferences.webInspectorEnabled
    }

    var canGoBack: Bool { engine?.canGoBack ?? false }
    var canGoForward: Bool { engine?.canGoForward ?? false }
    var pageThemeColor: NSColor? { engine?.pageThemeColor }

    private var isResolvedDark: Bool {
        preferences.appearance.resolveIsDark(systemIsDark: MinimalXAppearance.systemPrefersDark())
    }

    private var allEngines: [MinimalXWebEngine] { Array(tabEngines.values) }

    private func isOnScreen(_ candidate: MinimalXWebEngine) -> Bool {
        tabEngines[activeTab] === candidate
    }

    /// A page stays out of sight until it is ready: behind its loading cover, or (for a preloaded page
    /// this column took over) until X's router has shown the page this column asked for.
    private func isWaiting(_ candidate: MinimalXWebEngine) -> Bool {
        candidate.isContentCovered || (isMovingPreloadedPage && tabEngines[.home] === candidate)
    }

    /// The page on screen is still loading or not ready to show.
    var isPageLoading: Bool {
        guard let engine else { return !isTornDown }
        return engine.isLoading || isWaiting(engine)
    }

    private func pageAlpha(_ candidate: MinimalXWebEngine) -> CGFloat {
        isWaiting(candidate) ? 0 : 1
    }

    /// Shows the spinner while the page on screen is not ready (after a short delay, so a page that is
    /// ready at once never flashes it), and hides it when the page appears.
    private func updateLoadingSpinner() {
        let waiting: Bool
        if isTornDown || !errorPlaceholder.isHidden {
            waiting = false
        } else if let engine {
            waiting = isWaiting(engine)
        } else {
            waiting = true
        }
        spinnerShowGeneration += 1
        guard waiting else {
            loadingSpinner.stopAnimation(nil)
            return
        }
        guard loadingSpinner.isHidden else { return }
        let generation = spinnerShowGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.spinnerDelay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.spinnerShowGeneration == generation else { return }
                self.loadingSpinner.startAnimation(nil)
            }
        }
    }

    private static let spinnerDelay: TimeInterval = 0.3

    // MARK: - Chrome Updates From the Window

    /// Updates position-dependent chrome: traffic-light room, divider, close button, and the add button.
    func updateChrome(isLeading: Bool, columnCount: Int, canAddColumn: Bool, barHeight: CGFloat) {
        leadingInsetConstraint?.constant = isLeading ? Self.trafficLightInset : Self.barSideInset
        barHeightConstraint?.constant = barHeight
        divider.isHidden = isLeading
        closeButton.isHidden = columnCount <= 1
        addColumnButton.isEnabled = canAddColumn
        addColumnButton.toolTip = canAddColumn
            ? "New Column (⌘T) — ⌥-click to add it on the left"
            : "This window has the most columns it can hold (\(MinimalXColumnLayout.maxColumnsPerWindow))"
    }

    func syncAppearance(isDark: Bool, canvasColor: NSColor) {
        // The bar sits on the page's own background, so its icons follow how bright that page
        // actually is (X can show a light page while the app is Dark), not just the app setting.
        let pageIsDark = Self.isDarkColor(canvasColor) ?? isDark
        let wanted: NSAppearance.Name = pageIsDark ? .darkAqua : .aqua
        if view.appearance?.name != wanted {
            view.appearance = NSAppearance(named: wanted)
        }
        for tabEngine in allEngines {
            tabEngine.applyAppearance(isDark: isDark, themeColor: canvasColor)
        }
    }

    /// True for a dark color, false for a light one, nil when it cannot be measured.
    static func isDarkColor(_ color: NSColor) -> Bool? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance < 0.5
    }

    /// Gives this column keyboard focus: its web page, or the column itself while the page is starting.
    func makeWebViewFirstResponder() {
        view.window?.makeFirstResponder(engine?.webView ?? view)
    }

    func tearDown() {
        isTornDown = true
        if let nativeMenusObserver {
            NotificationCenter.default.removeObserver(nativeMenusObserver)
            self.nativeMenusObserver = nil
        }
        // Shared pages outlive the column; only its own Home page closes.
        sharedPages.columnWillClose(self)
        if let home = tabEngines[.home] {
            home.tearDown()
            home.webView.removeFromSuperview()
        }
        tabEngines.removeAll()
    }

    func pauseMedia() async {
        for tabEngine in allEngines {
            await tabEngine.pauseAllMedia()
        }
    }

    // MARK: - Tabs

    /// Shows a tab. Choosing the tab already on screen runs its own action instead: Home scrolls to the
    /// top or refreshes (Smart Home); Notifications and Search return to their list.
    func selectTab(_ tab: XPageSection) {
        noteActive()
        guard tab != activeTab else {
            switch tab {
            case .home:
                engine?.smartHome()
            case .grok:
                // Back to a new chat (from a conversation) through X's router.
                Task { [weak self] in await self?.engine?.showLoadedPage(XURLPolicy.grokURL) }
            case .notifications:
                Task { [weak self] in await self?.engine?.openNotifications() }
            case .search:
                Task { [weak self] in await self?.engine?.openSearch() }
            }
            return
        }

        let previous = engine
        let hadFocus = previous.map { isFirstResponderInside($0.webView) } ?? false
        activeTab = tab
        Self.logger.notice("Tab switched to \(tab.rawValue, privacy: .public)")

        var next: MinimalXWebEngine?
        if SharedTabPages.isShared(tab) {
            if let shared = sharedPages.take(tab, for: self) {
                if tabEngines[tab] !== shared { attachEngine(shared, tab: tab) }
                next = shared
            } else if sharedPages.isCreating(tab) {
                sharedPages.wait(for: tab, column: self)
            } else {
                startEngine(for: tab, initial: false)
            }
        } else if let home = tabEngines[.home] {
            next = home
        } else {
            startEngine(for: .home, initial: false)
        }

        // A page not started yet fades in from its loading curtain when X is ready.
        crossFade(to: next, from: previous)
        if hadFocus { view.window?.makeFirstResponder(next?.webView ?? view) }
        if tab == .notifications, let next,
           NotificationsRefreshPolicy.shouldRefreshOnShow(
               lastLoadedAt: sharedPages.lastLoaded(.notifications),
               now: Date(),
               url: next.currentURL
           ) {
            reloadTab(.notifications, engine: next)
        }
        refreshVisibleChrome()
    }

    /// Another column took a shared page this column held. If it was on screen, show Home instead.
    func sharedPageWasTaken(_ tab: XPageSection) {
        guard tabEngines[tab] != nil else { return }
        tabEngines[tab] = nil
        guard activeTab == tab else { return }
        activeTab = .home
        if let home = tabEngines[.home] {
            home.webView.isHidden = false
            home.webView.layer?.zPosition = 1
            home.webView.alphaValue = pageAlpha(home)
        } else {
            startEngine(for: .home, initial: false)
        }
        updateLoadingSpinner()
        refreshVisibleChrome()
    }

    /// A shared page this column was waiting for has started in another column: take it and show it.
    func sharedPageBecameAvailable(_ tab: XPageSection) {
        guard activeTab == tab, let shared = sharedPages.take(tab, for: self) else { return }
        attachEngine(shared, tab: tab)
        crossFade(to: shared, from: nil)
        refreshVisibleChrome()
    }

    /// Starts a shared page hidden in this column, ready for the first time any column chooses its tab.
    func preloadSharedTab(_ tab: XPageSection) {
        guard SharedTabPages.isShared(tab), !isTornDown, tabEngines[tab] == nil,
              sharedPages.engine(for: tab) == nil, !sharedPages.isCreating(tab) else { return }
        startEngine(for: tab, initial: false)
    }

    private func isFirstResponderInside(_ candidate: NSView) -> Bool {
        guard let responder = view.window?.firstResponder as? NSView else { return false }
        return responder === candidate || responder.isDescendant(of: candidate)
    }

    /// Fades the incoming tab's page in over the outgoing one, then hides the outgoing page so WebKit
    /// throttles it. A page still behind its loading curtain stays transparent until it reveals.
    private func crossFade(to next: MinimalXWebEngine?, from previous: MinimalXWebEngine?) {
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && view.window != nil
        let incoming = next?.webView
        let outgoing = previous?.webView
        let incomingAlpha: CGFloat = next.map(pageAlpha) ?? 0
        updateLoadingSpinner()

        incoming?.layer?.zPosition = 1
        outgoing?.layer?.zPosition = 0
        incoming?.isHidden = false
        guard animate else {
            incoming?.alphaValue = incomingAlpha
            outgoing?.isHidden = true
            return
        }
        incoming?.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            incoming?.animator().alphaValue = incomingAlpha
        }, completionHandler: { [weak self, weak previous] in
            MainActor.assumeIsolated {
                // Skip when the page came back on screen, or a shared page moved to another column.
                guard let self, let previous, !self.isOnScreen(previous),
                      previous.webView.superview === self.webContainer else { return }
                previous.webView.isHidden = true
                previous.webView.alphaValue = self.pageAlpha(previous)
            }
        })
    }

    /// Reloads a tab's page in place: shared pages through `SharedTabPages` (which notes when, for the
    /// Notifications refresh rule), Home directly.
    private func reloadTab(_ tab: XPageSection, engine tabEngine: MinimalXWebEngine) {
        if SharedTabPages.isShared(tab), sharedPages.engine(for: tab) === tabEngine {
            sharedPages.reload(tab)
        } else if XPageSection.needsRootReload(tabEngine.currentURL) {
            tabEngine.loadURL(tab.rootURL)
        } else {
            tabEngine.refreshFeed()
        }
    }

    /// Brings the banner, loading hairline, pull ring, theme, switcher, and menus in line with the tab on screen.
    private func refreshVisibleChrome() {
        syncAccountButton()
        guard let engine else {
            bannerView.apply(state: .none)
            progressHairlineView.update(progress: 0.1, isLoading: true)
            pullIndicatorView.update(state: .idle, isRefreshing: false)
            syncPageSwitcher()
            host?.columnStateDidChange(self)
            return
        }
        bannerView.apply(state: engine.bannerState)
        updateHairline(for: engine)
        pullIndicatorView.update(state: .idle, isRefreshing: engine.isPullRefreshing)
        syncPageSwitcher()
        host?.columnThemeDidChange(self)
        host?.columnStateDidChange(self)
    }

    private func updateHairline(for tabEngine: MinimalXWebEngine) {
        let hairlineActive = tabEngine.isLoading || tabEngine.isContentCovered
        let hairlineProgress = (tabEngine.isContentCovered && !tabEngine.isLoading)
            ? max(0.9, tabEngine.estimatedProgress)
            : tabEngine.estimatedProgress
        progressHairlineView.update(progress: hairlineProgress, isLoading: hairlineActive)
    }

    // MARK: - Commands

    @objc func navigateHome(_ sender: Any?) {
        selectTab(.home)
    }

    @objc func openNotifications(_ sender: Any?) {
        selectTab(.notifications)
    }

    @objc func openGrok(_ sender: Any?) {
        selectTab(.grok)
    }

    @objc func openSearch(_ sender: Any?) {
        selectTab(.search)
    }

    @objc func addColumnCopy(_ sender: Any?) {
        noteActive()
        let left = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
        host?.columnRequestsCopy(self, left: left)
    }

    @objc func closeColumn(_ sender: Any?) {
        host?.columnRequestsClose(self)
    }

    private func accountLinks(_ page: MinimalXWebEngine) -> XAccountNavigation {
        // Compact Grok has no account button. Use this column’s signed-in Home page
        // only when the shared tab has never reported an identity of its own.
        if activeTab != .home, !page.hasAccountReport, page.sessionStatus == .signedIn,
           let home = tabEngines[.home], home.sessionStatus == .signedIn, !awaitingImportedPage {
            return home.accountNavigation
        }
        return page.accountNavigation
    }

    @objc private func showAccountMenu(_ sender: Any?) {
        guard let engine else { return }
        noteActive()
        let menu = AccountMenu.make(
            for: accountLinks(engine), target: self,
            action: #selector(openAccountItem(_:)), logOutAction: #selector(requestLogOut(_:))
        )
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: accountButton.bounds.height + 4), in: accountButton)
    }

    @objc private func openAccountItem(_ item: NSMenuItem) {
        guard let page = item.representedObject as? URL else { return }
        // Shared tabs belong to all columns. Open account pages in this column's own tab.
        if activeTab != .home {
            if tabEngines[.home] == nil {
                pendingTabPages[.home] = page
                selectTab(.home)
                return
            }
            selectTab(.home)
        }
        guard let home = tabEngines[.home] else { return }
        Task { await home.openAccountPage(page) }
    }

    @objc func showMoreMenu(_ sender: Any?) {
        noteActive()
        let menu = makeActionsMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }

    func navigateBack() { engine?.goBack() }
    func navigateForward() { engine?.goForward() }
    func reloadPage() {
        guard let engine else { return }
        reloadTab(activeTab, engine: engine)
    }

    @objc func toggleMinimalMode(_ sender: Any?) {
        noteActive()
        let next = !isMinimalModeEnabled
        preferences.minimalModeEnabled = next
        for tabEngine in allEngines { tabEngine.setMinimalModeEnabled(next) }
        stateChanged()
    }

    @objc func toggleHideInlineComposer(_ sender: Any?) {
        noteActive()
        let next = !isHideInlineComposerEnabled
        preferences.hideInlineComposer = next
        for tabEngine in allEngines { tabEngine.setHideInlineComposer(next) }
        stateChanged()
    }

    @objc func toggleWebInspector(_ sender: Any?) {
        let next = !isWebInspectorEnabled
        preferences.webInspectorEnabled = next
        for tabEngine in allEngines { tabEngine.webView.isInspectable = next }
        stateChanged()
    }

    @objc func openCurrentPageInSafari(_ sender: Any?) {
        LinkRouter.openOutside(engine?.currentURL ?? XURLPolicy.homeURL)
    }

    /// Where Paste Link opens: a new column, or this one when the window has no room for another.
    var pasteLinkTitle: String {
        host?.canAddColumn == false ? "Paste Link in This Panel" : "Paste Link in New Panel"
    }

    /// Opens the X link on the clipboard (copied in Telegram, Mail…) as a new column, or in this column
    /// when the window already has the most columns. Links to other sites never open; a `t.co` link
    /// opens only when it leads to X.
    @objc func pasteLink(_ sender: Any?) {
        switch XURLPolicy.pastedLink(in: Self.clipboardText()) {
        case .page(let page):
            openPastedPage(page)
        case .shortLink(let link):
            showNote("Checking the t.co link…")
            Task { @MainActor [weak self] in
                let destination = await LinkRouter.destination(ofShortLink: link)
                guard let self else { return }
                if let destination, let page = XURLPolicy.xPage(for: destination) {
                    self.closeNote()
                    self.openPastedPage(page)
                } else {
                    self.showNote(destination == nil ? "Couldn’t check the t.co link" : "That link doesn’t lead to X")
                }
            }
        case nil:
            showNote("No X link on the clipboard")
        }
    }

    /// Whether the clipboard holds an X link (or a t.co link that may lead to X), for ⌘V outside text.
    static var clipboardHasXLink: Bool { XURLPolicy.pastedLink(in: clipboardText()) != nil }

    private static func clipboardText() -> String {
        let pasteboard = NSPasteboard.general
        return [pasteboard.string(forType: .URL), pasteboard.string(forType: .string)]
            .compactMap { $0 }
            .joined(separator: "\n")
    }

    private func openPastedPage(_ page: URL) {
        guard host?.canAddColumn == false else {
            host?.column(self, openURLInNewWindow: page)
            return
        }
        // Here, on this column's own Home page: Notifications and Search are shared with other columns.
        noteActive()
        if activeTab != .home { selectTab(.home) }
        Self.logger.notice("Pasted link opens in this column")
        Task { @MainActor [weak self] in
            // A column that never showed Home starts that page now: wait for it (up to 10 s).
            for _ in 0..<100 {
                guard let self else { return }
                if let home = self.tabEngines[.home] {
                    await home.showLoadedPage(page)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private var notePopover: NSPopover?
    private var noteCloseWork: DispatchWorkItem?

    /// A short message under the ••• button that goes away by itself.
    private func showNote(_ text: String) {
        closeNote()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.translatesAutoresizingMaskIntoConstraints = false
        let content = NSViewController()
        content.view = NSView()
        content.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.view.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: content.view.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: content.view.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: content.view.bottomAnchor, constant: -10),
        ])
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = content
        popover.show(relativeTo: moreButton.bounds, of: moreButton, preferredEdge: .maxY)
        notePopover = popover
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.closeNote() }
        }
        noteCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func closeNote() {
        noteCloseWork?.cancel()
        noteCloseWork = nil
        notePopover?.close()
        notePopover = nil
    }

    @objc func shareCurrentPage(_ sender: Any?) {
        guard let target = XSharePolicy.shareablePage(for: engine?.currentURL) else { return }
        let picker = NSSharingServicePicker(items: [target.url])
        picker.show(relativeTo: moreButton.bounds, of: moreButton, preferredEdge: .maxY)
    }

    /// The link under the last right-click: an X page opens as a new column, anything else in the browser.
    @objc private func openContextLink(_ sender: Any?) {
        guard let link = contextMenuLinkURL else { return }
        if let page = XURLPolicy.xPage(for: link) {
            host?.column(self, openURLInNewWindow: page)
        } else if XURLPolicy.isOutboundShortener(link) {
            LinkRouter.openFromX(link) { [weak self] page in
                guard let self else { return }
                self.host?.column(self, openURLInNewWindow: page)
            }
        } else {
            LinkRouter.openOutside(link)
        }
    }

    @objc private func saveContextPhoto(_ sender: Any?) {
        guard let photo = contextMenuPhotoURL else { return }
        Task { @MainActor [weak self] in
            let saved = await PhotoViewer.shared.saveToDownloads(photo)
            self?.showNote(saved == nil ? "Couldn’t save the image" : "Saved to Downloads")
        }
    }

    /// Right-click is about what is under the pointer: WebKit's browser items (Reload, Back, Open in
    /// New Window, Download…, Share) make way for the app's Open Link and Save Image. Text, spelling,
    /// Look Up, Translate, video items and anything WebKit adds later stay as they are. Sharing a post
    /// lives in its Share menu, and sharing the page in the column's ••• menu.
    private func populateContextMenu(_ menu: NSMenu, event: NSEvent, engine: MinimalXWebEngine) {
        let link = engine.lastContextLinkURL
        let photo = engine.lastContextPhotoURL
        contextMenuLinkURL = link
        contextMenuPhotoURL = photo

        let original = menu.items
        let rows = XContextMenuPolicy.rows(
            for: original.map { $0.isSeparatorItem ? .separator : .item($0.identifier?.rawValue) },
            canOpenLink: link != nil,
            canSaveImage: photo != nil,
            showsInspector: isWebInspectorEnabled
        )
        menu.removeAllItems()
        for row in rows {
            switch row {
            case .webKit(let index):
                menu.addItem(original[index])
            case .separator:
                menu.addItem(.separator())
            case .openLink:
                let opensInColumn = link.flatMap(XURLPolicy.xPage(for:)) != nil
                let title = opensInColumn ? "Open Link in New Column" : "Open Link in Browser"
                let item = NSMenuItem(title: title, action: #selector(openContextLink(_:)), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            case .saveImage:
                let item = NSMenuItem(title: "Save Image to Downloads", action: #selector(saveContextPhoto(_:)), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }

    }

    @objc private func selectDarkAppearance(_ sender: Any?) { host?.columnRequestsAppearance(.dark) }
    @objc private func selectLightAppearance(_ sender: Any?) { host?.columnRequestsAppearance(.light) }
    @objc private func selectSystemAppearance(_ sender: Any?) { host?.columnRequestsAppearance(.system) }
    @objc private func toggleNotificationAlerts(_ sender: Any?) {
        noteActive()
        host?.columnRequestsToggleNotificationAlerts()
    }

    /// Zoom applies to the whole column, so every tab matches.
    private func setZoom(_ zoom: CGFloat) {
        for tabEngine in allEngines { tabEngine.webView.pageZoom = zoom }
    }

    func zoomIn() {
        guard let webView = engine?.webView else { return }
        setZoom(min(2.0, webView.pageZoom + 0.1))
    }

    func zoomOut() {
        guard let webView = engine?.webView else { return }
        setZoom(max(0.7, webView.pageZoom - 0.1))
    }

    func resetZoom() {
        setZoom(1.0)
    }

    @objc private func requestLogOut(_ sender: Any?) {
        confirmClearLocalSession(keepingGoogleSignIn: true)
    }

    @objc func requestClearLocalSession(_ sender: Any?) {
        confirmClearLocalSession(keepingGoogleSignIn: false)
    }

    private func confirmClearLocalSession(keepingGoogleSignIn: Bool) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = keepingGoogleSignIn ? "Log Out of Minimal X?" : "Clear Local Session?"
        alert.informativeText = keepingGoogleSignIn
            ? "This signs you out of X in all Minimal X windows. Google may stay signed in. To remove Google data too, choose Session → Clear Local Session."
            : "This removes all website data in Minimal X, including saved Google sign-ins. It does not sign you out on other devices."
        alert.addButton(withTitle: keepingGoogleSignIn ? "Log Out" : "Clear Local Session")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let current = self.engine else { return }
                // The shared pages were signed in with the data being cleared: close them (columns
                // showing them fall back to Home); they start again at their root when next chosen.
                self.sharedPages.reset()
                WarmColumnPage.shared.reset()
                self.pendingTabPages.removeAll()
                await current.clearLocalSession(
                    reloadAfterClear: false, reseedDarkCookie: self.isResolvedDark,
                    preservingGoogleSignIn: keepingGoogleSignIn
                )
                self.host?.columnDidClearLocalSession(self)
            }
        }
    }

    // MARK: - Session Import

    /// Asks for what the user copied from a browser signed in to X, and makes it this Mac's X session.
    /// Text already on the clipboard is filled in when it holds a session.
    @objc func requestImportSession(_ sender: Any?) {
        let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
        var prefill = ""
        if case .success = XSessionImport.parse(clipboard) {
            prefill = clipboard
        }
        presentImportSheet(text: prefill, error: nil)
    }

    private func presentImportSheet(text: String, error: String?) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Import Session from Browser"
        alert.informativeText = """
        1. Sign in to x.com in Chrome, Safari or Firefox (passkeys work there).
        2. Open the developer tools (⌥⌘I; in Safari first turn on Settings ▸ Advanced ▸ Show features for web developers) and choose Network.
        3. Reload x.com, right-click the first x.com request and choose Copy as cURL (Firefox: Copy Value ▸ Copy as cURL).
        4. Paste it below.

        A Cookie header, or just the auth_token value from Application (Safari: Storage) ▸ Cookies ▸ x.com, works too.

        The session stays shared with that browser: signing out there signs Minimal X out as well.
        """
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open x.com in Browser")

        let width: CGFloat = 400
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = text

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        if let error {
            let label = NSTextField(wrappingLabelWithString: error)
            label.textColor = .systemRed
            label.font = NSFont.systemFont(ofSize: 11)
            label.preferredMaxLayoutWidth = width
            stack.addArrangedSubview(label)
        }
        stack.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: width),
            scroll.heightAnchor.constraint(equalToConstant: 110),
        ])
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = textView

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                let pasted = textView.string
                switch XSessionImport.parse(pasted) {
                case .success(let cookies):
                    self.importSession(cookies)
                case .failure(let failure):
                    // The sheet is still closing; show it again on the next turn.
                    DispatchQueue.main.async {
                        self.presentImportSheet(text: pasted, error: failure.message)
                    }
                }
            case .alertThirdButtonReturn:
                NSWorkspace.shared.open(XURLPolicy.homeURL)
            default:
                break
            }
        }
    }

    private func importSession(_ cookies: [XImportedCookie]) {
        // Pages that loaded signed out are closed; they start again signed in when next chosen.
        sharedPages.reset()
        WarmColumnPage.shared.reset()
        pendingTabPages.removeAll()
        if activeTab != .home {
            selectTab(.home)
        }
        guard let home = tabEngines[.home] else { return }
        importCheckDeadline = Date().addingTimeInterval(30)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await home.importSession(cookies, resolvedDark: self.isResolvedDark)
            self.host?.columnDidImportSession(self)
        }
    }

    /// After an import, tells the user if Home comes back signed out (X did not accept the session).
    private func checkImportedSessionIfNeeded(_ engine: MinimalXWebEngine) {
        guard let deadline = importCheckDeadline, engine === tabEngines[.home],
              let state = engine.lastPageState, !engine.isLoading else { return }
        if Date() > deadline || state.hasLoggedInMarker {
            importCheckDeadline = nil
            return
        }
        guard engine.isSignedOutOrSigningIn, let window = view.window, window.attachedSheet == nil else { return }
        importCheckDeadline = nil
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "X Did Not Accept This Session"
        alert.informativeText = "The copied session may have expired, been signed out in the browser, or been copied incompletely. Copy it again from a browser where x.com is open and signed in."
        alert.addButton(withTitle: "Try Again…")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            DispatchQueue.main.async { self?.presentImportSheet(text: "", error: nil) }
        }
    }

    /// Another column imported a session: load Home again so this column is signed in too.
    func reloadAfterSessionImport() {
        // Shared tabs were closed by the importing column, which brings this column back to Home.
        pendingTabPages.removeAll()
        guard let home = tabEngines[.home] else { return }
        documentBeforeImport = home.lastPageState?.documentID
        accountMenu.update(accountButton, avatar: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await home.loadHomeEnsuringThemeCookie(resolvedDark: self.isResolvedDark)
        }
    }

    /// Writes X's theme cookie for a user Appearance change and reloads every tab of this column.
    func applyAppearanceChange(resolvedDark: Bool) async {
        for tabEngine in allEngines {
            await tabEngine.updateAppearanceCookieAndReload(resolvedDark: resolvedDark)
        }
    }

    /// Updates X's theme cookie quietly after an OS theme change in System mode.
    func applySystemAppearanceChange(resolvedDark: Bool) async {
        await engine?.updateAppearanceCookieOnly(resolvedDark: resolvedDark)
    }

    private func noteActive() {
        host?.columnDidBecomeActive(self)
    }

    private func stateChanged() {
        host?.columnStateDidChange(self)
    }

    // MARK: - Engine

    /// Creates and loads a tab's engine. The column's first tab loads its start page (with the
    /// main window's theme-cookie handling); later tabs load their restored page or root.
    private func startEngine(for tab: XPageSection, initial: Bool) {
        guard !startingTabs.contains(tab) else { return }
        startingTabs.insert(tab)
        let isShared = SharedTabPages.isShared(tab)
        if isShared { sharedPages.beginCreating(tab) }
        let initialMinimal = !launchForcedFullX && preferences.minimalModeEnabled
        let options = engineOptions()
        let zoom = engine?.webView.pageZoom
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.startingTabs.remove(tab) }
            do {
                let created = try await MinimalXWebEngine.make(
                    frame: self.webContainer.bounds,
                    websiteDataStore: .default(),
                    options: options,
                    onExternalOpenURL: LinkRouter.openOutside
                )
                // The column may have closed while its engine was starting.
                guard !self.isTornDown else {
                    if isShared { self.sharedPages.creationFailed(tab) }
                    created.tearDown()
                    return
                }
                if let zoom { created.webView.pageZoom = zoom }
                let hadFocus = self.view.window?.firstResponder === self.view && self.activeTab == tab
                self.attachEngine(created, tab: tab)
                if isShared { self.sharedPages.register(created, for: tab, holder: self) }
                if hadFocus {
                    self.view.window?.makeFirstResponder(created.webView)
                }
                Self.logger.notice(
                    "MinimalX engine started (tab=\(tab.rawValue, privacy: .public), minimal=\(initialMinimal), forcedFullX=\(self.launchForcedFullX), appearance=\(self.preferences.appearance.rawValue, privacy: .public), bundle=\(Bundle.main.bundleIdentifier ?? "none", privacy: .public))"
                )
                if initial {
                    await self.loadStartPage(on: created)
                } else {
                    let page = self.pendingTabPages.removeValue(forKey: tab) ?? tab.rootURL
                    await created.loadURLEnsuringThemeCookie(page, resolvedDark: self.isResolvedDark)
                }
            } catch {
                if isShared { self.sharedPages.creationFailed(tab) }
                Self.logger.error("Failed to start MinimalX engine: \(error.localizedDescription, privacy: .public)")
                self.errorPlaceholder.stringValue = "Minimal X could not start: \(error.localizedDescription)"
                self.errorPlaceholder.isHidden = false
                self.updateLoadingSpinner()
                self.bannerView.apply(state: .resourceWarning(error.localizedDescription))
                self.host?.columnStateDidChange(self)
            }
        }
    }

    /// Settings for a new page in this column: the column's Minimal / Full X and composer choices.
    private func engineOptions() -> MinimalXEngineOptions {
        let initialMinimal = !launchForcedFullX && preferences.minimalModeEnabled
        return MinimalXEngineOptions(
            initialMinimalModeEnabled: isMinimalModeEnabledForNewTab(default: initialMinimal),
            initialHideInlineComposer: engine?.hideInlineComposer ?? preferences.hideInlineComposer,
            healthCheckDelaySeconds: 8.0,
            isInspectable: preferences.webInspectorEnabled,
            presentPopupWindows: true,
            autoRestoreMinimalAfterLogin: !launchForcedFullX,
            opensPhotosNatively: true,
            opensMenusNatively: preferences.nativeMenusEnabled
        )
    }

    var isDarkAppearance: Bool { isResolvedDark }

    /// Starts a hidden Home page for the next new column (`WarmColumnPage`), out of any window.
    func makePreloadedPage() async -> MinimalXWebEngine? {
        guard !isTornDown else { return nil }
        do {
            let created = try await MinimalXWebEngine.make(
                frame: webContainer.bounds,
                websiteDataStore: .default(),
                options: engineOptions(),
                onExternalOpenURL: LinkRouter.openOutside
            )
            await created.loadHomeEnsuringThemeCookie(resolvedDark: isResolvedDark)
            return created
        } catch {
            Self.logger.error("Preloaded page could not start: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Shows `page` in the preloaded page this column just took over: Home as it is, any other X page
    /// through X's router. The page follows this column's current Minimal and composer settings.
    /// Focuses the reply box of `post` once this column's page shows it.
    func focusReplyBox(for post: URL) {
        if let engine {
            engine.focusReplyBox(forPost: post)
        } else {
            pendingReplyPost = post
        }
    }

    func showPreloadedPage(at page: URL) {
        guard let engine else { return }
        let minimal = !launchForcedFullX && preferences.minimalModeEnabled
        if engine.isMinimalModeEnabled != minimal { engine.setMinimalModeEnabled(minimal) }
        if engine.hideInlineComposer != preferences.hideInlineComposer {
            engine.setHideInlineComposer(preferences.hideInlineComposer)
        }
        engine.webView.isInspectable = preferences.webInspectorEnabled
        guard !XURLPolicy.isHomeFeed(url: page) else { return }
        // Keep the Home page out of sight while it moves, so the column goes from its spinner
        // straight to the page it asked for.
        isMovingPreloadedPage = true
        engine.webView.alphaValue = 0
        updateLoadingSpinner()
        Task { [weak self, weak engine] in
            await engine?.showLoadedPage(page)
            guard let self else { return }
            self.isMovingPreloadedPage = false
            if let engine { self.showPageIfReady(engine) }
        }
    }

    /// A new tab follows the column's current Minimal / Full X choice.
    private func isMinimalModeEnabledForNewTab(default fallback: Bool) -> Bool {
        engine?.isMinimalModeEnabled ?? fallback
    }

    private func loadStartPage(on created: MinimalXWebEngine) async {
        switch startPage ?? .mainWindowFirst(nil) {
        case .plain(let url):
            await created.loadURLEnsuringThemeCookie(url, resolvedDark: isResolvedDark)
        case .themed(let url):
            await created.loadURLEnsuringThemeCookie(url, resolvedDark: isResolvedDark)
        case .mainWindowFirst(let url):
            if let url, url != XURLPolicy.homeURL {
                // Main window restored from the previous run at a non-home page.
                await created.loadURLEnsuringThemeCookie(url, resolvedDark: isResolvedDark)
            } else if !preferences.didSeedV1DarkCookie && isResolvedDark {
                // One-time V0 -> V1 migration so an existing V0 light-mode session starts dark on first V1 launch.
                preferences.didSeedV1DarkCookie = true
                await created.updateAppearanceCookieOnly(resolvedDark: true)
                created.loadHome()
            } else {
                await created.loadHomeEnsuringThemeCookie(resolvedDark: isResolvedDark)
            }
        }
    }

    private func attachEngine(_ created: MinimalXWebEngine, tab: XPageSection) {
        tabEngines[tab] = created
        errorPlaceholder.isHidden = true

        let webView = created.webView
        if webView.superview != nil {
            // A shared page moving here from another column (or from storage after its column closed).
            webView.removeFromSuperview()
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.alphaValue = pageAlpha(created)
        webView.isHidden = !isOnScreen(created)
        created.applyAppearance(isDark: isResolvedDark, themeColor: created.pageThemeColor)
        webContainer.addSubview(webView, positioned: .below, relativeTo: pullIndicatorView)
        webView.layer?.zPosition = isOnScreen(created) ? 1 : 0
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            webView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
        ])

        // Every callback names its engine: only the tab on screen drives the column's chrome.
        created.onRevealChange = { [weak self, weak created] covered, reason in
            guard let self, let created else { return }
            self.handleRevealChange(of: created, covered: covered, reason: reason)
        }
        created.onPostLoginStateRestored = { [weak self] minimal, hideComposer in
            guard let self else { return }
            self.preferences.minimalModeEnabled = minimal
            self.preferences.hideInlineComposer = hideComposer
            self.stateChanged()
        }
        created.onCreateChildWindow = { [weak self] childEngine, features in
            guard let self else { return }
            self.host?.column(self, openChildEngine: childEngine, features: features)
        }
        created.onOpenURLInNewWindow = { [weak self] url in
            guard let self else { return }
            self.host?.column(self, openURLInNewWindow: url)
        }
        created.onReplyInPanel = { [weak self] post in
            guard let self, let host = self.host else { return false }
            return host.column(self, openReplyPanelFor: post)
        }
        if tab == activeTab, let post = pendingReplyPost {
            pendingReplyPost = nil
            created.focusReplyBox(forPost: post)
        }
        // Other sites open in the browser; a t.co link that leads back to X opens as a column here.
        created.onExternalOpenURL = { [weak self] url in
            LinkRouter.openFromX(url) { page in
                guard let self else { return }
                self.host?.column(self, openURLInNewWindow: page)
            }
        }
        created.onCloseRequested = { [weak self] in
            guard let self else { return }
            self.host?.columnPageRequestedClose(self)
        }
        created.onOpenPhotos = { [weak self, weak created] request in
            guard let self, let created, self.isOnScreen(created) else { return }
            self.presentPhotoViewer(request, from: created)
        }
        created.onPrefetchPhoto = { [weak self, weak created] url in
            guard let self, let created, self.isOnScreen(created) else { return }
            PhotoViewer.shared.prefetch(previewURL: url)
        }
        created.onGrokIcon = { icon in GrokIconStore.shared.update(icon) }
        // A preloaded page may have started before View > Native Post Menus changed.
        created.setOpensMenusNatively(preferences.nativeMenusEnabled)
        created.onNativeMenu = { [weak self, weak created] request in
            guard let created else { return }
            guard let self, self.isOnScreen(created) else {
                Task { await created.cancelNativeMenu(request.id) }
                return
            }
            self.showNativeMenu(request, from: created)
        }
        webView.onWillOpenContextMenu = { [weak self, weak created] menu, event in
            guard let self, let created else { return }
            self.populateContextMenu(menu, event: event, engine: created)
        }
        created.onBannerChange = { [weak self, weak created] state in
            guard let self, let created, self.isOnScreen(created) else { return }
            self.bannerView.apply(state: state)
            self.host?.columnStateDidChange(self)
        }
        created.onThemeColorChange = { [weak self, weak created] _ in
            guard let self, let created, self.isOnScreen(created) else { return }
            self.host?.columnThemeDidChange(self)
        }
        created.onPullVisualStateChange = { [weak self, weak created] visual, isRefreshing in
            guard let self, let created, self.isOnScreen(created) else { return }
            self.pullIndicatorView.update(state: visual, isRefreshing: isRefreshing)
        }
        created.onStateChange = { [weak self, weak created] in
            guard let self, let created, !self.isTornDown else { return }
            // Hidden tabs still update the unread badge (it reads every tab's title).
            self.syncPageSwitcher()
            if created.sessionStatus == .signedIn, let url = created.currentURL {
                self.readingPages[tab] = url
            }
            self.checkImportedSessionIfNeeded(created)
            guard self.isOnScreen(created) else { return }
            self.syncAccountButton()
            self.host?.columnStateDidChange(self)
            self.updateHairline(for: created)
            self.logNavigationStateIfNeeded(for: created)
        }

        if launchForcedFullX && tabEngines.count == 1 {
            bannerView.apply(state: .resourceWarning("Option key held at launch — started in Full X mode."))
        } else if isOnScreen(created) {
            bannerView.apply(state: created.bannerState)
        }
        if isOnScreen(created) {
            refreshVisibleChrome()
            updateLoadingSpinner()
        }
    }

    /// Shows X's ⋯ or Repost menu (hidden in the page) as a native menu under its button, then picks
    /// the chosen item on X's menu or closes it.
    private func showNativeMenu(_ request: XNativeMenuRequest, from tabEngine: MinimalXWebEngine) {
        noteActive()
        Task { @MainActor [weak tabEngine] in
            guard let tabEngine, await tabEngine.beginNativeMenu(request.id) else { return }
            let picker = NativeMenuPicker()
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, entry) in request.items.enumerated() {
                let item = NSMenuItem(title: entry.title, action: #selector(NativeMenuPicker.pick(_:)), keyEquivalent: "")
                item.target = picker
                item.tag = index
                item.isEnabled = entry.isEnabled
                if let symbol = entry.symbolName {
                    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                }
                menu.addItem(item)
            }
            // The post's Share menu is where everything for sending the post lives.
            if request.isShareMenu, let post = request.postURL {
                menu.addItem(.separator())
                let item = NSMenuItem(title: "Open Post in Safari", action: #selector(NativeMenuPicker.pickOwn(_:)), keyEquivalent: "")
                item.target = picker
                item.image = NSImage(systemSymbolName: "safari", accessibilityDescription: nil)
                item.representedObject = post
                menu.addItem(item)
            }
            let webView = tabEngine.webView
            let zoom = webView.pageZoom
            let anchor = request.anchor
            let left = request.alignsRight ? anchor.maxX * zoom - menu.size.width : anchor.minX * zoom
            let below = anchor.maxY * zoom + 4
            let point = NSPoint(
                x: max(0, left),
                y: webView.isFlipped ? below : webView.bounds.height - below
            )
            let picked = menu.popUp(positioning: nil, at: point, in: webView)
            if picked, picker.choice == nil, picker.ownURL == nil {
                // The item's action may arrive a moment after the menu closes.
                await Task.yield()
            }
            await tabEngine.finishNativeMenu(request.id, choice: picker.choice)
            // X's item has been clicked (its "Copied" note shows); the link itself goes on the Mac
            // clipboard here, since X's web copy does not get there from a native menu.
            if let link = request.linkToCopy(forChoice: picker.choice) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(link.absoluteString, forType: .string)
                pasteboard.setString(link.absoluteString, forType: .URL)
            }
            if let own = picker.ownURL {
                LinkRouter.openOutside(own)
            }
        }
    }

    private func presentPhotoViewer(_ request: XPhotoViewerRequest, from tabEngine: MinimalXWebEngine) {
        PhotoViewer.shared.show(request)
    }

    private func handleRevealChange(of tabEngine: MinimalXWebEngine, covered: Bool, reason: String) {
        let webView = tabEngine.webView
        if covered {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                webView.animator().alphaValue = 0
            }
            webView.alphaValue = 0
            if isOnScreen(tabEngine) { updateLoadingSpinner() }
            return
        }

        // The first signed-in feed in any column preloads the shared Grok, Alerts and Search pages.
        if tabEngines[.home] === tabEngine, XPageSection.of(tabEngine.currentURL) == .home {
            sharedPages.preloadSharedTabsIfNeeded(from: self)
            WarmColumnPage.shared.prepareSoon(from: self)
        }
        if isOnScreen(tabEngine) {
            logNavigationStateIfNeeded(for: tabEngine, forceWhenCoveredTransitions: true)
            let pageState = tabEngine.lastPageState
            Self.logger.notice(
                "Reveal reason=\(reason, privacy: .public) minimalActive=\(pageState?.minimalActive ?? false) composerHidden=\(pageState?.composerHidden ?? false) postBtn=\(pageState?.composerIncludesPostButton ?? false) tweets=\(pageState?.tweetCount ?? 0)"
            )
        }
        showPageIfReady(tabEngine)
    }

    /// Fades a page in once it is ready, and settles the spinner.
    private func showPageIfReady(_ tabEngine: MinimalXWebEngine) {
        let webView = tabEngine.webView
        let onScreen = isOnScreen(tabEngine)
        if onScreen { updateLoadingSpinner() }
        guard !isWaiting(tabEngine), webView.alphaValue < 1 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !onScreen {
            webView.alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                webView.animator().alphaValue = 1
            }
        }
    }

    private func logNavigationStateIfNeeded(for engine: MinimalXWebEngine, forceWhenCoveredTransitions: Bool = false) {
        guard let pageState = engine.lastPageState, (!engine.isLoading || forceWhenCoveredTransitions) else {
            return
        }
        let host = engine.currentURL?.host ?? "none"
        let title = engine.webView.title ?? ""
        let signature = "\(activeTab.rawValue)|\(host)|\(pageState.pathname)|\(title)|\(pageState.minimalActive)|\(pageState.reason.rawValue)|\(pageState.composerHidden)|\(pageState.composerIncludesPostButton)|\(pageState.composerStopReason)"
        guard signature != lastLoggedNavigationSignature else { return }
        lastLoggedNavigationSignature = signature
        let winFrame = NSStringFromRect(view.window?.frame ?? .zero)
        let columns = self.host?.columnCount ?? 1
        Self.logger.notice(
            "Loaded tab=\(self.activeTab.rawValue, privacy: .public) host=\(host, privacy: .public) path=\(pageState.pathname, privacy: .private) title=\(title, privacy: .private) minimalActive=\(pageState.minimalActive) reason=\(pageState.reason.rawValue, privacy: .public) composerHidden=\(pageState.composerHidden) postBtn=\(pageState.composerIncludesPostButton) stop=\(pageState.composerStopReason, privacy: .public) depth=\(pageState.composerDepth) windowFrame=\(winFrame, privacy: .public) columns=\(columns)"
        )
    }

    // MARK: - Views

    private func buildViews() {
        view.translatesAutoresizingMaskIntoConstraints = false
        barView.translatesAutoresizingMaskIntoConstraints = false
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.translatesAutoresizingMaskIntoConstraints = false
        progressHairlineView.translatesAutoresizingMaskIntoConstraints = false
        pullIndicatorView.translatesAutoresizingMaskIntoConstraints = false
        errorPlaceholder.translatesAutoresizingMaskIntoConstraints = false

        errorPlaceholder.alignment = .center
        errorPlaceholder.textColor = .secondaryLabelColor
        errorPlaceholder.font = NSFont.systemFont(ofSize: 13)
        errorPlaceholder.isHidden = true

        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = .separatorColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .regular
        loadingSpinner.isDisplayedWhenStopped = false
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        loadingSpinner.wantsLayer = true
        loadingSpinner.layer?.zPosition = 3
        loadingSpinner.setAccessibilityLabel("Loading")

        webContainer.addSubview(errorPlaceholder)
        webContainer.addSubview(pullIndicatorView)
        webContainer.addSubview(progressHairlineView)
        webContainer.addSubview(loadingSpinner)
        view.addSubview(barView)
        view.addSubview(bannerView)
        view.addSubview(webContainer)
        view.addSubview(divider)

        closeButton = makeBarButton(symbol: "xmark", tooltip: "Close Column (⌘W)", action: #selector(closeColumn(_:)), pointSize: 11, weight: .semibold)
        closeButton.isDestructive = true
        accountButton = makeBarButton(symbol: "person.crop.circle", tooltip: "Account menu", action: #selector(showAccountMenu(_:)), pointSize: 17)
        addColumnButton = makeBarButton(symbol: "rectangle.portrait.badge.plus", tooltip: "New Column (⌘T)", action: #selector(addColumnCopy(_:)))
        moreButton = makeBarButton(symbol: "ellipsis", tooltip: "More", action: #selector(showMoreMenu(_:)))
        pageSwitcher.onSelect = { [weak self] section in
            self?.selectTab(section)
        }

        let leftStack = NSStackView(views: [closeButton, accountButton])
        let rightStack = NSStackView(views: [addColumnButton, moreButton])
        for stack in [leftStack, rightStack] {
            stack.orientation = .horizontal
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            barView.addSubview(stack)
        }
        barView.addSubview(pageSwitcher)

        let leading = leftStack.leadingAnchor.constraint(equalTo: barView.leadingAnchor, constant: Self.barSideInset)
        let barHeight = barView.heightAnchor.constraint(equalToConstant: 40)
        leadingInsetConstraint = leading
        barHeightConstraint = barHeight
        // Centered on the column so every column's switcher lines up; it gives way (never overlaps)
        // when the first column's traffic-light inset crowds the left group.
        let switcherCenter = pageSwitcher.centerXAnchor.constraint(equalTo: barView.centerXAnchor)
        switcherCenter.priority = .defaultHigh

        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: MinimalXColumnLayout.columnWidth),

            barView.topAnchor.constraint(equalTo: view.topAnchor),
            barView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barHeight,
            leading,
            leftStack.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: barView.trailingAnchor, constant: -Self.barSideInset),
            rightStack.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            switcherCenter,
            pageSwitcher.centerYAnchor.constraint(equalTo: barView.centerYAnchor),
            pageSwitcher.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 8),
            rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: pageSwitcher.trailingAnchor, constant: 8),

            bannerView.topAnchor.constraint(equalTo: barView.bottomAnchor),
            bannerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bannerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            webContainer.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            webContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            divider.topAnchor.constraint(equalTo: view.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            progressHairlineView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            progressHairlineView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            progressHairlineView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            progressHairlineView.heightAnchor.constraint(equalToConstant: 2),

            pullIndicatorView.centerXAnchor.constraint(equalTo: webContainer.centerXAnchor),
            pullIndicatorView.topAnchor.constraint(equalTo: webContainer.topAnchor, constant: 10),
            pullIndicatorView.widthAnchor.constraint(equalToConstant: 28),
            pullIndicatorView.heightAnchor.constraint(equalToConstant: 28),

            loadingSpinner.centerXAnchor.constraint(equalTo: webContainer.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: webContainer.centerYAnchor),

            errorPlaceholder.centerXAnchor.constraint(equalTo: webContainer.centerXAnchor),
            errorPlaceholder.centerYAnchor.constraint(equalTo: webContainer.centerYAnchor),
            errorPlaceholder.leadingAnchor.constraint(greaterThanOrEqualTo: webContainer.leadingAnchor, constant: 24),
            errorPlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: webContainer.trailingAnchor, constant: -24),
        ])
        syncAccountButton()
        updateLoadingSpinner()
    }

    private func makeBarButton(
        symbol: String,
        tooltip: String,
        action: Selector,
        pointSize: CGFloat = 14,
        weight: NSFont.Weight = .regular
    ) -> BarIconButton {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(config)
        let button = BarIconButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.restingTint = .secondaryLabelColor
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 24),
        ])
        return button
    }

    private func syncAccountButton() {
        accountButton.isEnabled = engine != nil
        // Keep the picture while a new document is waiting for its account controls.
        // A confirmed removal, sign-out or import must clear the previous identity.
        guard let engine else { return }
        if awaitingImportedPage || engine.sessionStatus == .signedOut {
            accountMenu.update(accountButton, avatar: nil)
        } else if engine.hasAccountReport {
            let account = engine.accountNavigation
            accountMenu.update(accountButton, avatar: account.avatar, profile: account.profile)
        }
    }

    /// Page title used for X's unread count (preferring this column's Home tab). Only X's own pages
    /// count: another site's title such as "(3) Inbox" is not an X unread count.
    var unreadTitleSource: String? {
        for candidate in [tabEngines[.home], engine] {
            if let candidate, XURLPolicy.isXPage(candidate.currentURL) {
                return candidate.webView.title
            }
        }
        return nil
    }

    /// Marks the tab on screen and X's unread count (from the Home page's title, else the page on screen).
    private func syncPageSwitcher() {
        let title = unreadTitleSource
        let badge = XPageTitle.unreadBadgeText(fromTitle: title)
        if badge != lastLoggedBadge {
            Self.logger.notice("Unread badge \(badge ?? "none", privacy: .public)")
            lastLoggedBadge = badge
        }
        pageSwitcher.update(current: activeTab, unreadBadge: badge)
        host?.columnUnreadStateDidChange(self)
    }

    private func wireBannerActions() {
        bannerView.onSwitchToFullX = { [weak self] in
            guard let self else { return }
            self.preferences.minimalModeEnabled = false
            self.engine?.setMinimalModeEnabled(false)
            self.stateChanged()
        }
        bannerView.onReload = { [weak self] in
            self?.engine?.refreshFeed()
        }
        bannerView.onOpenInSafari = { [weak self] in
            self?.openCurrentPageInSafari(nil)
        }
        bannerView.onDismiss = { [weak self] in
            guard let self else { return }
            self.engine?.dismissBanner()
            self.bannerView.apply(state: .none)
        }
    }

    /// Built fresh on each open so checkmarks always match this column and the app.
    private func makeActionsMenu() -> NSMenu {
        let menu = NSMenu(title: "Actions")

        let pasteItem = NSMenuItem(title: pasteLinkTitle, action: #selector(pasteLink(_:)), keyEquivalent: "V")
        pasteItem.keyEquivalentModifierMask = [.command, .shift]
        pasteItem.target = self
        menu.addItem(pasteItem)

        let safariItem = NSMenuItem(title: "Open Current Page in Safari", action: #selector(openCurrentPageInSafari(_:)), keyEquivalent: "")
        safariItem.target = self
        menu.addItem(safariItem)

        let shareItem = NSMenuItem(title: "Share…", action: #selector(shareCurrentPage(_:)), keyEquivalent: "")
        shareItem.target = self
        shareItem.isEnabled = XSharePolicy.shareablePage(for: engine?.currentURL) != nil
        menu.addItem(shareItem)

        menu.addItem(.separator())

        let composerItem = NSMenuItem(title: "Hide Composer", action: #selector(toggleHideInlineComposer(_:)), keyEquivalent: "")
        composerItem.target = self
        composerItem.state = isHideInlineComposerEnabled ? .on : .off
        menu.addItem(composerItem)

        let alertsItem = NSMenuItem(title: "Notification Alerts", action: #selector(toggleNotificationAlerts(_:)), keyEquivalent: "")
        alertsItem.target = self
        alertsItem.state = preferences.notificationAlertsEnabled ? .on : .off
        menu.addItem(alertsItem)

        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appearanceMenu = NSMenu(title: "Appearance")
        let current = host?.appearanceSetting ?? preferences.appearance
        let entries: [(MinimalXAppearance, String, Selector)] = [
            (.dark, "Dark", #selector(selectDarkAppearance(_:))),
            (.light, "Light", #selector(selectLightAppearance(_:))),
            (.system, "Use System Setting", #selector(selectSystemAppearance(_:))),
        ]
        for (option, title, action) in entries {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = option == current ? .on : .off
            appearanceMenu.addItem(item)
        }
        appearanceItem.submenu = appearanceMenu
        menu.addItem(appearanceItem)

        menu.addItem(.separator())

        let inspectorItem = NSMenuItem(title: "Enable Web Inspector", action: #selector(toggleWebInspector(_:)), keyEquivalent: "")
        inspectorItem.target = self
        inspectorItem.state = isWebInspectorEnabled ? .on : .off
        menu.addItem(inspectorItem)

        menu.addItem(.separator())

        let importItem = NSMenuItem(title: "Import Session from Browser…", action: #selector(requestImportSession(_:)), keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)

        let clearItem = NSMenuItem(title: "Clear Local Session…", action: #selector(requestClearLocalSession(_:)), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
        return menu
    }
}

/// Root view of one column. Accepts focus so a new column is the menu target before its page loads.
final class ColumnContainerView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

/// A column's toolbar strip. Dragging its empty space moves the window, like a title bar.
final class ColumnBarView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 {
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}

/// Remembers which item of a native post menu was picked.
@MainActor
private final class NativeMenuPicker: NSObject {
    private(set) var choice: Int?

    /// An app item (not one of X's): X's menu just closes, and the app acts on this URL.
    private(set) var ownURL: URL?

    @objc func pick(_ sender: NSMenuItem) {
        choice = sender.tag
    }

    @objc func pickOwn(_ sender: NSMenuItem) {
        ownURL = sender.representedObject as? URL
    }
}
