import Cocoa

enum StatusBarRenderer {
    static let standardItemWidth: CGFloat = 62
    static let compactItemWidth: CGFloat = 42
    static let waveItemWidth: CGFloat = 22
    static let itemHeight: CGFloat = 22

    static func itemWidth(for style: DisplayStyle) -> CGFloat {
        switch style {
        case .standard: return standardItemWidth
        case .compact: return compactItemWidth
        case .wave: return waveItemWidth
        }
    }

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .semibold)
    private static let unitFont = NSFont.systemFont(ofSize: 8.0, weight: .medium)

    private static let rightParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byClipping
        return style
    }()

    private static let leftParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = .byClipping
        return style
    }()

    private static func splitSpeed(_ text: String) -> (value: String, unit: String) {
        guard let spaceIdx = text.firstIndex(of: " ") else {
            return (text, "")
        }
        let value = String(text[..<spaceIdx])
        let unit = String(text[text.index(after: spaceIdx)...])
        return (value, unit)
    }

    private static var isCurrentDrawingDark: Bool {
        NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func drawArrow(
        style: ArrowStyle,
        isUp: Bool,
        center: CGPoint,
        color: CGColor,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        let sign: CGFloat = isUp ? 1.0 : -1.0

        switch style {
        case .arrow:
            // Lucide / MingCute inspired balanced linear arrow with soft rounded caps
            let halfH: CGFloat = 3.0
            let wingW: CGFloat = 2.45
            let wingDrop: CGFloat = 2.35
            let tipY = center.y + sign * halfH
            let tailY = center.y - sign * halfH

            let path = CGMutablePath()
            path.move(to: CGPoint(x: center.x, y: tailY))
            path.addLine(to: CGPoint(x: center.x, y: tipY))
            path.move(to: CGPoint(x: center.x - wingW, y: tipY - sign * wingDrop))
            path.addLine(to: CGPoint(x: center.x, y: tipY))
            path.addLine(to: CGPoint(x: center.x + wingW, y: tipY - sign * wingDrop))

            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1.15)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()

        case .triangle:
            // MingCute / Phosphor inspired wide solid triangle with soft rounded vertices
            let halfW: CGFloat = 2.85
            let hTop: CGFloat = 2.15
            let hBot: CGFloat = 1.85
            let cornerRadius: CGFloat = 0.72

            let p0 = CGPoint(x: center.x, y: center.y + sign * hTop)
            let p1 = CGPoint(x: center.x + halfW, y: center.y - sign * hBot)
            let p2 = CGPoint(x: center.x - halfW, y: center.y - sign * hBot)

            func insetPoint(from a: CGPoint, toward b: CGPoint, distance: CGFloat) -> CGPoint {
                let dx = b.x - a.x
                let dy = b.y - a.y
                let len = max(0.0001, hypot(dx, dy))
                return CGPoint(x: a.x + dx / len * distance, y: a.y + dy / len * distance)
            }

            let path = CGMutablePath()
            path.move(to: insetPoint(from: p0, toward: p1, distance: cornerRadius))
            path.addLine(to: insetPoint(from: p1, toward: p0, distance: cornerRadius))
            path.addQuadCurve(to: insetPoint(from: p1, toward: p2, distance: cornerRadius), control: p1)
            path.addLine(to: insetPoint(from: p2, toward: p1, distance: cornerRadius))
            path.addQuadCurve(to: insetPoint(from: p2, toward: p0, distance: cornerRadius), control: p2)
            path.addLine(to: insetPoint(from: p0, toward: p2, distance: cornerRadius))
            path.addQuadCurve(to: insetPoint(from: p0, toward: p1, distance: cornerRadius), control: p0)
            path.closeSubpath()

            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()
        }

        ctx.restoreGState()
    }

    /// Draws the signature dual flowing wave curves (mirroring the Wave app icon geometry).
    /// Upper curve represents upload; lower curve represents download.
    static func drawWaveMark(
        startX: CGFloat,
        endX: CGFloat,
        midY: CGFloat,
        separation: CGFloat,
        amplitude: CGFloat,
        lineWidth: CGFloat,
        upperColor: CGColor,
        lowerColor: CGColor,
        in ctx: CGContext
    ) {
        let steps = 48
        func strokeCurve(yCenter: CGFloat, phase: CGFloat, color: CGColor) {
            let path = CGMutablePath()
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let x = startX + (endX - startX) * t
                let envelope = sin(t * .pi)
                let y = yCenter + sin(t * .pi * 2.0 + phase) * amplitude * (0.45 + 0.55 * envelope)
                if i == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Draw lower (download) then upper (upload) for balanced layering
        strokeCurve(yCenter: midY - separation, phase: 0.95, color: lowerColor)
        strokeCurve(yCenter: midY + separation, phase: 0.15, color: upperColor)
    }

    /// Crisp vector side-by-side preview of an arrow style for inline menu display (`NSTextAttachment`),
    /// matching the menu bar vector geometry 1:1 and automatically adapting to Light/Dark appearance when colored.
    static func menuInlinePreviewAttachment(
        for style: ArrowStyle,
        color: NSColor,
        colored: Bool = false
    ) -> NSTextAttachment {
        let size = NSSize(width: 19, height: 12)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = isCurrentDrawingDark
            let upColor = colored ? WavePalette.uploadColor(isDark: isDark).withAlphaComponent(0.92).cgColor : color.cgColor
            let downColor = colored ? WavePalette.downloadColor(isDark: isDark).cgColor : color.cgColor

            let scale: CGFloat
            switch style {
            case .arrow: scale = 1.22
            case .triangle: scale = 1.32
            }
            let centerY = size.height * 0.5

            ctx.saveGState()
            ctx.translateBy(x: 4.8, y: centerY)
            ctx.scaleBy(x: scale, y: scale)
            drawArrow(style: style, isUp: true, center: .zero, color: upColor, in: ctx)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.translateBy(x: 14.2, y: centerY)
            ctx.scaleBy(x: scale, y: scale)
            drawArrow(style: style, isUp: false, center: .zero, color: downColor, in: ctx)
            ctx.restoreGState()

            return true
        }
        image.isTemplate = false

        let attachment = NSTextAttachment()
        attachment.image = image
        // Align 12pt image vertical center (6.0) to 13pt menu font optical midline (~4.3pt above baseline).
        attachment.bounds = NSRect(x: 0, y: -1.7, width: size.width, height: size.height)
        return attachment
    }

    /// Crisp dual-wave vector preview for the Display -> Wave menu row (`NSTextAttachment`).
    static func menuWavePreviewAttachment(
        color: NSColor,
        colored: Bool = false
    ) -> NSTextAttachment {
        let size = NSSize(width: 19, height: 12)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = isCurrentDrawingDark
            let upperColor: CGColor
            let lowerColor: CGColor
            if colored {
                upperColor = WavePalette.uploadColor(isDark: isDark).withAlphaComponent(0.94).cgColor
                lowerColor = WavePalette.downloadColor(isDark: isDark).cgColor
            } else {
                upperColor = color.cgColor
                lowerColor = color.withAlphaComponent(0.58).cgColor
            }
            drawWaveMark(
                startX: 2.0,
                endX: 17.0,
                midY: size.height * 0.5,
                separation: 2.25,
                amplitude: 1.75,
                lineWidth: 1.25,
                upperColor: upperColor,
                lowerColor: lowerColor,
                in: ctx
            )
            return true
        }
        image.isTemplate = false

        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: -1.7, width: size.width, height: size.height)
        return attachment
    }

    private static func drawSpeedRow(
        _ text: String,
        rowCenterY: CGFloat,
        valueRectX: CGFloat,
        valueWidth: CGFloat,
        unitRectX: CGFloat,
        unitWidth: CGFloat,
        valueColor: NSColor,
        unitColor: NSColor
    ) {
        let (value, unit) = splitSpeed(text)
        let boxHeight: CGFloat = 11.0
        let baselineY = rowCenterY - valueFont.capHeight * 0.5

        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: valueColor,
            .paragraphStyle: rightParagraph
        ]
        let valueRect = NSRect(
            x: valueRectX,
            y: baselineY + valueFont.ascender - boxHeight,
            width: valueWidth,
            height: boxHeight
        )
        NSAttributedString(string: value, attributes: valueAttrs).draw(in: valueRect)

        if !unit.isEmpty {
            let unitAttrs: [NSAttributedString.Key: Any] = [
                .font: unitFont,
                .foregroundColor: unitColor,
                .paragraphStyle: leftParagraph
            ]
            let unitRect = NSRect(
                x: unitRectX,
                y: baselineY + unitFont.ascender - boxHeight,
                width: unitWidth,
                height: boxHeight
            )
            NSAttributedString(string: unit, attributes: unitAttrs).draw(in: unitRect)
        }
    }

    private static func drawOfflineDash(centerY: CGFloat, startX: CGFloat, endX: CGFloat, color: CGColor, in ctx: CGContext) {
        ctx.saveGState()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: startX, y: centerY))
        path.addLine(to: CGPoint(x: endX, y: centerY))
        ctx.addPath(path)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Renders a crisp Retina image for the macOS menu bar.
    /// - Monochrome (`coloredIcons == false`): true macOS template image (`isTemplate = true`).
    /// - Colored (`coloredIcons == true`): dynamic appearance-aware image sharing `WavePalette` with the dropdown menu.
    /// - Standard (`62pt`): preserved 3-column grid (`KB/s`, `Kbps`).
    /// - Compact (`42pt`): optically tight 3-column grid for single-letter units (`K`, `M`, `G`), sized to exact SF Pro glyph bounds.
    /// - Wave (`22pt`): optically centered twin-wave icon matching system Wi-Fi / Battery height & weight.
    static func render(
        uploadText: String,
        downloadText: String,
        arrowStyle: ArrowStyle,
        displayStyle: DisplayStyle = .standard,
        coloredIcons: Bool = false,
        isOffline: Bool = false
    ) -> NSImage {
        let width = itemWidth(for: displayStyle)
        let size = NSSize(width: width, height: itemHeight)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = isCurrentDrawingDark
            let inkBase: NSColor = coloredIcons
                ? (isDark ? NSColor.white : NSColor.black)
                : NSColor.black

            if displayStyle == .wave {
                let upperColor: CGColor
                let lowerColor: CGColor
                if coloredIcons {
                    let alpha: CGFloat = isOffline ? 0.36 : 0.96
                    upperColor = WavePalette.uploadColor(isDark: isDark).withAlphaComponent(alpha).cgColor
                    lowerColor = WavePalette.downloadColor(isDark: isDark).withAlphaComponent(isOffline ? 0.36 : 1.0).cgColor
                } else {
                    upperColor = inkBase.withAlphaComponent(isOffline ? 0.36 : 0.95).cgColor
                    lowerColor = inkBase.withAlphaComponent(isOffline ? 0.24 : 0.58).cgColor
                }
                drawWaveMark(
                    startX: 3.0,
                    endX: width - 3.0,
                    midY: itemHeight * 0.5,
                    separation: 2.75,
                    amplitude: 2.2,
                    lineWidth: 1.35,
                    upperColor: upperColor,
                    lowerColor: lowerColor,
                    in: ctx
                )
                return true
            }

            let midY = itemHeight * 0.5
            let rowSpread: CGFloat = 5.0
            let topCenterY = midY + rowSpread
            let bottomCenterY = midY - rowSpread

            let arrowCenterX: CGFloat
            let valueX: CGFloat
            let unitX: CGFloat
            let columnGap: CGFloat
            switch displayStyle {
            case .standard:
                arrowCenterX = 5.0
                valueX = 9.0
                unitX = 38.5
                columnGap = 2.0
            case .compact:
                // Measured SF Pro bounds: max 3-digit+dot value ("99.9"/"8.88") = 21.77pt, max unit ("M") = 7.29pt.
                // Left arrow edge = 1.47pt; clean ~2.2pt arrow-to-digit gap; right "M" edge = 40.79pt -> symmetric ~1.3pt margins in 42pt.
                arrowCenterX = 4.5
                valueX = 9.5
                unitX = 33.5
                columnGap = 1.5
            case .wave:
                return true
            }
            let valueWidth = unitX - columnGap - valueX
            let unitWidth = width - unitX

            let upArrowColor: CGColor
            let downArrowColor: CGColor
            if coloredIcons {
                let upAlpha: CGFloat = isOffline ? 0.38 : 0.94
                let downAlpha: CGFloat = isOffline ? 0.38 : 1.0
                upArrowColor = WavePalette.uploadColor(isDark: isDark).withAlphaComponent(upAlpha).cgColor
                downArrowColor = WavePalette.downloadColor(isDark: isDark).withAlphaComponent(downAlpha).cgColor
            } else {
                let monoAlpha: CGFloat = isOffline ? 0.36 : 0.92
                upArrowColor = inkBase.withAlphaComponent(monoAlpha).cgColor
                downArrowColor = inkBase.withAlphaComponent(monoAlpha).cgColor
            }

            if isOffline {
                drawArrow(style: arrowStyle, isUp: true, center: CGPoint(x: arrowCenterX, y: topCenterY), color: upArrowColor, in: ctx)
                drawArrow(style: arrowStyle, isUp: false, center: CGPoint(x: arrowCenterX, y: bottomCenterY), color: downArrowColor, in: ctx)

                let dashWidth: CGFloat = (displayStyle == .standard) ? 12.0 : 10.0
                let contentMidX = (valueX + 2.0 + width - 3.0) * 0.5
                let dashStartX = round((contentMidX - dashWidth * 0.5) * 2.0) * 0.5
                let dashEndX = dashStartX + dashWidth
                let dashColor = inkBase.withAlphaComponent(0.42).cgColor
                drawOfflineDash(centerY: topCenterY, startX: dashStartX, endX: dashEndX, color: dashColor, in: ctx)
                drawOfflineDash(centerY: bottomCenterY, startX: dashStartX, endX: dashEndX, color: dashColor, in: ctx)
                return true
            }

            drawArrow(style: arrowStyle, isUp: true, center: CGPoint(x: arrowCenterX, y: topCenterY), color: upArrowColor, in: ctx)
            drawArrow(style: arrowStyle, isUp: false, center: CGPoint(x: arrowCenterX, y: bottomCenterY), color: downArrowColor, in: ctx)

            let valueColor = coloredIcons
                ? inkBase.withAlphaComponent(isDark ? 0.96 : 0.90)
                : NSColor.black
            let unitColor = coloredIcons
                ? inkBase.withAlphaComponent(isDark ? 0.72 : 0.68)
                : NSColor.black.withAlphaComponent(0.72)

            drawSpeedRow(
                uploadText,
                rowCenterY: topCenterY,
                valueRectX: valueX,
                valueWidth: valueWidth,
                unitRectX: unitX,
                unitWidth: unitWidth,
                valueColor: valueColor,
                unitColor: unitColor
            )

            drawSpeedRow(
                downloadText,
                rowCenterY: bottomCenterY,
                valueRectX: valueX,
                valueWidth: valueWidth,
                unitRectX: unitX,
                unitWidth: unitWidth,
                valueColor: valueColor,
                unitColor: unitColor
            )

            return true
        }
        image.isTemplate = !coloredIcons
        return image
    }
}
