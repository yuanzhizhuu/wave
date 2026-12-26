import Cocoa

func renderSocialPreview(_ root: URL) throws {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 640, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 32)!
    let ns = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    let ctx = ns.cgContext
    let frame = CGRect(origin: .zero, size: rep.size)
    drawDesktop(root, frame, dark: false)
    // Keep the seascape visible around the panel on the 8 px grid.
    let panel = frame.insetBy(dx: 96, dy: 80)
    let mask = CGPath(roundedRect: panel, cornerWidth: 48, cornerHeight: 48, transform: nil)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18), blur: 46, color: NSColor.black.withAlphaComponent(0.36).cgColor
    )
    ctx.addPath(mask)
    ctx.setFillColor(NSColor(srgbRed: 0.055, green: 0.078, blue: 0.118, alpha: 0.92).cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(mask)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
    ctx.setLineWidth(2)
    ctx.strokePath()
    let appearance = NSAppearance(named: .darkAqua)!
    let (history, liveUp, liveDown) = makeRealisticHistory()
    let scale: CGFloat = 5
    let headerCG = renderHeader(
        appearance: appearance, scale: scale, history: history,
        liveUp: liveUp, liveDown: liveDown)

    let icon = NSImage(contentsOf: root.appendingPathComponent("assets/icon.png"))!
    icon.draw(in: NSRect(x: 136, y: 391, width: 134, height: 134))
    func label(
        _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor,
        _ weight: NSFont.Weight = .semibold
    ) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let line = CTLineCreateWithAttributedString(attr)
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x - box.minX, y: y - box.midY)
        CTLineDraw(line, ctx)
    }
    label("Wave", 284, 484, 68, .white, .bold)
    label("Network speed in your Mac’s menu bar", 284, 421, 29, NSColor(white: 1, alpha: 0.72), .medium)
    for up in [true, false] {
        let value = SpeedFormatter.formatRate(up ? liveUp : liveDown, mode: .bytes, displayStyle: .standard)
        let centerY: CGFloat = up ? 488 : 428
        drawSymbol(
            up ? "arrow.up" : "arrow.down", pointSize: 34, weight: .semibold,
            color: NSColor(cgColor: tone(up ? 0xff9f32 : 0x429cff))!, centeredAt: CGPoint(x: 884, y: centerY))
        label(value, 928, centerY, 40, NSColor(white: 0.94, alpha: 1))
    }
    // Isolate the chart between the header metrics and the network row.
    let graph = headerCG.cropping(to: CGRect(x: 0, y: 35 * scale, width: 1280, height: 76 * scale))!
    ctx.draw(graph, in: CGRect(x: 112, y: 105, width: 1056, height: 264))
    NSGraphicsContext.restoreGraphicsState()
    let assets = root.appendingPathComponent("assets")
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode social preview")
    }
    let url = assets.appendingPathComponent("social-preview.png")
    try data.write(to: url, options: .atomic)
    print("Generated \(url.path) (\(data.count) bytes)")
}
