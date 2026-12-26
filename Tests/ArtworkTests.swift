import Cocoa

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
func checkSize(_ file: String, _ width: Int, _ height: Int) throws {
    let url = root.appendingPathComponent("assets/\(file)")
    let image = NSBitmapImageRep(data: try Data(contentsOf: url))!
    precondition(image.pixelsWide == width && image.pixelsHigh == height, "Unexpected dimensions for \(file)")
}
for file in ["hero-dark.png", "hero-light.png", "social-preview.png"] {
    let width = file.hasPrefix("hero") ? 1520 : 1280
    try checkSize(file, width, width/2)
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
try checkSize("icon.png", 512, 512)
// Verify the deep ocean backdrop, luminous blue wave ribbons, and crisp white title on the social card.
let card = NSBitmapImageRep(data: try Data(contentsOf: root.appendingPathComponent("assets/social-preview.png")))!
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

// Validate the generated ICNS during artwork generation or an app bundle on demand.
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
        guard let size = slots.removeValue(forKey: tag), png.starts(with: [137,80,78,71,13,10,26,10]),
              let image = NSBitmapImageRep(data: png) else { fatalError("Invalid ICNS slot: \(tag)") }
        precondition(image.pixelsWide == size && image.pixelsHigh == size, "Incorrect size for \(tag)")
        if size == 512 { precondition(png == reference, "App icon differs from README icon") }
    }
    precondition(slots.isEmpty, "Missing icon slots: \(slots.keys)")
}

if let path = CommandLine.arguments.dropFirst().first {
    try checkIcon(URL(fileURLWithPath: path))
    print("All 10 icon slots are valid and the 512 px icons match the README icon.")
}
print("Artwork dimensions, menu placement and social card checks passed.")
