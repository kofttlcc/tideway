import Foundation

/// Coordinates authenticated Clash/Sing-box API WebSocket & REST observation
/// and outbound/mode mutations strictly bound to the active verified worker.
package actor ClashAPIObserver {
    private struct SpecializedOutcome {
        let connectionID: UUID
        let sessionID: UUID
        let channel: UUID
        var receipt: NativeSpecializedReceipt
    }

    private struct SpecializedSend {
        let connectionID: UUID
        let sessionID: UUID
        let channel: UUID
        let digest: String
        var reply: NativeAPIReply
    }

    private var apiHubs: [UUID: NativeAPIHub] = [:]
    private var apiMutations: [UUID: (String, NativeAPIReply)] = [:]
    private var apiMutationBusy: Set<UUID> = []
    private var observationClosing = false
    private var apiOpening: [UUID: UUID] = [:]
    private var retiredAPIWorkers: Set<UUID> = []
    private var specializedOutcomes: [UUID: SpecializedOutcome] = [:]
    private var specializedSends: [UUID: SpecializedSend] = [:]
    private var lastListenerVerifiedAt: [UUID: (workerID: UUID, listenerID: String, at: ContinuousClock.Instant)] = [:]

    package init() {}

    package var isIdle: Bool {
        apiHubs.isEmpty && apiOpening.isEmpty && apiMutationBusy.isEmpty && !observationClosing
    }

    package func markWorkerRetired(_ workerID: UUID) {
        retiredAPIWorkers.insert(workerID)
        lastListenerVerifiedAt = lastListenerVerifiedAt.filter { $0.value.workerID != workerID }
    }

    package func setClosing(_ closing: Bool) {
        observationClosing = closing
    }

    package func closeAll() async {
        apiOpening.removeAll()
        let hubs = Array(apiHubs.values)
        apiHubs.removeAll()
        for hub in hubs {
            await retireObservation(hub)
        }
    }

    package func disconnected(_ connectionID: UUID) async {
        apiOpening[connectionID] = nil
        if let hub = apiHubs.removeValue(forKey: connectionID) {
            await retireObservation(hub)
        }
    }

    package struct RuntimeContext: Sendable {
        package let connectionID: UUID
        package let authenticatedSession: UUID?
        package let effectiveSnapshotID: UUID?
        package let effectiveRevision: NativeRuntimeRevision?
        package let effectiveDigest: String?
        package let effectiveBytes: Data?
        package let worker: (any NativeWorker)?
        package let manifest: NativeRuntimeManifest
        package let compositions: NativeCompatibleRegistry?
        package let blocked: Bool
    }

    package func observe(_ request: NativeAPIRequest, context: RuntimeContext) async -> NativeAPIReply {
        var result = NativeAPIReply(sessionID: request.sessionID, id: request.id)
        do {
            guard context.authenticatedSession == request.sessionID else {
                throw NativeRuntimeFailure("sessionMismatch", "觀察連線尚未認證")
            }
            if request.command == "close" {
                if request.channel == nil || request.channel == apiHubs[context.connectionID]?.id {
                    apiOpening[context.connectionID] = nil
                    if let hub = apiHubs.removeValue(forKey: context.connectionID) {
                        await retireObservation(hub)
                    }
                }
                result.complete = true
                return result
            }
            if request.command == "outcome" {
                return try handleOutcome(request, context: context)
            }
            if request.command == "specializedQuery" {
                return try await handleSpecializedQuery(request, context: context)
            }

            let binding = try activeBinding(context: context)
            result.binding = binding
            if request.command == "discover" {
                if let tunWorker = context.worker as? NativeTUNWorker {
                    await tunWorker.refreshDiagnostics()
                }
                result.stdout = context.worker?.diagnostics ?? ""
                result.diagnosticsRevision = context.worker?.diagnosticsRevision
            } else if request.command == "poll" {
                let currentRev = context.worker?.diagnosticsRevision ?? 0
                result.diagnosticsRevision = currentRev
                if request.lastDiagnosticsRevision == nil || currentRev == 0 || request.lastDiagnosticsRevision != currentRev {
                    result.stdout = context.worker?.diagnostics ?? ""
                } else {
                    result.stdout = nil
                }
            }
            guard let bytes = context.effectiveBytes, let worker = context.worker else {
                throw NativeRuntimeFailure("staleBinding", "有效快照已釋放")
            }

            if request.command == "discover" {
                return try await handleDiscover(request, bytes: bytes, worker: worker, binding: binding)
            }
            if request.command == "open" {
                return try await handleOpen(request, bytes: bytes, worker: worker, binding: binding, context: context)
            }

            guard request.binding == binding,
                  let hub = apiHubs[context.connectionID],
                  hub.binding == binding,
                  request.channel == hub.id else {
                throw NativeRuntimeFailure("staleBinding", "觀察通道不屬於目前 worker")
            }
            result.channel = hub.id
            if request.command == "poll" {
                let listenerID = hub.endpoint.listener?.identity ?? ""
                let nowInstant = ContinuousClock.now
                if let cached = lastListenerVerifiedAt[hub.id],
                   cached.workerID == binding.workerID,
                   cached.listenerID == listenerID,
                   nowInstant - cached.at < .seconds(5) {
                    // Skip redundant 5 Hz verifyListener XPC roundtrip within 5s window while worker remains live.
                } else {
                    try await hub.endpoint.verify()
                    lastListenerVerifiedAt[hub.id] = (workerID: binding.workerID, listenerID: listenerID, at: ContinuousClock.now)
                }
            } else if request.command == "mutate" || request.command.hasPrefix("specialized") {
                try await hub.endpoint.verify()
                lastListenerVerifiedAt[hub.id] = (
                    workerID: binding.workerID,
                    listenerID: hub.endpoint.listener?.identity ?? "",
                    at: ContinuousClock.now
                )
            }

            switch request.command {
            case "specializedCertificate":
                result.data = try await hub.takeCertificate(request)
                result.complete = true
            case "specializedSend":
                return try await handleSpecializedSend(request, hub: hub, context: context, baseReply: result)
            case "specializedStart", "specializedCancel":
                if request.command == "specializedStart" {
                    if let old = specializedOutcomes[request.id],
                       old.channel != hub.id || old.receipt.binding != binding {
                        throw NativeRuntimeFailure("operationRetired", "原 operation 屬於退役通道；只可查詢原收據，不會再次執行")
                    }
                    guard specializedOutcomes.count < 4096 || specializedOutcomes[request.id] != nil else {
                        throw NativeRuntimeFailure("resourceUnavailable", "原工作收據預算已滿；未開始新操作")
                    }
                }
                result.specialized = try await hub.specializedCall(request)
                result.complete = true
                if let receipt = result.specialized {
                    specializedOutcomes[receipt.operationID] = SpecializedOutcome(
                        connectionID: context.connectionID,
                        sessionID: request.sessionID,
                        channel: hub.id,
                        receipt: receipt
                    )
                }
            case "poll":
                let value = await hub.poll()
                result.events = value.0
                result.activeStreams = value.1
                result.retainedBytes = value.2
            case "page":
                guard let id = request.eventID, let offset = request.offset else {
                    throw NativeRuntimeFailure("eventIdentity", "缺少原生訊息分頁身分")
                }
                let value = try await hub.page(id, offset: offset)
                result.data = value.0
                result.nextOffset = value.1
                result.complete = value.2
            case "ack":
                guard let id = request.eventID else {
                    throw NativeRuntimeFailure("eventIdentity", "缺少原生訊息身分")
                }
                await hub.acknowledge(id)
            case "mutate":
                result = try await handleMutate(request, hub: hub, binding: binding, context: context, initial: result)
            case "setStreamProfile":
                let targetProfile = request.streamProfile ?? .full
                await hub.setStreamProfile(targetProfile)
                result.activeStreams = await hub.activeStreamCount()
                result.complete = true
            default:
                throw NativeRuntimeFailure("methodUnsupported", "觀察請求不支援")
            }
            guard !context.blocked,
                  let liveWorker = context.worker, liveWorker.running,
                  apiHubs[context.connectionID] === hub else {
                throw NativeRuntimeFailure("staleBinding", "舊 worker 回應已作廢")
            }
        } catch {
            let failure = error as? NativeRuntimeFailure ?? NativeRuntimeFailure("apiUnavailable", "觀察通道無法使用")
            result.code = failure.code
            result.message = failure.message
            if ["staleBinding", "noEffectiveWorker", "workerExited"].contains(failure.code),
               let hub = apiHubs[context.connectionID],
               request.channel == hub.id || failure.code == "noEffectiveWorker" {
                apiHubs[context.connectionID] = nil
                await retireObservation(hub)
            }
        }
        return result
    }

    private func activeBinding(context: RuntimeContext) throws -> NativeAPIBinding {
        guard !context.blocked, !observationClosing,
              let snapshotID = context.effectiveSnapshotID,
              let revision = context.effectiveRevision,
              let digest = context.effectiveDigest,
              let worker = context.worker, worker.running else {
            throw NativeRuntimeFailure("noEffectiveWorker", "核心尚未執行或正在切換，觀察資料未知")
        }
        return NativeAPIBinding(snapshotID: snapshotID, workerID: worker.instanceID, revision: revision, sourceDigest: digest)
    }

    private func handleOutcome(_ request: NativeAPIRequest, context: RuntimeContext) throws -> NativeAPIReply {
        guard let id = request.originalID,
              let (_, original) = apiMutations[id],
              original.binding == request.binding else {
            throw NativeRuntimeFailure("outcomeUnknown", "找不到此 binding 的原控制結果，禁止盲目重送")
        }
        var reply = original
        reply.sessionID = request.sessionID
        reply.id = request.id
        reply.originalID = id
        reply.currentBinding = try? activeBinding(context: context)
        reply.originalWorkerRetired = original.binding.map { retiredAPIWorkers.contains($0.workerID) } ?? false
        return reply
    }

    private func handleSpecializedQuery(_ request: NativeAPIRequest, context: RuntimeContext) async throws -> NativeAPIReply {
        guard let id = request.originalID else {
            throw NativeRuntimeFailure("operationIdentity", "缺少原專門工作身分")
        }
        if let sent = specializedSends[id],
           sent.connectionID == context.connectionID,
           sent.sessionID == request.sessionID,
           sent.channel == request.channel,
           sent.reply.binding == request.binding {
            var reply = sent.reply
            reply.id = request.id
            reply.originalID = id
            reply.currentBinding = try? activeBinding(context: context)
            reply.originalWorkerRetired = reply.currentBinding != request.binding
            return reply
        }
        var reply = NativeAPIReply(sessionID: request.sessionID, id: request.id)
        if let hub = apiHubs[context.connectionID],
           hub.binding == request.binding,
           hub.id == request.channel {
            reply.specialized = try await hub.specializedCall(request)
        } else if let old = specializedOutcomes[id],
                  old.connectionID == context.connectionID,
                  old.sessionID == request.sessionID,
                  old.channel == request.channel,
                  old.receipt.binding == request.binding {
            reply.specialized = old.receipt
        } else {
            throw NativeRuntimeFailure("outcomeUnknown", "原工作無可確認收據；禁止向新核心重送")
        }
        reply.binding = request.binding
        reply.channel = request.channel
        reply.currentBinding = try? activeBinding(context: context)
        reply.originalWorkerRetired = reply.currentBinding != request.binding
        reply.complete = true
        return reply
    }

    private func handleDiscover(
        _ request: NativeAPIRequest,
        bytes: Data,
        worker: any NativeWorker,
        binding: NativeAPIBinding
    ) async throws -> NativeAPIReply {
        var result = NativeAPIReply(sessionID: request.sessionID, id: request.id)
        result.binding = binding
        result.stdout = worker.diagnostics
        let configurations = try NativeAPIEndpoints.configurations(bytes)
        let sockets = try await worker.ownedTCPListeners()
        let start = max(0, request.offset ?? 0)
        if let selected = request.choice {
            guard let configuration = configurations.first(where: { $0.id == selected }) else {
                throw NativeRuntimeFailure("choiceRequired", "原生 API 來源選擇已失效")
            }
            let candidates = configuration.candidates(sockets)
            let digest = NativeWire.digest(try NativeWire.canonical(candidates.map(\.identity)))
            guard request.discoveryDigest == nil || request.discoveryDigest == digest else {
                throw NativeRuntimeFailure("listenerChanged", "listener 清單在分頁期間已變更；請重新觀察")
            }
            let end = min(start + 32, candidates.count)
            guard start <= end else {
                throw NativeRuntimeFailure("pageRange", "listener 分頁位置不符")
            }
            result.listeners = candidates[start..<end].map {
                NativeAPIListenerChoice(
                    id: $0.identity,
                    host: $0.host,
                    port: $0.port,
                    ipv6: $0.ipv6,
                    display: $0.display,
                    connectionHost: $0.connectHost
                )
            }
            result.choices = [configuration.choice(sockets)]
            result.discoveryDigest = digest
            result.nextOffset = end
            result.complete = end == candidates.count
        } else {
            let choices = configurations.map { $0.choice(sockets) }
            let end = min(start + 16, choices.count)
            guard start <= end else {
                throw NativeRuntimeFailure("pageRange", "API 分頁位置不符")
            }
            result.choices = Array(choices[start..<end])
            result.nextOffset = end
            result.complete = end == choices.count
        }
        return result
    }

    private func handleOpen(
        _ request: NativeAPIRequest,
        bytes: Data,
        worker: any NativeWorker,
        binding: NativeAPIBinding,
        context: RuntimeContext
    ) async throws -> NativeAPIReply {
        var result = NativeAPIReply(sessionID: request.sessionID, id: request.id)
        result.binding = binding
        guard request.binding == binding else {
            throw NativeRuntimeFailure("staleBinding", "API 觀察不屬於目前有效快照")
        }
        let configurations = try NativeAPIEndpoints.configurations(bytes)
        let sockets = try await worker.ownedTCPListeners()
        guard let selected = request.choice,
              let configuration = configurations.first(where: { $0.id == selected }) else {
            throw NativeRuntimeFailure(
                configurations.isEmpty ? "apiUnavailable" : "choiceRequired",
                configurations.isEmpty ? "有效配置沒有原生 API；核心日誌與啟停仍可使用" : "請選擇有效配置中的原生 API"
            )
        }
        let candidates = configuration.candidates(sockets)
        let choice = configuration.choice(sockets)
        guard let socket = request.listenerID.flatMap({ id in candidates.first(where: { $0.identity == id }) })
            ?? (request.listenerID == nil && candidates.count == 1 ? candidates[0] : nil) else {
            throw NativeRuntimeFailure(
                candidates.isEmpty ? "listenerUnobserved" : "listenerChoiceRequired",
                "請選擇此自有 worker 實際觀察到的 listener；未向其他程序送出認證"
            )
        }
        var options = request.connectionOptions ?? NativeAPIConnectionOptions()
        if options.serverName.isEmpty {
            options.serverName = configuration.serverName.isEmpty ? socket.connectHost : configuration.serverName
        }
        guard choice.mappingConfirmed == true || options.confirmUncertainMapping else {
            throw NativeRuntimeFailure("listenerMappingRequired", "來源與動態 listener 尚無唯一對應；請明確選擇並確認，不能按 FD 順序推定")
        }
        try NativeAPITLS.validate(options)
        var endpoint = NativeAPIEndpoint(choice: choice, secret: configuration.secret, listener: socket, owner: worker, options: options)
        let actualSHA = worker.receipt().executableSHA256
        if let compositions = context.compositions {
            let digest = context.manifest.manifestDigest
            if let entry = compositions.entries.first(where: {
                $0.manifest.manifestDigest == digest &&
                ($0.manifest.coreSHA256 == actualSHA || $0.manifest.workerSHA256 == actualSHA)
            }) {
                endpoint.expectedCoreVersion = entry.manifest.coreVersion
            } else {
                endpoint.expectedCoreVersion = context.manifest.coreVersion
            }
        } else {
            guard actualSHA == context.manifest.coreSHA256 || actualSHA == context.manifest.workerSHA256 else {
                throw NativeRuntimeFailure("apiOwnershipUnavailable", "API worker 不符目前固定核心")
            }
            endpoint.expectedCoreVersion = context.manifest.coreVersion
        }
        try await endpoint.verify()
        result.selectedListener = endpoint.listenerChoice

        if let hub = apiHubs[context.connectionID],
           hub.binding == binding,
           request.channel == hub.id,
           endpoint.choice.id == hub.endpoint.choice.id,
           endpoint.listener?.identity == hub.endpoint.listener?.identity,
           endpoint.options == hub.endpoint.options {
            result.channel = hub.id
            return result
        }

        apiOpening[context.connectionID] = request.id
        if let old = apiHubs.removeValue(forKey: context.connectionID) {
            await retireObservation(old)
        }
        guard apiOpening[context.connectionID] == request.id,
              context.worker?.running == true else {
            throw NativeRuntimeFailure("staleBinding", "worker／觀察要求／認證在啟動前變更")
        }
        try await endpoint.verify()
        if choice.mappingConfirmed != true {
            try await NativeAPIWire.probe(endpoint)
            guard apiOpening[context.connectionID] == request.id else {
                throw NativeRuntimeFailure("staleBinding", "不含 Bearer 的協定探測期間 worker／通道已變更")
            }
            try await endpoint.verify()
        }
        let hub = NativeAPIHub(binding: binding, endpoint: endpoint)
        apiHubs[context.connectionID] = hub
        await hub.start()
        guard apiOpening[context.connectionID] == request.id, apiHubs[context.connectionID] === hub else {
            throw NativeRuntimeFailure("staleBinding", "觀察啟動已被取消或較新要求取代")
        }
        result.channel = hub.id
        return result
    }

    private func handleSpecializedSend(
        _ request: NativeAPIRequest,
        hub: NativeAPIHub,
        context: RuntimeContext,
        baseReply: NativeAPIReply
    ) async throws -> NativeAPIReply {
        let digest = NativeWire.digest(try NativeWire.canonical(request))
        if let old = specializedSends[request.id] {
            guard old.digest == digest, old.connectionID == context.connectionID else {
                throw NativeRuntimeFailure("operationReuseConflict", "同一訊息身分不能更改內容")
            }
            return old.reply
        }
        guard specializedSends.count < 4096 else {
            throw NativeRuntimeFailure("resourceUnavailable", "專門訊息收據預算已滿；尚未送出")
        }
        var reply = baseReply
        reply.originalID = request.id
        reply.code = "outcomeUnknown"
        reply.message = "原 WebSocket 訊息派送尚未確認；只可回讀原 ID"
        specializedSends[request.id] = SpecializedSend(
            connectionID: context.connectionID,
            sessionID: request.sessionID,
            channel: hub.id,
            digest: digest,
            reply: reply
        )
        do {
            reply.specialized = try await hub.specializedCall(request)
            reply.code = nil
            reply.complete = true
            reply.acknowledged = true
            reply.message = "原 WebSocket 訊息已派送"
        } catch {
            reply.code = "outcomeUnknown"
        }
        specializedSends[request.id]?.reply = reply
        return reply
    }

    private func handleMutate(
        _ request: NativeAPIRequest,
        hub: NativeAPIHub,
        binding: NativeAPIBinding,
        context: RuntimeContext,
        initial: NativeAPIReply
    ) async throws -> NativeAPIReply {
        guard let method = request.method,
              ["ClearLogs", "SetClashMode", "URLTest", "SelectOutbound", "SetGroupExpand", "CloseConnection", "CloseAllConnections"].contains(method),
              let message = request.message else {
            throw NativeRuntimeFailure("methodUnsupported", "此動態操作未開放")
        }
        let fingerprint = NativeWire.digest(try NativeWire.canonical(request))
        if let prior = apiMutations[request.id] {
            guard prior.0 == fingerprint else {
                throw NativeRuntimeFailure("operationReuseConflict", "相同控制身分不能變更內容")
            }
            return prior.1
        }
        guard apiMutations.count < 4096, !apiMutationBusy.contains(context.connectionID) else {
            throw NativeRuntimeFailure("resourceUnavailable", "動態控制忙碌或 operation 預算已滿")
        }
        apiMutationBusy.insert(context.connectionID)
        defer { apiMutationBusy.remove(context.connectionID) }

        var result = initial
        result.code = "outcomeUnknown"
        result.message = "API 操作進行中；禁止盲目重送"
        apiMutations[request.id] = (fingerprint, result)
        do {
            try await hub.mutate(method, message: message)
            guard !context.blocked,
                  context.worker?.running == true,
                  apiHubs[context.connectionID] === hub else {
                throw NativeRuntimeFailure("outcomeUnknown", "ACK 期間 worker／通道已變更，需回讀")
            }
            result.code = nil
            result.message = "native ACK；實際效果待回讀"
            result.complete = true
            result.acknowledged = true
            if method == "SelectOutbound" || method == "SetGroupExpand" {
                try await hub.readback("SubscribeGroups")
            } else if method == "SetClashMode" {
                try await hub.readback("GetClashModeStatus")
            }
        } catch {
            let failure = error as? NativeRuntimeFailure
            result.code = result.acknowledged ? "readbackUnavailable" : failure?.code ?? "outcomeUnknown"
            result.message = failure?.message ?? "原生 API 操作結果未知，請回讀"
        }
        apiMutations[request.id] = (fingerprint, result)
        return result
    }

    private func retireObservation(_ hub: NativeAPIHub) async {
        lastListenerVerifiedAt.removeValue(forKey: hub.id)
        await hub.close()
        for receipt in await hub.specializedReceipts() {
            if var old = specializedOutcomes[receipt.operationID] {
                old.receipt = receipt
                specializedOutcomes[receipt.operationID] = old
            }
            for id in Array(specializedSends.keys) where specializedSends[id]?.reply.specialized?.operationID == receipt.operationID {
                specializedSends[id]?.reply.specialized = receipt
            }
        }
    }
}
