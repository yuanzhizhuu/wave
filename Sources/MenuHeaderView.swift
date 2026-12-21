import Cocoa

struct SpeedHistoryPoint {
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
}

struct MenuHeaderSnapshot {
    let history: [SpeedHistoryPoint]
    let currentUploadBytesPerSec: Double
    let currentDownloadBytesPerSec: Double
    let windowSeconds: TimeInterval
    let networkInfo: ActiveNetworkInfo
    let unitMode: SpeedUnitMode
    let arrowStyle: ArrowStyle
}

/// Fixed-capacity in-memory ring buffer for the last N speed samples (zero disk writes).
struct SpeedHistoryBuffer {
    let capacity: Int
    private var storage: [SpeedHistoryPoint]
    private var writeIndex: Int = 0
    private var count: Int = 0

    init(capacity: Int = 60) {
        self.capacity = max(2, capacity)
        self.storage = Array(
            repeating: SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0),
            count: max(2, capacity)
        )
    }

    mutating func append(upload: Double, download: Double) {
        storage[writeIndex] = SpeedHistoryPoint(
            uploadBytesPerSec: max(0, upload),
            downloadBytesPerSec: max(0, download)
        )
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    mutating func clear() {
        for i in 0..<capacity {
            storage[i] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0)
        }
        writeIndex = 0
        count = 0
    }

    /// Returns a chronological slice of length `capacity`, left-padded with zeros until full.
    func chronologicalPoints() -> [SpeedHistoryPoint] {
        var result = Array(
            repeating: SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0),
            count: capacity
        )
        let padCount = capacity - count
        let start = (count < capacity) ? 0 : writeIndex
        for i in 0..<count {
            result[padCount + i] = storage[(start + i) % capacity]
        }
        return result
    }
}

/// Restrained Apple-native palette: Glacier Blue for Download (protagonist), Silver Mist for Upload (supporting).
private enum WavePalette {
    static func downloadColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.369, green: 0.620, blue: 0.961, alpha: 1.0) // #5E9EF5
            : NSColor(srgbRed: 0.180, green: 0.482, blue: 0.910, alpha: 1.0) // #2E7BE8
    }

    /// Continuous single-family cool-blue progression bound to absolute peak speed (1 MB/s -> 50 MB/s):
    /// airy mist sky blue at low speeds -> crisp Glacier Blue -> deep electric/cobalt blue at high speeds.
    static func downloadTideColor(isDark: Bool, tide: CGFloat) -> NSColor {
        let t = min(1.0, max(0.0, tide))
        if isDark {
            let r = (126.0 + (56.0 - 126.0) * t) / 255.0
            let g = (174.0 + (152.0 - 174.0) * t) / 255.0
            let b = (232.0 + (255.0 - 232.0) * t) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = (98.0 + (16.0 - 98.0) * t) / 255.0
            let g = (148.0 + (86.0 - 148.0) * t) / 255.0
            let b = (218.0 + (224.0 - 218.0) * t) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
    }

    static func uploadColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.659, green: 0.690, blue: 0.745, alpha: 1.0) // #A8B0BE
            : NSColor(srgbRed: 0.424, green: 0.463, blue: 0.529, alpha: 1.0) // #6C7687
    }

    /// Continuous subordinate Silver Mist progression bound to upload peak speed (1 MB/s -> 15 MB/s):
    /// soft whisper silver at low speeds -> crisp metallic slate/silver at high upload without overpowering Glacier Blue.
    static func uploadTideColor(isDark: Bool, tide: CGFloat) -> NSColor {
        let t = min(1.0, max(0.0, tide))
        if isDark {
            let r = (158.0 + (207.0 - 158.0) * t) / 255.0
            let g = (167.0 + (215.0 - 167.0) * t) / 255.0
            let b = (182.0 + (228.0 - 182.0) * t) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = (122.0 + (74.0 - 122.0) * t) / 255.0
            let g = (132.0 + (85.0 - 132.0) * t) / 255.0
            let b = (148.0 + (104.0 - 148.0) * t) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
    }
}

/// Live colored-arrow speed readout layer drawn inside the top strip.
private final class LiveSpeedContentView: NSView {
    private var uploadText: String = "0 KB/s"
    private var downloadText: String = "0 KB/s"
    private var isUploadActive: Bool = false
    private var isDownloadActive: Bool = false
    private var isOffline: Bool = false
    private var arrowStyle: ArrowStyle = .arrow

    func update(
        uploadBytesPerSec: Double,
        downloadBytesPerSec: Double,
        isOffline: Bool,
        unitMode: SpeedUnitMode,
        arrowStyle: ArrowStyle
    ) {
        let nextUp = isOffline ? "—" : SpeedFormatter.formatRate(uploadBytesPerSec, mode: unitMode, displayStyle: .standard)
        let nextDown = isOffline ? "—" : SpeedFormatter.formatRate(downloadBytesPerSec, mode: unitMode, displayStyle: .standard)
        let nextUpActive = !isOffline && uploadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec
        let nextDownActive = !isOffline && downloadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec

        if nextUp != uploadText || nextDown != downloadText ||
            nextUpActive != isUploadActive || nextDownActive != isDownloadActive ||
            isOffline != self.isOffline || arrowStyle != self.arrowStyle {
            uploadText = nextUp
            downloadText = nextDown
            isUploadActive = nextUpActive
            isDownloadActive = nextDownActive
            self.isOffline = isOffline
            self.arrowStyle = arrowStyle
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let uploadTint = WavePalette.uploadColor(isDark: isDark)
        let downloadTint = WavePalette.downloadColor(isDark: isDark)

        let midY = bounds.height * 0.5
        let arrowScale: CGFloat = (arrowStyle == .arrow) ? 1.15 : 1.18
        let arrowTextGap: CGFloat = 6.0
        let groupGap: CGFloat = 13.0

        var cursorX: CGFloat = 3.5

        // Upload vector arrow (silver mist)
        let upArrowAlpha: CGFloat = isOffline ? 0.30 : (isUploadActive ? 0.85 : 0.55)
        ctx.saveGState()
        ctx.translateBy(x: cursorX, y: midY)
        ctx.scaleBy(x: arrowScale, y: arrowScale)
        StatusBarRenderer.drawArrow(
            style: arrowStyle,
            isUp: true,
            center: .zero,
            color: uploadTint.withAlphaComponent(upArrowAlpha).cgColor,
            in: ctx
        )
        ctx.restoreGState()
        cursorX += arrowTextGap

        let upColor: NSColor = isOffline ? .tertiaryLabelColor : (isUploadActive ? .labelColor : .secondaryLabelColor)
        let upStr = NSAttributedString(
            string: uploadText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: isUploadActive ? .medium : .regular),
                .foregroundColor: upColor
            ]
        )
        let upSize = upStr.size()
        upStr.draw(at: NSPoint(x: cursorX, y: midY - upSize.height * 0.5))
        cursorX += upSize.width + groupGap

        // Download vector arrow (glacier blue)
        let downArrowAlpha: CGFloat = isOffline ? 0.30 : (isDownloadActive ? 1.0 : 0.78)
        ctx.saveGState()
        ctx.translateBy(x: cursorX, y: midY)
        ctx.scaleBy(x: arrowScale, y: arrowScale)
        StatusBarRenderer.drawArrow(
            style: arrowStyle,
            isUp: false,
            center: .zero,
            color: downloadTint.withAlphaComponent(downArrowAlpha).cgColor,
            in: ctx
        )
        ctx.restoreGState()
        cursorX += arrowTextGap

        let downColor: NSColor = isOffline ? .tertiaryLabelColor : (isDownloadActive ? .labelColor : .secondaryLabelColor)
        let downStr = NSAttributedString(
            string: downloadText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: isDownloadActive ? .medium : .regular),
                .foregroundColor: downColor
            ]
        )
        let downSize = downStr.size()
        downStr.draw(at: NSPoint(x: cursorX, y: midY - downSize.height * 0.5))
    }
}

/// Top strip that displays live speeds at rest and gracefully cross-fades to "峰值 xx KB/s · 2 分钟" on wave hover.
private final class TopStatusStripView: NSView {
    private let liveView = LiveSpeedContentView()
    private let hoverCaptionLabel = NSTextField(labelWithString: "")
    private var showingCaption = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        liveView.wantsLayer = true
        liveView.autoresizingMask = [.width, .height]
        addSubview(liveView)

        hoverCaptionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        hoverCaptionLabel.textColor = .secondaryLabelColor
        hoverCaptionLabel.alignment = .left
        hoverCaptionLabel.lineBreakMode = .byTruncatingTail
        hoverCaptionLabel.wantsLayer = true
        hoverCaptionLabel.alphaValue = 0
        addSubview(hoverCaptionLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        liveView.frame = bounds
        let size = hoverCaptionLabel.fittingSize
        hoverCaptionLabel.frame = NSRect(
            x: 0,
            y: (bounds.height - size.height) * 0.5,
            width: bounds.width,
            height: size.height
        )
    }

    func update(
        uploadBytesPerSec: Double,
        downloadBytesPerSec: Double,
        peakBytesPerSec: Double,
        windowSeconds: TimeInterval,
        isOffline: Bool,
        unitMode: SpeedUnitMode,
        arrowStyle: ArrowStyle
    ) {
        liveView.update(
            uploadBytesPerSec: uploadBytesPerSec,
            downloadBytesPerSec: downloadBytesPerSec,
            isOffline: isOffline,
            unitMode: unitMode,
            arrowStyle: arrowStyle
        )

        let span = Self.formatWindowSpan(windowSeconds)
        let nextCaption: String
        if peakBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec {
            let formattedPeak = SpeedFormatter.formatRate(peakBytesPerSec, mode: unitMode, displayStyle: .standard)
            nextCaption = "\(L("header.peak")) \(formattedPeak) · \(span)"
        } else {
            nextCaption = span
        }
        if hoverCaptionLabel.stringValue != nextCaption {
            hoverCaptionLabel.stringValue = nextCaption
            needsLayout = true
        }
    }

    func setShowingHoverCaption(_ show: Bool, animated: Bool) {
        guard show != showingCaption else { return }
        showingCaption = show
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                liveView.animator().alphaValue = show ? 0.0 : 1.0
                hoverCaptionLabel.animator().alphaValue = show ? 1.0 : 0.0
            }
        } else {
            liveView.alphaValue = show ? 0.0 : 1.0
            hoverCaptionLabel.alphaValue = show ? 1.0 : 0.0
        }
    }

    func resetTransientState() {
        showingCaption = false
        liveView.alphaValue = 1.0
        hoverCaptionLabel.alphaValue = 0.0
    }

    private static func formatWindowSpan(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total >= 60 && total % 60 == 0 {
            return String(format: L("header.span_minutes"), total / 60)
        }
        return String(format: L("header.span_seconds"), total)
    }
}

/// Borderless dual-wave sparkline floating directly on macOS Liquid Glass:
/// 1 MB/s sea-level baseline + gentle perceptual lift (pow 0.55) + absolute-speed Glacier Blue tide intensity
/// + smooth log-space ceiling recession when peaks exit the window.
private final class WaveSparklineView: NSView {
    var onHoverChange: ((Bool) -> Void)?

    private static let baselineFloorBytesPerSec: Double = 1024.0 * 1024.0           // 1 MB/s
    private static let headroomMultiplier: Double = 1.12
    private static let curveExponent: Double = 0.55
    private static let tideLowBytesPerSec: Double = 1024.0 * 1024.0                 // 1 MB/s
    private static let downloadTideHighBytesPerSec: Double = 50.0 * 1024.0 * 1024.0 // 50 MB/s
    private static let uploadTideHighBytesPerSec: Double = 15.0 * 1024.0 * 1024.0   // 15 MB/s
    private static let recessionTimeConstant: Double = 0.16                         // ~95% settled in ~0.48s
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    private var points: [SpeedHistoryPoint] = []
    private var isHovered = false
    private var displayedScaleMax: Double = baselineFloorBytesPerSec
    private var targetScaleMax: Double = baselineFloorBytesPerSec
    private var displayedDownloadTide: CGFloat = 0.0
    private var targetDownloadTide: CGFloat = 0.0
    private var displayedUploadTide: CGFloat = 0.0
    private var targetUploadTide: CGFloat = 0.0
    private var hasInitializedScale = false
    private var scaleAnimTimer: DispatchSourceTimer?
    private var lastAnimTimestamp: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopScaleAnimation()
    }

    func update(points: [SpeedHistoryPoint]) {
        self.points = points

        var downloadPeak: Double = 0
        var uploadPeak: Double = 0
        for p in points {
            if p.downloadBytesPerSec > downloadPeak { downloadPeak = p.downloadBytesPerSec }
            if p.uploadBytesPerSec > uploadPeak { uploadPeak = p.uploadBytesPerSec }
        }
        let overallPeak = max(downloadPeak, uploadPeak)

        let nextScaleMax = max(overallPeak * Self.headroomMultiplier, Self.baselineFloorBytesPerSec)
        let nextDownloadTide = Self.computeTideIntensity(
            forPeakBytesPerSec: downloadPeak,
            highBytesPerSec: Self.downloadTideHighBytesPerSec
        )
        let nextUploadTide = Self.computeTideIntensity(
            forPeakBytesPerSec: uploadPeak,
            highBytesPerSec: Self.uploadTideHighBytesPerSec
        )

        if !hasInitializedScale || overallPeak < SpeedFormatter.noiseFloorBytesPerSec {
            hasInitializedScale = (overallPeak >= SpeedFormatter.noiseFloorBytesPerSec)
            displayedScaleMax = nextScaleMax
            targetScaleMax = nextScaleMax
            displayedDownloadTide = nextDownloadTide
            targetDownloadTide = nextDownloadTide
            displayedUploadTide = nextUploadTide
            targetUploadTide = nextUploadTide
            stopScaleAnimation()
            needsDisplay = true
            return
        }

        targetScaleMax = nextScaleMax
        targetDownloadTide = nextDownloadTide
        targetUploadTide = nextUploadTide

        // Rise immediately so incoming spikes never clip or lag; ease smoothly when receding.
        if targetScaleMax > displayedScaleMax {
            displayedScaleMax = targetScaleMax
        }
        if targetDownloadTide > displayedDownloadTide {
            displayedDownloadTide = targetDownloadTide
        }
        if targetUploadTide > displayedUploadTide {
            displayedUploadTide = targetUploadTide
        }

        let scaleNeedsEase = abs(displayedScaleMax - targetScaleMax) / max(1.0, targetScaleMax) > 0.003
        let downTideNeedsEase = abs(displayedDownloadTide - targetDownloadTide) > 0.005
        let upTideNeedsEase = abs(displayedUploadTide - targetUploadTide) > 0.005

        if scaleNeedsEase || downTideNeedsEase || upTideNeedsEase {
            startScaleAnimationIfNeeded()
        } else {
            displayedScaleMax = targetScaleMax
            displayedDownloadTide = targetDownloadTide
            displayedUploadTide = targetUploadTide
            stopScaleAnimation()
        }

        needsDisplay = true
    }

    func resetTransientState() {
        stopScaleAnimation()
        hasInitializedScale = false
        if isHovered {
            isHovered = false
            onHoverChange?(false)
        }
    }

    private static func computeTideIntensity(forPeakBytesPerSec peak: Double, highBytesPerSec: Double) -> CGFloat {
        guard peak > tideLowBytesPerSec, highBytesPerSec > tideLowBytesPerSec else { return 0.0 }
        let ratio = peak / tideLowBytesPerSec
        let maxRatio = highBytesPerSec / tideLowBytesPerSec
        let t = log(ratio) / log(maxRatio)
        return CGFloat(min(1.0, max(0.0, t)))
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private static func normalizedHeight(bytesPerSec: Double, scaleMax: Double) -> CGFloat {
        guard bytesPerSec > 0, scaleMax > 0 else { return 0 }
        let linear = min(1.0, bytesPerSec / scaleMax)
        return CGFloat(pow(linear, curveExponent))
    }

    private func startScaleAnimationIfNeeded() {
        guard scaleAnimTimer == nil else { return }
        lastAnimTimestamp = CACurrentMediaTime()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(16), repeating: .milliseconds(16), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in
            self?.stepScaleAnimation()
        }
        timer.resume()
        scaleAnimTimer = timer
    }

    private func stopScaleAnimation() {
        scaleAnimTimer?.cancel()
        scaleAnimTimer = nil
    }

    private func stepScaleAnimation() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.004, now - lastAnimTimestamp))
        lastAnimTimestamp = now

        let factor = 1.0 - exp(-dt / Self.recessionTimeConstant)

        // Log-space easing keeps visual vertical zoom rate perceptually uniform during ceiling recession.
        if displayedScaleMax > targetScaleMax {
            let logCurr = log(max(1.0, displayedScaleMax))
            let logTarget = log(max(1.0, targetScaleMax))
            displayedScaleMax = exp(logCurr + (logTarget - logCurr) * factor)
        } else {
            displayedScaleMax = targetScaleMax
        }

        if displayedDownloadTide > targetDownloadTide {
            displayedDownloadTide += (targetDownloadTide - displayedDownloadTide) * CGFloat(factor)
        } else {
            displayedDownloadTide = targetDownloadTide
        }

        if displayedUploadTide > targetUploadTide {
            displayedUploadTide += (targetUploadTide - displayedUploadTide) * CGFloat(factor)
        } else {
            displayedUploadTide = targetUploadTide
        }

        let scaleDone = abs(displayedScaleMax - targetScaleMax) / max(1.0, targetScaleMax) <= 0.003
        let downTideDone = abs(displayedDownloadTide - targetDownloadTide) <= 0.005
        let upTideDone = abs(displayedUploadTide - targetUploadTide) <= 0.005

        if scaleDone && downTideDone && upTideDone {
            displayedScaleMax = targetScaleMax
            displayedDownloadTide = targetDownloadTide
            displayedUploadTide = targetUploadTide
            stopScaleAnimation()
        }

        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHovered else { return }
        isHovered = true
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        onHoverChange?(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let plotLeft: CGFloat = 2.0
        let plotRight: CGFloat = bounds.width - 2.0
        let plotBottom: CGFloat = 2.5
        let plotTop: CGFloat = bounds.height - 2.5
        let plotHeight = max(10.0, plotTop - plotBottom)

        var peak: Double = 0
        for p in points {
            if p.downloadBytesPerSec > peak { peak = p.downloadBytesPerSec }
            if p.uploadBytesPerSec > peak { peak = p.uploadBytesPerSec }
        }

        if peak < SpeedFormatter.noiseFloorBytesPerSec || points.count < 2 {
            // Whisper-quiet hairline resting directly on the glass when completely idle
            let baselineY = plotBottom + 0.5
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let idlePath = CGMutablePath()
            idlePath.move(to: CGPoint(x: plotLeft, y: baselineY))
            idlePath.addLine(to: CGPoint(x: plotRight, y: baselineY))
            ctx.addPath(idlePath)
            ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.10).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokePath()
            applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.18, rightFadeRatio: 0.14)
            ctx.endTransparencyLayer()
            return
        }

        let scaleMax = max(displayedScaleMax, Self.baselineFloorBytesPerSec)
        let downTide = min(1.0, max(0.0, displayedDownloadTide))
        let upTide = min(1.0, max(0.0, displayedUploadTide))
        let downloadTint = WavePalette.downloadTideColor(isDark: isDark, tide: downTide)
        let uploadTint = WavePalette.uploadTideColor(isDark: isDark, tide: upTide)
        let stepX = (plotRight - plotLeft) / CGFloat(points.count - 1)

        var maxUploadY = plotBottom
        var maxDownloadY = plotBottom

        let uploadCoords: [CGPoint] = points.enumerated().map { idx, p in
            let normalized = Self.normalizedHeight(bytesPerSec: p.uploadBytesPerSec, scaleMax: scaleMax)
            let y = plotBottom + normalized * plotHeight
            if y > maxUploadY { maxUploadY = y }
            return CGPoint(x: plotLeft + CGFloat(idx) * stepX, y: y)
        }

        let downloadCoords: [CGPoint] = points.enumerated().map { idx, p in
            let normalized = Self.normalizedHeight(bytesPerSec: p.downloadBytesPerSec, scaleMax: scaleMax)
            let y = plotBottom + normalized * plotHeight
            if y > maxDownloadY { maxDownloadY = y }
            return CGPoint(x: plotLeft + CGFloat(idx) * stepX, y: y)
        }

        let uploadPath = buildSmoothPath(coords: uploadCoords)
        let downloadPath = buildSmoothPath(coords: downloadCoords)

        // Independent Light / Dark calibration:
        // Download (protagonist Glacier Blue): 1 MB/s -> 50 MB/s
        let downFillTopAlpha: CGFloat = isDark
            ? Self.lerp(0.08, 0.44, downTide)
            : Self.lerp(0.08, 0.40, downTide)
        let downFillMidAlpha: CGFloat = isDark
            ? Self.lerp(0.02, 0.16, downTide)
            : Self.lerp(0.02, 0.14, downTide)
        let downStrokeAlpha: CGFloat = isDark
            ? Self.lerp(0.68, 1.00, downTide)
            : Self.lerp(0.66, 1.00, downTide)
        let downLineWidth: CGFloat = Self.lerp(1.15, 1.75, downTide)
        let downGlowAlpha: CGFloat = isDark
            ? Self.lerp(0.0, 0.45, CGFloat(pow(Double(downTide), 1.3)))
            : 0.0
        let downGlowBlur: CGFloat = isDark ? Self.lerp(0.0, 4.5, downTide) : 0.0

        // Upload (subordinate Silver Mist): 1 MB/s -> 15 MB/s
        let upFillTopAlpha: CGFloat = isDark
            ? Self.lerp(0.06, 0.19, upTide)
            : Self.lerp(0.05, 0.17, upTide)
        let upFillMidAlpha: CGFloat = isDark
            ? Self.lerp(0.015, 0.06, upTide)
            : Self.lerp(0.012, 0.05, upTide)
        let upStrokeAlpha: CGFloat = isDark
            ? Self.lerp(0.48, 0.86, upTide)
            : Self.lerp(0.46, 0.84, upTide)
        let upLineWidth: CGFloat = Self.lerp(1.00, 1.38, upTide)

        // Pass 1: Soft translucent area fills with horizontal edge fade
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        drawWaveFill(
            strokePath: uploadPath,
            coords: uploadCoords,
            crestY: max(maxUploadY, plotBottom + 6.0),
            baseY: 0,
            color: uploadTint,
            topAlpha: upFillTopAlpha,
            midAlpha: upFillMidAlpha,
            in: ctx
        )
        drawWaveFill(
            strokePath: downloadPath,
            coords: downloadCoords,
            crestY: max(maxDownloadY, plotBottom + 6.0),
            baseY: 0,
            color: downloadTint,
            topAlpha: downFillTopAlpha,
            midAlpha: downFillMidAlpha,
            in: ctx
        )
        applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.22, rightFadeRatio: 0.06)
        ctx.endTransparencyLayer()

        // Pass 2: Wave strokes softened along the flat y=0 floor so idle stretches whisper instead of looking like a progress bar
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        drawWaveStroke(
            path: uploadPath,
            color: uploadTint.withAlphaComponent(upStrokeAlpha),
            lineWidth: upLineWidth,
            in: ctx
        )
        drawWaveStroke(
            path: downloadPath,
            color: downloadTint.withAlphaComponent(downStrokeAlpha),
            lineWidth: downLineWidth,
            glowColor: downGlowAlpha > 0.01 ? downloadTint.withAlphaComponent(downGlowAlpha).cgColor : nil,
            glowBlur: downGlowBlur,
            in: ctx
        )
        applyFloorQuietFade(
            in: ctx,
            floorY: plotBottom,
            fullBrightY: plotBottom + 4.5,
            floorAlpha: isDark ? 0.20 : 0.28
        )
        applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.22, rightFadeRatio: 0.06)
        ctx.endTransparencyLayer()
    }

    private func applyHorizontalEdgeFade(in ctx: CGContext, leftFadeRatio: CGFloat, rightFadeRatio: CGFloat) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let clear = NSColor.white.withAlphaComponent(0.0).cgColor
        let solid = NSColor.white.withAlphaComponent(1.0).cgColor

        let colors: [CGColor]
        let locations: [CGFloat]
        if rightFadeRatio > 0 {
            colors = [clear, solid, solid, clear]
            locations = [0.0, leftFadeRatio, max(leftFadeRatio, 1.0 - rightFadeRatio), 1.0]
        } else {
            colors = [clear, solid, solid]
            locations = [0.0, leftFadeRatio, 1.0]
        }

        if let mask = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: colors as CFArray,
            locations: locations
        ) {
            ctx.drawLinearGradient(
                mask,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: bounds.width, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    private func applyFloorQuietFade(in ctx: CGContext, floorY: CGFloat, fullBrightY: CGFloat, floorAlpha: CGFloat) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let floorColor = NSColor.white.withAlphaComponent(floorAlpha).cgColor
        let fullColor = NSColor.white.withAlphaComponent(1.0).cgColor
        if let mask = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: [floorColor, fullColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                mask,
                start: CGPoint(x: 0, y: floorY),
                end: CGPoint(x: 0, y: fullBrightY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    /// Monotone cubic Hermite spline (Fritsch-Carlson) for silky waves with zero overshoot or ringing.
    private func buildSmoothPath(coords: [CGPoint]) -> CGMutablePath {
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
            if deltas[i - 1] * deltas[i] <= 0 {
                slopes[i] = 0
            } else {
                slopes[i] = (deltas[i - 1] + deltas[i]) * 0.5
            }
        }

        for i in 0..<(n - 1) {
            if abs(deltas[i]) < 1e-6 {
                slopes[i] = 0
                slopes[i + 1] = 0
            } else {
                let a = slopes[i] / deltas[i]
                let b = slopes[i + 1] / deltas[i]
                let sq = a * a + b * b
                if sq > 9.0 {
                    let t = 3.0 / sqrt(sq)
                    slopes[i] = t * a * deltas[i]
                    slopes[i + 1] = t * b * deltas[i]
                }
            }
        }

        path.move(to: coords[0])
        for i in 0..<(n - 1) {
            let p0 = coords[i]
            let p1 = coords[i + 1]
            let dx = (p1.x - p0.x) / 3.0
            let cp1 = CGPoint(x: p0.x + dx, y: p0.y + slopes[i] * dx)
            let cp2 = CGPoint(x: p1.x - dx, y: p1.y - slopes[i + 1] * dx)
            path.addCurve(to: p1, control1: cp1, control2: cp2)
        }
        return path
    }

    private func drawWaveFill(
        strokePath: CGMutablePath,
        coords: [CGPoint],
        crestY: CGFloat,
        baseY: CGFloat,
        color: NSColor,
        topAlpha: CGFloat,
        midAlpha: CGFloat,
        in ctx: CGContext
    ) {
        guard let first = coords.first, let last = coords.last else { return }
        let fillPath = strokePath.mutableCopy() ?? CGMutablePath()
        fillPath.addLine(to: CGPoint(x: last.x, y: baseY))
        fillPath.addLine(to: CGPoint(x: first.x, y: baseY))
        fillPath.closeSubpath()

        let topFill = color.withAlphaComponent(topAlpha).cgColor
        let midFill = color.withAlphaComponent(midAlpha).cgColor
        let bottomFill = color.withAlphaComponent(0.0).cgColor

        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.clip()
        if let gradient = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: [topFill, midFill, bottomFill] as CFArray,
            locations: [0.0, 0.52, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: crestY),
                end: CGPoint(x: 0, y: baseY),
                options: [.drawsBeforeStartLocation]
            )
        }
        ctx.restoreGState()
    }

    private func drawWaveStroke(
        path: CGMutablePath,
        color: NSColor,
        lineWidth: CGFloat,
        glowColor: CGColor? = nil,
        glowBlur: CGFloat = 0,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        if let glowColor, glowBlur > 0 {
            ctx.setShadow(offset: .zero, blur: glowBlur, color: glowColor)
        }
        ctx.addPath(path)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// Hardware-accelerated copy-to-checkmark icon morph (center-anchored scale + cross-fade + checkmark stroke draw-in).
private final class CopyMorphIconView: NSView {
    private let copyLayer = CAShapeLayer()
    private let checkLayer = CAShapeLayer()
    private var isHovered = false
    private var isChecked = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        guard let root = layer else { return }
        let side: CGFloat = 12.0
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        let box = CGRect(x: 0, y: 0, width: side, height: side)

        // Copy glyph (10x10 optically centered inside 12x12)
        let copyPath = CGMutablePath()
        let ox: CGFloat = 1.0
        let oy: CGFloat = 1.0
        let front = CGRect(x: ox + 2.8, y: oy + 0.8, width: 6.4, height: 6.8)
        copyPath.addRoundedRect(in: front, cornerWidth: 1.4, cornerHeight: 1.4)
        copyPath.move(to: CGPoint(x: ox + 2.4, y: oy + 3.0))
        copyPath.addLine(to: CGPoint(x: ox + 1.4, y: oy + 3.0))
        copyPath.addArc(
            tangent1End: CGPoint(x: ox + 0.6, y: oy + 3.0),
            tangent2End: CGPoint(x: ox + 0.6, y: oy + 4.4),
            radius: 1.2
        )
        copyPath.addLine(to: CGPoint(x: ox + 0.6, y: oy + 8.4))
        copyPath.addArc(
            tangent1End: CGPoint(x: ox + 0.6, y: oy + 9.4),
            tangent2End: CGPoint(x: ox + 2.0, y: oy + 9.4),
            radius: 1.2
        )
        copyPath.addLine(to: CGPoint(x: ox + 6.0, y: oy + 9.4))

        copyLayer.bounds = box
        copyLayer.position = center
        copyLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        copyLayer.path = copyPath
        copyLayer.fillColor = nil
        copyLayer.lineWidth = 1.0
        copyLayer.lineCap = .round
        copyLayer.lineJoin = .round
        copyLayer.opacity = 1.0
        root.addSublayer(copyLayer)

        // Checkmark glyph (non-flipped AppKit coordinates: y grows upward)
        let checkPath = CGMutablePath()
        checkPath.move(to: CGPoint(x: 2.3, y: 5.9))
        checkPath.addLine(to: CGPoint(x: 4.9, y: 3.3))
        checkPath.addLine(to: CGPoint(x: 9.8, y: 8.6))

        checkLayer.bounds = box
        checkLayer.position = center
        checkLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        checkLayer.path = checkPath
        checkLayer.fillColor = nil
        checkLayer.lineWidth = 1.35
        checkLayer.lineCap = .round
        checkLayer.lineJoin = .round
        checkLayer.opacity = 0.0
        checkLayer.strokeEnd = 0.0
        checkLayer.transform = CATransform3DMakeScale(0.76, 0.76, 1.0)
        root.addSublayer(checkLayer)

        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let copyColor: NSColor = isHovered ? .secondaryLabelColor : .tertiaryLabelColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            copyLayer.strokeColor = copyColor.cgColor
            checkLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.88).cgColor
            CATransaction.commit()
        }
    }

    func setChecked(_ checked: Bool, animated: Bool) {
        guard checked != isChecked || !animated else { return }
        isChecked = checked

        copyLayer.removeAllAnimations()
        checkLayer.removeAllAnimations()

        if !animated {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            copyLayer.opacity = checked ? 0.0 : 1.0
            copyLayer.transform = checked ? CATransform3DMakeScale(0.72, 0.72, 1.0) : CATransform3DIdentity
            checkLayer.opacity = checked ? 1.0 : 0.0
            checkLayer.strokeEnd = checked ? 1.0 : 0.0
            checkLayer.transform = checked ? CATransform3DIdentity : CATransform3DMakeScale(0.76, 0.76, 1.0)
            CATransaction.commit()
            return
        }

        let ease = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        let duration: CFTimeInterval = checked ? 0.22 : 0.20

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(ease)

        let copyOpacity = CABasicAnimation(keyPath: "opacity")
        copyOpacity.fromValue = copyLayer.presentation()?.opacity ?? copyLayer.opacity
        copyOpacity.toValue = checked ? Float(0.0) : Float(1.0)
        copyLayer.opacity = checked ? 0.0 : 1.0
        copyLayer.add(copyOpacity, forKey: "opacity")

        let copyTargetTransform = checked ? CATransform3DMakeScale(0.72, 0.72, 1.0) : CATransform3DIdentity
        let copyScale = CABasicAnimation(keyPath: "transform")
        copyScale.fromValue = copyLayer.presentation()?.transform ?? copyLayer.transform
        copyScale.toValue = copyTargetTransform
        copyLayer.transform = copyTargetTransform
        copyLayer.add(copyScale, forKey: "transform")

        let checkOpacity = CABasicAnimation(keyPath: "opacity")
        checkOpacity.fromValue = checkLayer.presentation()?.opacity ?? checkLayer.opacity
        checkOpacity.toValue = checked ? Float(1.0) : Float(0.0)
        checkLayer.opacity = checked ? 1.0 : 0.0
        checkLayer.add(checkOpacity, forKey: "opacity")

        let checkTargetTransform = checked ? CATransform3DIdentity : CATransform3DMakeScale(0.76, 0.76, 1.0)
        let checkScale = CABasicAnimation(keyPath: "transform")
        checkScale.fromValue = checkLayer.presentation()?.transform ?? checkLayer.transform
        checkScale.toValue = checkTargetTransform
        checkLayer.transform = checkTargetTransform
        checkLayer.add(checkScale, forKey: "transform")

        let checkStroke = CABasicAnimation(keyPath: "strokeEnd")
        checkStroke.fromValue = checkLayer.presentation()?.strokeEnd ?? checkLayer.strokeEnd
        checkStroke.toValue = checked ? CGFloat(1.0) : CGFloat(0.0)
        checkLayer.strokeEnd = checked ? 1.0 : 0.0
        checkLayer.add(checkStroke, forKey: "strokeEnd")

        CATransaction.commit()
    }
}

/// Interactive row showing monochrome native SF Symbol + physical interface name + LAN IPv4 with smooth copy morph.
private final class NetworkIdentityRowView: NSView {
    private var networkInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: nil,
        bsdName: nil,
        localIPv4: nil
    )
    private let copyIconView = CopyMorphIconView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
    private var isHovered = false
    private var copiedResetWorkItem: DispatchWorkItem?

    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .medium)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(copyIconView)
        updateCopyIconVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let iconSize: CGFloat = 12.0
        copyIconView.frame = NSRect(
            x: bounds.width - 5.0 - iconSize,
            y: (bounds.height - iconSize) * 0.5,
            width: iconSize,
            height: iconSize
        )
    }

    private var canCopyIP: Bool {
        !networkInfo.isOffline && (networkInfo.localIPv4?.isEmpty == false)
    }

    private func updateCopyIconVisibility() {
        copyIconView.isHidden = !canCopyIP
    }

    func update(networkInfo: ActiveNetworkInfo) {
        if self.networkInfo != networkInfo {
            self.networkInfo = networkInfo
            if !canCopyIP {
                isHovered = false
                copyIconView.setHovered(false)
                copyIconView.setChecked(false, animated: false)
            }
            updateCopyIconVisibility()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    func resetTransientState() {
        copiedResetWorkItem?.cancel()
        copiedResetWorkItem = nil
        isHovered = false
        copyIconView.setHovered(false)
        copyIconView.setChecked(false, animated: false)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func resetCursorRects() {
        if canCopyIP {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard canCopyIP else { return }
        isHovered = true
        copyIconView.setHovered(true)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered {
            isHovered = false
            copyIconView.setHovered(false)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint),
              canCopyIP,
              let ip = networkInfo.localIPv4 else {
            return
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ip, forType: .string)

        copyIconView.setChecked(true, animated: true)

        copiedResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copyIconView.setChecked(false, animated: true)
        }
        copiedResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered && canCopyIP {
            let bg = NSBezierPath(roundedRect: bounds, xRadius: 5.5, yRadius: 5.5)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            bg.fill()
        }

        let midY = bounds.height * 0.5
        let leftPad: CGFloat = 5.5
        let rightPad: CGFloat = 6.0

        // Monochrome native SF Symbol (wifi / network / wifi.slash) — zero neon traffic-light green
        let symbolName: String
        if networkInfo.isOffline {
            symbolName = "wifi.slash"
        } else {
            symbolName = networkInfo.isWiFi ? "wifi" : "network"
        }

        let iconSlotWidth: CGFloat = 13.0
        if let baseSymbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(Self.symbolConfig) {
            let tintColor: NSColor = networkInfo.isOffline ? .tertiaryLabelColor : .secondaryLabelColor
            let tinted = NSImage(size: baseSymbol.size, flipped: false) { rect in
                baseSymbol.draw(in: rect)
                tintColor.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            let drawRect = NSRect(
                x: leftPad + (iconSlotWidth - baseSymbol.size.width) * 0.5,
                y: midY - baseSymbol.size.height * 0.5,
                width: baseSymbol.size.width,
                height: baseSymbol.size.height
            )
            tinted.draw(in: drawRect)
        }

        let rightEdge = canCopyIP ? (bounds.width - rightPad - 16.0) : (bounds.width - rightPad)

        // Left text: Interface + LAN IPv4
        let textX = leftPad + iconSlotWidth + 5.5
        let availableWidth = max(20.0, rightEdge - textX)
        let title = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        if networkInfo.isOffline {
            let offlineLabel: String
            if let iface = networkInfo.interfaceDisplayName {
                offlineLabel = "\(iface) · \(L("header.offline"))"
            } else {
                offlineLabel = L("header.offline")
            }
            title.append(NSAttributedString(
                string: offlineLabel,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph
                ]
            ))
        } else {
            let ifaceName = networkInfo.interfaceDisplayName ?? L("header.network")
            let ifaceFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            let ifaceAttrs: [NSAttributedString.Key: Any] = [
                .font: ifaceFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]

            if let ip = networkInfo.localIPv4, !ip.isEmpty {
                let ipFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
                let ipAttrs: [NSAttributedString.Key: Any] = [
                    .font: ipFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph
                ]

                let combined = NSMutableAttributedString(string: ifaceName, attributes: ifaceAttrs)
                combined.append(NSAttributedString(string: "  \(ip)", attributes: ipAttrs))
                let combinedSize = combined.size()

                if combinedSize.width <= availableWidth {
                    let textRect = NSRect(
                        x: textX,
                        y: midY - combinedSize.height * 0.5,
                        width: availableWidth,
                        height: combinedSize.height
                    )
                    combined.draw(in: textRect)
                } else {
                    // Preserve the full LAN IPv4 address when interface names are long (e.g., USB/Thunderbolt Ethernet).
                    let ipAttr = NSAttributedString(string: ip, attributes: ipAttrs)
                    let ipSize = ipAttr.size()
                    let gap: CGFloat = 6.0
                    let ifaceAttr = NSAttributedString(string: ifaceName, attributes: ifaceAttrs)
                    let ifaceSize = ifaceAttr.size()
                    let maxIfaceWidth = max(24.0, availableWidth - ceil(ipSize.width) - gap)
                    let drawnIfaceWidth = min(ceil(ifaceSize.width), maxIfaceWidth)

                    let ifaceY = midY - ifaceSize.height * 0.5
                    let ifaceRect = NSRect(
                        x: textX,
                        y: ifaceY,
                        width: drawnIfaceWidth,
                        height: ifaceSize.height
                    )
                    ifaceAttr.draw(in: ifaceRect)

                    let ipX = textX + drawnIfaceWidth + gap
                    let ipY = ifaceY - ifaceFont.descender + ipFont.descender
                    let ipRect = NSRect(
                        x: ipX,
                        y: ipY,
                        width: max(0, rightEdge - ipX),
                        height: ipSize.height
                    )
                    ipAttr.draw(in: ipRect)
                }
                return
            }

            title.append(NSAttributedString(string: ifaceName, attributes: ifaceAttrs))
        }

        let textSize = title.size()
        let textRect = NSRect(
            x: textX,
            y: midY - textSize.height * 0.5,
            width: availableWidth,
            height: textSize.height
        )
        title.draw(in: textRect)
    }
}

/// Native NSMenu top header: compact, borderless floating dual waves, hover cross-fade peak readout, monochrome SF Symbol IP copy.
final class MenuHeaderView: NSView {
    static let defaultSize = NSSize(width: 244, height: 82)

    private let topStrip = TopStatusStripView()
    private let sparklineView = WaveSparklineView()
    private let identityRow = NetworkIdentityRowView()

    override init(frame frameRect: NSRect) {
        let size = (frameRect.size == .zero) ? Self.defaultSize : frameRect.size
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizingMask = [.width]
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutSubviews()
    }

    private func layoutSubviews() {
        let textInset: CGFloat = 14.0
        let contentWidth = max(120.0, bounds.width - textInset * 2.0)

        // Compact 82pt rhythm: eliminates empty forehead above low waves while staying airy and aligned
        identityRow.frame = NSRect(x: textInset - 6.0, y: 2.0, width: contentWidth + 12.0, height: 22.0)
        sparklineView.frame = NSRect(x: 8.0, y: 26.0, width: max(120.0, bounds.width - 16.0), height: 34.0)
        topStrip.frame = NSRect(x: textInset, y: 63.0, width: contentWidth, height: 16.0)
    }

    private func setupSubviews() {
        layoutSubviews()

        sparklineView.onHoverChange = { [weak self] hovering in
            self?.topStrip.setShowingHoverCaption(hovering, animated: true)
        }

        addSubview(topStrip)
        addSubview(sparklineView)
        addSubview(identityRow)
    }

    func update(snapshot: MenuHeaderSnapshot) {
        var peak: Double = 0
        for p in snapshot.history {
            if p.downloadBytesPerSec > peak { peak = p.downloadBytesPerSec }
            if p.uploadBytesPerSec > peak { peak = p.uploadBytesPerSec }
        }

        topStrip.update(
            uploadBytesPerSec: snapshot.currentUploadBytesPerSec,
            downloadBytesPerSec: snapshot.currentDownloadBytesPerSec,
            peakBytesPerSec: peak,
            windowSeconds: snapshot.windowSeconds,
            isOffline: snapshot.networkInfo.isOffline,
            unitMode: snapshot.unitMode,
            arrowStyle: snapshot.arrowStyle
        )
        sparklineView.update(points: snapshot.history)
        identityRow.update(networkInfo: snapshot.networkInfo)
    }

    func resetTransientState() {
        sparklineView.resetTransientState()
        topStrip.resetTransientState()
        identityRow.resetTransientState()
    }
}
