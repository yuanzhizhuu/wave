import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private struct RenderSnapshot: Equatable {
        let uploadText: String
        let downloadText: String
        let arrowStyle: ArrowStyle
        let displayStyle: DisplayStyle
        let isOffline: Bool
    }

    private struct MonitorConfig {
        var refreshInterval: TimeInterval
        var unitMode: SpeedUnitMode
        var displayStyle: DisplayStyle
        var arrowStyle: ArrowStyle
        var selectedInterfaceBSDName: String
        var isSystemAsleep: Bool
        var isDisplayAsleep: Bool
        var isMenuOpen: Bool

        var isPausedForSleep: Bool {
            isSystemAsleep || isDisplayAsleep
        }
    }

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var menuHeaderView: MenuHeaderView!
    private var settingsRootItem: NSMenuItem!
    private var settingsSubmenu: NSMenu!
    private var intervalRootItem: NSMenuItem!
    private var unitRootItem: NSMenuItem!
    private var displayStyleRootItem: NSMenuItem!
    private var displayStyleSubmenu: NSMenu!
    private var arrowRootItem: NSMenuItem!
    private var arrowSubmenu: NSMenu!
    private var scopeRootItem: NSMenuItem!
    private var scopeSubmenu: NSMenu!
    private var launchAtLoginItem: NSMenuItem!
    private var checkUpdatesItem: NSMenuItem!
    private var intervalMenuItems: [NSMenuItem] = []
    private var unitMenuItems: [NSMenuItem] = []
    private var displayStyleMenuItems: [NSMenuItem] = []
    private var arrowMenuItems: [NSMenuItem] = []
    private enum MenuItemAccessory {
        case text(String)
        case arrowPreview(ArrowStyle, isSubmenu: Bool)
    }
    private var menuTitleParts: [ObjectIdentifier: (label: String, accessory: MenuItemAccessory)] = [:]
    private var highlightedItemsByMenu: [ObjectIdentifier: NSMenuItem] = [:]

    private let settings = SettingsStore()
    private let monitor = NetworkMonitor()
    private let updateChecker = UpdateChecker()
    private lazy var updateWindowController = UpdateWindowController()
    private var dailyUpdateTimer: DispatchSourceTimer?
    private var wakeUpdateWorkItem: DispatchWorkItem?

    /// Dedicated utility-QoS serial queue (scheduled on Efficiency Cores on Apple Silicon).
    private let monitorQueue = DispatchQueue(label: "com.wave.monitor", qos: .utility)
    private var monitorTimer: DispatchSourceTimer?
    private var monitorConfig: MonitorConfig!
    private var lastRenderedSnapshot: RenderSnapshot?
    private var lastUploadRate: Double = 0
    private var lastDownloadRate: Double = 0
    private var uploadIdleTicks: Int = 0
    private var downloadIdleTicks: Int = 0
    private var lastNetworkInfo = ActiveNetworkInfo(
        isOffline: false,
        isWiFi: true,
        interfaceDisplayName: nil,
        bsdName: nil,
        localIPv4: nil
    )
    private var speedHistory = SpeedHistoryBuffer(capacity: 60)
    private var lastBuiltScopeInterfaces: [PhysicalInterfaceStatus]?
    private var lastBuiltScopeSelection: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitorConfig = MonitorConfig(
            refreshInterval: settings.refreshInterval,
            unitMode: settings.unitMode,
            displayStyle: settings.displayStyle,
            arrowStyle: settings.arrowStyle,
            selectedInterfaceBSDName: settings.selectedInterfaceBSDName,
            isSystemAsleep: false,
            isDisplayAsleep: false,
            isMenuOpen: false
        )

        setupStatusItem()
        setupMenu()
        observeSystemLifecycle()

        let initialNetworkInfo = monitor.activeNetworkInfo(onlyInterfaceBSDName: settings.selectedInterfaceBSDName)
        lastNetworkInfo = initialNetworkInfo

        let initialSnapshot = RenderSnapshot(
            uploadText: SpeedFormatter.formatRate(0, mode: settings.unitMode, displayStyle: settings.displayStyle),
            downloadText: SpeedFormatter.formatRate(0, mode: settings.unitMode, displayStyle: settings.displayStyle),
            arrowStyle: settings.arrowStyle,
            displayStyle: settings.displayStyle,
            isOffline: initialNetworkInfo.isOffline
        )
        applyRenderSnapshotOnMain(initialSnapshot)
        menuHeaderView.update(snapshot: MenuHeaderSnapshot(
            history: speedHistory.chronologicalPoints(),
            currentUploadBytesPerSec: 0,
            currentDownloadBytesPerSec: 0,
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

        // Check once shortly after launch, then once every 24 hours while running.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.triggerAutomaticUpdateCheck(force: true)
        }
        startDailyUpdateTimer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakeUpdateWorkItem?.cancel()
        wakeUpdateWorkItem = nil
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
        statusItem = NSStatusBar.system.statusItem(withLength: StatusBarRenderer.itemWidth(for: settings.displayStyle))
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
        }
    }

    private func setupMenu() {
        menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        // Live Wave header (live color-coded speeds, 60-point dual-wave sparkline, click-to-copy physical LAN IP)
        menuHeaderView = MenuHeaderView(frame: NSRect(origin: .zero, size: MenuHeaderView.defaultSize))
        let headerItem = NSMenuItem()
        headerItem.view = menuHeaderView
        menu.addItem(headerItem)
        menu.addItem(NSMenuItem.separator())

        // Settings submenu (tucks all infrequent preferences neatly out of the primary view)
        settingsRootItem = NSMenuItem(title: L("menu.settings"), action: nil, keyEquivalent: "")
        settingsSubmenu = NSMenu()
        settingsSubmenu.autoenablesItems = false
        settingsSubmenu.delegate = self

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
        settingsSubmenu.addItem(intervalRootItem)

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
        settingsSubmenu.addItem(unitRootItem)

        // Display Style submenu (Standard / Compact)
        displayStyleRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        displayStyleSubmenu = NSMenu()
        displayStyleSubmenu.delegate = self
        displayStyleMenuItems = []
        for (index, _) in DisplayStyle.allCases.enumerated() {
            let item = NSMenuItem(title: "", action: #selector(selectDisplayStyle(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            displayStyleSubmenu.addItem(item)
            displayStyleMenuItems.append(item)
        }
        displayStyleRootItem.submenu = displayStyleSubmenu
        settingsSubmenu.addItem(displayStyleRootItem)

        // Arrow Style submenu
        arrowRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        arrowSubmenu = NSMenu()
        arrowSubmenu.delegate = self
        arrowMenuItems = []
        for (index, style) in ArrowStyle.allCases.enumerated() {
            let item = NSMenuItem(title: "", action: #selector(selectArrowStyle(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            applyArrowPreviewMenuTitle(to: item, label: style.title, style: style, isSubmenu: true)
            arrowSubmenu.addItem(item)
            arrowMenuItems.append(item)
        }
        arrowRootItem.submenu = arrowSubmenu
        settingsSubmenu.addItem(arrowRootItem)

        // Network Interface Scope submenu (dynamically populated on open)
        scopeRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        scopeSubmenu = NSMenu()
        scopeRootItem.submenu = scopeSubmenu
        settingsSubmenu.addItem(scopeRootItem)

        settingsSubmenu.addItem(NSMenuItem.separator())

        // Launch at Login toggle (pre-reserves exact checkmark gutter so toggling ON/OFF never shifts layout)
        launchAtLoginItem = NSMenuItem(title: L("settings.launch_at_login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        let stateSize = launchAtLoginItem.onStateImage?.size ?? NSSize(width: 18, height: 17)
        let emptyStateSpacer = NSImage(size: stateSize)
        emptyStateSpacer.isTemplate = false
        launchAtLoginItem.offStateImage = emptyStateSpacer
        settingsSubmenu.addItem(launchAtLoginItem)

        settingsRootItem.submenu = settingsSubmenu
        menu.addItem(settingsRootItem)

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

    private func styledMenuTitle(
        label: String,
        accessory: MenuItemAccessory,
        highlighted: Bool = false
    ) -> NSAttributedString {
        // Omit foregroundColor on main label so AppKit automatically inverts it to white on blue hover highlight.
        let result = NSMutableAttributedString(
            string: label,
            attributes: [
                .font: NSFont.menuFont(ofSize: 13)
            ]
        )
        switch accessory {
        case .text(let value):
            let valueColor: NSColor = highlighted
                ? NSColor.white.withAlphaComponent(0.78)
                : NSColor.tertiaryLabelColor
            result.append(
                NSAttributedString(
                    string: "  \(value)",
                    attributes: [
                        .font: NSFont.menuFont(ofSize: 12),
                        .foregroundColor: valueColor
                    ]
                )
            )
        case .arrowPreview(let style, let isSubmenu):
            let previewColor: NSColor
            if highlighted {
                previewColor = NSColor.white.withAlphaComponent(0.84)
            } else {
                previewColor = isSubmenu ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor
            }
            result.append(
                NSAttributedString(
                    string: "  ",
                    attributes: [.font: NSFont.menuFont(ofSize: 12)]
                )
            )
            let attachment = StatusBarRenderer.menuInlinePreviewAttachment(for: style, color: previewColor)
            result.append(NSAttributedString(attachment: attachment))
        }
        return result
    }

    private func isMenuItemHighlighted(_ item: NSMenuItem) -> Bool {
        guard item.isEnabled, let parentMenu = item.menu else { return false }
        return highlightedItemsByMenu[ObjectIdentifier(parentMenu)] === item
    }

    private func applyMenuTitle(to item: NSMenuItem, label: String, value: String) {
        let accessory = MenuItemAccessory.text(value)
        menuTitleParts[ObjectIdentifier(item)] = (label, accessory)
        item.attributedTitle = styledMenuTitle(label: label, accessory: accessory, highlighted: isMenuItemHighlighted(item))
    }

    private func applyArrowPreviewMenuTitle(
        to item: NSMenuItem,
        label: String,
        style: ArrowStyle,
        isSubmenu: Bool
    ) {
        let accessory = MenuItemAccessory.arrowPreview(style, isSubmenu: isSubmenu)
        menuTitleParts[ObjectIdentifier(item)] = (label, accessory)
        item.attributedTitle = styledMenuTitle(label: label, accessory: accessory, highlighted: isMenuItemHighlighted(item))
    }

    private func refreshStaticMenuLabelsOnMain() {
        applyMenuTitle(
            to: intervalRootItem,
            label: L("settings.refresh_interval"),
            value: settings.currentIntervalTitle
        )
        for (index, item) in intervalMenuItems.enumerated() {
            let val = SettingsStore.supportedIntervals[index].value
            item.state = abs(val - settings.refreshInterval) < 0.01 ? .on : .off
        }

        applyMenuTitle(
            to: unitRootItem,
            label: L("settings.speed_unit"),
            value: settings.displayStyle.exampleUnit(for: settings.unitMode)
        )
        for (index, item) in unitMenuItems.enumerated() {
            item.state = (SpeedUnitMode.allCases[index] == settings.unitMode) ? .on : .off
        }

        applyMenuTitle(
            to: displayStyleRootItem,
            label: L("settings.display_style"),
            value: settings.displayStyle.title
        )
        for (index, item) in displayStyleMenuItems.enumerated() {
            let style = DisplayStyle.allCases[index]
            item.state = (style == settings.displayStyle) ? .on : .off
            applyMenuTitle(
                to: item,
                label: style.title,
                value: style.exampleUnit(for: settings.unitMode)
            )
        }

        applyArrowPreviewMenuTitle(
            to: arrowRootItem,
            label: L("settings.arrow_style"),
            style: settings.arrowStyle,
            isSubmenu: false
        )
        for (index, item) in arrowMenuItems.enumerated() {
            let style = ArrowStyle.allCases[index]
            item.state = (style == settings.arrowStyle) ? .on : .off
            applyArrowPreviewMenuTitle(to: item, label: style.title, style: style, isSubmenu: true)
        }

        let scopeShortValue = settings.selectedInterfaceBSDName.isEmpty
            ? L("settings.interface_auto_short")
            : settings.selectedInterfaceBSDName
        applyMenuTitle(
            to: scopeRootItem,
            label: L("settings.monitor_scope"),
            value: scopeShortValue
        )

        launchAtLoginItem.state = settings.isLaunchAtLoginEnabled ? .on : .off
        refreshUpdateMenuItemOnMain()
    }

    private static func makeStatusDotImage(color: NSColor?, canvasSize: NSSize = NSSize(width: 10, height: 12), dotSize: CGFloat = 6.5) -> NSImage {
        let image = NSImage(size: canvasSize, flipped: false) { _ in
            guard let color else { return true }
            let rect = NSRect(
                x: (canvasSize.width - dotSize) * 0.5,
                y: (canvasSize.height - dotSize) * 0.5,
                width: dotSize,
                height: dotSize
            )
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static let updateDotImage: NSImage = makeStatusDotImage(
        color: .systemBlue,
        canvasSize: NSSize(width: 12, height: 12),
        dotSize: 6.5
    )
    private static let highlightedUpdateDotImage: NSImage = makeStatusDotImage(
        color: NSColor.white.withAlphaComponent(0.92),
        canvasSize: NSSize(width: 12, height: 12),
        dotSize: 6.5
    )

    private static let connectedDotImage: NSImage = makeStatusDotImage(color: .systemGreen)
    private static let disconnectedDotImage: NSImage = makeStatusDotImage(color: .tertiaryLabelColor)
    private static let emptyDotSpacerImage: NSImage = makeStatusDotImage(color: nil)

    private func updateCheckUpdatesDotHighlight(_ highlighted: Bool) {
        guard checkUpdatesItem.state == .on else { return }
        checkUpdatesItem.onStateImage = highlighted ? Self.highlightedUpdateDotImage : Self.updateDotImage
    }

    private func refreshUpdateMenuItemOnMain() {
        if updateChecker.isChecking {
            menuTitleParts.removeValue(forKey: ObjectIdentifier(checkUpdatesItem))
            checkUpdatesItem.state = .off
            checkUpdatesItem.onStateImage = nil
            checkUpdatesItem.attributedTitle = nil
            checkUpdatesItem.title = L("menu.checking_updates")
            checkUpdatesItem.isEnabled = false
        } else if let release = updateChecker.availableRelease,
                  updateChecker.skippedVersion != release.version {
            checkUpdatesItem.state = .on
            updateCheckUpdatesDotHighlight(isMenuItemHighlighted(checkUpdatesItem))
            checkUpdatesItem.title = ""
            checkUpdatesItem.isEnabled = true
            applyMenuTitle(
                to: checkUpdatesItem,
                label: L("menu.update_available_label"),
                value: "v\(release.version)"
            )
        } else {
            checkUpdatesItem.state = .off
            checkUpdatesItem.onStateImage = nil
            checkUpdatesItem.title = ""
            checkUpdatesItem.isEnabled = true
            applyMenuTitle(
                to: checkUpdatesItem,
                label: L("menu.check_updates"),
                value: "v\(updateChecker.currentVersion)"
            )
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
        autoItem.image = Self.emptyDotSpacerImage
        if #available(macOS 27.0, *) {
            autoItem.preferredImageVisibility = .visible
        }
        scopeSubmenu.addItem(autoItem)

        if !allInterfaces.isEmpty {
            scopeSubmenu.addItem(NSMenuItem.separator())
        }

        for status in allInterfaces {
            let item = NSMenuItem(
                title: status.info.labeledName,
                action: #selector(selectInterfaceScope(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = status.info.bsdName
            item.state = (selected == status.info.bsdName) ? .on : .off
            item.image = status.isConnected ? Self.connectedDotImage : Self.disconnectedDotImage
            if #available(macOS 27.0, *) {
                item.preferredImageVisibility = .visible
            }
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
            missingItem.image = Self.disconnectedDotImage
            if #available(macOS 27.0, *) {
                missingItem.preferredImageVisibility = .visible
            }
            scopeSubmenu.addItem(missingItem)
        }
    }

    // MARK: - System Lifecycle

    private func observeSystemLifecycle() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleSystemSleep), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleSystemWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleDisplaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleDisplayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    // MARK: - Background Monitor Queue

    private func rescheduleTimerOnMonitorQueue(fastFirstTick: Bool = false) {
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

    private func makeMenuHeaderSnapshotOnMonitorQueue() -> MenuHeaderSnapshot {
        MenuHeaderSnapshot(
            history: speedHistory.chronologicalPoints(),
            currentUploadBytesPerSec: lastUploadRate,
            currentDownloadBytesPerSec: lastDownloadRate,
            windowSeconds: Double(speedHistory.capacity) * monitorConfig.refreshInterval,
            networkInfo: lastNetworkInfo,
            unitMode: monitorConfig.unitMode,
            arrowStyle: monitorConfig.arrowStyle
        )
    }

    private func pushMenuHeaderSnapshotIfOpenOnMonitorQueue() {
        guard monitorConfig.isMenuOpen else { return }
        let headerSnapshot = makeMenuHeaderSnapshotOnMonitorQueue()
        DispatchQueue.main.async { [weak self] in
            self?.menuHeaderView.update(snapshot: headerSnapshot)
        }
    }

    private func handleTopologyChangeOnMonitorQueue() {
        guard !monitorConfig.isPausedForSleep else { return }
        let info = monitor.activeNetworkInfo(onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName)
        let wasOffline = lastNetworkInfo.isOffline
        lastNetworkInfo = info

        if info.isOffline {
            lastUploadRate = 0
            lastDownloadRate = 0
            uploadIdleTicks = 0
            downloadIdleTicks = 0
        }

        if info.isOffline != wasOffline {
            rerenderLastRatesOnMonitorQueue()
        }
        if monitorConfig.isMenuOpen {
            let headerSnapshot = makeMenuHeaderSnapshotOnMonitorQueue()
            let allInterfaces = monitor.currentInterfaceStatuses()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.menuHeaderView.update(snapshot: headerSnapshot)
                self.rebuildScopeSubmenuOnMain(allInterfaces: allInterfaces)
            }
        }
    }

    private func tickOnMonitorQueue() {
        guard !monitorConfig.isPausedForSleep else { return }

        guard let sample = monitor.sample(
            expectedInterval: monitorConfig.refreshInterval,
            onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName
        ) else {
            return
        }

        lastNetworkInfo = sample.networkInfo

        let smoothedUpload: Double
        let smoothedDownload: Double
        if sample.networkInfo.isOffline {
            smoothedUpload = 0
            smoothedDownload = 0
            uploadIdleTicks = 0
            downloadIdleTicks = 0
        } else {
            smoothedUpload = smoothRate(
                raw: sample.uploadBytesPerSec,
                previous: lastUploadRate,
                idleTicks: &uploadIdleTicks,
                interval: monitorConfig.refreshInterval
            )
            smoothedDownload = smoothRate(
                raw: sample.downloadBytesPerSec,
                previous: lastDownloadRate,
                idleTicks: &downloadIdleTicks,
                interval: monitorConfig.refreshInterval
            )
        }

        lastUploadRate = smoothedUpload
        lastDownloadRate = smoothedDownload
        speedHistory.append(upload: smoothedUpload, download: smoothedDownload)

        let uploadStr = SpeedFormatter.formatRate(
            smoothedUpload,
            mode: monitorConfig.unitMode,
            displayStyle: monitorConfig.displayStyle
        )
        let downloadStr = SpeedFormatter.formatRate(
            smoothedDownload,
            mode: monitorConfig.unitMode,
            displayStyle: monitorConfig.displayStyle
        )

        let nextSnapshot = RenderSnapshot(
            uploadText: uploadStr,
            downloadText: downloadStr,
            arrowStyle: monitorConfig.arrowStyle,
            displayStyle: monitorConfig.displayStyle,
            isOffline: sample.networkInfo.isOffline
        )

        let headerSnapshot = monitorConfig.isMenuOpen ? makeMenuHeaderSnapshotOnMonitorQueue() : nil
        let statusChanged = (nextSnapshot != lastRenderedSnapshot)
        if statusChanged {
            lastRenderedSnapshot = nextSnapshot
        }

        // Zero main-thread wakeups when displayed text is unchanged and menu is closed.
        guard statusChanged || headerSnapshot != nil else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if statusChanged {
                self.applyRenderSnapshotOnMain(nextSnapshot)
            }
            if let headerSnapshot {
                self.menuHeaderView.update(snapshot: headerSnapshot)
            }
        }
    }

    private func rerenderLastRatesOnMonitorQueue() {
        let uploadStr = SpeedFormatter.formatRate(
            lastUploadRate,
            mode: monitorConfig.unitMode,
            displayStyle: monitorConfig.displayStyle
        )
        let downloadStr = SpeedFormatter.formatRate(
            lastDownloadRate,
            mode: monitorConfig.unitMode,
            displayStyle: monitorConfig.displayStyle
        )
        let snapshot = RenderSnapshot(
            uploadText: uploadStr,
            downloadText: downloadStr,
            arrowStyle: monitorConfig.arrowStyle,
            displayStyle: monitorConfig.displayStyle,
            isOffline: lastNetworkInfo.isOffline
        )
        lastRenderedSnapshot = snapshot
        let headerSnapshot = monitorConfig.isMenuOpen ? makeMenuHeaderSnapshotOnMonitorQueue() : nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyRenderSnapshotOnMain(snapshot)
            if let headerSnapshot {
                self.menuHeaderView.update(snapshot: headerSnapshot)
            }
        }
    }

    private func resetDisplayedRatesOnMonitorQueue() {
        lastUploadRate = 0
        lastDownloadRate = 0
        uploadIdleTicks = 0
        downloadIdleTicks = 0
        lastNetworkInfo = monitor.activeNetworkInfo(onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName)
        let zeroText = SpeedFormatter.formatRate(
            0,
            mode: monitorConfig.unitMode,
            displayStyle: monitorConfig.displayStyle
        )
        let snapshot = RenderSnapshot(
            uploadText: zeroText,
            downloadText: zeroText,
            arrowStyle: monitorConfig.arrowStyle,
            displayStyle: monitorConfig.displayStyle,
            isOffline: lastNetworkInfo.isOffline
        )
        let statusChanged = (snapshot != lastRenderedSnapshot)
        if statusChanged {
            lastRenderedSnapshot = snapshot
        }
        let headerSnapshot = monitorConfig.isMenuOpen ? makeMenuHeaderSnapshotOnMonitorQueue() : nil
        guard statusChanged || headerSnapshot != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if statusChanged {
                self.applyRenderSnapshotOnMain(snapshot)
            }
            if let headerSnapshot {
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

    // MARK: - Menu Delegate & Actions

    private func isTrackedStyledMenu(_ menu: NSMenu) -> Bool {
        menu === self.menu ||
        menu === self.settingsSubmenu ||
        menu === self.displayStyleSubmenu ||
        menu === self.arrowSubmenu
    }

    private func clearHighlight(for menu: NSMenu) {
        let key = ObjectIdentifier(menu)
        if let previous = highlightedItemsByMenu.removeValue(forKey: key) {
            if previous === checkUpdatesItem {
                updateCheckUpdatesDotHighlight(false)
            }
            if let parts = menuTitleParts[ObjectIdentifier(previous)] {
                previous.attributedTitle = styledMenuTitle(
                    label: parts.label,
                    accessory: parts.accessory,
                    highlighted: false
                )
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if isTrackedStyledMenu(menu) {
            clearHighlight(for: menu)
        }

        if menu === self.arrowSubmenu {
            for (index, item) in arrowMenuItems.enumerated() {
                let style = ArrowStyle.allCases[index]
                applyArrowPreviewMenuTitle(to: item, label: style.title, style: style, isSubmenu: true)
            }
            return
        }

        if menu === self.displayStyleSubmenu {
            for (index, item) in displayStyleMenuItems.enumerated() {
                let style = DisplayStyle.allCases[index]
                applyMenuTitle(
                    to: item,
                    label: style.title,
                    value: style.exampleUnit(for: settings.unitMode)
                )
            }
            return
        }

        if menu === self.settingsSubmenu {
            refreshStaticMenuLabelsOnMain()
            return
        }

        guard menu === self.menu else { return }
        refreshStaticMenuLabelsOnMain()

        // Apply latest in-memory history synchronously before AppKit draws frame 1 (zero stale-frame flash).
        let immediateSnapshot: MenuHeaderSnapshot = monitorQueue.sync {
            monitorConfig.isMenuOpen = true
            return makeMenuHeaderSnapshotOnMonitorQueue()
        }
        menuHeaderView.update(snapshot: immediateSnapshot)

        monitorQueue.async { [weak self] in
            guard let self else { return }
            let previousInfo = self.lastNetworkInfo
            self.monitor.refreshPhysicalInterfaces()
            let updatedInfo = self.monitor.activeNetworkInfo(
                onlyInterfaceBSDName: self.monitorConfig.selectedInterfaceBSDName
            )
            self.lastNetworkInfo = updatedInfo
            let allInterfaces = self.monitor.currentInterfaceStatuses()
            let updatedHeaderSnapshot = (updatedInfo != previousInfo && self.monitorConfig.isMenuOpen)
                ? self.makeMenuHeaderSnapshotOnMonitorQueue()
                : nil
            DispatchQueue.main.async {
                if let updatedHeaderSnapshot {
                    self.menuHeaderView.update(snapshot: updatedHeaderSnapshot)
                }
                self.rebuildScopeSubmenuOnMain(allInterfaces: allInterfaces)
            }
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard isTrackedStyledMenu(menu) else { return }

        let key = ObjectIdentifier(menu)
        if let previous = highlightedItemsByMenu[key], previous !== item {
            if previous === checkUpdatesItem {
                updateCheckUpdatesDotHighlight(false)
            }
            if let parts = menuTitleParts[ObjectIdentifier(previous)] {
                previous.attributedTitle = styledMenuTitle(
                    label: parts.label,
                    accessory: parts.accessory,
                    highlighted: false
                )
            }
        }

        if let item {
            highlightedItemsByMenu[key] = item
        } else {
            highlightedItemsByMenu.removeValue(forKey: key)
        }

        if let current = item, current.isEnabled {
            if current === checkUpdatesItem {
                updateCheckUpdatesDotHighlight(true)
            }
            if let parts = menuTitleParts[ObjectIdentifier(current)] {
                current.attributedTitle = styledMenuTitle(
                    label: parts.label,
                    accessory: parts.accessory,
                    highlighted: true
                )
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if isTrackedStyledMenu(menu) {
            clearHighlight(for: menu)
        }

        if menu === self.menu {
            menuHeaderView.resetTransientState()
            monitorQueue.async { [weak self] in
                self?.monitorConfig.isMenuOpen = false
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
            self.pushMenuHeaderSnapshotIfOpenOnMonitorQueue()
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

    @objc private func selectDisplayStyle(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < DisplayStyle.allCases.count else { return }
        let newStyle = DisplayStyle.allCases[sender.tag]
        settings.displayStyle = newStyle
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.displayStyle = newStyle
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
            self.speedHistory.clear()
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

    private func pauseForSleepOnMonitorQueue() {
        rescheduleTimerOnMonitorQueue()
        resetDisplayedRatesOnMonitorQueue()
        DispatchQueue.main.async { [weak self] in
            self?.wakeUpdateWorkItem?.cancel()
            self?.wakeUpdateWorkItem = nil
        }
    }

    private func resumeFromSleepOnMonitorQueue() {
        speedHistory.clear()
        monitor.refreshPhysicalInterfaces()
        monitor.resetBaseline()
        _ = monitor.sample(
            expectedInterval: monitorConfig.refreshInterval,
            onlyInterfaceBSDName: monitorConfig.selectedInterfaceBSDName
        )
        resetDisplayedRatesOnMonitorQueue()
        rescheduleTimerOnMonitorQueue(fastFirstTick: true)

        // Re-check after wake only if 24h have elapsed since the last successful check.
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

    @objc private func handleSystemSleep() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let wasPaused = self.monitorConfig.isPausedForSleep
            self.monitorConfig.isSystemAsleep = true
            if !wasPaused {
                self.pauseForSleepOnMonitorQueue()
            }
        }
    }

    @objc private func handleDisplaySleep() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let wasPaused = self.monitorConfig.isPausedForSleep
            self.monitorConfig.isDisplayAsleep = true
            if !wasPaused {
                self.pauseForSleepOnMonitorQueue()
            }
        }
    }

    @objc private func handleSystemWake() {
        let isMainDisplayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let wasPaused = self.monitorConfig.isPausedForSleep
            self.monitorConfig.isSystemAsleep = false
            // Stay paused during Dark Wake (Power Nap / background push with display still off).
            if !isMainDisplayAsleep {
                self.monitorConfig.isDisplayAsleep = false
            }
            if wasPaused && !self.monitorConfig.isPausedForSleep {
                self.resumeFromSleepOnMonitorQueue()
            }
        }
    }

    @objc private func handleDisplayWake() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let wasPaused = self.monitorConfig.isPausedForSleep
            self.monitorConfig.isDisplayAsleep = false
            self.monitorConfig.isSystemAsleep = false
            if wasPaused && !self.monitorConfig.isPausedForSleep {
                self.resumeFromSleepOnMonitorQueue()
            }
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
            guard let self, !self.monitorConfig.isPausedForSleep else { return }
            self.updateChecker.checkAutomatically(force: force) { [weak self] release in
                guard let self else { return }
                self.refreshUpdateMenuItemOnMain()
                if self.updateChecker.shouldAutoPrompt(for: release) {
                    self.updateChecker.markAutoPrompted(version: release.version)
                    self.presentUpdateAvailableWindow(release, stealFocus: false)
                }
            }
        }
    }

    private func presentUpdateAvailableWindow(_ release: ReleaseInfo, stealFocus: Bool = true) {
        updateWindowController.present(
            mode: .updateAvailable(currentVersion: updateChecker.currentVersion, release: release),
            stealFocus: stealFocus,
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
