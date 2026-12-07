import Foundation
import Testing
@testable import MinimalXCore

@Suite("Session Import")
struct SessionImportTests {
    private let token = "0123456789abcdef0123456789abcdef01234567"

    private func names(_ text: String) throws -> [String] {
        try XSessionImport.parse(text).get().map(\.name)
    }

    private func value(_ name: String, in text: String) throws -> String? {
        try XSessionImport.parse(text).get().first { $0.name == name }?.value
    }

    @Test("Chrome Copy as cURL (-b) gives auth_token first and keeps the other cookies")
    func chromeCurl() throws {
        let curl = """
        curl 'https://x.com/home' \\
          -H 'accept: text/html' \\
          -b 'guest_id=v1%3A1; night_mode=2; kdt=abc; twid=u%3D12345; ct0=deadbeef; auth_token=\(token); lang=en' \\
          -H 'user-agent: Mozilla/5.0'
        """
        #expect(try names(curl) == ["auth_token", "guest_id", "kdt", "twid", "ct0", "lang"])
        #expect(try value("ct0", in: curl) == "deadbeef")
        let cookies = try XSessionImport.parse(curl).get()
        #expect(XSessionImport.accountID(in: cookies) == "12345")
    }

    @Test("Firefox and Safari cURL (-H 'Cookie: …') and Chrome's $'…' quoting")
    func headerCurl() throws {
        let firefox = "curl 'https://x.com/home' -H 'User-Agent: Mozilla' -H 'Cookie: ct0=c1; auth_token=\(token)' -H 'TE: trailers'"
        #expect(try names(firefox) == ["auth_token", "ct0"])
        let safari = "curl 'https://x.com/home' \\\n-H \"Cookie: auth_token=\(token); ct0=c2\" \\\n-H 'Accept: */*'"
        #expect(try value("ct0", in: safari) == "c2")
        let ansi = "curl 'https://x.com/home' -b $'auth_token=\(token); ct0=c3'"
        #expect(try value("ct0", in: ansi) == "c3")
    }

    @Test("Copied request headers, a cookie list, and a bare token")
    func plainForms() throws {
        #expect(try names("GET /home HTTP/2\nHost: x.com\ncookie: auth_token=\(token); ct0=c\naccept: */*") == ["auth_token", "ct0"])
        #expect(try names("auth_token=\"\(token)\"; ct0=c") == ["auth_token", "ct0"])
        #expect(try names("  \(token)\n") == ["auth_token"])
    }

    @Test("Cookie-extension JSON keeps only x.com cookies")
    func jsonExport() throws {
        let json = """
        [{"domain": ".x.com", "name": "auth_token", "value": "\(token)", "httpOnly": true},
         {"domain": ".example.com", "name": "ct0", "value": "nope"},
         {"domain": "x.com", "name": "ct0", "value": "yes"}]
        """
        #expect(try value("ct0", in: json) == "yes")
        #expect(try names("{\"cookies\": [{\"name\": \"auth_token\", \"value\": \"\(token)\"}]}") == ["auth_token"])
    }

    @Test("Netscape cookies.txt, including #HttpOnly_ lines")
    func netscape() throws {
        let text = """
        # Netscape HTTP Cookie File
        #HttpOnly_.x.com\tTRUE\t/\tTRUE\t1999999999\tauth_token\t\(token)
        .x.com\tTRUE\t/\tTRUE\t1999999999\tct0\tc
        .example.com\tTRUE\t/\tTRUE\t1999999999\tother\tz
        """
        #expect(try names(text) == ["auth_token", "ct0"])
    }

    @Test("Missing or broken auth_token is refused")
    func refusals() {
        #expect(XSessionImport.parse("   ") == .failure(.empty))
        #expect(XSessionImport.parse("ct0=abc; guest_id=1") == .failure(.noAuthToken))
        #expect(XSessionImport.parse("curl 'https://x.com/home' -H 'accept: */*'") == .failure(.noAuthToken))
        #expect(XSessionImport.parse("auth_token=abc") == .failure(.invalidAuthToken))
    }

    @Test("Cookies are Secure on .x.com, HttpOnly only where X sets it")
    func cookieShape() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let auth = try #require(XSessionImport.makeCookie(XImportedCookie(name: "auth_token", value: token), now: now))
        #expect(auth.domain == ".x.com")
        #expect(auth.path == "/")
        #expect(auth.isSecure)
        #expect(auth.isHTTPOnly)
        #expect(auth.expiresDate == now.addingTimeInterval(365 * 24 * 60 * 60))
        let ct0 = try #require(XSessionImport.makeCookie(XImportedCookie(name: "ct0", value: "c"), now: now))
        #expect(!ct0.isHTTPOnly)
    }
}
