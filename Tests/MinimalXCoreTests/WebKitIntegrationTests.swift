import AppKit
import Foundation
import Testing
import WebKit
@testable import MinimalXCore

/// Real WebKit integration tests hosting `MinimalXWebEngine` in an offscreen `NSWindow`
/// against strict-CSP HTML fixtures matching X's DOM structure.
@Suite("WebKit Minimal Mode Engine under Strict CSP", .serialized)
@MainActor
struct WebKitIntegrationTests {
    @MainActor
    private final class FixtureHarness {
        let window: NSWindow
        let engine: MinimalXWebEngine
        let ruleStoreDirectory: URL
        var externalOpenedURLs: [URL] = []
        var stallReloadCount = 0

        init(
            options: MinimalXEngineOptions = MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0.4,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.test.\(UUID().uuidString)"
            )
        ) async throws {
            // Ensure AppKit is initialized for offscreen WebKit rendering in `swift test`.
            _ = NSApplication.shared

            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("minimalx-rules-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            self.ruleStoreDirectory = tempDir

            guard let ruleStore = WKContentRuleListStore(url: tempDir) else {
                throw MinimalXResourceError.unreadableResource(path: tempDir.path, reason: "Unable to create WKContentRuleListStore")
            }

            var openedBox: [URL] = []
            let frame = NSRect(x: 0, y: 0, width: 1200, height: 900)
            let created = try await MinimalXWebEngine.make(
                frame: frame,
                websiteDataStore: .nonPersistent(),
                ruleListStore: ruleStore,
                options: options,
                onExternalOpenURL: { url in
                    openedBox.append(url)
                }
            )
            let window = NSWindow(
                contentRect: frame,
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            // Sideways swipes belong to the window's columns, never to Back/Forward.
            #expect(created.webView.allowsBackForwardNavigationGestures == false)
            window.contentView = created.webView
            window.orderOut(nil)
            window.layoutIfNeeded()
            self.engine = created
            self.window = window
            self.engine.onExternalOpenURL = { [weak self] url in
                self?.externalOpenedURLs.append(url)
            }
            // Stall recovery would reload fixtures from the network; record it instead.
            self.engine.stallReloadHandler = { [weak self] _ in
                self?.stallReloadCount += 1
            }
        }

        func loadFixture(html: String, url: String) async throws {
            let targetURL = try #require(URL(string: url))
            engine.webView.loadHTMLString(html, baseURL: targetURL)
            try await waitUntil(timeoutSeconds: 6.0) { [weak self] in
                guard let self else { return false }
                return !self.engine.isLoading && self.engine.lastPageState != nil
            }
            // Force a fresh synchronous bridge pass after initial paint.
            _ = await engine.evaluateMinimalBridge(trigger: "test-ready")
            try? await Task.sleep(nanoseconds: 80_000_000)
        }

        func waitUntil(timeoutSeconds: TimeInterval, condition: @escaping @MainActor () async -> Bool) async throws {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while Date() < deadline {
                if await condition() {
                    return
                }
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            let finalValue = await condition()
            #expect(finalValue, "Timed out waiting for WebKit condition")
        }

        func evalDict(_ script: String) async throws -> [String: Any] {
            let raw = try await engine.webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
            return try #require(raw as? [String: Any])
        }

        func cleanup() {
            engine.tearDown()
            window.orderOut(nil)
            try? FileManager.default.removeItem(at: ruleStoreDirectory)
        }
    }

    private static let strictCSPMeta = #"""
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'none'; script-src 'none'; img-src 'none'">
    """#

    private static func loggedInHomeHTML(
        includeQuoteDialog: Bool = false,
        includeChallengeIframe: Bool = false,
        includePasswordInput: Bool = false,
        includeTweets: Bool = true
    ) -> String {
        let quoteDialog = includeQuoteDialog ? #"""
        <div role="dialog" id="quote-dialog">
          <div data-testid="tweetTextarea_0" contenteditable="true">Quote composer</div>
        </div>
        """# : ""

        let challengeFrame = includeChallengeIframe ? #"""
        <iframe src="https://client-api.arkoselabs.com/fc/gc/" id="arkose-frame"></iframe>
        """# : ""

        let passwordField = includePasswordInput ? #"""
        <input type="password" autocomplete="current-password" id="pw-field" />
        """# : ""

        let tweets = includeTweets ? #"""
        <div aria-label="Timeline: Your Home Timeline">
          <div data-testid="cellInnerDiv" id="cell-1">
            <article data-testid="tweet" id="tweet-1">
              <p>Recommended tweet one</p>
              <div data-testid="placementTracking" id="video-wrapper">
                <div class="video-player">Video player</div>
              </div>
            </article>
          </div>
          <div data-testid="cellInnerDiv" id="cell-2">
            <article data-testid="tweet" id="tweet-2">
              <p>Recommended tweet two</p>
            </article>
          </div>
        </div>
        """# : ""

        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          \(strictCSPMeta)
          <title>Home / X</title>
        </head>
        <body>
          <div id="react-root">
            <header role="banner" id="left-nav">
              <nav>
                <a href="/home">Home</a>
                <a href="/i/grok" id="grok-link">Grok</a>
                <a href="/i/premium_sign_up" id="premium-link">Premium</a>
                <button data-testid="SideNav_AccountSwitcher_Button">Account</button>
              </nav>
            </header>
            <main role="main" id="main-area">
              <div id="main-inner">
                <div data-testid="primaryColumn" id="primary-col">
                  <div role="tablist" id="home-tabs">
                    <div role="tab" aria-selected="true" id="tab-foryou">For You</div>
                    <div role="tab" aria-selected="false" id="tab-following">Following</div>
                    <div role="tab" aria-selected="false" id="tab-list">Pinned List</div>
                  </div>
                  <div id="inline-composer-wrapper">
                    <div class="composer-box">
                      <div data-testid="tweetTextarea_0" id="inline-textarea" contenteditable="true">What is happening?!</div>
                    </div>
                  </div>
                  \(tweets)
                </div>
                <div data-testid="sidebarColumn" id="right-sidebar">
                  <div>What's happening</div>
                </div>
              </div>
            </main>
            <div data-testid="DMDrawer" id="dm-drawer">Messages</div>
            <div data-testid="GrokDrawer" id="grok-drawer">Grok</div>
            \(quoteDialog)
            \(challengeFrame)
            \(passwordField)
          </div>
        </body>
        </html>
        """
    }

    @Test("Hides chrome, centers column, preserves tweets/media/tabs/dialogs under strict CSP, and toggles cleanly without reload")
    func strictCSPMinimalHomeAndReloadFreeToggle() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        #expect(harness.engine.contentRuleListInstalled)

        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(includeQuoteDialog: true),
            url: "https://x.com/home"
        )

        let metrics = try await harness.evalDict(#"""
        (() => {
          // Prove that the fixture's strict CSP (`style-src 'none'`) actually blocks inline <style> tags.
          const probe = document.createElement('div');
          probe.id = 'csp-style-probe';
          document.body.appendChild(probe);
          const blockedStyle = document.createElement('style');
          blockedStyle.textContent = '#csp-style-probe { width: 321px !important; }';
          document.head.appendChild(blockedStyle);
          const probeWidth = Math.round(probe.getBoundingClientRect().width);
          probe.remove();
          blockedStyle.remove();

          const styleOf = (sel) => {
            const el = document.querySelector(sel);
            if (!el) return "missing";
            return window.getComputedStyle(el).display;
          };
          const isRenderedVisible = (sel) => {
            const el = document.querySelector(sel);
            if (!el) return false;
            const style = window.getComputedStyle(el);
            const r = el.getBoundingClientRect();
            return style.display !== "none" && style.visibility !== "hidden" && r.width > 0 && r.height > 0;
          };
          const rect = document.querySelector('[data-testid="primaryColumn"]').getBoundingClientRect();
          const viewportWidth = window.innerWidth;
          return {
            cspBlockedInlineStyle: probeWidth !== 321,
            xmin: document.documentElement.dataset.xmin || "",
            leftNav: styleOf('header[role="banner"]'),
            sidebar: styleOf('[data-testid="sidebarColumn"]'),
            dmDrawer: styleOf('[data-testid="DMDrawer"]'),
            grokDrawer: styleOf('[data-testid="GrokDrawer"]'),
            grokLink: styleOf('#grok-link'),
            premiumLink: styleOf('#premium-link'),
            inlineComposer: styleOf('#inline-composer-wrapper'),
            quoteDialogVisible: isRenderedVisible('#quote-dialog'),
            tabListVisible: isRenderedVisible('#home-tabs'),
            forYouSelected: document.querySelector('#tab-foryou').getAttribute('aria-selected') || "",
            tweet1Visible: isRenderedVisible('#tweet-1'),
            videoWrapperVisible: isRenderedVisible('#video-wrapper'),
            primaryLeft: Math.round(rect.left),
            primaryRightMargin: Math.round(viewportWidth - rect.right),
            primaryWidth: Math.round(rect.width),
            viewportWidth,
            adoptedSheets: document.adoptedStyleSheets.length
          };
        })()
        """#)

        #expect(metrics["cspBlockedInlineStyle"] as? Bool == true)
        #expect(metrics["xmin"] as? String == "on")
        #expect(metrics["leftNav"] as? String == "none")
        #expect(metrics["sidebar"] as? String == "none")
        #expect(metrics["dmDrawer"] as? String == "none")
        #expect(metrics["grokDrawer"] as? String == "none")
        #expect(metrics["grokLink"] as? String == "none")
        #expect(metrics["premiumLink"] as? String == "none")
        // Inline composer is safely isolated and hidden while the coexisting quote dialog stays genuinely visible!
        #expect(metrics["inlineComposer"] as? String == "none")
        #expect(metrics["quoteDialogVisible"] as? Bool == true)
        #expect(metrics["tabListVisible"] as? Bool == true)
        #expect(metrics["forYouSelected"] as? String == "true")
        #expect(metrics["tweet1Visible"] as? Bool == true)
        #expect(metrics["videoWrapperVisible"] as? Bool == true)

        // Constructed stylesheet succeeds under strict `style-src 'none'` CSP and symmetrically centers primaryColumn!
        let primaryWidth = (metrics["primaryWidth"] as? NSNumber)?.intValue ?? 0
        let primaryLeft = (metrics["primaryLeft"] as? NSNumber)?.intValue ?? 0
        let primaryRightMargin = (metrics["primaryRightMargin"] as? NSNumber)?.intValue ?? 0
        let viewportWidth = (metrics["viewportWidth"] as? NSNumber)?.intValue ?? 0
        let adoptedSheets = (metrics["adoptedSheets"] as? NSNumber)?.intValue ?? 0
        #expect(adoptedSheets >= 1)
        #expect(primaryWidth > 0 && primaryWidth <= 620)
        #expect(viewportWidth >= 1000)
        #expect(primaryLeft > 100 && primaryRightMargin > 100)
        #expect(
            abs(primaryLeft - primaryRightMargin) <= 4,
            "Expected symmetric centering, got left=\(primaryLeft) right=\(primaryRightMargin)"
        )

        // Toggle Minimal OFF -> Full X restores immediately without page reload.
        harness.engine.setMinimalModeEnabled(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == false
        }

        let fullMetrics = try await harness.evalDict(#"""
        (() => ({
          xmin: document.documentElement.dataset.xmin || "",
          leftNav: window.getComputedStyle(document.querySelector('header[role="banner"]')).display,
          sidebar: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display,
          inlineComposer: window.getComputedStyle(document.querySelector('#inline-composer-wrapper')).display
        }))()
        """#)
        #expect(fullMetrics["xmin"] as? String == "")
        #expect(fullMetrics["leftNav"] as? String != "none")
        #expect(fullMetrics["sidebar"] as? String != "none")
        // Hide Composer stays on, so opening the left panel must not reveal the composer.
        #expect(fullMetrics["inlineComposer"] as? String == "none")

        // Toggle Minimal back ON -> hides cleanly again without reload.
        harness.engine.setMinimalModeEnabled(true)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == true
        }
        let reEnabled = try await harness.evalDict(#"""
        (() => ({
          xmin: document.documentElement.dataset.xmin || "",
          sidebar: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display
        }))()
        """#)
        #expect(reEnabled["xmin"] as? String == "on")
        #expect(reEnabled["sidebar"] as? String == "none")
    }

    @Test("Disables minimal mode on auth routes, challenge iframes, password fields, and signed-out pages")
    func safetyGatesDisableMinimalMode() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        // 1. Signed-out /home page (no account switcher, has login button).
        let signedOutHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <main role="main"><div data-testid="primaryColumn"><button data-testid="loginButton">Sign in</button></div></main>
        </body></html>
        """
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.reason == .notLoggedIn)

        // 2. Arkose challenge iframe present while URL stays /home (minimal off, no login banner).
        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(includeChallengeIframe: true),
            url: "https://x.com/home"
        )
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.reason == .authOrChallengeDetected)
        #expect(harness.engine.bannerState == .none)

        // 3. Password field present while URL stays /home.
        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(includePasswordInput: true),
            url: "https://x.com/home"
        )
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.reason == .authOrChallengeDetected)

        // 4. Login route (/i/flow/login) with identical logged-in markup still stays OFF.
        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(),
            url: "https://x.com/i/flow/login"
        )
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.reason == .disallowedRoute)
    }

    @Test("Welcome leads to X’s full sign-in form with Google, Back and username visible")
    func welcomeAndGoogleSignIn() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let welcome = XURLPolicy.signInURL
        #expect(welcome.absoluteString == "https://x.com/")
        let landing = #"<a href="/i/jf/onboarding/web?mode=login">Sign in</a>"#
        try await harness.loadFixture(html: landing, url: welcome.absoluteString)
        #expect(harness.engine.sessionStatus == .signedOut)

        let html = Self.strictCSPMeta + #"""
        <form><div>
          <div><div role="button" id="back">Back</div></div>
          <div>
            <div><svg></svg><p>Title</p></div>
            <div><div>
              <div id="methods"><button type="button">Phone</button><button type="button" id="google">Continue with Google</button><button type="button">Apple</button></div>
              <div><p>or</p></div>
              <label>Email or username<input name="username_or_email" autocomplete="username webauthn"></label>
            </div></div>
            <div><div><button type="submit">Continue</button><div><a href="/tos">Terms</a></div></div></div>
          </div>
        </div></form>
        """#
        try await harness.loadFixture(html: html, url: "https://x.com/i/jf/onboarding/web?mode=login")
        let form = try await harness.evalDict("""
        ({visible: ['#back', '#google', 'input', 'button[type=submit]', 'a'].every(
          selector => document.querySelector(selector).getClientRects().length > 0)})
        """)
        #expect(form["visible"] as? Bool == true)
        let google = try #require(URL(string: "https://accounts.google.com/o/oauth2/v2/auth"))
        #expect(XURLPolicy.decidePopup(destinationURL: google) == .createPopupWindow)
        #expect(XURLPolicy.decideNavigation(url: google, isMainFrame: true, isPopupWindow: true) == .allowInApp)
        #expect(harness.engine.sessionStatus == .signedOut)
    }

    @Test("Sign-in needs current X account evidence and ignores unrelated authentication pages")
    func signInSessionStatus() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let engine = harness.engine
        try await harness.loadFixture(html: "<main>Loading</main>", url: "https://x.com/")
        #expect(engine.sessionStatus == .unknown)
        let landing = #"<a href="/i/jf/onboarding/web?mode=login">Sign in</a>"#
        try await harness.loadFixture(html: landing, url: "https://x.com/")
        #expect(engine.sessionStatus == .signedOut)
        try await harness.loadFixture(html: landing, url: "https://x.com/i/jf/onboarding/web?mode=login")
        #expect(engine.sessionStatus == .signedOut)
        try await harness.loadFixture(html: landing, url: "https://x.com/i/jf/onboarding/web?mode=signup")
        #expect(engine.sessionStatus == .unknown)
        try await harness.loadFixture(html: Self.loggedInHomeHTML(includeChallengeIframe: true), url: "https://x.com/home")
        #expect(engine.sessionStatus == .unknown)
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(engine.sessionStatus == .signedIn)
    }

    @Test("Re-evaluates minimal mode on same-document pushState navigation without DOM mutations")
    func sameDocumentPushStateDisablesMinimalMode() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        // Mutate ONLY the URL via history.pushState to a photo overlay -> minimal state stays preserved (no column jump).
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/jack/status/20/photo/1");"#,
            in: nil,
            contentWorld: .defaultClient
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/jack/status/20/photo/1"
                && harness.engine.lastPageState?.minimalActive == true
        }

        // Navigate via pushState to a standard non-minimal route (/settings/account) -> disables minimal mode.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/settings/account");"#,
            in: nil,
            contentWorld: .defaultClient
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/settings/account"
                && harness.engine.lastPageState?.minimalActive == false
        }
        #expect(harness.engine.lastPageState?.reason == .disallowedRoute)

        // Opening an overlay from a non-minimal route keeps minimal mode OFF.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/jack/status/20/photo/1");"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/jack/status/20/photo/1"
                && harness.engine.lastPageState?.minimalActive == false
        }

        // Navigate back via pushState to /home -> minimal mode re-engages automatically.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/home");"#,
            in: nil,
            contentWorld: .defaultClient
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/home"
                && harness.engine.lastPageState?.minimalActive == true
        }
    }

    @Test("Offers non-destructive Full X banner when logged-in /home has zero tweets after health-check delay")
    func layoutDriftBannerWhenNoTweetsRender() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0.25,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.drift.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }

        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(includeTweets: false),
            url: "https://x.com/home"
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            if case .layoutDriftOffer = harness.engine.bannerState {
                return true
            }
            return false
        }
        // Banner offers Full X without unexpectedly erasing the user's mode preference.
        #expect(harness.engine.isMinimalModeEnabled == true)
    }

    @Test("Activates minimal mode provisionally on skeleton /home and confirms active after delayed SPA hydration")
    func delayedHydrationActivatesAutomatically() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        let skeletonHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <div id="react-root"></div>
        </body></html>
        """
        try await harness.loadFixture(html: skeletonHTML, url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)
        #expect(harness.engine.lastPageState?.reason == .pending)

        // Simulate X React mounting the logged-in home shell after initial load.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const root = document.getElementById('react-root');
          root.innerHTML = `
            <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
            <main role="main"><div>
              <div data-testid="primaryColumn">
                <div role="tablist"><div role="tab" aria-selected="true">For You</div></div>
                <div data-testid="cellInnerDiv"><article data-testid="tweet">Hydrated post</article></div>
              </div>
              <div data-testid="sidebarColumn">Trends</div>
            </div></main>
          `;
        })();
        """#, in: nil, contentWorld: .defaultClient)

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == true
                && harness.engine.lastPageState?.reason == .active
                && harness.engine.lastPageState?.tweetCount == 1
        }
        let sidebarDisplay = try await harness.evalDict(#"""
        ({ sidebar: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display })
        """#)
        #expect(sidebarDisplay["sidebar"] as? String == "none")
    }

    @Test("Toggles inline composer visibility independently and never hides shared tweet containers")
    func composerToggleAndContainmentSafety() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        // Fixture where textarea shares an immediate parent with a tweet article.
        let sharedParentHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div>
            <div data-testid="primaryColumn">
              <div id="shared-parent">
                <div data-testid="tweetTextarea_0" id="bare-textarea">Compose</div>
                <article data-testid="tweet" id="neighbor-tweet">Must remain visible</article>
              </div>
            </div>
            <div data-testid="sidebarColumn">Trends</div>
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: sharedParentHTML, url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        let check = try await harness.evalDict(#"""
        ({
          sharedParent: window.getComputedStyle(document.querySelector('#shared-parent')).display,
          neighborTweet: window.getComputedStyle(document.querySelector('#neighbor-tweet')).display,
          bareTextarea: window.getComputedStyle(document.querySelector('#bare-textarea')).display
        })
        """#)
        #expect(check["sharedParent"] as? String != "none")
        #expect(check["neighborTweet"] as? String != "none")
        #expect(check["bareTextarea"] as? String == "none")

        // Turning hideInlineComposer OFF shows the composer while keeping minimal mode active.
        harness.engine.setHideInlineComposer(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.composerHidden == false
        }
        let afterShow = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          sidebar: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display,
          bareTextarea: window.getComputedStyle(document.querySelector('#bare-textarea')).display
        })
        """#)
        #expect(afterShow["xmin"] as? String == "on")
        #expect(afterShow["sidebar"] as? String == "none")
        #expect(afterShow["bareTextarea"] as? String != "none")
    }

    @Test("Log Out removes X data and keeps Google sign-in until Clear Local Session")
    func logOutPreservesGoogleSignIn() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let engine = harness.engine
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let store = engine.websiteDataStore.httpCookieStore
        for (index, domain) in [".x.com", "x.com", ".twitter.com", ".google.com", "accounts.google.com",
                                "google.com.example.org", "notgoogle.com"].enumerated() {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .domain: domain, .path: "/", .name: "fixture_\(index)", .value: "test", .secure: "TRUE"
            ]
            if index != 1 { properties[.expires] = Date().addingTimeInterval(3600) }
            let cookie = try #require(HTTPCookie(properties: properties))
            await store.setCookie(cookie)
        }
        let initial = await store.allCookies()
        #expect(initial.count == 7)
        await engine.clearLocalSession(reloadAfterClear: false, preservingGoogleSignIn: true)
        let remaining = await store.allCookies()
        #expect(Set(remaining.map(\.name)) == ["fixture_3", "fixture_4"])
        #expect(engine.lastPageState == nil)
        #expect(engine.accountNavigation == XAccountNavigation())
        await engine.clearLocalSession(reloadAfterClear: false)
        let afterClear = await store.allCookies()
        #expect(afterClear.isEmpty)
    }

    @Test("Clears local storage in the website data store before completing clearLocalSession")
    func clearLocalSessionRemovesStoredData() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let cookie = try #require(HTTPCookie(properties: [
            .domain: "x.com",
            .path: "/",
            .name: "minimalx_test_cookie",
            .value: "present",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(3600),
        ]))
        await harness.engine.websiteDataStore.httpCookieStore.setCookie(cookie)

        let before = await harness.engine.websiteDataStore.httpCookieStore.allCookies()
        #expect(before.contains { $0.name == "minimalx_test_cookie" })

        await harness.engine.clearLocalSession(reloadAfterClear: false)

        let after = await harness.engine.websiteDataStore.httpCookieStore.allCookies()
        #expect(!after.contains { $0.name == "minimalx_test_cookie" })
        #expect(harness.engine.lastPageState == nil)
    }

    @Test("Importing a browser session replaces old data and stores auth_token HttpOnly on .x.com")
    func importSessionReplacesCookies() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let stale = try #require(HTTPCookie(properties: [
            .domain: ".x.com",
            .path: "/",
            .name: "auth_token",
            .value: "stale",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(3600),
        ]))
        let store = harness.engine.websiteDataStore.httpCookieStore
        await store.setCookie(stale)

        let token = "0123456789abcdef0123456789abcdef01234567"
        let cookies = try XSessionImport.parse("auth_token=\(token); ct0=fresh").get()
        await harness.engine.importSession(cookies, resolvedDark: true, loadHomeAfter: false)

        let after = await store.allCookies().filter { $0.domain.hasSuffix("x.com") }
        let auth = after.filter { $0.name == "auth_token" }
        #expect(auth.count == 1)
        #expect(auth.first?.value == token)
        #expect(auth.first?.isHTTPOnly == true)
        #expect(after.first { $0.name == "ct0" }?.value == "fresh")
    }

    @Test("A sign-in or challenge inside the banner stays usable without exposing the navigation")
    func accountRailProtectsSignIn() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        for control in [#"<button data-testid="loginButton">Sign in</button>"#,
                        #"<iframe src="https://challenges.cloudflare.com/example"></iframe>"#,
                        #"<form><input type="password"><button>Confirm</button></form>"#] {
            let html = """
            <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
            <header role="banner"><nav><a href="/home">Home</a></nav><div>\(control)</div></header>
            <main role="main"><div data-testid="primaryColumn"></div></main></body></html>
            """
            try await harness.loadFixture(html: html, url: "https://x.com/home")
            let result = try await harness.evalDict("""
            ({nav: document.querySelector("nav").offsetWidth,
              usable: document.querySelector("button,iframe,input").offsetWidth > 0})
            """)
            #expect(result["nav"] as? Int == 0)
            #expect(result["usable"] as? Bool == true)
        }
    }

    @Test("The account rail stays hidden through overlays, nested dialogs and page replacements")
    func accountRailNeverFlashes() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let visibility = """
        (() => {
          const nav = document.querySelector("header nav");
          const dialog = document.querySelector('[role="dialog"]');
          return {hidden: nav.getClientRects().length === 0, dialogVisible: !!dialog?.offsetWidth};
        })()
        """
        _ = try await harness.evalDict("""
        (() => {
          history.pushState({}, "", "/compose/post");
          document.querySelector("main").remove();
          return {};
        })()
        """)
        _ = await harness.engine.evaluateMinimalBridge(trigger: "overlay-without-feed")
        let overlay = try await harness.evalDict(visibility)
        #expect(overlay["hidden"] as? Bool == true)
        _ = try await harness.evalDict("""
        (() => {
          history.pushState({}, "", "/home");
          document.querySelector("header").insertAdjacentHTML("beforeend", '<div role="dialog">Account dialog</div>');
          return {};
        })()
        """)
        _ = await harness.engine.evaluateMinimalBridge(trigger: "nested-dialog")
        let nested = try await harness.evalDict(visibility)
        #expect(nested["hidden"] as? Bool == true)
        #expect(nested["dialogVisible"] as? Bool == true)
        let replaced = try await harness.evalDict("""
        (() => {
          document.querySelector('[role="dialog"]').remove();
          return {hidden: document.querySelector('header nav').getClientRects().length === 0};
        })()
        """)
        #expect(replaced["hidden"] as? Bool == true)
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/compose/post")
        let cold = try await harness.evalDict(visibility)
        #expect(cold["hidden"] as? Bool == true)
        harness.engine.setMinimalModeEnabled(false)
        try await harness.waitUntil(timeoutSeconds: 2) {
            (try? await harness.evalDict(visibility))?["hidden"] as? Bool == false
        }
    }

    @Test("Preserves dialogs even when nested inside a normally hidden container and re-hides container once closed")
    func nestedDialogInsideHiddenBannerStaysVisible() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        let nestedDialogHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner" id="left-nav">
            <button data-testid="SideNav_AccountSwitcher_Button">Me</button>
            <div role="dialog" id="nested-dialog">Nested account dialog</div>
          </header>
          <main role="main"><div>
            <div data-testid="primaryColumn">
              <div role="tablist"><div role="tab" aria-selected="true">For You</div></div>
              <article data-testid="tweet" id="tweet-1">Post</article>
            </div>
            <div data-testid="sidebarColumn" id="right-sidebar">Trends</div>
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: nestedDialogHTML, url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        let openCheck = try await harness.evalDict(#"""
        (() => {
          const dialog = document.querySelector('#nested-dialog');
          const rect = dialog.getBoundingClientRect();
          return {
            dialogWidth: Math.round(rect.width),
            dialogHeight: Math.round(rect.height),
            sidebarDisplay: window.getComputedStyle(document.querySelector('#right-sidebar')).display
          };
        })()
        """#)
        #expect(((openCheck["dialogWidth"] as? NSNumber)?.intValue ?? 0) > 0)
        #expect(((openCheck["dialogHeight"] as? NSNumber)?.intValue ?? 0) > 0)
        #expect(openCheck["sidebarDisplay"] as? String == "none")

        // Close the nested dialog using `hidden` (keeping the node in DOM) -> left-nav must re-hide automatically.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#nested-dialog').hidden = true;"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let value = try? await harness.engine.webView.evaluateJavaScript(
                #"window.getComputedStyle(document.querySelector('#left-nav')).display"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? String
            return value == "none"
        }

        // Re-open the nested dialog (`hidden = false`) -> dialog must become visible again.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#nested-dialog').hidden = false;"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let width = try? await harness.engine.webView.evaluateJavaScript(
                #"Math.round(document.querySelector('#nested-dialog').getBoundingClientRect().width)"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? NSNumber
            return (width?.intValue ?? 0) > 0
        }

        // Close the nested dialog using inline style.display = "none" -> left-nav must re-hide automatically.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#nested-dialog').style.display = 'none';"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let value = try? await harness.engine.webView.evaluateJavaScript(
                #"window.getComputedStyle(document.querySelector('#left-nav')).display"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? String
            return value == "none"
        }

        // Restore style.display -> dialog becomes visible again.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#nested-dialog').style.display = '';"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let width = try? await harness.engine.webView.evaluateJavaScript(
                #"Math.round(document.querySelector('#nested-dialog').getBoundingClientRect().width)"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? NSNumber
            return (width?.intValue ?? 0) > 0
        }

        // Remove the nested dialog -> MutationObserver must automatically re-hide left-nav.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#nested-dialog').remove();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let value = try? await harness.engine.webView.evaluateJavaScript(
                #"window.getComputedStyle(document.querySelector('#left-nav')).display"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? String
            return value == "none"
        }

        let closedCheck = try await harness.evalDict(#"""
        ({ leftNavDisplay: window.getComputedStyle(document.querySelector('#left-nav')).display })
        """#)
        #expect(closedCheck["leftNavDisplay"] as? String == "none")

        // Also verify a native <dialog open> without an explicit role attribute inside left-nav.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const d = document.createElement('dialog');
          d.id = 'native-dialog';
          d.textContent = 'Native modal without role';
          d.setAttribute('open', '');
          document.querySelector('#left-nav').appendChild(d);
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let width = try? await harness.engine.webView.evaluateJavaScript(
                #"Math.round(document.querySelector('#native-dialog').getBoundingClientRect().width)"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? NSNumber
            return (width?.intValue ?? 0) > 0
        }

        // Closing the native <dialog> removes `open` -> left-nav must automatically return to display:none.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#native-dialog').close();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let value = try? await harness.engine.webView.evaluateJavaScript(
                #"window.getComputedStyle(document.querySelector('#left-nav')).display"#,
                in: nil,
                contentWorld: .defaultClient
            ) as? String
            return value == "none"
        }
    }

    @Test("Preserves Full X and Show Composer toggles across subsequent page reloads")
    func modeAndComposerPreferencesSurviveReload() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        // User switches to Full X, then reloads / loads a fresh /home document.
        harness.engine.setMinimalModeEnabled(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == false
        }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let afterFullReload = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          sidebarDisplay: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display
        })
        """#)
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.reason == .userDisabled)
        #expect(afterFullReload["xmin"] as? String == "")
        #expect(afterFullReload["sidebarDisplay"] as? String != "none")

        // User re-enables Minimal mode with inline composer visible, then reloads /home.
        harness.engine.setHideInlineComposer(false)
        harness.engine.setMinimalModeEnabled(true)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == true
                && harness.engine.lastPageState?.composerHidden == false
        }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let afterComposerReload = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          sidebarDisplay: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display,
          composerDisplay: window.getComputedStyle(document.querySelector('#inline-composer-wrapper')).display
        })
        """#)
        #expect(afterComposerReload["xmin"] as? String == "on")
        #expect(afterComposerReload["sidebarDisplay"] as? String == "none")
        #expect(afterComposerReload["composerDisplay"] as? String != "none")
    }

    @Test("Preserves window scrolling on X-style html overflow-y:scroll + 100%-height body with a 5000px timeline")
    func preservesWindowScrollingForVirtualizedTimeline() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")

        // Apply X's react-native-web root layout via constructed CSSStyleSheet (works under strict CSP).
        let scrollCheck = try await harness.evalDict(#"""
        (() => {
          const xSheet = new CSSStyleSheet();
          xSheet.replaceSync(`
            html { overflow-y: scroll; height: 100%; }
            body { height: 100%; margin: 0; }
            #react-root { display: flex; flex-direction: column; min-height: 100%; height: 100%; }
            main[role="main"] { display: flex; flex-direction: column; flex-grow: 1; }
            [aria-label="Timeline: Your Home Timeline"] { min-height: 5000px; }
          `);
          document.adoptedStyleSheets = [xSheet, ...document.adoptedStyleSheets];
          window.scrollTo(0, 3000);
          return {
            xmin: document.documentElement.dataset.xmin || "",
            htmlOverflowY: window.getComputedStyle(document.documentElement).overflowY,
            bodyOverflowY: window.getComputedStyle(document.body).overflowY,
            bodyScrollTop: Math.round(document.body.scrollTop),
            windowScrollY: Math.round(window.scrollY)
          };
        })()
        """#)

        #expect(scrollCheck["xmin"] as? String == "on")
        #expect(scrollCheck["htmlOverflowY"] as? String == "scroll")
        #expect(scrollCheck["bodyOverflowY"] as? String == "visible")
        #expect(((scrollCheck["bodyScrollTop"] as? NSNumber)?.intValue ?? -1) == 0)
        #expect(((scrollCheck["windowScrollY"] as? NSNumber)?.intValue ?? 0) == 3000)

        // Verify scrollEdge telemetry detects leaving top and returning to top.
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isAtTop == false
        }
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.scrollTo(0, 0);"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isAtTop == true
        }
    }

    @Test("Disables minimal mode on a photo overlay when an existing iframe changes src to a challenge URL")
    func challengeIframeSrcMutationOnOverlayDisablesMinimalMode() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        // Insert a benign blank iframe and navigate via pushState to a photo overlay (minimal stays on).
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const frame = document.createElement('iframe');
          frame.id = 'dynamic-frame';
          frame.setAttribute('src', 'about:blank');
          document.body.appendChild(frame);
          window.history.pushState({}, '', '/jack/status/20/photo/1');
        })();
        """#, in: nil, contentWorld: .defaultClient)

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/jack/status/20/photo/1"
                && harness.engine.lastPageState?.minimalActive == true
        }

        // Now mutate ONLY the existing iframe's `src` attribute to an Arkose challenge URL.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#dynamic-frame').setAttribute('src', 'https://client-api.arkoselabs.com/fc/gc/');"#,
            in: nil,
            contentWorld: .defaultClient
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == false
                && harness.engine.lastPageState?.reason == .authOrChallengeDetected
        }
    }

    @Test("Centers cleanly at narrow 520px viewport width and keeps full width without overflow")
    func narrowViewportCenteringAt520px() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        harness.window.setContentSize(NSSize(width: 520, height: 900))
        harness.window.layoutIfNeeded()

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let rectCheck = try await harness.evalDict(#"""
        (() => {
          const col = document.querySelector('[data-testid="primaryColumn"]');
          const r = col.getBoundingClientRect();
          const vw = window.innerWidth;
          return {
            xmin: document.documentElement.dataset.xmin || "",
            left: Math.round(r.left),
            rightMargin: Math.round(vw - r.right),
            width: Math.round(r.width),
            viewportWidth: vw,
            scrollWidth: document.documentElement.scrollWidth
          };
        })()
        """#)
        let left = (rectCheck["left"] as? NSNumber)?.intValue ?? -1
        let rightMargin = (rectCheck["rightMargin"] as? NSNumber)?.intValue ?? -1
        let width = (rectCheck["width"] as? NSNumber)?.intValue ?? 0
        let viewportWidth = (rectCheck["viewportWidth"] as? NSNumber)?.intValue ?? 0
        let scrollWidth = (rectCheck["scrollWidth"] as? NSNumber)?.intValue ?? 0
        #expect(rectCheck["xmin"] as? String == "on")
        #expect(viewportWidth == 520)
        #expect(width > 480 && width <= 520)
        #expect(abs(left - rightMargin) <= 2, "Expected symmetric narrow centering, got left=\(left) right=\(rightMargin)")
        #expect(scrollWidth <= viewportWidth + 1)
    }

    @Test("Enables minimal layout on single-post thread routes while keeping reply composer visible")
    func minimalThreadKeepsReplyComposerVisible() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(
            html: Self.loggedInHomeHTML(),
            url: "https://x.com/jack/status/20"
        )

        let check = try await harness.evalDict(#"""
        (() => {
          const reply = document.querySelector('#inline-composer-wrapper');
          const r = reply.getBoundingClientRect();
          return {
            xmin: document.documentElement.dataset.xmin || "",
            sidebar: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display,
            replyDisplay: window.getComputedStyle(reply).display,
            replyWidth: Math.round(r.width),
            replyHeight: Math.round(r.height),
            hasComposerTag: reply.hasAttribute('data-xmin-role')
          };
        })()
        """#)
        #expect(check["xmin"] as? String == "on")
        #expect(check["sidebar"] as? String == "none")
        #expect(check["replyDisplay"] as? String != "none")
        #expect(((check["replyWidth"] as? NSNumber)?.intValue ?? 0) > 0)
        #expect(((check["replyHeight"] as? NSNumber)?.intValue ?? 0) > 0)
        #expect(check["hasComposerTag"] as? Bool == false)
    }

    @Test("Throttles 300 rapid style and childList mutations to at most 2 bridge evaluations")
    func mutationBurstThrottlesEvaluations() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.resetEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )

        // 1. Pure non-dialog style + img.src scroll churn must trigger ZERO bridge evaluations.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const cell = document.querySelector('#cell-1');
          const img = document.createElement('img');
          cell.appendChild(img);
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try? await Task.sleep(nanoseconds: 250_000_000)

        _ = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.resetEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const cell = document.querySelector('#cell-1');
          const img = cell.querySelector('img');
          for (let i = 0; i < 150; i++) {
            cell.style.transform = `translateY(${i * 40}px)`;
            img.setAttribute('src', `https://pbs.twimg.com/media/mock_${i}.jpg`);
          }
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try? await Task.sleep(nanoseconds: 250_000_000)

        let styleOnlyRaw = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.getEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        let styleOnlyCount = (styleOnlyRaw as? NSNumber)?.intValue ?? 999
        #expect(styleOnlyCount == 0, "Expected 0 evaluations for non-dialog style and img src churn, got \(styleOnlyCount)")

        // 2. Heavy virtualizer scroll burst: 150 style transforms + 150 cell insertions -> at most 2 evaluations.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const timeline = document.querySelector('[aria-label="Timeline: Your Home Timeline"]');
          for (let i = 0; i < 150; i++) {
            const cell = document.createElement('div');
            cell.setAttribute('data-testid', 'cellInnerDiv');
            cell.style.transform = `translateY(${i * 120}px)`;
            timeline.appendChild(cell);
            cell.style.opacity = '1';
          }
        })();
        """#, in: nil, contentWorld: .defaultClient)

        // Wait past debounce window (150ms) and verify bounded evaluation count.
        try? await Task.sleep(nanoseconds: 350_000_000)

        let countRaw = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.getEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        let evalCount = (countRaw as? NSNumber)?.intValue ?? 999
        #expect(evalCount >= 1 && evalCount <= 2, "Expected <= 2 evaluations for 300-mutation burst, got \(evalCount)")
    }

    @Test("Hides entire deeply-nested home composer section including avatar, toolbar, and Post button")
    func hidesEntireDeeplyNestedHomeComposerSection() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        // Build 16 nested divs around tweetTextarea_0 (matching real React Native Web Draft.js nesting)
        // inside a single primaryColumn > div root wrapper alongside tablist and timeline section.
        let openDivs = String(repeating: "<div>", count: 16)
        let closeDivs = String(repeating: "</div>", count: 16)
        let deepComposerHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div>
            <div data-testid="primaryColumn">
              <div id="primary-sole-root">
                <div id="sticky-header"><div role="tablist" id="home-tabs"><div role="tab" aria-selected="true">For you</div></div></div>
                <div id="composer-section">
                  <div id="composer-row">
                    <div id="composer-avatar">Avatar</div>
                    <div id="composer-main">
                      \(openDivs)<div data-testid="tweetTextarea_0" id="deep-textarea">What's happening?</div>\(closeDivs)
                      <div id="composer-toolbar" data-testid="toolBar">
                        <div role="tablist" id="composer-scroll-snap-toolbar">
                          <button type="button">Media</button>
                          <button type="button">GIF</button>
                          <button type="button">Emoji</button>
                        </div>
                        <button data-testid="tweetButtonInline" id="post-button">Post</button>
                      </div>
                    </div>
                  </div>
                </div>
                <section aria-label="Timeline: Your Home Timeline">
                  <div data-testid="cellInnerDiv"><article data-testid="tweet" id="feed-tweet">Live post</article></div>
                </section>
              </div>
            </div>
            <div data-testid="sidebarColumn">Trends</div>
          </div></main>
        </body></html>
        """

        try await harness.loadFixture(html: deepComposerHTML, url: "https://x.com/home")
        let hiddenCheck = try await harness.evalDict(#"""
        (() => {
          const isRendered = (sel) => {
            const el = document.querySelector(sel);
            if (!el) return false;
            const r = el.getBoundingClientRect();
            return window.getComputedStyle(el).display !== 'none' && r.width > 0 && r.height > 0;
          };
          return {
            xmin: document.documentElement.dataset.xmin || "",
            soleRootVisible: isRendered('#primary-sole-root'),
            tabsVisible: isRendered('#home-tabs'),
            tweetVisible: isRendered('#feed-tweet'),
            composerSectionDisplay: window.getComputedStyle(document.querySelector('#composer-section')).display,
            avatarVisible: isRendered('#composer-avatar'),
            textareaVisible: isRendered('#deep-textarea'),
            toolbarVisible: isRendered('#composer-toolbar'),
            postButtonVisible: isRendered('#post-button')
          };
        })()
        """#)

        #expect(hiddenCheck["xmin"] as? String == "on")
        #expect(hiddenCheck["soleRootVisible"] as? Bool == true)
        #expect(hiddenCheck["tabsVisible"] as? Bool == true)
        #expect(hiddenCheck["tweetVisible"] as? Bool == true)
        #expect(hiddenCheck["composerSectionDisplay"] as? String == "none")
        #expect(hiddenCheck["avatarVisible"] as? Bool == false)
        #expect(hiddenCheck["textareaVisible"] as? Bool == false)
        #expect(hiddenCheck["toolbarVisible"] as? Bool == false)
        #expect(hiddenCheck["postButtonVisible"] as? Bool == false)
        #expect(harness.engine.lastPageState?.composerIncludesPostButton == true)

        // Turning Hide Composer OFF restores the entire composer section cleanly.
        harness.engine.setHideInlineComposer(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.composerHidden == false
        }
        let restored = try await harness.evalDict(#"""
        ({
          avatarWidth: Math.round(document.querySelector('#composer-avatar').getBoundingClientRect().width),
          postButtonWidth: Math.round(document.querySelector('#post-button').getBoundingClientRect().width)
        })
        """#)
        #expect(((restored["avatarWidth"] as? NSNumber)?.intValue ?? 0) > 0)
        #expect(((restored["postButtonWidth"] as? NSNumber)?.intValue ?? 0) > 0)
    }

    @Test("Keeps left panel hidden when navigating to another user's profile and shows it only when toggled off")
    func profileBrowseKeepsLeftPanelHiddenUntilToggled() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        // Navigate via SPA pushState to someone else's profile page.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/Samann_ai");"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/samann_ai"
        }

        let onProfile = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          leftNavDisplay: window.getComputedStyle(document.querySelector('header[role="banner"]')).display,
          sidebarDisplay: window.getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display
        })
        """#)
        #expect(onProfile["xmin"] as? String == "on")
        #expect(onProfile["leftNavDisplay"] as? String == "none")
        #expect(onProfile["sidebarDisplay"] as? String == "none")

        // User clicks top-right toggle -> left panel appears immediately.
        harness.engine.setMinimalModeEnabled(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == false
        }
        let toggled = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          leftNavDisplay: window.getComputedStyle(document.querySelector('header[role="banner"]')).display
        })
        """#)
        #expect(toggled["xmin"] as? String == "")
        #expect(toggled["leftNavDisplay"] as? String != "none")
    }

    @Test("Applies data-xmin=on and hides chrome at document-start before first paint, never on disallowed routes or Full X")
    func preParseDocumentStartHidingAndRouteGuards() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        let probeSource = #"""
        (() => {
          const probe = {
            atStartReadyState: document.readyState,
            atStartXmin: document.documentElement?.dataset?.xmin || "",
            atStartSheets: (document.adoptedStyleSheets || []).length,
            firstBannerDisplay: "",
            firstSidebarDisplay: "",
            domReadyBannerDisplay: "",
            domReadySidebarDisplay: ""
          };
          globalThis.__minimalXPrePaintProbe = probe;
          const obs = new MutationObserver(() => {
            if (!probe.firstBannerDisplay) {
              const banner = document.querySelector('header[role="banner"]');
              if (banner) probe.firstBannerDisplay = window.getComputedStyle(banner).display;
            }
            if (!probe.firstSidebarDisplay) {
              const sidebar = document.querySelector('[data-testid="sidebarColumn"]');
              if (sidebar) probe.firstSidebarDisplay = window.getComputedStyle(sidebar).display;
            }
          });
          if (document.documentElement) {
            obs.observe(document.documentElement, { childList: true, subtree: true });
          }
          document.addEventListener('DOMContentLoaded', () => {
            const banner = document.querySelector('header[role="banner"]');
            const sidebar = document.querySelector('[data-testid="sidebarColumn"]');
            probe.domReadyBannerDisplay = banner ? window.getComputedStyle(banner).display : "missing";
            probe.domReadySidebarDisplay = sidebar ? window.getComputedStyle(sidebar).display : "missing";
            obs.disconnect();
          }, { once: true });
        })();
        """#

        let installProbe = {
            harness.engine.webView.configuration.userContentController.addUserScript(
                WKUserScript(
                    source: probeSource,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true,
                    in: .defaultClient
                )
            )
        }
        installProbe()

        // 1. Eligible /home route is hidden while document.readyState === "loading" before first paint.
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let homeProbe = try await harness.evalDict("globalThis.__minimalXPrePaintProbe")
        #expect(homeProbe["atStartReadyState"] as? String == "loading")
        #expect(homeProbe["atStartXmin"] as? String == "on")
        #expect(((homeProbe["atStartSheets"] as? NSNumber)?.intValue ?? 0) >= 1)
        #expect(homeProbe["firstBannerDisplay"] as? String == "none")
        #expect(homeProbe["firstSidebarDisplay"] as? String == "none")
        #expect(homeProbe["domReadyBannerDisplay"] as? String == "none")
        #expect(homeProbe["domReadySidebarDisplay"] as? String == "none")

        // 2. Login and root keep their own headers. Settings keeps its own layout
        // but the account menu still replaces X's navigation from the first paint.
        for disallowed in ["https://x.com/i/flow/login", "https://x.com/", "https://x.com/settings/account"] {
            try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: disallowed)
            let probe = try await harness.evalDict("globalThis.__minimalXPrePaintProbe")
            #expect(probe["atStartXmin"] as? String == "", "Expected no early data-xmin on \(disallowed)")
            if disallowed.contains("/settings/") {
                #expect(probe["firstBannerDisplay"] as? String == "none")
                #expect(probe["domReadyBannerDisplay"] as? String == "none")
                #expect(probe["domReadySidebarDisplay"] as? String != "none")
            } else {
                #expect(probe["domReadyBannerDisplay"] as? String != "none", "Expected visible banner on \(disallowed)")
            }
        }

        // 3. Full X mode (minimal disabled) NEVER sets data-xmin at document-start on /home.
        harness.engine.setMinimalModeEnabled(false)
        // setMinimalModeEnabled reinstalls user scripts, so re-attach the test probe right after them.
        installProbe()
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let fullXProbe = try await harness.evalDict("globalThis.__minimalXPrePaintProbe")
        #expect(fullXProbe["atStartXmin"] as? String == "")
        #expect(fullXProbe["domReadyBannerDisplay"] as? String != "none")
    }

    @Test("Hiding stays on while X is still starting and drops immediately on signed-out markers")
    func hidingStaysWhileStartingAndDropsOnNegativeMarkers() async throws {
        // 1. An unhydrated /home keeps hiding on (no expiry), however long X takes to start.
        let shortHarness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.provshort.\(UUID().uuidString)"
            )
        )
        defer { shortHarness.cleanup() }

        let skeletonHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <div id="react-root"></div>
        </body></html>
        """
        try await shortHarness.loadFixture(html: skeletonHTML, url: "https://x.com/home")
        try await Task.sleep(nanoseconds: 3_500_000_000)
        let stillPending = try #require(await shortHarness.engine.evaluateMinimalBridge(trigger: "test"))
        #expect(stillPending.minimalActive == true)
        #expect(stillPending.reason == .pending)

        // 2. Hiding drops IMMEDIATELY in the observer microtask (before paint)
        //    when a signed-out login button, password field, or challenge iframe mounts.
        let longHarness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.provlong.\(UUID().uuidString)"
            )
        )
        defer { longHarness.cleanup() }

        let negativeMarkers: [(String, String, MinimalXGateReason)] = [
            (
                "loginButton",
                "<main role=\"main\"><div data-testid=\"primaryColumn\"><button data-testid=\"loginButton\">Sign in</button></div></main>",
                .notLoggedIn
            ),
            (
                "passwordField",
                "<main role=\"main\"><div data-testid=\"primaryColumn\"><input type=\"password\" autocomplete=\"current-password\" /></div></main>",
                .authOrChallengeDetected
            ),
            (
                "challengeIframe",
                "<main role=\"main\"><div data-testid=\"primaryColumn\"><iframe src=\"https://client-api.arkoselabs.com/fc/gc/\"></iframe></div></main>",
                .authOrChallengeDetected
            ),
        ]

        for (label, markerHTML, expectedReason) in negativeMarkers {
            try await longHarness.loadFixture(html: skeletonHTML, url: "https://x.com/home")
            #expect(longHarness.engine.lastPageState?.minimalActive == true)
            #expect(longHarness.engine.lastPageState?.reason == .pending)

            let microtaskCheck = try await longHarness.engine.webView.callAsyncJavaScript(
                #"""
                const root = document.getElementById('react-root');
                root.innerHTML = markup;
                // Microtask only — must drop provisional data-xmin BEFORE first paint.
                await Promise.resolve();
                await Promise.resolve();
                return { xmin: document.documentElement.dataset.xmin || "" };
                """#,
                arguments: ["markup": markerHTML],
                in: nil,
                contentWorld: .defaultClient
            ) as? [String: Any]
            let dict = try #require(microtaskCheck)
            #expect(dict["xmin"] as? String == "", "Expected immediate microtask drop for \(label)")

            try await longHarness.waitUntil(timeoutSeconds: 1.5) {
                longHarness.engine.lastPageState?.minimalActive == false
                    && longHarness.engine.lastPageState?.reason == expectedReason
            }
        }
    }

    @Test("Tags dynamically mounted home composer in the MutationObserver microtask before first paint on initial load and SPA return")
    func prePaintMicrotaskComposerTagging() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")

        // Remove the initial composer so we can measure dynamic mount tagging.
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.querySelector('#inline-composer-wrapper')?.remove();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try? await Task.sleep(nanoseconds: 250_000_000)

        let deepComposerMarkup = #"""
        <div id="dynamic-composer-section">
          <div id="dyn-avatar">Avatar</div>
          <div><div><div><div><div><div><div><div><div><div><div><div>
            <div data-testid="tweetTextarea_0">What is happening?</div>
          </div></div></div></div></div></div></div></div></div></div></div></div>
          <div data-testid="toolBar">
            <div role="tablist"><button type="button">GIF</button></div>
            <button data-testid="tweetButtonInline">Post</button>
          </div>
        </div>
        """#

        // 1. Dynamic mount on /home: check inside microtask BEFORE any rAF / paint!
        let initialResult = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            globalThis.__minimalXBridge.resetEvaluationCount();
            const col = document.querySelector('[data-testid="primaryColumn"]');
            const holder = document.createElement('div');
            holder.innerHTML = markup;
            const section = holder.firstElementChild;
            col.insertBefore(section, col.children[1] || null);
            // Yield microtasks only (MutationObserver fires before WebKit paints the frame).
            await Promise.resolve();
            await Promise.resolve();
            return {
              role: section.getAttribute('data-xmin-role') || "",
              display: window.getComputedStyle(section).display,
              evals: globalThis.__minimalXBridge.getEvaluationCount()
            };
            """#,
            arguments: ["markup": deepComposerMarkup],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]

        let initialDict = try #require(initialResult)
        #expect(initialDict["role"] as? String == "inline-composer")
        #expect(initialDict["display"] as? String == "none")
        #expect(((initialDict["evals"] as? NSNumber)?.intValue ?? 99) <= 1)

        // 2. SPA navigation away to profile and back to /home -> fresh composer still tagged in microtask before paint!
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.querySelector('#dynamic-composer-section')?.remove();
          window.history.pushState({}, "", "/Samann_ai");
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/samann_ai"
        }

        _ = try await harness.engine.webView.evaluateJavaScript(
            #"window.history.pushState({}, "", "/home");"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/home"
        }

        let spaResult = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            globalThis.__minimalXBridge.resetEvaluationCount();
            const col = document.querySelector('[data-testid="primaryColumn"]');
            const holder = document.createElement('div');
            holder.innerHTML = markup;
            const section = holder.firstElementChild;
            col.insertBefore(section, col.children[1] || null);
            await Promise.resolve();
            await Promise.resolve();
            return {
              role: section.getAttribute('data-xmin-role') || "",
              display: window.getComputedStyle(section).display,
              evals: globalThis.__minimalXBridge.getEvaluationCount()
            };
            """#,
            arguments: ["markup": deepComposerMarkup],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]

        let spaDict = try #require(spaResult)
        #expect(spaDict["role"] as? String == "inline-composer")
        #expect(spaDict["display"] as? String == "none")
        #expect(((spaDict["evals"] as? NSNumber)?.intValue ?? 99) <= 1)

        // 3. SPA return from /settings/account (where data-xmin is OFF) to /home with composer mounted
        //    during the same route transition must re-enable data-xmin and hide composer in the microtask!
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.querySelector('#dynamic-composer-section')?.remove();
          window.history.pushState({}, "", "/settings/account");
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.pathname == "/settings/account"
                && harness.engine.lastPageState?.minimalActive == false
        }

        let fromSettingsResult = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            globalThis.__minimalXBridge.resetEvaluationCount();
            window.history.pushState({}, "", "/home");
            const col = document.querySelector('[data-testid="primaryColumn"]');
            const holder = document.createElement('div');
            holder.innerHTML = markup;
            const section = holder.firstElementChild;
            col.insertBefore(section, col.children[1] || null);
            await Promise.resolve();
            await Promise.resolve();
            return {
              xmin: document.documentElement.dataset.xmin || "",
              role: section.getAttribute('data-xmin-role') || "",
              display: window.getComputedStyle(section).display
            };
            """#,
            arguments: ["markup": deepComposerMarkup],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]

        let fromSettingsDict = try #require(fromSettingsResult)
        #expect(fromSettingsDict["xmin"] as? String == "on")
        #expect(fromSettingsDict["role"] as? String == "inline-composer")
        #expect(fromSettingsDict["display"] as? String == "none")

        // 4. Moving the composer into a replacement container while leaving the old wrapper connected
        //    must invalidate the cached empty wrapper and hide the replacement container before paint!
        let replacedResult = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            const oldSection = document.querySelector('#dynamic-composer-section');
            const col = document.querySelector('[data-testid="primaryColumn"]');
            const replacement = document.createElement('div');
            replacement.id = 'replacement-composer-section';
            while (oldSection.firstChild) {
              replacement.appendChild(oldSection.firstChild);
            }
            col.insertBefore(replacement, oldSection.nextSibling);
            await Promise.resolve();
            await Promise.resolve();
            const postBtn = replacement.querySelector('[data-testid="tweetButtonInline"]');
            return {
              oldConnected: oldSection.isConnected,
              oldRole: oldSection.getAttribute('data-xmin-role') || "",
              replacementRole: replacement.getAttribute('data-xmin-role') || "",
              replacementDisplay: window.getComputedStyle(replacement).display,
              postBtnWidth: Math.round(postBtn.getBoundingClientRect().width)
            };
            """#,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]

        let replacedDict = try #require(replacedResult)
        #expect(replacedDict["oldConnected"] as? Bool == true)
        #expect(replacedDict["oldRole"] as? String == "")
        #expect(replacedDict["replacementRole"] as? String == "inline-composer")
        #expect(replacedDict["replacementDisplay"] as? String == "none")
        #expect(((replacedDict["postBtnWidth"] as? NSNumber)?.intValue ?? -1) == 0)
    }

    @Test("Preserves 0 churn evaluations and <= 2 burst evaluations on /home when hideComposer is on and no composer exists")
    func mutationBurstThrottlesWithNoComposerInDOM() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.querySelector('#inline-composer-wrapper')?.remove();
          const cell = document.querySelector('#cell-1');
          const img = document.createElement('img');
          cell.appendChild(img);
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try? await Task.sleep(nanoseconds: 250_000_000)

        _ = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.resetEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const cell = document.querySelector('#cell-1');
          const img = cell.querySelector('img');
          for (let i = 0; i < 150; i++) {
            cell.style.transform = `translateY(${i * 40}px)`;
            img.setAttribute('src', `https://pbs.twimg.com/media/no_comp_${i}.jpg`);
          }
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try? await Task.sleep(nanoseconds: 250_000_000)

        let churnRaw = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.getEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        let churnCount = (churnRaw as? NSNumber)?.intValue ?? 999
        #expect(churnCount == 0, "Expected 0 churn evaluations without composer, got \(churnCount)")

        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const timeline = document.querySelector('[aria-label="Timeline: Your Home Timeline"]');
          for (let i = 0; i < 150; i++) {
            const cell = document.createElement('div');
            cell.setAttribute('data-testid', 'cellInnerDiv');
            cell.style.transform = `translateY(${i * 120}px)`;
            timeline.appendChild(cell);
          }
        })();
        """#, in: nil, contentWorld: .defaultClient)
        try? await Task.sleep(nanoseconds: 350_000_000)

        let burstRaw = try await harness.engine.webView.evaluateJavaScript(
            #"globalThis.__minimalXBridge.getEvaluationCount();"#,
            in: nil,
            contentWorld: .defaultClient
        )
        let burstCount = (burstRaw as? NSNumber)?.intValue ?? 999
        #expect(burstCount >= 1 && burstCount <= 2, "Expected <= 2 burst evaluations without composer, got \(burstCount)")
    }

    @Test("RevealGate coordinates cold load, reload re-arming, stale docId filtering, auth reveal, and slow pages in WebKit")
    func revealGateEndToEndInWebKit() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.reveal.\(UUID().uuidString)",
                revealStallSeconds: 0.6,
                revealComposerGrace: 0.25,
                startCovered: true
            )
        )
        defer { harness.cleanup() }

        let skeletonHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <div id="react-root"></div>
        </body></html>
        """

        // 1. Cold start stays covered even after didFinish on unhydrated /home skeleton.
        #expect(harness.engine.isContentCovered == true)
        harness.engine.beginCoveredNavigation()
        let homeURL = try #require(URL(string: "https://x.com/home"))
        harness.engine.webView.loadHTMLString(skeletonHTML, baseURL: homeURL)

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isLoading && harness.engine.lastPageState?.reason == .pending
        }
        #expect(harness.engine.isContentCovered == true)

        // Hydrate logged-in /home with composer and tweets -> reveals immediately as homeReady with composerHidden.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.getElementById('react-root').innerHTML = `
            <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
            <main role="main"><div>
              <div data-testid="primaryColumn">
                <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
                <div id="inline-composer-wrapper">
                  <div data-testid="tweetTextarea_0">What is happening?</div>
                  <button data-testid="tweetButtonInline">Post</button>
                </div>
                <div data-testid="cellInnerDiv"><article data-testid="tweet">Post 1</article></div>
              </div>
              <div data-testid="sidebarColumn">Trends</div>
            </div></main>
          `;
        })();
        """#, in: nil, contentWorld: .defaultClient)

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isContentCovered
        }
        #expect(harness.engine.revealGate.lastRevealReason == "homeReady")
        #expect(harness.engine.lastPageState?.composerHidden == true)

        let firstDocID = try #require(harness.engine.lastPageState?.documentID)
        #expect(!firstDocID.isEmpty)

        // 2. Reload re-arms until didCommit, covers at didCommit, and reveals on new document ready.
        harness.engine.beginCoveredNavigation()
        #expect(harness.engine.isContentCovered == false)
        #expect(harness.engine.revealGate.isArmedForNextCommit == true)

        harness.engine.webView.loadHTMLString(skeletonHTML, baseURL: homeURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isContentCovered
                && harness.engine.lastPageState?.documentID != firstDocID
        }
        #expect(harness.engine.revealGate.staleDocumentID == firstDocID)

        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.getElementById('react-root').innerHTML = `
            <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
            <main role="main"><div>
              <div data-testid="primaryColumn">
                <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
                <div id="inline-composer-wrapper">
                  <div data-testid="tweetTextarea_0">What is happening?</div>
                  <button data-testid="tweetButtonInline">Post</button>
                </div>
                <div data-testid="cellInnerDiv"><article data-testid="tweet">Reloaded post</article></div>
              </div>
              <div data-testid="sidebarColumn">Trends</div>
            </div></main>
          `;
        })();
        """#, in: nil, contentWorld: .defaultClient)

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isContentCovered
        }
        #expect(harness.engine.revealGate.lastRevealReason == "homeReady")
        #expect(harness.engine.lastPageState?.documentID != firstDocID)

        // 3. Auth route (/i/flow/login) reveals immediately without waiting for commit cap.
        harness.engine.beginCoveredNavigation()
        let loginURL = try #require(URL(string: "https://x.com/i/flow/login"))
        harness.engine.webView.loadHTMLString(Self.loggedInHomeHTML(), baseURL: loginURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isContentCovered && harness.engine.lastPageState?.pathname == "/i/flow/login"
        }
        #expect(harness.engine.revealGate.lastRevealReason == "nonMinimalRoute" || harness.engine.revealGate.lastRevealReason == "definite-disallowedRoute")

        // 4. A slow /home that already follows the user's settings (primaryColumn, no composer or tweets
        //    yet) shows once the stall check runs; it is never uncovered by a bare timer.
        let stalledHomeHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div>
            <div data-testid="primaryColumn">
              <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
            </div>
            <div data-testid="sidebarColumn">Trends</div>
          </div></main>
        </body></html>
        """
        harness.engine.beginCoveredNavigation()
        harness.engine.webView.loadHTMLString(stalledHomeHTML, baseURL: homeURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isContentCovered && harness.engine.revealGate.lastRevealReason == "slowButReady"
        }
        #expect(harness.engine.isContentCovered == false)

        // 4b. A page that is still starting stays covered past the stall check and offers Full X instead.
        harness.engine.beginCoveredNavigation()
        harness.engine.webView.loadHTMLString(skeletonHTML, baseURL: homeURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            if case .layoutDriftOffer = harness.engine.bannerState { return true }
            return false
        }
        #expect(harness.engine.isContentCovered == true)
        harness.engine.webView.loadHTMLString(stalledHomeHTML, baseURL: homeURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) { !harness.engine.isContentCovered }
        #expect(harness.engine.bannerState == .none)

        // 5. Switching to Full X during an armed reload disarms the gate so didCommit never covers Full X.
        var coveredDuringFullXLoad = false
        let previousHandler = harness.engine.onRevealChange
        harness.engine.onRevealChange = { covered, reason in
            if covered {
                coveredDuringFullXLoad = true
            }
            previousHandler?(covered, reason)
        }
        harness.engine.beginCoveredNavigation()
        #expect(harness.engine.revealGate.isArmedForNextCommit == true)
        harness.engine.setMinimalModeEnabled(false)
        #expect(harness.engine.revealGate.isArmedForNextCommit == false)

        harness.engine.webView.loadHTMLString(Self.loggedInHomeHTML(), baseURL: homeURL)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            !harness.engine.isLoading && harness.engine.lastPageState?.reason == .userDisabled
        }
        #expect(coveredDuringFullXLoad == false)
        #expect(harness.engine.isContentCovered == false)
    }

    @Test("Restores minimal mode and Hide Composer automatically after logout/sign-in flows without premature restore on signed-out /home")
    func restoresMinimalModeAutomaticallyAfterLogoutAndSignIn() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        var restoredStates: [(Bool, Bool)] = []
        harness.engine.onPostLoginStateRestored = { minimal, hideComposer in
            restoredStates.append((minimal, hideComposer))
        }

        // 1. Start logged in on /home, then open left panel (Full X) AND Show Composer before logging out.
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        harness.engine.setMinimalModeEnabled(false)
        harness.engine.setHideInlineComposer(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.minimalActive == false
                && harness.engine.lastPageState?.reason == .userDisabled
        }

        // 2. Walk through /logout -> /i/jf/onboarding/web (no login hint banner shown).
        let signedOutHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <main role="main"><div data-testid="primaryColumn"><button data-testid="loginButton">Sign in</button></div></main>
        </body></html>
        """
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/logout")
        #expect(harness.engine.bannerState == .none)

        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/i/jf/onboarding/web")
        #expect(harness.engine.bannerState == .none)
        #expect(harness.engine.lastPageState?.minimalActive == false)

        // 3. Landing on /home while STILL signed out must NOT prematurely restore Minimal mode or Hide Composer!
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/home")
        #expect(harness.engine.isMinimalModeEnabled == false)
        #expect(harness.engine.hideInlineComposer == false)
        #expect(restoredStates.isEmpty)
        #expect(harness.engine.lastPageState?.hasSignedOutMarker == true)
        #expect(harness.engine.lastPageState?.minimalActive == false)
        let signedOutXmin = try await harness.evalDict("({ xmin: document.documentElement.dataset.xmin || '' })")
        #expect(signedOutXmin["xmin"] as? String == "")

        // 4. Sign-in completes on /home -> the logged-in document is preloaded in its final minimal state at
        //    document-start (no chrome or composer paint first), then BOTH flags are committed.
        harness.engine.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: Self.postLoginPrePaintProbe, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
        )
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        let preloadProbe = try await harness.evalDict("globalThis.__minimalXPostLoginProbe")
        #expect(preloadProbe["atStartReadyState"] as? String == "loading")
        #expect(preloadProbe["atStartXmin"] as? String == "on")
        #expect(preloadProbe["firstBannerDisplay"] as? String == "none")
        #expect(preloadProbe["firstComposerDisplay"] as? String == "none")
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isMinimalModeEnabled
                && harness.engine.hideInlineComposer
                && harness.engine.lastPageState?.minimalActive == true
                && harness.engine.lastPageState?.composerHidden == true
        }
        #expect(restoredStates.count == 1)
        #expect(restoredStates.first?.0 == true && restoredStates.first?.1 == true)
        #expect(harness.engine.bannerState == .none)

        let postLoginDOM = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          leftNav: window.getComputedStyle(document.querySelector('header[role="banner"]')).display,
          composer: window.getComputedStyle(document.querySelector('#inline-composer-wrapper')).display
        })
        """#)
        #expect(postLoginDOM["xmin"] as? String == "on")
        #expect(postLoginDOM["leftNav"] as? String == "none")
        #expect(postLoginDOM["composer"] as? String == "none")

        // 5. In Full X, a signed-out /home page (without any separate auth URL) also arms post-login restore.
        harness.engine.setMinimalModeEnabled(false)
        harness.engine.setHideInlineComposer(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.reason == .userDisabled
        }
        // Still logged in -> manual Full X stays off!
        #expect(harness.engine.isMinimalModeEnabled == false)
        #expect(restoredStates.count == 1)

        // Now /home renders signed-out markup while in Full X: the post-login preload arms (bridge reports
        // `notLoggedIn`, nothing hidden) but the user's Full X flag is not committed until sign-in completes.
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/home")
        #expect(harness.engine.isMinimalModeEnabled == false)
        #expect(harness.engine.lastPageState?.reason == .notLoggedIn)
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.hasSignedOutMarker == true)

        // Completing sign-in directly on /home restores BOTH Minimal mode and Hide Composer!
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isMinimalModeEnabled
                && harness.engine.hideInlineComposer
                && harness.engine.lastPageState?.minimalActive == true
                && harness.engine.lastPageState?.composerHidden == true
        }
        #expect(restoredStates.count == 2)

        // 6. SPA sign-in: login form completes via pushState to /home in the same document. The preloaded bridge
        //    hides chrome and composer in the MutationObserver microtask, before the logged-in DOM can paint.
        harness.engine.setMinimalModeEnabled(false)
        harness.engine.setHideInlineComposer(false)
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/i/flow/login")
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.reason == .disallowedRoute
                || harness.engine.lastPageState?.reason == .notLoggedIn
        }
        #expect(harness.engine.isMinimalModeEnabled == false)
        let loggedInBody = Self.loggedInHomeHTML()
        let bodyStart = try #require(loggedInBody.range(of: "<body>"))
        let bodyEnd = try #require(loggedInBody.range(of: "</body>"))
        let bodyMarkup = String(loggedInBody[bodyStart.upperBound..<bodyEnd.lowerBound])
        let spaResult = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            history.pushState({}, "", "/home");
            document.body.innerHTML = markup;
            await Promise.resolve();
            const banner = document.querySelector('header[role="banner"]');
            const composer = document.querySelector('#inline-composer-wrapper');
            return {
              xmin: document.documentElement.dataset.xmin || "",
              banner: banner ? getComputedStyle(banner).display : "missing",
              composer: composer ? getComputedStyle(composer).display : "missing"
            };
            """#,
            arguments: ["markup": bodyMarkup],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]
        #expect(spaResult?["xmin"] as? String == "on")
        #expect(spaResult?["banner"] as? String == "none")
        #expect(spaResult?["composer"] as? String == "none")
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.isMinimalModeEnabled && harness.engine.hideInlineComposer
        }
        #expect(restoredStates.count == 3)
    }

    @Test("Hide Composer keeps the /home composer hidden before first paint in Full X while the left panel shows, and showing it scrolls to top")
    func hideComposerIndependentOfLeftPanelAndScrollsIntoView() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: false,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.test.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }

        harness.engine.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: Self.postLoginPrePaintProbe, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
        )
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")

        // 1. Full X (left panel open) + Hide Composer: composer hidden from first parse, left nav visible.
        let probe = try await harness.evalDict("globalThis.__minimalXPostLoginProbe")
        #expect(probe["atStartXmin"] as? String == "")
        #expect(probe["firstBannerDisplay"] as? String != "none")
        #expect(probe["firstComposerDisplay"] as? String == "none")
        #expect(harness.engine.lastPageState?.minimalActive == false)
        #expect(harness.engine.lastPageState?.composerHidden == true)
        let fullX = try await harness.evalDict(#"""
        ({
          xmin: document.documentElement.dataset.xmin || "",
          leftNav: getComputedStyle(document.querySelector('header[role="banner"]')).display,
          sidebar: getComputedStyle(document.querySelector('[data-testid="sidebarColumn"]')).display,
          composer: getComputedStyle(document.querySelector('#inline-composer-wrapper')).display,
          tabs: getComputedStyle(document.querySelector('#home-tabs')).display
        })
        """#)
        #expect(fullX["xmin"] as? String == "")
        #expect(fullX["leftNav"] as? String != "none")
        #expect(fullX["sidebar"] as? String != "none")
        #expect(fullX["composer"] as? String == "none")
        #expect(fullX["tabs"] as? String != "none")

        // 2. SPA return to /home in Full X tags a freshly mounted composer before paint.
        let spa = try await harness.engine.webView.callAsyncJavaScript(
            #"""
            const wrapper = document.querySelector('#inline-composer-wrapper');
            wrapper.remove();
            history.pushState({}, "", "/explore");
            await new Promise((r) => setTimeout(r, 30));
            history.pushState({}, "", "/home");
            const fresh = document.createElement("div");
            fresh.id = "inline-composer-wrapper";
            fresh.innerHTML = '<div class="composer-box"><div data-testid="tweetTextarea_0" contenteditable="true">What is happening?!</div></div>';
            document.querySelector('#home-tabs').after(fresh);
            await Promise.resolve();
            return { composer: getComputedStyle(fresh).display };
            """#,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]
        #expect(spa?["composer"] as? String == "none")

        // 3. Showing the composer while scrolled down scrolls /home back to top so it is visible.
        _ = try await harness.evalDict(#"""
        (() => {
          const spacer = document.createElement("div");
          spacer.style.height = "6000px";
          document.querySelector('#primary-col').appendChild(spacer);
          window.scrollTo(0, 2400);
          return { y: window.scrollY };
        })()
        """#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { harness.engine.isAtTop == false }
        harness.engine.setHideInlineComposer(false)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            let y = try? await harness.engine.webView.evaluateJavaScript("window.scrollY") as? Double
            return (y ?? 1) <= 1
        }
        let shown = try await harness.evalDict(#"""
        ({
          composer: getComputedStyle(document.querySelector('#inline-composer-wrapper')).display,
          leftNav: getComputedStyle(document.querySelector('header[role="banner"]')).display
        })
        """#)
        #expect(shown["composer"] as? String != "none")
        #expect(shown["leftNav"] as? String != "none")
        #expect(harness.engine.lastPageState?.composerHidden == false)

        // 4. Hiding it again in Full X takes effect without reload.
        harness.engine.setHideInlineComposer(true)
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            harness.engine.lastPageState?.composerHidden == true
        }
        let hiddenAgain = try await harness.evalDict("({ composer: getComputedStyle(document.querySelector('#inline-composer-wrapper')).display })")
        #expect(hiddenAgain["composer"] as? String == "none")
    }

    @Test("Saved Full X and Show Composer survive ordinary logged-in browsing even when a stray login control is on the page")
    func savedPanelAndComposerStateNotResetByStrayLoginMarker() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: false,
                initialHideInlineComposer: false,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.test.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        var restoredStates: [(Bool, Bool)] = []
        harness.engine.onPostLoginStateRestored = { restoredStates.append(($0, $1)) }

        // Logged-in page (account switcher present) that also renders a login-styled control, e.g. an embedded prompt.
        let strayMarkerHome = Self.loggedInHomeHTML().replacingOccurrences(
            of: "<div data-testid=\"sidebarColumn\" id=\"right-sidebar\">",
            with: "<div data-testid=\"sidebarColumn\" id=\"right-sidebar\"><a data-testid=\"login\" href=\"/i/chat\">Log in to chat</a>"
        )
        try await harness.loadFixture(html: strayMarkerHome, url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.hasSignedOutMarker == false)
        #expect(harness.engine.lastPageState?.hasLoggedInMarker == true)

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(harness.engine.isMinimalModeEnabled == false)
        #expect(harness.engine.hideInlineComposer == false)
        #expect(restoredStates.isEmpty)
        let dom = try await harness.evalDict(#"""
        ({
          leftNav: getComputedStyle(document.querySelector('header[role="banner"]')).display,
          composer: getComputedStyle(document.querySelector('#inline-composer-wrapper')).display
        })
        """#)
        #expect(dom["leftNav"] as? String != "none")
        #expect(dom["composer"] as? String != "none")
    }

    @Test("Notifications switches through X's own router without reloading the document")
    func notificationsUseInAppRouter() async throws {
        try await assertInAppRoute(path: "/notifications", testID: "AppTabBar_Notifications_Link") { await $0.openNotifications() }
    }

    @Test("Search switches to X's /explore search page through X's own router without reloading the document")
    func searchUsesInAppRouter() async throws {
        try await assertInAppRoute(path: "/explore", testID: "AppTabBar_Explore_Link") { await $0.openSearch() }
    }

    @Test("Account menu uses the signed-in profile and hidden X links, never post avatars")
    func accountMenuNavigation() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
        <header role="banner">
          <button data-testid="SideNav_AccountSwitcher_Button">
            <img src="https://pbs.twimg.com/profile_images/123/first_normal.jpg">
          </button>
          <nav>
            <a data-testid="AppTabBar_Profile_Link" href="/reader_1">Profile</a>
            <a href="/i/chat">Messages</a><a href="/i/calls">Calls</a>
            <a href="/reader_1/lists">Lists</a><a href="https://example.org/i/jobs">External</a>
            <a href="/compose/post">Post</a>
          </nav>
        </header>
        <main role="main"><div data-testid="primaryColumn"><article data-testid="tweet">
          <img src="https://pbs.twimg.com/profile_images/999/post.jpg">
          <a data-testid="AppTabBar_Profile_Link" href="/other">Author</a>
        </article></div></main></body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        let engine = harness.engine
        let account = engine.accountNavigation
        #expect(account.avatar?.lastPathComponent == "first_normal.jpg")
        #expect(account.profile?.path == "/reader_1")
        #expect(account.messages.path == "/i/chat")
        #expect(account.calls?.path == "/i/calls")
        #expect(account.lists.path == "/reader_1/lists")
        #expect(account.extras.isEmpty)
        let state = try await harness.evalDict("""
        (() => {
          const header = document.querySelector("header");
          header.querySelector('img').src = "https://pbs.twimg.com/profile_images/456/second.jpg";
          header.querySelector("a").href = "/reader_2";
          return {hidden: getComputedStyle(header).display === "none"};
        })()
        """)
        #expect(state["hidden"] as? Bool == true)
        try await harness.waitUntil(timeoutSeconds: 2) { engine.accountNavigation.profile?.path == "/reader_2" }
        #expect(engine.accountNavigation.avatar?.lastPathComponent == "second.jpg")
        _ = try await harness.evalDict("""
        (() => {
          document.querySelector("header img").src = "https://pbs.twimg.com.example.org/profile_images/1/bad.jpg";
          document.querySelector("header a").href = "https://example.org/reader_3";
          return {};
        })()
        """)
        try await harness.waitUntil(timeoutSeconds: 2) { engine.accountNavigation.avatar == nil }
        #expect(engine.accountNavigation.profile == nil)
        try await harness.loadFixture(html: html, url: "https://x.com/i/flow/login")
        #expect(engine.accountNavigation == XAccountNavigation())
    }

    @Test("Account switches accept either update order without pairing a profile with the previous photo")
    func accountPhotoSwitchOrder() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let html = """
        <meta http-equiv="Content-Security-Policy" content="img-src 'none'">
        <header role="banner">
          <button data-testid="SideNav_AccountSwitcher_Button">
            <span id="owner" data-testid="UserAvatar-Container-first">
              <img src="https://pbs.twimg.com/profile_images/123/first.jpg">
            </span>
          </button>
          <a data-testid="AppTabBar_Profile_Link" href="/first">Profile</a>
        </header>
        <main role="main"><div data-testid="primaryColumn"></div></main>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        let engine = harness.engine
        #expect(engine.accountNavigation.avatar?.lastPathComponent == "first.jpg")
        func change(_ script: String) async throws {
            _ = try await harness.evalDict("""
            (() => {
              const profile = document.querySelector("header a");
              const owner = document.getElementById("owner");
              const photo = owner.querySelector("img");
              \(script)
              return {};
            })()
            """)
            _ = await engine.evaluateMinimalBridge(trigger: "account-switch")
        }
        try await change("profile.href = '/second'")
        try await harness.waitUntil(timeoutSeconds: 2) { engine.accountNavigation.profile?.path == "/second" }
        #expect(engine.accountNavigation.avatar == nil)
        try await change("owner.dataset.testid = 'UserAvatar-Container-second'")
        #expect(engine.accountNavigation.avatar == nil)
        try await change("photo.src = 'https://pbs.twimg.com/profile_images/456/second.jpg'")
        try await harness.waitUntil(timeoutSeconds: 2) { engine.accountNavigation.avatar?.lastPathComponent == "second.jpg" }
        try await change("photo.src = 'https://pbs.twimg.com/profile_images/789/third.jpg'")
        #expect(engine.accountNavigation.avatar?.lastPathComponent == "second.jpg")
        try await change("owner.dataset.testid = 'UserAvatar-Container-third'")
        #expect(engine.accountNavigation.avatar == nil)
        try await change("profile.href = '/third'")
        try await harness.waitUntil(timeoutSeconds: 2) { engine.accountNavigation.profile?.path == "/third" }
        #expect(engine.accountNavigation.avatar?.lastPathComponent == "third.jpg")
    }

    @Test("The account image can arrive as a background before X mounts an image tag")
    func accountBackgroundAvatar() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let html = """
        <meta http-equiv="Content-Security-Policy" content="img-src 'none'">
        <header role="banner">
          <div data-testid="SideNav_AccountSwitcher_Button">
            <div data-testid="UserAvatar-Container-sample">
              <div id="photo" style="background-image:url('https://pbs.twimg.com/profile_images/123/first.jpg')"></div>
            </div>
          </div>
        </header>
        <main role="main"><div data-testid="primaryColumn"></div></main>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        #expect(harness.engine.accountNavigation.avatar?.lastPathComponent == "first.jpg")
        _ = try await harness.evalDict("""
        (() => {
          document.getElementById("photo").style.backgroundImage = 'url("https://pbs.twimg.com/profile_images/456/next.jpg")';
          return {};
        })()
        """)
        try await harness.waitUntil(timeoutSeconds: 2) {
            harness.engine.accountNavigation.avatar?.lastPathComponent == "next.jpg"
        }
        _ = try await harness.evalDict("""
        (() => { document.querySelector("header").replaceChildren(); return {}; })()
        """)
        try await harness.waitUntil(timeoutSeconds: 2) { harness.engine.accountNavigation == XAccountNavigation() }
        #expect(harness.engine.hasAccountReport)
        try await harness.loadFixture(html: "<main></main>", url: "https://x.com/home")
        #expect(!harness.engine.hasAccountReport)
    }

    @Test("Account menu uses X's own router for bookmarks and compose")
    func accountMenuRouter() async throws {
        try await assertInAppRoute(path: "/i/bookmarks", testID: "AppTabBar_Bookmarks_Link") {
            await $0.openAccountPage($0.accountNavigation.bookmarks)
        }
        try await assertInAppRoute(path: "/compose/post", testID: "SideNav_NewTweet_Button") {
            await $0.openAccountPage($0.accountNavigation.compose)
        }
    }

    private func assertInAppRoute(
        path: String,
        testID: String,
        open: (MinimalXWebEngine) async -> Void
    ) async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")

        // X's real nav link exists (hidden in Minimal mode); emulate its React router handler.
        _ = try await harness.evalDict(#"""
        (() => {
          const link = document.createElement("a");
          link.href = "\#(path)";
          link.setAttribute("data-testid", "\#(testID)");
          link.addEventListener("click", (e) => {
            e.preventDefault();
            history.pushState({}, "", "\#(path)");
            globalThis.__routerHandled = true;
          });
          document.querySelector('header[role="banner"] nav').appendChild(link);
          globalThis.__sameDocument = "yes";
          return {};
        })()
        """#)
        await open(harness.engine)
        let after = try await harness.evalDict(#"""
        ({ path: location.pathname, routed: globalThis.__routerHandled === true, same: globalThis.__sameDocument || "" })
        """#)
        #expect(after["path"] as? String == path)
        #expect(after["routed"] as? Bool == true)
        #expect(after["same"] as? String == "yes")
        #expect(harness.engine.isLoading == false)
    }

    @Test("Compact Home hides only the account row and keeps the feed tabs and native account")
    func compactHomeHeader() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let html = """
        <!doctype html><meta http-equiv="Content-Security-Policy" content="img-src 'none'; style-src 'none'">
        <div data-app-frame><main>
          <header data-page-header data-top-chrome>
            <h1>Home</h1>
            <div id="account-row">
              <div><button aria-label="Account menu"><img alt="@reader" src="https://pbs.twimg.com/profile_images/123/one.jpg"></button></div>
              <a href="/home">X</a><div><a href="/i/premium_sign_up">Subscribe</a></div>
            </div>
            <div id="feeds"><div role="tablist"><button role="tab" data-pinned-timeline>For you</button>
              <button role="tab" data-pinned-timeline>Following</button></div><button>+</button></div>
          </header>
          <div role="article"><article><button><img alt="@author" src="https://pbs.twimg.com/profile_images/456/post.jpg"></button></article></div>
        </main><nav data-bottom-bar><a href="/home">Home</a><a href="/notifications">Alerts</a><a href="/i/chat">Chat</a></nav></div>
        """
        let engine = harness.engine
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        let layout = """
        ({hidden: !document.getElementById('account-row').getClientRects().length,
          tabs: [...document.querySelectorAll('#feeds button')].filter(n => n.getClientRects().length).length})
        """
        let compact = try await harness.evalDict(layout)
        #expect(compact["hidden"] as? Bool == true)
        #expect(compact["tabs"] as? Int == 3)
        #expect(engine.accountNavigation.profile?.path == "/reader")
        #expect(engine.accountNavigation.avatar?.lastPathComponent == "one.jpg")
        #expect(engine.accountNavigation.messages.path == "/i/chat")
        engine.setMinimalModeEnabled(false)
        _ = await engine.pushConfigurationToBridge()
        let full = try await harness.evalDict(layout)
        #expect(full["hidden"] as? Bool == false)
        engine.setMinimalModeEnabled(true)
        _ = await engine.pushConfigurationToBridge()
        _ = try await harness.evalDict("""
        (() => { const row = document.getElementById('account-row'); row.replaceWith(row.cloneNode(true)); return {}; })()
        """)
        let replaced = try await harness.evalDict(layout)
        #expect(replaced["hidden"] as? Bool == true)
        try await harness.loadFixture(html: html, url: "https://x.com/notifications")
        let alerts = try await harness.evalDict(layout)
        #expect(alerts["hidden"] as? Bool == false)
    }

    @Test("X’s compact layout loads without a splash retry or warning in both feed modes")
    func compactFeedLoadsWithoutWarnings() async throws {
        for minimal in [true, false] {
            let harness = try await FixtureHarness(options: MinimalXEngineOptions(
                initialMinimalModeEnabled: minimal, healthCheckDelaySeconds: 0.3,
                presentPopupWindows: false, stallTimeoutSeconds: 0.2
            ))
            defer { harness.cleanup() }
            let html = """
            <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
              <div data-app-frame>
                <main><header data-page-header></header><section><ul><li>
                  <div role="article"><article role="none"><a href="/reader/status/123">Post</a></article></div>
                </li></ul></section></main>
                <nav data-bottom-bar>
                  <a href="/home">Home</a><a href="/explore">Explore</a>
                  <a href="/notifications">Alerts</a><a href="/i/chat">Chat</a>
                </nav>
              </div>
            </body></html>
            """
            try await harness.loadFixture(html: html, url: "https://x.com/home")
            let engine = harness.engine
            try await Task.sleep(for: .milliseconds(520))
            #expect(engine.sessionStatus == .signedIn)
            #expect(engine.lastPageState?.tweetCount == 1)
            #expect(engine.isContentCovered == false)
            #expect(engine.bannerState == .none)
            #expect(harness.stallReloadCount == 0)

            // Tabs like Grok have the same navigation and no posts.
            try await harness.loadFixture(html: html.replacingOccurrences(
                of: #"<article role="none"><a href="/reader/status/123">Post</a></article>"#, with: ""
            ), url: "https://x.com/i/grok")
            try await Task.sleep(for: .milliseconds(300))
            #expect(engine.sessionStatus == .signedIn)
            #expect(harness.stallReloadCount == 0)
        }
    }

    @Test("A public compact thread can render without being mistaken for a signed-in account")
    func compactPublicPostIsNotASplash() async throws {
        let harness = try await FixtureHarness(options: MinimalXEngineOptions(
            healthCheckDelaySeconds: 0, presentPopupWindows: false, stallTimeoutSeconds: 0.2
        ))
        defer { harness.cleanup() }
        let html = """
        <div data-app-frame><main><div role="article"><article role="none">
          <a href="/home">Home</a><a href="/notifications">Alerts</a>
        </article></div></main></div>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/reader/status/123")
        try await Task.sleep(for: .milliseconds(350))
        #expect(harness.engine.sessionStatus == .unknown)
        #expect(harness.engine.isContentCovered == false)
        #expect(harness.stallReloadCount == 0)
        #expect(harness.engine.bannerState == .none)
    }

    @Test("An unavailable bridge cannot confirm a stall from an old loading snapshot")
    func staleSnapshotDoesNotTriggerReload() async throws {
        let harness = try await FixtureHarness(options: MinimalXEngineOptions(
            healthCheckDelaySeconds: 0, presentPopupWindows: false, stallTimeoutSeconds: 0.4
        ))
        defer { harness.cleanup() }
        try await harness.loadFixture(html: "<div id='placeholder'></div>", url: "https://x.com/home")
        _ = try await harness.engine.webView.evaluateJavaScript(
            "globalThis.__minimalXBridge.evaluate = () => null; true", in: nil, contentWorld: .defaultClient
        )
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.stallReloadCount == 0)
    }

    @Test("A late same-document recovery clears only the splash warning and resets its retry")
    func stalledPageRecoversWithoutAnotherNavigation() async throws {
        let harness = try await FixtureHarness(options: MinimalXEngineOptions(
            initialMinimalModeEnabled: false, healthCheckDelaySeconds: 0,
            presentPopupWindows: false, stallTimeoutSeconds: 0.2
        ))
        defer { harness.cleanup() }
        let engine = harness.engine
        let url = "https://x.com/home"
        let splash = "<div id='react-root'><div id='placeholder'><svg></svg></div></div>"
        try await harness.loadFixture(html: splash, url: url)
        try await harness.waitUntil(timeoutSeconds: 2) { harness.stallReloadCount == 1 }
        try await harness.loadFixture(html: splash, url: url)
        try await harness.waitUntil(timeoutSeconds: 2) { engine.bannerState != .none }
        _ = try await harness.evalDict("""
        (() => {
          document.body.innerHTML = '<header role="banner"><button data-testid="SideNav_AccountSwitcher_Button"></button></header><main><div data-testid="primaryColumn"><article data-testid="tweet">Loaded</article></div></main>';
          return {};
        })()
        """)
        try await harness.waitUntil(timeoutSeconds: 2) { engine.sessionStatus == .signedIn }
        #expect(engine.bannerState == .none)
        engine.webView(engine.webView, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
        _ = await engine.evaluateMinimalBridge()
        #expect(engine.bannerState != .none)
        try await harness.loadFixture(html: splash, url: url)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.stallReloadCount == 2)
        #expect(engine.bannerState == .none)
    }

    @Test("A full load stuck on X's splash reloads once bypassing cache, then shows a Reload banner; signed-out pages are left alone")
    func stalledSplashLoadRecovers() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.test.\(UUID().uuidString)",
                stallTimeoutSeconds: 0.4
            )
        )
        defer { harness.cleanup() }
        let splashHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)<title>X</title></head><body>
          <div id="react-root"><div id="placeholder"><svg viewBox="0 0 24 24"><path d="M0 0h24v24H0z"/></svg></div></div>
        </body></html>
        """

        // 1. First stall on /notifications: one cache-bypassing reload, no banner yet.
        try await harness.loadFixture(html: splashHTML, url: "https://x.com/notifications")
        try await harness.waitUntil(timeoutSeconds: 3.0) { harness.stallReloadCount == 1 }
        #expect(harness.engine.bannerState == .none)

        // 2. Same page stalls again after the retry: show a Reload banner instead of a black screen.
        try await harness.loadFixture(html: splashHTML, url: "https://x.com/notifications")
        try await harness.waitUntil(timeoutSeconds: 3.0) {
            if case .navigationError = harness.engine.bannerState { return true }
            return false
        }
        #expect(harness.stallReloadCount == 1)
        #expect(harness.engine.isContentCovered == false)

        // 3. A healthy page clears the banner and never triggers recovery.
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        try? await Task.sleep(nanoseconds: 700_000_000)
        #expect(harness.engine.bannerState == .none)
        #expect(harness.stallReloadCount == 1)

        // 4. Signed-out pages are not treated as stalls.
        let signedOutHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <main role="main"><div data-testid="primaryColumn"><button data-testid="loginButton">Sign in</button></div></main>
        </body></html>
        """
        try await harness.loadFixture(html: signedOutHTML, url: "https://x.com/explore")
        try? await Task.sleep(nanoseconds: 700_000_000)
        #expect(harness.stallReloadCount == 1)
        #expect(harness.engine.bannerState == .none)
    }

    private static let postLoginPrePaintProbe = #"""
    (() => {
      const probe = {
        atStartReadyState: document.readyState,
        atStartXmin: document.documentElement?.dataset?.xmin || "",
        firstBannerDisplay: "",
        firstComposerDisplay: ""
      };
      globalThis.__minimalXPostLoginProbe = probe;
      const obs = new MutationObserver(() => {
        if (!probe.firstBannerDisplay) {
          const banner = document.querySelector('header[role="banner"]');
          if (banner) probe.firstBannerDisplay = getComputedStyle(banner).display;
        }
        if (!probe.firstComposerDisplay) {
          const composer = document.querySelector('#inline-composer-wrapper');
          if (composer) probe.firstComposerDisplay = getComputedStyle(composer).display;
        }
      });
      if (document.documentElement) {
        obs.observe(document.documentElement, { childList: true, subtree: true });
      }
      document.addEventListener('DOMContentLoaded', () => obs.disconnect(), { once: true });
    })();
    """#

    @Test("Opening an X page in a new window hands its URL to the app (shown as a new column) instead of creating a popup")
    func newWindowXLinkBecomesColumnRequest() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        var requested: [URL] = []
        var createdChildren: [MinimalXWebEngine] = []
        defer { createdChildren.forEach { $0.tearDown() } }
        harness.engine.onOpenURLInNewWindow = { requested.append($0) }
        harness.engine.onCreateChildWindow = { child, _ in createdChildren.append(child) }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"void window.open("https://x.com/jack/status/20", "_blank");"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) { requested.count == 1 }
        #expect(requested.first?.absoluteString == "https://x.com/jack/status/20")
        #expect(createdChildren.isEmpty)
        #expect(harness.engine.activePopupCount == 0)
        #expect(harness.engine.currentURL?.path == "/home")
    }

    @Test("Links from X to other sites (clicked, target=_blank, t.co, mail) go out of the app; X links become columns")
    func externalLinksFromXLeaveTheApp() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        var requested: [URL] = []
        harness.engine.onOpenURLInNewWindow = { requested.append($0) }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          for (const href of ['https://example.com/story', 'mailto:someone@example.com']) {
            const link = document.createElement('a');
            link.href = href;
            document.body.appendChild(link);
            link.click();
          }
        })()
        """#, in: nil, contentWorld: .defaultClient)
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"void window.open("https://t.co/abc123", "_blank");"#, in: nil, contentWorld: .defaultClient
        )
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"void window.open("https://x.com/jack/status/20", "_blank");"#, in: nil, contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) { harness.externalOpenedURLs.count == 3 && requested.count == 1 }
        #expect(Set(harness.externalOpenedURLs.map(\.absoluteString)) == ["https://example.com/story", "mailto:someone@example.com", "https://t.co/abc123"])
        #expect(requested.first?.absoluteString == "https://x.com/jack/status/20")
        #expect(harness.engine.currentURL?.path == "/home")
        #expect(harness.engine.activePopupCount == 0)
    }

    @Test("A loaded, signed-in page moves to another X page through X's router without reloading")
    func loadedPageMovesThroughRouter() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")

        // Stand-in for X's router: on popstate it renders the new page as a fresh section.
        _ = try await harness.engine.webView.callAsyncJavaScript(#"""
        window.__sameDocument = true;
        window.addEventListener('popstate', () => {
          setTimeout(() => {
            const section = document.createElement('section');
            section.id = 'routed-' + location.pathname.split('/').pop();
            document.querySelector('[data-testid="primaryColumn"]').appendChild(section);
          }, 50);
        });
        """#, arguments: [:], in: nil, contentWorld: .page)

        await harness.engine.showLoadedPage(try #require(URL(string: "https://x.com/jack/status/20")))
        try await harness.waitUntil(timeoutSeconds: 3.0) { harness.engine.currentURL?.path == "/jack/status/20" }
        let probe = try await harness.engine.webView.callAsyncJavaScript(
            "return { same: window.__sameDocument === true, routed: !!document.getElementById('routed-20') };",
            arguments: [:], in: nil, contentWorld: .page
        ) as? [String: Any]
        #expect(probe?["same"] as? Bool == true)
        #expect(probe?["routed"] as? Bool == true)

        // The bridge refuses other sites and pages it cannot render, so native code falls back to a load.
        let refused = try await harness.engine.webView.callAsyncJavaScript(
            "return await globalThis.__minimalXBridge.navigateToPage('https://example.com/a');",
            arguments: [:], in: nil, contentWorld: .defaultClient
        ) as? Bool
        #expect(refused == false)
    }

    @Test("A router move that X has started waits for a slow page instead of reloading; one X ignores gives up quickly")
    func routerMoveWaitsForSlowPagesOnly() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let fixture = Self.loggedInHomeHTML().replacingOccurrences(
            of: "<div role=\"tablist\" id=\"home-tabs\">",
            with: "<section id=\"old-feed\"></section><div role=\"tablist\" id=\"home-tabs\">"
        )
        try await harness.loadFixture(html: fixture, url: "https://x.com/home")

        // Slow X: the old page leaves at once and the new one renders after 3.5 s. The old 3 s limit
        // abandoned such a move for a second, full load.
        _ = try await harness.engine.webView.callAsyncJavaScript(#"""
        window.__sameDocument = true;
        window.addEventListener('popstate', () => {
          document.getElementById('old-feed')?.remove();
          setTimeout(() => {
            const section = document.createElement('section');
            section.id = 'slow-routed';
            document.querySelector('[data-testid="primaryColumn"]').appendChild(section);
          }, 3500);
        }, { once: true });
        """#, arguments: [:], in: nil, contentWorld: .page)
        let slow = try await harness.engine.webView.callAsyncJavaScript(
            "return await globalThis.__minimalXBridge.navigateToPage('https://x.com/jack/status/21');",
            arguments: [:], in: nil, contentWorld: .defaultClient
        ) as? Bool
        #expect(slow == true)
        let probe = try await harness.engine.webView.callAsyncJavaScript(
            "return { same: window.__sameDocument === true, routed: !!document.getElementById('slow-routed') };",
            arguments: [:], in: nil, contentWorld: .page
        ) as? [String: Any]
        #expect(probe?["same"] as? Bool == true)
        #expect(probe?["routed"] as? Bool == true)

        // X ignores the move: nothing changes, so the bridge gives up within about 1.5 s.
        let started = Date()
        let ignored = try await harness.engine.webView.callAsyncJavaScript(
            "return await globalThis.__minimalXBridge.navigateToPage('https://x.com/jack/status/22');",
            arguments: [:], in: nil, contentWorld: .defaultClient
        ) as? Bool
        #expect(ignored == false)
        #expect(Date().timeIntervalSince(started) < 2.5)
    }

    @Test("A page title change (X's unread count) notifies the app and yields the toolbar badge text")
    func titleChangeNotifiesState() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(XPageSection.of(harness.engine.currentURL) == .home)

        var titlesSeen: [String] = []
        harness.engine.onStateChange = { [weak engine = harness.engine] in
            if let title = engine?.webView.title { titlesSeen.append(title) }
        }
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"document.title = "(4) Home / X";"#,
            in: nil,
            contentWorld: .defaultClient
        )
        try await harness.waitUntil(timeoutSeconds: 3.0) { titlesSeen.contains("(4) Home / X") }
        #expect(XPageTitle.unreadBadgeText(fromTitle: harness.engine.webView.title) == "4")
    }

    @Test("Opening a new in-app window builds an isolated child MinimalXWebEngine with rules, bridge, and preserved window.opener")
    func childWindowInheritsMinimalEngineAndPreservesOpener() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }

        var createdChildren: [MinimalXWebEngine] = []
        var childWindows: [NSWindow] = []
        defer {
            for child in createdChildren {
                child.tearDown()
            }
            for win in childWindows {
                win.orderOut(nil)
            }
        }

        harness.engine.onCreateChildWindow = { childEngine, _ in
            createdChildren.append(childEngine)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 900),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.contentView = childEngine.webView
            win.orderOut(nil)
            childWindows.append(win)
        }

        try await harness.loadFixture(html: Self.loggedInHomeHTML(), url: "https://x.com/home")
        #expect(harness.engine.lastPageState?.minimalActive == true)

        // Open an in-app X child window via window.open (same mechanism as target="_blank" / Open Link in New Window).
        _ = try await harness.engine.webView.evaluateJavaScript(
            #"void window.open("about:blank", "_blank");"#,
            in: nil,
            contentWorld: .defaultClient
        )

        try await harness.waitUntil(timeoutSeconds: 3.0) {
            createdChildren.count == 1
        }
        let child = try #require(createdChildren.first)
        #expect(child.contentRuleListInstalled == true)
        #expect(child.isMinimalModeEnabled == true)
        #expect(child.hideInlineComposer == true)
        #expect(child.webView.configuration.userContentController !== harness.engine.webView.configuration.userContentController)

        // Verify window.opener is preserved on the child web view.
        let hasOpener = try await child.webView.evaluateJavaScript(
            "window.opener !== null",
            in: nil,
            contentWorld: .defaultClient
        ) as? Bool
        #expect(hasOpener == true)

        // Load a profile fixture into the child engine -> minimal mode hides left nav and sidebar independently.
        let profileURL = try #require(URL(string: "https://x.com/Samann_ai"))
        child.webView.loadHTMLString(Self.loggedInHomeHTML(), baseURL: profileURL)
        try await harness.waitUntil(timeoutSeconds: 4.0) {
            child.lastPageState?.pathname == "/samann_ai"
                && child.lastPageState?.minimalActive == true
        }
        let childNavDisplay = try await child.webView.evaluateJavaScript(
            #"window.getComputedStyle(document.querySelector('header[role="banner"]')).display"#,
            in: nil,
            contentWorld: .defaultClient
        ) as? String
        #expect(childNavDisplay == "none")

        // Toggling and tearing down the child engine must NOT affect the parent engine.
        child.setMinimalModeEnabled(false)
        #expect(harness.engine.isMinimalModeEnabled == true)
        child.tearDown()
        createdChildren.removeAll()

        let parentAfter = await harness.engine.evaluateMinimalBridge(trigger: "parent-check")
        #expect(parentAfter?.minimalActive == true)
    }

    @Test("Intercepts plain photo clicks for native viewer while leaving modifier clicks, videos, and quoted photos isolated")
    func nativePhotoViewerInterceptsPlainClickAndPassesModifiersAndVideos() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.photos.\(UUID().uuidString)",
                opensPhotosNatively: true
            )
        )
        defer { harness.cleanup() }

        var received: [XPhotoViewerRequest] = []
        var prefetched: [URL] = []
        harness.engine.onOpenPhotos = { received.append($0) }
        harness.engine.onPrefetchPhoto = { prefetched.append($0) }

        let photoFeedHTML = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div>
            <div data-testid="primaryColumn">
              <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
              <div data-testid="cellInnerDiv">
                <article data-testid="tweet" id="post-alice">
                  <a href="/alice/status/101" id="alice-time-link"><time>1h</time></a>
                  <a href="https://t.co/AbC123" id="outside-link"><span>example.com/story</span></a>
                  <a href="/alice/status/101/photo/1" id="photo-1" style="display:block;width:200px;height:120px;">
                    <img src="https://pbs.twimg.com/media/Abc_123?format=jpg&name=small" alt="Sunset over sea" />
                  </a>
                  <a href="/alice/status/101/photo/2" id="photo-2" style="display:block;width:200px;height:120px;">
                    <img src="https://pbs.twimg.com/media/Def-456?format=png&name=small" alt="Image" />
                  </a>
                  <a href="/alice/status/101/video/1" id="video-link">
                    <img src="https://pbs.twimg.com/media/Vid_789?format=jpg&name=small" alt="Video" />
                  </a>
                  <div id="quoted-post">
                    <a href="/bob/status/202" id="bob-time-link"><time>2h</time></a>
                    <a href="/bob/status/202/photo/1" id="quoted-photo-1" style="display:block;width:160px;height:90px;">
                      <img src="https://pbs.twimg.com/media/Qtd_999?format=jpg&name=small" alt="Quoted image" />
                    </a>
                  </div>
                </article>
              </div>
            </div>
            <div data-testid="sidebarColumn">Trends</div>
          </div></main>
        </body></html>
        """

        try await harness.loadFixture(html: photoFeedHTML, url: "https://x.com/home")

        // 0. A photo the pointer only passes over (the feed scrolling under it) is not fetched; one it
        //    rests on is, once per URL; pressing on a photo fetches it at once.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.querySelector('#photo-2 img').dispatchEvent(new Event('pointerover', { bubbles: true }));
          document.querySelector('#alice-time-link').dispatchEvent(new Event('pointerover', { bubbles: true }));
          const el = document.querySelector('#photo-1 img');
          el.dispatchEvent(new Event('pointerover', { bubbles: true }));
          el.dispatchEvent(new Event('pointerover', { bubbles: true }));
        })()
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 2.0) { prefetched.count == 1 }
        #expect(prefetched.first?.absoluteString == "https://pbs.twimg.com/media/Abc_123?format=jpg&name=small")
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          document.querySelector('#quoted-photo-1 img')
            .dispatchEvent(new MouseEvent('pointerdown', { bubbles: true, button: 0 }));
        })()
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 2.0) { prefetched.count == 2 }
        #expect(prefetched.last?.absoluteString == "https://pbs.twimg.com/media/Qtd_999?format=jpg&name=small")
        #expect(!prefetched.contains { $0.absoluteString.contains("Def-456") })

        // 1. Plain click on photo #2 intercepts event, keeps URL on /home, sends Alice's 2 photos only (not Bob's quoted photo).
        let plainCancelled = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const el = document.querySelector('#photo-2 img');
          const ev = new MouseEvent('click', { bubbles: true, cancelable: true, button: 0 });
          el.dispatchEvent(ev);
          return ev.defaultPrevented;
        })()
        """#, in: nil, contentWorld: .defaultClient) as? Bool
        #expect(plainCancelled == true)

        try await harness.waitUntil(timeoutSeconds: 3.0) { received.count == 1 }
        let req = try #require(received.first)
        #expect(req.postURL.absoluteString == "https://x.com/alice/status/101")
        #expect(req.startIndex == 1)
        #expect(req.photos.count == 2)
        #expect(req.photos[0].fullURL.absoluteString == "https://pbs.twimg.com/media/Abc_123?format=jpg&name=4096x4096")
        #expect(req.photos[0].altText == "Sunset over sea")
        #expect(req.photos[1].fullURL.absoluteString == "https://pbs.twimg.com/media/Def-456?format=png&name=4096x4096")
        #expect(req.photos[1].altText == nil)
        #expect(harness.engine.currentURL?.path == "/home")

        // 2. Cmd-click on photo #1 and plain click on video link are NOT intercepted.
        let passthrough = try await harness.evalDict(#"""
        (() => {
          const photo = document.querySelector('#photo-1 img');
          const cmdEv = new MouseEvent('click', { bubbles: true, cancelable: true, button: 0, metaKey: true });
          photo.dispatchEvent(cmdEv);
          const vid = document.querySelector('#video-link img');
          const vidEv = new MouseEvent('click', { bubbles: true, cancelable: true, button: 0 });
          vid.dispatchEvent(vidEv);
          return { cmdCancelled: cmdEv.defaultPrevented, vidCancelled: vidEv.defaultPrevented };
        })()
        """#)
        #expect(passthrough["cmdCancelled"] as? Bool == false)
        #expect(passthrough["vidCancelled"] as? Bool == false)
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(received.count == 1)

        // 3. Context-menu tracking reports the right-clicked post URL to native code.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const el = document.querySelector('#photo-1 img');
          el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true }));
        })()
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 2.0) {
            harness.engine.lastContextPostURL?.absoluteString == "https://x.com/alice/status/101"
        }
        // ...with the link and photo under the click, for Open Link and Save Image to Downloads.
        #expect(harness.engine.lastContextLinkURL?.absoluteString == "https://x.com/alice/status/101/photo/1")
        #expect(harness.engine.lastContextPhotoURL?.absoluteString == "https://pbs.twimg.com/media/Abc_123?format=jpg&name=small")

        // A link to another site reports the link and no photo.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const el = document.querySelector('#outside-link span');
          el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true }));
        })()
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 2.0) {
            harness.engine.lastContextLinkURL?.absoluteString == "https://t.co/AbC123"
        }
        #expect(harness.engine.lastContextPhotoURL == nil)
        #expect(harness.engine.lastContextPostURL?.absoluteString == "https://x.com/alice/status/101")

        // Right-clicking outside any post clears lastContextPostURL so context menus fall back to the page.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const tab = document.querySelector('[role="tab"]');
          tab.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true }));
        })()
        """#, in: nil, contentWorld: .defaultClient)
        try await harness.waitUntil(timeoutSeconds: 2.0) {
            harness.engine.lastContextPostURL == nil
        }
        #expect(harness.engine.lastContextLinkURL == nil)
        #expect(harness.engine.lastContextPhotoURL == nil)
    }
    @Test("Compact post actions use the post's own link, preserve X's buttons and match only their own menus")
    func compactPostControls() async throws {
        let harness = try await FixtureHarness(options: MinimalXEngineOptions(
            healthCheckDelaySeconds: 0, presentPopupWindows: false, opensMenusNatively: true
        ))
        defer { harness.cleanup() }
        let engine = harness.engine
        var opened: [URL] = []
        var replies: [URL] = []
        var menus: [XNativeMenuRequest] = []
        engine.onOpenURLInNewWindow = { opened.append($0) }
        engine.onReplyInPanel = { replies.append($0); return true }
        engine.onNativeMenu = { menus.append($0) }
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
        <div data-app-frame><main><div role="article"><article role="none">
          <div><div><a data-base-ui-tooltip-trigger href="/reader/status/123">1h</a></div>
            <div><button id="more" data-slot="xds-menu-trigger" aria-haspopup="menu">More</button></div>
          </div>
          <article><a data-base-ui-tooltip-trigger href="/quoted/status/404">Quoted</a></article>
          <div role="group">
            <div data-engagement-action="reply"><button id="reply">Reply</button></div>
            <div data-engagement-action="retweet"><button id="repost" data-slot="xds-menu-trigger" aria-haspopup="menu">Repost</button></div>
            <button id="share" data-engagement-action="share" data-slot="xds-menu-trigger" aria-haspopup="menu">Share</button>
          </div>
        </article></div></main>
        <nav data-bottom-bar><a href="/home">Home</a><a href="/notifications">Alerts</a></nav></div>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        let result = try await harness.evalDict("""
        (() => {
          document.querySelector('[data-xmin-open-panel] button')?.click();
          document.getElementById('reply').click();
          return {count:document.querySelectorAll('[data-xmin-open-panel]').length};
        })()
        """)
        #expect(result["count"] as? Int == 1)
        try await Task.sleep(for: .milliseconds(120))
        #expect(opened.map(\.path) == ["/reader/status/123"])
        #expect(replies.map(\.path) == ["/reader/status/123"])
        for name in ["more", "repost", "share"] {
            _ = try await harness.evalDict("""
            (() => {
              const trigger = document.getElementById('\(name)');
              trigger.click();
              const other = document.createElement('div');
              other.setAttribute('role','menu');
              other.setAttribute('data-slot','xds-menu-content');
              other.setAttribute('aria-labelledby','unrelated');
              other.innerHTML='<div role="menuitem">Wrong</div>';
              document.body.append(other);
              const menu=other.cloneNode(true);
              menu.id='choices';
              menu.setAttribute('aria-labelledby',trigger.id);
              menu.innerHTML='<div role="menuitem">Copy link</div>';
              document.body.append(menu);
              return {};
            })()
            """)
            try await Task.sleep(for: .milliseconds(100))
            let request = try #require(menus.last)
            #expect(request.items.first?.title == "Copy link")
            #expect(request.isShareMenu == (name == "share"))
            #expect(request.postURL?.path == "/reader/status/123")
            await engine.cancelNativeMenu(request.id)
            _ = try await harness.evalDict("(()=>{document.querySelectorAll('[role=menu]').forEach(n=>n.remove());return {}})()")
        }
        #expect(menus.count == 3)
    }

    @Test("A requested compact thread reply opens only the matching post's editor")
    func compactReplyEditor() async throws {
        let harness = try await FixtureHarness()
        defer { harness.cleanup() }
        let post = try #require(URL(string: "https://x.com/reader/status/123"))
        let html = """
        <div data-app-frame><main><article>
          <a data-base-ui-tooltip-trigger href="/reader/status/123">1h</a>
          <div role="group"><div data-engagement-action="reply"><button id="open">Reply</button></div></div>
        </article></main><nav data-bottom-bar><a href="/home">Home</a><a href="/notifications">Alerts</a></nav></div>
        """
        try await harness.loadFixture(html: html, url: post.absoluteString)
        _ = try await harness.evalDict("""
        (() => {document.getElementById('open').onclick=()=>{
          const box=document.createElement('textarea');document.body.append(box);box.focus();
        };return {}})()
        """)
        harness.engine.focusReplyBox(forPost: post)
        try await Task.sleep(for: .milliseconds(200))
        let result = try await harness.evalDict("({count:document.querySelectorAll('textarea').length, focused:document.activeElement?.tagName})")
        #expect(result["count"] as? Int == 1)
        #expect(result["focused"] as? String == "TEXTAREA")
    }

    @Test("Post ⋯ and Repost menus hide before paint, open natively, and fall back to X's menu")
    func nativePostMenus() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.menus.\(UUID().uuidString)",
                opensMenusNatively: true
            )
        )
        defer { harness.cleanup() }

        var received: [XNativeMenuRequest] = []
        harness.engine.onNativeMenu = { received.append($0) }

        // X's markup as read from x.com: the menu opens in #layers next to a full-screen backdrop.
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <div id="react-root">
            <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
            <main role="main"><div>
              <div data-testid="primaryColumn">
                <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
                <div data-testid="cellInnerDiv">
                  <article data-testid="tweet">
                    <a href="/alice/status/101"><time>1h</time></a>
                    <button id="other-menu" aria-haspopup="menu" aria-expanded="false">Grok</button>
                    <div role="group">
                      <button data-testid="retweet" aria-haspopup="menu" aria-expanded="false">Repost</button>
                      <button aria-label="Share post" aria-haspopup="menu" aria-expanded="false">Share</button>
                    </div>
                    <button data-testid="caret" aria-label="More" aria-haspopup="menu" aria-expanded="false">⋯</button>
                  </article>
                </div>
              </div>
            </div></main>
            <div id="layers"></div>
          </div>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")

        // X's own behavior, installed in the page's world (the fixture's CSP blocks page scripts).
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          window.__picked = [];
          window.__stuck = false;
          const menus = {
            caret: '<div role="menuitem" tabindex="0"><span>Not interested in this post</span></div>' +
                   '<div role="menuitem" tabindex="0" data-testid="block"><span>Block @alice</span></div>' +
                   '<a role="menuitem" href="/i/lists/add_member"><span>Add/remove from Lists</span></a>',
            retweet: '<div role="menuitem" tabindex="0" data-testid="retweetConfirm"><span>Repost</span></div>' +
                     '<a role="menuitem" href="/compose/post"><span>Quote</span></a>',
            other: '<div role="menuitem" tabindex="0"><span>Ask Grok</span></div>',
            share: '<div role="menuitem" tabindex="0"><span>Send via Chat</span></div>' +
                   '<div role="menuitem" tabindex="0"><span>Copy link</span></div>' +
                   '<div role="menuitem" tabindex="0"><span>Share post via …</span></div>',
          };
          window.__activation = [];
          const wire = (button, key) => button.addEventListener('click', () => {
            if (button.getAttribute('aria-expanded') === 'true') {
              if (!window.__stuck) button.__close();
              return;
            }
            button.setAttribute('aria-expanded', 'true');
            const layer = document.createElement('div');
            layer.innerHTML = '<div><div role="group"><div><div class="backdrop"></div><div role="menu">' + menus[key] + '</div></div></div></div>';
            const close = () => { layer.remove(); button.setAttribute('aria-expanded', 'false'); };
            button.__close = close;
            layer.querySelector('.backdrop').addEventListener('click', () => { if (!window.__stuck) close(); });
            for (const item of layer.querySelectorAll('[role="menuitem"]')) {
              item.addEventListener('click', (event) => {
                event.preventDefault();
                // Copy link and Share via need the user's click (clipboard, navigator.share).
                window.__activation.push(navigator.userActivation ? navigator.userActivation.isActive : 'unknown');
                window.__picked.push(item.textContent);
                close();
              });
            }
            document.getElementById('layers').appendChild(layer);
          });
          wire(document.querySelector('[data-testid="caret"]'), 'caret');
          wire(document.querySelector('[data-testid="retweet"]'), 'retweet');
          wire(document.getElementById('other-menu'), 'other');
          wire(document.querySelector('[aria-label="Share post"]'), 'share');
        })()
        """#, in: nil, contentWorld: .page)

        // Clicks a button the way X sees it and reports the menu's opacity before anything could paint.
        func open(_ selector: String) async throws -> [String: Any] {
            let raw = try await harness.engine.webView.callAsyncJavaScript(#"""
            const button = document.querySelector(selector);
            button.click();
            const atMicrotask = await new Promise((resolve) => queueMicrotask(() => {
              const menu = document.querySelector('#layers [role="menu"]');
              resolve(menu ? getComputedStyle(menu).opacity : 'none');
            }));
            return { atMicrotask, expanded: button.getAttribute('aria-expanded') };
            """#, arguments: ["selector": selector], in: nil, contentWorld: .page)
            return try #require(raw as? [String: Any])
        }
        func pageState() async throws -> [String: Any] {
            let raw = try await harness.engine.webView.evaluateJavaScript(#"""
            (() => {
              const menu = document.querySelector('#layers [role="menu"]');
              return { open: !!menu, opacity: menu ? getComputedStyle(menu).opacity : 'none', picked: window.__picked.join('|') };
            })()
            """#, in: nil, contentWorld: .page)
            return try #require(raw as? [String: Any])
        }

        // 1. The ⋯ menu is hidden before paint and sent to the app with its items and button.
        let opened = try await open(#"[data-testid="caret"]"#)
        #expect(opened["atMicrotask"] as? String == "0")
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 1 }
        let caretMenu = try #require(received.last)
        #expect(caretMenu.items.map(\.title) == ["Not interested in this post", "Block @alice", "Add/remove from Lists"])
        #expect(caretMenu.items[1].testID == "block")
        #expect(caretMenu.items.map(\.symbolName) == ["hand.thumbsdown", "nosign", "list.bullet"])
        #expect(caretMenu.anchor.width > 0 && caretMenu.anchor.height > 0)
        #expect(caretMenu.isShareMenu == false)
        #expect(caretMenu.postURL?.absoluteString == "https://x.com/alice/status/101")

        // 2. A pick clicks X's real item; X closes its menu.
        #expect(await harness.engine.beginNativeMenu(caretMenu.id))
        await harness.engine.finishNativeMenu(caretMenu.id, choice: 1)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["open"] as? Bool == false }
        #expect(try await pageState()["picked"] as? String == "Block @alice")

        // 3. Dismissing closes X's menu through its button, picking nothing.
        _ = try await open(#"[data-testid="caret"]"#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 2 }
        let dismissed = try #require(received.last)
        #expect(await harness.engine.beginNativeMenu(dismissed.id))
        await harness.engine.finishNativeMenu(dismissed.id, choice: nil)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["open"] as? Bool == false }
        #expect(try await pageState()["picked"] as? String == "Block @alice")

        // 4. Repost: same path; the menu's items keep X's ids.
        _ = try await open(#"[data-testid="retweet"]"#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 3 }
        let repost = try #require(received.last)
        #expect(repost.items.map(\.title) == ["Repost", "Quote"])
        #expect(repost.items.map(\.symbolName) == ["arrow.2.squarepath", "quote.bubble"])
        #expect(await harness.engine.beginNativeMenu(repost.id))
        await harness.engine.finishNativeMenu(repost.id, choice: 0)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["open"] as? Bool == false }
        #expect(try await pageState()["picked"] as? String == "Block @alice|Repost")

        // 4b. Share: the button without a test id; the picked item runs with the user's click.
        let shareOpened = try await open(#"[aria-label="Share post"]"#)
        #expect(shareOpened["atMicrotask"] as? String == "0")
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 4 }
        let share = try #require(received.last)
        #expect(share.items.map(\.title) == ["Send via Chat", "Copy link", "Share post via …"])
        #expect(share.items.map(\.symbolName) == ["bubble", "link", "square.and.arrow.up"])
        // The app adds Open Post in Safari to this menu: it knows it is the Share menu and its post.
        #expect(share.isShareMenu)
        #expect(share.postURL?.absoluteString == "https://x.com/alice/status/101")
        #expect(await harness.engine.beginNativeMenu(share.id))
        await harness.engine.finishNativeMenu(share.id, choice: 1)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["open"] as? Bool == false }
        #expect(try await pageState()["picked"] as? String == "Block @alice|Repost|Copy link")
        let activation = try await harness.engine.webView.evaluateJavaScript("String(window.__activation[window.__activation.length - 1])", in: nil, contentWorld: .page) as? String
        #expect(activation == "true")

        // 5. No answer from the app: X's menu shows again within about a second, and stays usable.
        _ = try await open(#"[data-testid="caret"]"#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 5 }
        let unanswered = try #require(received.last)
        try await harness.waitUntil(timeoutSeconds: 2.5) { (try? await pageState())?["opacity"] as? String == "1" }
        #expect(try await pageState()["open"] as? Bool == true)
        #expect(await harness.engine.beginNativeMenu(unanswered.id) == false)
        _ = try await open(#"[data-testid="caret"]"#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["open"] as? Bool == false }

        // 6. A menu that does not close is shown again, never left open but hidden.
        _ = try await harness.engine.webView.evaluateJavaScript("window.__stuck = true", in: nil, contentWorld: .page)
        _ = try await open(#"[data-testid="caret"]"#)
        try await harness.waitUntil(timeoutSeconds: 2.0) { received.count == 6 }
        let stuck = try #require(received.last)
        #expect(await harness.engine.beginNativeMenu(stuck.id))
        await harness.engine.finishNativeMenu(stuck.id, choice: nil)
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await pageState())?["opacity"] as? String == "1" }
        _ = try await harness.engine.webView.evaluateJavaScript(
            "window.__stuck = false; document.querySelector('[data-testid=\"caret\"]').__close()",
            in: nil, contentWorld: .page
        )

        // 7. Other menus stay X's own.
        let other = try await open("#other-menu")
        #expect(other["atMicrotask"] as? String == "1")
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(received.count == 6)
        _ = try await open("#other-menu")

        // 8. With the app unable to show it (no handler), X's menu shows again at once.
        harness.engine.onNativeMenu = nil
        _ = try await open(#"[data-testid="caret"]"#)
        try await harness.waitUntil(timeoutSeconds: 0.6) { (try? await pageState())?["opacity"] as? String == "1" }
        _ = try await open(#"[data-testid="caret"]"#)
        harness.engine.onNativeMenu = { received.append($0) }

        // 9. Turned off: X's menu shows as usual.
        harness.engine.setOpensMenusNatively(false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let off = try await open(#"[data-testid="caret"]"#)
        #expect(off["atMicrotask"] as? String == "1")
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(received.count == 6)
    }
    @Test("Reports the icon of X's own sidebar Grok link once per page")
    func reportsGrokSidebarIcon() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.grokicon.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        var icons: [XNavIcon] = []
        harness.engine.onGrokIcon = { icons.append($0) }

        // A made-up shape stands in for X's icon.
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner">
            <button data-testid="SideNav_AccountSwitcher_Button">Me</button>
            <nav><a href="/i/grok" aria-label="Grok"><svg viewBox="0 0 24 24"><path d="M2 2h20v20H2z"></path></svg></a></nav>
          </header>
          <main role="main"><div data-testid="primaryColumn">
            <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        try await harness.waitUntil(timeoutSeconds: 2.0) { !icons.isEmpty }
        #expect(icons.first == XNavIcon(viewBox: "0 0 24 24", pathData: "M2 2h20v20H2z"))
        _ = await harness.engine.evaluateMinimalBridge(trigger: "again")
        try? await Task.sleep(nanoseconds: 150_000_000)
        #expect(icons.count == 1)

        // X draws a selected variant on the Grok page and for a link marked current: never read those.
        try await harness.loadFixture(html: html, url: "https://x.com/i/grok")
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(icons.count == 1)
        let currentLink = html.replacingOccurrences(of: #"aria-label="Grok""#, with: #"aria-label="Grok" aria-current="page""#)
        try await harness.loadFixture(html: currentLink, url: "https://x.com/home")
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(icons.count == 1)
    }
    @Test("Each post gets one Open in New Panel button left of Grok, which opens the post without opening it here")
    func openInNewPanelButton() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.openpanel.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        var opened: [URL] = []
        harness.engine.onOpenURLInNewWindow = { opened.append($0) }

        // The header line as read from x.com: a row with the name and a column wrapper, which holds a row of
        // icon slots (X's Grok button, then ⋯).
        // X often draws ⋯ first and adds Grok a moment later (#late); some posts have no Grok at all (#plain).
        func post(_ id: String, _ handle: String, _ number: Int, grok: Bool) -> String {
            let grokSlot = grok ? #"<div><button aria-label="Grok actions"><svg></svg></button></div>"# : ""
            return """
            <article data-testid="tweet" id="\(id)"><div class="body"><div class="line"><div data-testid="User-Name"><a href="/\(handle)">\(handle)</a><a href="/\(handle)/status/\(number)"><time>1h</time></a></div><div class="stack"><div class="row">\(grokSlot)<div class="slot"><button data-testid="caret" aria-label="More"><div><svg></svg></div></button></div></div></div></div><div>Text</div><div role="group"><button data-testid="reply"></button><button data-testid="like"></button></div></div></article>
            """
        }
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div data-testid="primaryColumn">
            <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
            \(post("post", "alice", 101, grok: true))
            \(post("late", "bob", 202, grok: false))
            \(post("plain", "carol", 303, grok: false))
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        // The fixture's CSP allows no style sheets, so x.com's layout is set here; the next pass of the
        // bridge then has to move the button into the icon row.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        for (const [selector, direction] of [['.line', 'row'], ['.stack', 'column'], ['.row', 'row'], ['.slot', 'row']]) {
          for (const element of document.querySelectorAll(selector)) {
            element.style.display = 'flex';
            element.style.flexDirection = direction;
          }
        }
        document.querySelector('main').appendChild(document.createElement('div'));
        0;
        """#, in: nil, contentWorld: .page)
        _ = try await harness.engine.webView.evaluateJavaScript(
            "window.__articleClicks = 0; document.getElementById('post').addEventListener('click', () => window.__articleClicks++);",
            in: nil, contentWorld: .page
        )
        // For each post: how many buttons, and whether ours sits in the icon group, before Grok and ⋯.
        func layout() async throws -> [String: [String: Any]] {
            let json = try await harness.engine.webView.evaluateJavaScript(#"""
            JSON.stringify(Object.fromEntries([...document.querySelectorAll('article')].map(a => {
              const ours = a.querySelector('[data-xmin-open-panel]');
              const before = (x, y) => !!(x && y && (x.compareDocumentPosition(y) & Node.DOCUMENT_POSITION_FOLLOWING));
              const grok = a.querySelector('[aria-label="Grok actions"]');
              return [a.id, {
                count: a.querySelectorAll('[data-xmin-open-panel]').length,
                inLine: !!(ours && ours.parentElement.classList.contains('row')),
                afterName: before(a.querySelector('[data-testid="User-Name"]'), ours) && !(ours && ours.closest('[data-testid="User-Name"]')),
                leftOfGrok: grok ? before(ours, grok) : true,
                leftOfCaret: before(ours, a.querySelector('[data-testid="caret"]')),
                label: ours ? ours.querySelector('button').title : '',
              }];
            })))
            """#, in: nil, contentWorld: .page) as? String ?? "{}"
            return (try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]]) ?? [:]
        }
        func placedOnce(_ ids: [String]) async -> Bool {
            guard let state = try? await layout() else { return false }
            return ids.allSatisfy { id in
                let post = state[id] ?? [:]
                return post["count"] as? Int == 1 && post["inLine"] as? Bool == true && post["afterName"] as? Bool == true
                    && post["leftOfGrok"] as? Bool == true && post["leftOfCaret"] as? Bool == true
            }
        }

        try await harness.waitUntil(timeoutSeconds: 2.0) { await placedOnce(["post", "late", "plain"]) }
        #expect(try await layout()["post"]?["label"] as? String == "Open in New Panel")

        // X adds the Grok button after ⋯, here in front of everything in the group: the button moves back
        // to the front, still one, still left of Grok, and then stays put.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const row = document.querySelector('#late .row');
          const slot = document.createElement('div');
          slot.innerHTML = '<button aria-label="Grok actions"><svg></svg></button>';
          row.insertBefore(slot, row.firstElementChild);
        })()
        """#, in: nil, contentWorld: .page)
        try await harness.waitUntil(timeoutSeconds: 2.0) { await placedOnce(["late"]) }
        #expect(await placedOnce(["post", "late", "plain"]))
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        window.__moves = 0;
        new MutationObserver(records => { window.__moves += records.length; })
          .observe(document.querySelector('main'), { childList: true, subtree: true });
        document.querySelector('main').appendChild(document.createElement('div'));
        0;
        """#, in: nil, contentWorld: .page)
        try await Task.sleep(nanoseconds: 300_000_000)
        let moves = try await harness.engine.webView.evaluateJavaScript("window.__moves", in: nil, contentWorld: .page) as? Int
        #expect(moves == 1) // the node added above; placement moved nothing

        // X re-renders a header line without the button: it comes back, once.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        (() => {
          const old = document.querySelector('#post .line');
          const fresh = old.cloneNode(true);
          fresh.querySelector('[data-xmin-open-panel]').remove();
          old.replaceWith(fresh);
        })()
        """#, in: nil, contentWorld: .page)
        try await harness.waitUntil(timeoutSeconds: 2.0) { await placedOnce(["post"]) }

        // A click opens the post as a new panel and never reaches the post (which would open it here).
        _ = try await harness.engine.webView.evaluateJavaScript(
            "document.querySelector('#post [data-xmin-open-panel] button').click()",
            in: nil, contentWorld: .page
        )
        try await harness.waitUntil(timeoutSeconds: 2.0) { opened.count == 1 }
        #expect(opened.first?.absoluteString == "https://x.com/alice/status/101")
        let articleClicks = try await harness.engine.webView.evaluateJavaScript("window.__articleClicks", in: nil, contentWorld: .page) as? Int
        #expect(articleClicks == 0)
        #expect(harness.engine.currentURL?.path == "/home")
    }
    @Test("⌘V passes to the window only while the page's focus is outside text fields, text areas and editable areas")
    func pasteOutsideTextGoesToWindow() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.paste.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        let webView = harness.engine.webView
        let paste = #selector(NSText.paste(_:))
        // Unknown counts as text: paste stays with the page.
        webView.pageTextFocus = nil
        #expect(webView.responds(to: paste))

        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <main role="main"><div data-testid="primaryColumn">
            <input id="search" type="search"><textarea id="area"></textarea>
            <div id="composer" contenteditable="true"><span id="inner">Hi</span></div>
            <input id="box" type="checkbox"><button id="button">Like</button>
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        try await harness.waitUntil(timeoutSeconds: 2.0) { webView.pageTextFocus == false }
        #expect(!webView.responds(to: paste))
        #expect(webView.responds(to: #selector(NSText.copy(_:))))
        // The action goes on up the chain (in the app: to the window, which opens a copied X link).
        let catcher = PasteCatcher()
        let previous = webView.nextResponder
        webView.nextResponder = catcher
        #expect(webView.tryToPerform(paste, with: nil))
        #expect(catcher.pastes == 1)
        webView.nextResponder = previous

        func focus(_ script: String) async throws {
            _ = try await webView.evaluateJavaScript(script + " 0;", in: nil, contentWorld: .page)
        }
        for field in ["search", "area", "composer"] {
            try await focus("document.getElementById('\(field)').focus();")
            try await harness.waitUntil(timeoutSeconds: 2.0) { webView.pageTextFocus == true }
            #expect(webView.responds(to: paste), "\(field)")
            try await focus("document.activeElement.blur();")
            try await harness.waitUntil(timeoutSeconds: 2.0) { webView.pageTextFocus == false }
            #expect(!webView.responds(to: paste), "\(field)")
        }
        // Buttons and checkboxes take focus but no text.
        for control in ["box", "button"] {
            try await focus("document.getElementById('\(control)').focus();")
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(webView.pageTextFocus == false, "\(control)")
        }
        // Moving straight from one field to another stays text; a focused box taken away is noticed.
        try await focus("document.getElementById('search').focus();")
        try await harness.waitUntil(timeoutSeconds: 2.0) { webView.pageTextFocus == true }
        try await focus("document.getElementById('area').focus();")
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(webView.pageTextFocus == true)
        try await focus("document.getElementById('area').remove();")
        try await harness.waitUntil(timeoutSeconds: 2.0) { webView.pageTextFocus == false }
    }

    @Test("Reply on a post asks the app: a new panel, or X's own reply box here; the post's own page is untouched")
    func replyOpensInNewPanel() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.reply.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        var asked: [URL] = []
        var answer = true
        harness.engine.onReplyInPanel = { post in
            asked.append(post)
            return answer
        }

        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div data-testid="primaryColumn">
            <div role="tablist"><div role="tab" aria-selected="true">For you</div></div>
            <article data-testid="tweet" id="post"><a href="/alice/status/101"><time>1h</time></a>
              <div role="group"><button data-testid="reply" aria-label="Reply"><svg></svg></button></div></article>
          </div></main>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        // X's own reply box stands in as a page-world click handler on the button.
        _ = try await harness.engine.webView.evaluateJavaScript(
            "window.__replyBoxes = 0; document.querySelector('[data-testid=reply]').addEventListener('click', () => window.__replyBoxes++); 0;",
            in: nil, contentWorld: .page
        )
        func clickReply() async throws {
            _ = try await harness.engine.webView.evaluateJavaScript(
                "document.querySelector('#post [data-testid=reply]').click(); 0;", in: nil, contentWorld: .page
            )
        }
        func replyBoxes() async throws -> Int {
            try await harness.engine.webView.evaluateJavaScript("window.__replyBoxes", in: nil, contentWorld: .page) as? Int ?? -1
        }

        // Room for a column: the post goes there, and X's reply box never opens here.
        try await clickReply()
        try await harness.waitUntil(timeoutSeconds: 2.0) { asked.count == 1 }
        #expect(asked.first?.absoluteString == "https://x.com/alice/status/101")
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(try await replyBoxes() == 0)

        // Five columns: the app says no, and the click reaches X's reply box here.
        answer = false
        try await clickReply()
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await replyBoxes()) == 1 }
        #expect(asked.count == 2)

        // No app answering: X's reply box, as before.
        harness.engine.onReplyInPanel = nil
        try await clickReply()
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await replyBoxes()) == 2 }

        // On the post's own page its reply box is already there: X handles Reply directly.
        harness.engine.onReplyInPanel = { post in
            asked.append(post)
            return true
        }
        _ = try await harness.engine.webView.evaluateJavaScript(
            "history.pushState({}, '', '/alice/status/101'); 0;", in: nil, contentWorld: .page
        )
        try await clickReply()
        try await harness.waitUntil(timeoutSeconds: 2.0) { (try? await replyBoxes()) == 3 }
        #expect(asked.count == 2)
    }

    @Test("A new reply panel focuses the post's own reply box once the page shows that post")
    func replyPanelFocusesReplyBox() async throws {
        let harness = try await FixtureHarness(
            options: MinimalXEngineOptions(
                initialMinimalModeEnabled: true,
                initialHideInlineComposer: true,
                healthCheckDelaySeconds: 0,
                isInspectable: false,
                presentPopupWindows: false,
                ruleListIdentifier: "local.minimalx.replyfocus.\(UUID().uuidString)"
            )
        )
        defer { harness.cleanup() }
        let html = """
        <!doctype html><html><head>\(Self.strictCSPMeta)</head><body>
          <header role="banner"><button data-testid="SideNav_AccountSwitcher_Button">Me</button></header>
          <main role="main"><div data-testid="primaryColumn"><div id="thread"></div></div></main>
          <div role="dialog"><div data-testid="tweetTextarea_0" contenteditable="true" role="textbox" id="modal"></div></div>
        </body></html>
        """
        try await harness.loadFixture(html: html, url: "https://x.com/home")
        func focusedID() async throws -> String {
            try await harness.engine.webView.evaluateJavaScript("document.activeElement ? document.activeElement.id : ''", in: nil, contentWorld: .page) as? String ?? ""
        }

        harness.engine.focusReplyBox(forPost: URL(string: "https://x.com/alice/status/101")!)
        // Another post's page with a reply box: not this one, so nothing is focused.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        history.pushState({}, '', '/bob/status/202');
        document.getElementById('thread').innerHTML = '<div data-testid="tweetTextarea_0" contenteditable="true" role="textbox" id="other"></div>';
        0;
        """#, in: nil, contentWorld: .page)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(try await focusedID() != "other")
        #expect(try await focusedID() != "modal")

        // The page moves to the post and draws its reply box a moment later: that box gets the focus.
        _ = try await harness.engine.webView.evaluateJavaScript(#"""
        history.pushState({}, '', '/alice/status/101');
        document.getElementById('thread').innerHTML = '';
        setTimeout(() => {
          document.getElementById('thread').innerHTML = '<div data-testid="tweetTextarea_0" contenteditable="true" role="textbox" id="reply"></div>';
        }, 200);
        0;
        """#, in: nil, contentWorld: .page)
        try await harness.waitUntil(timeoutSeconds: 3.0) { (try? await focusedID()) == "reply" }
    }
}

/// Stands in for the window in the responder chain: counts the pastes the web view passed on.
@MainActor
private final class PasteCatcher: NSResponder {
    var pastes = 0
    @objc func paste(_ sender: Any?) { pastes += 1 }
}
