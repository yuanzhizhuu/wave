import Cocoa

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func checkSize(at url: URL, _ width: Int, _ height: Int) throws {
    let image = NSBitmapImageRep(data: try Data(contentsOf: url))!
    precondition(image.pixelsWide == width && image.pixelsHigh == height,
                 "Unexpected dimensions for \(url.lastPathComponent)")
}

for file in ["hero-dark.png", "hero-light.png"] {
    try checkSize(at: root.appendingPathComponent("assets/\(file)"), 1520, 760)
}
// Sample the chart-free menu margin and verify an unobstructed ocean below the horizon.
for dark in [false, true] {
    let file = dark ? "hero-dark.png" : "hero-light.png"
    let rep = NSBitmapImageRep(data: try Data(contentsOf: root.appendingPathComponent("assets/\(file)")))!
    func brightness(_ x: Int, _ y: Int) -> CGFloat {
        rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.brightnessComponent
    }
    let menu = brightness(1450, 175)
    precondition(dark ? menu < 0.3 : menu > 0.9, "Unexpected menu appearance")
    if ProcessInfo.processInfo.environment["WAVE_HERO_WALLPAPER"] != nil { continue }
    let sky = brightness(320, 180)
    let sea = brightness(320, 600)
    precondition(abs(sky - sea) > 0.05, "Expected a photographic background")
    precondition(abs(menu - sky) > 0.08, "Expected the menu on the right")
}
try checkSize(at: root.appendingPathComponent("assets/icon.png"), 512, 512)

// Validate the GitHub social preview card when generated locally (dist/social-preview.png).
func checkSocialCard(_ url: URL) throws {
    try checkSize(at: url, 1280, 640)
    let card = NSBitmapImageRep(data: try Data(contentsOf: url))!
    func sample(_ x: Int, _ y: Int) -> NSColor {
        card.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    }
    let topBackdrop = sample(640, 40)
    precondition(topBackdrop.blueComponent > topBackdrop.redComponent && topBackdrop.brightnessComponent < 0.25,
                 "Expected deep navy backdrop at top of social card")
    var maxWaveBrightness: CGFloat = 0
    var peakBlueDominates = false
    for y in 420..<600 {
        let c = sample(1040, y)
        if c.brightnessComponent > maxWaveBrightness {
            maxWaveBrightness = c.brightnessComponent
            peakBlueDominates = c.blueComponent > c.redComponent
        }
    }
    precondition(maxWaveBrightness > topBackdrop.brightnessComponent + 0.35 && peakBlueDominates,
                 "Expected luminous blue wave ribbon in lower third of social card")
    var titleHasBrightInk = false
    for x in 560..<860 where !titleHasBrightInk {
        for y in 160..<240 where sample(x, y).brightnessComponent > 0.85 {
            titleHasBrightInk = true
            break
        }
    }
    precondition(titleHasBrightInk, "Expected high-contrast title on social card")
}

// Validate the generated ICNS during artwork generation, test runs, or an app bundle on demand.
func checkIcon(_ url: URL) throws {
    let data = try Data(contentsOf: url)
    var slots = ["icp4": 16, "ic11": 32, "icp5": 32, "ic12": 64, "ic07": 128,
                 "ic13": 256, "ic08": 256, "ic14": 512, "ic09": 512, "ic10": 1024]
    let reference = try Data(contentsOf: root.appendingPathComponent("assets/icon.png"))
    func length(at offset: Int) -> Int {
        Int(UInt32(bigEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }))
    }
    precondition(data.count >= 8 && data.starts(with: "icns".utf8) && length(at: 4) == data.count)
    var offset = 8
    while offset < data.count {
        precondition(offset + 8 <= data.count)
        let tag = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
        let end = offset + length(at: offset + 4)
        precondition(end >= offset + 8 && end <= data.count)
        defer { offset = end }
        if tag == "TOC " { continue }
        let png = data.subdata(in: (offset + 8)..<end)
        guard let size = slots.removeValue(forKey: tag), png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let image = NSBitmapImageRep(data: png) else { fatalError("Invalid ICNS slot: \(tag)") }
        precondition(image.pixelsWide == size && image.pixelsHigh == size, "Incorrect size for \(tag)")
        if size == 512 { precondition(png == reference, "App icon differs from README icon") }
    }
    precondition(slots.isEmpty, "Missing icon slots: \(slots.keys)")
}

var iconPath: String?
var socialPath: String?
var args = Array(CommandLine.arguments.dropFirst())
var i = 0
while i < args.count {
    switch args[i] {
    case "--icon":
        precondition(i + 1 < args.count, "Missing path after --icon")
        iconPath = args[i + 1]
        i += 2
    case "--social":
        precondition(i + 1 < args.count, "Missing path after --social")
        socialPath = args[i + 1]
        i += 2
    default:
        // Allow legacy positional .icns path
        if iconPath == nil && args[i].hasSuffix(".icns") {
            iconPath = args[i]
            i += 1
        } else {
            fatalError("Unknown argument: \(args[i])")
        }
    }
}

var verified = ["hero previews", "README icon"]
if let path = iconPath {
    try checkIcon(URL(fileURLWithPath: path))
    verified.append("10 ICNS slots (matching assets/icon.png)")
}
if let path = socialPath {
    try checkSocialCard(URL(fileURLWithPath: path))
    verified.append("social card")
}
print("Artwork checks passed: \(verified.joined(separator: ", ")).")
