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

    /// Sub-512 B/s (0.5 KB/s) background chatter (ARP, keep-alive, mDNS) is treated as idle in both unit modes.
    static let noiseFloorBytesPerSec: Double = 512.0

    /// Formats bytes per second into compact menu bar strings using pure Swift integer math.
    /// Guaranteed <= 9 characters across 0 KB/s ... 999 GB/s so menu bar text never clips.
    static func formatRate(_ bytesPerSec: Double, mode: SpeedUnitMode = .bytes) -> String {
        if bytesPerSec < noiseFloorBytesPerSec {
            return mode == .bytes ? "0 KB/s" : "0 Kbps"
        }

        switch mode {
        case .bytes:
            let kb = 1024.0
            let mb = kb * 1024.0
            let gb = mb * 1024.0

            if bytesPerSec < 1023.5 {
                return "\(format0(bytesPerSec)) B/s"
            } else if bytesPerSec < 1023.5 * kb {
                return "\(formatCompact(bytesPerSec / kb, allowTwoDecimals: false)) KB/s"
            } else if bytesPerSec < 1023.5 * mb {
                return "\(formatCompact(bytesPerSec / mb, allowTwoDecimals: true)) MB/s"
            } else {
                return "\(formatCompact(bytesPerSec / gb, allowTwoDecimals: true)) GB/s"
            }

        case .bits:
            let bitsPerSec = bytesPerSec * 8.0
            let kb = 1000.0
            let mb = kb * 1000.0
            let gb = mb * 1000.0

            if bitsPerSec < 999.5 * kb {
                return "\(formatCompact(bitsPerSec / kb, allowTwoDecimals: false)) Kbps"
            } else if bitsPerSec < 999.5 * mb {
                return "\(formatCompact(bitsPerSec / mb, allowTwoDecimals: true)) Mbps"
            } else {
                return "\(formatCompact(bitsPerSec / gb, allowTwoDecimals: true)) Gbps"
            }
        }
    }
}
