import Cocoa
import CoreGraphics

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

// 1. Deep ocean gradient background
let bgColors = [
    makeColor(0.03, 0.05, 0.12),
    makeColor(0.04, 0.12, 0.25),
    makeColor(0.06, 0.23, 0.42),
    makeColor(0.03, 0.09, 0.20)
] as CFArray
if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.35, 0.72, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
}

// Aurora light blooms
let bloom1 = [makeColor(0.10, 0.65, 0.96, 0.34), makeColor(0.10, 0.65, 0.96, 0.0)] as CFArray
if let g = CGGradient(colorsSpace: cs, colors: bloom1, locations: [0, 1]) {
    ctx.drawRadialGradient(g, startCenter: CGPoint(x: 495, y: 175), startRadius: 0, endCenter: CGPoint(x: 495, y: 175), endRadius: 230, options: [])
}
let bloom2 = [makeColor(0.32, 0.24, 0.88, 0.28), makeColor(0.32, 0.24, 0.88, 0.0)] as CFArray
if let g = CGGradient(colorsSpace: cs, colors: bloom2, locations: [0, 1]) {
    ctx.drawRadialGradient(g, startCenter: CGPoint(x: 110, y: 260), startRadius: 0, endCenter: CGPoint(x: 110, y: 260), endRadius: 240, options: [])
}

// Subtle flowing wave lines across bottom
func strokeWave(yBase: CGFloat, amp: CGFloat, phase: CGFloat, alpha: CGFloat, width: CGFloat) {
    let p = CGMutablePath()
    for i in 0...160 {
        let t = CGFloat(i) / 160.0
        let x = t * widthPt
        let y = yBase + sin(t * .pi * 2.2 + phase) * amp
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
    }
    ctx.saveGState()
    ctx.addPath(p)
    ctx.setStrokeColor(makeColor(1, 1, 1, alpha))
    ctx.setLineWidth(width)
    ctx.strokePath()
    ctx.restoreGState()
}
strokeWave(yBase: 54, amp: 22, phase: 0.2, alpha: 0.08, width: 1.8)
strokeWave(yBase: 36, amp: 18, phase: 1.1, alpha: 0.05, width: 1.4)

// 2. Left side: App Icon + Wave Title + Tagline + Spec Pills
let leftX: CGFloat = 52

if let iconImg = NSImage(contentsOfFile: iconPath) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: makeColor(0, 0, 0, 0.45))
    iconImg.draw(in: NSRect(x: leftX - 4, y: 188, width: 68, height: 68))
    ctx.restoreGState()
}

let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 42, weight: .bold),
    .foregroundColor: NSColor.white,
    .kern: -0.8
]
NSString(string: "Wave").draw(at: CGPoint(x: leftX + 74, y: 196), withAttributes: titleAttrs)

let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 15.5, weight: .medium),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.84)
]
NSString(string: "Minimal macOS Menu Bar Network Monitor").draw(at: CGPoint(x: leftX, y: 146), withAttributes: subAttrs)

let descAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.58)
]
NSString(string: "Accurate under VPN, Proxy, TUN & Split-Tunnel").draw(at: CGPoint(x: leftX, y: 123), withAttributes: descAttrs)

// Spec pills
let pills = ["Pure AppKit", "Zero Deps", "Apple Silicon", "MIT"]
var px = leftX
let pillY: CGFloat = 78
for text in pills {
    let pAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.88)
    ]
    let tsz = NSString(string: text).size(withAttributes: pAttrs)
    let pw = tsz.width + 18
    let ph: CGFloat = 24
    let pr = CGRect(x: px, y: pillY, width: pw, height: ph)
    let pp = CGPath(roundedRect: pr, cornerWidth: 12, cornerHeight: 12, transform: nil)

    ctx.saveGState()
    ctx.addPath(pp)
    ctx.setFillColor(makeColor(1, 1, 1, 0.10))
    ctx.fillPath()
    ctx.addPath(pp)
    ctx.setStrokeColor(makeColor(1, 1, 1, 0.18))
    ctx.setLineWidth(0.8)
    ctx.strokePath()
    ctx.restoreGState()

    NSString(string: text).draw(at: CGPoint(x: px + 9, y: pillY + (ph - tsz.height) / 2 + 0.5), withAttributes: pAttrs)
    px += pw + 8
}

// 3. Right side: Sleek floating macOS menu bar showcase card
let barW: CGFloat = 204
let barH: CGFloat = 96
let barX: CGFloat = 392
let barY: CGFloat = 114
let barRect = CGRect(x: barX, y: barY, width: barW, height: barH)
let barPath = CGPath(roundedRect: barRect, cornerWidth: 20, cornerHeight: 20, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: makeColor(0, 0, 0, 0.52))
ctx.addPath(barPath)
ctx.setFillColor(makeColor(0.08, 0.12, 0.20, 0.80))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(barPath)
ctx.setStrokeColor(makeColor(1, 1, 1, 0.20))
ctx.setLineWidth(1.0)
ctx.strokePath()
ctx.restoreGState()

// Active pill highlight inside the floating card
let innerScale: CGFloat = 2.35
let widgetW = 62 * innerScale
let widgetH = 22 * innerScale
let wx = barX + (barW - widgetW) / 2
let wy = barY + (barH - widgetH) / 2

let activeRect = CGRect(x: wx - 12, y: wy - 8, width: widgetW + 24, height: widgetH + 16)
let activePath = CGPath(roundedRect: activeRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
ctx.saveGState()
ctx.addPath(activePath)
ctx.setFillColor(makeColor(1, 1, 1, 0.08))
ctx.fillPath()
ctx.restoreGState()

drawWaveWidget(
    origin: CGPoint(x: wx, y: wy),
    scale: innerScale,
    uploadText: "1.24 MB/s",
    downloadText: "48.6 MB/s",
    tint: .white
)

// Tiny subtle label under the card
let hintAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.45)
]
let hintStr = "LIVE WAVE · STANDARD & COMPACT"
let hsz = NSString(string: hintStr).size(withAttributes: hintAttrs)
NSString(string: hintStr).draw(at: CGPoint(x: barX + (barW - hsz.width) / 2, y: barY - 22), withAttributes: hintAttrs)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
print("Generated \(outputPath) (\(png.count) bytes)")
