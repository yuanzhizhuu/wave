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
    // Round-trip analytic inverse of log scale and sub-noise-floor clamping
    expectEqual(WaveSparklineScale.bytesPerSec(forHeightPt: 0), 0)
    expectEqual(WaveSparklineScale.bytesPerSec(forHeightPt: 0.1), 0, "sub-1 KB/s height must clamp to 0")
    expectEqual(WaveSparklineScale.bytesPerSec(forHeightPt: WaveSparklineScale.minActiveHeightPt - 0.01), 0)
    expectNear(WaveSparklineScale.bytesPerSec(forHeightPt: WaveSparklineScale.minActiveHeightPt), 1024.0, tolerance: 1e-3)
    expectNear(WaveSparklineScale.bytesPerSec(forHeightPt: WaveSparklineScale.heightPt(forBytesPerSec: 1.0 * mb)), 1.0 * mb, tolerance: 1.0)
    expectNear(WaveSparklineScale.bytesPerSec(forHeightPt: 36.0), 100.0 * mb, tolerance: 1.0)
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
    points[59] = SpeedHistoryPoint(uploadBytesPerSec: 1_024, downloadBytesPerSec: 1_023.9, timestamp: 59)

    let slot30X = plotLeft + 30.0 * 4.0 // 125.0 pt

    // 1. Continuous silky cursor x is preserved (no 4 pt stepping), while sub-1 KB/s spline tail near slot 30
    //    stays strictly 0 KB/s with a quiet gray dot on the baseline (the exact screenshot bug).
    let tailX = slot30X - 1.2 // t = 0.7 on segment [29, 30], spline height ~0.16 pt (< 0.3716 pt)
    let tailSample = SparklineScrubSample.resolve(atX: tailX, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(tailSample?.x, tailX, "continuous x must be preserved for silky scrubbing")
    expectEqual(tailSample?.isUploadActive, false)
    expectEqual(tailSample?.isDownloadActive, false, "sub-1 KB/s tail must keep idle gray dot")
    expectEqual(tailSample?.downloadBytesPerSec, 0)
    expectEqual(tailSample?.downloadHeightPt, 0)
    expectEqual(tailSample?.dimsRightSide, true)

    // 2. Across the entire steep cliff [30, 31], dot active state and formatted readout stay 100% locked at every sub-pixel x.
    for step in 0...20 {
        let probeX = slot30X + CGFloat(step) * 0.2
        let s = SparklineScrubSample.resolve(atX: probeX, plotLeft: plotLeft, plotRight: plotRight, points: points)!
        expectEqual(s.x, probeX)
        expectEqual(s.isUploadActive, SpeedFormatter.isActiveRate(s.uploadBytesPerSec), "upload dot and readout must never disagree")
        expectEqual(s.isDownloadActive, SpeedFormatter.isActiveRate(s.downloadBytesPerSec), "download dot and readout must never disagree")
        if !s.isDownloadActive {
            expectEqual(s.downloadHeightPt, 0, "idle dot must sit cleanly on baseline")
            expectEqual(SpeedFormatter.formatRate(s.downloadBytesPerSec), "0 KB/s")
        } else {
            expect(s.downloadHeightPt >= WaveSparklineScale.minActiveHeightPt - 1e-9, "active dot must be above 1 KB/s floor")
            expect(SpeedFormatter.formatRate(s.downloadBytesPerSec) != "0 KB/s", "active dot must never display 0 KB/s")
        }
    }

    // 3. Exact >100 MB/s plateau preservation at slot centers and mid-segment
    let slot40X = plotLeft + 40.0 * 4.0
    let p40 = SparklineScrubSample.resolve(atX: slot40X, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectNear(p40?.downloadBytesPerSec ?? 0, 200_000_000, tolerance: 1.0, "exact >100 MB/s slot value must be preserved")
    let p40Mid = SparklineScrubSample.resolve(atX: slot40X + 2.0, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectNear(p40Mid?.downloadBytesPerSec ?? 0, 230_000_000, tolerance: 1.0, "mid-plateau >100 MB/s speed should blend cleanly")

    // 4. Unrecorded left-padding returns nil
    expectEqual(
        SparklineScrubSample.resolve(atX: plotLeft, plotLeft: plotLeft, plotRight: plotRight, points: points),
        nil,
        "unrecorded slot must not render scrub overlay"
    )

    // 5. Rightmost boundary (slot 59): exact 1 KB/s active vs 1023.9 B/s idle, and omits right-side dim mask
    let latest = SparklineScrubSample.resolve(atX: plotRight, plotLeft: plotLeft, plotRight: plotRight, points: points)
    expectEqual(latest?.x, plotRight)
    expectEqual(latest?.isUploadActive, true)
    expectEqual(latest?.isDownloadActive, false)
    expectNear(latest?.uploadBytesPerSec ?? 0, 1_024, tolerance: 1e-3)
    expectEqual(latest?.downloadBytesPerSec, 0)
    expectEqual(latest?.dimsRightSide, false, "rightmost edge should not dim right side")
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

    let realTrafficSample = monitor.evaluateSample(
        currentCounters: [
            "en0": .init(inBytes: 3_200, outBytes: 1_060), // 2000 B/s (>= 1 KB/s)
            "en5": .init(inBytes: 2_000, outBytes: 2_000)
        ],
        at: tP0.advanced(by: .seconds(2)),
        expectedInterval: 1.0
    )
    if case .sample(let s) = realTrafficSample {
        expectEqual(s.networkInfo.bsdName, "en0", "real traffic >= 1 KB/s should switch active interface")
    } else {
        expect(false, "expected sample on real traffic tick, got \(realTrafficSample)")
    }

    // 12. Non-physical PrimaryInterface (e.g., VPN utun4) safely falls back to physical IPv4 interface
    monitor.configureInterfacesForTesting(
        [wifi, ethernet],
        connected: ["en0", "en5"],
        ipv4: ["en0": "192.168.1.10", "en5": "192.168.1.20"],
        primaryBSDName: "utun4"
    )
    expectEqual(monitor.activeNetworkInfo().bsdName, "en0", "non-physical VPN PrimaryInterface must fall back to physical interface")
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

    let checker1 = UpdateChecker(defaults: defaults) { _, reply in
        pendingReply = reply
    }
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

@main
struct RegressionTests {
    static func main() {
        testSpeedFormatter()
        testSpeedHistoryBuffer()
        testWaveSparklineScale()
        testSparklineScrubSample()
        testNetworkMonitorSampling()
        testUpdateCheckerVersionsAndParsing()
        testUpdateCheckerStateCallbacks()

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
