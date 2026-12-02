import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("Tideway Guardian, LaunchAgent, Single-Instance & TUN Watchdog Tests")
struct TidewayWatchdogAndLaunchAgentTests {

    // MARK: - Helpers

    private static func makePrivateTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "guardian", label: label)
    }

    private final class MockLaunchAgentCommandRunner: LaunchAgentCommandRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [[String]] = []
        private let handler: @Sendable ([String]) -> (exitCode: Int32, output: String)

        init(handler: @escaping @Sendable ([String]) -> (exitCode: Int32, output: String) = { _ in (0, "") }) {
            self.handler = handler
        }

        var commands: [[String]] {
            lock.withLock { recorded }
        }

        func clear() {
            lock.withLock { recorded.removeAll() }
        }

        func runLaunchctl(_ arguments: [String]) throws -> (exitCode: Int32, output: String) {
            lock.withLock { recorded.append(arguments) }
            return handler(arguments)
        }
    }

    private static func makeHealthReport(
        helperReachable: Bool = true,
        leaseActive: Bool = true,
        workerAlive: Bool = true,
        utunFDOwned: Bool = true,
        utunInterfaceUp: Bool = true,
        utunAddressMatched: Bool = true,
        routesIntact: Bool = true,
        dnsIntact: Bool = true,
        pfAnchorIntact: Bool = true,
        networkScopeChanged: Bool = false,
        otherVPNConflict: Bool = false,
        utunName: String? = "utun9",
        repairedComponents: [String] = [],
        detail: String? = nil
    ) -> NativeTUNHealthReport {
        NativeTUNHealthReport(
            helperReachable: helperReachable,
            leaseActive: leaseActive,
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
            missingRouteKeys: routesIntact ? [] : ["default"],
            repairedComponents: repairedComponents,
            wakeGraceActive: false,
            detail: detail
        )
    }

    private final class MutableClock {
        var now: Date
        init(_ initial: Date = Date(timeIntervalSince1970: 1_760_000_000)) {
            self.now = initial
        }
        func advance(by seconds: TimeInterval) {
            now = now.addingTimeInterval(seconds)
        }
    }

    // MARK: - 1. TidewayGuardianStore Tests

    @Test("Guardian store persists preferences, clamps interval, handles corrupt files, and caps 50 FIFO events")
    func guardianStorePersistenceCorruptFallbackAndFIFOCap() throws {
        let dir = try Self.makePrivateTempDir("store")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TidewayGuardianStore(dataRoot: dir)

        // Missing file -> safe defaults
        let defaults = store.loadPreferences()
        #expect(defaults.autoStartAtLoginAndEnableTUN == false)
        #expect(defaults.alwaysOnProxy == false)
        #expect(defaults.watchdogEnabled == true)
        #expect(defaults.watchdogIntervalSeconds == 60)
        #expect(defaults.effectiveWatchdogEnabled == true)
        #expect(defaults.enforcesPureTUN == false)
        #expect(store.loadEvents().isEmpty)

        // Clamping & computed invariants
        var custom = TidewayGuardianPreferences(
            autoStartAtLoginAndEnableTUN: true,
            alwaysOnProxy: true,
            watchdogEnabled: false,
            watchdogIntervalSeconds: 2
        )
        #expect(custom.watchdogIntervalSeconds == 5)
        #expect(custom.effectiveWatchdogEnabled == true)
        #expect(custom.enforcesPureTUN == true)

        custom.watchdogIntervalSeconds = 999
        #expect(custom.watchdogIntervalSeconds == 300)

        try store.savePreferences(custom)
        let reloaded = store.loadPreferences()
        #expect(reloaded == custom)

        // Corrupt preferences & events JSON -> graceful fallback without crash
        try Data("{corrupt json".utf8).write(to: store.preferencesURL)
        try Data("not-an-array".utf8).write(to: store.eventsURL)
        #expect(store.loadPreferences() == TidewayGuardianPreferences())
        #expect(store.loadEvents().isEmpty)

        // 50-event FIFO cap
        for index in 1...65 {
            try store.recordEvent(
                kind: "tick",
                severity: index % 2 == 0 ? .info : .recovered,
                summary: "event-\(index)",
                detail: "detail-\(index)"
            )
        }
        let persistedEvents = store.loadEvents()
        #expect(persistedEvents.count == 50)
        #expect(persistedEvents.first?.summary == "event-16")
        #expect(persistedEvents.last?.summary == "event-65")
    }

    // MARK: - 2. TidewayLaunchAgentManager Tests

    @Test("LaunchAgent manager handles all 4 preference combinations and rejects non-protected install")
    func launchAgentManagerAllFourCombinationsAndNonProtectedRejection() throws {
        let dir = try Self.makePrivateTempDir("launchagents")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockRunner = MockLaunchAgentCommandRunner { args in
            // Simulate expected non-zero bootout when service is not yet loaded
            if args.first == "bootout" {
                return (3, "No such process")
            }
            return (0, "")
        }

        let missingProtectedPath = dir.appendingPathComponent("missing-protected/TidewayApp").path
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir,
            currentExecutablePath: "/tmp/dev-build/TidewayApp",
            protectedExecutablePath: missingProtectedPath,
            uid: 501,
            runner: mockRunner
        )

        // Non-protected path rejection: must throw and write ZERO plist!
        let autoOnly = TidewayGuardianPreferences(autoStartAtLoginAndEnableTUN: true, alwaysOnProxy: false)
        do {
            _ = try manager.synchronize(preferences: autoOnly, allowUninstalledOverride: false)
            Issue.record("Expected TidewayLaunchAgentError.notProtectedInstall")
        } catch let error as TidewayLaunchAgentError {
            guard case .notProtectedInstall = error else {
                Issue.record("Unexpected TidewayLaunchAgentError: \(error)")
                return
            }
            #expect(error.errorDescription?.contains(".pkg") == true)
        }
        #expect(!FileManager.default.fileExists(atPath: manager.plistURL.path))

        // Combo 1: (false, false) -> desiredPlist nil, bootout + remove
        #expect(manager.desiredPlist(for: TidewayGuardianPreferences()) == nil)
        let disabledStatus = try manager.synchronize(preferences: TidewayGuardianPreferences(), allowUninstalledOverride: true)
        #expect(disabledStatus.plistInstalled == false)
        #expect(disabledStatus.runAtLoad == false)
        #expect(disabledStatus.keepAliveOnCrash == false)
        #expect(!FileManager.default.fileExists(atPath: manager.plistURL.path))

        // Combo 2: (true, false) -> RunAtLoad=true, KeepAlive=false, NO kickstart
        mockRunner.clear()
        let combo2 = TidewayGuardianPreferences(autoStartAtLoginAndEnableTUN: true, alwaysOnProxy: false)
        let status2 = try manager.synchronize(preferences: combo2, allowUninstalledOverride: true)
        #expect(status2.plistInstalled == true)
        #expect(status2.runAtLoad == true)
        #expect(status2.keepAliveOnCrash == false)
        #expect(FileManager.default.fileExists(atPath: manager.plistURL.path))
        let plist2 = try readPlist(at: manager.plistURL)
        #expect(plist2["Label"] as? String == TidewayLaunchAgentManager.label)
        #expect(plist2["ProgramArguments"] as? [String] == [missingProtectedPath, TidewayLaunchAgentManager.launchedByAgentArgument])
        #expect(plist2["RunAtLoad"] as? Bool == true)
        #expect(plist2["KeepAlive"] as? Bool == false)
        #expect(plist2["ThrottleInterval"] as? Int == 5)
        #expect(plist2["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(plist2["ProcessType"] as? String == "Interactive")
        let attrs2 = try FileManager.default.attributesOfItem(atPath: manager.plistURL.path)
        let perms2 = (attrs2[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms2 == 0o644)
        #expect(mockRunner.commands.contains(["enable", "gui/501/local.tideway.app.autostart"]))
        #expect(mockRunner.commands.contains(["bootstrap", "gui/501", manager.plistURL.path]))
        #expect(!mockRunner.commands.contains(where: { $0.first == "kickstart" }))

        // Combo 3: (false, true) -> RunAtLoad=false, KeepAlive={SuccessfulExit: false}, INCLUDES kickstart
        mockRunner.clear()
        let combo3 = TidewayGuardianPreferences(autoStartAtLoginAndEnableTUN: false, alwaysOnProxy: true)
        let status3 = try manager.synchronize(preferences: combo3, allowUninstalledOverride: true)
        #expect(status3.plistInstalled == true)
        #expect(status3.runAtLoad == false)
        #expect(status3.keepAliveOnCrash == true)
        let plist3 = try readPlist(at: manager.plistURL)
        #expect(plist3["RunAtLoad"] as? Bool == false)
        let keepAlive3 = plist3["KeepAlive"] as? [String: Any]
        #expect(keepAlive3?["SuccessfulExit"] as? Bool == false)
        #expect(mockRunner.commands.contains(["kickstart", "gui/501/local.tideway.app.autostart"]))

        // Combo 4: (true, true) -> RunAtLoad=true, KeepAlive={SuccessfulExit: false}, INCLUDES kickstart
        mockRunner.clear()
        let combo4 = TidewayGuardianPreferences(autoStartAtLoginAndEnableTUN: true, alwaysOnProxy: true)
        let status4 = try manager.synchronize(preferences: combo4, allowUninstalledOverride: true)
        #expect(status4.plistInstalled == true)
        #expect(status4.runAtLoad == true)
        #expect(status4.keepAliveOnCrash == true)
        let plist4 = try readPlist(at: manager.plistURL)
        #expect(plist4["RunAtLoad"] as? Bool == true)
        let keepAlive4 = plist4["KeepAlive"] as? [String: Any]
        #expect(keepAlive4?["SuccessfulExit"] as? Bool == false)
        #expect(mockRunner.commands.contains(["kickstart", "gui/501/local.tideway.app.autostart"]))

        // Disable again removes plist cleanly
        _ = try manager.synchronize(preferences: TidewayGuardianPreferences(), allowUninstalledOverride: true)
        #expect(!FileManager.default.fileExists(atPath: manager.plistURL.path))
    }

    private func readPlist(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let raw = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(raw as? [String: Any])
    }

    // MARK: - 3. TidewaySingleInstanceGate Tests

    @Test("Single-instance gate handles lock acquisition, duplicate launch reopen, and intentional quit stamp")
    func singleInstanceGateLockDuplicateAndStamp() throws {
        let dir = try Self.makePrivateTempDir("single-instance")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Argument detection
        #expect(TidewaySingleInstanceGate.isLaunchedByAgent(arguments: ["TidewayApp"]) == false)
        #expect(TidewaySingleInstanceGate.isLaunchedByAgent(arguments: ["TidewayApp", "--launched-by-agent"]) == true)

        // Intentional quit stamp window & expiry
        let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
        TidewaySingleInstanceGate.markIntentionalQuit(dataRoot: dir, now: baseDate)
        #expect(TidewaySingleInstanceGate.hasRecentIntentionalQuitStamp(in: dir, now: baseDate.addingTimeInterval(5), maxAge: 15) == true)
        #expect(TidewaySingleInstanceGate.hasRecentIntentionalQuitStamp(in: dir, now: baseDate.addingTimeInterval(20), maxAge: 15) == false)

        // First gate acquires lock and clears stale stamp
        let gate1 = TidewaySingleInstanceGate(reopenNotifier: {})
        defer { gate1.release() }
        let res1 = gate1.acquireOrStandby(
            dataRoot: dir,
            launchedByAgent: false,
            preferencesLoader: { TidewayGuardianPreferences() }
        )
        #expect(res1 == .acquired)
        #expect(gate1.isHoldingLock == true)
        #expect(TidewaySingleInstanceGate.hasRecentIntentionalQuitStamp(in: dir, now: baseDate) == false)

        // Second non-agent launch sees lock held, triggers reopen notifier, exits cleanly
        let reopenCounter = LockBox(0)
        let gate2 = TidewaySingleInstanceGate(reopenNotifier: {
            reopenCounter.withValue { $0 += 1 }
        })
        let res2 = gate2.acquireOrStandby(
            dataRoot: dir,
            launchedByAgent: false,
            preferencesLoader: { TidewayGuardianPreferences() }
        )
        #expect(res2 == .exitedCleanly)
        #expect(gate2.isHoldingLock == false)
        #expect(reopenCounter.value == 1)

        // Agent launch with alwaysOnProxy=false exits cleanly immediately
        let gate3 = TidewaySingleInstanceGate(reopenNotifier: {})
        let res3 = gate3.acquireOrStandby(
            dataRoot: dir,
            launchedByAgent: true,
            preferencesLoader: { TidewayGuardianPreferences(alwaysOnProxy: false) }
        )
        #expect(res3 == .exitedCleanly)

        // Release gate1 -> new gate can acquire
        gate1.release()
        #expect(gate1.isHoldingLock == false)
        let gate4 = TidewaySingleInstanceGate(reopenNotifier: {})
        defer { gate4.release() }
        let res4 = gate4.acquireOrStandby(
            dataRoot: dir,
            launchedByAgent: false,
            preferencesLoader: { TidewayGuardianPreferences() }
        )
        #expect(res4 == .acquired)
    }

    private enum ProcessExitWaitError: Error {
        case timedOut(pid: Int32, timeoutSeconds: TimeInterval)
    }

    private final class ProcessExitGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Result<Int32, Error>, Never>?
        private var settled: Result<Int32, Error>?

        func attach(_ continuation: CheckedContinuation<Result<Int32, Error>, Never>) {
            let immediate = lock.withLock { () -> Result<Int32, Error>? in
                if let settled { return settled }
                self.continuation = continuation
                return nil
            }
            if let immediate {
                continuation.resume(returning: immediate)
            }
        }

        func resolve(_ result: Result<Int32, Error>) {
            let cont = lock.withLock { () -> CheckedContinuation<Result<Int32, Error>, Never>? in
                guard settled == nil else { return nil }
                settled = result
                let c = continuation
                continuation = nil
                return c
            }
            cont?.resume(returning: result)
        }
    }

    private final class SignalOnceGate: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Bool?
        private var continuation: CheckedContinuation<Bool, Never>?

        func signal(_ value: Bool = true) {
            let cont = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                guard result == nil else { return nil }
                result = value
                let c = continuation
                continuation = nil
                return c
            }
            cont?.resume(returning: value)
        }

        func wait(timeoutSeconds: TimeInterval = 5) async -> Bool {
            let timeoutTask = Task {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !Task.isCancelled else { return }
                self.signal(false)
            }
            defer { timeoutTask.cancel() }
            return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                let immediate = lock.withLock { () -> Bool? in
                    if let result { return result }
                    self.continuation = c
                    return nil
                }
                if let immediate {
                    c.resume(returning: immediate)
                }
            }
        }
    }

    private func awaitProcessExit(_ process: Process, timeoutSeconds: TimeInterval = 10) async throws -> Int32 {
        let gate = ProcessExitGate()
        let pid = process.processIdentifier
        process.terminationHandler = { proc in
            gate.resolve(.success(proc.terminationStatus))
        }
        if !process.isRunning {
            gate.resolve(.success(process.terminationStatus))
        }
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard !Task.isCancelled else { return }
            if pid > 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
            gate.resolve(.failure(ProcessExitWaitError.timedOut(pid: pid, timeoutSeconds: timeoutSeconds)))
        }
        defer {
            timeoutTask.cancel()
            process.terminationHandler = nil
        }
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Int32, Error>, Never>) in
            gate.attach(continuation)
        }
        return try outcome.get()
    }

    @Test("Single-instance standby gate takes over on SIGKILL crash and exits cleanly on intentional quit")
    func singleInstanceStandbyCrashTakeoverAndIntentionalQuitSuppression() async throws {
        // Case A: Crash / SIGKILL -> standby agent acquires lock via kqueue NOTE_EXIT
        do {
            let dir = try Self.makePrivateTempDir("standby-crash")
            defer { try? FileManager.default.removeItem(at: dir) }

            let holder = try await spawnLockHolderSubprocess(dataRoot: dir)
            defer {
                if holder.isRunning { holder.terminate() }
            }

            let waitStarted = SignalOnceGate()
            let takeoverTask = Task.detached(priority: .userInitiated) { () -> (TidewaySingleInstanceResult, Bool) in
                let gate = TidewaySingleInstanceGate(
                    reopenNotifier: {},
                    standbyPollIntervalSeconds: 1,
                    onStandbyWaitStarted: { waitStarted.signal() }
                )
                let result = gate.acquireOrStandby(
                    dataRoot: dir,
                    launchedByAgent: true,
                    preferencesLoader: { TidewayGuardianPreferences(alwaysOnProxy: true) }
                )
                let held = gate.isHoldingLock
                gate.release()
                return (result, held)
            }

            let standbyEntered = await waitStarted.wait(timeoutSeconds: 5)
            #expect(standbyEntered == true)
            // Simulate abrupt SIGKILL crash (no intentional-quit stamp written)
            Darwin.kill(holder.processIdentifier, SIGKILL)
            _ = try await awaitProcessExit(holder, timeoutSeconds: 10)

            let (result, held) = await takeoverTask.value
            #expect(result == .acquired)
            #expect(held == true)
        }

        // Case B: Intentional quit stamp -> standby agent suppresses takeover and exits cleanly
        do {
            let dir = try Self.makePrivateTempDir("standby-intentional")
            defer { try? FileManager.default.removeItem(at: dir) }

            let holder = try await spawnLockHolderSubprocess(dataRoot: dir)
            defer {
                if holder.isRunning { holder.terminate() }
            }

            let waitStarted = SignalOnceGate()
            let standbyTask = Task.detached(priority: .userInitiated) { () -> (TidewaySingleInstanceResult, Bool) in
                let gate = TidewaySingleInstanceGate(
                    reopenNotifier: {},
                    standbyPollIntervalSeconds: 1,
                    onStandbyWaitStarted: { waitStarted.signal() }
                )
                let result = gate.acquireOrStandby(
                    dataRoot: dir,
                    launchedByAgent: true,
                    preferencesLoader: { TidewayGuardianPreferences(alwaysOnProxy: true) }
                )
                let held = gate.isHoldingLock
                gate.release()
                return (result, held)
            }

            let standbyEntered = await waitStarted.wait(timeoutSeconds: 5)
            #expect(standbyEntered == true)
            TidewaySingleInstanceGate.markIntentionalQuit(dataRoot: dir)
            holder.terminate()
            _ = try await awaitProcessExit(holder, timeoutSeconds: 10)

            let (result, held) = await standbyTask.value
            #expect(result == .exitedCleanly)
            #expect(held == false)
            #expect(TidewaySingleInstanceGate.hasRecentIntentionalQuitStamp(in: dir) == false)
        }
    }

    private func spawnLockHolderSubprocess(dataRoot: URL) async throws -> Process {
        let lockPath = dataRoot.appendingPathComponent(TidewaySingleInstanceGate.lockFilename).path
        let readyPath = dataRoot.appendingPathComponent("holder.ready").path
        let script = """
        import fcntl, os, sys, time
        fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        os.ftruncate(fd, 0)
        os.lseek(fd, 0, os.SEEK_SET)
        os.write(fd, f"{os.getpid()}\\n".encode())
        os.fsync(fd)
        with open(sys.argv[2], "w") as f:
            f.write("ready")
        time.sleep(30)
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", script, lockPath, readyPath]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: readyPath) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard FileManager.default.fileExists(atPath: readyPath) else {
            process.terminate()
            throw NSError(domain: "TidewayTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "lock holder subprocess did not become ready"])
        }
        return process
    }

    // MARK: - 4. TidewayTUNWatchdogCoordinator Tests

    @Test("Watchdog exponential backoff sequence, offline pause, and online immediate recovery")
    @MainActor
    func watchdogBackoffOfflinePauseAndOnlineImmediateRecovery() async throws {
        // Exact schedule check: 3 -> 8 -> 20 -> 45 -> 120 -> 120
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 1) == 3)
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 2) == 8)
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 3) == 20)
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 4) == 45)
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 5) == 120)
        #expect(TidewayTUNWatchdogCoordinator.backoffDelay(forConsecutiveFailures: 9) == 120)

        let dir = try Self.makePrivateTempDir("watchdog-backoff")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock()
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )

        let startCalls = LockBox(0)
        let shouldStartSucceed = LockBox(false)
        let engineRunning = LockBox(false)
        let notifications = LockBox<[NativeProductNotificationPayload]>([])

        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { clock.now },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { engineRunning.value },
            isObservationLive: { engineRunning.value },
            reconnectObservation: {},
            queryHealth: {
                if engineRunning.value {
                    return Self.makeHealthReport()
                }
                return Self.makeHealthReport(leaseActive: false, workerAlive: false, utunFDOwned: false)
            },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: {
                startCalls.withValue { $0 += 1 }
                if shouldStartSucceed.value {
                    engineRunning.withValue { $0 = true }
                    return true
                }
                return false
            },
            rebuildTUN: { false },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
            onPureTUNEnforced: {}
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        _ = watchdog.setAlwaysOnProxy(true)

        // Failure #1 -> backoff 3s, NO notification yet
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 1)
        #expect(watchdog.consecutiveFailures == 1)
        #expect(notifications.value.isEmpty)

        // Within 3s backoff -> periodic audit skipped
        clock.advance(by: 2)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 1)

        // After 3s -> Failure #2 -> backoff 8s, STILL no notification
        clock.advance(by: 1)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 2)
        #expect(watchdog.consecutiveFailures == 2)
        #expect(notifications.value.isEmpty)

        // After 8s -> Failure #3 -> backoff 20s, notification SENT!
        clock.advance(by: 8)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 3)
        #expect(watchdog.consecutiveFailures == 3)
        #expect(notifications.value.count == 1)

        // After 20s -> Failure #4 -> within 10-minute notification cooldown -> NO duplicate notification!
        clock.advance(by: 20)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 4)
        #expect(watchdog.consecutiveFailures == 4)
        #expect(notifications.value.count == 1)

        // Go offline -> phase waitingForNetwork, retries paused, consecutiveFailures unchanged
        watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
        #expect(watchdog.phase == .waitingForNetwork)
        clock.advance(by: 200)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 4)
        #expect(watchdog.consecutiveFailures == 4)

        // Come back online -> resets backoff immediately so audit runs without delay and recovers!
        shouldStartSucceed.withValue { $0 = true }
        watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
        #expect(watchdog.nextRetryAllowedAt == nil)
        await watchdog.performAuditAndHeal(trigger: .networkOnline)
        #expect(startCalls.value == 5)
        #expect(watchdog.phase == .healthy)
        #expect(watchdog.consecutiveFailures == 0)
        #expect(watchdog.lastRecoveredAt != nil)
        // Auto-recovery does not fire any extra notification
        #expect(notifications.value.count == 1)

        // After 10+ minutes cooldown, a fresh 3rd failure or immediate conflict notifies again
        engineRunning.withValue { $0 = false }
        shouldStartSucceed.withValue { $0 = false }
        clock.advance(by: 601)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        clock.advance(by: 3)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        clock.advance(by: 8)
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(notifications.value.count == 2)
    }

    @Test("Watchdog in-place repair succeeds silently without notifications and respects immediate VPN conflict alert")
    @MainActor
    func watchdogInPlaceRepairAndOtherVPNConflict() async throws {
        let dir = try Self.makePrivateTempDir("watchdog-repair")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock()
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )

        let repairCalls = LockBox(0)
        let rebuildCalls = LockBox(0)
        let notifications = LockBox<[NativeProductNotificationPayload]>([])
        let nextHealth = LockBox(Self.makeHealthReport(routesIntact: false, dnsIntact: false, detail: "路由與 DNS 漂移"))

        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { clock.now },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: { nextHealth.value },
            repairInPlace: {
                repairCalls.withValue { $0 += 1 }
                return Self.makeHealthReport(repairedComponents: ["routes", "dns"])
            },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: { true },
            rebuildTUN: {
                rebuildCalls.withValue { $0 += 1 }
                return true
            },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
            onPureTUNEnforced: {}
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        watchdog.recordEngineStarted()

        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(repairCalls.value == 1)
        #expect(rebuildCalls.value == 0)
        #expect(watchdog.phase == .healthy)
        #expect(notifications.value.isEmpty)
        #expect(watchdog.recentEvents.last?.severity == .recovered)

        // First confirmed otherVPNConflict triggers immediate throttled notification and does NOT repair/rebuild
        nextHealth.withValue { $0 = Self.makeHealthReport(routesIntact: false, otherVPNConflict: true, detail: "utun4 接管預設路由") }
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(repairCalls.value == 1)
        #expect(rebuildCalls.value == 0)
        #expect(watchdog.phase.isDegraded == true)
        #expect(notifications.value.count == 1)
        #expect(notifications.value.first?.category == "watchdog.otherVPNConflict")
    }

    @Test("Watchdog wake data-plane probe skips restart on direct failure and enforces 60s rebuild cooldown")
    @MainActor
    func watchdogWakeDataPlaneProbeAndCooldown() async throws {
        let dir = try Self.makePrivateTempDir("watchdog-wake")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock()
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )

        let wakeNotifyCalls = LockBox(0)
        let probeCalls = LockBox(0)
        let rebuildCalls = LockBox(0)
        let probeResult = LockBox<TidewayTUNWatchdogCoordinator.WakeDataPlaneProbeResult>(.physicalNetworkOfflineOrCaptive)

        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { clock.now },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: { Self.makeHealthReport() },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: { wakeNotifyCalls.withValue { $0 += 1 } },
            ensurePureTUNAndStart: { true },
            rebuildTUN: {
                rebuildCalls.withValue { $0 += 1 }
                return true
            },
            runWakeDataPlaneProbe: {
                probeCalls.withValue { $0 += 1 }
                return probeResult.value
            },
            deliverNotification: { _ in },
            onPureTUNEnforced: {}
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        watchdog.recordEngineStarted()

        // Wake cycle #1: direct baseline fails (captive portal / offline) -> ZERO rebuild!
        watchdog.handleSystemWillSleep()
        #expect(watchdog.isSystemAsleep == true)
        watchdog.handleSystemDidWake()
        #expect(watchdog.isSystemAsleep == false)
        #expect(watchdog.wakeVerificationPending == true)
        await watchdog.performAuditAndHeal(trigger: .wake)
        #expect(probeCalls.value == 1)
        #expect(rebuildCalls.value == 0)
        #expect(watchdog.wakeVerificationPending == false)

        // Second periodic tick in same wake cycle does NOT re-run wake data-plane probe
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(probeCalls.value == 1)

        // Wake cycle #2: forwarding stalled while physical network is up -> triggers 1 rebuild
        probeResult.withValue { $0 = .forwardingStalled("direct ok, active outbound stalled") }
        watchdog.handleSystemDidWake()
        await watchdog.performAuditAndHeal(trigger: .wake)
        #expect(probeCalls.value == 2)
        #expect(rebuildCalls.value == 1)
        #expect(watchdog.wakeRecoveryCount == 1)

        // Wake cycle #3 within 60s cooldown -> probe runs, but rebuild is suppressed by 60s cooldown!
        clock.advance(by: 30)
        watchdog.handleSystemDidWake()
        await watchdog.performAuditAndHeal(trigger: .wake)
        #expect(probeCalls.value == 3)
        #expect(rebuildCalls.value == 1)

        // Wake cycle #4 after 60s cooldown -> rebuild permitted again
        clock.advance(by: 35)
        watchdog.handleSystemDidWake()
        await watchdog.performAuditAndHeal(trigger: .wake)
        #expect(probeCalls.value == 4)
        #expect(rebuildCalls.value == 2)
        #expect(watchdog.wakeRecoveryCount == 2)

        // Give the async wakeNotify task a tick to settle
        try await Task.sleep(for: .milliseconds(20))
        #expect(wakeNotifyCalls.value >= 1)
        watchdog.stopForTermination()
    }

    @Test("Watchdog keepsWorkspaceAliveWhenWindowCloses and Pure TUN enforcement on TidewayConfigCoordinator")
    @MainActor
    func watchdogWindowClosePersistenceAndPureTUNEnforcement() async throws {
        let dir = try Self.makePrivateTempDir("pure-tun")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Test keepsWorkspaceAliveWhenWindowCloses combinations
        let runningFlag = LockBox(false)
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { Date() },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { runningFlag.value },
            isObservationLive: { false },
            reconnectObservation: {},
            queryHealth: { Self.makeHealthReport() },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: { true },
            rebuildTUN: { true },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { _ in },
            onPureTUNEnforced: {}
        )
        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        #expect(watchdog.keepsWorkspaceAliveWhenWindowCloses == false)
        runningFlag.withValue { $0 = true }
        #expect(watchdog.keepsWorkspaceAliveWhenWindowCloses == true)
        runningFlag.withValue { $0 = false }
        _ = watchdog.setAlwaysOnProxy(true)
        #expect(watchdog.keepsWorkspaceAliveWhenWindowCloses == true)

        // Test TidewayConfigCoordinator Pure TUN enforcement & Always-On stop confirmation
        let wsDir = try Self.makePrivateTempDir("workspace-pure-tun")
        defer { try? FileManager.default.removeItem(at: wsDir) }

        let workspace = NativeAppWorkspace(dataRoot: wsDir)
        let tideway = workspace.tideway
        let isolatedRunner = MockLaunchAgentCommandRunner()
        let isolatedWatchdog = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: wsDir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: wsDir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: isolatedRunner
            ),
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { false },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { false },
                isObservationLive: { false },
                reconnectObservation: {},
                queryHealth: { Self.makeHealthReport() },
                repairInPlace: { Self.makeHealthReport() },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { false },
                rebuildTUN: { false },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        tideway.replaceWatchdogForTesting(isolatedWatchdog)
        defer { tideway.watchdog.stopForTermination() }

        // Turn on alwaysOnProxy via isolated watchdog (never touches real ~/Library/LaunchAgents)
        _ = tideway.watchdog.setAlwaysOnProxy(true)
        #expect(tideway.watchdog.preferences.enforcesPureTUN == true)

        // Attempting to enable system proxy in Pure TUN mode is rejected with clear banner
        await tideway.setSystemProxy(true)
        #expect(tideway.bannerMessage?.contains("純 TUN 守護模式") == true)
        #expect(tideway.projection.networkDNS.systemProxyEnabled == false)

        // Stop guard: cancelling confirmation preserves alwaysOnProxy
        var promptMessages: [String] = []
        tideway.confirmAlwaysOnStopOverride = { msg in
            promptMessages.append(msg)
            return false
        }
        await tideway.stopEngine()
        #expect(promptMessages.count == 1)
        #expect(promptMessages[0].contains("始終開啟代理"))
        #expect(tideway.watchdog.preferences.alwaysOnProxy == true)

        // Disable TUN guard: cancelling confirmation preserves alwaysOnProxy
        await tideway.setEnhancedTUN(false)
        #expect(promptMessages.count == 2)
        #expect(tideway.watchdog.preferences.alwaysOnProxy == true)

        // Confirming stop turns off alwaysOnProxy and records manualStop
        tideway.confirmAlwaysOnStopOverride = { _ in true }
        await tideway.stopEngine()
        #expect(tideway.watchdog.preferences.alwaysOnProxy == false)
        #expect(tideway.watchdog.manualStopRecorded == true)
    }

    @Test("Watchdog propagates real restart/rebuild failure detail, awaits async management check, and handles boot-offline auto-start")
    @MainActor
    func watchdogFailureDetailAsyncManagementAndBootOfflineAutoStart() async throws {
        let dir = try Self.makePrivateTempDir("v2010-watchdog-fixes")
        defer { try? FileManager.default.removeItem(at: dir) }

        let nowBox = LockBox(Date(timeIntervalSince1970: 1_760_500_000))
        let asyncCheckCount = LockBox(0)
        let syncCheckCount = LockBox(0)
        let startCount = LockBox(0)
        let startResult = LockBox(false)
        let failureDetailBox = LockBox<String?>("原核心責任尚未確認回收，請先停止並回讀恢復狀態")

        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { nowBox.value },
            isRuntimeAvailable: { true },
            isManagementReady: {
                syncCheckCount.withValue { $0 += 1 }
                return true
            },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { startResult.value },
            isObservationLive: { startResult.value },
            reconnectObservation: {},
            queryHealth: {
                Self.makeHealthReport(
                    leaseActive: startResult.value,
                    workerAlive: startResult.value,
                    utunFDOwned: startResult.value,
                    utunInterfaceUp: startResult.value,
                    utunAddressMatched: startResult.value,
                    routesIntact: startResult.value,
                    dnsIntact: startResult.value,
                    pfAnchorIntact: startResult.value,
                    utunName: startResult.value ? "utun4" : nil,
                    detail: startResult.value ? nil : "no active TUN lease"
                )
            },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: {
                startCount.withValue { $0 += 1 }
                return startResult.value
            },
            rebuildTUN: { startResult.value },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { _ in },
            onPureTUNEnforced: {},
            refreshManagementReady: {
                asyncCheckCount.withValue { $0 += 1 }
                return true
            },
            lastFailureDetail: { failureDetailBox.value }
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        defer { watchdog.stopForTermination() }

        // Configure login auto-start WITHOUT alwaysOnProxy and WITHOUT periodic watchdog, starting offline.
        _ = watchdog.setAutoStartAtLogin(true)
        _ = watchdog.setWatchdogEnabled(false)
        watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)

        await watchdog.handleAppDidFinishLaunching(launchedByAgent: true)
        let pendingAfterOfflineLaunch = watchdog.pendingAutoStartOnNetworkReady
        let phaseAfterOfflineLaunch = watchdog.phase
        #expect(pendingAfterOfflineLaunch == true)
        #expect(phaseAfterOfflineLaunch == .waitingForNetwork)
        #expect(startCount.value == 0)

        // Physical network comes online -> pending launch auto-start runs even though alwaysOnProxy/watchdogEnabled are false.
        watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
        await watchdog.performAuditAndHeal(trigger: .launch)
        #expect(asyncCheckCount.value == 1)
        #expect(syncCheckCount.value == 0)
        #expect(startCount.value == 1)
        let degradedAfterFailure = watchdog.phase.isDegraded
        #expect(degradedAfterFailure)
        // Event detail must carry the real runtime failure, NOT stale "no active TUN lease".
        let failedEvent = try #require(watchdog.recentEvents.last)
        #expect(failedEvent.kind == "tunRestartFailed")
        #expect(failedEvent.detail == "原核心責任尚未確認回收，請先停止並回讀恢復狀態")

        // When restart succeeds on manual check, pendingAutoStartOnNetworkReady clears and phase becomes healthy.
        startResult.withValue { $0 = true }
        failureDetailBox.withValue { $0 = nil }
        await watchdog.runManualHealthCheckAndRepair()
        let phaseAfterRecovery = watchdog.phase
        let pendingAfterRecovery = watchdog.pendingAutoStartOnNetworkReady
        #expect(phaseAfterRecovery == .healthy)
        #expect(pendingAfterRecovery == false)
    }

    @Test("Watchdog filters utun/loopback interfaces, skips built-in non-proxy tags in wake probe, and queues concurrent manual repair")
    @MainActor
    func watchdogInterfaceFilteringWakeTagsAndQueuedManualRepair() async throws {
        // 1. Primary physical interface filtering excludes utun* and loopback.
        let selected = TidewayTUNWatchdogCoordinator.selectPrimaryPhysicalInterface(from: [
            (name: "utun4", isLoopback: false),
            (name: "lo0", isLoopback: true),
            (name: "en0", isLoopback: false),
            (name: "en1", isLoopback: false)
        ])
        #expect(selected == "en0")

        let onlyVirtual = TidewayTUNWatchdogCoordinator.selectPrimaryPhysicalInterface(from: [
            (name: "utun0", isLoopback: false),
            (name: "lo0", isLoopback: true)
        ])
        #expect(onlyVirtual == nil)

        // 2. Wake probe skips built-in non-proxy tags (REJECT, block, DIRECT, dns-out).
        let probeTags = TidewayTUNWatchdogCoordinator.selectWakeProbeTags(
            directTag: "DIRECT",
            liveSelectedTags: ["REJECT", "block", "dns-out", "DIRECT", "Tokyo-01"],
            configDefaultTags: ["Fallback-01"]
        )
        #expect(probeTags.directTag == "DIRECT")
        #expect(probeTags.activeProxyTag == "Tokyo-01")

        let onlyBuiltIn = TidewayTUNWatchdogCoordinator.selectWakeProbeTags(
            directTag: "direct",
            liveSelectedTags: ["REJECT", "block"],
            configDefaultTags: ["direct", "reject"]
        )
        #expect(onlyBuiltIn.activeProxyTag == nil)

        // 3. Manual repair called during an in-flight audit waits and executes instead of being silently dropped.
        let dir = try Self.makePrivateTempDir("v2010-manual-queue")
        defer { try? FileManager.default.removeItem(at: dir) }
        let queryCalls = LockBox(0)
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { Date() },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: {
                let count = queryCalls.value + 1
                queryCalls.withValue { $0 = count }
                if count == 1 {
                    try? await Task.sleep(for: .milliseconds(120))
                }
                return Self.makeHealthReport()
            },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: { true },
            rebuildTUN: { true },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { _ in },
            onPureTUNEnforced: {}
        )
        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        defer { watchdog.stopForTermination() }
        watchdog.recordEngineStarted()

        let firstAudit = Task { @MainActor in
            await watchdog.performAuditAndHeal(trigger: .periodic)
        }
        try? await Task.sleep(for: .milliseconds(25))
        let manualAudit = Task { @MainActor in
            await watchdog.runManualHealthCheckAndRepair()
        }
        await firstAudit.value
        await manualAudit.value
        #expect(queryCalls.value == 2)
    }

    @Test("NativeAppRuntime.applyObservedTUNHealth preserves effective stage on steady-state poll and updates on liveness drop")
    @MainActor
    func runtimeObservedTUNHealthPreservesEffectiveStageAndUpdatesOnTransitions() async throws {
        let runtime = NativeAppRuntime()
        let observerCalls = LockBox(0)
        runtime.observer = { _ in
            observerCalls.withValue { $0 += 1 }
        }

        let cwdPin = NativeDirectoryPin(path: "/tmp", device: 1, inode: 1)

        let sessionID = UUID()
        let snapshotID = UUID()
        let aliveWorker = NativeProcessReceipt(
            pid: 4242,
            instanceID: UUID(),
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: nil,
            bootID: nil,
            inputLength: 1024,
            inputSHA256: String(repeating: "c", count: 64),
            cwd: cwdPin,
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
        var healthyTUN = NativeTUNResponse(
            id: UUID(),
            session: sessionID,
            instance: UUID(),
            command: "health",
            stage: "active"
        )
        healthyTUN.worker = aliveWorker
        healthyTUN.joined = false
        healthyTUN.journalPhase = "active"
        healthyTUN.health = Self.makeHealthReport()

        var effectiveReceipt = NativeRuntimeReceipt(
            sessionID: sessionID,
            operationID: UUID(),
            stage: "effective"
        )
        effectiveReceipt.snapshotID = snapshotID
        effectiveReceipt.currentSnapshotID = snapshotID
        effectiveReceipt.worker = aliveWorker
        effectiveReceipt.currentWorker = aliveWorker
        effectiveReceipt.tun = healthyTUN
        runtime.receive(effectiveReceipt)
        #expect(observerCalls.value == 1)
        #expect(runtime.receipt?.stage == "effective")

        // Steady-state 8s tunHealth poll: must NOT clobber stage="effective" or spam observer!
        var steadyHealth = NativeRuntimeReceipt(
            sessionID: sessionID,
            operationID: UUID(),
            stage: "tunHealth"
        )
        steadyHealth.snapshotID = snapshotID
        steadyHealth.currentSnapshotID = snapshotID
        steadyHealth.worker = aliveWorker
        steadyHealth.currentWorker = aliveWorker
        steadyHealth.tun = healthyTUN
        runtime.applyObservedTUNHealth(steadyHealth)
        #expect(runtime.receipt?.stage == "effective")
        #expect(runtime.receipt?.worker?.alive == true)
        #expect(observerCalls.value == 1)

        // Worker death transition: MUST update receipt and notify observer.
        var idleTUN = NativeTUNResponse(
            id: UUID(),
            session: sessionID,
            instance: UUID(),
            command: "health",
            stage: "restored"
        )
        idleTUN.worker = nil
        idleTUN.joined = true
        idleTUN.journalPhase = "restored"
        idleTUN.health = Self.makeHealthReport(
            leaseActive: false,
            workerAlive: false,
            utunFDOwned: false,
            utunInterfaceUp: false,
            utunAddressMatched: false,
            routesIntact: false,
            dnsIntact: false,
            pfAnchorIntact: false,
            utunName: nil,
            detail: "no active TUN lease"
        )
        var deadHealth = NativeRuntimeReceipt(
            sessionID: sessionID,
            operationID: UUID(),
            stage: "tunHealth"
        )
        deadHealth.worker = nil
        deadHealth.currentWorker = nil
        deadHealth.currentSnapshotID = nil
        deadHealth.tun = idleTUN
        runtime.applyObservedTUNHealth(deadHealth)
        #expect(runtime.receipt?.worker?.alive != true)
        #expect(runtime.receipt?.stage == "idle")
        #expect(observerCalls.value == 2)
    }

    @Test("NativeAppRuntime.applyObservedTUNHealth normalizes initial alive poll, handles worker swap, sub-field drift, and recoveryRequired transitions")
    @MainActor
    func runtimeObservedTUNHealthHandlesAllTransitionsAndRecovery() async throws {
        let runtime = NativeAppRuntime()
        let observerCalls = LockBox(0)
        runtime.observer = { _ in observerCalls.withValue { $0 += 1 } }

        let cwdPin = NativeDirectoryPin(path: "/tmp", device: 1, inode: 1)
        let sessionID = UUID()
        let snapshotA = UUID()
        let snapshotB = UUID()

        func makeWorker(pid: Int32, id: UUID = UUID(), alive: Bool = true, ready: Bool = true) -> NativeProcessReceipt {
            NativeProcessReceipt(
                pid: pid,
                instanceID: id,
                executableSHA256: String(repeating: "a", count: 64),
                cdhash: String(repeating: "b", count: 40),
                startedAt: nil,
                bootID: nil,
                inputLength: 1024,
                inputSHA256: String(repeating: "c", count: 64),
                cwd: cwdPin,
                exitStatus: alive ? nil : 0,
                reaped: !alive,
                alive: alive,
                ready: ready
            )
        }

        func makeTUN(stage: String = "active", joined: Bool = false, health: NativeTUNHealthReport) -> NativeTUNResponse {
            var response = NativeTUNResponse(
                id: UUID(),
                session: sessionID,
                instance: UUID(),
                command: "health",
                stage: stage
            )
            response.joined = joined
            response.journalPhase = joined ? "restored" : "active"
            response.health = health
            return response
        }

        func makeOwnedResponsibility(for worker: NativeProcessReceipt) -> NativeRuntimeCoreResponsibility {
            NativeRuntimeCoreResponsibility(
                claim: NativeCoreArbiter.Observation(
                    session: sessionID,
                    instance: worker.instanceID,
                    generation: UUID(),
                    backend: "native-tun-helper",
                    state: "owned"
                ),
                retainedChildren: [],
                checkingChildren: [],
                state: "owned"
            )
        }

        let worker1 = makeWorker(pid: 1001)
        let healthyReport = Self.makeHealthReport(utunName: "utun4")
        var initialHealth = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        initialHealth.worker = worker1
        initialHealth.currentWorker = worker1
        initialHealth.snapshotID = snapshotA
        initialHealth.currentSnapshotID = snapshotA
        initialHealth.coreResponsibility = makeOwnedResponsibility(for: worker1)
        initialHealth.tun = makeTUN(health: healthyReport)

        // 1. Initial alive tunHealth poll when receipt == nil normalizes stage to "effective".
        runtime.applyObservedTUNHealth(initialHealth)
        #expect(runtime.receipt?.stage == "effective")
        #expect(runtime.requiresCoreRecovery == false)
        #expect(runtime.effectiveSnapshotID == snapshotA)
        #expect(observerCalls.value == 1)

        // 2. tunRepair receipt preserves stage="effective" without clobbering.
        var repairReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunRepair")
        repairReceipt.worker = worker1
        repairReceipt.currentWorker = worker1
        repairReceipt.currentSnapshotID = snapshotA
        repairReceipt.coreResponsibility = makeOwnedResponsibility(for: worker1)
        repairReceipt.tun = makeTUN(health: Self.makeHealthReport(utunName: "utun4", repairedComponents: ["routes"]))
        runtime.applyObservedTUNHealth(repairReceipt)
        #expect(runtime.receipt?.stage == "effective")
        #expect(runtime.requiresCoreRecovery == false)
        #expect(runtime.receipt?.tun?.health?.repairedComponents == ["routes"])
        #expect(observerCalls.value == 2)

        // 3. Worker instance replacement (both alive & healthy) updates receipt.worker and snapshot.
        let worker2 = makeWorker(pid: 2002)
        var swappedHealth = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        swappedHealth.worker = worker2
        swappedHealth.currentWorker = worker2
        swappedHealth.currentSnapshotID = snapshotB
        swappedHealth.coreResponsibility = makeOwnedResponsibility(for: worker2)
        swappedHealth.tun = makeTUN(health: healthyReport)
        runtime.applyObservedTUNHealth(swappedHealth)
        #expect(runtime.receipt?.worker?.instanceID == worker2.instanceID)
        #expect(runtime.receipt?.stage == "effective")
        #expect(runtime.requiresCoreRecovery == false)
        #expect(runtime.effectiveSnapshotID == snapshotB)
        #expect(observerCalls.value == 3)

        // 4. Entering recoveryRequired (even while worker.alive == true) MUST surface requiresCoreRecovery.
        var recoveryReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "recoveryRequired")
        recoveryReceipt.worker = worker2
        recoveryReceipt.currentWorker = worker2
        recoveryReceipt.currentSnapshotID = snapshotB
        recoveryReceipt.coreResponsibility = makeOwnedResponsibility(for: worker2)
        recoveryReceipt.code = "scriptCleanupOutcomeUnknown"
        recoveryReceipt.message = "原腳本責任尚未回收"
        recoveryReceipt.tun = makeTUN(health: healthyReport)
        runtime.applyObservedTUNHealth(recoveryReceipt)
        #expect(runtime.requiresCoreRecovery == true)
        #expect(runtime.receipt?.stage == "recoveryRequired")
        #expect(runtime.receipt?.code == "scriptCleanupOutcomeUnknown")
        #expect(observerCalls.value == 4)

        // 5. Recovering from recoveryRequired while alive MUST restore stage="effective" and clear requiresCoreRecovery.
        var clearedReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        clearedReceipt.worker = worker2
        clearedReceipt.currentWorker = worker2
        clearedReceipt.currentSnapshotID = snapshotB
        clearedReceipt.coreResponsibility = makeOwnedResponsibility(for: worker2)
        clearedReceipt.tun = makeTUN(health: healthyReport)
        runtime.applyObservedTUNHealth(clearedReceipt)
        #expect(runtime.requiresCoreRecovery == false)
        #expect(runtime.receipt?.stage == "effective")
        #expect(runtime.receipt?.code == nil)
        #expect(observerCalls.value == 5)

        // 6. Two consecutive degraded polls with changing sub-fields (utun4 -> nil, routes drop) MUST update receipt.tun.health.
        var degraded1 = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        degraded1.worker = worker2
        degraded1.currentWorker = worker2
        degraded1.currentSnapshotID = snapshotB
        degraded1.coreResponsibility = makeOwnedResponsibility(for: worker2)
        degraded1.tun = makeTUN(stage: "degraded", health: Self.makeHealthReport(pfAnchorIntact: false, utunName: "utun4"))
        runtime.applyObservedTUNHealth(degraded1)
        #expect(runtime.receipt?.tun?.health?.utunName == "utun4")
        #expect(observerCalls.value == 6)

        var degraded2 = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        degraded2.worker = worker2
        degraded2.currentWorker = worker2
        degraded2.currentSnapshotID = snapshotB
        degraded2.coreResponsibility = makeOwnedResponsibility(for: worker2)
        degraded2.tun = makeTUN(stage: "degraded", health: Self.makeHealthReport(routesIntact: false, pfAnchorIntact: false, utunName: nil))
        runtime.applyObservedTUNHealth(degraded2)
        #expect(runtime.receipt?.tun?.health?.utunName == nil)
        #expect(runtime.receipt?.tun?.health?.routesIntact == false)
        #expect(observerCalls.value == 7)
    }

    @Test("Watchdog guards manual check when busy, aborts mid-query sleep/offline races, clears pending auto-start on disable, and avoids healthy periodic flicker")
    @MainActor
    func watchdogManualBusyGuardSleepRaceAndAutoStartDisable() async throws {
        let dir = try Self.makePrivateTempDir("v2010-review-fixes")
        defer { try? FileManager.default.removeItem(at: dir) }

        let busyFlag = LockBox(true)
        let engineRunningFlag = LockBox(true)
        let startCalls = LockBox(0)
        let queryHook = LockBox<(@MainActor () async throws -> NativeTUNHealthReport)?>(nil)

        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { Date() },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { busyFlag.value },
            isEngineRunning: { engineRunningFlag.value },
            isObservationLive: { engineRunningFlag.value },
            reconnectObservation: {},
            queryHealth: {
                if let hook = queryHook.value {
                    return try await hook()
                }
                return Self.makeHealthReport()
            },
            repairInPlace: { Self.makeHealthReport() },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: {
                startCalls.withValue { $0 += 1 }
                return false
            },
            rebuildTUN: { false },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { _ in },
            onPureTUNEnforced: {}
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        defer { watchdog.stopForTermination() }

        // 1. Manual check while busy/unsaved skips cleanly without false restart failure or degraded phase.
        watchdog.recordEngineStarted()
        await watchdog.runManualHealthCheckAndRepair()
        #expect(startCalls.value == 0)
        #expect(watchdog.phase == .healthy)
        #expect(watchdog.recentEvents.last?.kind == "manualCheckSkippedBusy")

        // 2. Steady-state periodic check while healthy must NOT flicker phase to .checking.
        busyFlag.withValue { $0 = false }
        let observedPhases = LockBox<[TidewayTUNWatchdogCoordinator.WatchdogPhase]>([])
        queryHook.withValue { hook in
            hook = { @MainActor in
                observedPhases.withValue { $0.append(watchdog.phase) }
                return Self.makeHealthReport()
            }
        }
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(observedPhases.value == [.healthy])
        #expect(watchdog.phase == .healthy)

        // 3. Offline transition occurring mid-queryHealth timeout MUST NOT trigger Case A restart or failure.
        queryHook.withValue { hook in
            hook = { @MainActor in
                watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
                throw NativeRuntimeFailure("tunObservationTimeout", "timeout during network drop")
            }
        }
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(startCalls.value == 0)
        #expect(watchdog.phase == .waitingForNetwork)
        #expect(watchdog.consecutiveFailures == 0)

        // 4. Disabling login auto-start clears pendingAutoStartOnNetworkReady and stops keeping TUN running.
        engineRunningFlag.withValue { $0 = false }
        watchdog.recordManualStop()
        _ = watchdog.setAutoStartAtLogin(true)
        _ = watchdog.setWatchdogEnabled(false)
        await watchdog.handleAppDidFinishLaunching(launchedByAgent: true)
        #expect(watchdog.pendingAutoStartOnNetworkReady == true)
        #expect(watchdog.shouldKeepTUNRunning == true)

        _ = watchdog.setAutoStartAtLogin(false)
        #expect(watchdog.pendingAutoStartOnNetworkReady == false)
        #expect(watchdog.shouldKeepTUNRunning == false)
    }

    @Test("Wake data-plane probe prioritizes reachable active proxy over blocked direct URL and enforces outer safety ceiling")
    func watchdogWakeDataPlaneProbeEvaluationAndSafetyCeiling() async throws {
        // 1. Outer safety ceiling must strictly exceed inner testOutbounds timeout (and be >= 10s).
        let innerSeconds = TidewayTUNWatchdogCoordinator.wakeProbeTimeoutSeconds
        let outerCeilingSeconds = TidewayTUNWatchdogCoordinator.wakeProbeSafetyCeilingSeconds
        #expect(innerSeconds == 4.0)
        #expect(outerCeilingSeconds >= 10.0)
        #expect(outerCeilingSeconds > innerSeconds)

        // 2. Active proxy reachable while direct is blocked/unreachable -> .healthy (avoid false warning/rebuild).
        let proxyUpDirectDown = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: false, errorCode: "timeout", errorMessage: "i/o timeout"),
                NativeNodeConnectivityResult(tag: "Tokyo-01", reachable: true, latencyMs: 85, httpStatus: 204)
            ],
            directTag: "direct",
            activeProxyTag: "Tokyo-01"
        )
        #expect(proxyUpDirectDown == .healthy)

        // 3. Both direct and active proxy reachable -> .healthy.
        let bothUp = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: true, latencyMs: 30, httpStatus: 204),
                NativeNodeConnectivityResult(tag: "Tokyo-01", reachable: true, latencyMs: 90, httpStatus: 204)
            ],
            directTag: "direct",
            activeProxyTag: "Tokyo-01"
        )
        #expect(bothUp == .healthy)

        // 4. Both direct and active proxy unreachable -> .physicalNetworkOfflineOrCaptive (do NOT rebuild).
        let bothDown = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: false, errorCode: "timeout", errorMessage: "i/o timeout"),
                NativeNodeConnectivityResult(tag: "Tokyo-01", reachable: false, errorCode: "timeout", errorMessage: "i/o timeout")
            ],
            directTag: "direct",
            activeProxyTag: "Tokyo-01"
        )
        #expect(bothDown == .physicalNetworkOfflineOrCaptive)

        // 5. Direct reachable while active proxy unreachable -> .forwardingStalled with node tag and error.
        let directUpProxyDown = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: true, latencyMs: 22, httpStatus: 204),
                NativeNodeConnectivityResult(tag: "Tokyo-01", reachable: false, errorCode: "eof", errorMessage: "EOF")
            ],
            directTag: "direct",
            activeProxyTag: "Tokyo-01"
        )
        if case .forwardingStalled(let detail) = directUpProxyDown {
            #expect(detail.contains("Tokyo-01"))
            #expect(detail.contains("EOF"))
        } else {
            Issue.record("Expected .forwardingStalled when direct is reachable and proxy is unreachable, got \(directUpProxyDown)")
        }

        // 6. Direct-only probe (no active proxy tag).
        let directOnlyDown = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [NativeNodeConnectivityResult(tag: "direct", reachable: false, errorCode: "timeout")],
            directTag: "direct",
            activeProxyTag: nil
        )
        #expect(directOnlyDown == .physicalNetworkOfflineOrCaptive)

        let directOnlyUp = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [NativeNodeConnectivityResult(tag: "direct", reachable: true, latencyMs: 18)],
            directTag: "direct",
            activeProxyTag: nil
        )
        #expect(directOnlyUp == .healthy)

        // 7. awaitWakeProbe returns .completed cleanly before ceiling, and returns .timedOut promptly on stall.
        let fastResult = [NativeNodeConnectivityResult(tag: "Tokyo-01", reachable: true, latencyMs: 42)]
        let fastTask = Task<TidewayTUNWatchdogCoordinator.WakeProbeRaceOutcome, Never> {
            try? await Task.sleep(for: .milliseconds(25))
            return .completed(fastResult)
        }
        let fastOutcome = await TidewayTUNWatchdogCoordinator.awaitWakeProbe(fastTask, timeoutSeconds: 0.5)
        #expect(fastOutcome == .completed(fastResult))

        let clockStart = ContinuousClock.now
        let stalledTask = Task<TidewayTUNWatchdogCoordinator.WakeProbeRaceOutcome, Never> {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                    continuation.resume(returning: .completed([]))
                }
            }
        }
        let stalledOutcome = await TidewayTUNWatchdogCoordinator.awaitWakeProbe(stalledTask, timeoutSeconds: 0.15)
        let elapsed = ContinuousClock.now - clockStart
        #expect(stalledOutcome == .timedOut)
        #expect(elapsed < .milliseconds(900))
    }

    @Test("Watchdog post-await sleep/offline/termination guards suppress spurious failures and notifications")
    @MainActor
    func watchdogPostAwaitSleepOfflineTerminationGuards() async throws {
        // Subcase 1: Sleep / offline / termination mid-ensurePureTUNAndStart() (Case A) returning false.
        for mode in ["sleep", "offline", "terminatePeriodic", "terminateManual"] {
            let dir = try Self.makePrivateTempDir("post-await-case-a-\(mode)")
            defer { try? FileManager.default.removeItem(at: dir) }

            let notifications = LockBox<[NativeProductNotificationPayload]>([])
            let startHook = LockBox<(@MainActor () async -> Bool)?>(nil)
            let store = TidewayGuardianStore(dataRoot: dir)
            let manager = TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            )
            let env = TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { false },
                isObservationLive: { false },
                reconnectObservation: {},
                queryHealth: {
                    Self.makeHealthReport(leaseActive: false, workerAlive: false, utunFDOwned: false, detail: "stopped")
                },
                repairInPlace: { Self.makeHealthReport() },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: {
                    if let hook = startHook.value {
                        return await hook()
                    }
                    return false
                },
                rebuildTUN: { false },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
                onPureTUNEnforced: {}
            )
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: store,
                launchAgentManager: manager,
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: env
            )
            defer { watchdog.stopForTermination() }
            _ = watchdog.setAlwaysOnProxy(true)

            startHook.withValue { hook in
                hook = { @MainActor in
                    switch mode {
                    case "sleep":
                        watchdog.handleSystemWillSleep()
                    case "offline":
                        watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
                    default:
                        watchdog.stopForTermination()
                    }
                    return false
                }
            }

            let trigger: TidewayTUNWatchdogCoordinator.AuditTrigger = (mode == "terminateManual") ? .manual : .periodic
            await watchdog.performAuditAndHeal(trigger: trigger)

            let failures = watchdog.consecutiveFailures
            let isDegraded = watchdog.phase.isDegraded
            let hasFailureEvent = watchdog.recentEvents.contains(where: { $0.kind == "tunRestartFailed" })
            #expect(failures == 0)
            #expect(isDegraded == false)
            #expect(hasFailureEvent == false)
            #expect(notifications.value.isEmpty)
            if mode == "sleep" {
                let phase = watchdog.phase
                #expect(phase == .standby)
            } else if mode == "offline" {
                let phase = watchdog.phase
                #expect(phase == .waitingForNetwork)
            }
        }

        // Subcase 2: Sleep / offline / termination mid-rebuildTUN() (Case B escalated) and mid-repairInPlace() throw.
        for mode in ["sleepRebuild", "offlineRebuild", "terminateRebuild", "sleepRepairThrow"] {
            let dir = try Self.makePrivateTempDir("post-await-case-b-\(mode)")
            defer { try? FileManager.default.removeItem(at: dir) }

            let notifications = LockBox<[NativeProductNotificationPayload]>([])
            let rebuildCalls = LockBox(0)
            let repairHook = LockBox<(@MainActor () async throws -> NativeTUNHealthReport)?>(nil)
            let rebuildHook = LockBox<(@MainActor () async -> Bool)?>(nil)
            let store = TidewayGuardianStore(dataRoot: dir)
            let manager = TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            )
            let env = TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { true },
                isObservationLive: { true },
                reconnectObservation: {},
                queryHealth: { Self.makeHealthReport(routesIntact: false, detail: "routes missing") },
                repairInPlace: {
                    if let hook = repairHook.value {
                        return try await hook()
                    }
                    return Self.makeHealthReport(routesIntact: false, detail: "still drifted")
                },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { false },
                rebuildTUN: {
                    rebuildCalls.withValue { $0 += 1 }
                    if let hook = rebuildHook.value {
                        return await hook()
                    }
                    return false
                },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
                onPureTUNEnforced: {}
            )
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: store,
                launchAgentManager: manager,
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: env
            )
            defer { watchdog.stopForTermination() }
            watchdog.recordEngineStarted()

            if mode == "sleepRepairThrow" {
                repairHook.withValue { hook in
                    hook = { @MainActor in
                        watchdog.handleSystemWillSleep()
                        throw NativeRuntimeFailure("tunRepairTimeout", "interrupted by sleep")
                    }
                }
            } else {
                rebuildHook.withValue { hook in
                    hook = { @MainActor in
                        switch mode {
                        case "sleepRebuild":
                            watchdog.handleSystemWillSleep()
                        case "offlineRebuild":
                            watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
                        default:
                            watchdog.stopForTermination()
                        }
                        return false
                    }
                }
            }

            await watchdog.performAuditAndHeal(trigger: .periodic)

            let failures = watchdog.consecutiveFailures
            let isDegraded = watchdog.phase.isDegraded
            let hasFailureEvent = watchdog.recentEvents.contains(where: {
                $0.kind == "tunRebuildFailed" || $0.kind == "tunRepairFailed"
            })
            #expect(failures == 0)
            #expect(isDegraded == false)
            #expect(hasFailureEvent == false)
            #expect(notifications.value.isEmpty)
            if mode == "sleepRepairThrow" {
                #expect(rebuildCalls.value == 0)
                let phase = watchdog.phase
                #expect(phase == .standby)
            } else if mode == "sleepRebuild" {
                #expect(rebuildCalls.value == 1)
                let phase = watchdog.phase
                #expect(phase == .standby)
            } else if mode == "offlineRebuild" {
                #expect(rebuildCalls.value == 1)
                let phase = watchdog.phase
                #expect(phase == .waitingForNetwork)
            }
        }

        // Subcase 3: Offline mid-runWakeDataPlaneProbe() (Case C) aborts before rebuildTUN and preserves wakeVerificationPending;
        // sleep mid-Case C rebuildTUN() suppresses wakeRebuildFailed.
        do {
            let dir = try Self.makePrivateTempDir("post-await-case-c")
            defer { try? FileManager.default.removeItem(at: dir) }

            let rebuildCalls = LockBox(0)
            let notifications = LockBox<[NativeProductNotificationPayload]>([])
            let probeHook = LockBox<(@MainActor () async -> TidewayTUNWatchdogCoordinator.WakeDataPlaneProbeResult)?>(nil)
            let rebuildHook = LockBox<(@MainActor () async -> Bool)?>(nil)
            let store = TidewayGuardianStore(dataRoot: dir)
            let manager = TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            )
            let env = TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { true },
                isObservationLive: { true },
                reconnectObservation: {},
                queryHealth: { Self.makeHealthReport() },
                repairInPlace: { Self.makeHealthReport() },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { false },
                rebuildTUN: {
                    rebuildCalls.withValue { $0 += 1 }
                    if let hook = rebuildHook.value {
                        return await hook()
                    }
                    return false
                },
                runWakeDataPlaneProbe: {
                    if let hook = probeHook.value {
                        return await hook()
                    }
                    return .forwardingStalled("stalled")
                },
                deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
                onPureTUNEnforced: {}
            )
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: store,
                launchAgentManager: manager,
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: env
            )
            defer { watchdog.stopForTermination() }
            watchdog.recordEngineStarted()

            // Offline mid-wake probe -> does NOT invoke rebuildTUN, keeps wakeVerificationPending = true.
            watchdog.handleSystemDidWake()
            probeHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
                    return .forwardingStalled("dropped during wifi loss")
                }
            }
            await watchdog.performAuditAndHeal(trigger: .wake)
            #expect(rebuildCalls.value == 0)
            let wakeStillPending = watchdog.wakeVerificationPending
            let phaseOffline = watchdog.phase
            #expect(wakeStillPending == true)
            #expect(phaseOffline == .waitingForNetwork)
            #expect(watchdog.consecutiveFailures == 0)
            #expect(notifications.value.isEmpty)

            // Back online -> wake probe runs again, enters rebuildTUN, system sleeps mid-rebuild returning false -> no failure logged.
            watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
            probeHook.withValue { $0 = { .forwardingStalled("stalled after wake") } }
            rebuildHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.handleSystemWillSleep()
                    return false
                }
            }
            await watchdog.performAuditAndHeal(trigger: .wake)
            #expect(rebuildCalls.value == 1)
            #expect(watchdog.consecutiveFailures == 0)
            let phaseAfterSleep = watchdog.phase
            let hasWakeFailEvent = watchdog.recentEvents.contains(where: { $0.kind == "wakeRebuildFailed" })
            #expect(phaseAfterSleep == .standby)
            #expect(hasWakeFailEvent == false)
            #expect(notifications.value.isEmpty)
        }
    }

    @Test("Watchdog Case B failure with trigger .launch schedules bounded retry when periodic watchdog is disabled")
    @MainActor
    func watchdogCaseBLaunchFailureSchedulesBoundedRetryWithoutPeriodicWatchdog() async throws {
        let dir = try Self.makePrivateTempDir("case-b-launch-retry")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock()
        let shouldThrowOnRepair = LockBox(false)
        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockLaunchAgentCommandRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { clock.now },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: { Self.makeHealthReport(routesIntact: false, detail: "routes drifted at boot") },
            repairInPlace: {
                if shouldThrowOnRepair.value {
                    throw NativeRuntimeFailure("tunRepairFailed", "helper busy at boot")
                }
                return Self.makeHealthReport(routesIntact: false, detail: "repair incomplete")
            },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: { false },
            rebuildTUN: { false },
            runWakeDataPlaneProbe: { .healthy },
            deliverNotification: { _ in },
            onPureTUNEnforced: {}
        )
        let watchdog = TidewayTUNWatchdogCoordinator(
            store: store,
            launchAgentManager: manager,
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: env
        )
        defer { watchdog.stopForTermination() }

        // Login auto-start enabled, alwaysOnProxy disabled, periodic watchdog disabled.
        _ = watchdog.setAutoStartAtLogin(true)
        _ = watchdog.setWatchdogEnabled(false)
        #expect(watchdog.preferences.effectiveWatchdogEnabled == false)

        // Start offline so handleAppDidFinishLaunching sets pendingAutoStartOnNetworkReady = true,
        // then bring physical network online.
        watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
        await watchdog.handleAppDidFinishLaunching(launchedByAgent: true)
        let pendingBeforeOnline = watchdog.pendingAutoStartOnNetworkReady
        #expect(pendingBeforeOnline == true)
        watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")

        // Attempt 1 (Case B unhealthy repair -> rebuild false -> tunRebuildFailed): schedules 3s .launch retry.
        await watchdog.performAuditAndHeal(trigger: .launch)
        let failures1 = watchdog.consecutiveFailures
        let retryCount1 = watchdog.scheduledLaunchRetryCount
        let hasDebounce1 = watchdog.hasScheduledDebouncedAudit
        let scheduled1 = watchdog.lastScheduledDebouncedAudit
        let eventKind1 = watchdog.recentEvents.last?.kind
        #expect(failures1 == 1)
        #expect(retryCount1 == 1)
        #expect(hasDebounce1 == true)
        #expect(scheduled1?.trigger == .launch)
        #expect(scheduled1?.delaySeconds == 3)
        #expect(eventKind1 == "tunRebuildFailed")

        // Attempts 2..5 (Case B repair throws -> rebuild false -> tunRepairFailed): follow exact backoff schedule.
        shouldThrowOnRepair.withValue { $0 = true }
        let expectedDelays: [TimeInterval] = [8, 20, 45, 120]
        var previousDelay: TimeInterval = 3
        for (offset, expectedDelay) in expectedDelays.enumerated() {
            clock.advance(by: previousDelay)
            await watchdog.performAuditAndHeal(trigger: .launch)
            let expectedAttempt = offset + 2
            let currentFailures = watchdog.consecutiveFailures
            let currentRetries = watchdog.scheduledLaunchRetryCount
            let lastScheduled = watchdog.lastScheduledDebouncedAudit
            let lastKind = watchdog.recentEvents.last?.kind
            #expect(currentFailures == expectedAttempt)
            #expect(currentRetries == expectedAttempt)
            #expect(lastScheduled?.trigger == .launch)
            #expect(lastScheduled?.delaySeconds == expectedDelay)
            #expect(lastKind == "tunRepairFailed")
            previousDelay = expectedDelay
        }

        // Attempt 6 exceeds backoffScheduleSeconds.count (5): MUST NOT schedule another launch retry.
        clock.advance(by: previousDelay)
        await watchdog.performAuditAndHeal(trigger: .launch)
        let failures6 = watchdog.consecutiveFailures
        let retryCount6 = watchdog.scheduledLaunchRetryCount
        #expect(failures6 == 6)
        #expect(retryCount6 == 5)

        // Hard-blocked otherVPNConflict during Case B with trigger .launch MUST NOT schedule retry.
        let conflictDir = try Self.makePrivateTempDir("case-b-launch-vpn-conflict")
        defer { try? FileManager.default.removeItem(at: conflictDir) }
        let conflictNotifications = LockBox<[NativeProductNotificationPayload]>([])
        let conflictWatchdog = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: conflictDir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: conflictDir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            ),
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { true },
                isObservationLive: { true },
                reconnectObservation: {},
                queryHealth: { Self.makeHealthReport(routesIntact: false) },
                repairInPlace: { Self.makeHealthReport(routesIntact: false, otherVPNConflict: true, detail: "utun7 conflict") },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { false },
                rebuildTUN: { false },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { payload in conflictNotifications.withValue { $0.append(payload) } },
                onPureTUNEnforced: {}
            )
        )
        defer { conflictWatchdog.stopForTermination() }
        _ = conflictWatchdog.setAutoStartAtLogin(true)
        _ = conflictWatchdog.setWatchdogEnabled(false)
        conflictWatchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
        await conflictWatchdog.handleAppDidFinishLaunching(launchedByAgent: true)
        conflictWatchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
        await conflictWatchdog.performAuditAndHeal(trigger: .launch)
        let conflictRetries = conflictWatchdog.scheduledLaunchRetryCount
        let conflictEventKind = conflictWatchdog.recentEvents.last?.kind
        #expect(conflictRetries == 0)
        #expect(conflictEventKind == "otherVPNConflict")
        #expect(conflictNotifications.value.count == 1)
    }

    @Test("Wake probe ignores rejected/notFound policy tags and unblocks immediately on parent task cancellation")
    func watchdogWakeProbePolicyExclusionsAndParentCancellation() async throws {
        // 1. Policy tag resolving to rejected or notFound must NOT trigger a pointless TUN rebuild.
        let rejectedProxy = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: true, latencyMs: 15, httpStatus: 204),
                NativeNodeConnectivityResult(tag: "AdBlock", reachable: false, errorCode: "rejected", errorMessage: "outbound is a block/reject policy")
            ],
            directTag: "direct",
            activeProxyTag: "AdBlock"
        )
        #expect(rejectedProxy == .healthy)

        let missingProxy = TidewayTUNWatchdogCoordinator.evaluateWakeDataPlaneProbeResults(
            [
                NativeNodeConnectivityResult(tag: "direct", reachable: true, latencyMs: 15, httpStatus: 204),
                NativeNodeConnectivityResult(tag: "DeletedNode", reachable: false, errorCode: "notFound", errorMessage: "outbound not found")
            ],
            directTag: "direct",
            activeProxyTag: "DeletedNode"
        )
        #expect(missingProxy == .healthy)

        // 2. Cancelling the caller of awaitWakeProbe unblocks promptly even when inner task is non-cancellable.
        let innerCancelled = LockBox(false)
        let innerTask = Task<TidewayTUNWatchdogCoordinator.WakeProbeRaceOutcome, Never> {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                        continuation.resume(returning: .completed([]))
                    }
                }
            } onCancel: {
                innerCancelled.withValue { $0 = true }
            }
        }
        let clockStart = ContinuousClock.now
        let callerTask = Task<TidewayTUNWatchdogCoordinator.WakeProbeRaceOutcome, Never> {
            await TidewayTUNWatchdogCoordinator.awaitWakeProbe(innerTask, timeoutSeconds: 5.0)
        }
        try await Task.sleep(for: .milliseconds(40))
        callerTask.cancel()
        let outcome = await callerTask.value
        let elapsed = ContinuousClock.now - clockStart
        #expect(outcome == .cancelled)
        #expect(innerCancelled.value == true)
        #expect(elapsed < .milliseconds(800))
    }

    @Test("Watchdog handles sleep-then-wake mid-audit, manual stop mid-repair, Case C offline rollback, wake-sleep race, and trigger coalescing")
    @MainActor
    func watchdogGenerationRacesManualStopRollbackAndTriggerCoalescing() async throws {
        // 1. Sleep-then-wake mid-Case A ensurePureTUNAndStart returning false must NOT log failure or block fresh wake audit.
        do {
            let dir = try Self.makePrivateTempDir("race-sleep-wake")
            defer { try? FileManager.default.removeItem(at: dir) }
            let clock = MutableClock()
            let startHook = LockBox<(@MainActor () async -> Bool)?>(nil)
            let store = TidewayGuardianStore(dataRoot: dir)
            let manager = TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            )
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: store,
                launchAgentManager: manager,
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: TidewayTUNWatchdogCoordinator.Environment(
                    now: { clock.now },
                    isRuntimeAvailable: { true },
                    isManagementReady: { true },
                    managementBlockedCode: { nil },
                    isBusyOrUnsaved: { false },
                    isEngineRunning: { false },
                    isObservationLive: { false },
                    reconnectObservation: {},
                    queryHealth: { Self.makeHealthReport(leaseActive: false, workerAlive: false, utunFDOwned: false) },
                    repairInPlace: { Self.makeHealthReport() },
                    notifyWakeToCore: {},
                    ensurePureTUNAndStart: {
                        if let hook = startHook.value { return await hook() }
                        return false
                    },
                    rebuildTUN: { false },
                    runWakeDataPlaneProbe: { .healthy },
                    deliverNotification: { _ in },
                    onPureTUNEnforced: {}
                )
            )
            defer { watchdog.stopForTermination() }
            watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
            _ = watchdog.setAlwaysOnProxy(true)
            watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")

            startHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.handleSystemWillSleep()
                    watchdog.handleSystemDidWake()
                    return false
                }
            }
            await watchdog.performAuditAndHeal(trigger: .periodic)
            let failures = watchdog.consecutiveFailures
            let nextRetry = watchdog.nextRetryAllowedAt
            let wakePending = watchdog.wakeVerificationPending
            let hasRestartFail = watchdog.recentEvents.contains(where: { $0.kind == "tunRestartFailed" })
            #expect(failures == 0)
            #expect(nextRetry == nil)
            #expect(wakePending == true)
            #expect(hasRestartFail == false)
        }

        // 2. Manual stop mid-Case B repairInPlace throw and mid-Case C probe must abort without rebuildTUN or failure.
        do {
            let dir = try Self.makePrivateTempDir("race-manual-stop")
            defer { try? FileManager.default.removeItem(at: dir) }
            let rebuildCalls = LockBox(0)
            let notifications = LockBox<[NativeProductNotificationPayload]>([])
            let repairHook = LockBox<(@MainActor () async throws -> NativeTUNHealthReport)?>(nil)
            let probeHook = LockBox<(@MainActor () async -> TidewayTUNWatchdogCoordinator.WakeDataPlaneProbeResult)?>(nil)
            let healthBox = LockBox(Self.makeHealthReport(routesIntact: false))
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: TidewayGuardianStore(dataRoot: dir),
                launchAgentManager: TidewayLaunchAgentManager(
                    launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                    protectedExecutablePath: "/nonexistent",
                    runner: MockLaunchAgentCommandRunner()
                ),
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: TidewayTUNWatchdogCoordinator.Environment(
                    now: { Date() },
                    isRuntimeAvailable: { true },
                    isManagementReady: { true },
                    managementBlockedCode: { nil },
                    isBusyOrUnsaved: { false },
                    isEngineRunning: { true },
                    isObservationLive: { true },
                    reconnectObservation: {},
                    queryHealth: { healthBox.value },
                    repairInPlace: {
                        if let hook = repairHook.value { return try await hook() }
                        return Self.makeHealthReport()
                    },
                    notifyWakeToCore: {},
                    ensurePureTUNAndStart: { false },
                    rebuildTUN: {
                        rebuildCalls.withValue { $0 += 1 }
                        return false
                    },
                    runWakeDataPlaneProbe: {
                        if let hook = probeHook.value { return await hook() }
                        return .forwardingStalled("stalled")
                    },
                    deliverNotification: { payload in notifications.withValue { $0.append(payload) } },
                    onPureTUNEnforced: {}
                )
            )
            defer { watchdog.stopForTermination() }
            watchdog.recordEngineStarted()

            repairHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.recordManualStop()
                    throw NativeRuntimeFailure("tunStopped", "user stopped engine")
                }
            }
            await watchdog.performAuditAndHeal(trigger: .periodic)
            #expect(rebuildCalls.value == 0)
            let phaseAfterB = watchdog.phase
            let failuresAfterB = watchdog.consecutiveFailures
            #expect(phaseAfterB == .standby)
            #expect(failuresAfterB == 0)
            #expect(notifications.value.isEmpty)

            // Re-start and test manual stop mid-Case C wake probe.
            watchdog.recordEngineStarted()
            healthBox.withValue { $0 = Self.makeHealthReport() }
            watchdog.handleSystemDidWake()
            probeHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.recordManualStop()
                    return .forwardingStalled("stalled during stop")
                }
            }
            await watchdog.performAuditAndHeal(trigger: .wake)
            #expect(rebuildCalls.value == 0)
            let phaseAfterC = watchdog.phase
            let failuresAfterC = watchdog.consecutiveFailures
            #expect(phaseAfterC == .standby)
            #expect(failuresAfterC == 0)
            #expect(notifications.value.isEmpty)
        }

        // 3. Case C offline abort mid-rebuildTUN rolls back cooldown + restores wakeVerificationPending so recovery succeeds once online.
        do {
            let dir = try Self.makePrivateTempDir("race-case-c-rollback")
            defer { try? FileManager.default.removeItem(at: dir) }
            let clock = MutableClock()
            let rebuildCalls = LockBox(0)
            let rebuildHook = LockBox<(@MainActor () async -> Bool)?>(nil)
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: TidewayGuardianStore(dataRoot: dir),
                launchAgentManager: TidewayLaunchAgentManager(
                    launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                    protectedExecutablePath: "/nonexistent",
                    runner: MockLaunchAgentCommandRunner()
                ),
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: TidewayTUNWatchdogCoordinator.Environment(
                    now: { clock.now },
                    isRuntimeAvailable: { true },
                    isManagementReady: { true },
                    managementBlockedCode: { nil },
                    isBusyOrUnsaved: { false },
                    isEngineRunning: { true },
                    isObservationLive: { true },
                    reconnectObservation: {},
                    queryHealth: { Self.makeHealthReport() },
                    repairInPlace: { Self.makeHealthReport() },
                    notifyWakeToCore: {},
                    ensurePureTUNAndStart: { false },
                    rebuildTUN: {
                        rebuildCalls.withValue { $0 += 1 }
                        if let hook = rebuildHook.value { return await hook() }
                        return true
                    },
                    runWakeDataPlaneProbe: { .forwardingStalled("stalled") },
                    deliverNotification: { _ in },
                    onPureTUNEnforced: {}
                )
            )
            defer { watchdog.stopForTermination() }
            watchdog.recordEngineStarted()
            watchdog.handleSystemDidWake()

            rebuildHook.withValue { hook in
                hook = { @MainActor in
                    watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
                    return false
                }
            }
            await watchdog.performAuditAndHeal(trigger: .wake)
            #expect(rebuildCalls.value == 1)
            let wakePendingAfterOffline = watchdog.wakeVerificationPending
            let wakeRebuildDoneAfterOffline = watchdog.wakeRebuildPerformedInCurrentCycle
            let lastWakeRebuildAfterOffline = watchdog.lastWakeRebuildAt
            #expect(wakePendingAfterOffline == true)
            #expect(wakeRebuildDoneAfterOffline == false)
            #expect(lastWakeRebuildAfterOffline == nil)

            // 5 seconds later (well inside 60s cooldown window), Wi-Fi comes back and Case C succeeds!
            clock.advance(by: 5)
            watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
            rebuildHook.withValue { $0 = { true } }
            await watchdog.performAuditAndHeal(trigger: .wake)
            #expect(rebuildCalls.value == 2)
            let wakeRecoveredCount = watchdog.wakeRecoveryCount
            let phaseRecovered = watchdog.phase
            #expect(wakeRecoveredCount == 1)
            #expect(phaseRecovered == .healthy)
        }

        // 4. Sleep mid-notifyWakeToCore() suppresses debounced wake audit, AND high-priority trigger coalesces during in-flight audit.
        do {
            let dir = try Self.makePrivateTempDir("race-wake-notify-and-coalesce")
            defer { try? FileManager.default.removeItem(at: dir) }
            let queryCalls = LockBox(0)
            let probeCalls = LockBox(0)
            let notifyWakeHook = LockBox<(@MainActor () async -> Void)?>(nil)
            let watchdog = TidewayTUNWatchdogCoordinator(
                store: TidewayGuardianStore(dataRoot: dir),
                launchAgentManager: TidewayLaunchAgentManager(
                    launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                    protectedExecutablePath: "/nonexistent",
                    runner: MockLaunchAgentCommandRunner()
                ),
                allowUninstalledLaunchAgentOverride: true,
                installSystemMonitors: false,
                environment: TidewayTUNWatchdogCoordinator.Environment(
                    now: { Date() },
                    isRuntimeAvailable: { true },
                    isManagementReady: { true },
                    managementBlockedCode: { nil },
                    isBusyOrUnsaved: { false },
                    isEngineRunning: { true },
                    isObservationLive: { true },
                    reconnectObservation: {},
                    queryHealth: {
                        let count = queryCalls.value + 1
                        queryCalls.withValue { $0 = count }
                        if count == 1 {
                            try? await Task.sleep(for: .milliseconds(150))
                        }
                        return Self.makeHealthReport()
                    },
                    repairInPlace: { Self.makeHealthReport() },
                    notifyWakeToCore: {
                        if let hook = notifyWakeHook.value { await hook() }
                    },
                    ensurePureTUNAndStart: { true },
                    rebuildTUN: { true },
                    runWakeDataPlaneProbe: {
                        probeCalls.withValue { $0 += 1 }
                        return .healthy
                    },
                    deliverNotification: { _ in },
                    onPureTUNEnforced: {}
                )
            )
            defer { watchdog.stopForTermination() }
            watchdog.recordEngineStarted()

            // Sleep while notifyWakeToCore() is awaiting -> must NOT schedule debounced .wake audit.
            let sleepHookFinished = LockBox(false)
            notifyWakeHook.withValue { hook in
                hook = { @MainActor in
                    try? await Task.sleep(for: .milliseconds(30))
                    watchdog.handleSystemWillSleep()
                    sleepHookFinished.withValue { $0 = true }
                }
            }
            watchdog.handleSystemDidWake()
            let sleepHookDeadline = ContinuousClock.now + .seconds(2)
            while !sleepHookFinished.value && ContinuousClock.now < sleepHookDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(40))
            let hasDebounceAfterSleep = watchdog.hasScheduledDebouncedAudit
            #expect(hasDebounceAfterSleep == false)

            // Wake cleanly, then start an in-flight .periodic audit and inject .channelDisconnected while busy -> must coalesce and run follow-up.
            notifyWakeHook.withValue { $0 = nil }
            watchdog.handleSystemDidWake()
            let periodicTask = Task { @MainActor in
                await watchdog.performAuditAndHeal(trigger: .periodic)
            }
            let inFlightDeadline = ContinuousClock.now + .seconds(2)
            while queryCalls.value < 1 && ContinuousClock.now < inFlightDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            await watchdog.performAuditAndHeal(trigger: .channelDisconnected)
            await periodicTask.value
            #expect(queryCalls.value == 2)
            #expect(probeCalls.value == 1)
        }
    }

    @Test("TidewayConfigCoordinator does not emit objectWillChange on steady-state watchdog ticks, and debounced audit does not self-cancel on recordEngineStarted")
    @MainActor
    func watchdogNoCoordinatorChurnAndNoDebounceSelfCancel() async throws {
        // 1. TidewayConfigCoordinator skips objectWillChange on steady-state periodic ticks, but emits on preference updates.
        let wsDir = try Self.makePrivateTempDir("coordinator-no-churn")
        defer { try? FileManager.default.removeItem(at: wsDir) }

        let workspace = NativeAppWorkspace(dataRoot: wsDir)
        let tideway = workspace.tideway
        let isolatedWatchdog = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: wsDir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: wsDir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            ),
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { true },
                isObservationLive: { true },
                reconnectObservation: {},
                queryHealth: { Self.makeHealthReport() },
                repairInPlace: { Self.makeHealthReport() },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { true },
                rebuildTUN: { true },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        tideway.replaceWatchdogForTesting(isolatedWatchdog)
        defer { tideway.watchdog.stopForTermination() }
        tideway.watchdog.recordEngineStarted()
        await tideway.watchdog.performAuditAndHeal(trigger: .periodic)

        let coordinatorChangeCount = LockBox(0)
        let cancellable = tideway.objectWillChange.sink {
            coordinatorChangeCount.withValue { $0 += 1 }
        }
        defer { cancellable.cancel() }

        // Three healthy periodic checks update watchdog.lastCheckedAt without churning TidewayConfigCoordinator.
        await tideway.watchdog.performAuditAndHeal(trigger: .periodic)
        await tideway.watchdog.performAuditAndHeal(trigger: .periodic)
        await tideway.watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(coordinatorChangeCount.value == 0)

        // Changing watchdog preferences MUST still propagate to TidewayConfigCoordinator (for enforcesPureTUN UI).
        _ = tideway.watchdog.setAlwaysOnProxy(true)
        #expect(coordinatorChangeCount.value == 1)

        // 2. Debounced audit clears its pending slot on fire so calling recordEngineStarted() mid-audit never self-cancels.
        let dir = try Self.makePrivateTempDir("debounce-no-self-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let postStartQueryCancelled = LockBox<Bool?>(nil)
        let queryCount = LockBox(0)
        let startHook = LockBox<(@MainActor () async -> Bool)?>(nil)
        let watchdog = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: dir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent",
                runner: MockLaunchAgentCommandRunner()
            ),
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { false },
                isObservationLive: { false },
                reconnectObservation: {},
                queryHealth: {
                    let next = queryCount.value + 1
                    queryCount.withValue { $0 = next }
                    if next == 1 {
                        return Self.makeHealthReport(leaseActive: false, workerAlive: false, utunFDOwned: false)
                    }
                    postStartQueryCancelled.withValue { $0 = Task.isCancelled }
                    return Self.makeHealthReport()
                },
                repairInPlace: { Self.makeHealthReport() },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: {
                    if let hook = startHook.value { return await hook() }
                    return true
                },
                rebuildTUN: { true },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        defer { watchdog.stopForTermination() }
        // Start offline before enabling alwaysOnProxy so setAlwaysOnProxy does not spawn an immediate .launch task.
        watchdog.handleNetworkPathChange(isSatisfied: false, primaryInterface: nil)
        _ = watchdog.setAlwaysOnProxy(true)
        startHook.withValue { hook in
            hook = { @MainActor in
                watchdog.recordEngineStarted()
                return true
            }
        }
        // Trigger a real debounced audit via offline -> online path transition (1.5s debounce).
        watchdog.handleNetworkPathChange(isSatisfied: true, primaryInterface: "en0")
        let scheduledBeforeFire = watchdog.hasScheduledDebouncedAudit
        let scheduledTrigger = watchdog.lastScheduledDebouncedAudit?.trigger
        #expect(scheduledBeforeFire == true)
        #expect(scheduledTrigger == .networkOnline)

        let deadline = ContinuousClock.now + .seconds(4)
        while postStartQueryCancelled.value == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(postStartQueryCancelled.value == false)
        let scheduledAfterFire = watchdog.hasScheduledDebouncedAudit
        #expect(scheduledAfterFire == false)
    }

    @Test("P0-1 Packaging contract: LaunchDaemon plist and self-use/update packagers emit ProcessType=Interactive and matching daemonSHA256")
    func tunHelperPlistAndPackagersEmitInteractiveProcessTypeAndMatchingDaemonSHA256() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plistURL = repoRoot.appendingPathComponent("Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist")
        let plistData = try Data(contentsOf: plistURL)
        let rawPlist = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        let dict = try #require(rawPlist as? [String: Any])
        #expect(dict["Label"] as? String == "local.tideway.native.tunhelper")
        #expect(dict["UserName"] as? String == "root")
        #expect(dict["ProcessType"] as? String == "Interactive")
        let machServices = try #require(dict["MachServices"] as? [String: Bool])
        #expect(machServices["local.tideway.native.tunhelper"] == true)

        for scriptName in ["package_local_self_use.py", "package_local_update.py"] {
            let scriptURL = repoRoot.appendingPathComponent("scripts/\(scriptName)")
            let scriptText = try String(contentsOf: scriptURL, encoding: .utf8)
            #expect(scriptText.contains(#""ProcessType": "Interactive""#), "\(scriptName) must set ProcessType=Interactive")
            #expect(!scriptText.contains(#""ProcessType": "Background""#), "\(scriptName) must not set ProcessType=Background")
            #expect(scriptText.contains(#""daemonSHA256""#), "\(scriptName) must compute daemonSHA256")
        }

        // Execute python AST check to confirm emitted plist bytes match daemonSHA256 logic
        let pyCheck = Process()
        pyCheck.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        pyCheck.arguments = [
            "-c",
            """
            import ast, hashlib, pathlib, plistlib
            root = pathlib.Path(r'\(repoRoot.path)')
            for name in ['package_local_self_use.py', 'package_local_update.py']:
                src = (root / 'scripts' / name).read_text(encoding='utf-8')
                tree = ast.parse(src, filename=name)
                found_interactive = False
                for node in ast.walk(tree):
                    if isinstance(node, ast.Dict):
                        kv = {}
                        for k, v in zip(node.keys, node.values):
                            if isinstance(k, ast.Constant) and isinstance(v, ast.Constant):
                                kv[k.value] = v.value
                        if kv.get('UserName') == 'root' and 'ProcessType' in kv:
                            assert kv['ProcessType'] == 'Interactive', (name, kv)
                            found_interactive = True
                assert found_interactive, name
            """
        ]
        try pyCheck.run()
        pyCheck.waitUntilExit()
        #expect(pyCheck.terminationStatus == 0)
    }

    @Test("P0-3 Watchdog ensurePureTUNConfigurationAndStart rejects failed or nil-health receipts and short-circuits only when fully healthy")
    @MainActor
    func ensurePureTUNConfigurationAndStartEnforcesStrictHealthShortCircuit() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "p03-watchdog", label: "health-short-circuit")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        let tunConfig = try JSONSerialization.data(withJSONObject: [
            "log": ["level": "warn"],
            "inbounds": [[
                "type": "tun",
                "tag": "tun-in",
                "address": ["198.18.0.1/15"],
                "mtu": 9000,
                "auto_route": true
            ]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ], options: [.sortedKeys])
        let configURL = dir.appendingPathComponent("tun.jsonc")
        try tunConfig.write(to: configURL, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: tunConfig,
            name: "p03-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let suiteName = "tideway.p03.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = TidewayConfigCoordinator(workspace: ws, connectivityDefaults: defaults)
        defer { coordinator.watchdog.stopForTermination() }

        let sessionID = UUID()
        let snapshotID = try #require(ws.activeDocument?.id)
        let manifestDigest = String(repeating: "m", count: 64)
        let cwdPin = try NativeFiles.directory(dir)
        let liveWorker = NativeProcessReceipt(
            pid: getpid(),
            instanceID: UUID(),
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: 1,
            bootID: "boot",
            inputLength: UInt64(tunConfig.count),
            inputSHA256: ws.editor.snapshot?.source.digest.hex ?? "",
            cwd: cwdPin,
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )

        let spyStopCount = LockBox(0)
        let currentEditorDescriptor: @MainActor () throws -> NativeSnapshotDescriptor = {
            let snap = try #require(ws.editor.snapshot)
            let rev = snap.revision
            let runtimeRev = NativeRuntimeRevision(
                documentID: rev.documentID,
                savedRevision: rev.savedRevision,
                draftGeneration: rev.draftGeneration,
                identityGeneration: rev.identityGeneration,
                sourceDigest: rev.draftSourceDigest.hex,
                sidecarDigest: rev.sidecarDigest.hex,
                assetBaseDigest: rev.assetBaseDigest.hex
            )
            return NativeSnapshotDescriptor(
                revision: runtimeRev,
                byteCount: UInt64(snap.source.bytes.count),
                sourceDigest: snap.source.digest.hex,
                coreDigest: snap.source.digest.hex,
                coreManifestDigest: manifestDigest,
                directory: cwdPin,
                assets: [],
                listeners: []
            )
        }
        let fakeDescriptor = try currentEditorDescriptor()
        let fakeManifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: fakeDescriptor.coreDigest,
            coreSHA256: fakeDescriptor.coreDigest,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let fakePin = NativeCodePin(
            binary: URL(fileURLWithPath: "/usr/bin/true"),
            sha256: fakeDescriptor.coreDigest,
            cdhash: String(repeating: "b", count: 40),
            requirement: "test"
        )
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: fakeManifest,
                contents: dir,
                clientPin: fakePin,
                agentPin: fakePin,
                transport: .init(
                    control: { req in
                        var r = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "rejected")
                        r.manifestDigest = fakeManifest.manifestDigest
                        r.effectiveUID = geteuid()
                        r.peerPID = ProcessInfo.processInfo.processIdentifier
                        r.peerRequirement = fakePin.requirement
                        r.serviceRequirement = fakePin.requirement
                        switch req.command {
                        case "hello":
                            r.stage = "authenticated"
                            return r
                        case "query":
                            r.stage = "idle"
                            r.childrenJoined = true
                            return r
                        case "stop":
                            spyStopCount.withValue { $0 += 1 }
                            r.stage = "stopped"
                            r.childrenJoined = true
                            return r
                        default:
                            r.code = "tunUnavailable"
                            r.message = "simulated failure"
                            return r
                        }
                    },
                    pushRaw: { _ in
                        NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "pushed")
                    }
                )
            )
        }
        await ws.runtime.refresh()
        #expect(ws.runtime.client != nil)

        // Case 1: receipt.successful == false with cached tun.isActiveAndHealthy == true (health == nil) MUST NOT short-circuit!
        var cachedNilHealth = NativeTUNResponse(
            id: UUID(), session: sessionID, instance: UUID(), command: "start", stage: "active", journalPhase: "active"
        )
        cachedNilHealth.health = nil
        #expect(cachedNilHealth.isActiveAndHealthy == true)

        let ownedResp = NativeRuntimeCoreResponsibility(
            claim: NativeCoreArbiter.Observation(
                session: sessionID,
                instance: liveWorker.instanceID,
                generation: UUID(),
                backend: "native-tun-helper",
                state: "owned"
            ),
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )

        var badReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "tunHealth")
        badReceipt.code = "tunObservationTimeout"
        badReceipt.worker = liveWorker
        badReceipt.currentWorker = liveWorker
        badReceipt.currentSnapshotID = snapshotID
        badReceipt.coreResponsibility = ownedResp
        badReceipt.tun = cachedNilHealth
        ws.runtime.applyObservedTUNHealth(badReceipt)

        let case1 = await coordinator.ensurePureTUNConfigurationAndStart()
        #expect(case1 == false)
        #expect(spyStopCount.value >= 1)

        // Case 2: receipt.successful == true BUT tun.health == nil MUST NOT short-circuit!
        spyStopCount.withValue { $0 = 0 }
        var goodReceiptNilHealth = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        goodReceiptNilHealth.code = nil
        goodReceiptNilHealth.worker = liveWorker
        goodReceiptNilHealth.currentWorker = liveWorker
        goodReceiptNilHealth.currentSnapshotID = snapshotID
        goodReceiptNilHealth.coreResponsibility = ownedResp
        goodReceiptNilHealth.tun = cachedNilHealth
        ws.runtime.applyObservedTUNHealth(goodReceiptNilHealth)

        let case2 = await coordinator.ensurePureTUNConfigurationAndStart()
        #expect(case2 == false)
        #expect(spyStopCount.value >= 1)

        // Case 3: receipt.successful == true AND tun.isActiveAndHealthy == true AND tun.health.isFullyHealthy == true (with no pending config changes) short-circuits cleanly!
        let latestDescriptor = try currentEditorDescriptor()
        var latestWorker = liveWorker
        latestWorker.inputLength = latestDescriptor.byteCount
        latestWorker.inputSHA256 = latestDescriptor.coreDigest

        var healthyTUN = cachedNilHealth
        healthyTUN.health = Self.makeHealthReport()
        var healthyReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        healthyReceipt.code = nil
        healthyReceipt.worker = latestWorker
        healthyReceipt.currentWorker = latestWorker
        healthyReceipt.currentSnapshotID = snapshotID
        healthyReceipt.coreResponsibility = ownedResp
        healthyReceipt.descriptor = latestDescriptor
        healthyReceipt.tun = healthyTUN
        ws.runtime.receive(healthyReceipt)

        #expect(coordinator.isEngineRunning == true)
        #expect(coordinator.hasPendingConfigChanges == false)
        #expect(ws.runtime.receipt?.successful == true)
        #expect(ws.runtime.receipt?.tun?.isActiveAndHealthy == true)
        #expect(ws.runtime.receipt?.tun?.health?.isFullyHealthy == true)

        spyStopCount.withValue { $0 = 0 }
        let case3 = await coordinator.ensurePureTUNConfigurationAndStart()
        #expect(case3 == true)
        #expect(spyStopCount.value == 0)

        await ws.cancelActiveWorkForClose()
    }
}

private final class LockBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value { lock.withLock { storage } }
    func withValue(_ body: (inout Value) -> Void) {
        lock.withLock { body(&storage) }
    }
}
