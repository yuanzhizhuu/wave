import Cocoa

extension AppDelegate {
    // MARK: - Menu Setup & Styling

    func setupMenu() {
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
        let settingsSubmenu = NSMenu()
        settingsSubmenu.autoenablesItems = false

        // Display Style submenu (Standard / Compact / Wave)
        displayStyleRootItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let displayStyleSubmenu = NSMenu()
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
        let arrowSubmenu = NSMenu()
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

    func refreshUpdateMenuItemOnMain() {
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

    func rebuildScopeSubmenuOnMain(allInterfaces: [PhysicalInterfaceStatus]) {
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

        guard menu === self.menu else { return }
        refreshStaticMenuLabelsOnMain()

        isMainMenuOpenOnMain = true
        menuOpenGenerationOnMain &+= 1
        let openGeneration = menuOpenGenerationOnMain

        // Apply latest in-memory history synchronously before AppKit draws frame 1 (zero stale-frame flash).
        let allDisplaysAsleep = Self.areAllOnlineDisplaysAsleep()
        let immediateSnapshot: MenuHeaderSnapshot = monitorQueue.sync {
            monitorConfig.isMenuOpen = true
            monitorConfig.menuOpenGeneration = openGeneration
            return makeMenuHeaderSnapshotOnMonitorQueue()
        }
        menuHeaderView.update(snapshot: immediateSnapshot)

        monitorQueue.async { [weak self] in
            guard let self else { return }
            let previousInfo = self.lastNetworkInfo
            if self.monitorConfig.sleepState.apply(.menuWillOpen(allDisplaysAsleep: allDisplaysAsleep)) == .resume {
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
}
