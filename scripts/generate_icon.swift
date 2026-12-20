import Cocoa
import CoreGraphics

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_icns_path> [output_png_path]\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let outputPngPath: String? = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil

func renderIcon(pixelSize: Int) -> Data? {
    let width = pixelSize
    let height = pixelSize
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let s = CGFloat(pixelSize)

    // macOS icon safe inset (~10% padding)
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.03,
        color: CGColor(red: 0, green: 0.05, blue: 0.15, alpha: 0.30)
    )
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.32, blue: 0.78, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to rounded icon card
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Deep ocean-to-cyan gradient background
    let colors = [
        CGColor(red: 0.04, green: 0.14, blue: 0.36, alpha: 1.0),
        CGColor(red: 0.06, green: 0.40, blue: 0.82, alpha: 1.0),
        CGColor(red: 0.12, green: 0.72, blue: 0.92, alpha: 1.0)
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }

    // Soft top-left highlight glow
    let glowColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.28, y: cardRect.maxY - cardRect.height * 0.20),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.28, y: cardRect.maxY - cardRect.height * 0.20),
            endRadius: cardRect.width * 0.65,
            options: []
        )
    }

    // Draw two clean flowing wave curves representing upload & download
    func strokeWave(yCenter: CGFloat, amplitude: CGFloat, phase: CGFloat, lineWidth: CGFloat, alpha: CGFloat) {
        let path = CGMutablePath()
        let startX = cardRect.minX + cardRect.width * 0.14
        let endX = cardRect.maxX - cardRect.width * 0.14
        let steps = 120

        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = startX + (endX - startX) * t
            // Smooth envelope at ends so waves taper gracefully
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
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: alpha))
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Upper wave (lighter, representing upload)
    strokeWave(
        yCenter: cardRect.midY + cardRect.height * 0.11,
        amplitude: cardRect.height * 0.12,
        phase: 0.15,
        lineWidth: cardRect.width * 0.068,
        alpha: 0.96
    )

    // Lower wave (slightly softer, representing download)
    strokeWave(
        yCenter: cardRect.midY - cardRect.height * 0.12,
        amplitude: cardRect.height * 0.12,
        phase: 0.95,
        lineWidth: cardRect.width * 0.068,
        alpha: 0.72
    )

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let specs: [(osType: String, size: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
var tocEntries = Data()
var cachedPNGs: [Int: Data] = [:]

for spec in specs {
    let pngData: Data
    if let existing = cachedPNGs[spec.size] {
        pngData = existing
    } else {
        guard let rendered = renderIcon(pixelSize: spec.size) else {
            fputs("Failed to render size \(spec.size)\n", stderr)
            exit(1)
        }
        cachedPNGs[spec.size] = rendered
        pngData = rendered
    }

    var chunkLen = UInt32(8 + pngData.count).bigEndian
    body.append(contentsOf: spec.osType.utf8)
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(pngData)

    // Standard Apple ICNS TOC entry: 4-byte OSType + 4-byte big-endian chunk length
    tocEntries.append(contentsOf: spec.osType.utf8)
    withUnsafeBytes(of: &chunkLen) { tocEntries.append(contentsOf: $0) }
}

var tocChunk = Data()
var tocLen = UInt32(8 + tocEntries.count).bigEndian
tocChunk.append(contentsOf: "TOC ".utf8)
withUnsafeBytes(of: &tocLen) { tocChunk.append(contentsOf: $0) }
tocChunk.append(tocEntries)

var icnsData = Data()
var totalLen = UInt32(8 + tocChunk.count + body.count).bigEndian
icnsData.append(contentsOf: "icns".utf8)
withUnsafeBytes(of: &totalLen) { icnsData.append(contentsOf: $0) }
icnsData.append(tocChunk)
icnsData.append(body)

try icnsData.write(to: URL(fileURLWithPath: outputIcnsPath))
print("Generated \(outputIcnsPath) (\(icnsData.count) bytes)")

if let pngPath = outputPngPath, let png512 = cachedPNGs[512] {
    try png512.write(to: URL(fileURLWithPath: pngPath))
    print("Generated \(pngPath) (\(png512.count) bytes)")
}
