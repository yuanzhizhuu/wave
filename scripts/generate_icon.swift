import Cocoa
import CoreGraphics

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_icns_path> [output_png_path]\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let outputPngPath: String? = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil

typealias RGB = SIMD3<Double>
typealias Point = SIMD2<Double>
let white = RGB(repeating: 255)
func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * clamp(t) }
func bell(_ x: Double) -> Double { exp(-x * x) }
func dot(_ a: Point, _ b: Point) -> Double { a.x * b.x + a.y * b.y }
// Original Wave proportions in top-down card coordinates.
let span = 0.81
let radius = 0.068 / 2
func wave(_ t: Double, _ upper: Bool) -> Point {
    let phase = upper ? 0.15 : 0.95
    let amplitude = 0.12 * (0.45 + 0.55 * sin(t * .pi))
    return Point(0.14 + 0.72 * t, (upper ? 0.39 : 0.62) - sin(2 * .pi * t + phase) * amplitude)
}

// Closest point on the stroke gives a continuous glass normal, including round caps.
func field(_ upper: Bool, _ n: Int) -> [Point] {
    var vectors = Array(repeating: Point(2, 2), count: n * n)
    let scale = Double(n) * span
    let steps = max(120, n / 4)
    var a = wave(0, upper)
    for i in 1...steps {
        let b = wave(Double(i) / Double(steps), upper)
        let v = b - a
        let inv = 1 / dot(v, v)
        func pixel(_ x: Double) -> Int { min(n - 1, max(0, Int((x - 0.5) * scale + Double(n) / 2))) }
        let reach = radius * 3
        for y in pixel(a.y - reach)...pixel(a.y + reach) {
            for x in pixel(a.x - reach)...pixel(b.x + reach) {
                let p = (Point(Double(x), Double(y)) + (0.5 - Double(n) / 2)) / scale + 0.5
                let delta = p - a - v * clamp(dot(p - a, v) * inv)
                let k = y * n + x
                if dot(delta, delta) < dot(vectors[k], vectors[k]) { vectors[k] = delta }
            }
        }
        a = b
    }
    return vectors
}

func renderIcon(pixelSize size: Int) -> Data? {
    // Supersample the subpixel rim. Small Dock sizes get more diffuse white.
    let factor = size < 256 ? 4 : 2
    let n = size * factor
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32)!
    let bytes = bitmap.bitmapData!
    let scale = Double(n) * span
    let small = clamp(96 / Double(size))
    let top = field(true, n)
    let bottom = field(false, n)
    func sample(_ i: Int, _ j: Int) -> SIMD4<Double> {
        let x = (Double(i) + 0.5 - Double(n) / 2) / scale + 0.5
        let y = (Double(j) + 0.5 - Double(n) / 2) / scale + 0.5
        let corner = 0.225
        let inner = 0.5 - corner
        let u = abs(x - 0.5) - inner
        let v = abs(y - 0.5) - inner
        let d = corner - hypot(max(0, u), max(0, v)) - min(max(u, v), 0)
        let mask = clamp(d * scale + 0.5)
        let shadow = 0.22 * bell(max(0, -d - (y - 0.5) * radius) / radius)
        // Deep blue to sky blue sampled from the concept, softened at top left.
        let t = (1 - y + x) * 0.5
        var c = mix(RGB(9, 46, 147), RGB(34, 126, 211), t * 2)
        c = mix(c, RGB(64, 190, 237), t * 2 - 1)
        c = mix(c, white, 0.27 * bell((x - 0.13) / 0.62) * bell(y / 0.54))
        let light = clamp(1 - (x + y) / 2)
        c = mix(c, white, (0.04 + 0.22 * light * light) * bell(d / radius))
        c = mix(c, white, (0.10 + 0.51 * light * light) * bell((d - radius / 10) / (radius / 14)))
        for upper in [true, false] {
            let k = j * n + i
            let delta = (upper ? top[k] : bottom[k]) / radius
            let r = sqrt(dot(delta, delta))
            if r > 2.9 { continue }
            let ny = delta.y / max(r, 0.001)
            let edge = 1 - r
            // A shallow lens, with a narrow fresnel rim under a top-left softbox.
            let facing = clamp(0.5 - 0.43 * ny - 0.17 * delta.x)
            let pale = (upper ? 0.59 : 0.35) + small * 0.11
            var glass = mix(c, upper ? white : RGB(208, 244, 255), pale)
            glass = mix(glass, white, 0.13 * r * r + 0.20 * facing * bell((edge - 0.15) / 0.18))
            glass = mix(glass, RGB(124, 206, 255), 0.11 * (1 - facing) * bell((edge - 0.22) / 0.16))
            glass = mix(glass, white, (0.34 + 0.55 * facing) * bell((edge - 0.043) / 0.055))
            c = mix(c, RGB(4, 39, 112), 0.18 * bell((edge + 0.24 * ny) / 0.48))
            c = mix(c, glass, clamp(edge * radius * scale + 0.5))
        }
        let rgb = c * mask + RGB(0, 15, 50) * (shadow * (1 - mask))
        return SIMD4(rgb.x, rgb.y, rgb.z, 255 * (mask + shadow * (1 - mask)))
    }
    for y in 0..<size {
        for x in 0..<size {
            var value = SIMD4<Double>.zero
            for j in 0..<factor {
                for i in 0..<factor { value += sample(x * factor + i, y * factor + j) }
            }
            for channel in 0..<4 {
                bytes[(y * size + x) * 4 + channel] = UInt8(
                    clamping: Int((value[channel] / Double(factor * factor)).rounded()))
            }
        }
    }
    return bitmap.representation(using: .png, properties: [:])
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
    ("ic10", 1024),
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
