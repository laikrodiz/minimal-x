import Foundation

/// One X cookie taken from a signed-in browser.
public struct XImportedCookie: Sendable, Equatable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    /// Cookies X marks HttpOnly keep that flag here, so the page's scripts cannot read them.
    public var isHTTPOnly: Bool { XSessionImport.httpOnlyNames.contains(name) }
}

/// Why pasted text could not become an X session.
public enum XSessionImportError: Error, Sendable, Equatable {
    case empty
    case noAuthToken
    case invalidAuthToken

    public var message: String {
        switch self {
        case .empty:
            return "Paste the copied cURL command, Cookie header, or auth_token value."
        case .noAuthToken:
            return "No auth_token cookie was found. Copy a request to x.com while signed in, or the auth_token value itself."
        case .invalidAuthToken:
            return "The auth_token value looks incomplete. Copy it again from the browser."
        }
    }
}

/// Turns what a user copies from a signed-in browser (Chrome, Safari, Firefox) into X session cookies:
/// a "Copy as cURL" command, copied request headers, a `Cookie:` header or `name=value; …` list,
/// a cookie-extension JSON export, a Netscape `cookies.txt`, or a bare `auth_token` value.
///
/// `auth_token` is HttpOnly in the browser, so page JavaScript cannot read it: the user copies it
/// through the browser's developer tools, and this parser accepts every form those tools produce.
public enum XSessionImport {
    public static let cookieDomain = ".x.com"

    /// Cookies X sets HttpOnly.
    static let httpOnlyNames: Set<String> = ["auth_token", "kdt", "att", "_twitter_sess"]

    /// Cookies the app manages itself (Appearance writes `night_mode`).
    static let skippedNames: Set<String> = ["night_mode"]

    /// How long imported cookies live; X refreshes them while the session is in use.
    static let lifetime: TimeInterval = 365 * 24 * 60 * 60

    public static func parse(_ text: String) -> Result<[XImportedCookie], XSessionImportError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }

        let pairs: [(String, String)]
        if let json = jsonPairs(trimmed) {
            pairs = json
        } else if let netscape = netscapePairs(trimmed) {
            pairs = netscape
        } else if let headers = headerStrings(trimmed) {
            pairs = headers.flatMap(cookiePairs)
        } else if isBareToken(trimmed) {
            pairs = [("auth_token", trimmed)]
        } else {
            pairs = cookiePairs(trimmed)
        }

        var seen = Set<String>()
        var cookies: [XImportedCookie] = []
        for (name, value) in pairs {
            guard isValidName(name), isValidValue(value), !skippedNames.contains(name),
                  seen.insert(name).inserted else { continue }
            cookies.append(XImportedCookie(name: name, value: value))
        }

        guard let token = cookies.first(where: { $0.name == "auth_token" }) else {
            return .failure(.noAuthToken)
        }
        guard isBareToken(token.value) else { return .failure(.invalidAuthToken) }
        // auth_token first, so the session cookie is in place before the others.
        return .success([token] + cookies.filter { $0.name != "auth_token" })
    }

    /// A persistent, Secure cookie for `.x.com`, HttpOnly where X sets it so.
    public static func makeCookie(_ cookie: XImportedCookie, now: Date = Date()) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: cookieDomain,
            .path: "/",
            .name: cookie.name,
            .value: cookie.value,
            .secure: "TRUE",
            .expires: now.addingTimeInterval(lifetime),
        ]
        if cookie.isHTTPOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }

    /// X's numeric account ID from `twid` (`u=123` or `u%3D123`), when present.
    public static func accountID(in cookies: [XImportedCookie]) -> String? {
        guard let twid = cookies.first(where: { $0.name == "twid" })?.value else { return nil }
        let decoded = twid.removingPercentEncoding ?? twid
        guard decoded.hasPrefix("u=") else { return nil }
        let id = decoded.dropFirst(2)
        return !id.isEmpty && id.allSatisfy(\.isNumber) ? String(id) : nil
    }

    // MARK: - Formats

    /// A cookie-extension export: an array of `{name, value, domain}` objects, or `{"cookies": [...]}`.
    private static func jsonPairs(_ text: String) -> [(String, String)]? {
        guard text.hasPrefix("[") || text.hasPrefix("{"),
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let entries: [Any]
        if let array = object as? [Any] {
            entries = array
        } else if let dictionary = object as? [String: Any], let array = dictionary["cookies"] as? [Any] {
            entries = array
        } else {
            return nil
        }
        return entries.compactMap { entry in
            guard let cookie = entry as? [String: Any],
                  let name = cookie["name"] as? String,
                  let value = cookie["value"] as? String else { return nil }
            if let domain = cookie["domain"] as? String, !isXDomain(domain) { return nil }
            return (name, value)
        }
    }

    /// Netscape `cookies.txt`: domain, subdomains, path, secure, expiry, name, value (tab-separated).
    private static func netscapePairs(_ text: String) -> [(String, String)]? {
        var pairs: [(String, String)] = []
        var sawLine = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = String(rawLine)
            if line.hasPrefix("#HttpOnly_") {
                line.removeFirst("#HttpOnly_".count)
            } else if line.hasPrefix("#") || line.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 7 else { return nil }
            sawLine = true
            if isXDomain(String(fields[0])) {
                pairs.append((String(fields[5]), String(fields[6])))
            }
        }
        return sawLine ? pairs : nil
    }

    /// Cookie strings from a cURL command (`-b`, `--cookie`, `-H 'Cookie: …'`) or copied request
    /// headers (`Cookie: …` / HTTP/2 `cookie: …` lines). Nil when the text has none.
    private static func headerStrings(_ text: String) -> [String]? {
        var found: [String] = []
        let quoted = #"(?:\$?'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")"#
        let patterns = [
            #"(?:^|\s)(?:-b|--cookie)\s+"# + quoted,
            #"(?:^|\s)(?:-H|--header)\s+(?:\$?'[Cc][Oo][Oo][Kk][Ii][Ee]:\s*((?:[^'\\]|\\.)*)'|"[Cc][Oo][Oo][Kk][Ii][Ee]:\s*((?:[^"\\]|\\.)*)")"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                for group in 1..<match.numberOfRanges {
                    if let r = Range(match.range(at: group), in: text) {
                        found.append(unescapeShell(String(text[r])))
                        break
                    }
                }
            }
        }
        if found.isEmpty {
            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("cookie:") {
                    found.append(String(trimmed.dropFirst("cookie:".count)))
                }
            }
        }
        return found.isEmpty ? nil : found
    }

    /// Splits `a=b; c=d` into pairs, dropping surrounding quotes from values.
    static func cookiePairs(_ header: String) -> [(String, String)] {
        header.split(separator: ";").compactMap { part in
            let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let equals = piece.firstIndex(of: "=") else { return nil }
            let name = piece[..<equals].trimmingCharacters(in: .whitespaces)
            var value = piece[piece.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            return (name, value)
        }
    }

    private static func unescapeShell(_ text: String) -> String {
        var result = ""
        var escaping = false
        for character in text {
            if escaping {
                result.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func isXDomain(_ domain: String) -> Bool {
        let host = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host == "x.com" || host.hasSuffix(".x.com")
    }

    /// X's `auth_token` is 40 hex digits; allow some slack for format changes.
    private static func isBareToken(_ text: String) -> Bool {
        (20...128).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func isValidName(_ name: String) -> Bool {
        let separators = Set("()<>@,;:\\\"/[]?={} \t")
        return !name.isEmpty && name.allSatisfy { character in
            guard let ascii = character.asciiValue else { return false }
            return ascii > 32 && ascii < 127 && !separators.contains(character)
        }
    }

    private static func isValidValue(_ value: String) -> Bool {
        value.allSatisfy { character in
            guard character.isASCII, let ascii = character.asciiValue else { return false }
            return ascii > 32 && ascii < 127 && character != ";" && character != "," && character != "\"" && character != "\\"
        }
    }
}
