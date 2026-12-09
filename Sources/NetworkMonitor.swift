import Foundation
import SystemConfiguration
import Network
import Darwin

struct PhysicalInterfaceInfo: Equatable {
    let bsdName: String
    let displayName: String

    /// Clean label with BSD name, guaranteed never to duplicate "(enX) (enX)".
    var labeledName: String {
        "\(displayName) (\(bsdName))"
    }
}

struct PhysicalInterfaceStatus: Equatable {
    let info: PhysicalInterfaceInfo
    let isConnected: Bool
}

struct SpeedSample {
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
}

final class NetworkMonitor {
    private struct CounterPair {
        let inBytes: UInt64
        let outBytes: UInt64
    }

    private let clock = ContinuousClock()
    private var previousCounters: [String: CounterPair] = [:]
    private var lastSampleInstant: ContinuousClock.Instant?
    private var cachedPhysicalInterfaces: [PhysicalInterfaceInfo] = []
    private var physicalIndexToName: [UInt32: String] = [:]
    private var connectedBSDNames: Set<String> = []
    private var sysctlBuffer: [UInt8] = []
    private var pathMonitor: NWPathMonitor?
    private let dynamicStore: SCDynamicStore?

    init() {
        self.dynamicStore = SCDynamicStoreCreate(nil, "com.wave.monitor" as CFString, nil, nil)
        refreshPhysicalInterfaces()
    }

    /// Starts event-driven network topology monitoring on the caller's serial queue.
    func startPathMonitoring(on queue: DispatchQueue) {
        stopPathMonitoring()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.refreshPhysicalInterfaces()
        }
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    func stopPathMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    /// Explicitly discards prior counters and timestamps (e.g., on system wake).
    func resetBaseline() {
        lastSampleInstant = nil
        previousCounters.removeAll(keepingCapacity: true)
    }

    /// Discovers real hardware network interfaces, cleans localized names,
    /// and resolves which physical interfaces currently hold routable IP addresses.
    func refreshPhysicalInterfaces() {
        var result: [PhysicalInterfaceInfo] = []
        var seenBSDNames: Set<String> = []

        if let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for iface in interfaces {
                guard let bsdName = SCNetworkInterfaceGetBSDName(iface) as String?,
                      let type = SCNetworkInterfaceGetInterfaceType(iface) else {
                    continue
                }

                let isPhysicalType =
                    CFEqual(type, kSCNetworkInterfaceTypeIEEE80211) ||
                    CFEqual(type, kSCNetworkInterfaceTypeEthernet) ||
                    CFEqual(type, kSCNetworkInterfaceTypeWWAN)

                guard isPhysicalType else { continue }

                if bsdName.hasPrefix("bridge") ||
                    bsdName.hasPrefix("utun") ||
                    bsdName.hasPrefix("lo") ||
                    bsdName.hasPrefix("awdl") ||
                    bsdName.hasPrefix("llw") ||
                    bsdName.hasPrefix("ap") ||
                    bsdName.hasPrefix("anpi") ||
                    bsdName.hasPrefix("feth") ||
                    bsdName.hasPrefix("vmenet") ||
                    bsdName.hasPrefix("gif") ||
                    bsdName.hasPrefix("stf") {
                    continue
                }

                let rawLocalized = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?) ?? bsdName
                if rawLocalized.localizedCaseInsensitiveContains("Bridge") ||
                    rawLocalized.contains("网桥") {
                    continue
                }

                guard seenBSDNames.insert(bsdName).inserted else { continue }

                let cleanedName = cleanDisplayName(rawLocalized, bsdName: bsdName)
                result.append(PhysicalInterfaceInfo(bsdName: bsdName, displayName: cleanedName))
            }
        }

        if result.isEmpty {
            result = [PhysicalInterfaceInfo(bsdName: "en0", displayName: "Wi-Fi")]
        }

        cachedPhysicalInterfaces = result

        var indexMap: [UInt32: String] = [:]
        indexMap.reserveCapacity(result.count)
        for info in result {
            let idx = if_nametoindex(info.bsdName)
            if idx != 0 {
                indexMap[idx] = info.bsdName
            }
        }
        physicalIndexToName = indexMap

        refreshConnectionState()
    }

    private func cleanDisplayName(_ raw: String, bsdName: String) -> String {
        var name = raw
        // Strip redundant "(en2)" or "（en2）" suffixes already embedded by macOS localized names
        let patterns = [
            " (\(bsdName))",
            "(\(bsdName))",
            " （\(bsdName)）",
            "（\(bsdName)）"
        ]
        for pattern in patterns {
            if name.hasSuffix(pattern) {
                name = String(name.dropLast(pattern.count))
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? bsdName : trimmed
    }

    private func refreshConnectionState() {
        var connected: Set<String> = []
        for info in cachedPhysicalInterfaces {
            if hasAssignedIPAddress(bsdName: info.bsdName) {
                connected.insert(info.bsdName)
            }
        }
        connectedBSDNames = connected
    }

    private func hasAssignedIPAddress(bsdName: String) -> Bool {
        guard let store = dynamicStore else { return false }
        for proto in ["IPv4", "IPv6"] {
            let key = "State:/Network/Interface/\(bsdName)/\(proto)" as CFString
            if let dict = SCDynamicStoreCopyValue(store, key) as? [String: Any],
               let addresses = dict["Addresses"] as? [String],
               !addresses.isEmpty {
                if proto == "IPv4" {
                    if addresses.contains(where: { !$0.hasPrefix("169.254.") }) {
                        return true
                    }
                } else {
                    if addresses.contains(where: { !$0.lowercased().hasPrefix("fe80:") }) {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Read-only snapshot of current physical interfaces and their connection state.
    /// Does not modify byte counter baselines or sampling timestamps.
    func currentInterfaceStatuses() -> [PhysicalInterfaceStatus] {
        let connected = cachedPhysicalInterfaces
            .filter { connectedBSDNames.contains($0.bsdName) }
            .map { PhysicalInterfaceStatus(info: $0, isConnected: true) }
        let disconnected = cachedPhysicalInterfaces
            .filter { !connectedBSDNames.contains($0.bsdName) }
            .map { PhysicalInterfaceStatus(info: $0, isConnected: false) }
        return connected + disconnected
    }

    /// Samples 64-bit byte counters from the kernel routing table (NET_RT_IFLIST2)
    /// and computes upload/download speed across real physical interfaces only.
    /// Returns `nil` if the kernel read transiently fails, preserving the prior baseline.
    func sample(expectedInterval: TimeInterval, onlyInterfaceBSDName: String? = nil) -> SpeedSample? {
        let now = clock.now
        guard let currentCounters = readKernelInterfaceCounters() else {
            return nil
        }
        let selectedFilter = (onlyInterfaceBSDName?.isEmpty == false) ? onlyInterfaceBSDName : nil

        guard let prevInstant = lastSampleInstant else {
            previousCounters = currentCounters
            lastSampleInstant = now
            return SpeedSample(
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0
            )
        }

        let elapsed = prevInstant.duration(to: now)
        let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        let maxValidDt = max(expectedInterval * 3.5, 15.0)
        if dt <= 0.05 || dt > maxValidDt {
            previousCounters = currentCounters
            lastSampleInstant = now
            return SpeedSample(
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0
            )
        }

        var totalDeltaIn: UInt64 = 0
        var totalDeltaOut: UInt64 = 0

        if let selected = selectedFilter {
            if let curr = currentCounters[selected], let prev = previousCounters[selected] {
                if curr.inBytes >= prev.inBytes {
                    totalDeltaIn &+= (curr.inBytes - prev.inBytes)
                }
                if curr.outBytes >= prev.outBytes {
                    totalDeltaOut &+= (curr.outBytes - prev.outBytes)
                }
            }
        } else {
            for info in cachedPhysicalInterfaces {
                let name = info.bsdName
                guard let curr = currentCounters[name],
                      let prev = previousCounters[name] else {
                    continue
                }
                if curr.inBytes >= prev.inBytes {
                    totalDeltaIn &+= (curr.inBytes - prev.inBytes)
                }
                if curr.outBytes >= prev.outBytes {
                    totalDeltaOut &+= (curr.outBytes - prev.outBytes)
                }
            }
        }

        previousCounters = currentCounters
        lastSampleInstant = now

        return SpeedSample(
            uploadBytesPerSec: Double(totalDeltaOut) / dt,
            downloadBytesPerSec: Double(totalDeltaIn) / dt
        )
    }

    private func readKernelInterfaceCounters() -> [String: CounterPair]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var actualLength: size_t = 0
        var succeeded = false

        for _ in 0..<3 {
            var length: size_t = 0
            guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else {
                return nil
            }

            if sysctlBuffer.count < length {
                sysctlBuffer = [UInt8](repeating: 0, count: length + 512)
            }

            actualLength = sysctlBuffer.count
            if sysctl(&mib, UInt32(mib.count), &sysctlBuffer, &actualLength, nil, 0) == 0 {
                succeeded = true
                break
            }

            if errno == ENOMEM {
                sysctlBuffer = [UInt8](repeating: 0, count: max(sysctlBuffer.count * 2, length + 2048))
                continue
            }
            return nil
        }

        guard succeeded, actualLength > 0 else {
            return nil
        }

        if physicalIndexToName.isEmpty {
            refreshPhysicalInterfaces()
        }

        var result: [String: CounterPair] = [:]
        result.reserveCapacity(physicalIndexToName.count)
        var offset = 0

        sysctlBuffer.withUnsafeBytes { rawBuffer in
            while offset + MemoryLayout<if_msghdr>.size <= actualLength {
                let hdr = rawBuffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= actualLength else { break }

                if Int32(hdr.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= actualLength {
                    let ifm2 = rawBuffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if let name = physicalIndexToName[UInt32(ifm2.ifm_index)] {
                        result[name] = CounterPair(
                            inBytes: ifm2.ifm_data.ifi_ibytes,
                            outBytes: ifm2.ifm_data.ifi_obytes
                        )
                    }
                }

                offset += msgLen
            }
        }

        return result
    }
}
