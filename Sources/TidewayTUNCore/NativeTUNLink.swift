import Foundation
import Darwin
import TidewayDaemonCore

package final class NativeAsyncSerialGate: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = false
    private var abortedFailure: NativeRuntimeFailure?
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    package init() {}

    package var isAborted: Bool { lock.withLock { abortedFailure != nil } }

    package func acquire() async throws {
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                enum Decision {
                    case acquired
                    case rejected(Error)
                    case enqueued
                }
                let decision: Decision = lock.withLock {
                    if let abortedFailure {
                        return .rejected(abortedFailure)
                    }
                    if Task.isCancelled {
                        return .rejected(CancellationError())
                    }
                    if !inFlight {
                        inFlight = true
                        return .acquired
                    }
                    waiters.append((waiterID, continuation))
                    return .enqueued
                }
                switch decision {
                case .acquired:
                    continuation.resume()
                case .rejected(let error):
                    continuation.resume(throwing: error)
                case .enqueued:
                    break
                }
            }
        } onCancel: { [weak self] in
            guard let self else { return }
            let removed = self.lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let index = self.waiters.firstIndex(where: { $0.id == waiterID }) else { return nil }
                return self.waiters.remove(at: index).continuation
            }
            removed?.resume(throwing: CancellationError())
        }
    }

    package func release() {
        let next = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            if !waiters.isEmpty {
                return waiters.removeFirst().continuation
            }
            inFlight = false
            return nil
        }
        next?.resume()
    }

    package func abort(_ failure: NativeRuntimeFailure) {
        let queued = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            if abortedFailure == nil {
                abortedFailure = failure
            }
            let current = waiters.map(\.continuation)
            waiters.removeAll()
            return current
        }
        for waiter in queued {
            waiter.resume(throwing: failure)
        }
    }
}

private final class NativeTUNCall: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?

    init(_ continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    func finish(_ value: Result<Data, NativeRuntimeFailure>) {
        let current = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            let existing = continuation
            continuation = nil
            return existing
        }
        switch value {
        case .success(let data):
            current?.resume(returning: data)
        case .failure(let error):
            current?.resume(throwing: error)
        }
    }
}

private final class NativeTUNBoolGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Error>?

    init(_ continuation: CheckedContinuation<Bool, Error>) {
        self.continuation = continuation
    }

    func finish(_ value: Result<Bool, NativeRuntimeFailure>) {
        let current = lock.withLock { () -> CheckedContinuation<Bool, Error>? in
            let existing = continuation
            continuation = nil
            return existing
        }
        switch value {
        case .success(let ok):
            current?.resume(returning: ok)
        case .failure(let error):
            current?.resume(throwing: error)
        }
    }
}

package final class NativeTUNLink: @unchecked Sendable {
    package struct VerifiedCredentials: Sendable {
        package let contentsURL: URL
        package let package: NativeTUNPackage
        package let authorization: NativeTUNAuthorization
        package let localAgentObservation: ProcessExecutionObservation?
        package let tunJSONStat: NativeFileStatFingerprint
        package let runtimeJSONStat: NativeFileStatFingerprint

        package func revalidate() throws {
            let tunURL = contentsURL.appendingPathComponent("Resources/NativeTUN.json")
            let runtimeURL = contentsURL.appendingPathComponent("Resources/NativeRuntime.json")
            guard NativeFileStatFingerprint.capture(tunURL) == tunJSONStat,
                  NativeFileStatFingerprint.capture(runtimeURL) == runtimeJSONStat else {
                throw NativeRuntimeFailure("assetChanged", "TUN manifest 檔案在連線期間變更")
            }
            try authorization.revalidate()
            try localAgentObservation?.revalidate(maxCodeCheckAgeSeconds: 8.0)
        }
    }

    package let session: UUID
    package let contents: URL
    package let info: NativeTUNPackage
    package let authorization: NativeTUNAuthorization

    private let localAgentObservation: ProcessExecutionObservation?
    private let serialGate = NativeAsyncSerialGate()
    private let connection: NSXPCConnection
    private let stateLock = NSLock()
    private var _generation: UUID?
    private var _activeWorkerID: UUID?
    private var leaseActivity: NSObjectProtocol?
    private var pending: [UUID: NativeTUNCall] = [:]
    private var originAgentPeerFD: Int32 = -1
    private var invalidated = false
    private var hasDispatchedMutatingCommand = false
    private var abortFailure: NativeRuntimeFailure?
    private var _last: NativeTUNResponse?
    private var _lastFullRevalidationUptime: TimeInterval = 0
    private static let fullRevalidationIntervalSeconds: TimeInterval = 300.0

    package var generation: UUID? { stateLock.withLock { _generation } }
    package var isInvalidated: Bool { stateLock.withLock { invalidated } }
    package var last: NativeTUNResponse? { stateLock.withLock { _last } }
    package var hasActiveLeaseActivityForTesting: Bool { stateLock.withLock { leaseActivity != nil } }

    package static func verifyCredentials(contents: URL) throws -> VerifiedCredentials {
        let info = try NativeTUNPackage.load(contents)
        let authorization = try info.authorization(contents)
        guard geteuid() != 0 else {
            throw NativeRuntimeFailure("userAgentRequired", "普通 agent 不以 root 執行")
        }
        let localAgentObservation: ProcessExecutionObservation?
        if authorization.local != nil {
            localAgentObservation = try ProcessExecutionObservation.observe(
                pid: getpid(),
                expectedUID: geteuid(),
                expectedExecutable: contents.appendingPathComponent("XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"),
                expectedSHA256: info.agentSHA256,
                expectedCDHash: info.agentCDHash,
                expectedRequirement: authorization.requirement("agent", info: info)
            )
        } else {
            localAgentObservation = nil
        }
        guard let tunStat = NativeFileStatFingerprint.capture(contents.appendingPathComponent("Resources/NativeTUN.json")),
              let runtimeStat = NativeFileStatFingerprint.capture(contents.appendingPathComponent("Resources/NativeRuntime.json")) else {
            throw NativeRuntimeFailure("assetUnavailable", "TUN manifest stat 讀取失敗")
        }
        return VerifiedCredentials(
            contentsURL: contents,
            package: info,
            authorization: authorization,
            localAgentObservation: localAgentObservation,
            tunJSONStat: tunStat,
            runtimeJSONStat: runtimeStat
        )
    }

    package static func connect(
        contents: URL,
        session: UUID,
        verifiedCredentials: VerifiedCredentials? = nil,
        cancellation: NativeRuntimeCancellation? = nil
    ) async throws -> NativeTUNLink {
        let link = try NativeTUNLink(
            contents: contents,
            session: session,
            verifiedCredentials: verifiedCredentials,
            cancellation: cancellation
        )
        do {
            _ = try await link.call("hello", timeout: 8)
            try await link.registerOriginAgentSocket(timeout: 8)
            return link
        } catch {
            link.abortConnection()
            throw error
        }
    }

    private init(
        contents: URL,
        session: UUID,
        verifiedCredentials: VerifiedCredentials? = nil,
        cancellation: NativeRuntimeCancellation? = nil
    ) throws {
        self.contents = contents
        self.session = session
        guard geteuid() != 0 else {
            throw NativeRuntimeFailure("userAgentRequired", "普通 agent 不以 root 執行")
        }
        if let verifiedCredentials,
           verifiedCredentials.contentsURL.standardizedFileURL == contents.standardizedFileURL {
            try verifiedCredentials.revalidate()
            self.info = verifiedCredentials.package
            self.authorization = verifiedCredentials.authorization
            self.localAgentObservation = verifiedCredentials.localAgentObservation
        } else {
            let verified = try Self.verifyCredentials(contents: contents)
            self.info = verified.package
            self.authorization = verified.authorization
            self.localAgentObservation = verified.localAgentObservation
        }

        connection = NSXPCConnection(machServiceName: NativeTUNPackage.service, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: NativeTUNXPC.self)
        connection.setCodeSigningRequirement(try authorization.requirement("helper", info: info))
        connection.invalidationHandler = { [weak self] in self?.abortConnection(reason: .xpcDisconnected) }
        connection.interruptionHandler = { [weak self] in self?.abortConnection(reason: .xpcDisconnected) }
        cancellation?.onCancel { [weak self] in self?.abortConnection(reason: .explicitCancel) }
        guard cancellation?.isCancelled != true else {
            throw NativeRuntimeFailure("cancelled", "helper 連通前已取消")
        }
        connection.resume()
        _lastFullRevalidationUptime = ProcessInfo.processInfo.systemUptime
    }

    private func acquireLeaseActivity() {
        let needsAcquire = stateLock.withLock {
            !invalidated && leaseActivity == nil
        }
        guard needsAcquire else { return }
        let token = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: "Active Tideway TUN lease"
        )
        let duplicate = stateLock.withLock { () -> NSObjectProtocol? in
            if invalidated || leaseActivity != nil {
                return token
            }
            leaseActivity = token
            return nil
        }
        if let duplicate {
            ProcessInfo.processInfo.endActivity(duplicate)
        }
    }

    private func releaseLeaseActivity() {
        let token = stateLock.withLock { () -> NSObjectProtocol? in
            let current = leaseActivity
            leaseActivity = nil
            return current
        }
        if let token {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    package func setLeaseActivityForTesting(active: Bool) {
        if active {
            acquireLeaseActivity()
        } else {
            releaseLeaseActivity()
        }
    }

    package static func makeForActivityTesting(contents: URL = URL(fileURLWithPath: "/tmp")) -> NativeTUNLink {
        NativeTUNLink(forActivityTestingSession: UUID(), contents: contents)
    }

    private init(forActivityTestingSession session: UUID, contents: URL) {
        self.session = session
        self.contents = contents
        let zeroHash = String(repeating: "0", count: 64)
        let zeroCD = String(repeating: "0", count: 40)
        let dummyJSON = Data("""
        {"format":1,"coreSHA256":"\(zeroHash)","coreCDHash":"\(zeroCD)","agentSHA256":"\(zeroHash)","agentCDHash":"\(zeroCD)","agentIdentifier":"local.tideway.test.agent","helperSHA256":"\(zeroHash)","helperCDHash":"\(zeroCD)"}
        """.utf8)
        self.info = try! JSONDecoder().decode(NativeTUNPackage.self, from: dummyJSON)
        self.authorization = NativeTUNAuthorization(local: nil, team: nil)
        self.localAgentObservation = nil
        self.connection = NSXPCConnection(listenerEndpoint: NSXPCListener.anonymous().endpoint)
    }

    private func closeOriginAgentPeerFDLocked() {
        if originAgentPeerFD >= 0 {
            Darwin.close(originAgentPeerFD)
            originAgentPeerFD = -1
        }
    }

    private func registerOriginAgentSocket(timeout: Double = 8) async throws {
        var sv: [Int32] = [-1, -1]
        guard Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0 else {
            throw NativeRuntimeFailure("tunOriginAgentSocket", "建立 originAgent socketpair 失敗：errno \(errno)")
        }
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(sv[0], SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.fcntl(sv[0], F_SETFD, FD_CLOEXEC)
        _ = Darwin.fcntl(sv[1], F_SETFD, FD_CLOEXEC)

        let stored = stateLock.withLock { () -> Bool in
            if invalidated {
                return false
            }
            closeOriginAgentPeerFDLocked()
            originAgentPeerFD = sv[0]
            return true
        }
        guard stored else {
            Darwin.close(sv[0])
            Darwin.close(sv[1])
            let recorded = stateLock.withLock { abortFailure }
            throw recorded ?? NativeRuntimeFailure("tunOutcomeUnknown", "helper 連線已退役，需新連線回讀")
        }

        let handle = FileHandle(fileDescriptor: sv[1], closeOnDealloc: true)
        try await serialGate.acquire()
        defer { serialGate.release() }

        try authorization.revalidate()
        try localAgentObservation?.revalidate(maxCodeCheckAgeSeconds: 8.0)

        let accepted = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            let gate = NativeTUNBoolGate(continuation)
            let existingAbort = stateLock.withLock { () -> NativeRuntimeFailure? in
                guard invalidated else { return nil }
                return abortFailure ?? .init("tunOutcomeUnknown", "helper 連線已退役，需新連線回讀")
            }
            if let existingAbort {
                gate.finish(.failure(existingAbort))
                return
            }
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ error in
                let nsError = error as NSError
                gate.finish(.failure(.init(
                    "tunHelperUnavailable",
                    "註冊 originAgent socket 時 helper 失聯（\(nsError.domain) \(nsError.code)：\(nsError.localizedDescription)）"
                )))
            }) as? NativeTUNXPC else {
                gate.finish(.failure(.init("tunHelperUnavailable", "正式 helper 不可用")))
                return
            }
            remote.registerOriginAgentSocket(session.uuidString, socket: handle) { ok in
                gate.finish(.success(ok))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                gate.finish(.failure(.init("tunOriginAgentTimeout", "註冊 originAgent socket 逾時")))
            }
        }
        withExtendedLifetime(handle) {}
        guard accepted else {
            stateLock.withLock { closeOriginAgentPeerFDLocked() }
            throw NativeRuntimeFailure("tunOriginAgentRejected", "helper 拒絕 originAgent socket (FD 4)")
        }
    }

    package enum AbortReason: Sendable {
        case explicitCancel
        case xpcDisconnected
    }

    package func abortConnection(reason: AbortReason = .explicitCancel) {
        let isDevelopmentSigned = (authorization.team != nil) || (authorization.local?.signing?.mode == "development")
        let (gates, failure) = stateLock.withLock { () -> ([NativeTUNCall], NativeRuntimeFailure) in
            invalidated = true
            closeOriginAgentPeerFDLocked()
            let values = Array(pending.values)
            pending.removeAll()
            let hadMutation = hasDispatchedMutatingCommand || _activeWorkerID != nil
            let resolved: NativeRuntimeFailure
            if let existing = abortFailure {
                resolved = existing
            } else if reason == .xpcDisconnected && !hadMutation {
                let detail = isDevelopmentSigned
                    ? "系統背景輔助服務尚未啟動或未獲『允許在背景執行』批准；請至系統設定檢查登入項目與延伸功能"
                    : "目前安裝為免憑證臨時簽署版本，系統背景輔助服務與全流量虛擬網卡需要個人開發者憑證簽署；請安裝已簽署版本，或先關閉增強模式改用一般系統代理"
                resolved = NativeRuntimeFailure("tunHelperUnavailable", detail)
            } else {
                resolved = NativeRuntimeFailure("tunOutcomeUnknown", "已取消 helper 連線；已受理子程序須由 helper join／reconcile")
            }
            abortFailure = resolved
            return (values, resolved)
        }
        releaseLeaseActivity()
        serialGate.abort(failure)
        for gate in gates {
            gate.finish(.failure(failure))
        }
        connection.invalidate()
    }

    package static let mutatingCommands: Set<String> = ["begin", "chunk", "start", "reload", "stop", "repair"]

    package func call(
        _ command: String,
        worker: UUID? = nil,
        timeout: Double = 15,
        configure: (inout NativeTUNRequest) -> Void = { _ in }
    ) async throws -> NativeTUNResponse {
        var request = NativeTUNRequest(command, session: session)
        request.worker = worker
        configure(&request)

        // Serial RPC prevents an accepted-peer check racing a helper generation change
        // without blocking cooperative executor threads.
        try await serialGate.acquire()
        defer { serialGate.release() }

        let isMutating = Self.mutatingCommands.contains(command)
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let needsFullRevalidation = isMutating
            || command == "hello"
            || stateLock.withLock { (nowUptime - _lastFullRevalidationUptime) >= Self.fullRevalidationIntervalSeconds }
        if needsFullRevalidation {
            try authorization.revalidate()
            try localAgentObservation?.revalidate(maxCodeCheckAgeSeconds: command == "hello" ? 8.0 : 0)
            stateLock.withLock { _lastFullRevalidationUptime = nowUptime }
        } else {
            try localAgentObservation?.revalidateForBoundConnection()
        }

        let currentGeneration = stateLock.withLock { _generation }
        request.instance = currentGeneration
        let requestID = request.id
        let bytes = try NativeTUNWire.encode(request)

        defer { _ = stateLock.withLock { pending.removeValue(forKey: requestID) } }
        let receivedBytes = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let gate = NativeTUNCall(continuation)
            let existingAbort = stateLock.withLock { () -> NativeRuntimeFailure? in
                if invalidated {
                    return abortFailure ?? .init("tunOutcomeUnknown", "helper 連線已退役，需新連線回讀")
                }
                if isMutating {
                    hasDispatchedMutatingCommand = true
                }
                pending[requestID] = gate
                return nil
            }
            if let existingAbort {
                gate.finish(.failure(existingAbort))
                return
            }
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ error in
                let nsError = error as NSError
                gate.finish(.failure(.init(
                    "tunHelperUnavailable",
                    "helper 尚未安裝／未獲系統批准或已失聯（\(nsError.domain) \(nsError.code)：\(nsError.localizedDescription)）；接管結果須 reconcile"
                )))
            }) as? NativeTUNXPC else {
                gate.finish(.failure(.init("tunHelperUnavailable", "正式 helper 不可用")))
                return
            }
            remote.execute(bytes) { gate.finish(.success($0)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, gate, isMutating, requestID, command] in
                if isMutating {
                    if let self {
                        let stillPending = self.stateLock.withLock { self.pending[requestID] === gate }
                        if stillPending {
                            self.abortConnection()
                        }
                    }
                    gate.finish(.failure(.init("tunOutcomeUnknown", "helper 傳輸逾時；不重送 start，請回讀與復原")))
                } else {
                    gate.finish(.failure(.init("tunObservationTimeout", "helper 觀測查詢逾時（\(command)）；保留活躍 TUN 連線")))
                }
            }
        }

        var result = try NativeTUNWire.decode(NativeTUNResponse.self, receivedBytes)
        guard result.format == 1,
              result.id == requestID,
              result.session == session,
              result.command == command,
              command == "hello" || command == "status" || result.instance == currentGeneration,
              connection.effectiveUserIdentifier == 0 else {
            throw NativeRuntimeFailure("tunPeerMismatch", "helper 回覆身分／generation 不符")
        }
        result.originalReceivedBytes = receivedBytes
        var shouldAcquireActivity = false
        var shouldReleaseActivity = false
        stateLock.withLock {
            _generation = result.instance
            if command != "testOutbound" {
                _last = result
            }
            if command == "stop", (result.joined || result.worker?.alive == false) {
                _activeWorkerID = nil
                shouldReleaseActivity = true
            } else if ["status", "health", "heartbeat"].contains(command) {
                if result.joined {
                    _activeWorkerID = nil
                    shouldReleaseActivity = true
                } else if result.worker?.alive == true, result.health?.leaseActive != false {
                    shouldAcquireActivity = true
                }
            }
        }
        if shouldReleaseActivity {
            releaseLeaseActivity()
        } else if shouldAcquireActivity {
            acquireLeaseActivity()
        }
        guard result.successful else {
            throw NativeRuntimeFailure(result.code ?? "tunHelperFailure", result.message ?? "helper 拒絕")
        }
        return result
    }

    package func uploadConfiguration(_ bytes: Data, worker: UUID? = nil) async throws -> String {
        let digest = NativeWire.digest(bytes)
        _ = try await call("begin", worker: worker) { r in
            r.digest = digest
            r.length = bytes.count
        }
        var offset = 0
        while offset < bytes.count {
            let end = min(bytes.count, offset + NativeTUNWire.page)
            let ack = try await call("chunk", worker: worker) { r in
                r.digest = digest
                r.offset = offset
                r.data = bytes.subdata(in: offset..<end)
            }
            guard ack.nextOffset == end else {
                throw NativeRuntimeFailure("tunUploadIdentity", "helper ACK offset 不符")
            }
            offset = end
        }
        return digest
    }

    package func startPrepared(digest: String, byteCount: Int, listeners: [NativeListenerExpectation]) async throws -> NativeTUNWorker {
        let ack = try await call("start", timeout: 115) { r in
            r.digest = digest
            r.listeners = listeners
        }
        guard let receipt = ack.worker,
              receipt.alive,
              ack.stage == "effective",
              receipt.inputSHA256 == digest,
              receipt.inputLength == byteCount else {
            throw NativeRuntimeFailure("tunStartUnknown", "root 核心啟動未完整確認")
        }
        stateLock.withLock { _activeWorkerID = receipt.instanceID }
        acquireLeaseActivity()
        let worker = NativeTUNWorker(link: self, receipt: receipt)
        try? worker.acceptReconciliation(ack)
        return worker
    }

    package func start(bytes: Data, listeners: [NativeListenerExpectation]) async throws -> NativeTUNWorker {
        let digest = try await uploadConfiguration(bytes)
        return try await startPrepared(digest: digest, byteCount: bytes.count, listeners: listeners)
    }

    package func reload(
        bytes: Data,
        listeners: [NativeListenerExpectation],
        worker: UUID? = nil
    ) async throws -> NativeTUNResponse {
        let targetWorker = worker ?? stateLock.withLock { _activeWorkerID }
        let digest = try await uploadConfiguration(bytes, worker: targetWorker)
        let ack = try await call("reload", worker: targetWorker, timeout: 115) { r in
            r.digest = digest
            r.listeners = listeners
        }
        guard let receipt = ack.worker,
              receipt.alive,
              receipt.ready,
              ack.stage == "effective",
              receipt.inputSHA256 == digest,
              receipt.inputLength == bytes.count else {
            throw NativeRuntimeFailure("tunReloadUnknown", "root 核心熱重載未完整確認")
        }
        return ack
    }

    deinit {
        releaseLeaseActivity()
        stateLock.withLock {
            closeOriginAgentPeerFDLocked()
        }
        connection.invalidate()
    }
}

package final class NativeTUNWorker: NativeWorker, @unchecked Sendable {
    package let link: NativeTUNLink
    package let instanceID: UUID
    private let lock = NSLock()
    private var cached: NativeProcessReceipt
    private var cachedBinding: NativeExecutionBinding?
    private var cachedDiagnostics: String?
    private var _diagnosticsRevision: UInt64 = 1
    private var joined = false
    private var lastHeartbeatMaintenanceUptime: TimeInterval?
    private var lastDiagnosticsMaintenanceUptime: TimeInterval?
    package private(set) var failure: NativeRuntimeFailure?

    package init(link: NativeTUNLink, receipt: NativeProcessReceipt) {
        self.link = link
        cached = receipt
        instanceID = receipt.instanceID
    }

    private func update(_ result: NativeTUNResponse) throws {
        if let value = result.worker {
            guard value.instanceID == instanceID else {
                throw NativeRuntimeFailure("tunWorkerChanged", "helper 回讀不屬於核定 root worker")
            }
            lock.withLock {
                cached = value
                if let binding = result.executionBinding, binding.matches(value) {
                    cachedBinding = binding
                }
                joined = result.joined
                if joined {
                    cached.alive = false
                    cached.ready = false
                }
                failure = nil
            }
            return
        }
        guard result.joined, result.journalPhase == nil, result.health?.leaseActive != true else {
            throw NativeRuntimeFailure("tunWorkerChanged", "helper 回讀不屬於核定 root worker")
        }
        lock.withLock {
            cached.alive = false
            cached.ready = false
            cached.reaped = true
            joined = true
            failure = nil
        }
    }

    package func maintenance() async {
        let snapshot = lock.withLock {
            (joined: joined, alive: cached.alive, lastHB: lastHeartbeatMaintenanceUptime)
        }
        if snapshot.joined && !snapshot.alive {
            return
        }
        let nowUptime = ProcessInfo.processInfo.systemUptime
        if snapshot.alive, let lastHB = snapshot.lastHB, (nowUptime - lastHB) < 10.0 {
            return
        }
        do {
            if snapshot.alive {
                do {
                    let heartbeat = try await link.call("heartbeat", worker: instanceID)
                    try await settleReconciliation(heartbeat)
                    lock.withLock { lastHeartbeatMaintenanceUptime = nowUptime }
                } catch let err as NativeRuntimeFailure where err.code == "tunWorkerMismatch" {
                    // Helper may have already stopped and reconciled this worker; read back status to settle cleanly.
                    let state = try await link.call("status", worker: instanceID)
                    try await settleReconciliation(state)
                    lock.withLock { lastHeartbeatMaintenanceUptime = nowUptime }
                }
                let shouldRefreshDiag = lock.withLock {
                    cached.alive && (lastDiagnosticsMaintenanceUptime == nil || (nowUptime - lastDiagnosticsMaintenanceUptime!) >= 60.0)
                }
                if shouldRefreshDiag {
                    if let diag = try? await link.call("diagnostics", worker: instanceID).diagnostics {
                        lock.withLock {
                            if cachedDiagnostics != diag {
                                cachedDiagnostics = diag
                                _diagnosticsRevision &+= 1
                            }
                            lastDiagnosticsMaintenanceUptime = nowUptime
                        }
                    }
                }
            } else {
                let state = try await link.call("status", worker: instanceID)
                try await settleReconciliation(state)
                lock.withLock { lastHeartbeatMaintenanceUptime = nowUptime }
            }
        } catch {
            lock.withLock {
                let nextFailure = error as? NativeRuntimeFailure ?? .init("tunOutcomeUnknown", String(describing: error))
                if failure != nextFailure {
                    failure = nextFailure
                    _diagnosticsRevision &+= 1
                }
            }
        }
    }

    package func refreshDiagnostics() async {
        if let diag = try? await link.call("diagnostics", worker: instanceID).diagnostics {
            lock.withLock {
                if cachedDiagnostics != diag {
                    cachedDiagnostics = diag
                    _diagnosticsRevision &+= 1
                }
            }
        }
    }

    package var running: Bool { lock.withLock { cached.alive } }
    package var cleanupConfirmed: Bool { lock.withLock { joined } }

    package var diagnostics: String {
        lock.withLock {
            cachedDiagnostics ?? failure?.description ?? "root 核心診斷尚未確認"
        }
    }

    package var diagnosticsRevision: UInt64 { lock.withLock { _diagnosticsRevision } }

    package func receipt() -> NativeProcessReceipt { lock.withLock { cached } }

    package func executionBinding() -> NativeExecutionBinding {
        lock.withLock {
            cachedBinding ?? .unknown(cached, reason: "root helper execution binding unavailable")
        }
    }

    package func acceptReconciliation(_ result: NativeTUNResponse) throws {
        guard result.session == link.session else {
            throw NativeRuntimeFailure("tunSessionMismatch", "回復不屬於原 root session")
        }
        try update(result)
    }

    package func settleReconciliation(_ result: NativeTUNResponse) async throws {
        guard result.session == link.session else {
            throw NativeRuntimeFailure("tunSessionMismatch", "回復不屬於原 root session")
        }
        try update(result)
    }

    package static func canAcceptVerifiedCleanTeardown(workerInstanceID: UUID, response: NativeTUNResponse) -> Bool {
        guard response.joined, response.health?.leaseActive != true else {
            return false
        }
        if let reported = response.worker {
            return reported.instanceID == workerInstanceID
        }
        return response.journalPhase == nil
    }

    /// Settles this worker when an authenticated root helper (possibly across a reconnected
    /// XPC session after helper restart or client reconnect) has deterministically confirmed
    /// full teardown (`joined == true`, `leaseActive != true`) for either this exact worker
    /// instance or a clean idle helper with no remaining journal/worker.
    package func acceptVerifiedCleanTeardown(from result: NativeTUNResponse) throws {
        guard Self.canAcceptVerifiedCleanTeardown(workerInstanceID: instanceID, response: result) else {
            throw NativeRuntimeFailure("tunRecoveryRequired", "helper 尚未完成確定性復原與回收")
        }
        try update(result)
    }

    package func stop() async -> NativeProcessReceipt {
        if cleanupConfirmed { return receipt() }
        do {
            let result = try await link.call("stop", worker: instanceID, timeout: 20)
            try update(result)
        } catch {
            lock.withLock {
                failure = error as? NativeRuntimeFailure ?? .init("tunRecoveryRequired", String(describing: error))
            }
        }
        return receipt()
    }

    package func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket] {
        try await link.call("listeners", worker: instanceID).sockets?.map { try NativeTUNWire.socket($0) } ?? []
    }

    package func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws {
        _ = try await link.call("verifyListener", worker: instanceID) { $0.sockets = [NativeTUNWire.socket(listener)] }
    }

    package func acceptedAPIPeer(listener: NativeOwnedTCPSocket, localHost: String, localPort: UInt16, remoteHost: String) async throws -> NativeOwnedTCPSocket {
        let result = try await link.call("acceptedPeer", worker: instanceID) { r in
            r.sockets = [NativeTUNWire.socket(listener)]
            r.localHost = localHost
            r.localPort = localPort
            r.remoteHost = remoteHost
        }
        guard let socket = result.sockets?.first else {
            throw NativeRuntimeFailure("tunSocketIdentity", "helper 未確認 accepted peer")
        }
        return try NativeTUNWire.socket(socket)
    }

    package func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws {
        _ = try await link.call("verifyPeer", worker: instanceID) {
            $0.sockets = [NativeTUNWire.socket(listener), NativeTUNWire.socket(peer)]
        }
    }

    package func apiOwnershipProofs() async throws -> [NativeAPIConnectionProof] {
        try await link.call("proofs", worker: instanceID).proofs ?? []
    }
}
