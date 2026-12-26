import Cocoa

/// Top status strip showing colored-arrow live speeds at rest, and seamlessly switching in-place
/// to exact hovered sample speeds + borderless relative-time text while scrubbing the sparkline.
private final class TopStatusStripView: NSView {
    /// Symmetric arrow opacities for Upload and Download (active / idle / offline-or-unrecorded).
    private static let activeArrowAlpha: CGFloat = 0.95
    private static let idleArrowAlpha: CGFloat = 0.65
    private static let mutedArrowAlpha: CGFloat = 0.30

    private(set) var uploadText: String = "0 KB/s"
    private(set) var downloadText: String = "0 KB/s"
    private(set) var isUploadActive: Bool = false
    private(set) var isDownloadActive: Bool = false
    private(set) var isMutedState: Bool = false
    private(set) var badgeText: String? = nil
    private var arrowStyle: ArrowStyle = .arrow

    private var liveUploadBytesPerSec: Double = 0
    private var liveDownloadBytesPerSec: Double = 0
    private var isOffline: Bool = false
    private var unitMode: SpeedUnitMode = .bytes
    private var refreshInterval: TimeInterval = 1.0
    private var windowSeconds: TimeInterval = 60.0
    private var scrubState: SparklineScrubState?

    var debugScrubElapsedSeconds: TimeInterval? {
        scrubState?.elapsedSeconds
    }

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

    // MARK: - Internal Test Inspection Hooks

    struct DebugDisplayState: Equatable {
        let uploadText: String
        let downloadText: String
        let isUploadActive: Bool
        let isDownloadActive: Bool
        let isMutedState: Bool
        let badgeText: String?
        let scrubElapsedSeconds: TimeInterval?
        let hoveredIndex: Int?
        let isScrubbing: Bool
        let isFrozen: Bool
    }

    var debugDisplayState: DebugDisplayState {
        DebugDisplayState(
            uploadText: topStrip.uploadText,
            downloadText: topStrip.downloadText,
            isUploadActive: topStrip.isUploadActive,
            isDownloadActive: topStrip.isDownloadActive,
            isMutedState: topStrip.isMutedState,
            badgeText: topStrip.badgeText,
            scrubElapsedSeconds: topStrip.debugScrubElapsedSeconds,
            hoveredIndex: sparklineView.hoveredIndex,
            isScrubbing: sparklineView.isScrubbing,
            isFrozen: sparklineView.isFrozen
        )
    }

    var debugSparklineRedrawCount: Int {
        sparklineView.debugRedrawCount
    }

    func simulateSparklineHover(atPlotX plotX: CGFloat) {
        sparklineView.updateHover(atLocalPoint: NSPoint(x: plotX, y: sparklineView.bounds.midY))
    }

    func simulateSparklineExit() {
        sparklineView.clearHoverIfNeeded()
    }
}
