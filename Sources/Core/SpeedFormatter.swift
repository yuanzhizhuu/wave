import Foundation

enum SpeedFormatter {
    private static func format0(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    private static func format1(_ value: Double) -> String {
        let scaled = Int((value * 10.0).rounded())
        return "\(scaled / 10).\(scaled % 10)"
    }

    private static func format2(_ value: Double) -> String {
        let scaled = Int((value * 100.0).rounded())
        let frac = scaled % 100
        return frac < 10 ? "\(scaled / 100).0\(frac)" : "\(scaled / 100).\(frac)"
    }

    private static func formatCompact(_ value: Double, allowTwoDecimals: Bool) -> String {
        if value >= 99.95 {
            return format0(value)
        } else if value >= 9.995 || !allowTwoDecimals {
            return format1(value)
        } else {
            return format2(value)
        }
    }

    /// Sub-1 KB/s (1024 B/s) background chatter (ARP, keep-alive, mDNS) is treated as idle in both unit modes.
    static let noiseFloorBytesPerSec: Double = 1024.0
    /// Upper clamp preventing Int64 rounding overflow on corrupted kernel counter deltas (`1 PB/s`).
    private static let maxFormattableBytesPerSec: Double = 1e15

    /// Single source of truth for whether a raw rate crosses the `1 KB/s` (`1,024 B/s`) noise floor.
    /// Shared across formatted readouts, sparkline amplitudes, status arrows, and hover anchor dots.
    static func isActiveRate(_ bytesPerSec: Double) -> Bool {
        bytesPerSec.isFinite && bytesPerSec >= noiseFloorBytesPerSec
    }

    /// Formats bytes per second into compact menu bar strings using pure Swift integer math.
    /// Standard mode preserves the exact original format (`KB/s`, `Kbps`, 1023.5 byte rollover).
    /// Compact mode uses single-letter units (`K`, `M`, `G`) and rolls over at 999.5 for crisp 3-digit visual rhythm.
    static func formatRate(
        _ bytesPerSec: Double,
        mode: SpeedUnitMode = .bytes,
        displayStyle: DisplayStyle = .standard
    ) -> String {
        let compact = (displayStyle == .compact)
        guard isActiveRate(bytesPerSec) else {
            switch (mode, compact) {
            case (.bytes, false): return "0 KB/s"
            case (.bits, false): return "0 Kbps"
            case (_, true): return "0 K"
            }
        }

        let safeBytesPerSec = min(bytesPerSec, maxFormattableBytesPerSec)

        switch mode {
        case .bytes:
            let kb = 1024.0
            let mb = kb * 1024.0
            let gb = mb * 1024.0
            let rollover = compact ? 999.5 : 1023.5
            let kUnit = compact ? "K" : "KB/s"
            let mUnit = compact ? "M" : "MB/s"
            let gUnit = compact ? "G" : "GB/s"

            if safeBytesPerSec < rollover * kb {
                return "\(formatCompact(safeBytesPerSec / kb, allowTwoDecimals: false)) \(kUnit)"
            } else if safeBytesPerSec < rollover * mb {
                return "\(formatCompact(safeBytesPerSec / mb, allowTwoDecimals: true)) \(mUnit)"
            } else {
                return "\(formatCompact(safeBytesPerSec / gb, allowTwoDecimals: true)) \(gUnit)"
            }

        case .bits:
            let bitsPerSec = safeBytesPerSec * 8.0
            let kb = 1000.0
            let mb = kb * 1000.0
            let gb = mb * 1000.0
            let kUnit = compact ? "K" : "Kbps"
            let mUnit = compact ? "M" : "Mbps"
            let gUnit = compact ? "G" : "Gbps"

            if bitsPerSec < 999.5 * kb {
                return "\(formatCompact(bitsPerSec / kb, allowTwoDecimals: false)) \(kUnit)"
            } else if bitsPerSec < 999.5 * mb {
                return "\(formatCompact(bitsPerSec / mb, allowTwoDecimals: true)) \(mUnit)"
            } else {
                return "\(formatCompact(bitsPerSec / gb, allowTwoDecimals: true)) \(gUnit)"
            }
        }
    }
}
