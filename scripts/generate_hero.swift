import Cocoa
import CoreGraphics

struct HeroTheme {
    let isDark: Bool
    let outputPath: String
}

func makeColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

func drawSymbol(
    _ name: String,
    pointSize: CGFloat,
    weight: NSFont.Weight,
    color: NSColor,
    centeredAt center: CGPoint
) {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(.init(hierarchicalColor: color))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let s = img.size
    img.draw(in: NSRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height))
}

func drawWaveWidget(
    origin: CGPoint,
    scale: CGFloat,
    uploadText: String,
    downloadText: String,
    triangle: Bool,
    tint: NSColor
) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: origin.x, y: origin.y)
    ctx.scaleBy(x: scale, y: scale)

    let itemWidth: CGFloat = 62
    let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .semibold)
    let rightParagraph = NSMutableParagraphStyle()
    rightParagraph.alignment = .right
    rightParagraph.lineBreakMode = .byClipping

    let attrs: [NSAttributedString.Key: Any] = [
        .font: speedFont,
        .foregroundColor: tint,
        .paragraphStyle: rightParagraph
    ]

    let rowHeight: CGFloat = 11.0
    let topY: CGFloat = 10.75
    let bottomY: CGFloat = 0.25
    let arrowCenterX: CGFloat = 5.0
    let textX: CGFloat = 9.5
    let textWidth: CGFloat = itemWidth - textX - 1.5

    if triangle {
        drawSymbol("arrowtriangle.up.fill", pointSize: 5.4, weight: .semibold, color: tint, centeredAt: CGPoint(x: arrowCenterX, y: 15.8))
        drawSymbol("arrowtriangle.down.fill", pointSize: 5.4, weight: .semibold, color: tint, centeredAt: CGPoint(x: arrowCenterX, y: 5.4))
    } else {
        drawSymbol("arrow.up", pointSize: 6.8, weight: .semibold, color: tint, centeredAt: CGPoint(x: arrowCenterX, y: 15.8))
        drawSymbol("arrow.down", pointSize: 6.8, weight: .semibold, color: tint, centeredAt: CGPoint(x: arrowCenterX, y: 5.4))
    }

    NSString(string: uploadText).draw(
        in: NSRect(x: textX, y: topY, width: textWidth, height: rowHeight),
        withAttributes: attrs
    )
    NSString(string: downloadText).draw(
        in: NSRect(x: textX, y: bottomY, width: textWidth, height: rowHeight),
        withAttributes: attrs
    )

    ctx.restoreGState()
}

func renderHero(theme: HeroTheme) {
    let widthPt: CGFloat = 800
    let heightPt: CGFloat = 430
    let scale: CGFloat = 2.0
    let pixelW = Int(widthPt * scale)
    let pixelH = Int(heightPt * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fputs("Failed to allocate bitmap context\n", stderr)
        exit(1)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.scaleBy(x: scale, y: scale)

    let bounds = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
    let outerPath = CGPath(roundedRect: bounds, cornerWidth: 20, cornerHeight: 20, transform: nil)
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    // 1. Rich Apple-style abstract wallpaper gradient
    let cs = CGColorSpaceCreateDeviceRGB()
    if theme.isDark {
        let bgColors = [
            makeColor(0.03, 0.06, 0.14),
            makeColor(0.05, 0.14, 0.28),
            makeColor(0.06, 0.24, 0.42),
            makeColor(0.04, 0.10, 0.22)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.38, 0.72, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
        }
        // Soft cyan & indigo aurora blooms
        let bloom1 = [makeColor(0.10, 0.62, 0.92, 0.36), makeColor(0.10, 0.62, 0.92, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom1, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 200, y: 310), startRadius: 0, endCenter: CGPoint(x: 200, y: 310), endRadius: 340, options: [])
        }
        let bloom2 = [makeColor(0.32, 0.24, 0.86, 0.32), makeColor(0.32, 0.24, 0.86, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom2, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 660, y: 120), startRadius: 0, endCenter: CGPoint(x: 660, y: 120), endRadius: 320, options: [])
        }
    } else {
        let bgColors = [
            makeColor(0.84, 0.92, 0.99),
            makeColor(0.68, 0.84, 0.98),
            makeColor(0.75, 0.81, 0.99),
            makeColor(0.88, 0.93, 0.99)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.40, 0.75, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
        }
        let bloom1 = [makeColor(0.22, 0.68, 0.98, 0.32), makeColor(0.22, 0.68, 0.98, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom1, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 180, y: 320), startRadius: 0, endCenter: CGPoint(x: 180, y: 320), endRadius: 340, options: [])
        }
        let bloom2 = [makeColor(0.56, 0.48, 0.96, 0.24), makeColor(0.56, 0.48, 0.96, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom2, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 640, y: 110), startRadius: 0, endCenter: CGPoint(x: 640, y: 110), endRadius: 320, options: [])
        }
    }

    // Subtle decorative flowing wave curves in background wallpaper
    func strokeBgWave(yBase: CGFloat, amp: CGFloat, phase: CGFloat, alpha: CGFloat, width: CGFloat) {
        let p = CGMutablePath()
        for i in 0...160 {
            let t = CGFloat(i) / 160.0
            let x = t * widthPt
            let y = yBase + sin(t * .pi * 2.4 + phase) * amp
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.saveGState()
        ctx.addPath(p)
        ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, alpha) : makeColor(0.10, 0.36, 0.78, alpha))
        ctx.setLineWidth(width)
        ctx.strokePath()
        ctx.restoreGState()
    }
    strokeBgWave(yBase: 145, amp: 34, phase: 0.2, alpha: theme.isDark ? 0.07 : 0.08, width: 2.0)
    strokeBgWave(yBase: 115, amp: 28, phase: 1.1, alpha: theme.isDark ? 0.05 : 0.06, width: 1.5)

    // 2. macOS Menu Bar
    let menuBarH: CGFloat = 32
    let menuBarY = heightPt - menuBarH
    let menuBarRect = CGRect(x: 0, y: menuBarY, width: widthPt, height: menuBarH)

    ctx.setFillColor(theme.isDark ? makeColor(0.08, 0.11, 0.17, 0.72) : makeColor(1.0, 1.0, 1.0, 0.68))
    ctx.fill(menuBarRect)
    ctx.setFillColor(theme.isDark ? makeColor(1, 1, 1, 0.10) : makeColor(0, 0, 0, 0.08))
    ctx.fill(CGRect(x: 0, y: menuBarY, width: widthPt, height: 0.75))

    let barInk: NSColor = theme.isDark ? .white : NSColor(calibratedWhite: 0.08, alpha: 1.0)
    let barMuted: NSColor = theme.isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.88) : NSColor(calibratedWhite: 0.12, alpha: 0.90)

    // Left menu bar items
    drawSymbol("apple.logo", pointSize: 13.5, weight: .medium, color: barInk, centeredAt: CGPoint(x: 24, y: menuBarY + 16.5))
    let leftMenus: [(String, Bool)] = [("Finder", true), ("File", false), ("Edit", false), ("View", false), ("Window", false)]
    var lx: CGFloat = 46
    for (title, bold) in leftMenus {
        let f = NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: bold ? barInk : barMuted]
        let sz = NSString(string: title).size(withAttributes: attrs)
        NSString(string: title).draw(at: CGPoint(x: lx, y: menuBarY + (menuBarH - sz.height) / 2 + 0.5), withAttributes: attrs)
        lx += sz.width + 18
    }

    // Right menu bar items
    let timeStr = "Tue 09:41"
    let timeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: barInk
    ]
    let timeSize = NSString(string: timeStr).size(withAttributes: timeAttrs)
    let timeX = widthPt - 18 - timeSize.width
    NSString(string: timeStr).draw(at: CGPoint(x: timeX, y: menuBarY + (menuBarH - timeSize.height) / 2 + 0.5), withAttributes: timeAttrs)

    drawSymbol("switch.2", pointSize: 12.5, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 20, y: menuBarY + 16))
    drawSymbol("wifi", pointSize: 13.0, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 48, y: menuBarY + 16))
    drawSymbol("battery.100", pointSize: 15.0, weight: .regular, color: barInk, centeredAt: CGPoint(x: timeX - 80, y: menuBarY + 16))

    // Wave status item (with active translucent pill highlight)
    let waveWidth: CGFloat = 62
    let waveX = timeX - 104 - waveWidth
    let pillRect = CGRect(x: waveX - 6, y: menuBarY + 3, width: waveWidth + 12, height: menuBarH - 6)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setFillColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.fillPath()
    ctx.restoreGState()

    drawWaveWidget(
        origin: CGPoint(x: waveX, y: menuBarY + 5),
        scale: 1.0,
        uploadText: "1.24 MB/s",
        downloadText: "48.6 MB/s",
        triangle: false,
        tint: barInk
    )

    // 3. Expanded Native Dropdown Menu below Wave
    let menuW: CGFloat = 228
    let menuH: CGFloat = 204
    let menuX = waveX - 6
    let menuY = menuBarY - 8 - menuH
    let menuRect = CGRect(x: menuX, y: menuY, width: menuW, height: menuH)
    let menuPath = CGPath(roundedRect: menuRect, cornerWidth: 12, cornerHeight: 12, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: makeColor(0, 0, 0, theme.isDark ? 0.55 : 0.20))
    ctx.addPath(menuPath)
    ctx.setFillColor(theme.isDark ? makeColor(0.13, 0.16, 0.22, 0.90) : makeColor(0.98, 0.99, 1.0, 0.88))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp hairline border
    ctx.saveGState()
    ctx.addPath(menuPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    ctx.restoreGState()

    let primaryText: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 1.0) : NSColor(calibratedWhite: 0.10, alpha: 1.0)
    let secondaryText: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.48) : NSColor(calibratedWhite: 0.10, alpha: 0.45)
    let chevronColor: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.65) : NSColor(calibratedWhite: 0.15, alpha: 0.65)
    let sepColor = theme.isDark ? makeColor(1, 1, 1, 0.12) : makeColor(0, 0, 0, 0.09)

    let menuFont = NSFont.systemFont(ofSize: 13, weight: .regular)
    let previewFont = NSFont.systemFont(ofSize: 12, weight: .regular)

    func drawMenuRow(yCenter: CGFloat, label: String, preview: String? = nil, chevron: Bool = false, checked: Bool = false, shortcut: String? = nil, highlighted: Bool = false) {
        if highlighted {
            let hlRect = CGRect(x: menuX + 6, y: yCenter - 13, width: menuW - 12, height: 26)
            let hlPath = CGPath(roundedRect: hlRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.saveGState()
            ctx.addPath(hlPath)
            ctx.setFillColor(makeColor(0.04, 0.52, 1.0, 0.92))
            ctx.fillPath()
            ctx.restoreGState()
        }

        let lblColor: NSColor = highlighted ? .white : primaryText
        let prvColor: NSColor = highlighted ? NSColor(calibratedWhite: 1.0, alpha: 0.78) : secondaryText
        let chvColor: NSColor = highlighted ? .white : chevronColor

        if checked {
            drawSymbol("checkmark", pointSize: 10.5, weight: .semibold, color: lblColor, centeredAt: CGPoint(x: menuX + 18, y: yCenter))
        }

        let attr = NSMutableAttributedString(string: label, attributes: [.font: menuFont, .foregroundColor: lblColor])
        if let preview {
            attr.append(NSAttributedString(string: "  \(preview)", attributes: [.font: previewFont, .foregroundColor: prvColor]))
        }
        let sz = attr.size()
        attr.draw(at: CGPoint(x: menuX + 30, y: yCenter - sz.height / 2 + 0.5))

        if chevron {
            drawSymbol("chevron.right", pointSize: 10, weight: .semibold, color: chvColor, centeredAt: CGPoint(x: menuX + menuW - 18, y: yCenter))
        }
        if let shortcut {
            let sAttrs: [NSAttributedString.Key: Any] = [.font: menuFont, .foregroundColor: secondaryText]
            let sSz = NSString(string: shortcut).size(withAttributes: sAttrs)
            NSString(string: shortcut).draw(at: CGPoint(x: menuX + menuW - 16 - sSz.width, y: yCenter - sSz.height / 2 + 0.5), withAttributes: sAttrs)
        }
    }

    var rowY = menuY + menuH - 22
    drawMenuRow(yCenter: rowY, label: "Refresh Interval", preview: "1 s", chevron: true)
    rowY -= 27
    drawMenuRow(yCenter: rowY, label: "Speed Unit", preview: "KB/s", chevron: true)
    rowY -= 27
    drawMenuRow(yCenter: rowY, label: "Arrow Style", preview: "↑↓", chevron: true)
    rowY -= 27
    drawMenuRow(yCenter: rowY, label: "Interface", preview: "Auto", chevron: true, highlighted: true)
    let interfaceRowY = rowY

    // Separator 1
    rowY -= 19
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.75))

    rowY -= 19
    drawMenuRow(yCenter: rowY, label: "Launch at Login", checked: true)

    // Separator 2
    rowY -= 19
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.75))

    rowY -= 19
    drawMenuRow(yCenter: rowY, label: "Quit Wave", shortcut: "⌘Q")

    // 4. Interface Submenu peeking neatly to the left of the highlighted Interface row
    let subW: CGFloat = 220
    let subH: CGFloat = 104
    let subX = menuX - subW - 4
    let subY = interfaceRowY - subH + 22
    let subRect = CGRect(x: subX, y: subY, width: subW, height: subH)
    let subPath = CGPath(roundedRect: subRect, cornerWidth: 12, cornerHeight: 12, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: makeColor(0, 0, 0, theme.isDark ? 0.52 : 0.18))
    ctx.addPath(subPath)
    ctx.setFillColor(theme.isDark ? makeColor(0.13, 0.16, 0.22, 0.90) : makeColor(0.98, 0.99, 1.0, 0.88))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(subPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    ctx.restoreGState()

    var subRowY = subY + subH - 21
    drawSymbol("checkmark", pointSize: 10.5, weight: .semibold, color: primaryText, centeredAt: CGPoint(x: subX + 18, y: subRowY))
    let autoAttr = NSAttributedString(string: "Automatic (All Physical)", attributes: [.font: menuFont, .foregroundColor: primaryText])
    autoAttr.draw(at: CGPoint(x: subX + 30, y: subRowY - autoAttr.size().height / 2 + 0.5))

    subRowY -= 18
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: subX + 14, y: subRowY, width: subW - 28, height: 0.75))

    func drawNicRow(yCenter: CGFloat, name: String, connected: Bool) {
        let dotColor: NSColor = connected ? .systemGreen : secondaryText
        let attr = NSMutableAttributedString(
            string: "● ",
            attributes: [.foregroundColor: dotColor, .font: NSFont.systemFont(ofSize: 10), .baselineOffset: 1.0]
        )
        attr.append(NSAttributedString(string: name, attributes: [.font: menuFont, .foregroundColor: primaryText]))
        attr.draw(at: CGPoint(x: subX + 30, y: yCenter - attr.size().height / 2 + 0.5))
    }

    subRowY -= 19
    drawNicRow(yCenter: subRowY, name: "Wi-Fi (en0)", connected: true)
    subRowY -= 26
    drawNicRow(yCenter: subRowY, name: "USB LAN (en5)", connected: false)

    // 5. Left-side floating Retina 2x zoom card showcasing both arrow styles
    let cardW: CGFloat = 248
    let cardH: CGFloat = 172
    let cardX: CGFloat = 40
    let cardY: CGFloat = 56
    let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 16, cornerHeight: 16, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: makeColor(0, 0, 0, theme.isDark ? 0.45 : 0.14))
    ctx.addPath(cardPath)
    ctx.setFillColor(theme.isDark ? makeColor(0.11, 0.15, 0.23, 0.72) : makeColor(1.0, 1.0, 1.0, 0.72))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(1, 1, 1, 0.75))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // Card header label
    let capAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: secondaryText
    ]
    NSString(string: "RETINA MENU BAR · 2× PREVIEW").draw(at: CGPoint(x: cardX + 18, y: cardY + cardH - 28), withAttributes: capAttrs)

    // Two mini pills inside the card: Classic (↑↓) and Triangle (▲▼)
    let innerPillW: CGFloat = 212
    let innerPillH: CGFloat = 52
    for (idx, isTri) in [false, true].enumerated() {
        let py = cardY + cardH - 42 - CGFloat(idx + 1) * innerPillH - CGFloat(idx) * 10
        let pr = CGRect(x: cardX + 18, y: py, width: innerPillW, height: innerPillH)
        let pp = CGPath(roundedRect: pr, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.saveGState()
        ctx.addPath(pp)
        ctx.setFillColor(theme.isDark ? makeColor(0, 0, 0, 0.30) : makeColor(0.05, 0.15, 0.30, 0.06))
        ctx.fillPath()
        ctx.restoreGState()

        let styleTag = isTri ? "Triangle" : "Classic"
        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: secondaryText
        ]
        let tsz = NSString(string: styleTag).size(withAttributes: tagAttrs)
        NSString(string: styleTag).draw(at: CGPoint(x: pr.minX + 14, y: pr.midY - tsz.height / 2), withAttributes: tagAttrs)

        // 1.75x scaled real Wave widget
        let widgetScale: CGFloat = 1.75
        let widgetW = 62 * widgetScale
        let widgetH = 22 * widgetScale
        drawWaveWidget(
            origin: CGPoint(x: pr.maxX - 14 - widgetW, y: pr.midY - widgetH / 2),
            scale: widgetScale,
            uploadText: isTri ? "842 Kbps" : "1.24 MB/s",
            downloadText: isTri ? "128 Mbps" : "48.6 MB/s",
            triangle: isTri,
            tint: primaryText
        )
    }

    ctx.restoreGState() // End outer clip

    // Outer subtle border
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.12) : makeColor(0, 0, 0, 0.08))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG\n", stderr)
        exit(1)
    }
    do {
        try png.write(to: URL(fileURLWithPath: theme.outputPath))
        print("Generated \(theme.outputPath) (\(png.count) bytes)")
    } catch {
        fputs("Failed to write \(theme.outputPath): \(error)\n", stderr)
        exit(1)
    }
}

let rootDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let assetsDir = rootDir.appendingPathComponent("assets")
try? FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

renderHero(theme: HeroTheme(isDark: false, outputPath: assetsDir.appendingPathComponent("hero-light.png").path))
renderHero(theme: HeroTheme(isDark: true, outputPath: assetsDir.appendingPathComponent("hero-dark.png").path))
