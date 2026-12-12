import Foundation

/// Only known destinations can become native menu commands. The page supplies the
/// current account and which variants of X's navigation links are available.
public struct XAccountNavigation: Equatable, Sendable {
    public let avatar: URL?
    public let profile: URL?
    public let compose: URL
    public let messages: URL
    public let bookmarks: URL
    public let lists: URL
    public let communities: URL
    public let calls: URL?
    public let drafts: URL
    public let settings: URL
    public let extras: [URL]

    public init(_ body: [String: Any] = [:]) {
        let paths = Set((body["paths"] as? [String] ?? []).prefix(64))
        func page(_ path: String) -> URL { URL(string: "https://x.com" + path)! }
        func link(_ choices: [String], fallback: String) -> URL {
            page(choices.first(where: paths.contains) ?? fallback)
        }
        let handle = (body["handle"] as? String).flatMap { name -> String? in
            guard name.wholeMatch(of: /[A-Za-z0-9_]{1,15}/) != nil,
                  XURLPolicy.classify(page("/" + name)) == .minimalBrowse else { return nil }
            return name
        }
        profile = handle.map { page("/" + $0) }
        let user = handle.map { "/" + $0 } ?? "/i"
        compose = link(["/compose/post", "/compose/tweet"], fallback: "/compose/post")
        messages = link(["/i/chat", "/messages"], fallback: "/messages")
        bookmarks = link(["/i/bookmarks", "/bookmarks"], fallback: "/i/bookmarks")
        lists = link([user + "/lists", "/i/lists"], fallback: user + "/lists")
        communities = link([user + "/communities", "/i/communities"], fallback: "/i/communities")
        calls = ["/i/calls", "/i/chat/calls", "/calls", "/messages/calls"].first(where: paths.contains).map(page)
        drafts = page(compose.path + "/unsent/drafts")
        settings = page("/settings")
        extras = ["/i/premium_sign_up", "/i/articles", "/i/verified-orgs-signup", "/i/jobs"]
            .filter(paths.contains).map(page)

        if let source = body["avatar"] as? String, source.count < 1024,
           let url = URL(string: source), url.scheme == "https", url.host == "pbs.twimg.com",
           url.user == nil, url.password == nil, url.port == nil,
           url.standardized.path.hasPrefix("/profile_images/") || url.standardized.path.hasPrefix("/sticky/default_profile_images/") {
            avatar = url
        } else {
            avatar = nil
        }
    }
}
