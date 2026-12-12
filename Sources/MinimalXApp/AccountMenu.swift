import AppKit
import ImageIO
import MinimalXCore

private final class AvatarSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// The avatar belongs to the page on screen. Never persist an account image or send session cookies.
@MainActor
final class AccountMenu {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: AvatarSessionDelegate(), delegateQueue: nil)
    }()

    private var currentProfile: URL?
    private var currentAvatar: URL?
    private var loading: Task<Void, Never>?
    private var retryAfter: Date?

    func update(_ button: BarIconButton, avatar: URL?, profile: URL? = nil) {
        // X restores the profile link before the photo on a reload.
        if avatar == nil, let profile, profile == currentProfile { return }
        currentProfile = profile
        guard avatar != currentAvatar || retryAfter.map({ $0 <= Date() }) == true else { return }
        retryAfter = nil
        currentAvatar = avatar
        loading?.cancel()
        button.image = NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: "Account menu")?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
        guard let avatar else { return }
        loading = Task { [weak self, weak button] in
            for delay in [0, 1, 4] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, button != nil else { return }
                guard let (data, response) = try? await Self.session.data(from: avatar),
                      response.url == avatar, (response as? HTTPURLResponse)?.statusCode == 200,
                      data.count <= 5_000_000, let image = Self.circularImage(data) else { continue }
                guard !Task.isCancelled else { return }
                button?.image = image
                return
            }
            // A temporary failure must not mark the URL as successfully loaded forever.
            if !Task.isCancelled { self?.retryAfter = Date().addingTimeInterval(60) }
        }
    }

    static func circularImage(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 48
              ] as CFDictionary) else { return nil }
        let size = NSSize(width: 21, height: 21)
        let image = NSImage(cgImage: thumb, size: size)
        return NSImage(size: size, flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            image.draw(in: rect)
            return true
        }
    }

    static func make(for links: XAccountNavigation, target: AnyObject, action: Selector, logOutAction: Selector) -> NSMenu {
        let menu = NSMenu(title: "Account")
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ url: URL?, to parent: NSMenu = menu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.representedObject = url
            item.target = target
            item.isEnabled = url != nil
            if url == nil { item.toolTip = "Unavailable on this X page" }
            parent.addItem(item)
        }

        add("My profile", "person", links.profile)
        add("New post", "square.and.pencil", links.compose)
        menu.addItem(.separator())
        add("Messages", "bubble.left", links.messages)
        add("Bookmarks", "bookmark", links.bookmarks)
        add("Lists", "list.bullet", links.lists)
        add("Communities", "person.2", links.communities)
        add("Calls", "phone", links.calls)
        add("Drafts", "doc.text", links.drafts)
        menu.addItem(.separator())

        let more = NSMenu(title: "More on X")
        more.autoenablesItems = false
        for url in links.extras {
            switch url.path {
            case "/i/premium_sign_up": add("Premium", "checkmark.seal", url, to: more)
            case "/i/articles": add("Articles", "newspaper", url, to: more)
            case "/i/verified-orgs-signup": add("Verified organizations", "building.2", url, to: more)
            case "/i/jobs": add("Jobs", "briefcase", url, to: more)
            default: break
            }
        }
        if !more.items.isEmpty { more.addItem(.separator()) }
        add("Find people", "person.badge.plus", URL(string: "https://x.com/i/connect_people"), to: more)
        add("Display", "paintpalette", URL(string: "https://x.com/i/display"), to: more)
        add("Keyboard shortcuts", "keyboard", URL(string: "https://x.com/i/keyboard_shortcuts"), to: more)
        let moreItem = NSMenuItem(title: more.title, action: nil, keyEquivalent: "")
        moreItem.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        moreItem.submenu = more
        menu.addItem(moreItem)
        add("X settings", "gearshape", links.settings)

        menu.addItem(.separator())
        let logOut = NSMenuItem(title: "Log Out…", action: logOutAction, keyEquivalent: "")
        logOut.image = NSImage(systemSymbolName: "rectangle.portrait.and.arrow.right", accessibilityDescription: nil)
        logOut.target = target
        menu.addItem(logOut)
        return menu
    }
}
