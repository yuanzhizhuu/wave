import Cocoa

private final class GlassCardPanel: NSPanel {
    var onDismissClick: (() -> Void)?
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        if let onCancel {
            onCancel()
        } else {
            close()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let onDismissClick {
            onDismissClick()
        } else {
            super.mouseDown(with: event)
        }
    }
}

/// Liquid Glass update UI:
/// - Up-to-date: AirPods-style top-center auto-fading glass pill HUD (zero focus theft).
/// - Update available / Error: Minimal floating Liquid Glass card with macOS 26 large capsule buttons.
final class UpdateWindowController: NSWindowController {
    enum Mode {
        case updateAvailable(currentVersion: String, release: ReleaseInfo)
        case upToDate(currentVersion: String)
        case error(message: String)
    }

    private var onDownload: (() -> Void)?
    private var onSkip: (() -> Void)?
    private var onOpenReleases: (() -> Void)?
    private var autoDismissWorkItem: DispatchWorkItem?
    private var presentationToken: Int = 0

    convenience init() {
        let panel = GlassCardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 44),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Disable macOS's built-in borderless window shadow, which adds a harsh 1px black outline.
        // We render a soft, borderless ambient shadow around the Liquid Glass view instead.
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.level = .floating
        panel.animationBehavior = .none
        self.init(window: panel)
        panel.onCancel = { [weak self] in
            self?.dismissImmediately()
        }
    }

    func present(
        mode: Mode,
        onDownload: (() -> Void)? = nil,
        onSkip: (() -> Void)? = nil,
        onOpenReleases: (() -> Void)? = nil
    ) {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        presentationToken &+= 1
        let token = presentationToken

        self.onDownload = onDownload
        self.onSkip = onSkip
        self.onOpenReleases = onOpenReleases

        guard let panel = window as? GlassCardPanel else { return }

        // Flush any in-flight fade-out animation before re-presenting.
        panel.orderOut(nil)
        panel.alphaValue = 1

        switch mode {
        case .upToDate(let currentVersion):
            presentUpToDatePill(in: panel, currentVersion: currentVersion, token: token)
        case .updateAvailable(let currentVersion, let release):
            presentInteractiveCard(
                in: panel,
                mode: .updateAvailable(currentVersion: currentVersion, release: release),
                width: release.notes.isEmpty ? 300 : 332
            )
        case .error(let message):
            presentInteractiveCard(
                in: panel,
                mode: .error(message: message),
                width: 300
            )
        }
    }

    // MARK: - 1. AirPods-Style Auto-Fading Glass Pill HUD

    private static let shadowInset: CGFloat = 22

    private func presentUpToDatePill(in panel: GlassCardPanel, currentVersion: String, token: Int) {
        let (inner, heightConstraint) = buildPillView(currentVersion: currentVersion)
        inner.layoutSubtreeIfNeeded()
        let natural = inner.fittingSize
        let pillHeight: CGFloat = 44
        let pillWidth = max(210, ceil(natural.width))
        let cardSize = NSSize(width: pillWidth, height: pillHeight)
        heightConstraint.isActive = false

        let (wrapped, windowSize) = wrapInLiquidGlass(inner, cardSize: cardSize, cornerRadius: pillHeight * 0.5)

        panel.isMovableByWindowBackground = false
        panel.onDismissClick = { [weak self] in
            self?.fadeOutAndClose(token: token)
        }
        panel.setContentSize(windowSize)
        panel.contentView = wrapped

        let targetOrigin = topCenterOrigin(for: windowSize)
        panel.setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y + 6))
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(targetOrigin)
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOutAndClose(token: token)
        }
        autoDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: workItem)
    }

    private func fadeOutAndClose(token: Int) {
        guard presentationToken == token, let panel = window else { return }
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.30
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.presentationToken == token else { return }
            panel.orderOut(nil)
            panel.alphaValue = 1
        })
    }

    private func buildPillView(currentVersion: String) -> (NSView, NSLayoutConstraint) {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)

        let heightConstraint = container.heightAnchor.constraint(equalToConstant: 44)
        NSLayoutConstraint.activate([
            heightConstraint,
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        let icon = makeAppIcon(size: 24)
        row.addArrangedSubview(icon)

        let label = NSTextField(labelWithString: "")
        let attributed = NSMutableAttributedString(
            string: L("update.up_to_date_title"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]
        )
        attributed.append(NSAttributedString(
            string: "  v\(currentVersion)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        ))
        label.attributedStringValue = attributed
        row.addArrangedSubview(label)

        return (container, heightConstraint)
    }

    // MARK: - 2. Interactive Liquid Glass Card (Update Available / Error)

    private func presentInteractiveCard(in panel: GlassCardPanel, mode: Mode, width: CGFloat) {
        let (inner, widthConstraint) = buildCardView(for: mode, width: width)
        inner.layoutSubtreeIfNeeded()
        let cardSize = NSSize(width: width, height: ceil(inner.fittingSize.height))
        widthConstraint.isActive = false

        let (wrapped, windowSize) = wrapInLiquidGlass(inner, cardSize: cardSize, cornerRadius: 26)

        panel.isMovableByWindowBackground = true
        panel.onDismissClick = nil
        panel.setContentSize(windowSize)
        panel.contentView = wrapped
        positionOpticalCenter(panel)

        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func buildCardView(for mode: Mode, width: CGFloat) -> (NSView, NSLayoutConstraint) {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let widthConstraint = container.widthAnchor.constraint(equalToConstant: width)
        widthConstraint.isActive = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -22),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20)
        ])

        let icon = makeAppIcon(size: 52)
        stack.addArrangedSubview(icon)
        stack.setCustomSpacing(12, after: icon)

        switch mode {
        case .updateAvailable(let currentVersion, let release):
            let title = makeTitle(L("update.window_available_title"))
            stack.addArrangedSubview(title)
            stack.setCustomSpacing(5, after: title)

            let diff = NSTextField(labelWithString: "")
            diff.attributedStringValue = makeVersionDiff(current: currentVersion, latest: release.version)
            stack.addArrangedSubview(diff)

            if !release.notes.isEmpty {
                stack.setCustomSpacing(14, after: diff)
                let notes = makeNotesView(release.notes, width: width - 44)
                stack.addArrangedSubview(notes)
                notes.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(18, after: notes)
            } else {
                stack.setCustomSpacing(20, after: diff)
            }

            let row = makeLargeButtonRow(
                secondary: makeLargeButton(title: L("update.later"), primary: false, key: "\u{1b}", action: #selector(handleClose)),
                primary: makeLargeButton(title: L("update.download"), primary: true, key: "\r", action: #selector(handleDownload))
            )
            stack.addArrangedSubview(row)
            stack.setCustomSpacing(10, after: row)

            let skip = NSButton(title: "", target: self, action: #selector(handleSkip))
            skip.isBordered = false
            skip.attributedTitle = NSAttributedString(
                string: L("update.skip"),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            )
            stack.addArrangedSubview(skip)

        case .error(let message):
            let title = makeTitle(L("update.error_title"))
            stack.addArrangedSubview(title)
            stack.setCustomSpacing(5, after: title)

            let detail = NSTextField(wrappingLabelWithString: String(format: L("update.error_body"), message))
            detail.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            detail.textColor = .secondaryLabelColor
            detail.alignment = .center
            detail.maximumNumberOfLines = 3
            stack.addArrangedSubview(detail)
            detail.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(20, after: detail)

            let row = makeLargeButtonRow(
                secondary: makeLargeButton(title: L("alert.ok"), primary: false, key: "\u{1b}", action: #selector(handleClose)),
                primary: makeLargeButton(title: L("update.open_releases"), primary: true, key: "\r", action: #selector(handleOpenReleases))
            )
            stack.addArrangedSubview(row)

        case .upToDate:
            break
        }

        return (container, widthConstraint)
    }

    // MARK: - Glass Wrapper & Positioning

    private func wrapInLiquidGlass(
        _ inner: NSView,
        cardSize: NSSize,
        cornerRadius: CGFloat
    ) -> (NSView, NSSize) {
        let pad = Self.shadowInset
        let windowSize = NSSize(width: cardSize.width + pad * 2, height: cardSize.height + pad * 2)
        let host = NSView(frame: NSRect(origin: .zero, size: windowSize))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let cardRect = NSRect(origin: NSPoint(x: pad, y: pad), size: cardSize)

        // Soft, borderless ambient shadow cast from the exact rounded silhouette (zero harsh black rim).
        let shadowHost = NSView(frame: cardRect)
        shadowHost.wantsLayer = true
        if let shadowLayer = shadowHost.layer {
            shadowLayer.backgroundColor = NSColor.clear.cgColor
            shadowLayer.shadowColor = NSColor.black.cgColor
            shadowLayer.shadowOpacity = 0.24
            shadowLayer.shadowRadius = 12
            shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
            shadowLayer.shadowPath = CGPath(
                roundedRect: CGRect(origin: .zero, size: cardSize),
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )
        }
        host.addSubview(shadowHost)

        let innerFrame = NSRect(origin: .zero, size: cardSize)
        inner.translatesAutoresizingMaskIntoConstraints = true
        inner.frame = innerFrame
        inner.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: cardRect)
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = inner
            host.addSubview(glass)
        } else {
            let effect = NSVisualEffectView(frame: cardRect)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.5
            effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            effect.addSubview(inner)
            host.addSubview(effect)
        }

        return (host, windowSize)
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    }

    private func topCenterOrigin(for windowSize: NSSize) -> NSPoint {
        guard let visibleFrame = activeScreen()?.visibleFrame else {
            return NSPoint(x: 200, y: 600)
        }
        let x = visibleFrame.midX - windowSize.width * 0.5
        let y = visibleFrame.maxY - windowSize.height + Self.shadowInset - 20
        return NSPoint(x: round(x), y: round(y))
    }

    private func positionOpticalCenter(_ window: NSWindow) {
        guard let visibleFrame = activeScreen()?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let x = visibleFrame.midX - size.width * 0.5
        let y = visibleFrame.midY - size.height * 0.5 + visibleFrame.height * 0.06
        window.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    // MARK: - Components

    private func makeAppIcon(size: CGFloat) -> NSImageView {
        let iv = NSImageView()
        iv.image = NSApp.applicationIconImage
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: size),
            iv.heightAnchor.constraint(equalToConstant: size)
        ])
        return iv
    }

    private func makeTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        return label
    }

    private func makeVersionDiff(current: String, latest: String) -> NSAttributedString {
        let mono = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let str = NSMutableAttributedString(
            string: "v\(current)",
            attributes: [.font: mono, .foregroundColor: NSColor.secondaryLabelColor]
        )
        str.append(NSAttributedString(
            string: "  →  ",
            attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.tertiaryLabelColor]
        ))
        str.append(NSAttributedString(
            string: "v\(latest)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor.controlAccentColor
            ]
        ))
        return str
    }

    private func makeNotesView(_ notes: String, width: CGFloat) -> NSScrollView {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5
        paragraph.paragraphSpacing = 3.5

        let attributed = NSAttributedString(
            string: notes,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
        )

        let bounds = attributed.boundingRect(
            with: NSSize(width: width - 4, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let height = min(116, max(32, ceil(bounds.height) + 4))

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        textView.minSize = NSSize(width: width, height: 0)
        textView.maxSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        textView.textStorage?.setAttributedString(attributed)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }

    private func makeLargeButtonRow(secondary: NSButton, primary: NSButton) -> NSStackView {
        let row = NSStackView(views: [secondary, primary])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return row
    }

    private func makeLargeButton(title: String, primary: Bool, key: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .large
        btn.keyEquivalent = key
        if primary {
            btn.bezelColor = .controlAccentColor
        }
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        return btn
    }

    // MARK: - Actions

    @objc private func handleDownload() {
        dismissImmediately()
        onDownload?()
    }

    @objc private func handleSkip() {
        dismissImmediately()
        onSkip?()
    }

    @objc private func handleOpenReleases() {
        dismissImmediately()
        onOpenReleases?()
    }

    @objc private func handleClose() {
        dismissImmediately()
    }

    private func dismissImmediately() {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        presentationToken &+= 1
        window?.orderOut(nil)
        window?.alphaValue = 1
    }
}
