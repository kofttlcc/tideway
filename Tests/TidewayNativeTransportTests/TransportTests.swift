import Foundation
import SystemConfiguration
import Darwin
import Security
import Testing
import ProcessIdentityBridge
import NativeRouteBridge
import NativeListenerBridge
import TidewayTestSupport
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport

private enum TransportTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "transport", label: label)
    }

    static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }
}

@Suite("TidewayNativeTransport Kernel Bridges, NativeWire, TUN Recovery & CoreWorker Precheck", .serialized)
struct NativeTransportTests {
    @Test("ProcessIdentityBridge inspects current process audit_token_t, rechecks, and rejects invalid PIDs")
    func processIdentityBridgeSelfAndRejectInvalid() throws {
        let boot = try ProcessExecutionObservation.bootID()
        #expect(UUID(uuidString: boot) != nil)

        var snapshot = XPProcessSnapshot()
        var posixErr: Int32 = 0
        var machErr: Int32 = 0
        let handle = xp_process_open(getpid(), &snapshot, &posixErr, &machErr)
        let validHandle = try #require(handle)
        defer { xp_process_close(validHandle) }

        #expect(snapshot.pid == getpid())
        #expect(snapshot.uid == getuid())
        #expect(snapshot.euid == geteuid())
        #expect(xp_process_recheck(validHandle, &posixErr, &machErr) == 0)

        let tokenData = withUnsafeBytes(of: snapshot.audit_token) { Data($0) }
        #expect(tokenData.count == 32)
        var guestCode: SecCode?
        let status = SecCodeCopyGuestWithAttributes(
            nil,
            [kSecGuestAttributeAudit as String: tokenData] as CFDictionary,
            [],
            &guestCode
        )
        #expect(status == errSecSuccess)
        #expect(guestCode != nil)

        var badSnapshot = XPProcessSnapshot()
        #expect(xp_process_open(-1, &badSnapshot, &posixErr, &machErr) == nil)
    }

    @Test("NativeRouteBridge performs read-only kernel routing table snapshot without modifying routes")
    func routeBridgeReadOnlySnapshot() throws {
        let routes = try NativeTUNRoute.snapshot()
        #expect(!routes.isEmpty)
        #expect(routes.contains { !$0.key.isEmpty })

        // Built-in macOS system utun0..N interfaces carry interface-scoped (RTF_IFSCOPE)
        // IPv6 link-local (fe80:) default routes that must not block Tideway TUN takeover.
        for route in routes where route.interfaceName.hasPrefix("utun")
            && (route.flags & UInt32(RTF_IFSCOPE)) != 0
            && route.key == "::/::"
            && route.gateway.lowercased().hasPrefix("fe80:") {
            #expect(!route.isActiveTakeoverUTunGateway)
        }

        func makeSynthRoute(flags: UInt32, dst: String, mask: String, gw: String, ifname: String) -> NativeTUNRoute {
            var wire = XTRoute()
            wire.flags = flags
            func writeCString(_ text: String, into dstBuf: UnsafeMutableRawBufferPointer) {
                for (i, b) in text.utf8.prefix(dstBuf.count - 1).enumerated() { dstBuf[i] = b }
            }
            withUnsafeMutableBytes(of: &wire.destination) { writeCString(dst, into: $0) }
            withUnsafeMutableBytes(of: &wire.mask) { writeCString(mask, into: $0) }
            withUnsafeMutableBytes(of: &wire.gateway) { writeCString(gw, into: $0) }
            withUnsafeMutableBytes(of: &wire.interface_name) { writeCString(ifname, into: $0) }
            return NativeTUNRoute(wire)
        }

        let sysScopedV6 = makeSynthRoute(
            flags: UInt32(RTF_UP | RTF_GATEWAY | RTF_IFSCOPE | RTF_GLOBAL),
            dst: "::",
            mask: "::",
            gw: "fe80:7::",
            ifname: "utun0"
        )
        #expect(!sysScopedV6.isActiveTakeoverUTunGateway)

        let unscopedV6Takeover = makeSynthRoute(
            flags: UInt32(RTF_UP | RTF_GATEWAY | RTF_STATIC),
            dst: "::",
            mask: "::",
            gw: "fe80:9::1",
            ifname: "utun9"
        )
        #expect(unscopedV6Takeover.isActiveTakeoverUTunGateway)

        let ipv4Takeover = makeSynthRoute(
            flags: UInt32(RTF_UP | RTF_GATEWAY | RTF_STATIC),
            dst: "128.0.0.0",
            mask: "128.0.0.0",
            gw: "198.18.0.1",
            ifname: "utun9"
        )
        #expect(ipv4Takeover.isActiveTakeoverUTunGateway)
    }

    @Test("NativeListenerBridge inventories and rechecks an owned loopback TCP listener cleanly")
    func listenerBridgeOwnedLoopbackTCP() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bound == 0)
        #expect(Darwin.listen(fd, 1) == 0)

        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &addrLen)
            }
        }
        #expect(gotName == 0)
        let port = UInt16(bigEndian: addr.sin_port)
        #expect(port > 0)

        let deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 2_000_000_000
        var sockets = [XNObservedTCPSocket](repeating: .init(), count: 256)
        var count: UInt32 = 0
        var posixErr: Int32 = 0
        let invResult = xn_owned_tcp_inventory(getpid(), deadline, &sockets, UInt32(sockets.count), &count, &posixErr)
        #expect(invResult == 0)
        #expect(count > 0)

        let observed = try #require(sockets.prefix(Int(count)).first { item in
            let ip = withUnsafeBytes(of: item.local_address) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            return item.local_port == port && ip == "127.0.0.1"
        })
        var expected = observed
        #expect(xn_owned_tcp_recheck(getpid(), deadline, &expected, &posixErr) == 0)

        var badCount: UInt32 = 0
        #expect(xn_owned_tcp_inventory(-1, deadline, &sockets, UInt32(sockets.count), &badCount, &posixErr) != 0)
    }

    @Test("NativeWire enforces framing limits, compacts oversized descriptor receipts, and checks NativeSnapshotDescriptor")
    func nativeWireAndDescriptorContract() throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("wire")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dirPin = try NativeFiles.directory(dir)
        let payload = Data("{\"log\":{\"level\":\"info\"}}".utf8)
        let digest = NativeWire.digest(payload)
        let manifestDigest = NativeWire.digest(Data("manifest".utf8))
        let sidecarDigest = NativeWire.digest(Data("{}".utf8))
        let assetBaseDigest = NativeWire.digest(Data("[]".utf8))
        let revision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: digest,
            sidecarDigest: sidecarDigest,
            assetBaseDigest: assetBaseDigest
        )

        let validDescriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(payload.count),
            sourceDigest: digest,
            coreDigest: digest,
            coreManifestDigest: manifestDigest,
            directory: dirPin
        )
        try validDescriptor.verifyRepresentation()

        let mismatchedDescriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(payload.count),
            sourceDigest: digest,
            coreDigest: NativeWire.digest(Data("other".utf8)),
            coreManifestDigest: manifestDigest,
            directory: dirPin
        )
        #expect(throws: (any Error).self) {
            try mismatchedDescriptor.verifyRepresentation()
        }

        var receipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "ready")
        receipt.descriptor = validDescriptor
        let summarized = NativeWire.summary(receipt)
        #expect(summarized.descriptor == nil)
        #expect(summarized.descriptorFingerprint == validDescriptor.fingerprint)
        #expect(summarized.descriptorSourceDigest == digest)

        let encodedReceipt = try NativeWire.receiptData(receipt)
        let decodedReceipt = try NativeWire.decode(NativeRuntimeReceipt.self, encodedReceipt)
        let retainedInline = decodedReceipt.descriptor == validDescriptor
        let decodedFP = decodedReceipt.descriptorFingerprint == validDescriptor.fingerprint
        #expect(retainedInline == true)
        #expect(decodedFP == true)

        let crowdedAssets = (0..<25).map { i in
            NativeRuntimeAsset(
                relativePath: "crowded-\(i)-\(String(repeating: "a", count: 80)).json",
                role: "rule-set",
                byteCount: 128,
                sha256: digest
            )
        }
        let crowdedDescriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(payload.count),
            sourceDigest: digest,
            coreDigest: digest,
            coreManifestDigest: manifestDigest,
            directory: dirPin,
            assets: crowdedAssets
        )
        let crowdedDescSize = try NativeWire.canonical(crowdedDescriptor).count
        let crowdedFitsHalfLimit = crowdedDescSize <= NativeWire.controlLimit / 2
        #expect(crowdedFitsHalfLimit == true)

        var crowdedReceipt = receipt
        crowdedReceipt.descriptor = crowdedDescriptor
        crowdedReceipt.descriptorFingerprint = crowdedDescriptor.fingerprint
        crowdedReceipt.diagnostics = String(repeating: "d", count: NativeWire.controlLimit - 2500)
        let crowdedData = try NativeWire.receiptData(crowdedReceipt)
        let crowdedDecoded = try NativeWire.decode(NativeRuntimeReceipt.self, crowdedData)
        let crowdedStrippedDescriptor = crowdedDecoded.descriptor == nil
        let crowdedPreservedFP = crowdedDecoded.descriptorFingerprint == crowdedDescriptor.fingerprint
        #expect(crowdedStrippedDescriptor == true)
        #expect(crowdedPreservedFP == true)

        let tooLargeAssets = (0..<600).map { i in
            NativeRuntimeAsset(
                relativePath: "asset-\(i)-\(String(repeating: "a", count: 80)).json",
                role: "rule-set",
                byteCount: 128,
                sha256: digest
            )
        }
        var oversizedReceipt = receipt
        oversizedReceipt.descriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(payload.count),
            sourceDigest: digest,
            coreDigest: digest,
            coreManifestDigest: manifestDigest,
            directory: dirPin,
            assets: tooLargeAssets
        )
        // receiptData auto-compacts huge descriptors > controlLimit/2, while oversized diagnostics exceed controlLimit.
        let compactedData = try NativeWire.receiptData(oversizedReceipt)
        let compactedDecoded = try NativeWire.decode(NativeRuntimeReceipt.self, compactedData)
        #expect(compactedDecoded.descriptor == nil)
        #expect(compactedDecoded.assetCount == 600)

        var impossibleReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "error")
        impossibleReceipt.diagnostics = String(repeating: "x", count: NativeWire.controlLimit + 1024)
        #expect(throws: (any Error).self) {
            _ = try NativeWire.encode(impossibleReceipt)
        }
    }

    @Test("TUNRecoverySnapshot writes atomically, enforces root protection on load, and plans recovery cleanly")
    func tunRecoverySnapshotAndStateMachine() async throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("tun-recovery")
        defer { try? FileManager.default.removeItem(at: dir) }

        let network = try NativeTUNNetwork(root: dir)
        let sessionID = UUID()
        let helperID = UUID()
        let snapshot = TUNRecoverySnapshot(
            cleaned: false,
            sessionID: sessionID,
            helperInstance: helperID,
            workerPID: nil,
            workerInstanceID: nil,
            utunName: "utun99",
            utunIndex: 99,
            pfAnchorApplied: true,
            dnsKey: "State:/Network/Service/test/DNS",
            dnsBefore: .present(["ServerAddresses": .array([.string("1.1.1.1")])]),
            dnsApplied: .present(["ServerAddresses": .array([.string("198.18.0.2")])]),
            reason: "takeover-active"
        )
        try network.saveRecoverySnapshot(snapshot)
        #expect(network.writes == 1)

        let snapshotFile = dir.appendingPathComponent("tun-recovery-snapshot.json")
        #expect(FileManager.default.fileExists(atPath: snapshotFile.path))
        let rawBytes = try Data(contentsOf: snapshotFile)
        let decoded = try JSONDecoder().decode(TUNRecoverySnapshot.self, from: rawBytes)
        #expect(decoded.sessionID == sessionID)
        #expect(decoded.helperInstance == helperID)
        #expect(decoded.utunName == "utun99")
        #expect(!decoded.cleaned)

        // Reading back through root-protected helper loader must refuse non-root / non-0700 test directory.
        #expect(throws: (any Error).self) {
            _ = try network.loadRecoverySnapshot()
        }

        // Reconcile state machine checks (pure planning; never mutates host network).
        let routes = try NativeTUNRoute.snapshot()
        let routeA = try #require(routes.first)
        let routeB = routes.dropFirst().first
        #expect(NativeTUNReconcile.decision(before: routeA, applied: routeB ?? routeA, current: routeB ?? routeA, scopeMatches: true) == "replaceWithBefore")
        #expect(NativeTUNReconcile.decision(before: nil, applied: routeA, current: routeA, scopeMatches: true) == "removeOwned")
        #expect(NativeTUNReconcile.decision(before: routeA, applied: routeA, current: nil, scopeMatches: true) == "restoreMissingBefore")
        #expect(NativeTUNReconcile.decision(before: routeA, applied: routeB ?? routeA, current: routeA, scopeMatches: true) == "alreadyOriginal")
        if let routeB {
            #expect(NativeTUNReconcile.decision(before: nil, applied: routeA, current: routeB, scopeMatches: true) == "preserveExternal")
        }

        let beforeDNS = PreferenceEntity.present(["ServerAddresses": .array([.string("1.1.1.1")])])
        let appliedDNS = PreferenceEntity.present(["ServerAddresses": .array([.string("198.18.0.2")])])
        let externalDNS = PreferenceEntity.present(["ServerAddresses": .array([.string("8.8.8.8")])])
        #expect(NativeTUNReconcile.dnsRestore(before: beforeDNS, applied: appliedDNS, current: appliedDNS) == beforeDNS)
        #expect(NativeTUNReconcile.dnsRestore(before: beforeDNS, applied: appliedDNS, current: externalDNS) == externalDNS)

        var cleanedSnapshot = snapshot
        cleanedSnapshot.cleaned = true
        #expect(NativeTUNReconcile.cleanupConfirmed(recovered: true, activeWorker: false, upload: false, admissionReady: true, journal: nil, snapshot: cleanedSnapshot))
        #expect(!NativeTUNReconcile.cleanupConfirmed(recovered: true, activeWorker: false, upload: false, admissionReady: true, journal: nil, snapshot: snapshot))

        // NativeAgentLossRecovery triggers deterministic format-3 receipt on agent process exit.
        let (child, stdinPipe, obs) = try spawnObservedScriptWorker()
        defer {
            try? stdinPipe.fileHandleForWriting.close()
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        let peer = NativeTUNPeer(id: sessionID, uid: geteuid(), execution: obs)
        let recordsDir = dir.appendingPathComponent("records", isDirectory: true)
        try FileManager.default.createDirectory(at: recordsDir, withIntermediateDirectories: true)
        let monitor = NativeAgentLossRecovery(peer: peer, helperInstance: helperID, recordsRoot: recordsDir) { _, _ in
            (fds: true, network: true, pf: true, binding: nil)
        }
        monitor.arm()
        #expect(monitor.isArmed)
        let receipt = await monitor.handleLoss(reason: "headless-agent-loss-test")
        let verifiedReceipt = try #require(receipt)
        #expect(verifiedReceipt.format == NativeAgentLossReceipt.formatArchive)
        #expect(verifiedReceipt.sourceRole == "admissionReferenceV1")
        #expect(verifiedReceipt.agentPID == child.processIdentifier)
        #expect(verifiedReceipt.fdsCleaned)
        #expect(verifiedReceipt.networkCleaned)
        #expect(verifiedReceipt.pfCleaned)
        #expect(verifiedReceipt.routesCleaned)
        #expect(verifiedReceipt.dnsCleaned)
        #expect(verifiedReceipt.workerReaped)
        #expect(monitor.currentState == .rolledBack)
    }

    @Test("Vendored NativeCoreWorker --mode check approves valid JSONC config and rejects invalid config headlessly")
    func vendoredCoreWorkerCheckMode() throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("coreworker-check")
        defer { try? FileManager.default.removeItem(at: dir) }

        let worker = TransportTestFixtures.repoRoot
            .appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        #expect(FileManager.default.isExecutableFile(atPath: worker.path))

        let validConfig = TransportTestFixtures.repoRoot
            .appendingPathComponent("Tests/Fixtures/valid-singbox.jsonc")
        let okProc = Process()
        okProc.executableURL = worker
        okProc.arguments = ["--mode", "check", "--config", validConfig.path]
        let okOut = Pipe()
        let okErr = Pipe()
        okProc.standardOutput = okOut
        okProc.standardError = okErr
        try okProc.run()
        okProc.waitUntilExit()

        let okStdout = String(decoding: okOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let okStderr = String(decoding: okErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(okProc.terminationStatus == 0, "Expected exit 0, stderr: \(okStderr)")
        let okJSON = try #require(try? JSONSerialization.jsonObject(with: Data(okStdout.utf8)) as? [String: Any])
        #expect(okJSON["ok"] as? Bool == true)

        let invalidConfig = TransportTestFixtures.repoRoot
            .appendingPathComponent("Tests/Fixtures/invalid-singbox.json")
        let badProc = Process()
        badProc.executableURL = worker
        badProc.arguments = ["--mode", "check", "--config", invalidConfig.path]
        let badOut = Pipe()
        let badErr = Pipe()
        badProc.standardOutput = badOut
        badProc.standardError = badErr
        try badProc.run()
        badProc.waitUntilExit()
        #expect(badProc.terminationStatus != 0)
    }

    private func spawnObservedScriptWorker() throws -> (Process, Pipe, ProcessExecutionObservation) {
        let workerExec = TransportTestFixtures.repoRoot
            .appendingPathComponent(".build/debug/ScriptWorker")
            .resolvingSymlinksInPath()
        let stdinPipe = Pipe()
        let child = Process()
        child.executableURL = workerExec
        child.standardInput = stdinPipe
        child.standardOutput = Pipe()
        child.standardError = Pipe()
        try child.run()
        let workerBytes = try Data(contentsOf: workerExec)
        var staticCode: SecStaticCode?
        var signInfo: CFDictionary?
        guard SecStaticCodeCreateWithPath(workerExec as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signInfo) == errSecSuccess,
              let dict = signInfo as? [String: Any],
              let unique = dict[kSecCodeInfoUnique as String] as? Data else {
            child.terminate()
            child.waitUntilExit()
            throw NativeRuntimeFailure("workerInspectionFailed", "無法取得測試子程序簽署資訊")
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let req = try ProductIdentity.requirement(for: workerExec)
        let obs = try ProcessExecutionObservation.observe(
            pid: child.processIdentifier,
            expectedUID: geteuid(),
            expectedExecutable: workerExec,
            expectedSHA256: sha256(workerBytes),
            expectedCDHash: cdhash,
            expectedRequirement: req
        )
        return (child, stdinPipe, obs)
    }

    @Test("NativeTUNPlan inspects mtu and local unauthenticated proxy ports while ignoring remote/authenticated listeners")
    func tunPlanInspectsMTUAndLocalProxies() throws {
        let json = """
        {
          "inbounds": [
            { "type": "tun", "tag": "tun-in", "mtu": 1480, "address": ["198.18.0.1/30"], "auto_route": true, "dns_address": ["198.18.0.2"] },
            { "type": "mixed", "tag": "mixed-local", "listen": "127.0.0.1", "listen_port": 17891 },
            { "type": "socks", "tag": "socks-auth", "listen": "127.0.0.1", "listen_port": 17892, "users": [{"username":"u","password":"p"}] },
            { "type": "http", "tag": "http-lan", "listen": "192.168.1.2", "listen_port": 17893 }
          ]
        }
        """
        let plan = try #require(try NativeTUNPlan.inspect(Data(json.utf8)))
        #expect(plan.mtu == 1480)
        #expect(plan.httpPort == 17891)
        #expect(plan.socksPort == 17891)
        #expect(plan.routes.count == 8)
    }

    @Test("NativeTUNReconcile matches detached utun routes and decides proxy preserveExternal accurately")
    func tunReconcileDetachedUTunAndProxyPreserve() throws {
        var appliedWire = XTRoute()
        appliedWire.index = 9
        appliedWire.family = UInt16(AF_INET)
        appliedWire.flags = UInt32(RTF_UP | RTF_GATEWAY | RTF_STATIC | RTF_DONE)
        func writeCString(_ text: String, into dst: UnsafeMutableRawBufferPointer) {
            for (i, b) in text.utf8.prefix(dst.count - 1).enumerated() { dst[i] = b }
        }
        withUnsafeMutableBytes(of: &appliedWire.destination) { writeCString("128.0.0.0", into: $0) }
        withUnsafeMutableBytes(of: &appliedWire.mask) { writeCString("128.0.0.0", into: $0) }
        withUnsafeMutableBytes(of: &appliedWire.gateway) { writeCString("198.18.0.1", into: $0) }
        withUnsafeMutableBytes(of: &appliedWire.interface_name) { writeCString("utun9", into: $0) }
        let appliedRoute = NativeTUNRoute(appliedWire)

        var detachedWire = appliedWire
        withUnsafeMutableBytes(of: &detachedWire.interface_name) { dst in
            dst.initializeMemory(as: UInt8.self, repeating: 0)
        }
        let detachedRoute = NativeTUNRoute(detachedWire)
        #expect(detachedRoute.matchesOwned(appliedRoute))
        #expect(NativeTUNReconcile.decision(before: nil, applied: appliedRoute, current: detachedRoute, scopeMatches: true) == "removeOwned")

        let beforeProxy = PreferenceEntity.present(["ExceptionsList": .array([.string("*.local")])])
        let appliedProxy = PreferenceEntity.present([
            "HTTPEnable": .integer(1),
            "HTTPProxy": .string("127.0.0.1"),
            "HTTPPort": .integer(17891),
            "ExceptionsList": .array([.string("127.0.0.1")]),
        ])
        let externalProxy = PreferenceEntity.present([
            "HTTPEnable": .integer(1),
            "HTTPProxy": .string("127.0.0.1"),
            "HTTPPort": .integer(18888),
        ])
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: beforeProxy, applied: appliedProxy, current: appliedProxy) == "restoreOriginal")
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: beforeProxy, applied: appliedProxy, current: beforeProxy) == "alreadyOriginal")
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: beforeProxy, applied: appliedProxy, current: externalProxy) == "preserveExternal")
    }

    @Test("NativeAgentLossRecovery skips idle disconnect and supports arm-disarm-rearm")
    func agentLossArmDisarmLifecycle() async throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("loss-arm")
        defer { try? FileManager.default.removeItem(at: dir) }

        let (child, stdinPipe, obs) = try spawnObservedScriptWorker()
        defer {
            try? stdinPipe.fileHandleForWriting.close()
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        let peer = NativeTUNPeer(id: UUID(), uid: geteuid(), execution: obs)
        let monitor = NativeAgentLossRecovery(peer: peer, helperInstance: UUID(), recordsRoot: dir)
        #expect(await monitor.handleLoss(reason: "idle-noop") == nil)
        monitor.arm()
        #expect(monitor.isArmed)
        monitor.disarm()
        #expect(!monitor.isArmed)
        #expect(await monitor.handleLoss(reason: "disarmed-noop") == nil)
        monitor.arm()
        #expect(monitor.isArmed)
    }

    @Test("NativeTUNScope handles SCDynamicStore Data/Date values and live store without NSJSONSerialization crash")
    func tunScopeHandlesSCDynamicStoreBinaryDataAndLiveStore() throws {
        let sample: [String: Any] = [
            "NetworkSignatureHash": Data([0x38, 0x6a, 0xd2, 0x0f]),
            "LeaseStart": Date(timeIntervalSince1970: 1_700_000_000),
            "Flag": true,
            "MTU": 9000,
            "AdditionalRoutes": [["DestinationAddress": "192.168.66.2"]],
        ]
        let first = try NativeWire.canonical(NativeTUNScope.sanitizedFingerprintValue(sample))
        let second = try NativeWire.canonical(NativeTUNScope.sanitizedFingerprintValue(sample))
        #expect(first == second)

        let store = try #require(SCDynamicStoreCreate(nil, "TransportTests" as CFString, nil, nil))
        let scope = try NativeTUNScope.current(store)
        #expect(!scope.serviceID.isEmpty)
        #expect(!scope.interfaceName.isEmpty)
        #expect(scope.interfaceFingerprint.count == 64)
    }

    @Test("NativeDataAssetInspection skips DoH and transport URI paths while keeping local file paths")
    func dataAssetInspectionSkipsDoHAndTransportURIPathsWhileKeepingLocalFilePaths() throws {
        let json = """
        {
          "dns": {
            "servers": [
              { "type": "https", "tag": "doh", "server": "1.1.1.1", "path": "/dns-query" },
              { "type": "h3", "tag": "doh3", "server": "1.1.1.1", "path": "/dns-query" },
              { "type": "hosts", "tag": "local-hosts", "path": "/tmp/hosts.txt" }
            ]
          },
          "outbounds": [
            {
              "type": "vmess",
              "tag": "ws-node",
              "server": "example.com",
              "server_port": 443,
              "uuid": "00000000-0000-0000-0000-000000000000",
              "transport": { "type": "ws", "path": "/ws" }
            }
          ],
          "route": {
            "rule_set": [
              { "type": "local", "tag": "local-rs", "format": "binary", "path": "/tmp/rules.srs" }
            ]
          }
        }
        """
        let locs = try NativeDataAssetInspection.locations(Data(json.utf8))
        #expect(Set(locs.map(\.pointer)) == ["/dns/servers/2/path", "/route/rule_set/0/path"])
    }

    @Test("NativeLocalInstallation.Manifest decodes strict 7-key schema without signing key")
    func localInstallationManifestDecodesStrict7KeySchemaWithoutSigningKey() throws {
        let json = """
        {
          "format": 1,
          "release": "current",
          "service": "local.tideway.native.tunhelper",
          "files": {},
          "directories": {},
          "components": {},
          "daemonSHA256": "\(String(repeating: "a", count: 64))"
        }
        """
        let decoded = try JSONDecoder().decode(NativeLocalInstallation.Manifest.self, from: Data(json.utf8))
        #expect(decoded.format == 1)
        #expect(decoded.release == "current")
        #expect(decoded.signing == nil)
    }

    @Test("NativeLocalInstallation.Identity isolates ctime-only xattr bumps while failing closed on content/ownership/permission/mtime changes")
    func localInstallationIdentityCtimeDriftClassification() throws {
        let base = NativeLocalInstallation.Identity(
            directory: false,
            device: 16_777_220,
            inode: 42_001,
            owner: 0,
            group: 0,
            mode: 0o100644,
            links: 1,
            bytes: 1024,
            mtime: 1_700_000_000,
            mtimeNS: 123_456,
            ctime: 1_700_000_000,
            ctimeNS: 123_456
        )
        let ctimeOnly = NativeLocalInstallation.Identity(
            directory: false,
            device: 16_777_220,
            inode: 42_001,
            owner: 0,
            group: 0,
            mode: 0o100644,
            links: 1,
            bytes: 1024,
            mtime: 1_700_000_000,
            mtimeNS: 123_456,
            ctime: 1_700_000_005,
            ctimeNS: 789_000
        )
        #expect(ctimeOnly != base)
        #expect(ctimeOnly.matchesImmutableContent(as: base))
        #expect(ctimeOnly.diffSummary(against: base).contains("ctime:"))

        let mutatedMtime = NativeLocalInstallation.Identity(
            directory: false, device: 16_777_220, inode: 42_001, owner: 0, group: 0,
            mode: 0o100644, links: 1, bytes: 1024, mtime: 1_700_000_001, mtimeNS: 123_456,
            ctime: 1_700_000_001, ctimeNS: 123_456
        )
        #expect(!mutatedMtime.matchesImmutableContent(as: base))
        #expect(mutatedMtime.diffSummary(against: base).contains("mtime:"))

        let mutatedMode = NativeLocalInstallation.Identity(
            directory: false, device: 16_777_220, inode: 42_001, owner: 0, group: 0,
            mode: 0o100664, links: 1, bytes: 1024, mtime: 1_700_000_000, mtimeNS: 123_456,
            ctime: 1_700_000_001, ctimeNS: 0
        )
        #expect(!mutatedMode.matchesImmutableContent(as: base))
        #expect(mutatedMode.diffSummary(against: base).contains("mode:"))

        let mutatedInode = NativeLocalInstallation.Identity(
            directory: false, device: 16_777_220, inode: 42_002, owner: 0, group: 0,
            mode: 0o100644, links: 1, bytes: 1024, mtime: 1_700_000_000, mtimeNS: 123_456,
            ctime: 1_700_000_000, ctimeNS: 123_456
        )
        #expect(!mutatedInode.matchesImmutableContent(as: base))
        #expect(mutatedInode.diffSummary(against: base).contains("ino:"))

        // Verify real APFS xattr write bumps ctime without changing immutable content fields.
        let dir = try TransportTestFixtures.makeIsolatedTempDir("identity-xattr")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("probe.txt")
        try Data("sealed-content".utf8).write(to: fileURL)

        let fd1 = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        #expect(fd1 >= 0)
        defer { if fd1 >= 0 { close(fd1) } }
        let before = try NativeLocalInstallation.Identity(fd1, directory: false)

        let payload = Array("provenance".utf8)
        let setRC = setxattr(fileURL.path, "local.tideway.test.xattr", payload, payload.count, 0, XATTR_NOFOLLOW)
        #expect(setRC == 0)

        let after = try NativeLocalInstallation.Identity(fd1, directory: false)
        #expect(after.matchesImmutableContent(as: before))

        // Verify directory utimes (e.g. macOS installd PKTouchBundleStep) passes
        // matchesImmutableDirectoryMetadata while structural mutations fail closed.
        let bundleDir = dir.appendingPathComponent("Probe.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        let dirFD = open(bundleDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        #expect(dirFD >= 0)
        defer { if dirFD >= 0 { close(dirFD) } }
        let dirBefore = try NativeLocalInstallation.Identity(dirFD, directory: true)
        var times = [timeval(tv_sec: 1_796_315_591, tv_usec: 164_996), timeval(tv_sec: 1_796_315_591, tv_usec: 164_996)]
        #expect(utimes(bundleDir.path, &times) == 0)
        let dirAfterTouch = try NativeLocalInstallation.Identity(dirFD, directory: true)
        #expect(dirAfterTouch != dirBefore)
        #expect(!dirAfterTouch.matchesImmutableContent(as: dirBefore))
        #expect(dirAfterTouch.matchesImmutableDirectoryMetadata(as: dirBefore))
        // Regular files must NEVER match matchesImmutableDirectoryMetadata.
        #expect(!base.matchesImmutableDirectoryMetadata(as: base))
        // Adding a child entry mutates directory links/bytes and must fail closed.
        try FileManager.default.createDirectory(at: bundleDir.appendingPathComponent("InjectedDir", isDirectory: true), withIntermediateDirectories: true)
        let dirAfterInject = try NativeLocalInstallation.Identity(dirFD, directory: true)
        #expect(!dirAfterInject.matchesImmutableDirectoryMetadata(as: dirBefore))
    }

    @Test("NativeTUNInterface allows preallocated fd=-1 upgrade on matching name/index/unit while rejecting real FD or socket mutations")
    func tunInterfaceTransitionChecks() {
        let preallocated = NativeTUNInterface(name: "utun4", index: 11, fd: -1, unit: 5, socketDigest: "pre")
        let real = NativeTUNInterface(name: "utun4", index: 11, fd: 6, unit: 5, socketDigest: "real")
        #expect(preallocated.acceptsTransition(to: real))
        #expect(preallocated.acceptsTransition(to: preallocated))

        #expect(!preallocated.acceptsTransition(to: NativeTUNInterface(name: "utun5", index: 11, fd: 6, unit: 5, socketDigest: "real")))
        #expect(!preallocated.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 12, fd: 6, unit: 5, socketDigest: "real")))
        #expect(!preallocated.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 11, fd: 6, unit: 6, socketDigest: "real")))
        #expect(!preallocated.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 11, fd: -1, unit: 5, socketDigest: "other-pre")))

        #expect(real.acceptsTransition(to: real))
        #expect(!real.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 11, fd: 7, unit: 5, socketDigest: "real")))
        #expect(!real.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 11, fd: 6, unit: 5, socketDigest: "mutated")))
        #expect(!real.acceptsTransition(to: NativeTUNInterface(name: "utun5", index: 11, fd: 6, unit: 5, socketDigest: "real")))
        #expect(!real.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 12, fd: 6, unit: 5, socketDigest: "real")))
        #expect(!real.acceptsTransition(to: NativeTUNInterface(name: "utun4", index: 11, fd: 6, unit: 6, socketDigest: "real")))
    }

    @Test("CoreLifecycleCoordinator.resolveWorkerPin rejects missing or mismatched worker without silent downgrade")
    func resolveWorkerPinRejectsSilentDowngrade() throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("resolve-worker-pin")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)

        let zeroSHA = String(repeating: "0", count: 64)
        let altSHA = String(repeating: "f", count: 64)

        let manifestNoWorker = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: zeroSHA,
            coreSHA256: zeroSHA,
            workerSHA256: nil,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let manifestPinnedWorker = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: zeroSHA,
            coreSHA256: zeroSHA,
            workerSHA256: altSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )

        #expect(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifestPinnedWorker, contents: nil) == nil)
        #expect(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifestNoWorker, contents: contents) == nil)

        do {
            _ = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifestPinnedWorker, contents: contents)
            Issue.record("Expected workerMissing when workerSHA256 is pinned but Helpers/NativeCoreWorker is absent")
        } catch let failure as NativeRuntimeFailure {
            #expect(failure.code == "workerMissing")
        }

        let sourceWorker = TransportTestFixtures.repoRoot
            .appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try TransportTestFixtures.copyExecutable(sourceWorker, to: bundledWorker)
        let actualWorkerSHA = try NativeFiles.digest(bundledWorker)

        let validManifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: zeroSHA,
            coreSHA256: zeroSHA,
            workerSHA256: actualWorkerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let resolved = try #require(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: validManifest, contents: contents))
        #expect(resolved.sha256 == actualWorkerSHA)

        do {
            _ = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifestPinnedWorker, contents: contents)
            Issue.record("Expected identityMismatch when workerSHA256 differs from bundled worker")
        } catch let failure as NativeRuntimeFailure {
            #expect(failure.code == "identityMismatch")
        }

        // Corrupted/unsigned file must throw rather than silently downgrading to nil.
        try FileManager.default.removeItem(at: bundledWorker)
        let corruptBytes = Data("not-a-signed-macho".utf8)
        try corruptBytes.write(to: bundledWorker)
        let corruptManifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: zeroSHA,
            coreSHA256: zeroSHA,
            workerSHA256: NativeWire.digest(corruptBytes),
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        do {
            _ = try CoreLifecycleCoordinator.resolveWorkerPin(manifest: corruptManifest, contents: contents)
            Issue.record("Expected identityMismatch when bundled worker signature is invalid")
        } catch let failure as NativeRuntimeFailure {
            #expect(failure.code == "identityMismatch")
        }
    }

    @Test("NativeTUNNetwork.plannedSystemProxies and TUNRecoverySnapshot proxyMutationPending support write-ahead crash recovery")
    func plannedSystemProxiesAndWriteAheadSnapshotRecovery() throws {
        let absentService = TUNProxyServiceSnapshot(
            serviceID: "SVC-ABSENT",
            originalProxies: .absent,
            existed: false
        )
        let customService = TUNProxyServiceSnapshot(
            serviceID: "SVC-CUSTOM",
            originalProxies: .present([
                "ExcludeSimpleHostnames": .integer(1),
                kSCPropNetProxiesHTTPEnable as String: .integer(0),
            ]),
            existed: true
        )

        #expect(NativeTUNNetwork.plannedSystemProxies(httpPort: nil, socksPort: nil, to: [absentService, customService]).isEmpty)

        let planned = NativeTUNNetwork.plannedSystemProxies(
            httpPort: 7890,
            socksPort: 7891,
            to: [absentService, customService]
        )
        #expect(planned.count == 2)
        #expect(planned[0].serviceID == "SVC-ABSENT")
        #expect(planned[0].existed == true)
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPEnable as String] == .integer(1))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPProxy as String] == .string("127.0.0.1"))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPPort as String] == .integer(7890))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPSEnable as String] == .integer(1))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPSProxy as String] == .string("127.0.0.1"))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesHTTPSPort as String] == .integer(7890))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesSOCKSEnable as String] == .integer(1))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesSOCKSProxy as String] == .string("127.0.0.1"))
        #expect(planned[0].originalProxies.values[kSCPropNetProxiesSOCKSPort as String] == .integer(7891))
        #expect(
            planned[0].originalProxies.values[kSCPropNetProxiesExceptionsList as String]
                == .array([.string("127.0.0.1"), .string("localhost"), .string("::1"), .string("*.local")])
        )
        #expect(planned[1].originalProxies.values["ExcludeSimpleHostnames"] == .integer(1))
        #expect(planned[1].originalProxies.values[kSCPropNetProxiesHTTPEnable as String] == .integer(1))

        // Backward-compatible decode when legacy JSON lacks proxyMutationPending.
        let legacyJSON = """
        {
          "format": 1,
          "cleaned": false,
          "sessionID": "\(UUID().uuidString)",
          "helperInstance": "\(UUID().uuidString)",
          "pfAnchorApplied": false,
          "originalProxies": [],
          "beforeRoutes": [],
          "appliedRoutes": [],
          "preserved": [],
          "updatedAt": 0
        }
        """
        let legacyDecoded = try JSONDecoder().decode(TUNRecoverySnapshot.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.proxyMutationPending == nil)

        // Write-ahead snapshot preserves proxyMutationPending=true and planned appliedProxies.
        let writeAhead = TUNRecoverySnapshot(
            cleaned: false,
            sessionID: UUID(),
            helperInstance: UUID(),
            originalProxies: [absentService, customService],
            appliedProxies: planned,
            proxyMutationPending: true
        )
        let roundTripped = try JSONDecoder().decode(TUNRecoverySnapshot.self, from: try NativeWire.canonical(writeAhead))
        #expect(roundTripped.proxyMutationPending == true)
        #expect(roundTripped.appliedProxies == planned)

        // Recovery decisions for crash before commit vs crash after commit vs external mutation.
        let before = absentService.originalProxies
        let applied = planned[0].originalProxies
        let external = PreferenceEntity.present([
            kSCPropNetProxiesHTTPEnable as String: .integer(1),
            kSCPropNetProxiesHTTPProxy as String: .string("127.0.0.1"),
            kSCPropNetProxiesHTTPPort as String: .integer(19999),
        ])
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: before, applied: applied, current: before) == "alreadyOriginal")
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: before, applied: applied, current: applied) == "restoreOriginal")
        #expect(NativeTUNReconcile.proxyRestoreDecision(before: before, applied: applied, current: external) == "preserveExternal")
    }

    @Test("CoreWorkerSession releases NativeCoreArbiter to idle on firstError and concurrent stop()")
    func coreWorkerSessionReleasesArbiterOnFirstErrorAndConcurrentStop() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try TransportTestFixtures.makeIsolatedTempDir("worker-arbiter-stop")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let sourceWorker = TransportTestFixtures.repoRoot
            .appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try TransportTestFixtures.copyExecutable(sourceWorker, to: bundledWorker)
        let workerSHA = try NativeFiles.digest(bundledWorker)

        let sourceCore = TransportTestFixtures.repoRoot
            .appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let corePin = try NativeCodePin.inspect(sourceCore)

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let workerPin = try #require(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents))
        let dirPin = try NativeFiles.directory(workDir)

        // 1. Failing startWorker records firstError on session yet cleanly stops and releases NativeCoreArbiter to idle.
        let invalidConfig = Data("{\"inbounds\":[{\"type\":\"nonexistent-proto\"}]}".utf8)
        let digest = NativeWire.digest(invalidConfig)
        let revision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: digest,
            sidecarDigest: digest,
            assetBaseDigest: digest
        )
        let descriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(invalidConfig.count),
            sourceDigest: digest,
            coreDigest: digest,
            coreManifestDigest: manifest.manifestDigest,
            directory: dirPin
        )
        let coordinator = CoreLifecycleCoordinator()
        do {
            _ = try await coordinator.startWorker(
                bytes: invalidConfig,
                descriptor: descriptor,
                corePin: corePin,
                manifest: manifest,
                contents: contents,
                ownerID: UUID(),
                cancellation: NativeRuntimeCancellation()
            )
            Issue.record("Expected startWorker to fail on invalid inbound config")
        } catch let failure as NativeWorkerStartFailure {
            #expect(failure.evidence.child?.reaped == true)
            #expect(failure.evidence.child?.alive == false)
            #expect(failure.evidence.cleanup.parentOwnWait == true)
            #expect(failure.evidence.cleanup.readerJoined == true)
            #expect(failure.evidence.cleanup.stdinClosed == true)
            #expect(failure.evidence.cleanup.stdoutStderrClosed == true)
            #expect(failure.evidence.cleanup.closeFailures.isEmpty)
            #expect(failure.evidence.cleanup.confirmed == true)
        }
        #expect(NativeCoreArbiter.shared.state == "idle")

        // 2. Concurrent stop() calls on CoreWorkerSession with firstError != nil all join reap/output/release cleanly.
        let claim = try NativeCoreArbiter.shared.reserve(
            session: UUID(),
            instance: UUID(),
            generation: UUID(),
            backend: "native-core-worker-v1",
            ownerID: UUID()
        )
        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, claim: claim)
        do {
            _ = try await session.startAndAwaitReady(
                configuration: invalidConfig,
                workingDir: workDir.path,
                expectedListeners: [],
                cancellation: NativeRuntimeCancellation()
            )
            Issue.record("Expected startAndAwaitReady to fail on invalid config")
        } catch {
            // Expected failure populates firstError.
        }
        #expect(session.firstError != nil)

        let receipts = await withTaskGroup(of: NativeProcessReceipt.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    await session.stop()
                }
            }
            var collected: [NativeProcessReceipt] = []
            for await receipt in group {
                collected.append(receipt)
            }
            return collected
        }
        #expect(receipts.count == 4)
        for receipt in receipts {
            #expect(receipt.reaped == true)
            #expect(receipt.alive == false)
        }
        let io = session.ioCleanupSnapshot()
        #expect(io.channelClosed == true)
        #expect(io.outputClosed == true)
        #expect(io.readerJoined == true)
        #expect(io.closeFailures.isEmpty)
        #expect(session.cleanupConfirmed == true)
        #expect(NativeCoreArbiter.shared.state == "idle")
    }
}

@Suite("v9 transport fixes")
struct V9TransportFixTests {
    @Test("NativeTUNLink.mutatingCommands covers only mutating commands")
    func mutatingCommandsSet() {
        #expect(NativeTUNLink.mutatingCommands == ["begin", "chunk", "start", "reload", "stop", "repair"])
        for command in ["hello", "status", "health", "wakeNotify", "heartbeat", "listeners", "verifyListener", "acceptedPeer", "verifyPeer", "proofs", "diagnostics"] {
            #expect(!NativeTUNLink.mutatingCommands.contains(command))
        }
    }

    @Test("restoreRecoverySnapshot persistCleaned false leaves disk uncleaned until explicit save")
    func restoreDefersCleanedPersistence() throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("v9-persist")
        defer { try? FileManager.default.removeItem(at: dir) }
        let network = try NativeTUNNetwork(root: dir)
        let snapshot = TUNRecoverySnapshot(
            cleaned: false,
            sessionID: UUID(),
            helperInstance: UUID(),
            workerPID: nil,
            workerInstanceID: nil,
            utunName: "utun99",
            utunIndex: 99,
            pfAnchorApplied: false,
            reason: "takeover-active"
        )
        try network.saveRecoverySnapshot(snapshot)
        let file = dir.appendingPathComponent("tun-recovery-snapshot.json")
        let restored = try network.restoreRecoverySnapshot(snapshot, reason: "test", persistCleaned: false)
        #expect(restored.cleaned)
        let before = try JSONDecoder().decode(TUNRecoverySnapshot.self, from: Data(contentsOf: file))
        #expect(!before.cleaned)
        try network.saveRecoverySnapshot(restored)
        let after = try JSONDecoder().decode(TUNRecoverySnapshot.self, from: Data(contentsOf: file))
        #expect(after.cleaned)
    }

    @Test("saveRecoverySnapshot deduplicates semantically identical snapshots despite advancing updatedAt")
    func saveRecoverySnapshotDeduplicatesIdenticalState() throws {
        let dir = try TransportTestFixtures.makeIsolatedTempDir("snapshot-dedup")
        defer { try? FileManager.default.removeItem(at: dir) }
        let network = try NativeTUNNetwork(root: dir)
        var snapshot = TUNRecoverySnapshot(
            cleaned: false,
            sessionID: UUID(),
            helperInstance: UUID(),
            workerPID: 4242,
            workerInstanceID: UUID(),
            utunName: "utun7",
            utunIndex: 7,
            pfAnchorApplied: true,
            reason: nil
        )
        try network.saveRecoverySnapshot(snapshot)
        #expect(network.writes == 1)

        // Repeated saves with identical semantic state (even with different updatedAt) must NOT write to disk.
        for i in 1...5 {
            var copy = snapshot
            copy.updatedAt = Date().addingTimeInterval(Double(i))
            try network.saveRecoverySnapshot(copy)
        }
        #expect(network.writes == 1)

        // Mutating any real recovery field must persist immediately.
        snapshot.workerPID = 4243
        try network.saveRecoverySnapshot(snapshot)
        #expect(network.writes == 2)
    }
}

private final class SerialGateProbeState: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = 0
    private var maxInFlight = 0
    private var completed = 0

    func enter() {
        lock.withLock {
            inFlight += 1
            if inFlight > maxInFlight {
                maxInFlight = inFlight
            }
        }
    }

    func exit() {
        lock.withLock {
            inFlight -= 1
            completed += 1
        }
    }

    func snapshot() -> (maxInFlight: Int, completed: Int) {
        lock.withLock { (maxInFlight, completed) }
    }
}

@Suite("v10 async serial gate fixes")
struct V10AsyncSerialGateTests {
    @Test("24 concurrent waiters serialize non-blockingly with maxInFlight == 1")
    func highConcurrencyNonBlockingSerialization() async throws {
        let gate = NativeAsyncSerialGate()
        let probe = SerialGateProbeState()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    try await gate.acquire()
                    defer { gate.release() }
                    probe.enter()
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.005) {
                            continuation.resume()
                        }
                    }
                    probe.exit()
                }
            }
            try await group.waitForAll()
        }

        let stats = probe.snapshot()
        #expect(stats.maxInFlight == 1)
        #expect(stats.completed == 24)
    }

    @Test("queued task cancellation and abort wake waiters without stalling gate")
    func cancellationAndAbortWakeWaiters() async throws {
        let gate = NativeAsyncSerialGate()
        try await gate.acquire()

        let cancelledTask = Task {
            try await gate.acquire()
            gate.release()
        }
        // Yield briefly so cancelledTask enqueues onto waiters before cancellation.
        try await Task.sleep(for: .milliseconds(20))
        cancelledTask.cancel()

        do {
            try await cancelledTask.value
            Issue.record("Expected cancelledTask to throw CancellationError")
        } catch is CancellationError {
            // expected
        }

        let nextWaiter = Task {
            try await gate.acquire()
            gate.release()
        }
        try await Task.sleep(for: .milliseconds(20))
        gate.release()
        try await nextWaiter.value

        try await gate.acquire()
        let abortedWaiter = Task<String, Never> {
            do {
                try await gate.acquire()
                gate.release()
                return "unexpected"
            } catch let error as NativeRuntimeFailure {
                return error.code
            } catch {
                return "other:\(error)"
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        gate.abort(.init("tunOutcomeUnknown", "aborted"))
        let code = await abortedWaiter.value
        #expect(code == "tunOutcomeUnknown")
        #expect(gate.isAborted)
        gate.release()
    }
}
