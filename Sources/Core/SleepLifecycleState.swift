import Foundation

enum SleepLifecycleEvent: Equatable {
    case systemWillSleep
    case displayDidSleep
    case systemDidWake(allDisplaysAsleep: Bool?)
    case wakeDisplayRecheck(allDisplaysAsleep: Bool?)
    case displayDidWake
    case screenParametersChanged(allDisplaysAsleep: Bool?)
    case menuWillOpen(allDisplaysAsleep: Bool?)
}

enum SleepLifecycleTransition: Equatable {
    case unchanged
    case pause
    case resume
}

/// Pure state machine governing monitoring pause/resume across system sleep, display sleep,
/// Dark Wake (Power Nap), clamshell external displays, and menu-open wake recovery.
struct SleepLifecycleState: Equatable {
    private(set) var isSystemAsleep: Bool = false
    private(set) var isDisplayAsleep: Bool = false

    var isPaused: Bool {
        isSystemAsleep || isDisplayAsleep
    }

    /// True when the system has woken while displays still appear asleep (genuine Dark Wake or
    /// transient backlight/external-display handshake lag), warranting one delayed display recheck.
    var needsWakeDisplayRecheck: Bool {
        !isSystemAsleep && isDisplayAsleep
    }

    mutating func apply(_ event: SleepLifecycleEvent) -> SleepLifecycleTransition {
        let wasPaused = isPaused

        switch event {
        case .systemWillSleep:
            isSystemAsleep = true

        case .displayDidSleep:
            isDisplayAsleep = true

        case .systemDidWake(let allDisplaysAsleep):
            isSystemAsleep = false
            // Stay paused during Dark Wake (Power Nap) even if screensDidSleepNotification was missed before sleep,
            // while still waking properly in clamshell mode with an awake external display.
            if let allDisplaysAsleep {
                isDisplayAsleep = allDisplaysAsleep
            }

        case .wakeDisplayRecheck(let allDisplaysAsleep):
            if needsWakeDisplayRecheck && allDisplaysAsleep == false {
                isDisplayAsleep = false
            }

        case .displayDidWake:
            isDisplayAsleep = false
            isSystemAsleep = false

        case .screenParametersChanged(let allDisplaysAsleep):
            if isDisplayAsleep && !isSystemAsleep && allDisplaysAsleep == false {
                isDisplayAsleep = false
            }

        case .menuWillOpen(let allDisplaysAsleep):
            if isPaused && allDisplaysAsleep != true {
                isSystemAsleep = false
                isDisplayAsleep = false
            }
        }

        let nowPaused = isPaused
        if !wasPaused && nowPaused {
            return .pause
        }
        if wasPaused && !nowPaused {
            return .resume
        }
        return .unchanged
    }
}
