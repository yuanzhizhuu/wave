import Cocoa

enum StatusBarRenderer {
    static let itemWidth: CGFloat = 62
    static let itemHeight: CGFloat = 22

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .semibold)
    private static let unitFont = NSFont.systemFont(ofSize: 8.0, weight: .medium)

    private static let rightParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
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
        .paragraphStyle: rightParagraph
    ]

    private static func formattedSpeed(_ text: String) -> NSAttributedString {
        guard let spaceIdx = text.firstIndex(of: " ") else {
            return NSAttributedString(string: text, attributes: valueAttributes)
        }
        let result = NSMutableAttributedString(
            string: String(text[..<spaceIdx]),
            attributes: valueAttributes
        )
        result.append(
            NSAttributedString(
                string: String(text[spaceIdx...]),
                attributes: unitAttributes
            )
        )
        return result
    }

    private static let triangleConfig = NSImage.SymbolConfiguration(pointSize: 5.4, weight: .semibold)
        .applying(.init(hierarchicalColor: .black))

    private static let arrowConfig = NSImage.SymbolConfiguration(pointSize: 6.8, weight: .semibold)
        .applying(.init(hierarchicalColor: .black))

    private static let triangleUpImage: NSImage? = NSImage(
        systemSymbolName: "arrowtriangle.up.fill",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(triangleConfig)

    private static let triangleDownImage: NSImage? = NSImage(
        systemSymbolName: "arrowtriangle.down.fill",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(triangleConfig)

    private static let classicUpImage: NSImage? = NSImage(
        systemSymbolName: "arrow.up",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(arrowConfig)

    private static let classicDownImage: NSImage? = NSImage(
        systemSymbolName: "arrow.down",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(arrowConfig)

    private static func drawCentered(_ symbol: NSImage?, at center: CGPoint) {
        guard let symbol else { return }
        let s = symbol.size
        let drawRect = NSRect(
            x: center.x - s.width * 0.5,
            y: center.y - s.height * 0.5,
            width: s.width,
            height: s.height
        )
        symbol.draw(in: drawRect)
    }

    /// Renders a crisp, template-mode Retina image for the macOS menu bar.
    /// Both arrow styles share identical optical center anchors so switching styles has zero positional shift.
    static func render(
        uploadText: String,
        downloadText: String,
        arrowStyle: ArrowStyle
    ) -> NSImage {
        let size = NSSize(width: itemWidth, height: itemHeight)
        let image = NSImage(size: size, flipped: false) { _ in
            let rowHeight: CGFloat = 11.0
            let topY: CGFloat = 10.75
            let bottomY: CGFloat = 0.25

            // Shared optical center anchors aligned to the 9.2pt semibold cap-height midline
            let arrowCenterX: CGFloat = 5.0
            let topArrowCenter = CGPoint(x: arrowCenterX, y: 15.8)
            let bottomArrowCenter = CGPoint(x: arrowCenterX, y: 5.4)

            let textX: CGFloat = 9.5
            let textWidth: CGFloat = itemWidth - textX - 1.5

            let upSymbol = (arrowStyle == .triangle) ? triangleUpImage : classicUpImage
            let downSymbol = (arrowStyle == .triangle) ? triangleDownImage : classicDownImage

            drawCentered(upSymbol, at: topArrowCenter)
            formattedSpeed(uploadText).draw(
                in: NSRect(x: textX, y: topY, width: textWidth, height: rowHeight)
            )

            drawCentered(downSymbol, at: bottomArrowCenter)
            formattedSpeed(downloadText).draw(
                in: NSRect(x: textX, y: bottomY, width: textWidth, height: rowHeight)
            )

            return true
        }
        image.isTemplate = true
        return image
    }
}
