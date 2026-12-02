import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeTransport
@testable import TidewayTUNCore

@Suite("V21 Event-Driven Watchdog & Continuous Double Apply/Rollback Lock Release")
struct V21WatchdogEventDrivenLockTests {
    private final class MockRunner: LaunchAgentCommandRunner, @unchecked Sendable {
        func runLaunchctl(_ arguments: [String]) throws -> (exitCode: Int32, output: String) {
            if arguments.first == "bootout" {
                return (3, "No such process")
            }
            return (0, "")
        }
    }

    private static func makeReport(healthy: Bool) -> NativeTUNHealthReport {
        NativeTUNHealthReport(
            helperReachable: healthy,
            leaseActive: healthy,
            workerAlive: healthy,
            utunFDOwned: healthy,
            utunInterfaceUp: healthy,
            utunAddressMatched: healthy,
            routesIntact: healthy,
            dnsIntact: healthy,
            pfAnchorIntact: healthy,
            networkScopeChanged: false,
            otherVPNConflict: false,
            utunName: healthy ? "utun9" : nil,
            missingRouteKeys: healthy ? [] : ["default"],
            repairedComponents: [],
            wakeGraceActive: false,
            detail: healthy ? nil : "simulated-degraded"
        )
    }

    @Test("Watchdog defaults to 60s event-driven cadence and performs zero idle polling when disabled")
    @MainActor
    func eventDrivenWatchdogZeroIdleSpinAndDefaultCadence() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v21", label: "watchdog-idle")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let store = TidewayGuardianStore(dataRoot: dir)
        let defaultPrefs = store.loadPreferences()
        let defaultInterval = defaultPrefs.watchdogIntervalSeconds
        #expect(defaultInterval >= 60)

        var healthCalls = 0
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockRunner()
        )
        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { Date(timeIntervalSince1970: 1_760_000_000) },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: {
                healthCalls += 1
                return Self.makeReport(healthy: true)
            },
            repairInPlace: { Self.makeReport(healthy: true) },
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
        _ = watchdog.setWatchdogEnabled(false)
        await watchdog.performAuditAndHeal(trigger: .periodic)

        let phase = watchdog.phase
        #expect(phase == .standby)
        #expect(healthCalls == 0)
    }

    @Test("Continuous double apply, failed rollback, and recovery release audit mutex cleanly in defer")
    @MainActor
    func continuousDoubleApplyRollbackAndRecoveryReleaseMutex() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v21", label: "watchdog-lock")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let store = TidewayGuardianStore(dataRoot: dir)
        let manager = TidewayLaunchAgentManager(
            launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
            protectedExecutablePath: "/nonexistent",
            runner: MockRunner()
        )

        var currentHealthy = true
        var failRebuild = false
        var queryCount = 0
        var rebuildCount = 0

        let env = TidewayTUNWatchdogCoordinator.Environment(
            now: { Date(timeIntervalSince1970: 1_760_000_100) },
            isRuntimeAvailable: { true },
            isManagementReady: { true },
            managementBlockedCode: { nil },
            isBusyOrUnsaved: { false },
            isEngineRunning: { true },
            isObservationLive: { true },
            reconnectObservation: {},
            queryHealth: {
                queryCount += 1
                return Self.makeReport(healthy: currentHealthy)
            },
            repairInPlace: {
                if !currentHealthy {
                    throw NativeRuntimeFailure("tunRepairFailed", "simulated repair failure")
                }
                return Self.makeReport(healthy: true)
            },
            notifyWakeToCore: {},
            ensurePureTUNAndStart: { true },
            rebuildTUN: {
                rebuildCount += 1
                return !failRebuild
            },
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
        _ = watchdog.setWatchdogEnabled(true)

        // 1. First healthy audit
        await watchdog.performAuditAndHeal(trigger: .manual)
        let phase1 = watchdog.phase
        #expect(phase1 == .healthy)

        // 2. Degraded + failed repair/rebuild (rollback path must release lock via defer)
        currentHealthy = false
        failRebuild = true
        await watchdog.performAuditAndHeal(trigger: .manual)
        let phase2Degraded = watchdog.phase.isDegraded
        #expect(phase2Degraded == true)
        #expect(rebuildCount >= 1)

        // 3. Recovery audit must NOT deadlock on auditInProgress mutex
        currentHealthy = true
        failRebuild = false
        await watchdog.performAuditAndHeal(trigger: .manual)
        let phase3 = watchdog.phase
        #expect(phase3 == .healthy)
        #expect(queryCount >= 3)
    }
}
