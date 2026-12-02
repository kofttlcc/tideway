import Combine
import CoreWLAN
import Darwin
import Foundation
import Network
import TidewayCore
import TidewayNativeDocument

enum TidewayNetworkAwarenessMatchType: String, CaseIterable, Codable, Identifiable, Sendable {
    case wifiSSID = "wifi_ssid"
    case ipv4CIDR = "ipv4_cidr"
    case ipv6CIDR = "ipv6_cidr"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wifiSSID: return "Wi-Fi SSID"
        case .ipv4CIDR: return "IPv4 子網 (CIDR)"
        case .ipv6CIDR: return "IPv6 子網 (CIDR)"
        }
    }
}

enum TidewayNetworkAwarenessAction: Codable, Equatable, Hashable, Sendable {
    case switchProfile(profileID: UUID, profileName: String)
    case pauseTUN
    case resumeTUN

    var displayTitle: String {
        switch self {
        case .switchProfile(_, let profileName):
            return "切換設定檔：\(profileName)"
        case .pauseTUN:
            return "暫停增強模式 (TUN)"
        case .resumeTUN:
            return "恢復增強模式 (TUN)"
        }
    }
}

struct TidewayNetworkAwarenessRule: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var enabled: Bool
    var name: String
    var matchType: TidewayNetworkAwarenessMatchType
    var matchValue: String
    var action: TidewayNetworkAwarenessAction
    var priority: Int

    init(
        id: UUID = UUID(),
        enabled: Bool = true,
        name: String,
        matchType: TidewayNetworkAwarenessMatchType,
        matchValue: String,
        action: TidewayNetworkAwarenessAction,
        priority: Int = 0
    ) {
        self.id = id
        self.enabled = enabled
        self.name = name
        self.matchType = matchType
        self.matchValue = matchValue
        self.action = action
        self.priority = priority
    }
}

struct TidewayNetworkAwarenessState: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var rules: [TidewayNetworkAwarenessRule] = []
}

struct TidewayNetworkEnvironmentSnapshot: Equatable, Sendable {
    var ssid: String?
    var localAddresses: [String]
    var interfaceSatisfied: Bool

    init(
        ssid: String? = nil,
        localAddresses: [String] = [],
        interfaceSatisfied: Bool = true
    ) {
        self.ssid = ssid
        self.localAddresses = localAddresses.sorted()
        self.interfaceSatisfied = interfaceSatisfied
    }
}

enum TidewayNetworkAwarenessEvaluator {
    static func validate(rule: TidewayNetworkAwarenessRule) -> String? {
        let trimmed = rule.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "比對條件不可為空。"
        }
        switch rule.matchType {
        case .wifiSSID:
            if trimmed.contains(where: { $0.isNewline }) || trimmed.utf8.contains(0) {
                return "Wi-Fi SSID 不可包含換行或空字元。"
            }
            return nil
        case .ipv4CIDR:
            guard trimmed.contains("."), !trimmed.contains(":"),
                  let net = try? IPNetwork(trimmed), net.bytes.count == 4 else {
                return "IPv4 CIDR 格式無效（例如：192.168.1.0/24）。"
            }
            return nil
        case .ipv6CIDR:
            guard trimmed.contains(":"),
                  let net = try? IPNetwork(trimmed), net.bytes.count == 16 else {
                return "IPv6 CIDR 格式無效（例如：fd00::/8）。"
            }
            return nil
        }
    }

    static func evaluate(
        ssid: String?,
        localAddresses: [String],
        rules: [TidewayNetworkAwarenessRule]
    ) -> TidewayNetworkAwarenessRule? {
        let sortedRules = rules
            .enumerated()
            .filter { $0.element.enabled }
            .sorted { lhs, rhs in
                if lhs.element.priority != rhs.element.priority {
                    return lhs.element.priority < rhs.element.priority
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        for rule in sortedRules {
            if matches(rule: rule, ssid: ssid, localAddresses: localAddresses) {
                return rule
            }
        }
        return nil
    }

    static func matches(
        rule: TidewayNetworkAwarenessRule,
        ssid: String?,
        localAddresses: [String]
    ) -> Bool {
        let trimmed = rule.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        switch rule.matchType {
        case .wifiSSID:
            guard let currentSSID = ssid?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !currentSSID.isEmpty else {
                return false
            }
            return currentSSID == trimmed

        case .ipv4CIDR:
            guard trimmed.contains("."), !trimmed.contains(":"),
                  let net = try? IPNetwork(trimmed), net.bytes.count == 4 else {
                return false
            }
            return localAddresses.contains { raw in
                let clean = stripZoneID(raw)
                guard let bytes = try? IPNetwork.addressBytes(clean), bytes.count == 4 else {
                    return false
                }
                return net.contains(clean)
            }

        case .ipv6CIDR:
            guard trimmed.contains(":"),
                  let net = try? IPNetwork(trimmed), net.bytes.count == 16 else {
                return false
            }
            return localAddresses.contains { raw in
                let clean = stripZoneID(raw)
                guard let bytes = try? IPNetwork.addressBytes(clean), bytes.count == 16 else {
                    return false
                }
                return net.contains(clean)
            }
        }
    }

    static func stripZoneID(_ raw: String) -> String {
        if let pct = raw.firstIndex(of: "%") {
            return String(raw[..<pct])
        }
        return raw
    }
}

struct TidewayNetworkAwarenessReducer: Equatable, Sendable {
    enum Decision: Equatable, Sendable {
        case noChange
        case noMatch
        case unchangedMatch
        case throttled
        case trigger(TidewayNetworkAwarenessRule)
    }

    var lastObservedSnapshot: TidewayNetworkEnvironmentSnapshot?
    var lastMatchedRuleID: UUID?
    var lastAppliedAction: TidewayNetworkAwarenessAction?
    var lastAppliedAt: Date?
    var cooldownSeconds: TimeInterval = 5.0

    mutating func reset() {
        lastObservedSnapshot = nil
        lastMatchedRuleID = nil
        lastAppliedAction = nil
        lastAppliedAt = nil
    }

    mutating func process(
        snapshot: TidewayNetworkEnvironmentSnapshot,
        rules: [TidewayNetworkAwarenessRule],
        enabled: Bool,
        now: Date = Date(),
        ignoreUnchangedSnapshot: Bool = false
    ) -> Decision {
        guard enabled else {
            reset()
            return .noChange
        }

        if !ignoreUnchangedSnapshot, snapshot == lastObservedSnapshot {
            return .noChange
        }
        lastObservedSnapshot = snapshot

        guard let matched = TidewayNetworkAwarenessEvaluator.evaluate(
            ssid: snapshot.ssid,
            localAddresses: snapshot.localAddresses,
            rules: rules
        ) else {
            lastMatchedRuleID = nil
            return .noMatch
        }

        if matched.id == lastMatchedRuleID && matched.action == lastAppliedAction {
            return .unchangedMatch
        }

        if let prevApplied = lastAppliedAt,
           now.timeIntervalSince(prevApplied) < cooldownSeconds,
           matched.action != lastAppliedAction {
            return .throttled
        }

        lastMatchedRuleID = matched.id
        lastAppliedAction = matched.action
        lastAppliedAt = now
        return .trigger(matched)
    }
}

final class TidewayNetworkAwarenessStore: @unchecked Sendable {
    static let filename = "network-awareness-rules.json"
    private static let maximumReadableBytes = 1024 * 1024

    let dataRoot: URL
    private let lock = NSLock()

    var storageURL: URL {
        dataRoot.appendingPathComponent(Self.filename)
    }

    init(dataRoot: URL) {
        self.dataRoot = dataRoot
    }

    func load() -> TidewayNetworkAwarenessState {
        lock.withLock {
            guard let data = readBoundedFile(at: storageURL), !data.isEmpty,
                  let decoded = try? JSONDecoder().decode(TidewayNetworkAwarenessState.self, from: data) else {
                return TidewayNetworkAwarenessState()
            }
            return decoded
        }
    }

    func save(_ state: TidewayNetworkAwarenessState) throws {
        try lock.withLock {
            try ensureDataRootExists()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try DurableFile.write(data, to: storageURL)
        }
    }

    private func ensureDataRootExists() throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dataRoot.path, isDirectory: &isDir) {
            guard isDir.boolValue else {
                throw TidewayError.invalid("network awareness data root is not a directory")
            }
            return
        }
        try fm.createDirectory(
            at: dataRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func readBoundedFile(at url: URL) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard Darwin.fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0,
              info.st_size <= Int64(Self.maximumReadableBytes) else {
            return nil
        }
        let expected = Int(info.st_size)
        if expected == 0 { return Data() }
        var buffer = [UInt8](repeating: 0, count: expected)
        var offset = 0
        while offset < expected {
            let count = Darwin.pread(fd, &buffer[offset], expected - offset, off_t(offset))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            offset += count
        }
        return Data(buffer)
    }
}

final class TidewayNetworkEnvironmentObserver: @unchecked Sendable {
    private static let excludedInterfacePrefixes = [
        "lo", "utun", "awdl", "llw", "gif", "stf", "anpi", "ap"
    ]

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.tideway.network-awareness", qos: .utility)
    private var monitor: NWPathMonitor?
    private var onSnapshot: (@Sendable (TidewayNetworkEnvironmentSnapshot) -> Void)?

    deinit {
        stop()
    }

    func start(onSnapshot: @escaping @Sendable (TidewayNetworkEnvironmentSnapshot) -> Void) {
        stop()
        let nextMonitor = NWPathMonitor()
        nextMonitor.pathUpdateHandler = { [weak self] path in
            let snapshot = Self.captureSnapshot(interfaceSatisfied: path.status == .satisfied)
            self?.emit(snapshot)
        }
        lock.withLock {
            self.onSnapshot = onSnapshot
            self.monitor = nextMonitor
        }
        nextMonitor.start(queue: queue)
    }

    func stop() {
        let existing = lock.withLock { () -> NWPathMonitor? in
            let m = monitor
            monitor = nil
            onSnapshot = nil
            return m
        }
        existing?.cancel()
    }

    private func emit(_ snapshot: TidewayNetworkEnvironmentSnapshot) {
        let handler = lock.withLock { onSnapshot }
        handler?(snapshot)
    }

    static func shouldIncludeInterface(name: String, flags: Int32) -> Bool {
        let upAndRunning = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
        guard upAndRunning else { return false }
        guard (flags & IFF_LOOPBACK) == 0 else { return false }
        let lower = name.lowercased()
        for prefix in excludedInterfacePrefixes where lower.hasPrefix(prefix) {
            return false
        }
        return true
    }

    static func shouldIncludeAddress(_ address: String) -> Bool {
        let clean = TidewayNetworkAwarenessEvaluator.stripZoneID(address).lowercased()
        guard !clean.isEmpty else { return false }
        if clean.hasPrefix("fe80:") || clean.hasPrefix("169.254.") || clean == "127.0.0.1" || clean == "::1" {
            return false
        }
        return (try? IPNetwork.addressBytes(clean)) != nil
    }

    static func captureSnapshot(interfaceSatisfied: Bool = true) -> TidewayNetworkEnvironmentSnapshot {
        let ssid = CWWiFiClient.shared().interface()?.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSSID = (ssid?.isEmpty == false) ? ssid : nil
        let addresses = collectPhysicalAddresses()
        return TidewayNetworkEnvironmentSnapshot(
            ssid: normalizedSSID,
            localAddresses: addresses,
            interfaceSatisfied: interfaceSatisfied
        )
    }

    private static func collectPhysicalAddresses() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }

        var results = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            guard let addr = ptr.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            let flags = Int32(ptr.pointee.ifa_flags)
            guard shouldIncludeInterface(name: name, flags: flags) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let addrLen: socklen_t = family == AF_INET
                ? socklen_t(MemoryLayout<sockaddr_in>.size)
                : socklen_t(MemoryLayout<sockaddr_in6>.size)
            if getnameinfo(addr, addrLen, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let raw = String(decoding: hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                let clean = TidewayNetworkAwarenessEvaluator.stripZoneID(raw)
                if shouldIncludeAddress(clean) {
                    results.insert(clean)
                }
            }
        }
        return results.sorted()
    }
}

enum TidewayTerminalProxyCommandBuilder {
    static func buildCommand(fromConfigData data: Data) -> String? {
        guard let jsonData = try? JSONCDocument(data).jsonData(),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let inbounds = root["inbounds"] as? [[String: Any]] else {
            return nil
        }

        var httpEndpoint: String? = nil
        var socksEndpoint: String? = nil

        for inbound in inbounds {
            let users = inbound["users"] as? [Any]
            if let users, !users.isEmpty { continue }
            guard let type = (inbound["type"] as? String)?.lowercased(),
                  let port = extractPort(inbound["listen_port"]) else {
                continue
            }
            let host = normalizeClientConnectHost(inbound["listen"] as? String)
            let hostPort = "\(host):\(port)"

            switch type {
            case "http":
                if httpEndpoint == nil { httpEndpoint = hostPort }
            case "socks":
                if socksEndpoint == nil { socksEndpoint = hostPort }
            case "mixed":
                if httpEndpoint == nil { httpEndpoint = hostPort }
                if socksEndpoint == nil { socksEndpoint = hostPort }
            default:
                break
            }
        }

        var exports: [String] = []
        if let httpEndpoint {
            exports.append("https_proxy=http://\(httpEndpoint)")
            exports.append("http_proxy=http://\(httpEndpoint)")
        }
        if let socksEndpoint {
            exports.append("all_proxy=socks5://\(socksEndpoint)")
        }
        guard !exports.isEmpty else { return nil }
        return "export " + exports.joined(separator: " ")
    }

    static func normalizeClientConnectHost(_ rawListen: String?) -> String {
        let trimmed = (rawListen ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0.0.0.0" || trimmed == "::" || trimmed == "::0" || trimmed == "*" {
            return "127.0.0.1"
        }
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            return trimmed
        }
        if trimmed.contains(":") {
            return "[\(trimmed)]"
        }
        return trimmed
    }

    private static func extractPort(_ raw: Any?) -> Int? {
        let port: Int?
        if let i = raw as? Int {
            port = i
        } else if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            port = n.intValue
        } else {
            port = nil
        }
        guard let port, (1...65535).contains(port) else { return nil }
        return port
    }
}

@MainActor
final class TidewayNetworkAwarenessCoordinator: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayNetworkAwarenessCoordinator(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    private unowned let coordinator: TidewayConfigCoordinator
    private let store: TidewayNetworkAwarenessStore
    private let observer: TidewayNetworkEnvironmentObserver?
    private var reducer = TidewayNetworkAwarenessReducer()
    private var debounceTask: Task<Void, Never>?

    @Published private(set) var state: TidewayNetworkAwarenessState
    @Published private(set) var currentSnapshot: TidewayNetworkEnvironmentSnapshot
    @Published private(set) var lastTriggeredRuleName: String? = nil
    @Published private(set) var lastActionSummary: String? = nil
    @Published private(set) var lastError: String? = nil

    init(coordinator: TidewayConfigCoordinator, installObserver: Bool = true) {
        self.coordinator = coordinator
        self.store = TidewayNetworkAwarenessStore(dataRoot: coordinator.workspace.dataRoot)
        self.state = self.store.load()
        self.currentSnapshot = TidewayNetworkEnvironmentObserver.captureSnapshot()
        if installObserver {
            let obs = TidewayNetworkEnvironmentObserver()
            self.observer = obs
            if self.state.enabled {
                obs.start { [weak self] snapshot in
                    Task { @MainActor [weak self] in
                        self?.handleObservedSnapshot(snapshot)
                    }
                }
            }
        } else {
            self.observer = nil
        }
    }

    deinit {
        debounceTask?.cancel()
        observer?.stop()
    }

    func stopObserverForTermination() {
        debounceTask?.cancel()
        debounceTask = nil
        observer?.stop()
    }

    func setEnabled(_ enabled: Bool) {
        guard state.enabled != enabled else { return }
        var next = state
        next.enabled = enabled
        saveAndApplyState(next)

        if enabled {
            observer?.start { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    self?.handleObservedSnapshot(snapshot)
                }
            }
            refreshEnvironmentNow(triggerEvaluation: true)
        } else {
            debounceTask?.cancel()
            debounceTask = nil
            observer?.stop()
            reducer.reset()
            if coordinator.watchdog.isTUNPausedByNetworkAwareness {
                Task { @MainActor [weak self] in
                    await self?.coordinator.resumeTUNByNetworkAwareness()
                }
            }
        }
    }

    func upsertRule(_ rule: TidewayNetworkAwarenessRule) -> String? {
        if let err = TidewayNetworkAwarenessEvaluator.validate(rule: rule) {
            return err
        }
        var next = state
        if let idx = next.rules.firstIndex(where: { $0.id == rule.id }) {
            next.rules[idx] = rule
        } else {
            var newRule = rule
            let maxPriority = next.rules.map(\.priority).max() ?? -1
            newRule.priority = maxPriority + 1
            next.rules.append(newRule)
        }
        saveAndApplyState(next)
        return nil
    }

    func deleteRule(id: UUID) {
        var next = state
        next.rules.removeAll { $0.id == id }
        renumberPriorities(&next.rules)
        saveAndApplyState(next)
    }

    func toggleRule(id: UUID, enabled: Bool) {
        var next = state
        guard let idx = next.rules.firstIndex(where: { $0.id == id }) else { return }
        next.rules[idx].enabled = enabled
        saveAndApplyState(next)
    }

    func moveRule(id: UUID, offset: Int) {
        var next = state
        next.rules.sort { $0.priority < $1.priority }
        guard let idx = next.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard next.rules.indices.contains(target) else { return }
        next.rules.swapAt(idx, target)
        renumberPriorities(&next.rules)
        saveAndApplyState(next)
    }

    func refreshEnvironmentNow(triggerEvaluation: Bool = true) {
        currentSnapshot = TidewayNetworkEnvironmentObserver.captureSnapshot()
        if triggerEvaluation && state.enabled {
            Task { @MainActor [weak self] in
                await self?.evaluateAndExecute(snapshot: self?.currentSnapshot ?? .init(), ignoreUnchangedSnapshot: true)
            }
        }
    }

    func evaluateCurrentEnvironmentDryRun() -> TidewayNetworkAwarenessRule? {
        TidewayNetworkAwarenessEvaluator.evaluate(
            ssid: currentSnapshot.ssid,
            localAddresses: currentSnapshot.localAddresses,
            rules: state.rules
        )
    }

    private func handleObservedSnapshot(_ snapshot: TidewayNetworkEnvironmentSnapshot) {
        currentSnapshot = snapshot
        guard state.enabled else { return }
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.state.enabled else { return }
            await self.evaluateAndExecute(snapshot: self.currentSnapshot, ignoreUnchangedSnapshot: false)
        }
    }

    private func evaluateAndExecute(
        snapshot: TidewayNetworkEnvironmentSnapshot,
        ignoreUnchangedSnapshot: Bool
    ) async {
        let decision = reducer.process(
            snapshot: snapshot,
            rules: state.rules,
            enabled: state.enabled,
            now: Date(),
            ignoreUnchangedSnapshot: ignoreUnchangedSnapshot
        )

        guard case .trigger(let rule) = decision else { return }
        lastTriggeredRuleName = rule.name
        lastActionSummary = rule.action.displayTitle

        switch rule.action {
        case .switchProfile(let profileID, _):
            if let doc = coordinator.workspace.documents.first(where: { $0.id == profileID }) {
                let ok = await coordinator.switchProfile(doc, applyIfRunning: true, automated: true)
                if !ok {
                    lastActionSummary = "\(rule.action.displayTitle)（略過：目前有未保存變更或忙碌中）"
                }
            } else {
                lastActionSummary = "\(rule.action.displayTitle)（找不到對應設定檔）"
            }
        case .pauseTUN:
            await coordinator.pauseTUNByNetworkAwareness()
        case .resumeTUN:
            await coordinator.resumeTUNByNetworkAwareness()
        }
    }

    private func saveAndApplyState(_ next: TidewayNetworkAwarenessState) {
        state = next
        do {
            try store.save(next)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func renumberPriorities(_ rules: inout [TidewayNetworkAwarenessRule]) {
        for idx in rules.indices {
            rules[idx].priority = idx
        }
    }
}
