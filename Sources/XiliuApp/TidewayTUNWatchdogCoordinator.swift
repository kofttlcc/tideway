import AppKit
import Combine
import Foundation
import Network
import XiliuCore
import XiliuNativeTransport

@MainActor
final class TidewayTUNWatchdogCoordinator: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayTUNWatchdogCoordinator(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    enum WatchdogPhase: Equatable, Sendable {
        case standby
        case healthy
        case waitingForNetwork
        case checking
        case repairing
        case restarting
        case degraded(String)

        var displayTitle: String {
            switch self {
            case .standby:
                return "待命"
            case .healthy:
                return "守護正常"
            case .waitingForNetwork:
                return "等待實體網路"
            case .checking:
                return "健康檢查中"
            case .repairing:
                return "原地修復中"
            case .restarting:
                return "重建 TUN 中"
            case .degraded(let reason):
                return "異常：\(reason)"
            }
        }

        var shortBadgeTitle: String {
            switch self {
            case .standby: return "待命"
            case .healthy: return "正常"
            case .waitingForNetwork: return "等待網路"
            case .checking: return "檢查中"
            case .repairing: return "修復中"
            case .restarting: return "重建中"
            case .degraded: return "異常"
            }
        }

        var isDegraded: Bool {
            if case .degraded = self { return true }
            return false
        }

        var isRecovering: Bool {
            switch self {
            case .repairing, .restarting:
                return true
            default:
                return false
            }
        }
    }

    enum AuditTrigger: String, Equatable, Sendable {
        case periodic
        case wake
        case networkOnline
        case channelDisconnected
        case manual
        case launch
    }

    enum WakeDataPlaneProbeResult: Equatable, Sendable {
        case healthy
        case physicalNetworkOfflineOrCaptive
        case forwardingStalled(String)
    }

    struct Environment {
        var now: @MainActor () -> Date
        var isRuntimeAvailable: @MainActor () -> Bool
        var isManagementReady: @MainActor () -> Bool
        var managementBlockedCode: @MainActor () -> String?
        var isBusyOrUnsaved: @MainActor () -> Bool
        var isEngineRunning: @MainActor () -> Bool
        var isObservationLive: @MainActor () -> Bool
        var reconnectObservation: @MainActor () async -> Void
        var queryHealth: @MainActor () async throws -> NativeTUNHealthReport
        var repairInPlace: @MainActor () async throws -> NativeTUNHealthReport
        var notifyWakeToCore: @MainActor () async -> Void
        var ensurePureTUNAndStart: @MainActor () async -> Bool
        var rebuildTUN: @MainActor () async -> Bool
        var runWakeDataPlaneProbe: @MainActor () async -> WakeDataPlaneProbeResult
        var deliverNotification: @MainActor (NativeProductNotificationPayload) -> Void
        var onPureTUNEnforced: @MainActor () -> Void
        var refreshManagementReady: (@MainActor () async -> Bool)? = nil
        var lastFailureDetail: (@MainActor () -> String?)? = nil
        var queryHealthWithOptions: (@MainActor (_ forcePFCheck: Bool) async throws -> NativeTUNHealthReport)? = nil
    }

    static let backoffScheduleSeconds: [TimeInterval] = [3, 8, 20, 45, 120]
    static let wakeRebuildCooldownSeconds: TimeInterval = 60
    static let notificationCooldownSeconds: TimeInterval = 600
    static let wakeNetworkDebounceSeconds: TimeInterval = 2.0
    static let pathChangeDebounceSeconds: TimeInterval = 1.5
    nonisolated static let wakeProbeTimeoutSeconds: TimeInterval = 4.0
    nonisolated static let wakeProbeSafetyCeilingSeconds: TimeInterval = 10.0

    private final class MonitorLifecycleBox: @unchecked Sendable {
        private let lock = NSLock()
        private var periodicTask: Task<Void, Never>?
        private var periodicIntervalSeconds: Int?
        private var debounceTask: Task<Void, Never>?
        private var debounceToken: UUID?
        private var pathMonitor: NWPathMonitor?
        private var workspaceObservers: [NSObjectProtocol] = []

        var hasDebounceTask: Bool {
            lock.withLock { debounceTask != nil }
        }

        func ensurePeriodicTask(intervalSeconds: Int, makeTask: () -> Task<Void, Never>) {
            let needsReplace = lock.withLock { () -> Bool in
                guard let existing = periodicTask, !existing.isCancelled else { return true }
                return periodicIntervalSeconds != intervalSeconds
            }
            guard needsReplace else { return }
            let nextTask = makeTask()
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = periodicTask
                periodicTask = nextTask
                periodicIntervalSeconds = intervalSeconds
                return prev
            }
            old?.cancel()
        }

        func stopPeriodicTask() {
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = periodicTask
                periodicTask = nil
                periodicIntervalSeconds = nil
                return prev
            }
            old?.cancel()
        }

        func setDebounceTask(_ task: Task<Void, Never>?, token: UUID? = nil) {
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = debounceTask
                debounceTask = task
                debounceToken = task == nil ? nil : token
                return prev
            }
            old?.cancel()
        }

        func clearDebounceTaskIfMatching(_ token: UUID) {
            lock.withLock {
                if debounceToken == token {
                    debounceTask = nil
                    debounceToken = nil
                }
            }
        }

        func setPathMonitor(_ monitor: NWPathMonitor?) {
            let old = lock.withLock { () -> NWPathMonitor? in
                let prev = pathMonitor
                pathMonitor = monitor
                return prev
            }
            old?.cancel()
        }

        func setWorkspaceObservers(_ observers: [NSObjectProtocol]) {
            let old = lock.withLock { () -> [NSObjectProtocol] in
                let prev = workspaceObservers
                workspaceObservers = observers
                return prev
            }
            for observer in old {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
        }

        func stopAll() {
            stopPeriodicTask()
            setDebounceTask(nil)
            setPathMonitor(nil)
            setWorkspaceObservers([])
        }
    }

    let store: TidewayGuardianStore
    let launchAgentManager: TidewayLaunchAgentManager
    private let allowUninstalledLaunchAgentOverride: Bool
    private let environment: Environment
    private let lifecycle = MonitorLifecycleBox()

    @Published var preferences: TidewayGuardianPreferences
    @Published private(set) var phase: WatchdogPhase = .standby
    @Published private(set) var latestHealth: NativeTUNHealthReport?
    @Published private(set) var consecutiveFailures: Int = 0
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var lastRecoveredAt: Date?
    @Published private(set) var wakeRecoveryCount: Int = 0
    @Published private(set) var isPhysicalNetworkAvailable: Bool = true
    @Published private(set) var recentEvents: [TidewayWatchdogEvent]
    @Published private(set) var launchAgentError: String?
    @Published private(set) var lastLaunchAgentStatus: TidewayLaunchAgentStatus?
    @Published private(set) var isTUNPausedByNetworkAwareness: Bool = false

    private(set) var manualStopRecorded: Bool = false
    private(set) var engineEverStartedInSession: Bool = false
    private(set) var pendingAutoStartOnNetworkReady: Bool = false
    private(set) var isSystemAsleep: Bool = false
    private(set) var wakeVerificationPending: Bool = false
    private(set) var wakeRebuildPerformedInCurrentCycle: Bool = false
    private(set) var lastWakeRebuildAt: Date?
    private(set) var nextRetryAllowedAt: Date?
    private(set) var scheduledLaunchRetryCount: Int = 0
    private(set) var lastScheduledDebouncedAudit: (delaySeconds: TimeInterval, trigger: AuditTrigger)?

    var hasScheduledDebouncedAudit: Bool {
        lifecycle.hasDebounceTask
    }

    private var lastNotificationSentAtByCode: [String: Date] = [:]
    private var lastPrimaryInterfaceName: String?
    private var auditInProgress: Bool = false
    private var pendingManualAuditRequested: Bool = false
    private var pendingFollowUpTrigger: AuditTrigger?
    private var suspensionGeneration: UInt64 = 0
    private var wakeCycleID: UInt64 = 0
    private var terminated: Bool = false
    private var systemMonitorsInstalled: Bool = false

    var shouldKeepTUNRunning: Bool {
        guard !isTUNPausedByNetworkAwareness else { return false }
        return preferences.alwaysOnProxy
            || pendingAutoStartOnNetworkReady
            || ((engineEverStartedInSession || environment.isEngineRunning()) && !manualStopRecorded)
    }

    func setNetworkAwarenessTUNPaused(_ paused: Bool) {
        guard isTUNPausedByNetworkAwareness != paused else { return }
        isTUNPausedByNetworkAwareness = paused
        if paused {
            suspensionGeneration &+= 1
            pendingFollowUpTrigger = nil
            pendingAutoStartOnNetworkReady = false
            lifecycle.setDebounceTask(nil)
            if !phase.isDegraded {
                phase = .standby
            }
            recordEvent(
                kind: "networkAwarenessPausedTUN",
                severity: .info,
                summary: "依網路環境感知規則暫停增強模式 (TUN)"
            )
        } else {
            recordEvent(
                kind: "networkAwarenessResumedTUN",
                severity: .info,
                summary: "網路環境感知規則已解除 TUN 暫停"
            )
        }
        reconcilePeriodicLoop()
    }

    var keepsWorkspaceAliveWhenWindowCloses: Bool {
        preferences.alwaysOnProxy
            || (preferences.effectiveWatchdogEnabled && environment.isEngineRunning())
            || environment.isEngineRunning()
    }

    static func backoffDelay(forConsecutiveFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let index = min(failures - 1, backoffScheduleSeconds.count - 1)
        return backoffScheduleSeconds[index]
    }

    convenience init(coordinator: TidewayConfigCoordinator) {
        let store = TidewayGuardianStore(dataRoot: coordinator.workspace.dataRoot)
        let manager = TidewayLaunchAgentManager()
        let env = Self.makeLiveEnvironment(coordinator: coordinator)
        self.init(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: false,
            installSystemMonitors: true,
            environment: env
        )
    }

    init(
        store: TidewayGuardianStore,
        launchAgentManager: TidewayLaunchAgentManager,
        allowUninstalledLaunchAgentOverride: Bool = false,
        installSystemMonitors: Bool = false,
        environment: Environment
    ) {
        self.store = store
        self.launchAgentManager = launchAgentManager
        self.allowUninstalledLaunchAgentOverride = allowUninstalledLaunchAgentOverride
        self.environment = environment
        self.preferences = store.loadPreferences()
        self.recentEvents = store.loadEvents()
        self.lastLaunchAgentStatus = launchAgentManager.currentStatus()
        if installSystemMonitors {
            setupSystemMonitors()
        }
    }

    deinit {
        lifecycle.stopAll()
    }

    // MARK: - Live Environment Wiring

    private static func makeLiveEnvironment(coordinator: TidewayConfigCoordinator) -> Environment {
        Environment(
            now: { Date() },
            isRuntimeAvailable: { NativeAppRuntime.available },
            isManagementReady: { [weak coordinator] in
                guard let coordinator else { return false }
                return coordinator.workspace.runtime.tunInstallation.managementReady
            },
            managementBlockedCode: { [weak coordinator] in
                guard let coordinator else { return "localNotInstalled" }
                let installation = coordinator.workspace.runtime.tunInstallation
                if installation.localMode {
                    if installation.localServiceDisabled {
                        return "localServiceDisabled"
                    }
                    let runningContents = Bundle.main.bundleURL.appendingPathComponent("Contents").path
                    if runningContents == NativeLocalInstallation.contents.path {
                        return "localVerificationFailed"
                    }
                    return "localNotInstalled"
                }
                return "localNotInstalled"
            },
            isBusyOrUnsaved: { [weak coordinator] in
                guard let coordinator else { return true }
                return coordinator.isCheckingOrApplying
                    || coordinator.workspace.busy
                    || coordinator.workspace.hasUnsavedState
                    || coordinator.workspace.editor.hasUnpreviewedInputs
                    || coordinator.workspace.editor.pendingPreview != nil
            },
            isEngineRunning: { [weak coordinator] in
                coordinator?.isEngineRunning ?? false
            },
            isObservationLive: { [weak coordinator] in
                coordinator?.workspace.runtime.observation.live ?? false
            },
            reconnectObservation: { [weak coordinator] in
                await coordinator?.workspace.runtime.reconnectObservationIfNeeded()
            },
            queryHealth: { [weak coordinator] in
                guard let coordinator else {
                    throw NativeRuntimeFailure("unavailable", "協調器不可用")
                }
                let receipt = try await coordinator.workspace.runtime.tunHealth()
                return Self.extractHealthReport(from: receipt)
            },
            repairInPlace: { [weak coordinator] in
                guard let coordinator else {
                    throw NativeRuntimeFailure("unavailable", "協調器不可用")
                }
                let receipt = try await coordinator.workspace.runtime.tunRepair()
                return Self.extractHealthReport(from: receipt)
            },
            notifyWakeToCore: { [weak coordinator] in
                guard let coordinator, NativeAppRuntime.available else { return }
                _ = try? await coordinator.workspace.runtime.notifyWake()
            },
            ensurePureTUNAndStart: { [weak coordinator] in
                guard let coordinator else { return false }
                return await coordinator.ensurePureTUNConfigurationAndStart()
            },
            rebuildTUN: { [weak coordinator] in
                guard let coordinator else { return false }
                return await coordinator.rebuildPureTUNFromScratch()
            },
            runWakeDataPlaneProbe: { [weak coordinator] in
                guard let coordinator else { return .healthy }
                return await Self.executeLiveWakeDataPlaneProbe(coordinator: coordinator)
            },
            deliverNotification: { payload in
                NativeProductNotificationBridge.shared.deliver([payload])
            },
            onPureTUNEnforced: { [weak coordinator] in
                guard let coordinator else { return }
                if coordinator.projection.networkDNS.systemProxyEnabled {
                    Task { @MainActor [weak coordinator] in
                        await coordinator?.setSystemProxy(false)
                    }
                }
            },
            refreshManagementReady: { [weak coordinator] in
                guard let coordinator else { return false }
                return await coordinator.workspace.runtime.tunInstallation.verifyManagementReadyForWatchdog()
            },
            lastFailureDetail: { [weak coordinator] in
                guard let coordinator else { return nil }
                return coordinator.bannerMessage
                    ?? coordinator.workspace.runtime.failure
                    ?? coordinator.workspace.runtime.tunInstallation.failure
            },
            queryHealthWithOptions: { [weak coordinator] forcePF in
                guard let coordinator else {
                    throw NativeRuntimeFailure("unavailable", "協調器不可用")
                }
                let receipt = try await coordinator.workspace.runtime.tunHealth(forcePFCheck: forcePF)
                return Self.extractHealthReport(from: receipt)
            }
        )
    }

    private static func extractHealthReport(from receipt: NativeRuntimeReceipt) -> NativeTUNHealthReport {
        if let health = receipt.tun?.health {
            return health
        }
        let workerAlive = (receipt.worker?.alive ?? receipt.currentWorker?.alive) == true
        let tunActive = receipt.tun?.isActiveAndHealthy == true
        let detail = receipt.message ?? receipt.code ?? receipt.tun?.stage
        let code = receipt.code
        return NativeTUNHealthReport(
            helperReachable: receipt.successful && receipt.tun != nil,
            leaseActive: tunActive,
            workerAlive: workerAlive,
            utunFDOwned: tunActive,
            utunInterfaceUp: tunActive,
            utunAddressMatched: tunActive,
            routesIntact: tunActive,
            dnsIntact: tunActive,
            pfAnchorIntact: tunActive,
            networkScopeChanged: false,
            otherVPNConflict: code == "otherVPNConflict",
            detail: detail
        )
    }

    enum WakeProbeRaceOutcome: Equatable, Sendable {
        case completed([NativeNodeConnectivityResult])
        case failed(String)
        case timedOut
        case cancelled
    }

    private final class WakeProbeResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<WakeProbeRaceOutcome, Never>?
        private var pendingOutcome: WakeProbeRaceOutcome?
        private var resumed = false
        private var timerTask: Task<Void, Never>?

        func attach(continuation: CheckedContinuation<WakeProbeRaceOutcome, Never>) {
            let immediate = lock.withLock { () -> WakeProbeRaceOutcome? in
                if resumed {
                    return nil
                }
                if let pending = pendingOutcome {
                    pendingOutcome = nil
                    resumed = true
                    return pending
                }
                self.continuation = continuation
                return nil
            }
            if let immediate {
                continuation.resume(returning: immediate)
            }
        }

        func setTimerTask(_ task: Task<Void, Never>) {
            let shouldCancel = lock.withLock { () -> Bool in
                if resumed {
                    return true
                }
                timerTask = task
                return false
            }
            if shouldCancel {
                task.cancel()
            }
        }

        func resumeOnce(with outcome: WakeProbeRaceOutcome) {
            let (cont, timer) = lock.withLock { () -> (CheckedContinuation<WakeProbeRaceOutcome, Never>?, Task<Void, Never>?) in
                if resumed {
                    return (nil, nil)
                }
                let timer = timerTask
                timerTask = nil
                if let current = continuation {
                    continuation = nil
                    resumed = true
                    return (current, timer)
                }
                if pendingOutcome == nil {
                    pendingOutcome = outcome
                }
                return (nil, timer)
            }
            timer?.cancel()
            cont?.resume(returning: outcome)
        }
    }

    nonisolated static func awaitWakeProbe(
        _ task: Task<WakeProbeRaceOutcome, Never>,
        timeoutSeconds: TimeInterval
    ) async -> WakeProbeRaceOutcome {
        let gate = WakeProbeResumeGate()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.attach(continuation: continuation)
                let timerTask = Task {
                    let nanos = UInt64(max(0.1, timeoutSeconds) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanos)
                    guard !Task.isCancelled else { return }
                    task.cancel()
                    gate.resumeOnce(with: .timedOut)
                }
                gate.setTimerTask(timerTask)
                Task {
                    let outcome = await task.value
                    gate.resumeOnce(with: outcome)
                }
            }
        } onCancel: {
            task.cancel()
            gate.resumeOnce(with: .cancelled)
        }
    }

    nonisolated private static let nonProxyBuiltInPolicyTags: Set<String> = [
        "direct", "reject", "block", "dns", "dns-out"
    ]

    nonisolated static func isBuiltInNonProxyTag(_ tag: String) -> Bool {
        let normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || nonProxyBuiltInPolicyTags.contains(normalized)
    }

    nonisolated static func selectPrimaryPhysicalInterface(
        from interfaces: [(name: String, isLoopback: Bool)]
    ) -> String? {
        interfaces.first(where: { !$0.isLoopback && !$0.name.hasPrefix("utun") })?.name
    }

    nonisolated static func selectWakeProbeTags(
        directTag: String,
        liveSelectedTags: [String],
        configDefaultTags: [String]
    ) -> (directTag: String, activeProxyTag: String?) {
        let activeProxyTag = liveSelectedTags.first(where: {
            $0.caseInsensitiveCompare(directTag) != .orderedSame && !isBuiltInNonProxyTag($0)
        }) ?? configDefaultTags.first(where: {
            $0.caseInsensitiveCompare(directTag) != .orderedSame && !isBuiltInNonProxyTag($0)
        })
        return (directTag, activeProxyTag)
    }

    nonisolated static func evaluateWakeDataPlaneProbeResults(
        _ results: [NativeNodeConnectivityResult],
        directTag: String,
        activeProxyTag: String?
    ) -> WakeDataPlaneProbeResult {
        let proxyResult = activeProxyTag.flatMap { proxyTag in
            results.first(where: { $0.tag == proxyTag })
        }
        // If the active proxy outbound itself succeeds, the data plane is healthy even when
        // direct access to the test URL (e.g. gstatic/cloudflare) is blocked in the user's region.
        if let proxyResult, proxyResult.reachable {
            return .healthy
        }
        if let directResult = results.first(where: { $0.tag == directTag }), !directResult.reachable {
            return .physicalNetworkOfflineOrCaptive
        }
        if let activeProxyTag, let proxyResult, !proxyResult.reachable {
            if let errorCode = proxyResult.errorCode, ["notFound", "rejected"].contains(errorCode) {
                return .healthy
            }
            let err = proxyResult.errorMessage ?? proxyResult.errorCode ?? "活躍出站節點無回應"
            return .forwardingStalled("喚醒後直連正常但代理轉發無回應（\(activeProxyTag)：\(err)）")
        }
        return .healthy
    }

    private static func executeLiveWakeDataPlaneProbe(coordinator: TidewayConfigCoordinator) async -> WakeDataPlaneProbeResult {
        guard NativeAppRuntime.available else { return .healthy }
        let runtime = coordinator.workspace.runtime
        let testURL = coordinator.connectivitySettings.effectiveTestURL
        let directTag = coordinator.projection.availablePolicyTargets.first(where: {
            $0.caseInsensitiveCompare("direct") == .orderedSame
        }) ?? "direct"

        let selection = selectWakeProbeTags(
            directTag: directTag,
            liveSelectedTags: runtime.observation.groups.map(\.selected),
            configDefaultTags: coordinator.projection.policyGroups.compactMap(\.defaultMember)
        )
        let activeProxyTag = selection.activeProxyTag

        var tags = [directTag]
        if let activeProxyTag, activeProxyTag != directTag, !activeProxyTag.isEmpty {
            tags.append(activeProxyTag)
        }

        let probeTags = tags
        let innerTimeoutMs = Int(Self.wakeProbeTimeoutSeconds * 1000)
        let probeTask = Task { @MainActor () -> WakeProbeRaceOutcome in
            do {
                let results = try await runtime.testOutbounds(
                    tags: probeTags,
                    testURL: testURL,
                    timeoutMs: innerTimeoutMs
                )
                return .completed(results)
            } catch is CancellationError {
                return .cancelled
            } catch {
                return .failed(NativeProductEnvironment.displayError(error))
            }
        }
        // Outer ceiling strictly exceeds inner testOutbounds timeout so structured results return cleanly.
        let outcome = await Self.awaitWakeProbe(
            probeTask,
            timeoutSeconds: Self.wakeProbeSafetyCeilingSeconds
        )

        switch outcome {
        case .cancelled:
            return .physicalNetworkOfflineOrCaptive
        case .timedOut:
            return .forwardingStalled("喚醒後資料面探測逾時（\(Int(Self.wakeProbeSafetyCeilingSeconds)) 秒）")
        case .failed(let message):
            return .forwardingStalled("喚醒後資料面探測失敗：\(message)")
        case .completed(let results):
            return Self.evaluateWakeDataPlaneProbeResults(
                results,
                directTag: directTag,
                activeProxyTag: activeProxyTag
            )
        }
    }

    // MARK: - Public Preferences & Controls

    @discardableResult
    func setAutoStartAtLogin(_ enabled: Bool) -> Bool {
        var next = preferences
        next.autoStartAtLoginAndEnableTUN = enabled
        if !enabled && !next.alwaysOnProxy {
            pendingAutoStartOnNetworkReady = false
            lifecycle.setDebounceTask(nil)
        }
        return applyPreferencesUpdate(next, reason: enabled ? "啟用開機自啟動純 TUN" : "停用開機自啟動純 TUN")
    }

    @discardableResult
    func setAlwaysOnProxy(_ enabled: Bool) -> Bool {
        var next = preferences
        next.alwaysOnProxy = enabled
        if enabled {
            manualStopRecorded = false
        }
        let ok = applyPreferencesUpdate(next, reason: enabled ? "啟用始終開啟代理" : "停用始終開啟代理")
        if enabled && !environment.isEngineRunning() && environment.isRuntimeAvailable() && isPhysicalNetworkAvailable && !terminated {
            Task { @MainActor [weak self] in
                await self?.performAuditAndHeal(trigger: .launch)
            }
        }
        return ok
    }

    @discardableResult
    func setWatchdogEnabled(_ enabled: Bool) -> Bool {
        var next = preferences
        next.watchdogEnabled = enabled
        return applyPreferencesUpdate(next, reason: enabled ? "啟用代理狀態看門狗" : "停用代理狀態看門狗")
    }

    @discardableResult
    func setWatchdogIntervalSeconds(_ seconds: Int) -> Bool {
        var next = preferences
        next.watchdogIntervalSeconds = seconds
        return applyPreferencesUpdate(next, reason: "更新看門狗巡檢間隔為 \(next.watchdogIntervalSeconds) 秒")
    }

    private func applyPreferencesUpdate(_ next: TidewayGuardianPreferences, reason: String) -> Bool {
        preferences = next
        do {
            try store.savePreferences(next)
        } catch {
            recordEvent(kind: "preferencesSaveFailed", severity: .warning, summary: "保存守護偏好失敗", detail: error.localizedDescription)
        }

        if next.enforcesPureTUN {
            environment.onPureTUNEnforced()
        }

        var launchAgentSucceeded = true
        do {
            let status = try launchAgentManager.synchronize(
                preferences: next,
                allowUninstalledOverride: allowUninstalledLaunchAgentOverride
            )
            lastLaunchAgentStatus = status
            launchAgentError = nil
        } catch {
            launchAgentSucceeded = false
            launchAgentError = error.localizedDescription
            lastLaunchAgentStatus = launchAgentManager.currentStatus()
            recordEvent(
                kind: "launchAgentSyncFailed",
                severity: .warning,
                summary: "LaunchAgent 同步未完成",
                detail: error.localizedDescription
            )
        }

        recordEvent(kind: "preferencesUpdated", severity: .info, summary: reason)
        reconcilePeriodicLoop()
        if !preferences.effectiveWatchdogEnabled && !shouldKeepTUNRunning {
            phase = .standby
        }
        return launchAgentSucceeded
    }

    func handleAppDidFinishLaunching(launchedByAgent: Bool) async {
        guard !terminated else { return }
        reconcilePeriodicLoop()

        let shouldAutoStart: Bool
        if launchedByAgent {
            shouldAutoStart = preferences.autoStartAtLoginAndEnableTUN || preferences.alwaysOnProxy
        } else {
            shouldAutoStart = preferences.alwaysOnProxy
        }

        guard shouldAutoStart else { return }
        manualStopRecorded = false

        guard environment.isRuntimeAvailable() else {
            phase = .standby
            return
        }

        guard isPhysicalNetworkAvailable else {
            pendingAutoStartOnNetworkReady = true
            phase = .waitingForNetwork
            recordEvent(
                kind: "launchWaitingNetwork",
                severity: .info,
                summary: launchedByAgent ? "背景啟動完成，等待實體網路就緒後啟用純 TUN" : "等待實體網路就緒後啟用純 TUN"
            )
            return
        }

        if !environment.isEngineRunning() {
            pendingAutoStartOnNetworkReady = true
            recordEvent(
                kind: launchedByAgent ? "agentAutoStart" : "alwaysOnAutoStart",
                severity: .info,
                summary: launchedByAgent ? "由登入／常駐守護背景啟動，開始啟用純 TUN" : "『始終開啟代理』已開啟，開始自動啟用純 TUN"
            )
            await performAuditAndHeal(trigger: .launch)
        } else {
            recordEngineStarted()
            if !environment.isObservationLive() {
                await environment.reconnectObservation()
            }
        }
    }

    func runManualHealthCheckAndRepair() async {
        guard !terminated else { return }
        consecutiveFailures = 0
        nextRetryAllowedAt = nil
        pendingFollowUpTrigger = nil
        if auditInProgress {
            pendingManualAuditRequested = true
            while auditInProgress && !terminated {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !terminated else { return }
            if pendingManualAuditRequested {
                pendingManualAuditRequested = false
                await performAuditAndHeal(trigger: .manual)
            }
            return
        }
        pendingManualAuditRequested = false
        await performAuditAndHeal(trigger: .manual)
    }

    func recordEngineStarted() {
        manualStopRecorded = false
        engineEverStartedInSession = true
        pendingAutoStartOnNetworkReady = false
        lifecycle.setDebounceTask(nil)
        if consecutiveFailures != 0 { consecutiveFailures = 0 }
        nextRetryAllowedAt = nil
        if case .standby = phase {
            phase = .healthy
        }
        reconcilePeriodicLoop()
    }

    func recordManualStop() {
        suspensionGeneration &+= 1
        pendingFollowUpTrigger = nil
        manualStopRecorded = true
        engineEverStartedInSession = false
        pendingAutoStartOnNetworkReady = false
        lifecycle.setDebounceTask(nil)
        if consecutiveFailures != 0 { consecutiveFailures = 0 }
        nextRetryAllowedAt = nil
        wakeVerificationPending = false
        if !preferences.alwaysOnProxy {
            if phase != .standby { phase = .standby }
        }
        recordEvent(kind: "manualStop", severity: .info, summary: "使用者手動停止代理，暫停自動重啟")
        reconcilePeriodicLoop()
    }

    func stopForTermination() {
        terminated = true
        pendingFollowUpTrigger = nil
        lifecycle.stopAll()
    }

    // MARK: - Event Sources

    func handleSystemWillSleep() {
        guard !terminated else { return }
        suspensionGeneration &+= 1
        pendingFollowUpTrigger = nil
        isSystemAsleep = true
        lifecycle.setDebounceTask(nil)
        recordEvent(kind: "systemWillSleep", severity: .info, summary: "系統即將休眠，暫停看門狗定期巡檢")
        reconcilePeriodicLoop()
    }

    func handleSystemDidWake() {
        guard !terminated else { return }
        suspensionGeneration &+= 1
        wakeCycleID &+= 1
        let cycleID = wakeCycleID
        isSystemAsleep = false
        wakeVerificationPending = true
        wakeRebuildPerformedInCurrentCycle = false
        nextRetryAllowedAt = nil
        recordEvent(kind: "systemDidWake", severity: .info, summary: "系統已喚醒，準備執行 TUN 6 層健檢與恢復")
        reconcilePeriodicLoop()

        Task { @MainActor [weak self] in
            guard let self, !self.terminated else { return }
            await self.environment.notifyWakeToCore()
            guard !self.terminated, !self.isSystemAsleep, self.wakeCycleID == cycleID else { return }
            guard self.shouldKeepTUNRunning && self.preferences.effectiveWatchdogEnabled else { return }
            if self.isPhysicalNetworkAvailable {
                self.scheduleDebouncedAudit(delaySeconds: Self.wakeNetworkDebounceSeconds, trigger: .wake)
            } else {
                self.phase = .waitingForNetwork
            }
        }
    }

    func handleNetworkPathChange(isSatisfied: Bool, primaryInterface: String?) {
        guard !terminated else { return }
        let wasAvailable = isPhysicalNetworkAvailable
        let interfaceChanged = (primaryInterface != nil && lastPrimaryInterfaceName != nil && primaryInterface != lastPrimaryInterfaceName)
        isPhysicalNetworkAvailable = isSatisfied
        if let primaryInterface {
            lastPrimaryInterfaceName = primaryInterface
        }

        if !isSatisfied {
            suspensionGeneration &+= 1
            pendingFollowUpTrigger = nil
            lifecycle.setDebounceTask(nil)
            if shouldKeepTUNRunning && preferences.effectiveWatchdogEnabled {
                phase = .waitingForNetwork
            }
            if wasAvailable {
                recordEvent(kind: "networkOffline", severity: .info, summary: "偵測到實體網路中斷，暫停看門狗重試")
            }
            reconcilePeriodicLoop()
            return
        }

        // Physical network is satisfied.
        if !wasAvailable || interfaceChanged {
            nextRetryAllowedAt = nil
            let reason = !wasAvailable ? "實體網路已恢復" : "主要網路介面已切換（\(primaryInterface ?? "未知")）"
            recordEvent(kind: "networkOnline", severity: .info, summary: reason)
            if !wasAvailable && pendingAutoStartOnNetworkReady && !isSystemAsleep {
                scheduleDebouncedAudit(delaySeconds: Self.pathChangeDebounceSeconds, trigger: .launch)
            } else if shouldKeepTUNRunning && preferences.effectiveWatchdogEnabled && !isSystemAsleep {
                let delay = wakeVerificationPending ? Self.wakeNetworkDebounceSeconds : Self.pathChangeDebounceSeconds
                let trigger: AuditTrigger = wakeVerificationPending ? .wake : .networkOnline
                scheduleDebouncedAudit(delaySeconds: delay, trigger: trigger)
            }
        }
        reconcilePeriodicLoop()
    }

    func handleObservationChannelDisconnected(code: String?) {
        guard !terminated, !isSystemAsleep, isPhysicalNetworkAvailable else { return }
        guard shouldKeepTUNRunning && preferences.effectiveWatchdogEnabled else { return }
        recordEvent(
            kind: "channelDisconnected",
            severity: .warning,
            summary: "觀察通道中斷，立即觸發看門狗健檢",
            detail: code
        )
        Task { @MainActor [weak self] in
            await self?.performAuditAndHeal(trigger: .channelDisconnected)
        }
    }

    // MARK: - Core Tiered Self-Healing Pipeline

    func performAuditAndHeal(trigger: AuditTrigger) async {
        guard !terminated else { return }
        if auditInProgress {
            if trigger != .periodic && trigger != .manual {
                coalescePendingFollowUpTrigger(trigger)
            }
            return
        }
        await executeAuditAndHeal(trigger: trigger)
        while !terminated, !auditInProgress, !pendingManualAuditRequested, let nextTrigger = pendingFollowUpTrigger {
            pendingFollowUpTrigger = nil
            await executeAuditAndHeal(trigger: nextTrigger)
        }
    }

    private func coalescePendingFollowUpTrigger(_ incoming: AuditTrigger) {
        func priority(of trigger: AuditTrigger) -> Int {
            switch trigger {
            case .wake: return 4
            case .networkOnline: return 3
            case .launch: return 2
            case .channelDisconnected: return 1
            case .periodic, .manual: return 0
            }
        }
        guard let existing = pendingFollowUpTrigger else {
            pendingFollowUpTrigger = incoming
            return
        }
        if priority(of: incoming) >= priority(of: existing) {
            pendingFollowUpTrigger = incoming
        }
    }

    private func executeAuditAndHeal(trigger: AuditTrigger) async {
        guard !terminated, !auditInProgress else { return }
        if trigger != .manual {
            guard !isSystemAsleep else { return }
            let allowLaunchWithoutWatchdog = (trigger == .launch) && pendingAutoStartOnNetworkReady
            guard preferences.effectiveWatchdogEnabled || allowLaunchWithoutWatchdog else {
                if !phase.isDegraded && phase != .standby { phase = .standby }
                return
            }
            guard shouldKeepTUNRunning else {
                if phase != .standby { phase = .standby }
                return
            }
            guard isPhysicalNetworkAvailable else {
                if phase != .waitingForNetwork { phase = .waitingForNetwork }
                return
            }
            if let nextRetryAllowedAt, environment.now() < nextRetryAllowedAt {
                return
            }
            guard !environment.isBusyOrUnsaved() else {
                return
            }
        } else {
            nextRetryAllowedAt = nil
            if consecutiveFailures != 0 { consecutiveFailures = 0 }
            if environment.isBusyOrUnsaved() {
                // Wait briefly for an in-flight sync/check/apply to finish before aborting cleanly.
                for _ in 0..<30 {
                    guard !terminated, environment.isBusyOrUnsaved() else { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !terminated else { return }
                if environment.isBusyOrUnsaved() {
                    recordEvent(
                        kind: "manualCheckSkippedBusy",
                        severity: .info,
                        summary: "目前正在同步設定或存在未保存變更，略過本次手動檢查"
                    )
                    return
                }
            }
        }

        auditInProgress = true
        defer { auditInProgress = false }
        let startedGeneration = suspensionGeneration
        let startedWakeCycleID = wakeCycleID

        if !(trigger == .periodic && phase == .healthy) {
            if phase != .checking { phase = .checking }
        }
        lastCheckedAt = environment.now()

        guard environment.isRuntimeAvailable() else {
            if phase != .standby { phase = .standby }
            return
        }

        let managementReady: Bool
        if let refreshManagementReady = environment.refreshManagementReady {
            managementReady = await refreshManagementReady()
        } else {
            managementReady = environment.isManagementReady()
        }
        guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
        guard managementReady else {
            let blockedCode = environment.managementBlockedCode() ?? "localNotInstalled"
            let message: String
            switch blockedCode {
            case "localServiceDisabled":
                message = "本機 TUN 權限服務已停用，無法自動接管"
            case "localVerificationFailed":
                message = "本機 TUN 權限服務完整性驗證失敗，無法自動接管"
            default:
                message = "本機 TUN 權限服務尚未安裝，無法自動接管"
            }
            recordFailure(
                code: blockedCode,
                summary: message,
                detail: blockedCode == "localVerificationFailed" ? environment.lastFailureDetail?() : nil,
                immediateNotify: true,
                trigger: trigger
            )
            return
        }

        let healthReport: NativeTUNHealthReport
        do {
            let forcePF = (trigger != .periodic)
            if let queryWithOptions = environment.queryHealthWithOptions {
                healthReport = try await queryWithOptions(forcePF)
            } else {
                healthReport = try await environment.queryHealth()
            }
        } catch {
            healthReport = NativeTUNHealthReport(
                helperReachable: false,
                leaseActive: false,
                workerAlive: environment.isEngineRunning(),
                utunFDOwned: false,
                utunInterfaceUp: false,
                utunAddressMatched: false,
                routesIntact: false,
                dnsIntact: false,
                pfAnchorIntact: false,
                networkScopeChanged: false,
                otherVPNConflict: false,
                detail: NativeProductEnvironment.displayError(error)
            )
        }
        guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
        if latestHealth != healthReport {
            latestHealth = healthReport
        }

        // Immediate guard: do not fight another active VPN.
        if healthReport.otherVPNConflict {
            let detail = healthReport.detail ?? "系統存在其他活躍 VPN 路由"
            recordFailure(
                code: "otherVPNConflict",
                summary: "偵測到其他 VPN 衝突，已暫停自動覆蓋路由",
                detail: detail,
                immediateNotify: true,
                trigger: trigger
            )
            return
        }

        // Case A: core stopped / worker dead / utun FD lost / lease inactive / helper unreachable
        let needsColdOrPureTUNStart = !healthReport.helperReachable
            || !healthReport.leaseActive
            || !healthReport.workerAlive
            || !healthReport.utunFDOwned
            || !environment.isEngineRunning()

        if needsColdOrPureTUNStart {
            guard shouldKeepTUNRunning || trigger == .manual else {
                phase = .standby
                return
            }
            phase = .restarting
            let started = await environment.ensurePureTUNAndStart()
            if started {
                guard !terminated, !Task.isCancelled else { return }
                if let refreshed = try? await environment.queryHealth() {
                    guard !terminated, !Task.isCancelled else { return }
                    latestHealth = refreshed
                }
                if !environment.isObservationLive() {
                    await environment.reconnectObservation()
                    guard !terminated, !Task.isCancelled else { return }
                }
                let recoveredAt = environment.now()
                pendingAutoStartOnNetworkReady = false
                lifecycle.setDebounceTask(nil)
                consecutiveFailures = 0
                nextRetryAllowedAt = nil
                lastRecoveredAt = recoveredAt
                phase = resolvedRecoveredPhase(for: trigger)
                if (trigger == .wake || wakeVerificationPending) && wakeCycleID == startedWakeCycleID {
                    wakeRecoveryCount += 1
                    wakeVerificationPending = false
                    wakeRebuildPerformedInCurrentCycle = true
                    lastWakeRebuildAt = recoveredAt
                }
                recordEvent(
                    kind: "autoRestartRecovered",
                    severity: .recovered,
                    summary: "偵測到核心或 utun 中斷，已自動重建純 TUN 並恢復"
                )
            } else {
                guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                let failureDetail = Self.resolvedFailureDetail(
                    primary: environment.lastFailureDetail?(),
                    fallback: healthReport.detail
                )
                recordFailure(
                    code: "tunRestartFailed",
                    summary: "自動重啟純 TUN 失敗",
                    detail: failureDetail,
                    immediateNotify: false,
                    trigger: trigger
                )
            }
            return
        }

        // Case B: worker + utun FD alive, routes/DNS/PF/utun flags/scope drifted -> in-place repair
        if healthReport.canRepairInPlace || !healthReport.isFullyHealthy || healthReport.networkScopeChanged {
            phase = .repairing
            do {
                let repaired = try await environment.repairInPlace()
                guard !terminated, !Task.isCancelled else { return }
                latestHealth = repaired
                if repaired.otherVPNConflict {
                    guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                    recordFailure(
                        code: "otherVPNConflict",
                        summary: "原地修復時偵測到其他 VPN 衝突",
                        detail: repaired.detail,
                        immediateNotify: true,
                        trigger: trigger
                    )
                    return
                }
                if repaired.isFullyHealthy {
                    let recoveredAt = environment.now()
                    pendingAutoStartOnNetworkReady = false
                    consecutiveFailures = 0
                    nextRetryAllowedAt = nil
                    lastRecoveredAt = recoveredAt
                    phase = resolvedRecoveredPhase(for: trigger)
                    if (trigger == .wake || wakeVerificationPending) && wakeCycleID == startedWakeCycleID {
                        wakeRecoveryCount += 1
                    }
                    let repairedList = repaired.repairedComponents.isEmpty
                        ? "路由／DNS／防火牆"
                        : repaired.repairedComponents.joined(separator: "、")
                    recordEvent(
                        kind: "inPlaceRepairRecovered",
                        severity: .recovered,
                        summary: "已原地修復 TUN 層漂移（\(repairedList)）",
                        detail: repaired.detail
                    )
                    // If this was part of a wake cycle, continue to Case C bounded wake data-plane verification.
                    if !wakeVerificationPending || shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) {
                        if !wakeVerificationPending,
                           !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration),
                           !environment.isObservationLive() {
                            await environment.reconnectObservation()
                        }
                        return
                    }
                } else {
                    guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                    // Escalate to clean TUN rebuild when in-place repair did not restore full health.
                    phase = .restarting
                    let rebuilt = await environment.rebuildTUN()
                    if rebuilt {
                        guard !terminated, !Task.isCancelled else { return }
                        if let refreshed = try? await environment.queryHealth() {
                            guard !terminated, !Task.isCancelled else { return }
                            latestHealth = refreshed
                        }
                        if !environment.isObservationLive() {
                            await environment.reconnectObservation()
                            guard !terminated, !Task.isCancelled else { return }
                        }
                        let recoveredAt = environment.now()
                        pendingAutoStartOnNetworkReady = false
                        lifecycle.setDebounceTask(nil)
                        consecutiveFailures = 0
                        nextRetryAllowedAt = nil
                        lastRecoveredAt = recoveredAt
                        phase = resolvedRecoveredPhase(for: trigger)
                        if (trigger == .wake || wakeVerificationPending) && wakeCycleID == startedWakeCycleID {
                            wakeRecoveryCount += 1
                            wakeVerificationPending = false
                            wakeRebuildPerformedInCurrentCycle = true
                            lastWakeRebuildAt = recoveredAt
                        }
                        recordEvent(
                            kind: "repairEscalatedRebuildRecovered",
                            severity: .recovered,
                            summary: "原地修復未完全恢復，已升級並重建 TUN 成功"
                        )
                    } else {
                        guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                        let failureDetail = Self.resolvedFailureDetail(
                            primary: environment.lastFailureDetail?(),
                            fallback: repaired.detail
                        )
                        recordFailure(
                            code: "tunRebuildFailed",
                            summary: "原地修復與升級重建 TUN 均失敗",
                            detail: failureDetail,
                            immediateNotify: false,
                            trigger: trigger
                        )
                    }
                    return
                }
            } catch {
                guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                // In-place repair threw an error: escalate to clean TUN rebuild.
                phase = .restarting
                let rebuilt = await environment.rebuildTUN()
                if rebuilt {
                    guard !terminated, !Task.isCancelled else { return }
                    if let refreshed = try? await environment.queryHealth() {
                        guard !terminated, !Task.isCancelled else { return }
                        latestHealth = refreshed
                    }
                    if !environment.isObservationLive() {
                        await environment.reconnectObservation()
                        guard !terminated, !Task.isCancelled else { return }
                    }
                    let recoveredAt = environment.now()
                    pendingAutoStartOnNetworkReady = false
                    lifecycle.setDebounceTask(nil)
                    consecutiveFailures = 0
                    nextRetryAllowedAt = nil
                    lastRecoveredAt = recoveredAt
                    phase = resolvedRecoveredPhase(for: trigger)
                    if (trigger == .wake || wakeVerificationPending) && wakeCycleID == startedWakeCycleID {
                        wakeRecoveryCount += 1
                        wakeVerificationPending = false
                        wakeRebuildPerformedInCurrentCycle = true
                        lastWakeRebuildAt = recoveredAt
                    }
                    recordEvent(
                        kind: "repairErrorEscalatedRebuildRecovered",
                        severity: .recovered,
                        summary: "原地修復請求失敗，已自動重建 TUN 恢復",
                        detail: NativeProductEnvironment.displayError(error)
                    )
                } else {
                    guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
                    let failureDetail = Self.resolvedFailureDetail(
                        primary: environment.lastFailureDetail?(),
                        fallback: NativeProductEnvironment.displayError(error)
                    )
                    recordFailure(
                        code: "tunRepairFailed",
                        summary: "TUN 原地修復與重建均失敗",
                        detail: failureDetail,
                        immediateNotify: false,
                        trigger: trigger
                    )
                }
                return
            }
        }

        // Case C: Wake data-plane verification — ONCE per wake cycle when physical net is satisfied & 6-layer green.
        if wakeVerificationPending && isPhysicalNetworkAvailable && (latestHealth?.isFullyHealthy == true) {
            if !environment.isObservationLive() {
                await environment.reconnectObservation()
                guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
            }
            let probeResult = await environment.runWakeDataPlaneProbe()
            guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
            wakeVerificationPending = false
            switch probeResult {
            case .healthy:
                pendingAutoStartOnNetworkReady = false
                consecutiveFailures = 0
                nextRetryAllowedAt = nil
                phase = .healthy
                recordEvent(
                    kind: "wakeDataPlaneVerified",
                    severity: .info,
                    summary: "喚醒後 6 層健檢與資料面探測均正常"
                )
            case .physicalNetworkOfflineOrCaptive:
                // Physical network / direct baseline also unreachable (offline or captive portal): DO NOT restart!
                phase = .healthy
                recordEvent(
                    kind: "wakeDirectUnreachableSkipped",
                    severity: .warning,
                    summary: "喚醒後直連基準探測未通（可能處於離線或登入認證網路），略過重啟"
                )
            case .forwardingStalled(let detail):
                let now = environment.now()
                let withinCooldown = lastWakeRebuildAt.map { now.timeIntervalSince($0) < Self.wakeRebuildCooldownSeconds } ?? false
                if !wakeRebuildPerformedInCurrentCycle && !withinCooldown {
                    let previousLastWakeRebuildAt = lastWakeRebuildAt
                    wakeRebuildPerformedInCurrentCycle = true
                    lastWakeRebuildAt = now
                    phase = .restarting
                    let rebuilt = await environment.rebuildTUN()
                    if rebuilt {
                        guard !terminated, !Task.isCancelled else { return }
                        if let refreshed = try? await environment.queryHealth() {
                            guard !terminated, !Task.isCancelled else { return }
                            latestHealth = refreshed
                        }
                        if !environment.isObservationLive() {
                            await environment.reconnectObservation()
                            guard !terminated, !Task.isCancelled else { return }
                        }
                        let recoveredAt = environment.now()
                        pendingAutoStartOnNetworkReady = false
                        lifecycle.setDebounceTask(nil)
                        wakeRecoveryCount += 1
                        lastRecoveredAt = recoveredAt
                        consecutiveFailures = 0
                        nextRetryAllowedAt = nil
                        phase = resolvedRecoveredPhase(for: trigger)
                        recordEvent(
                            kind: "wakeDataPlaneRebuildRecovered",
                            severity: .recovered,
                            summary: "喚醒後轉發異常，已自動重建 TUN 恢復",
                            detail: detail
                        )
                    } else {
                        if shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) {
                            if lastWakeRebuildAt == now {
                                lastWakeRebuildAt = previousLastWakeRebuildAt
                            }
                            if wakeCycleID == startedWakeCycleID {
                                wakeRebuildPerformedInCurrentCycle = false
                                if !terminated && !isSystemAsleep && !isPhysicalNetworkAvailable && shouldKeepTUNRunning {
                                    wakeVerificationPending = true
                                }
                            }
                            return
                        }
                        let failureDetail = Self.resolvedFailureDetail(
                            primary: environment.lastFailureDetail?(),
                            fallback: detail
                        )
                        recordFailure(
                            code: "wakeRebuildFailed",
                            summary: "喚醒後資料面異常，重建 TUN 失敗",
                            detail: failureDetail,
                            immediateNotify: false,
                            trigger: trigger
                        )
                    }
                } else {
                    phase = .healthy
                    recordEvent(
                        kind: "wakeRebuildCooldownSkipped",
                        severity: .info,
                        summary: "喚醒重建處於 60 秒冷卻期或本週期已執行，略過重複重建",
                        detail: detail
                    )
                }
            }
            return
        }

        // Everything healthy: if the worker/TUN lease is up while the API observation stream dropped
        // (e.g. channel disconnect, resource budget reset, or post-launch attach), heal observation in place.
        if environment.isEngineRunning() && !environment.isObservationLive() {
            await environment.reconnectObservation()
            guard !shouldAbortAuditAfterSuspension(trigger: trigger, startedGeneration: startedGeneration) else { return }
        }

        pendingAutoStartOnNetworkReady = false
        if consecutiveFailures != 0 { consecutiveFailures = 0 }
        nextRetryAllowedAt = nil
        if phase != .healthy { phase = .healthy }
    }

    // MARK: - Helpers

    private func resolvedRecoveredPhase(for trigger: AuditTrigger) -> WatchdogPhase {
        guard trigger != .manual else { return .healthy }
        if isSystemAsleep || !shouldKeepTUNRunning {
            return .standby
        }
        if !isPhysicalNetworkAvailable {
            return .waitingForNetwork
        }
        return .healthy
    }

    private func shouldAbortAuditAfterSuspension(trigger: AuditTrigger, startedGeneration: UInt64) -> Bool {
        if terminated || Task.isCancelled {
            return true
        }
        if trigger != .manual {
            if isSystemAsleep {
                if phase == .checking || phase.isRecovering {
                    phase = .standby
                }
                return true
            }
            if !shouldKeepTUNRunning {
                if phase != .standby { phase = .standby }
                return true
            }
            if !isPhysicalNetworkAvailable {
                if phase != .waitingForNetwork { phase = .waitingForNetwork }
                return true
            }
            if suspensionGeneration != startedGeneration {
                if phase == .checking || phase.isRecovering {
                    phase = .standby
                }
                return true
            }
        }
        return false
    }

    nonisolated static func resolvedFailureDetail(primary: String?, fallback: String?) -> String? {
        let trimmedPrimary = primary?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedPrimary, !trimmedPrimary.isEmpty {
            return trimmedPrimary
        }
        let trimmedFallback = fallback?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedFallback, !trimmedFallback.isEmpty {
            return trimmedFallback
        }
        return nil
    }

    private func recordFailure(
        code: String,
        summary: String,
        detail: String?,
        immediateNotify: Bool,
        trigger: AuditTrigger
    ) {
        consecutiveFailures += 1
        let now = environment.now()
        let backoff = Self.backoffDelay(forConsecutiveFailures: consecutiveFailures)
        nextRetryAllowedAt = now.addingTimeInterval(backoff)
        phase = .degraded(summary)

        let severity: TidewayWatchdogEventSeverity = (immediateNotify || consecutiveFailures >= 3) ? .critical : .warning
        recordEvent(kind: code, severity: severity, summary: summary, detail: detail)

        let shouldNotify = immediateNotify || consecutiveFailures >= 3
        if shouldNotify {
            deliverThrottledNotification(code: code, title: "汐流 TUN 守護警告", body: detail.map { "\(summary)（\($0)）" } ?? summary)
        }

        // If login auto-start is pending without periodic watchdog enabled, schedule a bounded backoff retry
        // for transient boot failures (e.g. helper still reconciling), unless blocked by a hard precondition.
        let hardBlockedCodes: Set<String> = ["otherVPNConflict", "localNotInstalled", "localServiceDisabled", "localVerificationFailed"]
        if trigger == .launch,
           pendingAutoStartOnNetworkReady,
           !preferences.effectiveWatchdogEnabled,
           !terminated,
           !isSystemAsleep,
           isPhysicalNetworkAvailable,
           !hardBlockedCodes.contains(code),
           consecutiveFailures <= Self.backoffScheduleSeconds.count {
            scheduledLaunchRetryCount += 1
            scheduleDebouncedAudit(delaySeconds: backoff, trigger: .launch)
        }
    }

    private func deliverThrottledNotification(code: String, title: String, body: String) {
        let now = environment.now()
        if let lastSent = lastNotificationSentAtByCode[code],
           now.timeIntervalSince(lastSent) < Self.notificationCooldownSeconds {
            return
        }
        lastNotificationSentAtByCode[code] = now
        let payload = NativeProductNotificationPayload(
            title: title,
            subtitle: "看門狗狀態異常",
            body: body,
            category: "watchdog.\(code)",
            createdAt: now
        )
        environment.deliverNotification(payload)
    }

    private func recordEvent(
        kind: String,
        severity: TidewayWatchdogEventSeverity,
        summary: String,
        detail: String? = nil
    ) {
        let event = TidewayWatchdogEvent(
            timestamp: environment.now(),
            kind: kind,
            severity: severity,
            summary: summary,
            detail: detail
        )
        if let updated = try? store.appendEvent(event) {
            recentEvents = updated
        } else {
            var next = recentEvents
            next.append(event)
            if next.count > store.maxEvents {
                next = Array(next.suffix(store.maxEvents))
            }
            recentEvents = next
        }
    }

    private func scheduleDebouncedAudit(delaySeconds: TimeInterval, trigger: AuditTrigger) {
        lastScheduledDebouncedAudit = (delaySeconds: delaySeconds, trigger: trigger)
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            let nanos = UInt64(max(0.05, delaySeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self, !self.terminated else { return }
            self.lifecycle.clearDebounceTaskIfMatching(token)
            await self.performAuditAndHeal(trigger: trigger)
        }
        lifecycle.setDebounceTask(task, token: token)
    }

    private func reconcilePeriodicLoop() {
        guard systemMonitorsInstalled, !terminated else { return }
        guard preferences.effectiveWatchdogEnabled,
              !isSystemAsleep,
              isPhysicalNetworkAvailable,
              shouldKeepTUNRunning || pendingAutoStartOnNetworkReady else {
            lifecycle.stopPeriodicTask()
            return
        }
        let intervalSeconds = preferences.watchdogIntervalSeconds
        lifecycle.ensurePeriodicTask(intervalSeconds: intervalSeconds) {
            Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(intervalSeconds))
                    guard !Task.isCancelled, let self, !self.terminated else { break }
                    await self.performAuditAndHeal(trigger: .periodic)
                }
            }
        }
    }

    private func setupSystemMonitors() {
        guard !systemMonitorsInstalled else { return }
        systemMonitorsInstalled = true

        let sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWillSleep()
            }
        }
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }
        lifecycle.setWorkspaceObservers([sleepObserver, wakeObserver])

        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "local.xiliu.tideway.watchdog.pathmonitor", qos: .utility)
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            let primaryInterface = Self.selectPrimaryPhysicalInterface(
                from: path.availableInterfaces.map { ($0.name, $0.type == .loopback) }
            )
            Task { @MainActor [weak self] in
                self?.handleNetworkPathChange(isSatisfied: satisfied, primaryInterface: primaryInterface)
            }
        }
        monitor.start(queue: queue)
        lifecycle.setPathMonitor(monitor)
        reconcilePeriodicLoop()
    }
}
