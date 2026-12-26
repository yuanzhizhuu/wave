import Foundation
import SystemConfiguration
import Network
import Darwin

struct PhysicalInterfaceInfo: Equatable {
    let bsdName: String
    let displayName: String
    let isWiFi: Bool
}

struct PhysicalInterfaceStatus: Equatable {
    let info: PhysicalInterfaceInfo
    let isConnected: Bool
}

struct ActiveNetworkInfo: Equatable {
    let isOffline: Bool
    let isWiFi: Bool
    let interfaceDisplayName: String?
    let bsdName: String?
    let localIPv4: String?
}

struct SpeedSample: Equatable {
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
    let networkInfo: ActiveNetworkInfo
}

enum SpeedSampleResult: Equatable {
    case sample(SpeedSample)
    case baselineEstablished(ActiveNetworkInfo)
    case timeGapExceeded(ActiveNetworkInfo)
    case intervalTooShort
    case readFailed
}

final class NetworkMonitor {
    /// Physical sanity ceiling (100 Gbps = 12.5 GB/s): discards impossible one-shot kernel counter jumps
    /// (e.g. driver reconnect / wrap glitch) without clamping any legitimate multi-gigabit link.
    static let maxPlausibleBytesPerSec: Double = 12_500_000_000.0

    struct CounterPair: Equatable {
        let inBytes: UInt64
        let outBytes: UInt64
    }

    private let clock = ContinuousClock()
    private var previousCounters: [String: CounterPair] = [:]
    private var lastSampleInstant: ContinuousClock.Instant?
    private var cachedPhysicalInterfaces: [PhysicalInterfaceInfo] = []
    private var physicalIndexToName: [UInt32: String] = [:]
    private var physicalNameToIndex: [String: UInt32] = [:]
    private var connectedBSDNames: Set<String> = []
    private var interfaceIPv4: [String: String] = [:]
    private var primaryBSDName: String?
    private var lastActivePhysicalBSDName: String?
    private var sysctlBuffer: [UInt8] = []
    private var pathMonitor: NWPathMonitor?
    private var dynamicStore: SCDynamicStore?
    private var onTopologyChange: (() -> Void)?

    init() {
        refreshPhysicalInterfaces()
    }

    deinit {
        stopPathMonitoring()
    }

    /// Starts pure event-driven network & IP monitoring (NWPathMonitor + SCDynamicStore) on the caller's serial queue.
    func startPathMonitoring(on queue: DispatchQueue, onChange: (() -> Void)? = nil) {
        stopPathMonitoring()
        onTopologyChange = onChange

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            self.refreshPhysicalInterfaces()
            self.onTopologyChange?()
        }
        monitor.start(queue: queue)
        pathMonitor = monitor

        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, changedKeys, info in
            guard let info else { return }
            let monitor = Unmanaged<NetworkMonitor>.fromOpaque(info).takeUnretainedValue()
            let keys = (changedKeys as? [String]) ?? []
            monitor.handleDynamicStoreChange(changedKeys: keys)
        }
        if let store = SCDynamicStoreCreate(nil, "com.wave.monitor" as CFString, callback, &context) {
            let globalKeys = [
                "State:/Network/Global/IPv4",
                "State:/Network/Global/IPv6",
                "Setup:/Network/Global/IPv4"
            ] as CFArray
            let patterns = [
                "State:/Network/Interface/.*/IPv4",
                "State:/Network/Interface/.*/IPv6"
            ] as CFArray
            SCDynamicStoreSetNotificationKeys(store, globalKeys, patterns)
            SCDynamicStoreSetDispatchQueue(store, queue)
            dynamicStore = store
        }
        refreshPhysicalInterfaces()
    }

    func stopPathMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
        if let store = dynamicStore {
            SCDynamicStoreSetDispatchQueue(store, nil)
            dynamicStore = nil
        }
        onTopologyChange = nil
    }

    /// Explicitly discards prior counters and timestamps (e.g., on system wake).
    func resetBaseline() {
        lastSampleInstant = nil
        previousCounters.removeAll(keepingCapacity: true)
    }

    private static func isIgnoredVirtualBSDName(_ bsdName: String) -> Bool {
        bsdName.hasPrefix("bridge") ||
        bsdName.hasPrefix("utun") ||
        bsdName.hasPrefix("tun") ||
        bsdName.hasPrefix("tap") ||
        bsdName.hasPrefix("lo") ||
        bsdName.hasPrefix("awdl") ||
        bsdName.hasPrefix("llw") ||
        bsdName.hasPrefix("nan") ||
        bsdName.hasPrefix("ap") ||
        bsdName.hasPrefix("anpi") ||
        bsdName.hasPrefix("feth") ||
        bsdName.hasPrefix("vmenet") ||
        bsdName.hasPrefix("vlan") ||
        bsdName.hasPrefix("bond") ||
        bsdName.hasPrefix("pktap") ||
        bsdName.hasPrefix("iptap") ||
        bsdName.hasPrefix("gif") ||
        bsdName.hasPrefix("stf") ||
        bsdName.hasPrefix("ipsec") ||
        bsdName.hasPrefix("ppp")
    }

    /// Pure predicate deciding whether SCDynamicStore interface address events require a full
    /// physical interface rescan (new hardware, unplugged interface, or hot-swapped BSD name with a new kernel `if_index`).
    static func shouldRescanInterfacesForDynamicStoreKeys(
        _ changedKeys: [String],
        knownBSDNames: Set<String>,
        cachedNameToIndex: [String: UInt32],
        liveIndexLookup: (String) -> UInt32 = { if_nametoindex($0) }
    ) -> Bool {
        for key in changedKeys {
            // Expected format: "State:/Network/Interface/<bsdName>/IPv4" or ".../IPv6"
            guard key.hasPrefix("State:/Network/Interface/") else { continue }
            let parts = key.split(separator: "/")
            guard parts.count >= 4 else { continue }
            let bsdName = String(parts[3])
            guard !isIgnoredVirtualBSDName(bsdName) else { continue }

            let liveIndex = liveIndexLookup(bsdName)
            let cachedIndex = cachedNameToIndex[bsdName]
            if !knownBSDNames.contains(bsdName) ||
                (liveIndex == 0 ? cachedIndex != nil : cachedIndex != liveIndex) {
                return true
            }
        }
        return false
    }

    private func handleDynamicStoreChange(changedKeys: [String]) {
        let knownBSDNames = Set(cachedPhysicalInterfaces.map(\.bsdName))
        let needsInterfaceRescan = Self.shouldRescanInterfacesForDynamicStoreKeys(
            changedKeys,
            knownBSDNames: knownBSDNames,
            cachedNameToIndex: physicalNameToIndex
        )

        if needsInterfaceRescan {
            refreshPhysicalInterfaces()
        } else {
            refreshConnectionState()
        }
        onTopologyChange?()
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
                    CFEqual(type, kSCNetworkInterfaceTypeWWAN) ||
                    CFEqual(type, kSCNetworkInterfaceTypeBluetooth)

                guard isPhysicalType else { continue }

                if Self.isIgnoredVirtualBSDName(bsdName) {
                    continue
                }

                let rawLocalized = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?) ?? bsdName
                if rawLocalized.localizedCaseInsensitiveContains("Bridge") ||
                    rawLocalized.contains("网桥") {
                    continue
                }

                guard seenBSDNames.insert(bsdName).inserted else { continue }

                let isWiFi = CFEqual(type, kSCNetworkInterfaceTypeIEEE80211)
                let cleanedName = cleanDisplayName(rawLocalized, bsdName: bsdName)
                result.append(PhysicalInterfaceInfo(bsdName: bsdName, displayName: cleanedName, isWiFi: isWiFi))
            }
        } else if !cachedPhysicalInterfaces.isEmpty {
            // Preserve prior hardware list across transient SCNetworkInterfaceCopyAll failures.
            result = cachedPhysicalInterfaces
        }

        if result.isEmpty {
            if if_nametoindex("en0") != 0 {
                // Neutral fallback when enumeration yields nothing but en0 exists in the kernel.
                result = [PhysicalInterfaceInfo(bsdName: "en0", displayName: L("header.network"), isWiFi: false)]
            }
        }

        cachedPhysicalInterfaces = Self.sortInterfacesNaturally(result)

        var indexMap: [UInt32: String] = [:]
        var nameToIndex: [String: UInt32] = [:]
        indexMap.reserveCapacity(result.count)
        nameToIndex.reserveCapacity(result.count)
        for info in result {
            let idx = if_nametoindex(info.bsdName)
            if idx != 0 {
                indexMap[idx] = info.bsdName
                nameToIndex[info.bsdName] = idx
            }
        }

        // Discard stale per-interface counter baselines whenever a BSD name disappears or changes kernel index
        // (e.g., USB/Thunderbolt Ethernet hot-swap reusing en5), preserving unaffected interfaces in Auto mode.
        for (oldName, oldIndex) in physicalNameToIndex {
            if nameToIndex[oldName] != oldIndex {
                previousCounters.removeValue(forKey: oldName)
                if lastActivePhysicalBSDName == oldName {
                    lastActivePhysicalBSDName = nil
                }
            }
        }
        for existingName in Array(previousCounters.keys) where nameToIndex[existingName] == nil {
            previousCounters.removeValue(forKey: existingName)
            if lastActivePhysicalBSDName == existingName {
                lastActivePhysicalBSDName = nil
            }
        }

        physicalIndexToName = indexMap
        physicalNameToIndex = nameToIndex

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

    private static func sortInterfacesNaturally(_ interfaces: [PhysicalInterfaceInfo]) -> [PhysicalInterfaceInfo] {
        interfaces.sorted { lhs, rhs in
            let bsdOrder = lhs.bsdName.localizedStandardCompare(rhs.bsdName)
            if bsdOrder != .orderedSame {
                return bsdOrder == .orderedAscending
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func refreshConnectionState() {
        let store = dynamicStore ?? SCDynamicStoreCreate(nil, "com.wave.monitor.query" as CFString, nil, nil)
        var connected: Set<String> = []
        var ipv4Map: [String: String] = [:]
        for info in cachedPhysicalInterfaces {
            let (isConnected, ipv4) = inspectInterfaceAddresses(bsdName: info.bsdName, using: store)
            if isConnected {
                connected.insert(info.bsdName)
            }
            if let ipv4 {
                ipv4Map[info.bsdName] = ipv4
            }
        }
        connectedBSDNames = connected
        interfaceIPv4 = ipv4Map

        let nextPrimary = queryPrimaryInterfaceBSDName(using: store)
        if nextPrimary != primaryBSDName {
            primaryBSDName = nextPrimary
            lastActivePhysicalBSDName = nil
        }
    }

    /// Resolves the highest-priority physical primary interface BSD name:
    /// uses macOS's global `PrimaryInterface` when it is physical; otherwise (e.g. when a VPN `utun*` owns the default route)
    /// walks macOS's `ServiceOrder` to pick the first routed physical interface.
    static func resolvePhysicalPrimaryBSDName(
        globalPrimary: String?,
        serviceOrder: [String],
        serviceLookup: (String) -> (interfaceName: String?, hasRouter: Bool)
    ) -> String? {
        if let globalPrimary, !globalPrimary.isEmpty, !isIgnoredVirtualBSDName(globalPrimary) {
            return globalPrimary
        }
        for serviceID in serviceOrder {
            let info = serviceLookup(serviceID)
            guard info.hasRouter,
                  let name = info.interfaceName,
                  !name.isEmpty,
                  !isIgnoredVirtualBSDName(name) else {
                continue
            }
            return name
        }
        return nil
    }

    private func queryPrimaryInterfaceBSDName(using store: SCDynamicStore?) -> String? {
        guard let store else { return nil }
        var globalPrimary: String?
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
               let primary = dict["PrimaryInterface"] as? String,
               !primary.isEmpty {
                globalPrimary = primary
                break
            }
        }

        if let globalPrimary, !Self.isIgnoredVirtualBSDName(globalPrimary) {
            return globalPrimary
        }

        var serviceOrder: [String] = []
        for setupKey in ["Setup:/Network/Global/IPv4", "Setup:/Network/Global/IPv6"] {
            if let setup = SCDynamicStoreCopyValue(store, setupKey as CFString) as? [String: Any],
               let order = setup["ServiceOrder"] as? [String],
               !order.isEmpty {
                serviceOrder = order
                break
            }
        }

        return Self.resolvePhysicalPrimaryBSDName(
            globalPrimary: globalPrimary,
            serviceOrder: serviceOrder
        ) { serviceID in
            for family in ["IPv4", "IPv6"] {
                let key = "State:/Network/Service/\(serviceID)/\(family)" as CFString
                if let service = SCDynamicStoreCopyValue(store, key) as? [String: Any],
                   service["Router"] != nil,
                   let name = service["InterfaceName"] as? String,
                   !name.isEmpty {
                    return (name, true)
                }
            }
            return (nil, false)
        }
    }

    private func inspectInterfaceAddresses(bsdName: String, using store: SCDynamicStore?) -> (isConnected: Bool, ipv4: String?) {
        guard let store else {
            return (false, nil)
        }

        var routableIPv4: String?
        let ipv4Key = "State:/Network/Interface/\(bsdName)/IPv4" as CFString
        if let dict = SCDynamicStoreCopyValue(store, ipv4Key) as? [String: Any],
           let addresses = dict["Addresses"] as? [String] {
            routableIPv4 = addresses.first(where: { !$0.hasPrefix("169.254.") })
        }

        if let routableIPv4 {
            return (true, routableIPv4)
        }

        let ipv6Key = "State:/Network/Interface/\(bsdName)/IPv6" as CFString
        if let dict = SCDynamicStoreCopyValue(store, ipv6Key) as? [String: Any],
           let addresses = dict["Addresses"] as? [String],
           addresses.contains(where: { !$0.lowercased().hasPrefix("fe80:") }) {
            return (true, nil)
        }

        return (false, nil)
    }

    /// Resolves active physical interface & LAN IPv4 (strictly physical hardware; never TUN/VPN virtual IPs).
    func activeNetworkInfo(onlyInterfaceBSDName: String? = nil) -> ActiveNetworkInfo {
        let selectedFilter = (onlyInterfaceBSDName?.isEmpty == false) ? onlyInterfaceBSDName : nil

        if let selected = selectedFilter {
            let info = cachedPhysicalInterfaces.first(where: { $0.bsdName == selected })
            let isConnected = connectedBSDNames.contains(selected)
            return ActiveNetworkInfo(
                isOffline: !isConnected,
                isWiFi: info?.isWiFi ?? false,
                interfaceDisplayName: info?.displayName ?? selected,
                bsdName: selected,
                localIPv4: isConnected ? interfaceIPv4[selected] : nil
            )
        }

        let connected = cachedPhysicalInterfaces.filter { connectedBSDNames.contains($0.bsdName) }
        guard !connected.isEmpty else {
            return ActiveNetworkInfo(
                isOffline: true,
                isWiFi: true,
                interfaceDisplayName: nil,
                bsdName: nil,
                localIPv4: nil
            )
        }

        // Prefer the physical interface that most recently carried above-noise-floor traffic,
        // then macOS's default-route PrimaryInterface (when physical), then an interface with IPv4.
        let preferred: PhysicalInterfaceInfo
        if let activeBSD = lastActivePhysicalBSDName,
           let match = connected.first(where: { $0.bsdName == activeBSD }) {
            preferred = match
        } else if let primaryBSD = primaryBSDName,
                  let match = connected.first(where: { $0.bsdName == primaryBSD }) {
            preferred = match
        } else if let withIPv4 = connected.first(where: { interfaceIPv4[$0.bsdName] != nil }) {
            preferred = withIPv4
        } else {
            preferred = connected[0]
        }

        return ActiveNetworkInfo(
            isOffline: false,
            isWiFi: preferred.isWiFi,
            interfaceDisplayName: preferred.displayName,
            bsdName: preferred.bsdName,
            localIPv4: interfaceIPv4[preferred.bsdName]
        )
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

    /// Overrides cached interface topology in unit tests without touching live SystemConfiguration state.
    func configureInterfacesForTesting(
        _ interfaces: [PhysicalInterfaceInfo],
        connected: Set<String>,
        ipv4: [String: String],
        primaryBSDName: String? = nil
    ) {
        cachedPhysicalInterfaces = Self.sortInterfacesNaturally(interfaces)
        connectedBSDNames = connected
        interfaceIPv4 = ipv4
        self.primaryBSDName = primaryBSDName
        lastActivePhysicalBSDName = nil
        resetBaseline()
    }

    /// Samples 64-bit byte counters from the kernel routing table (NET_RT_IFLIST2)
    /// and computes upload/download speed across real physical interfaces only.
    /// Explicitly distinguishes valid speed samples, baseline resets, abnormal intervals, and kernel read failures.
    func sample(expectedInterval: TimeInterval, onlyInterfaceBSDName: String? = nil) -> SpeedSampleResult {
        let now = clock.now
        let currentCounters = readKernelInterfaceCounters()
        return evaluateSample(
            currentCounters: currentCounters,
            at: now,
            expectedInterval: expectedInterval,
            onlyInterfaceBSDName: onlyInterfaceBSDName
        )
    }

    private static func sanitizedCounterDelta(current: UInt64, previous: UInt64, dt: Double) -> UInt64 {
        guard current >= previous else { return 0 }
        let delta = current - previous
        return (Double(delta) / dt) <= maxPlausibleBytesPerSec ? delta : 0
    }

    /// Pure state transition for a single counter snapshot at a given monotonic instant.
    func evaluateSample(
        currentCounters: [String: CounterPair]?,
        at now: ContinuousClock.Instant,
        expectedInterval: TimeInterval,
        onlyInterfaceBSDName: String? = nil
    ) -> SpeedSampleResult {
        guard let currentCounters else {
            return .readFailed
        }
        let selectedFilter = (onlyInterfaceBSDName?.isEmpty == false) ? onlyInterfaceBSDName : nil

        guard let prevInstant = lastSampleInstant else {
            previousCounters = currentCounters
            lastSampleInstant = now
            return .baselineEstablished(activeNetworkInfo(onlyInterfaceBSDName: selectedFilter))
        }

        let elapsed = prevInstant.duration(to: now)
        let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        if dt <= 0.05 {
            // Preserve the prior baseline so the next normal tick still measures accurately.
            return .intervalTooShort
        }

        let maxValidDt = max(expectedInterval * 3.5, 15.0)
        if dt > maxValidDt {
            previousCounters = currentCounters
            lastSampleInstant = now
            return .timeGapExceeded(activeNetworkInfo(onlyInterfaceBSDName: selectedFilter))
        }

        var totalDeltaIn: UInt64 = 0
        var totalDeltaOut: UInt64 = 0

        if let selected = selectedFilter {
            if let curr = currentCounters[selected], let prev = previousCounters[selected] {
                totalDeltaIn &+= Self.sanitizedCounterDelta(current: curr.inBytes, previous: prev.inBytes, dt: dt)
                totalDeltaOut &+= Self.sanitizedCounterDelta(current: curr.outBytes, previous: prev.outBytes, dt: dt)
            }
        } else {
            var dominantBSD: String?
            var dominantBytes: UInt64 = 0
            for info in cachedPhysicalInterfaces {
                let name = info.bsdName
                guard let curr = currentCounters[name],
                      let prev = previousCounters[name] else {
                    continue
                }
                let dIn = Self.sanitizedCounterDelta(current: curr.inBytes, previous: prev.inBytes, dt: dt)
                let dOut = Self.sanitizedCounterDelta(current: curr.outBytes, previous: prev.outBytes, dt: dt)
                totalDeltaIn &+= dIn
                totalDeltaOut &+= dOut
                let hasVisibleRate = SpeedFormatter.isActiveRate(Double(dIn) / dt) ||
                    SpeedFormatter.isActiveRate(Double(dOut) / dt)
                let combined = dIn &+ dOut
                if hasVisibleRate && combined > dominantBytes && connectedBSDNames.contains(name) {
                    dominantBytes = combined
                    dominantBSD = name
                }
            }
            // Require at least one direction >= noise floor (matching readout & sparkline activity) before switching
            // the active interface indicator, ranking eligible interfaces by combined throughput.
            if let dominantBSD {
                lastActivePhysicalBSDName = dominantBSD
            }
        }

        previousCounters = currentCounters
        lastSampleInstant = now

        return .sample(SpeedSample(
            uploadBytesPerSec: Double(totalDeltaOut) / dt,
            downloadBytesPerSec: Double(totalDeltaIn) / dt,
            networkInfo: activeNetworkInfo(onlyInterfaceBSDName: selectedFilter)
        ))
    }

    private func readKernelInterfaceCounters() -> [String: CounterPair]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var actualLength: size_t = 0
        var succeeded = false

        for _ in 0..<3 {
            if sysctlBuffer.isEmpty {
                var length: size_t = 0
                guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else {
                    return nil
                }
                sysctlBuffer = [UInt8](repeating: 0, count: length + 512)
            }

            actualLength = sysctlBuffer.count
            if sysctl(&mib, UInt32(mib.count), &sysctlBuffer, &actualLength, nil, 0) == 0 {
                succeeded = true
                break
            }

            if errno == ENOMEM {
                var needed: size_t = 0
                if sysctl(&mib, UInt32(mib.count), nil, &needed, nil, 0) == 0, needed > 0 {
                    sysctlBuffer = [UInt8](repeating: 0, count: max(sysctlBuffer.count * 2, needed + 2048))
                } else {
                    sysctlBuffer = [UInt8](repeating: 0, count: sysctlBuffer.count * 2)
                }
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
