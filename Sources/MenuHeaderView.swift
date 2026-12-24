import Cocoa

struct SpeedHistoryPoint: Equatable {
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    /// Monotonic sample timestamp (`CACurrentMediaTime()`); `0` marks unrecorded left-padding slots before sampling began.
    let timestamp: TimeInterval

    var isRecorded: Bool { timestamp > 0 }
}

struct MenuHeaderSnapshot {
    let history: [SpeedHistoryPoint]
    let currentUploadBytesPerSec: Double
    let currentDownloadBytesPerSec: Double
    let refreshInterval: TimeInterval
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
            repeating: SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0),
            count: max(2, capacity)
        )
    }

    mutating func append(upload: Double, download: Double, timestamp: TimeInterval = CACurrentMediaTime()) {
        storage[writeIndex] = SpeedHistoryPoint(
            uploadBytesPerSec: max(0, upload),
            downloadBytesPerSec: max(0, download),
            timestamp: timestamp
        )
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    mutating func clear() {
        for i in 0..<capacity {
            storage[i] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0)
        }
        writeIndex = 0
        count = 0
    }

    /// Returns a chronological slice of length `capacity`, left-padded with unrecorded zeros until full.
    func chronologicalPoints() -> [SpeedHistoryPoint] {
        var result = Array(
            repeating: SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0),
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

/// Fixed piecewise-logarithmic speed-to-height mapping (1 KB/s floor -> 100 MB/s+ asymptotic ceiling)
/// paired with a strictly zero-locked 1D bilateral visual filter (`sigmaS = 1.1`, `sigmaR = 1.6 pt`).
/// Guarantees identical speed magnitude mapping across sessions while smoothing low-speed micro-jitter
/// without lifting true idle zeros or altering raw hover/top readouts.
enum WaveSparklineScale {
    static let referencePlotHeight: Double = 64.0
    static let bilateralSigmaSpatial: Double = 1.1
    static let bilateralSigmaRangePt: Double = 1.6
    static let bilateralRadius: Int = 2

    private static let anchorSpeedsKBPerSec: [Double] = [
        1, 10, 20, 50, 100, 500, 1024, 5120, 10240, 20480, 51200, 102400
    ]
    private static let anchorHeightsPt: [Double] = [
        0.45, 1.50, 2.75, 5.76, 8.32, 14.08, 19.2, 28.8, 35.2, 42.24, 51.84, 60
    ]
    private static let bilateralSpatialWeights: [Double] = (-bilateralRadius...bilateralRadius).map { k in
        exp(-Double(k * k) / (2.0 * bilateralSigmaSpatial * bilateralSigmaSpatial))
    }

    /// Maps raw bytes/sec to a height in `[0, referencePlotHeight]` (pt).
    /// Invalid, negative, or sub-noise-floor (`< 1024 B/s`) values return `0`.
    static func heightPt(forBytesPerSec bytesPerSec: Double) -> Double {
        guard bytesPerSec.isFinite, bytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec else {
            return 0
        }

        let x = bytesPerSec / 1024.0
        if x <= anchorSpeedsKBPerSec[0] {
            return anchorHeightsPt[0]
        }

        for i in 1..<anchorSpeedsKBPerSec.count {
            let upper = anchorSpeedsKBPerSec[i]
            if x <= upper {
                let lower = anchorSpeedsKBPerSec[i - 1]
                let t = log(x / lower) / log(upper / lower)
                let h = anchorHeightsPt[i - 1] + t * (anchorHeightsPt[i] - anchorHeightsPt[i - 1])
                return min(referencePlotHeight, max(0.0, h))
            }
        }

        let topSpeed = anchorSpeedsKBPerSec[anchorSpeedsKBPerSec.count - 1]
        let h = referencePlotHeight - 4.0 * pow(topSpeed / x, 0.65)
        return min(referencePlotHeight, max(0.0, h))
    }

    /// Maps raw bytes/sec to a normalized height ratio in `[0, 1]` relative to `referencePlotHeight`.
    /// Invalid, negative, or sub-noise-floor (`< 1024 B/s`) values return `0`.
    static func normalizedHeight(forBytesPerSec bytesPerSec: Double) -> CGFloat {
        CGFloat(heightPt(forBytesPerSec: bytesPerSec) / referencePlotHeight)
    }

    /// Edge-preserving, strictly zero-locked 1D bilateral filter in reference `64pt` height space.
    /// True idle samples (`<= 0 pt`) always remain strictly `0 pt` so silence never lifts off the baseline.
    static func bilateralSmoothHeightsPt(_ rawHeightsPt: [Double]) -> [Double] {
        let n = rawHeightsPt.count
        guard n >= 2 else { return rawHeightsPt }

        let twoSigR2 = 2.0 * bilateralSigmaRangePt * bilateralSigmaRangePt
        var smoothed = [Double](repeating: 0, count: n)

        for i in 0..<n {
            let hi = rawHeightsPt[i]
            guard hi > 0 else {
                smoothed[i] = 0
                continue
            }

            var weightedSum = 0.0
            var weightTotal = 0.0
            let startJ = max(0, i - bilateralRadius)
            let endJ = min(n - 1, i + bilateralRadius)
            for j in startJ...endJ {
                let hj = rawHeightsPt[j]
                let ws = bilateralSpatialWeights[j - i + bilateralRadius]
                let dh = hj - hi
                let wr = exp(-(dh * dh) / twoSigR2)
                let w = ws * wr
                weightedSum += w * hj
                weightTotal += w
            }

            if weightTotal > 0 {
                smoothed[i] = min(referencePlotHeight, max(0.0, weightedSum / weightTotal))
            } else {
                smoothed[i] = hi
            }
        }
        return smoothed
    }
}

/// Ergonomic Apple-native Okabe-Ito inspired palette (colorblind-safe, OKLCH-balanced for Light & Dark glass):
/// Glacier Blue for Download (protagonist), Warm Amber for Upload (high-legibility counterpart).
enum WavePalette {
    static func downloadColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 90.0 / 255.0, green: 162.0 / 255.0, blue: 255.0 / 255.0, alpha: 1.0) // #5AA2FF
            : NSColor(srgbRed: 26.0 / 255.0, green: 108.0 / 255.0, blue: 224.0 / 255.0, alpha: 1.0) // #1A6CE0
    }

    static func uploadColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 76.0 / 255.0, alpha: 1.0)  // #F59E4C
            : NSColor(srgbRed: 206.0 / 255.0, green: 106.0 / 255.0, blue: 28.0 / 255.0, alpha: 1.0) // #CE6A1C
    }
}

/// Scrubbing payload emitted by `WaveSparklineView` when hovering over a sample slot.
private struct SparklineScrubState: Equatable {
    let index: Int
    let point: SpeedHistoryPoint
    /// Elapsed seconds relative to the newest recorded point (`< 0` marks unrecorded left-padding slots).
    let elapsedSeconds: TimeInterval
    let isIdleWindow: Bool
}

/// Top status strip showing colored-arrow live speeds at rest, and seamlessly switching in-place
/// to exact hovered sample speeds + borderless relative-time text while scrubbing the sparkline.
private final class TopStatusStripView: NSView {
    private var uploadText: String = "0 KB/s"
    private var downloadText: String = "0 KB/s"
    private var isUploadActive: Bool = false
    private var isDownloadActive: Bool = false
    private var isMutedState: Bool = false
    private var badgeText: String? = nil
    private var arrowStyle: ArrowStyle = .arrow

    private var liveUploadBytesPerSec: Double = 0
    private var liveDownloadBytesPerSec: Double = 0
    private var isOffline: Bool = false
    private var unitMode: SpeedUnitMode = .bytes
    private var refreshInterval: TimeInterval = 1.0
    private var windowSeconds: TimeInterval = 60.0
    private var scrubState: SparklineScrubState?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLive(
        uploadBytesPerSec: Double,
        downloadBytesPerSec: Double,
        refreshInterval: TimeInterval,
        windowSeconds: TimeInterval,
        isOffline: Bool,
        unitMode: SpeedUnitMode,
        arrowStyle: ArrowStyle
    ) {
        let arrowChanged = (self.arrowStyle != arrowStyle)
        liveUploadBytesPerSec = uploadBytesPerSec
        liveDownloadBytesPerSec = downloadBytesPerSec
        self.refreshInterval = refreshInterval
        self.windowSeconds = windowSeconds
        self.isOffline = isOffline
        self.unitMode = unitMode
        self.arrowStyle = arrowStyle
        recomputeDisplayState(forceRedraw: arrowChanged)
    }

    func updateScrubState(_ state: SparklineScrubState?) {
        guard state != scrubState else { return }
        scrubState = state
        recomputeDisplayState()
    }

    func resetTransientState() {
        if scrubState != nil {
            scrubState = nil
            recomputeDisplayState()
        }
    }

    private func recomputeDisplayState(forceRedraw: Bool = false) {
        let nextUp: String
        let nextDown: String
        let nextUpActive: Bool
        let nextDownActive: Bool
        let nextMuted: Bool
        let nextBadge: String?

        if let scrub = scrubState {
            if scrub.isIdleWindow {
                nextUp = isOffline ? "—" : SpeedFormatter.formatRate(liveUploadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextDown = isOffline ? "—" : SpeedFormatter.formatRate(liveDownloadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextUpActive = false
                nextDownActive = false
                nextMuted = isOffline
                nextBadge = Self.formatWindowSpan(windowSeconds)
            } else if !scrub.point.isRecorded {
                nextUp = "—"
                nextDown = "—"
                nextUpActive = false
                nextDownActive = false
                nextMuted = true
                nextBadge = L("header.no_data")
            } else {
                nextUp = SpeedFormatter.formatRate(scrub.point.uploadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextDown = SpeedFormatter.formatRate(scrub.point.downloadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextUpActive = scrub.point.uploadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec
                nextDownActive = scrub.point.downloadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec
                nextMuted = false
                nextBadge = Self.formatElapsedBadge(scrub.elapsedSeconds, refreshInterval: refreshInterval)
            }
        } else {
            nextUp = isOffline ? "—" : SpeedFormatter.formatRate(liveUploadBytesPerSec, mode: unitMode, displayStyle: .standard)
            nextDown = isOffline ? "—" : SpeedFormatter.formatRate(liveDownloadBytesPerSec, mode: unitMode, displayStyle: .standard)
            nextUpActive = !isOffline && liveUploadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec
            nextDownActive = !isOffline && liveDownloadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec
            nextMuted = isOffline
            nextBadge = nil
        }

        if forceRedraw || nextUp != uploadText || nextDown != downloadText ||
            nextUpActive != isUploadActive || nextDownActive != isDownloadActive ||
            nextMuted != isMutedState || nextBadge != badgeText {
            uploadText = nextUp
            downloadText = nextDown
            isUploadActive = nextUpActive
            isDownloadActive = nextDownActive
            isMutedState = nextMuted
            badgeText = nextBadge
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
        let groupGap: CGFloat = 12.0

        var cursorX: CGFloat = 3.5

        // Upload vector arrow (warm amber)
        let upArrowAlpha: CGFloat = isMutedState ? 0.30 : (isUploadActive ? 0.85 : 0.55)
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

        let upColor: NSColor = isMutedState ? .tertiaryLabelColor : (isUploadActive ? .labelColor : .secondaryLabelColor)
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
        let downArrowAlpha: CGFloat = isMutedState ? 0.30 : (isDownloadActive ? 1.0 : 0.78)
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

        let downColor: NSColor = isMutedState ? .tertiaryLabelColor : (isDownloadActive ? .labelColor : .secondaryLabelColor)
        let downStr = NSAttributedString(
            string: downloadText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: isDownloadActive ? .medium : .regular),
                .foregroundColor: downColor
            ]
        )
        let downSize = downStr.size()
        downStr.draw(at: NSPoint(x: cursorX, y: midY - downSize.height * 0.5))

        // Right-aligned borderless relative-time readout while scrubbing
        if let badgeText, !badgeText.isEmpty {
            let badgeAttr = NSAttributedString(
                string: badgeText,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.82)
                ]
            )
            let textSize = badgeAttr.size()
            let textX = bounds.width - textSize.width
            let minTextX = cursorX + downSize.width + 6.0

            if textX >= minTextX {
                badgeAttr.draw(at: NSPoint(
                    x: textX,
                    y: midY - textSize.height * 0.5
                ))
            }
        }
    }

    private static func formatElapsedBadge(_ elapsedSeconds: TimeInterval, refreshInterval: TimeInterval) -> String {
        if elapsedSeconds < 0 {
            return L("header.no_data")
        }
        if elapsedSeconds < 0.25 {
            return L("header.now")
        }
        if refreshInterval <= 0.6 && elapsedSeconds < 60.0 {
            let halfSteps = Int((elapsedSeconds * 2.0).rounded())
            if halfSteps <= 0 {
                return L("header.now")
            }
            if halfSteps % 2 == 1 {
                return String(format: L("header.ago_half_seconds"), "\(halfSteps / 2).5")
            }
            return formatWholeSecondsAgo(halfSteps / 2)
        }
        return formatWholeSecondsAgo(max(1, Int(elapsedSeconds.rounded())))
    }

    private static func formatWholeSecondsAgo(_ totalSeconds: Int) -> String {
        if totalSeconds < 60 {
            return String(format: L("header.ago_seconds"), totalSeconds)
        }
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        if secs == 0 {
            return String(format: L("header.ago_minutes"), mins)
        }
        return String(format: L("header.ago_minutes_seconds"), mins, secs)
    }

    private static func formatWindowSpan(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total >= 60 && total % 60 == 0 {
            return String(format: L("header.span_minutes"), total / 60)
        }
        return String(format: L("header.span_seconds"), total)
    }
}

/// Borderless Soft Tide dual-wave sparkline floating directly on macOS Liquid Glass:
/// fixed piecewise-log scale + zero-locked 1D bilateral visual filter (`WaveSparklineScale`),
/// Glacier Blue silk download ribbon over Warm Amber luminous upload mist, and hover freeze scrubbing
/// with unmodified raw sample readouts.
private final class WaveSparklineView: NSView {
    var onScrubChange: ((SparklineScrubState?) -> Void)?

    static let plotHorizontalInset: CGFloat = 5.0
    static let plotBottomInset: CGFloat = 5.5
    static let plotTopInset: CGFloat = 4.5

    private static let overlapMergeThreshold: CGFloat = 6.5
    private static let downloadLineWidth: CGFloat = 1.30
    private static let uploadRimLineWidth: CGFloat = 1.05
    private static let downloadStrokeAlpha: CGFloat = 0.95
    /// Fixed height stops (`0, 2, 6, 20, 40, 64 pt` in reference `64pt` plot space) so area fill density
    /// never shifts when distant historical peaks scroll into or out of the 60-sample window.
    private static let fixedFillLocations: [CGFloat] = [
        0.0,
        2.0 / 64.0,
        6.0 / 64.0,
        20.0 / 64.0,
        40.0 / 64.0,
        1.0
    ]
    private static let uploadFillAlphasDark: [CGFloat] = [0.00, 0.09, 0.24, 0.31, 0.36, 0.40]
    private static let uploadFillAlphasLight: [CGFloat] = [0.00, 0.07, 0.20, 0.25, 0.29, 0.33]
    private static let downloadFillAlphasDark: [CGFloat] = [0.00, 0.04, 0.11, 0.17, 0.21, 0.24]
    private static let downloadFillAlphasLight: [CGFloat] = [0.00, 0.03, 0.09, 0.14, 0.17, 0.20]
    private static let uploadGhostFillAlphasDark: [CGFloat] = [0.00, 0.015, 0.04, 0.06, 0.075, 0.085]
    private static let uploadGhostFillAlphasLight: [CGFloat] = [0.00, 0.012, 0.03, 0.045, 0.055, 0.065]
    private static let downloadGhostFillAlphasDark: [CGFloat] = [0.00, 0.02, 0.055, 0.085, 0.105, 0.12]
    private static let downloadGhostFillAlphasLight: [CGFloat] = [0.00, 0.016, 0.045, 0.07, 0.085, 0.095]
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    private var points: [SpeedHistoryPoint] = []
    /// Latest live samples buffered while the user is actively scrubbing a non-idle waveform.
    private var pendingLivePoints: [SpeedHistoryPoint]?
    private var hoveredX: CGFloat?
    private var hoveredIndex: Int?
    private var hasDrawnIdleFrame = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isScrubbing: Bool {
        hoveredX != nil || hoveredIndex != nil
    }

    private var plotHorizontalSpan: (left: CGFloat, right: CGFloat) {
        let left = Self.plotHorizontalInset
        let right = max(left + 1.0, bounds.width - Self.plotHorizontalInset)
        return (left, right)
    }

    private static func hasActivity(in samples: [SpeedHistoryPoint]) -> Bool {
        for p in samples {
            if p.downloadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec ||
               p.uploadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec {
                return true
            }
        }
        return false
    }

    func update(points: [SpeedHistoryPoint]) {
        // Freeze the visible frame while hovering over an active waveform so peaks never drift away under the cursor;
        // keep the latest live snapshot buffered for instant catch-up as soon as the cursor exits, while still advancing relative time.
        if isScrubbing && Self.hasActivity(in: self.points) {
            pendingLivePoints = points
            emitScrubState()
            return
        }

        pendingLivePoints = nil
        applyLivePoints(points)
    }

    private func applyLivePoints(_ points: [SpeedHistoryPoint]) {
        let wasActive = Self.hasActivity(in: self.points)
        let isNowActive = Self.hasActivity(in: points)
        self.points = points

        // Skip redundant redraws when consecutive idle ticks would paint the exact same hairline.
        if isNowActive || wasActive || !hasDrawnIdleFrame {
            if isNowActive {
                hasDrawnIdleFrame = false
            }
            needsDisplay = true
        }
        emitScrubState()
    }

    func resetTransientState() {
        pendingLivePoints = nil
        hasDrawnIdleFrame = false
        if hoveredX != nil || hoveredIndex != nil {
            hoveredX = nil
            hoveredIndex = nil
            needsDisplay = true
            onScrubChange?(nil)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(from: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(from: event)
    }

    override func mouseExited(with event: NSEvent) {
        clearHoverIfNeeded()
    }

    private func updateHover(from event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local), points.count >= 2 else {
            clearHoverIfNeeded()
            return
        }
        let (plotLeft, plotRight) = plotHorizontalSpan
        let clampedX = min(plotRight, max(plotLeft, local.x))
        let span = max(1.0, plotRight - plotLeft)
        let ratio = (clampedX - plotLeft) / span
        let idx = min(points.count - 1, max(0, Int((ratio * CGFloat(points.count - 1)).rounded())))

        let xChanged = hoveredX.map { abs($0 - clampedX) > 0.2 } ?? true
        let idxChanged = (hoveredIndex != idx)

        hoveredX = clampedX
        hoveredIndex = idx

        if xChanged || idxChanged {
            needsDisplay = true
        }
        if idxChanged {
            emitScrubState()
        }
    }

    private func clearHoverIfNeeded() {
        guard hoveredX != nil || hoveredIndex != nil else { return }
        hoveredX = nil
        hoveredIndex = nil
        onScrubChange?(nil)

        let livePoints = pendingLivePoints ?? self.points
        pendingLivePoints = nil
        applyLivePoints(livePoints)
    }

    private func emitScrubState() {
        guard let rawIdx = hoveredIndex, !points.isEmpty else {
            onScrubChange?(nil)
            return
        }
        let idx = min(points.count - 1, max(0, rawIdx))
        var peak: Double = 0
        var latestTimestamp: TimeInterval = 0
        for p in points {
            if p.downloadBytesPerSec > peak { peak = p.downloadBytesPerSec }
            if p.uploadBytesPerSec > peak { peak = p.uploadBytesPerSec }
            if p.timestamp > latestTimestamp { latestTimestamp = p.timestamp }
        }
        var referenceTimestamp = latestTimestamp
        if let pending = pendingLivePoints {
            for p in pending where p.timestamp > referenceTimestamp {
                referenceTimestamp = p.timestamp
            }
        }
        let isIdleWindow = peak < SpeedFormatter.noiseFloorBytesPerSec
        let pt = points[idx]
        let elapsed: TimeInterval
        if !pt.isRecorded {
            elapsed = -1
        } else if referenceTimestamp <= pt.timestamp {
            elapsed = 0
        } else {
            elapsed = max(0, referenceTimestamp - pt.timestamp)
        }
        onScrubChange?(SparklineScrubState(
            index: idx,
            point: pt,
            elapsedSeconds: elapsed,
            isIdleWindow: isIdleWindow
        ))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let (plotLeft, plotRight) = plotHorizontalSpan
        let plotBottom = Self.plotBottomInset
        let plotTop = bounds.height - Self.plotTopInset
        let plotHeight = max(10.0, plotTop - plotBottom)

        var downloadPeak: Double = 0
        var uploadPeak: Double = 0
        for p in points {
            if p.downloadBytesPerSec > downloadPeak { downloadPeak = p.downloadBytesPerSec }
            if p.uploadBytesPerSec > uploadPeak { uploadPeak = p.uploadBytesPerSec }
        }
        let peak = max(downloadPeak, uploadPeak)
        let hasDownloadActivity = downloadPeak >= SpeedFormatter.noiseFloorBytesPerSec
        let hasUploadActivity = uploadPeak >= SpeedFormatter.noiseFloorBytesPerSec

        if peak < SpeedFormatter.noiseFloorBytesPerSec || points.count < 2 {
            // Whisper-quiet hairline resting directly on the glass when completely idle
            hasDrawnIdleFrame = true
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

        let downloadColor = WavePalette.downloadColor(isDark: isDark)
        let uploadColor = WavePalette.uploadColor(isDark: isDark)
        let stepX = (plotRight - plotLeft) / CGFloat(points.count - 1)

        let rawUploadHeightsPt = hasUploadActivity
            ? points.map { WaveSparklineScale.heightPt(forBytesPerSec: $0.uploadBytesPerSec) }
            : []
        let rawDownloadHeightsPt = hasDownloadActivity
            ? points.map { WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) }
            : []

        let smoothUploadHeightsPt = hasUploadActivity
            ? WaveSparklineScale.bilateralSmoothHeightsPt(rawUploadHeightsPt)
            : []
        let smoothDownloadHeightsPt = hasDownloadActivity
            ? WaveSparklineScale.bilateralSmoothHeightsPt(rawDownloadHeightsPt)
            : []

        let heightScale = plotHeight / CGFloat(WaveSparklineScale.referencePlotHeight)

        var uploadCoords: [CGPoint] = []
        var downloadCoords: [CGPoint] = []
        uploadCoords.reserveCapacity(points.count)
        downloadCoords.reserveCapacity(points.count)

        for idx in 0..<points.count {
            let x = plotLeft + CGFloat(idx) * stepX

            let upY = hasUploadActivity
                ? (plotBottom + CGFloat(smoothUploadHeightsPt[idx]) * heightScale)
                : plotBottom
            uploadCoords.append(CGPoint(x: x, y: upY))

            let downY = hasDownloadActivity
                ? (plotBottom + CGFloat(smoothDownloadHeightsPt[idx]) * heightScale)
                : plotBottom
            downloadCoords.append(CGPoint(x: x, y: downY))
        }

        let uploadSlopes = hasUploadActivity ? computeMonotoneSlopes(coords: uploadCoords) : []
        let downloadSlopes = hasDownloadActivity ? computeMonotoneSlopes(coords: downloadCoords) : []
        let uploadPath = hasUploadActivity ? buildSmoothPath(coords: uploadCoords, slopes: uploadSlopes) : nil
        let downloadPath = hasDownloadActivity ? buildSmoothPath(coords: downloadCoords, slopes: downloadSlopes) : nil

        let activeScrub: (x: CGFloat, index: Int)?
        if let rawX = hoveredX, let rawIdx = hoveredIndex,
           rawIdx >= 0, rawIdx < points.count, points[rawIdx].isRecorded {
            activeScrub = (min(plotRight, max(plotLeft, rawX)), rawIdx)
        } else {
            activeScrub = nil
        }
        let splitX: CGFloat? = activeScrub.flatMap { scrub in
            scrub.x < plotRight - 0.5 ? scrub.x : nil
        }

        // Pass 0: Whisper-quiet resting horizon anchoring zero-speed stretches cleanly
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let horizonPath = CGMutablePath()
        horizonPath.move(to: CGPoint(x: plotLeft, y: plotBottom))
        horizonPath.addLine(to: CGPoint(x: plotRight, y: plotBottom))
        ctx.addPath(horizonPath)
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(isDark ? 0.09 : 0.08).cgColor)
        ctx.setLineWidth(0.9)
        ctx.strokePath()
        applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.16, rightFadeRatio: 0.0)
        ctx.endTransparencyLayer()

        // Pass 1: Background Upload Layer — luminous warm-amber mist (fixed multi-stop vertical gradient)
        // + height-adaptive soft top rim (zero-speed baseline stretches fade completely out)
        if let uploadPath {
            let uploadRimAlpha: CGFloat = isDark ? 0.72 : 0.68

            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let splitX {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: splitX, height: bounds.height))
            }
            drawFixedMultiStopWaveFill(
                strokePath: uploadPath,
                coords: uploadCoords,
                baseY: plotBottom,
                topY: plotTop,
                color: uploadColor,
                alphas: isDark ? Self.uploadFillAlphasDark : Self.uploadFillAlphasLight,
                in: ctx
            )
            if let splitX {
                ctx.restoreGState()
                ctx.saveGState()
                ctx.clip(to: CGRect(x: splitX, y: 0, width: bounds.width - splitX, height: bounds.height))
                drawFixedMultiStopWaveFill(
                    strokePath: uploadPath,
                    coords: uploadCoords,
                    baseY: plotBottom,
                    topY: plotTop,
                    color: NSColor.labelColor,
                    alphas: isDark ? Self.uploadGhostFillAlphasDark : Self.uploadGhostFillAlphasLight,
                    in: ctx
                )
                ctx.restoreGState()
            }

            // Soft upload top rim masked independently so baseline segments stay 100% clean
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let splitX {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: splitX, height: bounds.height))
            }
            drawSolidWaveStroke(
                path: uploadPath,
                lineWidth: Self.uploadRimLineWidth,
                color: uploadColor.withAlphaComponent(uploadRimAlpha),
                in: ctx
            )
            if let splitX {
                ctx.restoreGState()
                ctx.saveGState()
                ctx.clip(to: CGRect(x: splitX, y: 0, width: bounds.width - splitX, height: bounds.height))
                drawMonochromeGhostStroke(
                    path: uploadPath,
                    lineWidth: Self.uploadRimLineWidth,
                    alpha: isDark ? 0.18 : 0.15,
                    in: ctx
                )
                ctx.restoreGState()
            }
            applyVerticalAlphaMask(
                in: ctx,
                startY: plotBottom + 0.55,
                endY: plotBottom + 4.5,
                stops: [
                    (0.00, 0.00),
                    (0.35, 0.68),
                    (1.00, 1.00)
                ]
            )
            ctx.endTransparencyLayer()

            applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.16, rightFadeRatio: 0.0)
            ctx.endTransparencyLayer()
        }

        // Pass 2: Foreground Download Layer — glacier-blue silk ribbon + fixed multi-stop downward mist
        if let downloadPath {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let splitX {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: splitX, height: bounds.height))
            }
            drawFixedMultiStopWaveFill(
                strokePath: downloadPath,
                coords: downloadCoords,
                baseY: plotBottom,
                topY: plotTop,
                color: downloadColor,
                alphas: isDark ? Self.downloadFillAlphasDark : Self.downloadFillAlphasLight,
                in: ctx
            )
            if let splitX {
                ctx.restoreGState()
                ctx.saveGState()
                ctx.clip(to: CGRect(x: splitX, y: 0, width: bounds.width - splitX, height: bounds.height))
                drawFixedMultiStopWaveFill(
                    strokePath: downloadPath,
                    coords: downloadCoords,
                    baseY: plotBottom,
                    topY: plotTop,
                    color: NSColor.labelColor,
                    alphas: isDark ? Self.downloadGhostFillAlphasDark : Self.downloadGhostFillAlphasLight,
                    in: ctx
                )
                ctx.restoreGState()
            }

            // Crisp silk download stroke with smooth non-clipping floor quiet fade
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let splitX {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: splitX, height: bounds.height))
            }
            drawSolidWaveStroke(
                path: downloadPath,
                lineWidth: Self.downloadLineWidth,
                color: downloadColor.withAlphaComponent(Self.downloadStrokeAlpha),
                in: ctx
            )
            if let splitX {
                ctx.restoreGState()
                ctx.saveGState()
                ctx.clip(to: CGRect(x: splitX, y: 0, width: bounds.width - splitX, height: bounds.height))
                drawMonochromeGhostStroke(
                    path: downloadPath,
                    lineWidth: Self.downloadLineWidth,
                    alpha: isDark ? 0.28 : 0.22,
                    in: ctx
                )
                ctx.restoreGState()
            }
            applyVerticalAlphaMask(
                in: ctx,
                startY: plotBottom,
                endY: plotBottom + 5.0,
                stops: [
                    (0.00, isDark ? 0.22 : 0.26),
                    (0.45, 0.72),
                    (1.00, 1.00)
                ]
            )
            ctx.endTransparencyLayer()

            applyHorizontalEdgeFade(in: ctx, leftFadeRatio: 0.16, rightFadeRatio: 0.0)
            ctx.endTransparencyLayer()
        }

        // Pass 3: Continuous spline playhead stem + crisp anchor dots (concentric bullseye when both active & < 6.5pt apart)
        if let scrub = activeScrub {
            let scrubX = scrub.x
            let scrubIdx = scrub.index
            let sample = points[scrubIdx]

            let upY = hasUploadActivity
                ? evaluateSplineY(coords: uploadCoords, slopes: uploadSlopes, atX: scrubX)
                : plotBottom
            let downY = hasDownloadActivity
                ? evaluateSplineY(coords: downloadCoords, slopes: downloadSlopes, atX: scrubX)
                : plotBottom

            // Treat a channel as active on rising/falling slopes where the continuous spline is visibly lifted above baseline.
            let upActiveNow = hasUploadActivity && (sample.uploadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec || upY > plotBottom + 0.5)
            let downActiveNow = hasDownloadActivity && (sample.downloadBytesPerSec >= SpeedFormatter.noiseFloorBytesPerSec || downY > plotBottom + 0.5)

            var highestDotY = plotBottom
            if upActiveNow, upY > highestDotY { highestDotY = upY }
            if downActiveNow, downY > highestDotY { highestDotY = downY }

            if highestDotY > plotBottom + 4.0 {
                drawScrubStem(
                    x: scrubX,
                    bottomY: plotBottom - 0.5,
                    topY: highestDotY - 2.5,
                    isDark: isDark,
                    in: ctx
                )
            }

            if upActiveNow && downActiveNow {
                if abs(downY - upY) < Self.overlapMergeThreshold {
                    drawConcentricTargetDot(
                        at: CGPoint(x: scrubX, y: (downY + upY) * 0.5),
                        innerDownloadColor: downloadColor,
                        outerUploadColor: uploadColor,
                        isDark: isDark,
                        in: ctx
                    )
                } else {
                    drawCrispAnchorDot(at: CGPoint(x: scrubX, y: upY), color: uploadColor, isDark: isDark, in: ctx)
                    drawCrispAnchorDot(at: CGPoint(x: scrubX, y: downY), color: downloadColor, isDark: isDark, in: ctx)
                }
            } else if downActiveNow {
                drawCrispAnchorDot(at: CGPoint(x: scrubX, y: downY), color: downloadColor, isDark: isDark, in: ctx)
            } else if upActiveNow {
                drawCrispAnchorDot(at: CGPoint(x: scrubX, y: upY), color: uploadColor, isDark: isDark, in: ctx)
            } else {
                drawCrispAnchorDot(
                    at: CGPoint(x: scrubX, y: plotBottom),
                    color: NSColor.labelColor.withAlphaComponent(isDark ? 0.45 : 0.35),
                    outerRadius: 2.6,
                    innerRadius: 1.6,
                    isDark: isDark,
                    in: ctx
                )
            }
        }
    }

    private func drawMonochromeGhostStroke(
        path: CGMutablePath,
        lineWidth: CGFloat,
        alpha: CGFloat,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawScrubStem(
        x: CGFloat,
        bottomY: CGFloat,
        topY: CGFloat,
        isDark: Bool,
        in ctx: CGContext
    ) {
        let topColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.24 : 0.17).cgColor
        let bottomColor = NSColor.labelColor.withAlphaComponent(0.02).cgColor
        guard let gradient = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: [topColor, bottomColor] as CFArray,
            locations: [0.0, 1.0]
        ) else { return }

        ctx.saveGState()
        ctx.clip(to: CGRect(x: x - 0.5, y: bottomY, width: 1.0, height: max(0, topY - bottomY)))
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: x, y: topY),
            end: CGPoint(x: x, y: bottomY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    /// Apple Stocks / Health style sharp vector anchor dot: 1pt surface-blended isolation ring + crisp colored core
    /// + whisper-subtle physical drop shadow (zero neon bloom).
    private func drawCrispAnchorDot(
        at center: CGPoint,
        color: NSColor,
        outerRadius: CGFloat = 3.1,
        innerRadius: CGFloat = 2.1,
        isDark: Bool,
        in ctx: CGContext
    ) {
        let ringColor = isDark
            ? NSColor(srgbRed: 40.0 / 255.0, green: 44.0 / 255.0, blue: 56.0 / 255.0, alpha: 0.96).cgColor
            : NSColor.white.withAlphaComponent(0.96).cgColor

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -0.7),
            blur: 2.0,
            color: NSColor.black.withAlphaComponent(isDark ? 0.42 : 0.16).cgColor
        )
        ctx.setFillColor(ringColor)
        ctx.fillEllipse(in: CGRect(
            x: center.x - outerRadius,
            y: center.y - outerRadius,
            width: outerRadius * 2.0,
            height: outerRadius * 2.0
        ))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(
            x: center.x - innerRadius,
            y: center.y - innerRadius,
            width: innerRadius * 2.0,
            height: innerRadius * 2.0
        ))
        ctx.restoreGState()
    }

    /// Precision concentric bullseye when upload & download are both active and within `overlapMergeThreshold`:
    /// solid Glacier Blue core nested inside a hollow Warm Amber ring with crisp surface-blended isolation.
    private func drawConcentricTargetDot(
        at center: CGPoint,
        innerDownloadColor: NSColor,
        outerUploadColor: NSColor,
        isDark: Bool,
        in ctx: CGContext
    ) {
        let surfaceColor = isDark
            ? NSColor(srgbRed: 40.0 / 255.0, green: 44.0 / 255.0, blue: 56.0 / 255.0, alpha: 0.96).cgColor
            : NSColor.white.withAlphaComponent(0.96).cgColor

        let backingRadius: CGFloat = 4.9
        let uploadRingRadius: CGFloat = 3.85
        let innerGapRadius: CGFloat = 2.65
        let coreRadius: CGFloat = 1.9

        // Outer surface isolation backing with subtle physical shadow
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -0.7),
            blur: 2.2,
            color: NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.18).cgColor
        )
        ctx.setFillColor(surfaceColor)
        ctx.fillEllipse(in: CGRect(
            x: center.x - backingRadius,
            y: center.y - backingRadius,
            width: backingRadius * 2.0,
            height: backingRadius * 2.0
        ))
        ctx.restoreGState()

        // Hollow Warm Amber upload ring
        ctx.saveGState()
        ctx.setStrokeColor(outerUploadColor.cgColor)
        ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: CGRect(
            x: center.x - uploadRingRadius,
            y: center.y - uploadRingRadius,
            width: uploadRingRadius * 2.0,
            height: uploadRingRadius * 2.0
        ))
        ctx.restoreGState()

        // Crisp separation gap + solid Glacier Blue download core
        ctx.saveGState()
        ctx.setFillColor(surfaceColor)
        ctx.fillEllipse(in: CGRect(
            x: center.x - innerGapRadius,
            y: center.y - innerGapRadius,
            width: innerGapRadius * 2.0,
            height: innerGapRadius * 2.0
        ))
        ctx.setFillColor(innerDownloadColor.cgColor)
        ctx.fillEllipse(in: CGRect(
            x: center.x - coreRadius,
            y: center.y - coreRadius,
            width: coreRadius * 2.0,
            height: coreRadius * 2.0
        ))
        ctx.restoreGState()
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

    private func applyVerticalAlphaMask(
        in ctx: CGContext,
        startY: CGFloat,
        endY: CGFloat,
        stops: [(location: CGFloat, alpha: CGFloat)]
    ) {
        guard !stops.isEmpty else { return }
        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let colors = stops.map { NSColor.white.withAlphaComponent($0.alpha).cgColor }
        let locations = stops.map(\.location)
        if let mask = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: colors as CFArray,
            locations: locations
        ) {
            ctx.drawLinearGradient(
                mask,
                start: CGPoint(x: 0, y: startY),
                end: CGPoint(x: 0, y: endY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    /// Computes Fritsch-Carlson monotone cubic Hermite slopes (zero overshoot or ringing).
    private func computeMonotoneSlopes(coords: [CGPoint]) -> [CGFloat] {
        let n = coords.count
        guard n >= 2 else { return Array(repeating: 0, count: n) }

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
        return slopes
    }

    /// Monotone cubic Hermite spline path built from precomputed Fritsch-Carlson slopes.
    private func buildSmoothPath(coords: [CGPoint], slopes: [CGFloat]) -> CGMutablePath {
        let path = CGMutablePath()
        guard coords.count >= 2, slopes.count == coords.count else { return path }

        path.move(to: coords[0])
        for i in 0..<(coords.count - 1) {
            let p0 = coords[i]
            let p1 = coords[i + 1]
            let dx = (p1.x - p0.x) / 3.0
            let cp1 = CGPoint(x: p0.x + dx, y: p0.y + slopes[i] * dx)
            let cp2 = CGPoint(x: p1.x - dx, y: p1.y - slopes[i + 1] * dx)
            path.addCurve(to: p1, control1: cp1, control2: cp2)
        }
        return path
    }

    /// Evaluates the exact cubic Hermite spline y-coordinate at any continuous x along the curve.
    private func evaluateSplineY(coords: [CGPoint], slopes: [CGFloat], atX x: CGFloat) -> CGFloat {
        guard let first = coords.first, let last = coords.last, coords.count >= 2, slopes.count == coords.count else {
            return coords.first?.y ?? 0
        }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }

        let totalSpan = max(1.0, last.x - first.x)
        let segmentFloat = (x - first.x) / totalSpan * CGFloat(coords.count - 1)
        let i = min(coords.count - 2, max(0, Int(floor(segmentFloat))))
        let p0 = coords[i]
        let p1 = coords[i + 1]
        let h = max(1e-6, p1.x - p0.x)
        let t = min(1.0, max(0.0, (x - p0.x) / h))
        let t2 = t * t
        let t3 = t2 * t

        let h00 = 2.0 * t3 - 3.0 * t2 + 1.0
        let h10 = t3 - 2.0 * t2 + t
        let h01 = -2.0 * t3 + 3.0 * t2
        let h11 = t3 - t2
        return h00 * p0.y + h10 * h * slopes[i] + h01 * p1.y + h11 * h * slopes[i + 1]
    }

    private func drawFixedMultiStopWaveFill(
        strokePath: CGMutablePath,
        coords: [CGPoint],
        baseY: CGFloat,
        topY: CGFloat,
        color: NSColor,
        alphas: [CGFloat],
        in ctx: CGContext
    ) {
        guard let first = coords.first, let last = coords.last,
              alphas.count == Self.fixedFillLocations.count else { return }

        let colors = alphas.map { color.withAlphaComponent($0).cgColor }
        guard let verticalGradient = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: colors as CFArray,
            locations: Self.fixedFillLocations
        ) else { return }

        let fillPath = strokePath.mutableCopy() ?? CGMutablePath()
        fillPath.addLine(to: CGPoint(x: last.x, y: baseY))
        fillPath.addLine(to: CGPoint(x: first.x, y: baseY))
        fillPath.closeSubpath()

        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.clip()
        ctx.drawLinearGradient(
            verticalGradient,
            start: CGPoint(x: 0, y: baseY),
            end: CGPoint(x: 0, y: topY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    private func drawSolidWaveStroke(
        path: CGMutablePath,
        lineWidth: CGFloat,
        color: NSColor,
        in ctx: CGContext
    ) {
        ctx.saveGState()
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
    private var copiedResetGeneration: UInt64 = 0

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

    private func cancelCopiedFeedback(animated: Bool) {
        copiedResetGeneration &+= 1
        copiedResetWorkItem?.cancel()
        copiedResetWorkItem = nil
        copyIconView.setChecked(false, animated: animated)
    }

    func update(networkInfo: ActiveNetworkInfo) {
        if self.networkInfo != networkInfo {
            let previousIP = self.networkInfo.localIPv4
            self.networkInfo = networkInfo
            if !canCopyIP {
                isHovered = false
                copyIconView.setHovered(false)
                cancelCopiedFeedback(animated: false)
            } else if previousIP != networkInfo.localIPv4 {
                cancelCopiedFeedback(animated: false)
            }
            updateCopyIconVisibility()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    func resetTransientState() {
        isHovered = false
        copyIconView.setHovered(false)
        cancelCopiedFeedback(animated: false)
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
        guard pb.setString(ip, forType: .string) else {
            cancelCopiedFeedback(animated: true)
            return
        }

        copiedResetWorkItem?.cancel()
        copiedResetGeneration &+= 1
        let generation = copiedResetGeneration
        copyIconView.setChecked(true, animated: true)

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.copiedResetGeneration == generation else { return }
            self.copiedResetWorkItem = nil
            self.copyIconView.setChecked(false, animated: true)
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

/// Native NSMenu top header: compact, borderless floating dual waves with interactive scrubbing inspection and monochrome SF Symbol IP copy.
final class MenuHeaderView: NSView {
    /// Effective vertical plot height for the sparkline; adjust this single constant to tune vertical proportion.
    static let sparklinePlotHeight: CGFloat = 64.0
    private static let sparklineViewHeight: CGFloat = sparklinePlotHeight + WaveSparklineView.plotBottomInset + WaveSparklineView.plotTopInset
    private static let identityRowY: CGFloat = 2.0
    private static let identityRowHeight: CGFloat = 22.0
    private static let sparklineY: CGFloat = 26.0
    private static let topStripY: CGFloat = sparklineY + sparklineViewHeight + 3.0
    private static let topStripHeight: CGFloat = 16.0

    static let defaultSize = NSSize(width: 256, height: topStripY + topStripHeight + 3.0)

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

        // 256x122 header rhythm: 246x74 sparkline with 5pt horizontal insets yields exact 236x64 plot area (4.0pt pitch across 60 points)
        // while keeping edge concentric bullseye rings and drop shadows 100% unclipped.
        identityRow.frame = NSRect(
            x: textInset - 6.0,
            y: Self.identityRowY,
            width: contentWidth + 12.0,
            height: Self.identityRowHeight
        )
        sparklineView.frame = NSRect(
            x: 5.0,
            y: Self.sparklineY,
            width: max(120.0, bounds.width - 10.0),
            height: Self.sparklineViewHeight
        )
        topStrip.frame = NSRect(
            x: textInset,
            y: Self.topStripY,
            width: contentWidth,
            height: Self.topStripHeight
        )
    }

    private func setupSubviews() {
        layoutSubviews()

        sparklineView.onScrubChange = { [weak self] scrubState in
            self?.topStrip.updateScrubState(scrubState)
        }

        addSubview(topStrip)
        addSubview(sparklineView)
        addSubview(identityRow)
    }

    func update(snapshot: MenuHeaderSnapshot) {
        topStrip.updateLive(
            uploadBytesPerSec: snapshot.currentUploadBytesPerSec,
            downloadBytesPerSec: snapshot.currentDownloadBytesPerSec,
            refreshInterval: snapshot.refreshInterval,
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
