import Foundation
import CoreFoundation
import SystemConfiguration
import Darwin
import NativeRouteBridge
import TidewayDaemonCore

package struct NativeTUNRoute: Codable, Equatable, Sendable {
    package let key: String
    package let gateway: String, interfaceName: String, index: UInt16, flags: UInt32, wire: Data

    package var identity: String {
        key + ":" + gateway + ":" + interfaceName + ":" + String(index) + ":" + String(flags & ~UInt32(RTF_DONE | RTF_WASCLONED))
    }

    /// True when an existing `utun` gateway route represents an active VPN
    /// takeover rather than macOS's built-in interface-scoped IPv6 link-local defaults.
    package var isActiveTakeoverUTunGateway: Bool {
        guard interfaceName.hasPrefix("utun"), flags & UInt32(RTF_GATEWAY) != 0 else {
            return false
        }
        // macOS system services (identityservicesd / nesessionmanager) maintain
        // interface-scoped (RTF_IFSCOPE) IPv6 link-local (fe80::) default routes on utun0..N.
        // Scoped link-local routes do not capture unscoped host traffic.
        let isSystemScopedLinkLocalIPv6 = (flags & UInt32(RTF_IFSCOPE)) != 0
            && key == "::/::"
            && gateway.lowercased().hasPrefix("fe80:")
        return !isSystemScopedLinkLocalIPv6
    }

    /// Matches an active owned `utun` route, including the post-detach state where XNU
    /// clears `if_indextoname(index)` (`interfaceName == ""`) while retaining the static route entry.
    package func matchesOwned(_ applied: NativeTUNRoute) -> Bool {
        if identity == applied.identity { return true }
        let mask = ~UInt32(RTF_DONE | RTF_WASCLONED)
        return interfaceName.isEmpty
            && applied.interfaceName.hasPrefix("utun")
            && key == applied.key
            && gateway == applied.gateway
            && index == applied.index
            && (flags & mask) == (applied.flags & mask)
    }

    package init(_ value: XTRoute) {
        func text<T>(_ x: T) -> String {
            withUnsafeBytes(of: x) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        }
        key = text(value.destination) + "/" + text(value.mask)
        gateway = text(value.gateway)
        interfaceName = text(value.interface_name)
        index = value.index
        flags = value.flags
        wire = withUnsafeBytes(of: value) { Data($0) }
    }

    package static func snapshot() throws -> [Self] {
        var values = [XTRoute](repeating: .init(), count: 4096)
        var n: UInt32 = 0
        let result = xt_routes(&values, 4096, &n)
        guard result == 0 else {
            throw NativeRuntimeFailure("routeObservation", "路由讀取失敗（\(result)）；禁止接管")
        }
        return values.prefix(Int(n)).map(Self.init)
    }

    package func change(add: Bool) throws {
        guard wire.count == MemoryLayout<XTRoute>.size else {
            throw NativeRuntimeFailure("routeJournal", "路由 journal ABI 不符")
        }
        var value = XTRoute()
        withUnsafeMutableBytes(of: &value) { _ = wire.copyBytes(to: $0) }
        let result = xt_route_change(&value, add ? 1 : 0)
        guard result == 0 else {
            throw NativeRuntimeFailure("routeRecovery", "路由回復未確認（\(result)）")
        }
    }
}

package struct NativeTUNScope: Codable, Equatable, Sendable {
    package let serviceID: String, locationID: String, interfaceName: String, interfaceFingerprint: String

    package init(serviceID: String, locationID: String, interfaceName: String, interfaceFingerprint: String) {
        self.serviceID = serviceID
        self.locationID = locationID
        self.interfaceName = interfaceName
        self.interfaceFingerprint = interfaceFingerprint
    }

    package static func sanitizedFingerprintValue(_ value: Any) -> PreferenceValue {
        switch value {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .boolean(n.boolValue)
            }
            if CFNumberIsFloatType(unsafeBitCast(n, to: CFNumber.self)) {
                return .real(n.doubleValue.isFinite ? n.doubleValue : 0)
            }
            guard n.decimalValue <= Decimal(Int64.max), n.decimalValue >= Decimal(Int64.min) else {
                return .string(n.stringValue)
            }
            return .integer(n.int64Value)
        case let s as String:
            return .string(s)
        case let d as Data:
            return .data(d)
        case let d as Date:
            return .date(d)
        case let a as [Any]:
            return .array(a.map(sanitizedFingerprintValue))
        case let d as [String: Any]:
            return .dictionary(d.mapValues(sanitizedFingerprintValue))
        default:
            return .string(String(describing: value))
        }
    }

    package static func current(_ store: SCDynamicStore) throws -> Self {
        let state = (SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any])
            ?? (SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv6" as CFString) as? [String: Any])
            ?? [:]
        guard let service = state["PrimaryService"] as? String,
              let interface = state["PrimaryInterface"] as? String,
              let preferences = SCPreferencesCreate(nil, "Tideway TUN scope" as CFString, nil),
              let location = SCPreferencesGetValue(preferences, "CurrentSet" as CFString) as? String else {
            throw NativeRuntimeFailure("networkScopeUnavailable", "目前 network service／location 尚無可綁定狀態")
        }
        let ipv4 = (SCDynamicStoreCopyValue(store, ("State:/Network/Service/" + service + "/IPv4") as CFString) as? [String: Any]) ?? [:]
        let ipv6 = (SCDynamicStoreCopyValue(store, ("State:/Network/Service/" + service + "/IPv6") as CFString) as? [String: Any]) ?? [:]
        let payload: [String: PreferenceValue] = [
            "service": .string(service),
            "location": .string(location),
            "interface": .string(interface),
            "index": .integer(Int64(if_nametoindex(interface))),
            "ipv4": sanitizedFingerprintValue(ipv4),
            "ipv6": sanitizedFingerprintValue(ipv6),
        ]
        let data = try NativeWire.canonical(payload)
        return .init(serviceID: service, locationID: location, interfaceName: interface, interfaceFingerprint: NativeWire.digest(data))
    }
}

package struct NativeTUNInterface: Codable, Equatable, Sendable {
    package let name: String, index: UInt32, fd: Int32, unit: UInt32, socketDigest: String

    package init(name: String, index: UInt32, fd: Int32, unit: UInt32, socketDigest: String) {
        self.name = name
        self.index = index
        self.fd = fd
        self.unit = unit
        self.socketDigest = socketDigest
    }

    package func acceptsTransition(to next: NativeTUNInterface) -> Bool {
        if self == next { return true }
        return fd < 0 && next.fd >= 0 && name == next.name && index == next.index && unit == next.unit
    }
}

package struct OwnedUTunHandle: Sendable {
    package let fd: Int32
    package let name: String
    package let index: UInt32
    package let unit: UInt32

    package func closeFD() {
        if fd >= 0 { Darwin.close(fd) }
    }
}

package struct TUNProxyServiceSnapshot: Codable, Equatable, Sendable {
    package let serviceID: String
    package let originalProxies: PreferenceEntity
    package let existed: Bool

    package init(serviceID: String, originalProxies: PreferenceEntity, existed: Bool) {
        self.serviceID = serviceID
        self.originalProxies = originalProxies
        self.existed = existed
    }
}

/// Single atomic state file capturing pre-takeover system proxies, DNS, utun,
/// PF_ROUTE routes, and pfctl anchor status so normal stop, agent loss, or
/// reboot recovery restores exact baseline state deterministically.
package struct TUNRecoverySnapshot: Codable, Equatable, Sendable {
    package var format: Int = 1
    package var cleaned: Bool
    package let sessionID: UUID
    package let helperInstance: UUID
    package var workerPID: Int32?
    package var workerInstanceID: UUID?
    package var utunName: String?
    package var utunIndex: UInt32?
    package var pfAnchorApplied: Bool
    package var pfAnchorName: String?
    package var dnsKey: String?
    package var dnsBefore: PreferenceEntity?
    package var dnsApplied: PreferenceEntity?
    package var originalProxies: [TUNProxyServiceSnapshot]
    package var beforeRoutes: [NativeTUNRoute]
    package var appliedRoutes: [NativeTUNRoute]
    package var appliedProxies: [TUNProxyServiceSnapshot]?
    package var proxyMutationPending: Bool? = nil
    package var preserved: [String]
    package var reason: String?
    package var updatedAt: Date

    package init(
        cleaned: Bool = false,
        sessionID: UUID,
        helperInstance: UUID,
        workerPID: Int32? = nil,
        workerInstanceID: UUID? = nil,
        utunName: String? = nil,
        utunIndex: UInt32? = nil,
        pfAnchorApplied: Bool = false,
        pfAnchorName: String? = NativeTUNNetwork.pfAnchorName,
        dnsKey: String? = nil,
        dnsBefore: PreferenceEntity? = nil,
        dnsApplied: PreferenceEntity? = nil,
        originalProxies: [TUNProxyServiceSnapshot] = [],
        appliedProxies: [TUNProxyServiceSnapshot]? = nil,
        proxyMutationPending: Bool? = nil,
        beforeRoutes: [NativeTUNRoute] = [],
        appliedRoutes: [NativeTUNRoute] = [],
        preserved: [String] = [],
        reason: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.cleaned = cleaned
        self.sessionID = sessionID
        self.helperInstance = helperInstance
        self.workerPID = workerPID
        self.workerInstanceID = workerInstanceID
        self.utunName = utunName
        self.utunIndex = utunIndex
        self.pfAnchorApplied = pfAnchorApplied
        self.pfAnchorName = pfAnchorName
        self.dnsKey = dnsKey
        self.dnsBefore = dnsBefore
        self.dnsApplied = dnsApplied
        self.originalProxies = originalProxies
        self.appliedProxies = appliedProxies
        self.proxyMutationPending = proxyMutationPending
        self.beforeRoutes = beforeRoutes
        self.appliedRoutes = appliedRoutes
        self.preserved = preserved
        self.reason = reason
        self.updatedAt = updatedAt
    }
}

package struct NativeTUNJournal: Codable, Sendable {
    package var format = 1
    package let sessionID: UUID, helperInstance: UUID, agent: WorkerIdentity, plan: NativeTUNPlan
    package var scope: NativeTUNScope
    package let before: [NativeTUNRoute], beforeInterfaces: [String], dnsKey: String, dnsBefore: PreferenceEntity
    package var worker: NativeProcessReceipt?, ownedInterface: NativeTUNInterface?, applied: [NativeTUNRoute] = [], external: [NativeTUNRoute] = []
    package var dnsApplied: PreferenceEntity?
    package var phase = "prepared"
    package var preserved: [String] = [], failures: [String] = []

    package init(
        sessionID: UUID,
        helperInstance: UUID,
        agent: WorkerIdentity,
        plan: NativeTUNPlan,
        scope: NativeTUNScope,
        before: [NativeTUNRoute],
        beforeInterfaces: [String],
        dnsKey: String,
        dnsBefore: PreferenceEntity
    ) {
        self.sessionID = sessionID
        self.helperInstance = helperInstance
        self.agent = agent
        self.plan = plan
        self.scope = scope
        self.before = before
        self.beforeInterfaces = beforeInterfaces
        self.dnsKey = dnsKey
        self.dnsBefore = dnsBefore
    }
}

package enum NativeTUNReconcile {
    package static func workerStopped(_ worker: NativeProcessReceipt?) -> Bool {
        guard let worker else { return true }
        return !worker.alive && worker.reaped
    }

    package static func cleanupConfirmed(
        recovered: Bool,
        activeWorker: Bool,
        upload: Bool,
        admissionReady: Bool,
        journal: NativeTUNJournal?,
        snapshot: TUNRecoverySnapshot? = nil
    ) -> Bool {
        recovered
            && !activeWorker
            && !upload
            && admissionReady
            && workerStopped(journal?.worker)
            && (journal == nil || ["restored", "restoredPreservingExternal"].contains(journal!.phase))
            && (snapshot == nil || snapshot!.cleaned)
    }

    // A current third-party value is preserved. Absent is a value; it is not proof that Close restored a deleted before route.
    package static func decision(before: NativeTUNRoute?, applied: NativeTUNRoute?, current: NativeTUNRoute?, scopeMatches: Bool) -> String {
        if let current, let applied, current.matchesOwned(applied) {
            return before != nil && scopeMatches ? "replaceWithBefore" : "removeOwned"
        }
        if current == nil, before != nil, applied != nil, scopeMatches {
            return "restoreMissingBefore"
        }
        if current?.identity == before?.identity {
            return "alreadyOriginal"
        }
        return "preserveExternal"
    }

    package static func proxyRestoreDecision(before: PreferenceEntity, applied: PreferenceEntity?, current: PreferenceEntity) -> String {
        if current == before { return "alreadyOriginal" }
        if let applied, current == applied { return "restoreOriginal" }
        return "preserveExternal"
    }

    package static func dnsRestore(before: PreferenceEntity, applied: PreferenceEntity, current: PreferenceEntity) -> PreferenceEntity {
        // Resolver fields form one dependent group. A third-party change preserves the entire current resolver.
        guard current == applied else { return current }
        var values = current.values
        for (key, written) in applied.values where current.values[key] == written {
            if let original = before.values[key] { values[key] = original } else { values.removeValue(forKey: key) }
        }
        if values.isEmpty, !before.exists { return .absent }
        return .present(values)
    }
}

package final class NativeTUNNetwork: @unchecked Sendable {
    package static let pfAnchorName = "com.apple/tideway.tun"

    private let root: URL
    private let store: SCDynamicStore
    private let journalURL: URL
    private let snapshotURL: URL
    private var lastSavedDigest: String?
    private var lastSnapshotDigest: String?
    package private(set) var writes = 0

    // C structures from <sys/kern_control.h> / <net/if_utun.h> expressed directly
    // to avoid brittle private header ioctl macro dependencies.
    private struct KernelCtlInfo {
        var ctl_id: UInt32 = 0
        var ctl_name: (
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8,
            Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8, Int8
        ) = (
            0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
            0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
            0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
            0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        )
    }

    private struct SockAddrCtl {
        var sc_len: UInt8 = 0
        var sc_family: UInt8 = 0
        var ss_sysaddr: UInt16 = 0
        var sc_id: UInt32 = 0
        var sc_unit: UInt32 = 0
        var sc_reserved: (UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
    }

    package init(root: URL) throws {
        guard let s = SCDynamicStoreCreate(nil, "Tideway native TUN" as CFString, nil, nil) else {
            throw NativeRuntimeFailure("DNSUnavailable", "SystemConfiguration 未就緒")
        }
        self.root = root
        self.store = s
        self.journalURL = root.appendingPathComponent("journal.json")
        self.snapshotURL = root.appendingPathComponent("tun-recovery-snapshot.json")
    }

    // MARK: - Public utun Allocation via PF_SYSTEM / SYSPROTO_CONTROL

    package static func allocateOwnedUTun() throws -> OwnedUTunHandle {
        let fd = Darwin.socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL)
        guard fd >= 0 else {
            throw NativeRuntimeFailure("tunSocketFailed", "建立 utun kernel control socket 失敗：errno \(errno)")
        }
        do {
            var info = KernelCtlInfo()
            let ctlName = Array("com.apple.net.utun_control".utf8CString)
            withUnsafeMutableBytes(of: &info.ctl_name) { dst in
                for idx in 0..<min(dst.count, ctlName.count) {
                    dst[idx] = UInt8(bitPattern: ctlName[idx])
                }
            }
            // _IOWR('N', 3, struct ctl_info)
            let ctlIOCGInfo: UInt = 0xC000_0000 | (UInt(MemoryLayout<KernelCtlInfo>.size & 0x1FFF) << 16) | (UInt(0x4E) << 8) | 3
            guard Darwin.ioctl(fd, ctlIOCGInfo, &info) == 0 else {
                throw NativeRuntimeFailure("tunControlLookupFailed", "查詢 com.apple.net.utun_control 失敗：errno \(errno)")
            }

            var addr = SockAddrCtl(
                sc_len: UInt8(MemoryLayout<SockAddrCtl>.size),
                sc_family: UInt8(AF_SYSTEM),
                ss_sysaddr: UInt16(AF_SYS_CONTROL),
                sc_id: info.ctl_id,
                sc_unit: 0
            )
            let connected = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<SockAddrCtl>.size))
                }
            }
            guard connected == 0 else {
                throw NativeRuntimeFailure("tunConnectFailed", "綁定 utun unit 失敗：errno \(errno)")
            }

            var ifname = [CChar](repeating: 0, count: 64)
            var ifnameLen = socklen_t(ifname.count)
            // UTUN_OPT_IFNAME = 2 in <net/if_utun.h>
            guard Darwin.getsockopt(fd, SYSPROTO_CONTROL, 2, &ifname, &ifnameLen) == 0 else {
                throw NativeRuntimeFailure("tunIfNameFailed", "取得 utun 介面名稱失敗：errno \(errno)")
            }
            let name = String(decoding: ifname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let index = if_nametoindex(name)
            guard !name.isEmpty, index > 0 else {
                throw NativeRuntimeFailure("tunIndexFailed", "新建立的 utun 介面無效")
            }
            let unitNumber: UInt32
            if name.hasPrefix("utun"), let n = UInt32(name.dropFirst(4)) {
                unitNumber = n + 1
            } else {
                unitNumber = 0
            }
            // Set FD_CLOEXEC so the kernel control FD is not inherited across unrelated child execs;
            // CoreWorkerSession passes it via SCM_RIGHTS which duplicates descriptors independently.
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            return OwnedUTunHandle(fd: fd, name: name, index: index, unit: unitNumber)
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    // MARK: - Single Atomic TUNRecoverySnapshot (Proxies, DNS, Routes, PF Anchor)

    package func loadRecoverySnapshot() throws -> TUNRecoverySnapshot? {
        try readProtectedJSON(TUNRecoverySnapshot.self, from: snapshotURL, code: "recoverySnapshotUnavailable")
    }

    package func saveRecoverySnapshot(_ snapshot: TUNRecoverySnapshot) throws {
        var normalized = snapshot
        normalized.updatedAt = Date(timeIntervalSince1970: 0)
        let semanticDigest = NativeWire.digest(try NativeWire.canonical(normalized))
        guard semanticDigest != lastSnapshotDigest else { return }
        var value = snapshot
        value.updatedAt = Date()
        let bytes = try NativeWire.canonical(value)
        try DurableFile.write(bytes, to: snapshotURL)
        lastSnapshotDigest = semanticDigest
        writes += 1
    }

    /// Best-effort macOS system DNS cache flush after TUN DNS takeover, in-place reload,
    /// or teardown so apps (and mDNSResponder) do not keep dialing stale FakeIP addresses.
    package func flushSystemDNSCache() {
        guard geteuid() == 0 else { return }
        for (path, args) in [
            ("/usr/bin/dscacheutil", ["-flushcache"]),
            ("/usr/bin/killall", ["-HUP", "mDNSResponder"]),
        ] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.environment = ["PATH": "/sbin:/usr/sbin:/bin:/usr/bin", "LANG": "C"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                // Best-effort cache flush; never fail TUN lifecycle on auxiliary flush errors.
            }
        }
    }

    package func flushSystemDNSCacheAsync() async {
        guard geteuid() == 0 else { return }
        for (path, args) in [
            ("/usr/bin/dscacheutil", ["-flushcache"]),
            ("/usr/bin/killall", ["-HUP", "mDNSResponder"]),
        ] {
            _ = try? await Self.runProcessAsync(executablePath: path, arguments: args, captureOutput: false, timeoutSeconds: 3.0)
        }
    }

    package func snapshotSystemProxies() throws -> [TUNProxyServiceSnapshot] {
        guard let prefs = SCPreferencesCreate(nil, "Tideway TUN Proxy Snapshot" as CFString, nil),
              let currentSet = SCNetworkSetCopyCurrent(prefs),
              let services = SCNetworkSetCopyServices(currentSet) as? [SCNetworkService],
              let allServices = SCPreferencesGetValue(prefs, kSCPrefNetworkServices) as? [String: Any] else {
            throw NativeRuntimeFailure("proxySnapshotUnavailable", "無法讀取系統網路代理設定")
        }
        var result: [TUNProxyServiceSnapshot] = []
        for service in services {
            guard SCNetworkServiceGetEnabled(service),
                  let serviceID = SCNetworkServiceGetServiceID(service) as String?,
                  !serviceID.isEmpty,
                  let rawService = allServices[serviceID] as? [String: Any],
                  rawService["__LINK__"] == nil else {
                continue
            }
            if let rawProxies = rawService[kSCEntNetProxies as String] as? [String: Any],
               rawProxies["__LINK__"] == nil {
                let entity = PreferenceEntity.present(try rawProxies.mapValues { try PreferenceValue($0) })
                result.append(.init(serviceID: serviceID, originalProxies: entity, existed: true))
            } else {
                result.append(.init(serviceID: serviceID, originalProxies: .absent, existed: false))
            }
        }
        return result
    }

    package static func plannedSystemProxies(
        httpPort: Int? = nil,
        socksPort: Int? = nil,
        exceptions: [String] = ["127.0.0.1", "localhost", "::1", "*.local"],
        to services: [TUNProxyServiceSnapshot]
    ) -> [TUNProxyServiceSnapshot] {
        guard httpPort != nil || socksPort != nil else { return [] }
        return services.map { item in
            var values = item.originalProxies.values
            if let httpPort {
                values[kSCPropNetProxiesHTTPEnable as String] = .integer(1)
                values[kSCPropNetProxiesHTTPProxy as String] = .string("127.0.0.1")
                values[kSCPropNetProxiesHTTPPort as String] = .integer(Int64(httpPort))
                values[kSCPropNetProxiesHTTPSEnable as String] = .integer(1)
                values[kSCPropNetProxiesHTTPSProxy as String] = .string("127.0.0.1")
                values[kSCPropNetProxiesHTTPSPort as String] = .integer(Int64(httpPort))
            }
            if let socksPort {
                values[kSCPropNetProxiesSOCKSEnable as String] = .integer(1)
                values[kSCPropNetProxiesSOCKSProxy as String] = .string("127.0.0.1")
                values[kSCPropNetProxiesSOCKSPort as String] = .integer(Int64(socksPort))
            }
            if !exceptions.isEmpty {
                values[kSCPropNetProxiesExceptionsList as String] = .array(exceptions.map(PreferenceValue.string))
            }
            return TUNProxyServiceSnapshot(
                serviceID: item.serviceID,
                originalProxies: .present(values),
                existed: true
            )
        }
    }

    @discardableResult
    package func applySystemProxies(
        httpPort: Int? = nil,
        socksPort: Int? = nil,
        exceptions: [String] = ["127.0.0.1", "localhost", "::1", "*.local"],
        to services: [TUNProxyServiceSnapshot]
    ) throws -> [TUNProxyServiceSnapshot] {
        guard httpPort != nil || socksPort != nil else { return [] }
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "修改系統代理必須在特權 helper 執行")
        }
        guard let prefs = SCPreferencesCreate(nil, "Tideway TUN Proxy Apply" as CFString, nil),
              SCPreferencesLock(prefs, false) else {
            throw NativeRuntimeFailure("proxyPreferencesBusy", "無法鎖定 SystemConfiguration 代理設定")
        }
        defer { _ = SCPreferencesUnlock(prefs) }

        let planned = Self.plannedSystemProxies(httpPort: httpPort, socksPort: socksPort, exceptions: exceptions, to: services)
        var applied: [TUNProxyServiceSnapshot] = []
        for item in planned {
            let path = "/\(kSCPrefNetworkServices)/\(item.serviceID)/\(kSCEntNetProxies)"
            let dict = item.originalProxies.values.mapValues(\.propertyList) as CFDictionary
            guard SCPreferencesPathSetValue(prefs, path as CFString, dict) else {
                throw NativeRuntimeFailure("proxyPreferencesWriteFailed", "寫入服務代理失敗：" + item.serviceID)
            }
        }
        guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else {
            throw NativeRuntimeFailure("proxyPreferencesCommitFailed", "提交 SystemConfiguration 代理變更失敗")
        }
        guard let readbackPrefs = SCPreferencesCreate(nil, "Tideway TUN Proxy Readback" as CFString, nil) else {
            throw NativeRuntimeFailure("proxyPreferencesCommitFailed", "回讀 SystemConfiguration 代理失敗")
        }
        for item in services {
            let path = "/\(kSCPrefNetworkServices)/\(item.serviceID)/\(kSCEntNetProxies)"
            if let raw = SCPreferencesPathGetValue(readbackPrefs, path as CFString) as? [String: Any],
               let entity = try? PreferenceEntity.present(raw.mapValues { try PreferenceValue($0) }) {
                applied.append(.init(serviceID: item.serviceID, originalProxies: entity, existed: true))
            }
        }
        return applied
    }

    @discardableResult
    package func restoreSystemProxies(_ originals: [TUNProxyServiceSnapshot], applied: [TUNProxyServiceSnapshot]? = nil) throws -> [String] {
        guard !originals.isEmpty else { return [] }
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "還原系統代理必須在特權 helper 執行")
        }
        guard let prefs = SCPreferencesCreate(nil, "Tideway TUN Proxy Restore" as CFString, nil),
              SCPreferencesLock(prefs, false) else {
            throw NativeRuntimeFailure("proxyPreferencesBusy", "還原代理時無法鎖定 SystemConfiguration")
        }
        defer { _ = SCPreferencesUnlock(prefs) }

        var preserved: [String] = []
        var mutated = false
        for item in originals {
            let path = "/\(kSCPrefNetworkServices)/\(item.serviceID)/\(kSCEntNetProxies)"
            if let applied {
                let current: PreferenceEntity
                if let raw = SCPreferencesPathGetValue(prefs, path as CFString) as? [String: Any] {
                    current = .present(try raw.mapValues { try PreferenceValue($0) })
                } else {
                    current = .absent
                }
                let appliedEntity = applied.first(where: { $0.serviceID == item.serviceID })?.originalProxies
                let action = NativeTUNReconcile.proxyRestoreDecision(before: item.originalProxies, applied: appliedEntity, current: current)
                if action == "preserveExternal" {
                    preserved.append("proxy:" + item.serviceID)
                    continue
                }
                if action == "alreadyOriginal" {
                    continue
                }
            }
            switch item.originalProxies {
            case .absent:
                if !item.existed {
                    if SCPreferencesPathRemoveValue(prefs, path as CFString) { mutated = true }
                }
            case .present(let values):
                let dict = values.mapValues(\.propertyList) as CFDictionary
                guard SCPreferencesPathSetValue(prefs, path as CFString, dict) else {
                    throw NativeRuntimeFailure("proxyRestoreFailed", "還原服務代理失敗：" + item.serviceID)
                }
                mutated = true
            }
        }
        if mutated {
            guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else {
                throw NativeRuntimeFailure("proxyRestoreCommitFailed", "提交代理還原失敗")
            }
        }
        return preserved
    }

    // MARK: - Controlled Isolated PF Anchor (/sbin/pfctl -a tideway.tun)

    package func applyPFAnchor(rules: String) throws {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "pfctl 規則套用需要 root helper")
        }
        let filename = ".pf-anchor-\(UUID().uuidString).conf"
        let tempURL = root.appendingPathComponent(filename)
        let dirFD = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {
            throw NativeRuntimeFailure("pfStateDirUnavailable", "無法開啟 root 狀態目錄寫入 pfctl 暫存檔")
        }
        defer { close(dirFD) }
        let fd = openat(dirFD, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NativeRuntimeFailure("pfTempFileFailed", "建立受控 pfctl 暫存規則檔失敗")
        }
        defer { _ = unlinkat(dirFD, filename, 0) }
        do {
            let data = Data(rules.utf8)
            try data.withUnsafeBytes { buf in
                var offset = 0
                while offset < buf.count {
                    let n = Darwin.write(fd, buf.baseAddress!.advanced(by: offset), buf.count - offset)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else {
                        throw NativeRuntimeFailure("pfTempWriteFailed", "寫入 pfctl 暫存規則檔失敗")
                    }
                    offset += n
                }
            }
            guard fsync(fd) == 0 else {
                throw NativeRuntimeFailure("pfTempWriteFailed", "fsync pfctl 暫存規則檔失敗")
            }
            close(fd)
        } catch {
            close(fd)
            throw error
        }

        let (status, output) = try runPFCTL(["-a", Self.pfAnchorName, "-f", tempURL.path])
        guard status == 0 else {
            throw NativeRuntimeFailure("pfctlApplyFailed", "pfctl 規則套用失敗：" + output)
        }
    }

    package func applyPFAnchorAsync(rules: String) async throws {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "pfctl 規則套用需要 root helper")
        }
        let filename = ".pf-anchor-\(UUID().uuidString).conf"
        let tempURL = root.appendingPathComponent(filename)
        let dirFD = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {
            throw NativeRuntimeFailure("pfStateDirUnavailable", "無法開啟 root 狀態目錄寫入 pfctl 暫存檔")
        }
        defer { close(dirFD) }
        let fd = openat(dirFD, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NativeRuntimeFailure("pfTempFileFailed", "建立受控 pfctl 暫存規則檔失敗")
        }
        defer { _ = unlinkat(dirFD, filename, 0) }
        do {
            let data = Data(rules.utf8)
            try data.withUnsafeBytes { buf in
                var offset = 0
                while offset < buf.count {
                    let n = Darwin.write(fd, buf.baseAddress!.advanced(by: offset), buf.count - offset)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else {
                        throw NativeRuntimeFailure("pfTempWriteFailed", "寫入 pfctl 暫存規則檔失敗")
                    }
                    offset += n
                }
            }
            guard fsync(fd) == 0 else {
                throw NativeRuntimeFailure("pfTempWriteFailed", "fsync pfctl 暫存規則檔失敗")
            }
            close(fd)
        } catch {
            close(fd)
            throw error
        }
        let (status, output) = try await runPFCTLAsync(["-a", Self.pfAnchorName, "-f", tempURL.path])
        guard status == 0 else {
            throw NativeRuntimeFailure("pfctlApplyFailed", "pfctl 規則套用失敗：" + output)
        }
    }

    package func flushPFAnchor() throws {
        guard geteuid() == 0 else { return }
        let (status, output) = try runPFCTL(["-a", Self.pfAnchorName, "-F", "all"])
        try Self.validateFlushPFAnchorResult(status: status, output: output)
    }

    package func flushPFAnchorAsync() async throws {
        guard geteuid() == 0 else { return }
        let (status, output) = try await runPFCTLAsync(["-a", Self.pfAnchorName, "-F", "all"])
        try Self.validateFlushPFAnchorResult(status: status, output: output)
    }

    private static func validateFlushPFAnchorResult(status: Int32, output: String) throws {
        if status != 0 {
            let significant = output
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { line in
                    let lower = line.lowercased()
                    return !lower.isEmpty
                        && !lower.contains("no altq support")
                        && !lower.contains("altq related functions disabled")
                }
            let remaining = significant.joined(separator: "\n")
            let lowerRemaining = remaining.lowercased()
            if !remaining.isEmpty
                && !lowerRemaining.contains("anchor does not exist")
                && !lowerRemaining.contains("diocgetrules: invalid argument") {
                throw NativeRuntimeFailure("pfctlFlushFailed", "pfctl anchor 清除失敗：" + remaining)
            }
        }
    }

    package func inspectPFAnchor(utunName: String) -> Bool {
        guard !utunName.isEmpty else { return false }
        guard let (status, output) = try? runPFCTL(["-a", Self.pfAnchorName, "-s", "rules"]),
              status == 0 else {
            return false
        }
        return Self.matchesPFAnchorOutput(output, utunName: utunName)
    }

    package func inspectPFAnchorAsync(utunName: String) async -> Bool {
        guard !utunName.isEmpty else { return false }
        guard let (status, output) = try? await runPFCTLAsync(["-a", Self.pfAnchorName, "-s", "rules"]),
              status == 0 else {
            return false
        }
        return Self.matchesPFAnchorOutput(output, utunName: utunName)
    }

    private static func matchesPFAnchorOutput(_ output: String, utunName: String) -> Bool {
        let target = "pass quick on \(utunName)"
        return output.split(whereSeparator: \.isNewline).contains { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = line.range(of: target) else { return false }
            if range.upperBound == line.endIndex { return true }
            return line[range.upperBound].isWhitespace
        }
    }

    private func runPFCTL(_ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        process.arguments = arguments
        process.environment = ["PATH": "/sbin:/usr/sbin:/bin:/usr/bin", "LANG": "C"]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    package func runPFCTLAsync(_ arguments: [String], timeoutSeconds: TimeInterval = 5.0) async throws -> (Int32, String) {
        try await Self.runProcessAsync(
            executablePath: "/sbin/pfctl",
            arguments: arguments,
            captureOutput: true,
            timeoutSeconds: timeoutSeconds
        )
    }

    package static func runProcessAsync(
        executablePath: String,
        arguments: [String],
        captureOutput: Bool = true,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws -> (Int32, String) {
        final class RunnerState: @unchecked Sendable {
            let lock = NSLock()
            var resumed = false
            var output = Data()
            var timer: DispatchSourceTimer?
            var readHandle: FileHandle?
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = ["PATH": "/sbin:/usr/sbin:/bin:/usr/bin", "LANG": "C"]
        let pipe = captureOutput ? Pipe() : nil
        if let pipe {
            process.standardOutput = pipe
            process.standardError = pipe
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        return try await withCheckedThrowingContinuation { continuation in
            let state = RunnerState()
            let complete: @Sendable (Result<(Int32, String), Error>) -> Void = { result in
                let shouldResume = state.lock.withLock { () -> Bool in
                    guard !state.resumed else { return false }
                    state.resumed = true
                    state.timer?.cancel()
                    state.timer = nil
                    state.readHandle?.readabilityHandler = nil
                    return true
                }
                guard shouldResume else { return }
                switch result {
                case .success(let value):
                    continuation.resume(returning: value)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }

            if let readHandle = pipe?.fileHandleForReading {
                state.readHandle = readHandle
                readHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    state.lock.withLock {
                        if state.output.count < 256 * 1024 {
                            state.output.append(chunk)
                        }
                    }
                }
            }

            let timer = DispatchSource.makeTimerSource(queue: .global())
            timer.schedule(deadline: .now() + max(0.1, timeoutSeconds))
            timer.setEventHandler {
                if process.isRunning {
                    process.terminate()
                    let pid = process.processIdentifier
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
                        if process.isRunning && pid > 0 {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                }
                complete(.failure(NativeRuntimeFailure("processTimeout", "\(executablePath) 執行逾時")))
            }
            state.lock.withLock {
                state.timer = timer
            }

            process.terminationHandler = { finished in
                let remaining = pipe?.fileHandleForReading.availableData ?? Data()
                let text = state.lock.withLock { () -> String in
                    if !remaining.isEmpty, state.output.count < 256 * 1024 {
                        state.output.append(remaining)
                    }
                    return String(decoding: state.output, as: UTF8.self)
                }
                complete(.success((finished.terminationStatus, text)))
            }

            timer.resume()
            do {
                try process.run()
            } catch {
                complete(.failure(error))
            }
        }
    }

    package func restoreRecoverySnapshot(_ snapshot: TUNRecoverySnapshot, reason: String?, persistCleaned: Bool = true) throws -> TUNRecoverySnapshot {
        if snapshot.cleaned { return snapshot }
        var updated = try restoreRecoverySnapshotNonPFSteps(snapshot, reason: reason)
        if snapshot.pfAnchorApplied {
            try flushPFAnchor()
            updated.pfAnchorApplied = false
        }
        updated.cleaned = true
        if persistCleaned { try saveRecoverySnapshot(updated) }
        return updated
    }

    package func restoreRecoverySnapshotAsync(_ snapshot: TUNRecoverySnapshot, reason: String?, persistCleaned: Bool = true) async throws -> TUNRecoverySnapshot {
        if snapshot.cleaned { return snapshot }
        var updated = try restoreRecoverySnapshotNonPFSteps(snapshot, reason: reason)
        if snapshot.pfAnchorApplied {
            try await flushPFAnchorAsync()
            updated.pfAnchorApplied = false
        }
        updated.cleaned = true
        if persistCleaned { try saveRecoverySnapshot(updated) }
        return updated
    }

    private func restoreRecoverySnapshotNonPFSteps(_ snapshot: TUNRecoverySnapshot, reason: String?) throws -> TUNRecoverySnapshot {
        var updated = snapshot
        updated.reason = reason

        if (snapshot.appliedProxies != nil || snapshot.proxyMutationPending == true), !snapshot.originalProxies.isEmpty {
            let preservedProxies = try restoreSystemProxies(snapshot.originalProxies, applied: snapshot.appliedProxies)
            for key in preservedProxies where !updated.preserved.contains(key) {
                updated.preserved.append(key)
            }
            updated.appliedProxies = nil
            updated.proxyMutationPending = nil
        } else {
            updated.appliedProxies = nil
            updated.proxyMutationPending = nil
        }
        if let dnsKey = snapshot.dnsKey, let dnsApplied = snapshot.dnsApplied, let dnsBefore = snapshot.dnsBefore {
            let current = try entity(dnsKey)
            let restored = NativeTUNReconcile.dnsRestore(before: dnsBefore, applied: dnsApplied, current: current)
            if restored != current {
                let success = restored.exists
                    ? SCDynamicStoreSetValue(store, dnsKey as CFString, restored.values.mapValues(\.propertyList) as CFDictionary)
                    : SCDynamicStoreRemoveValue(store, dnsKey as CFString)
                guard success, try entity(dnsKey) == restored else {
                    throw NativeRuntimeFailure("DNSRecoveryFailed", "resolver 回復未確認")
                }
            }
            if restored != dnsBefore, !updated.preserved.contains(dnsKey) {
                updated.preserved.append(dnsKey)
            }
        }
        for applied in snapshot.appliedRoutes {
            let current = try NativeTUNRoute.snapshot().first { $0.key == applied.key }
            let original = snapshot.beforeRoutes.first { $0.key == applied.key }
            let decision = NativeTUNReconcile.decision(before: original, applied: applied, current: current, scopeMatches: true)
            switch decision {
            case "replaceWithBefore", "removeOwned":
                try current?.change(add: false)
                if decision == "replaceWithBefore" { try original?.change(add: true) }
            case "restoreMissingBefore":
                try original?.change(add: true)
            case "preserveExternal":
                if !updated.preserved.contains(applied.key) { updated.preserved.append(applied.key) }
            default:
                break
            }
        }
        return updated
    }

    package func configureOwnedUTun(utun: OwnedUTunHandle, plan: NativeTUNPlan) throws {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "設定 utun 位址與 MTU 必須在特權 helper 執行")
        }
        let cfg = xt_utun_configure(utun.name, Int32(plan.mtu))
        guard cfg == 0 else {
            throw NativeRuntimeFailure("tunConfigureFailed", "設定 \(utun.name) MTU/IFF_UP 失敗（errno \(cfg)）")
        }
        for rawAddress in plan.addresses {
            let network = try IPNetwork(rawAddress)
            let prefix = NativeTUNPrefix(bytes: network.bytes, bits: network.prefixLength)
            let addressOnly = String(rawAddress.split(separator: "/").first ?? Substring(rawAddress))
            let actualIP = NativeTUNPrefix.text(try IPNetwork.addressBytes(addressOnly))
            if network.bytes.count == 4 {
                let rc = xt_utun_add_ipv4(utun.name, actualIP, prefix.mask)
                guard rc == 0 else {
                    throw NativeRuntimeFailure("tunAddressFailed", "設定 \(utun.name) IPv4 位址失敗（errno \(rc)）")
                }
            } else {
                let rc = xt_utun_add_ipv6(utun.name, actualIP, prefix.mask, Int32(network.prefixLength))
                guard rc == 0 else {
                    throw NativeRuntimeFailure("tunAddressFailed", "設定 \(utun.name) IPv6 位址失敗（errno \(rc)）")
                }
            }
        }
    }

    package func applyPlannedRoutes(_ input: NativeTUNJournal, interfaceIndex: UInt32) throws -> NativeTUNJournal {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "設定 utun 路由必須在特權 helper 執行")
        }
        var value = input
        let v4Gateway = value.plan.gateways.first { (try? IPNetwork.addressBytes($0).count) == 4 }
        let v6Gateway = value.plan.gateways.first { (try? IPNetwork.addressBytes($0).count) == 16 }
        var applyError: Error?
        for route in value.plan.routes {
            let isV4 = route.bytes.count == 4
            let family = isV4 ? AF_INET : AF_INET6
            guard let gateway = isV4 ? v4Gateway : v6Gateway else {
                applyError = NativeRuntimeFailure("tunGatewayMissing", "缺少對應位址族的 utun gateway")
                break
            }
            let rc = xt_route_prefix_change(
                family,
                route.address,
                route.mask,
                gateway,
                UInt16(interfaceIndex),
                value.plan.interfaceScope ? 1 : 0,
                1
            )
            if rc != 0 {
                applyError = NativeRuntimeFailure("tunRouteAddFailed", "寫入 utun 路由 \(route.display) 失敗（errno \(rc)）")
                break
            }
        }
        value = try observe(value)
        if let applyError { throw applyError }
        return value
    }

    // MARK: - Journal & DynamicStore DNS State

    private func readProtectedJSON<T: Decodable>(_ type: T.Type, from url: URL, code: String) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw NativeRuntimeFailure(code, "root 恢復檔無法開啟")
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0,
              st.st_uid == 0,
              st.st_mode & S_IFMT == S_IFREG,
              st.st_mode & 0o077 == 0,
              st.st_size < 16 * 1024 * 1024 else {
            throw NativeRuntimeFailure(code, "root 恢復檔身分／權限不符")
        }
        let bytes = FileHandle(fileDescriptor: fd, closeOnDealloc: false).readDataToEndOfFile()
        return try JSONDecoder().decode(type, from: bytes)
    }

    private func entity(_ key: String) throws -> PreferenceEntity {
        guard let value = SCDynamicStoreCopyValue(store, key as CFString) else { return .absent }
        guard let d = value as? [String: Any] else {
            throw NativeRuntimeFailure("DNSJournal", "DNS 狀態型態衝突")
        }
        return .present(try d.mapValues { try PreferenceValue($0) })
    }

    package func load() throws -> NativeTUNJournal? {
        try readProtectedJSON(NativeTUNJournal.self, from: journalURL, code: "journalUnavailable")
    }

    package func save(_ value: NativeTUNJournal) throws {
        let bytes = try NativeWire.canonical(value)
        let digest = NativeWire.digest(bytes)
        guard digest != lastSavedDigest else { return }
        try DurableFile.write(bytes, to: journalURL)
        lastSavedDigest = digest
        writes += 1
    }

    package func prepare(plan: NativeTUNPlan, session: UUID, instance: UUID, agent: WorkerIdentity) throws -> NativeTUNJournal {
        let scope = try NativeTUNScope.current(store)
        let before = try NativeTUNRoute.snapshot()
        if before.contains(where: \.isActiveTakeoverUTunGateway) {
            throw NativeRuntimeFailure("otherVPNConflict", "目前已有其他 VPN 工具的 utun 路由；請先處理共存衝突，App 不停止其他工具")
        }
        let keys = Set(plan.routes.map(\.key))
        if let conflict = before.first(where: { keys.contains($0.key) }) {
            throw NativeRuntimeFailure("routeConflict", "原生核心遇 EEXIST 會刪除重加；已阻擋既有路由：" + conflict.key)
        }
        let names = Set(before.map(\.interfaceName))
        if let name = plan.interfaceName, if_nametoindex(name) > 0 {
            throw NativeRuntimeFailure("interfaceConflict", "指定 utun 已存在；保留其他工具")
        }
        let key = "State:/Network/Service/local.tideway.tun." + session.uuidString + "/DNS"
        let result = NativeTUNJournal(
            sessionID: session,
            helperInstance: instance,
            agent: agent,
            plan: plan,
            scope: scope,
            before: before,
            beforeInterfaces: Array(names).sorted(),
            dnsKey: key,
            dnsBefore: try entity(key)
        )
        guard !result.dnsBefore.exists else {
            throw NativeRuntimeFailure("DNSConflict", "此 session resolver 已存在，需要先 reconcile")
        }
        try save(result)
        return result
    }

    package func observe(_ input: NativeTUNJournal) throws -> NativeTUNJournal {
        var value = input
        var mutated = false
        let keys = Set(value.plan.routes.map(\.key))
        let current = try NativeTUNRoute.snapshot()
        for item in current where keys.contains(item.key) {
            let own = value.ownedInterface.map { item.interfaceName == $0.name && UInt32(item.index) == $0.index } == true
                && value.plan.gateways.contains(item.gateway)
            if own {
                if !value.applied.contains(where: { $0.identity == item.identity }) {
                    value.applied.removeAll { $0.key == item.key }
                    value.applied.append(item)
                    mutated = true
                }
            } else if !value.applied.contains(where: { $0.identity == item.identity })
                && !value.before.contains(where: { $0.identity == item.identity }) {
                if !value.external.contains(where: { $0.identity == item.identity }) {
                    value.external.removeAll { $0.key == item.key }
                    value.external.append(item)
                    mutated = true
                }
            }
        }
        if mutated || lastSavedDigest == nil || value.ownedInterface != input.ownedInterface || value.worker?.pid != input.worker?.pid {
            try save(value)
        }
        return value
    }

    package func applyDNS(_ input: NativeTUNJournal, interface: String) throws -> NativeTUNJournal {
        var value = input
        guard try NativeTUNScope.current(store) == value.scope else {
            throw NativeRuntimeFailure("networkScopeChanged", "network service／location 在啟動期間變更；需重新預覽")
        }
        guard !value.plan.dnsAddresses.isEmpty else { return value }
        guard interface.hasPrefix("utun"),
              !value.beforeInterfaces.contains(interface),
              if_nametoindex(interface) > 0,
              try entity(value.dnsKey) == value.dnsBefore else {
            throw NativeRuntimeFailure("DNSConflict", "TUN 介面／resolver 已變更")
        }
        let desired = PreferenceEntity.present([
            "ServerAddresses": .array(value.plan.dnsAddresses.map { .string($0) }),
            "SupplementalMatchDomains": .array([.string("")]),
            "SupplementalMatchOrders": .array([.integer(0)]),
            "InterfaceName": .string(interface),
        ])
        value.dnsApplied = desired
        value.phase = "dnsPrepared"
        try save(value)
        guard SCDynamicStoreSetValue(store, value.dnsKey as CFString, desired.values.mapValues(\.propertyList) as CFDictionary),
              try entity(value.dnsKey) == desired else {
            throw NativeRuntimeFailure("DNSApplyFailed", "resolver 提交／回讀失敗")
        }
        value.phase = "active"
        try save(value)
        return value
    }

    package func restore(_ input: NativeTUNJournal) throws -> NativeTUNJournal {
        guard NativeTUNReconcile.workerStopped(input.worker) else {
            throw NativeRuntimeFailure("tunWorkerStopUnknown", "journal 的核定核心尚未確認退出及回收；禁止恢復網路")
        }
        var value = input
        value.phase = "restoring"
        try save(value)
        let sameScope = (try? NativeTUNScope.current(store)) == value.scope
        for applied in value.applied {
            let current = try NativeTUNRoute.snapshot().first { $0.key == applied.key }
            let original = value.before.first { $0.key == applied.key }
            let decision = NativeTUNReconcile.decision(before: original, applied: applied, current: current, scopeMatches: sameScope)
            switch decision {
            case "replaceWithBefore", "removeOwned":
                try current?.change(add: false)
                if decision == "replaceWithBefore" { try original?.change(add: true) }
            case "restoreMissingBefore":
                if value.external.contains(where: { $0.key == applied.key }) {
                    value.preserved.append(applied.key)
                } else {
                    try original?.change(add: true)
                }
            case "preserveExternal":
                value.preserved.append(applied.key)
            default:
                break
            }
        }
        if let applied = value.dnsApplied {
            let current = try entity(value.dnsKey)
            let restored = NativeTUNReconcile.dnsRestore(before: value.dnsBefore, applied: applied, current: current)
            if restored != current {
                let success = restored.exists
                    ? SCDynamicStoreSetValue(store, value.dnsKey as CFString, restored.values.mapValues(\.propertyList) as CFDictionary)
                    : SCDynamicStoreRemoveValue(store, value.dnsKey as CFString)
                guard success, try entity(value.dnsKey) == restored else {
                    throw NativeRuntimeFailure("DNSRecoveryFailed", "resolver 回復未確認")
                }
            }
            if restored != value.dnsBefore { value.preserved.append(value.dnsKey) }
        }
        let remaining = try NativeTUNRoute.snapshot()
        if value.ownedInterface == nil,
           remaining.contains(where: { r in
               !value.before.contains(where: { $0.identity == r.identity })
                   && value.plan.routes.contains(where: { $0.key == r.key })
                   && value.plan.gateways.contains(r.gateway)
           }) {
            throw NativeRuntimeFailure("routeOwnershipUnknown", "部分啟動留下路由，但缺少核定 utun FD；保留衝突與 journal，不猜測刪除")
        }
        guard !remaining.contains(where: { r in value.applied.contains { r.matchesOwned($0) } }) else {
            throw NativeRuntimeFailure("routeRecoveryIncomplete", "仍有本 session 路由；保留 journal，禁止宣稱回復")
        }
        value.phase = value.preserved.isEmpty ? "restored" : "restoredPreservingExternal"
        try save(value)
        return value
    }

    // MARK: - 6-Layer Active Health Audit & In-Place Repair

    private static func extractCStringArray<T>(_ storage: T, count: UInt32, maxCount: Int, stride: Int) -> [String] {
        let n = min(Int(count), maxCount)
        guard n > 0 else { return [] }
        return withUnsafeBytes(of: storage) { raw in
            var result: [String] = []
            result.reserveCapacity(n)
            for i in 0..<n {
                let start = i * stride
                let end = min(raw.count, start + stride)
                guard start < end else { break }
                let slice = raw[start..<end]
                let text = String(decoding: slice.prefix(while: { $0 != 0 }), as: UTF8.self)
                if !text.isEmpty { result.append(text) }
            }
            return result
        }
    }

    private static func canonicalIP(_ text: String) -> String {
        if let bytes = try? IPNetwork.addressBytes(text) {
            return NativeTUNPrefix.text(bytes)
        }
        return text
    }

    private static func utunAddressesMatch(state: XTUtunState, planAddresses: [String]) -> Bool {
        guard !planAddresses.isEmpty else { return false }
        let observedV4 = Set(extractCStringArray(state.ipv4_addrs, count: state.ipv4_count, maxCount: 8, stride: 64).map(canonicalIP))
        let observedV6 = Set(extractCStringArray(state.ipv6_addrs, count: state.ipv6_count, maxCount: 8, stride: 64).map(canonicalIP))
        for rawAddress in planAddresses {
            let addressOnly = String(rawAddress.split(separator: "/").first ?? Substring(rawAddress))
            guard let bytes = try? IPNetwork.addressBytes(addressOnly) else { return false }
            let expected = NativeTUNPrefix.text(bytes)
            if bytes.count == 4 {
                guard observedV4.contains(expected) else { return false }
            } else {
                guard observedV6.contains(expected) else { return false }
            }
        }
        return true
    }

    package static func hasNetworkScopeChanged(current: NativeTUNScope?, recorded: NativeTUNScope) -> Bool {
        current.map { $0 != recorded } ?? false
    }

    package func auditActiveState(
        journal: NativeTUNJournal,
        workerPID: Int32,
        wakeGraceActive: Bool,
        pfAnchorIntactOverride: Bool? = nil
    ) -> NativeTUNHealthReport {
        var notes: [String] = []

        // Layer 1: Worker liveness & kernel-owned utun FD
        let workerAlive = workerPID > 0 && (kill(workerPID, 0) == 0 || errno == EPERM)
        var utunFDOwned = false
        var utunName = journal.ownedInterface?.name
        var utunIndex = journal.ownedInterface?.index
        if workerAlive {
            var rawUTun = XTUtun()
            let lookup = xt_owned_utun(workerPID, &rawUTun)
            if lookup == 0 {
                let actualName = withUnsafeBytes(of: rawUTun.name) {
                    String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
                }
                if let expected = journal.ownedInterface {
                    if actualName == expected.name && rawUTun.index == expected.index && rawUTun.unit == expected.unit {
                        utunFDOwned = true
                        utunName = actualName
                        utunIndex = rawUTun.index
                    } else {
                        notes.append("utunFDIdentityMismatch(\(actualName)!=\(expected.name))")
                    }
                } else if !actualName.isEmpty && rawUTun.index > 0 {
                    utunFDOwned = true
                    utunName = actualName
                    utunIndex = rawUTun.index
                }
            } else {
                notes.append("utunFDMissing(errno=\(lookup))")
            }
        } else {
            notes.append("workerNotAlive(pid=\(workerPID))")
        }

        // Layer 2: utun interface flags (IFF_UP | IFF_RUNNING), MTU, and IPv4/IPv6 addresses
        var utunInterfaceUp = false
        var utunAddressMatched = false
        if let name = utunName, !name.isEmpty {
            var state = XTUtunState()
            let rc = xt_utun_inspect(name, &state)
            if rc == 0 {
                let requiredFlags = UInt32(IFF_UP | IFF_RUNNING)
                let flagsUp = (state.flags & requiredFlags) == requiredFlags
                let mtuMatched = Int(state.mtu) == journal.plan.mtu
                utunInterfaceUp = flagsUp && mtuMatched
                if !flagsUp { notes.append("utunFlagsDrifted(0x\(String(state.flags, radix: 16)))") }
                if !mtuMatched { notes.append("utunMTUDrifted(\(state.mtu)!=\(journal.plan.mtu))") }
                utunAddressMatched = Self.utunAddressesMatch(state: state, planAddresses: journal.plan.addresses)
                if !utunAddressMatched { notes.append("utunAddressDrifted") }
            } else {
                notes.append("utunInspectFailed(errno=\(rc))")
            }
        } else {
            notes.append("utunNameMissing")
        }

        // Layer 3: PF_ROUTE snapshot (planned routes bound to owned utun + other VPN conflict)
        var otherVPNConflict = false
        var missingRouteKeys: [String] = []
        var routesIntact = false
        do {
            let routes = try NativeTUNRoute.snapshot()
            let plannedKeys = Set(journal.plan.routes.map(\.key))
            otherVPNConflict = routes.contains { route in
                if route.isActiveTakeoverUTunGateway && route.interfaceName != utunName {
                    return true
                }
                return route.interfaceName.hasPrefix("utun")
                    && route.interfaceName != utunName
                    && plannedKeys.contains(route.key)
            }
            if otherVPNConflict {
                notes.append("otherVPNConflict")
            }
            for planned in journal.plan.routes {
                let bound = routes.contains { route in
                    route.key == planned.key
                        && utunName != nil
                        && route.interfaceName == utunName
                        && (utunIndex == nil || UInt32(route.index) == utunIndex)
                        && journal.plan.gateways.contains(route.gateway)
                }
                if !bound {
                    missingRouteKeys.append(planned.key)
                }
            }
            if !missingRouteKeys.isEmpty {
                notes.append("missingRoutes(\(missingRouteKeys.count))")
            }
            routesIntact = missingRouteKeys.isEmpty && !otherVPNConflict
        } catch {
            notes.append("routeSnapshotFailed")
        }

        // Layer 4: SCDynamicStore DNS takeover key
        let dnsIntact: Bool
        if journal.plan.dnsAddresses.isEmpty {
            dnsIntact = true
        } else if let expectedDNS = journal.dnsApplied {
            let currentDNS = try? entity(journal.dnsKey)
            dnsIntact = (currentDNS == expectedDNS)
            if !dnsIntact { notes.append("dnsDrifted") }
        } else {
            dnsIntact = false
            notes.append("dnsNotApplied")
        }

        // Layer 5: Primary network scope change detection
        let currentScope = try? NativeTUNScope.current(store)
        let networkScopeChanged = Self.hasNetworkScopeChanged(current: currentScope, recorded: journal.scope)
        if currentScope == nil {
            notes.append("networkScopeUnavailable")
        } else if networkScopeChanged {
            notes.append("networkScopeChanged")
        }

        // Layer 6: PF anchor pass quick rule
        let pfAnchorIntact = pfAnchorIntactOverride ?? (utunName.map { inspectPFAnchor(utunName: $0) } ?? false)
        if !pfAnchorIntact {
            notes.append("pfAnchorMissing")
        }

        return NativeTUNHealthReport(
            helperReachable: true,
            leaseActive: journal.phase == "active",
            workerAlive: workerAlive,
            utunFDOwned: utunFDOwned,
            utunInterfaceUp: utunInterfaceUp,
            utunAddressMatched: utunAddressMatched,
            routesIntact: routesIntact,
            dnsIntact: dnsIntact,
            pfAnchorIntact: pfAnchorIntact,
            networkScopeChanged: networkScopeChanged,
            otherVPNConflict: otherVPNConflict,
            utunName: utunName,
            missingRouteKeys: missingRouteKeys,
            repairedComponents: [],
            wakeGraceActive: wakeGraceActive,
            detail: notes.isEmpty ? nil : notes.joined(separator: "; ")
        )
    }

    package func repairActiveState(
        journal: NativeTUNJournal,
        utun: OwnedUTunHandle,
        snapshot: inout TUNRecoverySnapshot
    ) throws -> (journal: NativeTUNJournal, repaired: [String]) {
        var (updatedJournal, repaired) = try repairActiveStateNonPFSteps(journal: journal, utun: utun, snapshot: &snapshot)
        if !inspectPFAnchor(utunName: utun.name) {
            try applyPFAnchor(rules: "pass quick on \(utun.name) all\n")
            snapshot.pfAnchorApplied = true
            snapshot.pfAnchorName = Self.pfAnchorName
            repaired.append("pfAnchor")
        }
        flushSystemDNSCache()
        updatedJournal.phase = "active"
        snapshot.utunName = utun.name
        snapshot.utunIndex = utun.index
        try save(updatedJournal)
        try saveRecoverySnapshot(snapshot)
        return (updatedJournal, repaired)
    }

    package func repairActiveStateAsync(
        journal: NativeTUNJournal,
        utun: OwnedUTunHandle,
        snapshot: TUNRecoverySnapshot
    ) async throws -> (journal: NativeTUNJournal, snapshot: TUNRecoverySnapshot, repaired: [String]) {
        var mutableSnapshot = snapshot
        var (updatedJournal, repaired) = try repairActiveStateNonPFSteps(journal: journal, utun: utun, snapshot: &mutableSnapshot)
        if !(await inspectPFAnchorAsync(utunName: utun.name)) {
            try await applyPFAnchorAsync(rules: "pass quick on \(utun.name) all\n")
            mutableSnapshot.pfAnchorApplied = true
            mutableSnapshot.pfAnchorName = Self.pfAnchorName
            repaired.append("pfAnchor")
        }
        await flushSystemDNSCacheAsync()
        updatedJournal.phase = "active"
        mutableSnapshot.utunName = utun.name
        mutableSnapshot.utunIndex = utun.index
        try save(updatedJournal)
        try saveRecoverySnapshot(mutableSnapshot)
        return (updatedJournal, mutableSnapshot, repaired)
    }

    private func repairActiveStateNonPFSteps(
        journal: NativeTUNJournal,
        utun: OwnedUTunHandle,
        snapshot: inout TUNRecoverySnapshot
    ) throws -> (journal: NativeTUNJournal, repaired: [String]) {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("rootRequired", "原地修復 TUN 必須在特權 helper 執行")
        }

        var updatedJournal = journal
        var repaired: [String] = []
        let plannedKeys = Set(updatedJournal.plan.routes.map(\.key))

        // 1. Refuse immediately if another VPN has hijacked utun routes.
        let beforeRepairRoutes = try NativeTUNRoute.snapshot()
        let conflictExists = beforeRepairRoutes.contains { route in
            if route.isActiveTakeoverUTunGateway && route.interfaceName != utun.name {
                return true
            }
            return route.interfaceName.hasPrefix("utun")
                && route.interfaceName != utun.name
                && plannedKeys.contains(route.key)
        }
        if conflictExists {
            throw NativeRuntimeFailure("otherVPNConflict", "目前已有其他 VPN 工具的 utun 路由；拒絕原地修復，App 不停止其他工具")
        }

        // 2. Re-apply utun flags/MTU/addresses if drifted.
        var state = XTUtunState()
        let inspectRC = xt_utun_inspect(utun.name, &state)
        let requiredFlags = UInt32(IFF_UP | IFF_RUNNING)
        let utunHealthy = inspectRC == 0
            && (state.flags & requiredFlags) == requiredFlags
            && Int(state.mtu) == updatedJournal.plan.mtu
            && Self.utunAddressesMatch(state: state, planAddresses: updatedJournal.plan.addresses)
        if !utunHealthy {
            try configureOwnedUTun(utun: utun, plan: updatedJournal.plan)
            repaired.append("utun")
        }

        // 3. Re-apply missing planned routes onto owned utun.
        let ownedKeys = Set(
            beforeRepairRoutes.compactMap { route -> String? in
                guard route.interfaceName == utun.name,
                      UInt32(route.index) == utun.index,
                      updatedJournal.plan.gateways.contains(route.gateway) else {
                    return nil
                }
                return route.key
            }
        )
        let missingRoutes = updatedJournal.plan.routes.filter { !ownedKeys.contains($0.key) }
        if !missingRoutes.isEmpty {
            let v4Gateway = updatedJournal.plan.gateways.first { (try? IPNetwork.addressBytes($0).count) == 4 }
            let v6Gateway = updatedJournal.plan.gateways.first { (try? IPNetwork.addressBytes($0).count) == 16 }
            for route in missingRoutes {
                let isV4 = route.bytes.count == 4
                let family = isV4 ? AF_INET : AF_INET6
                guard let gateway = isV4 ? v4Gateway : v6Gateway else {
                    throw NativeRuntimeFailure("tunGatewayMissing", "原地修復缺少對應位址族的 utun gateway")
                }
                let rc = xt_route_prefix_change(
                    family,
                    route.address,
                    route.mask,
                    gateway,
                    UInt16(utun.index),
                    updatedJournal.plan.interfaceScope ? 1 : 0,
                    1
                )
                if rc != 0 && rc != EEXIST {
                    throw NativeRuntimeFailure("tunRouteAddFailed", "原地修復寫入 utun 路由 \(route.display) 失敗（errno \(rc)）")
                }
            }
            updatedJournal = try observe(updatedJournal)
            let postRepairRoutes = try NativeTUNRoute.snapshot()
            let postOwnedKeys = Set(
                postRepairRoutes.compactMap { route -> String? in
                    guard route.interfaceName == utun.name,
                          UInt32(route.index) == utun.index,
                          updatedJournal.plan.gateways.contains(route.gateway) else {
                        return nil
                    }
                    return route.key
                }
            )
            guard plannedKeys.isSubset(of: postOwnedKeys) else {
                throw NativeRuntimeFailure("tunRoutesUnconfirmed", "原地修復後仍有原生路由未綁定至核定 utun")
            }
            snapshot.appliedRoutes = updatedJournal.applied
            repaired.append("routes")
        }

        // 4. Update scope if primary physical interface legitimately changed, and re-apply DNS if drifted.
        if let currentScope = try? NativeTUNScope.current(store), currentScope != updatedJournal.scope {
            updatedJournal.scope = currentScope
            repaired.append("scope")
        }
        if !updatedJournal.plan.dnsAddresses.isEmpty {
            let desiredDNS = updatedJournal.dnsApplied ?? PreferenceEntity.present([
                "ServerAddresses": .array(updatedJournal.plan.dnsAddresses.map { .string($0) }),
                "SupplementalMatchDomains": .array([.string("")]),
                "SupplementalMatchOrders": .array([.integer(0)]),
                "InterfaceName": .string(utun.name),
            ])
            let currentDNS = try entity(updatedJournal.dnsKey)
            if currentDNS != desiredDNS {
                guard SCDynamicStoreSetValue(store, updatedJournal.dnsKey as CFString, desiredDNS.values.mapValues(\.propertyList) as CFDictionary),
                      try entity(updatedJournal.dnsKey) == desiredDNS else {
                    throw NativeRuntimeFailure("DNSApplyFailed", "原地修復 resolver 提交／回讀失敗")
                }
                updatedJournal.dnsApplied = desiredDNS
                snapshot.dnsApplied = desiredDNS
                repaired.append("dns")
            }
        }

        return (updatedJournal, repaired)
    }
}
