import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private struct RenderSnapshot: Equatable {
        let uploadText: String
        let downloadText: String
        let arrowStyle: ArrowStyle
    }

    private struct MonitorConfig {
        var refreshInterval: TimeInterval
        var unitMode: SpeedUnitMode
        var arrowStyle: ArrowStyle
        var selectedInterfaceBSDName: String
        var isScreenAsleep: Bool
    }

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var intervalRootItem: NSMenuItem!
    private var unitRootItem: NSMenuItem!
    private var arrowRootItem: NSMenuItem!
    private var scopeRootItem: NSMenuItem!
    private var scopeSubmenu: NSMenu!
    private var launchAtLoginItem: NSMenuItem!
    private var checkUpdatesItem: NSMenuItem!
    private var intervalMenuItems: [NSMenuItem] = []
    private var unitMenuItems: [NSMenuItem] = []
    private var arrowMenuItems: [NSMenuItem] = []

    private let settings = SettingsStore()
    private let monitor = NetworkMonitor()
    private let updateChecker = UpdateChecker()
    private lazy var updateWindowController = UpdateWindowController()
    private var dailyUpdateTimer: DispatchSourceTimer?

    /// Dedicated utility-QoS serial queue (scheduled on Efficiency Cores on Apple Silicon).
    private let monitorQueue = DispatchQueue(label: "com.wave.monitor", qos: .utility)
    private var monitorTimer: DispatchSourceTimer?
    private var monitorConfig: MonitorConfig!
    private var lastRenderedSnapshot: RenderSnapshot?
    private var lastUploadRate: Double = 0
    private var lastDownloadRate: Double = 0
    private var uploadIdleTicks: Int = 0
    private var downloadIdleTicks: Int = 0
    private var lastBuiltScopeInterfaces: [PhysicalInterfaceStatus]?
    private var lastBuiltScopeSelection: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitorConfig = MonitorConfig(
            refreshInterval: settings.refreshInterval,
            unitMode: settings.unitMode,
            arrowStyle: settings.arrowStyle,
            selectedInterfaceBSDName: settings.selectedInterfaceBSDName,
            isScreenAsleep: false
        )

        setupStatusItem()
        setupMenu()
        observeSystemLifecycle()

        let initialSnapshot = RenderSnapshot(
            uploadText: SpeedFormatter.formatRate(0, mode: settings.unitMode),
            downloadText: SpeedFormatter.formatRate(0, mode: settings.unitMode),
            arrowStyle: settings.arrowStyle
        )
        applyRenderSnapshotOnMain(initialSnapshot)

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.lastRenderedSnapshot = initialSnapshot
            self.monitor.startPathMonitoring(on: self.monitorQueue)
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

        // Check once shortly after launch, then once every 24 hours while running.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.triggerAutomaticUpdateCheck(force: true)
        }
        startDailyUpdateTimer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        dailyUpdateTimer?.cancel()
        dailyUpdateTimer = nil
        monitorQueue.sync {
            monitorTimer?.cancel()
            monitorTimer = nil
            monitor.stopPathMonitoring()
        }
    }

    // MARK: - Status Bar & Menu Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: StatusBarRenderer.itemWidth)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
        }
    }

    private func setupMenu() {
        menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        // Refresh Interval submenu
        intervalRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let intervalSubmenu = NSMenu()
        intervalMenuItems = []
        for (index, option) in SettingsStore.supportedIntervals.enumerated() {
            let item = NSMenuItem(title: L(option.titleKey), action: #selector(selectRefreshInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            intervalSubmenu.addItem(item)
            intervalMenuItems.append(item)
        }
        intervalRootItem.submenu = intervalSubmenu
        menu.addItem(intervalRootItem)

        // Speed Unit submenu
        unitRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let unitSubmenu = NSMenu()
        unitMenuItems = []
        for (index, mode) in SpeedUnitMode.allCases.enumerated() {
            let item = NSMenuItem(title: mode.title, action: #selector(selectSpeedUnit(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            unitSubmenu.addItem(item)
            unitMenuItems.append(item)
        }
        unitRootItem.submenu = unitSubmenu
        menu.addItem(unitRootItem)

        // Arrow Style submenu
        arrowRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let arrowSubmenu = NSMenu()
        arrowMenuItems = []
        for (index, style) in ArrowStyle.allCases.enumerated() {
            let item = NSMenuItem(title: style.title, action: #selector(selectArrowStyle(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            arrowSubmenu.addItem(item)
            arrowMenuItems.append(item)
        }
        arrowRootItem.submenu = arrowSubmenu
        menu.addItem(arrowRootItem)

        // Network Interface Scope submenu (dynamically populated on open)
        scopeRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        scopeSubmenu = NSMenu()
        scopeRootItem.submenu = scopeSubmenu
        menu.addItem(scopeRootItem)

        menu.addItem(NSMenuItem.separator())

        // Launch at Login toggle
        launchAtLoginItem = NSMenuItem(title: L("settings.launch_at_login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        // Check for Updates
        checkUpdatesItem = NSMenuItem(title: L("menu.check_updates"), action: #selector(handleCheckUpdatesClick), keyEquivalent: "")
        checkUpdatesItem.target = self
        menu.addItem(checkUpdatesItem)

        menu.addItem(NSMenuItem.separator())

        // Quit
        let quitItem = NSMenuItem(title: L("menu.quit"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        refreshStaticMenuLabelsOnMain()
        statusItem.menu = menu
    }

    private func styledMenuTitle(label: String, value: String) -> NSAttributedString {
        // Omit foregroundColor on main label so AppKit automatically inverts it to white on blue hover highlight.
        let result = NSMutableAttributedString(
            string: label,
            attributes: [
                .font: NSFont.menuFont(ofSize: 13)
            ]
        )
        result.append(
            NSAttributedString(
                string: "  \(value)",
                attributes: [
                    .font: NSFont.menuFont(ofSize: 12),
                    .foregroundColor: NSColor.tertiaryLabelColor
                ]
            )
        )
        return result
    }

    private func refreshStaticMenuLabelsOnMain() {
        intervalRootItem.attributedTitle = styledMenuTitle(
            label: L("settings.refresh_interval"),
            value: settings.currentIntervalTitle
        )
        for (index, item) in intervalMenuItems.enumerated() {
            let val = SettingsStore.supportedIntervals[index].value
            item.state = abs(val - settings.refreshInterval) < 0.01 ? .on : .off
        }

        unitRootItem.attributedTitle = styledMenuTitle(
            label: L("settings.speed_unit"),
            value: settings.unitMode.shortLabel
        )
        for (index, item) in unitMenuItems.enumerated() {
            item.state = (SpeedUnitMode.allCases[index] == settings.unitMode) ? .on : .off
        }

        arrowRootItem.attributedTitle = styledMenuTitle(
            label: L("settings.arrow_style"),
            value: settings.arrowStyle.shortLabel
        )
        for (index, item) in arrowMenuItems.enumerated() {
            item.state = (ArrowStyle.allCases[index] == settings.arrowStyle) ? .on : .off
        }

        let scopeShortValue = settings.selectedInterfaceBSDName.isEmpty
            ? L("settings.interface_auto_short")
            : settings.selectedInterfaceBSDName
        scopeRootItem.attributedTitle = styledMenuTitle(
            label: L("settings.monitor_scope"),
            value: scopeShortValue
        )

        launchAtLoginItem.state = settings.isLaunchAtLoginEnabled ? .on : .off
        refreshUpdateMenuItemOnMain()
    }

    private static let updateDotImage: NSImage = {
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size, flipped: false) { _ in
            let dotSize: CGFloat = 6.5
            let rect = NSRect(
                x: (size.width - dotSize) * 0.5,
                y: (size.height - dotSize) * 0.5,
                width: dotSize,
                height: dotSize
            )
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }()

    private func refreshUpdateMenuItemOnMain() {
        if updateChecker.isChecking {
            checkUpdatesItem.state = .off
            checkUpdatesItem.onStateImage = nil
            checkUpdatesItem.attributedTitle = nil
            checkUpdatesItem.title = L("menu.checking_updates")
            checkUpdatesItem.isEnabled = false
        } else if let release = updateChecker.availableRelease,
                  updateChecker.skippedVersion != release.version {
            checkUpdatesItem.onStateImage = Self.updateDotImage
            checkUpdatesItem.state = .on
            checkUpdatesItem.title = ""
            checkUpdatesItem.attributedTitle = styledMenuTitle(
                label: L("menu.update_available_label"),
                value: "v\(release.version)"
            )
            checkUpdatesItem.isEnabled = true
        } else {
            checkUpdatesItem.state = .off
            checkUpdatesItem.onStateImage = nil
            checkUpdatesItem.title = ""
            checkUpdatesItem.attributedTitle = styledMenuTitle(
                label: L("menu.check_updates"),
                value: "v\(updateChecker.currentVersion)"
            )
            checkUpdatesItem.isEnabled = true
        }
    }

    private func rebuildScopeSubmenuOnMain(allInterfaces: [PhysicalInterfaceStatus]) {
        let selected = settings.selectedInterfaceBSDName
        if lastBuiltScopeInterfaces == allInterfaces && lastBuiltScopeSelection == selected {
            return
        }
        lastBuiltScopeInterfaces = allInterfaces
        lastBuiltScopeSelection = selected

        scopeSubmenu.removeAllItems()

        let autoItem = NSMenuItem(
            title: L("settings.interface_auto"),
            action: #selector(selectInterfaceScope(_:)),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.representedObject = ""
        autoItem.state = selected.isEmpty ? .on : .off
        scopeSubmenu.addItem(autoItem)

        if !allInterfaces.isEmpty {
            scopeSubmenu.addItem(NSMenuItem.separator())
        }

        for status in allInterfaces {
            let item = NSMenuItem(title: "", action: #selector(selectInterfaceScope(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = status.info.bsdName
            item.state = (selected == status.info.bsdName) ? .on : .off

            let dotColor: NSColor = status.isConnected ? .systemGreen : .tertiaryLabelColor
            let attributed = NSMutableAttributedString(
                string: "● ",
                attributes: [
                    .foregroundColor: dotColor,
                    .font: NSFont.menuFont(ofSize: 10),
                    .baselineOffset: 1.0
                ]
            )
            // Omit foregroundColor on interface name so AppKit auto-inverts on hover highlight.
            attributed.append(
                NSAttributedString(
                    string: status.info.labeledName,
                    attributes: [
                        .font: NSFont.menuFont(ofSize: 13)
                    ]
                )
            )
            item.attributedTitle = attributed
            scopeSubmenu.addItem(item)
        }

        if !selected.isEmpty, !allInterfaces.contains(where: { $0.info.bsdName == selected }) {
            scopeSubmenu.addItem(NSMenuItem.separator())
            let missingItem = NSMenuItem(
                title: "\(selected) · \(L("status.not_found"))",
                action: nil,
                keyEquivalent: ""
            )
            missingItem.state = .on
            missingItem.isEnabled = false
            scopeSubmenu.addItem(missingItem)
        }
    }

    // MARK: - System Lifecycle

    private func observeSystemLifecycle() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    // MARK: - Background Monitor Queue

    private func rescheduleTimerOnMonitorQueue(fastFirstTick: Bool = false) {
        monitorTimer?.cancel()
        monitorTimer = nil

        guard !monitorConfig.isScreenAsleep else { return }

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

    /// Instant response on spikes; light decay on abrupt drops so short intervals glide instead of flickering.
    private func smoothRate(
        raw: Double,
        previous: Double,
        idleTicks: inout Int,
        interval: TimeInterval
    ) -> Double {
        let floor = SpeedFormatter.noiseFloorBytesPerSec

        if raw >= floor {
            idleTicks = 0
            if raw >= previous {
                return raw
            }
            let rawWeight = (interval <= 1.0) ? 0.70 : 0.85
            return raw * rawWeight + previous * (1.0 - rawWeight)
        }

        idleTicks += 1
        // Allow at most one soft glide-down frame on fast intervals when dropping from an active burst.
        if idleTicks == 1 && interval <= 1.0 && previous >= floor * 4.0 {
            return previous * 0.35
        }
        return 0
    }

    private func tickOnMonitorQueue() {
        guard !monitorConfig.isScreenAsleep else { return }

        guard let sample = monitor.sample(
            expectedInterval: monitorConfig.refreshInterval,
            onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName
        ) else {
            return
        }

        let smoothedUpload = smoothRate(
            raw: sample.uploadBytesPerSec,
            previous: lastUploadRate,
            idleTicks: &uploadIdleTicks,
            interval: monitorConfig.refreshInterval
        )
        let smoothedDownload = smoothRate(
            raw: sample.downloadBytesPerSec,
            previous: lastDownloadRate,
            idleTicks: &downloadIdleTicks,
            interval: monitorConfig.refreshInterval
        )

        lastUploadRate = smoothedUpload
        lastDownloadRate = smoothedDownload

        let uploadStr = SpeedFormatter.formatRate(smoothedUpload, mode: monitorConfig.unitMode)
        let downloadStr = SpeedFormatter.formatRate(smoothedDownload, mode: monitorConfig.unitMode)

        let nextSnapshot = RenderSnapshot(
            uploadText: uploadStr,
            downloadText: downloadStr,
            arrowStyle: monitorConfig.arrowStyle
        )
        // Zero main-thread wakeups when displayed text is unchanged.
        guard nextSnapshot != lastRenderedSnapshot else {
            return
        }
        lastRenderedSnapshot = nextSnapshot

        DispatchQueue.main.async { [weak self] in
            self?.applyRenderSnapshotOnMain(nextSnapshot)
        }
    }

    private func rerenderLastRatesOnMonitorQueue() {
        let uploadStr = SpeedFormatter.formatRate(lastUploadRate, mode: monitorConfig.unitMode)
        let downloadStr = SpeedFormatter.formatRate(lastDownloadRate, mode: monitorConfig.unitMode)
        let snapshot = RenderSnapshot(
            uploadText: uploadStr,
            downloadText: downloadStr,
            arrowStyle: monitorConfig.arrowStyle
        )
        lastRenderedSnapshot = snapshot
        DispatchQueue.main.async { [weak self] in
            self?.applyRenderSnapshotOnMain(snapshot)
        }
    }

    private func resetDisplayedRatesOnMonitorQueue() {
        lastUploadRate = 0
        lastDownloadRate = 0
        uploadIdleTicks = 0
        downloadIdleTicks = 0
        let zeroText = SpeedFormatter.formatRate(0, mode: monitorConfig.unitMode)
        let snapshot = RenderSnapshot(
            uploadText: zeroText,
            downloadText: zeroText,
            arrowStyle: monitorConfig.arrowStyle
        )
        guard snapshot != lastRenderedSnapshot else { return }
        lastRenderedSnapshot = snapshot
        DispatchQueue.main.async { [weak self] in
            self?.applyRenderSnapshotOnMain(snapshot)
        }
    }

    // MARK: - Main Thread UI Updates

    private func applyRenderSnapshotOnMain(_ snapshot: RenderSnapshot) {
        statusItem.button?.image = StatusBarRenderer.render(
            uploadText: snapshot.uploadText,
            downloadText: snapshot.downloadText,
            arrowStyle: snapshot.arrowStyle
        )
    }

    // MARK: - Menu Delegate & Actions

    func menuWillOpen(_ menu: NSMenu) {
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitor.refreshPhysicalInterfaces()
            let allInterfaces = self.monitor.currentInterfaceStatuses()
            DispatchQueue.main.async {
                self.rebuildScopeSubmenuOnMain(allInterfaces: allInterfaces)
            }
        }
    }

    @objc private func selectRefreshInterval(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < SettingsStore.supportedIntervals.count else { return }
        let newInterval = SettingsStore.supportedIntervals[sender.tag].value
        settings.refreshInterval = newInterval
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.refreshInterval = newInterval
            self.rescheduleTimerOnMonitorQueue()
        }
    }

    @objc private func selectSpeedUnit(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < SpeedUnitMode.allCases.count else { return }
        let newMode = SpeedUnitMode.allCases[sender.tag]
        settings.unitMode = newMode
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.unitMode = newMode
            self.rerenderLastRatesOnMonitorQueue()
        }
    }

    @objc private func selectArrowStyle(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < ArrowStyle.allCases.count else { return }
        let newStyle = ArrowStyle.allCases[sender.tag]
        settings.arrowStyle = newStyle
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.arrowStyle = newStyle
            self.rerenderLastRatesOnMonitorQueue()
        }
    }

    @objc private func selectInterfaceScope(_ sender: NSMenuItem) {
        guard let bsdName = sender.representedObject as? String else { return }
        settings.selectedInterfaceBSDName = bsdName
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.selectedInterfaceBSDName = bsdName
            self.monitor.resetBaseline()
            _ = self.monitor.sample(
                expectedInterval: self.monitorConfig.refreshInterval,
                onlyInterfaceBSDName: bsdName
            )
            self.resetDisplayedRatesOnMonitorQueue()
            self.rescheduleTimerOnMonitorQueue(fastFirstTick: true)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let target = !settings.isLaunchAtLoginEnabled
        if target && settings.launchAtLoginRequiresApproval {
            settings.openLoginItemsSettings()
            launchAtLoginItem.state = settings.isLaunchAtLoginEnabled ? .on : .off
            return
        }

        do {
            try settings.setLaunchAtLogin(target)
            if target && settings.launchAtLoginRequiresApproval {
                settings.openLoginItemsSettings()
            }
        } catch {
            if target && settings.launchAtLoginRequiresApproval {
                settings.openLoginItemsSettings()
            } else {
                let alert = NSAlert()
                alert.messageText = L("alert.launch_at_login_title")
                alert.informativeText = String(format: L("settings.launch_at_login_error"), error.localizedDescription)
                alert.alertStyle = .informational
                alert.addButton(withTitle: L("alert.ok"))
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
        launchAtLoginItem.state = settings.isLaunchAtLoginEnabled ? .on : .off
    }

    @objc private func handleScreenSleep() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.isScreenAsleep = true
            self.rescheduleTimerOnMonitorQueue()
            self.resetDisplayedRatesOnMonitorQueue()
        }
    }

    @objc private func handleWake() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.isScreenAsleep = false
            self.monitor.refreshPhysicalInterfaces()
            self.monitor.resetBaseline()
            _ = self.monitor.sample(
                expectedInterval: self.monitorConfig.refreshInterval,
                onlyInterfaceBSDName: self.monitorConfig.selectedInterfaceBSDName
            )
            self.resetDisplayedRatesOnMonitorQueue()
            self.rescheduleTimerOnMonitorQueue(fastFirstTick: true)
        }

        // Re-check after wake only if 24h have elapsed since the last successful check.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
            self?.triggerAutomaticUpdateCheck(force: false)
        }
    }

    private func startDailyUpdateTimer() {
        dailyUpdateTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        let interval = UpdateChecker.automaticCheckInterval
        timer.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .seconds(600)
        )
        timer.setEventHandler { [weak self] in
            self?.triggerAutomaticUpdateCheck(force: false)
        }
        timer.resume()
        dailyUpdateTimer = timer
    }

    @objc private func handleCheckUpdatesClick() {
        if let release = updateChecker.availableRelease,
           updateChecker.skippedVersion != release.version {
            presentUpdateAvailableWindow(release)
            return
        }

        updateChecker.checkManually { [weak self] result in
            guard let self else { return }
            self.refreshUpdateMenuItemOnMain()
            switch result {
            case .updateAvailable(let release):
                self.presentUpdateAvailableWindow(release)
            case .upToDate(let currentVersion):
                self.presentUpToDateWindow(currentVersion: currentVersion)
            case .failed(let message):
                self.presentUpdateErrorWindow(message: message)
            }
        }
        refreshUpdateMenuItemOnMain()
    }

    private func triggerAutomaticUpdateCheck(force: Bool) {
        monitorQueue.async { [weak self] in
            guard let self, !self.monitorConfig.isScreenAsleep else { return }
            self.updateChecker.checkAutomatically(force: force) { [weak self] release in
                guard let self else { return }
                self.refreshUpdateMenuItemOnMain()
                if self.updateChecker.shouldAutoPrompt(for: release) {
                    self.updateChecker.markAutoPrompted(version: release.version)
                    self.presentUpdateAvailableWindow(release)
                }
            }
        }
    }

    private func presentUpdateAvailableWindow(_ release: ReleaseInfo) {
        updateWindowController.present(
            mode: .updateAvailable(currentVersion: updateChecker.currentVersion, release: release),
            onDownload: {
                NSWorkspace.shared.open(release.releaseURL)
            },
            onSkip: { [weak self] in
                guard let self else { return }
                self.updateChecker.skipVersion(release.version)
                self.refreshUpdateMenuItemOnMain()
            }
        )
    }

    private func presentUpToDateWindow(currentVersion: String) {
        updateWindowController.present(mode: .upToDate(currentVersion: currentVersion))
    }

    private func presentUpdateErrorWindow(message: String) {
        updateWindowController.present(
            mode: .error(message: message),
            onOpenReleases: {
                NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
            }
        )
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
