import AppKit
import Combine
import CryptoKit
import Foundation
import OSLog
import UniformTypeIdentifiers
import TidewayCore
import TidewayNativeDocument
import TidewayNativeTransport
import TidewayNativeUI

enum TidewayMainTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case policy
    case rules
    case connections
    case networkDNS
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概覽"
        case .policy: return "策略與節點"
        case .rules: return "分流規則"
        case .connections: return "即時連線"
        case .networkDNS: return "DNS 與網路"
        case .more: return "更多"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "speedometer"
        case .policy: return "arrow.triangle.branch"
        case .rules: return "list.bullet.rectangle"
        case .connections: return "network"
        case .networkDNS: return "globe"
        case .more: return "ellipsis.circle"
        }
    }
}

enum TidewayConnectionsSubTab: String, CaseIterable, Identifiable, Sendable {
    case active = "活躍連線"
    case closed = "近期已關閉"
    case stats = "流量統計"
    case logs = "運行日誌"

    var id: String { rawValue }
}

struct TidewayTrafficSample: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let upBytesPerSec: UInt64
    let downBytesPerSec: UInt64

    var up: UInt64 { upBytesPerSec }
    var down: UInt64 { downBytesPerSec }

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        upBytesPerSec: UInt64,
        downBytesPerSec: UInt64
    ) {
        self.id = id
        self.timestamp = timestamp
        self.upBytesPerSec = upBytesPerSec
        self.downBytesPerSec = downBytesPerSec
    }
}

enum TidewaySubscriptionUpdateInterval: String, CaseIterable, Codable, Identifiable, Sendable {
    case manual = "manual"
    case sixHours = "6h"
    case twelveHours = "12h"
    case twentyFourHours = "24h"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manual: return "手動更新"
        case .sixHours: return "每 6 小時"
        case .twelveHours: return "每 12 小時"
        case .twentyFourHours: return "每 24 小時"
        }
    }

    var timeInterval: TimeInterval? {
        switch self {
        case .manual: return nil
        case .sixHours: return 6 * 3600
        case .twelveHours: return 12 * 3600
        case .twentyFourHours: return 24 * 3600
        }
    }
}

struct TidewayManagedSubscription: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var source: String
    var nodeTags: [String]
    var lastUpdatedAt: Date
    var lastError: String?
    var updateInterval: TidewaySubscriptionUpdateInterval
    var excludeKeywords: String
    var userinfo: TidewaySubscriptionUserinfo?
    var detectedFormat: TidewaySubscriptionFormatKind?

    var nodeCount: Int { nodeTags.count }

    private enum CodingKeys: String, CodingKey {
        case id, name, source, nodeTags, lastUpdatedAt, lastError
        case updateInterval, excludeKeywords, userinfo, detectedFormat
    }

    init(
        id: UUID = UUID(),
        name: String,
        source: String,
        nodeTags: [String],
        lastUpdatedAt: Date = Date(),
        lastError: String? = nil,
        updateInterval: TidewaySubscriptionUpdateInterval = .manual,
        excludeKeywords: String = "",
        userinfo: TidewaySubscriptionUserinfo? = nil,
        detectedFormat: TidewaySubscriptionFormatKind? = nil
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.nodeTags = nodeTags
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
        self.updateInterval = updateInterval
        self.excludeKeywords = excludeKeywords
        self.userinfo = userinfo
        self.detectedFormat = detectedFormat
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.source = try container.decode(String.self, forKey: .source)
        self.nodeTags = try container.decodeIfPresent([String].self, forKey: .nodeTags) ?? []
        self.lastUpdatedAt = try container.decode(Date.self, forKey: .lastUpdatedAt)
        self.lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        self.updateInterval = try container.decodeIfPresent(TidewaySubscriptionUpdateInterval.self, forKey: .updateInterval) ?? .manual
        self.excludeKeywords = try container.decodeIfPresent(String.self, forKey: .excludeKeywords) ?? ""
        self.userinfo = try container.decodeIfPresent(TidewaySubscriptionUserinfo.self, forKey: .userinfo)
        self.detectedFormat = try container.decodeIfPresent(TidewaySubscriptionFormatKind.self, forKey: .detectedFormat)
    }
}

enum TidewayGroupFilterMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case manual = "manual"
    case keyword = "keyword"
    case regex = "regex"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manual: return "手動勾選"
        case .keyword: return "關鍵字篩選"
        case .regex: return "正則表達式"
        }
    }

    var badgeText: String {
        switch self {
        case .manual: return "手動"
        case .keyword: return "關鍵字"
        case .regex: return "正則"
        }
    }
}

struct TidewayPolicyGroupFilterRule: Codable, Equatable, Sendable {
    var groupTag: String
    var mode: TidewayGroupFilterMode
    var includePattern: String
    var excludePattern: String

    init(
        groupTag: String,
        mode: TidewayGroupFilterMode = .manual,
        includePattern: String = "",
        excludePattern: String = ""
    ) {
        self.groupTag = groupTag
        self.mode = mode
        self.includePattern = includePattern
        self.excludePattern = excludePattern
    }
}

enum TidewayPolicyGroupMatcher {
    static func parseKeywords(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",，|;\r\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func validate(rule: TidewayPolicyGroupFilterRule) -> String? {
        switch rule.mode {
        case .manual:
            return nil
        case .keyword:
            if parseKeywords(rule.includePattern).isEmpty {
                return "請輸入至少一個包含關鍵字（可用逗號或 | 分隔）。"
            }
            return nil
        case .regex:
            let include = rule.includePattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !include.isEmpty else {
                return "請輸入正則表達式包含條件。"
            }
            do {
                _ = try NSRegularExpression(pattern: include)
            } catch {
                return "包含正則表達式語法無效：\(error.localizedDescription)"
            }
            let exclude = rule.excludePattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if !exclude.isEmpty {
                do {
                    _ = try NSRegularExpression(pattern: exclude)
                } catch {
                    return "排除正則表達式語法無效：\(error.localizedDescription)"
                }
            }
            return nil
        }
    }

    static func matchingTags(
        rule: TidewayPolicyGroupFilterRule,
        candidateNodeTags: [String]
    ) throws -> [String] {
        switch rule.mode {
        case .manual:
            return []
        case .keyword:
            let includes = parseKeywords(rule.includePattern)
            let excludes = parseKeywords(rule.excludePattern)
            guard !includes.isEmpty else { return [] }
            return candidateNodeTags.filter { tag in
                let matchedInclude = includes.contains { tag.localizedCaseInsensitiveContains($0) }
                guard matchedInclude else { return false }
                let matchedExclude = excludes.contains { tag.localizedCaseInsensitiveContains($0) }
                return !matchedExclude
            }
        case .regex:
            let includePattern = rule.includePattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !includePattern.isEmpty else { return [] }
            let includeRegex = try NSRegularExpression(pattern: includePattern)
            let excludePattern = rule.excludePattern.trimmingCharacters(in: .whitespacesAndNewlines)
            let excludeRegex = excludePattern.isEmpty ? nil : try NSRegularExpression(pattern: excludePattern)
            return candidateNodeTags.filter { tag in
                let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
                guard includeRegex.firstMatch(in: tag, range: range) != nil else {
                    return false
                }
                if let excludeRegex, excludeRegex.firstMatch(in: tag, range: range) != nil {
                    return false
                }
                return true
            }
        }
    }
}

enum TidewayFormatters {
    static func byteCount(_ bytes: UInt64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024.0
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        if value >= 100 {
            return String(format: "%.0f %@", value, units[unitIndex])
        }
        if value >= 10 {
            return String(format: "%.1f %@", value, units[unitIndex])
        }
        return String(format: "%.2f %@", value, units[unitIndex])
    }

    static func speed(_ bytesPerSecond: UInt64) -> String {
        byteCount(bytesPerSecond) + "/s"
    }

    static func compactMenuBarSpeed(up: UInt64, down: UInt64) -> String {
        "↑\(compactUnit(up)) ↓\(compactUnit(down))"
    }

    private static func compactUnit(_ bytesPerSecond: UInt64) -> String {
        if bytesPerSecond < 1024 {
            return "\(bytesPerSecond)B"
        }
        let units = ["K", "M", "G", "T"]
        var value = Double(bytesPerSecond) / 1024.0
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        if value >= 100 {
            return String(format: "%.0f%@", value, units[unitIndex])
        }
        return String(format: "%.1f%@", value, units[unitIndex])
    }
}

struct TidewayConvertedRuleSetRecord: Codable, Equatable, Sendable {
    let tag: String
    let sourceURL: String
    let downloadDetour: String
    let updateInterval: String
    let localRelativePath: String
    let ruleCount: Int
    var lastUpdatedAt: Date
    var lastError: String?
}

@MainActor
final class TidewayConfigCoordinator: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    private static let signposter = OSSignposter(subsystem: "local.tideway.native.app", category: "SyncAndReload")
    private static let perfLogger = Logger(subsystem: "local.tideway.native.app", category: "SyncAndReload")

    nonisolated var debugDescription: String {
        "TidewayConfigCoordinator(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    unowned let workspace: NativeAppWorkspace
    lazy var watchdog: TidewayTUNWatchdogCoordinator = TidewayTUNWatchdogCoordinator(coordinator: self)
    lazy var networkAwareness: TidewayNetworkAwarenessCoordinator = TidewayNetworkAwarenessCoordinator(coordinator: self)
    var confirmAlwaysOnStopOverride: ((String) -> Bool)? = nil
    var observationReconnectAttemptHookForTesting: (@MainActor () async -> Void)? = nil
    static var observationReconnectBackoffSeconds: [TimeInterval] = [0.4, 1.5, 4.0, 10.0]

    @Published var selectedTab: TidewayMainTab = .overview {
        didSet {
            if selectedTab != oldValue,
               [.connections, .overview, .policy].contains(selectedTab),
               isEngineRunning,
               (!workspace.runtime.observation.live || workspace.runtime.observation.connectionsStreamUnavailableCode != nil) {
                Task { @MainActor [weak self] in
                    await self?.ensureObservationConnectedIfNeeded()
                }
            }
            if selectedTab != oldValue, isStatsBreakdownVisible, statsNeedsRefresh {
                refreshTrafficStatsSnapshot(forceFullBreakdown: true)
            }
        }
    }
    @Published var connectionsSubTab: TidewayConnectionsSubTab = .active {
        didSet {
            if connectionsSubTab != oldValue, isStatsBreakdownVisible, statsNeedsRefresh {
                refreshTrafficStatsSnapshot(forceFullBreakdown: true)
            }
        }
    }
    @Published var connectionsFilter: TidewayTrafficFilterCriteria = TidewayTrafficFilterCriteria()
    @Published var selectedStatsWindow: TidewayTrafficTimeWindow = .cumulative
    @Published var selectedStatsDimension: TidewayTrafficDimension = .process
    @Published var showTUNInstallSheet: Bool = false
    @Published var showRuleTesterSheet: Bool = false
    @Published var showSettingsSheet: Bool = false
    @Published var textEditorMode: TidewayTextEditorMode? = nil
    @Published var bannerMessage: String? = nil
    @Published private(set) var projection: TidewayDocumentProjection = .init()
    @Published private(set) var convertedRuleSetRecords: [String: TidewayConvertedRuleSetRecord] = [:]
    let telemetry = TidewayTelemetryStore()
    var trafficHistory: [TidewayTrafficSample] { telemetry.trafficHistory }
    var currentUpSpeed: UInt64 { telemetry.currentUpSpeed }
    var currentDownSpeed: UInt64 { telemetry.currentDownSpeed }
    var totalUpBytes: UInt64 { telemetry.totalUpBytes }
    var totalDownBytes: UInt64 { telemetry.totalDownBytes }
    var sessionTotalUpBytes: UInt64 { telemetry.sessionTotalUpBytes }
    var sessionTotalDownBytes: UInt64 { telemetry.sessionTotalDownBytes }
    var statsSnapshot: TidewayTrafficStatsSnapshot { telemetry.statsSnapshot }
    @Published private(set) var statsRecoveryWarning: String? = nil
    var activeConnectionCount: Int { telemetry.activeConnectionCount }
    var memoryBytes: UInt64 { telemetry.memoryBytes }
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var isImportingRemoteAsset: Bool = false
    @Published private(set) var isRefreshingSubscriptions: Bool = false
    @Published private(set) var managedSubscriptions: [TidewayManagedSubscription] = []
    @Published private(set) var policyGroupFilterRules: [String: TidewayPolicyGroupFilterRule] = [:]
    @Published private(set) var pinnedFallbackGroups: [String: String] = [:]
    static let defaultFindProcessPreferenceKey = "tideway.defaultFindProcessForNewProfiles"

    @Published var showSpeedInMenuBar: Bool {
        didSet {
            connectivityDefaults.set(showSpeedInMenuBar, forKey: "tideway.showSpeedInMenuBar")
        }
    }
    @Published var defaultFindProcessForNewProfiles: Bool {
        didSet {
            connectivityDefaults.set(defaultFindProcessForNewProfiles, forKey: Self.defaultFindProcessPreferenceKey)
        }
    }
    @Published var nodeTestResults: [String: NativeNodeConnectivityResult] = [:]
    @Published var testingNodeTags: Set<String> = []
    @Published var isBatchTestingNodes: Bool = false
    @Published var batchTestProgress: (completed: Int, total: Int)? = nil
    @Published var connectivitySettings: TidewayNodeTestSettings {
        didSet {
            connectivitySettings.save(to: connectivityDefaults)
        }
    }

    private struct ProcessIdentityCacheKey: Hashable {
        let processPath: String?
        let userID: UInt64?
        let userName: String?
        let packages: [String]
    }

    private struct TidewayBoundedLRUCache<Key: Hashable, Value> {
        private final class Node {
            let key: Key
            var value: Value
            var prev: Node?
            var next: Node?
            init(key: Key, value: Value) {
                self.key = key
                self.value = value
            }
        }

        let capacity: Int
        private var map: [Key: Node] = [:]
        private var head: Node?
        private var tail: Node?

        init(capacity: Int) {
            self.capacity = max(1, capacity)
            self.map.reserveCapacity(self.capacity)
        }

        mutating func value(forKey key: Key) -> Value? {
            guard let node = map[key] else { return nil }
            moveToFront(node)
            return node.value
        }

        mutating func setValue(_ value: Value, forKey key: Key) {
            if let existing = map[key] {
                existing.value = value
                moveToFront(existing)
                return
            }
            let node = Node(key: key, value: value)
            map[key] = node
            insertAtFront(node)
            if map.count > capacity, let lru = tail {
                removeNode(lru)
                map.removeValue(forKey: lru.key)
            }
        }

        private mutating func insertAtFront(_ node: Node) {
            node.prev = nil
            node.next = head
            head?.prev = node
            head = node
            if tail == nil { tail = node }
        }

        private mutating func moveToFront(_ node: Node) {
            guard head !== node else { return }
            removeNode(node)
            insertAtFront(node)
        }

        private mutating func removeNode(_ node: Node) {
            node.prev?.next = node.next
            node.next?.prev = node.prev
            if head === node { head = node.next }
            if tail === node { tail = node.prev }
            node.prev = nil
            node.next = nil
        }
    }

    private let connectivityDefaults: UserDefaults
    private var connectivityEpoch = UUID()
    private var activeBatchConnectivityTask: Task<ConnectivityBatchOutcome, Never>?
    private var activeBatchGroupTag: String?
    private var queuedBatchTags: Set<String> = []
    private var testingURLTestGroupTag: String?
    private var activeSingleConnectivityTasks: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    private var wasEngineRunningForConnectivity: Bool = false

    private(set) var trafficStatsStore: TidewayTrafficStatsStore?
    private var trafficStatsLoadTask: Task<Void, Never>?
    private var rootCancellables: Set<AnyCancellable> = []
    private var watchdogCancellable: AnyCancellable?
    private var observationReconnectTask: Task<Void, Never>?
    private var editorCancellables: Set<AnyCancellable> = []
    private var lastObservedDocumentID: UUID?
    private var lastTrafficTimestamp: Date?
    private var statsSessionTracker = TidewayTrafficSessionTracker()
    var wasEngineRunningForStats: Bool = false
    private var lastIngestedConnectionsRevision: UInt64 = 0
    private var ingestedClosedWatermarks: [String: (up: UInt64, down: UInt64)] = [:]
    private var statsNeedsRefresh: Bool = true
    private var lastFullStatsSnapshotAt: ContinuousClock.Instant? = nil
    private static let fullStatsSnapshotMinInterval: Duration = .seconds(1)
    private var isStatsBreakdownVisible: Bool {
        selectedTab == .overview || (selectedTab == .connections && connectionsSubTab == .stats)
    }
    private var pendingTrafficSyncScheduled: Bool = false
    private var lastNotifiedEngineRunning: Bool? = nil
    private var lastNotifiedCheckingOrApplying: Bool? = nil
    private var processIdentityCache = TidewayBoundedLRUCache<ProcessIdentityCacheKey, NativeProcessIdentity>(capacity: 256)
    private final class SubscriptionRefreshSchedulerBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?

        func setTask(_ next: Task<Void, Never>?) {
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = task
                task = next
                return prev
            }
            old?.cancel()
        }

        func hasTask() -> Bool {
            lock.withLock {
                guard let task else { return false }
                return !task.isCancelled
            }
        }

        func cancel() {
            setTask(nil)
        }
    }

    private let subscriptionRefreshSchedulerBox = SubscriptionRefreshSchedulerBox()
    private var liveAppliedSourceDigest: String? = nil
    private var lastProjectedEditorID: ObjectIdentifier? = nil
    private var lastProjectedSourceDigest: String? = nil

    deinit {
        subscriptionRefreshSchedulerBox.cancel()
    }

    var activeStatsSessionID: String {
        statsSessionTracker.activeSessionID
    }

    var isEngineRunning: Bool {
        (workspace.runtime.receipt?.worker?.alive ?? workspace.runtime.receipt?.currentWorker?.alive) == true
    }

    var isCheckingOrApplying: Bool {
        isSyncing || workspace.runtime.busy
    }

    var hasPendingConfigChanges: Bool {
        guard isEngineRunning else { return false }
        if workspace.hasUnsavedState { return true }
        let runningDescriptor = workspace.runtime.receipt.flatMap {
            workspace.runtime.resolvedEffectiveDescriptor(for: $0)
        } ?? workspace.runtime.lastEffectiveDescriptor
        guard let snapshot = workspace.editor.snapshot, let descriptor = runningDescriptor else {
            return true
        }
        guard descriptor.revision.documentID == snapshot.revision.documentID else {
            return true
        }
        let digestHex = snapshot.source.digest.hex
        let liveMatched = (liveAppliedSourceDigest == digestHex)
        let layers = workspace.overlays.state
        if layers.enabled {
            guard let confirmation = layers.confirmation,
                  let proof = descriptor.composedProof,
                  proof.confirmation == confirmation,
                  (try? confirmation.definitionsDigest == layers.definitionsDigest) == true else {
                return true
            }
            if !liveMatched {
                guard descriptor.sourceDigest == digestHex,
                      confirmation.sourceDigest == digestHex else {
                    return true
                }
            }
            return false
        }
        guard descriptor.composedProof == nil,
              descriptor.representation == "original-jsonc" else {
            return true
        }
        if !liveMatched {
            guard descriptor.sourceDigest == digestHex,
                  descriptor.coreDigest == digestHex else {
                return true
            }
        }
        return false
    }

    var currentProfileName: String {
        workspace.activeDocument?.name ?? workspace.editor.title
    }

    var outboundMode: String {
        workspace.runtime.observation.mode ?? projection.networkDNS.defaultOutboundMode
    }

    init(workspace: NativeAppWorkspace, connectivityDefaults: UserDefaults = .standard) {
        self.workspace = workspace
        self.connectivityDefaults = connectivityDefaults
        let savedSpeedInMenuBar = connectivityDefaults.object(forKey: "tideway.showSpeedInMenuBar") as? Bool
        self._showSpeedInMenuBar = Published(initialValue: savedSpeedInMenuBar ?? true)
        let savedDefaultFindProcess: Bool = connectivityDefaults.object(forKey: Self.defaultFindProcessPreferenceKey) == nil
            ? true
            : connectivityDefaults.bool(forKey: Self.defaultFindProcessPreferenceKey)
        self._defaultFindProcessForNewProfiles = Published(initialValue: savedDefaultFindProcess)
        self._connectivitySettings = Published(initialValue: TidewayNodeTestSettings.load(from: connectivityDefaults))
        self.lastObservedDocumentID = workspace.activeDocument?.id
        self.wasEngineRunningForConnectivity = (workspace.runtime.receipt?.worker?.alive ?? workspace.runtime.receipt?.currentWorker?.alive) == true
        do {
            let store = try TidewayTrafficStatsStore(dataRoot: workspace.dataRoot, deferDiskLoad: true)
            self.trafficStatsStore = store
            self.trafficStatsLoadTask = Task.detached(priority: .utility) { [weak self] in
                do {
                    let hydrated = try store.hydrateFromDiskIfNeeded()
                    if hydrated {
                        await MainActor.run { [weak self] in
                            self?.refreshTrafficStatsSnapshot(forceFullBreakdown: true)
                        }
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        self?.workspace.record("trafficStatsStore async hydrate failed: \(error)")
                    }
                }
            }
        } catch {
            self.trafficStatsStore = nil
            workspace.record("trafficStatsStore init failed: \(error)")
        }
        setupObservers()
        bindWatchdog()
        bindEditorObserver()
        loadManagedSubscriptions()
        loadPolicyGroupFilterRules()
        loadConvertedRuleSetRecords()
        refreshProjection()
        refreshTrafficStatsSnapshot()
        rescheduleSubscriptionAutoRefreshIfNeeded()
    }

    func openDocumentTextEditor() {
        textEditorMode = .document
    }

    func openFragmentTextEditor(pointer: String, title: String) {
        textEditorMode = .fragment(pointer: pointer, title: title)
    }

    func openRuleTester() {
        showRuleTesterSheet = true
    }

    func openSettings() {
        showSettingsSheet = true
    }

    // MARK: - Observation & Lifecycle

    private func bindWatchdog() {
        watchdogCancellable?.cancel()
        watchdogCancellable = watchdog.$preferences
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }

        workspace.runtime.observation.onChannelDisconnected = { [weak self] code in
            self?.handleObservationChannelDisconnected(code: code)
        }
    }

    func cancelObservationAutoReconnect() {
        observationReconnectTask?.cancel()
        observationReconnectTask = nil
        workspace.runtime.cancelObservationReconnect()
    }

    func cancelSubscriptionAutoRefresh() {
        subscriptionRefreshSchedulerBox.cancel()
    }

    func handleObservationChannelDisconnected(code: String?) {
        let normalized = code ?? "apiDisconnected"
        guard NativeAppObservation.isRecoverableChannelDisconnect(normalized) else { return }
        watchdog.handleObservationChannelDisconnected(code: normalized)
        scheduleObservationAutoReconnectIfNeeded()
    }

    func scheduleObservationAutoReconnectIfNeeded() {
        let obs = workspace.runtime.observation
        guard isEngineRunning,
              (!obs.live || obs.connectionsStreamUnavailableCode != nil),
              observationReconnectTask == nil else {
            return
        }
        let initialWorker = workspace.runtime.receipt?.currentWorker ?? workspace.runtime.receipt?.worker
        if obs.connectionsStreamUnavailableCode == nil,
           obs.shouldBlockAutoReconnect(
               workerID: initialWorker?.instanceID,
               sourceDigest: initialWorker?.inputSHA256
           ) {
            return
        }
        observationReconnectTask = Task { @MainActor [weak self] in
            defer { self?.observationReconnectTask = nil }
            var attemptIndex = 0
            var busyDeferrals = 0
            while attemptIndex < Self.observationReconnectBackoffSeconds.count {
                let delay = Self.observationReconnectBackoffSeconds[attemptIndex]
                let nanos = UInt64(max(0.01, delay) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, let self else { return }
                guard self.isEngineRunning else { return }
                let currentObs = self.workspace.runtime.observation
                if currentObs.live && currentObs.connectionsStreamUnavailableCode == nil { return }
                if self.isCheckingOrApplying || self.workspace.busy {
                    busyDeferrals += 1
                    if busyDeferrals > 30 { return }
                    continue
                }
                attemptIndex += 1
                await self.performSingleObservationReconnectAttempt(force: false)
                guard !Task.isCancelled else { return }
                if currentObs.live && currentObs.connectionsStreamUnavailableCode == nil { return }
                let currentWorker = self.workspace.runtime.receipt?.currentWorker ?? self.workspace.runtime.receipt?.worker
                if currentObs.connectionsStreamUnavailableCode == nil,
                   currentObs.shouldBlockAutoReconnect(
                       workerID: currentWorker?.instanceID,
                       sourceDigest: currentWorker?.inputSHA256
                   ) {
                    return
                }
            }
        }
    }

    private func performSingleObservationReconnectAttempt(force: Bool = false) async {
        if let hook = observationReconnectAttemptHookForTesting {
            await hook()
            return
        }
        await workspace.runtime.reconnectObservationIfNeeded(force: force)
    }

    func ensureObservationConnectedIfNeeded(force: Bool = false) async {
        let obs = workspace.runtime.observation
        guard isEngineRunning, force || !obs.live || obs.connectionsStreamUnavailableCode != nil else { return }
        guard !isCheckingOrApplying, !workspace.busy else { return }
        if !force {
            let currentWorker = workspace.runtime.receipt?.currentWorker ?? workspace.runtime.receipt?.worker
            if obs.connectionsStreamUnavailableCode == nil,
               obs.shouldBlockAutoReconnect(
                   workerID: currentWorker?.instanceID,
                   sourceDigest: currentWorker?.inputSHA256
               ) {
                return
            }
        }
        observationReconnectTask?.cancel()
        observationReconnectTask = nil
        await performSingleObservationReconnectAttempt(force: force)
        if isEngineRunning && (!obs.live || obs.connectionsStreamUnavailableCode != nil) {
            let currentWorker = workspace.runtime.receipt?.currentWorker ?? workspace.runtime.receipt?.worker
            if obs.connectionsStreamUnavailableCode != nil || !obs.shouldBlockAutoReconnect(
                workerID: currentWorker?.instanceID,
                sourceDigest: currentWorker?.inputSHA256
            ) {
                scheduleObservationAutoReconnectIfNeeded()
            }
        }
    }

    func replaceWatchdogForTesting(_ replacement: TidewayTUNWatchdogCoordinator) {
        cancelObservationAutoReconnect()
        watchdog.stopForTermination()
        watchdog = replacement
        bindWatchdog()
    }

    private func setupObservers() {
        workspace.$editor
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleWorkspaceEditorChanged()
                }
            }
            .store(in: &rootCancellables)

        workspace.$activeDocument
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleActiveDocumentChanged()
                }
            }
            .store(in: &rootCancellables)

        workspace.runtime.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncRuntimeMetrics()
                }
            }
            .store(in: &rootCancellables)

        workspace.runtime.observation.onConnectionsUpdated = { [weak self] connections in
            self?.ingestConnectionsSynchronously(connections)
        }

        let obs = workspace.runtime.observation
        Publishers.Merge4(
            obs.$trafficAt.map { _ in () }.eraseToAnyPublisher(),
            obs.$connectionsRevision.map { _ in () }.eraseToAnyPublisher(),
            obs.$channel.map { _ in () }.eraseToAnyPublisher(),
            obs.$groups.map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] _ in
            self?.scheduleObservationTrafficSync()
        }
        .store(in: &rootCancellables)
    }

    private func scheduleObservationTrafficSync() {
        guard !pendingTrafficSyncScheduled else { return }
        pendingTrafficSyncScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingTrafficSyncScheduled = false
            self.syncObservationTraffic()
        }
    }

    private func bindEditorObserver() {
        editorCancellables.removeAll()
        workspace.editor.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshProjection()
                }
            }
            .store(in: &editorCancellables)
    }

    private func handleWorkspaceEditorChanged() {
        bindEditorObserver()
        handleActiveDocumentChanged()
        lastProjectedEditorID = nil
        lastProjectedSourceDigest = nil
        refreshProjection()
    }

    private func handleActiveDocumentChanged() {
        let currentDocID = workspace.activeDocument?.id
        if currentDocID != lastObservedDocumentID {
            lastObservedDocumentID = currentDocID
            resetConnectivityTestState(clearResults: true)
            pinnedFallbackGroups.removeAll()
            loadManagedSubscriptions()
            loadPolicyGroupFilterRules()
            loadConvertedRuleSetRecords()
            rescheduleSubscriptionAutoRefreshIfNeeded()
        }
    }

    func documentChanged() {
        flushTrafficStats()
        resetConnectivityTestState(clearResults: true)
        pinnedFallbackGroups.removeAll()
        bindEditorObserver()
        lastObservedDocumentID = workspace.activeDocument?.id
        liveAppliedSourceDigest = nil
        lastProjectedEditorID = nil
        lastProjectedSourceDigest = nil
        loadManagedSubscriptions()
        loadPolicyGroupFilterRules()
        loadConvertedRuleSetRecords()
        refreshProjection()
        rescheduleSubscriptionAutoRefreshIfNeeded()
    }

    func refreshProjection() {
        let editorID = ObjectIdentifier(workspace.editor)
        let sourceDigest = workspace.editor.snapshot?.source.digest.hex
        if lastProjectedEditorID == editorID && lastProjectedSourceDigest == sourceDigest {
            return
        }
        projection = TidewayCSTModel.inspect(workspace.editor)
        lastProjectedEditorID = editorID
        lastProjectedSourceDigest = sourceDigest
    }

    func prewarmStartupReadiness() async {
        await workspace.runtime.prewarmAndAwait()
        guard !isSyncing,
              !workspace.runtime.busy,
              !workspace.hasUnsavedState,
              !workspace.overlays.busy,
              !workspace.modules.busy,
              workspace.editor.snapshot != nil else {
            return
        }
        guard let manifest = workspace.activeManifest else {
            return
        }
        guard !workspace.overlays.state.enabled || workspace.overlays.isConfirmedCurrent(manifest: manifest) else {
            return
        }
        try? await workspace.overlays.validateDependenciesOnce(manifest: manifest)
        try? await workspace.overlays.prepareRuntime(manifest: manifest, validateDependencies: false)
    }

    func dismissBanner() {
        bannerMessage = nil
        workspace.failure = nil
    }

    func bootstrapBlankDocumentIfNeeded() async throws {
        guard let snapshot = workspace.editor.snapshot else { return }
        let current = TidewayCSTModel.inspect(workspace.editor)
        let rootRef = try? workspace.editor.rootReference()
        let rootData = try? rootRef.map { try workspace.editor.serializedNative($0) }
        let rootObj = rootData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let isCompletelyEmpty = rootObj?.isEmpty == true
        if isCompletelyEmpty || !current.hasAPIService || current.policyGroups.isEmpty {
            try await TidewayCSTModel.ensureBaseScaffolding(
                workspace.editor,
                defaultFindProcess: defaultFindProcessForNewProfiles
            )
            _ = snapshot
            refreshProjection()
        } else if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
            workspace.editor,
            preferredDefault: defaultFindProcessForNewProfiles
        ) {
            refreshProjection()
        }
    }

    func syncRuntimeMetrics() {
        syncStatsSessionIfNeeded()
        let running = isEngineRunning
        if wasEngineRunningForConnectivity && !running {
            resetConnectivityTestState(clearResults: true)
        }
        wasEngineRunningForConnectivity = running
        if !running {
            cancelObservationAutoReconnect()
            if !pinnedFallbackGroups.isEmpty {
                pinnedFallbackGroups.removeAll()
            }
            telemetry.resetLiveRates(resetConnections: true)
        }
        let checkingOrApplying = isCheckingOrApplying
        if lastNotifiedEngineRunning != running || lastNotifiedCheckingOrApplying != checkingOrApplying {
            lastNotifiedEngineRunning = running
            lastNotifiedCheckingOrApplying = checkingOrApplying
            objectWillChange.send()
        }
    }

    func syncStatsSessionIfNeeded() {
        let obs = workspace.runtime.observation
        let running = isEngineRunning
        let wasRunning = wasEngineRunningForStats
        let workerID = obs.binding?.workerID
            ?? workspace.runtime.receipt?.worker?.instanceID
            ?? workspace.runtime.receipt?.currentWorker?.instanceID
        let previousSessionID = statsSessionTracker.activeSessionID
        let shouldStartNewSession = statsSessionTracker.update(isEngineRunning: running, workerID: workerID)
        wasEngineRunningForStats = running
        if wasRunning && !running {
            flushTrafficStats()
        }
        if statsSessionTracker.activeSessionID != previousSessionID {
            ingestedClosedWatermarks.removeAll(keepingCapacity: true)
            statsNeedsRefresh = true
        }
        if shouldStartNewSession {
            trafficStatsStore?.startNewSession()
            ingestedClosedWatermarks.removeAll(keepingCapacity: true)
            refreshTrafficStatsSnapshot(forceFullBreakdown: true)
        }
    }

    func ingestConnectionsSynchronously(_ connections: [NativeAPIConnection]) {
        syncStatsSessionIfNeeded()
        lastIngestedConnectionsRevision = workspace.runtime.observation.connectionsRevision
        guard !connections.isEmpty, let store = trafficStatsStore else { return }
        var samples: [TidewayTrafficConnectionSample] = []
        samples.reserveCapacity(connections.count)
        var closedToMark: [(id: String, up: UInt64, down: UInt64)] = []
        for conn in connections {
            if conn.closedAt > 0,
               let prev = ingestedClosedWatermarks[conn.id],
               prev.up == conn.uplink,
               prev.down == conn.downlink {
                continue
            }
            samples.append(cachedTrafficSample(from: conn))
            if conn.closedAt > 0 {
                closedToMark.append((conn.id, conn.uplink, conn.downlink))
            }
        }
        guard !samples.isEmpty else { return }
        do {
            let changed = try store.ingest(sessionID: activeStatsSessionID, connections: samples)
            if ingestedClosedWatermarks.count > 25_000 {
                ingestedClosedWatermarks.removeAll(keepingCapacity: true)
            }
            for item in closedToMark {
                ingestedClosedWatermarks[item.id] = (item.up, item.down)
            }
            if changed {
                refreshTrafficStatsSnapshot(forceFullBreakdown: false)
            }
        } catch {
            workspace.record("trafficStatsStore ingest failed: \(error)")
        }
    }

    private func syncObservationTraffic() {
        let obs = workspace.runtime.observation
        syncStatsSessionIfNeeded()
        if obs.connectionsRevision != lastIngestedConnectionsRevision {
            ingestConnectionsSynchronously(Array(obs.connections.values))
        }
        if statsNeedsRefresh {
            refreshTrafficStatsSnapshot(forceFullBreakdown: false)
        }

        let running = isEngineRunning
        guard running, obs.live else {
            telemetry.resetLiveRates(resetConnections: !running)
            return
        }
        syncLiveFallbackPinStates()

        let observedActiveCount = obs.activeConnectionCount
        if obs.trafficCurrent, let traffic = obs.traffic, traffic.number(5) != 0 {
            let upRate = traffic.number(6)
            let downRate = traffic.number(7)
            let mem = traffic.number(1)
            let reportedCount = Int(traffic.number(3))
            let resolvedCount = (reportedCount > 0 || observedActiveCount == 0) ? reportedCount : observedActiveCount
            telemetry.updateLiveRates(
                upSpeed: upRate,
                downSpeed: downRate,
                memoryBytes: mem,
                activeConnectionCount: resolvedCount,
                sampleDate: obs.trafficAt ?? Date(),
                lastTimestamp: &lastTrafficTimestamp
            )
        } else {
            telemetry.updateActiveConnectionCount(observedActiveCount)
        }
    }

    // MARK: - Persistent Traffic Stats & Navigation

    func openConnections(
        subTab: TidewayConnectionsSubTab = .active,
        filter: TidewayTrafficFilterCriteria? = nil,
        statsDimension: TidewayTrafficDimension? = nil
    ) {
        if let filter {
            connectionsFilter = filter
        }
        if let statsDimension {
            selectedStatsDimension = statsDimension
        }
        connectionsSubTab = subTab
        let wasAlreadyConnections = (selectedTab == .connections)
        selectedTab = .connections
        if wasAlreadyConnections
            && isEngineRunning
            && (!workspace.runtime.observation.live || workspace.runtime.observation.connectionsStreamUnavailableCode != nil) {
            Task { @MainActor [weak self] in
                await self?.ensureObservationConnectedIfNeeded()
            }
        }
    }

    func openOverview() {
        selectedTab = .overview
    }

    func setStatsWindow(_ window: TidewayTrafficTimeWindow) {
        selectedStatsWindow = window
        connectionsFilter.timeWindow = window
        refreshTrafficStatsSnapshot(forceFullBreakdown: true)
    }

    func statsSnapshot(
        for window: TidewayTrafficTimeWindow,
        filter: TidewayTrafficFilterCriteria = TidewayTrafficFilterCriteria()
    ) -> TidewayTrafficStatsSnapshot {
        trafficStatsStore?.snapshot(window: window, filter: filter) ?? .empty(window: window)
    }

    func resetTrafficStats() {
        guard let store = trafficStatsStore else { return }
        syncStatsSessionIfNeeded()
        ingestedClosedWatermarks.removeAll(keepingCapacity: true)
        let activeSamples = workspace.runtime.observation.connections.values.map { cachedTrafficSample(from: $0) }
        do {
            try store.reset(activeConnections: activeSamples, activeSessionID: activeStatsSessionID)
            refreshTrafficStatsSnapshot(forceFullBreakdown: true)
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
            workspace.record("trafficStatsStore reset failed: \(error)")
        }
    }

    func flushTrafficStats() {
        guard let store = trafficStatsStore else { return }
        do {
            try store.flush()
        } catch {
            workspace.record("trafficStatsStore flush failed: \(error)")
        }
    }

    func flushTrafficStatsInBackground() {
        guard let store = trafficStatsStore else { return }
        Task.detached(priority: .utility) { [weak self] in
            do {
                try await store.flushAsync()
            } catch {
                await MainActor.run { [weak self] in
                    self?.workspace.record("trafficStatsStore async flush failed: \(error)")
                }
            }
        }
    }

    func dismissStatsRecoveryWarning() {
        statsRecoveryWarning = nil
    }

    private func refreshTrafficStatsSnapshot(forceFullBreakdown: Bool = false) {
        guard let store = trafficStatsStore else {
            statsNeedsRefresh = false
            telemetry.clearStats(window: selectedStatsWindow)
            return
        }

        // 1. O(1) 頂部與本次執行總量更新（無 tuple 遍歷、無排序）
        let sessionTotals = store.sessionTotals()
        let windowTotals = store.quickTotals(window: selectedStatsWindow)
        telemetry.updateTotals(
            windowUp: windowTotals.uploadBytes,
            windowDown: windowTotals.downloadBytes,
            sessionUp: sessionTotals.uploadBytes,
            sessionDown: sessionTotals.downloadBytes
        )

        if statsRecoveryWarning == nil, let warning = store.lastRecoveryWarning {
            statsRecoveryWarning = warning
        }

        // 2. 五維度明細快照僅於統計畫面可見時計算，且串流期間至少間隔 1 秒
        guard forceFullBreakdown || isStatsBreakdownVisible else {
            statsNeedsRefresh = true
            return
        }
        let nowInstant = ContinuousClock.now
        if !forceFullBreakdown,
           let lastAt = lastFullStatsSnapshotAt,
           lastAt.duration(to: nowInstant) < Self.fullStatsSnapshotMinInterval {
            statsNeedsRefresh = true
            return
        }

        statsNeedsRefresh = false
        lastFullStatsSnapshotAt = nowInstant
        telemetry.updateStatsSnapshot(store.snapshot(window: selectedStatsWindow))
    }

    func cachedProcessIdentity(for connection: NativeAPIConnection) -> NativeProcessIdentity {
        let key = ProcessIdentityCacheKey(
            processPath: connection.processPath,
            userID: connection.userID,
            userName: connection.userName,
            packages: connection.packages
        )
        if let cached = processIdentityCache.value(forKey: key) {
            return cached
        }
        let resolved = NativeProcessIdentityResolver.resolve(connection: connection)
        processIdentityCache.setValue(resolved, forKey: key)
        return resolved
    }

    func cachedTrafficSample(from connection: NativeAPIConnection) -> TidewayTrafficConnectionSample {
        let identity = cachedProcessIdentity(for: connection)
        return Self.makeTrafficSample(from: connection, identity: identity)
    }

    static func trafficSamples(from connections: [NativeAPIConnection]) -> [TidewayTrafficConnectionSample] {
        connections.map(trafficSample(from:))
    }

    static func trafficSample(from connection: NativeAPIConnection) -> TidewayTrafficConnectionSample {
        let identity = NativeProcessIdentityResolver.resolve(connection: connection)
        return makeTrafficSample(from: connection, identity: identity)
    }

    private static func makeTrafficSample(
        from connection: NativeAPIConnection,
        identity: NativeProcessIdentity
    ) -> TidewayTrafficConnectionSample {
        let uid: UInt32? = identity.userID.flatMap { $0 >= 0 ? UInt32($0) : nil }
        let createdAt: Date? = connection.createdAt > 0
            ? Date(timeIntervalSince1970: Double(connection.createdAt) / 1000.0)
            : nil
        let closedAt: Date? = connection.closedAt > 0
            ? Date(timeIntervalSince1970: Double(connection.closedAt) / 1000.0)
            : nil
        return TidewayTrafficConnectionSample(
            id: connection.id,
            uploadBytes: connection.uplink,
            downloadBytes: connection.downlink,
            processPath: connection.processPath,
            processDisplayName: identity.displayName,
            executableName: identity.executableName,
            bundleID: identity.bundleID,
            appBundlePath: identity.appBundlePath,
            userID: uid,
            userName: identity.userName ?? connection.userName,
            isSystemBoundary: identity.kind == .systemBoundary,
            packageNames: connection.packages,
            domain: connection.domain,
            destination: connection.destination,
            rule: connection.rule,
            outbound: connection.outbound,
            outboundType: connection.outboundType,
            chain: connection.chain,
            network: connection.network,
            protocolName: connection.protocolName,
            inboundType: connection.inboundType,
            createdAt: createdAt,
            closedAt: closedAt
        )
    }

    // MARK: - Sync, Save, Check & Apply Pipeline

    nonisolated private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds)
        return max(0, Int((seconds * 1000.0 + attoseconds / 1e15).rounded()))
    }

    @discardableResult
    func syncAndReload(
        autoStartIfNeeded: Bool = false,
        applyToRunningCore: Bool = true,
        rollbackRevisionIDOnFailure: UUID? = nil
    ) async -> Bool {
        guard !isSyncing else { return false }
        isSyncing = true
        defer { isSyncing = false }

        let totalSignpost = Self.signposter.beginInterval("syncAndReload")
        let syncStart = ContinuousClock.now
        let syncCorrelationID = UUID()
        var validateMs = 0
        var overlayMs = 0
        var saveMs = 0
        var checkMs = 0
        var applyMs = 0

        func recordSyncTelemetry(successful: Bool, reloadMode: String? = nil) {
            let totalMs = Self.elapsedMilliseconds(since: syncStart)
            let safeMode = (reloadMode?.isEmpty == false ? reloadMode! : "none")
            Self.perfLogger.info(
                "syncAndReload success=\(successful, privacy: .public) mode=\(safeMode, privacy: .public) total_ms=\(totalMs, privacy: .public) validate_ms=\(validateMs, privacy: .public) overlay_ms=\(overlayMs, privacy: .public) save_ms=\(saveMs, privacy: .public) check_ms=\(checkMs, privacy: .public) apply_ms=\(applyMs, privacy: .public)"
            )
            workspace.logbook.syncPerformanceRecorded(
                correlationID: syncCorrelationID,
                durationMilliseconds: UInt64(max(0, totalMs)),
                phaseCount: 5,
                revision: workspace.editor.snapshot?.revision.savedRevision,
                byteCount: workspace.editor.snapshot.map { UInt64($0.source.bytes.count) },
                reloadMode: reloadMode,
                successful: successful
            )
        }

        defer {
            Self.signposter.endInterval("syncAndReload", totalSignpost)
        }

        do {
            if workspace.editor.pendingPreview != nil {
                await workspace.editor.discardPreview()
            }

            if (applyToRunningCore || autoStartIfNeeded),
               (NativeAppRuntime.available || workspace.runtime.hasTestingClient),
               workspace.runtime.client == nil {
                _ = try? await workspace.runtime.toolConnection()
            }

            if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                workspace.editor,
                preferredDefault: defaultFindProcessForNewProfiles
            ) {
                refreshProjection()
            }

            let selectedManifest = workspace.activeManifest
            let alreadyConfirmed = workspace.overlays.isConfirmedCurrent(manifest: selectedManifest)
            let alreadyValidated = workspace.overlays.hasValidatedDependencies(manifest: selectedManifest)

            // Validate modules / scriptBroker at most once per syncAndReload,
            // and skip redundant re-validation when confirmed config & layer identity are unchanged.
            if !alreadyValidated || !alreadyConfirmed {
                let validateSignpost = Self.signposter.beginInterval("syncAndReload.validate")
                let validateStart = ContinuousClock.now
                defer {
                    validateMs = Self.elapsedMilliseconds(since: validateStart)
                    Self.signposter.endInterval("syncAndReload.validate", validateSignpost)
                }

                if workspace.modules.state.modules.contains(where: { $0.enabled }), workspace.modules.canRegenerate {
                    do {
                        try await workspace.modules.validateForRuntime()
                    } catch {
                        try await workspace.modules.regenerate()
                    }
                } else {
                    try await workspace.modules.validateForRuntime()
                }

                if workspace.overlays.state.enabled {
                    try await workspace.scriptBroker.validateForRuntime()
                }
                workspace.overlays.markDependenciesValidated(manifest: selectedManifest)
            }

            func reconfirmOverlays() async throws {
                let overlaySignpost = Self.signposter.beginInterval("syncAndReload.overlayPreviewConfirm")
                let overlayStart = ContinuousClock.now
                defer {
                    overlayMs += Self.elapsedMilliseconds(since: overlayStart)
                    Self.signposter.endInterval("syncAndReload.overlayPreviewConfirm", overlaySignpost)
                }

                try await workspace.overlays.preview(validateDependencies: false)
                if let pending = workspace.overlays.pending {
                    guard pending.blockers.isEmpty else {
                        let reason = pending.blockers.joined(separator: "；")
                        throw NativeProductFailure.message("模組或疊加層檢查未通過：\(reason)")
                    }
                    try workspace.overlays.confirm()
                }
            }

            if workspace.overlays.state.enabled {
                if !workspace.overlays.isConfirmedCurrent(manifest: selectedManifest) {
                    try await reconfirmOverlays()
                } else if let selectedManifest {
                    do {
                        try await workspace.overlays.prepareRuntime(
                            manifest: selectedManifest,
                            validateDependencies: false
                        )
                    } catch let err as NativeRuntimeFailure where err.code == "overlayConfirmationRequired" {
                        try await reconfirmOverlays()
                    }
                }
            }

            let saveSignpost = Self.signposter.beginInterval("syncAndReload.save")
            let saveStart = ContinuousClock.now
            if workspace.hasUnsavedState {
                try await workspace.save()
            }
            refreshProjection()
            saveMs = Self.elapsedMilliseconds(since: saveStart)
            Self.signposter.endInterval("syncAndReload.save", saveSignpost)

            if !applyToRunningCore && !autoStartIfNeeded {
                liveAppliedSourceDigest = nil
                recordSyncTelemetry(successful: true)
                return true
            }

            guard NativeAppRuntime.available || workspace.runtime.hasTestingClient else {
                if autoStartIfNeeded && !isEngineRunning {
                    bannerMessage = "設定已保存；目前為未接管模式（核心執行服務尚未簽署或未啟用），僅提供離線設定與驗證。"
                }
                recordSyncTelemetry(successful: true)
                return true
            }

            if workspace.runtime.unknownOperation != nil
                || workspace.runtime.requiresCoreRecovery
                || workspace.scripts.hasRetainedLifecycleResponsibility {
                let reconciled = await reconcileRuntimeForRecoveryIfNeeded()
                if !reconciled {
                    if let rollbackID = rollbackRevisionIDOnFailure {
                        do {
                            try await workspace.editor.previewDataHistory(rollbackID)
                            try await workspace.editor.restoreDataHistory()
                            refreshProjection()
                        } catch {
                            workspace.record("tideway rollback after recovery reconciliation failure failed: \(error)")
                        }
                    }
                    bannerMessage = workspace.runtime.failure
                        ?? workspace.scripts.failure
                        ?? "原核心責任或腳本準備尚未確認回收，請先停止並回讀恢復狀態"
                    recordSyncTelemetry(successful: false)
                    return false
                }
            }

            let wasRunning = isEngineRunning
            let checkSignpost = Self.signposter.beginInterval("syncAndReload.check")
            let checkStart = ContinuousClock.now
            await workspace.runtime.check(workspace, validatedOverlayDependencies: true)
            checkMs = Self.elapsedMilliseconds(since: checkStart)
            Self.signposter.endInterval("syncAndReload.check", checkSignpost)

            if let failure = workspace.runtime.failure {
                if let rollbackID = rollbackRevisionIDOnFailure {
                    do {
                        try await workspace.editor.previewDataHistory(rollbackID)
                        try await workspace.editor.restoreDataHistory()
                        refreshProjection()
                    } catch {
                        workspace.record("tideway rollback after runtime check failure failed: \(error)")
                    }
                }
                bannerMessage = failure
                recordSyncTelemetry(successful: false)
                return false
            }

            if (wasRunning || autoStartIfNeeded) && workspace.runtime.hasCurrentCheck(workspace) {
                cancelObservationAutoReconnect()
                let applySignpost = Self.signposter.beginInterval("syncAndReload.apply")
                let applyStart = ContinuousClock.now
                await workspace.runtime.apply(workspace)
                applyMs = Self.elapsedMilliseconds(since: applyStart)
                Self.signposter.endInterval("syncAndReload.apply", applySignpost)

                let reloadMode = workspace.runtime.lifecycleApplyReceipt?.reloadMode ?? workspace.runtime.receipt?.reloadMode
                if let applyFailure = workspace.runtime.failure {
                    if workspace.runtime.unknownOperation == nil,
                       !workspace.runtime.requiresCoreRecovery,
                       let rollbackID = rollbackRevisionIDOnFailure {
                        do {
                            try await workspace.editor.previewDataHistory(rollbackID)
                            try await workspace.editor.restoreDataHistory()
                            refreshProjection()
                        } catch {
                            workspace.record("tideway rollback after runtime apply failure failed: \(error)")
                        }
                    }
                    bannerMessage = applyFailure
                    recordSyncTelemetry(successful: false, reloadMode: reloadMode)
                    return false
                } else {
                    liveAppliedSourceDigest = nil
                    pinnedFallbackGroups.removeAll()
                    bannerMessage = nil
                    pruneConnectivityResultsAfterApply()
                    let tunModeHealthy = !projection.networkDNS.enhancedTUNEnabled
                        || workspace.runtime.receipt?.tun?.isActiveAndHealthy == true
                    if isEngineRunning && tunModeHealthy {
                        watchdog.recordEngineStarted()
                    }
                    let obs = workspace.runtime.observation
                    if isEngineRunning && (!obs.live || obs.connectionsStreamUnavailableCode != nil) {
                        scheduleObservationAutoReconnectIfNeeded()
                    }
                    recordSyncTelemetry(successful: true, reloadMode: reloadMode)
                    return true
                }
            }
            recordSyncTelemetry(successful: true)
            return true
        } catch {
            if rollbackRevisionIDOnFailure != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
            workspace.record("tideway syncAndReload failed: \(bannerMessage ?? "")")
            recordSyncTelemetry(successful: false)
            return false
        }
    }

    // MARK: - Engine & Core Network Controls

    func startEngine() async {
        await syncAndReload(autoStartIfNeeded: true, applyToRunningCore: true)
    }

    @discardableResult
    func reconcileRuntimeForRecoveryIfNeeded() async -> Bool {
        guard NativeAppRuntime.available || workspace.runtime.hasTestingClient else { return true }
        guard workspace.runtime.unknownOperation != nil
            || workspace.runtime.requiresCoreRecovery
            || workspace.scripts.hasRetainedLifecycleResponsibility else {
            return true
        }
        await workspace.runtime.refresh()
        if workspace.runtime.unknownOperation == nil,
           let pending = workspace.scripts.pendingLifecycleReference,
           let client = workspace.runtime.client, !client.isInvalidated {
            await workspace.scripts.discardLifecycleIfPending(for: pending.header.applyOperationID, via: client)
        }
        if workspace.runtime.unknownOperation == nil
            && (workspace.runtime.requiresCoreRecovery || workspace.scripts.hasRetainedLifecycleResponsibility) {
            _ = await workspace.runtime.stop(shutdown: false)
            await workspace.runtime.refresh()
        }
        return workspace.runtime.unknownOperation == nil
            && !workspace.runtime.requiresCoreRecovery
            && !workspace.scripts.hasRetainedLifecycleResponsibility
    }

    func recoverRuntimeState() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let recovered = await reconcileRuntimeForRecoveryIfNeeded()
        if recovered {
            bannerMessage = nil
        } else if let failure = workspace.runtime.failure {
            bannerMessage = failure
        }
    }

    @discardableResult
    func ensurePureTUNConfigurationAndStart() async -> Bool {
        bannerMessage = nil
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            var mutated = false
            if projection.networkDNS.systemProxyEnabled {
                try await TidewayCSTModel.setSystemProxy(workspace.editor, enabled: false)
                mutated = true
            }
            if !projection.networkDNS.enhancedTUNEnabled {
                try await TidewayCSTModel.setEnhancedTUN(
                    workspace.editor,
                    enabled: true,
                    address: projection.networkDNS.tunAddress,
                    mtu: projection.networkDNS.tunMTU
                )
                mutated = true
            }
            if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                workspace.editor,
                preferredDefault: defaultFindProcessForNewProfiles
            ) {
                mutated = true
            }
            if mutated {
                refreshProjection()
                if workspace.hasUnsavedState {
                    try await workspace.save()
                }
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
            return false
        }

        if workspace.runtime.unknownOperation != nil
            || workspace.runtime.requiresCoreRecovery
            || workspace.scripts.hasRetainedLifecycleResponsibility {
            let reconciled = await reconcileRuntimeForRecoveryIfNeeded()
            if !reconciled {
                bannerMessage = workspace.runtime.failure
                    ?? workspace.scripts.failure
                    ?? "原核心責任尚未確認回收，請先停止並回讀恢復狀態"
                return false
            }
        }

        if isEngineRunning,
           let receipt = workspace.runtime.receipt,
           receipt.successful,
           receipt.tun?.isActiveAndHealthy == true,
           receipt.tun?.health?.isFullyHealthy == true,
           !hasPendingConfigChanges {
            watchdog.recordEngineStarted()
            if !workspace.runtime.observation.live {
                await workspace.runtime.reconnectObservationIfNeeded()
            }
            return true
        }
        // If a core worker is still marked running while its TUN lease is unhealthy (e.g., lost utun FD),
        // stop it cleanly before starting so apply performs a fresh TUN takeover rather than an in-place reload.
        if isEngineRunning && (workspace.runtime.receipt?.successful != true
            || workspace.runtime.receipt?.tun?.isActiveAndHealthy != true
            || workspace.runtime.receipt?.tun?.health?.isFullyHealthy != true) {
            guard !isSyncing else { return false }
            cancelObservationAutoReconnect()
            isSyncing = true
            resetConnectivityTestState(clearResults: true)
            flushTrafficStats()
            let stopped = await workspace.runtime.stop(shutdown: false)
            if !stopped {
                await workspace.runtime.refresh()
            }
            liveAppliedSourceDigest = nil
            pinnedFallbackGroups.removeAll()
            telemetry.resetLiveRates(resetConnections: true)
            isSyncing = false

            if isEngineRunning || workspace.runtime.requiresCoreRecovery || workspace.runtime.unknownOperation != nil {
                bannerMessage = workspace.runtime.failure ?? "重啟純 TUN 前停止異常核心失敗"
                return false
            }
        }
        await startEngine()
        return isEngineRunning
            && workspace.runtime.receipt?.successful == true
            && workspace.runtime.receipt?.tun?.isActiveAndHealthy == true
    }

    /// Cleanly tears down any broken/stalled TUN lease (without recording a manual stop or
    /// disabling Always-On) and starts a brand-new Pure TUN instance from scratch.
    @discardableResult
    func rebuildPureTUNFromScratch() async -> Bool {
        guard !isSyncing else { return false }
        bannerMessage = nil
        if isEngineRunning || workspace.runtime.requiresCoreRecovery || workspace.runtime.unknownOperation != nil {
            cancelObservationAutoReconnect()
            isSyncing = true
            resetConnectivityTestState(clearResults: true)
            flushTrafficStats()
            let stopped = await workspace.runtime.stop(shutdown: false)
            if !stopped {
                await workspace.runtime.refresh()
            }
            liveAppliedSourceDigest = nil
            pinnedFallbackGroups.removeAll()
            telemetry.resetLiveRates(resetConnections: true)
            isSyncing = false

            if isEngineRunning || workspace.runtime.requiresCoreRecovery || workspace.runtime.unknownOperation != nil {
                bannerMessage = workspace.runtime.failure ?? "重建 TUN 前停止原核心失敗"
                return false
            }
        }
        return await ensurePureTUNConfigurationAndStart()
    }

    private func confirmDisableAlwaysOnProxy(message: String) -> Bool {
        if let override = confirmAlwaysOnStopOverride {
            return override(message)
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "確認停止代理與常駐保護？"
        alert.informativeText = message
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "確定停止")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @discardableResult
    func hotReloadConfiguration() async -> Bool {
        guard isEngineRunning else {
            await startEngine()
            return isEngineRunning
        }
        return await syncAndReload(autoStartIfNeeded: false, applyToRunningCore: true)
    }

    func stopEngine(confirmedOverride: Bool = false) async {
        guard !isSyncing else { return }
        if watchdog.preferences.alwaysOnProxy && !confirmedOverride {
            let confirmed = confirmDisableAlwaysOnProxy(
                message: "目前『始終開啟代理』已開啟，停止代理將同時關閉此保護。確定要停止嗎？"
            )
            guard confirmed else { return }
            watchdog.setAlwaysOnProxy(false)
        }
        cancelObservationAutoReconnect()
        watchdog.recordManualStop()
        isSyncing = true
        defer { isSyncing = false }
        resetConnectivityTestState(clearResults: true)
        flushTrafficStats()
        let stopped = await workspace.runtime.stop(shutdown: false)
        if !stopped, let failure = workspace.runtime.failure {
            bannerMessage = failure
        } else {
            liveAppliedSourceDigest = nil
            pinnedFallbackGroups.removeAll()
            telemetry.resetLiveRates(resetConnections: true)
        }
    }

    func toggleEngine() async {
        if isEngineRunning {
            await stopEngine()
        } else {
            await startEngine()
        }
    }

    func setOutboundMode(_ mode: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        let wasCleanLiveSynced = isEngineRunning && workspace.runtime.observation.live && !hasPendingConfigChanges
        do {
            try await TidewayCSTModel.setDefaultOutboundMode(workspace.editor, mode: mode)
            refreshProjection()
            if isEngineRunning && workspace.runtime.observation.live {
                try await workspace.save()
                await workspace.runtime.observation.setMode(projection.networkDNS.defaultOutboundMode)
                liveAppliedSourceDigest = wasCleanLiveSynced ? workspace.editor.snapshot?.source.digest.hex : nil
            } else {
                let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
                if !committed, preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                    try? await workspace.editor.discardDraft()
                    refreshProjection()
                }
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func setSystemProxy(_ enabled: Bool) async {
        if enabled && watchdog.preferences.enforcesPureTUN {
            bannerMessage = "目前處於純 TUN 守護模式，已停用一般系統代理以避免休眠降級；如需啟用系統代理，請先關閉開機純 TUN 與始終開啟代理。"
            return
        }
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.setSystemProxy(workspace.editor, enabled: enabled)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func setFindProcess(_ enabled: Bool, applyToRunningCore: Bool = false) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.setFindProcess(workspace.editor, enabled: enabled)
            refreshProjection()
            let committed = await syncAndReload(applyToRunningCore: applyToRunningCore, rollbackRevisionIDOnFailure: preEditCommittedID)
            if !committed, preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    @discardableResult
    func setEnhancedTUN(
        _ enabled: Bool,
        address: String? = nil,
        mtu: Int? = nil,
        stack: String? = nil,
        strictRoute: Bool? = nil,
        routeExcludeAddress: [String]? = nil,
        confirmedOverride: Bool = false,
        applyToRunningCore: Bool = false
    ) async -> Bool {
        if !enabled && watchdog.preferences.alwaysOnProxy && !confirmedOverride {
            let confirmed = confirmDisableAlwaysOnProxy(
                message: "目前『始終開啟代理』已開啟，停止代理將同時關閉此保護。確定要停止嗎？"
            )
            guard confirmed else { return false }
            watchdog.setAlwaysOnProxy(false)
            watchdog.recordManualStop()
        }
        if enabled && watchdog.isTUNPausedByNetworkAwareness {
            watchdog.setNetworkAwarenessTUNPaused(false)
        }
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            let targetAddress = address ?? projection.networkDNS.tunAddress
            let targetMTU = mtu ?? projection.networkDNS.tunMTU
            try await TidewayCSTModel.setEnhancedTUN(
                workspace.editor,
                enabled: enabled,
                address: targetAddress,
                mtu: targetMTU,
                stack: stack,
                strictRoute: strictRoute,
                routeExcludeAddress: routeExcludeAddress
            )
            _ = try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                workspace.editor,
                preferredDefault: defaultFindProcessForNewProfiles
            )
            refreshProjection()

            if enabled && NativeAppRuntime.available {
                workspace.runtime.tunInstallation.refresh()
                if !workspace.runtime.tunInstallation.managementReady {
                    if workspace.hasUnsavedState {
                        try await workspace.save()
                    }
                    showTUNInstallSheet = true
                    bannerMessage = "已開啟增強模式 (TUN) 設定，請先完成 TUN 權限服務安裝。"
                    return true
                }
            }
            let committed = await syncAndReload(applyToRunningCore: applyToRunningCore, rollbackRevisionIDOnFailure: preEditCommittedID)
            if !committed, preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            return committed
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
            return false
        }
    }

    func saveInboundSettings(mixedPort: Int, allowLAN: Bool) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.setInboundSettings(workspace.editor, mixedPort: mixedPort, allowLAN: allowLAN)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func saveDNSSettings(
        preset: TidewayDNSPreset,
        customDoHURL: String,
        directPreset: TidewayDirectDNSPreset = .system,
        customDirectDNS: String = "",
        fakeIP: Bool,
        strategy: String,
        hosts: [TidewayHostMapping],
        fakeIPExclusions: [String] = []
    ) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.applyDNSSettings(
                workspace.editor,
                preset: preset,
                customDoHURL: customDoHURL,
                directPreset: directPreset,
                customDirectDNS: customDirectDNS,
                fakeIP: fakeIP,
                strategy: strategy,
                hosts: hosts,
                fakeIPExclusions: fakeIPExclusions
            )
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    // MARK: - Policy Groups & Nodes

    func effectivePinnedMember(for groupTag: String) -> String? {
        let obs = workspace.runtime.observation
        if isEngineRunning, obs.live,
           let liveGroup = obs.groups.first(where: { $0.tag == groupTag }),
           liveGroup.pinSupported {
            return liveGroup.pinned.isEmpty ? nil : liveGroup.pinned
        }
        return pinnedFallbackGroups[groupTag]
    }

    func syncLiveFallbackPinStates() {
        let obs = workspace.runtime.observation
        guard isEngineRunning, obs.live else { return }
        var nextPinned = pinnedFallbackGroups
        var didChange = false
        for liveGroup in obs.groups where liveGroup.pinSupported {
            if liveGroup.pinned.isEmpty {
                if nextPinned.removeValue(forKey: liveGroup.tag) != nil {
                    didChange = true
                }
            } else if nextPinned[liveGroup.tag] != liveGroup.pinned {
                nextPinned[liveGroup.tag] = liveGroup.pinned
                didChange = true
            }
        }
        if didChange {
            pinnedFallbackGroups = nextPinned
        }
    }

    func selectNodeInGroup(groupTag: String, memberTag: String) async {
        if let group = projection.policyGroups.first(where: { $0.tag == groupTag }),
           group.kind == .fallback {
            guard isEngineRunning && workspace.runtime.observation.live else {
                bannerMessage = "主備容災策略組「\(groupTag)」的臨時鎖定僅於核心運行時生效；若要永久調整主節點，請使用右鍵選單「設為 #1 主節點」或編輯優先順序。"
                return
            }
            if effectivePinnedMember(for: groupTag) == memberTag {
                await unpinFallbackGroup(groupTag)
                return
            }
            await workspace.runtime.observation.select(group: groupTag, item: memberTag)
            let confirmed: Bool = {
                guard workspace.runtime.observation.unknownAction == nil,
                      let liveGroup = workspace.runtime.observation.groups.first(where: { $0.tag == groupTag }) else {
                    return false
                }
                return liveGroup.pinSupported ? liveGroup.pinned == memberTag : liveGroup.selected == memberTag
            }()
            if confirmed {
                pinnedFallbackGroups[groupTag] = memberTag
                bannerMessage = nil
            } else if let status = workspace.runtime.observation.actionStatus, !status.isEmpty {
                bannerMessage = status
            }
            return
        }

        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        let wasCleanLiveSynced = isEngineRunning && workspace.runtime.observation.live && !hasPendingConfigChanges
        do {
            try await TidewayCSTModel.setPolicyGroupDefault(
                workspace.editor,
                groupTag: groupTag,
                selectedMember: memberTag
            )
            refreshProjection()
            if isEngineRunning && workspace.runtime.observation.live {
                try await workspace.save()
                await workspace.runtime.observation.select(group: groupTag, item: memberTag)
                liveAppliedSourceDigest = wasCleanLiveSynced ? workspace.editor.snapshot?.source.digest.hex : nil
            } else {
                let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
                if !committed, preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                    try? await workspace.editor.discardDraft()
                    refreshProjection()
                }
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func unpinFallbackGroup(_ groupTag: String) async {
        guard isEngineRunning && workspace.runtime.observation.live else {
            pinnedFallbackGroups.removeValue(forKey: groupTag)
            return
        }
        await workspace.runtime.observation.clearFallbackPin(group: groupTag)
        if workspace.runtime.observation.unknownAction == nil {
            pinnedFallbackGroups.removeValue(forKey: groupTag)
            bannerMessage = nil
        } else if let status = workspace.runtime.observation.actionStatus, !status.isEmpty {
            bannerMessage = status
        }
    }

    func promoteMemberToPrimary(groupTag: String, memberTag: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.promotePolicyGroupMemberToPrimary(
                workspace.editor,
                groupTag: groupTag,
                memberTag: memberTag
            )
            refreshProjection()
            let committed = await syncAndReload(
                autoStartIfNeeded: false,
                applyToRunningCore: isEngineRunning,
                rollbackRevisionIDOnFailure: preEditCommittedID
            )
            if committed {
                pinnedFallbackGroups.removeValue(forKey: groupTag)
            } else if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    private enum ConnectivityBatchOutcome {
        case completed
        case cancelled
        case unsupportedBackend
        case failed
    }

    func testableMembers(for groupTag: String) -> [String] {
        let rawMembers = projection.policyGroups.first(where: { $0.tag == groupTag })?.members
            ?? workspace.runtime.observation.groups.first(where: { $0.tag == groupTag })?.items.map(\.tag)
            ?? []
        var seen = Set<String>()
        var result: [String] = []
        for member in rawMembers {
            let clean = member.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty,
                  !TidewayConnectivityDisplay.isBuiltInPolicyTag(clean),
                  seen.insert(clean).inserted else {
                continue
            }
            result.append(clean)
        }
        return result
    }

    func isTestingGroup(_ groupTag: String) -> Bool {
        (isBatchTestingNodes && activeBatchGroupTag == groupTag) || testingURLTestGroupTag == groupTag
    }

    func testNodeConnectivity(_ tag: String) async {
        guard isEngineRunning else {
            bannerMessage = "代理核心尚未啟動，請先至「概覽」啟動代理後再測試節點連通性。"
            return
        }
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTag.isEmpty else { return }
        if isBatchTestingNodes && (testingNodeTags.contains(cleanTag) || queuedBatchTags.contains(cleanTag)) {
            return
        }
        bannerMessage = nil

        if let existing = activeSingleConnectivityTasks[cleanTag] {
            existing.task.cancel()
            activeSingleConnectivityTasks.removeValue(forKey: cleanTag)
        }

        let epoch = connectivityEpoch
        let taskID = UUID()
        let testURL = connectivitySettings.effectiveTestURL
        let timeoutMs = connectivitySettings.timeoutMs
        testingNodeTags.insert(cleanTag)

        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            defer {
                if self.activeSingleConnectivityTasks[cleanTag]?.id == taskID {
                    self.activeSingleConnectivityTasks.removeValue(forKey: cleanTag)
                }
                if self.connectivityEpoch == epoch {
                    self.testingNodeTags.remove(cleanTag)
                }
            }
            do {
                let results = try await self.workspace.runtime.testOutbounds(
                    tags: [cleanTag],
                    testURL: testURL,
                    timeoutMs: timeoutMs
                )
                guard !Task.isCancelled, self.connectivityEpoch == epoch else { return }
                var notFoundTags: [String] = []
                self.ingestConnectivityResults(results, notFoundTags: &notFoundTags)
                if !notFoundTags.isEmpty {
                    self.reportNotFoundBanner(tags: notFoundTags)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.connectivityEpoch == epoch else { return }
                self.handleConnectivityError(error, reportUnsupported: true)
            }
        }
        activeSingleConnectivityTasks[cleanTag] = (taskID, task)
        await task.value
    }

    func testNodesConnectivity(_ tags: [String]) async {
        _ = await runNodesConnectivity(tags, groupTag: nil, reportUnsupportedError: true)
    }

    func testAllNodesConnectivity() async {
        guard isEngineRunning else {
            bannerMessage = "代理核心尚未啟動，請先至「概覽」啟動代理後再執行全部節點測速。"
            return
        }
        let tags = projection.nodes.map(\.tag)
        guard !tags.isEmpty else {
            bannerMessage = "目前設定檔沒有可測試的代理節點。"
            return
        }
        _ = await runNodesConnectivity(tags, groupTag: nil, reportUnsupportedError: true)
    }

    func cancelConnectivityTests() {
        resetConnectivityTestState(clearResults: false)
    }

    private func resetConnectivityTestState(clearResults: Bool) {
        connectivityEpoch = UUID()
        activeBatchConnectivityTask?.cancel()
        activeBatchConnectivityTask = nil
        for (_, entry) in activeSingleConnectivityTasks {
            entry.task.cancel()
        }
        activeSingleConnectivityTasks.removeAll()
        testingNodeTags.removeAll()
        isBatchTestingNodes = false
        batchTestProgress = nil
        activeBatchGroupTag = nil
        queuedBatchTags.removeAll()
        testingURLTestGroupTag = nil
        if clearResults {
            nodeTestResults.removeAll()
        }
    }

    private func runNodesConnectivity(
        _ tags: [String],
        groupTag: String?,
        reportUnsupportedError: Bool
    ) async -> ConnectivityBatchOutcome {
        guard isEngineRunning else {
            bannerMessage = "代理核心尚未啟動，請先至「概覽」啟動代理後再進行節點連通性測試。"
            return .failed
        }
        var seen = Set<String>()
        let cleanTags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !cleanTags.isEmpty else {
            return .completed
        }

        cancelConnectivityTests()
        bannerMessage = nil

        let epoch = connectivityEpoch
        let testURL = connectivitySettings.effectiveTestURL
        let timeoutMs = connectivitySettings.timeoutMs
        let maxConcurrency = min(16, cleanTags.count)

        isBatchTestingNodes = true
        activeBatchGroupTag = groupTag
        queuedBatchTags = Set(cleanTags)
        batchTestProgress = (completed: 0, total: cleanTags.count)

        let task = Task<ConnectivityBatchOutcome, Never> { [weak self] in
            guard let self else { return .cancelled }
            defer {
                if self.connectivityEpoch == epoch {
                    self.testingNodeTags.subtract(cleanTags)
                    self.isBatchTestingNodes = false
                    self.batchTestProgress = nil
                    self.activeBatchGroupTag = nil
                    self.queuedBatchTags.removeAll()
                    self.activeBatchConnectivityTask = nil
                }
            }

            var completedCount = 0
            var notFoundTags: [String] = []
            var pendingResults: [String: NativeNodeConnectivityResult] = [:]
            var pendingCompletedTags: [String] = []
            var lastFlushAt = ContinuousClock.now
            let flushInterval: Duration = .milliseconds(100)

            @MainActor
            func flushPendingIfNeeded(force: Bool) {
                guard self.connectivityEpoch == epoch else { return }
                let nowInstant = ContinuousClock.now
                let shouldFlush = force
                    || pendingResults.count >= 4
                    || lastFlushAt.duration(to: nowInstant) >= flushInterval
                guard shouldFlush, (!pendingResults.isEmpty || !pendingCompletedTags.isEmpty) else { return }
                if !pendingResults.isEmpty {
                    var updated = self.nodeTestResults
                    for (tag, res) in pendingResults {
                        updated[tag] = res
                    }
                    self.nodeTestResults = updated
                    pendingResults.removeAll(keepingCapacity: true)
                }
                if !pendingCompletedTags.isEmpty {
                    self.testingNodeTags.subtract(pendingCompletedTags)
                    pendingCompletedTags.removeAll(keepingCapacity: true)
                }
                self.batchTestProgress = (completed: min(completedCount, cleanTags.count), total: cleanTags.count)
                lastFlushAt = nowInstant
            }

            var nextIndex = 0
            let runtime = self.workspace.runtime
            let outcome: ConnectivityBatchOutcome = await withTaskGroup(
                of: (String, Result<[NativeNodeConnectivityResult], Error>).self
            ) { group in
                @MainActor
                func launchNext() {
                    guard nextIndex < cleanTags.count else { return }
                    let tag = cleanTags[nextIndex]
                    nextIndex += 1
                    self.testingNodeTags.insert(tag)
                    group.addTask {
                        do {
                            let res = try await runtime.testOutbounds(
                                tags: [tag],
                                testURL: testURL,
                                timeoutMs: timeoutMs
                            )
                            return (tag, .success(res))
                        } catch {
                            return (tag, .failure(error))
                        }
                    }
                }

                for _ in 0..<maxConcurrency {
                    launchNext()
                }

                while let (tag, result) = await group.next() {
                    if Task.isCancelled || self.connectivityEpoch != epoch {
                        group.cancelAll()
                        return .cancelled
                    }
                    switch result {
                    case let .success(results):
                        for r in results {
                            pendingResults[r.tag] = r
                            if r.errorCode == "notFound", !notFoundTags.contains(r.tag) {
                                notFoundTags.append(r.tag)
                            }
                        }
                        completedCount += 1
                        pendingCompletedTags.append(tag)
                        flushPendingIfNeeded(force: false)
                        launchNext()
                    case let .failure(error):
                        group.cancelAll()
                        if error is CancellationError {
                            return .cancelled
                        }
                        if let failure = error as? NativeRuntimeFailure, failure.code == "unsupportedBackend" {
                            if reportUnsupportedError {
                                self.handleConnectivityError(error, reportUnsupported: true)
                            }
                            return .unsupportedBackend
                        }
                        self.handleConnectivityError(error, reportUnsupported: reportUnsupportedError)
                        return .failed
                    }
                }
                return .completed
            }

            flushPendingIfNeeded(force: true)
            if outcome == .completed, !notFoundTags.isEmpty, self.connectivityEpoch == epoch {
                self.reportNotFoundBanner(tags: notFoundTags)
            }
            return outcome
        }

        activeBatchConnectivityTask = task
        return await task.value
    }

    private func ingestConnectivityResults(
        _ results: [NativeNodeConnectivityResult],
        notFoundTags: inout [String]
    ) {
        for result in results {
            nodeTestResults[result.tag] = result
            if result.errorCode == "notFound", !notFoundTags.contains(result.tag) {
                notFoundTags.append(result.tag)
            }
        }
    }

    private func reportNotFoundBanner(tags: [String]) {
        if tags.count == 1, let onlyTag = tags.first {
            bannerMessage = "節點「\(onlyTag)」尚未套用至核心，請至「概覽」點擊「熱重載」或「套用改動」後再重新測試。"
        } else {
            bannerMessage = "有 \(tags.count) 個節點尚未套用至核心，請至「概覽」點擊「熱重載」或「套用改動」後再重新測試。"
        }
    }

    private func handleConnectivityError(_ error: Error, reportUnsupported: Bool) {
        if let failure = error as? NativeRuntimeFailure {
            if failure.code == "unsupportedBackend" {
                if reportUnsupported {
                    bannerMessage = "目前核心啟動模式不支援節點雙輪連通性測試；請改用策略組內建測速或切換標準核心模式。"
                }
                return
            }
            if failure.code == "noEffectiveWorker" {
                bannerMessage = "代理核心尚未運行或已停止，請先至「概覽」啟動代理後再試。"
                return
            }
        }
        bannerMessage = NativeProductEnvironment.displayError(error)
    }

    private func pruneConnectivityResultsAfterApply() {
        var validTags = Set(projection.nodes.map(\.tag))
        for group in projection.policyGroups {
            validTags.formUnion(group.members)
        }
        nodeTestResults = nodeTestResults.filter { tag, result in
            result.errorCode != "notFound" && validTags.contains(tag)
        }
    }

    func testPolicyGroup(_ groupTag: String) async {
        guard isEngineRunning else {
            bannerMessage = "請先啟動代理核心後再進行策略組延遲測試。"
            return
        }
        let configGroup = projection.policyGroups.first(where: { $0.tag == groupTag })
        let liveGroup = workspace.runtime.observation.groups.first(where: { $0.tag == groupTag })
        let isActiveProbeGroup = (configGroup?.kind == .urltest || configGroup?.kind == .fallback)
            || ["urltest", "fallback"].contains(liveGroup?.type.lowercased() ?? "")
        let members = testableMembers(for: groupTag)

        if !members.isEmpty {
            let outcome = await runNodesConnectivity(
                members,
                groupTag: groupTag,
                reportUnsupportedError: false
            )
            switch outcome {
            case .cancelled:
                return
            case .unsupportedBackend:
                if let liveGroup = workspace.runtime.observation.groups.first(where: { $0.tag == groupTag }) ?? liveGroup {
                    testingURLTestGroupTag = groupTag
                    defer {
                        if testingURLTestGroupTag == groupTag {
                            testingURLTestGroupTag = nil
                        }
                    }
                    await workspace.runtime.observation.test(liveGroup)
                } else {
                    bannerMessage = "目前核心模式不支援節點雙輪測速，且尚未取得策略組「\(groupTag)」的即時狀態，請稍後再試。"
                }
                return
            case .completed:
                // Dual-round connectivity probe in Go already recorded latencies into urltest.HistoryStorage;
                // do not issue a redundant 3rd-round Clash API URLTest.
                return
            case .failed:
                return
            }
            return
        }

        if isActiveProbeGroup, let liveGroup {
            testingURLTestGroupTag = groupTag
            defer {
                if testingURLTestGroupTag == groupTag {
                    testingURLTestGroupTag = nil
                }
            }
            await workspace.runtime.observation.test(liveGroup)
        } else {
            bannerMessage = "策略組「\(groupTag)」目前沒有可測試的代理節點成員。"
        }
    }

    func saveProxyNode(_ draft: TidewayProxyNodeDraft, addToDefaultGroup: Bool = true) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            let effectiveAddToProxy = addToDefaultGroup && !hasActiveDynamicFilter(for: "Proxy")
            try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: draft, addToDefaultGroup: effectiveAddToProxy)
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed,
               let oldTag = draft.originalTag,
               !oldTag.isEmpty,
               oldTag != draft.tag {
                nodeTestResults.removeValue(forKey: oldTag)
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func deleteProxyNode(tag: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.deleteProxyNode(workspace.editor, tag: tag)
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                nodeTestResults.removeValue(forKey: tag)
                var changed = false
                for idx in managedSubscriptions.indices {
                    let beforeCount = managedSubscriptions[idx].nodeTags.count
                    managedSubscriptions[idx].nodeTags.removeAll { $0 == tag }
                    if managedSubscriptions[idx].nodeTags.count != beforeCount {
                        changed = true
                    }
                }
                if changed {
                    persistManagedSubscriptions()
                }
            } else if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func savePolicyGroup(
        _ draft: TidewayPolicyGroupDraft,
        filterRule: TidewayPolicyGroupFilterRule? = nil
    ) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        let previousRules = policyGroupFilterRules
        let oldTag = draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        var effectiveDraft = draft

        do {
            if let filterRule {
                if filterRule.mode != .manual {
                    if let err = TidewayPolicyGroupMatcher.validate(rule: filterRule) {
                        bannerMessage = err
                        return
                    }
                    let currentNodes = TidewayCSTModel.inspect(workspace.editor).nodes.map(\.tag)
                    let matched = try TidewayPolicyGroupMatcher.matchingTags(rule: filterRule, candidateNodeTags: currentNodes)
                    effectiveDraft.members = matched.isEmpty ? ["DIRECT"] : matched
                    var updatedRule = filterRule
                    updatedRule.groupTag = newTag
                    if let oldTag, !oldTag.isEmpty, oldTag != newTag {
                        policyGroupFilterRules.removeValue(forKey: oldTag)
                    }
                    policyGroupFilterRules[newTag] = updatedRule
                } else {
                    if let oldTag, !oldTag.isEmpty {
                        policyGroupFilterRules.removeValue(forKey: oldTag)
                    }
                    policyGroupFilterRules.removeValue(forKey: newTag)
                }
            } else if let oldTag, !oldTag.isEmpty, oldTag != newTag,
                      var moved = policyGroupFilterRules.removeValue(forKey: oldTag) {
                moved.groupTag = newTag
                policyGroupFilterRules[newTag] = moved
            }

            try await TidewayCSTModel.upsertPolicyGroup(workspace.editor, draft: effectiveDraft)
            refreshProjection()
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                persistPolicyGroupFilterRules()
                if let oldTag, !oldTag.isEmpty {
                    pinnedFallbackGroups.removeValue(forKey: oldTag)
                }
                if effectiveDraft.kind != .fallback {
                    pinnedFallbackGroups.removeValue(forKey: newTag)
                }
            } else {
                policyGroupFilterRules = previousRules
            }
        } catch {
            policyGroupFilterRules = previousRules
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func deletePolicyGroup(tag: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        let previousRules = policyGroupFilterRules
        do {
            try await TidewayCSTModel.deletePolicyGroup(workspace.editor, tag: tag)
            refreshProjection()
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                pinnedFallbackGroups.removeValue(forKey: tag)
                if policyGroupFilterRules.removeValue(forKey: tag) != nil {
                    persistPolicyGroupFilterRules()
                }
            } else {
                policyGroupFilterRules = previousRules
            }
        } catch {
            policyGroupFilterRules = previousRules
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    // MARK: - Rules & Rule-Sets

    @discardableResult
    func saveRule(_ draft: TidewayRuleDraft) async -> String? {
        bannerMessage = nil
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.upsertRule(workspace.editor, draft: draft)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            return bannerMessage
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            let message = NativeProductEnvironment.displayError(error)
            bannerMessage = message
            return message
        }
    }

    @discardableResult
    func addQuickRuleAndHotReload(_ draft: TidewayRuleDraft) async -> TidewayQuickRuleOutcome {
        bannerMessage = nil
        let existingRules = TidewayCSTModel.rawRouteRules(workspace.editor)
        if let duplicateIndex = TidewayCSTModel.findEquivalentRuleIndex(in: existingRules, draft: draft) {
            return .duplicate(existingIndex: duplicateIndex)
        }

        let insertionIndex = TidewayCSTModel.quickRuleInsertionIndex(in: existingRules)
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.upsertRule(
                workspace.editor,
                draft: draft,
                insertBeforeIndex: insertionIndex
            )
            refreshProjection()
            let wasRunning = isEngineRunning
            let synced = await syncAndReload(
                autoStartIfNeeded: false,
                applyToRunningCore: true,
                rollbackRevisionIDOnFailure: preEditCommittedID
            )
            if synced {
                return .applied(hotReloaded: wasRunning)
            }
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            return .failed(bannerMessage ?? "規則驗證或熱重載失敗，已還原先前設定。")
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            let message = NativeProductEnvironment.displayError(error)
            bannerMessage = message
            return .failed(message)
        }
    }

    func changeRuleTarget(index: Int, target: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.updateRuleTarget(workspace.editor, index: index, targetPolicy: target)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func moveRule(fromIndex: Int, toIndex: Int) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.moveRule(workspace.editor, fromIndex: fromIndex, toIndex: toIndex)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func deleteRule(index: Int) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.deleteRule(workspace.editor, index: index)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func changeFinalOutbound(_ target: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.setFinalOutbound(workspace.editor, target: target)
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    @discardableResult
    func saveRuleSet(_ draft: TidewayRuleSetDraft) async -> String? {
        await saveRuleSetWithPreflight(draft, autoCreateRulePolicy: nil)
    }

    @discardableResult
    func saveRuleSetWithPreflight(
        _ draft: TidewayRuleSetDraft,
        autoCreateRulePolicy: String? = nil
    ) async -> String? {
        bannerMessage = nil
        let cleanTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTag.isEmpty else {
            let msg = "規則集名稱 (tag) 不可為空。"
            bannerMessage = msg
            return msg
        }

        isImportingRemoteAsset = true
        defer { isImportingRemoteAsset = false }

        do {
            let rawBytes: Data
            let sourceName: String
            let cleanURL = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanPath = draft.path.trimmingCharacters(in: .whitespacesAndNewlines)
            var remoteParsedURL: URL? = nil

            if draft.isRemote {
                guard let parsedURL = URL(string: cleanURL),
                      let scheme = parsedURL.scheme?.lowercased(),
                      ["http", "https"].contains(scheme),
                      parsedURL.host != nil,
                      parsedURL.user == nil,
                      parsedURL.password == nil else {
                    throw NativeProductFailure.message("請輸入有效的 http(s):// 遠端規則集網址。")
                }
                try TidewayRuleSetConverter.precheckRemoteRuleSetURL(parsedURL)
                remoteParsedURL = parsedURL
                sourceName = parsedURL.lastPathComponent.isEmpty ? cleanURL : parsedURL.lastPathComponent
                rawBytes = try await fetchRuleSetBytes(parsedURL, downloadDetour: draft.downloadDetour)
            } else {
                guard !cleanPath.isEmpty else {
                    throw NativeProductFailure.message("請選擇或輸入本地規則集檔案路徑。")
                }
                let fileURL: URL
                if cleanPath.hasPrefix("/") {
                    fileURL = URL(fileURLWithPath: cleanPath)
                } else if let workDir = workspace.editor.metadata?.workDirectory {
                    fileURL = URL(fileURLWithPath: workDir, isDirectory: true).appendingPathComponent(cleanPath)
                } else {
                    throw NativeProductFailure.message("請選擇絕對本地檔案路徑。")
                }
                let ext = fileURL.pathExtension.lowercased()
                guard !["key", "pem", "p12", "pfx", "keystore"].contains(ext) else {
                    throw NativeProductFailure.message("受保護的私鑰類檔案不可作為規則集讀取。")
                }
                sourceName = fileURL.lastPathComponent
                rawBytes = try NativeDataFileIO.read(fileURL, maximumBytes: TidewayRuleSetConverter.maxPayloadBytes)
            }

            let converted = try await Task.detached(priority: .userInitiated) {
                try TidewayRuleSetConverter.sniffAndCompile(data: rawBytes, sourceName: sourceName)
            }.value
            if let remoteParsedURL {
                try TidewayRuleSetConverter.validateRemoteRuleSetExtensionCompatibility(
                    url: remoteParsedURL,
                    converted: converted
                )
            }

            var effectiveDraft = draft
            effectiveDraft.tag = cleanTag

            // Pre-check duplicate tag before touching any on-disk converted rule-set file
            let lookupTag = (draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let existingRuleSets = TidewayCSTModel.inspect(workspace.editor).ruleSets
            if let lookupTag, existingRuleSets.contains(where: { $0.tag == lookupTag }) {
                if lookupTag != cleanTag && existingRuleSets.contains(where: { $0.tag == cleanTag }) {
                    throw NativeProductFailure.message("已存在同名規則集「\(cleanTag)」。")
                }
            } else if existingRuleSets.contains(where: { $0.tag == cleanTag }) {
                throw NativeProductFailure.message("已存在同名規則集「\(cleanTag)」。")
            }

            var writtenFileURL: URL? = nil
            var previousFileBytes: Data? = nil
            var obsoletePreviousFileURL: URL? = nil
            let convertedRecord: TidewayConvertedRuleSetRecord?
            if converted.kind == .textRuleList || converted.kind == .clashYAML {
                guard let workDir = workspace.editor.metadata?.workDirectory, !workDir.isEmpty else {
                    throw NativeProductFailure.message("目前工作區尚未設定工作目錄，無法寫入轉譯後的規則集檔案。")
                }
                let rulesetsDir = URL(fileURLWithPath: workDir, isDirectory: true)
                    .appendingPathComponent("rulesets", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: rulesetsDir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                let workerURL = locateNativeCoreWorkerExecutable()
                let compiledSRS: Data? = await Task.detached(priority: .userInitiated) {
                    TidewayRuleSetConverter.compileJSONToSRS(
                        jsonBytes: converted.outputBytes,
                        workerExecutableURL: workerURL
                    )
                }.value
                let effectiveFormat: String
                let preferredExt: String
                let bytesToWrite: Data
                if let compiledSRS {
                    effectiveFormat = "binary"
                    preferredExt = "srs"
                    bytesToWrite = compiledSRS
                } else {
                    effectiveFormat = "source"
                    preferredExt = "json"
                    bytesToWrite = converted.outputBytes
                }
                let previousExistingPath: String? = (lookupTag == cleanTag)
                    ? (existingRuleSets.first(where: { $0.tag == cleanTag })?.draft.path ?? convertedRuleSetRecords[cleanTag]?.localRelativePath)
                    : nil
                let relativePath = resolveConvertedRuleSetRelativePath(
                    cleanTag: cleanTag,
                    lookupTag: lookupTag,
                    existingRuleSets: existingRuleSets,
                    preferredExtension: preferredExt
                )
                let targetFileURL = URL(fileURLWithPath: workDir, isDirectory: true)
                    .appendingPathComponent(relativePath, isDirectory: false)
                if let previousExistingPath,
                   previousExistingPath != relativePath,
                   previousExistingPath.lowercased().hasPrefix("rulesets/") {
                    obsoletePreviousFileURL = URL(fileURLWithPath: workDir, isDirectory: true)
                        .appendingPathComponent(previousExistingPath, isDirectory: false)
                }
                if FileManager.default.fileExists(atPath: targetFileURL.path) {
                    previousFileBytes = try? Data(contentsOf: targetFileURL)
                }
                try bytesToWrite.write(to: targetFileURL, options: .atomic)
                writtenFileURL = targetFileURL

                effectiveDraft.isRemote = false
                effectiveDraft.format = effectiveFormat
                effectiveDraft.path = relativePath
                effectiveDraft.url = ""
                effectiveDraft.downloadDetour = ""

                if draft.isRemote {
                    convertedRecord = TidewayConvertedRuleSetRecord(
                        tag: cleanTag,
                        sourceURL: cleanURL,
                        downloadDetour: draft.downloadDetour,
                        updateInterval: draft.updateInterval,
                        localRelativePath: relativePath,
                        ruleCount: converted.ruleCount,
                        lastUpdatedAt: Date(),
                        lastError: nil
                    )
                } else {
                    convertedRecord = nil
                }
            } else {
                effectiveDraft.format = converted.singBoxFormat
                convertedRecord = nil
            }

            func restoreOrRemoveWrittenRuleSetFile() {
                guard let writtenFileURL else { return }
                if let previousFileBytes {
                    try? previousFileBytes.write(to: writtenFileURL, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: writtenFileURL)
                }
            }

            let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
            do {
                try await TidewayCSTModel.upsertRuleSet(workspace.editor, draft: effectiveDraft)
                if let policy = autoCreateRulePolicy?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !policy.isEmpty {
                    var ruleDraft = TidewayRuleDraft()
                    ruleDraft.kind = .ruleSet
                    ruleDraft.matchValue = cleanTag
                    ruleDraft.targetPolicy = policy
                    ruleDraft.actionKind = policy.uppercased() == "REJECT" ? "reject" : "route"
                    try await TidewayCSTModel.upsertRule(workspace.editor, draft: ruleDraft)
                }
                try syncManagedRuleSetAssetSnapshots()
                refreshProjection()
                let synced = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
                guard synced else {
                    restoreOrRemoveWrittenRuleSetFile()
                    refreshProjection()
                    return bannerMessage ?? "規則集檢查或保存失敗，已回復先前的規則集狀態。"
                }
                if let obsoletePreviousFileURL, obsoletePreviousFileURL != writtenFileURL {
                    try? FileManager.default.removeItem(at: obsoletePreviousFileURL)
                }
                if let oldTag = draft.originalTag, oldTag != cleanTag {
                    convertedRuleSetRecords.removeValue(forKey: oldTag)
                }
                if let convertedRecord {
                    convertedRuleSetRecords[cleanTag] = convertedRecord
                } else {
                    convertedRuleSetRecords.removeValue(forKey: cleanTag)
                }
                persistConvertedRuleSetRecords()
                return bannerMessage
            } catch {
                restoreOrRemoveWrittenRuleSetFile()
                if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                    try? await workspace.editor.discardDraft()
                    refreshProjection()
                }
                throw error
            }
        } catch {
            let message = NativeProductEnvironment.displayError(error)
            bannerMessage = message
            return message
        }
    }

    @discardableResult
    func refreshConvertedRuleSet(tag: String) async -> String? {
        guard let record = convertedRuleSetRecords[tag] else {
            return "找不到此轉譯規則集的遠端來源紀錄。"
        }
        var draft = TidewayRuleSetDraft()
        draft.originalTag = tag
        draft.tag = tag
        draft.isRemote = true
        draft.url = record.sourceURL
        draft.downloadDetour = record.downloadDetour
        draft.updateInterval = record.updateInterval
        let err = await saveRuleSetWithPreflight(draft, autoCreateRulePolicy: nil)
        if let err {
            var updated = record
            updated.lastError = err
            convertedRuleSetRecords[tag] = updated
            persistConvertedRuleSetRecords()
        }
        return err
    }

    func deleteRuleSet(tag: String) async {
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await TidewayCSTModel.deleteRuleSet(workspace.editor, tag: tag)
            try syncManagedRuleSetAssetSnapshots()
            convertedRuleSetRecords.removeValue(forKey: tag)
            persistConvertedRuleSetRecords()
            refreshProjection()
            await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    private func fetchRuleSetBytes(_ url: URL, downloadDetour: String) async throws -> Data {
        let detourTrimmed = downloadDetour.trimmingCharacters(in: .whitespacesAndNewlines)
        let fetchMode: NativeRemoteFetchMode = detourTrimmed.uppercased() == "DIRECT" ? .direct : .automatic
        let route = try NativeRemoteFetch.resolve(
            mode: fetchMode,
            url: url,
            runningCoreHTTPPort: NativeRemoteFetch.runningCoreHTTPPort(in: workspace)
        )
        let session = try HTTPTransport.session(endpoint: route.endpoint, redirects: true, cookies: false, timeout: 25)
        defer { session.invalidateAndCancel() }
        let result: HTTPResult
        do {
            result = try await HTTPTransport.request(
                session: session,
                url: url,
                limit: 16 * 1024 * 1024
            )
        } catch {
            throw NativeRemoteFetch.wrapTransportError(error, route: route)
        }
        guard (200..<300).contains(result.status) else {
            throw NativeProductFailure.message("規則集下載失敗（HTTP 狀態碼 \(result.status)，路徑：\(route.description)）。")
        }
        return result.data
    }

    private func syncManagedRuleSetAssetSnapshots() throws {
        guard let snapshot = workspace.editor.snapshot,
              let workDir = workspace.editor.metadata?.workDirectory,
              !workDir.isEmpty else {
            return
        }
        let resources = try NativeRuntimeResources.locations(snapshot.source.bytes)
        let ruleSetItems = resources.filter {
            $0.pointer.hasPrefix("/route/rule_set/") && ["publicFile", "publicDirectory"].contains($0.disposition)
        }
        workspace.editor.pruneRuleSetAssetReferences(keepingPointers: Set(ruleSetItems.map(\.pointer)))
        guard !ruleSetItems.isEmpty else { return }

        if workspace.editor.metadata?.productData?.workDirectorySelection == nil {
            try workspace.editor.selectDataWorkDirectory(URL(fileURLWithPath: workDir, isDirectory: true))
        }
        for item in ruleSetItems {
            let selectedURL: URL
            if item.nativePath.hasPrefix("/") {
                selectedURL = URL(fileURLWithPath: item.nativePath)
            } else {
                selectedURL = URL(fileURLWithPath: workDir, isDirectory: true).appendingPathComponent(item.nativePath)
            }
            guard FileManager.default.fileExists(atPath: selectedURL.path) else { continue }
            let role: NativeAssetRole = item.disposition == "publicDirectory" ? .publicDirectory : .ruleSet
            let mutability: NativeAssetMutability = .localSnapshot
            try workspace.editor.previewDataAsset(
                pointer: item.pointer,
                role: role,
                sensitivity: .callerVerifiedNonSecret,
                mutability: mutability,
                selectedURL: selectedURL,
                allowsCrossBasis: true
            )
            try workspace.editor.snapshotDataAsset()
        }
    }

    nonisolated private static func sanitizedRuleSetFileName(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let mapped = String(raw.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? Character(scalar) : "-"
        })
        let collapsed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "ruleset" : collapsed
    }

    nonisolated private static func shortRuleSetTagHash(_ tag: String) -> String {
        let digest = SHA256.hash(data: Data(tag.utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    private func locateNativeCoreWorkerExecutable() -> URL? {
        let candidate = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NativeCoreWorker")
        if FileManager.default.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    private func resolveConvertedRuleSetRelativePath(
        cleanTag: String,
        lookupTag: String?,
        existingRuleSets: [TidewayRuleSetSummary],
        preferredExtension: String = "json"
    ) -> String {
        let normalizedExt = preferredExtension.lowercased() == "srs" ? "srs" : "json"
        func rulesetsFilenameIfSafe(_ rawPath: String) -> String? {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("rulesets/") else { return nil }
            let suffix = String(trimmed.dropFirst("rulesets/".count))
            let lower = suffix.lowercased()
            guard !suffix.isEmpty,
                  !suffix.contains("/"),
                  !suffix.contains(".."),
                  (lower.hasSuffix(".json") || lower.hasSuffix(".srs")) else {
                return nil
            }
            return suffix
        }

        var claimedByOthers: Set<String> = []
        for item in existingRuleSets where item.tag != cleanTag && item.tag != lookupTag {
            if let name = rulesetsFilenameIfSafe(item.draft.path) {
                claimedByOthers.insert(name.lowercased())
            }
        }
        for (recordTag, record) in convertedRuleSetRecords where recordTag != cleanTag && recordTag != lookupTag {
            if let name = rulesetsFilenameIfSafe(record.localRelativePath) {
                claimedByOthers.insert(name.lowercased())
            }
        }

        // Preserve existing path when refreshing/updating the same tag if extension matches and unclaimed by others.
        if lookupTag == cleanTag {
            if let existingItem = existingRuleSets.first(where: { $0.tag == cleanTag }),
               let existingName = rulesetsFilenameIfSafe(existingItem.draft.path),
               existingName.lowercased().hasSuffix(".\(normalizedExt)"),
               !claimedByOthers.contains(existingName.lowercased()) {
                return "rulesets/\(existingName)"
            }
            if let existingRecord = convertedRuleSetRecords[cleanTag],
               let existingName = rulesetsFilenameIfSafe(existingRecord.localRelativePath),
               existingName.lowercased().hasSuffix(".\(normalizedExt)"),
               !claimedByOthers.contains(existingName.lowercased()) {
                return "rulesets/\(existingName)"
            }
        }

        let base = Self.sanitizedRuleSetFileName(cleanTag)
        let isExactASCIISafe = (base == cleanTag)
        let hash = Self.shortRuleSetTagHash(cleanTag)

        var candidateName: String
        if isExactASCIISafe && !claimedByOthers.contains("\(base.lowercased()).\(normalizedExt)") {
            candidateName = "\(base).\(normalizedExt)"
        } else {
            candidateName = "\(base)-\(hash).\(normalizedExt)"
        }

        var disambiguator = 2
        while claimedByOthers.contains(candidateName.lowercased()) {
            candidateName = "\(base)-\(hash)-\(disambiguator).\(normalizedExt)"
            disambiguator += 1
        }
        return "rulesets/\(candidateName)"
    }

    private func convertedRuleSetsStorageURL() -> URL? {
        guard let docID = workspace.activeDocument?.id ?? workspace.editor.snapshot?.revision.documentID else {
            return nil
        }
        return workspace.dataRoot.appendingPathComponent("tideway-converted-rulesets-\(docID.uuidString).json")
    }

    private func loadConvertedRuleSetRecords() {
        guard let url = convertedRuleSetsStorageURL(),
              FileManager.default.fileExists(atPath: url.path) else {
            convertedRuleSetRecords = [:]
            return
        }
        do {
            let data = try NativeDataFileIO.read(url, maximumBytes: 4 * 1024 * 1024)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let list = try decoder.decode([TidewayConvertedRuleSetRecord].self, from: data)
            convertedRuleSetRecords = Dictionary(uniqueKeysWithValues: list.map { ($0.tag, $0) })
        } catch {
            convertedRuleSetRecords = [:]
        }
    }

    private func persistConvertedRuleSetRecords() {
        guard let url = convertedRuleSetsStorageURL() else { return }
        do {
            try FileManager.default.createDirectory(
                at: workspace.dataRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let records = convertedRuleSetRecords.values.sorted { $0.tag < $1.tag }
            let data = try encoder.encode(records)
            try data.write(to: url, options: .atomic)
        } catch {
            workspace.record("persist tideway converted rulesets failed: \(error)")
        }
    }

    // MARK: - Subscriptions, Clipboard Import & Dynamic Policy Grouping

    func filterRule(for groupTag: String) -> TidewayPolicyGroupFilterRule? {
        policyGroupFilterRules[groupTag]
    }

    private func hasActiveDynamicFilter(for groupTag: String) -> Bool {
        guard let rule = policyGroupFilterRules[groupTag] else { return false }
        return rule.mode != .manual
    }

    func addOrUpdateSubscription(
        name: String,
        urlOrPath: String,
        existingID: UUID? = nil,
        excludeKeywords: String? = nil,
        updateInterval: TidewaySubscriptionUpdateInterval? = nil
    ) async {
        let trimmedSource = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty else {
            bannerMessage = "請輸入訂閱網址或本地設定檔路徑。"
            return
        }

        isSyncing = true
        var finishedSyncInside = false
        defer {
            if !finishedSyncInside {
                isSyncing = false
            }
        }

        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        let previousSubscriptions = managedSubscriptions

        do {
            let existing = existingID.flatMap { id in managedSubscriptions.first(where: { $0.id == id }) }
            let effectiveExclude = excludeKeywords ?? existing?.excludeKeywords ?? ""
            let effectiveInterval = updateInterval ?? existing?.updateInterval ?? .manual

            let previousOwned = Set(existing?.nodeTags ?? [])
            let currentProjection = TidewayCSTModel.inspect(workspace.editor)
            var reservedTags = Set(currentProjection.nodes.map(\.tag)).subtracting(previousOwned)
            reservedTags.formUnion(currentProjection.policyGroups.map(\.tag))
            reservedTags.formUnion(["DIRECT", "REJECT", "Proxy"])

            let payload = try await fetchSourcePayload(trimmedSource)
            let parseResult = try await Task.detached(priority: .userInitiated) {
                try TidewaySubscriptionImporter.parse(
                    data: payload.data,
                    sourceName: trimmedSource,
                    excludeKeywords: effectiveExclude,
                    reservedTags: reservedTags
                )
            }.value

            let cstTokens = parseResult.nodeTokens.map {
                TidewayCSTModel.TidewayCSTNodeToken(
                    tag: $0.tag,
                    type: $0.type,
                    isEndpoint: $0.isEndpoint,
                    jsonToken: $0.jsonToken
                )
            }
            guard !cstTokens.isEmpty else {
                throw NativeProductFailure.message("未從訂閱來源解析出支援的代理節點。")
            }
            let attachGroups = hasActiveDynamicFilter(for: "Proxy") ? [] : ["Proxy"]

            let updatedTags = try await TidewayCSTModel.replaceSubscriptionNodeTokens(
                workspace.editor,
                previousTags: existing?.nodeTags ?? [],
                newNodeTokens: cstTokens,
                attachToGroups: attachGroups
            )
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()

            let parsedUserinfo = TidewaySubscriptionImporter.extractUserinfo(fromHeaders: payload.headers)
            let resolvedUserinfo = parsedUserinfo ?? (payload.isHTTP ? nil : existing?.userinfo)

            let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = URL(string: trimmedSource)?.host ?? URL(fileURLWithPath: trimmedSource).lastPathComponent
            let finalName = resolvedName.isEmpty ? fallbackName : resolvedName

            let record = TidewayManagedSubscription(
                id: existing?.id ?? UUID(),
                name: finalName.isEmpty ? "未命名訂閱" : finalName,
                source: trimmedSource,
                nodeTags: updatedTags,
                lastUpdatedAt: Date(),
                lastError: nil,
                updateInterval: effectiveInterval,
                excludeKeywords: effectiveExclude,
                userinfo: resolvedUserinfo,
                detectedFormat: parseResult.format
            )

            isSyncing = false
            finishedSyncInside = true
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                if let existing, let idx = managedSubscriptions.firstIndex(where: { $0.id == existing.id }) {
                    managedSubscriptions[idx] = record
                } else {
                    managedSubscriptions.append(record)
                }
                persistManagedSubscriptions()
                rescheduleSubscriptionAutoRefreshIfNeeded()
                bannerMessage = nil
            } else {
                managedSubscriptions = previousSubscriptions
                if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                    try? await workspace.editor.discardDraft()
                    refreshProjection()
                }
                if let existingID, let idx = managedSubscriptions.firstIndex(where: { $0.id == existingID }) {
                    managedSubscriptions[idx].lastError = bannerMessage ?? "訂閱驗證或套用失敗"
                    persistManagedSubscriptions()
                }
                rescheduleSubscriptionAutoRefreshIfNeeded()
            }
        } catch {
            managedSubscriptions = previousSubscriptions
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            let msg = NativeProductEnvironment.displayError(error)
            bannerMessage = msg
            if let existingID, let idx = managedSubscriptions.firstIndex(where: { $0.id == existingID }) {
                managedSubscriptions[idx].lastError = msg
                persistManagedSubscriptions()
            }
        }
    }

    func updateSubscriptionSettings(
        id: UUID,
        updateInterval: TidewaySubscriptionUpdateInterval,
        excludeKeywords: String,
        reapplyFilterNow: Bool = false
    ) async {
        guard let idx = managedSubscriptions.firstIndex(where: { $0.id == id }) else { return }
        managedSubscriptions[idx].updateInterval = updateInterval
        managedSubscriptions[idx].excludeKeywords = excludeKeywords
        persistManagedSubscriptions()
        rescheduleSubscriptionAutoRefreshIfNeeded()
        if reapplyFilterNow {
            await refreshSubscription(id)
        }
    }

    func refreshSubscription(_ id: UUID) async {
        guard let sub = managedSubscriptions.first(where: { $0.id == id }) else { return }
        await addOrUpdateSubscription(
            name: sub.name,
            urlOrPath: sub.source,
            existingID: sub.id,
            excludeKeywords: sub.excludeKeywords,
            updateInterval: sub.updateInterval
        )
    }

    func refreshAllSubscriptions() async {
        guard !isRefreshingSubscriptions else { return }
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        await refreshSubscriptionsInBatch(managedSubscriptions)
    }

    private func refreshSubscriptionsInBatch(_ items: [TidewayManagedSubscription]) async {
        guard !items.isEmpty else { return }

        enum BatchFetchResult: Sendable {
            case success(parseResult: TidewaySubscriptionParseResult, headers: [String: String], isHTTP: Bool)
            case failure(String)
        }

        struct BatchFetchOutcome: Sendable {
            let subscriptionID: UUID
            let result: BatchFetchResult
        }

        // Step 1: Fetch and parse up to 4 subscriptions concurrently without mutating CST yet.
        let maxFetchConcurrency = min(4, items.count)
        var fetchResults: [UUID: BatchFetchOutcome] = [:]
        var nextIndex = 0

        await withTaskGroup(of: BatchFetchOutcome.self) { group in
            func enqueueNext() {
                guard nextIndex < items.count else { return }
                let item = items[nextIndex]
                nextIndex += 1
                group.addTask { [weak self] in
                    guard let self else {
                        return BatchFetchOutcome(subscriptionID: item.id, result: .failure("工作區已釋放"))
                    }
                    do {
                        let payload = try await self.fetchSourcePayload(item.source)
                        let parsed = try await Task.detached(priority: .userInitiated) {
                            try TidewaySubscriptionImporter.parse(
                                data: payload.data,
                                sourceName: item.source,
                                excludeKeywords: item.excludeKeywords,
                                reservedTags: []
                            )
                        }.value
                        return BatchFetchOutcome(
                            subscriptionID: item.id,
                            result: .success(parseResult: parsed, headers: payload.headers, isHTTP: payload.isHTTP)
                        )
                    } catch {
                        return BatchFetchOutcome(
                            subscriptionID: item.id,
                            result: .failure(NativeProductEnvironment.displayError(error))
                        )
                    }
                }
            }

            for _ in 0..<maxFetchConcurrency {
                enqueueNext()
            }
            while let outcome = await group.next() {
                fetchResults[outcome.subscriptionID] = outcome
                if !Task.isCancelled {
                    enqueueNext()
                }
            }
        }

        var succeededItems: [(item: TidewayManagedSubscription, parseResult: TidewaySubscriptionParseResult, headers: [String: String], isHTTP: Bool)] = []
        var failedErrors: [UUID: String] = [:]
        for item in items {
            guard let outcome = fetchResults[item.id] else { continue }
            switch outcome.result {
            case let .success(parseResult, headers, isHTTP):
                if !parseResult.nodeTokens.isEmpty {
                    succeededItems.append((item, parseResult, headers, isHTTP))
                } else {
                    failedErrors[item.id] = "未從訂閱來源解析出支援的代理節點。"
                }
            case let .failure(msg):
                failedErrors[item.id] = msg
            }
        }

        let previousSubscriptions = managedSubscriptions
        if succeededItems.isEmpty {
            if !failedErrors.isEmpty {
                for (id, msg) in failedErrors {
                    if let idx = managedSubscriptions.firstIndex(where: { $0.id == id }) {
                        managedSubscriptions[idx].lastError = msg
                    }
                }
                persistManagedSubscriptions()
                if let firstErr = failedErrors.values.first {
                    bannerMessage = firstErr
                }
            }
            return
        }

        // Step 2: Deduplicate tags across all succeeded subscriptions in deterministic order and apply a single CST mutation.
        isSyncing = true
        var finishedSyncInside = false
        defer {
            if !finishedSyncInside {
                isSyncing = false
            }
        }

        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            var allPreviousTags: [String] = []
            for entry in succeededItems {
                allPreviousTags.append(contentsOf: entry.item.nodeTags)
            }
            let previousOwnedSet = Set(allPreviousTags)
            let currentProjection = TidewayCSTModel.inspect(workspace.editor)
            var usedTags = Set(currentProjection.nodes.map(\.tag)).subtracting(previousOwnedSet)
            usedTags.formUnion(currentProjection.policyGroups.map(\.tag))
            usedTags.formUnion(["DIRECT", "REJECT", "Proxy"])

            var allCSTTokens: [TidewayCSTModel.TidewayCSTNodeToken] = []
            var updatedTagsBySubID: [UUID: [String]] = [:]

            for entry in succeededItems {
                var subTags: [String] = []
                for token in entry.parseResult.nodeTokens {
                    let base = token.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !base.isEmpty else { continue }
                    var resolvedTag = base
                    if usedTags.contains(resolvedTag) {
                        var suffix = 2
                        while usedTags.contains("\(base) (\(suffix))") {
                            suffix += 1
                        }
                        resolvedTag = "\(base) (\(suffix))"
                    }
                    usedTags.insert(resolvedTag)
                    let finalJSON: Data
                    if resolvedTag == token.tag {
                        finalJSON = token.jsonToken
                    } else if var obj = (try? JSONSerialization.jsonObject(with: token.jsonToken)) as? [String: Any] {
                        obj["tag"] = resolvedTag
                        finalJSON = try JSONSerialization.data(
                            withJSONObject: obj,
                            options: [.sortedKeys, .withoutEscapingSlashes]
                        )
                    } else {
                        continue
                    }
                    allCSTTokens.append(TidewayCSTModel.TidewayCSTNodeToken(
                        tag: resolvedTag,
                        type: token.type,
                        isEndpoint: token.isEndpoint,
                        jsonToken: finalJSON
                    ))
                    subTags.append(resolvedTag)
                }
                updatedTagsBySubID[entry.item.id] = subTags
            }

            let attachGroups = hasActiveDynamicFilter(for: "Proxy") ? [] : ["Proxy"]
            _ = try await TidewayCSTModel.replaceSubscriptionNodeTokens(
                workspace.editor,
                previousTags: allPreviousTags,
                newNodeTokens: allCSTTokens,
                attachToGroups: attachGroups
            )
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()

            // Step 3: Single WorkspaceStore.save() / syncAndReload for the whole batch.
            isSyncing = false
            finishedSyncInside = true
            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                let now = Date()
                for entry in succeededItems {
                    guard let idx = managedSubscriptions.firstIndex(where: { $0.id == entry.item.id }) else { continue }
                    let parsedUserinfo = TidewaySubscriptionImporter.extractUserinfo(fromHeaders: entry.headers)
                    let resolvedUserinfo = parsedUserinfo ?? (entry.isHTTP ? nil : entry.item.userinfo)
                    managedSubscriptions[idx] = TidewayManagedSubscription(
                        id: entry.item.id,
                        name: entry.item.name,
                        source: entry.item.source,
                        nodeTags: updatedTagsBySubID[entry.item.id] ?? [],
                        lastUpdatedAt: now,
                        lastError: nil,
                        updateInterval: entry.item.updateInterval,
                        excludeKeywords: entry.item.excludeKeywords,
                        userinfo: resolvedUserinfo,
                        detectedFormat: entry.parseResult.format
                    )
                }
                for (id, msg) in failedErrors {
                    if let idx = managedSubscriptions.firstIndex(where: { $0.id == id }) {
                        managedSubscriptions[idx].lastError = msg
                    }
                }
                persistManagedSubscriptions()
                rescheduleSubscriptionAutoRefreshIfNeeded()
                bannerMessage = failedErrors.values.first
            } else {
                managedSubscriptions = previousSubscriptions
                if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                    try? await workspace.editor.discardDraft()
                    refreshProjection()
                }
                let errMsg = bannerMessage ?? "訂閱驗證或套用失敗"
                for entry in succeededItems {
                    if let idx = managedSubscriptions.firstIndex(where: { $0.id == entry.item.id }) {
                        managedSubscriptions[idx].lastError = errMsg
                    }
                }
                for (id, msg) in failedErrors {
                    if let idx = managedSubscriptions.firstIndex(where: { $0.id == id }) {
                        managedSubscriptions[idx].lastError = msg
                    }
                }
                persistManagedSubscriptions()
                rescheduleSubscriptionAutoRefreshIfNeeded()
            }
        } catch {
            managedSubscriptions = previousSubscriptions
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            let msg = NativeProductEnvironment.displayError(error)
            bannerMessage = msg
            for entry in succeededItems {
                if let idx = managedSubscriptions.firstIndex(where: { $0.id == entry.item.id }) {
                    managedSubscriptions[idx].lastError = msg
                }
            }
            persistManagedSubscriptions()
        }
    }

    func deleteSubscription(_ id: UUID, removeNodes: Bool = true) async {
        guard let idx = managedSubscriptions.firstIndex(where: { $0.id == id }) else { return }
        let removed = managedSubscriptions.remove(at: idx)
        persistManagedSubscriptions()
        rescheduleSubscriptionAutoRefreshIfNeeded()

        if removeNodes && !removed.nodeTags.isEmpty {
            do {
                _ = try await TidewayCSTModel.replaceSubscriptionNodes(
                    workspace.editor,
                    previousTags: removed.nodeTags,
                    newOutboundJSONObjects: [],
                    attachToGroups: []
                )
                try await reconcileDynamicPolicyGroupsInEditor()
                refreshProjection()
                await syncAndReload(applyToRunningCore: false)
            } catch {
                bannerMessage = NativeProductEnvironment.displayError(error)
            }
        }
    }

    @discardableResult
    func importNodesFromClipboard(rawTextOverride: String? = nil) async -> Bool {
        let rawText = (rawTextOverride ?? NSPasteboard.general.string(forType: .string) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty else {
            bannerMessage = "剪貼簿中沒有可匯入的節點連結或訂閱內容。"
            return false
        }

        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            let currentProjection = TidewayCSTModel.inspect(workspace.editor)
            var reservedTags = Set(currentProjection.nodes.map(\.tag))
            reservedTags.formUnion(currentProjection.policyGroups.map(\.tag))
            reservedTags.formUnion(["DIRECT", "REJECT", "Proxy"])

            let payloadBytes = Data(rawText.utf8)
            let parsed = try await Task.detached(priority: .userInitiated) {
                try TidewaySubscriptionImporter.parse(
                    data: payloadBytes,
                    sourceName: "clipboard",
                    reservedTags: reservedTags
                )
            }.value
            let cstTokens = parsed.nodeTokens.map {
                TidewayCSTModel.TidewayCSTNodeToken(
                    tag: $0.tag,
                    type: $0.type,
                    isEndpoint: $0.isEndpoint,
                    jsonToken: $0.jsonToken
                )
            }
            guard !cstTokens.isEmpty else {
                throw NativeProductFailure.message("剪貼簿內容未解析出任何支援的代理節點。")
            }
            let attachGroups = hasActiveDynamicFilter(for: "Proxy") ? [] : ["Proxy"]

            let addedTags = try await TidewayCSTModel.appendImportedNodeTokens(
                workspace.editor,
                newNodeTokens: cstTokens,
                attachToGroups: attachGroups
            )
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()

            let committed = await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            if committed {
                bannerMessage = nil
                workspace.record("clipboard imported \(addedTags.count) node(s)")
            }
            return committed
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
            return false
        }
    }

    func runDueSubscriptionUpdatesIfNeeded(now: Date = Date()) async {
        guard !isSyncing,
              !isRefreshingSubscriptions,
              !workspace.busy,
              !workspace.hasUnsavedState else {
            return
        }
        let dueItems = managedSubscriptions.filter { sub in
            guard let interval = sub.updateInterval.timeInterval else { return false }
            return now.timeIntervalSince(sub.lastUpdatedAt) >= interval
        }
        guard !dueItems.isEmpty else { return }

        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        await refreshSubscriptionsInBatch(dueItems)
    }

    func rescheduleSubscriptionAutoRefreshIfNeeded() {
        let hasScheduled = managedSubscriptions.contains { $0.updateInterval.timeInterval != nil }
        guard hasScheduled else {
            subscriptionRefreshSchedulerBox.cancel()
            return
        }
        guard !subscriptionRefreshSchedulerBox.hasTask() else {
            return
        }
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                guard !Task.isCancelled, let self else { break }
                guard self.managedSubscriptions.contains(where: { $0.updateInterval.timeInterval != nil }) else {
                    self.subscriptionRefreshSchedulerBox.cancel()
                    break
                }
                await self.runDueSubscriptionUpdatesIfNeeded()
            }
        }
        subscriptionRefreshSchedulerBox.setTask(task)
    }

    var isSubscriptionAutoRefreshScheduled: Bool {
        subscriptionRefreshSchedulerBox.hasTask()
    }

    func reconcileDynamicPolicyGroupsIfNeeded() async {
        guard !policyGroupFilterRules.isEmpty else { return }
        let preEditCommittedID = !workspace.hasUnsavedState ? workspace.editor.dataSavedVersionID : nil
        do {
            try await reconcileDynamicPolicyGroupsInEditor()
            refreshProjection()
            if workspace.hasUnsavedState {
                await syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)
            }
        } catch {
            if preEditCommittedID != nil, workspace.editor.hasUnsavedWorkspaceState {
                try? await workspace.editor.discardDraft()
                refreshProjection()
            }
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    private func reconcileDynamicPolicyGroupsInEditor() async throws {
        let activeRules = policyGroupFilterRules.values
            .filter { $0.mode != .manual }
            .sorted { $0.groupTag < $1.groupTag }
        guard !activeRules.isEmpty else { return }

        let currentProjection = TidewayCSTModel.inspect(workspace.editor)
        let candidateTags = currentProjection.nodes.map(\.tag)
        let existingGroupTags = Set(currentProjection.policyGroups.map(\.tag))

        for rule in activeRules where existingGroupTags.contains(rule.groupTag) {
            let matched = try TidewayPolicyGroupMatcher.matchingTags(rule: rule, candidateNodeTags: candidateTags)
            try await TidewayCSTModel.setPolicyGroupMembers(
                workspace.editor,
                groupTag: rule.groupTag,
                members: matched
            )
        }
    }

    private func fetchSourcePayload(_ origin: String) async throws -> (data: Data, headers: [String: String], isHTTP: Bool) {
        if let url = URL(string: origin),
           let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           url.host != nil,
           url.user == nil,
           url.password == nil {
            let route = try NativeRemoteFetch.resolve(
                mode: .automatic,
                url: url,
                runningCoreHTTPPort: NativeRemoteFetch.runningCoreHTTPPort(in: workspace)
            )
            let session = try HTTPTransport.session(endpoint: route.endpoint, redirects: true, cookies: false, timeout: 20)
            defer { session.invalidateAndCancel() }
            let result: HTTPResult
            do {
                result = try await HTTPTransport.request(session: session, url: url, limit: 16 * 1024 * 1024)
            } catch {
                throw NativeRemoteFetch.wrapTransportError(error, route: route)
            }
            guard (200..<300).contains(result.status) else {
                throw NativeProductFailure.message("訂閱下載失敗（HTTP 狀態碼 \(result.status)，路徑：\(route.description)）。")
            }
            return (result.data, result.headers, true)
        }

        let fileURL: URL
        if origin.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: origin)
        } else if let parsed = URL(string: origin), parsed.isFileURL {
            fileURL = parsed
        } else {
            throw NativeProductFailure.message("請輸入有效的 http(s):// 訂閱網址或絕對本地檔案路徑。")
        }

        let ext = fileURL.pathExtension.lowercased()
        guard !["key", "pem", "p12", "pfx", "keystore"].contains(ext) else {
            throw NativeProductFailure.message("受保護的私鑰類檔案不可作為訂閱來源讀取。")
        }
        let data = try NativeDataFileIO.read(fileURL, maximumBytes: 16 * 1024 * 1024)
        return (data, [:], false)
    }

    private func subscriptionsStorageURL() -> URL? {
        guard let docID = workspace.activeDocument?.id ?? workspace.editor.snapshot?.revision.documentID else {
            return nil
        }
        return workspace.dataRoot.appendingPathComponent("tideway-subscriptions-\(docID.uuidString).json")
    }

    private func loadManagedSubscriptions() {
        guard let url = subscriptionsStorageURL(),
              FileManager.default.fileExists(atPath: url.path) else {
            managedSubscriptions = []
            return
        }
        do {
            let data = try NativeDataFileIO.read(url, maximumBytes: 4 * 1024 * 1024)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            managedSubscriptions = try decoder.decode([TidewayManagedSubscription].self, from: data)
        } catch {
            managedSubscriptions = []
        }
    }

    private func persistManagedSubscriptions() {
        guard let url = subscriptionsStorageURL() else { return }
        do {
            try FileManager.default.createDirectory(
                at: workspace.dataRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(managedSubscriptions)
            try data.write(to: url, options: .atomic)
        } catch {
            workspace.record("persist tideway subscriptions failed: \(error)")
        }
    }

    private func policyGroupFiltersStorageURL() -> URL? {
        guard let docID = workspace.activeDocument?.id ?? workspace.editor.snapshot?.revision.documentID else {
            return nil
        }
        return workspace.dataRoot.appendingPathComponent("tideway-group-filters-\(docID.uuidString).json")
    }

    private func loadPolicyGroupFilterRules() {
        guard let url = policyGroupFiltersStorageURL(),
              FileManager.default.fileExists(atPath: url.path) else {
            policyGroupFilterRules = [:]
            return
        }
        do {
            let data = try NativeDataFileIO.read(url, maximumBytes: 4 * 1024 * 1024)
            let list = try JSONDecoder().decode([TidewayPolicyGroupFilterRule].self, from: data)
            policyGroupFilterRules = Dictionary(uniqueKeysWithValues: list.map { ($0.groupTag, $0) })
        } catch {
            policyGroupFilterRules = [:]
        }
    }

    private func persistPolicyGroupFilterRules() {
        guard let url = policyGroupFiltersStorageURL() else { return }
        do {
            try FileManager.default.createDirectory(
                at: workspace.dataRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let list = policyGroupFilterRules.values.sorted { $0.groupTag < $1.groupTag }
            let data = try encoder.encode(list)
            try data.write(to: url, options: .atomic)
        } catch {
            workspace.record("persist tideway policy group filters failed: \(error)")
        }
    }

    // MARK: - Profile Import / Export & Switching

    func switchProfile(_ document: NativeAppDocument) {
        workspace.switchDocument(document)
    }

    @discardableResult
    func switchProfile(
        _ document: NativeAppDocument,
        applyIfRunning: Bool,
        automated: Bool = false
    ) async -> Bool {
        if workspace.activeDocument?.id == document.id && workspace.editor.snapshot != nil {
            return true
        }
        if automated {
            guard !workspace.busy, !isSyncing, !workspace.hasUnsavedState else {
                return false
            }
        }
        let wasRunning = isEngineRunning
        let switched = await workspace.switchDocumentAndAwait(document, automated: automated)
        guard switched else { return false }
        if applyIfRunning && wasRunning {
            return await syncAndReload(autoStartIfNeeded: false, applyToRunningCore: true)
        }
        return true
    }

    func currentTerminalProxyCommand() -> String? {
        let bytes: Data?
        if workspace.overlays.state.enabled,
           let manifest = workspace.activeManifest,
           let composed = try? workspace.overlays.configuration(manifest: manifest).bytes {
            bytes = composed
        } else {
            bytes = workspace.editor.snapshot?.source.bytes
        }
        guard let bytes else { return nil }
        return TidewayTerminalProxyCommandBuilder.buildCommand(fromConfigData: bytes)
    }

    @discardableResult
    func copyTerminalProxyCommandToPasteboard() -> Bool {
        guard let command = currentTerminalProxyCommand() else {
            bannerMessage = "目前設定檔沒有本機 mixed / http / socks 入站埠，無法產生終端機代理指令。"
            return false
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        workspace.record("terminal proxy command copied to pasteboard")
        return true
    }

    func pauseTUNByNetworkAwareness() async {
        watchdog.setNetworkAwarenessTUNPaused(true)
        guard projection.networkDNS.enhancedTUNEnabled else { return }
        let wasRunning = isEngineRunning
        _ = await setEnhancedTUN(false, confirmedOverride: true, applyToRunningCore: wasRunning)
    }

    func resumeTUNByNetworkAwareness() async {
        watchdog.setNetworkAwarenessTUNPaused(false)
        let wasRunning = isEngineRunning
        if !projection.networkDNS.enhancedTUNEnabled {
            _ = await setEnhancedTUN(true, applyToRunningCore: wasRunning)
        }
        if watchdog.shouldKeepTUNRunning && !isEngineRunning {
            _ = await ensurePureTUNConfigurationAndStart()
        }
    }

    func createNewBlankProfile() {
        workspace.newDocument()
    }

    func importProfileFromPanel() async {
        guard let window = workspace.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "匯入設定檔"
        panel.message = "支援 sing-box JSON / JSONC 或 Tideway (.conf) 設定檔"
        var types: [UTType] = [.json, .plainText]
        if let confType = UTType(filenameExtension: "conf") { types.append(confType) }
        if let jsoncType = UTType(filenameExtension: "jsonc") { types.append(jsoncType) }
        panel.allowedContentTypes = types

        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window.attachedSheet ?? window) { result in
                continuation.resume(returning: result)
            }
        }
        guard response == .OK, let sourceURL = panel.url else { return }

        do {
            let imported = try await Task.detached(priority: .userInitiated) { () -> (bytes: Data, name: String, previewNotes: String?) in
                let rawBytes = try NativeDataFileIO.read(sourceURL, maximumBytes: 16 * 1024 * 1024)
                let ext = sourceURL.pathExtension.lowercased()
                let finalBytes: Data
                var previewNotes: String? = nil
                let name = sourceURL.deletingPathExtension().lastPathComponent

                if ext == "json" || ext == "jsonc" {
                    let jsonData = try JSONCDocument(rawBytes).jsonData()
                    guard (try JSONSerialization.jsonObject(with: jsonData)) is [String: Any] else {
                        throw NativeProductFailure.message("sing-box 設定檔根節點必須是 JSON 物件。")
                    }
                    finalBytes = rawBytes
                } else {
                    guard let text = String(data: rawBytes, encoding: .utf8) else {
                        throw NativeProductFailure.message("設定檔不是有效的 UTF-8 文字。")
                    }
                    let tidewayDoc = try TidewayDocument(text, source: sourceURL.path)
                    let converted = try TidewayImport.convert(tidewayDoc)
                    finalBytes = converted.bytes
                    if !converted.report.issues.isEmpty {
                        previewNotes = converted.report.issues.prefix(2).map(\.reason).joined(separator: "；")
                    }
                }
                return (finalBytes, name, previewNotes)
            }.value
            if let previewNotes = imported.previewNotes {
                bannerMessage = "已匯入並轉換 Tideway 設定檔（注意事項：\(previewNotes)）。"
            }

            try await workspace.createAndActivateDocument(
                bytes: imported.bytes,
                name: imported.name.isEmpty ? "匯入設定" : imported.name,
                origin: sourceURL.path,
                workDirectory: sourceURL.deletingLastPathComponent(),
                autoSaveScaffolding: true
            )
            refreshProjection()
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func exportProfileToPanel(
        asTidewayConf: Bool,
        compatibility: ConfigurationExport.SingBoxCompatibility = .native
    ) async {
        guard let snapshot = workspace.editor.snapshot, let window = workspace.window else {
            bannerMessage = "目前沒有可匯出的設定檔。"
            return
        }

        do {
            let profileBytes = snapshot.source.bytes
            let profileName = currentProfileName
            let exported = try await Task.detached(priority: .userInitiated) { () -> (bytes: Data?, issues: [String]) in
                let result: ConfigurationExportResult
                if asTidewayConf {
                    result = try ConfigurationExport.tideway(profileBytes, name: profileName)
                } else {
                    result = try ConfigurationExport.singBox(profileBytes, name: profileName, compatibility: compatibility)
                }
                return (result.bytes, result.report.issues.map(\.reason))
            }.value
            guard let bytes = exported.bytes else {
                let reasons = exported.issues.joined(separator: "；")
                throw NativeProductFailure.message(reasons.isEmpty ? "無法匯出目前設定檔。" : reasons)
            }

            let panel = NSSavePanel()
            let suffix: String
            if asTidewayConf {
                suffix = ".conf"
            } else if compatibility == .vanillaSingBox {
                suffix = "-singbox-compat.json"
            } else {
                suffix = ".json"
            }
            panel.nameFieldStringValue = currentProfileName + suffix
            panel.prompt = "匯出"
            if asTidewayConf {
                panel.message = "匯出為 Tideway .conf 格式"
            } else if compatibility == .vanillaSingBox {
                panel.message = "匯出為原版 sing-box 相容 JSON（主備容災自動降級為 urltest）"
            } else {
                panel.message = "匯出為原生 sing-box JSON（汐流與 Aether-sing-box 100% 互通）"
            }
            let response = await withCheckedContinuation { continuation in
                panel.beginSheetModal(for: window.attachedSheet ?? window) { value in
                    continuation.resume(returning: value)
                }
            }
            guard response == .OK, let destination = panel.url else { return }
            try bytes.write(to: destination, options: .atomic)
            bannerMessage = "設定檔已成功匯出至 \(destination.lastPathComponent)。"
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    // MARK: - One-Click Modules & Scripts Integration

    @discardableResult
    func importModuleOneClick(urlOrPath: String) async -> Bool {
        guard !isImportingRemoteAsset else { return false }
        let trimmed = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            bannerMessage = "請輸入模組 (.sgmodule) 網址或本地檔案路徑。"
            return false
        }

        isImportingRemoteAsset = true
        defer { isImportingRemoteAsset = false }
        bannerMessage = nil

        do {
            if workspace.modules.pendingInputs {
                workspace.modules.discardInputs()
            }
            workspace.modules.originChanged(trimmed)
            try await workspace.modules.fetchCandidate()
            try await workspace.modules.adopt()
            try await workspace.save()
            bannerMessage = "模組已匯入並保存；您可隨時在下方清單切換啟停。"
            return true
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
            return false
        }
    }

    func importModuleFromFilePanel() async {
        guard let window = workspace.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選取模組"
        panel.message = "選取本地 Tideway .sgmodule 模組檔"
        var types: [UTType] = [.plainText]
        if let modType = UTType(filenameExtension: "sgmodule") { types.append(modType) }
        panel.allowedContentTypes = types

        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window.attachedSheet ?? window) { result in
                continuation.resume(returning: result)
            }
        }
        guard response == .OK, let url = panel.url else { return }
        await importModuleOneClick(urlOrPath: url.path)
    }

    func acceptModuleDifferencesOneClick(_ id: UUID) async {
        do {
            if workspace.modules.pendingInputs {
                workspace.modules.discardInputs()
            }
            try await workspace.modules.acceptDifferences(id)
            if workspace.hasUnsavedState {
                try await workspace.save()
            }
            refreshProjection()
            bannerMessage = "已接受模組的原生相容差異，現在可以啟用此模組。"
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func toggleModuleOneClick(_ id: UUID, enabled: Bool) async {
        do {
            if workspace.modules.pendingInputs {
                workspace.modules.discardInputs()
            }
            var needsAcceptDifferences = false
            if enabled {
                await workspace.modules.refreshReports()
                if let record = workspace.modules.state.modules.first(where: { $0.id == id }) {
                    let analysis = workspace.modules.analysis(record)
                    guard !analysis.hasHardBlockers else {
                        let message = analysis.hardBlockers.joined(separator: "；")
                        throw NativeProductFailure.message(message.isEmpty ? "模組仍有結構阻擋，無法啟用。" : message)
                    }
                    needsAcceptDifferences = !record.nativeDifferencesAccepted
                }
            }
            do {
                try await workspace.modules.setEnabled(id, enabled, acceptDifferences: needsAcceptDifferences)
            } catch is NativeModuleOrderingConflictError {
                if enabled && !workspace.modules.state.nativeOrderingAccepted {
                    try await workspace.modules.setEnabled(id, true, acceptDifferences: needsAcceptDifferences, acceptOrdering: true)
                } else {
                    throw NativeModuleOrderingConflictError.conflict
                }
            }
            await syncAndReload(applyToRunningCore: false)
            if enabled,
               workspace.modules.state.modules.first(where: { $0.id == id })?.enabled == true {
                try await activateValidLinkedScripts(for: id)
            }
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    func saveModuleParametersOneClick(_ id: UUID, parameters: [String: String]) async {
        do {
            if workspace.modules.pendingInputs {
                workspace.modules.discardInputs()
            }
            guard workspace.modules.select(id) else {
                throw NativeProductFailure.message(workspace.modules.failure ?? "無法選取目標模組。")
            }
            let previousRecord = workspace.modules.state.modules.first(where: { $0.id == id })
            let wasEnabled = previousRecord?.enabled == true
            let hadAcceptedDifferences = previousRecord?.nativeDifferencesAccepted == true
            let previouslyActivatedNames = Set(
                workspace.modules.linkedScripts(id)
                    .filter { $0.activation != nil }
                    .compactMap(\.moduleScriptName)
            )
            for (key, value) in parameters {
                workspace.modules.parameterChanged(key, value)
            }
            try await workspace.modules.previewParameters()
            try await workspace.modules.adopt()
            await workspace.modules.refreshReports()
            var needsAcceptDifferences = false
            if let updated = workspace.modules.state.modules.first(where: { $0.id == id }) {
                let analysis = workspace.modules.analysis(updated)
                needsAcceptDifferences = (hadAcceptedDifferences || wasEnabled) && !analysis.hasHardBlockers && !updated.nativeDifferencesAccepted
                if !wasEnabled && needsAcceptDifferences {
                    try await workspace.modules.acceptDifferences(id)
                }
            }
            if wasEnabled {
                do {
                    try await workspace.modules.setEnabled(id, true, acceptDifferences: needsAcceptDifferences)
                } catch is NativeModuleOrderingConflictError {
                    if !workspace.modules.state.nativeOrderingAccepted {
                        try await workspace.modules.setEnabled(id, true, acceptDifferences: needsAcceptDifferences, acceptOrdering: true)
                    } else {
                        throw NativeModuleOrderingConflictError.conflict
                    }
                }
            }
            await syncAndReload(applyToRunningCore: false)
            if wasEnabled,
               workspace.modules.state.modules.first(where: { $0.id == id })?.enabled == true,
               !previouslyActivatedNames.isEmpty {
                try await activateValidLinkedScripts(for: id, onlyScriptNames: previouslyActivatedNames)
            }
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    private func activateValidLinkedScripts(for moduleID: UUID, onlyScriptNames: Set<String>? = nil) async throws {
        if let onlyScriptNames, onlyScriptNames.isEmpty { return }
        let linked = workspace.modules.linkedScripts(moduleID).filter { script in
            if let onlyScriptNames, !onlyScriptNames.contains(script.moduleScriptName ?? "") {
                return false
            }
            return workspace.modules.canEnableLinkedCurrent(script)
        }
        guard !linked.isEmpty else { return }
        let runningDescriptor = workspace.runtime.receipt.flatMap {
            workspace.runtime.resolvedEffectiveDescriptor(for: $0)
        } ?? workspace.runtime.lastEffectiveDescriptor
        let canEnableOnline = isEngineRunning
            && NativeAppRuntime.available
            && workspace.runtime.failure == nil
            && !workspace.scripts.hasUnsubmitted
            && !needsCoreSyncBeforeScriptEnable(runningDescriptor: runningDescriptor)
        if canEnableOnline {
            let previousSelection = workspace.scripts.selectedID
            defer {
                if let previousSelection, previousSelection != workspace.scripts.selectedID {
                    try? workspace.scripts.selectSource(previousSelection)
                }
            }
            for script in linked {
                if workspace.scripts.selectedID != script.id {
                    try workspace.scripts.selectSource(script.id)
                }
                try await workspace.scripts.enable()
            }
            try await workspace.save()
        } else {
            try workspace.scripts.activateLinkedModuleScripts(moduleID: moduleID, onlyScriptNames: onlyScriptNames)
            try await workspace.save()
        }
    }

    nonisolated static func directOutboundTag(in configBytes: Data) -> String? {
        guard let jsonData = try? JSONCDocument(configBytes).jsonData(),
              let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let outbounds = object["outbounds"] as? [[String: Any]] else {
            return nil
        }
        for outbound in outbounds {
            if (outbound["type"] as? String) == "direct",
               let tag = outbound["tag"] as? String,
               !tag.isEmpty {
                return tag
            }
        }
        return nil
    }

    func enableDirectScriptBrokerOneClick() async {
        let sourceDirectTag: String? = workspace.editor.snapshot.flatMap { Self.directOutboundTag(in: $0.source.bytes) }
        await applyScriptBrokerRoute(policy: "DIRECT", outbound: sourceDirectTag ?? "DIRECT")
    }

    func applyScriptBrokerRoute(policy: String, outbound: String) async {
        guard !isSyncing else { return }
        bannerMessage = nil

        let cleanPolicy = policy.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOutbound = outbound.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPolicy.isEmpty, !cleanOutbound.isEmpty else {
            bannerMessage = "請選擇有效的腳本連線策略與出站名稱。"
            return
        }

        do {
            if workspace.overlays.pending != nil, workspace.overlays.valueEditor == nil {
                workspace.overlays.cancelPreview()
            }
            if workspace.scriptBroker.hasUnsubmitted {
                workspace.scriptBroker.discard()
            }
            let hadSavedLayer = workspace.scriptBroker.selectedLayer != nil
            try await workspace.scriptBroker.reload()
            let resolvedOutbound: String?
            if workspace.scriptBroker.choices.contains(cleanOutbound) {
                resolvedOutbound = cleanOutbound
            } else if cleanPolicy == "DIRECT",
                      let directTag = workspace.editor.snapshot.flatMap({ Self.directOutboundTag(in: $0.source.bytes) }),
                      workspace.scriptBroker.choices.contains(directTag) {
                resolvedOutbound = directTag
            } else {
                resolvedOutbound = nil
            }
            guard let targetOutbound = resolvedOutbound else {
                workspace.scriptBroker.discard()
                bannerMessage = "目前設定檔找不到出站「\(cleanOutbound)」，請先建立對應出站後再套用。"
                return
            }
            workspace.scriptBroker.useBroker = true
            if hadSavedLayer {
                if let idx = workspace.scriptBroker.routes.firstIndex(where: { $0.policy == cleanPolicy }) {
                    workspace.scriptBroker.routes[idx].outbound = targetOutbound
                } else {
                    workspace.scriptBroker.routes.append(.init(policy: cleanPolicy, outbound: targetOutbound))
                }
            } else {
                workspace.scriptBroker.routes = [.init(policy: cleanPolicy, outbound: targetOutbound)]
            }
            if workspace.scriptBroker.port.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try workspace.scriptBroker.suggestPort()
            }
            try await workspace.scriptBroker.prepare()
            try workspace.scriptBroker.selectPrepared()
            let port = workspace.scriptBroker.port
            let ok = await syncAndReload(applyToRunningCore: false)
            if ok && bannerMessage == nil {
                if isEngineRunning {
                    bannerMessage = "已設定腳本 $httpClient「\(cleanPolicy) → \(targetOutbound)」（埠 \(port)）；請至概覽頁點擊「熱重載」使運行核心生效。"
                } else {
                    bannerMessage = "已啟用腳本 $httpClient「\(cleanPolicy) → \(targetOutbound)」（埠 \(port)）。"
                }
            }
        } catch {
            workspace.scriptBroker.discard()
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }

    nonisolated static func sanitizeDiagnosticLogLine(
        _ rawLine: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        var scrubbed = rawLine.replacingOccurrences(of: homeDirectory, with: "~")
        scrubbed = scrubbed.replacingOccurrences(
            of: #"(?i)([a-z][a-z0-9+.-]*://[^\s:/@]+):[^\s@]+@"#,
            with: "$1:<redacted>@",
            options: .regularExpression
        )
        scrubbed = scrubbed.replacingOccurrences(
            of: #"(?i)\"(password|token|secret|uuid|private_key|auth|auth_str|access_token|refresh_token)\"\s*:\s*\"(?:\\.|[^\"\\])*\""#,
            with: "\"$1\":\"<redacted>\"",
            options: .regularExpression
        )
        scrubbed = scrubbed.replacingOccurrences(
            of: #"(?i)(authorization\s*:\s*bearer\s+)[^\s,;\"']+"#,
            with: "$1<redacted>",
            options: .regularExpression
        )
        scrubbed = scrubbed.replacingOccurrences(
            of: #"(?i)(password|token|secret|key|auth|uuid|private_key)=[^\s,&\"'}\]\\]+"#,
            with: "$1=<redacted>",
            options: .regularExpression
        )
        return scrubbed
    }

    @discardableResult
    func copySanitizedDiagnosticsToPasteboard() -> String {
        let formatter = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("=== Tideway Sanitized Diagnostics ===")
        lines.append("Timestamp: \(formatter.string(from: Date()))")
        lines.append("Profile: \(currentProfileName)")
        lines.append("EngineRunning: \(isEngineRunning)")
        if let receipt = workspace.runtime.receipt {
            lines.append("RuntimeStage: \(receipt.stage)")
            if let tun = receipt.tun {
                lines.append("TUNActive: \(tun.isActiveAndHealthy)")
            }
        }
        lines.append("Mode: \(outboundMode), Nodes: \(projection.nodes.count), Groups: \(projection.policyGroups.count), Rules: \(projection.rules.count), RuleSets: \(projection.ruleSets.count)")

        let logbookRecords = workspace.logbook.records.suffix(30)
        if !logbookRecords.isEmpty {
            lines.append("")
            lines.append("-- Redacted Logbook Records (\(logbookRecords.count)) --")
            for record in logbookRecords {
                let ts = formatter.string(from: Date(timeIntervalSince1970: Double(record.timeMilliseconds) / 1000.0))
                lines.append("[\(ts)] \(record.source.rawValue)/\(record.action.rawValue) -> \(record.outcome.rawValue)")
            }
        }

        let obsLogs = workspace.runtime.observation.logs.suffix(60)
        if !obsLogs.isEmpty {
            lines.append("")
            lines.append("-- Sanitized Core Logs (\(obsLogs.count)) --")
            let homeDir = NSHomeDirectory()
            for rawLine in obsLogs {
                lines.append(Self.sanitizeDiagnosticLogLine(rawLine, homeDirectory: homeDir))
            }
        }

        let summary = lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
        return summary
    }

    @discardableResult
    func importScriptOneClick(
        name: String,
        type: String,
        cronexp: String,
        eventName: String,
        urlOrPath: String
    ) async -> Bool {
        guard !isImportingRemoteAsset else { return false }
        let trimmedSource = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty else {
            bannerMessage = "請輸入腳本網址或本地 .js 檔案路徑。"
            return false
        }

        isImportingRemoteAsset = true
        defer { isImportingRemoteAsset = false }
        bannerMessage = nil

        do {
            if workspace.scripts.candidate != nil || workspace.scripts.hasEditedSource {
                workspace.scripts.candidate = nil
                try? workspace.scripts.discardEditorChanges()
            }
            try workspace.scripts.beginNewSource()
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            workspace.scripts.name = cleanName.isEmpty ? "新腳本" : cleanName
            try workspace.scripts.setTriggerType(type)
            if type == "cron" {
                workspace.scripts.cronexp = cronexp.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if type == "event" {
                workspace.scripts.eventName = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            workspace.scripts.location = trimmedSource
            try await workspace.scripts.fetch()
            try await workspace.scripts.syntaxCheck()
            try workspace.scripts.adopt()
            try await workspace.save()
            bannerMessage = "腳本已通過語法檢查並匯入保存。"
            return true
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
            return false
        }
    }

    func importScriptFromFilePanel(name: String, type: String, cronexp: String, eventName: String) async {
        guard let window = workspace.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選取腳本"
        panel.message = "選取本地 JavaScript (.js) 腳本檔"
        var types: [UTType] = [.plainText]
        if let jsType = UTType(filenameExtension: "js") { types.append(jsType) }
        panel.allowedContentTypes = types

        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window.attachedSheet ?? window) { result in
                continuation.resume(returning: result)
            }
        }
        guard response == .OK, let url = panel.url else { return }
        let fallbackName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? url.deletingPathExtension().lastPathComponent
            : name
        await importScriptOneClick(
            name: fallbackName,
            type: type,
            cronexp: cronexp,
            eventName: eventName,
            urlOrPath: url.path
        )
    }

    func needsCoreSyncBeforeScriptEnable(runningDescriptor: NativeSnapshotDescriptor?) -> Bool {
        if workspace.hasUnsavedState { return true }
        guard let snapshot = workspace.editor.snapshot, let descriptor = runningDescriptor else { return true }
        guard descriptor.revision.documentID == snapshot.revision.documentID,
              descriptor.sourceDigest == snapshot.source.digest.hex else {
            return true
        }
        let layers = workspace.overlays.state
        if layers.enabled {
            guard let confirmation = layers.confirmation,
                  let proof = descriptor.composedProof,
                  proof.confirmation == confirmation,
                  confirmation.sourceDigest == snapshot.source.digest.hex,
                  (try? confirmation.definitionsDigest == layers.definitionsDigest) == true else {
                return true
            }
        } else if descriptor.representation != "original-jsonc" || descriptor.coreDigest != snapshot.source.digest.hex {
            return true
        }
        return false
    }

    func toggleScriptOneClick(_ id: UUID, enabled: Bool) async {
        bannerMessage = nil
        do {
            if workspace.scripts.candidate != nil || workspace.scripts.hasEditedSource {
                workspace.scripts.candidate = nil
                try? workspace.scripts.discardEditorChanges()
            }
            if workspace.scripts.selectedID != id {
                try workspace.scripts.selectSource(id)
            }
            if enabled {
                if !isEngineRunning {
                    if let record = workspace.scripts.selected,
                       let moduleID = record.moduleID,
                       let scriptName = record.moduleScriptName,
                       workspace.modules.canEnableLinkedCurrent(record) {
                        try workspace.scripts.activateLinkedModuleScripts(moduleID: moduleID, onlyScriptNames: [scriptName])
                        try await workspace.save()
                        bannerMessage = "已預先啟用模組腳本；啟動代理核心後將自動載入執行。"
                    } else {
                        bannerMessage = "代理核心尚未啟動；請先啟動代理核心後，再啟用腳本執行。"
                    }
                    return
                }
                await workspace.runtime.refresh()
                let runningDescriptor = workspace.runtime.receipt.flatMap {
                    workspace.runtime.resolvedEffectiveDescriptor(for: $0)
                } ?? workspace.runtime.lastEffectiveDescriptor
                if needsCoreSyncBeforeScriptEnable(runningDescriptor: runningDescriptor) {
                    if let record = workspace.scripts.selected,
                       let moduleID = record.moduleID,
                       let scriptName = record.moduleScriptName,
                       workspace.modules.canEnableLinkedCurrent(record) {
                        try workspace.scripts.activateLinkedModuleScripts(moduleID: moduleID, onlyScriptNames: [scriptName])
                        try await workspace.save()
                        bannerMessage = "已記錄腳本啟用選擇；請至概覽頁點擊「熱重載」使全部配置與腳本一併生效。"
                    } else if hasPendingConfigChanges {
                        bannerMessage = "目前有尚未生效的配置改動；請先至概覽頁點擊「熱重載」後再啟用腳本。"
                    } else {
                        bannerMessage = "目前運行中的核心與磁碟配置摘要略有差異；請先至概覽頁點擊「熱重載」同步核心後再啟用腳本。"
                    }
                    return
                }
                try await workspace.scripts.enable()
            } else {
                try await workspace.scripts.disable()
            }
            try await workspace.save()
        } catch {
            bannerMessage = NativeProductEnvironment.displayError(error)
        }
    }
}
