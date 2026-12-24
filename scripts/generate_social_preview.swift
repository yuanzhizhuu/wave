import Cocoa
import CoreGraphics

func makeColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

func drawWaveWidget(
    origin: CGPoint,
    scale: CGFloat,
    uploadText: String,
    downloadText: String,
    tint: NSColor
) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: origin.x, y: origin.y)
    ctx.scaleBy(x: scale, y: scale)

    let itemWidth: CGFloat = 62
    let itemHeight: CGFloat = 22
    let midY = itemHeight * 0.5
    let rowSpread: CGFloat = 5.0
    let topCenterY = midY + rowSpread
    let bottomCenterY = midY - rowSpread

    let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .semibold)
    let unitFont = NSFont.systemFont(ofSize: 8.0, weight: .medium)

    let rightParagraph = NSMutableParagraphStyle()
    rightParagraph.alignment = .right
    rightParagraph.lineBreakMode = .byClipping

    let leftParagraph = NSMutableParagraphStyle()
    leftParagraph.alignment = .left
    leftParagraph.lineBreakMode = .byClipping

    let valueAttrs: [NSAttributedString.Key: Any] = [
        .font: valueFont,
        .foregroundColor: tint,
        .paragraphStyle: rightParagraph
    ]
    let unitAttrs: [NSAttributedString.Key: Any] = [
        .font: unitFont,
        .foregroundColor: tint.withAlphaComponent(0.72),
        .paragraphStyle: leftParagraph
    ]

    let arrowCenterX: CGFloat = 5.0
    let valueX: CGFloat = 9.0
    let unitX: CGFloat = 38.5
    let columnGap: CGFloat = 2.0
    let valueWidth = unitX - columnGap - valueX
    let unitWidth = itemWidth - unitX

    func drawRow(_ text: String, centerY: CGFloat) {
        let boxHeight: CGFloat = 11.0
        let baselineY = centerY - valueFont.capHeight * 0.5
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        let value = parts.first ?? text
        let unit = parts.count > 1 ? parts[1] : ""

        NSAttributedString(string: value, attributes: valueAttrs).draw(
            in: NSRect(x: valueX, y: baselineY + valueFont.ascender - boxHeight, width: valueWidth, height: boxHeight)
        )
        if !unit.isEmpty {
            NSAttributedString(string: unit, attributes: unitAttrs).draw(
                in: NSRect(x: unitX, y: baselineY + unitFont.ascender - boxHeight, width: unitWidth, height: boxHeight)
            )
        }
    }

    func drawClassicVectorArrow(isUp: Bool, center: CGPoint) {
        ctx.saveGState()
        let sign: CGFloat = isUp ? 1.0 : -1.0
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
        ctx.setStrokeColor(tint.withAlphaComponent(0.92).cgColor)
        ctx.setLineWidth(1.15)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    drawClassicVectorArrow(isUp: true, center: CGPoint(x: arrowCenterX, y: topCenterY))
    drawClassicVectorArrow(isUp: false, center: CGPoint(x: arrowCenterX, y: bottomCenterY))

    drawRow(uploadText, centerY: topCenterY)
    drawRow(downloadText, centerY: bottomCenterY)

    ctx.restoreGState()
}

let rootDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconPath = rootDir.appendingPathComponent("assets/icon.png").path
let outputPath = rootDir.appendingPathComponent("assets/social-preview.png").path

let widthPt: CGFloat = 640
let heightPt: CGFloat = 320
let scale: CGFloat = 2.0 // 1280x640 px

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(widthPt * scale),
    pixelsHigh: Int(heightPt * scale),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext
ctx.scaleBy(x: scale, y: scale)

let cs = CGColorSpaceCreateDeviceRGB()

// 1. Quiet deep-blue backdrop (restrained gradient, zero decorative waves or extra cards)
let bgColors = [
    makeColor(0.035, 0.065, 0.13),
    makeColor(0.045, 0.105, 0.21),
    makeColor(0.035, 0.080, 0.165)
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
}

// Single soft ambient lift centered slightly right of midline
let ambient = [makeColor(0.11, 0.42, 0.78, 0.14), makeColor(0.11, 0.42, 0.78, 0.0)] as CFArray
if let g = CGGradient(colorsSpace: cs, colors: ambient, locations: [0, 1]) {
    ctx.drawRadialGradient(g, startCenter: CGPoint(x: 410, y: 170), startRadius: 0, endCenter: CGPoint(x: 410, y: 170), endRadius: 310, options: [])
}

// 2. Single horizontal midline composition: [Icon + Wave] on left, [Live Two-Line Readout] on right
let midY: CGFloat = heightPt * 0.5

let iconSize: CGFloat = 86
let titleFont = NSFont.systemFont(ofSize: 48, weight: .bold)
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: titleFont,
    .foregroundColor: NSColor.white,
    .kern: -1.1
]
let titleStr = NSAttributedString(string: "Wave", attributes: titleAttrs)
let titleSize = titleStr.size()

let iconTitleGap: CGFloat = 14
let leftGroupWidth = iconSize + iconTitleGap + titleSize.width

let widgetScale: CGFloat = 3.1
let widgetW = 62.0 * widgetScale
let widgetH = 22.0 * widgetScale

let centerGap: CGFloat = 78
let totalWidth = leftGroupWidth + centerGap + widgetW
let startX = round((widthPt - totalWidth) * 0.5)

// Left: App Icon
if let iconImg = NSImage(contentsOfFile: iconPath) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: makeColor(0, 0, 0, 0.36))
    iconImg.draw(in: NSRect(x: startX, y: midY - iconSize * 0.5, width: iconSize, height: iconSize))
    ctx.restoreGState()
}

// Left: Wave wordmark (optically centered by capHeight on midY)
let titleBaselineY = midY - titleFont.capHeight * 0.5
let titleDrawY = titleBaselineY + titleFont.descender
titleStr.draw(at: CGPoint(x: startX + iconSize + iconTitleGap, y: titleDrawY))

// Right: Crisp menu bar two-line speed readout (no outer box/card)
let widgetX = startX + leftGroupWidth + centerGap
let widgetY = midY - widgetH * 0.5
drawWaveWidget(
    origin: CGPoint(x: widgetX, y: widgetY),
    scale: widgetScale,
    uploadText: "1.24 MB/s",
    downloadText: "48.6 MB/s",
    tint: NSColor(calibratedWhite: 0.98, alpha: 1.0)
)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
print("Generated \(outputPath) (\(png.count) bytes)")
