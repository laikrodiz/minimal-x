import AppKit
import MinimalXCore
import WebKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = MinimalXPreferences()
    private let menuBuilder = MainMenuBuilder()
    private let notificationManager = NotificationManager()
    private var mainWindowController: MainWindowController?
    private var secondaryWindowControllers: [MainWindowController] = []
    private var keyWindowObserver: NSObjectProtocol?
    private var sessionStatus: MinimalXWebEngine.SessionStatus = .unknown
    private var signInView: SignInView?
    private var readerWindows: [MainWindowController] {
        [mainWindowController].compactMap { $0 } + secondaryWindowControllers
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Apply saved appearance (default: Dark) before creating any windows to prevent a light flash.
        NSApp.appearance = preferences.appearance.nsAppearance()
        configureNotificationManager()

        let optionHeldAtLaunch = NSEvent.modifierFlags.contains(.option)
        // Reopen every window from the previous run: the first snapshot drives the main window.
        let savedWindows = preferences.windowSession
        let mainSnapshot = savedWindows.first
        let controller = MainWindowController(
            preferences: preferences,
            launchForcedFullX: optionHeldAtLaunch,
            columnURLs: mainSnapshot?.restorableColumnURLs ?? [],
            columnTabs: mainSnapshot?.restorableColumnTabs,
            restoredFrame: mainSnapshot.map { NSRectFromString($0.frame) },
            isSecondary: false
        )
        mainWindowController = controller
        configureWindowController(controller)

        NSApp.mainMenu = menuBuilder.buildMainMenu()
        menuBuilder.syncState(from: controller)

        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      let activeController = NSApp.keyWindow?.windowController as? MainWindowController else {
                    return
                }
                self.menuBuilder.syncState(from: activeController)
            }
        }

        controller.showWindow(nil)
        for snapshot in savedWindows.dropFirst() {
            presentSecondaryWindow(
                existingEngine: nil,
                columnURLs: snapshot.restorableColumnURLs,
                columnTabs: snapshot.restorableColumnTabs,
                cascadeFrom: controller,
                restoredFrame: NSRectFromString(snapshot.frame),
                makeKey: false
            )
        }
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        checkForSavedSession(in: .default())
    }

    /// Start sign-in without waiting for a signed-out Home page. Only X can confirm an existing session.
    func checkForSavedSession(in store: WKWebsiteDataStore) {
        store.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, self.sessionStatus == .unknown, let main = self.mainWindowController else { return }
            let hasSession = cookies.contains {
                $0.name == "auth_token" && ($0.domain == ".x.com" || $0.domain == "x.com")
            }
            if !hasSession { self.updateSession(.signedOut, from: main) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        PhotoViewer.shared.clearCacheAndClose()
        guard mainWindowController != nil else { return }
        saveWindowSession()
    }

    /// Saves every open window (main first) so the next launch reopens them at the same pages and frames.
    private func saveWindowSession() {
        preferences.windowSession = readerWindows.compactMap { $0.windowSnapshot() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
            mainWindowController?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func configureNotificationManager() {
        notificationManager.onOpenNotifications = { [weak self] in
            self?.openNotificationsFromAlert()
        }
        notificationManager.isNotificationsTabVisibleInFrontWindow = { [weak self] in
            guard let self else { return false }
            let front = (NSApp.keyWindow?.windowController as? MainWindowController) ?? self.mainWindowController
            return front?.isShowingNotificationsTab == true
        }
        notificationManager.start()
    }

    private func openNotificationsFromAlert() {
        let target = (NSApp.keyWindow?.windowController as? MainWindowController)
            ?? mainWindowController
            ?? secondaryWindowControllers.first
        guard let target else { return }
        target.showWindow(nil)
        target.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        target.openNotifications(nil)
    }

    private func syncNotificationsAndDockBadge() {
        guard sessionStatus != .signedOut else { return }
        let titles = readerWindows.flatMap(\.columnUnreadTitles)
        notificationManager.updateUnread(
            titles: titles,
            alertsEnabled: preferences.notificationAlertsEnabled
        )
    }

    private func updateSession(_ status: MinimalXWebEngine.SessionStatus, from source: MainWindowController) {
        guard status != sessionStatus, sessionStatus != .signedOut else { return }
        sessionStatus = status
        guard status == .signedOut else { return }
        for controller in readerWindows { controller.suspendForSignIn() }
        notificationManager.resetSession()
        PhotoViewer.shared.clearCacheAndClose()
        presentSignInIfNeeded(from: source)
    }

    private func presentSignInIfNeeded(from source: MainWindowController) {
        guard sessionStatus == .signedOut else { return }
        if let window = signInView?.window, window.isVisible, !window.isMiniaturized { return }
        let front = NSApp.keyWindow?.windowController as? MainWindowController
        let candidates = [front, source].compactMap { $0 } + readerWindows
        if let available = candidates.first(where: { $0.canPresentSignIn }) {
            presentSignIn(from: available)
        }
    }

    private func presentSignIn(from controller: MainWindowController) {
        guard controller.canPresentSignIn else { return }
        let view = signInView ?? SignInView(frame: .zero)
        signInView = view
        view.onSignedIn = { [weak self] in
            guard let self else { return }
            self.endSignIn()
            SharedTabPages.shared.reset()
            WarmColumnPage.shared.reset()
            for controller in self.readerWindows { controller.resumeAfterSignIn() }
        }
        controller.presentSignIn(view)
    }

    private func endSignIn() {
        sessionStatus = .unknown
        signInView?.stop()
        signInView = nil
    }

    private func configureWindowController(_ controller: MainWindowController) {
        controller.onSessionStatus = { [weak self, weak controller] status in
            guard let controller else { return }
            self?.updateSession(status, from: controller)
        }
        controller.onSignInRequested = { [weak self, weak controller] in
            guard let controller else { return }
            self?.presentSignIn(from: controller)
        }
        controller.onWindowAvailable = { [weak self, weak controller] in
            guard let controller else { return }
            self?.presentSignInIfNeeded(from: controller)
        }
        controller.onSignInWindowClosing = { [weak self, weak controller] in
            guard let self, let controller, let view = self.signInView,
                  view.window === controller.window else { return }
            view.removeFromSuperview()
            if let other = self.readerWindows.first(where: { $0 !== controller && $0.canPresentSignIn }) {
                self.presentSignIn(from: other)
            }
        }
        if sessionStatus == .signedOut { controller.suspendForSignIn() }
        controller.onMenuStateNeedsUpdate = { [weak self, weak controller] in
            guard let self, let controller else { return }
            if NSApp.keyWindow == nil || NSApp.keyWindow === controller.window {
                self.menuBuilder.syncState(from: controller)
            }
        }
        controller.onUnreadStateDidChange = { [weak self] in
            self?.syncNotificationsAndDockBadge()
        }
        controller.onSessionCleared = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.endSignIn()
            self.updateSession(.signedOut, from: controller)
        }
        controller.onSessionImported = { [weak self] source in
            guard let self else { return }
            self.endSignIn()
            PhotoViewer.shared.clearCacheAndClose()
            self.notificationManager.resetSession()
            for window in self.readerWindows {
                window.resumeSessionCheck()
                if window !== source { window.reloadColumnsAfterSessionImport() }
            }
        }
        controller.onOpenChildEngine = { [weak self] childEngine, _, parent in
            self?.presentSecondaryWindow(
                existingEngine: childEngine,
                columnURLs: [],
                cascadeFrom: parent
            )
        }
        controller.onOpenURLInNewWindow = { [weak self] url, parent in
            self?.presentSecondaryWindow(
                existingEngine: nil,
                columnURLs: [url],
                cascadeFrom: parent
            )
        }
    }

    private func presentSecondaryWindow(
        existingEngine: MinimalXWebEngine?,
        columnURLs: [URL],
        columnTabs: [MinimalXColumnTabs]? = nil,
        cascadeFrom parent: MainWindowController,
        restoredFrame: NSRect? = nil,
        makeKey: Bool = true
    ) {
        let child = MainWindowController(
            preferences: preferences,
            launchForcedFullX: parent.isLaunchForcedFullX,
            existingEngine: existingEngine,
            columnURLs: columnURLs,
            columnTabs: columnTabs,
            cascadeFrom: parent.window,
            restoredFrame: restoredFrame,
            isSecondary: true
        ) { [weak self] closed in
            self?.secondaryWindowControllers.removeAll { $0 === closed }
            if let main = self?.mainWindowController {
                self?.menuBuilder.syncState(from: main)
            }
            self?.syncNotificationsAndDockBadge()
        }
        secondaryWindowControllers.append(child)
        configureWindowController(child)
        child.showWindow(nil)
        if makeKey {
            child.window?.makeKeyAndOrderFront(nil)
            menuBuilder.syncState(from: child)
        }
    }
}
