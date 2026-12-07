import AppKit
import MinimalXCore

/// Compact, non-intrusive status banner displayed above the web view for auth hints,
/// layout drift recovery offers, or load errors.
@MainActor
final class MinimalXBannerView: NSView {
    var onSwitchToFullX: (() -> Void)?
    var onReload: (() -> Void)?
    var onOpenInSafari: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onImportSession: (() -> Void)?

    private let stackView = NSStackView()
    private let iconView = NSImageView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let primaryButton = NSButton(title: "", target: nil, action: nil)
    private let secondaryButton = NSButton(title: "", target: nil, action: nil)
    private let dismissButton = NSButton(title: "", target: nil, action: nil)
    private let separator = NSBox()
    private var heightConstraint: NSLayoutConstraint?

    private var primaryAction: (() -> Void)?
    private var secondaryAction: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
        apply(state: .none)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func apply(state: MinimalXBannerState) {
        switch state {
        case .none:
            isHidden = true
            heightConstraint?.isActive = true
            return

        case .authHint:
            configure(
                symbolName: "person.badge.key",
                tint: .controlAccentColor,
                message: "Use a passkey? Sign in to x.com in Chrome, Safari or Firefox, then bring that session here.",
                primaryTitle: "Import Session…",
                primaryHandler: { [weak self] in self?.onImportSession?() },
                secondaryTitle: nil,
                secondaryHandler: nil,
                showDismiss: true
            )

        case .layoutDriftOffer(let text):
            configure(
                symbolName: "exclamationmark.triangle",
                tint: .systemOrange,
                message: text,
                primaryTitle: "Switch to Full X",
                primaryHandler: { [weak self] in self?.onSwitchToFullX?() },
                secondaryTitle: "Reload",
                secondaryHandler: { [weak self] in self?.onReload?() },
                showDismiss: true
            )

        case .navigationError(let text):
            configure(
                symbolName: "wifi.exclamationmark",
                tint: .systemRed,
                message: text,
                primaryTitle: "Retry",
                primaryHandler: { [weak self] in self?.onReload?() },
                secondaryTitle: "Open in Safari",
                secondaryHandler: { [weak self] in self?.onOpenInSafari?() },
                showDismiss: false
            )

        case .resourceWarning(let text):
            configure(
                symbolName: "exclamationmark.circle",
                tint: .systemOrange,
                message: text,
                primaryTitle: "Reload",
                primaryHandler: { [weak self] in self?.onReload?() },
                secondaryTitle: nil,
                secondaryHandler: nil,
                showDismiss: true
            )
        }

        heightConstraint?.isActive = false
        isHidden = false
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)

        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        messageLabel.font = NSFont.systemFont(ofSize: 12)
        messageLabel.textColor = .labelColor
        messageLabel.maximumNumberOfLines = 2
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureButton(primaryButton, action: #selector(handlePrimaryTap))
        configureButton(secondaryButton, action: #selector(handleSecondaryTap))

        dismissButton.bezelStyle = .inline
        dismissButton.isBordered = false
        dismissButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")
        dismissButton.target = self
        dismissButton.action = #selector(handleDismissTap)
        dismissButton.setContentHuggingPriority(.required, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(iconView)
        stackView.addArrangedSubview(messageLabel)
        stackView.addArrangedSubview(primaryButton)
        stackView.addArrangedSubview(secondaryButton)
        stackView.addArrangedSubview(dismissButton)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stackView)
        addSubview(separator)

        // Gives way while the banner is collapsed to zero height (AppKit logged a conflict otherwise).
        let separatorBottom = separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        separatorBottom.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stackView.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -7),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorBottom,
        ])
    }

    private func configureButton(_ button: NSButton, action: Selector) {
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        button.target = self
        button.action = action
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func configure(
        symbolName: String,
        tint: NSColor,
        message: String,
        primaryTitle: String?,
        primaryHandler: (() -> Void)?,
        secondaryTitle: String?,
        secondaryHandler: (() -> Void)?,
        showDismiss: Bool
    ) {
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.contentTintColor = tint
        messageLabel.stringValue = message

        primaryAction = primaryHandler
        if let primaryTitle {
            primaryButton.title = primaryTitle
            primaryButton.isHidden = false
        } else {
            primaryButton.isHidden = true
        }

        secondaryAction = secondaryHandler
        if let secondaryTitle {
            secondaryButton.title = secondaryTitle
            secondaryButton.isHidden = false
        } else {
            secondaryButton.isHidden = true
        }

        dismissButton.isHidden = !showDismiss
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBannerBackgroundColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBannerBackgroundColor()
    }

    private func updateBannerBackgroundColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    @objc private func handlePrimaryTap() {
        primaryAction?()
    }

    @objc private func handleSecondaryTap() {
        secondaryAction?()
    }

    @objc private func handleDismissTap() {
        onDismiss?()
    }
}
