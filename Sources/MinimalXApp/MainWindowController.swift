import AppKit
import MinimalXCore
import OSLog
import QuickLookUI
import WebKit

/// A Minimal X window: one or more 500pt X columns side by side under a transparent title bar.
///
/// Each column (`ColumnController`) owns its toolbar, banner, and web engine. The window shows as many
/// columns as fit on its screen (`visible × 500pt` wide); up to five columns scroll sideways inside it,
/// snapping to column edges. It routes menu commands to the column the user last used and saves every
/// column's page for the next launch.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, ColumnHost {
    private static let logger = Logger(subsystem: "local.minimalx.app", category: "App")
    private static let minHeight: CGFloat = 540
    /// Empty compact toolbar: makes the title bar 40pt tall so the traffic lights line up with column bars.
    private static let titlebarToolbarIdentifier = NSToolbar.Identifier("MinimalXColumnsTitlebar")

    private let preferences: MinimalXPreferences
    private let launchForcedFullX: Bool
    private let isSecondaryWindow: Bool
    private let columnsStack = NSStackView()
    private let scrollView = NSScrollView()
    private let sessionCover = SessionCover(frame: .zero)
    private var suspendedTabs: [MinimalXColumnTabs]?
    private let isPopup: Bool
    var onSessionStatus: ((MinimalXWebEngine.SessionStatus) -> Void)?
    var onSignInRequested: (() -> Void)?
    var onWindowAvailable: (() -> Void)?
    var onSignInWindowClosing: (() -> Void)?
    private let documentView = ColumnsDocumentView()
    private var snapWorkItem: DispatchWorkItem?
    private var scrollObserver: NSObjectProtocol?
    private var columns: [ColumnController] = []
    private var lastActiveIndex = 0
    private var appearanceObservation: NSKeyValueObservation?
    private var mouseDownMonitor: Any?
    private var onWindowClosed: ((MainWindowController) -> Void)?
    private var handoffActivity: NSUserActivity?
    private var lastHandoffURL: URL?

    var onMenuStateNeedsUpdate: (() -> Void)?
    var onUnreadStateDidChange: (() -> Void)?
    var onSessionCleared: (() -> Void)?
    /// A column imported a browser session; other windows should load Home again.
    var onSessionImported: ((MainWindowController) -> Void)?
    var onOpenChildEngine: ((MinimalXWebEngine, WKWindowFeatures, MainWindowController) -> Void)?
    var onOpenURLInNewWindow: ((URL, MainWindowController) -> Void)?

    var isLaunchForcedFullX: Bool { launchForcedFullX }

    var isMinimalModeEnabled: Bool {
        activeColumn?.isMinimalModeEnabled ?? (!launchForcedFullX && preferences.minimalModeEnabled)
    }

    var isHideInlineComposerEnabled: Bool {
        activeColumn?.isHideInlineComposerEnabled ?? preferences.hideInlineComposer
    }

    var isWebInspectorEnabled: Bool {
        activeColumn?.isWebInspectorEnabled ?? preferences.webInspectorEnabled
    }

    var isNotificationAlertsEnabled: Bool {
        preferences.notificationAlertsEnabled
    }

    var columnUnreadTitles: [String?] {
        columns.map(\.unreadTitleSource)
    }

    var isShowingNotificationsTab: Bool {
        activeColumn?.activeTab == .notifications && (window?.isVisible ?? false)
    }

    var currentAppearance: MinimalXAppearance { preferences.appearance }

    var isResolvedDark: Bool {
        preferences.appearance.resolveIsDark(systemIsDark: MinimalXAppearance.systemPrefersDark())
    }

    var canGoBack: Bool { activeColumn?.canGoBack ?? false }
    var canGoForward: Bool { activeColumn?.canGoForward ?? false }

    /// - Parameters:
    ///   - existingEngine: A popup engine X opened with `window.open`; shown as the only column.
    ///   - columnURLs: Pages for the columns, left to right. Empty means one column at home.
    ///   - columnTabs: Saved tabs for the columns (relaunch); when given, they replace `columnURLs`.
    init(
        preferences: MinimalXPreferences,
        launchForcedFullX: Bool,
        existingEngine: MinimalXWebEngine? = nil,
        columnURLs: [URL] = [],
        columnTabs: [MinimalXColumnTabs]? = nil,
        cascadeFrom parentWindow: NSWindow? = nil,
        restoredFrame: NSRect? = nil,
        isSecondary: Bool? = nil,
        onClose: ((MainWindowController) -> Void)? = nil
    ) {
        self.isPopup = existingEngine != nil
        self.preferences = preferences
        self.launchForcedFullX = launchForcedFullX
        self.isSecondaryWindow = isSecondary ?? (existingEngine != nil || !columnURLs.isEmpty || parentWindow != nil)
        self.onWindowClosed = onClose

        // The window shows as many restored columns as fit on its screen; the rest scroll sideways.
        let targetScreen = restoredFrame.flatMap { frame in NSScreen.screens.first { $0.visibleFrame.intersects(frame) } } ?? NSScreen.main
        let fitCount = MinimalXColumnLayout.columnsFitting(visibleWidth: targetScreen?.visibleFrame.width ?? MinimalXColumnLayout.columnWidth)
        let columnTabs = Array((columnTabs ?? columnURLs.map(MinimalXColumnTabs.init(page:)))
            .prefix(MinimalXColumnLayout.maxColumnsPerWindow))
        let columnCount = existingEngine != nil ? 1 : max(1, columnTabs.count)
        let width = MinimalXColumnLayout.windowWidth(columns: MinimalXColumnLayout.visibleColumns(count: columnCount, fitting: fitCount))
        let initialHeight = max(Self.minHeight, parentWindow?.frame.height ?? 900)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: initialHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Minimal X"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: Self.titlebarToolbarIdentifier)
        window.toolbarStyle = .unifiedCompact
        window.collectionBehavior.insert(.fullScreenNone)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        setupContentLayout(in: window)

        // Build columns before sizing so the size limits match the column count.
        if let existingEngine {
            appendColumn(ColumnController(preferences: preferences, launchForcedFullX: launchForcedFullX, host: self, existingEngine: existingEngine))
        } else {
            if columnTabs.isEmpty {
                let start: ColumnStartPage = isSecondaryWindow ? .plain(XURLPolicy.homeURL) : .mainWindowFirst(nil)
                appendColumn(ColumnController(preferences: preferences, launchForcedFullX: launchForcedFullX, host: self, startPage: start))
            } else {
                for (index, tabs) in columnTabs.enumerated() {
                    // The tab on screen loads now; the column's other saved tabs open when chosen.
                    let url = tabs.restorablePages[tabs.activeTab] ?? tabs.activeTab.rootURL
                    let start: ColumnStartPage = isSecondaryWindow ? .plain(url) : (index == 0 ? .mainWindowFirst(url) : .themed(url))
                    appendColumn(ColumnController(preferences: preferences, launchForcedFullX: launchForcedFullX, host: self, startPage: start, tabs: tabs))
                }
            }
        }
        updateSizeLimits()

        if isSecondaryWindow, let parentWindow, restoredFrame == nil {
            let parentFrame = parentWindow.frame
            var origin = NSPoint(x: parentFrame.origin.x + 28, y: parentFrame.origin.y - 28)
            if let visible = parentWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                if origin.x + width > visible.maxX {
                    origin.x = max(visible.minX, parentFrame.origin.x - 28)
                }
                origin.y = max(origin.y, visible.minY)
            }
            window.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: max(Self.minHeight, parentFrame.height)), display: false)
        } else if !isSecondaryWindow {
            window.setFrameAutosaveName("MinimalXMainWindow")
            // The autosaved frame may hold a different column count; the width always follows the columns.
            let saved = window.frame
            window.setFrame(NSRect(x: saved.origin.x, y: saved.origin.y, width: width, height: max(Self.minHeight, saved.height)), display: false)
        }
        if let restored = Self.validatedRestoredFrame(restoredFrame, width: width) {
            window.setFrame(restored, display: false)
        }

        refreshColumnChrome()
        setupAppearanceObserver(for: window)
        installMouseDownMonitor()
        observeColumnScrolling()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Accepts a saved frame only when it still overlaps a connected screen; the width follows the columns.
    private static func validatedRestoredFrame(_ frame: NSRect?, width: CGFloat) -> NSRect? {
        guard let frame, frame.width > 0, frame.height > 0 else { return nil }
        let locked = NSRect(x: frame.origin.x, y: frame.origin.y, width: width, height: max(minHeight, frame.height))
        // Require a usable visible area (not a sliver) so a window saved on a detached display is not lost.
        let onScreen = NSScreen.screens.contains { screen in
            let visible = screen.visibleFrame.intersection(locked)
            return visible.width >= 200 && visible.height >= 200
        }
        return onScreen ? locked : nil
    }

    /// Snapshot of this window and its columns for relaunch, or nil when it is not open on screen.
    func windowSnapshot() -> MinimalXWindowSnapshot? {
        guard let window, window.isVisible || window.isMiniaturized else { return nil }
        return MinimalXWindowSnapshot(columnTabs: suspendedTabs ?? columns.map(\.tabsSnapshot), frame: NSStringFromRect(window.frame))
    }

    // MARK: - Sign-in

    @objc private func signIn() { onSignInRequested?() }

    var canPresentSignIn: Bool {
        guard suspendedTabs != nil, let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.attachedSheet == nil
    }

    func suspendForSignIn() {
        guard !isPopup, suspendedTabs == nil else { return }
        suspendedTabs = columns.map(\.signInSnapshot)
        scrollView.isHidden = true
        sessionCover.setChecking(false)
        sessionCover.isHidden = false
        window?.makeFirstResponder(nil)
        clearHandoffActivity()
        for column in columns { Task { await column.pauseMedia() } }
    }

    func presentSignIn(_ view: SignInView) {
        view.present(in: sessionCover)
    }

    private func showColumns() {
        guard !sessionCover.isHidden else { return }
        sessionCover.isHidden = true
        scrollView.isHidden = false
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            scrollView.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                scrollView.animator().alphaValue = 1
            }
        }
        activeColumn?.makeWebViewFirstResponder()
    }

    /// Recreate the saved pages after login. Old web views still contain the signed-out document.
    func resumeAfterSignIn() {
        guard let tabs = suspendedTabs else { return }
        let offset = scrollOffset
        for column in columns {
            column.tearDown()
            columnsStack.removeArrangedSubview(column.view)
            column.view.removeFromSuperview()
        }
        columns.removeAll()
        resumeSessionCheck()
        for snapshot in tabs {
            let url = snapshot.restorablePages[snapshot.activeTab] ?? snapshot.activeTab.rootURL
            appendColumn(ColumnController(preferences: preferences, launchForcedFullX: launchForcedFullX,
                                          host: self, startPage: .themed(url), tabs: snapshot))
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        scrollColumns(to: offset, animated: false)
        refreshColumnChrome()
        syncAppearance()
    }

    func resumeSessionCheck() {
        suspendedTabs = nil
        sessionCover.setChecking(true)
        scrollView.isHidden = false
    }

    // MARK: - Columns

    private var activeColumn: ColumnController? {
        if let responder = window?.firstResponder as? NSView,
           let column = columns.first(where: { responder.isDescendant(of: $0.view) }) {
            return column
        }
        return columns.indices.contains(lastActiveIndex) ? columns[lastActiveIndex] : columns.first
    }

    /// Columns that fit side by side on the window's screen.
    private var columnsFittingScreen: Int {
        let visibleWidth = window?.screen?.visibleFrame.width ?? NSScreen.main?.visibleFrame.width ?? MinimalXColumnLayout.columnWidth
        return MinimalXColumnLayout.columnsFitting(visibleWidth: visibleWidth)
    }

    /// Columns shown at once; the window is exactly this many columns wide.
    private var visibleColumnCount: Int {
        MinimalXColumnLayout.visibleColumns(count: columns.count, fitting: columnsFittingScreen)
    }

    private var scrollOffset: CGFloat { scrollView.contentView.bounds.origin.x }

    var hostWindow: NSWindow? { window }
    var columnCount: Int { columns.count }
    var canAddColumn: Bool { columns.count < MinimalXColumnLayout.maxColumnsPerWindow }
    var isAnyColumnLoading: Bool { columns.contains { $0.isPageLoading } }
    var appearanceSetting: MinimalXAppearance { preferences.appearance }

    private func appendColumn(_ column: ColumnController) {
        columns.append(column)
        columnsStack.addArrangedSubview(column.view)
        column.view.heightAnchor.constraint(equalTo: columnsStack.heightAnchor).isActive = true
    }

    /// Adds a copy of `source`'s page beside it. The new column shows a spinner until its own live
    /// page is ready (the preloaded one when there is one), never a picture of the source.
    private func insertCopy(of source: ColumnController, left: Bool) {
        insertColumn(beside: source, left: left, page: XPageSection.pageForCopy(of: source.pageForCopy))
    }

    /// Adds a column showing `page` beside `source`. While columns fit on screen the window widens by
    /// one column; beyond that the window keeps its width and the new column scrolls into view.
    /// Blocked (beep) when the window already holds the maximum number of columns.
    @discardableResult
    private func insertColumn(beside source: ColumnController, left: Bool, page: URL) -> ColumnController? {
        guard canAddColumn, let window, let sourceIndex = columns.firstIndex(where: { $0 === source }) else {
            NSSound.beep()
            Self.logger.notice("Column add blocked; columns=\(self.columns.count)")
            return nil
        }
        let index = MinimalXColumnLayout.insertionIndex(copying: sourceIndex, left: left)
        let column = makeColumn(showing: page)
        let visibleBefore = visibleColumnCount
        let offsetBefore = scrollOffset
        let firstShownBefore = MinimalXColumnLayout.leadingColumnIndex(offset: offsetBefore, count: columns.count)

        columns.insert(column, at: index)
        columnsStack.insertArrangedSubview(column.view, at: index)
        column.view.heightAnchor.constraint(equalTo: columnsStack.heightAnchor).isActive = true
        updateSizeLimits()
        if visibleColumnCount > visibleBefore {
            let screenFrame = window.screen?.visibleFrame ?? .zero
            window.setFrame(MinimalXColumnLayout.frameAfterInsert(window.frame, left: left, visible: screenFrame), display: true)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        // Keep the columns that were on screen in place (an insert at or before the first shown column
        // pushes them one column right), then bring the new one fully into view.
        let pushedRight = visibleColumnCount == visibleBefore && index <= firstShownBefore && offsetBefore > 0
        let keepOffset = pushedRight ? offsetBefore + MinimalXColumnLayout.columnWidth : offsetBefore
        scrollColumns(to: keepOffset, animated: false)
        scrollColumns(
            to: MinimalXColumnLayout.revealOffset(index: index, currentOffset: keepOffset, count: columns.count, visible: visibleColumnCount),
            animated: true
        )
        lastActiveIndex = index
        column.makeWebViewFirstResponder()
        refreshColumnChrome()
        syncAppearance()
        Self.logger.notice("Column added at index \(index) (left=\(left)); columns=\(self.columns.count) visible=\(self.visibleColumnCount)")
        onMenuStateNeedsUpdate?()
        return column
    }

    /// Removes one column (never the last) and narrows the window, keeping the others in place.
    private func removeColumn(_ column: ColumnController) {
        guard columns.count > 1, let window, let index = columns.firstIndex(where: { $0 === column }) else { return }
        let visibleBefore = visibleColumnCount
        // Columns only narrow the window when none were scrolled out of view, so `index` is on screen.
        let frame = MinimalXColumnLayout.frameAfterRemoving(window.frame, index: index, count: columns.count)
        column.tearDown()
        columnsStack.removeArrangedSubview(column.view)
        column.view.removeFromSuperview()
        columns.remove(at: index)
        lastActiveIndex = MinimalXColumnLayout.focusAfterClosing(index, remaining: columns.count)
        updateSizeLimits()
        if visibleColumnCount < visibleBefore {
            window.setFrame(frame, display: true)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        scrollColumns(to: MinimalXColumnLayout.snappedOffset(scrollOffset, count: columns.count, visible: visibleColumnCount), animated: false)
        refreshColumnChrome()
        columns[lastActiveIndex].makeWebViewFirstResponder()
        Self.logger.notice("Column closed at index \(index); columns=\(self.columns.count)")
        updateHandoffActivity()
        onUnreadStateDidChange?()
        onMenuStateNeedsUpdate?()
    }

    private func updateSizeLimits() {
        guard let window else { return }
        let width = MinimalXColumnLayout.windowWidth(columns: visibleColumnCount)
        window.minSize = NSSize(width: width, height: Self.minHeight)
        window.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        window.contentMinSize = NSSize(width: width, height: Self.minHeight)
        window.contentMaxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    }

    private func refreshColumnChrome() {
        guard let window else { return }
        let titlebarHeight = window.frame.height - window.contentLayoutRect.height
        let barHeight = titlebarHeight > 20 ? titlebarHeight : 40
        let canAdd = canAddColumn
        let leading = MinimalXColumnLayout.leadingColumnIndex(offset: scrollOffset, count: columns.count)
        for (index, column) in columns.enumerated() {
            column.updateChrome(isLeading: index == leading, columnCount: columns.count, canAddColumn: canAdd, barHeight: barHeight)
        }
    }

    // MARK: - Sideways Scrolling

    private func scrollColumns(to offset: CGFloat, animated: Bool) {
        let clip = scrollView.contentView
        let target = NSPoint(x: offset, y: clip.bounds.origin.y)
        guard clip.bounds.origin.x != offset else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                clip.animator().setBoundsOrigin(target)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                    self.refreshColumnChrome()
                }
            }
        } else {
            clip.setBoundsOrigin(target)
            scrollView.reflectScrolledClipView(clip)
            refreshColumnChrome()
        }
    }

    /// Keeps the traffic-light room on whichever column is at the window's left edge, and settles
    /// on a column edge shortly after any sideways scroll stops.
    private func observeColumnScrolling() {
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshColumnChrome()
                self.snapWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let snapped = MinimalXColumnLayout.snappedOffset(self.scrollOffset, count: self.columns.count, visible: self.visibleColumnCount)
                        self.scrollColumns(to: snapped, animated: true)
                    }
                }
                self.snapWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
        }
    }

    /// Clicking anywhere in a column makes it the target of menu commands.
    private func installMouseDownMonitor() {
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, let window = self.window, event.window === window, self.sessionCover.isHidden, !self.columns.isEmpty {
                let x = self.documentView.convert(event.locationInWindow, from: nil).x
                let index = MinimalXColumnLayout.columnIndex(atX: x, count: self.columns.count)
                let column = self.columns[index]
                let changed = index != self.lastActiveIndex
                self.lastActiveIndex = index
                // A click on a column's toolbar does not move keyboard focus by itself; move it here
                // so menu shortcuts follow the column the user last clicked.
                if let responder = window.firstResponder as? NSView, !responder.isDescendant(of: column.view) {
                    window.makeFirstResponder(column.view)
                }
                if changed {
                    DispatchQueue.main.async { [weak self] in self?.onMenuStateNeedsUpdate?() }
                }
            }
            return event
        }
    }

    private func removeMouseDownMonitor() {
        if let mouseDownMonitor {
            NSEvent.removeMonitor(mouseDownMonitor)
        }
        mouseDownMonitor = nil
    }

    // MARK: - ColumnHost

    func columnRequestsCopy(_ column: ColumnController, left: Bool) {
        insertCopy(of: column, left: left)
    }

    func columnRequestsClose(_ column: ColumnController) {
        removeColumn(column)
    }

    func columnPageRequestedClose(_ column: ColumnController) {
        if columns.count > 1 {
            removeColumn(column)
        } else if isSecondaryWindow {
            window?.close()
        }
    }

    func columnDidBecomeActive(_ column: ColumnController) {
        if let index = columns.firstIndex(where: { $0 === column }) {
            lastActiveIndex = index
        }
        column.makeWebViewFirstResponder()
        updateHandoffActivity()
        onMenuStateNeedsUpdate?()
    }

    func columnStateDidChange(_ column: ColumnController) {
        guard columns.contains(where: { $0 === column }) else { return }
        if !isPopup, suspendedTabs == nil {
            if let engine = column.engine {
                let awaitingImport = column.awaitingImportedPage
                let status = awaitingImport ? .unknown : engine.sessionStatus
                if status != .unknown { onSessionStatus?(status) }
                let ready = !awaitingImport && !engine.isLoading && !engine.isContentCovered && engine.lastPageState != nil
                if status != .signedOut && (status == .signedIn || engine.bannerState != .none || ready) {
                    showColumns()
                }
            } else if column.failedToStart {
                showColumns()
            }
        }
        guard sessionCover.isHidden else { return }
        if column === activeColumn {
            updateHandoffActivity()
            onMenuStateNeedsUpdate?()
        }
    }

    func columnUnreadStateDidChange(_ column: ColumnController) {
        onUnreadStateDidChange?()
    }

    func columnThemeDidChange(_ column: ColumnController) {
        syncAppearance()
    }

    func column(_ column: ColumnController, openChildEngine engine: MinimalXWebEngine, features: WKWindowFeatures) {
        onOpenChildEngine?(engine, features, self)
    }

    /// Links opened from a page (Cmd-click, Open Link in New Window, `target=_blank`, and links to
    /// other sites) open as a new column to the right of the column they came from. With the window
    /// full, the last column (or the one before it, when the link came from the last) makes way.
    func column(_ column: ColumnController, openURLInNewWindow url: URL) {
        if canAddColumn {
            insertColumn(beside: column, left: false, page: url)
        } else {
            replaceColumn(toOpen: url, beside: column)
        }
    }

    /// Reply on a post: the post opens as a new column with its reply box focused. With 5 columns
    /// open nothing is replaced; the reply opens in the column it came from, as on X.
    func column(_ column: ColumnController, openReplyPanelFor post: URL) -> Bool {
        guard canAddColumn, let added = insertColumn(beside: column, left: false, page: post) else { return false }
        added.focusReplyBox(for: post)
        return true
    }

    /// A new column for `page`. An X page that a loaded page can show takes over the hidden,
    /// preloaded Home page (`WarmColumnPage`), so it appears without X starting up again.
    private func makeColumn(showing page: URL) -> ColumnController {
        let isDark = preferences.appearance.resolveIsDark(systemIsDark: MinimalXAppearance.systemPrefersDark())
        if !launchForcedFullX, XPageSection.opensInLoadedPage(page),
           let preloaded = WarmColumnPage.shared.take(isDark: isDark) {
            let column = ColumnController(
                preferences: preferences,
                launchForcedFullX: launchForcedFullX,
                host: self,
                existingEngine: preloaded,
                startPage: .plain(page)
            )
            column.showPreloadedPage(at: page)
            WarmColumnPage.shared.prepareSoon(from: column)
            return column
        }
        return ColumnController(preferences: preferences, launchForcedFullX: launchForcedFullX, host: self, startPage: .plain(page))
    }

    /// Closes one column and opens `page` right of `source` in a single step, so the window keeps
    /// its size and the columns on screen do not jump.
    private func replaceColumn(toOpen page: URL, beside source: ColumnController) {
        guard let sourceIndex = columns.firstIndex(where: { $0 === source }),
              let replacedIndex = MinimalXColumnLayout.columnToReplace(openingFrom: sourceIndex, count: columns.count) else {
            NSSound.beep()
            return
        }
        let replaced = columns[replacedIndex]
        replaced.tearDown()
        columnsStack.removeArrangedSubview(replaced.view)
        replaced.view.removeFromSuperview()
        columns.remove(at: replacedIndex)

        let index = (columns.firstIndex(where: { $0 === source }) ?? sourceIndex) + 1
        let column = makeColumn(showing: page)
        columns.insert(column, at: index)
        columnsStack.insertArrangedSubview(column.view, at: index)
        column.view.heightAnchor.constraint(equalTo: columnsStack.heightAnchor).isActive = true
        window?.contentView?.layoutSubtreeIfNeeded()
        scrollColumns(
            to: MinimalXColumnLayout.revealOffset(index: index, currentOffset: scrollOffset, count: columns.count, visible: visibleColumnCount),
            animated: true
        )
        lastActiveIndex = index
        column.makeWebViewFirstResponder()
        refreshColumnChrome()
        syncAppearance()
        Self.logger.notice("Column at index \(replacedIndex) replaced by a new column at \(index); columns=\(self.columns.count)")
        updateHandoffActivity()
        onUnreadStateDidChange?()
        onMenuStateNeedsUpdate?()
    }


    func columnRequestsAppearance(_ appearance: MinimalXAppearance) {
        setAppearance(appearance)
    }

    func columnRequestsToggleNotificationAlerts() {
        toggleNotificationAlerts(nil)
    }

    func columnDidClearLocalSession(_ column: ColumnController) {
        onSessionCleared?()
    }

    func columnDidImportSession(_ column: ColumnController) {
        for other in columns where other !== column {
            other.reloadAfterSessionImport()
        }
        onSessionImported?(self)
    }

    /// Loads Home again in every column after a session import elsewhere.
    func reloadColumnsAfterSessionImport() {
        for column in columns {
            column.reloadAfterSessionImport()
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: MinimalXColumnLayout.windowWidth(columns: visibleColumnCount), height: max(Self.minHeight, frameSize.height))
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        NSRect(
            x: window.frame.origin.x,
            y: newFrame.origin.y,
            width: MinimalXColumnLayout.windowWidth(columns: visibleColumnCount),
            height: max(Self.minHeight, newFrame.size.height)
        )
    }

    /// ⌘W closes the focused column while more than one is open; the red close button closes the window.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sessionCover.isHidden, columns.count > 1, NSApp.currentEvent?.type == .keyDown, let column = activeColumn {
            removeColumn(column)
            return false
        }
        return true
    }

    /// A different screen can fit more or fewer columns: resize to match and stay on that screen.
    func windowDidChangeScreen(_ notification: Notification) {
        guard let window else { return }
        updateSizeLimits()
        let width = MinimalXColumnLayout.windowWidth(columns: visibleColumnCount)
        if window.frame.width != width {
            var frame = window.frame
            frame.size.width = width
            if let visible = window.screen?.visibleFrame {
                frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - width)
            }
            window.setFrame(frame, display: true)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        scrollColumns(to: MinimalXColumnLayout.snappedOffset(scrollOffset, count: columns.count, visible: visibleColumnCount), animated: false)
        refreshColumnChrome()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateHandoffActivity()
        onWindowAvailable?()
    }

    func windowDidEndSheet(_ notification: Notification) {
        onWindowAvailable?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        onWindowAvailable?()
    }

    func windowDidResignKey(_ notification: Notification) {
        clearHandoffActivity()
    }

    func windowWillClose(_ notification: Notification) {
        onSignInWindowClosing?()
        clearHandoffActivity()
        if isSecondaryWindow {
            removeMouseDownMonitor()
            snapWorkItem?.cancel()
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
            }
            scrollObserver = nil
            columns.forEach { $0.tearDown() }
            let callback = onWindowClosed
            onWindowClosed = nil
            callback?(self)
            return
        }
        let open = columns
        Task {
            for column in open {
                await column.pauseMedia()
            }
        }
    }

    // MARK: - Menu Commands (dispatched through the responder chain to the active column)

    @objc func navigateHome(_ sender: Any?) { activeColumn?.navigateHome(sender) }
    @objc func openNotifications(_ sender: Any?) { activeColumn?.openNotifications(sender) }
    @objc func openGrok(_ sender: Any?) { activeColumn?.openGrok(sender) }
    @objc func openSearch(_ sender: Any?) { activeColumn?.openSearch(sender) }
    @objc func navigateBack(_ sender: Any?) { activeColumn?.navigateBack() }
    @objc func navigateForward(_ sender: Any?) { activeColumn?.navigateForward() }
    @objc func reloadPage(_ sender: Any?) { activeColumn?.reloadPage() }
    @objc func toggleMinimalMode(_ sender: Any?) { activeColumn?.toggleMinimalMode(sender) }
    @objc func toggleHideInlineComposer(_ sender: Any?) { activeColumn?.toggleHideInlineComposer(sender) }
    var isNativeMenusEnabled: Bool { preferences.nativeMenusEnabled }

    @objc func toggleNativeMenus(_ sender: Any?) {
        preferences.nativeMenusEnabled.toggle()
        NotificationCenter.default.post(name: .minimalXNativeMenusDidChange, object: nil)
        onMenuStateNeedsUpdate?()
    }

    @objc func toggleNotificationAlerts(_ sender: Any?) {
        preferences.notificationAlertsEnabled.toggle()
        onMenuStateNeedsUpdate?()
    }
    @objc func toggleWebInspector(_ sender: Any?) { activeColumn?.toggleWebInspector(sender) }
    @objc func openCurrentPageInSafari(_ sender: Any?) { activeColumn?.openCurrentPageInSafari(sender) }
    @objc func pasteLink(_ sender: Any?) { activeColumn?.pasteLink(sender) }
    /// ⌘V reaches the window only when the page's focus is outside any text entry (the web view passes
    /// `paste:` on): a copied X link then opens like Paste Link in New Panel.
    @objc func paste(_ sender: Any?) { activeColumn?.pasteLink(sender) }
    @objc func zoomIn(_ sender: Any?) { activeColumn?.zoomIn() }
    @objc func zoomOut(_ sender: Any?) { activeColumn?.zoomOut() }
    @objc func resetZoom(_ sender: Any?) { activeColumn?.resetZoom() }
    @objc func requestClearLocalSession(_ sender: Any?) { activeColumn?.requestClearLocalSession(sender) }
    @objc func requestImportSession(_ sender: Any?) { activeColumn?.requestImportSession(sender) }
    @objc func selectDarkAppearance(_ sender: Any?) { setAppearance(.dark) }
    @objc func selectLightAppearance(_ sender: Any?) { setAppearance(.light) }
    @objc func selectSystemAppearance(_ sender: Any?) { setAppearance(.system) }

    /// Adds a copy of the focused column to its right (⌘T).
    @objc func newColumn(_ sender: Any?) {
        guard let column = activeColumn else { return }
        insertCopy(of: column, left: false)
    }

    /// Opens a separate window showing the focused column's page, offset near this one (⌘N).
    @objc func openDuplicateWindow(_ sender: Any?) {
        onOpenURLInNewWindow?(XPageSection.pageForCopy(of: activeColumn?.currentURL), self)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if !sessionCover.isHidden {
            switch menuItem.action {
            case #selector(requestImportSession(_:)), #selector(requestClearLocalSession(_:)),
                 #selector(selectDarkAppearance(_:)), #selector(selectLightAppearance(_:)),
                 #selector(selectSystemAppearance(_:)):
                return true
            default: return false
            }
        }
        if menuItem.action == #selector(newColumn(_:)) {
            return canAddColumn
        }
        if menuItem.action == #selector(paste(_:)) {
            return activeColumn != nil && ColumnController.clipboardHasXLink
        }
        if menuItem.action == #selector(pasteLink(_:)) {
            menuItem.title = activeColumn?.pasteLinkTitle ?? "Paste Link in New Panel"
            return activeColumn != nil
        }
        return true
    }

    // MARK: - Quick Look Panel Responder

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            if let panel {
                PhotoViewer.shared.beginControl(of: panel)
            }
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            if let panel {
                PhotoViewer.shared.endControl(of: panel)
            }
        }
    }

    func setAppearance(_ next: MinimalXAppearance) {
        preferences.appearance = next
        NSApp.appearance = next.nsAppearance()
        syncAppearance()
        onMenuStateNeedsUpdate?()
        let resolvedDark = isResolvedDark
        for column in columns {
            Task { await column.applyAppearanceChange(resolvedDark: resolvedDark) }
        }
    }

    // MARK: - Layout & Appearance

    private func setupContentLayout(in window: NSWindow) {
        // Keep translatesAutoresizingMaskIntoConstraints = true on the content view so Auto Layout
        // never fights the window's column-locked width.
        let rootView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        rootView.autoresizingMask = [.width, .height]
        columnsStack.orientation = .horizontal
        columnsStack.spacing = 0
        columnsStack.alignment = .top
        columnsStack.distribution = .fill
        columnsStack.translatesAutoresizingMaskIntoConstraints = false

        // Columns live in a sideways-only scroll view. A sideways swipe anywhere moves between columns:
        // the toolbar row and scroller pass it up directly, and pages hand it over (`MinimalXWebView`).
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        // Columns draw their own toolbars under the transparent title bar; do not inset below it.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .none
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(columnsStack)
        scrollView.documentView = documentView
        rootView.addSubview(scrollView)
        window.contentView = rootView
        sessionCover.frame = rootView.bounds
        sessionCover.signInButton.target = self
        sessionCover.signInButton.action = #selector(signIn)
        sessionCover.isHidden = isPopup
        rootView.addSubview(sessionCover)

        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: rootView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            documentView.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: clip.topAnchor),
            documentView.heightAnchor.constraint(equalTo: clip.heightAnchor),

            columnsStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            columnsStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            columnsStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            columnsStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
        ])
    }

    private func setupAppearanceObserver(for window: NSWindow) {
        syncAppearance()
        appearanceObservation = window.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncAppearance()
                if self.preferences.appearance == .system {
                    let resolvedDark = self.isResolvedDark
                    for column in self.columns {
                        await column.applySystemAppearanceChange(resolvedDark: resolvedDark)
                    }
                }
            }
        }
    }

    private func updateHandoffActivity() {
        guard sessionCover.isHidden, window?.isKeyWindow == true,
              let url = XHandoffPolicy.handoffURL(for: activeColumn?.currentURL) else {
            clearHandoffActivity()
            return
        }
        if url == lastHandoffURL, handoffActivity != nil {
            return
        }
        clearHandoffActivity()
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = url
        activity.title = activeColumn?.engine?.webView.title ?? "Minimal X"
        activity.isEligibleForHandoff = true
        activity.becomeCurrent()
        handoffActivity = activity
        lastHandoffURL = url
    }

    private func clearHandoffActivity() {
        handoffActivity?.invalidate()
        handoffActivity = nil
        lastHandoffURL = nil
    }

    private func syncAppearance() {
        guard let window else { return }
        let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fallback: NSColor = isDark ? .black : .white
        window.backgroundColor = activeColumn?.pageThemeColor ?? fallback
        for column in columns {
            column.syncAppearance(isDark: isDark, canvasColor: column.pageThemeColor ?? fallback)
        }
    }
}

/// Holds the row of columns inside the sideways scroll view; top-left origin like the window content.
final class ColumnsDocumentView: NSView {
    override var isFlipped: Bool { true }
}
