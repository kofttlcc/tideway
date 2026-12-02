import Foundation
import Darwin
import os
import Testing
import TidewayTestSupport
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport

private enum ProcessAttributionFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "proc-attr", label: label)
    }

    static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }

    static func buildConnectionFrame(
        id: String = "conn-1",
        processID: UInt64? = nil,
        userID: UInt64? = nil,
        userName: String? = nil,
        processPath: String? = nil,
        packages: [String] = []
    ) -> Data {
        var proc = Data()
        if let processID { proc += ProtoMessage.field(1, processID) }
        if let userID { proc += ProtoMessage.field(2, userID) }
        if let userName { proc += ProtoMessage.field(3, userName) }
        if let processPath { proc += ProtoMessage.field(4, processPath) }
        for pkg in packages { proc += ProtoMessage.field(5, pkg) }

        var frame = Data()
        frame += ProtoMessage.field(1, id)
        frame += ProtoMessage.field(2, "mixed-in")
        frame += ProtoMessage.field(5, "tcp")
        frame += ProtoMessage.field(6, "127.0.0.1:50000")
        frame += ProtoMessage.field(7, "1.1.1.1:443")
        frame += ProtoMessage.field(8, "example.com")
        frame += ProtoMessage.field(12, 1_700_000_000_000)
        frame += ProtoMessage.field(16, 100)
        frame += ProtoMessage.field(17, 200)
        frame += ProtoMessage.field(18, "FINAL")
        frame += ProtoMessage.field(19, "DIRECT")
        if !proc.isEmpty {
            frame += ProtoMessage.field(22, proc)
        }
        return frame
    }
}

@Suite("R3 Process Attribution, NativeProcessIdentity & FD 4 Wiring Tests", .serialized)
struct ProcessAttributionTests {
    @Test("NativeProcessIdentityResolver enriches .app, nested Helper .app, CLI binary, UID 0 boundary, packages, and unattributed")
    func processIdentityResolutionAndProtoDecoding() throws {
        let dir = try ProcessAttributionFixtures.makeTempDir("bundle")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Real .app on disk with CFBundleIdentifier and CFBundleDisplayName
        let appBundle = dir.appendingPathComponent("TestBrowser.app", isDirectory: true)
        let appContents = appBundle.appendingPathComponent("Contents", isDirectory: true)
        let appMacOS = appContents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: appMacOS, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.TestBrowser",
            "CFBundleName": "TestBrowser",
            "CFBundleDisplayName": "Test Browser Display",
            "CFBundleExecutable": "TestBrowser"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appContents.appendingPathComponent("Info.plist"))

        let helperExe = appBundle
            .appendingPathComponent("Contents/Frameworks/TestBrowser Helper.app/Contents/MacOS/TestBrowser Helper")
            .path

        let helperFrame = ProcessAttributionFixtures.buildConnectionFrame(
            id: "c-helper",
            processID: 4242,
            userID: 501,
            userName: "alice",
            processPath: helperExe
        )
        let helperConn = try NativeAPIConnection.read(helperFrame)
        let helperIdentity = helperConn.processIdentity
        #expect(helperIdentity.kind == .application)
        #expect(helperIdentity.displayName == "Test Browser Display")
        #expect(helperIdentity.executableName == "TestBrowser Helper")
        #expect(helperIdentity.appBundlePath == appBundle.path)
        #expect(helperIdentity.bundleID == "com.example.TestBrowser")
        #expect(helperIdentity.userID == 501)
        #expect(helperIdentity.userName == "alice")
        #expect(!helperIdentity.isSystemBoundary)

        // Update retains process attribution fields
        let updated = helperConn.update(up: 50, down: 75, closed: 0)
        #expect(updated.processIdentity == helperIdentity)

        // 2. Non-existent / synthetic .app falls back cleanly to stem
        let syntheticApp = NativeProcessIdentityResolver.resolve(
            processPath: "/Applications/SyntheticDemo.app/Contents/MacOS/SyntheticDemo",
            userID: 501,
            userName: "alice"
        )
        #expect(syntheticApp.kind == .application)
        #expect(syntheticApp.displayName == "SyntheticDemo")
        #expect(syntheticApp.executableName == "SyntheticDemo")
        #expect(syntheticApp.bundleID == nil)

        // 3. CLI executable
        let cliFrame = ProcessAttributionFixtures.buildConnectionFrame(
            id: "c-cli",
            processID: 1234,
            userID: 501,
            userName: "alice",
            processPath: "/usr/bin/curl"
        )
        let cliConn = try NativeAPIConnection.read(cliFrame)
        #expect(cliConn.processIdentity.kind == .executable)
        #expect(cliConn.processIdentity.displayName == "curl")
        #expect(cliConn.processIdentity.executableName == "curl")
        #expect(cliConn.processIdentity.bundleID == nil)
        #expect(!cliConn.processIdentity.isSystemBoundary)

        // 4. UID 0 root system boundary preserved distinctly from nil
        let rootFrame = ProcessAttributionFixtures.buildConnectionFrame(
            id: "c-root",
            processID: 88,
            userID: 0,
            userName: "root",
            processPath: "/usr/sbin/mDNSResponder"
        )
        let rootConn = try NativeAPIConnection.read(rootFrame)
        #expect(rootConn.userID == Optional(0))
        #expect(rootConn.processIdentity.kind == .systemBoundary)
        #expect(rootConn.processIdentity.userID == Optional(0))
        #expect(rootConn.processIdentity.isSystemBoundary)
        #expect(rootConn.processIdentity.displayName.contains("mDNSResponder"))

        let rootNoPath = NativeProcessIdentityResolver.resolve(processPath: nil, userID: 0, userName: nil)
        #expect(rootNoPath.kind == .systemBoundary)
        #expect(rootNoPath.userID == Optional(0))
        #expect(rootNoPath.isSystemBoundary)

        // 5. Proto3 negative int32 (-1) normalizes to nil UID instead of UInt64.max
        let negUIDFrame = ProcessAttributionFixtures.buildConnectionFrame(
            id: "c-neg-uid",
            processID: 99,
            userID: UInt64.max,
            processPath: "/usr/bin/nc"
        )
        let negConn = try NativeAPIConnection.read(negUIDFrame)
        #expect(negConn.processIdentity.userID == nil)
        #expect(negConn.processIdentity.kind == .executable)
        #expect(!negConn.processIdentity.isSystemBoundary)
        #expect(NativeProcessIdentityResolver.normalizeUserID(UInt64(1) << 32) == nil)
        #expect(NativeProcessIdentityResolver.normalizeUserID(UInt64(UInt32.max)) == nil)
        #expect(NativeProcessIdentityResolver.normalizeUserID(0) == Optional(0))

        // 6. Package-only & completely unattributed fallback
        let pkgIdentity = NativeProcessIdentityResolver.resolve(
            processPath: nil,
            userID: 1001,
            userName: nil,
            packages: ["com.example.pkg"]
        )
        #expect(pkgIdentity.kind == .package)
        #expect(pkgIdentity.displayName == "com.example.pkg")
        #expect(!pkgIdentity.isSystemBoundary)

        let emptyConn = try NativeAPIConnection.read(ProcessAttributionFixtures.buildConnectionFrame(id: "c-empty"))
        #expect(emptyConn.processIdentity.kind == .unattributed)
        #expect(emptyConn.processIdentity.isSystemBoundary)
        #expect(!emptyConn.processIdentity.displayName.isEmpty)
    }

    @Test("CoreWorkerSession.spawn forwards FD 4 cleanly when originAgentFD is provided and rejects invalid FDs")
    func coreWorkerSessionFD4ForwardingAndValidation() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try ProcessAttributionFixtures.makeTempDir("fd4-spawn")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let sourceWorker = ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try ProcessAttributionFixtures.copyExecutable(sourceWorker, to: bundledWorker)
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box"))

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
        var workStat = stat()
        let workDirFD = Darwin.open(workDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        #expect(workDirFD >= 0)
        #expect(Darwin.fstat(workDirFD, &workStat) == 0)
        Darwin.close(workDirFD)
        let dirPin = NativeDirectoryPin(path: workDir.path, device: UInt64(workStat.st_dev), inode: UInt64(workStat.st_ino))

        // 1. Invalid originAgentFD throws before spawning any child and leaves arbiter idle
        #expect(throws: NativeRuntimeFailure.self) {
            _ = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: -1)
        }
        #expect(NativeCoreArbiter.shared.state == "idle")

        // 2. Valid AF_UNIX socketpair passed as originAgentFD spawns cleanly and parent retains both FDs until explicit close
        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let configObj: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ]
        let cfgBytes = try JSONSerialization.data(withJSONObject: configObj)

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: sv[1])
        // Parent's original sv[1] must still be valid (dup'd before spawn and temp dup closed)
        #expect(Darwin.fcntl(sv[1], F_GETFD) != -1)

        let receipt = try await session.startAndAwaitReady(
            configuration: cfgBytes,
            workingDir: workDir.path,
            expectedListeners: [NativeListenerExpectation(port: UInt16(mixedPort))],
            cancellation: NativeRuntimeCancellation()
        )
        #expect(receipt.alive)
        #expect(session.latestStatus?.hasParentProof == true)
        #expect(session.latestStatus?.ownerPrincipalAuthorized == true)
        #expect(session.latestStatus?.principalUID == UInt32(Darwin.getuid()))
        #expect((session.latestStatus?.principalUID ?? 0) != 0)

        let stopped = await session.stop()
        #expect(stopped.reaped)
        #expect(!stopped.alive)
        #expect(session.cleanupConfirmed)
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("NativeTUNService tracks, replaces, rejects invalid sessions, and cleans up peer originAgent sockets")
    func nativeTUNServiceOriginAgentRegistrationAndCleanup() async throws {
        let dir = try ProcessAttributionFixtures.makeTempDir("tun-service")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let rootDir = dir.appendingPathComponent("tun-root", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)

        let sourceCore = ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let bundledCore = helpers.appendingPathComponent("sing-box")
        try ProcessAttributionFixtures.copyExecutable(sourceCore, to: bundledCore)
        let corePin = try NativeCodePin.inspect(bundledCore)

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let manifestData = try NativeWire.canonical(manifest)
        try manifestData.write(to: resources.appendingPathComponent("NativeRuntime.json"))

        let service = try NativeTUNService(contents: contents, root: rootDir, core: corePin)
        await service.recover()

        // Observe self process so hello passes peer.execution.revalidate() without touching system dirs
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
        let peer = NativeTUNPeer(id: UUID(), uid: geteuid(), execution: selfObs)
        let sessionID = UUID()

        // Before hello: registration must be rejected
        var sv1: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv1) == 0)
        defer {
            if sv1[0] >= 0 { Darwin.close(sv1[0]) }
            if sv1[1] >= 0 { Darwin.close(sv1[1]) }
        }
        #expect(await service.registerOriginAgentSocket(sv1[1], for: peer.id, session: sessionID) == false)

        // Hello registers session
        let helloResp = await service.handle(NativeTUNRequest("hello", session: sessionID), peer: peer)
        #expect(helloResp.successful)

        // Mismatched session rejected
        #expect(await service.registerOriginAgentSocket(sv1[1], for: peer.id, session: UUID()) == false)
        // Non-socket FD (pipe) rejected
        var pipeFDs: [Int32] = [-1, -1]
        #expect(Darwin.pipe(&pipeFDs) == 0)
        defer {
            if pipeFDs[0] >= 0 { Darwin.close(pipeFDs[0]) }
            if pipeFDs[1] >= 0 { Darwin.close(pipeFDs[1]) }
        }
        #expect(await service.registerOriginAgentSocket(pipeFDs[0], for: peer.id, session: sessionID) == false)

        // Valid socketpair accepted
        #expect(await service.registerOriginAgentSocket(sv1[1], for: peer.id, session: sessionID) == true)
        #expect(await service.hasOriginAgentSocket(for: peer.id) == true)
        #expect(await service.registeredOriginAgentSocketCount == 1)

        // Replacing socket keeps count == 1 and closes prior FD
        var sv2: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv2) == 0)
        defer {
            if sv2[0] >= 0 { Darwin.close(sv2[0]) }
            if sv2[1] >= 0 { Darwin.close(sv2[1]) }
        }
        #expect(await service.registerOriginAgentSocket(sv2[1], for: peer.id, session: sessionID) == true)
        #expect(await service.registeredOriginAgentSocketCount == 1)

        // Disconnecting peer removes and closes its registered socket
        await service.disconnected(peer.id)
        #expect(await service.hasOriginAgentSocket(for: peer.id) == false)
        #expect(await service.registeredOriginAgentSocketCount == 0)

        #expect(await service.shutdownConfirmed() == true)
    }

    @Test("T5-Transport: Whitespace processPath, UInt64.max counters, and malformed protobuf varints fail safely")
    func whitespaceProcessPathUInt64OverflowAndMalformedProtobuf() throws {
        // 1. Whitespace-only processPath resolves to .unattributed
        let wsIdentity = NativeProcessIdentityResolver.resolve(
            processPath: "   \t ",
            userID: 501,
            userName: "mac",
            packages: []
        )
        #expect(wsIdentity.kind == .unattributed)
        #expect(wsIdentity.executableName == nil)

        // 2. UInt64.max uplink/downlink decoding and TidewayTrafficBreakdownEntry.totalBytes never trap
        let maxProto = ProtoMessage.field(1, "conn-max")
            + ProtoMessage.field(16, UInt64.max)
            + ProtoMessage.field(17, UInt64.max)
        let decodedMax = try NativeAPIConnection.read(maxProto)
        #expect(decodedMax.uplink == UInt64.max)
        #expect(decodedMax.downlink == UInt64.max)
        let entry = TidewayTrafficBreakdownEntry(
            dimension: .process,
            key: "max",
            displayName: "max",
            uploadBytes: UInt64.max,
            downloadBytes: UInt64.max,
            connectionCount: 1
        )
        #expect(entry.totalBytes == UInt64.max)

        // 3. Truncated / oversized protobuf varints throw cleanly without trapping
        let truncatedVarint = Data([0x08, 0x80]) // tag 1 varint truncated
        #expect(throws: (any Error).self) {
            _ = try ProtoMessage(truncatedVarint)
        }
        let oversizedVarint = Data([0x08] + Array(repeating: UInt8(0x80), count: 10) + [0x01]) // >10 varint bytes
        #expect(throws: (any Error).self) {
            _ = try ProtoMessage(oversizedVarint)
        }
        let truncatedLengthDelimited = Data([0x0A, 0x05, 0x41, 0x42]) // claims 5 bytes, only 2 present
        #expect(throws: (any Error).self) {
            _ = try ProtoMessage(truncatedLengthDelimited)
        }
    }

    @Test("R7-Bug5: NativeAPIConnection.update saturates UInt64.max counters instead of trapping")
    func connectionUpdateSaturatesUInt64Overflow() throws {
        let maxProto = ProtoMessage.field(1, "conn-max-update")
            + ProtoMessage.field(16, UInt64.max)
            + ProtoMessage.field(17, UInt64.max)
        let decodedMax = try NativeAPIConnection.read(maxProto)
        #expect(decodedMax.uplink == UInt64.max)
        #expect(decodedMax.downlink == UInt64.max)

        let saturatedOne = decodedMax.update(up: 1, down: 1)
        #expect(saturatedOne.uplink == UInt64.max)
        #expect(saturatedOne.downlink == UInt64.max)
        #expect(saturatedOne.upRate == 1)
        #expect(saturatedOne.downRate == 1)

        let saturatedMax = decodedMax.update(up: UInt64.max, down: UInt64.max, closed: 999)
        #expect(saturatedMax.uplink == UInt64.max)
        #expect(saturatedMax.downlink == UInt64.max)
        #expect(saturatedMax.closedAt == 999)
    }

    @Test("Live NativeCoreWorker (rebuilt) attributes /usr/bin/curl & dual-stack AF_INET6 client, enforces process rules, and streams SubscribeConnections into TidewayTrafficStatsStore")
    func liveNativeCoreWorkerProcessAttributionDualStackAndStats() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try ProcessAttributionFixtures.makeTempDir("live-worker-proc")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let sourceWorker = ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try ProcessAttributionFixtures.copyExecutable(sourceWorker, to: bundledWorker)
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box"))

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
        var workStat = stat()
        let workDirFD = Darwin.open(workDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        #expect(workDirFD >= 0)
        #expect(Darwin.fstat(workDirFD, &workStat) == 0)
        Darwin.close(workDirFD)
        let dirPin = NativeDirectoryPin(path: workDir.path, device: UInt64(workStat.st_dev), inode: UInt64(workStat.st_ino))

        // Start a local loopback HTTP server so zero external network access is needed.
        let srvFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #expect(srvFD >= 0)
        var yes: Int32 = 1
        _ = Darwin.setsockopt(srvFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var srvAddr = sockaddr_in()
        srvAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        srvAddr.sin_family = sa_family_t(AF_INET)
        srvAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        srvAddr.sin_port = 0
        let bound = withUnsafePointer(to: &srvAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(srvFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bound == 0)
        #expect(Darwin.listen(srvFD, 16) == 0)
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(srvFD, $0, &boundLen)
            }
        }
        #expect(gotName == 0)
        let targetPort = Int(UInt16(bigEndian: boundAddr.sin_port))

        let srvStopped = OSAllocatedUnfairLock(initialState: false)
        let acceptQueue = DispatchQueue(label: "tideway.test.loopback.http")
        acceptQueue.async {
            while !srvStopped.withLock({ $0 }) {
                var clientAddr = sockaddr_in()
                var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let cfd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.accept(srvFD, $0, &clientLen)
                    }
                }
                if cfd < 0 { break }
                DispatchQueue.global().async {
                    defer { Darwin.close(cfd) }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    _ = Darwin.read(cfd, &buf, buf.count)
                    let payload = "TIDEWAY_PROC_OK_200"
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(payload.utf8.count)\r\nConnection: close\r\n\r\n\(payload)"
                    _ = resp.withCString { cstr in
                        Darwin.write(cfd, cstr, strlen(cstr))
                    }
                }
            }
        }
        defer {
            srvStopped.withLock { $0 = true }
            Darwin.shutdown(srvFD, SHUT_RDWR)
            Darwin.close(srvFD)
        }

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        // Notice: final is PROXY_SINK (block). curl & Python ONLY reach targetPort if find_process + PROCESS-NAME rules match!
        let configObj: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "services": [
                ["type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": apiPort]
            ],
            "inbounds": [
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort, "set_system_proxy": false]
            ],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "block", "tag": "PROXY_SINK"]
            ],
            "route": [
                "find_process": true,
                "final": "PROXY_SINK",
                "rules": [
                    ["process_name": ["curl"], "action": "route", "outbound": "DIRECT"],
                    ["process_path_regex": ["(^|/)[Pp]ython[^/]*$"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let cfgBytes = try JSONSerialization.data(withJSONObject: configObj)

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: sv[1])
        defer {
            Task { _ = await session.stop() }
        }

        let receipt = try await session.startAndAwaitReady(
            configuration: cfgBytes,
            workingDir: workDir.path,
            expectedListeners: [
                NativeListenerExpectation(port: UInt16(mixedPort)),
                NativeListenerExpectation(port: UInt16(apiPort))
            ],
            cancellation: NativeRuntimeCancellation()
        )
        #expect(receipt.alive)
        #expect(session.latestStatus?.hasParentProof == true)
        #expect(session.latestStatus?.ownerPrincipalAuthorized == true)
        #expect(session.latestStatus?.principalUID == UInt32(Darwin.getuid()))

        let ownedListeners = try await session.ownedTCPListeners()
        let apiListener = try #require(ownedListeners.first { $0.port == UInt16(apiPort) })
        let endpoint = NativeAPIEndpoint(
            choice: NativeAPIChoice(
                id: "tideway-api",
                label: "tideway-api",
                availability: "available",
                nativeListen: "127.0.0.1",
                nativePort: UInt16(apiPort),
                sourcePointer: "/services/0"
            ),
            secret: "",
            listener: apiListener,
            owner: session,
            options: .init()
        )

        let observedConnections = OSAllocatedUnfairLock<[String: NativeAPIConnection]>(initialState: [:])
        let streamTask = Task {
            try await NativeAPIWire.run(
                endpoint,
                method: "SubscribeConnections",
                message: ProtoMessage.field(1, UInt64(100_000_000)),
                streaming: true
            ) { frame in
                let event = try ProtoMessage(frame)
                observedConnections.withLock { dict in
                    if event.number(2) != 0 {
                        dict.removeAll()
                    }
                    for raw in event.bytes(1) {
                        guard let p = try? ProtoMessage(raw) else { continue }
                        let id = p.string(2)
                        if let body = p.bytes(3).first, let conn = try? NativeAPIConnection.read(body) {
                            dict[conn.id] = conn
                        } else if let existing = dict[id] {
                            dict[id] = existing.update(up: p.number(4), down: p.number(5), closed: p.number(6))
                        }
                    }
                }
            }
        }
        defer { streamTask.cancel() }

        // Give SubscribeConnections a brief moment to establish stream
        try await Task.sleep(nanoseconds: 150_000_000)

        // 1. Run real Apple-signed /usr/bin/curl via mixed HTTP proxy
        let curlProc = Process()
        curlProc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curlProc.arguments = [
            "-sS", "--max-time", "5",
            "--proxy", "http://127.0.0.1:\(mixedPort)",
            "http://127.0.0.1:\(targetPort)/curl-probe"
        ]
        let curlOut = Pipe()
        curlProc.standardOutput = curlOut
        curlProc.standardError = Pipe()
        try curlProc.run()
        curlProc.waitUntilExit()
        #expect(curlProc.terminationStatus == 0)
        let curlBody = String(decoding: curlOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(curlBody == "TIDEWAY_PROC_OK_200")

        // 2. Run dual-stack AF_INET6 (IPV6_V6ONLY=0) python3 connecting to ::ffff:127.0.0.1:mixedPort
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") {
            let pyScript = """
            import socket
            s = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
            s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            s.settimeout(5)
            s.connect(("::ffff:127.0.0.1", \(mixedPort)))
            req = b"CONNECT 127.0.0.1:\(targetPort) HTTP/1.1\\r\\nHost: 127.0.0.1:\(targetPort)\\r\\n\\r\\n"
            s.sendall(req)
            buf = b""
            while b"\\r\\n\\r\\n" not in buf:
                chunk = s.recv(1024)
                if not chunk: break
                buf += chunk
            assert b"200" in buf, f"CONNECT failed: {buf!r}"
            s.sendall(b"GET /py-dualstack HTTP/1.1\\r\\nHost: 127.0.0.1\\r\\nConnection: close\\r\\n\\r\\n")
            resp = b""
            while True:
                c = s.recv(4096)
                if not c: break
                resp += c
            s.close()
            assert b"TIDEWAY_PROC_OK_200" in resp, f"bad resp: {resp!r}"
            """
            let pyProc = Process()
            pyProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            pyProc.arguments = ["-c", pyScript]
            let pyErr = Pipe()
            pyProc.standardOutput = Pipe()
            pyProc.standardError = pyErr
            try pyProc.run()
            pyProc.waitUntilExit()
            let pyStderr = String(decoding: pyErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(pyProc.terminationStatus == 0, "dual-stack Python probe failed: \(pyStderr)")
        }

        // Wait up to 3s for SubscribeConnections to emit frames with curl & Python process attribution
        var foundCurl: NativeAPIConnection?
        var foundPython: NativeAPIConnection?
        for _ in 0..<30 {
            let values = observedConnections.withLock { Array($0.values) }
            foundCurl = values.first { ($0.processPath ?? "").hasSuffix("/curl") }
            foundPython = values.first {
                let path = ($0.processPath ?? "").lowercased()
                return path.contains("python")
            }
            if foundCurl != nil && (!FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") || foundPython != nil) {
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        let curlConn = try #require(foundCurl, "SubscribeConnections did not attribute /usr/bin/curl")
        #expect(curlConn.processPath == "/usr/bin/curl")
        #expect(curlConn.outbound == "DIRECT")
        #expect(curlConn.processIdentity.kind == .executable)
        #expect(curlConn.processIdentity.displayName == "curl")
        #expect(curlConn.processIdentity.userID == Optional(Int32(geteuid())))

        if FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") {
            let pyConn = try #require(foundPython, "SubscribeConnections did not attribute dual-stack AF_INET6 Python")
            #expect(pyConn.outbound == "DIRECT")
            #expect(pyConn.processIdentity.kind != .unattributed)
        }

        // Verify TidewayTrafficStatsStore attributes live worker connection by process & domain/IP & cumulative bytes
        let statsDir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-live-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: statsDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: statsDir) }
        let statsStore = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0)
        let allConns = observedConnections.withLock { Array($0.values) }
        let samples = allConns.map { conn -> TidewayTrafficConnectionSample in
            let id = NativeProcessIdentityResolver.resolve(connection: conn)
            return TidewayTrafficConnectionSample(
                id: conn.id,
                uploadBytes: max(1, conn.uplink),
                downloadBytes: max(1, conn.downlink),
                processPath: conn.processPath,
                processDisplayName: id.displayName,
                executableName: id.executableName,
                bundleID: id.bundleID,
                appBundlePath: id.appBundlePath,
                userID: id.userID.flatMap { $0 >= 0 ? UInt32($0) : nil },
                userName: id.userName ?? conn.userName,
                isSystemBoundary: id.kind == .systemBoundary,
                packageNames: conn.packages,
                domain: conn.domain,
                destination: conn.destination,
                rule: conn.rule,
                outbound: conn.outbound,
                outboundType: conn.outboundType,
                chain: conn.chain,
                network: conn.network,
                protocolName: conn.protocolName,
                inboundType: conn.inboundType,
                createdAt: Date(),
                closedAt: nil
            )
        }
        try statsStore.ingest(sessionID: "live-worker-test", connections: samples, flushImmediately: true)
        let statsSnap = statsStore.snapshot(window: .cumulative)
        #expect(statsSnap.byProcess.contains { $0.key != "unattributed" && $0.displayName == "curl" && $0.totalBytes > 0 })
        #expect(statsSnap.totalBytes > 0)

        streamTask.cancel()
        let stopped = await session.stop()
        #expect(stopped.reaped)
    }

    @Test("Live NativeCoreWorker (rebuilt) attributes Global-mode traffic without process rules across IPv6 ::1, dual-stack ::ffff:127.0.0.1, and >8300-FD sibling")
    func liveNativeCoreWorkerGlobalModeIPv6AndHighFDAttribution() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try ProcessAttributionFixtures.makeTempDir("live-worker-global-ipv6")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let sourceWorker = ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try ProcessAttributionFixtures.copyExecutable(sourceWorker, to: bundledWorker)
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(ProcessAttributionFixtures.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box"))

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
        var workStat = stat()
        let workDirFD = Darwin.open(workDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        #expect(workDirFD >= 0)
        #expect(Darwin.fstat(workDirFD, &workStat) == 0)
        Darwin.close(workDirFD)
        let dirPin = NativeDirectoryPin(path: workDir.path, device: UInt64(workStat.st_dev), inode: UInt64(workStat.st_ino))

        let srvFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #expect(srvFD >= 0)
        var yes: Int32 = 1
        _ = Darwin.setsockopt(srvFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var srvAddr = sockaddr_in()
        srvAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        srvAddr.sin_family = sa_family_t(AF_INET)
        srvAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        srvAddr.sin_port = 0
        let bound = withUnsafePointer(to: &srvAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(srvFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bound == 0)
        #expect(Darwin.listen(srvFD, 16) == 0)
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(srvFD, $0, &boundLen)
            }
        }
        #expect(gotName == 0)
        let targetPort = Int(UInt16(bigEndian: boundAddr.sin_port))

        let srvStopped = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue(label: "tideway.test.global.http").async {
            while !srvStopped.withLock({ $0 }) {
                var clientAddr = sockaddr_in()
                var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let cfd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.accept(srvFD, $0, &clientLen)
                    }
                }
                if cfd < 0 { break }
                DispatchQueue.global().async {
                    defer { Darwin.close(cfd) }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    _ = Darwin.read(cfd, &buf, buf.count)
                    let payload = "TIDEWAY_GLOBAL_OK"
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(payload.utf8.count)\r\nConnection: close\r\n\r\n\(payload)"
                    _ = resp.withCString { cstr in
                        Darwin.write(cfd, cstr, strlen(cstr))
                    }
                }
            }
        }
        defer {
            srvStopped.withLock { $0 = true }
            Darwin.shutdown(srvFD, SHUT_RDWR)
            Darwin.close(srvFD)
        }

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let mixed6Port = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        // Mirror real-tun-e2e: default_mode=Global, NO process_name rules, IPv4 + IPv6 loopback listeners
        let configObj: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "experimental": [
                "clash_api": ["default_mode": "Global"]
            ],
            "services": [
                ["type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": apiPort]
            ],
            "inbounds": [
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort, "set_system_proxy": false],
                ["type": "mixed", "tag": "mixed-in-v6", "listen": "::1", "listen_port": mixed6Port, "set_system_proxy": false]
            ],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "find_process": true,
                "final": "Proxy",
                "rules": [
                    ["clash_mode": "Direct", "action": "route", "outbound": "DIRECT"],
                    ["clash_mode": "Global", "action": "route", "outbound": "Proxy"]
                ]
            ]
        ]
        let cfgBytes = try JSONSerialization.data(withJSONObject: configObj)

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: sv[1])
        defer {
            Task { _ = await session.stop() }
        }

        let receipt = try await session.startAndAwaitReady(
            configuration: cfgBytes,
            workingDir: workDir.path,
            expectedListeners: [
                NativeListenerExpectation(port: UInt16(mixedPort)),
                NativeListenerExpectation(port: UInt16(mixed6Port), ipv6: true),
                NativeListenerExpectation(port: UInt16(apiPort))
            ],
            cancellation: NativeRuntimeCancellation()
        )
        #expect(receipt.alive)
        #expect(session.latestStatus?.hasParentProof == true)
        #expect(session.latestStatus?.ownerPrincipalAuthorized == true)
        #expect(session.latestStatus?.principalUID == UInt32(Darwin.getuid()))

        let ownedListeners = try await session.ownedTCPListeners()
        let apiListener = try #require(ownedListeners.first { $0.port == UInt16(apiPort) })
        let endpoint = NativeAPIEndpoint(
            choice: NativeAPIChoice(
                id: "tideway-api",
                label: "tideway-api",
                availability: "available",
                nativeListen: "127.0.0.1",
                nativePort: UInt16(apiPort),
                sourcePointer: "/services/0"
            ),
            secret: "",
            listener: apiListener,
            owner: session,
            options: .init()
        )

        let observedConnections = OSAllocatedUnfairLock<[String: NativeAPIConnection]>(initialState: [:])
        let streamTask = Task {
            try await NativeAPIWire.run(
                endpoint,
                method: "SubscribeConnections",
                message: ProtoMessage.field(1, UInt64(100_000_000)),
                streaming: true
            ) { frame in
                let event = try ProtoMessage(frame)
                observedConnections.withLock { dict in
                    if event.number(2) != 0 {
                        dict.removeAll()
                    }
                    for raw in event.bytes(1) {
                        guard let p = try? ProtoMessage(raw) else { continue }
                        let id = p.string(2)
                        if let body = p.bytes(3).first, let conn = try? NativeAPIConnection.read(body) {
                            dict[conn.id] = conn
                        } else if let existing = dict[id] {
                            dict[id] = existing.update(up: p.number(4), down: p.number(5), closed: p.number(6))
                        }
                    }
                }
            }
        }
        defer { streamTask.cancel() }
        try await Task.sleep(nanoseconds: 150_000_000)

        // Start an unrelated sibling holding 8300 open FDs while attribution runs
        var hogProc: Process?
        var hogStdinPipe: Pipe?
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") {
            let hog = Process()
            hog.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            hog.arguments = [
                "-c",
                "import os, resource, sys; s, h = resource.getrlimit(resource.RLIMIT_NOFILE); t = 10000 if (h == resource.RLIM_INFINITY or h >= 10000) else h; resource.setrlimit(resource.RLIMIT_NOFILE, (t, h)); fd = os.open('/dev/null', os.O_RDONLY); kept = [os.dup(fd) for _ in range(8300)]; print('READY', len(kept), flush=True); sys.stdin.read()"
            ]
            let inPipe = Pipe()
            let outPipe = Pipe()
            hog.standardInput = inPipe
            hog.standardOutput = outPipe
            hog.standardError = Pipe()
            try hog.run()
            hogProc = hog
            hogStdinPipe = inPipe
            let readyData = outPipe.fileHandleForReading.availableData
            #expect(String(decoding: readyData, as: UTF8.self).contains("READY"))
        }
        defer {
            hogStdinPipe?.fileHandleForWriting.closeFile()
            hogProc?.terminate()
            hogProc?.waitUntilExit()
        }

        // Run curl over native IPv6 [::1] against IPv6 loopback listener while >8300-FD sibling is alive
        let curlProc = Process()
        curlProc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curlProc.arguments = [
            "-sS", "--max-time", "5", "--noproxy", "",
            "--proxy", "http://[::1]:\(mixed6Port)",
            "http://127.0.0.1:\(targetPort)/ipv6-global"
        ]
        let curlOut = Pipe()
        curlProc.standardOutput = curlOut
        curlProc.standardError = Pipe()
        try curlProc.run()
        curlProc.waitUntilExit()
        #expect(curlProc.terminationStatus == 0)
        #expect(String(decoding: curlOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "TIDEWAY_GLOBAL_OK")

        var foundCurl: NativeAPIConnection?
        for _ in 0..<30 {
            let values = observedConnections.withLock { Array($0.values) }
            foundCurl = values.first { ($0.processPath ?? "").hasSuffix("/curl") }
            if foundCurl != nil { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let curlConn = try #require(foundCurl, "Global-mode IPv6 curl connection not attributed with >8300-FD sibling")
        #expect(curlConn.processPath == "/usr/bin/curl")
        #expect(curlConn.rule.contains("clash_mode=Global"))
        #expect(curlConn.chain.contains("Proxy"))
        #expect(curlConn.processIdentity.kind == .executable)

        let statsDir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-global-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: statsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: statsDir) }
        let statsStore = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0)
        let samples = observedConnections.withLock { Array($0.values) }.map { conn -> TidewayTrafficConnectionSample in
            let id = NativeProcessIdentityResolver.resolve(connection: conn)
            return TidewayTrafficConnectionSample(
                id: conn.id,
                uploadBytes: max(1, conn.uplink),
                downloadBytes: max(1, conn.downlink),
                processPath: conn.processPath,
                processDisplayName: id.displayName,
                executableName: id.executableName,
                bundleID: id.bundleID,
                appBundlePath: id.appBundlePath,
                userID: id.userID.flatMap { $0 >= 0 ? UInt32($0) : nil },
                userName: id.userName ?? conn.userName,
                isSystemBoundary: id.kind == .systemBoundary,
                packageNames: conn.packages,
                domain: conn.domain,
                destination: conn.destination,
                rule: conn.rule,
                outbound: conn.outbound,
                outboundType: conn.outboundType,
                chain: conn.chain,
                network: conn.network,
                protocolName: conn.protocolName,
                inboundType: conn.inboundType,
                createdAt: Date(),
                closedAt: nil
            )
        }
        try statsStore.ingest(sessionID: "global-ipv6-test", connections: samples, flushImmediately: true)
        let statsSnap = statsStore.snapshot(window: .cumulative)
        #expect(statsSnap.byProcess.contains { $0.key != "unattributed" && $0.displayName == "curl" && $0.totalBytes > 0 })
        #expect(statsSnap.byRule.contains { $0.key == "clash_mode=Global" && $0.totalBytes > 0 })
        #expect(statsSnap.byPolicy.contains { $0.policyGroup == "Proxy" && $0.totalBytes > 0 })

        streamTask.cancel()
        let stopped = await session.stop()
        #expect(stopped.reaped)
    }
}
