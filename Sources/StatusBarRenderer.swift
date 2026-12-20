import Cocoa

enum StatusBarRenderer {
    static let standardItemWidth: CGFloat = 62
    static let compactItemWidth: CGFloat = 51
    static let itemHeight: CGFloat = 22

    static func itemWidth(for style: DisplayStyle) -> CGFloat {
        switch style {
        case .standard: return standardItemWidth
        case .compact: return compactItemWidth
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

    private static let valueAttributes: [NSAttributedString.Key: Any] = [
        .font: valueFont,
        .foregroundColor: NSColor.black,
        .paragraphStyle: rightParagraph
    ]

    private static let unitAttributes: [NSAttributedString.Key: Any] = [
        .font: unitFont,
        .foregroundColor: NSColor.black.withAlphaComponent(0.72),
        .paragraphStyle: leftParagraph
    ]

    private static func splitSpeed(_ text: String) -> (value: String, unit: String) {
        guard let spaceIdx = text.firstIndex(of: " ") else {
            return (text, "")
        }
        let value = String(text[..<spaceIdx])
        let unit = String(text[text.index(after: spaceIdx)...])
        return (value, unit)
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

    private static let arrowColor = NSColor.black.withAlphaComponent(0.92).cgColor
    private static let offlineArrowColor = NSColor.black.withAlphaComponent(0.36).cgColor
    private static let offlineDashColor = NSColor.black.withAlphaComponent(0.42).cgColor

    /// Crisp vector side-by-side preview of an arrow style for inline menu display (`NSTextAttachment`),
    /// matching the menu bar vector geometry 1:1 without Unicode font-fallback inconsistencies.
    static func menuInlinePreviewAttachment(
        for style: ArrowStyle,
        color: NSColor
    ) -> NSTextAttachment {
        let size = NSSize(width: 19, height: 12)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let resolvedColor = color.cgColor
            let scale: CGFloat
            switch style {
            case .arrow: scale = 1.22
            case .triangle: scale = 1.32
            }
            let centerY = size.height * 0.5

            ctx.saveGState()
            ctx.translateBy(x: 4.8, y: centerY)
            ctx.scaleBy(x: scale, y: scale)
            drawArrow(style: style, isUp: true, center: .zero, color: resolvedColor, in: ctx)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.translateBy(x: 14.2, y: centerY)
            ctx.scaleBy(x: scale, y: scale)
            drawArrow(style: style, isUp: false, center: .zero, color: resolvedColor, in: ctx)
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

    private static func drawSpeedRow(
        _ text: String,
        rowCenterY: CGFloat,
        valueRectX: CGFloat,
        valueWidth: CGFloat,
        unitRectX: CGFloat,
        unitWidth: CGFloat
    ) {
        let (value, unit) = splitSpeed(text)
        let boxHeight: CGFloat = 11.0
        let baselineY = rowCenterY - valueFont.capHeight * 0.5

        let valueRect = NSRect(
            x: valueRectX,
            y: baselineY + valueFont.ascender - boxHeight,
            width: valueWidth,
            height: boxHeight
        )
        NSAttributedString(string: value, attributes: valueAttributes).draw(in: valueRect)

        if !unit.isEmpty {
            let unitRect = NSRect(
                x: unitRectX,
                y: baselineY + unitFont.ascender - boxHeight,
                width: unitWidth,
                height: boxHeight
            )
            NSAttributedString(string: unit, attributes: unitAttributes).draw(in: unitRect)
        }
    }

    private static func drawOfflineDash(centerY: CGFloat, startX: CGFloat, endX: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: startX, y: centerY))
        path.addLine(to: CGPoint(x: endX, y: centerY))
        ctx.addPath(path)
        ctx.setStrokeColor(offlineDashColor)
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Renders a crisp, template-mode Retina image for the macOS menu bar.
    /// Uses a strict 3-column grid (arrow | right-aligned value | left-aligned unit) with symmetric vertical centers
    /// so digits and unit prefixes stay vertically locked across KB/s, MB/s, GB/s and Kbps, Mbps, Gbps.
    /// Standard mode (`62pt`) is preserved pixel-for-pixel; Compact mode (`51pt`) mirrors the exact same breathing margins.
    static func render(
        uploadText: String,
        downloadText: String,
        arrowStyle: ArrowStyle,
        displayStyle: DisplayStyle = .standard,
        isOffline: Bool = false
    ) -> NSImage {
        let width = itemWidth(for: displayStyle)
        let size = NSSize(width: width, height: itemHeight)
        let image = NSImage(size: size, flipped: false) { _ in
            let midY = itemHeight * 0.5
            let rowSpread: CGFloat = 5.0
            let topCenterY = midY + rowSpread
            let bottomCenterY = midY - rowSpread

            let arrowCenterX: CGFloat = 5.0
            let valueX: CGFloat = 9.0
            let unitX: CGFloat = (displayStyle == .standard) ? 38.5 : 35.0
            let columnGap: CGFloat = 2.0
            let valueWidth = unitX - columnGap - valueX
            let unitWidth = width - unitX

            if isOffline {
                if let ctx = NSGraphicsContext.current?.cgContext {
                    drawArrow(
                        style: arrowStyle,
                        isUp: true,
                        center: CGPoint(x: arrowCenterX, y: topCenterY),
                        color: offlineArrowColor,
                        in: ctx
                    )
                    drawArrow(
                        style: arrowStyle,
                        isUp: false,
                        center: CGPoint(x: arrowCenterX, y: bottomCenterY),
                        color: offlineArrowColor,
                        in: ctx
                    )

                    let dashWidth: CGFloat = 12.0
                    let contentMidX = (valueX + 2.0 + width - 3.5) * 0.5
                    let dashStartX = round((contentMidX - dashWidth * 0.5) * 2.0) * 0.5
                    let dashEndX = dashStartX + dashWidth
                    drawOfflineDash(centerY: topCenterY, startX: dashStartX, endX: dashEndX, in: ctx)
                    drawOfflineDash(centerY: bottomCenterY, startX: dashStartX, endX: dashEndX, in: ctx)
                }
                return true
            }

            if let ctx = NSGraphicsContext.current?.cgContext {
                drawArrow(
                    style: arrowStyle,
                    isUp: true,
                    center: CGPoint(x: arrowCenterX, y: topCenterY),
                    color: arrowColor,
                    in: ctx
                )
                drawArrow(
                    style: arrowStyle,
                    isUp: false,
                    center: CGPoint(x: arrowCenterX, y: bottomCenterY),
                    color: arrowColor,
                    in: ctx
                )
            }

            drawSpeedRow(
                uploadText,
                rowCenterY: topCenterY,
                valueRectX: valueX,
                valueWidth: valueWidth,
                unitRectX: unitX,
                unitWidth: unitWidth
            )

            drawSpeedRow(
                downloadText,
                rowCenterY: bottomCenterY,
                valueRectX: valueX,
                valueWidth: valueWidth,
                unitRectX: unitX,
                unitWidth: unitWidth
            )

            return true
        }
        image.isTemplate = true
        return image
    }
}
