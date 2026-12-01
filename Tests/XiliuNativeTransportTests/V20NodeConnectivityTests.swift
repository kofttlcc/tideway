import Darwin
import Foundation
import Testing
import XiliuTestSupport
@testable import XiliuCore
@testable import XiliuNativeDocument
@testable import XiliuNativeTransport

private enum ConnectivityTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v201-conn", label: label)
    }

    static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }

    struct CoreBundle {
        let contents: URL
        let workDir: URL
        let dirPin: NativeDirectoryPin
        let corePin: NativeCodePin
        let workerPin: NativeCodePin
        let manifest: NativeRuntimeManifest
    }

    static func prepareCoreBundle(in rootDir: URL) throws -> CoreBundle {
        let contents = rootDir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let workDir = rootDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try copyExecutable(
            repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let bundledCore = resources.appendingPathComponent("native-sing-box")
        try copyExecutable(
            repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box"),
            to: bundledCore
        )

        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(bundledCore)
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let workerPin = try #require(
            try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents)
        )
        let dirPin = try NativeFiles.directory(workDir)
        return CoreBundle(
            contents: contents,
            workDir: workDir,
            dirPin: dirPin,
            corePin: corePin,
            workerPin: workerPin,
            manifest: manifest
        )
    }

    static func makeConfigJSON(
        mixedPort: Int,
        directTags: [String],
        extraOutbounds: [[String: Any]] = []
    ) throws -> Data {
        var outbounds: [[String: Any]] = directTags.map { tag in
            ["type": "direct", "tag": tag]
        }
        outbounds.append(contentsOf: extraOutbounds)
        let finalTag = directTags.first ?? "direct-1"
        let obj: [String: Any] = [
            "log": ["level": "warn"],
            "inbounds": [
                [
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": mixedPort
                ]
            ],
            "outbounds": outbounds,
            "route": [
                "find_process": true,
                "final": finalTag
            ]
        ]
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }
}

private final class LoopbackHTTPTestServer: @unchecked Sendable {
    enum Mode: Sendable {
        case keepAlive(statusCode: Int, delayMs: Int)
        case closeAfterResponse(statusCode: Int)
    }

    private let listenFD: Int32
    let port: UInt16
    private let mode: Mode
    private let lock = NSLock()
    private var stopped = false
    private var activeClientFDs: Set<Int32> = []
    private var _connectionCount = 0
    private var _requestCount = 0
    private var acceptThread: Thread?

    var connectionCount: Int {
        lock.withLock { _connectionCount }
    }

    var requestCount: Int {
        lock.withLock { _requestCount }
    }

    init(mode: Mode) throws {
        self.mode = mode
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var reuse: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRC == 0, Darwin.listen(fd, 64) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        var assigned = sockaddr_in()
        var assignedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRC = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &assignedLen)
            }
        }
        guard nameRC == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        self.listenFD = fd
        self.port = UInt16(bigEndian: assigned.sin_port)

        let thread = Thread { [weak self] in
            self?.acceptLoop()
        }
        self.acceptThread = thread
        thread.start()
    }

    func stop() {
        let fdsToClose: [Int32] = lock.withLock {
            if stopped { return [] }
            stopped = true
            let clients = Array(activeClientFDs)
            activeClientFDs.removeAll()
            return clients
        }
        Darwin.shutdown(listenFD, SHUT_RDWR)
        Darwin.close(listenFD)
        for clientFD in fdsToClose {
            Darwin.shutdown(clientFD, SHUT_RDWR)
            Darwin.close(clientFD)
        }
    }

    deinit {
        stop()
    }

    private var isStopped: Bool {
        lock.withLock { stopped }
    }

    private func acceptLoop() {
        while !isStopped {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            var noSigPipe: Int32 = 1
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let accepted = lock.withLock { () -> Bool in
                if stopped { return false }
                _connectionCount += 1
                activeClientFDs.insert(clientFD)
                return true
            }
            guard accepted else {
                Darwin.close(clientFD)
                break
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.serveClient(clientFD)
            }
        }
    }

    private func serveClient(_ clientFD: Int32) {
        defer {
            let shouldClose = lock.withLock { activeClientFDs.remove(clientFD) != nil }
            if shouldClose {
                Darwin.shutdown(clientFD, SHUT_RDWR)
                Darwin.close(clientFD)
            }
        }

        let headerDelimiter = Data("\r\n\r\n".utf8)
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while !isStopped {
            var requestReady = false
            while !isStopped {
                if let range = buffer.range(of: headerDelimiter) {
                    buffer.removeSubrange(..<range.upperBound)
                    requestReady = true
                    break
                }
                let n = Darwin.read(clientFD, &chunk, chunk.count)
                if n < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if n == 0 {
                    return
                }
                buffer.append(contentsOf: chunk[..<n])
                if buffer.count > 65_536 {
                    return
                }
            }
            guard requestReady, !isStopped else { return }

            lock.withLock {
                _requestCount += 1
            }

            switch mode {
            case .keepAlive(let statusCode, let delayMs):
                if delayMs > 0 {
                    var remaining = delayMs
                    while remaining > 0 && !isStopped {
                        let step = min(25, remaining)
                        Darwin.usleep(useconds_t(step * 1000))
                        remaining -= step
                    }
                    if isStopped { return }
                }
                let reply = "HTTP/1.1 \(statusCode) OK\r\nContent-Length: 0\r\nConnection: keep-alive\r\n\r\n"
                guard Self.writeAll(fd: clientFD, data: Data(reply.utf8)) else {
                    return
                }
            case .closeAfterResponse(let statusCode):
                let reply = "HTTP/1.1 \(statusCode) OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                _ = Self.writeAll(fd: clientFD, data: Data(reply.utf8))
                return
            }
        }
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 {
                    return false
                }
                offset += written
            }
            return true
        }
    }
}

@Suite("V20.1 Node Connectivity Tests (CoreWorkerSession, NativeTUNRPC, NativeRuntimeOwner)", .serialized)
struct V20NodeConnectivityTests {
    @Test("CoreWorkerSession.testOutbounds benchmarks Keep-Alive reuse, Connection: close fallback, timeout, refused, notFound, batch order, and parameter validation")
    func coreWorkerSessionConnectivityBenchmarks() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try ConnectivityTestFixtures.makeIsolatedTempDir("session")
        defer { try? FileManager.default.removeItem(at: dir) }

        let bundle = try ConnectivityTestFixtures.prepareCoreBundle(in: dir)

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let closedPort = try CoreNetworkHelpers.availablePort()
        let directTags = (1...8).map { "direct-\($0)" }
        let extraOutbounds: [[String: Any]] = [
            ["type": "block", "tag": "block-node"],
            ["type": "socks", "tag": "socks-refused", "server": "127.0.0.1", "server_port": closedPort]
        ]
        let configData = try ConnectivityTestFixtures.makeConfigJSON(
            mixedPort: mixedPort,
            directTags: directTags,
            extraOutbounds: extraOutbounds
        )
        let expectedListeners = [
            NativeListenerExpectation(port: UInt16(mixedPort), udp: false, ipv6: false)
        ]

        let session = try CoreWorkerSession.spawn(
            workerPin: bundle.workerPin,
            directory: bundle.dirPin,
            originAgentFD: sv[1]
        )
        defer {
            Task { _ = await session.stop() }
        }

        let startReceipt = try await session.startAndAwaitReady(
            configuration: configData,
            workingDir: bundle.workDir.path,
            expectedListeners: expectedListeners,
            cancellation: NativeRuntimeCancellation()
        )
        #expect(startReceipt.ready == true)

        // 1. Keep-Alive dual-round connection reuse on single node
        let keepAliveServer = try LoopbackHTTPTestServer(mode: .keepAlive(statusCode: 200, delayMs: 0))
        defer { keepAliveServer.stop() }
        let keepAliveURL = "http://127.0.0.1:\(keepAliveServer.port)/generate_204"

        let singleKeepAlive = try await session.testOutbounds(
            tags: ["direct-1"],
            testURL: keepAliveURL,
            timeoutMs: 5000
        )
        #expect(singleKeepAlive.count == 1)
        let ka = try #require(singleKeepAlive.first)
        #expect(ka.tag == "direct-1")
        #expect(ka.reachable == true)
        #expect(ka.connectionReused == true)
        #expect(ka.round1Ms != nil)
        #expect(ka.round2Ms != nil)
        let kaLatency = try #require(ka.latencyMs)
        #expect(kaLatency >= 1)
        #expect(ka.handshakeMs != nil)
        #expect(ka.tcpHandshakeMs != nil)
        #expect(ka.tlsHandshakeMs == nil)
        #expect(ka.httpStatus == 200)
        #expect(ka.testURL == keepAliveURL)
        #expect(ka.testedAtUnixMs > 0)
        #expect(ka.errorCode == nil)
        #expect(keepAliveServer.connectionCount == 1)
        #expect(keepAliveServer.requestCount == 2)

        // 2. Batch ordering (> 6 concurrency workers) + notFound + refused + rejected
        let batchTags = [
            "direct-7", "unknown-node", "direct-2", "socks-refused",
            "direct-8", "block-node", "direct-4", "direct-1",
            "direct-6", "direct-3", "direct-5"
        ]
        let batchResults = try await session.testOutbounds(
            tags: batchTags,
            testURL: keepAliveURL,
            timeoutMs: 5000
        )
        #expect(batchResults.map(\.tag) == batchTags)
        let byTag = Dictionary(uniqueKeysWithValues: batchResults.map { ($0.tag, $0) })

        let unknownRes = try #require(byTag["unknown-node"])
        #expect(unknownRes.reachable == false)
        #expect(unknownRes.errorCode == "notFound")

        let socksRefusedRes = try #require(byTag["socks-refused"])
        #expect(socksRefusedRes.reachable == false)
        #expect(socksRefusedRes.errorCode == "refused")

        let blockRes = try #require(byTag["block-node"])
        #expect(blockRes.reachable == false)
        #expect(blockRes.errorCode == "rejected")

        for tag in directTags {
            let res = try #require(byTag[tag])
            #expect(res.reachable == true)
            #expect(res.connectionReused == true)
            #expect(res.round2Ms != nil)
            #expect((res.latencyMs ?? 0) >= 1)
            #expect(res.handshakeMs != nil)
            #expect(res.tcpHandshakeMs != nil)
            #expect(res.httpStatus == 200)
        }

        // 3. Connection: close single-round fallback
        let closeServer = try LoopbackHTTPTestServer(mode: .closeAfterResponse(statusCode: 200))
        defer { closeServer.stop() }
        let closeURL = "http://127.0.0.1:\(closeServer.port)/close"

        let closeResults = try await session.testOutbounds(
            tags: ["direct-1"],
            testURL: closeURL,
            timeoutMs: 5000
        )
        let closeRes = try #require(closeResults.first)
        #expect(closeRes.reachable == true)
        #expect(closeRes.connectionReused == false)
        #expect(closeRes.httpStatus == 200)
        #expect(closeRes.handshakeMs != nil)
        let closeR1 = try #require(closeRes.round1Ms)
        #expect(closeRes.latencyMs == max(1, closeR1))

        // 4. Timeout
        let slowServer = try LoopbackHTTPTestServer(mode: .keepAlive(statusCode: 200, delayMs: 3000))
        defer { slowServer.stop() }
        let slowURL = "http://127.0.0.1:\(slowServer.port)/slow"

        let timeoutResults = try await session.testOutbounds(
            tags: ["direct-1"],
            testURL: slowURL,
            timeoutMs: 1000
        )
        let timeoutRes = try #require(timeoutResults.first)
        #expect(timeoutRes.reachable == false)
        #expect(timeoutRes.errorCode == "timeout")

        // 5. Direct outbound targeting closed loopback port -> refused
        let refusedResults = try await session.testOutbounds(
            tags: ["direct-1"],
            testURL: "http://127.0.0.1:\(closedPort)/refused",
            timeoutMs: 5000
        )
        let refusedRes = try #require(refusedResults.first)
        #expect(refusedRes.reachable == false)
        #expect(refusedRes.errorCode == "refused")

        // 6. Parameter validation on CoreWorkerSession.testOutbounds & validateConnectivityRequest
        let invalidRequests: [NativeNodeConnectivityRequest] = [
            NativeNodeConnectivityRequest(tags: [], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: (0..<257).map { "n-\($0)" }, testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1", "direct-1"], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["   "], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["bad\ntag"], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "ftp://127.0.0.1/204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "http://user:pass@127.0.0.1/204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "http://@127.0.0.1/204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "http:///generate_204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "http://127.0.0.1/with space", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: "http://127.0.0.1/" + String(repeating: "a", count: 2048), timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: keepAliveURL, timeoutMs: 999),
            NativeNodeConnectivityRequest(tags: ["direct-1"], testURL: keepAliveURL, timeoutMs: 30_001)
        ]

        for badReq in invalidRequests {
            var caughtCode: String?
            do {
                _ = try await session.testOutbounds(
                    tags: badReq.tags,
                    testURL: badReq.testURL,
                    timeoutMs: badReq.timeoutMs
                )
                Issue.record("Expected invalidConnectivityRequest for \(badReq)")
            } catch let failure as NativeRuntimeFailure {
                caughtCode = failure.code
            }
            #expect(caughtCode == "invalidConnectivityRequest")
        }

        // Validate RPC timeout calculation bounds
        #expect(CoreWorkerSession.connectivityRPCTimeoutSeconds(tagCount: 1, timeoutMs: 1000) == 15)
        #expect(CoreWorkerSession.connectivityRPCTimeoutSeconds(tagCount: 256, timeoutMs: 30_000) == 120)

        // Core firstError must remain uncontaminated by connectivity test results
        #expect(session.firstError == nil)

        // 7. Stopping session prevents subsequent testOutbounds
        let stopReceipt = await session.stop()
        #expect(stopReceipt.reaped == true)
        #expect(NativeCoreArbiter.shared.state == "idle")

        var stoppedCode: String?
        do {
            _ = try await session.testOutbounds(tags: ["direct-1"], testURL: keepAliveURL, timeoutMs: 5000)
            Issue.record("Expected workerExited after session stop")
        } catch let failure as NativeRuntimeFailure {
            stoppedCode = failure.code
        }
        #expect(stoppedCode == "workerExited")
    }

    @Test("NativeTUNRPC testOutbound JSON compatibility, NativeControl wire coding, and NativeTUNLink non-mutating command properties")
    func tunRPCAndLinkNonMutatingCompatibility() throws {
        // 1. NativeTUNLink.mutatingCommands excludes "testOutbound" and preserves mutating command set
        #expect(NativeTUNLink.mutatingCommands == ["begin", "chunk", "start", "reload", "stop", "repair"])
        #expect(!NativeTUNLink.mutatingCommands.contains("testOutbound"))

        // 2. NativeTUNRequest encode/decode with "testOutbound" and connectivityRequest
        let sessionID = UUID()
        let instanceID = UUID()
        let workerID = UUID()
        let reqPayload = NativeNodeConnectivityRequest(
            tags: ["hk-edge", "jp-edge"],
            testURL: "https://github.com",
            timeoutMs: 8000
        )
        var tunReq = NativeTUNRequest("testOutbound", session: sessionID)
        tunReq.instance = instanceID
        tunReq.worker = workerID
        tunReq.connectivityRequest = reqPayload

        let encodedReq = try NativeTUNWire.encode(tunReq)
        let decodedReq = try NativeTUNWire.decode(NativeTUNRequest.self, encodedReq)
        #expect(decodedReq.format == 1)
        #expect(decodedReq.id == tunReq.id)
        #expect(decodedReq.command == "testOutbound")
        #expect(decodedReq.session == sessionID)
        #expect(decodedReq.instance == instanceID)
        #expect(decodedReq.worker == workerID)
        #expect(decodedReq.connectivityRequest == reqPayload)

        // Backward compatibility: legacy NativeTUNRequest JSON without connectivityRequest decodes cleanly
        let legacyReqJSON = """
        {
          "format": 1,
          "id": "\(UUID().uuidString)",
          "command": "status",
          "session": "\(sessionID.uuidString)"
        }
        """
        let decodedLegacyReq = try NativeTUNWire.decode(NativeTUNRequest.self, Data(legacyReqJSON.utf8))
        #expect(decodedLegacyReq.command == "status")
        #expect(decodedLegacyReq.connectivityRequest == nil)

        // 3. NativeTUNResponse encode/decode with connectivityResults and originalReceivedBytes exclusion
        let sampleResults = [
            NativeNodeConnectivityResult(
                tag: "hk-edge",
                reachable: true,
                latencyMs: 36,
                handshakeMs: 112,
                tcpHandshakeMs: 31,
                tlsHandshakeMs: 65,
                round1Ms: 112,
                round2Ms: 36,
                httpStatus: 204,
                connectionReused: true,
                testURL: "https://github.com",
                testedAtUnixMs: 1_760_000_000_123
            ),
            NativeNodeConnectivityResult(
                tag: "jp-edge",
                reachable: false,
                connectionReused: false,
                testURL: "https://github.com",
                testedAtUnixMs: 1_760_000_000_456,
                errorCode: "timeout",
                errorMessage: "i/o timeout"
            )
        ]
        var tunResp = NativeTUNResponse(
            id: tunReq.id,
            session: sessionID,
            instance: instanceID,
            command: "testOutbound",
            stage: "tested"
        )
        tunResp.connectivityResults = sampleResults
        tunResp.originalReceivedBytes = Data("receiver-only-secret".utf8)

        let encodedResp = try NativeTUNWire.encode(tunResp)
        let encodedRespText = String(decoding: encodedResp, as: UTF8.self)
        #expect(!encodedRespText.contains("originalReceivedBytes"))
        #expect(!encodedRespText.contains("receiver-only-secret"))

        let decodedResp = try NativeTUNWire.decode(NativeTUNResponse.self, encodedResp)
        #expect(decodedResp.id == tunReq.id)
        #expect(decodedResp.command == "testOutbound")
        #expect(decodedResp.stage == "tested")
        #expect(decodedResp.successful == true)
        #expect(decodedResp.originalReceivedBytes == nil)
        #expect(decodedResp.connectivityResults == sampleResults)
        #expect(decodedResp.connectivityResults?.first?.id == "hk-edge")

        // Backward compatibility: legacy NativeTUNResponse JSON without connectivityResults decodes cleanly
        let legacyRespJSON = """
        {
          "format": 1,
          "id": "\(tunReq.id.uuidString)",
          "session": "\(sessionID.uuidString)",
          "instance": "\(instanceID.uuidString)",
          "command": "status",
          "stage": "effective",
          "joined": false
        }
        """
        let decodedLegacyResp = try NativeTUNWire.decode(NativeTUNResponse.self, Data(legacyRespJSON.utf8))
        #expect(decodedLegacyResp.stage == "effective")
        #expect(decodedLegacyResp.connectivityResults == nil)

        // 4. NativeControl & NativeRuntimeReceipt wire round-trip
        var control = NativeControl("testOutbounds", sessionID: sessionID)
        control.connectivityRequest = reqPayload
        control.originalReceivedBytes = Data("exclude-me".utf8)
        let controlBytes = try NativeWire.encode(control)
        #expect(!String(decoding: controlBytes, as: UTF8.self).contains("originalReceivedBytes"))
        let decodedControl = try NativeWire.decode(NativeControl.self, controlBytes)
        #expect(decodedControl.command == "testOutbounds")
        #expect(decodedControl.connectivityRequest == reqPayload)
        #expect(decodedControl.originalReceivedBytes == nil)

        var receipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: control.operationID, stage: "tested")
        receipt.connectivityResults = sampleResults
        let receiptBytes = try NativeWire.receiptData(receipt)
        let decodedReceipt = try NativeWire.decode(NativeRuntimeReceipt.self, receiptBytes)
        #expect(decodedReceipt.successful == true)
        #expect(decodedReceipt.stage == "tested")
        #expect(decodedReceipt.connectivityResults == sampleResults)
    }

    @Test("NativeRuntimeOwner rejects noEffectiveWorker, rejects invalid tags/testURL/timeoutMs, executes valid testOutbounds, and leaves receipts unpolluted")
    func nativeRuntimeOwnerValidationAndExecution() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try ConnectivityTestFixtures.makeIsolatedTempDir("owner")
        defer { try? FileManager.default.removeItem(at: dir) }

        let bundle = try ConnectivityTestFixtures.prepareCoreBundle(in: dir)
        let owner = NativeRuntimeOwner(
            manifest: bundle.manifest,
            corePin: bundle.corePin,
            compositionContents: bundle.contents
        )
        let sessionID = UUID()
        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: getpid(),
            effectiveUID: geteuid(),
            peerRequirement: "test-peer",
            serviceRequirement: "test-service"
        )

        var helloReq = NativeControl("hello", sessionID: sessionID)
        helloReq.manifestDigest = bundle.manifest.manifestDigest
        let helloReceipt = await owner.control(helloReq, identity: identity)
        #expect(helloReceipt.successful == true)
        #expect(helloReceipt.stage == "authenticated")

        // 1. Without a running worker, testOutbounds is rejected with noEffectiveWorker
        let keepAliveServer = try LoopbackHTTPTestServer(mode: .keepAlive(statusCode: 200, delayMs: 0))
        defer { keepAliveServer.stop() }
        let keepAliveURL = "http://127.0.0.1:\(keepAliveServer.port)/generate_204"

        var idleTestReq = NativeControl("testOutbounds", sessionID: sessionID)
        idleTestReq.connectivityRequest = NativeNodeConnectivityRequest(
            tags: ["direct-a"],
            testURL: keepAliveURL,
            timeoutMs: 5000
        )
        let idleReceipt = await owner.control(idleTestReq, identity: identity)
        #expect(idleReceipt.successful == false)
        #expect(idleReceipt.code == "noEffectiveWorker")

        // 2. Upload, seal, check, and apply a real snapshot on NativeRuntimeOwner
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let configData = try ConnectivityTestFixtures.makeConfigJSON(
            mixedPort: mixedPort,
            directTags: ["direct-a", "direct-b"]
        )
        let configDigest = NativeWire.digest(configData)
        let revision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: configDigest,
            sidecarDigest: configDigest,
            assetBaseDigest: configDigest
        )
        var descriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(configData.count),
            sourceDigest: configDigest,
            coreDigest: configDigest,
            coreManifestDigest: bundle.manifest.manifestDigest,
            directory: bundle.dirPin,
            assets: [],
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        descriptor.resources = []
        descriptor.coreOutputs = []

        let parentOpID = UUID()
        let transferID = UUID()
        var beginUploadReq = NativeControl("beginUpload", sessionID: sessionID, operationID: parentOpID)
        beginUploadReq.declaredDigest = descriptor.fingerprint
        let beginUploadReceipt = await owner.control(beginUploadReq, identity: identity)
        #expect(beginUploadReceipt.successful == true)

        var beginReq = NativeControl("begin", sessionID: sessionID)
        beginReq.parentOperationID = parentOpID
        beginReq.transferID = transferID
        beginReq.descriptor = descriptor
        let beginReceipt = await owner.control(beginReq, identity: identity)
        #expect(beginReceipt.successful == true)

        let chunkFrame = NativeChunkFrame(
            transferID: transferID,
            operationID: beginReq.operationID,
            sessionID: sessionID,
            offset: 0,
            payload: configData
        )
        let pushReceipt = await owner.push(try chunkFrame.encoded(), identity: identity)
        #expect(pushReceipt.successful == true)
        #expect(pushReceipt.receivedOffset == UInt64(configData.count))

        var sealReq = NativeControl("seal", sessionID: sessionID)
        sealReq.parentOperationID = parentOpID
        sealReq.transferID = transferID
        let sealReceipt = await owner.control(sealReq, identity: identity)
        #expect(sealReceipt.successful == true)
        let snapshotID = try #require(sealReceipt.snapshotID)

        var checkReq = NativeControl("check", sessionID: sessionID)
        checkReq.snapshotID = snapshotID
        checkReq.expectedRevision = revision
        let checkReceipt = await owner.control(checkReq, identity: identity)
        #expect(checkReceipt.successful == true)
        #expect(checkReceipt.stage == "checked")

        var applyReq = NativeControl("apply", sessionID: sessionID)
        applyReq.snapshotID = snapshotID
        applyReq.expectedRevision = revision
        let applyReceipt = await owner.control(applyReq, identity: identity)
        #expect(applyReceipt.successful == true)
        #expect(applyReceipt.stage == "effective")

        // Ensure owner is cleanly stopped/terminated before leaving test
        var terminated = false
        defer {
            if !terminated {
                Task { _ = await owner.terminate() }
            }
        }

        // 3. Running owner rejects missing connectivityRequest and invalid tags/testURL/timeoutMs
        let missingPayloadReq = NativeControl("testOutbounds", sessionID: sessionID)
        let missingPayloadReceipt = await owner.control(missingPayloadReq, identity: identity)
        #expect(missingPayloadReceipt.successful == false)
        #expect(missingPayloadReceipt.code == "invalidConnectivityRequest")

        let invalidPayloads: [NativeNodeConnectivityRequest] = [
            NativeNodeConnectivityRequest(tags: [], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a", "direct-a"], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: [" "], testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: (0..<257).map { "t-\($0)" }, testURL: keepAliveURL, timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: "", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: "ftp://example.com/204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: "http://user:pass@127.0.0.1/204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: "http:///204", timeoutMs: 5000),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: keepAliveURL, timeoutMs: 999),
            NativeNodeConnectivityRequest(tags: ["direct-a"], testURL: keepAliveURL, timeoutMs: 30_001)
        ]
        for bad in invalidPayloads {
            var badReq = NativeControl("testOutbounds", sessionID: sessionID)
            badReq.connectivityRequest = bad
            let badReceipt = await owner.control(badReq, identity: identity)
            #expect(badReceipt.successful == false)
            #expect(badReceipt.code == "invalidConnectivityRequest")
        }

        // 4. Valid testOutbounds succeeds without storing operation receipt or altering effective state
        let validOpID = UUID()
        var validReq = NativeControl("testOutbounds", sessionID: sessionID, operationID: validOpID)
        validReq.connectivityRequest = NativeNodeConnectivityRequest(
            tags: ["direct-a", "missing-node"],
            testURL: keepAliveURL,
            timeoutMs: 5000
        )
        let validReceipt = await owner.control(validReq, identity: identity)
        #expect(validReceipt.successful == true)
        #expect(validReceipt.stage == "tested")
        #expect(validReceipt.coreResponsibility?.state == "owned")
        #expect(validReceipt.currentWorker?.alive == true)
        #expect(validReceipt.currentSnapshotID == snapshotID)
        let ownerResults = try #require(validReceipt.connectivityResults)
        #expect(ownerResults.map(\.tag) == ["direct-a", "missing-node"])
        #expect(ownerResults[0].reachable == true)
        #expect(ownerResults[0].connectionReused == true)
        #expect(ownerResults[0].httpStatus == 200)
        #expect(ownerResults[1].reachable == false)
        #expect(ownerResults[1].errorCode == "notFound")

        // Verify testOutbounds did not pollute owner's receipt/fingerprint journal
        var queryTestOp = NativeControl("query", sessionID: sessionID)
        queryTestOp.targetOperationID = validOpID
        let queryReceipt = await owner.control(queryTestOp, identity: identity)
        #expect(queryReceipt.code == "outcomeUnknown")

        // 5. Stop core, then verify testOutbounds is rejected again with noEffectiveWorker
        let stopReq = NativeControl("stop", sessionID: sessionID)
        let stopReceipt = await owner.control(stopReq, identity: identity)
        #expect(stopReceipt.successful == true)
        #expect(stopReceipt.stage == "stopped")
        #expect(stopReceipt.childrenJoined == true)

        var postStopReq = NativeControl("testOutbounds", sessionID: sessionID)
        postStopReq.connectivityRequest = NativeNodeConnectivityRequest(
            tags: ["direct-a"],
            testURL: keepAliveURL,
            timeoutMs: 5000
        )
        let postStopReceipt = await owner.control(postStopReq, identity: identity)
        #expect(postStopReceipt.successful == false)
        #expect(postStopReceipt.code == "noEffectiveWorker")

        terminated = await owner.terminate()
        #expect(terminated == true)
        #expect(NativeCoreArbiter.shared.state == "idle")
    }
}
