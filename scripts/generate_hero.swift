import Cocoa
import CoreImage
import ImageIO

private func makeFallbackBackdrop(isDark: Bool, targetSize: CGSize) -> CGImage {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(targetSize.width),
        pixelsHigh: Int(targetSize.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to allocate fallback backdrop")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors: CFArray = isDark
        ? [
            CGColor(red: 0.035, green: 0.065, blue: 0.130, alpha: 1.0),
            CGColor(red: 0.048, green: 0.105, blue: 0.205, alpha: 1.0),
            CGColor(red: 0.036, green: 0.080, blue: 0.160, alpha: 1.0)
        ] as CFArray
        : [
            CGColor(red: 0.925, green: 0.945, blue: 0.972, alpha: 1.0),
            CGColor(red: 0.886, green: 0.920, blue: 0.962, alpha: 1.0),
            CGColor(red: 0.935, green: 0.953, blue: 0.976, alpha: 1.0)
        ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: targetSize.width, y: targetSize.height), options: [])
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

private func loadWallpaper(at path: String, isDark: Bool, targetSize: CGSize) -> CGImage {
    guard FileManager.default.fileExists(atPath: path),
          let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        return makeFallbackBackdrop(isDark: isDark, targetSize: targetSize)
    }

    // Use the original ungraded photograph with clean 2:1 aspect-fill crop (no light/dark tinting)
    let srcW = CGFloat(cg.width)
    let srcH = CGFloat(cg.height)
    let targetAspect = targetSize.width / targetSize.height
    let cropW = srcW
    let cropH = min(srcH, cropW / targetAspect)
    let cropTopOffset = srcH * 0.03
    let cropRect = CGRect(x: 0, y: cropTopOffset, width: cropW, height: cropH).integral

    let cropped = cg.cropping(to: cropRect) ?? cg
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(targetSize.width),
        pixelsHigh: Int(targetSize.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to allocate wallpaper bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.interpolationQuality = .high
    ctx.draw(cropped, in: CGRect(origin: .zero, size: targetSize))
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

private func makeFrostedGlassBackdrop(from baseCG: CGImage, blurRadiusPx: CGFloat, saturation: CGFloat) -> CGImage {
    let img = CIImage(cgImage: baseCG)
    var processed = img.clampedToExtent()
    if let blur = CIFilter(name: "CIGaussianBlur") {
        blur.setValue(processed, forKey: kCIInputImageKey)
        blur.setValue(blurRadiusPx, forKey: kCIInputRadiusKey)
        processed = blur.outputImage ?? processed
    }
    if let color = CIFilter(name: "CIColorControls") {
        color.setValue(processed, forKey: kCIInputImageKey)
        color.setValue(saturation, forKey: kCIInputSaturationKey)
        processed = color.outputImage ?? processed
    }
    let gpuCtx = CIContext()
    if let out = gpuCtx.createCGImage(processed, from: img.extent) {
        return out
    }
    let swCtx = CIContext(options: [.useSoftwareRenderer: true])
    return swCtx.createCGImage(processed, from: img.extent) ?? baseCG
}

private func renderNSView(_ view: NSView, appearance: NSAppearance, scale: CGFloat) -> CGImage {
    let pixelW = Int(view.bounds.width * scale)
    let pixelH = Int(view.bounds.height * scale)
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
    ) else {
        fatalError("Failed to allocate view bitmap")
    }
    rep.size = view.bounds.size
    view.appearance = appearance
    appearance.performAsCurrentDrawingAppearance {
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: rep)
    }
    guard let cg = rep.cgImage else {
        fatalError("Failed to extract CGImage from NSView")
    }
    return cg
}

private func makeRealisticHistory() -> ([SpeedHistoryPoint], Double, Double) {
    // Natural 60-second network profile with independent upload & download bursts,
    // calm valleys, and an active download settling smoothly to 24.6 MB/s.
    let mb: Double = 1024.0 * 1024.0
    let kb: Double = 1024.0
    var buf = SpeedHistoryBuffer(capacity: 60)

    let dlProfileMB: [Double] = [
        0.04, 0.05, 0.03, 0.12, 0.35, 0.28, 0.08, 0.05, 0.02, 0.00,
        0.18, 1.40, 5.20, 8.90, 9.40, 6.10, 2.80, 1.15, 0.62, 0.34,
        0.18, 0.12, 0.22, 0.45, 0.31, 0.14, 0.06, 0.02, 0.00, 0.08,
        0.42, 1.85, 3.60, 2.95, 1.40, 0.72, 0.48, 0.90, 3.80, 11.5,
        24.2, 36.8, 43.5, 44.1, 39.2, 31.4, 22.8, 18.5, 21.6, 29.4,
        35.8, 38.2, 34.6, 28.9, 24.1, 21.8, 23.2, 26.4, 25.8, 24.6
    ]
    let ulProfileMB: [Double] = [
        0.02, 0.03, 0.01, 0.04, 0.08, 0.05, 0.02, 0.00, 0.00, 0.02,
        0.12, 0.28, 0.42, 0.35, 0.22, 0.14, 0.10, 0.18, 0.65, 1.95,
        3.20, 3.45, 2.60, 1.45, 0.68, 0.32, 0.15, 0.08, 0.04, 0.02,
        0.05, 0.14, 0.26, 0.19, 0.11, 0.07, 0.05, 0.12, 0.34, 0.62,
        0.95, 1.18, 1.32, 1.12, 0.88, 0.72, 0.58, 0.46, 0.54, 0.78,
        0.96, 1.05, 0.92, 0.74, 0.64, 0.58, 0.68, 0.84, 0.86, 842.0 / 1024.0
    ]

    for i in 0..<60 {
        buf.append(
            upload: ulProfileMB[i] * mb,
            download: dlProfileMB[i] * mb,
            timestamp: 1000.0 + Double(i)
        )
    }
    return (buf.chronologicalPoints(), 842.0 * kb, 24.6 * mb)
}

private func readAppVersion(rootDir: URL) -> String {
    let plistURL = rootDir.appendingPathComponent("Resources/Info.plist")
    guard let data = try? Data(contentsOf: plistURL),
          let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let version = dict["CFBundleShortVersionString"] as? String,
          !version.isEmpty else {
        return "2.4.0"
    }
    return version
}

private func drawSymbol(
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
    img.draw(in: NSRect(x: center.x - s.width * 0.5, y: center.y - s.height * 0.5, width: s.width, height: s.height))
}

private func renderShowcase(rootDir: URL, isDark: Bool, outputPath: String, appVersion: String) {
    let widthPt: CGFloat = 760
    let heightPt: CGFloat = 380
    let scale: CGFloat = 2.0
    let pixelSize = CGSize(width: widthPt * scale, height: heightPt * scale)

    let wallpaperPath = ProcessInfo.processInfo.environment["WAVE_HERO_WALLPAPER"]
        ?? rootDir.appendingPathComponent("notes/hero-wallpaper.jpg").path
    let baseWallpaper = loadWallpaper(at: wallpaperPath, isDark: isDark, targetSize: pixelSize)
    let menuBarGlass = makeFrostedGlassBackdrop(from: baseWallpaper, blurRadiusPx: 34, saturation: isDark ? 1.30 : 1.20)
    let menuGlass = makeFrostedGlassBackdrop(from: baseWallpaper, blurRadiusPx: 54, saturation: isDark ? 1.40 : 1.25)

    let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(pixelSize.width),
        pixelsHigh: Int(pixelSize.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to allocate output bitmap")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.scaleBy(x: scale, y: scale)

    let canvasRect = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
    let outerPath = CGPath(roundedRect: canvasRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    // 1. Misty layered mountain-ridge wallpaper backdrop
    ctx.draw(baseWallpaper, in: canvasRect)

    // 2. Authentic macOS translucent menu bar (28 pt)
    let menuBarH: CGFloat = 28
    let menuBarY = heightPt - menuBarH
    let menuBarRect = CGRect(x: 0, y: menuBarY, width: widthPt, height: menuBarH)

    ctx.saveGState()
    ctx.clip(to: menuBarRect)
    ctx.draw(menuBarGlass, in: canvasRect)
    ctx.setFillColor(isDark
        ? CGColor(red: 0.07, green: 0.10, blue: 0.13, alpha: 0.44)
        : CGColor(red: 0.98, green: 0.99, blue: 1.00, alpha: 0.68))
    ctx.fill(menuBarRect)
    ctx.restoreGState()

    ctx.setFillColor(isDark
        ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.10)
        : CGColor(red: 0, green: 0, blue: 0, alpha: 0.08))
    ctx.fill(CGRect(x: 0, y: menuBarY, width: widthPt, height: 0.5))

    let barInk: NSColor = isDark ? NSColor(calibratedWhite: 0.97, alpha: 0.95) : NSColor(calibratedWhite: 0.08, alpha: 0.92)
    let barMuted: NSColor = isDark ? NSColor(calibratedWhite: 0.97, alpha: 0.82) : NSColor(calibratedWhite: 0.08, alpha: 0.80)

    drawSymbol("apple.logo", pointSize: 13.0, weight: .medium, color: barInk, centeredAt: CGPoint(x: 20, y: menuBarY + 14.5))
    let leftItems: [(String, Bool)] = [("Finder", true), ("File", false), ("Edit", false), ("View", false), ("Window", false)]
    var lx: CGFloat = 41
    for (title, bold) in leftItems {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.0, weight: bold ? .semibold : .regular),
            .foregroundColor: bold ? barInk : barMuted
        ]
        let sz = NSString(string: title).size(withAttributes: attrs)
        NSString(string: title).draw(at: CGPoint(x: lx, y: menuBarY + (menuBarH - sz.height) * 0.5 + 0.5), withAttributes: attrs)
        lx += sz.width + 16
    }

    // Right status cluster: Wave (pressed) + solid Battery + Wi-Fi + Control Center + Time
    let rightEdge = widthPt - 16
    let timeStr = "Tue 09:41"
    let timeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13.0, weight: .medium),
        .foregroundColor: barInk
    ]
    let timeSize = NSString(string: timeStr).size(withAttributes: timeAttrs)
    let timeX = rightEdge - timeSize.width
    NSString(string: timeStr).draw(at: CGPoint(x: timeX, y: menuBarY + (menuBarH - timeSize.height) * 0.5 + 0.5), withAttributes: timeAttrs)

    drawSymbol("switch.2", pointSize: 12.2, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 20, y: menuBarY + 14))
    drawSymbol("wifi", pointSize: 12.8, weight: .medium, color: barInk, centeredAt: CGPoint(x: timeX - 47, y: menuBarY + 14))
    drawSymbol("battery.100", pointSize: 14.8, weight: .regular, color: barInk, centeredAt: CGPoint(x: timeX - 79, y: menuBarY + 14))

    let (history, liveUp, liveDown) = makeRealisticHistory()
    let upText = SpeedFormatter.formatRate(liveUp, mode: .bytes, displayStyle: .standard)
    let downText = SpeedFormatter.formatRate(liveDown, mode: .bytes, displayStyle: .standard)

    let waveW: CGFloat = StatusBarRenderer.standardItemWidth
    let waveH: CGFloat = StatusBarRenderer.itemHeight
    let waveX = timeX - 104 - waveW
    let pillX = waveX - 6
    let pillRect = CGRect(x: pillX, y: menuBarY + 3, width: waveW + 12, height: menuBarH - 6)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
    ctx.setFillColor(isDark
        ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        : CGColor(red: 0, green: 0, blue: 0, alpha: 0.09))
    ctx.fillPath()
    ctx.restoreGState()

    let statusTemplate = StatusBarRenderer.render(
        uploadText: upText,
        downloadText: downText,
        arrowStyle: .arrow,
        displayStyle: .standard,
        isOffline: false
    )
    let tintedStatus = NSImage(size: statusTemplate.size, flipped: false) { rect in
        statusTemplate.draw(in: rect)
        barInk.setFill()
        rect.fill(using: .sourceIn)
        return true
    }
    tintedStatus.draw(in: NSRect(x: waveX, y: menuBarY + (menuBarH - waveH) * 0.5, width: waveW, height: waveH))

    // 3. Refined macOS native dropdown menu (tighter real NSMenu row rhythm + layered shadow + Liquid Glass rim)
    let menuW: CGFloat = MenuHeaderView.defaultSize.width
    let menuH: CGFloat = MenuHeaderView.defaultSize.height + 112
    let menuX = min(pillX, widthPt - menuW - 16)
    let menuY = menuBarY - 6 - menuH
    let menuRect = CGRect(x: menuX, y: menuY, width: menuW, height: menuH)
    let menuPath = CGPath(roundedRect: menuRect, cornerWidth: 14, cornerHeight: 14, transform: nil)

    // Wide ambient shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 38, color: CGColor(red: 0, green: 0, blue: 0, alpha: isDark ? 0.54 : 0.20))
    ctx.addPath(menuPath)
    ctx.setFillColor(isDark
        ? CGColor(red: 0.09, green: 0.12, blue: 0.15, alpha: 0.72)
        : CGColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 0.82))
    ctx.fillPath()
    ctx.restoreGState()

    // Tighter contact shadow for crisp elevation
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 8, color: CGColor(red: 0, green: 0, blue: 0, alpha: isDark ? 0.30 : 0.09))
    ctx.addPath(menuPath)
    ctx.setFillColor(isDark
        ? CGColor(red: 0.09, green: 0.12, blue: 0.15, alpha: 0.60)
        : CGColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 0.70))
    ctx.fillPath()
    ctx.restoreGState()

    // Frosted glass refraction of the wallpaper behind the menu
    ctx.saveGState()
    ctx.addPath(menuPath)
    ctx.clip()
    ctx.draw(menuGlass, in: canvasRect)
    ctx.setFillColor(isDark
        ? CGColor(red: 0.10, green: 0.13, blue: 0.17, alpha: 0.72)
        : CGColor(red: 0.98, green: 0.988, blue: 0.995, alpha: 0.84))
    ctx.fill(menuRect)
    ctx.restoreGState()

    // Crisp specular glass border
    ctx.saveGState()
    ctx.addPath(menuPath)
    ctx.setStrokeColor(isDark
        ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.20)
        : CGColor(red: 1, green: 1, blue: 1, alpha: 0.76))
    ctx.setLineWidth(0.9)
    ctx.strokePath()
    ctx.restoreGState()

    if !isDark {
        ctx.saveGState()
        let outerRing = CGPath(roundedRect: menuRect.insetBy(dx: -0.5, dy: -0.5), cornerWidth: 14.5, cornerHeight: 14.5, transform: nil)
        ctx.addPath(outerRing)
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.09))
        ctx.setLineWidth(0.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Render REAL compiled MenuHeaderView from Sources/MenuHeaderView.swift
    let headerView = MenuHeaderView(frame: NSRect(origin: .zero, size: MenuHeaderView.defaultSize))
    let netInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: "Wi-Fi",
        bsdName: "en0",
        localIPv4: "192.168.1.23"
    )
    let snapshot = MenuHeaderSnapshot(
        history: history,
        currentUploadBytesPerSec: liveUp,
        currentDownloadBytesPerSec: liveDown,
        refreshInterval: 1.0,
        windowSeconds: 60.0,
        networkInfo: netInfo,
        unitMode: .bytes,
        arrowStyle: .arrow
    )
    appearance.performAsCurrentDrawingAppearance {
        headerView.update(snapshot: snapshot)
    }
    let headerCG = renderNSView(headerView, appearance: appearance, scale: scale)
    let headerRect = CGRect(
        x: menuX,
        y: menuY + menuH - MenuHeaderView.defaultSize.height - 6,
        width: MenuHeaderView.defaultSize.width,
        height: MenuHeaderView.defaultSize.height
    )
    ctx.draw(headerCG, in: headerRect)

    // Authentic compact macOS NSMenu rows
    let primaryText: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.95) : NSColor(calibratedWhite: 0.09, alpha: 0.94)
    let secondaryText: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.46) : NSColor(calibratedWhite: 0.09, alpha: 0.44)
    let chevronColor: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 0.60) : NSColor(calibratedWhite: 0.12, alpha: 0.54)
    let sepColor = isDark ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.12) : CGColor(red: 0, green: 0, blue: 0, alpha: 0.085)
    let menuFont = NSFont.menuFont(ofSize: 13)
    let previewFont = NSFont.menuFont(ofSize: 12)

    func drawMenuRow(yCenter: CGFloat, label: String, preview: String? = nil, chevron: Bool = false, shortcut: String? = nil) {
        let attr = NSMutableAttributedString(string: label, attributes: [.font: menuFont, .foregroundColor: primaryText])
        if let preview {
            attr.append(NSAttributedString(string: "  \(preview)", attributes: [.font: previewFont, .foregroundColor: secondaryText]))
        }
        let sz = attr.size()
        attr.draw(at: CGPoint(x: menuX + 14, y: yCenter - sz.height * 0.5 + 0.5))

        if chevron {
            drawSymbol("chevron.right", pointSize: 9.8, weight: .semibold, color: chevronColor, centeredAt: CGPoint(x: menuX + menuW - 18, y: yCenter))
        }
        if let shortcut {
            let sAttrs: [NSAttributedString.Key: Any] = [.font: menuFont, .foregroundColor: secondaryText]
            let sSz = NSString(string: shortcut).size(withAttributes: sAttrs)
            NSString(string: shortcut).draw(at: CGPoint(x: menuX + menuW - 16 - sSz.width, y: yCenter - sSz.height * 0.5 + 0.5), withAttributes: sAttrs)
        }
    }

    var rowY = headerRect.minY - 5
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.5))

    rowY -= 18
    drawMenuRow(yCenter: rowY, label: "Settings", chevron: true)

    rowY -= 24
    drawMenuRow(yCenter: rowY, label: "Check for Updates", preview: "v\(appVersion)")

    rowY -= 17
    ctx.setFillColor(sepColor)
    ctx.fill(CGRect(x: menuX + 14, y: rowY, width: menuW - 28, height: 0.5))

    rowY -= 18
    drawMenuRow(yCenter: rowY, label: "Quit Wave", shortcut: "⌘Q")

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    do {
        try png.write(to: URL(fileURLWithPath: outputPath))
        print("Generated \(outputPath) (\(png.count) bytes)")
    } catch {
        fatalError("Failed to write \(outputPath): \(error)")
    }
}

@main
struct HeroRenderer {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let rootDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
            ? CommandLine.arguments[1]
            : FileManager.default.currentDirectoryPath)
        let appVersion = readAppVersion(rootDir: rootDir)
        let assetsDir = rootDir.appendingPathComponent("assets")
        try? FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        renderShowcase(
            rootDir: rootDir,
            isDark: false,
            outputPath: assetsDir.appendingPathComponent("hero-light.png").path,
            appVersion: appVersion
        )
        renderShowcase(
            rootDir: rootDir,
            isDark: true,
            outputPath: assetsDir.appendingPathComponent("hero-dark.png").path,
            appVersion: appVersion
        )
    }
}
