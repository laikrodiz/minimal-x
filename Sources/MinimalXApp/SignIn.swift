import AppKit
import MinimalXCore
import WebKit

/// Covers the reader during session checks. Only one window hosts the live sign-in view.
@MainActor
final class SessionCover: NSView {
    let signInButton = NSButton(title: "Continue sign-in here", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for item in [signInButton, spinner] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
            NSLayoutConstraint.activate([
                item.centerXAnchor.constraint(equalTo: centerXAnchor),
                item.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        setChecking(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    func setChecking(_ checking: Bool) {
        signInButton.isHidden = checking
        if checking { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
}

/// One X-owned form shared across windows. Moving the view preserves the current step.
@MainActor
final class SignInView: NSView {
    private let hostLabel = NSTextField(labelWithString: "x.com")
    private let retry = NSButton(title: "Retry", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private var engine: MinimalXWebEngine?
    private var starting: Task<Void, Never>?
    var onSignedIn: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        retry.target = self
        retry.action = #selector(start)
        retry.isHidden = true
        hostLabel.font = .systemFont(ofSize: 12, weight: .medium)
        hostLabel.textColor = .secondaryLabelColor
        hostLabel.lineBreakMode = .byTruncatingMiddle
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for item in [hostLabel, spinner, retry] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            hostLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            hostLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: 20),
            hostLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            retry.centerXAnchor.constraint(equalTo: centerXAnchor),
            retry.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func draw(_ dirtyRect: NSRect) {
        (isDark ? NSColor.black : NSColor.white).setFill()
        dirtyRect.fill()
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        (superview as? SessionCover)?.signInButton.isHidden = false
        (newSuperview as? SessionCover)?.signInButton.isHidden = true
    }

    func present(in cover: SessionCover) {
        if superview !== cover {
            removeFromSuperview()
            frame = cover.bounds
            cover.addSubview(self)
        }
        if let engine {
            window?.makeFirstResponder(engine.webView)
        } else if starting == nil {
            start()
        }
    }

    func stop() {
        starting?.cancel()
        engine?.webView.stopLoading()
        engine?.tearDown()
        engine = nil
        removeFromSuperview()
    }

    @objc private func start() {
        retry.isHidden = true
        spinner.startAnimation(nil)
        hostLabel.stringValue = "x.com"
        if let engine {
            engine.webView.isHidden = true
            engine.loadURL(XURLPolicy.signInURL)
            return
        }
        starting = Task { [weak self] in
            do {
                // X can paint Home in this view before we switch back to the reader.
                // Arm hiding at document start. Login and challenge pages keep X's UI.
                let options = MinimalXEngineOptions(initialMinimalModeEnabled: true,
                    initialHideInlineComposer: false, startCovered: false, autoRestoreMinimalAfterLogin: false)
                let login = try await MinimalXWebEngine.make(options: options, onExternalOpenURL: LinkRouter.openOutside)
                guard let self, !Task.isCancelled else {
                    login.tearDown()
                    return
                }
                engine = login
                let web = login.webView
                web.translatesAutoresizingMaskIntoConstraints = false
                web.isHidden = true
                addSubview(web)
                NSLayoutConstraint.activate([
                    web.centerXAnchor.constraint(equalTo: centerXAnchor),
                    web.widthAnchor.constraint(equalToConstant: MinimalXColumnLayout.columnWidth),
                    web.topAnchor.constraint(equalTo: topAnchor, constant: 40),
                    web.bottomAnchor.constraint(equalTo: bottomAnchor)
                ])
                login.onCloseRequested = { [weak self] in self?.start() }
                login.onDidFinishNavigation = { [weak self] in self?.showPage() }
                login.onStateChange = { [weak self] in self?.update() }
                login.onBannerChange = { [weak self] _ in self?.update() }
                await login.loadURLEnsuringThemeCookie(XURLPolicy.signInURL, resolvedDark: isDark)
            } catch {
                self?.showError()
            }
        }
    }

    private func showError() {
        spinner.stopAnimation(nil)
        hostLabel.stringValue = "Couldn’t load X"
        engine?.webView.isHidden = true
        retry.isHidden = false
    }

    private func showPage() {
        guard let web = engine?.webView, web.isHidden else { return }
        spinner.stopAnimation(nil)
        retry.isHidden = true
        web.isHidden = false
        window?.makeFirstResponder(web)
    }

    private func update() {
        guard let engine else { return }
        if case .navigationError = engine.bannerState {
            showError()
            return
        }
        if engine.sessionStatus == .signedIn {
            onSignedIn?()
            return
        }
        hostLabel.stringValue = engine.currentURL?.host ?? "x.com"
        if engine.lastPageState != nil { showPage() }
    }
}
