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

func readAppVersion(rootDir: URL) -> String {
    let plistURL = rootDir.appendingPathComponent("Resources/Info.plist")
    guard let data = try? Data(contentsOf: plistURL),
          let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let version = dict["CFBundleShortVersionString"] as? String,
          !version.isEmpty else {
        return "2.0.0"
    }
    return version
}

func drawClassicVectorArrow(isUp: Bool, center: CGPoint, color: CGColor, scale: CGFloat = 1.0, in ctx: CGContext) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: scale, y: scale)
    let sign: CGFloat = isUp ? 1.0 : -1.0
    let halfH: CGFloat = 3.0
    let wingW: CGFloat = 2.45
    let wingDrop: CGFloat = 2.35
    let tipY = sign * halfH
    let tailY = -sign * halfH

    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: tailY))
    path.addLine(to: CGPoint(x: 0, y: tipY))
    path.move(to: CGPoint(x: -wingW, y: tipY - sign * wingDrop))
    path.addLine(to: CGPoint(x: 0, y: tipY))
    path.addLine(to: CGPoint(x: wingW, y: tipY - sign * wingDrop))

    ctx.addPath(path)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.15)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

func drawWaveWidget(
    origin: CGPoint,
    uploadText: String,
    downloadText: String,
    tint: NSColor
) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.translateBy(x: origin.x, y: origin.y)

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

    let arrowCG = tint.withAlphaComponent(0.92).cgColor
    drawClassicVectorArrow(isUp: true, center: CGPoint(x: arrowCenterX, y: topCenterY), color: arrowCG, in: ctx)
    drawClassicVectorArrow(isUp: false, center: CGPoint(x: arrowCenterX, y: bottomCenterY), color: arrowCG, in: ctx)

    drawRow(uploadText, centerY: topCenterY)
    drawRow(downloadText, centerY: bottomCenterY)

    ctx.restoreGState()
}

func buildSmoothWavePath(coords: [CGPoint]) -> CGMutablePath {
    let path = CGMutablePath()
    guard coords.count >= 2 else { return path }
    let n = coords.count
    var deltas = [CGFloat](repeating: 0, count: n - 1)
    var slopes = [CGFloat](repeating: 0, count: n)
    for i in 0..<(n - 1) {
        let dx = coords[i + 1].x - coords[i].x
        deltas[i] = dx > 0 ? (coords[i + 1].y - coords[i].y) / dx : 0
    }
    slopes[0] = deltas[0]
    slopes[n - 1] = deltas[n - 2]
    for i in 1..<(n - 1) {
        slopes[i] = (deltas[i - 1] * deltas[i] <= 0) ? 0 : (deltas[i - 1] + deltas[i]) * 0.5
    }
    for i in 0..<(n - 1) {
        if abs(deltas[i]) < 1e-6 {
            slopes[i] = 0; slopes[i + 1] = 0
        } else {
            let a = slopes[i] / deltas[i], b = slopes[i + 1] / deltas[i]
            let sq = a * a + b * b
            if sq > 9.0 {
                let t = 3.0 / sqrt(sq)
                slopes[i] = t * a * deltas[i]; slopes[i + 1] = t * b * deltas[i]
            }
        }
    }
    path.move(to: coords[0])
    for i in 0..<(n - 1) {
        let p0 = coords[i], p1 = coords[i + 1]
        let dx = (p1.x - p0.x) / 3.0
        path.addCurve(
            to: p1,
            control1: CGPoint(x: p0.x + dx, y: p0.y + slopes[i] * dx),
            control2: CGPoint(x: p1.x - dx, y: p1.y - slopes[i + 1] * dx)
        )
    }
    return path
}

func drawCopyGlyph(origin: CGPoint, color: CGColor, in ctx: CGContext) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.0)
    ctx.setLineJoin(.round)
    let front = CGRect(x: origin.x + 2.8, y: origin.y + 0.8, width: 6.4, height: 6.8)
    ctx.addPath(CGPath(roundedRect: front, cornerWidth: 1.4, cornerHeight: 1.4, transform: nil))
    ctx.strokePath()

    let backPath = CGMutablePath()
    backPath.move(to: CGPoint(x: origin.x + 2.4, y: origin.y + 3.0))
    backPath.addLine(to: CGPoint(x: origin.x + 1.4, y: origin.y + 3.0))
    backPath.addArc(tangent1End: CGPoint(x: origin.x + 0.6, y: origin.y + 3.0), tangent2End: CGPoint(x: origin.x + 0.6, y: origin.y + 4.4), radius: 1.2)
    backPath.addLine(to: CGPoint(x: origin.x + 0.6, y: origin.y + 8.4))
    backPath.addArc(tangent1End: CGPoint(x: origin.x + 0.6, y: origin.y + 9.4), tangent2End: CGPoint(x: origin.x + 2.0, y: origin.y + 9.4), radius: 1.2)
    backPath.addLine(to: CGPoint(x: origin.x + 6.0, y: origin.y + 9.4))
    ctx.addPath(backPath)
    ctx.strokePath()
    ctx.restoreGState()
}

func sparklineHeightPt(forBytesPerSec bytesPerSec: Double) -> Double {
    guard bytesPerSec.isFinite, bytesPerSec >= 1024.0 else { return 0 }
    let anchorsK: [Double] = [1, 10, 20, 50, 100, 500, 1024, 5120, 10240, 20480, 51200, 102400]
    let anchorsH: [Double] = [0.45, 1.50, 2.75, 5.76, 8.32, 14.08, 19.2, 28.8, 35.2, 42.24, 51.84, 60]
    let x = bytesPerSec / 1024.0
    if x <= anchorsK[0] { return anchorsH[0] }
    for i in 1..<anchorsK.count where x <= anchorsK[i] {
        let t = log(x / anchorsK[i - 1]) / log(anchorsK[i] / anchorsK[i - 1])
        return min(64.0, max(0.0, anchorsH[i - 1] + t * (anchorsH[i] - anchorsH[i - 1])))
    }
    return min(64.0, max(0.0, 64.0 - 4.0 * pow(102400.0 / x, 0.65)))
}

func bilateralSmoothHeightsPt(_ rawHeightsPt: [Double], sigmaSpatial: Double = 1.1, sigmaRangePt: Double = 1.6) -> [Double] {
    let n = rawHeightsPt.count
    guard n >= 2 else { return rawHeightsPt }
    let radius = 2
    let twoSigS2 = 2.0 * sigmaSpatial * sigmaSpatial
    let twoSigR2 = 2.0 * sigmaRangePt * sigmaRangePt
    let spatialWeights: [Double] = (-radius...radius).map { k in exp(-Double(k * k) / twoSigS2) }
    var smoothed = [Double](repeating: 0, count: n)
    for i in 0..<n {
        let hi = rawHeightsPt[i]
        guard hi > 0 else {
            smoothed[i] = 0
            continue
        }
        var sum = 0.0
        var total = 0.0
        for j in max(0, i - radius)...min(n - 1, i + radius) {
            let hj = rawHeightsPt[j]
            let ws = spatialWeights[j - i + radius]
            let dh = hj - hi
            let wr = exp(-(dh * dh) / twoSigR2)
            let w = ws * wr
            sum += w * hj
            total += w
        }
        smoothed[i] = total > 0 ? min(64.0, max(0.0, sum / total)) : hi
    }
    return smoothed
}

func drawWaveMenuHeader(origin: CGPoint, width: CGFloat, isDark: Bool, in ctx: CGContext) {
    let primaryText: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 1.0) : NSColor(calibratedWhite: 0.10, alpha: 1.0)
    let secondaryText: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.56) : NSColor(calibratedWhite: 0.10, alpha: 0.52)
    let tertiaryText: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.36) : NSColor(calibratedWhite: 0.10, alpha: 0.34)
    let downloadTint = isDark
        ? NSColor(srgbRed: 90.0 / 255.0, green: 162.0 / 255.0, blue: 1.0, alpha: 1.0)
        : NSColor(srgbRed: 26.0 / 255.0, green: 108.0 / 255.0, blue: 224.0 / 255.0, alpha: 1.0)
    let uploadTint = isDark
        ? NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 76.0 / 255.0, alpha: 1.0)
        : NSColor(srgbRed: 206.0 / 255.0, green: 106.0 / 255.0, blue: 28.0 / 255.0, alpha: 1.0)

    let textInset: CGFloat = 14.0

    // 1. Top live speed strip (y = 103 .. 119 relative to origin, centered at 111)
    let topMidY = origin.y + 111.0
    var cursorX = origin.x + textInset + 3.5

    drawClassicVectorArrow(isUp: true, center: CGPoint(x: cursorX, y: topMidY), color: uploadTint.withAlphaComponent(0.85).cgColor, scale: 1.15, in: ctx)
    cursorX += 6.0
    let upStr = NSAttributedString(string: "1.24 MB/s", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium), .foregroundColor: primaryText])
    upStr.draw(at: CGPoint(x: cursorX, y: topMidY - upStr.size().height * 0.5))
    cursorX += upStr.size().width + 13.0

    drawClassicVectorArrow(isUp: false, center: CGPoint(x: cursorX, y: topMidY), color: downloadTint.cgColor, scale: 1.15, in: ctx)
    cursorX += 6.0
    let dnStr = NSAttributedString(string: "48.6 MB/s", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium), .foregroundColor: primaryText])
    dnStr.draw(at: CGPoint(x: cursorX, y: topMidY - dnStr.size().height * 0.5))

    // 2. Borderless Soft Tide dual-wave sparkline (y = 26 .. 100 relative to origin, 246x74 canvas -> 236x64 plot)
    let waveRect = CGRect(x: origin.x + 5.0, y: origin.y + 26.0, width: width - 10.0, height: 74.0)
    let plotLeft = waveRect.minX + 5.0
    let plotRight = waveRect.maxX - 5.0
    let plotBottom = waveRect.minY + 5.5
    let plotHeight: CGFloat = 64.0
    let count = 60
    let stepX = (plotRight - plotLeft) / CGFloat(count - 1)

    let mb: Double = 1024.0 * 1024.0
    var rawDlH: [Double] = []
    var rawUlH: [Double] = []
    rawDlH.reserveCapacity(count)
    rawUlH.reserveCapacity(count)
    for i in 0..<count {
        let t = Double(i) / Double(count - 1)
        // Realistic download progression from everyday browsing (~0.3-4 MB/s) into a 48.6 MB/s download burst
        let dlMB = (i == count - 1)
            ? 48.6
            : max(0.06, 0.35 + 2.8 * exp(-pow((t - 0.25) / 0.12, 2)) + 11.0 * exp(-pow((t - 0.58) / 0.14, 2)) + 47.0 * exp(-pow((t - 0.96) / 0.16, 2)) + 0.6 * sin(t * 16.0))
        // Realistic concurrent upload (~60 KB/s - 1.24 MB/s)
        let ulMB = (i == count - 1)
            ? 1.24
            : max(0.03, 0.09 + 0.42 * exp(-pow((t - 0.34) / 0.14, 2)) + 0.26 * exp(-pow((t - 0.70) / 0.12, 2)) + 1.15 * exp(-pow((t - 1.0) / 0.15, 2)))
        rawDlH.append(sparklineHeightPt(forBytesPerSec: dlMB * mb))
        rawUlH.append(sparklineHeightPt(forBytesPerSec: ulMB * mb))
    }

    let smoothDlH = bilateralSmoothHeightsPt(rawDlH)
    let smoothUlH = bilateralSmoothHeightsPt(rawUlH)

    let heightScale = plotHeight / 64.0
    let plotTop = plotBottom + plotHeight
    var dlCoords: [CGPoint] = []
    var ulCoords: [CGPoint] = []
    for i in 0..<count {
        let x = plotLeft + CGFloat(i) * stepX
        let dlY = plotBottom + CGFloat(smoothDlH[i]) * heightScale
        let ulY = plotBottom + CGFloat(smoothUlH[i]) * heightScale
        dlCoords.append(CGPoint(x: x, y: dlY))
        ulCoords.append(CGPoint(x: x, y: ulY))
    }

    let dlPath = buildSmoothWavePath(coords: dlCoords)
    let ulPath = buildSmoothWavePath(coords: ulCoords)
    let fillLocations: [CGFloat] = [0.0, 2.0 / 64.0, 6.0 / 64.0, 20.0 / 64.0, 40.0 / 64.0, 1.0]

    func applyLeftFadeMask(leftRatio: CGFloat) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let clear = makeColor(1, 1, 1, 0)
        let solid = makeColor(1, 1, 1, 1)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [clear, solid, solid] as CFArray, locations: [0, leftRatio, 1.0]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: waveRect.minX, y: 0), end: CGPoint(x: waveRect.maxX, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    func applyVerticalMask(startY: CGFloat, endY: CGFloat, stops: [(CGFloat, CGFloat)]) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let colors = stops.map { makeColor(1, 1, 1, $0.1) }
        let locations = stops.map(\.0)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: startY), end: CGPoint(x: 0, y: endY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    func drawFixedFill(path: CGMutablePath, coords: [CGPoint], tint: NSColor, alphas: [CGFloat]) {
        guard let first = coords.first, let last = coords.last else { return }
        let fill = path.mutableCopy() ?? CGMutablePath()
        fill.addLine(to: CGPoint(x: last.x, y: plotBottom))
        fill.addLine(to: CGPoint(x: first.x, y: plotBottom))
        fill.closeSubpath()
        ctx.saveGState()
        ctx.addPath(fill)
        ctx.clip()
        let colors = alphas.map { tint.withAlphaComponent($0).cgColor }
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: fillLocations) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: plotBottom), end: CGPoint(x: 0, y: plotTop), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    // Whisper resting horizon
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    let horizon = CGMutablePath()
    horizon.move(to: CGPoint(x: plotLeft, y: plotBottom))
    horizon.addLine(to: CGPoint(x: plotRight, y: plotBottom))
    ctx.addPath(horizon)
    ctx.setStrokeColor(isDark ? makeColor(1, 1, 1, 0.09) : makeColor(0, 0, 0, 0.08))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    applyLeftFadeMask(leftRatio: 0.16)
    ctx.endTransparencyLayer()

    // Background Upload Layer: luminous warm-amber mist (fixed multi-stop gradient) + soft height-adaptive top rim
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    drawFixedFill(
        path: ulPath,
        coords: ulCoords,
        tint: uploadTint,
        alphas: isDark ? [0.00, 0.09, 0.24, 0.31, 0.36, 0.40] : [0.00, 0.07, 0.20, 0.25, 0.29, 0.33]
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.saveGState()
    ctx.addPath(ulPath)
    ctx.setStrokeColor(uploadTint.withAlphaComponent(isDark ? 0.72 : 0.68).cgColor)
    ctx.setLineWidth(1.05); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
    applyVerticalMask(startY: plotBottom + 0.55, endY: plotBottom + 4.5, stops: [(0.0, 0.0), (0.35, 0.68), (1.0, 1.0)])
    ctx.endTransparencyLayer()
    applyLeftFadeMask(leftRatio: 0.16)
    ctx.endTransparencyLayer()

    // Foreground Download Layer: glacier-blue silk ribbon + fixed multi-stop mist
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    drawFixedFill(
        path: dlPath,
        coords: dlCoords,
        tint: downloadTint,
        alphas: isDark ? [0.00, 0.04, 0.11, 0.17, 0.21, 0.24] : [0.00, 0.03, 0.09, 0.14, 0.17, 0.20]
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.saveGState()
    ctx.addPath(dlPath)
    ctx.setStrokeColor(downloadTint.withAlphaComponent(0.95).cgColor)
    ctx.setLineWidth(1.30); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
    applyVerticalMask(startY: plotBottom, endY: plotBottom + 5.0, stops: [(0.0, isDark ? 0.22 : 0.26), (0.45, 0.72), (1.0, 1.0)])
    ctx.endTransparencyLayer()
    applyLeftFadeMask(leftRatio: 0.16)
    ctx.endTransparencyLayer()

    // 3. Bottom network row: monochrome wifi symbol + Wi-Fi 192.168.1.23 + copy glyph
    let netMidY = origin.y + 13.0
    drawSymbol("wifi", pointSize: 11.0, weight: .medium, color: secondaryText, centeredAt: CGPoint(x: origin.x + textInset + 6.0, y: netMidY))

    let netTitle = NSMutableAttributedString(string: "Wi-Fi", attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: primaryText])
    netTitle.append(NSAttributedString(string: "  192.168.1.23", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular), .foregroundColor: secondaryText]))
    netTitle.draw(at: CGPoint(x: origin.x + textInset + 18.0, y: netMidY - netTitle.size().height * 0.5))

    drawCopyGlyph(origin: CGPoint(x: origin.x + width - textInset - 10.0, y: netMidY - 5.0), color: tertiaryText.cgColor, in: ctx)
}

func renderHero(theme: HeroTheme, appVersion: String) {
    let widthPt: CGFloat = 760
    let heightPt: CGFloat = 400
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
    let outerPath = CGPath(roundedRect: bounds, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    // 1. Calm macOS gradient backdrop
    let cs = CGColorSpaceCreateDeviceRGB()
    if theme.isDark {
        let bgColors = [
            makeColor(0.04, 0.06, 0.12),
            makeColor(0.05, 0.12, 0.24),
            makeColor(0.06, 0.20, 0.36),
            makeColor(0.04, 0.09, 0.19)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.38, 0.74, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
        }
        let bloom1 = [makeColor(0.12, 0.56, 0.88, 0.26), makeColor(0.12, 0.56, 0.88, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom1, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 540, y: 260), startRadius: 0, endCenter: CGPoint(x: 540, y: 260), endRadius: 320, options: [])
        }
        let bloom2 = [makeColor(0.28, 0.22, 0.78, 0.22), makeColor(0.28, 0.22, 0.78, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom2, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 160, y: 80), startRadius: 0, endCenter: CGPoint(x: 160, y: 80), endRadius: 280, options: [])
        }
    } else {
        let bgColors = [
            makeColor(0.87, 0.93, 0.99),
            makeColor(0.75, 0.87, 0.98),
            makeColor(0.80, 0.85, 0.99),
            makeColor(0.90, 0.94, 0.99)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.40, 0.76, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: widthPt, y: heightPt), options: [])
        }
        let bloom1 = [makeColor(0.25, 0.66, 0.96, 0.22), makeColor(0.25, 0.66, 0.96, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom1, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 520, y: 250), startRadius: 0, endCenter: CGPoint(x: 520, y: 250), endRadius: 320, options: [])
        }
        let bloom2 = [makeColor(0.55, 0.50, 0.95, 0.18), makeColor(0.55, 0.50, 0.95, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: cs, colors: bloom2, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 150, y: 70), startRadius: 0, endCenter: CGPoint(x: 150, y: 70), endRadius: 280, options: [])
        }
    }

    // 2. macOS Menu Bar
    let menuBarH: CGFloat = 32
    let menuBarY = heightPt - menuBarH
    ctx.setFillColor(theme.isDark ? makeColor(0.08, 0.10, 0.15, 0.74) : makeColor(1.0, 1.0, 1.0, 0.72))
    ctx.fill(CGRect(x: 0, y: menuBarY, width: widthPt, height: menuBarH))
    ctx.setFillColor(theme.isDark ? makeColor(1, 1, 1, 0.09) : makeColor(0, 0, 0, 0.08))
    ctx.fill(CGRect(x: 0, y: menuBarY, width: widthPt, height: 0.75))

    let barInk: NSColor = theme.isDark ? .white : NSColor(calibratedWhite: 0.08, alpha: 1.0)
    let barMuted: NSColor = theme.isDark ? NSColor(calibratedWhite: 1.0, alpha: 0.88) : NSColor(calibratedWhite: 0.12, alpha: 0.90)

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

    let timeStr = "Tue 09:41"
    let timeAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: barInk]
    let timeSize = NSString(string: timeStr).size(withAttributes: timeAttrs)
    let timeX = widthPt - 18 - timeSize.width
    NSString(string: timeStr).draw(at: CGPoint(x: timeX, y: menuBarY + (menuBarH - timeSize.height) / 2 + 0.5), withAttributes: timeAttrs)

    drawSymbol("switch.2", pointSize: 12.5, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 20, y: menuBarY + 16))
    drawSymbol("wifi", pointSize: 13.0, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 48, y: menuBarY + 16))
    drawSymbol("battery.100", pointSize: 15.0, weight: .regular, color: barInk, centeredAt: CGPoint(x: timeX - 80, y: menuBarY + 16))

    let waveWidth: CGFloat = 62
    let waveX = timeX - 104 - waveWidth
    let pillX = waveX - 6
    let pillRect = CGRect(x: pillX, y: menuBarY + 3, width: waveWidth + 12, height: menuBarH - 6)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
    ctx.setFillColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.fillPath()
    ctx.restoreGState()

    drawWaveWidget(origin: CGPoint(x: waveX, y: menuBarY + 5), uploadText: "1.24 MB/s", downloadText: "48.6 MB/s", tint: barInk)

    // 3. Expanded Wave Native Dropdown Menu (Live Wave Header 256x122 + 3 clean rows)
    let menuW: CGFloat = 256
    let menuH: CGFloat = 250
    let menuX = min(pillX, widthPt - menuW - 18)
    let menuY = menuBarY - 6 - menuH
    let menuRect = CGRect(x: menuX, y: menuY, width: menuW, height: menuH)
    let menuPath = CGPath(roundedRect: menuRect, cornerWidth: 14, cornerHeight: 14, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: makeColor(0, 0, 0, theme.isDark ? 0.52 : 0.18))
    ctx.addPath(menuPath)
    ctx.setFillColor(theme.isDark ? makeColor(0.13, 0.16, 0.22, 0.92) : makeColor(0.98, 0.99, 1.0, 0.90))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(menuPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    ctx.restoreGState()

    let primaryText: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 1.0) : NSColor(calibratedWhite: 0.10, alpha: 1.0)
    let secondaryText: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.48) : NSColor(calibratedWhite: 0.10, alpha: 0.45)
    let settingsPreviewText: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.64) : NSColor(calibratedWhite: 0.10, alpha: 0.62)
    let chevronColor: NSColor = theme.isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.65) : NSColor(calibratedWhite: 0.15, alpha: 0.65)
    let sepColor = theme.isDark ? makeColor(1, 1, 1, 0.12) : makeColor(0, 0, 0, 0.09)
    let menuFont = NSFont.systemFont(ofSize: 13, weight: .regular)
    let previewFont = NSFont.systemFont(ofSize: 12, weight: .regular)

    // Wave Header inside top of main menu
    drawWaveMenuHeader(origin: CGPoint(x: menuX, y: menuY + menuH - 130), width: menuW, isDark: theme.isDark, in: ctx)

    func drawRow(
        in rectX: CGFloat,
        width rectW: CGFloat,
        textInset: CGFloat,
        yCenter: CGFloat,
        label: String,
        preview: String? = nil,
        arrowPreview: Bool = false,
        chevron: Bool = false,
        checked: Bool = false,
        shortcut: String? = nil,
        highlighted: Bool = false,
        previewOverrideColor: NSColor? = nil
    ) {
        if highlighted {
            let hlRect = CGRect(x: rectX + 6, y: yCenter - 13, width: rectW - 12, height: 26)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: hlRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.setFillColor(makeColor(0.04, 0.52, 1.0, 0.94))
            ctx.fillPath()
            ctx.restoreGState()
        }

        let lblColor: NSColor = highlighted ? .white : primaryText
        let prvColor: NSColor = highlighted ? NSColor(calibratedWhite: 1.0, alpha: 0.78) : (previewOverrideColor ?? secondaryText)
        let chvColor: NSColor = highlighted ? .white : chevronColor

        if checked {
            drawSymbol("checkmark", pointSize: 10.5, weight: .semibold, color: lblColor, centeredAt: CGPoint(x: rectX + 18, y: yCenter))
        }

        let attr = NSMutableAttributedString(string: label, attributes: [.font: menuFont, .foregroundColor: lblColor])
        if let preview {
            attr.append(NSAttributedString(string: "  \(preview)", attributes: [.font: previewFont, .foregroundColor: prvColor]))
        }
        let sz = attr.size()
        let textX = rectX + textInset
        attr.draw(at: CGPoint(x: textX, y: yCenter - sz.height / 2 + 0.5))

        if arrowPreview {
            let base = textX + sz.width + 10
            let color = prvColor.cgColor
            drawClassicVectorArrow(isUp: true, center: CGPoint(x: base, y: yCenter), color: color, scale: 1.12, in: ctx)
            drawClassicVectorArrow(isUp: false, center: CGPoint(x: base + 9, y: yCenter), color: color, scale: 1.12, in: ctx)
        }

        if chevron {
            drawSymbol("chevron.right", pointSize: 10, weight: .semibold, color: chvColor, centeredAt: CGPoint(x: rectX + rectW - 18, y: yCenter))
        }
        if let shortcut {
            let sAttrs: [NSAttributedString.Key: Any] = [.font: menuFont, .foregroundColor: secondaryText]
            let sSz = NSString(string: shortcut).size(withAttributes: sAttrs)
            NSString(string: shortcut).draw(at: CGPoint(x: rectX + rectW - 16 - sSz.width, y: yCenter - sSz.height / 2 + 0.5), withAttributes: sAttrs)
        }
    }

    var rowY = menuY + menuH - 136
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.75))

    rowY -= 20
    let settingsRowY = rowY
    drawRow(in: menuX, width: menuW, textInset: 14, yCenter: rowY, label: "Settings", chevron: true, highlighted: true)

    rowY -= 27
    drawRow(in: menuX, width: menuW, textInset: 14, yCenter: rowY, label: "Check for Updates", preview: "v\(appVersion)")

    rowY -= 19
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.75))

    rowY -= 19
    drawRow(in: menuX, width: menuW, textInset: 14, yCenter: rowY, label: "Quit Wave", shortcut: "⌘Q")

    // 4. Expanded Settings Submenu (expandable options above single divider, toggle below)
    let subW: CGFloat = 204
    let subH: CGFloat = 183
    let subFirstRowInset: CGFloat = 21
    let subX = menuX - subW - 4
    let subY = settingsRowY + subFirstRowInset - subH
    let subRect = CGRect(x: subX, y: subY, width: subW, height: subH)
    let subPath = CGPath(roundedRect: subRect, cornerWidth: 14, cornerHeight: 14, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: makeColor(0, 0, 0, theme.isDark ? 0.50 : 0.16))
    ctx.addPath(subPath)
    ctx.setFillColor(theme.isDark ? makeColor(0.13, 0.16, 0.22, 0.92) : makeColor(0.98, 0.99, 1.0, 0.90))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(subPath)
    ctx.setStrokeColor(theme.isDark ? makeColor(1, 1, 1, 0.16) : makeColor(0, 0, 0, 0.10))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    ctx.restoreGState()

    var subRowY = settingsRowY
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Display", preview: "Standard", chevron: true, previewOverrideColor: settingsPreviewText)
    subRowY -= 26
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Arrows", arrowPreview: true, chevron: true, previewOverrideColor: settingsPreviewText)
    subRowY -= 26
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Unit", preview: "KB/s", chevron: true, previewOverrideColor: settingsPreviewText)
    subRowY -= 26
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Refresh", preview: "1s", chevron: true, previewOverrideColor: settingsPreviewText)
    subRowY -= 26
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Interface", preview: "Auto", chevron: true, previewOverrideColor: settingsPreviewText)

    subRowY -= 18
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: subX + 14, y: subRowY, width: subW - 28, height: 0.75))

    subRowY -= 19
    drawRow(in: subX, width: subW, textInset: 30, yCenter: subRowY, label: "Open at Login", checked: true)

    ctx.restoreGState() // End outer clip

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
let appVersion = readAppVersion(rootDir: rootDir)
let assetsDir = rootDir.appendingPathComponent("assets")
try? FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

renderHero(theme: HeroTheme(isDark: false, outputPath: assetsDir.appendingPathComponent("hero-light.png").path), appVersion: appVersion)
renderHero(theme: HeroTheme(isDark: true, outputPath: assetsDir.appendingPathComponent("hero-dark.png").path), appVersion: appVersion)
