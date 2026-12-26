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

/// Fixed logarithmic speed-to-half-height mapping (`1 KB/s` noise floor -> `100 MB/s` ceiling, `10 KB/s` sensitivity).
/// Upload (upward) and download (downward) share the exact same `36 pt` half-height reference scale
/// so amplitudes remain directly comparable across time and direction while sub-floor idle samples stay on the axis.
enum WaveSparklineScale {
    static let referenceHalfHeight: Double = 36.0
    static let referencePlotHeight: Double = referenceHalfHeight * 2.0
    static let sensitivityBytesPerSec: Double = 10.0 * 1024.0
    static let maxPlottedBytesPerSec: Double = 100.0 * 1024.0 * 1024.0
    private static let logDenominator: Double = log1p(maxPlottedBytesPerSec / sensitivityBytesPerSec)
    /// Exact plotted height of the `1 KB/s` (`1,024 B/s`) noise floor (`~0.371573 pt`),
    /// serving as the derived threshold between quiet on-axis idle and active colored anchor dots during continuous scrubbing.
    static let minActiveHeightPt: Double = heightPt(forBytesPerSec: SpeedFormatter.noiseFloorBytesPerSec)

    /// Maps raw bytes/sec to a single-channel amplitude in `[0, referenceHalfHeight]` (pt).
    /// Invalid, negative, or sub-noise-floor (`< 1024 B/s`) values return `0`; speeds `>= 100 MB/s` cap at `36 pt`.
    static func heightPt(forBytesPerSec bytesPerSec: Double) -> Double {
        guard SpeedFormatter.isActiveRate(bytesPerSec) else {
            return 0
        }

        let clamped = min(bytesPerSec, maxPlottedBytesPerSec)
        let h = referenceHalfHeight * log1p(clamped / sensitivityBytesPerSec) / logDenominator
        return min(referenceHalfHeight, max(0.0, h))
    }

    /// Exact analytic inverse of `heightPt(forBytesPerSec:)` across `[minActiveHeightPt, referenceHalfHeight]`.
    /// Heights below `minActiveHeightPt` (`< 1 KB/s`) return `0`.
    static func bytesPerSec(forHeightPt heightPt: Double) -> Double {
        guard heightPt.isFinite, heightPt >= minActiveHeightPt - 1e-9 else {
            return 0
        }
        let clamped = min(referenceHalfHeight, max(minActiveHeightPt, heightPt))
        let raw = sensitivityBytesPerSec * expm1((clamped / referenceHalfHeight) * logDenominator)
        return max(SpeedFormatter.noiseFloorBytesPerSec, min(maxPlottedBytesPerSec, raw))
    }

    /// Resolves the continuous speed corresponding to a spline height between two adjacent raw samples,
    /// preserving exact raw sample values at slot centers and on `> 100 MB/s` capped plateaus while snapping sub-`1 KB/s` heights to `0`.
    static func evaluatedRate(
        heightPt: Double,
        leftRate: Double,
        rightRate: Double,
        t: Double
    ) -> Double {
        guard heightPt.isFinite, heightPt >= minActiveHeightPt - 1e-9 else {
            return 0
        }
        if t <= 1e-6 {
            return SpeedFormatter.isActiveRate(leftRate) ? leftRate : 0
        }
        if t >= 1.0 - 1e-6 {
            return SpeedFormatter.isActiveRate(rightRate) ? rightRate : 0
        }
        if heightPt >= referenceHalfHeight - 1e-6,
           max(leftRate, rightRate) > maxPlottedBytesPerSec {
            let a = max(maxPlottedBytesPerSec, leftRate)
            let b = max(maxPlottedBytesPerSec, rightRate)
            return a + (b - a) * t
        }
        return bytesPerSec(forHeightPt: heightPt)
    }

    /// Maps raw bytes/sec to a normalized single-channel amplitude ratio in `[0, 1]` relative to `referenceHalfHeight`.
    /// Invalid, negative, or sub-noise-floor (`< 1024 B/s`) values return `0`.
    static func normalizedHeight(forBytesPerSec bytesPerSec: Double) -> CGFloat {
        CGFloat(heightPt(forBytesPerSec: bytesPerSec) / referenceHalfHeight)
    }
}

/// Ergonomic Apple-native Okabe-Ito inspired palette (colorblind-safe, OKLCH-balanced for Light & Dark glass):
/// symmetric visual weight across Warm Amber (Upload) and Glacier Blue (Download).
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

/// Contiguous active curve run (`>= 1 KB/s`) shared as the single source of truth between
/// stroke/fill rendering and continuous hover scrubbing.
struct SparklineActiveRun: Equatable {
    /// Continuous segment-space span `[startPosition, endPosition] ⊆ [startIndex, count - 1]`.
    let startPosition: Double
    let endPosition: Double
    /// Peak height (pt) in reference scale across this contiguous run.
    let peakHeightPt: Double

    /// Minimum recognizable stroke geometry derived directly from `waveLineWidth` (`1.2 pt`):
    /// visible when horizontal span >= `2 × waveLineWidth` (`2.4 pt`, strictly wider than both round caps combined)
    /// OR peak height >= `1 × waveLineWidth` (`1.2 pt`, clearly lifted off the baseline).
    func isVisible(stepX: Double, heightScale: Double, minStrokeWidth: Double) -> Bool {
        let horizontalSpan = (endPosition - startPosition) * stepX
        let scaledPeakHeight = peakHeightPt * heightScale
        return horizontalSpan >= minStrokeWidth * 2.0 || scaledPeakHeight >= minStrokeWidth
    }

    func contains(position: Double) -> Bool {
        position >= startPosition - 1e-6 && position <= endPosition + 1e-6
    }
}

/// Single source of truth for continuous silky hover scrubbing:
/// evaluates the exact Fritsch-Carlson monotone cubic Hermite curve at continuous `x` so the vertical hairline,
/// right-side dim split, anchor dots, and top speed readout glide smoothly in 100% lockstep without `0 KB/s` / active-dot mismatches.
struct SparklineScrubSample: Equatable {
    /// Shared wave stroke width (`1.2 pt`), also serving as the geometric minimum visibility bound for degenerate isolated specks.
    static let waveLineWidth: CGFloat = 1.2

    let x: CGFloat
    let nearestIndex: Int
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    let isUploadActive: Bool
    let isDownloadActive: Bool
    let uploadHeightPt: Double
    let downloadHeightPt: Double
    let dimsRightSide: Bool

    /// Computes Fritsch-Carlson monotone cubic Hermite slopes for uniformly spaced values (`dx = 1`)
    /// starting at `startIndex` (leaving unrecorded left-padding slopes at `0`),
    /// guaranteeing zero overshoot and bit-for-bit parity between rendered Bézier curves and hover evaluation.
    static func computeMonotoneUnitSlopes(values: [Double], startIndex: Int = 0) -> [Double] {
        let n = values.count
        let start = max(0, startIndex)
        var slopes = [Double](repeating: 0, count: n)
        guard n - start >= 2 else { return slopes }

        var deltas = [Double](repeating: 0, count: n - 1)
        for i in start..<(n - 1) {
            deltas[i] = values[i + 1] - values[i]
        }

        slopes[start] = deltas[start]
        slopes[n - 1] = deltas[n - 2]
        if start + 1 < n - 1 {
            for i in (start + 1)..<(n - 1) {
                if deltas[i - 1] * deltas[i] <= 0 {
                    slopes[i] = 0
                } else {
                    slopes[i] = (deltas[i - 1] + deltas[i]) * 0.5
                }
            }
        }

        for i in start..<(n - 1) {
            if abs(deltas[i]) < 1e-9 {
                slopes[i] = 0
                slopes[i + 1] = 0
            } else {
                let a = slopes[i] / deltas[i]
                let b = slopes[i + 1] / deltas[i]
                let sq = a * a + b * b
                if sq > 9.0 {
                    let scale = 3.0 / sqrt(sq)
                    slopes[i] = scale * a * deltas[i]
                    slopes[i + 1] = scale * b * deltas[i]
                }
            }
        }
        return slopes
    }

    /// Evaluates the monotone cubic Hermite height (pt) at any continuous segment index `position ∈ [0, n - 1]`.
    static func evaluateHeight(
        values: [Double],
        unitSlopes: [Double],
        atSegmentPosition position: Double
    ) -> Double {
        guard values.count >= 2, unitSlopes.count == values.count else {
            return values.first ?? 0
        }
        if position <= 0 { return values[0] }
        let lastIndex = values.count - 1
        if position >= Double(lastIndex) { return values[lastIndex] }

        let i = min(lastIndex - 1, max(0, Int(floor(position))))
        let t = min(1.0, max(0.0, position - Double(i)))
        let y0 = values[i]
        let y1 = values[i + 1]
        if y0 == y1 && unitSlopes[i] == 0 && unitSlopes[i + 1] == 0 {
            return y0
        }
        return evaluateSegmentHeight(h0: y0, h1: y1, m0: unitSlopes[i], m1: unitSlopes[i + 1], t: t)
    }

    private static func evaluateSegmentHeight(h0: Double, h1: Double, m0: Double, m1: Double, t: Double) -> Double {
        let t2 = t * t
        let t3 = t2 * t
        let h00 = 2.0 * t3 - 3.0 * t2 + 1.0
        let h10 = t3 - 2.0 * t2 + t
        let h01 = -2.0 * t3 + 3.0 * t2
        let h11 = t3 - t2
        return max(0.0, h00 * h0 + h10 * m0 + h01 * h1 + h11 * m1)
    }

    /// Returns the active sub-interval `(start, end) ⊆ [0, 1]` of a monotone cubic segment where height
    /// meets `WaveSparklineScale.minActiveHeightPt` (`1 KB/s`), or `nil` when entirely idle.
    static func activeStrokeRange(h0: Double, h1: Double, m0: Double, m1: Double) -> (start: Double, end: Double)? {
        let threshold = WaveSparklineScale.minActiveHeightPt
        let active0 = h0 >= threshold - 1e-9
        let active1 = h1 >= threshold - 1e-9
        if active0 && active1 { return (0.0, 1.0) }
        if !active0 && !active1 { return nil }

        var lo = 0.0, hi = 1.0
        for _ in 0..<18 {
            let mid = 0.5 * (lo + hi)
            let midActive = evaluateSegmentHeight(h0: h0, h1: h1, m0: m0, m1: m1, t: mid) >= threshold
            if midActive == active0 { lo = mid } else { hi = mid }
        }
        let split = 0.5 * (lo + hi)
        return active0 ? (0.0, split) : (split, 1.0)
    }

    /// Collects all visible contiguous active runs (`>= 1 KB/s`) across recorded segments (`>= 2` recorded points),
    /// filtering out degenerate specks narrower than `2 × minStrokeWidth` AND shorter than `1 × minStrokeWidth`.
    static func computeActiveRuns(
        heightsPt: [Double],
        unitSlopes: [Double],
        startIndex: Int,
        stepX: Double,
        heightScale: Double = 1.0,
        minStrokeWidth: Double = Double(waveLineWidth)
    ) -> [SparklineActiveRun] {
        let n = heightsPt.count
        // A waveform requires at least two recorded samples to form a segment (0 or 1 sample stays on clean baselines).
        guard n >= 2, unitSlopes.count == n, startIndex >= 0, n - startIndex >= 2 else {
            return []
        }

        var runs: [SparklineActiveRun] = []
        var currentStart: Double?
        var currentEnd: Double = 0
        var currentPeak: Double = 0

        func flushRun() {
            guard let start = currentStart else { return }
            let run = SparklineActiveRun(
                startPosition: start,
                endPosition: currentEnd,
                peakHeightPt: currentPeak
            )
            if run.isVisible(stepX: stepX, heightScale: heightScale, minStrokeWidth: minStrokeWidth) {
                runs.append(run)
            }
            currentStart = nil
            currentPeak = 0
        }

        for i in startIndex..<(n - 1) {
            guard let active = activeStrokeRange(
                h0: heightsPt[i],
                h1: heightsPt[i + 1],
                m0: unitSlopes[i],
                m1: unitSlopes[i + 1]
            ) else {
                flushRun()
                continue
            }

            let absStart = Double(i) + active.start
            let absEnd = Double(i) + active.end
            // Fritsch-Carlson monotone cubics have zero overshoot, so segment peak is exact max(h0, h1).
            let segPeak = max(heightsPt[i], heightsPt[i + 1])

            if currentStart == nil {
                currentStart = absStart
                currentEnd = absEnd
                currentPeak = segPeak
            } else if absStart <= currentEnd + 1e-6 {
                currentEnd = max(currentEnd, absEnd)
                currentPeak = max(currentPeak, segPeak)
            } else {
                flushRun()
                currentStart = absStart
                currentEnd = absEnd
                currentPeak = segPeak
            }

            if active.end < 1.0 - 1e-9 {
                flushRun()
            }
        }
        flushRun()
        return runs
    }

    static func resolve(
        atX localX: CGFloat,
        plotLeft: CGFloat,
        plotRight: CGFloat,
        points: [SpeedHistoryPoint],
        uploadHeightsPt: [Double],
        uploadUnitSlopes: [Double],
        uploadActiveRuns: [SparklineActiveRun],
        downloadHeightsPt: [Double],
        downloadUnitSlopes: [Double],
        downloadActiveRuns: [SparklineActiveRun]
    ) -> SparklineScrubSample? {
        guard points.count >= 2 else { return nil }
        guard let firstRecordedIdx = points.firstIndex(where: \.isRecorded) else { return nil }
        let clampedX = min(plotRight, max(plotLeft, localX))
        let span = max(1.0, plotRight - plotLeft)
        let position = Double((clampedX - plotLeft) / span) * Double(points.count - 1)
        guard position >= Double(firstRecordedIdx) - 1e-6 else { return nil }
        let effectivePosition = max(Double(firstRecordedIdx), position)
        let nearestIdx = min(points.count - 1, max(firstRecordedIdx, Int(effectivePosition.rounded())))
        guard points[nearestIdx].isRecorded else { return nil }

        let i = min(points.count - 2, max(0, Int(floor(effectivePosition))))
        let t = min(1.0, max(0.0, effectivePosition - Double(i)))

        let upInVisibleRun = uploadActiveRuns.contains { $0.contains(position: effectivePosition) }
        let downInVisibleRun = downloadActiveRuns.contains { $0.contains(position: effectivePosition) }

        let rawUpH = (upInVisibleRun && uploadHeightsPt.count == points.count)
            ? evaluateHeight(values: uploadHeightsPt, unitSlopes: uploadUnitSlopes, atSegmentPosition: effectivePosition)
            : 0
        let rawDownH = (downInVisibleRun && downloadHeightsPt.count == points.count)
            ? evaluateHeight(values: downloadHeightsPt, unitSlopes: downloadUnitSlopes, atSegmentPosition: effectivePosition)
            : 0

        let upRate = upInVisibleRun
            ? WaveSparklineScale.evaluatedRate(
                heightPt: rawUpH,
                leftRate: points[i].uploadBytesPerSec,
                rightRate: points[i + 1].uploadBytesPerSec,
                t: t
            )
            : 0
        let downRate = downInVisibleRun
            ? WaveSparklineScale.evaluatedRate(
                heightPt: rawDownH,
                leftRate: points[i].downloadBytesPerSec,
                rightRate: points[i + 1].downloadBytesPerSec,
                t: t
            )
            : 0

        let upActive = SpeedFormatter.isActiveRate(upRate)
        let downActive = SpeedFormatter.isActiveRate(downRate)
        return SparklineScrubSample(
            x: clampedX,
            nearestIndex: nearestIdx,
            uploadBytesPerSec: upRate,
            downloadBytesPerSec: downRate,
            isUploadActive: upActive,
            isDownloadActive: downActive,
            uploadHeightPt: upActive ? rawUpH : 0,
            downloadHeightPt: downActive ? rawDownH : 0,
            dimsRightSide: clampedX < plotRight - 0.5
        )
    }

    static func resolve(
        atX localX: CGFloat,
        plotLeft: CGFloat,
        plotRight: CGFloat,
        points: [SpeedHistoryPoint]
    ) -> SparklineScrubSample? {
        guard points.count >= 2, let firstRecordedIdx = points.firstIndex(where: \.isRecorded) else { return nil }
        let stepX = Double(max(1.0, plotRight - plotLeft)) / Double(points.count - 1)
        let upH = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.uploadBytesPerSec) : 0 }
        let upSlopes = computeMonotoneUnitSlopes(values: upH, startIndex: firstRecordedIdx)
        let upRuns = computeActiveRuns(heightsPt: upH, unitSlopes: upSlopes, startIndex: firstRecordedIdx, stepX: stepX)
        let downH = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
        let downSlopes = computeMonotoneUnitSlopes(values: downH, startIndex: firstRecordedIdx)
        let downRuns = computeActiveRuns(heightsPt: downH, unitSlopes: downSlopes, startIndex: firstRecordedIdx, stepX: stepX)
        return resolve(
            atX: localX,
            plotLeft: plotLeft,
            plotRight: plotRight,
            points: points,
            uploadHeightsPt: upH,
            uploadUnitSlopes: upSlopes,
            uploadActiveRuns: upRuns,
            downloadHeightsPt: downH,
            downloadUnitSlopes: downSlopes,
            downloadActiveRuns: downRuns
        )
    }
}

/// Scrubbing payload emitted by `WaveSparklineView` when hovering across the sparkline.
private struct SparklineScrubState: Equatable {
    let isRecorded: Bool
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    /// Elapsed seconds relative to the newest recorded point (`< 0` marks unrecorded left-padding slots).
    let elapsedSeconds: TimeInterval
    let isIdleWindow: Bool
}

/// Top status strip showing colored-arrow live speeds at rest, and seamlessly switching in-place
/// to exact hovered sample speeds + borderless relative-time text while scrubbing the sparkline.
private final class TopStatusStripView: NSView {
    /// Symmetric arrow opacities for Upload and Download (active / idle / offline-or-unrecorded).
    private static let activeArrowAlpha: CGFloat = 0.95
    private static let idleArrowAlpha: CGFloat = 0.65
    private static let mutedArrowAlpha: CGFloat = 0.30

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
            } else if !scrub.isRecorded {
                nextUp = "—"
                nextDown = "—"
                nextUpActive = false
                nextDownActive = false
                nextMuted = true
                nextBadge = L("header.no_data")
            } else {
                nextUp = SpeedFormatter.formatRate(scrub.uploadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextDown = SpeedFormatter.formatRate(scrub.downloadBytesPerSec, mode: unitMode, displayStyle: .standard)
                nextUpActive = SpeedFormatter.isActiveRate(scrub.uploadBytesPerSec)
                nextDownActive = SpeedFormatter.isActiveRate(scrub.downloadBytesPerSec)
                nextMuted = false
                nextBadge = Self.formatElapsedBadge(scrub.elapsedSeconds, refreshInterval: refreshInterval)
            }
        } else {
            nextUp = isOffline ? "—" : SpeedFormatter.formatRate(liveUploadBytesPerSec, mode: unitMode, displayStyle: .standard)
            nextDown = isOffline ? "—" : SpeedFormatter.formatRate(liveDownloadBytesPerSec, mode: unitMode, displayStyle: .standard)
            nextUpActive = !isOffline && SpeedFormatter.isActiveRate(liveUploadBytesPerSec)
            nextDownActive = !isOffline && SpeedFormatter.isActiveRate(liveDownloadBytesPerSec)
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
        let upArrowAlpha: CGFloat = isMutedState ? Self.mutedArrowAlpha : (isUploadActive ? Self.activeArrowAlpha : Self.idleArrowAlpha)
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
        let downArrowAlpha: CGFloat = isMutedState ? Self.mutedArrowAlpha : (isDownloadActive ? Self.activeArrowAlpha : Self.idleArrowAlpha)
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

/// Borderless symmetric dual-baseline mirror sparkline floating directly on macOS Liquid Glass:
/// twin 0.5 pt pixel-symmetric baselines separated by an 8 pt breathing channel (`36 pt` upload upward + `8 pt` gap + `36 pt` download downward),
/// shared `36 pt` logarithmic scale (`WaveSparklineScale`), two-stop outward fills, and silky continuous hover freeze scrubbing.
private final class WaveSparklineView: NSView {
    var onScrubChange: ((SparklineScrubState?) -> Void)?

    static let plotHorizontalInset: CGFloat = 5.0
    static let plotVerticalInset: CGFloat = 5.0
    static let centerAxisGap: CGFloat = 8.0

    private static let waveLineWidth: CGFloat = SparklineScrubSample.waveLineWidth
    private static let axisLineWidth: CGFloat = 0.5
    private static let axisAlpha: CGFloat = 0.09
    private static let fillMaxAlpha: CGFloat = 0.24
    private static let leftFadeRatio: CGFloat = 0.10
    private static let scrubRightOpacityMultiplier: CGFloat = 0.30
    private static let referenceLineWidth: CGFloat = 0.5
    private static let referenceLineAlpha: CGFloat = 0.18
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    private var points: [SpeedHistoryPoint] = []
    /// First recorded sample index (single source of truth shared between slope calculation, path rendering, and scrubbing).
    private var cachedFirstRecordedIndex: Int?
    /// Cached per-channel heights, unit-spaced monotone slopes, and visible active runs updated only when `points` or bounds change.
    private var cachedUploadHeightsPt: [Double] = []
    private var cachedUploadUnitSlopes: [Double] = []
    private var cachedUploadActiveRuns: [SparklineActiveRun] = []
    private var cachedDownloadHeightsPt: [Double] = []
    private var cachedDownloadUnitSlopes: [Double] = []
    private var cachedDownloadActiveRuns: [SparklineActiveRun] = []
    private var cachedHasUploadActivity = false
    private var cachedHasDownloadActivity = false
    /// Latest live samples buffered while the user is actively scrubbing a non-idle waveform.
    private var pendingLivePoints: [SpeedHistoryPoint]?
    private var hoveredX: CGFloat?
    private var hasDrawnIdleFrame = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isScrubbing: Bool {
        hoveredX != nil
    }

    private var plotHorizontalSpan: (left: CGFloat, right: CGFloat) {
        let left = Self.plotHorizontalInset
        let right = max(left + 1.0, bounds.width - Self.plotHorizontalInset)
        return (left, right)
    }

    private var currentPlotGeometry: (stepX: Double, heightScale: Double) {
        let (plotLeft, plotRight) = plotHorizontalSpan
        let stepX = points.count >= 2
            ? Double(max(1.0, plotRight - plotLeft)) / Double(points.count - 1)
            : 4.0
        let plotHeight = max(Self.centerAxisGap + 12.0, bounds.height - Self.plotVerticalInset * 2.0)
        let channelHeight = (plotHeight - Self.centerAxisGap) * 0.5
        let heightScale = Double(channelHeight) / WaveSparklineScale.referenceHalfHeight
        return (stepX, heightScale)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = (newSize != frame.size)
        super.setFrameSize(newSize)
        if sizeChanged && !points.isEmpty {
            rebuildCurveCache()
        }
    }

    private func rebuildCurveCache() {
        let firstRecorded = points.firstIndex(where: \.isRecorded)
        cachedFirstRecordedIndex = firstRecorded

        guard let startIdx = firstRecorded else {
            cachedHasUploadActivity = false
            cachedHasDownloadActivity = false
            cachedUploadHeightsPt = []
            cachedUploadUnitSlopes = []
            cachedUploadActiveRuns = []
            cachedDownloadHeightsPt = []
            cachedDownloadUnitSlopes = []
            cachedDownloadActiveRuns = []
            return
        }

        var rawHasUp = false
        var rawHasDown = false
        for i in startIdx..<points.count {
            let p = points[i]
            if SpeedFormatter.isActiveRate(p.uploadBytesPerSec) { rawHasUp = true }
            if SpeedFormatter.isActiveRate(p.downloadBytesPerSec) { rawHasDown = true }
        }

        let (stepX, heightScale) = currentPlotGeometry

        if rawHasUp {
            let heights = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.uploadBytesPerSec) : 0 }
            let slopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: heights, startIndex: startIdx)
            let runs = SparklineScrubSample.computeActiveRuns(
                heightsPt: heights,
                unitSlopes: slopes,
                startIndex: startIdx,
                stepX: stepX,
                heightScale: heightScale
            )
            cachedUploadHeightsPt = runs.isEmpty ? [] : heights
            cachedUploadUnitSlopes = runs.isEmpty ? [] : slopes
            cachedUploadActiveRuns = runs
        } else {
            cachedUploadHeightsPt = []
            cachedUploadUnitSlopes = []
            cachedUploadActiveRuns = []
        }

        if rawHasDown {
            let heights = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
            let slopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: heights, startIndex: startIdx)
            let runs = SparklineScrubSample.computeActiveRuns(
                heightsPt: heights,
                unitSlopes: slopes,
                startIndex: startIdx,
                stepX: stepX,
                heightScale: heightScale
            )
            cachedDownloadHeightsPt = runs.isEmpty ? [] : heights
            cachedDownloadUnitSlopes = runs.isEmpty ? [] : slopes
            cachedDownloadActiveRuns = runs
        } else {
            cachedDownloadHeightsPt = []
            cachedDownloadUnitSlopes = []
            cachedDownloadActiveRuns = []
        }

        cachedHasUploadActivity = !cachedUploadActiveRuns.isEmpty
        cachedHasDownloadActivity = !cachedDownloadActiveRuns.isEmpty
    }

    func update(points: [SpeedHistoryPoint]) {
        // Freeze the visible frame while hovering over an active waveform so peaks never drift away under the cursor;
        // keep the latest live snapshot buffered for instant catch-up as soon as the cursor exits, while still advancing relative time.
        if isScrubbing && (cachedHasUploadActivity || cachedHasDownloadActivity) {
            pendingLivePoints = points
            emitScrubState()
            return
        }

        pendingLivePoints = nil
        applyLivePoints(points)
    }

    private func applyLivePoints(_ points: [SpeedHistoryPoint]) {
        let wasActive = cachedHasUploadActivity || cachedHasDownloadActivity
        self.points = points
        rebuildCurveCache()
        let isNowActive = cachedHasUploadActivity || cachedHasDownloadActivity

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
        if hoveredX != nil {
            hoveredX = nil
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
        let isEndpoint = (clampedX == plotLeft || clampedX == plotRight)
        let xChanged = hoveredX.map { prev in
            (isEndpoint && prev != clampedX) || abs(prev - clampedX) > 0.2
        } ?? true
        guard xChanged else { return }

        hoveredX = clampedX
        if cachedHasUploadActivity || cachedHasDownloadActivity {
            needsDisplay = true
        }
        emitScrubState()
    }

    private func clearHoverIfNeeded() {
        guard hoveredX != nil else { return }
        hoveredX = nil
        onScrubChange?(nil)

        let livePoints = pendingLivePoints ?? self.points
        pendingLivePoints = nil
        applyLivePoints(livePoints)
    }

    private func emitScrubState() {
        guard let rawX = hoveredX, points.count >= 2 else {
            onScrubChange?(nil)
            return
        }
        let (plotLeft, plotRight) = plotHorizontalSpan
        let isIdleWindow = !(cachedHasUploadActivity || cachedHasDownloadActivity)
        if isIdleWindow {
            onScrubChange?(SparklineScrubState(
                isRecorded: true,
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0,
                elapsedSeconds: 0,
                isIdleWindow: true
            ))
            return
        }

        guard let sample = SparklineScrubSample.resolve(
            atX: rawX,
            plotLeft: plotLeft,
            plotRight: plotRight,
            points: points,
            uploadHeightsPt: cachedUploadHeightsPt,
            uploadUnitSlopes: cachedUploadUnitSlopes,
            uploadActiveRuns: cachedUploadActiveRuns,
            downloadHeightsPt: cachedDownloadHeightsPt,
            downloadUnitSlopes: cachedDownloadUnitSlopes,
            downloadActiveRuns: cachedDownloadActiveRuns
        ) else {
            onScrubChange?(SparklineScrubState(
                isRecorded: false,
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0,
                elapsedSeconds: -1,
                isIdleWindow: false
            ))
            return
        }

        var latestTimestamp: TimeInterval = 0
        for p in points where p.timestamp > latestTimestamp {
            latestTimestamp = p.timestamp
        }
        var referenceTimestamp = latestTimestamp
        if let pending = pendingLivePoints {
            for p in pending where p.timestamp > referenceTimestamp {
                referenceTimestamp = p.timestamp
            }
        }

        let span = max(1.0, plotRight - plotLeft)
        let position = Double((sample.x - plotLeft) / span) * Double(points.count - 1)
        let i = min(points.count - 2, max(0, Int(floor(position))))
        let t = min(1.0, max(0.0, position - Double(i)))
        let sampleTimestamp: TimeInterval
        if points[i].isRecorded && points[i + 1].isRecorded {
            sampleTimestamp = points[i].timestamp + (points[i + 1].timestamp - points[i].timestamp) * t
        } else {
            sampleTimestamp = points[sample.nearestIndex].timestamp
        }
        let elapsed = referenceTimestamp <= sampleTimestamp ? 0 : max(0, referenceTimestamp - sampleTimestamp)

        onScrubChange?(SparklineScrubState(
            isRecorded: true,
            uploadBytesPerSec: sample.uploadBytesPerSec,
            downloadBytesPerSec: sample.downloadBytesPerSec,
            elapsedSeconds: elapsed,
            isIdleWindow: false
        ))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let (plotLeft, plotRight) = plotHorizontalSpan
        let plotBottom = Self.plotVerticalInset
        let plotTop = bounds.height - Self.plotVerticalInset
        let plotHeight = max(Self.centerAxisGap + 12.0, plotTop - plotBottom)
        let channelHeight = (plotHeight - Self.centerAxisGap) * 0.5
        let rawCenterY = plotBottom + plotHeight * 0.5
        let halfGap = Self.centerAxisGap * 0.5
        let upAxisY = alignedHairlineCoordinate(rawCenterY + halfGap, lineWidth: Self.axisLineWidth, bias: 1, in: ctx)
        let downAxisY = alignedHairlineCoordinate(rawCenterY - halfGap, lineWidth: Self.axisLineWidth, bias: -1, in: ctx)

        let hasUploadActivity = cachedHasUploadActivity
        let hasDownloadActivity = cachedHasDownloadActivity

        guard let firstRecordedIndex = cachedFirstRecordedIndex,
              hasDownloadActivity || hasUploadActivity,
              points.count >= 2 else {
            // Identical twin 0.5 pt baselines and left-only 10% fade when completely idle
            hasDrawnIdleFrame = true
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            drawBaselines(plotLeft: plotLeft, plotRight: plotRight, upAxisY: upAxisY, downAxisY: downAxisY, in: ctx)
            applyLeftPlotFade(in: ctx, plotLeft: plotLeft, plotRight: plotRight)
            ctx.endTransparencyLayer()
            return
        }

        hasDrawnIdleFrame = false

        let downloadColor = WavePalette.downloadColor(isDark: isDark)
        let uploadColor = WavePalette.uploadColor(isDark: isDark)
        let stepX = (plotRight - plotLeft) / CGFloat(points.count - 1)
        let heightScale = channelHeight / CGFloat(WaveSparklineScale.referenceHalfHeight)

        let uploadCoords = hasUploadActivity
            ? buildChannelCoords(
                heightsPt: cachedUploadHeightsPt,
                plotLeft: plotLeft,
                stepX: stepX,
                axisY: upAxisY,
                direction: 1.0,
                heightScale: heightScale
            )
            : []
        let downloadCoords = hasDownloadActivity
            ? buildChannelCoords(
                heightsPt: cachedDownloadHeightsPt,
                plotLeft: plotLeft,
                stepX: stepX,
                axisY: downAxisY,
                direction: -1.0,
                heightScale: heightScale
            )
            : []

        let uploadPaths = hasUploadActivity
            ? buildChannelPaths(
                coords: uploadCoords,
                unitSlopes: cachedUploadUnitSlopes,
                activeRuns: cachedUploadActiveRuns,
                startIndex: firstRecordedIndex,
                axisY: upAxisY,
                direction: 1.0,
                heightScale: heightScale
            )
            : nil
        let downloadPaths = hasDownloadActivity
            ? buildChannelPaths(
                coords: downloadCoords,
                unitSlopes: cachedDownloadUnitSlopes,
                activeRuns: cachedDownloadActiveRuns,
                startIndex: firstRecordedIndex,
                axisY: downAxisY,
                direction: -1.0,
                heightScale: heightScale
            )
            : nil

        let activeScrub: SparklineScrubSample? = hoveredX.flatMap { rawX in
            SparklineScrubSample.resolve(
                atX: rawX,
                plotLeft: plotLeft,
                plotRight: plotRight,
                points: points,
                uploadHeightsPt: cachedUploadHeightsPt,
                uploadUnitSlopes: cachedUploadUnitSlopes,
                uploadActiveRuns: cachedUploadActiveRuns,
                downloadHeightsPt: cachedDownloadHeightsPt,
                downloadUnitSlopes: cachedDownloadUnitSlopes,
                downloadActiveRuns: cachedDownloadActiveRuns
            )
        }
        let splitX: CGFloat? = activeScrub.flatMap { $0.dimsRightSide ? $0.x : nil }

        // Layer A: twin baselines + both waveform channels share a single left-edge 10% horizontal fade
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        // Pass 0: Fixed twin baselines (never dimmed by right-side scrub fade)
        drawBaselines(plotLeft: plotLeft, plotRight: plotRight, upAxisY: upAxisY, downAxisY: downAxisY, in: ctx)

        // Layer B: Both waveform channels; right-side 30% opacity mask applies to waves only
        if splitX != nil {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if let uploadPaths {
            drawMirrorChannel(
                fillPath: uploadPaths.fill,
                strokePath: uploadPaths.stroke,
                axisY: upAxisY,
                outerY: upAxisY + channelHeight,
                color: uploadColor,
                isDark: isDark,
                in: ctx
            )
        }
        if let downloadPaths {
            drawMirrorChannel(
                fillPath: downloadPaths.fill,
                strokePath: downloadPaths.stroke,
                axisY: downAxisY,
                outerY: downAxisY - channelHeight,
                color: downloadColor,
                isDark: isDark,
                in: ctx
            )
        }
        if let splitX {
            applyRightScrubDimMask(in: ctx, splitX: splitX)
            ctx.endTransparencyLayer()
        }

        applyLeftPlotFade(in: ctx, plotLeft: plotLeft, plotRight: plotRight)
        ctx.endTransparencyLayer()

        // Pass 2: Reference line + unclipped full-circle anchor dots (outside left-fade and right-dim layers)
        if let scrub = activeScrub {
            let scrubX = scrub.x
            let upY = upAxisY + CGFloat(scrub.uploadHeightPt) * heightScale
            let downY = downAxisY - CGFloat(scrub.downloadHeightPt) * heightScale

            // Reference line first: always connects D -> U across the 8 pt center gap (cleanly linking the anchor pair)
            let alignedX = alignedHairlineCoordinate(scrubX, lineWidth: Self.referenceLineWidth, in: ctx)
            ctx.saveGState()
            ctx.move(to: CGPoint(x: alignedX, y: downY))
            ctx.addLine(to: CGPoint(x: alignedX, y: upY))
            ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(Self.referenceLineAlpha).cgColor)
            ctx.setLineWidth(Self.referenceLineWidth)
            ctx.setLineCap(.butt)
            ctx.strokePath()
            ctx.restoreGState()

            // Anchor dots second: exact same active/idle truth as the top readout (single source of truth).
            let idleDotColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.45 : 0.35)
            if scrub.isUploadActive {
                drawCrispAnchorDot(at: CGPoint(x: scrubX, y: upY), color: uploadColor, isDark: isDark, in: ctx)
            } else {
                drawCrispAnchorDot(
                    at: CGPoint(x: scrubX, y: upAxisY),
                    color: idleDotColor,
                    outerRadius: 2.6,
                    innerRadius: 1.6,
                    isDark: isDark,
                    in: ctx
                )
            }

            if scrub.isDownloadActive {
                drawCrispAnchorDot(at: CGPoint(x: scrubX, y: downY), color: downloadColor, isDark: isDark, in: ctx)
            } else {
                drawCrispAnchorDot(
                    at: CGPoint(x: scrubX, y: downAxisY),
                    color: idleDotColor,
                    outerRadius: 2.6,
                    innerRadius: 1.6,
                    isDark: isDark,
                    in: ctx
                )
            }
        }
    }

    private func buildChannelCoords(
        heightsPt: [Double],
        plotLeft: CGFloat,
        stepX: CGFloat,
        axisY: CGFloat,
        direction: CGFloat,
        heightScale: CGFloat
    ) -> [CGPoint] {
        var coords: [CGPoint] = []
        coords.reserveCapacity(heightsPt.count)
        for idx in 0..<heightsPt.count {
            let x = plotLeft + CGFloat(idx) * stepX
            let y = axisY + direction * CGFloat(heightsPt[idx]) * heightScale
            coords.append(CGPoint(x: x, y: y))
        }
        return coords
    }

    private func alignedHairlineCoordinate(
        _ value: CGFloat,
        lineWidth: CGFloat,
        bias: Int = 1,
        in ctx: CGContext
    ) -> CGFloat {
        let scale = max(1.0, abs(ctx.convertToDeviceSpace(CGSize(width: 1.0, height: 1.0)).height))
        let pixelWidth = (lineWidth * scale).rounded()
        if Int(pixelWidth) % 2 == 1 {
            if bias < 0 {
                return (ceil(value * scale) - 0.5) / scale
            }
            return (floor(value * scale) + 0.5) / scale
        }
        return (value * scale).rounded() / scale
    }

    private func drawBaselines(
        plotLeft: CGFloat,
        plotRight: CGFloat,
        upAxisY: CGFloat,
        downAxisY: CGFloat,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.move(to: CGPoint(x: plotLeft, y: upAxisY))
        ctx.addLine(to: CGPoint(x: plotRight, y: upAxisY))
        ctx.move(to: CGPoint(x: plotLeft, y: downAxisY))
        ctx.addLine(to: CGPoint(x: plotRight, y: downAxisY))
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(Self.axisAlpha).cgColor)
        ctx.setLineWidth(Self.axisLineWidth)
        ctx.setLineCap(.butt)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Renders one half of the mirrored sparkline (`upload` upward or `download` downward)
    /// with a fixed two-stop outward fill (`0% -> 24%`) and uniform-weight stroke skipping consecutive-zero stretches.
    private func drawMirrorChannel(
        fillPath: CGMutablePath,
        strokePath: CGMutablePath,
        axisY: CGFloat,
        outerY: CGFloat,
        color: NSColor,
        isDark: Bool,
        in ctx: CGContext
    ) {
        let strokeAlpha: CGFloat = isDark ? 0.92 : 0.88
        drawMirrorWaveFill(
            fillPath: fillPath,
            axisY: axisY,
            outerY: outerY,
            color: color,
            in: ctx
        )
        drawSolidWaveStroke(
            path: strokePath,
            lineWidth: Self.waveLineWidth,
            color: color.withAlphaComponent(strokeAlpha),
            in: ctx
        )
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

    private func applyLeftPlotFade(in ctx: CGContext, plotLeft: CGFloat, plotRight: CGFloat) {
        let plotWidth = max(1.0, plotRight - plotLeft)
        let fadeEndX = plotLeft + plotWidth * Self.leftFadeRatio

        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        let clear = NSColor.white.withAlphaComponent(0.0).cgColor
        let solid = NSColor.white.withAlphaComponent(1.0).cgColor
        if let mask = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: [clear, solid] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                mask,
                start: CGPoint(x: plotLeft, y: 0),
                end: CGPoint(x: fadeEndX, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    private func applyRightScrubDimMask(in ctx: CGContext, splitX: CGFloat) {
        let pixelScale = max(1.0, abs(ctx.convertToDeviceSpace(CGSize(width: 1.0, height: 1.0)).width))
        let alignedSplitX = (splitX * pixelScale).rounded() / pixelScale

        ctx.saveGState()
        ctx.setBlendMode(.destinationIn)
        ctx.setFillColor(NSColor.white.withAlphaComponent(1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: max(0, alignedSplitX), height: bounds.height))
        ctx.setFillColor(NSColor.white.withAlphaComponent(Self.scrubRightOpacityMultiplier).cgColor)
        ctx.fill(CGRect(x: alignedSplitX, y: 0, width: max(0, bounds.width - alignedSplitX), height: bounds.height))
        ctx.restoreGState()
    }

    /// Builds synchronized fill and stroke paths exclusively from the cached visible `activeRuns`
    /// (preserving exact Bézier geometry and soft round caps while omitting degenerate `< 2× width & < 1× height` specks).
    private func buildChannelPaths(
        coords: [CGPoint],
        unitSlopes: [Double],
        activeRuns: [SparklineActiveRun],
        startIndex: Int,
        axisY: CGFloat,
        direction: CGFloat,
        heightScale: CGFloat
    ) -> (fill: CGMutablePath, stroke: CGMutablePath) {
        let fillPath = CGMutablePath()
        let strokePath = CGMutablePath()
        guard coords.count >= 2,
              unitSlopes.count == coords.count,
              startIndex >= 0,
              startIndex < coords.count,
              !activeRuns.isEmpty else {
            return (fillPath, strokePath)
        }

        func splitCubic(
            _ p0: CGPoint, _ cp1: CGPoint, _ cp2: CGPoint, _ p1: CGPoint,
            at t: CGFloat, keepLeft: Bool
        ) -> (start: CGPoint, cp1: CGPoint, cp2: CGPoint, end: CGPoint) {
            func lerp(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            let p01 = lerp(p0, cp1), p12 = lerp(cp1, cp2), p23 = lerp(cp2, p1)
            let p012 = lerp(p01, p12), p123 = lerp(p12, p23), mid = lerp(p012, p123)
            return keepLeft ? (p0, p01, p012, mid) : (mid, p123, p23, p1)
        }

        func segmentControls(_ i: Int) -> (p0: CGPoint, cp1: CGPoint, cp2: CGPoint, p1: CGPoint) {
            let p0 = coords[i]
            let p1 = coords[i + 1]
            let dx = (p1.x - p0.x) / 3.0
            let dy0 = direction * CGFloat(unitSlopes[i] / 3.0) * heightScale
            let dy1 = direction * CGFloat(unitSlopes[i + 1] / 3.0) * heightScale
            return (p0, CGPoint(x: p0.x + dx, y: p0.y + dy0), CGPoint(x: p1.x - dx, y: p1.y - dy1), p1)
        }

        let lastIndex = coords.count - 1
        for run in activeRuns {
            let knotStart = max(startIndex, Int(floor(run.startPosition)))
            let knotEnd = min(lastIndex, Int(ceil(run.endPosition)))
            guard knotEnd > knotStart else { continue }

            // Closed fill polygon for this visible run (degenerate runs produce zero fill).
            fillPath.move(to: coords[knotStart])
            for i in knotStart..<knotEnd {
                let c = segmentControls(i)
                fillPath.addCurve(to: c.p1, control1: c.cp1, control2: c.cp2)
            }
            fillPath.addLine(to: CGPoint(x: coords[knotEnd].x, y: axisY))
            fillPath.addLine(to: CGPoint(x: coords[knotStart].x, y: axisY))
            fillPath.closeSubpath()

            // Continuous Bézier stroke trimmed cleanly at the run's exact [startPosition, endPosition] crossings.
            var startedRunStroke = false
            for i in knotStart..<knotEnd {
                let segStart = max(0.0, run.startPosition - Double(i))
                let segEnd = min(1.0, run.endPosition - Double(i))
                guard segEnd > segStart + 1e-6 else { continue }

                let c = segmentControls(i)
                let seg: (start: CGPoint, cp1: CGPoint, cp2: CGPoint, end: CGPoint)
                if segStart <= 1e-6 && segEnd >= 1.0 - 1e-6 {
                    seg = (c.p0, c.cp1, c.cp2, c.p1)
                } else if segStart <= 1e-6 {
                    seg = splitCubic(c.p0, c.cp1, c.cp2, c.p1, at: CGFloat(segEnd), keepLeft: true)
                } else if segEnd >= 1.0 - 1e-6 {
                    seg = splitCubic(c.p0, c.cp1, c.cp2, c.p1, at: CGFloat(segStart), keepLeft: false)
                } else {
                    let right = splitCubic(c.p0, c.cp1, c.cp2, c.p1, at: CGFloat(segStart), keepLeft: false)
                    let localEnd = (segEnd - segStart) / (1.0 - segStart)
                    seg = splitCubic(right.start, right.cp1, right.cp2, right.end, at: CGFloat(localEnd), keepLeft: true)
                }

                if !startedRunStroke {
                    strokePath.move(to: seg.start)
                    startedRunStroke = true
                }
                strokePath.addCurve(to: seg.end, control1: seg.cp1, control2: seg.cp2)
            }
        }
        return (fillPath, strokePath)
    }

    private func drawMirrorWaveFill(
        fillPath: CGMutablePath,
        axisY: CGFloat,
        outerY: CGFloat,
        color: NSColor,
        in ctx: CGContext
    ) {
        guard !fillPath.isEmpty else { return }

        let colors = [
            color.withAlphaComponent(0.0).cgColor,
            color.withAlphaComponent(Self.fillMaxAlpha).cgColor
        ]
        guard let verticalGradient = CGGradient(
            colorsSpace: Self.deviceRGB,
            colors: colors as CFArray,
            locations: [0.0, 1.0]
        ) else { return }

        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.clip()
        ctx.drawLinearGradient(
            verticalGradient,
            start: CGPoint(x: 0, y: axisY),
            end: CGPoint(x: 0, y: outerY),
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
        guard !path.isEmpty else { return }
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
    /// Shared trailing geometry so `layout()` icon placement and `draw(_:)` text truncation stay locked together.
    private static let copyIconSize: CGFloat = 12.0
    private static let copyIconTrailingInset: CGFloat = 5.0
    private static let copyIconLeadingGap: CGFloat = 5.0
    private static let trailingTextPadding: CGFloat = 6.0
    private static let reservedCopyTrailingWidth: CGFloat = copyIconTrailingInset + copyIconSize + copyIconLeadingGap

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
        copyIconView.frame = NSRect(
            x: bounds.width - Self.copyIconTrailingInset - Self.copyIconSize,
            y: (bounds.height - Self.copyIconSize) * 0.5,
            width: Self.copyIconSize,
            height: Self.copyIconSize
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

        let rightEdge = bounds.width - (canCopyIP ? Self.reservedCopyTrailingWidth : Self.trailingTextPadding)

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

/// Native NSMenu top header: compact, borderless dual-baseline mirror wave with interactive scrubbing inspection and monochrome SF Symbol IP copy.
final class MenuHeaderView: NSView {
    /// Effective vertical plot height for the dual-baseline sparkline (`36 pt` upload + `8 pt` center gap + `36 pt` download).
    static let sparklineCenterGap: CGFloat = WaveSparklineView.centerAxisGap
    static let sparklinePlotHeight: CGFloat = CGFloat(WaveSparklineScale.referencePlotHeight) + sparklineCenterGap
    /// Uniform 8 pt breathing rhythm between identity row, plot area, center gap, and top strip (`2 × 4 pt` horizontal pitch).
    private static let visualSectionGap: CGFloat = 8.0
    private static let sparklineViewVerticalGap: CGFloat = visualSectionGap - WaveSparklineView.plotVerticalInset
    private static let sparklineViewHeight: CGFloat = sparklinePlotHeight + WaveSparklineView.plotVerticalInset * 2.0
    private static let outerVerticalMargin: CGFloat = 3.0
    private static let identityRowY: CGFloat = outerVerticalMargin
    private static let identityRowHeight: CGFloat = 22.0
    private static let sparklineY: CGFloat = identityRowY + identityRowHeight + sparklineViewVerticalGap
    private static let topStripY: CGFloat = sparklineY + sparklineViewHeight + sparklineViewVerticalGap
    private static let topStripHeight: CGFloat = 16.0
    private static let textHorizontalInset: CGFloat = 14.0
    private static let identityRowHorizontalBleed: CGFloat = 6.0

    static let defaultSize = NSSize(width: 256, height: topStripY + topStripHeight + outerVerticalMargin)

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
        let contentWidth = max(120.0, bounds.width - Self.textHorizontalInset * 2.0)
        let sparklineInsetX = WaveSparklineView.plotHorizontalInset

        // 256x140 ergonomic vertical rhythm: 3 outer · 22 identity · 8 gap · 36 download · 8 gap · 36 upload · 8 gap · 16 topStrip · 3 outer.
        // 246x90 sparkline with uniform 5pt insets yields exact 236x80 plot area (4.0pt horizontal pitch across 60 points,
        // pixel-symmetric twin baselines at centerY +/- 4.25pt on 2x Retina) while keeping edge anchor dots and shadows unclipped.
        identityRow.frame = NSRect(
            x: Self.textHorizontalInset - Self.identityRowHorizontalBleed,
            y: Self.identityRowY,
            width: contentWidth + Self.identityRowHorizontalBleed * 2.0,
            height: Self.identityRowHeight
        )
        sparklineView.frame = NSRect(
            x: sparklineInsetX,
            y: Self.sparklineY,
            width: max(120.0, bounds.width - sparklineInsetX * 2.0),
            height: Self.sparklineViewHeight
        )
        topStrip.frame = NSRect(
            x: Self.textHorizontalInset,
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
