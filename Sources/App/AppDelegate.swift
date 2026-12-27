import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private struct RenderSnapshot: Equatable {
        let uploadText: String
        let downloadText: String
        let arrowStyle: ArrowStyle
        let displayStyle: DisplayStyle
        let isOffline: Bool
    }

    struct MonitorConfig {
        var refreshInterval: TimeInterval
        var unitMode: SpeedUnitMode
        var displayStyle: DisplayStyle
        var arrowStyle: ArrowStyle
        var selectedInterfaceBSDName: String
        var sleepState: SleepLifecycleState
        var isMenuOpen: Bool
        var menuOpenGeneration: UInt64

        var isPausedForSleep: Bool {
            sleepState.isPaused
        }
    }

    var statusItem: NSStatusItem!
    var menu: NSMenu!
    var menuHeaderView: MenuHeaderView!
    var settingsRootItem: NSMenuItem!
    var intervalRootItem: NSMenuItem!
    var unitRootItem: NSMenuItem!
    var displayStyleRootItem: NSMenuItem!
    var arrowRootItem: NSMenuItem!
    var scopeRootItem: NSMenuItem!
    var scopeSubmenu: NSMenu!
    var launchAtLoginItem: NSMenuItem!
    var checkUpdatesItem: NSMenuItem!
    var intervalMenuItems: [NSMenuItem] = []
    var unitMenuItems: [NSMenuItem] = []
    var displayStyleMenuItems: [NSMenuItem] = []
    var arrowMenuItems: [NSMenuItem] = []
    enum MenuAccessoryEmphasis {
        case subtle
        case secondary
    }
    enum MenuItemAccessory {
        case text(String, emphasis: MenuAccessoryEmphasis)
        case arrowPreview(ArrowStyle)
        case wavePreview
    }
    enum MenuItemHighlightState {
        case normal
        case active
        case inactiveParent
    }
    var menuTitleParts: [ObjectIdentifier: (label: String, accessory: MenuItemAccessory, isMuted: Bool)] = [:]
    var highlightedItemsByMenu: [ObjectIdentifier: NSMenuItem] = [:]
    /// Tracks open submenus the pointer has already entered so moving onto a separator or blank space
    /// (`willHighlight(nil)`) never mistakenly flips the grey inactive-parent row back to blue-pill white text.
    var enteredSubmenus: Set<ObjectIdentifier> = []

    let settings = SettingsStore()
    let monitor = NetworkMonitor()
    let updateChecker = UpdateChecker()
    private var isPresentingUpdateAlert = false
    private var dailyUpdateTimer: DispatchSourceTimer?
    private var wakeUpdateWorkItem: DispatchWorkItem?

    /// Dedicated utility-QoS serial queue (scheduled on Efficiency Cores on Apple Silicon).
    let monitorQueue = DispatchQueue(label: "com.wave.monitor", qos: .utility)
    private static let wakeDisplayRecheckDelay: TimeInterval = 1.5
    private var monitorTimer: DispatchSourceTimer?
    private var wakeDisplayRecheckWorkItem: DispatchWorkItem?
    var monitorConfig: MonitorConfig!
    private var lastRenderedSnapshot: RenderSnapshot?
    private var lastUploadRate: Double = 0
    private var lastDownloadRate: Double = 0
    var consecutiveSampleFailures: Int = 0
    var isMainMenuOpenOnMain: Bool = false
    var menuOpenGenerationOnMain: UInt64 = 0
    var lastNetworkInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: nil,
        bsdName: nil,
        localIPv4: nil
    )
    var speedHistory = SpeedHistoryBuffer(capacity: 60)
    var lastBuiltScopeInterfaces: [PhysicalInterfaceStatus]?
    var lastBuiltScopeSelection: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitorConfig = MonitorConfig(
            refreshInterval: settings.refreshInterval,
            unitMode: settings.unitMode,
            displayStyle: settings.displayStyle,
            arrowStyle: settings.arrowStyle,
            selectedInterfaceBSDName: settings.selectedInterfaceBSDName,
            sleepState: SleepLifecycleState(),
            isMenuOpen: false,
            menuOpenGeneration: 0
        )

        setupStatusItem()
        setupMenu()
        observeSystemLifecycle()

        let initialNetworkInfo = monitor.activeNetworkInfo(onlyInterfaceBSDName: settings.selectedInterfaceBSDName)
        lastNetworkInfo = initialNetworkInfo

        let initialZeroText = (settings.displayStyle == .wave)
            ? ""
            : SpeedFormatter.formatRate(0, mode: settings.unitMode, displayStyle: settings.displayStyle)
        let initialSnapshot = RenderSnapshot(
            uploadText: initialZeroText,
            downloadText: initialZeroText,
            arrowStyle: settings.arrowStyle,
            displayStyle: settings.displayStyle,
            isOffline: initialNetworkInfo.isOffline
        )
        applyRenderSnapshotOnMain(initialSnapshot)
        menuHeaderView.update(snapshot: MenuHeaderSnapshot(
            history: speedHistory.chronologicalPoints(),
            currentUploadBytesPerSec: 0,
            currentDownloadBytesPerSec: 0,
            refreshInterval: settings.refreshInterval,
            windowSeconds: Double(speedHistory.capacity) * settings.refreshInterval,
            networkInfo: initialNetworkInfo,
            unitMode: settings.unitMode,
            arrowStyle: settings.arrowStyle
        ))

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.lastRenderedSnapshot = initialSnapshot
            self.monitor.startPathMonitoring(on: self.monitorQueue) { [weak self] in
                self?.handleTopologyChangeOnMonitorQueue()
            }
            _ = self.monitor.sample(
                expectedInterval: self.monitorConfig.refreshInterval,
                onlyInterfaceBSDName: self.monitorConfig.selectedInterfaceBSDName
            )
            let initialInterfaces = self.monitor.currentInterfaceStatuses()
            DispatchQueue.main.async {
                self.rebuildScopeSubmenuOnMain(allInterfaces: initialInterfaces)
            }
            self.rescheduleTimerOnMonitorQueue(fastFirstTick: true)
        }

        // Reschedule the next automatic check whenever a check completes or runs early.
        updateChecker.onScheduleNextCheck = { [weak self] delay in
            self?.scheduleNextAutomaticUpdateCheck(after: delay)
        }
        // Keep the open menu item synchronized whenever update checking starts or finishes.
        updateChecker.onCheckingStateChanged = { [weak self] _ in
            self?.refreshUpdateMenuItemOnMain()
        }
        // Check once shortly after launch; completion automatically schedules the next 24h check (or 1h retry on failure).
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.triggerAutomaticUpdateCheck(force: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakeUpdateWorkItem?.cancel()
        wakeUpdateWorkItem = nil
        dailyUpdateTimer?.cancel()
        dailyUpdateTimer = nil
        monitorQueue.sync {
            cancelWakeDisplayRecheckOnMonitorQueue()
            monitorTimer?.cancel()
            monitorTimer = nil
            monitor.stopPathMonitoring()
        }
    }

    // MARK: - Status Bar & Menu Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: StatusBarRenderer.itemWidth(for: settings.displayStyle))
        statusItem.autosaveName = "com.wave.statusItem"
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
        }
    }

    // MARK: - System Lifecycle

    private func observeSystemLifecycle() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleSystemSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleSystemWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleDisplaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleDisplayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    // MARK: - Background Monitor Queue

    func rescheduleTimerOnMonitorQueue(fastFirstTick: Bool = false) {
        monitorTimer?.cancel()
        monitorTimer = nil

        guard !monitorConfig.isPausedForSleep else { return }

        let interval = monitorConfig.refreshInterval
        if fastFirstTick && interval > 0.5 {
            let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
            timer.schedule(deadline: .now() + 0.5, leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.tickOnMonitorQueue()
                self.rescheduleTimerOnMonitorQueue(fastFirstTick: false)
            }
            timer.resume()
            monitorTimer = timer
            return
        }

        let leewayMs = max(100, Int(interval * 150))

        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(leewayMs)
        )
        timer.setEventHandler { [weak self] in
            self?.tickOnMonitorQueue()
        }
        timer.resume()
        monitorTimer = timer
    }

    /// Filters sub-1 KB/s background protocol chatter to zero while preserving exact measured rates.
    private func filteredRate(_ raw: Double) -> Double {
        raw >= SpeedFormatter.noiseFloorBytesPerSec ? raw : 0
    }

    func makeMenuHeaderSnapshotOnMonitorQueue() -> MenuHeaderSnapshot {
        MenuHeaderSnapshot(
            history: speedHistory.chronologicalPoints(),
            currentUploadBytesPerSec: lastUploadRate,
            currentDownloadBytesPerSec: lastDownloadRate,
            refreshInterval: monitorConfig.refreshInterval,
            windowSeconds: Double(speedHistory.capacity) * monitorConfig.refreshInterval,
            networkInfo: lastNetworkInfo,
            unitMode: monitorConfig.unitMode,
            arrowStyle: monitorConfig.arrowStyle
        )
    }

    private func handleTopologyChangeOnMonitorQueue() {
        guard !monitorConfig.isPausedForSleep else { return }
        let info = monitor.activeNetworkInfo(onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName)
        let wasOffline = lastNetworkInfo.isOffline
        lastNetworkInfo = info

        if info.isOffline {
            lastUploadRate = 0
            lastDownloadRate = 0
        }

        var statusSnapshotToRender: RenderSnapshot?
        if info.isOffline != wasOffline {
            let candidate = makeRenderSnapshotOnMonitorQueue(
                uploadRate: lastUploadRate,
                downloadRate: lastDownloadRate,
                isOffline: info.isOffline
            )
            if candidate != lastRenderedSnapshot {
                lastRenderedSnapshot = candidate
                statusSnapshotToRender = candidate
            }
        }

        let headerSnapshot = monitorConfig.isMenuOpen ? makeMenuHeaderSnapshotOnMonitorQueue() : nil
        let allInterfaces = monitorConfig.isMenuOpen ? monitor.currentInterfaceStatuses() : nil
        let generation = monitorConfig.menuOpenGeneration

        guard statusSnapshotToRender != nil || headerSnapshot != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let statusSnapshotToRender {
                self.applyRenderSnapshotOnMain(statusSnapshotToRender)
            }
            if let headerSnapshot, self.isMainMenuOpenOnMain, self.menuOpenGenerationOnMain == generation {
                self.menuHeaderView.update(snapshot: headerSnapshot)
                if let allInterfaces {
                    self.rebuildScopeSubmenuOnMain(allInterfaces: allInterfaces)
                }
            }
        }
    }

    private func makeRenderSnapshotOnMonitorQueue(
        uploadRate: Double,
        downloadRate: Double,
        isOffline: Bool
    ) -> RenderSnapshot {
        let uploadStr: String
        let downloadStr: String
        if monitorConfig.displayStyle == .wave {
            uploadStr = ""
            downloadStr = ""
        } else {
            uploadStr = SpeedFormatter.formatRate(
                uploadRate,
                mode: monitorConfig.unitMode,
                displayStyle: monitorConfig.displayStyle
            )
            downloadStr = SpeedFormatter.formatRate(
                downloadRate,
                mode: monitorConfig.unitMode,
                displayStyle: monitorConfig.displayStyle
            )
        }

        return RenderSnapshot(
            uploadText: uploadStr,
            downloadText: downloadStr,
            arrowStyle: monitorConfig.arrowStyle,
            displayStyle: monitorConfig.displayStyle,
            isOffline: isOffline
        )
    }

    private func tickOnMonitorQueue() {
        guard !monitorConfig.isPausedForSleep else { return }

        let sample: SpeedSample
        switch monitor.sample(
            expectedInterval: monitorConfig.refreshInterval,
            onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName
        ) {
        case .readFailed:
            consecutiveSampleFailures += 1
            if consecutiveSampleFailures == 3 {
                monitor.resetBaseline()
                speedHistory.clear()
                resetDisplayedRatesOnMonitorQueue()
            }
            return

        case .intervalTooShort:
            consecutiveSampleFailures = 0
            return

        case .baselineEstablished(let networkInfo):
            consecutiveSampleFailures = 0
            resetDisplayedRatesOnMonitorQueue(networkInfo: networkInfo)
            return

        case .timeGapExceeded(let networkInfo):
            consecutiveSampleFailures = 0
            speedHistory.clear()
            resetDisplayedRatesOnMonitorQueue(networkInfo: networkInfo)
            return

        case .sample(let validSample):
            consecutiveSampleFailures = 0
            sample = validSample
        }

        lastNetworkInfo = sample.networkInfo

        let uploadRate: Double
        let downloadRate: Double
        if sample.networkInfo.isOffline {
            uploadRate = 0
            downloadRate = 0
        } else {
            uploadRate = filteredRate(sample.uploadBytesPerSec)
            downloadRate = filteredRate(sample.downloadBytesPerSec)
        }

        lastUploadRate = uploadRate
        lastDownloadRate = downloadRate
        speedHistory.append(upload: uploadRate, download: downloadRate)
        publishCurrentRatesOnMonitorQueue()
    }

    func rerenderLastRatesOnMonitorQueue() {
        publishCurrentRatesOnMonitorQueue()
    }

    func resetDisplayedRatesOnMonitorQueue(networkInfo: ActiveNetworkInfo? = nil) {
        lastUploadRate = 0
        lastDownloadRate = 0
        lastNetworkInfo = networkInfo ?? monitor.activeNetworkInfo(onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName)
        publishCurrentRatesOnMonitorQueue()
    }

    /// Single render-dispatch path from `monitorQueue` to the main thread with snapshot deduplication
    /// and menu-open generation gating (zero main-thread wakeups when status text is unchanged and menu is closed).
    private func publishCurrentRatesOnMonitorQueue() {
        let snapshot = makeRenderSnapshotOnMonitorQueue(
            uploadRate: lastUploadRate,
            downloadRate: lastDownloadRate,
            isOffline: lastNetworkInfo.isOffline
        )
        let statusChanged = (snapshot != lastRenderedSnapshot)
        if statusChanged {
            lastRenderedSnapshot = snapshot
        }
        let headerSnapshot = monitorConfig.isMenuOpen ? makeMenuHeaderSnapshotOnMonitorQueue() : nil
        let generation = monitorConfig.menuOpenGeneration
        guard statusChanged || headerSnapshot != nil else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if statusChanged {
                self.applyRenderSnapshotOnMain(snapshot)
            }
            if let headerSnapshot, self.isMainMenuOpenOnMain, self.menuOpenGenerationOnMain == generation {
                self.menuHeaderView.update(snapshot: headerSnapshot)
            }
        }
    }

    // MARK: - Main Thread UI Updates

    private func applyRenderSnapshotOnMain(_ snapshot: RenderSnapshot) {
        let targetWidth = StatusBarRenderer.itemWidth(for: snapshot.displayStyle)
        if abs(statusItem.length - targetWidth) > 0.1 {
            statusItem.length = targetWidth
        }
        statusItem.button?.image = StatusBarRenderer.render(
            uploadText: snapshot.uploadText,
            downloadText: snapshot.downloadText,
            arrowStyle: snapshot.arrowStyle,
            displayStyle: snapshot.displayStyle,
            isOffline: snapshot.isOffline
        )
    }

    /// Returns whether every online display (including external displays in clamshell mode) is asleep,
    /// or `nil` if CoreGraphics display status could not be queried reliably.
    static func areAllOnlineDisplaysAsleep() -> Bool? {
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success else {
            return nil
        }
        guard displayCount > 0 else {
            // Treat 0 online displays (headless Mac or external monitor mid-handshake during wake)
            // as unknown rather than asleep so monitoring never locks permanently at 0 KB/s.
            return nil
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        var actualCount: UInt32 = 0
        guard CGGetOnlineDisplayList(displayCount, &displays, &actualCount) == .success, actualCount > 0 else {
            return nil
        }
        for i in 0..<Int(actualCount) {
            if CGDisplayIsAsleep(displays[i]) == 0 {
                return false
            }
        }
        return true
    }

    private func pauseForSleepOnMonitorQueue() {
        consecutiveSampleFailures = 0
        speedHistory.clear()
        rescheduleTimerOnMonitorQueue()
        monitor.stopPathMonitoring()
        resetDisplayedRatesOnMonitorQueue()
        DispatchQueue.main.async { [weak self] in
            self?.wakeUpdateWorkItem?.cancel()
            self?.wakeUpdateWorkItem = nil
            self?.dailyUpdateTimer?.cancel()
            self?.dailyUpdateTimer = nil
        }
    }

    func resumeFromSleepOnMonitorQueue() {
        consecutiveSampleFailures = 0
        speedHistory.clear()
        monitor.startPathMonitoring(on: monitorQueue) { [weak self] in
            self?.handleTopologyChangeOnMonitorQueue()
        }
        monitor.resetBaseline()
        _ = monitor.sample(
            expectedInterval: monitorConfig.refreshInterval,
            onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName
        )
        resetDisplayedRatesOnMonitorQueue()
        rescheduleTimerOnMonitorQueue(fastFirstTick: true)

        // Re-check after wake only if the scheduled check (24h normal or 1h retry) is due;
        // otherwise UpdateChecker reschedules the exact remaining time.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.wakeUpdateWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.triggerAutomaticUpdateCheck(force: false)
            }
            self.wakeUpdateWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: work)
        }
    }

    private func cancelWakeDisplayRecheckOnMonitorQueue() {
        wakeDisplayRecheckWorkItem?.cancel()
        wakeDisplayRecheckWorkItem = nil
    }

    private func scheduleWakeDisplayRecheckOnMonitorQueue() {
        cancelWakeDisplayRecheckOnMonitorQueue()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wakeDisplayRecheckWorkItem = nil
            guard self.monitorConfig.sleepState.needsWakeDisplayRecheck else { return }
            let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
            self.applySleepLifecycleEventOnMonitorQueue(.wakeDisplayRecheck(allDisplaysAsleep: allDisplaysAsleep))
        }
        wakeDisplayRecheckWorkItem = work
        monitorQueue.asyncAfter(deadline: .now() + Self.wakeDisplayRecheckDelay, execute: work)
    }

    private func applySleepLifecycleEventOnMonitorQueue(_ event: SleepLifecycleEvent) {
        if case .systemWillSleep = event {
            cancelWakeDisplayRecheckOnMonitorQueue()
        } else if case .displayDidSleep = event {
            cancelWakeDisplayRecheckOnMonitorQueue()
        }

        switch monitorConfig.sleepState.apply(event) {
        case .pause:
            pauseForSleepOnMonitorQueue()
        case .resume:
            resumeFromSleepOnMonitorQueue()
        case .unchanged:
            break
        }

        if !monitorConfig.sleepState.needsWakeDisplayRecheck {
            cancelWakeDisplayRecheckOnMonitorQueue()
        } else if case .systemDidWake = event {
            scheduleWakeDisplayRecheckOnMonitorQueue()
        }
    }

    @objc private func handleSystemSleep() {
        monitorQueue.async { [weak self] in
            self?.applySleepLifecycleEventOnMonitorQueue(.systemWillSleep)
        }
    }

    @objc private func handleDisplaySleep() {
        monitorQueue.async { [weak self] in
            self?.applySleepLifecycleEventOnMonitorQueue(.displayDidSleep)
        }
    }

    @objc private func handleSystemWake() {
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        monitorQueue.async { [weak self] in
            self?.applySleepLifecycleEventOnMonitorQueue(.systemDidWake(allDisplaysAsleep: allDisplaysAsleep))
        }
    }

    @objc private func handleDisplayWake() {
        monitorQueue.async { [weak self] in
            self?.applySleepLifecycleEventOnMonitorQueue(.displayDidWake)
        }
    }

    @objc private func handleScreenParametersChanged() {
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        monitorQueue.async { [weak self] in
            self?.applySleepLifecycleEventOnMonitorQueue(.screenParametersChanged(allDisplaysAsleep: allDisplaysAsleep))
        }
    }

    private func scheduleNextAutomaticUpdateCheck(after delay: TimeInterval) {
        dailyUpdateTimer?.cancel()
        dailyUpdateTimer = nil

        let clampedDelay = max(1.0, delay)
        let leewaySeconds = min(600, max(1, Int(clampedDelay * 0.05)))
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(
            deadline: .now() + clampedDelay,
            leeway: .seconds(leewaySeconds)
        )
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.dailyUpdateTimer?.cancel()
            self.dailyUpdateTimer = nil
            self.triggerAutomaticUpdateCheck(force: false)
        }
        timer.resume()
        dailyUpdateTimer = timer
    }

    @objc func handleCheckUpdatesClick() {
        if let release = updateChecker.freshAvailableRelease() {
            presentUpdateAvailableAlert(release)
            return
        }

        updateChecker.checkManually { [weak self] result in
            guard let self else { return }
            switch result {
            case .updateAvailable(let release):
                self.presentUpdateAvailableAlert(release)
            case .upToDate(let currentVersion):
                self.presentUpToDateAlert(currentVersion: currentVersion)
            case .failed(let message):
                self.presentUpdateErrorAlert(message: message)
            }
        }
    }

    private func triggerAutomaticUpdateCheck(force: Bool) {
        monitorQueue.async { [weak self] in
            guard let self, !self.monitorConfig.isPausedForSleep else { return }
            // Silent check: when a newer release exists, `onCheckingStateChanged` updates the menu item with the blue update dot
            // without interrupting the user with a focus-stealing modal dialog.
            self.updateChecker.checkAutomatically(force: force) { _ in }
        }
    }

    private func presentUpdateAvailableAlert(_ release: ReleaseInfo) {
        guard !isPresentingUpdateAlert else { return }
        isPresentingUpdateAlert = true
        defer { isPresentingUpdateAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("update.window_available_title")
        let versionLine = "v\(updateChecker.currentVersion) → v\(release.version)"
        alert.informativeText = release.notes.isEmpty
            ? versionLine
            : "\(versionLine)\n\n\(release.notes)"
        alert.addButton(withTitle: L("update.download"))
        let laterButton = alert.addButton(withTitle: L("update.later"))
        laterButton.keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("update.skip"))

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(release.releaseURL)
        case .alertThirdButtonReturn:
            updateChecker.skipVersion(release.version)
            refreshUpdateMenuItemOnMain()
        default:
            break
        }
    }

    private func presentUpToDateAlert(currentVersion: String) {
        guard !isPresentingUpdateAlert else { return }
        isPresentingUpdateAlert = true
        defer { isPresentingUpdateAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("update.up_to_date_title")
        alert.informativeText = "v\(currentVersion)"
        alert.addButton(withTitle: L("alert.ok"))

        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentUpdateErrorAlert(message: String) {
        guard !isPresentingUpdateAlert else { return }
        isPresentingUpdateAlert = true
        defer { isPresentingUpdateAlert = false }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("update.error_title")
        alert.informativeText = String(format: L("update.error_body"), message)
        alert.addButton(withTitle: L("update.open_releases"))
        let okButton = alert.addButton(withTitle: L("alert.ok"))
        okButton.keyEquivalent = "\u{1b}"

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
        }
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
}
