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
        var menuOpenGeneration: UInt64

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
    private enum MenuAccessoryEmphasis {
        case subtle
        case secondary
    }
    private enum MenuItemAccessory {
        case text(String, emphasis: MenuAccessoryEmphasis)
        case arrowPreview(ArrowStyle)
        case wavePreview
    }
    private enum MenuItemHighlightState {
        case normal
        case active
        case inactiveParent
    }
    private var menuTitleParts: [ObjectIdentifier: (label: String, accessory: MenuItemAccessory, isMuted: Bool)] = [:]
    private var highlightedItemsByMenu: [ObjectIdentifier: NSMenuItem] = [:]
    /// Tracks open submenus the pointer has already entered so moving onto a separator or blank space
    /// (`willHighlight(nil)`) never mistakenly flips the grey inactive-parent row back to blue-pill white text.
    private var enteredSubmenus: Set<ObjectIdentifier> = []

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
    private var consecutiveSampleFailures: Int = 0
    private var isMainMenuOpenOnMain: Bool = false
    private var menuOpenGenerationOnMain: UInt64 = 0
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

        // Settings submenu: expandable submenu rows grouped above a single divider, toggles below.
        settingsRootItem = NSMenuItem(title: L("menu.settings"), action: nil, keyEquivalent: "")
        settingsSubmenu = NSMenu()
        settingsSubmenu.autoenablesItems = false

        // Display Style submenu (Standard / Compact / Wave)
        displayStyleRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        displayStyleSubmenu = NSMenu()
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

        // Arrow Style submenu (Arrow / Triangle; hidden in Wave mode while preserving saved choice)
        arrowRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        arrowSubmenu = NSMenu()
        arrowMenuItems = []
        for (index, style) in ArrowStyle.allCases.enumerated() {
            let item = NSMenuItem(title: "", action: #selector(selectArrowStyle(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            applyArrowPreviewMenuTitle(to: item, label: style.title, style: style)
            arrowSubmenu.addItem(item)
            arrowMenuItems.append(item)
        }
        arrowRootItem.submenu = arrowSubmenu
        settingsSubmenu.addItem(arrowRootItem)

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

        // Network Interface Scope submenu (dynamically populated on open)
        scopeRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        scopeSubmenu = NSMenu()
        scopeRootItem.submenu = scopeSubmenu
        settingsSubmenu.addItem(scopeRootItem)

        settingsSubmenu.addItem(NSMenuItem.separator())

        // Launch at Login toggle (pre-reserve checkmark gutter so flipping ON/OFF never shifts labels horizontally)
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

        bindSubmenuDelegates(in: menu)
        refreshStaticMenuLabelsOnMain()
        statusItem.menu = menu
    }

    private func styledMenuTitle(
        label: String,
        accessory: MenuItemAccessory,
        highlightState: MenuItemHighlightState = .normal,
        isMuted: Bool = false
    ) -> NSAttributedString {
        // Omit foregroundColor on normal primary labels so AppKit automatically adapts them across normal, blue active, and grey inactive-parent pills.
        var labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 13)
        ]
        if isMuted {
            labelAttributes[.foregroundColor] = (highlightState == .active)
                ? NSColor.selectedMenuItemTextColor
                : NSColor.secondaryLabelColor
        }
        let result = NSMutableAttributedString(string: label, attributes: labelAttributes)
        switch accessory {
        case .text(let value, let emphasis):
            let valueColor: NSColor
            switch highlightState {
            case .normal:
                valueColor = (emphasis == .secondary && !isMuted) ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor
            case .active:
                valueColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.78)
            case .inactiveParent:
                valueColor = isMuted ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor
            }
            result.append(
                NSAttributedString(
                    string: "  \(value)",
                    attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                        .foregroundColor: valueColor
                    ]
                )
            )
        case .arrowPreview(let style):
            let previewColor: NSColor
            switch highlightState {
            case .normal, .inactiveParent:
                previewColor = NSColor.secondaryLabelColor
            case .active:
                previewColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.84)
            }
            result.append(
                NSAttributedString(
                    string: "  ",
                    attributes: [.font: NSFont.menuFont(ofSize: 12)]
                )
            )
            let attachment = StatusBarRenderer.menuInlinePreviewAttachment(
                for: style,
                color: previewColor
            )
            result.append(NSAttributedString(attachment: attachment))
        case .wavePreview:
            let previewColor: NSColor
            switch highlightState {
            case .normal, .inactiveParent:
                previewColor = NSColor.secondaryLabelColor
            case .active:
                previewColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.84)
            }
            result.append(
                NSAttributedString(
                    string: "  ",
                    attributes: [.font: NSFont.menuFont(ofSize: 12)]
                )
            )
            let attachment = StatusBarRenderer.menuWavePreviewAttachment(
                color: previewColor
            )
            result.append(NSAttributedString(attachment: attachment))
        }
        return result
    }

    private func highlightState(for item: NSMenuItem) -> MenuItemHighlightState {
        guard item.isEnabled, let parentMenu = item.menu else { return .normal }
        guard highlightedItemsByMenu[ObjectIdentifier(parentMenu)] === item else { return .normal }
        if let submenu = item.submenu {
            let submenuID = ObjectIdentifier(submenu)
            if highlightedItemsByMenu[submenuID] != nil || enteredSubmenus.contains(submenuID) {
                return .inactiveParent
            }
        }
        return .active
    }

    private func refreshMenuItemHighlightAppearance(_ item: NSMenuItem) {
        let state = highlightState(for: item)
        if item === checkUpdatesItem {
            updateCheckUpdatesDotHighlight(state == .active)
        }
        if let parts = menuTitleParts[ObjectIdentifier(item)] {
            item.attributedTitle = styledMenuTitle(
                label: parts.label,
                accessory: parts.accessory,
                highlightState: state,
                isMuted: parts.isMuted
            )
        }
    }

    private func clearMenuTitleParts(in menu: NSMenu) {
        let menuID = ObjectIdentifier(menu)
        highlightedItemsByMenu.removeValue(forKey: menuID)
        enteredSubmenus.remove(menuID)
        for item in menu.items {
            menuTitleParts.removeValue(forKey: ObjectIdentifier(item))
            if let submenu = item.submenu {
                clearMenuTitleParts(in: submenu)
            }
        }
    }

    private func applyMenuTitle(
        to item: NSMenuItem,
        label: String,
        value: String,
        emphasis: MenuAccessoryEmphasis = .subtle,
        isMuted: Bool = false
    ) {
        let accessory = MenuItemAccessory.text(value, emphasis: emphasis)
        menuTitleParts[ObjectIdentifier(item)] = (label, accessory, isMuted)
        item.attributedTitle = styledMenuTitle(
            label: label,
            accessory: accessory,
            highlightState: highlightState(for: item),
            isMuted: isMuted
        )
    }

    private func applyArrowPreviewMenuTitle(
        to item: NSMenuItem,
        label: String,
        style: ArrowStyle
    ) {
        let accessory = MenuItemAccessory.arrowPreview(style)
        menuTitleParts[ObjectIdentifier(item)] = (label, accessory, false)
        item.attributedTitle = styledMenuTitle(label: label, accessory: accessory, highlightState: highlightState(for: item))
    }

    private func applyWavePreviewMenuTitle(
        to item: NSMenuItem,
        label: String
    ) {
        let accessory = MenuItemAccessory.wavePreview
        menuTitleParts[ObjectIdentifier(item)] = (label, accessory, false)
        item.attributedTitle = styledMenuTitle(label: label, accessory: accessory, highlightState: highlightState(for: item))
    }

    private func refreshStaticMenuLabelsOnMain() {
        applyMenuTitle(
            to: intervalRootItem,
            label: L("settings.refresh_interval"),
            value: settings.currentIntervalTitle,
            emphasis: .secondary
        )
        for (index, item) in intervalMenuItems.enumerated() {
            let val = SettingsStore.supportedIntervals[index].value
            item.state = abs(val - settings.refreshInterval) < 0.01 ? .on : .off
        }

        applyMenuTitle(
            to: unitRootItem,
            label: L("settings.speed_unit"),
            value: settings.unitMode.shortLabel,
            emphasis: .secondary
        )
        for (index, item) in unitMenuItems.enumerated() {
            item.state = (SpeedUnitMode.allCases[index] == settings.unitMode) ? .on : .off
        }

        applyMenuTitle(
            to: displayStyleRootItem,
            label: L("settings.display_style"),
            value: settings.displayStyle.title,
            emphasis: .secondary
        )
        for (index, item) in displayStyleMenuItems.enumerated() {
            let style = DisplayStyle.allCases[index]
            item.state = (style == settings.displayStyle) ? .on : .off
            if let unitExample = style.exampleUnit(for: settings.unitMode) {
                applyMenuTitle(
                    to: item,
                    label: style.title,
                    value: unitExample
                )
            } else {
                applyWavePreviewMenuTitle(
                    to: item,
                    label: style.title
                )
            }
        }

        arrowRootItem.isHidden = (settings.displayStyle == .wave)
        applyArrowPreviewMenuTitle(
            to: arrowRootItem,
            label: L("settings.arrow_style"),
            style: settings.arrowStyle
        )
        for (index, item) in arrowMenuItems.enumerated() {
            let style = ArrowStyle.allCases[index]
            item.state = (style == settings.arrowStyle) ? .on : .off
            applyArrowPreviewMenuTitle(
                to: item,
                label: style.title,
                style: style
            )
        }

        let scopeShortValue = settings.selectedInterfaceBSDName.isEmpty
            ? L("settings.interface_auto_short")
            : settings.selectedInterfaceBSDName
        applyMenuTitle(
            to: scopeRootItem,
            label: L("settings.monitor_scope"),
            value: scopeShortValue,
            emphasis: .secondary
        )

        launchAtLoginItem.state = settings.isLaunchAtLoginEnabled ? .on : .off
        refreshUpdateMenuItemOnMain()
    }

    private static func makeStatusDotImage(color: NSColor, canvasSize: NSSize = NSSize(width: 12, height: 12), dotSize: CGFloat = 6.5) -> NSImage {
        let image = NSImage(size: canvasSize, flipped: false) { _ in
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

    private static let updateDotImage: NSImage = makeStatusDotImage(color: .systemBlue)
    private static let highlightedUpdateDotImage: NSImage = makeStatusDotImage(color: NSColor.white.withAlphaComponent(0.92))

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
            updateCheckUpdatesDotHighlight(highlightState(for: checkUpdatesItem) == .active)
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

        clearMenuTitleParts(in: scopeSubmenu)
        scopeSubmenu.removeAllItems()

        let autoItem = NSMenuItem(
            title: "",
            action: #selector(selectInterfaceScope(_:)),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.representedObject = ""
        autoItem.state = selected.isEmpty ? .on : .off
        applyMenuTitle(
            to: autoItem,
            label: L("settings.interface_auto_short"),
            value: L("settings.interface_auto_detail")
        )
        scopeSubmenu.addItem(autoItem)

        let connectedInterfaces = allInterfaces.filter(\.isConnected)
        let selectedDisconnected = allInterfaces.first(where: { !$0.isConnected && $0.info.bsdName == selected })
        let otherDisconnected = allInterfaces.filter { !$0.isConnected && $0.info.bsdName != selected }
        let isSelectedMissing = !selected.isEmpty && !allInterfaces.contains(where: { $0.info.bsdName == selected })

        if !connectedInterfaces.isEmpty || selectedDisconnected != nil || isSelectedMissing {
            scopeSubmenu.addItem(NSMenuItem.separator())
        }

        for status in connectedInterfaces {
            let item = NSMenuItem(
                title: "",
                action: #selector(selectInterfaceScope(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = status.info.bsdName
            item.state = (selected == status.info.bsdName) ? .on : .off
            applyMenuTitle(
                to: item,
                label: status.info.displayName,
                value: status.info.bsdName
            )
            scopeSubmenu.addItem(item)
        }

        // Keep a manually selected interface visible at top level even while disconnected so the active checkmark is never hidden.
        if let selectedDisconnected {
            let item = NSMenuItem(
                title: "",
                action: #selector(selectInterfaceScope(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = selectedDisconnected.info.bsdName
            item.state = .on
            applyMenuTitle(
                to: item,
                label: selectedDisconnected.info.displayName,
                value: "\(selectedDisconnected.info.bsdName) · \(L("settings.interface_disconnected"))",
                isMuted: true
            )
            scopeSubmenu.addItem(item)
        } else if isSelectedMissing {
            let missingItem = NSMenuItem(
                title: "",
                action: nil,
                keyEquivalent: ""
            )
            missingItem.state = .on
            missingItem.isEnabled = false
            applyMenuTitle(
                to: missingItem,
                label: selected,
                value: L("status.not_found"),
                isMuted: true
            )
            scopeSubmenu.addItem(missingItem)
        }

        if !otherDisconnected.isEmpty {
            scopeSubmenu.addItem(NSMenuItem.separator())

            let disconnectedSubmenu = NSMenu()
            disconnectedSubmenu.autoenablesItems = false
            for status in otherDisconnected {
                let item = NSMenuItem(
                    title: "",
                    action: #selector(selectInterfaceScope(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = status.info.bsdName
                item.state = .off
                applyMenuTitle(
                    to: item,
                    label: status.info.displayName,
                    value: status.info.bsdName,
                    isMuted: true
                )
                disconnectedSubmenu.addItem(item)
            }

            let disconnectedRoot = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            disconnectedRoot.submenu = disconnectedSubmenu
            applyMenuTitle(
                to: disconnectedRoot,
                label: L("settings.interface_disconnected"),
                value: "\(otherDisconnected.count)",
                isMuted: true
            )
            scopeSubmenu.addItem(disconnectedRoot)
        }

        bindSubmenuDelegates(in: scopeSubmenu)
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

    /// Filters sub-1 KB/s background protocol chatter to zero while preserving exact measured rates.
    private func filteredRate(_ raw: Double) -> Double {
        raw >= SpeedFormatter.noiseFloorBytesPerSec ? raw : 0
    }

    private func makeMenuHeaderSnapshotOnMonitorQueue() -> MenuHeaderSnapshot {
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

    private func rerenderLastRatesOnMonitorQueue() {
        publishCurrentRatesOnMonitorQueue()
    }

    private func resetDisplayedRatesOnMonitorQueue(networkInfo: ActiveNetworkInfo? = nil) {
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

    // MARK: - Menu Delegate & Actions

    /// Recursively attaches `self` as delegate across the entire menu tree so any nested submenu
    /// automatically participates in 3-state highlight tracking without maintaining a hardcoded menu list.
    private func bindSubmenuDelegates(in menu: NSMenu) {
        for item in menu.items {
            guard let submenu = item.submenu else { continue }
            if submenu.delegate == nil {
                submenu.delegate = self
            }
            bindSubmenuDelegates(in: submenu)
        }
    }

    private func refreshParentHighlight(for submenu: NSMenu) {
        guard let supermenu = submenu.supermenu,
              let parentItem = supermenu.items.first(where: { $0.submenu === submenu }) else {
            return
        }
        refreshMenuItemHighlightAppearance(parentItem)
    }

    private func clearHighlight(for menu: NSMenu) {
        let key = ObjectIdentifier(menu)
        enteredSubmenus.remove(key)
        if let previous = highlightedItemsByMenu.removeValue(forKey: key) {
            refreshMenuItemHighlightAppearance(previous)
        }
        refreshParentHighlight(for: menu)
    }

    func menuWillOpen(_ menu: NSMenu) {
        bindSubmenuDelegates(in: menu)
        clearHighlight(for: menu)

        if menu === self.arrowSubmenu {
            for (index, item) in arrowMenuItems.enumerated() {
                let style = ArrowStyle.allCases[index]
                applyArrowPreviewMenuTitle(
                    to: item,
                    label: style.title,
                    style: style
                )
            }
            return
        }

        if menu === self.displayStyleSubmenu {
            for (index, item) in displayStyleMenuItems.enumerated() {
                let style = DisplayStyle.allCases[index]
                if let unitExample = style.exampleUnit(for: settings.unitMode) {
                    applyMenuTitle(
                        to: item,
                        label: style.title,
                        value: unitExample
                    )
                } else {
                    applyWavePreviewMenuTitle(
                        to: item,
                        label: style.title
                    )
                }
            }
            return
        }

        if menu === self.settingsSubmenu {
            refreshStaticMenuLabelsOnMain()
            return
        }

        guard menu === self.menu else { return }
        refreshStaticMenuLabelsOnMain()

        isMainMenuOpenOnMain = true
        menuOpenGenerationOnMain &+= 1
        let openGeneration = menuOpenGenerationOnMain

        // Apply latest in-memory history synchronously before AppKit draws frame 1 (zero stale-frame flash).
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        let (immediateSnapshot, needsWakeRecovery): (MenuHeaderSnapshot, Bool) = monitorQueue.sync {
            monitorConfig.isMenuOpen = true
            monitorConfig.menuOpenGeneration = openGeneration
            let shouldRecover = monitorConfig.isPausedForSleep && (allDisplaysAsleep != true)
            return (makeMenuHeaderSnapshotOnMonitorQueue(), shouldRecover)
        }
        menuHeaderView.update(snapshot: immediateSnapshot)

        monitorQueue.async { [weak self] in
            guard let self else { return }
            let previousInfo = self.lastNetworkInfo
            if needsWakeRecovery && self.monitorConfig.isPausedForSleep {
                self.monitorConfig.isSystemAsleep = false
                self.monitorConfig.isDisplayAsleep = false
                self.resumeFromSleepOnMonitorQueue()
            } else {
                self.monitor.refreshPhysicalInterfaces()
            }
            let updatedInfo = self.monitor.activeNetworkInfo(
                onlyInterfaceBSDName: self.monitorConfig.selectedInterfaceBSDName
            )
            self.lastNetworkInfo = updatedInfo
            let allInterfaces = self.monitor.currentInterfaceStatuses()
            let updatedHeaderSnapshot = (updatedInfo != previousInfo && self.monitorConfig.isMenuOpen && self.monitorConfig.menuOpenGeneration == openGeneration)
                ? self.makeMenuHeaderSnapshotOnMonitorQueue()
                : nil
            DispatchQueue.main.async {
                guard self.isMainMenuOpenOnMain, self.menuOpenGenerationOnMain == openGeneration else { return }
                if let updatedHeaderSnapshot {
                    self.menuHeaderView.update(snapshot: updatedHeaderSnapshot)
                }
                self.rebuildScopeSubmenuOnMain(allInterfaces: allInterfaces)
            }
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        let key = ObjectIdentifier(menu)
        let previous = highlightedItemsByMenu[key]

        if let item {
            highlightedItemsByMenu[key] = item
            enteredSubmenus.insert(key)
            if let childSubmenu = item.submenu {
                enteredSubmenus.remove(ObjectIdentifier(childSubmenu))
            }
        } else {
            highlightedItemsByMenu.removeValue(forKey: key)
        }

        if let previous, previous !== item {
            refreshMenuItemHighlightAppearance(previous)
        }
        if let current = item {
            refreshMenuItemHighlightAppearance(current)
        }
        refreshParentHighlight(for: menu)
    }

    func menuDidClose(_ menu: NSMenu) {
        clearHighlight(for: menu)

        if menu === self.menu {
            isMainMenuOpenOnMain = false
            let closedGeneration = menuOpenGenerationOnMain
            menuHeaderView.resetTransientState()
            monitorQueue.async { [weak self] in
                guard let self else { return }
                if self.monitorConfig.menuOpenGeneration == closedGeneration {
                    self.monitorConfig.isMenuOpen = false
                }
            }
        }
    }

    @objc private func selectRefreshInterval(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < SettingsStore.supportedIntervals.count else { return }
        let newInterval = SettingsStore.supportedIntervals[sender.tag].value
        guard abs(newInterval - settings.refreshInterval) >= 0.01 else { return }

        settings.refreshInterval = newInterval
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.refreshInterval = newInterval
            self.consecutiveSampleFailures = 0
            self.speedHistory.clear()
            self.monitor.resetBaseline()
            _ = self.monitor.sample(
                expectedInterval: newInterval,
                onlyInterfaceBSDName: self.monitorConfig.selectedInterfaceBSDName
            )
            self.resetDisplayedRatesOnMonitorQueue()
            self.rescheduleTimerOnMonitorQueue()
        }
    }

    @objc private func selectSpeedUnit(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < SpeedUnitMode.allCases.count else { return }
        let newMode = SpeedUnitMode.allCases[sender.tag]
        guard newMode != settings.unitMode else { return }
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
        guard newStyle != settings.displayStyle else { return }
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
        guard newStyle != settings.arrowStyle else { return }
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
        guard bsdName != settings.selectedInterfaceBSDName else { return }
        settings.selectedInterfaceBSDName = bsdName
        refreshStaticMenuLabelsOnMain()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.monitorConfig.selectedInterfaceBSDName = bsdName
            self.consecutiveSampleFailures = 0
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

    /// Returns whether every online display (including external displays in clamshell mode) is asleep,
    /// or `nil` if CoreGraphics display status could not be queried reliably.
    private static func areAllOnlineDisplaysAsleep() -> Bool? {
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

    private func resumeFromSleepOnMonitorQueue() {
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

        // Re-check after wake only if 24h have elapsed; otherwise UpdateChecker reschedules the exact remaining time.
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
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        monitorQueue.async { [weak self] in
            guard let self else { return }
            let wasPaused = self.monitorConfig.isPausedForSleep
            self.monitorConfig.isSystemAsleep = false
            // Stay paused during Dark Wake (Power Nap) even if screensDidSleepNotification was missed before sleep,
            // while still waking properly in clamshell mode with an awake external display.
            if let allDisplaysAsleep {
                self.monitorConfig.isDisplayAsleep = allDisplaysAsleep
            }
            if wasPaused && !self.monitorConfig.isPausedForSleep {
                self.resumeFromSleepOnMonitorQueue()
            } else if !wasPaused && self.monitorConfig.isPausedForSleep {
                self.pauseForSleepOnMonitorQueue()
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

    @objc private func handleScreenParametersChanged() {
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        monitorQueue.async { [weak self] in
            guard let self, self.monitorConfig.isDisplayAsleep, !self.monitorConfig.isSystemAsleep else { return }
            if allDisplaysAsleep == false {
                self.monitorConfig.isDisplayAsleep = false
                self.resumeFromSleepOnMonitorQueue()
            }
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

    @objc private func handleCheckUpdatesClick() {
        if let release = updateChecker.availableRelease,
           updateChecker.skippedVersion != release.version {
            presentUpdateAvailableWindow(release)
            return
        }

        updateChecker.checkManually { [weak self] result in
            guard let self else { return }
            switch result {
            case .updateAvailable(let release):
                self.presentUpdateAvailableWindow(release)
            case .upToDate(let currentVersion):
                self.presentUpToDateWindow(currentVersion: currentVersion)
            case .failed(let message):
                self.presentUpdateErrorWindow(message: message)
            }
        }
    }

    private func triggerAutomaticUpdateCheck(force: Bool) {
        monitorQueue.async { [weak self] in
            guard let self, !self.monitorConfig.isPausedForSleep else { return }
            self.updateChecker.checkAutomatically(force: force) { [weak self] release in
                guard let self else { return }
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
