import CryptoKit
import Darwin
import Foundation
import Security
import Testing
import XiliuTestSupport
@testable import XiliuCore

private final class V20LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private struct MockAuthorizedPresenter: ScriptNotificationPresenter {
    let recorded = V20LockedBox<[ScriptNotification]>([])

    func authorized() async -> Bool { true }

    func present(_ notification: ScriptNotification) async throws {
        recorded.withLock { $0.append(notification) }
    }
}

private final class StubNetworkCaptureSource: NativeNetworkCaptureSource, @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UUID?
    private var deliver: (@Sendable (NativeNetworkCapture) -> Void)?
    private var refreshes = 0

    func start(generation: UUID, deliver: @escaping @Sendable (NativeNetworkCapture) -> Void) {
        lock.lock()
        self.generation = generation
        self.deliver = deliver
        lock.unlock()
    }

    func stop() {
        lock.lock()
        self.generation = nil
        self.deliver = nil
        lock.unlock()
    }

    func refresh() {
        lock.lock()
        self.refreshes += 1
        lock.unlock()
    }

    func emit(_ make: (UUID) -> NativeNetworkCapture) {
        lock.lock()
        let currentGen = self.generation
        let currentDeliver = self.deliver
        lock.unlock()
        guard let currentGen, let currentDeliver else { return }
        currentDeliver(make(currentGen))
    }
}

/// Loopback CONNECT proxy that reads the inner HTTP request completely (so libcurl has
/// transmitted request bytes and records request_size > 0) and either closes immediately
/// without replying (curl 52 -> HTTPTransportError.uncertain) or replies with 200 OK.
private final class V20LoopbackConnectProxyServer: @unchecked Sendable {
    enum Behavior: Sendable {
        case dropAfterInnerRequest
        case respond(Int, String)
    }

    private let listenFD: Int32
    let port: Int
    private let handler: @Sendable (_ method: String, _ path: String) -> Behavior
    private let stopped = V20LockedBox(false)
    private var acceptThread: Thread?

    init(handler: @escaping @Sendable (_ method: String, _ path: String) -> Behavior) throws {
        self.handler = handler
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw XiliuError.unavailable("socket failed") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            throw XiliuError.unavailable("bind/listen failed")
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard nameResult == 0 else {
            Darwin.close(fd)
            throw XiliuError.unavailable("getsockname failed")
        }

        self.listenFD = fd
        self.port = Int(UInt16(bigEndian: boundAddr.sin_port))
        let thread = Thread { [weak self] in self?.serveLoop() }
        self.acceptThread = thread
        thread.start()
    }

    func stop() {
        stopped.withLock { $0 = true }
        Darwin.shutdown(listenFD, SHUT_RDWR)
        Darwin.close(listenFD)
    }

    deinit {
        stop()
    }

    private func serveLoop() {
        while !stopped.withLock({ $0 }) {
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &len)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global().async { [handler] in
                Self.handleClient(client, handler: handler)
            }
        }
    }

    private static func readHeaders(fd: Int32, initial: Data = Data()) -> (headerText: String, leftover: Data)? {
        var buffer = initial
        var chunk = [UInt8](repeating: 0, count: 4096)
        let delimiter = Data("\r\n\r\n".utf8)
        while buffer.count < 65536 {
            if let range = buffer.range(of: delimiter) {
                let headerData = buffer[..<range.lowerBound]
                let leftover = Data(buffer[range.upperBound...])
                return (String(decoding: headerData, as: UTF8.self), leftover)
            }
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[..<n])
        }
        return nil
    }

    private static func readExactBytes(fd: Int32, remaining: Int) {
        var left = remaining
        var chunk = [UInt8](repeating: 0, count: 4096)
        while left > 0 {
            let n = Darwin.read(fd, &chunk, min(chunk.count, left))
            if n <= 0 { break }
            left -= n
        }
    }

    private static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }

    private static func handleClient(
        _ fd: Int32,
        handler: @Sendable (_ method: String, _ path: String) -> Behavior
    ) {
        defer { Darwin.close(fd) }
        guard let connect = readHeaders(fd: fd) else { return }
        let connectLines = connect.headerText.components(separatedBy: "\r\n")
        guard let requestLine = connectLines.first, requestLine.hasPrefix("CONNECT ") else { return }

        writeAll(fd: fd, data: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))

        guard let inner = readHeaders(fd: fd, initial: connect.leftover) else { return }
        let innerLines = inner.headerText.components(separatedBy: "\r\n")
        let parts = (innerLines.first ?? "").split(separator: " ")
        let method = parts.count >= 1 ? String(parts[0]) : "GET"
        let path = parts.count >= 2 ? String(parts[1]) : "/"

        let contentLength = innerLines
            .first(where: { $0.lowercased().hasPrefix("content-length:") })?
            .split(separator: ":", maxSplits: 1)
            .dropFirst()
            .first
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        if contentLength > inner.leftover.count {
            readExactBytes(fd: fd, remaining: contentLength - inner.leftover.count)
        }

        switch handler(method, path) {
        case .dropAfterInnerRequest:
            return
        case .respond(let status, let body):
            let bodyData = Data(body.utf8)
            let responseHead = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
            writeAll(fd: fd, data: Data(responseHead.utf8) + bodyData)
        }
    }
}

private enum V20CoreTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v20-core", label: label)
    }

    static func unusedLoopbackPort() throws -> Int {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw XiliuError.unavailable("socket failed") }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw XiliuError.unavailable("bind failed") }
        var assigned = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw XiliuError.unavailable("getsockname failed") }
        return Int(UInt16(bigEndian: assigned.sin_port))
    }

    static func builtScriptWorkerURL() throws -> URL {
        var candidates: [URL] = []
        var testBundleCursor = Bundle(for: V20LockedBox<Int>.self).bundleURL.resolvingSymlinksInPath()
        for _ in 0..<5 {
            candidates.append(testBundleCursor.appendingPathComponent("ScriptWorker"))
            testBundleCursor = testBundleCursor.deletingLastPathComponent()
        }
        if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
            var cursor = URL(fileURLWithPath: arg0).resolvingSymlinksInPath()
            for _ in 0..<6 {
                cursor = cursor.deletingLastPathComponent()
                candidates.append(cursor.appendingPathComponent("ScriptWorker"))
            }
        }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("ScriptWorker"))
        }
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/swift-scratch/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/scratch/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/debug/ScriptWorker"))
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw XiliuError.unavailable("ScriptWorker built binary not found")
    }

    static func prepareSandboxedWorkerApp(in dir: URL, entitlements: URL) throws -> (executable: URL, sha256: String, cdhash: String, requirement: String) {
        let built = try builtScriptWorkerURL()
        let (_, binary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: built,
            entitlements: entitlements,
            into: dir
        )

        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let unique = dict[kSecCodeInfoUnique as String] as? Data else {
            throw XiliuError.unavailable("unable to inspect ad-hoc signed ScriptWorker")
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let digest = sha256(try Data(contentsOf: binary))
        let requirement = try ProductIdentity.requirement(for: binary)
        return (binary.resolvingSymlinksInPath(), digest, cdhash, requirement)
    }
}

@Suite("V20 Stability Core: ExternalOperationLedger, EncryptedValues, ScriptWorker & Notifications", .serialized)
struct V20StabilityAndScriptHostTests {
    @Test("A2 ExternalOperationLedger enforces TTL, idempotent bypass, authorizeRetry, and prune")
    func externalOperationLedgerLifecycleAndPrune() throws {
        var ledger = ExternalOperationLedger()
        let run = ScriptRunIdentity(revision: 1, scriptHash: String(repeating: "a", count: 64), networkEpoch: 1, event: "manual")
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1. Pre-send failure -> .rejected -> immediately retriable
        let rejectedOp = try ledger.begin(digest: "digest-reject", run: run, now: t0)
        try ledger.finish(rejectedOp, state: .rejected)
        let retryAfterReject = try ledger.begin(digest: "digest-reject", run: run, now: t0.addingTimeInterval(1))
        try ledger.finish(retryAfterReject, state: .confirmed)

        // 2. Sent failure -> .unknown -> blocked within defaultUnknownTTL (600s), allowed with idempotent or after TTL or authorizeRetry
        let unknownOp = try ledger.begin(digest: "digest-unknown", run: run, now: t0)
        try ledger.finish(unknownOp, state: .unknown)

        var blockedWithinTTL = false
        do {
            _ = try ledger.begin(
                digest: "digest-unknown",
                run: run,
                now: t0.addingTimeInterval(ExternalOperationLedger.defaultUnknownTTL - 1)
            )
        } catch let error as XiliuError {
            if case .conflict = error { blockedWithinTTL = true }
        }
        #expect(blockedWithinTTL == true)

        let idempotentOp = try ledger.begin(
            digest: "digest-unknown",
            run: run,
            now: t0.addingTimeInterval(10),
            idempotent: true
        )
        try ledger.finish(idempotentOp, state: .confirmed)

        let expiredTTLOp = try ledger.begin(
            digest: "digest-unknown",
            run: run,
            now: t0.addingTimeInterval(ExternalOperationLedger.defaultUnknownTTL)
        )
        try ledger.finish(expiredTTLOp, state: .confirmed)

        let retryAfterAuth = try ledger.begin(digest: "digest-auth", run: run, now: t0)
        try ledger.finish(retryAfterAuth, state: .unknown)
        #expect(ledger.authorizeRetry(digest: "digest-auth") == 1)
        #expect(ledger.authorizeRetry(digest: "digest-auth") == 0)
        let afterAuthOp = try ledger.begin(digest: "digest-auth", run: run, now: t0.addingTimeInterval(1))
        try ledger.finish(afterAuthOp, state: .confirmed)

        // 3. Prune keeps active (.submitted/.unknown) even when old, trims terminal ops by maxAge & maxTerminal
        var pruneLedger = ExternalOperationLedger()
        let oldDate = t0.addingTimeInterval(-10_000)
        let submittedOld = try pruneLedger.begin(digest: "submitted-old", run: run, now: oldDate)
        let unknownOld = try pruneLedger.begin(digest: "unknown-old", run: run, now: oldDate)
        try pruneLedger.finish(unknownOld, state: .unknown)

        let expiredTerminal = try pruneLedger.begin(digest: "term-expired", run: run, now: oldDate)
        try pruneLedger.finish(expiredTerminal, state: .confirmed)

        let term1 = try pruneLedger.begin(digest: "term-1", run: run, now: t0.addingTimeInterval(-30))
        try pruneLedger.finish(term1, state: .confirmed)
        let term2 = try pruneLedger.begin(digest: "term-2", run: run, now: t0.addingTimeInterval(-20))
        try pruneLedger.finish(term2, state: .rejected)
        let term3 = try pruneLedger.begin(digest: "term-3", run: run, now: t0.addingTimeInterval(-10))
        try pruneLedger.finish(term3, state: .confirmed)

        pruneLedger.prune(maxTerminal: 2, maxAge: 3600, now: t0)
        let remainingIDs = Set(pruneLedger.operations.map(\.id))
        #expect(remainingIDs.contains(submittedOld))
        #expect(remainingIDs.contains(unknownOld))
        #expect(!remainingIDs.contains(expiredTerminal))
        #expect(!remainingIDs.contains(term1))
        #expect(remainingIDs.contains(term2))
        #expect(remainingIDs.contains(term3))
        #expect(pruneLedger.operations.count == 4)

        // 4. Legacy JSON without recordedAt decodes with .distantPast so stale locks expire naturally
        let legacyJSON = """
        {
          "operations": [
            {
              "id": "\(UUID().uuidString)",
              "requestDigest": "legacy-digest",
              "run": {
                "runID": "\(UUID().uuidString)",
                "revision": 1,
                "scriptHash": "\(String(repeating: "b", count: 64))",
                "networkEpoch": 1,
                "event": "manual"
              },
              "state": "unknown"
            }
          ]
        }
        """
        var decodedLegacy = try JSONDecoder().decode(ExternalOperationLedger.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.operations.count == 1)
        #expect(decodedLegacy.operations[0].recordedAt == .distantPast)
        let legacyRetryID = try decodedLegacy.begin(digest: "legacy-digest", run: run, now: t0)
        try decodedLegacy.finish(legacyRetryID, state: .rejected)
    }

    @Test("A2 ScriptHost distinguishes HTTPTransportError.notSent (.rejected) from post-send uncertain (.unknown) and authorizeRetry")
    func scriptHostExternalOperationNotSentVsUncertain() async throws {
        let dir = try V20CoreTestFixtures.makeIsolatedTempDir("a2-scripthost")
        defer { try? FileManager.default.removeItem(at: dir) }

        let closedPort = try V20CoreTestFixtures.unusedLoopbackPort()
        let host = try ScriptHost(
            root: dir,
            vault: MemoryVault(),
            notificationPresenter: SystemScriptNotificationPresenter(isAppBundle: { false })
        )
        let run1 = ScriptRunIdentity(revision: 1, scriptHash: String(repeating: "c", count: 64), networkEpoch: 1, event: "manual")
        await host.begin(run1.runID)

        let postBody = ["op": "http.start", "method": "post", "options": ["url": "http://127.0.0.1:80/mutate", "body": "x=1", "timeout": 3]] as [String: Any]
        let postData = try JSONSerialization.data(withJSONObject: postBody, options: .sortedKeys)

        // 1. Pre-send failure (connection refused to closed proxy port -> curl 7 -> HTTPTransportError.notSent)
        let closedCtx = ScriptHostContext(run: run1, sourceID: "a2-test", endpoint: BrokerEndpoint(port: closedPort), policies: ["DIRECT"], mock: false)
        let r1 = await host.call(postData, context: closedCtx)
        let o1 = try #require(try JSONSerialization.jsonObject(with: r1) as? [String: Any])
        #expect(o1["error"] as? String == "transport-error")
        #expect(o1["externalOutcome"] as? String == "rejected")

        // Immediately retriable because it was definitely not sent
        let r1Retry = await host.call(postData, context: closedCtx)
        let o1Retry = try #require(try JSONSerialization.jsonObject(with: r1Retry) as? [String: Any])
        #expect(o1Retry["error"] as? String == "transport-error")
        #expect(o1Retry["externalOutcome"] as? String == "rejected")
        let opsAfterReject = await host.externalOperations()
        #expect(opsAfterReject.count == 2)
        #expect(opsAfterReject.allSatisfy { $0.state == .rejected })

        // 2. Post-send uncertain failure (CONNECT succeeds, inner POST sent, proxy drops connection -> curl 52 -> .unknown)
        let shouldRespond = V20LockedBox(false)
        let proxy = try V20LoopbackConnectProxyServer { _, _ in
            if shouldRespond.withLock({ $0 }) {
                return .respond(200, #"{"ok":true}"#)
            }
            return .dropAfterInnerRequest
        }
        defer { proxy.stop() }

        let uncertainCtx = ScriptHostContext(run: run1, sourceID: "a2-test", endpoint: BrokerEndpoint(port: proxy.port), policies: ["DIRECT"], mock: false)
        let uncertainPayload = ["op": "http.start", "method": "post", "options": ["url": "http://example.invalid/charge", "body": #"{"amount":10}"#, "timeout": 4]] as [String: Any]
        let uncertainData = try JSONSerialization.data(withJSONObject: uncertainPayload, options: .sortedKeys)

        let r2 = await host.call(uncertainData, context: uncertainCtx)
        let o2 = try #require(try JSONSerialization.jsonObject(with: r2) as? [String: Any])
        #expect(o2["error"] as? String == "external-result-unknown")
        #expect(o2["externalOutcome"] as? String == "unknown")

        // Retrying without idempotent is blocked by ledger
        let r2Blocked = await host.call(uncertainData, context: uncertainCtx)
        let o2Blocked = try #require(try JSONSerialization.jsonObject(with: r2Blocked) as? [String: Any])
        let blockedErr = o2Blocked["error"] as? String ?? ""
        #expect(blockedErr.contains("external result unknown"))

        // Retrying with idempotent: true proceeds
        shouldRespond.withLock { $0 = true }
        let idempotentPayload = ["op": "http.start", "method": "post", "options": ["url": "http://example.invalid/charge", "body": #"{"amount":10}"#, "timeout": 4, "idempotent": true]] as [String: Any]
        let idempotentData = try JSONSerialization.data(withJSONObject: idempotentPayload, options: .sortedKeys)
        let r2Idem = await host.call(idempotentData, context: uncertainCtx)
        let o2Idem = try #require(try JSONSerialization.jsonObject(with: r2Idem) as? [String: Any])
        #expect(o2Idem["externalOutcome"] as? String == "confirmed")

        // authorizeRetry unlocks the non-idempotent request digest
        let opsBeforeAuth = await host.externalOperations()
        let unknownOp = try #require(opsBeforeAuth.first(where: { $0.state == .unknown }))
        let updated = try await host.authorizeRetry(digest: unknownOp.requestDigest)
        #expect(updated == 1)

        let r2AfterAuth = await host.call(uncertainData, context: uncertainCtx)
        let o2AfterAuth = try #require(try JSONSerialization.jsonObject(with: r2AfterAuth) as? [String: Any])
        #expect(o2AfterAuth["externalOutcome"] as? String == "confirmed")
    }

    @Test("A4 + A1 EncryptedValues quarantines missing-key or corrupt stores as *.corrupt-*, stays strict when selfHeal=false, and optimizes remove(keys:)")
    func encryptedValuesSelfHealQuarantineAndBatchRemove() throws {
        let dir = try V20CoreTestFixtures.makeIsolatedTempDir("a4-encrypted-values")
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeFile = dir.appendingPathComponent("values.encrypted.json")
        let vaultFile = dir.appendingPathComponent("vault.json")
        let vault = PrivateFileVault(file: vaultFile)
        let store = EncryptedValues(file: storeFile, vault: vault)

        try store.write(Data("v1".utf8), key: "k1")
        try store.write(Data("v2".utf8), key: "k2")
        try store.write(Data("v3".utf8), key: "k3")

        // 1. Batch remove(keys:) does not rewrite when no keys match, and removes matching keys cleanly
        let rawBeforeNoop = try Data(contentsOf: storeFile)
        let attrBeforeNoop = try FileManager.default.attributesOfItem(atPath: storeFile.path)
        let inodeBeforeNoop = (attrBeforeNoop[.systemFileNumber] as? NSNumber)?.uint64Value
        try store.remove(keys: [])
        try store.remove(keys: ["nonexistent-a", "nonexistent-b"])
        let rawAfterNoop = try Data(contentsOf: storeFile)
        let attrAfterNoop = try FileManager.default.attributesOfItem(atPath: storeFile.path)
        let inodeAfterNoop = (attrAfterNoop[.systemFileNumber] as? NSNumber)?.uint64Value
        #expect(rawAfterNoop == rawBeforeNoop)
        #expect(inodeAfterNoop == inodeBeforeNoop)

        try store.remove(keys: ["k1", "k3", "nonexistent-c"])
        #expect(try store.read("k1") == nil)
        #expect(try store.read("k3") == nil)
        #expect(try store.read("k2") == Data("v2".utf8))

        // 2. Missing key in vault triggers *.corrupt-* quarantine on selfHeal=true and recovers read/write
        let emptyVault = MemoryVault()
        let missingKeyStore = EncryptedValues(file: storeFile, vault: emptyVault)
        #expect(try missingKeyStore.read("k2") == nil)
        #expect(!FileManager.default.fileExists(atPath: storeFile.path))
        let corruptEntries1 = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
            $0.hasPrefix("values.encrypted.json.corrupt-")
        }
        #expect(corruptEntries1.count == 1)

        try missingKeyStore.write(Data("recovered".utf8), key: "fresh")
        #expect(try missingKeyStore.read("fresh") == Data("recovered".utf8))

        // 3. Corrupt ciphertext triggers *.corrupt-* quarantine and selfHeal=false throws instead of quarantining
        var env = try JSONSerialization.jsonObject(with: try Data(contentsOf: storeFile)) as! [String: Any]
        env["ciphertext"] = Data(repeating: 0x5A, count: 48).base64EncodedString()
        let corruptCipherBytes = try JSONSerialization.data(withJSONObject: env)
        try corruptCipherBytes.write(to: storeFile, options: .atomic)

        let strictStore = EncryptedValues(file: storeFile, vault: emptyVault, selfHeal: false)
        var strictThrew = false
        do {
            _ = try strictStore.read("fresh")
        } catch let error as XiliuError {
            if case .invalid = error { strictThrew = true }
        }
        #expect(strictThrew == true)
        #expect(FileManager.default.fileExists(atPath: storeFile.path))

        #expect(try missingKeyStore.read("fresh") == nil)
        let corruptEntries2 = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
            $0.hasPrefix("values.encrypted.json.corrupt-")
        }
        #expect(corruptEntries2.count == 2)

        // 4. Unreadable file (0o000) stays fail-closed without quarantining
        try missingKeyStore.write(Data("perm-value".utf8), key: "perm")
        #expect(chmod(storeFile.path, 0o000) == 0)
        defer { _ = chmod(storeFile.path, 0o600) }
        #expect(throws: (any Error).self) {
            _ = try missingKeyStore.read("perm")
        }
        #expect(FileManager.default.fileExists(atPath: storeFile.path))
        let corruptEntries3 = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
            $0.hasPrefix("values.encrypted.json.corrupt-")
        }
        #expect(corruptEntries3.count == 2)
    }

    @Test("A3 ScriptWorker exits promptly on unhandled Promise rejections, preserves caught Promises, and distinguishes storageIO vs invalidInput")
    func scriptWorkerUnhandledRejectionsAndPersistentStoreErrors() async throws {
        let dir = try V20CoreTestFixtures.makeIsolatedTempDir("a3-scriptworker")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entitlements = V20CoreTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try V20CoreTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)
        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(
            root: hostRoot,
            vault: PrivateFileVault(file: hostRoot.appendingPathComponent("vault.json")),
            notificationPresenter: SystemScriptNotificationPresenter(isAppBundle: { false })
        )

        let rejectionScripts: [(String, String)] = [
            ("direct-reject", #"Promise.reject(new Error("SECRET_LEAK_TOKEN_1"));"#),
            ("async-throw", #"(async function () { throw new Error("SECRET_LEAK_TOKEN_2"); })();"#),
            ("timer-reject", #"new Promise((_, reject) => setTimeout(() => reject(new Error("SECRET_LEAK_TOKEN_3")), 25));"#),
        ]
        for (name, js) in rejectionScripts {
            let run = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "manual")
            let res = await supervisor.run(
                source: js,
                globals: Data("{}".utf8),
                name: name,
                timeout: 15,
                context: ScriptHostContext(run: run, sourceID: name, endpoint: nil, policies: ["DIRECT"], mock: false),
                host: host
            )
            #expect(res.execution.status == "exception", "expected exception for \(name), got \(res.execution.status)")
            #expect(res.execution.childReaped == true)
            #expect(res.execution.elapsedMS < 4000, "unhandled rejection stalled for \(res.execution.elapsedMS)ms")
            let combinedLogs = res.execution.logs.joined(separator: "\n")
            #expect(!combinedLogs.contains("SECRET_LEAK_TOKEN"))
        }

        // Handled rejections, async/await try-catch, and Promise invariants must succeed
        let handledJS = #"""
        (async function () {
          const base = Promise.resolve(42);
          const sameIdentity = Promise.resolve(base) === base;
          const protoOK = (base instanceof Promise) && (base.constructor === Promise);
          let caughtChain = false;
          await Promise.reject(new Error("expected-1")).catch(() => { caughtChain = true; });
          let caughtAwait = false;
          try {
            await (async () => { throw new Error("expected-2"); })();
          } catch (_) {
            caughtAwait = true;
          }
          $done({ sameIdentity, protoOK, caughtChain, caughtAwait });
        })();
        """#
        let handledRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(handledJS.utf8)), networkEpoch: 1, event: "manual")
        let handledRes = await supervisor.run(
            source: handledJS,
            globals: Data("{}".utf8),
            name: "handled-promises",
            timeout: 10,
            context: ScriptHostContext(run: handledRun, sourceID: "handled-promises", endpoint: nil, policies: ["DIRECT"], mock: false),
            host: host
        )
        #expect(handledRes.execution.status == "success")
        let handledObj = try JSONSerialization.jsonObject(with: try #require(handledRes.execution.value)) as? [String: Any]
        #expect(handledObj?["sameIdentity"] as? Bool == true)
        #expect(handledObj?["protoOK"] as? Bool == true)
        #expect(handledObj?["caughtChain"] as? Bool == true)
        #expect(handledObj?["caughtAwait"] as? Bool == true)

        // $persistentStore: invalidInput throws while storageIO returns null / false
        let ioRoot = dir.appendingPathComponent("io-host", isDirectory: true)
        try FileManager.default.createDirectory(at: ioRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let ioStoreFile = ioRoot.appendingPathComponent("script-values.encrypted.json")
        try Data("{}".utf8).write(to: ioStoreFile, options: .atomic)
        let ioHost = try ScriptHost(
            root: ioRoot,
            vault: PrivateFileVault(file: ioRoot.appendingPathComponent("vault.json")),
            notificationPresenter: SystemScriptNotificationPresenter(isAppBundle: { false })
        )
        #expect(chmod(ioStoreFile.path, 0o000) == 0)
        defer { _ = chmod(ioStoreFile.path, 0o600) }

        let storeJS = #"""
        let invalidReadThrew = false;
        try { $persistentStore.read("bad/key"); } catch (_) { invalidReadThrew = true; }
        let invalidWriteThrew = false;
        try { $persistentStore.write("val", "bad/key"); } catch (_) { invalidWriteThrew = true; }
        const ioRead = $persistentStore.read("valid_key");
        const ioWrite = $persistentStore.write("val", "valid_key");
        $done({ invalidReadThrew, invalidWriteThrew, ioRead, ioWrite });
        """#
        let storeRun = ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(storeJS.utf8)), networkEpoch: 1, event: "manual")
        let storeRes = await supervisor.run(
            source: storeJS,
            globals: Data("{}".utf8),
            name: "store-io-vs-invalid",
            timeout: 10,
            context: ScriptHostContext(run: storeRun, sourceID: "store-io", endpoint: nil, policies: ["DIRECT"], mock: false),
            host: ioHost
        )
        #expect(storeRes.execution.status == "success")
        let storeObj = try JSONSerialization.jsonObject(with: try #require(storeRes.execution.value)) as? [String: Any]
        #expect(storeObj?["invalidReadThrew"] as? Bool == true)
        #expect(storeObj?["invalidWriteThrew"] as? Bool == true)
        #expect(storeObj?["ioRead"] is NSNull)
        #expect(storeObj?["ioWrite"] as? Bool == false)
    }

    @Test("D3 SystemScriptNotificationPresenter uses injected isAppBundle and ScriptHost notify reports suppressed vs forwarded vs submitted")
    func notificationPresenterInjectionAndHostForwarding() async throws {
        let dir = try V20CoreTestFixtures.makeIsolatedTempDir("d3-notify")
        defer { try? FileManager.default.removeItem(at: dir) }

        let nonBundlePresenter = SystemScriptNotificationPresenter(isAppBundle: { false })
        let nonBundleAuthorized = await nonBundlePresenter.authorized()
        #expect(nonBundleAuthorized == false)
        try await nonBundlePresenter.present(ScriptNotification(title: "t", subtitle: "s", body: "b"))

        let host = try ScriptHost(root: dir, vault: MemoryVault(), notificationPresenter: nonBundlePresenter)
        let run = ScriptRunIdentity(revision: 1, scriptHash: String(repeating: "d", count: 64), networkEpoch: 1, event: "manual")
        await host.begin(run.runID)
        let ctx = ScriptHostContext(run: run, sourceID: "notify-test", endpoint: nil, policies: ["DIRECT"], mock: false)
        let notifyReq = try JSONSerialization.data(
            withJSONObject: ["op": "notify", "title": "T1", "subtitle": "S1", "body": "B1"],
            options: .sortedKeys
        )

        // 1. Without forwarder -> suppressed
        let suppressedData = await host.call(notifyReq, context: ctx)
        let suppressedObj = try #require(try JSONSerialization.jsonObject(with: suppressedData) as? [String: Any])
        #expect(suppressedObj["ok"] as? Bool == true)
        #expect(suppressedObj["presentation"] as? String == "suppressed")

        // 2. With forwarder -> forwarded
        let forwarded = V20LockedBox<[(String?, String?, String?)]>([])
        await host.setNotificationForwarder { title, subtitle, body in
            forwarded.withLock { $0.append((title, subtitle, body)) }
        }
        let forwardedData = await host.call(notifyReq, context: ctx)
        let forwardedObj = try #require(try JSONSerialization.jsonObject(with: forwardedData) as? [String: Any])
        #expect(forwardedObj["ok"] as? Bool == true)
        #expect(forwardedObj["presentation"] as? String == "forwarded")
        let captured = forwarded.withLock { $0 }
        #expect(captured.count == 1)
        #expect(captured[0].0 == "T1")
        #expect(captured[0].1 == "S1")
        #expect(captured[0].2 == "B1")

        // 3. Clearing forwarder returns to suppressed
        await host.setNotificationForwarder(nil)
        let suppressedAgainData = await host.call(notifyReq, context: ctx)
        let suppressedAgainObj = try #require(try JSONSerialization.jsonObject(with: suppressedAgainData) as? [String: Any])
        #expect(suppressedAgainObj["presentation"] as? String == "suppressed")

        // 4. Authorized presenter submits directly
        let mockPresenter = MockAuthorizedPresenter()
        let dir2 = dir.appendingPathComponent("authorized", isDirectory: true)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let authHost = try ScriptHost(root: dir2, vault: MemoryVault(), notificationPresenter: mockPresenter)
        await authHost.begin(run.runID)
        let submittedData = await authHost.call(notifyReq, context: ctx)
        let submittedObj = try #require(try JSONSerialization.jsonObject(with: submittedData) as? [String: Any])
        #expect(submittedObj["ok"] as? Bool == true)
        #expect(submittedObj["presentation"] as? String == "submitted")
        let presented = mockPresenter.recorded.withLock { $0 }
        #expect(presented.count == 1)
        #expect(presented[0].title == "T1")
    }

    @Test("NetworkObservationProducer preserves .knownPhysical across en0 storeCallback followed by same-snapshot .pathCallback and triggers po0-fw-event after debounce")
    func en0PhysicalStoreChangedFollowedByPathCallbackTriggersAfterDebounce() async throws {
        let rawDir = try V20CoreTestFixtures.makeIsolatedTempDir("net-en0-path-followup")
        let dir = realpath(rawDir.path, nil).map {
            let url = URL(fileURLWithPath: String(cString: $0), isDirectory: true)
            free($0)
            return url
        } ?? rawDir.resolvingSymlinksInPath()
        _ = Darwin.chmod(dir.path, 0o700)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordDir = dir.appendingPathComponent("automation", isDirectory: true)
        let coordinator = try NativeAutomationCoordinator(directory: coordDir, mode: .createNew)

        let scriptID = UUID()
        let profileID = UUID()
        let version = NativeAutomationVersion(versionID: UUID(), revision: 1, scriptSHA256: String(repeating: "a", count: 64))
        var descriptor = NativeAutomationScriptDescriptor(
            scriptID: scriptID,
            profileID: profileID,
            configurationRevision: 1,
            kind: .event,
            versions: [version]
        )
        descriptor.event = .networkChanged

        let baseWall = Date(timeIntervalSince1970: 1_760_000_000)
        let clockAt: (Double) -> NativeAutomationClock = { offset in
            NativeAutomationClock(wallTime: baseWall.addingTimeInterval(offset), uptime: 100.0 + offset)
        }
        let uptimeBox = V20LockedBox<Double>(100.0)
        let regBatch = coordinator.register(descriptor, at: clockAt(0))
        #expect(!regBatch.blocked)
        let enableBatch = coordinator.enable(
            scriptID: scriptID,
            version: version,
            confirmationID: UUID(),
            userConfirmed: true,
            at: clockAt(0)
        )
        #expect(!enableBatch.blocked)

        let stub = StubNetworkCaptureSource()
        let producer = try NativeNetworkObservationProducer(
            source: stub,
            uptime: { uptimeBox.withLock { $0 } }
        )
        let receiptsBox = V20LockedBox<[NativeNetworkObservationReceipt]>([])
        producer.start { receipt in
            receiptsBox.withLock { $0.append(receipt) }
        }
        defer { producer.stop() }

        let dnsHash = String(repeating: "1", count: 64)
        let globalV4Hash = String(repeating: "2", count: 64)
        let en0LinkHash1 = String(repeating: "3", count: 64)
        let en0LinkHash2 = String(repeating: "4", count: 64)
        let serviceV4Hash2 = String(repeating: "5", count: 64)
        let en0WiFi: @Sendable (Double) -> [String: NativeNetworkWiFiSample] = { up in
            ["en0": NativeNetworkWiFiSample(permission: .unsupported, ssid: .init(unknown: .unsupportedWiFi), bssid: .init(unknown: .unsupportedWiFi), uptime: up, source: .unavailable)]
        }

        // 1. Initial baseline on en0 (192.168.1.20)
        uptimeBox.withLock { $0 = 100.0 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 1,
                capturedAt: baseWall,
                uptime: 100.0,
                origin: .osProducer,
                cause: .initial,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["192.168.1.20"], router: "192.168.1.1")],
                interfaceKinds: ["en0": "ethernet", "awdl0": "other"],
                wifi: en0WiFi(100.0),
                changedKeys: [],
                componentSHA256: ["State:/Network/Global/IPv4": globalV4Hash, "State:/Network/Service/S1/DNS": dnsHash]
            )
        }
        producer.synchronize()
        let r1 = try #require(receiptsBox.withLock { $0.last })
        #expect(r1.observation.source == .knownPhysical)
        _ = NativeNetworkObservationAdapter.consume(r1, coordinator: coordinator, at: clockAt(0))

        // Settle initial baseline so subsequent en0 change starts debounce cleanly
        uptimeBox.withLock { $0 = 102.5 }
        let initTick = coordinator.tick(at: clockAt(2.5))
        let initStarts: [NativeAutomationRunSpec] = initTick.actions.compactMap { action in
            if case .start(let run) = action { return run }
            return nil
        }
        #expect(initStarts.count == 1)
        if let firstRun = initStarts.first {
            #expect(coordinator.claimStart(firstRun, at: clockAt(2.6)) == true)
            _ = coordinator.complete(NativeAutomationCompletion(run: firstRun, outcome: .completed), at: clockAt(3.0))
            _ = coordinator.acknowledgeJoin(firstRun, terminated: .yes, callbacksJoined: .yes, at: clockAt(3.1))
        }

        // Mark run finished by changing only event behavior check: verify second transition at t=105.0 + 50ms pathCallback
        // 2. Real en0 physicalStoreChanged at t=105.0 (router & address change -> 192.168.2.20)
        uptimeBox.withLock { $0 = 105.0 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 2,
                capturedAt: baseWall.addingTimeInterval(5.0),
                uptime: 105.0,
                origin: .osProducer,
                cause: .storeCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["192.168.2.20"], router: "192.168.2.1")],
                interfaceKinds: ["en0": "ethernet", "awdl0": "other"],
                wifi: en0WiFi(105.0),
                changedKeys: ["State:/Network/Interface/en0/Link", "State:/Network/Service/S1/IPv4"],
                componentSHA256: [
                    "State:/Network/Global/IPv4": globalV4Hash,
                    "State:/Network/Interface/en0/Link": en0LinkHash2,
                    "State:/Network/Service/S1/IPv4": serviceV4Hash2,
                    "State:/Network/Service/S1/DNS": dnsHash
                ]
            )
        }
        producer.synchronize()
        let r2 = try #require(receiptsBox.withLock { $0.last })
        #expect(r2.observation.source == .knownPhysical)
        #expect(r2.reasons.contains(.physicalTupleChanged))
        let obs2 = NativeNetworkObservationAdapter.consume(r2, coordinator: coordinator, at: clockAt(5.0))
        #expect(!obs2.reasons.contains(.unknownNetworkSource))

        // 3. 50ms later (t=105.05): NWPathMonitor fires .pathCallback with changedKeys=[] and identical snapshot
        uptimeBox.withLock { $0 = 105.05 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 3,
                capturedAt: baseWall.addingTimeInterval(5.05),
                uptime: 105.05,
                origin: .osProducer,
                cause: .pathCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["192.168.2.20"], router: "192.168.2.1")],
                interfaceKinds: ["en0": "ethernet", "awdl0": "other"],
                wifi: en0WiFi(105.05),
                changedKeys: [],
                componentSHA256: [
                    "State:/Network/Global/IPv4": globalV4Hash,
                    "State:/Network/Interface/en0/Link": en0LinkHash2,
                    "State:/Network/Service/S1/IPv4": serviceV4Hash2,
                    "State:/Network/Service/S1/DNS": dnsHash
                ]
            )
        }
        producer.synchronize()
        let r3 = try #require(receiptsBox.withLock { $0.last })
        #expect(r3.observation.source == .knownPhysical)
        #expect(r3.observation.components == [.physical])
        #expect(!r3.reasons.contains(.unknownChangeOrigin))
        let obs3 = NativeNetworkObservationAdapter.consume(r3, coordinator: coordinator, at: clockAt(5.05))
        #expect(!obs3.reasons.contains(.unknownNetworkSource))

        // 4. 100ms later (t=105.10): harmless store echo (unchanged Global/IPv4 + awdl0/Link) also keeps .knownPhysical
        uptimeBox.withLock { $0 = 105.10 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 4,
                capturedAt: baseWall.addingTimeInterval(5.10),
                uptime: 105.10,
                origin: .osProducer,
                cause: .storeCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["192.168.2.20"], router: "192.168.2.1")],
                interfaceKinds: ["en0": "ethernet", "awdl0": "other"],
                wifi: en0WiFi(105.10),
                changedKeys: ["State:/Network/Global/IPv4", "State:/Network/Interface/awdl0/Link"],
                componentSHA256: [
                    "State:/Network/Global/IPv4": globalV4Hash,
                    "State:/Network/Interface/en0/Link": en0LinkHash2,
                    "State:/Network/Service/S1/IPv4": serviceV4Hash2,
                    "State:/Network/Service/S1/DNS": dnsHash,
                    "State:/Network/Interface/awdl0/Link": en0LinkHash1
                ]
            )
        }
        producer.synchronize()
        let r4 = try #require(receiptsBox.withLock { $0.last })
        #expect(r4.observation.source == .knownPhysical)
        #expect(r4.observation.components == [.physical])
        #expect(!r4.reasons.contains(.unknownChangeOrigin))
        _ = NativeNetworkObservationAdapter.consume(r4, coordinator: coordinator, at: clockAt(5.10))

        // 5. After 2s debounce (t=107.15): tick() fires po0-fw-event .networkChanged cleanly without unknownNetworkSource!
        uptimeBox.withLock { $0 = 107.15 }
        let settledTick = coordinator.tick(at: clockAt(7.15))
        #expect(!settledTick.reasons.contains(.unknownNetworkSource))
        let triggeredRuns: [NativeAutomationRunSpec] = settledTick.actions.compactMap { action in
            if case .start(let run) = action { return run }
            return nil
        }
        #expect(triggeredRuns.count == 1)
        #expect(triggeredRuns.first?.scriptID == scriptID)
        #expect(triggeredRuns.first?.trigger == .networkChanged)
        if let secondRun = triggeredRuns.first {
            #expect(coordinator.claimStart(secondRun, at: clockAt(7.2)) == true)
            _ = coordinator.complete(NativeAutomationCompletion(run: secondRun, outcome: .completed), at: clockAt(8.0))
            _ = coordinator.acknowledgeJoin(secondRun, terminated: .yes, callbacksJoined: .yes, at: clockAt(8.1))
        }

        // 6. Idle .pathCallback after epoch already settled must NOT re-trigger .networkChanged
        uptimeBox.withLock { $0 = 110.0 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 5,
                capturedAt: baseWall.addingTimeInterval(10.0),
                uptime: 110.0,
                origin: .osProducer,
                cause: .pathCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["192.168.2.20"], router: "192.168.2.1")],
                interfaceKinds: ["en0": "ethernet", "awdl0": "other"],
                wifi: en0WiFi(110.0),
                changedKeys: [],
                componentSHA256: [
                    "State:/Network/Global/IPv4": globalV4Hash,
                    "State:/Network/Interface/en0/Link": en0LinkHash2,
                    "State:/Network/Service/S1/IPv4": serviceV4Hash2,
                    "State:/Network/Service/S1/DNS": dnsHash
                ]
            )
        }
        producer.synchronize()
        let r5 = try #require(receiptsBox.withLock { $0.last })
        #expect(r5.observation.source == .knownPhysical)
        _ = NativeNetworkObservationAdapter.consume(r5, coordinator: coordinator, at: clockAt(10.0))
        let idleTick = coordinator.tick(at: clockAt(12.5))
        #expect(idleTick.actions.isEmpty)
        #expect(!idleTick.reasons.contains(.unknownNetworkSource))
    }

    @Test("NetworkObservationProducer and Coordinator preserve strict security rejections for unknown DNS/utun/source changes and ignore verified self-mutations")
    func networkSecurityBoundariesUnknownAndSelfChangePreserved() async throws {
        let rawDir = try V20CoreTestFixtures.makeIsolatedTempDir("net-security-bounds")
        let dir = realpath(rawDir.path, nil).map {
            let url = URL(fileURLWithPath: String(cString: $0), isDirectory: true)
            free($0)
            return url
        } ?? rawDir.resolvingSymlinksInPath()
        _ = Darwin.chmod(dir.path, 0o700)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordinator = try NativeAutomationCoordinator(
            directory: dir.appendingPathComponent("automation", isDirectory: true),
            mode: .createNew
        )
        let scriptID = UUID()
        let version = NativeAutomationVersion(versionID: UUID(), revision: 1, scriptSHA256: String(repeating: "b", count: 64))
        var descriptor = NativeAutomationScriptDescriptor(
            scriptID: scriptID,
            profileID: UUID(),
            configurationRevision: 1,
            kind: .event,
            versions: [version]
        )
        descriptor.event = .networkChanged

        let baseWall = Date(timeIntervalSince1970: 1_760_000_100)
        let clockAt: (Double) -> NativeAutomationClock = { offset in
            NativeAutomationClock(wallTime: baseWall.addingTimeInterval(offset), uptime: 200.0 + offset)
        }
        _ = coordinator.register(descriptor, at: clockAt(0))
        _ = coordinator.enable(scriptID: scriptID, version: version, confirmationID: UUID(), userConfirmed: true, at: clockAt(0))

        let uptimeBox = V20LockedBox<Double>(200.0)
        let stub = StubNetworkCaptureSource()
        let producer = try NativeNetworkObservationProducer(source: stub, uptime: { uptimeBox.withLock { $0 } })
        let receiptsBox = V20LockedBox<[NativeNetworkObservationReceipt]>([])
        producer.start { receipt in
            receiptsBox.withLock { $0.append(receipt) }
        }
        defer { producer.stop() }

        let ownershipSHA = String(repeating: "9", count: 64)
        try producer.updateOwnership(
            NativeNetworkOwnership(revision: 1, interfaces: ["utun4"], evidenceID: UUID(), evidenceSHA256: ownershipSHA)
        )

        let dnsBefore = String(repeating: "1", count: 64)
        let dnsAfter = String(repeating: "2", count: 64)
        let dnsTamper = String(repeating: "3", count: 64)
        let writerSHA = String(repeating: "4", count: 64)
        let en0WiFi: @Sendable (Double) -> [String: NativeNetworkWiFiSample] = { up in
            ["en0": NativeNetworkWiFiSample(permission: .unsupported, ssid: .init(unknown: .unsupportedWiFi), bssid: .init(unknown: .unsupportedWiFi), uptime: up, source: .unavailable)]
        }

        // 1. Establish known physical baseline
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 1,
                capturedAt: baseWall,
                uptime: 200.0,
                origin: .osProducer,
                cause: .initial,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(200.0),
                changedKeys: [],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsBefore]
            )
        }
        producer.synchronize()
        let baseReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(baseReceipt.observation.source == .knownPhysical)
        _ = NativeNetworkObservationAdapter.consume(baseReceipt, coordinator: coordinator, at: clockAt(0))

        // 2. Verified self mutation (.appDNS) must remain .explicitSelfChange and produce .selfChangeIgnored
        let snapSHA = try NativeNetworkObservationAdapter.snapshotFingerprint(baseReceipt)
        let mutationID = UUID()
        try producer.noteOwnMutation(
            NativeNetworkMutationEvidence(
                id: mutationID,
                component: .appDNS,
                physicalSnapshotSHA256: snapSHA,
                before: ["State:/Network/Service/S1/DNS": dnsBefore],
                after: ["State:/Network/Service/S1/DNS": dnsAfter],
                writerReceiptSHA256: writerSHA,
                issuedUptime: 200.0,
                expiresUptime: 210.0
            )
        )
        coordinator.noteOwnChange(id: mutationID, component: .appDNS)

        uptimeBox.withLock { $0 = 200.1 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 2,
                capturedAt: baseWall.addingTimeInterval(0.1),
                uptime: 200.1,
                origin: .osProducer,
                cause: .storeCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(200.1),
                changedKeys: ["State:/Network/Service/S1/DNS"],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsAfter]
            )
        }
        producer.synchronize()
        let selfReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(selfReceipt.observation.source == .explicitSelfChange)
        let selfBatch = NativeNetworkObservationAdapter.consume(selfReceipt, coordinator: coordinator, at: clockAt(0.1))
        #expect(selfBatch.reasons == [.selfChangeIgnored])

        // 3. Unverified external DNS storeCallback must be marked .unknown AND poison coordinator,
        //    and a follow-up empty .pathCallback AFTER that .unknown MUST NOT promote it back to .knownPhysical!
        uptimeBox.withLock { $0 = 200.2 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 3,
                capturedAt: baseWall.addingTimeInterval(0.2),
                uptime: 200.2,
                origin: .osProducer,
                cause: .storeCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(200.2),
                changedKeys: ["State:/Network/Service/S1/DNS"],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsTamper]
            )
        }
        producer.synchronize()
        let unknownDNSReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(unknownDNSReceipt.observation.source == .unknown)
        #expect(unknownDNSReceipt.reasons.contains(.unknownChangeOrigin))
        let unknownDNSBatch = NativeNetworkObservationAdapter.consume(unknownDNSReceipt, coordinator: coordinator, at: clockAt(0.2))
        #expect(unknownDNSBatch.reasons.contains(.unknownNetworkSource))

        uptimeBox.withLock { $0 = 200.25 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 4,
                capturedAt: baseWall.addingTimeInterval(0.25),
                uptime: 200.25,
                origin: .osProducer,
                cause: .pathCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(200.25),
                changedKeys: [],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsTamper]
            )
        }
        producer.synchronize()
        let postUnknownPathReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(postUnknownPathReceipt.observation.source == .unknown)
        #expect(postUnknownPathReceipt.reasons.contains(.unknownChangeOrigin))
        _ = NativeNetworkObservationAdapter.consume(postUnknownPathReceipt, coordinator: coordinator, at: clockAt(0.25))

        uptimeBox.withLock { $0 = 203.0 }
        let rejectedTick = coordinator.tick(at: clockAt(3.0))
        #expect(rejectedTick.actions.isEmpty)
        #expect(rejectedTick.reasons.contains(.unknownNetworkSource))

        // 4. Re-establish clean physical baseline, then verify unverified owned utun Link change stays .unknown
        uptimeBox.withLock { $0 = 204.0 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 5,
                capturedAt: baseWall.addingTimeInterval(4.0),
                uptime: 204.0,
                origin: .osProducer,
                cause: .requestedRefresh,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(204.0),
                changedKeys: [],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsTamper]
            )
        }
        producer.synchronize()
        let refreshReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(refreshReceipt.observation.source == .knownPhysical)

        uptimeBox.withLock { $0 = 204.1 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 6,
                capturedAt: baseWall.addingTimeInterval(4.1),
                uptime: 204.1,
                origin: .osProducer,
                cause: .storeCallback,
                pathState: .readable,
                storeState: .readable,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet", "utun4": "other"],
                wifi: en0WiFi(204.1),
                changedKeys: ["State:/Network/Interface/utun4/Link"],
                componentSHA256: ["State:/Network/Service/S1/DNS": dnsTamper]
            )
        }
        producer.synchronize()
        let utunReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(utunReceipt.observation.source == .unknown)
        #expect(utunReceipt.reasons.contains(.unknownChangeOrigin))

        // 5. Unreadable storeState or non-physical origin stays .unknown
        uptimeBox.withLock { $0 = 204.2 }
        stub.emit { gen in
            NativeNetworkCapture(
                generation: gen,
                sequence: 7,
                capturedAt: baseWall.addingTimeInterval(4.2),
                uptime: 204.2,
                origin: .gui,
                cause: .pathCallback,
                pathState: .readable,
                storeState: .readFailure,
                satisfied: true,
                primaryService: "S1",
                primaryInterface: "en0",
                services: [PhysicalNetworkService(id: "S1", interface: "en0", addresses: ["10.0.0.5"], router: "10.0.0.1")],
                interfaceKinds: ["en0": "ethernet"],
                wifi: en0WiFi(204.2),
                changedKeys: [],
                componentSHA256: [:]
            )
        }
        producer.synchronize()
        let invalidOriginReceipt = try #require(receiptsBox.withLock { $0.last })
        #expect(invalidOriginReceipt.observation.source == .unknown)
        #expect(invalidOriginReceipt.reasons.contains(.unknownChangeOrigin))
    }

    @Test("NativeAutomationStateStore compacts checkpoints monotonically, preserves reopen sequence, and rejects tampering")
    func automationStoreCompactionAndTamperDetection() async throws {
        let rawDir = try V20CoreTestFixtures.makeIsolatedTempDir("auto-compaction")
        let dir = realpath(rawDir.path, nil).map {
            let url = URL(fileURLWithPath: String(cString: $0), isDirectory: true)
            free($0)
            return url
        } ?? rawDir.resolvingSymlinksInPath()
        _ = Darwin.chmod(dir.path, 0o700)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordDir = dir.appendingPathComponent("automation", isDirectory: true)
        var limits = NativeAutomationLimits()
        limits.maximumRecordBytes = 65_536
        limits.maximumRetainedBytes = 20_480
        limits.maximumRecords = 5

        let coordinator = try NativeAutomationCoordinator(directory: coordDir, mode: .createNew, limits: limits)
        let ownership = coordinator.ownership

        let scriptID = UUID()
        let version = NativeAutomationVersion(versionID: UUID(), revision: 1, scriptSHA256: String(repeating: "c", count: 64))
        let descriptor = NativeAutomationScriptDescriptor(
            scriptID: scriptID,
            profileID: UUID(),
            configurationRevision: 1,
            kind: .generic,
            versions: [version]
        )
        let baseWall = Date(timeIntervalSince1970: 1_760_500_000)
        var offset: Double = 0
        func nextClock() -> NativeAutomationClock {
            offset += 1.0
            return NativeAutomationClock(wallTime: baseWall.addingTimeInterval(offset), uptime: 100.0 + offset)
        }

        #expect(!coordinator.register(descriptor, at: nextClock()).blocked)
        #expect(!coordinator.enable(scriptID: scriptID, version: version, confirmationID: UUID(), userConfirmed: true, at: nextClock()).blocked)

        // Drive 15 full manual runs (~60 checkpoints), far exceeding maximumRecords=5 and maximumRetainedBytes=20480.
        var previousSeq: UInt64 = coordinator.status().checkpointSequence
        for _ in 0..<15 {
            let b = coordinator.manual(scriptID: scriptID, eventID: UUID(), at: nextClock())
            #expect(!b.blocked)
            #expect(b.checkpointSequence > previousSeq)
            previousSeq = b.checkpointSequence
            guard case .start(let run) = b.actions.first else {
                Issue.record("Expected .start action for manual trigger")
                return
            }
            #expect(coordinator.claimStart(run, at: nextClock()) == true)
            let comp = coordinator.complete(NativeAutomationCompletion(run: run, outcome: .completed), at: nextClock())
            #expect(!comp.blocked)
            let ack = coordinator.acknowledgeJoin(run, terminated: .yes, callbacksJoined: .yes, at: nextClock())
            #expect(!ack.blocked)
            previousSeq = ack.checkpointSequence
        }

        let statusBeforeClose = coordinator.status()
        #expect(statusBeforeClose.persistence == .ready)
        #expect(statusBeforeClose.checkpointSequence > 50)
        #expect(statusBeforeClose.retainedBytes <= limits.maximumRetainedBytes)
        #expect(statusBeforeClose.active.isEmpty)
        coordinator.close()

        // Plant an abandoned compaction staging file to verify crash cleanup on reopen.
        let abandonedTmp = coordDir.appendingPathComponent(".compact-v1.tmp")
        try Data("partial".utf8).write(to: abandonedTmp)
        _ = Darwin.chmod(abandonedTmp.path, 0o600)

        let reopened = try NativeAutomationCoordinator(directory: coordDir, mode: .reopen(ownership), limits: limits)
        let reopenedStatus = reopened.status()
        #expect(reopenedStatus.persistence == .ready)
        #expect(reopenedStatus.checkpointSequence == statusBeforeClose.checkpointSequence)
        #expect(!FileManager.default.fileExists(atPath: abandonedTmp.path))

        // Further commits after reopen continue monotonically.
        #expect(!reopened.register(descriptor, at: nextClock()).blocked)
        #expect(reopened.status().checkpointSequence == statusBeforeClose.checkpointSequence + 1)
        reopened.close()

        // Tampering with the active checkpoint file must still be rejected as corruptBlocked.
        let files = try FileManager.default.contentsOfDirectory(at: coordDir, includingPropertiesForKeys: nil)
        let checkpointFile = try #require(files.first(where: { $0.lastPathComponent.hasPrefix("checkpoint-v1-") }))
        try Data("corrupted-json".utf8).write(to: checkpointFile)
        _ = Darwin.chmod(checkpointFile.path, 0o600)
        let tampered = try NativeAutomationCoordinator(directory: coordDir, mode: .reopen(ownership), limits: limits)
        #expect(tampered.status().persistence == .corruptBlocked)
        tampered.close()
    }

    @Test("NativeAutomationCoordinator rolls back unlaunched active runs on commit failure and honors confirmed physical join when blocked")
    func automationCoordinatorUnlaunchedRollbackAndPhysicalJoinWhenBlocked() async throws {
        let rawDir = try V20CoreTestFixtures.makeIsolatedTempDir("auto-unlaunched-rollback")
        let dir = realpath(rawDir.path, nil).map {
            let url = URL(fileURLWithPath: String(cString: $0), isDirectory: true)
            free($0)
            return url
        } ?? rawDir.resolvingSymlinksInPath()
        _ = Darwin.chmod(dir.path, 0o700)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordDir = dir.appendingPathComponent("automation", isDirectory: true)
        var limits = NativeAutomationLimits()
        limits.maximumRecordBytes = 4096
        limits.maximumRetainedBytes = 4096
        limits.maximumRecords = 16

        let coordinator = try NativeAutomationCoordinator(directory: coordDir, mode: .createNew, limits: limits)
        defer { coordinator.close() }

        let scriptID = UUID()
        let version = NativeAutomationVersion(versionID: UUID(), revision: 1, scriptSHA256: String(repeating: "d", count: 64))
        let descriptor = NativeAutomationScriptDescriptor(
            scriptID: scriptID,
            profileID: UUID(),
            configurationRevision: 1,
            kind: .generic,
            versions: [version]
        )
        let baseWall = Date(timeIntervalSince1970: 1_760_600_000)
        var offset: Double = 0
        func nextClock() -> NativeAutomationClock {
            offset += 1.0
            return NativeAutomationClock(wallTime: baseWall.addingTimeInterval(offset), uptime: 50.0 + offset)
        }

        #expect(!coordinator.register(descriptor, at: nextClock()).blocked)
        #expect(!coordinator.enable(scriptID: scriptID, version: version, confirmationID: UUID(), userConfirmed: true, at: nextClock()).blocked)

        // Inject an external foreign file to force store.commit() into .ioBlocked (changedFile) before launching.
        let foreign = coordDir.appendingPathComponent("external-blocker.tmp")
        try Data("x".utf8).write(to: foreign)
        _ = Darwin.chmod(foreign.path, 0o600)

        let failedBatch = coordinator.manual(scriptID: scriptID, eventID: UUID(), at: nextClock())
        #expect(failedBatch.blocked)
        #expect(failedBatch.actions.isEmpty)
        // Critical: unlaunched run MUST NOT be left behind in active as .recoveredUnknown!
        #expect(coordinator.status().active.isEmpty)
        #expect(coordinator.status().pending.isEmpty)

        // Second scenario: a run WAS actually started before the store became blocked; confirmed physical join clears active.
        let coordDir2 = dir.appendingPathComponent("automation2", isDirectory: true)
        let coordinator2 = try NativeAutomationCoordinator(directory: coordDir2, mode: .createNew)
        defer { coordinator2.close() }
        #expect(!coordinator2.register(descriptor, at: nextClock()).blocked)
        #expect(!coordinator2.enable(scriptID: scriptID, version: version, confirmationID: UUID(), userConfirmed: true, at: nextClock()).blocked)
        let startedBatch = coordinator2.manual(scriptID: scriptID, eventID: UUID(), at: nextClock())
        guard case .start(let run) = startedBatch.actions.first else {
            Issue.record("Expected .start action")
            return
        }
        #expect(coordinator2.claimStart(run, at: nextClock()) == true)
        #expect(coordinator2.status().active.count == 1)

        // Force store into .ioBlocked while run is active.
        let foreign2 = coordDir2.appendingPathComponent("external-blocker2.tmp")
        try Data("x".utf8).write(to: foreign2)
        _ = Darwin.chmod(foreign2.path, 0o600)
        let blockedComplete = coordinator2.complete(NativeAutomationCompletion(run: run, outcome: .completed), at: nextClock())
        #expect(blockedComplete.blocked)
        #expect(coordinator2.status().active.count == 1)

        // Unconfirmed join must NOT clear active.
        _ = coordinator2.acknowledgeJoin(run, terminated: .unknown, callbacksJoined: .yes, at: nextClock())
        #expect(coordinator2.status().active.count == 1)

        // Physically confirmed termination + callback join MUST clear active so script retirement does not deadlock.
        _ = coordinator2.acknowledgeJoin(run, terminated: .yes, callbacksJoined: .yes, at: nextClock())
        #expect(coordinator2.status().active.isEmpty)
    }

    @Test("NativeAutomationStateStore recovers mid-compaction crash leftovers and rejects mid-chain rogue genesis anchors")
    func automationStoreMidCompactionCrashRecoveryAndMidChainTamperRejection() async throws {
        let rawDir = try V20CoreTestFixtures.makeIsolatedTempDir("auto-mid-compact")
        let dir = realpath(rawDir.path, nil).map {
            let url = URL(fileURLWithPath: String(cString: $0), isDirectory: true)
            free($0)
            return url
        } ?? rawDir.resolvingSymlinksInPath()
        _ = Darwin.chmod(dir.path, 0o700)
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordDir = dir.appendingPathComponent("automation", isDirectory: true)
        var limits = NativeAutomationLimits()
        limits.maximumRecordBytes = 65_536
        limits.maximumRetainedBytes = 65_536
        limits.maximumRecords = 3

        let coordinator = try NativeAutomationCoordinator(directory: coordDir, mode: .createNew, limits: limits)
        let ownership = coordinator.ownership
        let scriptID = UUID()
        let version = NativeAutomationVersion(versionID: UUID(), revision: 1, scriptSHA256: String(repeating: "e", count: 64))
        let descriptor = NativeAutomationScriptDescriptor(
            scriptID: scriptID,
            profileID: UUID(),
            configurationRevision: 1,
            kind: .generic,
            versions: [version]
        )
        let baseWall = Date(timeIntervalSince1970: 1_760_700_000)
        var offset: Double = 0
        func nextClock() -> NativeAutomationClock {
            offset += 1.0
            return NativeAutomationClock(wallTime: baseWall.addingTimeInterval(offset), uptime: 10.0 + offset)
        }

        // Write 3 checkpoints (seq 1, 2, 3) — exact maximumRecords=3 without triggering compaction yet.
        #expect(!coordinator.register(descriptor, at: nextClock()).blocked)
        #expect(!coordinator.enable(scriptID: scriptID, version: version, confirmationID: UUID(), userConfirmed: true, at: nextClock()).blocked)
        #expect(!coordinator.register(descriptor, at: nextClock()).blocked)
        #expect(coordinator.status().checkpointSequence == 3)

        // Snapshot pre-compaction checkpoints 1..3 before triggering compaction at seq 4.
        let cp1URL = coordDir.appendingPathComponent("checkpoint-v1-0000000000000001.json")
        let cp2URL = coordDir.appendingPathComponent("checkpoint-v1-0000000000000002.json")
        let cp3URL = coordDir.appendingPathComponent("checkpoint-v1-0000000000000003.json")
        let cp1Bytes = try Data(contentsOf: cp1URL)
        let cp2Bytes = try Data(contentsOf: cp2URL)
        let cp3Bytes = try Data(contentsOf: cp3URL)

        // Commit #4 triggers compaction -> creates genesis-anchored checkpoint-4 and unlinks 1..3.
        #expect(!coordinator.register(descriptor, at: nextClock()).blocked)
        #expect(coordinator.status().checkpointSequence == 4)
        coordinator.close()

        let cp4URL = coordDir.appendingPathComponent("checkpoint-v1-0000000000000004.json")
        #expect(FileManager.default.fileExists(atPath: cp4URL.path))
        #expect(!FileManager.default.fileExists(atPath: cp1URL.path))

        // Simulate a mid-compaction crash where rename(targetName=cp4) succeeded before unlinking cp1..cp3.
        try cp1Bytes.write(to: cp1URL)
        try cp2Bytes.write(to: cp2URL)
        try cp3Bytes.write(to: cp3URL)
        _ = Darwin.chmod(cp1URL.path, 0o600)
        _ = Darwin.chmod(cp2URL.path, 0o600)
        _ = Darwin.chmod(cp3URL.path, 0o600)

        // Reopen MUST cleanly unlink stale cp1..cp3, keep genesis anchor cp4, and accept seq 5.
        let recovered = try NativeAutomationCoordinator(directory: coordDir, mode: .reopen(ownership), limits: limits)
        #expect(recovered.status().persistence == .ready)
        #expect(recovered.status().checkpointSequence == 4)
        #expect(!FileManager.default.fileExists(atPath: cp1URL.path))
        #expect(!FileManager.default.fileExists(atPath: cp2URL.path))
        #expect(!FileManager.default.fileExists(atPath: cp3URL.path))
        #expect(FileManager.default.fileExists(atPath: cp4URL.path))

        // Commit #5 chains from genesis-anchored cp4.
        #expect(!recovered.register(descriptor, at: nextClock()).blocked)
        #expect(recovered.status().checkpointSequence == 5)
        recovered.close()

        // Mid-chain tamper test: plant a corrupted earlier checkpoint-1 before cp4(genesis) and cp5(chained).
        // Because cp4 is NOT records.last, replay MUST reject as corruptBlocked instead of silently unlinking cp1.
        try Data("tampered-earlier-record".utf8).write(to: cp1URL)
        _ = Darwin.chmod(cp1URL.path, 0o600)
        let tamperedMidChain = try NativeAutomationCoordinator(directory: coordDir, mode: .reopen(ownership), limits: limits)
        #expect(tamperedMidChain.status().persistence == .corruptBlocked)
        #expect(FileManager.default.fileExists(atPath: cp1URL.path))
        tamperedMidChain.close()
    }
}
