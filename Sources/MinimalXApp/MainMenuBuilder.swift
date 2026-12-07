import AppKit
import MinimalXCore

/// Constructs the complete native macOS menu bar, including standard Edit commands
/// required for Copy, Paste, and Select All inside `WKWebView` inputs.
@MainActor
final class MainMenuBuilder {
    private(set) var minimalModeItem: NSMenuItem?
    private(set) var hideComposerItem: NSMenuItem?
    private(set) var notificationAlertsItem: NSMenuItem?
    private(set) var nativeMenusItem: NSMenuItem?
    private(set) var webInspectorItem: NSMenuItem?
    private var appearanceItems: [MinimalXAppearance: NSMenuItem] = [:]

    func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Minimal X")
        appMenu.addItem(withTitle: "About Minimal X", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Minimal X", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Minimal X", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 1b. File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(
            withTitle: "New Window",
            action: #selector(MainWindowController.openDuplicateWindow(_:)),
            keyEquivalent: "n"
        )
        fileMenu.addItem(
            withTitle: "New Column",
            action: #selector(MainWindowController.newColumn(_:)),
            keyEquivalent: "t"
        )
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 2. Edit Menu (standard responder chain so Copy/Paste/Undo work in X login & search fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let pasteMatch = editMenu.addItem(withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "V")
        pasteMatch.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. View Menu (nil target dispatches through First Responder to whichever Minimal X window is key)
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")

        let toggleMode = NSMenuItem(
            title: "Minimal Feed Mode",
            action: #selector(MainWindowController.toggleMinimalMode(_:)),
            keyEquivalent: "M"
        )
        toggleMode.keyEquivalentModifierMask = [.command, .shift]
        minimalModeItem = toggleMode
        viewMenu.addItem(toggleMode)

        let hideComposer = NSMenuItem(
            title: "Hide Composer",
            action: #selector(MainWindowController.toggleHideInlineComposer(_:)),
            keyEquivalent: ""
        )
        hideComposerItem = hideComposer
        viewMenu.addItem(hideComposer)

        let notificationAlerts = NSMenuItem(
            title: "Notification Alerts",
            action: #selector(MainWindowController.toggleNotificationAlerts(_:)),
            keyEquivalent: ""
        )
        notificationAlertsItem = notificationAlerts
        viewMenu.addItem(notificationAlerts)

        let nativeMenus = NSMenuItem(
            title: "Native Post Menus",
            action: #selector(MainWindowController.toggleNativeMenus(_:)),
            keyEquivalent: ""
        )
        nativeMenus.toolTip = "Show a post’s ⋯ and Repost menus as Mac menus"
        nativeMenusItem = nativeMenus
        viewMenu.addItem(nativeMenus)

        let appearanceMenuItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appearanceMenu = NSMenu(title: "Appearance")
        appearanceItems.removeAll()
        let appearanceEntries: [(MinimalXAppearance, String, Selector)] = [
            (.dark, "Dark", #selector(MainWindowController.selectDarkAppearance(_:))),
            (.light, "Light", #selector(MainWindowController.selectLightAppearance(_:))),
            (.system, "Use System Setting", #selector(MainWindowController.selectSystemAppearance(_:))),
        ]
        for (option, title, action) in appearanceEntries {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            appearanceItems[option] = item
            appearanceMenu.addItem(item)
        }
        appearanceMenuItem.submenu = appearanceMenu
        viewMenu.addItem(appearanceMenuItem)

        viewMenu.addItem(.separator())

        let reload = NSMenuItem(
            title: "Refresh Feed",
            action: #selector(MainWindowController.reloadPage(_:)),
            keyEquivalent: "r"
        )
        viewMenu.addItem(reload)

        viewMenu.addItem(.separator())

        let zoomIn = NSMenuItem(title: "Zoom In", action: #selector(MainWindowController.zoomIn(_:)), keyEquivalent: "+")
        viewMenu.addItem(zoomIn)

        let zoomOut = NSMenuItem(title: "Zoom Out", action: #selector(MainWindowController.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(zoomOut)

        let resetZoom = NSMenuItem(title: "Actual Size", action: #selector(MainWindowController.resetZoom(_:)), keyEquivalent: "0")
        viewMenu.addItem(resetZoom)

        viewMenu.addItem(.separator())

        let inspector = NSMenuItem(
            title: "Enable Web Inspector",
            action: #selector(MainWindowController.toggleWebInspector(_:)),
            keyEquivalent: ""
        )
        webInspectorItem = inspector
        viewMenu.addItem(inspector)

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 4. Navigate Menu
        let navMenuItem = NSMenuItem()
        let navMenu = NSMenu(title: "Navigate")

        let home = NSMenuItem(
            title: "Home (For You)",
            action: #selector(MainWindowController.navigateHome(_:)),
            keyEquivalent: "H"
        )
        home.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(home)

        let grok = NSMenuItem(
            title: "Grok",
            action: #selector(MainWindowController.openGrok(_:)),
            keyEquivalent: "G"
        )
        grok.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(grok)

        let notifications = NSMenuItem(
            title: "Alerts",
            action: #selector(MainWindowController.openNotifications(_:)),
            keyEquivalent: "N"
        )
        notifications.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(notifications)

        let search = NSMenuItem(
            title: "Search",
            action: #selector(MainWindowController.openSearch(_:)),
            keyEquivalent: "F"
        )
        search.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(search)

        let back = NSMenuItem(
            title: "Back",
            action: #selector(MainWindowController.navigateBack(_:)),
            keyEquivalent: "["
        )
        navMenu.addItem(back)

        let forward = NSMenuItem(
            title: "Forward",
            action: #selector(MainWindowController.navigateForward(_:)),
            keyEquivalent: "]"
        )
        navMenu.addItem(forward)

        navMenu.addItem(.separator())

        let openSafari = NSMenuItem(
            title: "Open Current Page in Safari",
            action: #selector(MainWindowController.openCurrentPageInSafari(_:)),
            keyEquivalent: "O"
        )
        openSafari.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(openSafari)

        let pasteLink = NSMenuItem(
            title: "Paste Link in New Panel",
            action: #selector(MainWindowController.pasteLink(_:)),
            keyEquivalent: "V"
        )
        pasteLink.keyEquivalentModifierMask = [.command, .shift]
        navMenu.addItem(pasteLink)

        navMenuItem.submenu = navMenu
        mainMenu.addItem(navMenuItem)

        // 5. Session Menu
        let sessionMenuItem = NSMenuItem()
        let sessionMenu = NSMenu(title: "Session")
        sessionMenu.addItem(NSMenuItem(
            title: "Import Session from Browser…",
            action: #selector(MainWindowController.requestImportSession(_:)),
            keyEquivalent: ""
        ))
        let clearSession = NSMenuItem(
            title: "Clear Local Session…",
            action: #selector(MainWindowController.requestClearLocalSession(_:)),
            keyEquivalent: ""
        )
        sessionMenu.addItem(clearSession)
        sessionMenuItem.submenu = sessionMenu
        mainMenu.addItem(sessionMenuItem)

        // 6. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApplication.shared.windowsMenu = windowMenu
        return mainMenu
    }

    func syncState(from controller: MainWindowController) {
        minimalModeItem?.state = controller.isMinimalModeEnabled ? .on : .off
        hideComposerItem?.state = controller.isHideInlineComposerEnabled ? .on : .off
        notificationAlertsItem?.state = controller.isNotificationAlertsEnabled ? .on : .off
        nativeMenusItem?.state = controller.isNativeMenusEnabled ? .on : .off
        webInspectorItem?.state = controller.isWebInspectorEnabled ? .on : .off
        for (option, item) in appearanceItems {
            item.state = (option == controller.currentAppearance) ? .on : .off
        }
    }
}
