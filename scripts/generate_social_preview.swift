import Cocoa
import CoreText

func renderSocialPreview(_ root: URL) throws {
    let iconURL = root.appendingPathComponent("assets/icon.png")
    let width = 1280
    let height = width / 2
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let canvas = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: rgb,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    let pixels = canvas.data!.assumingMemoryBound(to: UInt8.self)

    typealias Light = SIMD3<Double>
    func bell(_ x: Double) -> Double { exp(-x * x) }

    // The ribbons share a period and offset like the two strokes in the app mark.
    // Draw fine contours in linear additive layers, with a wider pool of light at the crest.
    for x in 0..<width {
        let u = (Double(x) + 0.5) / Double(width)
        var column = [Light](repeating: .zero, count: height)
        for y in 0..<height {
            let v = Double(y) / Double(height)
            let air = bell((u - 0.50) * 2.2) * bell((v - 0.58) * 1.95)
            let sea = bell((u - 0.75) * 2.3) * bell((v - 0.87) * 4)
            column[y] = Light(4, 10, 25) + Light(5, 25, 51) * air + Light(0, 16, 38) * sea
        }
        for band in 0...1 {
            let phase = 2 * Double.pi * (u * 1.18 - 0.01)
            let crest = 489 - 77 * cos(phase - 0.73) + 15 * sin(phase * 2 - 0.2)
            let swell = 504 - 64 * cos(phase + 0.54) - 17 * sin(phase * 2)
            let edge = band == 0 ? crest : swell
            let color = band == 0 ? Light(0.22, 0.75, 1) : Light(0.12, 0.39, 1)
            let power = band == 0
                ? 0.55 + 0.45 * bell((u - 0.81) * 5)
                : 0.68 + 0.32 * bell((u - 0.28) * 5)
            for y in 0..<height {
                let d = Double(y) - edge
                let haze = 34 * bell(d / 68) + 32 * bell(d / 15) + 30 * bell(d / 4)
                column[y] += color * (power * haze)
            }
            // 32 strands over the lower quarter, progressively dispersing toward the foot.
            for j in 0...32 {
                let t = Double(j) / 32
                let spread = band == 0 ? 128 + 104 * sin(phase - 0.9) : 121 - 128 * sin(phase + 0.75)
                let path = edge + t * spread + 40 * t * t * sin(phase * 2 + Double(band))
                let strength = power * (j == 0 ? 170 : 66 * pow(1 - t, 1.45))
                let ink = j == 0 ? color + Light(0.34, 0.14, 0) : color
                let radius = j == 0 ? 1.15 : 0.78
                for y in (Int(path) - 4)...(Int(path) + 4) where y >= 0 && y < height {
                    column[y] += ink * (strength * bell((Double(y) - path) / radius))
                }
            }
        }
        for y in 0..<height {
            let offset = 4 * (y * width + x)
            // Sub-LSB ordered variation suppresses banding in near-black gradients.
            let dither = Double((x * 37 + y * 59 + x * y * 17) % 101) / 101
            for c in 0..<3 {
                pixels[offset + c] = UInt8(min(255, column[y][c] + dither))
            }
            pixels[offset + 3] = 255
        }
    }

    func makeLine(_ text: String, size: CGFloat, weight: NSFont.Weight, tint: CGColor) -> CTLine {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return CTLineCreateWithAttributedString(NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: NSColor(cgColor: tint)!]
        ))
    }
    func drawLine(_ text: CTLine, left: CGFloat, centerY: CGFloat) {
        let box = CTLineGetBoundsWithOptions(text, .useGlyphPathBounds)
        canvas.textPosition = CGPoint(x: left - box.minX, y: centerY - box.midY)
        CTLineDraw(text, canvas)
    }

    // Optical centering uses the visible 80% of the macOS icon canvas.
    let title = makeLine("Wave", size: 128, weight: .bold, tint: CGColor(gray: 1, alpha: 1))
    let caption = makeLine(
        "Network speed in your Mac’s menu bar",
        size: 36,
        weight: .medium,
        tint: CGColor(srgbRed: 0.76, green: 0.85, blue: 0.96, alpha: 1)
    )
    let middle = CGFloat(width) / 2
    let side: CGFloat = 160
    let gap: CGFloat = 32
    let origin = middle - (side * 0.8 + gap + CTLineGetBoundsWithOptions(title, .useGlyphPathBounds).width) / 2
    let icon = NSBitmapImageRep(data: try Data(contentsOf: iconURL))!.cgImage!
    canvas.interpolationQuality = .high
    canvas.draw(icon, in: CGRect(x: origin - side * 0.1, y: 440 - side / 2, width: side, height: side))
    drawLine(title, left: origin + side * 0.8 + gap, centerY: 440)
    drawLine(caption, left: middle - CTLineGetBoundsWithOptions(caption, .useGlyphPathBounds).width / 2, centerY: 304)

    let dist = root.appendingPathComponent("dist")
    try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
    guard let png = NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:]) else {
        fatalError("Could not encode social preview")
    }
    let url = dist.appendingPathComponent("social-preview.png")
    try png.write(to: url, options: .atomic)
    print("Generated \(url.path) (\(png.count) bytes)")
}
