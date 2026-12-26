import Cocoa

/// Single source of truth for Liquid Glass update card & HUD pill geometry (`4 / 8 pt` spatial rhythm,
/// exact concentric inner radius `R_inner = R_outer - padding`, and shadow clearance derived from blur radius).
private enum UpdateWindowLayout {
    // Card geometry & concentric corner radii
    static let cardCompactWidth: CGFloat = 300
    static let cardExpandedWidth: CGFloat = 332
    static let cardCornerRadius: CGFloat = 24                  // 6 × 4 pt floating glass silhouette
    static let cardHorizontalPadding: CGFloat = 16             // 4 × 4 pt horizontal breathing margin
    static let cardTopPadding: CGFloat = 24                    // 6 × 4 pt optical top cushion
    static let cardBottomPadding: CGFloat = 20                 // 5 × 4 pt bottom cushion under controls
    static let notesCornerRadius: CGFloat = cardCornerRadius - cardHorizontalPadding // Concentric 8 pt (24 - 16)

    // Vertical stack rhythm inside card (4 / 8 pt multiples)
    static let cardIconSize: CGFloat = 52
    static let iconToTitleGap: CGFloat = 12
    static let titleToSubtitleGap: CGFloat = 4
    static let subtitleToNotesGap: CGFloat = 16
    static let notesToActionsGap: CGFloat = 16
    static let subtitleToActionsGap: CGFloat = 20
    static let actionsToSkipGap: CGFloat = 8
    static let buttonRowSpacing: CGFloat = 12
    static let buttonMinWidth: CGFloat = 96

    // Notes scroll container
    static let notesContentInsetX: CGFloat = 12
    static let notesContentInsetY: CGFloat = 8
    static let notesLineSpacing: CGFloat = 4
    static let notesMinContentWidth: CGFloat = 120
    static let notesMinHeight: CGFloat = 28
    static let notesMaxHeight: CGFloat = 120
    static let notesMeasureSlop: CGFloat = 4

    // Skip link button
    static let skipCornerRadius: CGFloat = 6
    static let skipHorizontalPad: CGFloat = 16
    static let skipVerticalPad: CGFloat = 6

    // Up-to-date HUD pill
    static let pillHeight: CGFloat = 44                        // HIG comfortable HUD pill height
    static let pillMinWidth: CGFloat = 212
    static let pillInitialWidth: CGFloat = 260
    static let pillIconSize: CGFloat = 24
    static let pillLeadingPadding: CGFloat = 12
    static let pillTrailingPadding: CGFloat = 16               // Optical balance for text vs circular icon
    static let pillItemSpacing: CGFloat = 8
    static let pillTopMargin: CGFloat = 20

    // Ambient shadow & motion
    static let shadowRadius: CGFloat = 12
    static let shadowOffsetY: CGFloat = -4
    static let shadowInset: CGFloat = shadowRadius * 2.0       // 24 pt clearance prevents blur clipping
    static let pillEnterOffsetY: CGFloat = 6
    static let pillExitOffsetY: CGFloat = 4
    static let pillEnterDuration: TimeInterval = 0.24
    static let pillExitDuration: TimeInterval = 0.26
    static let pillAutoDismissDelay: TimeInterval = 2.2
    static let cardFadeDuration: TimeInterval = 0.18
    static let opticalCenterLiftRatio: CGFloat = 0.06
}

private final class GlassCardPanel: NSPanel {
    var allowsKeyFocus: Bool = true
    var onDismissClick: (() -> Void)?
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { allowsKeyFocus }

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

private final class AdaptiveVisualEffectView: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAdaptiveBorder()
    }

    override func layout() {
        super.layout()
        applyAdaptiveBorder()
    }

    func applyAdaptiveBorder() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.borderWidth = 0.5
        layer?.borderColor = (
            isDark
                ? NSColor.white.withAlphaComponent(0.18)
                : NSColor.black.withAlphaComponent(0.10)
        ).cgColor
    }
}

private final class ConcentricNotesContainerView: NSView {
    init(cornerRadius: CGFloat = UpdateWindowLayout.notesCornerRadius) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.055 : 0.038).cgColor
            layer.borderWidth = 0.5
            layer.borderColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.08).cgColor
        }
    }
}

private final class SkipLinkButton: NSButton {
    private var isHovered = false
    private let labelText: String

    init(title: String, target: AnyObject?, action: Selector?) {
        self.labelText = title
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = UpdateWindowLayout.skipCornerRadius
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(
            width: ceil(base.width) + UpdateWindowLayout.skipHorizontalPad,
            height: ceil(base.height) + UpdateWindowLayout.skipVerticalPad
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        attributedTitle = NSAttributedString(
            string: labelText,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: isHovered ? NSColor.labelColor : NSColor.secondaryLabelColor
            ]
        )
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isHovered
                ? NSColor.labelColor.withAlphaComponent(0.07).cgColor
                : NSColor.clear.cgColor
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
            contentRect: NSRect(x: 0, y: 0, width: UpdateWindowLayout.pillInitialWidth, height: UpdateWindowLayout.pillHeight),
            styleMask: [.borderless, .nonactivatingPanel],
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
        stealFocus: Bool = true,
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
                width: release.notes.isEmpty ? UpdateWindowLayout.cardCompactWidth : UpdateWindowLayout.cardExpandedWidth,
                stealFocus: stealFocus
            )
        case .error(let message):
            presentInteractiveCard(
                in: panel,
                mode: .error(message: message),
                width: UpdateWindowLayout.cardCompactWidth,
                stealFocus: stealFocus
            )
        }
    }

    // MARK: - 1. AirPods-Style Auto-Fading Glass Pill HUD

    private func presentUpToDatePill(in panel: GlassCardPanel, currentVersion: String, token: Int) {
        let (inner, heightConstraint) = buildPillView(currentVersion: currentVersion)
        inner.layoutSubtreeIfNeeded()
        let natural = inner.fittingSize
        let pillHeight = UpdateWindowLayout.pillHeight
        let pillWidth = max(UpdateWindowLayout.pillMinWidth, ceil(natural.width))
        let cardSize = NSSize(width: pillWidth, height: pillHeight)
        heightConstraint.isActive = false

        let (wrapped, windowSize) = wrapInLiquidGlass(inner, cardSize: cardSize, cornerRadius: pillHeight * 0.5)

        panel.allowsKeyFocus = false
        panel.isMovableByWindowBackground = false
        panel.onDismissClick = { [weak self] in
            self?.fadeOutAndClose(token: token)
        }
        panel.setContentSize(windowSize)
        panel.contentView = wrapped

        let targetOrigin = topCenterOrigin(for: windowSize)
        panel.setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y + UpdateWindowLayout.pillEnterOffsetY))
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = UpdateWindowLayout.pillEnterDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(targetOrigin)
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOutAndClose(token: token)
        }
        autoDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + UpdateWindowLayout.pillAutoDismissDelay, execute: workItem)
    }

    private func fadeOutAndClose(token: Int) {
        guard presentationToken == token, let panel = window else { return }
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil

        let exitOrigin = NSPoint(x: panel.frame.origin.x, y: panel.frame.origin.y + UpdateWindowLayout.pillExitOffsetY)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = UpdateWindowLayout.pillExitDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrameOrigin(exitOrigin)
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
        row.spacing = UpdateWindowLayout.pillItemSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)

        let heightConstraint = container.heightAnchor.constraint(equalToConstant: UpdateWindowLayout.pillHeight)
        NSLayoutConstraint.activate([
            heightConstraint,
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: UpdateWindowLayout.pillLeadingPadding),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -UpdateWindowLayout.pillTrailingPadding),
            row.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        let icon = makeAppIcon(size: UpdateWindowLayout.pillIconSize)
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

    private func presentInteractiveCard(in panel: GlassCardPanel, mode: Mode, width: CGFloat, stealFocus: Bool) {
        let (inner, widthConstraint) = buildCardView(for: mode, width: width)
        inner.layoutSubtreeIfNeeded()
        let cardSize = NSSize(width: width, height: ceil(inner.fittingSize.height))
        widthConstraint.isActive = false

        let (wrapped, windowSize) = wrapInLiquidGlass(
            inner,
            cardSize: cardSize,
            cornerRadius: UpdateWindowLayout.cardCornerRadius
        )

        // `.nonactivatingPanel` + `orderFrontRegardless()` never steals focus on background auto-prompt,
        // while keeping `allowsKeyFocus = true` lets Esc/Return work once the user actively clicks the card.
        panel.allowsKeyFocus = true
        panel.isMovableByWindowBackground = true
        panel.onDismissClick = nil
        panel.setContentSize(windowSize)
        panel.contentView = wrapped
        positionOpticalCenter(panel)

        panel.alphaValue = 0
        if stealFocus {
            NSApp.activate(ignoringOtherApps: true)
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = UpdateWindowLayout.cardFadeDuration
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
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: UpdateWindowLayout.cardTopPadding),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: UpdateWindowLayout.cardHorizontalPadding),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -UpdateWindowLayout.cardHorizontalPadding),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -UpdateWindowLayout.cardBottomPadding)
        ])

        let icon = makeAppIcon(size: UpdateWindowLayout.cardIconSize)
        stack.addArrangedSubview(icon)
        stack.setCustomSpacing(UpdateWindowLayout.iconToTitleGap, after: icon)

        switch mode {
        case .updateAvailable(let currentVersion, let release):
            let title = makeTitle(L("update.window_available_title"))
            stack.addArrangedSubview(title)
            stack.setCustomSpacing(UpdateWindowLayout.titleToSubtitleGap, after: title)

            let diff = NSTextField(labelWithString: "")
            diff.attributedStringValue = makeVersionDiff(current: currentVersion, latest: release.version)
            stack.addArrangedSubview(diff)

            if !release.notes.isEmpty {
                stack.setCustomSpacing(UpdateWindowLayout.subtitleToNotesGap, after: diff)
                let notes = makeNotesView(
                    release.notes,
                    width: width - UpdateWindowLayout.cardHorizontalPadding * 2
                )
                stack.addArrangedSubview(notes)
                notes.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(UpdateWindowLayout.notesToActionsGap, after: notes)
            } else {
                stack.setCustomSpacing(UpdateWindowLayout.subtitleToActionsGap, after: diff)
            }

            let row = makeLargeButtonRow(
                secondary: makeLargeButton(title: L("update.later"), primary: false, key: "\u{1b}", action: #selector(handleClose)),
                primary: makeLargeButton(title: L("update.download"), primary: true, key: "\r", action: #selector(handleDownload))
            )
            stack.addArrangedSubview(row)
            stack.setCustomSpacing(UpdateWindowLayout.actionsToSkipGap, after: row)

            let skip = SkipLinkButton(title: L("update.skip"), target: self, action: #selector(handleSkip))
            stack.addArrangedSubview(skip)

        case .error(let message):
            let title = makeTitle(L("update.error_title"))
            stack.addArrangedSubview(title)
            stack.setCustomSpacing(UpdateWindowLayout.titleToSubtitleGap, after: title)

            let detail = NSTextField(wrappingLabelWithString: String(format: L("update.error_body"), message))
            detail.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            detail.textColor = .secondaryLabelColor
            detail.alignment = .center
            detail.maximumNumberOfLines = 3
            stack.addArrangedSubview(detail)
            detail.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(UpdateWindowLayout.subtitleToActionsGap, after: detail)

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
        let pad = UpdateWindowLayout.shadowInset
        let windowSize = NSSize(width: cardSize.width + pad * 2, height: cardSize.height + pad * 2)
        let host = NSView(frame: NSRect(origin: .zero, size: windowSize))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let cardRect = NSRect(origin: NSPoint(x: pad, y: pad), size: cardSize)

        // Soft, borderless ambient shadow strictly outside the glass silhouette:
        // mask out the glass interior so Liquid Glass refracts the real desktop/windows cleanly without a dark backing.
        let shadowHost = NSView(frame: NSRect(origin: .zero, size: windowSize))
        shadowHost.wantsLayer = true
        if let shadowContainer = shadowHost.layer {
            shadowContainer.backgroundColor = NSColor.clear.cgColor

            let shadowLayer = CALayer()
            shadowLayer.frame = shadowContainer.bounds
            shadowLayer.backgroundColor = NSColor.clear.cgColor
            shadowLayer.shadowColor = NSColor.black.cgColor
            shadowLayer.shadowOpacity = 0.22
            shadowLayer.shadowRadius = UpdateWindowLayout.shadowRadius
            shadowLayer.shadowOffset = CGSize(width: 0, height: UpdateWindowLayout.shadowOffsetY)
            shadowLayer.shadowPath = CGPath(
                roundedRect: cardRect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )
            shadowContainer.addSublayer(shadowLayer)

            let cutoutRect = cardRect.insetBy(dx: 0.5, dy: 0.5)
            let cutoutRadius = max(0, cornerRadius - 0.5)
            let maskPath = CGMutablePath()
            maskPath.addRect(shadowContainer.bounds)
            maskPath.addRoundedRect(in: cutoutRect, cornerWidth: cutoutRadius, cornerHeight: cutoutRadius)

            let cutoutMask = CAShapeLayer()
            cutoutMask.frame = shadowContainer.bounds
            cutoutMask.fillRule = .evenOdd
            cutoutMask.fillColor = NSColor.black.cgColor
            cutoutMask.path = maskPath
            shadowContainer.mask = cutoutMask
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
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = true
            }
            glass.contentView = inner
            host.addSubview(glass)
        } else {
            let effect = AdaptiveVisualEffectView(frame: cardRect)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.cornerCurve = .continuous
            effect.layer?.masksToBounds = true
            effect.applyAdaptiveBorder()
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
        let y = visibleFrame.maxY - windowSize.height + UpdateWindowLayout.shadowInset - UpdateWindowLayout.pillTopMargin
        return NSPoint(x: round(x), y: round(y))
    }

    private func positionOpticalCenter(_ window: NSWindow) {
        guard let visibleFrame = activeScreen()?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let x = visibleFrame.midX - size.width * 0.5
        let y = visibleFrame.midY - size.height * 0.5 + visibleFrame.height * UpdateWindowLayout.opticalCenterLiftRatio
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
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.tertiaryLabelColor,
                .baselineOffset: 0.5
            ]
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

    private func makeNotesView(_ notes: String, width: CGFloat) -> NSView {
        let horizontalInset = UpdateWindowLayout.notesContentInsetX
        let verticalInset = UpdateWindowLayout.notesContentInsetY
        let contentWidth = max(UpdateWindowLayout.notesMinContentWidth, width - horizontalInset * 2)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = UpdateWindowLayout.notesLineSpacing
        paragraph.paragraphSpacing = UpdateWindowLayout.notesLineSpacing

        let attributed = NSAttributedString(
            string: notes,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
        )

        let bounds = attributed.boundingRect(
            with: NSSize(width: contentWidth - UpdateWindowLayout.notesMeasureSlop, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let scrollHeight = min(
            UpdateWindowLayout.notesMaxHeight,
            max(UpdateWindowLayout.notesMinHeight, ceil(bounds.height) + UpdateWindowLayout.notesMeasureSlop)
        )

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: scrollHeight))
        textView.minSize = NSSize(width: contentWidth, height: 0)
        textView.maxSize = NSSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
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

        let box = ConcentricNotesContainerView(cornerRadius: UpdateWindowLayout.notesCornerRadius)
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: verticalInset),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -verticalInset),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: horizontalInset),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -horizontalInset),
            scroll.heightAnchor.constraint(equalToConstant: scrollHeight)
        ])

        return box
    }

    private func makeLargeButtonRow(secondary: NSButton, primary: NSButton) -> NSStackView {
        let row = NSStackView(views: [secondary, primary])
        row.orientation = .horizontal
        row.spacing = UpdateWindowLayout.buttonRowSpacing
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
        btn.widthAnchor.constraint(greaterThanOrEqualToConstant: UpdateWindowLayout.buttonMinWidth).isActive = true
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
