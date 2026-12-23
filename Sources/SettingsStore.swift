import Foundation
import ServiceManagement

func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

enum SpeedUnitMode: String, CaseIterable {
    case bytes = "bytes"
    case bits = "bits"

    var title: String {
        switch self {
        case .bytes: return L("unit.bytes")
        case .bits: return L("unit.bits")
        }
    }

    var shortLabel: String {
        switch self {
        case .bytes: return "KB/s"
        case .bits: return "Kbps"
        }
    }
}

enum ArrowStyle: String, CaseIterable {
    case arrow = "arrow"
    case triangle = "triangle"

    var title: String {
        switch self {
        case .arrow: return L("arrow.classic")
        case .triangle: return L("arrow.triangle")
        }
    }
}

enum DisplayStyle: String, CaseIterable {
    case standard = "standard"
    case compact = "compact"
    case wave = "wave"

    var title: String {
        switch self {
        case .standard: return L("display.standard")
        case .compact: return L("display.compact")
        case .wave: return L("display.wave")
        }
    }

    func exampleUnit(for unitMode: SpeedUnitMode) -> String? {
        switch (self, unitMode) {
        case (.standard, .bytes): return "KB/s"
        case (.standard, .bits): return "Kbps"
        case (.compact, .bytes), (.compact, .bits): return "K"
        case (.wave, _): return nil
        }
    }
}

final class SettingsStore {
    private let defaults: UserDefaults

    private enum Keys {
        static let refreshInterval = "wave.settings.refreshInterval"
        static let unitMode = "wave.settings.unitMode"
        static let displayStyle = "wave.settings.displayStyle"
        static let arrowStyle = "wave.settings.arrowStyle"
        static let coloredIcons = "wave.settings.coloredIcons"
        static let selectedInterface = "wave.settings.selectedInterface"
    }

    static let supportedIntervals: [(titleKey: String, value: TimeInterval)] = [
        ("interval.0_5s", 0.5),
        ("interval.1s", 1.0),
        ("interval.2s", 2.0),
        ("interval.3s", 3.0)
    ]

    var refreshInterval: TimeInterval {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    var unitMode: SpeedUnitMode {
        didSet { defaults.set(unitMode.rawValue, forKey: Keys.unitMode) }
    }

    var displayStyle: DisplayStyle {
        didSet { defaults.set(displayStyle.rawValue, forKey: Keys.displayStyle) }
    }

    var arrowStyle: ArrowStyle {
        didSet { defaults.set(arrowStyle.rawValue, forKey: Keys.arrowStyle) }
    }

    var coloredIcons: Bool {
        didSet { defaults.set(coloredIcons, forKey: Keys.coloredIcons) }
    }

    /// Empty string means "Auto (all physical interfaces)".
    var selectedInterfaceBSDName: String {
        didSet { defaults.set(selectedInterfaceBSDName, forKey: Keys.selectedInterface) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let savedInterval = defaults.double(forKey: Keys.refreshInterval)
        if Self.supportedIntervals.contains(where: { abs($0.value - savedInterval) < 0.01 }) {
            self.refreshInterval = savedInterval
        } else {
            self.refreshInterval = 1.0
        }

        if let rawUnit = defaults.string(forKey: Keys.unitMode),
           let parsed = SpeedUnitMode(rawValue: rawUnit) {
            self.unitMode = parsed
        } else {
            self.unitMode = .bytes
        }

        if let rawDisplay = defaults.string(forKey: Keys.displayStyle),
           let parsed = DisplayStyle(rawValue: rawDisplay) {
            self.displayStyle = parsed
        } else {
            self.displayStyle = .standard
        }

        if let rawArrow = defaults.string(forKey: Keys.arrowStyle),
           let parsed = ArrowStyle(rawValue: rawArrow) {
            self.arrowStyle = parsed
        } else {
            self.arrowStyle = .arrow
        }

        self.coloredIcons = defaults.bool(forKey: Keys.coloredIcons)
        self.selectedInterfaceBSDName = defaults.string(forKey: Keys.selectedInterface) ?? ""
    }

    var currentIntervalTitle: String {
        if let match = Self.supportedIntervals.first(where: { abs($0.value - refreshInterval) < 0.01 }) {
            return L(match.titleKey)
        }
        return L("interval.1s")
    }

    var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var launchAtLoginRequiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
