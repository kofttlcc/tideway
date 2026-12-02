import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeTransport

@Suite("v20.11 Live Connections Observation Resilience & Log Pruning Tests", .serialized)
struct V2011ObservationResilienceTests {
    private static func makeTempDir(_ prefix: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2011", label: prefix)
    }

    private static func makeLogEventFrame(lines: [(level: UInt64, text: String)], reset: Bool = false) -> Data {
        var out = Data()
        for item in lines {
            let entry = ProtoMessage.field(1, item.level) + ProtoMessage.field(2, item.text)
            out += ProtoMessage.field(1, entry)
        }
        if reset {
            out += ProtoMessage.field(2, UInt64(1))
        }
        return out
    }

    private static func makeConnectionBody(
        id: String,
        domain: String = "api.example.com",
        destination: String = "93.184.216.34:443",
        createdAt: UInt64,
        closedAt: UInt64 = 0,
        uplink: UInt64,
        downlink: UInt64,
        processPath: String = "/Applications/Safari.app/Contents/MacOS/Safari"
    ) -> Data {
        let proc = ProtoMessage.field(1, UInt64(1234))
            + ProtoMessage.field(2, UInt64(501))
            + ProtoMessage.field(4, processPath)
        var raw = Data()
        raw += ProtoMessage.field(1, id)
        raw += ProtoMessage.field(2, "tun-in")
        raw += ProtoMessage.field(3, "tun")
        raw += ProtoMessage.field(5, "tcp")
        raw += ProtoMessage.field(6, "198.18.0.1:53000")
        raw += ProtoMessage.field(7, destination)
        raw += ProtoMessage.field(8, domain)
        raw += ProtoMessage.field(12, createdAt)
        if closedAt > 0 {
            raw += ProtoMessage.field(13, closedAt)
        }
        raw += ProtoMessage.field(16, uplink)
        raw += ProtoMessage.field(17, downlink)
        raw += ProtoMessage.field(18, "route_final")
        raw += ProtoMessage.field(19, "ProxyNode")
        raw += ProtoMessage.field(21, Data("ProxyNode".utf8))
        raw += ProtoMessage.field(21, Data("Proxy".utf8))
        raw += ProtoMessage.field(22, proc)
        return raw
    }

    private static func makeAPIEvent(method: String, payload: Data, sequence: UInt64, at: Date = Date()) -> NativeAPIEvent {
        NativeAPIEvent(
            id: UUID(),
            method: method,
            length: payload.count,
            digest: NativeWire.digest(payload),
            at: at,
            sequence: sequence
        )
    }

    @Test("TidewayLogPruner enforces line and byte ring-buffer caps without byte-count drift")
    func logPrunerLineAndByteCaps() {
        var logs: [String] = []
        var bytes = 0

        // 1. Empty input is a no-op.
        let r0 = TidewayLogPruner.appendAndPrune(lines: [], into: &logs, displayedBytes: &bytes)
        #expect(r0 == 0)
        #expect(logs.isEmpty)
        #expect(bytes == 0)

        // 2. Append 4,200 lines -> exceeds defaultSoftLineCap (4,000), trims to defaultTargetLineCap (3,000).
        let batch1 = (0..<4_200).map { "[4] line-\($0)" }
        let r1 = TidewayLogPruner.appendAndPrune(lines: batch1, into: &logs, displayedBytes: &bytes)
        let countAfterLinePrune = logs.count
        let firstKept = logs.first
        let lastKept = logs.last
        let expectedBytes1 = logs.reduce(0) { $0 + TidewayLogPruner.estimatedByteCost(of: $1) }
        #expect(r1 == 1_200)
        #expect(countAfterLinePrune == 3_000)
        #expect(firstKept == "[4] line-1200")
        #expect(lastKept == "[4] line-4199")
        #expect(bytes == expectedBytes1)

        // 3. Byte cap prune with custom thresholds (softByteCap = 10 KB, targetByteCap = 6 KB).
        var byteLogs: [String] = []
        var byteCount = 0
        let kbPayload = String(repeating: "x", count: 1_000)
        let bigBatch = (0..<12).map { "entry-\($0)-" + kbPayload }
        let r2 = TidewayLogPruner.appendAndPrune(
            lines: bigBatch,
            into: &byteLogs,
            displayedBytes: &byteCount,
            softLineCap: 100,
            targetLineCap: 80,
            softByteCap: 10_000,
            targetByteCap: 6_000
        )
        let keptByteLogsCount = byteLogs.count
        let newestEntryPrefix = byteLogs.last.map { String($0.prefix(9)) }
        let recomputedByteCount = byteLogs.reduce(0) { $0 + TidewayLogPruner.estimatedByteCost(of: $1) }
        #expect(r2 > 0)
        #expect(keptByteLogsCount == 5)
        #expect(byteCount <= 6_000)
        #expect(byteCount == recomputedByteCount)
        #expect(newestEntryPrefix == "entry-11-")

        // 4. Single oversized line (> targetByteCap) keeps that 1 newest line, then evicts it when a normal line arrives.
        let giantLine = "giant-" + String(repeating: "Z", count: 8_000)
        _ = TidewayLogPruner.appendAndPrune(
            lines: [giantLine],
            into: &byteLogs,
            displayedBytes: &byteCount,
            softLineCap: 100,
            targetLineCap: 80,
            softByteCap: 7_000,
            targetByteCap: 6_000
        )
        let countWithGiant = byteLogs.count
        let giantCost = TidewayLogPruner.estimatedByteCost(of: giantLine)
        #expect(countWithGiant == 1)
        #expect(byteCount == giantCost)

        _ = TidewayLogPruner.appendAndPrune(
            lines: ["normal-tail"],
            into: &byteLogs,
            displayedBytes: &byteCount,
            softLineCap: 100,
            targetLineCap: 80,
            softByteCap: 7_000,
            targetByteCap: 6_000
        )
        let countAfterTail = byteLogs.count
        let tailLine = byteLogs.first
        let tailCost = TidewayLogPruner.estimatedByteCost(of: "normal-tail")
        #expect(countAfterTail == 1)
        #expect(tailLine == "normal-tail")
        #expect(byteCount == tailCost)
    }

    @Test("NativeAppObservation survives >48 MiB continuous SubscribeLog stream without throwing 32 MiB resourceUnavailable")
    @MainActor
    func observationSurvivesOvernightLogStreamAbove32MiB() async throws {
        let obs = NativeAppObservation()
        let chunkPayload = String(repeating: "A", count: 4_000)

        // 250 frames * 50 lines * ~4 KB = ~50 MiB (> 32 MiB NativeAPIHub.byteBudget), yielding periodically on MainActor.
        for frameIdx in 0..<250 {
            let lines = (0..<50).map { lineIdx in
                (level: UInt64(4), text: "\u{001B}[32mframe-\(frameIdx)-line-\(lineIdx)-\(chunkPayload)\u{001B}[0m")
            }
            let frameBytes = Self.makeLogEventFrame(lines: lines)
            let event = Self.makeAPIEvent(method: "SubscribeLog", payload: frameBytes, sequence: UInt64(frameIdx + 1))
            try obs.ingestForTesting(event, bytes: frameBytes)
            if frameIdx % 10 == 9 {
                await Task.yield()
            }
        }

        let logCount = obs.logs.count
        let retainedBytes = obs.retainedDisplayedLogBytes
        let lastLinePrefix = obs.logs.last.map { String($0.prefix(24)) }
        let containsEscape = obs.logs.last?.contains("\u{001B}") ?? true
        #expect(logCount <= TidewayLogPruner.defaultSoftLineCap)
        #expect(logCount > 0)
        #expect(retainedBytes <= TidewayLogPruner.defaultSoftByteCap)
        #expect(lastLinePrefix == "[4] frame-249-line-49-AA")
        #expect(containsEscape == false)

        // Reset flag clears previous ring buffer and replaces cleanly.
        let resetBytes = Self.makeLogEventFrame(lines: [(4, "fresh-after-reset")], reset: true)
        try obs.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeLog", payload: resetBytes, sequence: 251),
            bytes: resetBytes
        )
        let countAfterReset = obs.logs.count
        let firstAfterReset = obs.logs.first
        #expect(countAfterReset == 1)
        #expect(firstAfterReset == "[4] fresh-after-reset")
    }

    @Test("NativeAppObservation SubscribeConnections delivers incremental deltas, prunes closed >4000, and conserves 100% cumulative bytes")
    @MainActor
    func subscribeConnectionsIncrementalDeltaAndClosedPruningConservation() async throws {
        let dir = try Self.makeTempDir("conn-delta-conservation")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        _ = ws.tideway
        let startupFailure = ws.failure
        #expect(startupFailure == nil)

        var deliveredBatchSizes: [Int] = []
        let originalCallback = ws.runtime.observation.onConnectionsUpdated
        ws.runtime.observation.onConnectionsUpdated = { batch in
            deliveredBatchSizes.append(batch.count)
            originalCallback?(batch)
        }

        // 1. Initial Reset frame with 2 active connections + 4,200 closed connections.
        var initialEventsData = Data()
        for idx in 0..<2 {
            let body = Self.makeConnectionBody(
                id: "active-\(idx)",
                createdAt: UInt64(1_700_000_000_000 + idx),
                uplink: 1_000,
                downlink: 2_000
            )
            let item = ProtoMessage.field(2, "active-\(idx)") + ProtoMessage.field(3, body)
            initialEventsData += ProtoMessage.field(1, item)
        }
        for idx in 0..<4_200 {
            let id = "closed-\(idx)"
            let body = Self.makeConnectionBody(
                id: id,
                createdAt: UInt64(1_700_000_010_000 + idx),
                closedAt: UInt64(1_700_000_020_000 + idx),
                uplink: 100,
                downlink: 300
            )
            let item = ProtoMessage.field(2, id) + ProtoMessage.field(3, body)
            initialEventsData += ProtoMessage.field(1, item)
        }
        initialEventsData += ProtoMessage.field(2, UInt64(1)) // Reset = true

        try ws.runtime.observation.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeConnections", payload: initialEventsData, sequence: 1),
            bytes: initialEventsData
        )

        let retainedAfterInitial = ws.runtime.observation.connections.count
        let activeAfterInitial = ws.runtime.observation.activeConnections.count
        let firstBatchSize = deliveredBatchSizes.first ?? -1
        #expect(firstBatchSize == 4_202)
        #expect(retainedAfterInitial == 3_000)
        #expect(activeAfterInitial == 2)

        // 2. Delta frame updating only active-0 twice in the same frame (+500/+1000 then +250/+500).
        // Delta callback must receive ONLY the 1 touched connection (not 3,000 retained entries!).
        let deltaItem1 = ProtoMessage.field(2, "active-0")
            + ProtoMessage.field(4, UInt64(500))
            + ProtoMessage.field(5, UInt64(1_000))
        let deltaItem2 = ProtoMessage.field(2, "active-0")
            + ProtoMessage.field(4, UInt64(250))
            + ProtoMessage.field(5, UInt64(500))
        let deltaFrame = ProtoMessage.field(1, deltaItem1) + ProtoMessage.field(1, deltaItem2)

        try ws.runtime.observation.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeConnections", payload: deltaFrame, sequence: 2),
            bytes: deltaFrame
        )

        let secondBatchSize = deliveredBatchSizes.count >= 2 ? deliveredBatchSizes[1] : -1
        let active0Up = ws.runtime.observation.connections["active-0"]?.uplink
        let active0Down = ws.runtime.observation.connections["active-0"]?.downlink
        #expect(secondBatchSize == 1)
        #expect(active0Up == 1_750)
        #expect(active0Down == 3_500)

        let cumSnap = ws.tideway.statsSnapshot(for: .cumulative)
        let isConserved = cumSnap.isConserved
        let totalUp = cumSnap.totalUploadBytes
        let totalDown = cumSnap.totalDownloadBytes
        let totalConns = cumSnap.connectionCount
        // Expected Up: 4,200 * 100 + 1,750 + 1,000 = 422,750
        // Expected Down: 4,200 * 300 + 3,500 + 2,000 = 1,265,500
        #expect(isConserved == true)
        #expect(totalUp == 422_750)
        #expect(totalDown == 1_265_500)
        #expect(totalConns == 4_202)

        await ws.cancelActiveWorkForClose()
    }

    @Test("Watchdog and Coordinator heal dead observation channels across periodic/disconnect/UI paths without looping on grpc16")
    @MainActor
    func watchdogAndCoordinatorHealDisconnectedObservation() async throws {
        // 1. Verify recoverable vs non-recoverable disconnect code classification.
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("resourceUnavailable") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("apiDisconnected") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("staleBinding") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("eventIncomplete") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("eventExpired") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("noEffectiveWorker") == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("grpc16") == false)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("listenerMappingRequired") == false)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("apiConfigurationUnavailable") == false)

        // 2. Watchdog heals dead observation during healthy .channelDisconnected, .periodic, and .manual audits,
        //    and performs ZERO reconnect calls when observation is already live.
        let wdDir = try Self.makeTempDir("watchdog-obs-heal")
        defer { try? FileManager.default.removeItem(at: wdDir) }

        var obsLive = false
        var reconnectCalls = 0
        let cleanHealth = NativeTUNHealthReport(
            helperReachable: true,
            leaseActive: true,
            workerAlive: true,
            utunFDOwned: true,
            utunInterfaceUp: true,
            utunAddressMatched: true,
            routesIntact: true,
            dnsIntact: true,
            pfAnchorIntact: true,
            networkScopeChanged: false,
            otherVPNConflict: false,
            utunName: "utun7",
            detail: nil
        )

        let watchdog = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: wdDir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: wdDir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent"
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
                isObservationLive: { obsLive },
                reconnectObservation: {
                    reconnectCalls += 1
                    obsLive = true
                },
                queryHealth: { cleanHealth },
                repairInPlace: { cleanHealth },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { true },
                rebuildTUN: { true },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        defer { watchdog.stopForTermination() }
        watchdog.recordEngineStarted()

        // Observation dropped while 6-layer TUN health remained 100% green -> .periodic heals it!
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(reconnectCalls == 1)
        #expect(obsLive == true)
        let wdPhase1 = watchdog.phase
        #expect(wdPhase1 == .healthy)

        // Subsequent .periodic check while obsLive == true -> 0 extra reconnect calls!
        await watchdog.performAuditAndHeal(trigger: .periodic)
        #expect(reconnectCalls == 1)

        // Simulate channel disconnect ("resourceUnavailable") -> .channelDisconnected heals it immediately!
        obsLive = false
        watchdog.handleObservationChannelDisconnected(code: "resourceUnavailable")
        let wdReconnectDeadline = ContinuousClock.now + .seconds(2)
        while (reconnectCalls < 2 || !obsLive) && ContinuousClock.now < wdReconnectDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reconnectCalls == 2)
        #expect(obsLive == true)

        // 3. Watchdog-DISABLED Coordinator auto-reconnect (e.g. non-TUN Mixed Proxy or Watchdog turned off).
        let coordDir = try Self.makeTempDir("coord-obs-heal")
        defer { try? FileManager.default.removeItem(at: coordDir) }

        let previousBackoff = TidewayConfigCoordinator.observationReconnectBackoffSeconds
        TidewayConfigCoordinator.observationReconnectBackoffSeconds = [0.03, 0.05]
        defer { TidewayConfigCoordinator.observationReconnectBackoffSeconds = previousBackoff }

        let ws = NativeAppWorkspace(dataRoot: coordDir)
        await ws.start()
        _ = ws.tideway.watchdog.setAlwaysOnProxy(false)
        _ = ws.tideway.watchdog.setWatchdogEnabled(false)

        // Simulate running worker receipt on runtime.
        let sessionID = UUID()
        let workerID = UUID()
        var runningReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        let workerReceipt = NativeProcessReceipt(
            pid: 99999,
            instanceID: workerID,
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: 1_700_000_000,
            bootID: "boot-1",
            inputLength: 100,
            inputSHA256: String(repeating: "c", count: 64),
            cwd: NativeDirectoryPin(path: "/tmp", device: 1, inode: 1),
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
        runningReceipt.worker = workerReceipt
        runningReceipt.currentWorker = workerReceipt
        ws.runtime.receive(runningReceipt)
        let isRunning = ws.tideway.isEngineRunning
        #expect(isRunning == true)

        var coordReconnectAttempts = 0
        ws.tideway.observationReconnectAttemptHookForTesting = {
            coordReconnectAttempts += 1
        }

        // Non-recoverable grpc16 must NOT schedule retry loop.
        ws.runtime.observation.onChannelDisconnected?("grpc16")
        try await Task.sleep(for: .milliseconds(120))
        #expect(coordReconnectAttempts == 0)

        // Recoverable resourceUnavailable MUST schedule bounded retry even with Watchdog disabled!
        ws.runtime.observation.onChannelDisconnected?("resourceUnavailable")
        let coordRetryDeadline = ContinuousClock.now + .seconds(2)
        while coordReconnectAttempts < 2 && ContinuousClock.now < coordRetryDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(coordReconnectAttempts == 2)

        // Navigating to .connections tab while !observation.live triggers immediate ensureObservationConnectedIfNeeded()!
        coordReconnectAttempts = 0
        ws.tideway.selectedTab = .connections
        let tabNavDeadline = ContinuousClock.now + .seconds(2)
        while coordReconnectAttempts < 1 && ContinuousClock.now < tabNavDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(coordReconnectAttempts >= 1)

        ws.tideway.cancelObservationAutoReconnect()
        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()
    }

    @Test("Stateful upgrade on isolated copy of real user dataRoot preserves profile, cumulative stats, st_dev shift, and ignores legacy selection files")
    @MainActor
    func statefulUpgradeIsolatedCopyPreservesStatsStDevShiftAndResignDigest() async throws {
        let isolatedRoot = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2011", label: "stateful")
        defer { APFSCoWTestSupport.removeTreeForce(isolatedRoot) }

        let fm = FileManager.default
        let realHostRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TidewayNativeEditor", isDirectory: true)

        var copiedRealHostData = false
        let liveDocConfigURL = realHostRoot.appendingPathComponent("documents/26441E3F-CD3C-4CE1-809D-F0491DBD8346/work/config.jsonc")
        let seedConfigBytes: Data
        if fm.fileExists(atPath: liveDocConfigURL.path),
           let realBytes = try? Data(contentsOf: liveDocConfigURL),
           !realBytes.isEmpty {
            seedConfigBytes = realBytes
        } else {
            seedConfigBytes = Data(#"{"log":{"level":"info"},"services":[{"type":"api","tag":"tideway-api","listen":"127.0.0.1","listen_port":19090}],"inbounds":[{"type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":7890}],"outbounds":[{"type":"direct","tag":"DIRECT"}]}"#.utf8)
        }

        do {
            let wsSeed = NativeAppWorkspace(dataRoot: isolatedRoot)
            await wsSeed.start()
            try await wsSeed.createAndActivateDocument(
                bytes: seedConfigBytes,
                name: "real-tun-e2e",
                origin: isolatedRoot.appendingPathComponent("real-tun-e2e.jsonc").path,
                workDirectory: nil,
                autoSaveScaffolding: false
            )
            try await wsSeed.save()
            await wsSeed.cancelActiveWorkForClose()
        }

        if fm.fileExists(atPath: realHostRoot.appendingPathComponent("tideway-traffic-stats-v1.json").path) {
            for item in [
                "tideway-traffic-stats-v1.json",
                "guardian-preferences.json",
                "watchdog-events.json",
                "native-version-selection-v1.json"
            ] {
                let src = realHostRoot.appendingPathComponent(item)
                let dst = isolatedRoot.appendingPathComponent(item)
                if fm.fileExists(atPath: src.path) {
                    let bytes = try Data(contentsOf: src)
                    try bytes.write(to: dst, options: .atomic)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
                }
            }
            copiedRealHostData = true
        } else {
            // Fallback seed for clean CI hosts without ~/Library/Application Support/TidewayNativeEditor
            let seedStore = try TidewayTrafficStatsStore(dataRoot: isolatedRoot, flushDebounceInterval: 0)
            seedStore.startNewSession()
            try seedStore.ingest(
                sessionID: "seed-session",
                connections: [
                    TidewayTrafficConnectionSample(
                        id: "seed-1",
                        uploadBytes: 100_000,
                        downloadBytes: 500_000,
                        processPath: "/usr/bin/curl",
                        processDisplayName: "curl",
                        isSystemBoundary: false,
                        domain: "example.com",
                        destination: "93.184.216.34:443",
                        rule: "FINAL",
                        outbound: "Proxy",
                        chain: ["Proxy"],
                        network: "tcp",
                        createdAt: Date(timeIntervalSinceNow: -60),
                        closedAt: Date(timeIntervalSinceNow: -30)
                    )
                ],
                flushImmediately: true
            )
        }

        // Path 1: Overwrite upgrade reopen + live connection ingestion on top of existing watermarks.
        let ws1 = NativeAppWorkspace(dataRoot: isolatedRoot)
        await ws1.start()
        _ = ws1.tideway
        let ws1Failure = ws1.failure
        let hasActiveDoc = ws1.activeDocument != nil
        let baselineStats = ws1.tideway.statsSnapshot(for: .cumulative)
        let baseUp = baselineStats.totalUploadBytes
        let baseDown = baselineStats.totalDownloadBytes
        #expect(ws1Failure == nil)
        #expect(hasActiveDoc == true)
        #expect(baseDown > 0)
        if copiedRealHostData {
            #expect(baseUp > 100_000_000)
            #expect(baseDown > 500_000_000)
        }

        let newConnBody = Self.makeConnectionBody(
            id: "upgrade-live-\(UUID().uuidString)",
            createdAt: 1_795_530_000_000,
            uplink: 5_000,
            downlink: 15_000
        )
        let newConnFrame = ProtoMessage.field(
            1,
            ProtoMessage.field(2, "upgrade-live") + ProtoMessage.field(3, newConnBody)
        )
        try ws1.runtime.observation.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeConnections", payload: newConnFrame, sequence: 1),
            bytes: newConnFrame
        )
        ws1.tideway.flushTrafficStats()

        let updatedStats = ws1.tideway.statsSnapshot(for: .cumulative)
        let updatedUp = updatedStats.totalUploadBytes
        let updatedDown = updatedStats.totalDownloadBytes
        #expect(updatedUp == baseUp + 5_000)
        #expect(updatedDown == baseDown + 15_000)

        let activeDocID = try #require(ws1.activeDocument?.id)
        ws1.tideway.cancelObservationAutoReconnect()
        ws1.tideway.watchdog.stopForTermination()
        await ws1.cancelActiveWorkForClose()

        // Path 2: Cross-reboot APFS st_dev shift on isolated copy's workspace store.
        let docFolder = isolatedRoot.appendingPathComponent("documents/\(activeDocID.uuidString)", isDirectory: true)
        func shiftDeviceRecursive(_ value: Any) -> Any {
            if var dict = value as? [String: Any] {
                if let dev = dict["device"] as? UInt64 {
                    dict["device"] = dev ^ 4
                }
                for (k, v) in dict where k != "device" {
                    dict[k] = shiftDeviceRecursive(v)
                }
                return dict
            }
            if let array = value as? [Any] {
                return array.map { shiftDeviceRecursive($0) }
            }
            return value
        }
        if let enumerator = fm.enumerator(at: docFolder, includingPropertiesForKeys: [.isRegularFileKey]) {
            while let fileURL = enumerator.nextObject() as? URL {
                guard ["current-ready.json", "work-confirmed.json"].contains(fileURL.lastPathComponent)
                    || (fileURL.path.contains("/sync-proofs/") && fileURL.pathExtension == "json") else { continue }
                let parsed = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL))
                let mutated = shiftDeviceRecursive(parsed)
                let encoded = try JSONSerialization.data(withJSONObject: mutated, options: [.sortedKeys, .withoutEscapingSlashes])
                _ = chmod(fileURL.path, 0o600)
                try encoded.write(to: fileURL, options: .atomic)
                _ = chmod(fileURL.path, 0o400)
            }
        }

        // Path 3: Legacy native-version-selection-v1.json & ui-form-selections-v1.json (even stale/corrupt) are gracefully ignored.
        let versionSelURL = isolatedRoot.appendingPathComponent("native-version-selection-v1.json")
        if fm.fileExists(atPath: versionSelURL.path),
           var selObj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: versionSelURL))) as? [String: Any] {
            selObj["manifestDigest"] = String(repeating: "f", count: 64)
            let staleSelBytes = try JSONSerialization.data(withJSONObject: selObj, options: [.sortedKeys])
            try DurableFile.write(staleSelBytes, to: versionSelURL)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: versionSelURL.path)
        } else {
            try DurableFile.write(Data("{\"corrupt\":".utf8), to: versionSelURL)
        }
        try DurableFile.write(Data("{\"corrupt\":".utf8), to: docFolder.appendingPathComponent("ui-form-selections-v1.json"))

        let ws2 = NativeAppWorkspace(dataRoot: isolatedRoot)
        await ws2.start()
        _ = ws2.tideway
        let ws2Failure = ws2.failure
        let ws2DocID = ws2.activeDocument?.id
        let ws2WorkSyncKnown = ws2.editor.workspaceWorkSyncKnown
        let postUpgradeDown = ws2.tideway.statsSnapshot(for: .cumulative).totalDownloadBytes
        #expect(ws2Failure == nil)
        #expect(ws2DocID == activeDocID)
        #expect(ws2WorkSyncKnown == true)
        #expect(postUpgradeDown == baseDown + 15_000)

        ws2.tideway.cancelObservationAutoReconnect()
        ws2.tideway.watchdog.stopForTermination()
        await ws2.cancelActiveWorkForClose()
    }

    @Test("Single-stream SubscribeConnections/SubscribeStatus disconnect invalidates channel for auto-heal while non-recoverable stream gRPC code surfaces without looping")
    @MainActor
    func singleStreamDeathInvalidatesChannelAndNonRecoverableStreamCodeStaysVisible() async throws {
        // 1. Stream disconnect classification.
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("apiDisconnected") == true)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("apiUnconfirmed") == true)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("apiPeerUnconfirmed") == true)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("grpc14") == true)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("grpc12") == false)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("grpc16") == false)
        #expect(NativeAppObservation.isRecoverableStreamDisconnect("listenerMappingRequired") == false)

        // 2. NativeAPIHub publishes apiDisconnected when an uncancelled stream receives CancellationError (e.g. deadline),
        //    and stays silent when callerCancelled == true.
        let dummyRevision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: String(repeating: "a", count: 64),
            sidecarDigest: String(repeating: "b", count: 64),
            assetBaseDigest: String(repeating: "c", count: 64)
        )
        let dummyBinding = NativeAPIBinding(
            snapshotID: UUID(),
            workerID: UUID(),
            revision: dummyRevision,
            sourceDigest: String(repeating: "a", count: 64)
        )
        let dummyEndpoint = NativeAPIEndpoint(
            choice: NativeAPIChoice(id: "api-0", label: "api", availability: "available"),
            port: 19090,
            ipv6: false,
            secret: ""
        )
        let hub = NativeAPIHub(binding: dummyBinding, endpoint: dummyEndpoint)
        await hub.reportFailureForTesting("SubscribeConnections", error: CancellationError(), callerCancelled: true)
        let afterCallerCancel = await hub.poll()
        #expect(afterCallerCancel.0.isEmpty)

        await hub.reportFailureForTesting("SubscribeConnections", error: CancellationError(), callerCancelled: false)
        let afterDeadlineCancel = await hub.poll()
        let publishedMethod = afterDeadlineCancel.0.first?.method
        let publishedCode = afterDeadlineCancel.0.first?.code
        #expect(afterDeadlineCancel.0.count == 1)
        #expect(publishedMethod == "SubscribeConnections")
        #expect(publishedCode == "apiDisconnected")
        await hub.close()

        // 3. NativeAppObservation.ingest throws on recoverable SubscribeConnections / SubscribeStatus disconnect
        //    so poll() tears down the half-dead channel and triggers onChannelDisconnected auto-heal.
        let obs = NativeAppObservation()
        let liveChan = UUID()
        obs.seedStateForTesting(binding: dummyBinding, channel: liveChan)
        #expect(obs.live == true)

        var disconnectedEvent = Self.makeAPIEvent(method: "SubscribeConnections", payload: Data("dropped".utf8), sequence: 1)
        disconnectedEvent.code = "apiDisconnected"
        var threwDisconnect = false
        do {
            try obs.ingestForTesting(disconnectedEvent, bytes: Data("dropped".utf8))
        } catch let failure as NativeRuntimeFailure {
            threwDisconnect = (failure.code == "apiDisconnected")
        }
        #expect(threwDisconnect == true)

        var grpc14StatusEvent = Self.makeAPIEvent(method: "SubscribeStatus", payload: Data("unavailable".utf8), sequence: 2)
        grpc14StatusEvent.code = "grpc14"
        var threwGrpc14 = false
        do {
            try obs.ingestForTesting(grpc14StatusEvent, bytes: Data("unavailable".utf8))
        } catch let failure as NativeRuntimeFailure {
            threwGrpc14 = (failure.code == "grpc14")
        }
        #expect(threwGrpc14 == true)

        // 4. Non-recoverable gRPC code (e.g. grpc12 UNIMPLEMENTED) on SubscribeConnections does NOT throw into a loop,
        //    yet exposes connectionsStreamUnavailableCode so UI displays diagnostic + manual resync button.
        var unimplementedEvent = Self.makeAPIEvent(method: "SubscribeConnections", payload: Data("unimplemented".utf8), sequence: 3)
        unimplementedEvent.code = "grpc12"
        try obs.ingestForTesting(unimplementedEvent, bytes: Data("unimplemented".utf8))
        let unimplCode = obs.connectionsStreamUnavailableCode
        #expect(obs.live == true)
        #expect(unimplCode == "grpc12")
    }

    @Test("Auto-reconnect blocker stops 8s Watchdog/Runtime loops on grpc16, no-API, multi-API, and dynamic mapping while allowing listenerUnobserved, digest reload, and force resync")
    @MainActor
    func shouldBlockAutoReconnectStopsWatchdogLoopAndAllowsReloadAndForceResync() async throws {
        let dir = try Self.makeTempDir("blocker-and-watchdog-grpc16")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        _ = ws.tideway

        let worker1 = UUID()
        let worker2 = UUID()
        let digest1 = String(repeating: "1", count: 64)
        let digest2 = String(repeating: "2", count: 64)
        let rev = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: digest1,
            sidecarDigest: digest1,
            assetBaseDigest: digest1
        )
        let binding1 = NativeAPIBinding(snapshotID: UUID(), workerID: worker1, revision: rev, sourceDigest: digest1)
        let obs = ws.runtime.observation

        // (a) No API service (choices.isEmpty, binding != nil) -> blocked on same (worker1, digest1), allowed on digest2 (inPlaceReload) or worker2!
        obs.seedStateForTesting(binding: binding1, channel: nil, choices: [])
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest1) == true)
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest2) == false)
        #expect(obs.shouldBlockAutoReconnect(workerID: worker2, sourceDigest: digest1) == false)

        // (b) Dynamic listener mapping uncertain (choices.count == 1, !listeners.isEmpty, mappingConfirmed == false) -> blocked!
        let uncertainChoice = NativeAPIChoice(id: "c1", label: "api", availability: "mappingUnknown", candidateCount: 2, mappingConfirmed: false)
        let listener1 = NativeAPIListenerChoice(id: "l1", host: "127.0.0.1", port: 19090, ipv6: false, display: "127.0.0.1:19090", connectionHost: "127.0.0.1")
        obs.seedStateForTesting(binding: binding1, channel: nil, choices: [uncertainChoice], listeners: [listener1])
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest1) == true)

        // (c) Listener not yet observed right after core startup (choices.count == 1, listeners.isEmpty) -> NOT blocked (must retry)!
        let unobservedChoice = NativeAPIChoice(id: "c1", label: "api", availability: "listenerUnobserved", candidateCount: 0, mappingConfirmed: false)
        obs.seedStateForTesting(binding: binding1, channel: nil, choices: [unobservedChoice], listeners: [])
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest1) == false)

        // (d) grpc16 on same binding -> blocked for automatic reconnect, AND Watchdog-ENABLED coordinator ignores grpc16 disconnect!
        obs.seedStateForTesting(binding: binding1, channel: nil, choices: [unobservedChoice], listeners: [listener1], errors: ["channel": "grpc16"])
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest1) == true)
        #expect(obs.shouldBlockAutoReconnect(workerID: worker1, sourceDigest: digest2) == false)

        var wdReconnectCalls = 0
        let isolatedWD = TidewayTUNWatchdogCoordinator(
            store: TidewayGuardianStore(dataRoot: dir),
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                protectedExecutablePath: "/nonexistent"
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
                isObservationLive: { false },
                reconnectObservation: { wdReconnectCalls += 1 },
                queryHealth: {
                    NativeTUNHealthReport(
                        helperReachable: true,
                        leaseActive: true,
                        workerAlive: true,
                        utunFDOwned: true,
                        utunInterfaceUp: true,
                        utunAddressMatched: true,
                        routesIntact: true,
                        dnsIntact: true,
                        pfAnchorIntact: true,
                        networkScopeChanged: false,
                        otherVPNConflict: false,
                        utunName: "utun7",
                        detail: nil
                    )
                },
                repairInPlace: {
                    NativeTUNHealthReport(
                        helperReachable: true,
                        leaseActive: true,
                        workerAlive: true,
                        utunFDOwned: true,
                        utunInterfaceUp: true,
                        utunAddressMatched: true,
                        routesIntact: true,
                        dnsIntact: true,
                        pfAnchorIntact: true,
                        networkScopeChanged: false,
                        otherVPNConflict: false,
                        utunName: "utun7",
                        detail: nil
                    )
                },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { true },
                rebuildTUN: { true },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        ws.tideway.replaceWatchdogForTesting(isolatedWD)
        _ = ws.tideway.watchdog.setWatchdogEnabled(true)
        ws.tideway.watchdog.recordEngineStarted()

        let eventsBefore = ws.tideway.watchdog.recentEvents.count
        ws.tideway.handleObservationChannelDisconnected(code: "grpc16")
        try await Task.sleep(for: .milliseconds(50))
        let eventsAfter = ws.tideway.watchdog.recentEvents.count
        #expect(wdReconnectCalls == 0)
        #expect(eventsAfter == eventsBefore)

        // Manual force=true bypasses auto-reconnect blocker when user explicitly clicks "重新同步".
        var runningReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        let workerReceipt = NativeProcessReceipt(
            pid: 88888,
            instanceID: worker1,
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: 1_700_000_000,
            bootID: "boot-1",
            inputLength: 100,
            inputSHA256: digest1,
            cwd: NativeDirectoryPin(path: "/tmp", device: 1, inode: 1),
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
        runningReceipt.worker = workerReceipt
        runningReceipt.currentWorker = workerReceipt
        ws.runtime.receive(runningReceipt)

        var manualAttempts = 0
        ws.tideway.observationReconnectAttemptHookForTesting = {
            manualAttempts += 1
        }
        await ws.tideway.ensureObservationConnectedIfNeeded(force: false)
        #expect(manualAttempts == 0)
        await ws.tideway.ensureObservationConnectedIfNeeded(force: true)
        #expect(manualAttempts == 1)

        ws.tideway.cancelObservationAutoReconnect()
        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()
    }

    @Test("Busy deferral preserves retry budget across apply, idle runtime skips connect, and logBaseSequence + 32 MiB boundary stay exact")
    @MainActor
    func busyDeferralIdleSkipLogSequenceAnd32MiBBoundary() async throws {
        // 1. Monotonic logBaseSequence across prune & reset + single-line <= 32 MiB frame boundary.
        let obs = NativeAppObservation()
        let batch = (0..<4_050).map { (level: UInt64(4), text: "seq-\($0)") }
        let batchBytes = Self.makeLogEventFrame(lines: batch)
        try obs.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeLog", payload: batchBytes, sequence: 1),
            bytes: batchBytes
        )
        let baseAfterPrune = obs.logBaseSequence
        let firstFilteredOffset = obs.filteredLogs.first?.offset
        let lastFilteredOffset = obs.filteredLogs.last?.offset
        #expect(baseAfterPrune == 1_050)
        #expect(firstFilteredOffset == 1_050)
        #expect(lastFilteredOffset == 4_049)

        // Single line whose UTF-8 payload is just under 32 MiB (so line.utf8.count <= 32 MiB, while +32 overhead > 32 MiB)
        // must NOT falsely throw resourceUnavailable!
        let nearLimitText = String(repeating: "Q", count: NativeAPIHub.byteBudget - 12)
        let nearLimitFrame = Self.makeLogEventFrame(lines: [(4, nearLimitText)])
        try obs.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeLog", payload: nearLimitFrame, sequence: 2),
            bytes: nearLimitFrame
        )
        let countAfterNearLimit = obs.logs.count
        #expect(countAfterNearLimit == 1)

        // Follow-up normal line evicts the near-32-MiB line cleanly back under 4 MiB.
        let normalFrame = Self.makeLogEventFrame(lines: [(4, "recovered-small-line")])
        try obs.ingestForTesting(
            Self.makeAPIEvent(method: "SubscribeLog", payload: normalFrame, sequence: 3),
            bytes: normalFrame
        )
        let countAfterSmall = obs.logs.count
        let bytesAfterSmall = obs.retainedDisplayedLogBytes
        #expect(countAfterSmall == 1)
        #expect(bytesAfterSmall < 256)

        // 2. Idle runtime (receipt == nil) must NOT attempt observation.connect or set noEffectiveWorker.
        let dir = try Self.makeTempDir("busy-deferral-idle")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previousBackoff = TidewayConfigCoordinator.observationReconnectBackoffSeconds
        TidewayConfigCoordinator.observationReconnectBackoffSeconds = [0.025, 0.035]
        defer { TidewayConfigCoordinator.observationReconnectBackoffSeconds = previousBackoff }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        _ = ws.tideway.watchdog.setAlwaysOnProxy(false)
        _ = ws.tideway.watchdog.setWatchdogEnabled(false)

        await ws.runtime.reconnectObservationIfNeeded()
        let idleChannelError = ws.runtime.observation.errors["channel"]
        #expect(idleChannelError == nil)

        // 3. Busy deferral during check/apply: while workspace.busy is true across 3 backoff ticks,
        //    retry slots are NOT burned; once busy clears, both retry attempts still fire!
        var runningReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        let workerReceipt = NativeProcessReceipt(
            pid: 77777,
            instanceID: UUID(),
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: 1_700_000_000,
            bootID: "boot-1",
            inputLength: 100,
            inputSHA256: String(repeating: "d", count: 64),
            cwd: NativeDirectoryPin(path: "/tmp", device: 1, inode: 1),
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
        runningReceipt.worker = workerReceipt
        runningReceipt.currentWorker = workerReceipt
        ws.runtime.receive(runningReceipt)

        var deferredAttempts = 0
        ws.tideway.observationReconnectAttemptHookForTesting = {
            deferredAttempts += 1
        }
        ws.perform {
            try await Task.sleep(for: .milliseconds(90))
        }
        ws.tideway.handleObservationChannelDisconnected(code: "resourceUnavailable")
        try await Task.sleep(for: .milliseconds(60))
        // Still busy inside ws.perform -> 0 attempts fired yet, and task is still alive!
        let attemptsWhileBusy = deferredAttempts
        #expect(attemptsWhileBusy == 0)

        // Wait deterministically up to 1.5s for ws.perform to finish and both deferred backoff attempts to fire.
        let waitDeadline = ContinuousClock.now + .milliseconds(1500)
        while deferredAttempts < 2 && ContinuousClock.now < waitDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        // After ws.perform finished, both backoff attempts fired without having been burned during busy!
        #expect(deferredAttempts == 2)

        ws.tideway.cancelObservationAutoReconnect()
        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()
    }
}
