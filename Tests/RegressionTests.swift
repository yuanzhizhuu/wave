import Foundation
import Cocoa

private var passedCount = 0
private var failedMessages: [String] = []

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: StaticString = #fileID,
    line: UInt = #line
) {
    if condition() {
        passedCount += 1
    } else {
        failedMessages.append("[\(file):\(line)] \(message)")
    }
}

private func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    _ message: String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) {
    if actual == expected {
        passedCount += 1
    } else {
        let prefix = message.isEmpty ? "" : "\(message): "
        failedMessages.append("[\(file):\(line)] \(prefix)expected \(expected), got \(actual)")
    }
}

private func expectNear(
    _ actual: Double,
    _ expected: Double,
    tolerance: Double = 1e-6,
    _ message: String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) {
    if abs(actual - expected) <= tolerance {
        passedCount += 1
    } else {
        let prefix = message.isEmpty ? "" : "\(message): "
        failedMessages.append("[\(file):\(line)] \(prefix)expected \(expected) (±\(tolerance)), got \(actual)")
    }
}

private func pumpMainRunLoop(until condition: () -> Bool, timeout: TimeInterval = 2.0) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

// MARK: - Test Suites

private func testSpeedFormatter() {
    // Noise floor boundary (1024 B/s) — single source of truth shared by formatter, scale, arrows, and scrub dots
    expectEqual(SpeedFormatter.isActiveRate(0), false)
    expectEqual(SpeedFormatter.isActiveRate(1023.9), false)
    expectEqual(SpeedFormatter.isActiveRate(-5000), false)
    expectEqual(SpeedFormatter.isActiveRate(.nan), false)
    expectEqual(SpeedFormatter.isActiveRate(.infinity), false)
    expectEqual(SpeedFormatter.isActiveRate(-.infinity), false)
    expectEqual(SpeedFormatter.isActiveRate(1024), true)

    expectEqual(SpeedFormatter.formatRate(0, mode: .bytes, displayStyle: .standard), "0 KB/s")
    expectEqual(SpeedFormatter.formatRate(1023, mode: .bytes, displayStyle: .standard), "0 KB/s")
    expectEqual(SpeedFormatter.formatRate(1023, mode: .bits, displayStyle: .standard), "0 Kbps")
    expectEqual(SpeedFormatter.formatRate(1023, mode: .bytes, displayStyle: .compact), "0 K")
    expectEqual(SpeedFormatter.formatRate(1023, mode: .bits, displayStyle: .compact), "0 K")

    expectEqual(SpeedFormatter.formatRate(1024, mode: .bytes, displayStyle: .standard), "1.0 KB/s")
    expectEqual(SpeedFormatter.formatRate(1024, mode: .bits, displayStyle: .standard), "8.2 Kbps")
    expectEqual(SpeedFormatter.formatRate(1024, mode: .bytes, displayStyle: .compact), "1.0 K")
    expectEqual(SpeedFormatter.formatRate(1024, mode: .bits, displayStyle: .compact), "8.2 K")

    // Standard vs Compact rollover boundaries
    expectEqual(SpeedFormatter.formatRate(1023.0 * 1024.0, mode: .bytes, displayStyle: .standard), "1023 KB/s")
    expectEqual(SpeedFormatter.formatRate(1023.0 * 1024.0, mode: .bytes, displayStyle: .compact), "1.00 M")
    expectEqual(SpeedFormatter.formatRate(1024.0 * 1024.0, mode: .bytes, displayStyle: .standard), "1.00 MB/s")

    // High-speed conversion consistency
    expectEqual(SpeedFormatter.formatRate(125_000_000, mode: .bytes, displayStyle: .standard), "119 MB/s")
    expectEqual(SpeedFormatter.formatRate(125_000_000, mode: .bits, displayStyle: .standard), "1.00 Gbps")
    expectEqual(SpeedFormatter.formatRate(125_000_000, mode: .bytes, displayStyle: .compact), "119 M")
    expectEqual(SpeedFormatter.formatRate(125_000_000, mode: .bits, displayStyle: .compact), "1.00 G")

    // Non-finite, negative, and extreme overflow inputs must never crash
    expectEqual(SpeedFormatter.formatRate(.nan, mode: .bytes, displayStyle: .standard), "0 KB/s")
    expectEqual(SpeedFormatter.formatRate(.infinity, mode: .bits, displayStyle: .standard), "0 Kbps")
    expectEqual(SpeedFormatter.formatRate(-.infinity, mode: .bytes, displayStyle: .compact), "0 K")
    expectEqual(SpeedFormatter.formatRate(-5000, mode: .bytes, displayStyle: .standard), "0 KB/s")
    expect(SpeedFormatter.formatRate(1e30, mode: .bytes, displayStyle: .standard).hasSuffix(" GB/s"), "extreme value should clamp cleanly to GB/s")
    expect(SpeedFormatter.formatRate(1e30, mode: .bits, displayStyle: .standard).hasSuffix(" Gbps"), "extreme value should clamp cleanly to Gbps")
}

private func testSpeedHistoryBuffer() {
    var buffer = SpeedHistoryBuffer(capacity: 60)
    let initial = buffer.chronologicalPoints()
    expectEqual(initial.count, 60)
    expect(initial.allSatisfy { !$0.isRecorded }, "initial points should be unrecorded")

    // Partial fill should be right-aligned with unrecorded left padding
    buffer.append(upload: -50, download: 2048, timestamp: 10)
    let afterOne = buffer.chronologicalPoints()
    expect(afterOne.prefix(59).allSatisfy { !$0.isRecorded }, "left padding should remain unrecorded")
    expectEqual(afterOne[59].isRecorded, true)
    expectEqual(afterOne[59].uploadBytesPerSec, 0, "negative upload should clamp to 0")
    expectEqual(afterOne[59].downloadBytesPerSec, 2048)

    // Overflow ring buffer with 125 total appends -> retains 66..125 in chronological order
    buffer.clear()
    for i in 1...125 {
        buffer.append(upload: Double(i * 10), download: Double(i * 100), timestamp: Double(i))
    }
    let full = buffer.chronologicalPoints()
    expectEqual(full.count, 60)
    expect(full.allSatisfy { $0.isRecorded }, "full buffer should have 60 recorded points")
    expectEqual(full.first?.timestamp, 66)
    expectEqual(full.first?.downloadBytesPerSec, 6600)
    expectEqual(full.last?.timestamp, 125)
    expectEqual(full.last?.downloadBytesPerSec, 12500)

    // Clear resets everything
    buffer.clear()
    let cleared = buffer.chronologicalPoints()
    expect(cleared.allSatisfy { !$0.isRecorded && $0.uploadBytesPerSec == 0 && $0.downloadBytesPerSec == 0 }, "clear should zero all slots")
}

private func testWaveSparklineScale() {
    expectEqual(MenuHeaderView.sparklineCenterGap, 8.0, "dual-baseline center gap")
    expectEqual(MenuHeaderView.sparklinePlotHeight, 80.0, "dual-baseline mirror plot height (36 + 8 + 36)")
    expectEqual(MenuHeaderView.defaultSize, NSSize(width: 256, height: 140), "header default size")
    expectEqual(WaveSparklineScale.referenceHalfHeight, 36.0, "single-channel reference half-height")
    expectEqual(WaveSparklineScale.referencePlotHeight, 72.0, "combined dual-channel reference wave height")

    let kb = 1024.0
    let mb = 1024.0 * kb
    let checkpoints: [(bytesPerSec: Double, expectedPt: Double, label: String)] = [
        (1.0 * kb, 0.371573, "1 KB/s"),
        (100.0 * kb, 9.348363, "100 KB/s"),
        (1.0 * mb, 18.083927, "1 MB/s"),
        (10.0 * mb, 27.026635, "10 MB/s"),
        (100.0 * mb, 36.0, "100 MB/s"),
        (120.0 * mb, 36.0, "120 MB/s")
    ]

    for (bytesPerSec, expectedPt, label) in checkpoints {
        expectNear(
            WaveSparklineScale.heightPt(forBytesPerSec: bytesPerSec),
            expectedPt,
            tolerance: 1e-6,
            "checkpoint \(label)"
        )
        expectNear(
            Double(WaveSparklineScale.normalizedHeight(forBytesPerSec: bytesPerSec)),
            expectedPt / WaveSparklineScale.referenceHalfHeight,
            tolerance: 1e-6,
            "normalized \(label)"
        )
    }

    // Invalid and sub-noise-floor inputs return 0
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: 0), 0)
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: 1023.9), 0)
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: -100), 0)
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: .nan), 0)
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: .infinity), 0)
    expectEqual(WaveSparklineScale.heightPt(forBytesPerSec: -.infinity), 0)
    expectEqual(WaveSparklineScale.normalizedHeight(forBytesPerSec: 1023.9), 0)

    // Monotonicity from 1 KB/s up to 1 GB/s and hard ceiling at 36 pt half-height
    var prevHeight = 0.0
    var speedKB = 1.0
    while speedKB <= 1_048_576.0 {
        let h = WaveSparklineScale.heightPt(forBytesPerSec: speedKB * kb)
        expect(h >= prevHeight, "scale must be monotonic at \(speedKB) KB/s")
        expect(h <= WaveSparklineScale.referenceHalfHeight, "height must stay within half-height ceiling")
        prevHeight = h
        speedKB *= 1.35
    }
    expectNear(WaveSparklineScale.minActiveHeightPt, 0.371573, tolerance: 1e-6, "minActiveHeightPt must match 1 KB/s floor")
}

private func testSparklineScrubSample() {
    let plotLeft: CGFloat = 5.0
    let plotRight: CGFloat = 241.0 // 59 intervals * 4 pt pitch

    // Build 60 points: unrecorded left padding at index 0, low-speed download tail (2 KB/s) at 29,
    // 0/0 slot at 30, steep cliff at 31, >100 MB/s plateau at 40..41, and exact 1 KB/s boundary at 59.
    var points = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: i == 0 ? 0 : Double(i))
    }
    points[29] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 2_048, timestamp: 29)
    points[30] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 30)
    points[31] = SpeedHistoryPoint(uploadBytesPerSec: 500_000, downloadBytesPerSec: 50_000_000, timestamp: 31)
    points[40] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 200_000_000, timestamp: 40)
    points[41] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 260_000_000, timestamp: 41)
    points[58] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 0, timestamp: 58)
    points[59] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 1_023.9, timestamp: 59)

    let slot30X = plotLeft + 30.0 * 4.0 // 125.0 pt
    let slot31X = plotLeft + 31.0 * 4.0 // 129.0 pt

    // 1. Sub-pixel / small cursor movements within the same 4 pt slot snap to the exact slot center
    //    and report stable, genuine measured values with zero interpolation jitter.
    let tailX = slot30X - 1.2 // within [-2 pt, +2 pt) of slot 30
    let tailSample = SparklineScrubSample.resolve(atX: tailX, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(tailSample?.index, 30, "cursor within half-pitch of slot 30 must snap to slot 30")
    expectEqual(tailSample?.x, slot30X, "snapped x must align to exact slot center")
    expectEqual(tailSample?.isUploadActive, false)
    expectEqual(tailSample?.isDownloadActive, false, "zero slot must keep idle gray dot")
    expectEqual(tailSample?.downloadBytesPerSec, 0)
    expectEqual(tailSample?.downloadHeightPt, 0)
    expectEqual(tailSample?.dimsRightSide, true)

    // 2. Across the entire steep cliff [30, 31], every sub-pixel probe resolves strictly to slot 30 or slot 31
    //    (zero synthetic intermediate speeds, 100% locked dot & readout).
    for step in 0...20 {
        let probeX = slot30X + CGFloat(step) * 0.2
        let s = SparklineScrubSample.resolve(atX: probeX, plotLeft: plotLeft, plotRight: plotRight, points: points)!
        let expectedIdx = (step < 10) ? 30 : 31
        let expectedX = (expectedIdx == 30) ? slot30X : slot31X
        expectEqual(s.index, expectedIdx, "probe at x=\(probeX) must snap to nearest slot")
        expectEqual(s.x, expectedX, "snapped hairline x must match slot center")
        expectEqual(s.uploadBytesPerSec, points[expectedIdx].uploadBytesPerSec, "must show exact raw upload sample")
        expectEqual(s.downloadBytesPerSec, points[expectedIdx].downloadBytesPerSec, "must show exact raw download sample")
        expectEqual(s.isUploadActive, SpeedFormatter.isActiveRate(s.uploadBytesPerSec), "upload dot and readout must never disagree")
        expectEqual(s.isDownloadActive, SpeedFormatter.isActiveRate(s.downloadBytesPerSec), "download dot and readout must never disagree")
        if !s.isDownloadActive {
            expectEqual(s.downloadHeightPt, 0, "idle dot must sit cleanly on baseline")
            expectEqual(SpeedFormatter.formatRate(s.downloadBytesPerSec), "0 KB/s")
        } else {
            expectNear(
                s.downloadHeightPt,
                WaveSparklineScale.heightPt(forBytesPerSec: points[expectedIdx].downloadBytesPerSec),
                tolerance: 1e-9,
                "active dot must sit on exact slot height"
            )
            expectEqual(SpeedFormatter.formatRate(s.downloadBytesPerSec) != "0 KB/s", true, "active dot must never display 0 KB/s")
        }
    }

    // 3. Exact >100 MB/s plateau preservation with zero mid-segment interpolation
    let slot40X = plotLeft + 40.0 * 4.0
    let p40 = SparklineScrubSample.resolve(atX: slot40X, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(p40?.index, 40)
    expectEqual(p40?.downloadBytesPerSec, 200_000_000, "exact >100 MB/s slot value must be preserved")
    let p40Near = SparklineScrubSample.resolve(atX: slot40X + 1.5, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(p40Near?.index, 40, "small nudge right of slot 40 must stay locked on slot 40")
    expectEqual(p40Near?.downloadBytesPerSec, 200_000_000, "small nudge must not fabricate interpolated speed")
    let p41Near = SparklineScrubSample.resolve(atX: slot40X + 2.5, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(p41Near?.index, 41, "crossing midpoint must snap cleanly to slot 41")
    expectEqual(p41Near?.downloadBytesPerSec, 260_000_000, "slot 41 must preserve exact raw speed")

    // 4. Unrecorded left-padding returns nil
    expectEqual(
        SparklineScrubSample.resolve(atX: plotLeft, plotLeft: plotLeft, plotRight: plotRight, points: points),
        nil,
        "unrecorded slot must not render scrub overlay"
    )

    // 5. Rightmost boundary (slot 59): exact 1 KB/s active vs 1023.9 B/s idle, and omits right-side dim mask
    let latest = SparklineScrubSample.resolve(atX: plotRight, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(latest?.index, 59)
    expectEqual(latest?.x, plotRight)
    expectEqual(latest?.isUploadActive, true)
    expectEqual(latest?.isDownloadActive, false)
    expectEqual(latest?.uploadBytesPerSec, 1_024)
    expectEqual(latest?.downloadBytesPerSec, 0)
    expectEqual(latest?.dimsRightSide, false, "rightmost edge should not dim right side")

    // 6. Partially filled history: unrecorded slots return nil, while recorded slots snap to exact measured values
    var singlePointHistory = (0..<60).map { _ in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0)
    }
    singlePointHistory[59] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 10 * 1024 * 1024, timestamp: 100)
    expectEqual(
        SparklineScrubSample.resolve(atX: plotRight - 2.5, plotLeft: plotLeft, plotRight: plotRight, points: singlePointHistory),
        nil,
        "slot 58 (unrecorded) must be treated as no data"
    )
    let singleExact = SparklineScrubSample.resolve(atX: plotRight, plotLeft: plotLeft, plotRight: plotRight, points: singlePointHistory)
    expectEqual(singleExact?.isDownloadActive, false, "single recorded sample cannot form a curve segment and stays on clean baselines")
    expectEqual(singleExact?.downloadBytesPerSec, 0)

    var partialHistory = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: i < 30 ? 0 : Double(i))
    }
    partialHistory[30] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 10 * 1024 * 1024, timestamp: 30)
    partialHistory[31] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 5 * 1024 * 1024, timestamp: 31)
    expectEqual(
        SparklineScrubSample.resolve(atX: slot30X - 2.5, plotLeft: plotLeft, plotRight: plotRight, points: partialHistory),
        nil,
        "unrecorded slot 29 must return nil"
    )
    let partialStart = SparklineScrubSample.resolve(atX: slot30X - 1.0, plotLeft: plotLeft, plotRight: plotRight, points: partialHistory)
    expectEqual(partialStart?.index, 30, "within half-pitch of first recorded slot should snap cleanly to slot 30")
    expectEqual(partialStart?.x, slot30X)
    expectEqual(partialStart?.downloadBytesPerSec, 10 * 1024 * 1024)
    let partialNext = SparklineScrubSample.resolve(atX: slot30X + 2.5, plotLeft: plotLeft, plotRight: plotRight, points: partialHistory)
    expectEqual(partialNext?.index, 31)
    expectEqual(partialNext?.downloadBytesPerSec, 5 * 1024 * 1024)

    // 7. Stroke active ranges trim sub-1 KB/s valleys cleanly while slot-snapped hover matches exact slot activity
    var singleZeroValley = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: Double(i + 1))
    }
    singleZeroValley[29] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 2_048, timestamp: 30)
    singleZeroValley[30] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 31)
    singleZeroValley[31] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 2_048, timestamp: 32)
    let valleyHeights = singleZeroValley.map { WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) }
    let valleySlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: valleyHeights)

    let leftRange = SparklineScrubSample.activeStrokeRange(
        h0: valleyHeights[29], h1: valleyHeights[30],
        m0: valleySlopes[29], m1: valleySlopes[30]
    )
    let rightRange = SparklineScrubSample.activeStrokeRange(
        h0: valleyHeights[30], h1: valleyHeights[31],
        m0: valleySlopes[30], m1: valleySlopes[31]
    )
    expect(leftRange != nil && leftRange!.start == 0.0 && leftRange!.end > 0.3 && leftRange!.end < 0.7,
           "descending low-speed ramp into 0 must trim sub-1 KB/s tail cleanly")
    expect(rightRange != nil && rightRange!.end == 1.0 && rightRange!.start > 0.3 && rightRange!.start < 0.7,
           "ascending low-speed ramp out of 0 must trim sub-1 KB/s tail cleanly")

    let valley29 = SparklineScrubSample.resolve(atX: plotLeft + 29.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: singleZeroValley)!
    let valley30 = SparklineScrubSample.resolve(atX: plotLeft + 30.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: singleZeroValley)!
    let valley31 = SparklineScrubSample.resolve(atX: plotLeft + 31.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: singleZeroValley)!
    expectEqual(valley29.isDownloadActive, true)
    expectEqual(valley29.downloadBytesPerSec, 2_048)
    expectEqual(valley30.isDownloadActive, false, "0-speed valley slot must stay idle gray dot")
    expectEqual(valley30.downloadBytesPerSec, 0)
    expectEqual(valley31.isDownloadActive, true)
    expectEqual(valley31.downloadBytesPerSec, 2_048)

    // 8. Monotone slopes ignore unrecorded left-padding slots so first recorded segment keeps true boundary tangent
    let partialHeights = partialHistory.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
    let paddedSlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: partialHeights, startIndex: 30)
    let trimmedSlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: Array(partialHeights[30...]))
    expect(paddedSlopes.prefix(30).allSatisfy { $0 == 0 }, "unrecorded left-padding slots must have zero slope")
    expect(paddedSlopes[30] < 0, "descending first recorded sample must keep negative boundary slope instead of flattening to 0")
    for offset in 0..<trimmedSlopes.count {
        expectNear(paddedSlopes[30 + offset], trimmedSlopes[offset], tolerance: 1e-9, "recorded slope at \(30 + offset) must match trimmed slice")
    }
    let singlePointHeights = singlePointHistory.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
    let singlePointSlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: singlePointHeights, startIndex: 59)
    expect(singlePointSlopes.allSatisfy { $0 == 0 }, "single recorded sample must produce all-zero slopes")

    // 9. Minimum recognizable geometry (span >= 2 × waveLineWidth [2.4 pt] OR peakHeight >= 1 × waveLineWidth [1.2 pt])
    var speckHistory = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: Double(i + 1))
    }
    speckHistory[10] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 0, timestamp: 11) // 0.00 pt wide, 0.37 pt tall -> hidden
    speckHistory[20] = SpeedHistoryPoint(uploadBytesPerSec: 1_228, downloadBytesPerSec: 0, timestamp: 21) // ~2.02 pt wide (< 2.4), 0.44 pt tall (< 1.2) -> hidden
    speckHistory[30] = SpeedHistoryPoint(uploadBytesPerSec: 1_536, downloadBytesPerSec: 0, timestamp: 31) // ~3.01 pt wide (>= 2.4), 0.55 pt tall -> visible
    speckHistory[40] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 0, timestamp: 41) // sustained 2-tick 1 KB/s (>= 4 pt wide) -> visible
    speckHistory[41] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 0, timestamp: 42)
    let speckHeights = speckHistory.map { WaveSparklineScale.heightPt(forBytesPerSec: $0.uploadBytesPerSec) }
    let speckSlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: speckHeights, startIndex: 0)
    let speckRuns = SparklineScrubSample.computeActiveRuns(
        heightsPt: speckHeights,
        unitSlopes: speckSlopes,
        startIndex: 0,
        stepX: 4.0
    )
    expectEqual(speckRuns.count, 2, "isolated >= 2.4 pt wide wave and sustained 2-tick low-speed run should survive filter")
    let speck10 = SparklineScrubSample.resolve(atX: plotLeft + 10.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: speckHistory)
    expectEqual(speck10?.isUploadActive, false, "isolated 1.00 KB/s speck must stay idle on hover")
    expectEqual(speck10?.uploadBytesPerSec, 0)
    let speck20 = SparklineScrubSample.resolve(atX: plotLeft + 20.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: speckHistory)
    expectEqual(speck20?.isUploadActive, false, "isolated 1.20 KB/s flat pill (< 2.4 pt wide & < 1.2 pt tall) must stay idle on hover")
    expectEqual(speck20?.uploadBytesPerSec, 0)
    let visible30 = SparklineScrubSample.resolve(atX: plotLeft + 30.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: speckHistory)
    expectEqual(visible30?.isUploadActive, true, "isolated 1.50 KB/s wave (>= 2.4 pt wide) must stay active")
    expectNear(visible30?.uploadBytesPerSec ?? 0, 1_536, tolerance: 1e-3)
    let sustained40 = SparklineScrubSample.resolve(atX: plotLeft + 40.0 * 4.0, plotLeft: plotLeft, plotRight: plotRight, points: speckHistory)
    expectEqual(sustained40?.isUploadActive, true, "sustained low-speed flat line (>= 2.4 pt wide) must stay active")
    expectNear(sustained40?.uploadBytesPerSec ?? 0, 1_024, tolerance: 1e-3)

    // Single recorded sample (0 or 1 sample total) produces no active runs (stays on clean baselines without floating dot);
    // once a 2nd recorded sample arrives, a narrow tall boundary spike (peak >= 1.2 pt) renders immediately even at tight pitch.
    let singleRuns = SparklineScrubSample.computeActiveRuns(
        heightsPt: singlePointHeights,
        unitSlopes: singlePointSlopes,
        startIndex: 59,
        stepX: 4.0
    )
    expectEqual(singleRuns.count, 0, "single recorded sample must not draw a floating isolated dot")

    var twoPointCliff = (0..<60).map { _ in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0)
    }
    twoPointCliff[58] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 59)
    twoPointCliff[59] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 4_096, timestamp: 60) // height = 1.32 pt >= 1.2 pt
    let cliffH = twoPointCliff.map { $0.isRecorded ? WaveSparklineScale.heightPt(forBytesPerSec: $0.downloadBytesPerSec) : 0 }
    let cliffSlopes = SparklineScrubSample.computeMonotoneUnitSlopes(values: cliffH, startIndex: 58)
    let narrowTallRuns = SparklineScrubSample.computeActiveRuns(
        heightsPt: cliffH,
        unitSlopes: cliffSlopes,
        startIndex: 58,
        stepX: 1.0 // artificially tight pitch (< 2.4 pt horizontal span), height 1.32 pt >= 1.2 pt must still keep it visible
    )
    expectEqual(narrowTallRuns.count, 1, "narrow tall spike (height >= 1.2 pt) must remain visible regardless of narrow horizontal span")
}

private func testNetworkMonitorSampling() {
    let monitor = NetworkMonitor()
    let wifi = PhysicalInterfaceInfo(bsdName: "en0", displayName: "Wi-Fi", isWiFi: true)
    let ethernet = PhysicalInterfaceInfo(bsdName: "en5", displayName: "USB Ethernet", isWiFi: false)
    monitor.configureInterfacesForTesting(
        [wifi, ethernet],
        connected: ["en0", "en5"],
        ipv4: ["en0": "192.168.1.10", "en5": "192.168.1.20"]
    )

    let t0 = ContinuousClock().now

    // 1. Kernel read failure before baseline -> readFailed
    let preFail = monitor.evaluateSample(currentCounters: nil, at: t0, expectedInterval: 1.0)
    expectEqual(preFail, .readFailed, "nil counters should return readFailed")

    // 2. First valid snapshot establishes baseline without producing a synthetic 0 speed sample
    let baseResult = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 1_000, outBytes: 500),
            "en5": .init(inBytes: 2_000, outBytes: 1_000)
        ],
        at: t0,
        expectedInterval: 1.0
    )
    if case .baselineEstablished(let info) = baseResult {
        expectEqual(info.isOffline, false)
        expectEqual(info.bsdName, "en0")
    } else {
        expect(false, "expected baselineEstablished, got \(baseResult)")
    }

    // 3. Normal 1s tick computes exact combined delta and picks dominant physical interface
    let t1 = t0.advanced(by: .seconds(1))
    let sample1 = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 11_000, outBytes: 2_500),   // +10_000 in, +2_000 out
            "en5": .init(inBytes: 52_000, outBytes: 6_000)    // +50_000 in, +5_000 out (dominant)
        ],
        at: t1,
        expectedInterval: 1.0
    )
    if case .sample(let s) = sample1 {
        expectNear(s.downloadBytesPerSec, 60_000, tolerance: 1e-3, "combined download")
        expectNear(s.uploadBytesPerSec, 7_000, tolerance: 1e-3, "combined upload")
        expectEqual(s.networkInfo.bsdName, "en5", "dominant interface should become en5")
        expectEqual(s.networkInfo.localIPv4, "192.168.1.20")
    } else {
        expect(false, "expected valid sample, got \(sample1)")
    }

    // 4. Abnormally short dt (<= 0.05s) returns intervalTooShort and preserves baseline
    let tShort = t1.advanced(by: .milliseconds(30))
    let shortResult = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 12_000, outBytes: 2_500),
            "en5": .init(inBytes: 53_000, outBytes: 6_000)
        ],
        at: tShort,
        expectedInterval: 1.0
    )
    expectEqual(shortResult, .intervalTooShort, "30ms tick should return intervalTooShort")

    // Next normal tick at t1 + 1s should still measure from t1 accurately
    let t2 = t1.advanced(by: .seconds(1))
    let sampleAfterShort = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 21_000, outBytes: 2_500),   // +10_000 from t1
            "en5": .init(inBytes: 52_000, outBytes: 6_000)    // +0 from t1
        ],
        at: t2,
        expectedInterval: 1.0
    )
    if case .sample(let s) = sampleAfterShort {
        expectNear(s.downloadBytesPerSec, 10_000, tolerance: 1e-3, "baseline preserved across short tick")
        expectEqual(s.networkInfo.bsdName, "en0")
    } else {
        expect(false, "expected sample after short tick, got \(sampleAfterShort)")
    }

    // 5. Transient kernel read failure preserves baseline for recovery
    let fail1 = monitor.evaluateSample(currentCounters: nil, at: t2.advanced(by: .seconds(1)), expectedInterval: 1.0)
    expectEqual(fail1, .readFailed)
    let t4 = t2.advanced(by: .seconds(2))
    let recovery = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 41_000, outBytes: 6_500),   // +20_000 in, +4_000 out over 2s
            "en5": .init(inBytes: 52_000, outBytes: 6_000)
        ],
        at: t4,
        expectedInterval: 1.0
    )
    if case .sample(let s) = recovery {
        expectNear(s.downloadBytesPerSec, 10_000, tolerance: 1e-3, "recovered download rate over 2s")
        expectNear(s.uploadBytesPerSec, 2_000, tolerance: 1e-3, "recovered upload rate over 2s")
    } else {
        expect(false, "expected sample after transient failure, got \(recovery)")
    }

    // 6. Severe time gap (dt > maxValidDt) returns timeGapExceeded and re-anchors baseline
    let tGap = t4.advanced(by: .seconds(20))
    let gapResult = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 500_000, outBytes: 100_000),
            "en5": .init(inBytes: 52_000, outBytes: 6_000)
        ],
        at: tGap,
        expectedInterval: 1.0
    )
    if case .timeGapExceeded = gapResult {
        passedCount += 1
    } else {
        expect(false, "expected timeGapExceeded, got \(gapResult)")
    }

    // Next 1s tick after gap uses the new anchor and does not produce a spike
    let tAfterGap = tGap.advanced(by: .seconds(1))
    let sampleAfterGap = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 504_000, outBytes: 101_000),
            "en5": .init(inBytes: 52_000, outBytes: 6_000)
        ],
        at: tAfterGap,
        expectedInterval: 1.0
    )
    if case .sample(let s) = sampleAfterGap {
        expectNear(s.downloadBytesPerSec, 4_000, tolerance: 1e-3, "post-gap download")
        expectNear(s.uploadBytesPerSec, 1_000, tolerance: 1e-3, "post-gap upload")
    } else {
        expect(false, "expected valid sample after gap, got \(sampleAfterGap)")
    }

    // 7. Counter decrease (driver reset / wrap) clamps cleanly to 0 without underflow
    let tReset = tAfterGap.advanced(by: .seconds(1))
    let counterResetSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 100, outBytes: 50),
            "en5": .init(inBytes: 52_000, outBytes: 6_000)
        ],
        at: tReset,
        expectedInterval: 1.0
    )
    if case .sample(let s) = counterResetSample {
        expectEqual(s.downloadBytesPerSec, 0)
        expectEqual(s.uploadBytesPerSec, 0)
    } else {
        expect(false, "expected 0 sample on counter decrease, got \(counterResetSample)")
    }

    // 8. Manual interface filter isolates single interface
    let tFilter = tReset.advanced(by: .seconds(1))
    let filteredSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 90_100, outBytes: 50),
            "en5": .init(inBytes: 60_000, outBytes: 8_000)
        ],
        at: tFilter,
        expectedInterval: 1.0,
        onlyInterfaceBSDName: "en5"
    )
    if case .sample(let s) = filteredSample {
        expectNear(s.downloadBytesPerSec, 8_000, tolerance: 1e-3, "manual en5 download")
        expectNear(s.uploadBytesPerSec, 2_000, tolerance: 1e-3, "manual en5 upload")
        expectEqual(s.networkInfo.bsdName, "en5")
    } else {
        expect(false, "expected filtered sample, got \(filteredSample)")
    }

    // 9. Explicit resetBaseline forces next snapshot to baselineEstablished
    monitor.resetBaseline()
    let postReset = monitor.evaluateSample(
        currentCounters: ["en0": .init(inBytes: 95_000, outBytes: 100)],
        at: tFilter.advanced(by: .seconds(1)),
        expectedInterval: 1.0
    )
    if case .baselineEstablished = postReset {
        passedCount += 1
    } else {
        expect(false, "expected baselineEstablished after resetBaseline, got \(postReset)")
    }

    // 10. Natural BSD sorting (en0, en1, en2, en4, en10) within connected and disconnected groups
    let unsorted = [
        PhysicalInterfaceInfo(bsdName: "en10", displayName: "USB Dock", isWiFi: false),
        PhysicalInterfaceInfo(bsdName: "en2", displayName: "Ethernet Adapter", isWiFi: false),
        PhysicalInterfaceInfo(bsdName: "en1", displayName: "Thunderbolt 1", isWiFi: false),
        PhysicalInterfaceInfo(bsdName: "en5", displayName: "USB Ethernet", isWiFi: false),
        PhysicalInterfaceInfo(bsdName: "en0", displayName: "Wi-Fi", isWiFi: true),
        PhysicalInterfaceInfo(bsdName: "en4", displayName: "Thunderbolt 2", isWiFi: false)
    ]
    monitor.configureInterfacesForTesting(
        unsorted,
        connected: ["en5", "en0"],
        ipv4: ["en0": "192.168.1.10", "en5": "192.168.1.20"],
        primaryBSDName: "en5"
    )
    let orderedBSDs = monitor.currentInterfaceStatuses().map(\.info.bsdName)
    expectEqual(orderedBSDs, ["en0", "en5", "en1", "en2", "en4", "en10"], "interfaces must be naturally sorted within connected/disconnected groups")

    // 11. Idle Auto mode respects macOS PrimaryInterface (en5 over en0), and sub-noise-floor chatter does not hijack it
    let idlePrimary = monitor.activeNetworkInfo()
    expectEqual(idlePrimary.bsdName, "en5", "idle Auto mode should prefer macOS PrimaryInterface")
    expectEqual(idlePrimary.localIPv4, "192.168.1.20")

    let tP0 = tFilter.advanced(by: .seconds(5))
    _ = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 1_000, outBytes: 1_000),
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tP0,
        expectedInterval: 1.0
    )
    let subFloorSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 1_200, outBytes: 1_060), // 260 B/s (< 1 KB/s noise floor)
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tP0.advanced(by: .seconds(1)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = subFloorSample {
        expectEqual(s.networkInfo.bsdName, "en5", "sub-1 KB/s chatter on Wi-Fi must not hijack PrimaryInterface")
    } else {
        expect(false, "expected sample on sub-noise-floor tick, got \(subFloorSample)")
    }

    // 11b. Split bidirectional chatter (600 B/s in + 600 B/s out = 1,200 B/s combined, but each direction < 1 KB/s)
    //      must not switch active interface while keeping full aggregate throughput intact.
    let splitSubFloorSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 1_800, outBytes: 1_660), // +600 B/s in, +600 B/s out
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tP0.advanced(by: .seconds(2)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = splitSubFloorSample {
        expectEqual(s.networkInfo.bsdName, "en5", "bidirectional sub-1 KB/s chatter must not hijack PrimaryInterface")
        expectNear(s.downloadBytesPerSec, 600, tolerance: 1e-6, "aggregate download must still include sub-floor bytes")
        expectNear(s.uploadBytesPerSec, 600, tolerance: 1e-6, "aggregate upload must still include sub-floor bytes")
    } else {
        expect(false, "expected sample on split sub-noise-floor tick, got \(splitSubFloorSample)")
    }

    let realTrafficSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 3_800, outBytes: 1_660), // +2,000 B/s in (>= 1 KB/s)
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tP0.advanced(by: .seconds(3)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = realTrafficSample {
        expectEqual(s.networkInfo.bsdName, "en0", "real traffic >= 1 KB/s should switch active interface")
    } else {
        expect(false, "expected sample on real traffic tick, got \(realTrafficSample)")
    }

    // 11c. Interface with one active direction (1,100 B/s down) beats higher-combined sub-floor chatter (600 + 600 B/s),
    //      while total throughput still aggregates both physical interfaces.
    let singleDirectionWinsSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 4_400, outBytes: 2_260), // +600 B/s in, +600 B/s out (combined 1,200 B/s, neither >= 1 KB/s)
            "en5": .init(inBytes: 3_100, outBytes: 2_000)  // +1,100 B/s in, +0 B/s out (active download)
        ],
        at: tP0.advanced(by: .seconds(4)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = singleDirectionWinsSample {
        expectEqual(s.networkInfo.bsdName, "en5", "interface with >= 1 KB/s in one direction must beat split sub-floor chatter")
        expectNear(s.downloadBytesPerSec, 1_700, tolerance: 1e-6, "aggregate download must sum all physical interfaces")
        expectNear(s.uploadBytesPerSec, 600, tolerance: 1e-6, "aggregate upload must sum all physical interfaces")
    } else {
        expect(false, "expected sample on competing-interface tick, got \(singleDirectionWinsSample)")
    }

    // 12. Non-physical PrimaryInterface (e.g., VPN utun4) safely falls back to physical IPv4 interface
    monitor.configureInterfacesForTesting(
        [wifi, ethernet],
        connected: ["en0", "en5"],
        ipv4: ["en0": "192.168.1.10", "en5": "192.168.1.20"],
        primaryBSDName: "utun4"
    )
    expectEqual(monitor.activeNetworkInfo().bsdName, "en0", "non-physical VPN PrimaryInterface must fall back to physical interface")

    // 13. SCDynamicStore rescan trigger detects new hardware, unplugged interfaces, and hot-swapped if_index changes
    let known: Set<String> = ["en0", "en5"]
    let cachedIndex: [String: UInt32] = ["en0": 4, "en5": 12]
    expectEqual(
        NetworkMonitor.shouldRescanInterfacesForDynamicStoreKeys(
            ["State:/Network/Interface/en5/IPv4"],
            knownBSDNames: known,
            cachedNameToIndex: cachedIndex,
            liveIndexLookup: { $0 == "en5" ? 12 : 4 }
        ),
        false,
        "known interface with unchanged kernel index should not force rescan"
    )
    expectEqual(
        NetworkMonitor.shouldRescanInterfacesForDynamicStoreKeys(
            ["State:/Network/Interface/en5/IPv4"],
            knownBSDNames: known,
            cachedNameToIndex: cachedIndex,
            liveIndexLookup: { $0 == "en5" ? 13 : 4 }
        ),
        true,
        "hot-swapped interface reusing en5 with new kernel index must trigger rescan"
    )
    expectEqual(
        NetworkMonitor.shouldRescanInterfacesForDynamicStoreKeys(
            ["State:/Network/Interface/en5/IPv4"],
            knownBSDNames: known,
            cachedNameToIndex: cachedIndex,
            liveIndexLookup: { $0 == "en5" ? 0 : 4 }
        ),
        true,
        "unplugged interface whose kernel index disappeared must trigger rescan"
    )
    expectEqual(
        NetworkMonitor.shouldRescanInterfacesForDynamicStoreKeys(
            ["State:/Network/Interface/en6/IPv4"],
            knownBSDNames: known,
            cachedNameToIndex: cachedIndex,
            liveIndexLookup: { _ in 15 }
        ),
        true,
        "newly attached physical interface must trigger rescan"
    )
    expectEqual(
        NetworkMonitor.shouldRescanInterfacesForDynamicStoreKeys(
            ["State:/Network/Interface/utun4/IPv4", "State:/Network/Interface/bridge0/IPv4", "State:/Network/Global/IPv4"],
            knownBSDNames: known,
            cachedNameToIndex: cachedIndex,
            liveIndexLookup: { _ in 99 }
        ),
        false,
        "virtual interfaces and global keys must not trigger hardware rescan"
    )

    // 14. VPN PrimaryInterface falls back to macOS ServiceOrder for routed physical interface priority
    let services: [String: (interfaceName: String?, hasRouter: Bool)] = [
        "svc-vpn": ("utun4", true),
        "svc-unrouted": ("en7", false),
        "svc-eth": ("en5", true),
        "svc-wifi": ("en0", true)
    ]
    expectEqual(
        NetworkMonitor.resolvePhysicalPrimaryBSDName(
            globalPrimary: "en0",
            serviceOrder: ["svc-eth", "svc-wifi"],
            serviceLookup: { services[$0] ?? (nil, false) }
        ),
        "en0",
        "physical global PrimaryInterface must be used directly"
    )
    expectEqual(
        NetworkMonitor.resolvePhysicalPrimaryBSDName(
            globalPrimary: "utun4",
            serviceOrder: ["svc-vpn", "svc-unrouted", "svc-eth", "svc-wifi"],
            serviceLookup: { services[$0] ?? (nil, false) }
        ),
        "en5",
        "virtual VPN PrimaryInterface must follow ServiceOrder to first routed physical interface (en5 over en0)"
    )
    expectEqual(
        NetworkMonitor.resolvePhysicalPrimaryBSDName(
            globalPrimary: "utun4",
            serviceOrder: ["svc-vpn", "svc-unrouted"],
            serviceLookup: { services[$0] ?? (nil, false) }
        ),
        nil,
        "no routed physical service in ServiceOrder should return nil"
    )

    // 15. One-shot impossible kernel counter jump (> 100 Gbps) is discarded per-interface without corrupting real traffic
    monitor.configureInterfacesForTesting(
        [wifi, ethernet],
        connected: ["en0", "en5"],
        ipv4: ["en0": "192.168.1.10", "en5": "192.168.1.20"],
        primaryBSDName: "en0"
    )
    let tSpike0 = tFilter.advanced(by: .seconds(10))
    _ = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 1_000, outBytes: 1_000),
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tSpike0,
        expectedInterval: 1.0
    )
    let glitchJump: UInt64 = 50_000_000_000 // 50 GB/s (> 12.5 GB/s ceiling)
    let spikeResult = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 5_001_000, outBytes: 1_001_000), // real 5 MB/s down, 1 MB/s up
            "en5": .init(inBytes: 2_000 + glitchJump, outBytes: 2_000) // glitched counter jump on en5
        ],
        at: tSpike0.advanced(by: .seconds(1)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = spikeResult {
        expectNear(s.downloadBytesPerSec, 5_000_000, tolerance: 1.0, "glitched en5 jump must be dropped while preserving real en0 traffic")
        expectNear(s.uploadBytesPerSec, 1_000_000, tolerance: 1.0)
        expectEqual(s.networkInfo.bsdName, "en0", "glitched counter jump must not hijack active interface")
    } else {
        expect(false, "expected valid sample with glitched delta discarded, got \(spikeResult)")
    }

    // Legitimate high-speed burst (e.g. 5 GB/s Thunderbolt / 40GbE <= 12.5 GB/s) must still pass through untouched
    let legitBurst: UInt64 = 5_000_000_000
    let burstResult = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 5_001_000, outBytes: 1_001_000),
            "en5": .init(inBytes: 2_000 + glitchJump + legitBurst, outBytes: 2_000)
        ],
        at: tSpike0.advanced(by: .seconds(2)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = burstResult {
        expectNear(s.downloadBytesPerSec, 5_000_000_000, tolerance: 1.0, "legitimate 5 GB/s burst must not be clamped")
        expectEqual(s.networkInfo.bsdName, "en5")
    } else {
        expect(false, "expected valid sample on legitimate 5 GB/s burst, got \(burstResult)")
    }
}

private func testUpdateCheckerVersionsAndParsing() {
    expectEqual(UpdateChecker.normalizeVersion("v2.3.1"), "2.3.1")
    expectEqual(UpdateChecker.normalizeVersion(" V2.4.0 "), "2.4.0")
    expectEqual(UpdateChecker.compareVersions("2.3.1", "2.3.1"), 0)
    expectEqual(UpdateChecker.compareVersions("2.3.2", "2.3.1"), 1)
    expectEqual(UpdateChecker.compareVersions("2.3.1", "2.3.2"), -1)
    expectEqual(UpdateChecker.compareVersions("2.10.0", "2.3.9"), 1)
    expectEqual(UpdateChecker.compareVersions("2.3", "2.3.0"), 0)
    expectEqual(UpdateChecker.compareVersions("", "2.3.1"), nil)
    expectEqual(UpdateChecker.compareVersions("abc", "2.3.1"), nil)
    expectEqual(UpdateChecker.compareVersions("2..1", "2.3.1"), nil)
    expectEqual(UpdateChecker.compareVersions("-1.0.0", "2.3.1"), nil)

    let newer = UpdateChecker.parseRedirectLocation(
        "https://github.com/yuanzhizhuu/wave/releases/tag/v2.4.0",
        currentVersion: "2.3.1"
    )
    if case .updateAvailable(let release) = newer {
        expectEqual(release.version, "2.4.0")
        expectEqual(release.tagName, "v2.4.0")
        expectEqual(release.releaseURL.absoluteString, "https://github.com/yuanzhizhuu/wave/releases/tag/v2.4.0")
    } else {
        expect(false, "expected updateAvailable from redirect")
    }

    let same = UpdateChecker.parseRedirectLocation(
        "https://github.com/yuanzhizhuu/wave/releases/tag/v2.3.1",
        currentVersion: "2.3.1"
    )
    if case .upToDate(let current) = same {
        expectEqual(current, "2.3.1")
    } else {
        expect(false, "expected upToDate from redirect")
    }

    let badHost = UpdateChecker.parseRedirectLocation(
        "https://evil.example.com/yuanzhizhuu/wave/releases/tag/v9.0.0",
        currentVersion: "2.3.1"
    )
    if case .updateAvailable(let release) = badHost {
        expectEqual(release.releaseURL, UpdateChecker.releasesPageURL, "untrusted host must fall back to releasesPageURL")
    } else {
        expect(false, "expected fallback safeURL on untrusted host")
    }

    // Prerelease tags in redirects must not be promoted as stable releases
    let prerelease = UpdateChecker.parseRedirectLocation(
        "https://github.com/yuanzhizhuu/wave/releases/tag/v2.5.0-beta.1",
        currentVersion: "2.4.2"
    )
    if case .upToDate(let current) = prerelease {
        expectEqual(current, "2.4.2")
    } else {
        expect(false, "prerelease redirect tag must be ignored as upToDate")
    }

    // Release notes sanitizer strips markdown links, bold, inline code, headings, and blockquotes
    let summarized = UpdateChecker.summarizeNotes("""
    ### What's Changed
    - **Smooth Scrubbing**: Download [Wave.dmg](https://example.com/Wave.dmg) for `v2.4.3`.
    > Ad-hoc signing note
    """)
    expectEqual(summarized, "• Smooth Scrubbing: Download Wave.dmg for v2.4.3.")
}

private func testUpdateCheckerStateCallbacks() {
    let suiteName = "com.wave.tests.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        expect(false, "failed to create isolated UserDefaults suite")
        return
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // 1. Automatic check -> upToDate notifies state change [true, false] without invoking onUpdateFound
    var stateLog: [Bool] = []
    var scheduledDelay: TimeInterval?
    var autoFoundCount = 0
    var pendingReply: ((UpdateCheckResult) -> Void)?

    let checker1 = UpdateChecker(defaults: defaults, customCheckRunner: { _, reply in
        pendingReply = reply
    })
    checker1.onScheduleNextCheck = { scheduledDelay = $0 }
    checker1.onCheckingStateChanged = { stateLog.append($0) }

    checker1.checkAutomatically(force: true) { _ in
        autoFoundCount += 1
    }
    pumpMainRunLoop(until: { pendingReply != nil })
    expectEqual(checker1.isChecking, true)
    expectEqual(stateLog, [true])

    pendingReply?(.upToDate(currentVersion: "2.3.1"))
    pumpMainRunLoop(until: { !checker1.isChecking })
    expectEqual(stateLog, [true, false], "automatic upToDate must notify checking finished")
    expectEqual(autoFoundCount, 0)
    expectEqual(checker1.availableRelease, nil)
    expectEqual(scheduledDelay, UpdateChecker.automaticCheckInterval)

    // 2. Automatic check -> failed notifies state change [true, false] and schedules retry delay
    stateLog.removeAll()
    scheduledDelay = nil
    pendingReply = nil
    checker1.checkAutomatically(force: true) { _ in
        autoFoundCount += 1
    }
    pumpMainRunLoop(until: { pendingReply != nil })
    pendingReply?(.failed("offline"))
    pumpMainRunLoop(until: { !checker1.isChecking })
    expectEqual(stateLog, [true, false], "automatic failure must notify checking finished")
    expectEqual(autoFoundCount, 0)
    expectEqual(scheduledDelay, UpdateChecker.failureRetryInterval)

    // 3. Automatic check -> updateAvailable updates availableRelease BEFORE firing onCheckingStateChanged(false),
    //    and coalesced manual check receives the same result cleanly
    let expectedRelease = ReleaseInfo(
        version: "2.4.0",
        tagName: "v2.4.0",
        releaseURL: UpdateChecker.releasesPageURL,
        notes: "Test release"
    )
    var seenAvailableAtFinish: ReleaseInfo?
    var manualGotRelease: ReleaseInfo?
    var autoGotRelease: ReleaseInfo?
    stateLog.removeAll()
    pendingReply = nil

    checker1.onCheckingStateChanged = { isChecking in
        stateLog.append(isChecking)
        if !isChecking {
            seenAvailableAtFinish = checker1.availableRelease
        }
    }
    checker1.checkAutomatically(force: true) { release in
        autoGotRelease = release
    }
    pumpMainRunLoop(until: { pendingReply != nil })

    // Coalesce a manual check onto the in-flight automatic check
    checker1.checkManually { result in
        if case .updateAvailable(let release) = result {
            manualGotRelease = release
        }
    }
    expectEqual(stateLog, [true], "coalesced check must not re-fire start")

    pendingReply?(.updateAvailable(expectedRelease))
    pumpMainRunLoop(until: { !checker1.isChecking && manualGotRelease != nil && autoGotRelease != nil })
    expectEqual(stateLog, [true, false])
    expectEqual(seenAvailableAtFinish, expectedRelease, "availableRelease must be updated before finish callback")
    expectEqual(autoGotRelease, expectedRelease)
    expectEqual(manualGotRelease, expectedRelease)

    // 4. Cached availableRelease is fresh right away, expires after cachedReleaseFreshnessInterval, and hides when skipped
    let now = Date().timeIntervalSince1970
    expectEqual(checker1.freshAvailableRelease(now: now + 60), expectedRelease, "cache should remain fresh within 5 minutes")
    expectEqual(
        checker1.freshAvailableRelease(now: now + UpdateChecker.cachedReleaseFreshnessInterval + 1),
        nil,
        "stale cached release should return nil so explicit clicks re-check GitHub"
    )
    checker1.skipVersion(expectedRelease.version)
    expectEqual(checker1.freshAvailableRelease(now: now + 10), nil, "skipped release must not short-circuit manual check")
}

private func testUpdateCheckerScheduling() {
    let suiteName = "com.wave.tests.schedule.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        expect(false, "failed to create isolated UserDefaults suite")
        return
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    var currentNow: TimeInterval = 1_750_000_000
    var runCount = 0
    var scheduledDelay: TimeInterval?
    var nextResult: UpdateCheckResult = .failed("offline")

    let checker = UpdateChecker(
        defaults: defaults,
        nowProvider: { currentNow },
        customCheckRunner: { _, reply in
            runCount += 1
            reply(nextResult)
        }
    )
    checker.onScheduleNextCheck = { scheduledDelay = $0 }

    // 1. Fresh state has no prior schedule -> immediately due
    expectEqual(checker.remainingIntervalUntilNextCheck(), 0)

    // 2. First check fails -> schedules 1h retry; wake at +20m preserves exact 40m remaining (no early retry)
    checker.checkAutomatically(force: true) { _ in }
    pumpMainRunLoop(until: { runCount == 1 && !checker.isChecking })
    expectEqual(scheduledDelay, UpdateChecker.failureRetryInterval)

    currentNow += 20 * 60
    scheduledDelay = nil
    checker.checkAutomatically(force: false) { _ in }
    pumpMainRunLoop(until: { scheduledDelay != nil })
    expectEqual(runCount, 1, "wake before retry deadline must not trigger early retry")
    expectNear(scheduledDelay ?? 0, 40 * 60, tolerance: 1e-6, "wake must reschedule exact remaining retry interval")

    // 3. Advancing past the 1h retry deadline -> wake triggers retry immediately
    currentNow += 40 * 60 + 1
    nextResult = .upToDate(currentVersion: "2.4.5")
    scheduledDelay = nil
    checker.checkAutomatically(force: false) { _ in }
    pumpMainRunLoop(until: { runCount == 2 && !checker.isChecking })
    expectEqual(scheduledDelay, UpdateChecker.automaticCheckInterval, "successful retry resets to 24h cycle")

    // 4. Wake 6h after success -> does not re-check, reschedules exact 18h remaining
    currentNow += 6 * 3600
    scheduledDelay = nil
    checker.checkAutomatically(force: false) { _ in }
    pumpMainRunLoop(until: { scheduledDelay != nil })
    expectEqual(runCount, 2)
    expectNear(scheduledDelay ?? 0, 18 * 3600, tolerance: 1e-6)

    // 5. Forced launch check fails only 6h after a prior success -> sleep/wake at +15m keeps 45m retry (not pushed to ~18h)
    nextResult = .failed("timeout")
    scheduledDelay = nil
    checker.checkAutomatically(force: true) { _ in }
    pumpMainRunLoop(until: { runCount == 3 && !checker.isChecking })
    expectEqual(scheduledDelay, UpdateChecker.failureRetryInterval)

    currentNow += 15 * 60
    scheduledDelay = nil
    checker.checkAutomatically(force: false) { _ in }
    pumpMainRunLoop(until: { scheduledDelay != nil })
    expectEqual(runCount, 3)
    expectNear(scheduledDelay ?? 0, 45 * 60, tolerance: 1e-6, "retry after recent success must not be pushed back to 24h window")

    // 6. Retry executes right at the 1h mark
    currentNow += 45 * 60
    nextResult = .upToDate(currentVersion: "2.4.5")
    checker.checkAutomatically(force: false) { _ in }
    pumpMainRunLoop(until: { runCount == 4 && !checker.isChecking })

    // 7. System clock rollback (>24h remaining) re-anchors cleanly to 24h instead of stalling indefinitely
    currentNow -= 48 * 3600
    expectNear(
        checker.remainingIntervalUntilNextCheck(),
        UpdateChecker.automaticCheckInterval,
        tolerance: 1e-6,
        "clock rollback must re-anchor to automaticCheckInterval"
    )

    // 8. Legacy lastSilentCheckTimestamp upgrade compatibility (normal elapsed + clock rollback)
    defaults.removeObject(forKey: "wave.update.nextCheckTimestamp")
    defaults.set(currentNow - 10 * 3600, forKey: "wave.update.lastSilentCheckTimestamp")
    expectNear(
        checker.remainingIntervalUntilNextCheck(),
        14 * 3600,
        tolerance: 1e-6,
        "legacy timestamp should honor remaining 24h interval"
    )
    defaults.set(currentNow + 5 * 3600, forKey: "wave.update.lastSilentCheckTimestamp")
    expectNear(
        checker.remainingIntervalUntilNextCheck(),
        UpdateChecker.automaticCheckInterval,
        tolerance: 1e-6,
        "legacy timestamp ahead of clock should re-anchor cleanly"
    )
}

private func testSleepLifecycleStateMachine() {
    // 1. Standard system sleep -> wake with awake display
    var state = SleepLifecycleState()
    expectEqual(state.isPaused, false)
    expectEqual(state.apply(.systemWillSleep), .pause)
    expectEqual(state.isPaused, true)
    expectEqual(state.apply(.systemWillSleep), .unchanged, "duplicate system sleep must be idempotent")
    expectEqual(state.apply(.systemDidWake(allDisplaysAsleep: false)), .resume)
    expectEqual(state.isPaused, false)

    // 2. Display sleep -> display wake
    expectEqual(state.apply(.displayDidSleep), .pause)
    expectEqual(state.apply(.displayDidSleep), .unchanged, "duplicate display sleep must be idempotent")
    expectEqual(state.apply(.displayDidWake), .resume)
    expectEqual(state.isPaused, false)

    // 3. Display sleeps first, then system sleeps -> Dark Wake (Power Nap) stays paused -> display wakes resumes
    expectEqual(state.apply(.displayDidSleep), .pause)
    expectEqual(state.apply(.systemWillSleep), .unchanged, "already paused when system follows display into sleep")
    expectEqual(state.apply(.systemDidWake(allDisplaysAsleep: true)), .unchanged, "Dark Wake must stay paused")
    expectEqual(state.isSystemAsleep, false)
    expectEqual(state.isDisplayAsleep, true)
    expectEqual(state.isPaused, true)
    expectEqual(state.apply(.displayDidWake), .resume)
    expectEqual(state.isPaused, false)

    // 4. Missed displayDidSleep before Dark Wake -> systemDidWake(allDisplaysAsleep: true) still pauses
    var darkWakeState = SleepLifecycleState()
    expectEqual(darkWakeState.apply(.systemDidWake(allDisplaysAsleep: true)), .pause, "Dark Wake with missed sleep must pause")
    expectEqual(darkWakeState.isPaused, true)
    expectEqual(darkWakeState.apply(.displayDidWake), .resume)

    // 5. Clamshell mode: display + system sleep -> system wake with external display awake resumes immediately
    var clamshell = SleepLifecycleState()
    expectEqual(clamshell.apply(.displayDidSleep), .pause)
    expectEqual(clamshell.apply(.systemWillSleep), .unchanged)
    expectEqual(clamshell.apply(.systemDidWake(allDisplaysAsleep: false)), .resume, "clamshell wake with awake external display must resume")
    expectEqual(clamshell.isPaused, false)

    // 6. External display slow handshake: system wake returns nil while display flag is still asleep -> screenParametersChanged resumes
    var externalMonitor = SleepLifecycleState()
    expectEqual(externalMonitor.apply(.displayDidSleep), .pause)
    expectEqual(externalMonitor.apply(.systemWillSleep), .unchanged)
    expectEqual(externalMonitor.apply(.screenParametersChanged(allDisplaysAsleep: false)), .unchanged, "must not resume while system is still asleep")
    expectEqual(externalMonitor.apply(.systemDidWake(allDisplaysAsleep: nil)), .unchanged, "stays paused until display handshake completes")
    expectEqual(externalMonitor.apply(.screenParametersChanged(allDisplaysAsleep: true)), .unchanged, "still asleep displays must not resume")
    expectEqual(externalMonitor.apply(.screenParametersChanged(allDisplaysAsleep: nil)), .unchanged, "unknown display state on params change must not resume")
    expectEqual(externalMonitor.apply(.screenParametersChanged(allDisplaysAsleep: false)), .resume, "awake external display after wake must resume")
    expectEqual(externalMonitor.isPaused, false)

    // 7. Headless Mac (0 online displays -> allDisplaysAsleep == nil) resumes on system wake when display was not asleep
    var headless = SleepLifecycleState()
    expectEqual(headless.apply(.systemWillSleep), .pause)
    expectEqual(headless.apply(.systemDidWake(allDisplaysAsleep: nil)), .resume, "headless Mac must not lock permanently paused on wake")
    expectEqual(headless.isPaused, false)

    // 8. Menu-open fallback wake recovery
    var menuRecovery = SleepLifecycleState()
    expectEqual(menuRecovery.apply(.menuWillOpen(allDisplaysAsleep: false)), .unchanged, "menu open while already awake is a no-op")
    expectEqual(menuRecovery.apply(.displayDidSleep), .pause)
    expectEqual(menuRecovery.apply(.menuWillOpen(allDisplaysAsleep: true)), .unchanged, "must not recover if displays are still asleep")
    expectEqual(menuRecovery.apply(.menuWillOpen(allDisplaysAsleep: false)), .resume, "menu open with awake display recovers missed wake")
    expectEqual(menuRecovery.isPaused, false)

    expectEqual(menuRecovery.apply(.systemWillSleep), .pause)
    expectEqual(menuRecovery.apply(.menuWillOpen(allDisplaysAsleep: nil)), .resume, "menu open with unknown display status still recovers")
    expectEqual(menuRecovery.isPaused, false)

    // 9. Post-wake display recheck recovers from transient CGDisplayIsAsleep == true race
    var wakeRace = SleepLifecycleState()
    expectEqual(wakeRace.apply(.systemWillSleep), .pause)
    expectEqual(wakeRace.apply(.systemDidWake(allDisplaysAsleep: true)), .unchanged, "transient asleep display keeps monitoring paused initially")
    expectEqual(wakeRace.needsWakeDisplayRecheck, true, "system awake with display asleep must request delayed recheck")
    expectEqual(wakeRace.apply(.wakeDisplayRecheck(allDisplaysAsleep: true)), .unchanged, "genuine Dark Wake stays paused on recheck")
    expectEqual(wakeRace.apply(.wakeDisplayRecheck(allDisplaysAsleep: nil)), .unchanged, "unknown status on recheck must not falsely resume")
    expectEqual(wakeRace.apply(.wakeDisplayRecheck(allDisplaysAsleep: false)), .resume, "awake display on delayed recheck must resume")
    expectEqual(wakeRace.isPaused, false)
    expectEqual(wakeRace.needsWakeDisplayRecheck, false)

    // 10. Out-of-order displayDidWake -> systemDidWake(true) still requests recheck and recovers
    var outOfOrder = SleepLifecycleState()
    expectEqual(outOfOrder.apply(.systemWillSleep), .pause)
    expectEqual(outOfOrder.apply(.displayDidWake), .resume)
    expectEqual(outOfOrder.apply(.systemDidWake(allDisplaysAsleep: true)), .pause)
    expectEqual(outOfOrder.needsWakeDisplayRecheck, true)
    expectEqual(outOfOrder.apply(.wakeDisplayRecheck(allDisplaysAsleep: false)), .resume)
    expectEqual(outOfOrder.isPaused, false)

    // 11. Stale wakeDisplayRecheck arriving after system returns to sleep must not resume
    var resleep = SleepLifecycleState()
    expectEqual(resleep.apply(.systemWillSleep), .pause)
    expectEqual(resleep.apply(.systemDidWake(allDisplaysAsleep: true)), .unchanged)
    expectEqual(resleep.needsWakeDisplayRecheck, true)
    expectEqual(resleep.apply(.systemWillSleep), .unchanged)
    expectEqual(resleep.needsWakeDisplayRecheck, false)
    expectEqual(resleep.apply(.wakeDisplayRecheck(allDisplaysAsleep: false)), .unchanged, "stale recheck must not resume while system is asleep")
    expectEqual(resleep.isPaused, true)
}

private func testMenuHeaderViewInteractiveScrubbing() {
    let onlineInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: "Wi-Fi",
        bsdName: "en0",
        localIPv4: "192.168.1.10"
    )
    let plotLeft: CGFloat = 5.0
    let stepX: CGFloat = 4.0

    func makeSnapshot(
        history: [SpeedHistoryPoint],
        currentUp: Double,
        currentDown: Double,
        refreshInterval: TimeInterval = 2.0
    ) -> MenuHeaderSnapshot {
        MenuHeaderSnapshot(
            history: history,
            currentUploadBytesPerSec: currentUp,
            currentDownloadBytesPerSec: currentDown,
            refreshInterval: refreshInterval,
            windowSeconds: Double(history.count) * refreshInterval,
            networkInfo: onlineInfo,
            unitMode: .bytes,
            arrowStyle: .arrow
        )
    }

    // Build a 2-second-interval history: slots 0..29 unrecorded, slots 30..59 recorded every 2.0s.
    var history = (0..<60).map { i in
        SpeedHistoryPoint(
            uploadBytesPerSec: 0,
            downloadBytesPerSec: 0,
            timestamp: i < 30 ? 0 : 100.0 + Double(i - 30) * 2.0
        )
    }
    history[50] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 140.0)
    history[51] = SpeedHistoryPoint(uploadBytesPerSec: 256 * 1024, downloadBytesPerSec: 12 * 1024 * 1024, timestamp: 142.0)
    history[52] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 2 * 1024 * 1024, timestamp: 144.0)
    history[59] = SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 500 * 1024, timestamp: 158.0)

    let header = MenuHeaderView(frame: NSRect(origin: .zero, size: MenuHeaderView.defaultSize))
    header.update(snapshot: makeSnapshot(history: history, currentUp: 0, currentDown: 500 * 1024))

    // 1. At rest: shows live speeds and no scrub badge
    let restState = header.debugDisplayState
    expectEqual(restState.uploadText, "0 KB/s")
    expectEqual(restState.downloadText, "500 KB/s")
    expectEqual(restState.isUploadActive, false)
    expectEqual(restState.isDownloadActive, true)
    expectEqual(restState.badgeText, nil)
    expectEqual(restState.isScrubbing, false)

    // 2. Micro-movements within the same 4 pt slot (slot 51) keep top readout & timestamp 100% locked
    //    and trigger zero redundant redraws (the 2s refresh pixel-jitter regression guard).
    let slot51X = plotLeft + 51.0 * stepX
    let redrawsBeforeHover = header.debugSparklineRedrawCount
    header.simulateSparklineHover(atPlotX: slot51X)
    expectEqual(header.debugSparklineRedrawCount, redrawsBeforeHover + 1, "entering recorded slot must draw scrub overlay")
    let locked51 = header.debugDisplayState
    expectEqual(locked51.hoveredIndex, 51)
    expectEqual(locked51.uploadText, "256 KB/s")
    expectEqual(locked51.downloadText, "12.0 MB/s")
    expectEqual(locked51.isUploadActive, true)
    expectEqual(locked51.isDownloadActive, true)
    expectNear(locked51.scrubElapsedSeconds ?? -1, 16.0, tolerance: 1e-6, "exact 2s-multiple elapsed time (158 - 142)")

    let redrawsAtSlot51 = header.debugSparklineRedrawCount
    for offset: CGFloat in [-1.8, -0.9, -0.3, 0.3, 1.0, 1.8] {
        header.simulateSparklineHover(atPlotX: slot51X + offset)
        expectEqual(header.debugSparklineRedrawCount, redrawsAtSlot51, "micro-movement offset \(offset) pt inside slot 51 must not redraw")
        expectEqual(header.debugDisplayState, locked51, "micro-movement offset \(offset) pt must not alter speed or timestamp")
    }

    // 3. Hover freeze: incoming live 2s tick buffers without shifting frozen slot 51 speeds, while elapsed time advances by +2s
    var nextHistory = Array(history.dropFirst())
    nextHistory.append(SpeedHistoryPoint(uploadBytesPerSec: 1024 * 1024, downloadBytesPerSec: 30 * 1024 * 1024, timestamp: 160.0))
    header.update(snapshot: makeSnapshot(history: nextHistory, currentUp: 1024 * 1024, currentDown: 30 * 1024 * 1024))
    let frozenState = header.debugDisplayState
    expectEqual(frozenState.isFrozen, true, "active window must freeze while hovering")
    expectEqual(frozenState.uploadText, "256 KB/s", "frozen readout must keep original hovered slot upload")
    expectEqual(frozenState.downloadText, "12.0 MB/s", "frozen readout must keep original hovered slot download")
    expectNear(frozenState.scrubElapsedSeconds ?? -1, 18.0, tolerance: 1e-6, "elapsed time must advance cleanly by +2s while frozen")

    // 4. Exiting hover immediately catches up to buffered live snapshot and clears scrub badge
    header.simulateSparklineExit()
    let afterExit = header.debugDisplayState
    expectEqual(afterExit.isScrubbing, false)
    expectEqual(afterExit.isFrozen, false)
    expectEqual(afterExit.uploadText, "1.00 MB/s", "exit must catch up to live buffered upload")
    expectEqual(afterExit.downloadText, "30.0 MB/s", "exit must catch up to live buffered download")
    expectEqual(afterExit.badgeText, nil)

    // 4b. Recorded all-zero live history keeps hover freeze intact while advancing elapsed time;
    //     cleared (all-unrecorded) history immediately releases the freeze while preserving hover on the now-idle window.
    header.update(snapshot: makeSnapshot(history: history, currentUp: 0, currentDown: 500 * 1024))
    header.simulateSparklineHover(atPlotX: slot51X)
    header.update(snapshot: makeSnapshot(history: nextHistory, currentUp: 1024 * 1024, currentDown: 30 * 1024 * 1024))
    expectEqual(header.debugDisplayState.isFrozen, true)
    expectNear(header.debugDisplayState.scrubElapsedSeconds ?? -1, 18.0, tolerance: 1e-6)

    let recordedZeroHistory = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 104.0 + Double(i) * 2.0)
    } // latest timestamp = 222.0
    header.update(snapshot: makeSnapshot(history: recordedZeroHistory, currentUp: 0, currentDown: 0))
    let frozenOverZero = header.debugDisplayState
    expectEqual(frozenOverZero.isFrozen, true, "valid all-zero recorded history must keep active hover freeze")
    expectEqual(frozenOverZero.isScrubbing, true)
    expectEqual(frozenOverZero.uploadText, "256 KB/s", "frozen upload must stay locked over recorded zero history")
    expectEqual(frozenOverZero.downloadText, "12.0 MB/s", "frozen download must stay locked over recorded zero history")
    expectNear(frozenOverZero.scrubElapsedSeconds ?? -1, 80.0, tolerance: 1e-6, "elapsed time must keep advancing (222 - 142)")

    let clearedHistory = (0..<60).map { _ in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 0)
    }
    header.update(snapshot: makeSnapshot(history: clearedHistory, currentUp: 0, currentDown: 0))
    let unfrozenAfterClear = header.debugDisplayState
    expectEqual(unfrozenAfterClear.isFrozen, false, "cleared unrecorded history must immediately release stale freeze")
    expectEqual(unfrozenAfterClear.isScrubbing, true, "pointer hover state must be preserved after history clear")
    expectEqual(unfrozenAfterClear.hoveredIndex, 51)
    expectEqual(unfrozenAfterClear.uploadText, "0 KB/s", "stale frozen upload must clear to live idle readout")
    expectEqual(unfrozenAfterClear.downloadText, "0 KB/s", "stale frozen download must clear to live idle readout")
    expectEqual(unfrozenAfterClear.isUploadActive, false)
    expectEqual(unfrozenAfterClear.isDownloadActive, false)
    expectNear(unfrozenAfterClear.scrubElapsedSeconds ?? -1, 0.0, tolerance: 1e-6, "elapsed time must not rewind to stale frame")
    expectEqual(unfrozenAfterClear.badgeText, String(format: L("header.span_minutes"), 2))

    // Restore active history for subsequent slot checks
    header.simulateSparklineExit()
    header.update(snapshot: makeSnapshot(history: nextHistory, currentUp: 1024 * 1024, currentDown: 30 * 1024 * 1024))

    // 5. Unrecorded left-padding slots show muted dashes + no_data badge, and moving between unrecorded slots avoids redundant redraws
    let redrawsBeforeUnrecorded = header.debugSparklineRedrawCount
    header.simulateSparklineHover(atPlotX: plotLeft + 5.0 * stepX)
    expectEqual(header.debugSparklineRedrawCount, redrawsBeforeUnrecorded, "entering unrecorded slot from rest draws no overlay")
    let unrecorded5 = header.debugDisplayState
    expectEqual(unrecorded5.hoveredIndex, 5)
    expectEqual(unrecorded5.uploadText, "—")
    expectEqual(unrecorded5.downloadText, "—")
    expectEqual(unrecorded5.isMutedState, true)
    expectEqual(unrecorded5.badgeText, L("header.no_data"))

    header.simulateSparklineHover(atPlotX: plotLeft + 10.0 * stepX)
    expectEqual(header.debugSparklineRedrawCount, redrawsBeforeUnrecorded, "moving between unrecorded slots must not trigger redundant redraw")
    expectEqual(header.debugDisplayState.hoveredIndex, 10)
    expectEqual(header.debugDisplayState.badgeText, L("header.no_data"))

    // 6. resetTransientState (menu close) clears scrub & frozen state completely
    header.simulateSparklineHover(atPlotX: plotLeft + 50.0 * stepX)
    expectEqual(header.debugDisplayState.isScrubbing, true)
    header.resetTransientState()
    expectEqual(header.debugDisplayState.isScrubbing, false)
    expectEqual(header.debugDisplayState.isFrozen, false)
    expectEqual(header.debugDisplayState.badgeText, nil)

    // 7. Completely idle window does not freeze on hover and displays window span badge
    let idleHistory = (0..<60).map { i in
        SpeedHistoryPoint(uploadBytesPerSec: 0, downloadBytesPerSec: 0, timestamp: 200.0 + Double(i) * 2.0)
    }
    header.update(snapshot: makeSnapshot(history: idleHistory, currentUp: 0, currentDown: 0))
    header.simulateSparklineHover(atPlotX: plotLeft + 30.0 * stepX)
    let idleHover = header.debugDisplayState
    expectEqual(idleHover.isScrubbing, true)
    expectEqual(idleHover.isFrozen, false, "idle window must not freeze")
    expectEqual(idleHover.uploadText, "0 KB/s")
    expectEqual(idleHover.downloadText, "0 KB/s")
    expectEqual(idleHover.badgeText, String(format: L("header.span_minutes"), 2))

    // 8. Bits unit mode updates hovered slot readout immediately
    let bitsSnapshot = MenuHeaderSnapshot(
        history: history,
        currentUploadBytesPerSec: 0,
        currentDownloadBytesPerSec: 500 * 1024,
        refreshInterval: 2.0,
        windowSeconds: 120.0,
        networkInfo: onlineInfo,
        unitMode: .bits,
        arrowStyle: .triangle
    )
    header.resetTransientState()
    header.update(snapshot: bitsSnapshot)
    header.simulateSparklineHover(atPlotX: slot51X)
    let bitsHover = header.debugDisplayState
    expectEqual(bitsHover.uploadText, SpeedFormatter.formatRate(256 * 1024, mode: .bits, displayStyle: .standard))
    expectEqual(bitsHover.downloadText, SpeedFormatter.formatRate(12 * 1024 * 1024, mode: .bits, displayStyle: .standard))

    // 9. Offline state shows muted em-dashes at rest and on idle hover
    let offlineInfo = ActiveNetworkInfo(
        isOffline: true,
        isWiFi: false,
        interfaceDisplayName: "USB 10/100/1000 LAN Gigabit Ethernet Adapter",
        bsdName: "en5",
        localIPv4: nil
    )
    header.resetTransientState()
    header.update(snapshot: MenuHeaderSnapshot(
        history: idleHistory,
        currentUploadBytesPerSec: 0,
        currentDownloadBytesPerSec: 0,
        refreshInterval: 2.0,
        windowSeconds: 120.0,
        networkInfo: offlineInfo,
        unitMode: .bytes,
        arrowStyle: .arrow
    ))
    expectEqual(header.debugDisplayState.uploadText, "—")
    expectEqual(header.debugDisplayState.downloadText, "—")
    expectEqual(header.debugDisplayState.isMutedState, true)

    // 10. Real offscreen rendering smoke test across Light/Dark, active/hovered/idle/offline states
    func viewHasDrawnPixels(_ view: NSView, appearanceName: NSAppearance.Name) -> Bool {
        let widthPx = max(1, Int((view.bounds.width * 2.0).rounded()))
        let heightPx = max(1, Int((view.bounds.height * 2.0).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: widthPx,
            pixelsHigh: heightPx,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: widthPx * 4,
            bitsPerPixel: 32
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return false
        }
        let appearance = NSAppearance(named: appearanceName)
        view.appearance = appearance
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: 2.0, y: 2.0)
        appearance?.performAsCurrentDrawingAppearance {
            view.displayIgnoringOpacity(view.bounds, in: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return false }
        let totalBytes = widthPx * heightPx * 4
        var idx = 3
        while idx < totalBytes {
            if data[idx] > 0 { return true }
            idx += 4
        }
        return false
    }

    let longNameOnline = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: false,
        interfaceDisplayName: "USB 10/100/1000 LAN Gigabit Ethernet Adapter",
        bsdName: "en5",
        localIPv4: "192.168.100.200"
    )
    header.update(snapshot: MenuHeaderSnapshot(
        history: history,
        currentUploadBytesPerSec: 256 * 1024,
        currentDownloadBytesPerSec: 12 * 1024 * 1024,
        refreshInterval: 2.0,
        windowSeconds: 120.0,
        networkInfo: longNameOnline,
        unitMode: .bytes,
        arrowStyle: .arrow
    ))
    header.simulateSparklineHover(atPlotX: slot51X)
    expectEqual(viewHasDrawnPixels(header, appearanceName: .aqua), true, "active hovered MenuHeaderView must render pixels in Light mode")
    expectEqual(viewHasDrawnPixels(header, appearanceName: .darkAqua), true, "active hovered MenuHeaderView must render pixels in Dark mode")

    header.resetTransientState()
    header.update(snapshot: MenuHeaderSnapshot(
        history: idleHistory,
        currentUploadBytesPerSec: 0,
        currentDownloadBytesPerSec: 0,
        refreshInterval: 2.0,
        windowSeconds: 120.0,
        networkInfo: offlineInfo,
        unitMode: .bytes,
        arrowStyle: .arrow
    ))
    expectEqual(viewHasDrawnPixels(header, appearanceName: .darkAqua), true, "idle offline MenuHeaderView must render baselines & identity row")
}

private func testSettingsStorePersistenceAndFallbacks() {
    let suiteName = "com.wave.tests.settings.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        expect(false, "failed to create isolated UserDefaults suite")
        return
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // 1. Fresh defaults
    let fresh = SettingsStore(defaults: defaults)
    expectEqual(fresh.refreshInterval, 1.0)
    expectEqual(fresh.unitMode, .bytes)
    expectEqual(fresh.displayStyle, .standard)
    expectEqual(fresh.arrowStyle, .arrow)
    expectEqual(fresh.selectedInterfaceBSDName, "")

    // 2. Round-trip persistence
    fresh.refreshInterval = 2.0
    fresh.unitMode = .bits
    fresh.displayStyle = .compact
    fresh.arrowStyle = .triangle
    fresh.selectedInterfaceBSDName = "en5"

    let reloaded = SettingsStore(defaults: defaults)
    expectEqual(reloaded.refreshInterval, 2.0)
    expectEqual(reloaded.unitMode, .bits)
    expectEqual(reloaded.displayStyle, .compact)
    expectEqual(reloaded.arrowStyle, .triangle)
    expectEqual(reloaded.selectedInterfaceBSDName, "en5")

    // 3. Corrupted / unsupported values safely fall back to defaults and legacy coloredIcons key is cleaned up
    defaults.set(-5.0, forKey: "wave.settings.refreshInterval")
    defaults.set("invalid_unit", forKey: "wave.settings.unitMode")
    defaults.set("invalid_style", forKey: "wave.settings.displayStyle")
    defaults.set("invalid_arrow", forKey: "wave.settings.arrowStyle")
    defaults.set(true, forKey: "wave.settings.coloredIcons")

    let recovered = SettingsStore(defaults: defaults)
    expectEqual(recovered.refreshInterval, 1.0, "unsupported interval must fall back to 1s")
    expectEqual(recovered.unitMode, .bytes, "corrupted unit mode must fall back to bytes")
    expectEqual(recovered.displayStyle, .standard, "corrupted display style must fall back to standard")
    expectEqual(recovered.arrowStyle, .arrow, "corrupted arrow style must fall back to classic arrow")
    expectEqual(defaults.object(forKey: "wave.settings.coloredIcons") == nil, true, "legacy coloredIcons key must be removed on init")
}

private func testStatusBarRendererOffscreenRendering() {
    func imageHasPixels(_ image: NSImage) -> Bool {
        let widthPx = max(1, Int((image.size.width * 2.0).rounded()))
        let heightPx = max(1, Int((image.size.height * 2.0).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: widthPx,
            pixelsHigh: heightPx,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: widthPx * 4,
            bitsPerPixel: 32
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return false
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: 2.0, y: 2.0)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return false }
        let totalBytes = widthPx * heightPx * 4
        var idx = 3
        while idx < totalBytes {
            if data[idx] > 0 { return true }
            idx += 4
        }
        return false
    }

    for style in DisplayStyle.allCases {
        let expectedWidth = StatusBarRenderer.itemWidth(for: style)
        for arrow in ArrowStyle.allCases {
            for isOffline in [false, true] {
                let upText = (style == .wave) ? "" : (style == .compact ? "999 G" : "999 GB/s")
                let downText = (style == .wave) ? "" : (style == .compact ? "1.00 M" : "1.00 Gbps")
                let img = StatusBarRenderer.render(
                    uploadText: upText,
                    downloadText: downText,
                    arrowStyle: arrow,
                    displayStyle: style,
                    isOffline: isOffline
                )
                expectEqual(img.size.width, expectedWidth, "width mismatch for \(style)/\(arrow)/offline=\(isOffline)")
                expectEqual(img.size.height, StatusBarRenderer.itemHeight)
                expectEqual(img.isTemplate, true, "menu bar status image must stay monochrome template")
                expectEqual(imageHasPixels(img), true, "rendered image must contain visible ink for \(style)/\(arrow)/offline=\(isOffline)")
            }
        }
    }

    for arrow in ArrowStyle.allCases {
        let attachment = StatusBarRenderer.menuInlinePreviewAttachment(for: arrow, color: .secondaryLabelColor)
        expectEqual(attachment.image?.size, NSSize(width: 19, height: 12))
        expectEqual(attachment.image.map(imageHasPixels) ?? false, true, "inline arrow preview must render visible pixels")
    }
    let waveAttachment = StatusBarRenderer.menuWavePreviewAttachment(color: .secondaryLabelColor)
    expectEqual(waveAttachment.image?.size, NSSize(width: 19, height: 12))
    expectEqual(waveAttachment.image.map(imageHasPixels) ?? false, true, "inline wave preview must render visible pixels")
}

private func extractFormatSpecifiers(from template: String) -> [String] {
    var result: [String] = []
    let scalars = Array(template.unicodeScalars)
    var i = 0
    while i < scalars.count {
        if scalars[i] == "%" {
            if i + 1 < scalars.count && scalars[i + 1] == "%" {
                i += 2
                continue
            }
            var j = i + 1
            while j < scalars.count && ("0123456789.-+# *hljztq$".unicodeScalars.contains(scalars[j])) {
                j += 1
            }
            if j < scalars.count {
                let spec = String(String.UnicodeScalarView(scalars[i...j]))
                result.append(spec)
                i = j + 1
                continue
            }
        }
        i += 1
    }
    return result
}

private func testLocalizationResourcesContract() {
    let resourcesDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Resources", isDirectory: true)

    let locales = ["en", "zh-Hans"]
    var tables: [String: [String: String]] = [:]

    for locale in locales {
        let path = resourcesDir
            .appendingPathComponent("\(locale).lproj", isDirectory: true)
            .appendingPathComponent("Localizable.strings")
            .path
        guard let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
            expect(false, "failed to load Localizable.strings for \(locale) at \(path)")
            return
        }
        expect(!dict.isEmpty, "\(locale) Localizable.strings must not be empty")
        tables[locale] = dict
    }

    guard let en = tables["en"], let zh = tables["zh-Hans"] else { return }

    let failuresBeforeStaticChecks = failedMessages.count

    // 1. Key sets must match exactly and have no empty values
    expectEqual(Set(en.keys), Set(zh.keys), "en and zh-Hans Localizable.strings key sets must match")
    for locale in locales {
        guard let dict = tables[locale] else { continue }
        for (key, value) in dict {
            expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(locale) key '\(key)' must not be empty")
        }
    }

    // 2. Explicit Swift caller format-specifier contract (catches synchronized bilateral mistakes)
    let callerFormatContracts: [String: [String]] = [
        "settings.launch_at_login_error": ["%@"],
        "header.ago_seconds": ["%d"],
        "header.ago_half_seconds": ["%@"],
        "header.ago_minutes": ["%d"],
        "header.ago_minutes_seconds": ["%d", "%d"],
        "header.span_seconds": ["%d"],
        "header.span_minutes": ["%d"],
        "update.error_body": ["%@"]
    ]
    for key in callerFormatContracts.keys {
        expect(en[key] != nil, "expected formatted key '\(key)' missing from en.lproj")
        expect(zh[key] != nil, "expected formatted key '\(key)' missing from zh-Hans.lproj")
    }
    for locale in locales {
        guard let dict = tables[locale] else { continue }
        for (key, value) in dict {
            let expected = callerFormatContracts[key] ?? []
            let actual = extractFormatSpecifiers(from: value)
            expectEqual(actual, expected, "\(locale) key '\(key)' format specifiers must match Swift caller contract")
        }
    }

    // Stop before invoking String(format:) if any static resource or specifier check failed,
    // so broken templates report cleanly instead of trapping or crashing the test runner.
    guard failedMessages.count == failuresBeforeStaticChecks else { return }

    // 3. Real formatting spot checks against both locale tables
    expectEqual(en["header.now"], "Now")
    expectEqual(zh["header.now"], "刚刚")
    expectEqual(en["header.no_data"], "No data")
    expectEqual(zh["header.no_data"], "无记录")

    if let fmt = en["header.ago_seconds"] { expectEqual(String(format: fmt, 18), "18s ago") }
    if let fmt = zh["header.ago_seconds"] { expectEqual(String(format: fmt, 18), "18 秒前") }
    if let fmt = en["header.ago_half_seconds"] { expectEqual(String(format: fmt, "0.5"), "0.5s ago") }
    if let fmt = zh["header.ago_half_seconds"] { expectEqual(String(format: fmt, "0.5"), "0.5 秒前") }
    if let fmt = en["header.ago_minutes"] { expectEqual(String(format: fmt, 2), "2m ago") }
    if let fmt = zh["header.ago_minutes"] { expectEqual(String(format: fmt, 2), "2 分钟前") }
    if let fmt = en["header.ago_minutes_seconds"] { expectEqual(String(format: fmt, 1, 14), "1m 14s ago") }
    if let fmt = zh["header.ago_minutes_seconds"] { expectEqual(String(format: fmt, 1, 14), "1 分 14 秒前") }
    if let fmt = en["header.span_seconds"] { expectEqual(String(format: fmt, 30), "30s") }
    if let fmt = zh["header.span_seconds"] { expectEqual(String(format: fmt, 30), "30 秒") }
    if let fmt = en["header.span_minutes"] { expectEqual(String(format: fmt, 2), "2m") }
    if let fmt = zh["header.span_minutes"] { expectEqual(String(format: fmt, 2), "2 分钟") }

    if let fmt = en["update.error_body"] {
        let enErr = String(format: fmt, "timeout")
        expect(enErr.contains("timeout") && !enErr.contains("%@"), "en update.error_body must substitute argument")
    }
    if let fmt = zh["update.error_body"] {
        let zhErr = String(format: fmt, "timeout")
        expect(zhErr.contains("timeout") && !zhErr.contains("%@"), "zh-Hans update.error_body must substitute argument")
    }
    if let fmt = en["settings.launch_at_login_error"] {
        let enLoginErr = String(format: fmt, "denied")
        expect(enLoginErr.contains("denied") && !enLoginErr.contains("%@"), "en settings.launch_at_login_error must substitute argument")
    }
    if let fmt = zh["settings.launch_at_login_error"] {
        let zhLoginErr = String(format: fmt, "denied")
        expect(zhLoginErr.contains("denied") && !zhLoginErr.contains("%@"), "zh-Hans settings.launch_at_login_error must substitute argument")
    }
}

@main
struct RegressionTests {
    static func main() {
        testSpeedFormatter()
        testSpeedHistoryBuffer()
        testWaveSparklineScale()
        testSparklineScrubSample()
        testMenuHeaderViewInteractiveScrubbing()
        testSettingsStorePersistenceAndFallbacks()
        testStatusBarRendererOffscreenRendering()
        testLocalizationResourcesContract()
        testNetworkMonitorSampling()
        testUpdateCheckerVersionsAndParsing()
        testUpdateCheckerStateCallbacks()
        testUpdateCheckerScheduling()
        testSleepLifecycleStateMachine()

        if failedMessages.isEmpty {
            print("Wave regression tests passed (\(passedCount) assertions).")
            exit(0)
        } else {
            fputs("Wave regression tests FAILED (\(failedMessages.count) failure(s), \(passedCount) passed):\n", stderr)
            for msg in failedMessages {
                fputs("  - \(msg)\n", stderr)
            }
            exit(1)
        }
    }
}
