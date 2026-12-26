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
    /// serving as the derived threshold for trimming sub-noise-floor spline tails.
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
/// stroke/fill rendering and slot-snapped hover scrubbing.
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

/// Single source of truth for slot-snapped hover scrubbing:
/// snaps the vertical hairline, right-side dim boundary, anchor dots, and top readout to the exact nearest
/// recorded sample slot so displayed speeds and timestamps are always 100% genuine measured values with zero visual mismatch.
struct SparklineScrubSample: Equatable {
    /// Shared wave stroke width (`1.2 pt`), also serving as the geometric minimum visibility bound for degenerate isolated specks.
    static let waveLineWidth: CGFloat = 1.2

    let index: Int
    let x: CGFloat
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    let isUploadActive: Bool
    let isDownloadActive: Bool
    let uploadHeightPt: Double
    let downloadHeightPt: Double
    let dimsRightSide: Bool

    /// Maps a local horizontal cursor coordinate to the nearest discrete sample slot index in `[0, pointCount - 1]`.
    static func nearestIndex(
        forX localX: CGFloat,
        plotLeft: CGFloat,
        plotRight: CGFloat,
        pointCount: Int
    ) -> Int? {
        guard pointCount >= 2 else { return nil }
        let clampedX = min(plotRight, max(plotLeft, localX))
        let span = max(1.0, plotRight - plotLeft)
        let position = ((clampedX - plotLeft) * CGFloat(pointCount - 1)) / span
        return min(pointCount - 1, max(0, Int(position.rounded())))
    }

    /// Computes Fritsch-Carlson monotone cubic Hermite slopes for uniformly spaced values (`dx = 1`)
    /// starting at `startIndex` (leaving unrecorded left-padding slopes at `0`),
    /// guaranteeing zero overshoot across rendered Bézier segments.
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
        index: Int,
        plotLeft: CGFloat,
        plotRight: CGFloat,
        points: [SpeedHistoryPoint],
        uploadHeightsPt: [Double],
        uploadActiveRuns: [SparklineActiveRun],
        downloadHeightsPt: [Double],
        downloadActiveRuns: [SparklineActiveRun]
    ) -> SparklineScrubSample? {
        guard points.count >= 2, index >= 0, index < points.count else { return nil }
        let point = points[index]
        guard point.isRecorded else { return nil }

        let stepX = (plotRight - plotLeft) / CGFloat(points.count - 1)
        let x = plotLeft + CGFloat(index) * stepX
        let slotPos = Double(index)

        let upInVisibleRun = uploadActiveRuns.contains { $0.contains(position: slotPos) }
        let downInVisibleRun = downloadActiveRuns.contains { $0.contains(position: slotPos) }

        let upActive = upInVisibleRun && SpeedFormatter.isActiveRate(point.uploadBytesPerSec)
        let downActive = downInVisibleRun && SpeedFormatter.isActiveRate(point.downloadBytesPerSec)

        let upHeightPt = upActive
            ? (uploadHeightsPt.count == points.count ? uploadHeightsPt[index] : WaveSparklineScale.heightPt(forBytesPerSec: point.uploadBytesPerSec))
            : 0
        let downHeightPt = downActive
            ? (downloadHeightsPt.count == points.count ? downloadHeightsPt[index] : WaveSparklineScale.heightPt(forBytesPerSec: point.downloadBytesPerSec))
            : 0

        return SparklineScrubSample(
            index: index,
            x: x,
            uploadBytesPerSec: upActive ? point.uploadBytesPerSec : 0,
            downloadBytesPerSec: downActive ? point.downloadBytesPerSec : 0,
            isUploadActive: upActive,
            isDownloadActive: downActive,
            uploadHeightPt: upHeightPt,
            downloadHeightPt: downHeightPt,
            dimsRightSide: index < points.count - 1
        )
    }

    static func resolve(
        atX localX: CGFloat,
        plotLeft: CGFloat,
        plotRight: CGFloat,
        points: [SpeedHistoryPoint]
    ) -> SparklineScrubSample? {
        guard points.count >= 2,
              let firstRecordedIdx = points.firstIndex(where: \.isRecorded),
              let idx = nearestIndex(forX: localX, plotLeft: plotLeft, plotRight: plotRight, pointCount: points.count) else {
            return nil
        }
        let stepX = Double(max(1.0, plotRight - plotLeft)) / Double(points.count - 1)
        let upH = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.uploadBytesPerSec) : 0 }
        let upSlopes = computeMonotoneUnitSlopes(values: upH, startIndex: firstRecordedIdx)
        let upRuns = computeActiveRuns(heightsPt: upH, unitSlopes: upSlopes, startIndex: firstRecordedIdx, stepX: stepX)
        let downH = points.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
        let downSlopes = computeMonotoneUnitSlopes(values: downH, startIndex: firstRecordedIdx)
        let downRuns = computeActiveRuns(heightsPt: downH, unitSlopes: downSlopes, startIndex: firstRecordedIdx, stepX: stepX)
        return resolve(
            index: idx,
            plotLeft: plotLeft,
            plotRight: plotRight,
            points: points,
            uploadHeightsPt: upH,
            uploadActiveRuns: upRuns,
            downloadHeightsPt: downH,
            downloadActiveRuns: downRuns
        )
    }
}

/// Scrubbing payload emitted by `WaveSparklineView` when hovering across the sparkline.
struct SparklineScrubState: Equatable {
    let isRecorded: Bool
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    /// Elapsed seconds relative to the newest recorded point (`< 0` marks unrecorded left-padding slots).
    let elapsedSeconds: TimeInterval
    let isIdleWindow: Bool
}
