import Cocoa

/// Hardware-accelerated copy-to-checkmark icon morph (center-anchored scale + cross-fade + checkmark stroke draw-in).
private final class CopyMorphIconView: NSView {
    private let copyLayer = CAShapeLayer()
    private let checkLayer = CAShapeLayer()
    private var isHovered = false
    private var isChecked = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        guard let root = layer else { return }
        let side: CGFloat = 12.0
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        let box = CGRect(x: 0, y: 0, width: side, height: side)

        // Copy glyph (10x10 optically centered inside 12x12)
        let copyPath = CGMutablePath()
        let ox: CGFloat = 1.0
        let oy: CGFloat = 1.0
        let front = CGRect(x: ox + 2.8, y: oy + 0.8, width: 6.4, height: 6.8)
        copyPath.addRoundedRect(in: front, cornerWidth: 1.4, cornerHeight: 1.4)
        copyPath.move(to: CGPoint(x: ox + 2.4, y: oy + 3.0))
        copyPath.addLine(to: CGPoint(x: ox + 1.4, y: oy + 3.0))
        copyPath.addArc(
            tangent1End: CGPoint(x: ox + 0.6, y: oy + 3.0),
            tangent2End: CGPoint(x: ox + 0.6, y: oy + 4.4),
            radius: 1.2
        )
        copyPath.addLine(to: CGPoint(x: ox + 0.6, y: oy + 8.4))
        copyPath.addArc(
            tangent1End: CGPoint(x: ox + 0.6, y: oy + 9.4),
            tangent2End: CGPoint(x: ox + 2.0, y: oy + 9.4),
            radius: 1.2
        )
        copyPath.addLine(to: CGPoint(x: ox + 6.0, y: oy + 9.4))

        copyLayer.bounds = box
        copyLayer.position = center
        copyLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        copyLayer.path = copyPath
        copyLayer.fillColor = nil
        copyLayer.lineWidth = 1.0
        copyLayer.lineCap = .round
        copyLayer.lineJoin = .round
        copyLayer.opacity = 1.0
        root.addSublayer(copyLayer)

        // Checkmark glyph (non-flipped AppKit coordinates: y grows upward)
        let checkPath = CGMutablePath()
        checkPath.move(to: CGPoint(x: 2.3, y: 5.9))
        checkPath.addLine(to: CGPoint(x: 4.9, y: 3.3))
        checkPath.addLine(to: CGPoint(x: 9.8, y: 8.6))

        checkLayer.bounds = box
        checkLayer.position = center
        checkLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        checkLayer.path = checkPath
        checkLayer.fillColor = nil
        checkLayer.lineWidth = 1.35
        checkLayer.lineCap = .round
        checkLayer.lineJoin = .round
        checkLayer.opacity = 0.0
        checkLayer.strokeEnd = 0.0
        checkLayer.transform = CATransform3DMakeScale(0.76, 0.76, 1.0)
        root.addSublayer(checkLayer)

        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let copyColor: NSColor = isHovered ? .secondaryLabelColor : .tertiaryLabelColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            copyLayer.strokeColor = copyColor.cgColor
            checkLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.88).cgColor
            CATransaction.commit()
        }
    }

    func setChecked(_ checked: Bool, animated: Bool) {
        guard checked != isChecked || !animated else { return }
        isChecked = checked

        copyLayer.removeAllAnimations()
        checkLayer.removeAllAnimations()

        if !animated {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            copyLayer.opacity = checked ? 0.0 : 1.0
            copyLayer.transform = checked ? CATransform3DMakeScale(0.72, 0.72, 1.0) : CATransform3DIdentity
            checkLayer.opacity = checked ? 1.0 : 0.0
            checkLayer.strokeEnd = checked ? 1.0 : 0.0
            checkLayer.transform = checked ? CATransform3DIdentity : CATransform3DMakeScale(0.76, 0.76, 1.0)
            CATransaction.commit()
            return
        }

        let ease = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        let duration: CFTimeInterval = checked ? 0.22 : 0.20

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(ease)

        let copyOpacity = CABasicAnimation(keyPath: "opacity")
        copyOpacity.fromValue = copyLayer.presentation()?.opacity ?? copyLayer.opacity
        copyOpacity.toValue = checked ? Float(0.0) : Float(1.0)
        copyLayer.opacity = checked ? 0.0 : 1.0
        copyLayer.add(copyOpacity, forKey: "opacity")

        let copyTargetTransform = checked ? CATransform3DMakeScale(0.72, 0.72, 1.0) : CATransform3DIdentity
        let copyScale = CABasicAnimation(keyPath: "transform")
        copyScale.fromValue = copyLayer.presentation()?.transform ?? copyLayer.transform
        copyScale.toValue = copyTargetTransform
        copyLayer.transform = copyTargetTransform
        copyLayer.add(copyScale, forKey: "transform")

        let checkOpacity = CABasicAnimation(keyPath: "opacity")
        checkOpacity.fromValue = checkLayer.presentation()?.opacity ?? checkLayer.opacity
        checkOpacity.toValue = checked ? Float(1.0) : Float(0.0)
        checkLayer.opacity = checked ? 1.0 : 0.0
        checkLayer.add(checkOpacity, forKey: "opacity")

        let checkTargetTransform = checked ? CATransform3DIdentity : CATransform3DMakeScale(0.76, 0.76, 1.0)
        let checkScale = CABasicAnimation(keyPath: "transform")
        checkScale.fromValue = checkLayer.presentation()?.transform ?? checkLayer.transform
        checkScale.toValue = checkTargetTransform
        checkLayer.transform = checkTargetTransform
        checkLayer.add(checkScale, forKey: "transform")

        let checkStroke = CABasicAnimation(keyPath: "strokeEnd")
        checkStroke.fromValue = checkLayer.presentation()?.strokeEnd ?? checkLayer.strokeEnd
        checkStroke.toValue = checked ? CGFloat(1.0) : CGFloat(0.0)
        checkLayer.strokeEnd = checked ? 1.0 : 0.0
        checkLayer.add(checkStroke, forKey: "strokeEnd")

        CATransaction.commit()
    }
}

/// Interactive row showing monochrome native SF Symbol + physical interface name + LAN IPv4 with smooth copy morph.
final class NetworkIdentityRowView: NSView {
    private var networkInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: nil,
        bsdName: nil,
        localIPv4: nil
    )
    private let copyIconView = CopyMorphIconView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
    private var isHovered = false
    private var copiedResetWorkItem: DispatchWorkItem?
    private var copiedResetGeneration: UInt64 = 0

    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .medium)
    /// Shared trailing geometry so `layout()` icon placement and `draw(_:)` text truncation stay locked together.
    private static let copyIconSize: CGFloat = 12.0
    private static let copyIconTrailingInset: CGFloat = 5.0
    private static let copyIconLeadingGap: CGFloat = 5.0
    private static let trailingTextPadding: CGFloat = 6.0
    private static let reservedCopyTrailingWidth: CGFloat = copyIconTrailingInset + copyIconSize + copyIconLeadingGap

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(copyIconView)
        updateCopyIconVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        copyIconView.frame = NSRect(
            x: bounds.width - Self.copyIconTrailingInset - Self.copyIconSize,
            y: (bounds.height - Self.copyIconSize) * 0.5,
            width: Self.copyIconSize,
            height: Self.copyIconSize
        )
    }

    private var canCopyIP: Bool {
        !networkInfo.isOffline && (networkInfo.localIPv4?.isEmpty == false)
    }

    private func updateCopyIconVisibility() {
        copyIconView.isHidden = !canCopyIP
    }

    private func cancelCopiedFeedback(animated: Bool) {
        copiedResetGeneration &+= 1
        copiedResetWorkItem?.cancel()
        copiedResetWorkItem = nil
        copyIconView.setChecked(false, animated: animated)
    }

    func update(networkInfo: ActiveNetworkInfo) {
        if self.networkInfo != networkInfo {
            let previousIP = self.networkInfo.localIPv4
            self.networkInfo = networkInfo
            if !canCopyIP {
                isHovered = false
                copyIconView.setHovered(false)
                cancelCopiedFeedback(animated: false)
            } else if previousIP != networkInfo.localIPv4 {
                cancelCopiedFeedback(animated: false)
            }
            updateCopyIconVisibility()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    func resetTransientState() {
        isHovered = false
        copyIconView.setHovered(false)
        cancelCopiedFeedback(animated: false)
        needsDisplay = true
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
        if canCopyIP {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard canCopyIP else { return }
        isHovered = true
        copyIconView.setHovered(true)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered {
            isHovered = false
            copyIconView.setHovered(false)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint),
              canCopyIP,
              let ip = networkInfo.localIPv4 else {
            return
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setString(ip, forType: .string) else {
            cancelCopiedFeedback(animated: true)
            return
        }

        copiedResetWorkItem?.cancel()
        copiedResetGeneration &+= 1
        let generation = copiedResetGeneration
        copyIconView.setChecked(true, animated: true)

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.copiedResetGeneration == generation else { return }
            self.copiedResetWorkItem = nil
            self.copyIconView.setChecked(false, animated: true)
        }
        copiedResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered && canCopyIP {
            let bg = NSBezierPath(roundedRect: bounds, xRadius: 5.5, yRadius: 5.5)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            bg.fill()
        }

        let midY = bounds.height * 0.5
        let leftPad: CGFloat = 5.5

        // Monochrome native SF Symbol (wifi / network / wifi.slash) — zero neon traffic-light green
        let symbolName: String
        if networkInfo.isOffline {
            symbolName = "wifi.slash"
        } else {
            symbolName = networkInfo.isWiFi ? "wifi" : "network"
        }

        let iconSlotWidth: CGFloat = 13.0
        if let baseSymbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(Self.symbolConfig) {
            let tintColor: NSColor = networkInfo.isOffline ? .tertiaryLabelColor : .secondaryLabelColor
            let tinted = NSImage(size: baseSymbol.size, flipped: false) { rect in
                baseSymbol.draw(in: rect)
                tintColor.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            let drawRect = NSRect(
                x: leftPad + (iconSlotWidth - baseSymbol.size.width) * 0.5,
                y: midY - baseSymbol.size.height * 0.5,
                width: baseSymbol.size.width,
                height: baseSymbol.size.height
            )
            tinted.draw(in: drawRect)
        }

        let rightEdge = bounds.width - (canCopyIP ? Self.reservedCopyTrailingWidth : Self.trailingTextPadding)

        // Left text: Interface + LAN IPv4
        let textX = leftPad + iconSlotWidth + 5.5
        let availableWidth = max(20.0, rightEdge - textX)
        let title = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        if networkInfo.isOffline {
            let offlineLabel: String
            if let iface = networkInfo.interfaceDisplayName {
                offlineLabel = "\(iface) · \(L("header.offline"))"
            } else {
                offlineLabel = L("header.offline")
            }
            title.append(NSAttributedString(
                string: offlineLabel,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph
                ]
            ))
        } else {
            let ifaceName = networkInfo.interfaceDisplayName ?? L("header.network")
            let ifaceFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            let ifaceAttrs: [NSAttributedString.Key: Any] = [
                .font: ifaceFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]

            if let ip = networkInfo.localIPv4, !ip.isEmpty {
                let ipFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
                let ipAttrs: [NSAttributedString.Key: Any] = [
                    .font: ipFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph
                ]

                let combined = NSMutableAttributedString(string: ifaceName, attributes: ifaceAttrs)
                combined.append(NSAttributedString(string: "  \(ip)", attributes: ipAttrs))
                let combinedSize = combined.size()

                if combinedSize.width <= availableWidth {
                    let textRect = NSRect(
                        x: textX,
                        y: midY - combinedSize.height * 0.5,
                        width: availableWidth,
                        height: combinedSize.height
                    )
                    combined.draw(in: textRect)
                } else {
                    // Preserve the full LAN IPv4 address when interface names are long (e.g., USB/Thunderbolt Ethernet).
                    let ipAttr = NSAttributedString(string: ip, attributes: ipAttrs)
                    let ipSize = ipAttr.size()
                    let gap: CGFloat = 6.0
                    let ifaceAttr = NSAttributedString(string: ifaceName, attributes: ifaceAttrs)
                    let ifaceSize = ifaceAttr.size()
                    let maxIfaceWidth = max(24.0, availableWidth - ceil(ipSize.width) - gap)
                    let drawnIfaceWidth = min(ceil(ifaceSize.width), maxIfaceWidth)

                    let ifaceY = midY - ifaceSize.height * 0.5
                    let ifaceRect = NSRect(
                        x: textX,
                        y: ifaceY,
                        width: drawnIfaceWidth,
                        height: ifaceSize.height
                    )
                    ifaceAttr.draw(in: ifaceRect)

                    let ipX = textX + drawnIfaceWidth + gap
                    let ipY = ifaceY - ifaceFont.descender + ipFont.descender
                    let ipRect = NSRect(
                        x: ipX,
                        y: ipY,
                        width: max(0, rightEdge - ipX),
                        height: ipSize.height
                    )
                    ipAttr.draw(in: ipRect)
                }
                return
            }

            title.append(NSAttributedString(string: ifaceName, attributes: ifaceAttrs))
        }

        let textSize = title.size()
        let textRect = NSRect(
            x: textX,
            y: midY - textSize.height * 0.5,
            width: availableWidth,
            height: textSize.height
        )
        title.draw(in: textRect)
    }
}
