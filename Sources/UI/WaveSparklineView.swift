import Cocoa

/// Borderless symmetric dual-baseline mirror sparkline floating directly on macOS Liquid Glass:
/// twin 0.5 pt pixel-symmetric baselines separated by an 8 pt breathing channel (`36 pt` upload upward + `8 pt` gap + `36 pt` download downward),
/// shared `36 pt` logarithmic scale (`WaveSparklineScale`), two-stop outward fills, and slot-snapped hover freeze scrubbing.
final class WaveSparklineView: NSView {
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
    /// First recorded sample index (single source of truth shared between slope calculation and path rendering).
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
    private(set) var hoveredIndex: Int?
    private(set) var debugRedrawCount: Int = 0
    private var hasDrawnIdleFrame = false

    private func requestRedraw() {
        debugRedrawCount &+= 1
        needsDisplay = true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isScrubbing: Bool {
        hoveredIndex != nil
    }

    var isFrozen: Bool {
        pendingLivePoints != nil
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
        // Release the freeze immediately if the incoming history has been cleared (no recorded samples) so stale frames never linger.
        if isScrubbing &&
            (cachedHasUploadActivity || cachedHasDownloadActivity) &&
            points.contains(where: \.isRecorded) {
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
            requestRedraw()
        }
        emitScrubState()
    }

    func resetTransientState() {
        pendingLivePoints = nil
        hasDrawnIdleFrame = false
        if hoveredIndex != nil {
            hoveredIndex = nil
            requestRedraw()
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
        updateHover(atLocalPoint: convert(event.locationInWindow, from: nil))
    }

    func updateHover(atLocalPoint local: NSPoint) {
        guard bounds.contains(local), points.count >= 2 else {
            clearHoverIfNeeded()
            return
        }
        let (plotLeft, plotRight) = plotHorizontalSpan
        guard let nextIdx = SparklineScrubSample.nearestIndex(
            forX: local.x,
            plotLeft: plotLeft,
            plotRight: plotRight,
            pointCount: points.count
        ) else {
            clearHoverIfNeeded()
            return
        }
        guard hoveredIndex != nextIdx else { return }

        let prevWasRecorded = hoveredIndex.map { $0 >= 0 && $0 < points.count && points[$0].isRecorded } ?? false
        let nextIsRecorded = points[nextIdx].isRecorded
        hoveredIndex = nextIdx
        if (cachedHasUploadActivity || cachedHasDownloadActivity) && (prevWasRecorded || nextIsRecorded) {
            requestRedraw()
        }
        emitScrubState()
    }

    func clearHoverIfNeeded() {
        guard hoveredIndex != nil else { return }
        hoveredIndex = nil
        onScrubChange?(nil)

        let livePoints = pendingLivePoints ?? self.points
        pendingLivePoints = nil
        applyLivePoints(livePoints)
    }

    private func emitScrubState() {
        guard let idx = hoveredIndex, points.count >= 2 else {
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
            index: idx,
            plotLeft: plotLeft,
            plotRight: plotRight,
            points: points,
            uploadHeightsPt: cachedUploadHeightsPt,
            uploadActiveRuns: cachedUploadActiveRuns,
            downloadHeightsPt: cachedDownloadHeightsPt,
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

        let sampleTimestamp = points[sample.index].timestamp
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

        let activeScrub: SparklineScrubSample? = hoveredIndex.flatMap { idx in
            SparklineScrubSample.resolve(
                index: idx,
                plotLeft: plotLeft,
                plotRight: plotRight,
                points: points,
                uploadHeightsPt: cachedUploadHeightsPt,
                uploadActiveRuns: cachedUploadActiveRuns,
                downloadHeightsPt: cachedDownloadHeightsPt,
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
