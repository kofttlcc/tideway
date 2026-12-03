import Darwin
import Foundation
import NativeRouteBridge
import Testing
import TidewayTestSupport
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport

private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _uptime: TimeInterval
    private var _wall: Date

    init(uptime: TimeInterval, wall: Date) {
        self._uptime = uptime
        self._wall = wall
    }

    var uptime: TimeInterval { lock.withLock { _uptime } }
    var wall: Date { lock.withLock { _wall } }

    func advance(wall deltaWall: TimeInterval, uptime deltaUptime: TimeInterval) {
        lock.withLock {
            _wall = _wall.addingTimeInterval(deltaWall)
            _uptime += deltaUptime
        }
    }
}

private final class MockTUNWorker: NativeWorker, @unchecked Sendable {
    let instanceID = UUID()
    private let lock = NSLock()
    private var _running: Bool = true
    private var _cleanupConfirmed: Bool = false
    private var _stopCount: Int = 0
    private var _receipt: NativeProcessReceipt

    init(directory: NativeDirectoryPin) {
        self._receipt = NativeProcessReceipt(
            pid: getpid(),
            instanceID: instanceID,
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: nil,
            bootID: nil,
            inputLength: 128,
            inputSHA256: String(repeating: "c", count: 64),
            cwd: directory,
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
    }

    var running: Bool { lock.withLock { _running } }
    var cleanupConfirmed: Bool { lock.withLock { _cleanupConfirmed } }
    var stopCount: Int { lock.withLock { _stopCount } }
    var diagnostics: String { "mock-tun-worker" }

    func receipt() -> NativeProcessReceipt {
        lock.withLock { _receipt }
    }

    func stop() async -> NativeProcessReceipt {
        lock.withLock {
            _stopCount += 1
            _running = false
            _cleanupConfirmed = true
            _receipt.alive = false
            _receipt.ready = false
            _receipt.reaped = true
            _receipt.exitStatus = 0
            return _receipt
        }
    }

    func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket] { [] }
    func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws {}
    func acceptedAPIPeer(listener: NativeOwnedTCPSocket, localHost: String, localPort: UInt16, remoteHost: String) async throws -> NativeOwnedTCPSocket {
        throw NativeRuntimeFailure("unsupported", "mock")
    }
    func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws {}
    func apiOwnershipProofs() async throws -> [NativeAPIConnectionProof] { [] }
}

private enum SleepHealthFixtures {
    static func makeTempRoot(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "tun-sleep", label: label)
    }

    static func makeService(
        in dir: URL,
        clock: MutableTestClock
    ) throws -> (service: NativeTUNService, diagURL: URL, dirPin: NativeDirectoryPin) {
        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let rootDir = dir.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)

        let coreBinary = URL(fileURLWithPath: "/usr/bin/true")
        let corePin = try NativeCodePin.inspect(coreBinary)
        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        try NativeWire.canonical(manifest).write(to: resources.appendingPathComponent("NativeRuntime.json"))

        let diagURL = dir.appendingPathComponent("tun-sleep-diag.log")
        let service = try NativeTUNService(
            contents: contents,
            root: rootDir,
            core: corePin,
            diagnosticLogURL: diagURL,
            diagnosticLogMaxBytes: 65_536,
            uptimeClock: { clock.uptime },
            wallClock: { clock.wall }
        )
        let dirPin = try NativeFiles.directory(rootDir)
        return (service, diagURL, dirPin)
    }

    static func extractCStringArray<T>(_ storage: T, count: UInt32, maxCount: Int, stride: Int) -> [String] {
        let n = min(Int(count), maxCount)
        guard n > 0 else { return [] }
        return withUnsafeBytes(of: storage) { raw in
            var result: [String] = []
            for i in 0..<n {
                let start = i * stride
                let end = min(raw.count, start + stride)
                guard start < end else { break }
                let text = String(decoding: raw[start..<end].prefix(while: { $0 != 0 }), as: UTF8.self)
                if !text.isEmpty { result.append(text) }
            }
            return result
        }
    }
}

@Suite("NativeTUN Sleep-Wake Immunity, C utun Inspection & Health Audit")
struct NativeTUNSleepAndHealthTests {
    @Test("xt_utun_inspect reads lo0 flags/MTU/addresses and rejects nonexistent utun999")
    func testUtunInspectLoopbackAndMissing() {
        var loState = XTUtunState()
        let loRC = xt_utun_inspect("lo0", &loState)
        #expect(loRC == 0)
        #expect(loState.index > 0)
        let requiredFlags = UInt32(IFF_UP | IFF_RUNNING)
        #expect((loState.flags & requiredFlags) == requiredFlags)
        #expect(loState.mtu > 0)

        let v4 = SleepHealthFixtures.extractCStringArray(loState.ipv4_addrs, count: loState.ipv4_count, maxCount: 8, stride: 64)
        let v6 = SleepHealthFixtures.extractCStringArray(loState.ipv6_addrs, count: loState.ipv6_count, maxCount: 8, stride: 64)
        #expect(v4.contains("127.0.0.1"))
        #expect(v6.contains("::1"))

        var missingState = XTUtunState()
        let missingRC = xt_utun_inspect("utun999", &missingState)
        #expect(missingRC == ENXIO)

        var invalidState = XTUtunState()
        let emptyRC = xt_utun_inspect("", &invalidState)
        #expect(emptyRC == EINVAL)
    }

    @Test("NativeTUNHealthReport computes isFullyHealthy, canRepairInPlace, and blocks repair on otherVPNConflict")
    func testHealthReportComputedPropertiesAndCodable() throws {
        let healthy = NativeTUNHealthReport(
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
            missingRouteKeys: [],
            repairedComponents: [],
            wakeGraceActive: false,
            detail: nil
        )
        #expect(healthy.isFullyHealthy == true)
        #expect(healthy.canRepairInPlace == false)

        var driftedRoutes = healthy
        driftedRoutes.routesIntact = false
        driftedRoutes.missingRouteKeys = ["0.0.0.0/128.0.0.0", "128.0.0.0/128.0.0.0"]
        #expect(driftedRoutes.isFullyHealthy == false)
        #expect(driftedRoutes.canRepairInPlace == true)

        var driftedDNSAndPF = healthy
        driftedDNSAndPF.dnsIntact = false
        driftedDNSAndPF.pfAnchorIntact = false
        #expect(driftedDNSAndPF.isFullyHealthy == false)
        #expect(driftedDNSAndPF.canRepairInPlace == true)

        var scopeChanged = healthy
        scopeChanged.networkScopeChanged = true
        #expect(scopeChanged.isFullyHealthy == true)
        #expect(scopeChanged.canRepairInPlace == true)

        var vpnConflict = driftedRoutes
        vpnConflict.otherVPNConflict = true
        #expect(vpnConflict.isFullyHealthy == false)
        #expect(vpnConflict.canRepairInPlace == false)

        var deadWorker = driftedRoutes
        deadWorker.workerAlive = false
        #expect(deadWorker.isFullyHealthy == false)
        #expect(deadWorker.canRepairInPlace == false)

        var lostFD = driftedRoutes
        lostFD.utunFDOwned = false
        #expect(lostFD.isFullyHealthy == false)
        #expect(lostFD.canRepairInPlace == false)

        // Verify NativeTUNResponse wire round-trip preserves health and reflects it in isActiveAndHealthy.
        var response = NativeTUNResponse(
            id: UUID(),
            session: UUID(),
            instance: UUID(),
            command: "health",
            stage: "active",
            journalPhase: "active",
            health: healthy
        )
        let encoded = try NativeTUNWire.encode(response)
        let decoded = try NativeTUNWire.decode(NativeTUNResponse.self, encoded)
        #expect(decoded.health == healthy)
        #expect(decoded.isActiveAndHealthy == true)

        response.health = driftedRoutes
        #expect(response.isActiveAndHealthy == false)
    }

    @Test("NativeTUNLink mutatingCommands classifies repair as mutating and health/wakeNotify as non-mutating")
    func testLinkMutatingCommandClassification() {
        #expect(NativeTUNLink.mutatingCommands.contains("repair"))
        #expect(NativeTUNLink.mutatingCommands.contains("start"))
        #expect(NativeTUNLink.mutatingCommands.contains("reload"))
        #expect(NativeTUNLink.mutatingCommands.contains("stop"))
        #expect(!NativeTUNLink.mutatingCommands.contains("health"))
        #expect(!NativeTUNLink.mutatingCommands.contains("wakeNotify"))
        #expect(!NativeTUNLink.mutatingCommands.contains("status"))
        #expect(!NativeTUNLink.mutatingCommands.contains("heartbeat"))
    }

    @Test("NativeTUNService survives 1-hour sleep jump (+3600s wall, +2s uptime) and extends wake grace (45s heartbeat threshold)")
    func testSleepJumpDoesNotTriggerHeartbeatTimeout() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("sleep-jump")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableTestClock(uptime: 100.0, wall: Date(timeIntervalSince1970: 1_760_100_000))
        let (service, diagURL, dirPin) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        let worker = MockTUNWorker(directory: dirPin)

        await service.installTestLeaseForTesting(worker: worker)

        // Simulate macOS sleeping for 1 hour: wall jumps +3600s, monotonic uptime advances only +2s.
        clock.advance(wall: 3600.0, uptime: 2.0)
        await service.evaluateHeartbeatTickForTesting()

        #expect(worker.stopCount == 0)
        #expect(worker.running == true)
        #expect(await service.hasActiveWorkerForTesting == true)
        #expect(await service.isWakeGraceActiveForTesting == true)

        // Even 16s of awake uptime after wake (18s since last heartbeat) stays protected inside the 20s wake grace.
        clock.advance(wall: 16.0, uptime: 16.0)
        await service.evaluateHeartbeatTickForTesting()

        #expect(worker.stopCount == 0)
        #expect(worker.running == true)
        #expect(await service.hasActiveWorkerForTesting == true)
        #expect(await service.isWakeGraceActiveForTesting == true)

        let logText = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        #expect(logText.contains("event=sleep_wake_detected"))
        #expect(logText.contains("outcome=grace_extended"))

        // Past 20s wake grace AND past 45s heartbeat threshold (18s + 28s = 46s) with no live peer -> real timeout MUST trigger.
        clock.advance(wall: 28.0, uptime: 28.0)
        await service.evaluateHeartbeatTickForTesting()

        #expect(worker.stopCount == 1)
        #expect(worker.running == false)
        #expect(await service.hasActiveWorkerForTesting == false)

        let postTimeoutLog = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        #expect(postTimeoutLog.contains("outcome=heartbeat_lost"))
        #expect(postTimeoutLog.contains("code=tunHeartbeatLost"))
    }

    @Test("NativeTUNService triggers real awake heartbeat timeout (>45s uptime without live peer)")
    func testRealAwakeHeartbeatTimeoutTriggersStopLease() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("awake-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableTestClock(uptime: 500.0, wall: Date(timeIntervalSince1970: 1_760_200_000))
        let (service, diagURL, dirPin) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        let worker = MockTUNWorker(directory: dirPin)

        await service.installTestLeaseForTesting(worker: worker)

        // 44s awake without heartbeat: still within 45s threshold.
        clock.advance(wall: 44.0, uptime: 44.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 0)
        #expect(await service.hasActiveWorkerForTesting == true)

        // +2s awake (46s total, sleepJump = 0): exceeds 45s threshold with no live peer -> stops lease.
        clock.advance(wall: 2.0, uptime: 2.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 1)
        #expect(worker.running == false)
        #expect(await service.hasActiveWorkerForTesting == false)

        let logText = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        #expect(logText.contains("outcome=heartbeat_lost"))
        #expect(logText.contains("code=tunHeartbeatLost"))
    }

    @Test("P0-2 NativeTUNService preserves healthy lease >45s when owning peer is alive, and tears down immediately when peer exits")
    func testLivePeerPreservesLeasePast45sAndDeadPeerTearsDownImmediately() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("live-peer-preserve")
        defer { try? FileManager.default.removeItem(at: dir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let agentBin = dir.appendingPathComponent("test-agent-worker")
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            identifier: "local.tideway.test.livepeer",
            options: "runtime",
            to: agentBin
        )

        let pin = try NativeCodePin.inspect(agentBin)
        let stdinPipe = Pipe()
        let proc = Process()
        proc.executableURL = agentBin
        proc.arguments = ["--mode", "check", "--config", "-"]
        proc.standardInput = stdinPipe
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        defer {
            try? stdinPipe.fileHandleForWriting.close()
            if proc.isRunning {
                proc.terminate()
                proc.waitUntilExit()
            }
        }

        let obs = try ProcessExecutionObservation.observe(
            pid: proc.processIdentifier,
            expectedUID: geteuid(),
            expectedExecutable: agentBin,
            expectedSHA256: pin.sha256,
            expectedCDHash: pin.cdhash,
            expectedRequirement: pin.requirement
        )

        // Verify TTL revalidation cache and preflightPeer on live process
        try obs.revalidate(maxCodeCheckAgeSeconds: 8.0)
        try ProcessExecutionObservation.preflightPeer(pid: proc.processIdentifier, expectedUID: geteuid(), expectedExecutable: agentBin)
        #expect(throws: (any Error).self) {
            try ProcessExecutionObservation.preflightPeer(pid: proc.processIdentifier, expectedUID: geteuid() + 1, expectedExecutable: agentBin)
        }

        let clock = MutableTestClock(uptime: 1000.0, wall: Date(timeIntervalSince1970: 1_760_350_000))
        let (service, diagURL, dirPin) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        let worker = MockTUNWorker(directory: dirPin)
        let ownerID = UUID()
        let peer = NativeTUNPeer(id: ownerID, uid: geteuid(), execution: obs)

        await service.installTestLeaseForTesting(worker: worker, owner: ownerID, peer: peer)

        // Advance 50s (>45s): live peer MUST preserve the TUN lease!
        clock.advance(wall: 50.0, uptime: 50.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 0)
        #expect(worker.running == true)
        #expect(await service.hasActiveWorkerForTesting == true)

        // Advance another 10s (within 30s log throttle): still preserved, single throttled log line.
        clock.advance(wall: 10.0, uptime: 10.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 0)
        #expect(await service.hasActiveWorkerForTesting == true)

        let preservedLog = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        let preservedCount = preservedLog.split(whereSeparator: \.isNewline).filter { $0.contains("outcome=peer_alive_preserved") }.count
        #expect(preservedCount == 1)

        // Terminate the owning peer process: xp_process_recheck MUST fail and trigger immediate teardown!
        proc.terminate()
        proc.waitUntilExit()
        #expect(throws: (any Error).self) {
            try obs.revalidate(maxCodeCheckAgeSeconds: 8.0)
        }

        clock.advance(wall: 1.0, uptime: 1.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 1)
        #expect(worker.running == false)
        #expect(await service.hasActiveWorkerForTesting == false)

        let postExitLog = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        #expect(postExitLog.contains("outcome=agent_exited"))
        #expect(postExitLog.contains("code=agentLossDetected"))
    }

    @Test("P0-1 & P0-2 Async process runner avoids blocking and timeout cleans up child process")
    func testAsyncProcessRunnerAndTimeout() async throws {
        let (status, out) = try await NativeTUNNetwork.runProcessAsync(
            executablePath: "/bin/echo",
            arguments: ["async-pfctl-ok"],
            timeoutSeconds: 5.0
        )
        #expect(status == 0)
        #expect(out.trimmingCharacters(in: .whitespacesAndNewlines) == "async-pfctl-ok")

        var timedOut = false
        do {
            _ = try await NativeTUNNetwork.runProcessAsync(
                executablePath: "/bin/sleep",
                arguments: ["5"],
                timeoutSeconds: 0.15
            )
        } catch let failure as NativeRuntimeFailure {
            timedOut = (failure.code == "processTimeout")
        }
        #expect(timedOut == true)
    }

    @Test("P0-1 NativeTUNLink lease activity balances acquire/release and clears on abortConnection")
    func testNativeTUNLinkLeaseActivityBalancing() {
        let link = NativeTUNLink.makeForActivityTesting()
        #expect(link.hasActiveLeaseActivityForTesting == false)

        link.setLeaseActivityForTesting(active: true)
        #expect(link.hasActiveLeaseActivityForTesting == true)

        // Idempotent duplicate acquire
        link.setLeaseActivityForTesting(active: true)
        #expect(link.hasActiveLeaseActivityForTesting == true)

        link.setLeaseActivityForTesting(active: false)
        #expect(link.hasActiveLeaseActivityForTesting == false)

        link.setLeaseActivityForTesting(active: true)
        #expect(link.hasActiveLeaseActivityForTesting == true)
        link.abortConnection()
        #expect(link.hasActiveLeaseActivityForTesting == false)

        // Once invalidated, acquire must not re-arm
        link.setLeaseActivityForTesting(active: true)
        #expect(link.hasActiveLeaseActivityForTesting == false)
    }

    @Test("NativeTUNLink classifies pre-mutation XPC disconnect as tunHelperUnavailable while preserving tunOutcomeUnknown on explicit cancel")
    func testNativeTUNLinkPreMutationXPCDisconnectClassification() async {
        let disconnectedLink = NativeTUNLink.makeForActivityTesting()
        disconnectedLink.abortConnection(reason: .xpcDisconnected)
        var disconnectedCode: String?
        do {
            _ = try await disconnectedLink.call("hello", timeout: 1)
        } catch let err as NativeRuntimeFailure {
            disconnectedCode = err.code
        } catch {
            disconnectedCode = "other"
        }
        #expect(disconnectedCode == "tunHelperUnavailable")

        let cancelledLink = NativeTUNLink.makeForActivityTesting()
        cancelledLink.abortConnection(reason: .explicitCancel)
        var cancelledCode: String?
        do {
            _ = try await cancelledLink.call("hello", timeout: 1)
        } catch let err as NativeRuntimeFailure {
            cancelledCode = err.code
        } catch {
            cancelledCode = "other"
        }
        #expect(cancelledCode == "tunOutcomeUnknown")
    }

    @Test("P0-2 NativeFileStatFingerprint tracks uid/gid/mode/nlink/aclDigest and NativeCodePin skips re-hash when unchanged")
    func testStatFingerprintModeAndCodePinSkipRehash() throws {
        let dir = try SleepHealthFixtures.makeTempRoot("stat-fingerprint")
        defer { try? FileManager.default.removeItem(at: dir) }

        let bin = dir.appendingPathComponent("worker-stat")
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            identifier: "local.tideway.test.statpin",
            options: "runtime",
            to: bin
        )

        let pin = try NativeCodePin.inspect(bin)
        let fp1 = try #require(pin.statFingerprint)
        #expect(fp1.uid == geteuid())
        #expect(fp1.nlink == 1)
        #expect(fp1.aclDigest == "none")

        // Unchanged binary passes fast stat-skip revalidate
        try pin.revalidate()

        // Mode change alters statFingerprint even with identical bytes and signature
        #expect(Darwin.chmod(bin.path, 0o700) == 0)
        let fp2 = try #require(NativeFileStatFingerprint.capture(bin))
        #expect(fp2 != fp1)
        #expect(fp2.mode != fp1.mode)

        // Fallback inspect still succeeds because bytes and CDHash are unchanged
        try pin.revalidate()
    }

    @Test("P0-1 & P0-2 CoreWorkerSession clears TASK_DARWINBG via setpriority and verifyOwnedListener uses TTL cache")
    func testCoreWorkerSessionPriorityAndListenerTTLCache() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("core-session-qos")
        defer { try? FileManager.default.removeItem(at: dir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workerBin = dir.appendingPathComponent("NativeCoreWorker")
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            identifier: "local.tideway.native.worker",
            options: "runtime",
            to: workerBin
        )

        let workerPin = try NativeCodePin.inspect(workerBin)
        let dirPin = try NativeFiles.directory(dir)

        // Temporarily mark parent background to confirm CoreWorkerSession.spawn clears PRIO_DARWIN_PROCESS!
        _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG)
        defer { _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0) }

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin)
        defer { Task { _ = await session.stop(skipGracefulWireStop: true) } }

        let parentPrio = Darwin.getpriority(PRIO_DARWIN_PROCESS, 0)
        let childPrio = Darwin.getpriority(PRIO_DARWIN_PROCESS, id_t(session.pid))
        #expect(parentPrio == 0)
        #expect(childPrio == 0)

        // Confirm verifyOwnedListener works with TTL cache while alive
        let probePort: UInt16 = {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            defer { if fd >= 0 { Darwin.close(fd) } }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_port = 0
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.getsockname(fd, $0, &len)
                }
            }
            return UInt16(bigEndian: addr.sin_port)
        }()
        let configBytes = try JSONSerialization.data(withJSONObject: [
            "log": ["level": "warn"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(probePort)]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ], options: [.sortedKeys])

        let cancel = NativeRuntimeCancellation()
        _ = try await session.startAndAwaitReady(
            configuration: configBytes,
            workingDir: dir.path,
            expectedListeners: [NativeListenerExpectation(port: probePort)],
            cancellation: cancel
        )
        let listeners = try await session.ownedTCPListeners()
        let listener = try #require(listeners.first)
        try await session.verifyOwnedListener(listener)
        try await session.verifyOwnedListener(listener)
        _ = await session.stop(skipGracefulWireStop: false)
    }

    @Test("Wake notification extends grace window and refreshes heartbeat uptime")
    func testWakeNotifyExtendsGraceAndRefreshesHeartbeat() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("wake-notify")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableTestClock(uptime: 900.0, wall: Date(timeIntervalSince1970: 1_760_300_000))
        let (service, _, dirPin) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        let worker = MockTUNWorker(directory: dirPin)

        await service.installTestLeaseForTesting(worker: worker)

        clock.advance(wall: 12.0, uptime: 12.0)
        await service.recordWakeNotifyForTesting(graceSeconds: 20.0)
        #expect(await service.isWakeGraceActiveForTesting == true)

        // 12s more awake (24s since start, 12s since wakeNotify): still alive.
        clock.advance(wall: 12.0, uptime: 12.0)
        await service.evaluateHeartbeatTickForTesting()
        #expect(worker.stopCount == 0)
        #expect(await service.hasActiveWorkerForTesting == true)
    }

    @Test("NativeTUNPlan preview has neutral wording")
    func testTUNPlanPreviewNeutralWording() throws {
        let plan = NativeTUNPlan(
            sourceDigest: String(repeating: "0", count: 64),
            tag: "tun-in",
            interfaceName: nil,
            addresses: ["172.19.0.1/30"],
            dnsMode: "hijack",
            dnsAddresses: ["172.19.0.2"],
            routes: [try NativeTUNPrefix("0.0.0.0/1")],
            gateways: ["172.19.0.1"],
            autoRoute: true,
            interfaceScope: false
        )
        #expect(plan.preview.contains("其他 VPN 工具"))
    }

    @Test("NativeTUNService idle health report returns nil utunName and leaseActive == false")
    func testIdleHealthReportHasNilUTunName() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("idle-health")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableTestClock(uptime: 1000.0, wall: Date(timeIntervalSince1970: 1_760_400_000))
        let (service, _, _) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        let idle = await service.evaluateHealthForTesting()
        #expect(idle.helperReachable == true)
        #expect(idle.leaseActive == false)
        #expect(idle.utunName == nil)
        #expect(!idle.isFullyHealthy)
        #expect(!idle.canRepairInPlace)
    }

    @Test("NativeTUNNetwork.hasNetworkScopeChanged treats unavailable scope as unchanged and NativeTUNWorker clean teardown check stays fail-closed")
    func testScopeUnavailableAndCleanTeardownDecisionBoundaries() throws {
        let recorded = NativeTUNScope(
            serviceID: "svc-en0",
            locationID: "loc-default",
            interfaceName: "en0",
            interfaceFingerprint: "fp-1"
        )
        let same = NativeTUNScope(
            serviceID: "svc-en0",
            locationID: "loc-default",
            interfaceName: "en0",
            interfaceFingerprint: "fp-1"
        )
        let switched = NativeTUNScope(
            serviceID: "svc-en5",
            locationID: "loc-default",
            interfaceName: "en5",
            interfaceFingerprint: "fp-2"
        )

        #expect(NativeTUNNetwork.hasNetworkScopeChanged(current: nil, recorded: recorded) == false)
        #expect(NativeTUNNetwork.hasNetworkScopeChanged(current: same, recorded: recorded) == false)
        #expect(NativeTUNNetwork.hasNetworkScopeChanged(current: switched, recorded: recorded) == true)

        let workerID = UUID()
        let otherWorkerID = UUID()
        let sessionID = UUID()
        let cwdPin = NativeDirectoryPin(path: "/tmp", device: 1, inode: 1)
        func makeReceipt(id: UUID, alive: Bool) -> NativeProcessReceipt {
            NativeProcessReceipt(
                pid: 1234,
                instanceID: id,
                executableSHA256: String(repeating: "a", count: 64),
                cdhash: String(repeating: "b", count: 40),
                startedAt: nil,
                bootID: nil,
                inputLength: 100,
                inputSHA256: String(repeating: "c", count: 64),
                cwd: cwdPin,
                exitStatus: alive ? nil : 0,
                reaped: !alive,
                alive: alive,
                ready: alive
            )
        }

        // Clean helper restart (joined=true, worker=nil, journalPhase=nil) -> accepted.
        var cleanRestart = NativeTUNResponse(id: UUID(), session: sessionID, instance: UUID(), command: "status", stage: "idle")
        cleanRestart.joined = true
        cleanRestart.worker = nil
        cleanRestart.journalPhase = nil
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: cleanRestart) == true)

        // Matching stopped worker (joined=true, worker.instanceID == workerID) -> accepted.
        var matchingStopped = NativeTUNResponse(id: UUID(), session: sessionID, instance: UUID(), command: "health", stage: "restored")
        matchingStopped.joined = true
        matchingStopped.journalPhase = "restored"
        matchingStopped.worker = makeReceipt(id: workerID, alive: false)
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: matchingStopped) == true)

        // Fail-closed: unjoined response -> rejected.
        var unjoined = cleanRestart
        unjoined.joined = false
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: unjoined) == false)

        // Fail-closed: worker==nil while journalPhase is still non-nil (e.g. recoveryRequired) -> rejected.
        var dirtyPhase = cleanRestart
        dirtyPhase.journalPhase = "recoveryRequired"
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: dirtyPhase) == false)

        // Fail-closed: mismatched worker instanceID -> rejected.
        var wrongWorker = matchingStopped
        wrongWorker.worker = makeReceipt(id: otherWorkerID, alive: false)
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: wrongWorker) == false)

        // Fail-closed: leaseActive == true -> rejected even if joined flag were set.
        var activeLease = matchingStopped
        activeLease.health = NativeTUNHealthReport(
            helperReachable: true, leaseActive: true, workerAlive: true,
            utunFDOwned: true, utunInterfaceUp: true, utunAddressMatched: true,
            routesIntact: true, dnsIntact: true, pfAnchorIntact: true,
            networkScopeChanged: false, otherVPNConflict: false
        )
        #expect(NativeTUNWorker.canAcceptVerifiedCleanTeardown(workerInstanceID: workerID, response: activeLease) == false)
    }

    @Test("P0-2 TUNPeerAuthenticator.ensureVerified(endpoint:) eliminates bindEndpoint race and post-disconnect session leaks")
    func testTUNPeerAuthenticatorEndpointVerificationAndDisconnectRace() async throws {
        let dir = try SleepHealthFixtures.makeTempRoot("tun-auth-race")
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableTestClock(uptime: 1200.0, wall: Date(timeIntervalSince1970: 1_760_500_000))
        let (service, _, dirPin) = try SleepHealthFixtures.makeService(in: dir, clock: clock)
        await service.recover()

        let selfPathBytes = UnsafeMutablePointer<CChar>.allocate(capacity: Int(MAXPATHLEN))
        defer { selfPathBytes.deallocate() }
        let pathLen = proc_pidpath(getpid(), selfPathBytes, UInt32(MAXPATHLEN))
        #expect(pathLen > 0)
        let selfExe = URL(fileURLWithPath: String(cString: selfPathBytes)).resolvingSymlinksInPath()
        let selfPin = try NativeCodePin.inspect(selfExe)
        let selfObs = try ProcessExecutionObservation.observe(
            pid: getpid(),
            expectedUID: geteuid(),
            expectedExecutable: selfExe,
            expectedSHA256: selfPin.sha256,
            expectedCDHash: selfPin.cdhash,
            expectedRequirement: selfPin.requirement
        )

        var skippedAttachments = 0
        var leakedOnLive = 0
        let liveIterations = 250
        for i in 0..<liveIterations {
            let peerID = UUID()
            let authenticator = TUNPeerAuthenticator(root: service.root, owner: service) {
                if i % 3 == 0 { await Task.yield() }
                return NativeTUNPeer(id: peerID, uid: geteuid(), execution: selfObs)
            }
            let endpoint = NativeTUNServiceEndpoint(
                owner: service,
                peerID: peerID,
                authenticator: authenticator,
                connection: nil
            )
            let results = await withTaskGroup(of: UUID?.self) { group in
                for _ in 0..<3 {
                    group.addTask {
                        try? await authenticator.ensureVerified(endpoint: endpoint).id
                    }
                }
                var ids: [UUID?] = []
                for await id in group { ids.append(id) }
                return ids
            }
            #expect(results.allSatisfy { $0 == peerID })
            if !endpoint.hasAttachedRecoveryForTesting {
                skippedAttachments += 1
            }
            #expect(await service.activePeerCountForTesting == 1)
            #expect(await service.activeLossMonitorCountForTesting == 1)

            let sessionID = UUID()
            let hello = await service.handle(NativeTUNRequest("hello", session: sessionID), peer: NativeTUNPeer(id: peerID, uid: geteuid(), execution: selfObs))
            #expect(hello.successful)
            #expect(await service.activeSessionCountForTesting == 1)

            let recovery = endpoint.markInvalidated()
            #expect(recovery != nil)
            await service.disconnected(peerID)
            let livePeers = await service.activePeerCountForTesting
            let liveMonitors = await service.activeLossMonitorCountForTesting
            let liveSessions = await service.activeSessionCountForTesting
            if livePeers != 0 || liveMonitors != 0 || liveSessions != 0 {
                leakedOnLive += 1
            }
        }
        #expect(skippedAttachments == 0)
        #expect(leakedOnLive == 0)

        // Concurrent connect + execute("hello") + invalidate/disconnect stress race
        var leakedOnRace = 0
        let raceIterations = 250
        for i in 0..<raceIterations {
            let peerID = UUID()
            let sessionID = UUID()
            let authenticator = TUNPeerAuthenticator(root: service.root, owner: service) {
                if i % 2 == 0 { await Task.yield() }
                return NativeTUNPeer(id: peerID, uid: geteuid(), execution: selfObs)
            }
            let endpoint = NativeTUNServiceEndpoint(
                owner: service,
                peerID: peerID,
                authenticator: authenticator,
                connection: nil
            )
            let helloBytes = try NativeTUNWire.encode(NativeTUNRequest("hello", session: sessionID))

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    _ = try? await authenticator.ensureVerified(endpoint: endpoint)
                }
                group.addTask {
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        endpoint.execute(helloBytes) { _ in
                            cont.resume()
                        }
                    }
                }
                group.addTask {
                    for _ in 0..<(i % 3) {
                        await Task.yield()
                    }
                    let recovery = endpoint.markInvalidated()
                    if let recovery {
                        _ = await recovery.handleLoss(reason: "stress race invalidation")
                    }
                    await service.disconnected(peerID)
                }
            }

            let racePeers = await service.activePeerCountForTesting
            let raceMonitors = await service.activeLossMonitorCountForTesting
            let raceSessions = await service.activeSessionCountForTesting
            if racePeers != 0 || raceMonitors != 0 || raceSessions != 0 {
                leakedOnRace += 1
            }
        }
        #expect(leakedOnRace == 0)

        // Post-disconnect "hello" and socket registration must never leak into sessions/peers
        let deadPeer = NativeTUNPeer(id: UUID(), uid: geteuid(), execution: selfObs)
        let deadSession = UUID()
        await service.disconnected(deadPeer.id)
        let lateHello = await service.handle(NativeTUNRequest("hello", session: deadSession), peer: deadPeer)
        #expect(!lateHello.successful)
        #expect(await service.activePeerCountForTesting == 0)
        #expect(await service.activeSessionCountForTesting == 0)

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }
        #expect(await service.registerOriginAgentSocket(sv[1], for: deadPeer.id, session: deadSession) == false)
        #expect(await service.shutdownConfirmed() == true)

        // NativeRuntimeOwner post-disconnect "hello" cannot leak a session either
        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let manifest = try NativeRuntimeManifest.load(contents: contents)
        let corePin = try NativeCodePin.inspect(URL(fileURLWithPath: "/usr/bin/true"))
        let owner = NativeRuntimeOwner(manifest: manifest, corePin: corePin, compositionContents: contents)
        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: getpid(),
            effectiveUID: geteuid(),
            peerRequirement: "test-peer",
            serviceRequirement: "test-service"
        )
        await owner.disconnected(identity.id)
        var ownerHello = NativeControl("hello", sessionID: UUID())
        ownerHello.manifestDigest = manifest.manifestDigest
        let ownerReceipt = await owner.control(ownerHello, identity: identity)
        #expect(!ownerReceipt.successful)
        #expect(ownerReceipt.code == "connectionInvalidated")
        _ = await owner.terminate()
    }
}
