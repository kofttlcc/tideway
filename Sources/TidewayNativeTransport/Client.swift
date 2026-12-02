import Foundation
import Darwin

package final class NativeRuntimeClient: @unchecked Sendable {
    package struct InProcessTransport: @unchecked Sendable {
        package let control: @Sendable (NativeControl) async throws -> NativeRuntimeReceipt
        package let pushRaw: @Sendable (Data) async throws -> NativeRuntimeReceipt
        package let observe: (@Sendable (NativeAPIRequest) async throws -> NativeAPIReply)?
        package let tools: (@Sendable (NativeToolRequest) async throws -> NativeToolReply)?

        package init(
            control: @escaping @Sendable (NativeControl) async throws -> NativeRuntimeReceipt,
            pushRaw: @escaping @Sendable (Data) async throws -> NativeRuntimeReceipt,
            observe: (@Sendable (NativeAPIRequest) async throws -> NativeAPIReply)? = nil,
            tools: (@Sendable (NativeToolRequest) async throws -> NativeToolReply)? = nil
        ) {
            self.control = control
            self.pushRaw = pushRaw
            self.observe = observe
            self.tools = tools
        }
    }

    package let sessionID = UUID()
    private var selectedManifest: NativeRuntimeManifest
    package var manifest: NativeRuntimeManifest { lock.withLock { selectedManifest } }
    package let compositions: NativeCompatibleRegistry?
    package let clientPin: NativeCodePin, agentPin: NativeCodePin
    private let connection: NSXPCConnection?
    private let contents: URL
    private let testingTransport: InProcessTransport?
    private let lock = NSLock()
    private var calls: [UUID: NativeCallCompletion] = [:]
    private var activeUploads: Set<UUID> = []
    private var uploadCancellations: [UUID: NativeRuntimeReceipt] = [:]
    private var invalidated = false
    private var invalidationHandler: (@MainActor @Sendable () -> Void)?
    private var notificationHandler: (@Sendable ([NativeProductNotificationPayload]) -> Void)?

    package var isInvalidated: Bool { lock.withLock { invalidated } }

    package init(contents: URL) throws {
        self.contents = contents
        self.testingTransport = nil
        let baseline = try NativeRuntimeManifest.load(contents: contents)
        selectedManifest = baseline
        compositions = try NativeCompatibleRegistry.load(contents: contents)
        clientPin = try NativeCodePin.inspect(contents.appendingPathComponent("MacOS/TidewayApp"))
        let service = contents.appendingPathComponent("XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent")
        agentPin = try NativeCodePin.inspect(service)

        let xpc = NSXPCConnection(serviceName: baseline.serviceName)
        xpc.remoteObjectInterface = NSXPCInterface(with: NativeDocumentXPC.self)
        xpc.setCodeSigningRequirement(agentPin.requirement)
        connection = xpc
        xpc.invalidationHandler = { [weak self] in
            self?.failed("XPC 連線無效；操作結果需查詢 owner")
        }
        xpc.interruptionHandler = { [weak self] in
            self?.failed("XPC service 中斷；操作結果需 reconcile")
        }
        xpc.resume()
    }

    package init(
        forTestingManifest manifest: NativeRuntimeManifest,
        contents: URL,
        clientPin: NativeCodePin,
        agentPin: NativeCodePin,
        compositions: NativeCompatibleRegistry? = nil,
        transport: InProcessTransport
    ) {
        self.contents = contents
        self.selectedManifest = manifest
        self.compositions = compositions
        self.clientPin = clientPin
        self.agentPin = agentPin
        self.connection = nil
        self.testingTransport = transport
    }

    package func setInvalidationHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
        let already = lock.withLock {
            invalidationHandler = handler
            return invalidated
        }
        if already {
            Task { @MainActor in handler() }
        }
    }

    package func setNotificationHandler(_ handler: (@Sendable ([NativeProductNotificationPayload]) -> Void)?) {
        lock.withLock { notificationHandler = handler }
    }

    private func failed(_ message: String) {
        let (pending, handler) = lock.withLock {
            invalidated = true
            let pending = Array(calls.values)
            calls.removeAll()
            return (pending, invalidationHandler)
        }
        for call in pending {
            call.finish(.failure(NativeRuntimeFailure("outcomeUnknown", message)))
        }
        if let handler {
            Task { @MainActor in handler() }
        }
    }

    package func disconnect() {
        failed("client 明確斷線；不代表 server 工作已取消")
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
    }

    deinit {
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
    }

    // MARK: - Handshake & Composition

    package func hello() async throws -> NativeRuntimeReceipt {
        var request = NativeControl("hello", sessionID: sessionID)
        request.manifestDigest = manifest.manifestDigest
        let receipt = try await control(request)
        let current = compositions?.entries.first(where: { $0.manifest.manifestDigest == receipt.manifestDigest })?.manifest
        guard receipt.successful,
              receipt.stage == "authenticated",
              receipt.manifestDigest == manifest.manifestDigest || current != nil,
              receipt.serviceRequirement == agentPin.requirement,
              receipt.peerRequirement == clientPin.requirement,
              receipt.effectiveUID == geteuid(),
              receipt.peerPID == ProcessInfo.processInfo.processIdentifier else {
            throw NativeRuntimeFailure(receipt.code ?? "identityMismatch", receipt.message ?? "authenticated hello 身分不符")
        }
        if let current {
            lock.withLock { selectedManifest = current }
        }
        return receipt
    }

    package func selectComposition(_ entry: NativeCompatibleComposition, operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        guard compositions?.entries.contains(where: { $0.digest == entry.digest }) == true else {
            throw NativeRuntimeFailure("compositionChanged", "組合預覽不屬於本 App")
        }
        try clientPin.revalidate()
        try agentPin.revalidate()
        var request = NativeControl("selectComposition", sessionID: sessionID, operationID: operationID)
        request.manifestDigest = entry.manifest.manifestDigest
        let receipt = try await control(request)
        guard receipt.successful,
              receipt.stage == "compositionSelected",
              receipt.manifestDigest == entry.manifest.manifestDigest,
              receipt.childrenJoined else {
            throw NativeRuntimeFailure(receipt.code ?? "compositionUnknown", receipt.message ?? "選用結果未確認；請回讀 owner")
        }
        lock.withLock { selectedManifest = entry.manifest }
        return receipt
    }

    package func reconcileComposition(_ receipt: NativeRuntimeReceipt) throws -> NativeCompatibleComposition? {
        guard receipt.peerRequirement == clientPin.requirement,
              receipt.serviceRequirement == agentPin.requirement,
              let digest = receipt.manifestDigest else {
            throw NativeRuntimeFailure("compositionPairing", "選用回讀的 App／agent 配對不符")
        }
        guard let compositions else {
            guard digest == manifest.manifestDigest else {
                throw NativeRuntimeFailure("compositionUnknown", "核心 manifest 未知")
            }
            return nil
        }
        guard let entry = compositions.entries.first(where: { $0.manifest.manifestDigest == digest }) else {
            throw NativeRuntimeFailure("compositionUnknown", "owner 選用 manifest 不屬於此 App")
        }
        lock.withLock { selectedManifest = entry.manifest }
        return entry
    }

    // MARK: - Core Control & Snapshot Transfer

    package func control(
        _ request: NativeControl,
        timeout: TimeInterval = 120,
        cancelOnTaskCancellation: Bool = false
    ) async throws -> NativeRuntimeReceipt {
        guard request.sessionID == sessionID else {
            throw NativeRuntimeFailure("sessionMismatch", "client session 不符")
        }
        if let testingTransport {
            guard !isInvalidated else {
                throw NativeRuntimeFailure("outcomeUnknown", "連線已失效；不得盲目重送套用")
            }
            if cancelOnTaskCancellation { try Task.checkCancellation() }
            let reply = try await testingTransport.control(request)
            guard reply.major == NativeWire.major,
                  reply.sessionID == sessionID,
                  reply.operationID == request.operationID else {
                throw NativeRuntimeFailure("operationIdentity", "native 回條版本／session／operation 不符")
            }
            if let notes = reply.notifications, !notes.isEmpty,
               let handler = lock.withLock({ notificationHandler }) {
                handler(notes)
            }
            return reply
        }
        let data = try NativeWire.encode(request)
        return try await call(
            operationID: request.operationID,
            timeout: timeout,
            cancelOnTaskCancellation: cancelOnTaskCancellation
        ) { remote, reply in
            remote.control(data, reply: reply)
        }
    }

    package func push(_ frame: NativeChunkFrame) async throws -> NativeRuntimeReceipt {
        let data = try frame.encoded()
        return try await pushRaw(data, operationID: frame.operationID)
    }

    package func pushRaw(_ bytes: Data, operationID: UUID) async throws -> NativeRuntimeReceipt {
        if let testingTransport {
            guard !isInvalidated else {
                throw NativeRuntimeFailure("outcomeUnknown", "連線已失效；不得盲目重送套用")
            }
            let reply = try await testingTransport.pushRaw(bytes)
            guard reply.major == NativeWire.major,
                  reply.sessionID == sessionID,
                  reply.operationID == operationID else {
                throw NativeRuntimeFailure("operationIdentity", "native 回條版本／session／operation 不符")
            }
            if let notes = reply.notifications, !notes.isEmpty,
               let handler = lock.withLock({ notificationHandler }) {
                handler(notes)
            }
            return reply
        }
        return try await call(operationID: operationID, timeout: 30) { remote, reply in
            remote.pushChunk(bytes, reply: reply)
        }
    }

    private func call(
        operationID: UUID,
        timeout: TimeInterval,
        cancelOnTaskCancellation: Bool = false,
        invoke: @escaping @Sendable (any NativeDocumentXPC, @escaping @Sendable (Data) -> Void) -> Void
    ) async throws -> NativeRuntimeReceipt {
        if cancelOnTaskCancellation {
            try Task.checkCancellation()
        }
        guard let connection else {
            throw NativeRuntimeFailure("unavailable", "native XPC interface")
        }
        let callID = UUID()
        let receipt = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NativeRuntimeReceipt, any Error>) in
                let completion = NativeCallCompletion(continuation)
                let admitted = lock.withLock {
                    if invalidated { return false }
                    if cancelOnTaskCancellation && Task.isCancelled { return false }
                    calls[callID] = completion
                    return true
                }
                guard admitted else {
                    if cancelOnTaskCancellation && Task.isCancelled {
                        completion.finish(.failure(CancellationError()))
                    } else {
                        completion.finish(.failure(NativeRuntimeFailure("outcomeUnknown", "連線已失效；不得盲目重送套用")))
                    }
                    return
                }
                guard let remote = connection.remoteObjectProxyWithErrorHandler({ error in
                    completion.finish(.failure(NativeRuntimeFailure("outcomeUnknown", "XPC 操作未確認：" + error.localizedDescription)))
                }) as? NativeDocumentXPC else {
                    completion.finish(.failure(NativeRuntimeFailure("unavailable", "native XPC interface")))
                    return
                }
                invoke(remote) { [weak self] data in
                    do {
                        let reply = try NativeWire.decode(NativeRuntimeReceipt.self, data)
                        guard reply.major == NativeWire.major,
                              reply.sessionID == self?.sessionID,
                              reply.operationID == operationID else {
                            throw NativeRuntimeFailure("operationIdentity", "native 回條版本／session／operation 不符")
                        }
                        completion.finish(.success(reply))
                    } catch {
                        completion.finish(.failure(error))
                    }
                    _ = self?.lock.withLock { self?.calls.removeValue(forKey: callID) }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    completion.finish(.failure(NativeRuntimeFailure("outcomeUnknown", "client 逾時；未確認 server 取消，請查詢 operation")))
                    _ = self?.lock.withLock { self?.calls.removeValue(forKey: callID) }
                }
            }
        } onCancel: { [weak self] in
            guard cancelOnTaskCancellation, let self else { return }
            let pending = self.lock.withLock { self.calls.removeValue(forKey: callID) }
            pending?.finish(.failure(CancellationError()))
        }
        if let notes = receipt.notifications, !notes.isEmpty,
           let handler = lock.withLock({ notificationHandler }) {
            handler(notes)
        }
        return receipt
    }

    package func sendSnapshot(
        _ bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        operationID: UUID = UUID()
    ) async throws -> NativeRuntimeReceipt {
        try descriptor.verifyRepresentation()
        guard UInt64(bytes.count) == descriptor.byteCount,
              NativeWire.digest(bytes) == descriptor.coreDigest else {
            throw NativeRuntimeFailure("snapshotIdentity", "client 配置 bytes 不符")
        }
        let root = operationID
        let transfer = UUID()
        let operation = UUID()

        lock.withLock { _ = activeUploads.insert(root) }
        defer {
            lock.withLock {
                activeUploads.remove(root)
                uploadCancellations[root] = nil
            }
        }

        func cancelled() async throws -> NativeRuntimeReceipt? {
            if let confirmed = lock.withLock({ uploadCancellations[root] }) { return confirmed }
            if Task.isCancelled { return try await cancelOperation(root) }
            return nil
        }

        func failedUpload(_ failure: NativeRuntimeReceipt) async throws -> NativeRuntimeReceipt {
            let cleanup = try await cancelOperation(root)
            guard cleanup.childrenJoined else {
                throw NativeRuntimeFailure("outcomeUnknown", "失敗上傳的釋放尚未確認")
            }
            var result = failure
            result.ownedBytes = cleanup.ownedBytes
            result.childrenJoined = true
            return result
        }

        var group = NativeControl("beginUpload", sessionID: sessionID, operationID: root)
        group.declaredDigest = descriptor.fingerprint
        let opened = try await control(group)
        guard opened.successful, opened.stage == "uploading" else {
            return opened
        }

        do {
            var begin = NativeControl("begin", sessionID: sessionID, operationID: operation)
            begin.transferID = transfer
            begin.parentOperationID = root
            begin.descriptor = descriptor
            if let result = try await cancelled() { return result }

            if try NativeWire.canonical(begin).count > NativeWire.controlLimit {
                let data = try NativeWire.canonical(descriptor)
                let metaTransfer = UUID()
                let metaOperation = UUID()
                var metadata = NativeControl("beginMetadata", sessionID: sessionID, operationID: metaOperation)
                metadata.transferID = metaTransfer
                metadata.parentOperationID = root
                metadata.declaredLength = UInt64(data.count)
                metadata.declaredDigest = descriptor.fingerprint
                let admitted = try await control(metadata)
                guard admitted.successful else { return try await failedUpload(admitted) }

                var offset = 0
                while offset < data.count {
                    if let result = try await cancelled() { return result }
                    let end = min(data.count, offset + admitted.chunkLimit)
                    let ack = try await push(.init(
                        transferID: metaTransfer,
                        operationID: metaOperation,
                        sessionID: sessionID,
                        offset: UInt64(offset),
                        payload: data.subdata(in: offset..<end)
                    ))
                    guard ack.successful, ack.receivedOffset == UInt64(end) else {
                        return try await failedUpload(ack)
                    }
                    offset = end
                }
                if let result = try await cancelled() { return result }

                var sealMetadata = NativeControl("sealMetadata", sessionID: sessionID)
                sealMetadata.transferID = metaTransfer
                sealMetadata.parentOperationID = root
                let sealed = try await control(sealMetadata)
                guard sealed.successful,
                      sealed.descriptorFingerprint == descriptor.fingerprint,
                      let metadataID = sealed.metadataID else {
                    return try await failedUpload(sealed)
                }
                begin.descriptor = nil
                begin.metadataID = metadataID
            }

            if let result = try await cancelled() { return result }
            let admission = try await control(begin)
            guard admission.successful else { return try await failedUpload(admission) }

            var offset = 0
            while offset < bytes.count {
                if let result = try await cancelled() { return result }
                let end = min(bytes.count, offset + admission.chunkLimit)
                let ack = try await push(.init(
                    transferID: transfer,
                    operationID: operation,
                    sessionID: sessionID,
                    offset: UInt64(offset),
                    payload: bytes.subdata(in: offset..<end)
                ))
                guard ack.successful, ack.receivedOffset == UInt64(end), ack.window == 1 else {
                    return try await failedUpload(ack)
                }
                offset = end
            }

            if let result = try await cancelled() { return result }
            var seal = NativeControl("seal", sessionID: sessionID)
            seal.transferID = transfer
            seal.parentOperationID = root
            let sealed = try await control(seal)
            return sealed.successful ? sealed : try await failedUpload(sealed)
        } catch {
            if !isInvalidated { _ = try? await cancelOperation(root) }
            throw error
        }
    }

    package func cancelOperation(_ operation: UUID) async throws -> NativeRuntimeReceipt {
        var cancel = NativeControl("cancel", sessionID: sessionID)
        cancel.targetOperationID = operation
        let result = try await control(cancel)
        if result.stage == "cancelledComplete", result.cancellationAccepted, result.childrenJoined {
            lock.withLock {
                if activeUploads.contains(operation) {
                    uploadCancellations[operation] = result
                }
            }
        }
        return result
    }

    // MARK: - Product Convenience Wrappers

    package func checkConfiguration(snapshotID: UUID, expectedRevision: NativeRuntimeRevision? = nil, operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        var request = NativeControl("check", sessionID: sessionID, operationID: operationID)
        request.snapshotID = snapshotID
        request.expectedRevision = expectedRevision
        return try await control(request)
    }

    package func applyConfiguration(snapshotID: UUID, expectedRevision: NativeRuntimeRevision? = nil, tunConfirmation: String? = nil, operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        var request = NativeControl("apply", sessionID: sessionID, operationID: operationID)
        request.snapshotID = snapshotID
        request.expectedRevision = expectedRevision
        request.tunConfirmation = tunConfirmation
        return try await control(request)
    }

    package func stopCore(operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        try await control(NativeControl("stop", sessionID: sessionID, operationID: operationID))
    }

    package func shutdownCore(operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        try await control(NativeControl("shutdown", sessionID: sessionID, operationID: operationID))
    }

    package func tunStatus(operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        try await control(NativeControl("tunStatus", sessionID: sessionID, operationID: operationID))
    }

    package func tunHealth(operationID: UUID = UUID(), forcePFCheck: Bool = false) async throws -> NativeRuntimeReceipt {
        var req = NativeControl("tunHealth", sessionID: sessionID, operationID: operationID)
        req.forcePFCheck = forcePFCheck ? true : nil
        return try await control(req, timeout: 10)
    }

    package func tunRepair(operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        try await control(NativeControl("tunRepair", sessionID: sessionID, operationID: operationID), timeout: 30)
    }

    package func notifyWake(operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        try await control(NativeControl("wakeNotify", sessionID: sessionID, operationID: operationID), timeout: 10)
    }

    package func fetchNotifications(operationID: UUID = UUID()) async throws -> [NativeProductNotificationPayload] {
        let receipt = try await control(NativeControl("notifications", sessionID: sessionID, operationID: operationID))
        return receipt.notifications ?? []
    }

    package func script(_ request: NativeScriptRequest, operationID: UUID = UUID()) async throws -> NativeRuntimeReceipt {
        var controlRequest = NativeControl("scripts", sessionID: sessionID, operationID: operationID)
        controlRequest.script = request
        return try await control(controlRequest)
    }

    package func testOutbounds(
        tags: [String],
        testURL: String,
        timeoutMs: Int,
        operationID: UUID = UUID()
    ) async throws -> [NativeNodeConnectivityResult] {
        var request = NativeControl("testOutbounds", sessionID: sessionID, operationID: operationID)
        request.connectivityRequest = NativeNodeConnectivityRequest(
            tags: tags,
            testURL: testURL,
            timeoutMs: timeoutMs
        )
        let estimatedSeconds = Int(ceil(Double(max(1000, timeoutMs)) / 1000.0 * ceil(Double(max(1, tags.count)) / 6.0))) + 20
        let timeout = TimeInterval(min(135, max(30, estimatedSeconds)))
        let receipt = try await control(request, timeout: timeout)
        guard receipt.successful else {
            throw NativeRuntimeFailure(receipt.code ?? "connectivityTestFailed", receipt.message ?? "節點連通性測試失敗")
        }
        return receipt.connectivityResults ?? []
    }

    // MARK: - Clash Observation & Diagnostics Tools

    package func observe(_ request: NativeAPIRequest) async throws -> NativeAPIReply {
        guard request.sessionID == sessionID, !isInvalidated else {
            throw NativeRuntimeFailure("apiDisconnected", "觀察 XPC 連線已失效")
        }
        if let testingTransport {
            guard let observe = testingTransport.observe else {
                throw NativeRuntimeFailure("apiDisconnected", "觀察 XPC 連線不可用")
            }
            return try await observe(request)
        }
        guard let connection else {
            throw NativeRuntimeFailure("apiDisconnected", "觀察 XPC 連線不可用")
        }
        let data = try NativeWire.encode(request)
        return try await withCheckedThrowingContinuation { continuation in
            let gate = NativeAPICompletion(continuation)
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in
                gate.finish(.failure(NativeRuntimeFailure("outcomeUnknown", "觀察 XPC 操作未確認")))
            }) as? NativeDocumentXPC else {
                gate.finish(.failure(NativeRuntimeFailure("apiDisconnected", "觀察 XPC 連線不可用")))
                return
            }
            remote.observe(data) { bytes in
                do {
                    let value = try NativeWire.decode(NativeAPIReply.self, bytes)
                    guard value.sessionID == request.sessionID, value.id == request.id else {
                        throw NativeRuntimeFailure("operationIdentity", "觀察回條身分不符")
                    }
                    gate.finish(.success(value))
                } catch {
                    gate.finish(.failure(error))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                gate.finish(.failure(NativeRuntimeFailure("outcomeUnknown", "觀察請求逾時；控制操作禁止盲目重送")))
            }
        }
    }

    package func tools(_ request: NativeToolRequest) async throws -> NativeToolReply {
        guard request.sessionID == sessionID, !isInvalidated else {
            throw NativeRuntimeFailure("toolOutcomeUnknown", "工具連線已失效；請回讀原 job，不盲目重送。")
        }
        if request.command == "begin", let invocation = request.invocation, try NativeWire.canonical(request).count > NativeWire.controlLimit {
            let bytes = try NativeWire.canonical(invocation)
            guard bytes.count <= NativeToolLimits.metadata else {
                throw NativeRuntimeFailure("toolRequestNotSent", "入場 metadata 超過界線；確定尚未送出")
            }
            var minimal = NativeToolInvocation(kind: invocation.kind, directory: invocation.directory)
            minimal.jobID = invocation.jobID
            var begin = request
            begin.id = UUID()
            begin.command = "beginMetadata"
            begin.invocation = minimal
            begin.invocationBytes = bytes.count
            let admitted = try await tools(begin)
            guard admitted.successful else { return admitted.withID(request.id) }
            do {
                var offset = 0
                while offset < bytes.count {
                    let end = min(bytes.count, offset + NativeToolLimits.page)
                    var page = NativeToolRequest("invocationPage", sessionID: sessionID)
                    page.generation = request.generation
                    page.jobID = invocation.jobID
                    page.invocationDigest = invocation.fingerprint
                    page.offset = offset
                    page.data = bytes.subdata(in: offset..<end)
                    let ack = try await tools(page)
                    guard ack.successful, ack.nextOffset == end else {
                        throw NativeRuntimeFailure(ack.code ?? "toolInputIdentity", ack.message ?? "入場 metadata ACK 不符")
                    }
                    offset = end
                }
                var commit = request
                commit.command = "commitBegin"
                commit.invocation = nil
                return try await tools(commit)
            } catch {
                if (error as? NativeRuntimeFailure)?.code == "toolOutcomeUnknown" { throw error }
                throw NativeRuntimeFailure("toolAdmissionIncomplete", "入場 metadata 已接受但未完整確認；取消原 job，不重送執行。")
            }
        }

        let data: Data
        do {
            data = try NativeWire.encode(request)
        } catch {
            throw NativeRuntimeFailure("toolRequestNotSent", "工具請求在送出前編碼失敗；owner 未收到此請求。")
        }

        var reply: NativeToolReply = try await withCheckedThrowingContinuation { continuation in
            let gate = NativeToolCompletion(continuation)
            if let testingTransport {
                guard let toolsHandler = testingTransport.tools else {
                    gate.finish(.failure(NativeRuntimeFailure("toolOutcomeUnknown", "工具 XPC 不可用")))
                    return
                }
                Task {
                    do {
                        gate.finish(.success(try await toolsHandler(request)))
                    } catch {
                        gate.finish(.failure(error))
                    }
                }
                return
            }
            guard let remote = connection?.remoteObjectProxyWithErrorHandler({ _ in
                gate.finish(.failure(NativeRuntimeFailure("toolOutcomeUnknown", "工具 XPC 未確認；請回讀原 job。")))
            }) as? NativeDocumentXPC else {
                gate.finish(.failure(NativeRuntimeFailure("toolOutcomeUnknown", "工具 XPC 不可用")))
                return
            }
            remote.tools(data) { bytes in
                do {
                    let value = try NativeWire.decode(NativeToolReply.self, bytes)
                    guard value.sessionID == request.sessionID,
                          value.id == request.id,
                          request.jobID == nil || value.jobID == request.jobID else {
                        throw NativeRuntimeFailure("toolIdentity", "工具回條身分不符")
                    }
                    gate.finish(.success(value))
                } catch {
                    gate.finish(.failure(NativeRuntimeFailure("toolOutcomeUnknown", "已送出的工具回覆無法核對，回讀原 job，不重送執行。")))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                gate.finish(.failure(NativeRuntimeFailure("toolOutcomeUnknown", "工具傳輸逾時；取消與結果均須回讀確認，不重送執行。")))
            }
        }

        if let count = reply.metadataBytes, let digest = reply.metadataSHA256 {
            guard count >= 0, count <= NativeToolLimits.metadata, let jobID = reply.jobID else {
                throw NativeRuntimeFailure("toolIdentity", "工具 metadata 身分／界線不符")
            }
            var bytes = Data()
            repeat {
                var page = NativeToolRequest("metadata", sessionID: sessionID)
                page.jobID = jobID
                page.invocationDigest = request.invocationDigest
                page.metadataDigest = digest
                page.offset = bytes.count
                let chunk = try await tools(page)
                guard chunk.successful else {
                    throw NativeRuntimeFailure(chunk.code ?? "toolMetadataUnavailable", chunk.message ?? "工具 metadata 不可用")
                }
                guard chunk.offset == bytes.count,
                      let data = chunk.data,
                      data.count <= NativeToolLimits.page,
                      chunk.nextOffset == bytes.count + data.count,
                      chunk.nextOffset <= count,
                      !data.isEmpty || chunk.complete else {
                    throw NativeRuntimeFailure("toolIdentity", "工具 metadata 分頁缺少 bytes 或 offset 不符")
                }
                bytes.append(data)
                if chunk.complete { break }
            } while true

            guard bytes.count == count, NativeWire.digest(bytes) == digest else {
                throw NativeRuntimeFailure("toolIdentity", "完整 metadata 長度／SHA 不符")
            }
            let result = try JSONDecoder().decode(NativeToolResult.self, from: bytes)
            guard result.jobID == jobID, result.invocationDigest == request.invocationDigest else {
                throw NativeRuntimeFailure("toolIdentity", "完整 metadata 與來源身分不符")
            }
            reply.result = result
        }
        return reply
    }
}

private final class NativeCallCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<NativeRuntimeReceipt, any Error>?
    init(_ continuation: CheckedContinuation<NativeRuntimeReceipt, any Error>) { self.continuation = continuation }
    func finish(_ result: Result<NativeRuntimeReceipt, any Error>) {
        let continuation = lock.withLock {
            let value = self.continuation
            self.continuation = nil
            return value
        }
        continuation?.resume(with: result)
    }
}

private final class NativeAPICompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<NativeAPIReply, Error>?
    init(_ continuation: CheckedContinuation<NativeAPIReply, Error>) { self.continuation = continuation }
    func finish(_ result: Result<NativeAPIReply, Error>) {
        let value = lock.withLock {
            let result = continuation
            continuation = nil
            return result
        }
        value?.resume(with: result)
    }
}
