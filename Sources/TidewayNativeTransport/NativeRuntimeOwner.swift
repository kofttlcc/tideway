import Foundation
import Darwin
import OSLog
import TidewayNativeDocument
import TidewayCore

package struct NativeConnectionIdentity: Sendable {
    package let id: UUID, peerPID: Int32, effectiveUID: UInt32
    package let peerRequirement: String, serviceRequirement: String
    package let appSHA: String?, agentSHA: String?

    package init(
        id: UUID,
        peerPID: Int32,
        effectiveUID: UInt32,
        peerRequirement: String,
        serviceRequirement: String,
        appSHA: String? = nil,
        agentSHA: String? = nil
    ) {
        self.id = id
        self.peerPID = peerPID
        self.effectiveUID = effectiveUID
        self.peerRequirement = peerRequirement
        self.serviceRequirement = serviceRequirement
        self.appSHA = appSHA
        self.agentSHA = agentSHA
    }
}

/// Coordinates runtime configuration snapshots, core lifecycle (via
/// CoreLifecycleCoordinator), TUN helper orchestration, Clash API observation,
/// background subscriptions, tools, and ScriptWorker lifecycles.
package actor NativeRuntimeOwner {
    private static let logger = Logger(subsystem: "local.tideway.native.runtime", category: "RuntimeOwner")
    package nonisolated let runtimeOwnerID = UUID()

    package private(set) var manifest: NativeRuntimeManifest
    package private(set) var corePin: NativeCodePin

    private let compositions: NativeCompatibleRegistry?
    private let compositionContents: URL?
    private let budget: UInt64

    private let coreCoordinator = CoreLifecycleCoordinator()
    private let apiObserver = ClashAPIObserver()
    private let tunOrchestrator: TUNOrchestratorClient
    private let signposter = OSSignposter(subsystem: "local.tideway.native.runtime", category: "RuntimeHotReload")

    private var toolOwner: NativeToolOwner?
    private var scriptOwner: NativeScriptOwner?
    private var scriptRoot: NativeDirectoryPin?
    private var scriptsRetiring = false
    private var scriptInitialization: UUID?
    private struct LifecyclePreparation {
        let connectionID: UUID, sessionID: UUID, root: NativeDirectoryPin
        var pages: NativeScriptLifecyclePreparation
    }
    private var lifecyclePreparation: LifecyclePreparation?
    private var lifecycleTransition: UUID?
    private var lifecycleTransitionToken: UUID?
    private var scriptMutationsInFlight = 0

    private var compositionBusy = false
    private var workerPin: NativeCodePin?
    private var outputObservations: [String: NativeCoreOutputObservation] = [:]
    private var sessions: [UUID: UUID] = [:]
    private var disconnectedConnections: Set<UUID> = []
    private var disconnectedConnectionOrder: [UUID] = []

    private struct Transfer {
        let connectionID: UUID, sessionID: UUID, operationID: UUID, fingerprint: String
        let descriptor: NativeSnapshotDescriptor?, declaredLength: UInt64, declaredDigest: String
        var parentOperationID: UUID?, deadline = DispatchTime.now().uptimeNanoseconds + 60_000_000_000
        var bytes = Data(), frames: UInt64 = 0
        var chunks: [UInt64: String] = [:]
    }
    private struct Lease {
        let descriptor: NativeSnapshotDescriptor, bytes: Data, transferID: UUID, operationID: UUID, sessionID: UUID
    }
    private struct MetadataLease {
        let connectionID: UUID, sessionID: UUID, operationID: UUID, descriptor: NativeSnapshotDescriptor
    }
    private struct Upload {
        let connectionID: UUID, sessionID: UUID, descriptorFingerprint: String
        var deadline: UInt64
        let idleNanoseconds: UInt64
    }

    private var uploads: [UUID: Upload] = [:]
    private var transfers: [UUID: Transfer] = [:]
    private var leases: [UUID: Lease] = [:]
    private var metadata: [UUID: MetadataLease] = [:]
    private var latest: [UUID: NativeRuntimeRevision] = [:]
    private var receipts: [UUID: NativeRuntimeReceipt] = [:]
    private var fingerprints: [UUID: String] = [:]
    private var order: [UUID] = []
    private var receiptSizes: [UUID: UInt64] = [:]
    private var retainedReceiptBytes: UInt64 = 0

    private var checked: Set<UUID> = []
    private var cancellations: [UUID: NativeRuntimeCancellation] = [:]
    private var checkingLeases: Set<UUID> = []
    private var applyingLeases: Set<UUID> = []
    private var retiredLeases: Set<UUID> = []

    private var coreRecoveryBusy = false
    private var worker: (any NativeWorker)?
    private var effective: UUID?
    private var applyBusy = false
    private var closed = false
    private var activity: NSObjectProtocol?

    package init(
        manifest: NativeRuntimeManifest,
        corePin: NativeCodePin,
        byteBudget: UInt64? = nil,
        compositions: NativeCompatibleRegistry? = nil,
        compositionContents: URL? = nil,
        tunTestingHooks: TUNOrchestratorClient.TestingHooks? = nil
    ) {
        self.compositions = compositions
        self.compositionContents = compositionContents
        self.manifest = manifest
        self.corePin = corePin
        self.tunOrchestrator = TUNOrchestratorClient(contents: compositionContents, testingHooks: tunTestingHooks)
        self.toolOwner = NativeToolOwner(manifest: manifest, core: corePin)
        self.budget = byteBudget ?? max(32 * 1024 * 1024, min(ProcessInfo.processInfo.physicalMemory / 32, 256 * 1024 * 1024))
    }

    // MARK: - XPC Entrypoints

    package func control(_ request: NativeControl, identity: NativeConnectionIdentity) async -> NativeRuntimeReceipt {
        await dispatchControl(request, identity: identity)
    }

    package func observe(_ request: NativeAPIRequest, identity: NativeConnectionIdentity) async -> NativeAPIReply {
        let effectiveLease = effective.flatMap { leases[$0] }
        let context = ClashAPIObserver.RuntimeContext(
            connectionID: identity.id,
            authenticatedSession: sessions[identity.id],
            effectiveSnapshotID: effective,
            effectiveRevision: effectiveLease?.descriptor.revision,
            effectiveDigest: effectiveLease?.descriptor.coreDigest,
            effectiveBytes: effectiveLease?.bytes,
            worker: worker,
            manifest: manifest,
            compositions: compositions,
            blocked: closed || applyBusy || compositionBusy || coreRecoveryBusy
        )
        return await apiObserver.observe(request, context: context)
    }

    package func tools(_ request: NativeToolRequest, identity: NativeConnectionIdentity) async -> NativeToolReply {
        guard sessions[identity.id] == request.sessionID, !closed, !compositionBusy, let toolOwner else {
            return NativeToolReply(sessionID: request.sessionID, id: request.id, code: "toolSessionUnavailable", message: "工具連線未認證或 owner 已關閉。")
        }
        await toolOwner.expire()
        guard sessions[identity.id] == request.sessionID, !closed else {
            return NativeToolReply(sessionID: request.sessionID, id: request.id, code: "toolAdmissionClosed", message: "工具請求等候期間連線／owner 已退役。")
        }
        return await toolOwner.handle(request, identity: identity)
    }

    package func push(_ bytes: Data, identity: NativeConnectionIdentity) -> NativeRuntimeReceipt {
        expireIdleTransfers()
        var result = NativeRuntimeReceipt(sessionID: sessions[identity.id] ?? UUID(), operationID: UUID(), stage: "rejected")
        result.byteBudget = budget
        do {
            let frame = try NativeChunkFrame.decode(bytes)
            result.sessionID = frame.sessionID
            result.operationID = frame.operationID
            result.transferID = frame.transferID
            guard sessions[identity.id] == frame.sessionID,
                  var transfer = transfers[frame.transferID],
                  transfer.connectionID == identity.id,
                  transfer.sessionID == frame.sessionID,
                  transfer.operationID == frame.operationID else {
                throw NativeRuntimeFailure("transferIdentity", "chunk 不屬於這條 authenticated connection")
            }
            let digest = NativeWire.digest(frame.payload)
            result.receivedOffset = UInt64(transfer.bytes.count)
            result.stage = "receiving"
            if let previous = transfer.chunks[frame.offset] {
                guard previous == String(frame.payload.count) + ":" + digest else {
                    throw NativeRuntimeFailure("duplicateConflict", "同 offset 的重送 bytes 不符")
                }
            } else {
                guard frame.offset == UInt64(transfer.bytes.count),
                      frame.offset + UInt64(frame.payload.count) <= transfer.declaredLength else {
                    throw NativeRuntimeFailure("outOfOrder", "只接收 contiguous nextOffset")
                }
                guard UInt64(frame.payload.count) + 192 <= budget - min(budget, ownedBytes) else {
                    throw NativeRuntimeFailure("resourceUnavailable", "接收與 ACK 索引 budget 已用盡，草稿保留")
                }
                transfer.bytes.append(frame.payload)
                transfer.frames += UInt64(bytes.count)
                transfer.chunks[frame.offset] = String(frame.payload.count) + ":" + digest
                transfer.deadline = DispatchTime.now().uptimeNanoseconds + 60_000_000_000
                transfers[frame.transferID] = transfer
            }
            result.stage = "receiving"
            result.receivedOffset = UInt64(transfer.bytes.count)
            result.rawFrameBytes = transfer.frames
            result.ownedBytes = ownedBytes
            if var original = receipts[frame.operationID] {
                original.receivedOffset = result.receivedOffset
                original.rawFrameBytes = result.rawFrameBytes
                store(original)
            }
            if let root = transfer.parentOperationID, var group = uploads[root] {
                group.deadline = DispatchTime.now().uptimeNanoseconds + group.idleNanoseconds
                uploads[root] = group
                if var original = receipts[root] {
                    original.stage = transfer.descriptor == nil ? "receivingMetadata" : "receiving"
                    original.receivedOffset = result.receivedOffset
                    original.rawFrameBytes = result.rawFrameBytes
                    original.ownedBytes = ownedBytes
                    store(original)
                }
            }
        } catch {
            let failure = error as? NativeRuntimeFailure ?? NativeRuntimeFailure("frameRejected", String(describing: error))
            result.code = failure.code
            result.message = failure.message
        }
        return result
    }

    // MARK: - Maintenance & Disconnect / Terminate

    package func expireIdleTransfers() {
        let now = DispatchTime.now().uptimeNanoseconds
        let expired = Set(uploads.filter { $0.value.deadline <= now }.map(\.key))
            .union(transfers.values.filter { $0.deadline <= now }.map { $0.parentOperationID ?? $0.operationID })
        for root in expired {
            discardUpload(root)
            if var receipt = receipts[root] {
                receipt.stage = "expired"
                receipt.code = "transferExpired"
                receipt.message = "未 seal 上傳逾 idle 期限，接收 bytes 已釋放；本機草稿保留"
                receipt.childrenJoined = true
                receipt.ownedBytes = ownedBytes
                store(receipt)
            }
        }
    }

    package func maintainNativeTUN() async {
        await tunOrchestrator.maintain(worker: worker)
        await reconcileStoppedTUNWorkerIfConfirmed()
    }

    private func reconcileStoppedTUNWorkerIfConfirmed() async {
        guard !closed, !applyBusy, !coreRecoveryBusy, !compositionBusy, lifecycleTransition == nil else {
            return
        }
        guard let tunWorker = worker as? NativeTUNWorker,
              !tunWorker.running,
              tunWorker.cleanupConfirmed else {
            return
        }
        coreRecoveryBusy = true
        defer { coreRecoveryBusy = false }
        guard await retireNativeScripts() else {
            return
        }
        await apiObserver.closeAll()
        do {
            let stopped = try await tunOrchestrator.stopWorkerAndReconcile(tunWorker)
            if stopped.reaped {
                await apiObserver.markWorkerRetired(tunWorker.instanceID)
            }
            if (worker as? NativeTUNWorker) === tunWorker {
                worker = nil
                workerPin = nil
                effective = nil
                if let activity {
                    ProcessInfo.processInfo.endActivity(activity)
                    self.activity = nil
                }
            }
        } catch {
            // Preserve worker reference so explicit stop / recovery exposes the exact failure.
        }
    }

    package func scriptCoreMaintenance() async {
        if scriptOwner != nil, effective != nil, worker?.running != true {
            _ = await retireNativeScripts()
        }
    }

    private func recordDisconnectedConnection(_ id: UUID) {
        if disconnectedConnections.insert(id).inserted {
            disconnectedConnectionOrder.append(id)
            if disconnectedConnectionOrder.count > 256 {
                let evicted = disconnectedConnectionOrder.removeFirst()
                disconnectedConnections.remove(evicted)
            }
        }
    }

    package func disconnected(_ connectionID: UUID) async {
        recordDisconnectedConnection(connectionID)
        let session = sessions.removeValue(forKey: connectionID)
        if lifecyclePreparation?.connectionID == connectionID, lifecycleTransition == nil {
            lifecyclePreparation = nil
        }
        await toolOwner?.disconnected(connectionID)
        await apiObserver.disconnected(connectionID)

        let groups = uploads.filter { $0.value.connectionID == connectionID }.map(\.key)
        for root in groups {
            discardUpload(root)
            if var receipt = receipts[root] {
                receipt.stage = "cancelledComplete"
                receipt.childrenJoined = true
                receipt.cancellationAccepted = true
                receipt.ownedBytes = ownedBytes
                store(receipt)
            }
        }
        for transfer in transfers.values where transfer.connectionID == connectionID {
            if var receipt = receipts[transfer.operationID] {
                receipt.stage = "cancelledComplete"
                receipt.message = "未 seal transfer 隨 authenticated connection 斷線釋放"
                receipt.cancellationAccepted = true
                receipt.childrenJoined = true
                store(receipt)
            }
        }
        transfers = transfers.filter { $0.value.connectionID != connectionID }
        metadata = metadata.filter { $0.value.connectionID != connectionID }
        if session != nil {
            await coreCoordinator.cancelChecks()
        }
    }

    @discardableResult
    package func terminate() async -> Bool {
        closed = true
        let scriptsJoined = await retireNativeScripts()
        await toolOwner?.terminate()
        await apiObserver.closeAll()
        for token in cancellations.values { token.cancel() }

        let end = Date().addingTimeInterval(25)
        while (applyBusy || coreRecoveryBusy), Date() < end {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard !applyBusy, !coreRecoveryBusy else { return false }
        coreRecoveryBusy = true
        defer { coreRecoveryBusy = false }

        do {
            try await coreCoordinator.stopAllChecksConfirmed()
            if let worker {
                let joined = try await stopWorkerConfirmed(worker)
                if joined.reaped {
                    await apiObserver.markWorkerRetired(worker.instanceID)
                }
            }
            try await tunOrchestrator.reconcileStop()
        } catch {
            return false
        }

        let finalScriptsJoined = await retireNativeScripts()
        worker = nil
        effective = nil
        cancellations.removeAll()
        checkingLeases.removeAll()
        transfers.removeAll()
        uploads.removeAll()
        leases.removeAll()
        metadata.removeAll()
        checked.removeAll()
        retiredLeases.removeAll()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        return scriptsJoined && finalScriptsJoined && !scriptsRetiring && scriptOwner == nil
    }

    // MARK: - Control Dispatch

    private func dispatchControl(_ request: NativeControl, identity: NativeConnectionIdentity) async -> NativeRuntimeReceipt {
        expireIdleTransfers()
        var result = view(request, "rejected", identity)
        var lifecycle: (id: UUID, transfer: NativeScriptLifecycleTransfer, trigger: NativeAutomationTrigger, consumption: NativeScriptLifecycleConsumption)?
        var ownedLifecycleToken: UUID?
        var preservedScriptsForLifecycle = false
        defer {
            if let ownedLifecycleToken, lifecycleTransitionToken == ownedLifecycleToken {
                lifecycleTransition = nil
                lifecycleTransitionToken = nil
            }
        }

        do {
            guard request.major == NativeWire.major, request.minor == NativeWire.minor else {
                throw NativeRuntimeFailure("versionMismatch", "原生傳輸版本不符")
            }
            guard !disconnectedConnections.contains(identity.id) else {
                throw NativeRuntimeFailure("connectionInvalidated", "authenticated connection 已失效；禁止重建 session")
            }
            if request.command == "hello" {
                guard !closed,
                      request.manifestDigest == manifest.manifestDigest || compositions?.entries.contains(where: { $0.manifest.manifestDigest == request.manifestDigest }) == true,
                      sessions[identity.id] == nil || sessions[identity.id] == request.sessionID else {
                    throw NativeRuntimeFailure("identityMismatch", "元件 manifest／session 不符")
                }
                sessions[identity.id] = request.sessionID
                var hello = view(request, "authenticated", identity)
                hello.notifications = await drainPendingNotifications()
                return scriptReceipt(hello)
            }
            guard sessions[identity.id] == request.sessionID else {
                throw NativeRuntimeFailure("sessionMismatch", "尚未完成 authenticated hello")
            }

            if request.command == "scripts", let script = request.script {
                result.script = try await handleScriptCommand(script, identity: identity, sessionID: request.sessionID)
                result.stage = "scriptReply"
                result.code = result.script?.code
                result.message = result.script?.message
                return scriptReceipt(result)
            }
            if request.command == "query" {
                return await handleQuery(request, identity: identity)
            }
            if request.command == "cancel" {
                return await handleCancel(request, identity: identity)
            }
            if let fingerprint = fingerprints[request.operationID] {
                guard fingerprint == request.fingerprint else {
                    throw NativeRuntimeFailure("operationReuseConflict", "同一 operationID 不得改變請求")
                }
                guard let receipt = receipts[request.operationID] else {
                    throw NativeRuntimeFailure("outcomeUnknown", "請先 reconcile operation")
                }
                return scriptReceipt(receipt)
            }

            guard !closed || ["release", "stop", "shutdown"].contains(request.command) else {
                throw NativeRuntimeFailure("shutdown", "owner 已關閉工作 admission")
            }
            guard !compositionBusy else {
                throw NativeRuntimeFailure("busy", "相容組合選用正在收回舊綁定，請回讀狀態")
            }
            guard lifecycleTransition == nil else {
                throw NativeRuntimeFailure("lifecycleBusy", "原腳本批次銜接中；請回讀原operation")
            }
            guard !coreRecoveryBusy else {
                throw NativeRuntimeFailure("busy", "原責任正在回收；請回讀狀態，不派送替代核心")
            }

            switch request.command {
            case "notifications":
                result = view(request, "notifications", identity)
                result.notifications = await drainPendingNotifications()
                result.childrenJoined = true
            case "selectComposition":
                guard !applyBusy, !(await coreCoordinator.hasActiveChecks), cancellations.isEmpty,
                      transfers.isEmpty, uploads.isEmpty,
                      let compositions, let contents = compositionContents,
                      let entry = compositions.entries.first(where: { $0.manifest.manifestDigest == request.manifestDigest }) else {
                    throw NativeRuntimeFailure("compositionUnavailable", "組合不存在或有待收回工作；目前 worker 保留")
                }
                let nextPin = try compositions.inspect(entry, contents: contents)
                compositionBusy = true
                defer { compositionBusy = false }
                guard await retireNativeScripts() else {
                    throw NativeRuntimeFailure("scriptCleanupOutcomeUnknown", "原腳本責任未回收；目前版本保留")
                }
                await apiObserver.closeAll()
                await toolOwner?.terminate()
                guard !closed else {
                    throw NativeRuntimeFailure("shutdown", "owner 已關閉；尚未選用候選")
                }
                try nextPin.revalidate()
                manifest = entry.manifest
                corePin = nextPin
                toolOwner = NativeToolOwner(manifest: manifest, core: corePin)
                checked.removeAll()
                transfers.removeAll()
                metadata.removeAll()
                uploads.removeAll()
                leases = leases.filter { $0.key == effective }
                result = view(request, "compositionSelected", identity)
                result.childrenJoined = true
                result.worker = worker?.receipt()
                result.snapshotID = effective
                if let effective, let lease = leases[effective] {
                    applyDescriptor(lease.descriptor, to: &result)
                }
            case "beginUpload":
                guard uploads[request.operationID] == nil,
                      let digest = request.declaredDigest,
                      digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                      uploads.values.filter({ $0.connectionID == identity.id }).count < 2 else {
                    throw NativeRuntimeFailure("resourceUnavailable", "upload group 身分不完整或連線 admission 已滿")
                }
                let idleNs: UInt64 = 60_000_000_000
                uploads[request.operationID] = Upload(
                    connectionID: identity.id,
                    sessionID: request.sessionID,
                    descriptorFingerprint: digest,
                    deadline: DispatchTime.now().uptimeNanoseconds + idleNs,
                    idleNanoseconds: idleNs
                )
                result = view(request, "uploading", identity)
            case "beginMetadata":
                _ = try upload(request, identity)
                guard let id = request.transferID, transfers[id] == nil,
                      let length = request.declaredLength, length > 0,
                      let digest = request.declaredDigest,
                      digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                    throw NativeRuntimeFailure("snapshotIdentity", "metadata transfer 身分不完整")
                }
                guard transfers.values.filter({ $0.connectionID == identity.id }).count < 2,
                      length <= (budget - min(budget, ownedBytes)) / 2 else {
                    throw NativeRuntimeFailure("resourceUnavailable", "metadata 接收與解碼估算超過目前 budget，草稿保留")
                }
                transfers[id] = Transfer(
                    connectionID: identity.id,
                    sessionID: request.sessionID,
                    operationID: request.operationID,
                    fingerprint: request.fingerprint,
                    descriptor: nil,
                    declaredLength: length,
                    declaredDigest: digest,
                    parentOperationID: request.parentOperationID
                )
                result = view(request, "receivingMetadata", identity)
            case "sealMetadata":
                _ = try upload(request, identity)
                guard let id = request.transferID,
                      let transfer = transfers[id],
                      transfer.descriptor == nil,
                      transfer.connectionID == identity.id,
                      transfer.sessionID == request.sessionID,
                      transfer.parentOperationID == request.parentOperationID,
                      UInt64(transfer.bytes.count) == transfer.declaredLength,
                      NativeWire.digest(transfer.bytes) == transfer.declaredDigest else {
                    throw NativeRuntimeFailure("sealMismatch", "metadata 長度／SHA 不符")
                }
                let descriptor = try JSONDecoder().decode(NativeSnapshotDescriptor.self, from: transfer.bytes)
                guard descriptor.fingerprint == transfer.declaredDigest else {
                    throw NativeRuntimeFailure("metadataCanonical", "metadata 必須是 canonical JSON")
                }
                let metadataID = UUID()
                metadata[metadataID] = MetadataLease(
                    connectionID: identity.id,
                    sessionID: request.sessionID,
                    operationID: transfer.parentOperationID ?? transfer.operationID,
                    descriptor: descriptor
                )
                transfers[id] = nil
                result = view(request, "metadataSealed", identity)
                result.metadataID = metadataID
                result.descriptorFingerprint = descriptor.fingerprint
                result.receivedOffset = transfer.declaredLength
                result.rawFrameBytes = transfer.frames
                result.assetCount = descriptor.assets.count
                result.listenerCount = descriptor.listeners.count
            case "begin":
                let group = try upload(request, identity)
                let prepared = request.metadataID.flatMap { metadata[$0] }
                guard request.descriptor == nil || prepared == nil else {
                    throw NativeRuntimeFailure("descriptorMixed", "metadata 與 inline descriptor 不可混合")
                }
                if let prepared {
                    guard prepared.connectionID == identity.id, prepared.sessionID == request.sessionID else {
                        throw NativeRuntimeFailure("transferIdentity", "metadata 不屬於此連線")
                    }
                }
                guard let id = request.transferID,
                      transfers[id] == nil,
                      let descriptor = request.descriptor ?? prepared?.descriptor,
                      descriptor.coreManifestDigest == manifest.manifestDigest else {
                    throw NativeRuntimeFailure("snapshotIdentity", "原生快照身分不完整")
                }
                try descriptor.verifyRepresentation()
                guard [descriptor.revision.sourceDigest, descriptor.revision.sidecarDigest, descriptor.revision.assetBaseDigest].allSatisfy({
                    $0.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
                }) else {
                    throw NativeRuntimeFailure("snapshotIdentity", "revision digest 必須是 SHA-256")
                }
                if let group {
                    guard group.descriptorFingerprint == descriptor.fingerprint else {
                        throw NativeRuntimeFailure("snapshotIdentity", "source 與 metadata 不屬於同一 upload 身分")
                    }
                }
                guard transfers.values.filter({ $0.connectionID == identity.id }).count < 2 else {
                    throw NativeRuntimeFailure("resourceUnavailable", "每條連線最多兩個 active transfer")
                }
                guard descriptor.byteCount <= budget - min(budget, ownedBytes),
                      descriptorBytes(descriptor) <= budget - min(budget, ownedBytes) - descriptor.byteCount else {
                    throw NativeRuntimeFailure("resourceUnavailable", "目前 owner byte budget 不足；本機草稿保留")
                }
                try NativeFiles.verifyAssets(descriptor, outputObservations: Array(outputObservations.values))
                transfers[id] = Transfer(
                    connectionID: identity.id,
                    sessionID: request.sessionID,
                    operationID: request.operationID,
                    fingerprint: request.fingerprint,
                    descriptor: descriptor,
                    declaredLength: descriptor.byteCount,
                    declaredDigest: descriptor.coreDigest,
                    parentOperationID: request.parentOperationID
                )
                if let metaID = request.metadataID { metadata[metaID] = nil }
                result = view(request, "receiving", identity)
                applyDescriptor(descriptor, to: &result)
                result.fingerprint = request.fingerprint
            case "seal":
                _ = try upload(request, identity)
                guard let id = request.transferID,
                      let transfer = transfers[id],
                      let descriptor = transfer.descriptor,
                      transfer.connectionID == identity.id,
                      transfer.sessionID == request.sessionID,
                      transfer.parentOperationID == request.parentOperationID,
                      UInt64(transfer.bytes.count) == descriptor.byteCount,
                      NativeWire.digest(transfer.bytes) == descriptor.coreDigest else {
                    throw NativeRuntimeFailure("sealMismatch", "完整配置長度或 SHA-256 不符")
                }
                try NativeRuntimeResources.verifySource(transfer.bytes, descriptor: descriptor)
                let snapshot = UUID()
                leases[snapshot] = Lease(
                    descriptor: descriptor,
                    bytes: transfer.bytes,
                    transferID: id,
                    operationID: transfer.parentOperationID ?? transfer.operationID,
                    sessionID: transfer.sessionID
                )
                transfers[id] = nil
                latest[descriptor.revision.documentID] = descriptor.revision
                result = view(request, "sealed", identity)
                result.snapshotID = snapshot
                applyDescriptor(descriptor, to: &result)
                result.receivedOffset = UInt64(transfer.bytes.count)
                result.rawFrameBytes = transfer.frames
                result.fingerprint = descriptor.fingerprint
                if let root = transfer.parentOperationID {
                    uploads[root] = nil
                    var sealed = result
                    sealed.operationID = root
                    store(sealed)
                }
            case "release":
                guard let id = request.snapshotID else {
                    throw NativeRuntimeFailure("snapshotIdentity", "缺少 release snapshot")
                }
                guard id != effective, !applyingLeases.contains(id), !checkingLeases.contains(id) else {
                    throw NativeRuntimeFailure("busy", "有效／check／套用快照仍由 owner 持有")
                }
                leases[id] = nil
                checked.remove(id)
                result = view(request, "released", identity)
                result.childrenJoined = true
            case "check":
                let (id, snapshot) = try lease(request)
                let token = NativeRuntimeCancellation()
                cancellations[request.operationID] = token
                checkingLeases.insert(id)
                defer {
                    cancellations[request.operationID] = nil
                    checkingLeases.remove(id)
                }
                result = view(request, "checking", identity)
                applyDescriptor(snapshot.descriptor, to: &result)
                store(result)
                let checkStartedNs = DispatchTime.now().uptimeNanoseconds
                let checkInterval = signposter.beginInterval("check", id: signposter.makeSignpostID())
                defer { signposter.endInterval("check", checkInterval) }
                do {
                    let checkOut = try await coreCoordinator.preflightCheck(
                        operationID: request.operationID,
                        bytes: snapshot.bytes,
                        descriptor: snapshot.descriptor,
                        corePin: corePin,
                        manifest: manifest,
                        contents: compositionContents,
                        cancellation: token
                    )
                    result.check = checkOut.receipt
                    result.childrenJoined = checkOut.receipt.reaped
                    result.diagnostics = checkOut.diagnostics
                    result.outputObservations = try captureOutputs(snapshot.descriptor, operationID: request.operationID, process: checkOut.receipt)
                    _ = try lease(request)
                    checked.insert(id)
                    result.stage = "checked"
                    let checkMs = Self.elapsedMs(since: checkStartedNs)
                    result.timingMs = ["checkMs": checkMs, "totalMs": checkMs]
                } catch {
                    let checkMs = Self.elapsedMs(since: checkStartedNs)
                    result.timingMs = ["checkMs": checkMs, "totalMs": checkMs]
                    result.stage = token.isCancelled ? "cancelledComplete" : "checkFailed"
                    if id != effective {
                        leases[id] = nil
                        checked.remove(id)
                    }
                    throw error
                }
            case "tunStatus":
                let tunState = try await tunOrchestrator.queryStatus(sessionID: request.sessionID)
                if let tunWorker = worker as? NativeTUNWorker,
                   await tunOrchestrator.settleWorkerIfConfirmedStopped(tunWorker, from: tunState) {
                    await reconcileStoppedTUNWorkerIfConfirmed()
                }
                result.tun = tunState
                result.worker = worker?.receipt()
                result.currentWorker = result.worker
                result.snapshotID = effective
                result.currentSnapshotID = effective
                result.stage = "tunStatus"
            case "tunHealth":
                let tunWorkerID = (worker as? NativeTUNWorker)?.instanceID
                let healthResponse = try await tunOrchestrator.queryHealth(
                    sessionID: request.sessionID,
                    worker: tunWorkerID,
                    forcePFCheck: request.forcePFCheck == true
                )
                if let tunWorker = worker as? NativeTUNWorker,
                   healthResponse.health?.leaseActive == false,
                   await tunOrchestrator.settleWorkerIfConfirmedStopped(tunWorker, from: healthResponse) {
                    await reconcileStoppedTUNWorkerIfConfirmed()
                }
                result.tun = healthResponse
                result.worker = worker?.receipt()
                result.currentWorker = result.worker
                result.snapshotID = effective
                result.currentSnapshotID = effective
                result.stage = "tunHealth"
            case "tunRepair":
                let tunWorkerID = (worker as? NativeTUNWorker)?.instanceID
                let repaired = try await tunOrchestrator.repairActiveTUN(sessionID: request.sessionID, worker: tunWorkerID)
                if let tunWorker = worker as? NativeTUNWorker {
                    try? await tunWorker.settleReconciliation(repaired)
                }
                result.tun = repaired
                result.worker = worker?.receipt()
                result.currentWorker = result.worker
                result.snapshotID = effective
                result.currentSnapshotID = effective
                result.stage = "tunRepair"
            case "wakeNotify":
                let tunWorkerID = (worker as? NativeTUNWorker)?.instanceID
                result.tun = try await tunOrchestrator.notifyWake(sessionID: request.sessionID, worker: tunWorkerID)
                result.worker = worker?.receipt()
                result.currentWorker = result.worker
                result.snapshotID = effective
                result.currentSnapshotID = effective
                result.stage = "wakeNotify"
            case "apply":
                guard !applyBusy else {
                    throw NativeRuntimeFailure("busy", "套用已序列化；請查詢目前 operation")
                }
                let applyStartedNs = DispatchTime.now().uptimeNanoseconds
                let applyInterval = signposter.beginInterval("apply", id: signposter.makeSignpostID())
                defer { signposter.endInterval("apply", applyInterval) }
                var timings: [String: Int] = [:]

                let (id, snapshot) = try lease(request)
                guard checked.contains(id) else {
                    throw NativeRuntimeFailure("checkRequired", "這份 immutable snapshot 尚未通過核心 check")
                }
                let tunPrepareStartNs = DispatchTime.now().uptimeNanoseconds
                let tunInterval = signposter.beginInterval("tunPrepare", id: signposter.makeSignpostID())
                let tunPlan: NativeTUNPlan?
                do {
                    tunPlan = try await tunOrchestrator.prepareForTakeoverIfNeeded(
                        bytes: snapshot.bytes,
                        confirmationDigest: request.tunConfirmation,
                        coreSHA256: corePin.sha256,
                        sessionID: request.sessionID,
                        cancellation: NativeRuntimeCancellation()
                    )
                    signposter.endInterval("tunPrepare", tunInterval)
                } catch {
                    signposter.endInterval("tunPrepare", tunInterval)
                    throw error
                }
                timings["tunMs"] = Self.elapsedMs(since: tunPrepareStartNs)

                applyBusy = true
                applyingLeases = [id]
                if let effective { applyingLeases.insert(effective) }
                defer {
                    applyBusy = false
                    applyingLeases.removeAll()
                }
                let token = NativeRuntimeCancellation()
                cancellations[request.operationID] = token
                defer { cancellations[request.operationID] = nil }

                if let prepared = lifecyclePreparation {
                    guard prepared.connectionID == identity.id,
                          prepared.sessionID == request.sessionID,
                          prepared.pages.committed,
                          prepared.pages.header.applyOperationID == request.operationID,
                          prepared.pages.header.snapshotID == id,
                          prepared.pages.header.revision == snapshot.descriptor.revision,
                          prepared.pages.header.manifestDigest == manifest.manifestDigest else {
                        throw NativeRuntimeFailure("lifecycleBatchIdentity", "需同一已完整準備的operation／snapshot／session")
                    }
                    try NativeFiles.verify(prepared.root)
                    let transitionToken = UUID()
                    let consumption = try NativeScriptLifecycleConsumption(
                        preparation: prepared.pages,
                        root: prepared.root,
                        connectionID: prepared.connectionID,
                        sessionID: prepared.sessionID,
                        ownerEpoch: runtimeOwnerID,
                        transitionToken: transitionToken
                    )
                    lifecycle = (
                        prepared.pages.id,
                        NativeScriptLifecycleTransfer(header: prepared.pages.header, root: prepared.root, entries: prepared.pages.entries),
                        worker?.running == true ? .profileReloaded : .engineStarted,
                        consumption
                    )
                    lifecyclePreparation = nil
                    lifecycleTransition = request.operationID
                    lifecycleTransitionToken = transitionToken
                    ownedLifecycleToken = transitionToken
                }

                let old = effective.flatMap { leases[$0] }
                let oldID = effective
                let oldWorker = worker
                let oldPin = workerPin

                let reloadState = NativeReloadRuntimeState(
                    workerRunning: oldWorker?.running == true,
                    workerReady: oldWorker?.receipt().ready == true,
                    workerKind: NativeReloadRuntimeState.kind(of: oldWorker),
                    workerPinSHA256: oldPin?.sha256,
                    corePinSHA256: corePin.sha256,
                    effectiveManifestDigest: old?.descriptor.coreManifestDigest,
                    manifestDigest: manifest.manifestDigest,
                    effectiveDirectory: old?.descriptor.directory,
                    nextDirectory: snapshot.descriptor.directory,
                    effectiveListeners: old?.descriptor.listeners,
                    nextListeners: snapshot.descriptor.listeners
                )
                let reloadDecision = NativeReloadEligibility.evaluate(
                    old: old?.bytes,
                    new: snapshot.bytes,
                    runtime: reloadState
                )
                let canPreserveByEntries: Bool
                if let lifecycle, let owner = scriptOwner, scriptRoot == lifecycle.transfer.root {
                    canPreserveByEntries = await owner.canPreserveAcrossReload(entries: lifecycle.transfer.entries)
                } else {
                    canPreserveByEntries = false
                }
                let preserveScripts = canPreserveByEntries
                preservedScriptsForLifecycle = canPreserveByEntries

                result = view(request, reloadDecision.isEligible ? "reloading" : "beforeStop", identity)
                applyDescriptor(snapshot.descriptor, to: &result)
                store(result)

                guard !token.isCancelled else {
                    throw NativeRuntimeFailure("cancelled", "舊 worker 保留；套用在停止前取消")
                }
                _ = try lease(request)
                if !preserveScripts {
                    guard await retireNativeScripts() else {
                        throw NativeRuntimeFailure("scriptCleanupOutcomeUnknown", "原腳本責任未回收；目前核心保留")
                    }
                }

                var shouldRunFullRestart = !reloadDecision.isEligible
                if case .eligible(let isTUN) = reloadDecision {
                    let reloadStartNs = DispatchTime.now().uptimeNanoseconds
                    let reloadInterval = signposter.beginInterval("inPlaceReload", id: signposter.makeSignpostID())
                    do {
                        _ = try lease(request)
                        if isTUN {
                            guard let tunWorker = oldWorker as? NativeTUNWorker else {
                                throw NativeRuntimeFailure("workerBackendMismatch", "原 TUN worker 型別不符")
                            }
                            let reloadedWorker = try await tunOrchestrator.reloadTUNWorker(
                                tunWorker,
                                bytes: snapshot.bytes,
                                descriptor: snapshot.descriptor,
                                coreSHA256: corePin.sha256,
                                cancellation: token
                            )
                            result.worker = reloadedWorker.receipt()
                            result.executionBinding = reloadedWorker.executionBinding()
                            result.tun = reloadedWorker.link.last
                        } else {
                            guard let sessionWorker = oldWorker as? CoreWorkerSession else {
                                throw NativeRuntimeFailure("workerBackendMismatch", "原核心 session 型別不符")
                            }
                            _ = try await coreCoordinator.reloadWorker(
                                session: sessionWorker,
                                bytes: snapshot.bytes,
                                descriptor: snapshot.descriptor,
                                manifest: manifest,
                                contents: compositionContents,
                                tunFD: nil,
                                cancellation: token
                            )
                            result.worker = sessionWorker.receipt()
                            result.executionBinding = sessionWorker.executionBinding()
                        }
                        signposter.endInterval("inPlaceReload", reloadInterval)
                        let reloadMs = Self.elapsedMs(since: reloadStartNs)
                        timings["stopCoreMs"] = 0
                        timings["reloadMs"] = reloadMs
                        timings["coreActionMs"] = reloadMs
                        store(result)

                        let readyStartNs = DispatchTime.now().uptimeNanoseconds
                        guard result.worker?.inputLength == snapshot.descriptor.byteCount,
                              result.worker?.inputSHA256 == snapshot.descriptor.coreDigest else {
                            throw NativeRuntimeFailure("coreInputMismatch", "reload 配置與 check 快照不符")
                        }
                        guard !token.isCancelled, !closed else {
                            throw NativeRuntimeFailure("cancelled", "提交前取消／owner 關閉，檢查原快照狀態")
                        }
                        result.outputObservations = try captureOutputs(snapshot.descriptor, operationID: request.operationID, process: result.worker!)
                        _ = try lease(request)
                        effective = id
                        result.stage = result.worker?.ready == true ? "effective" : "runningReadinessUnknown"
                        result.reloadMode = "inPlaceReload"
                        if let oldID, oldID != id { retiredLeases.insert(oldID) }
                        if activity == nil {
                            activity = ProcessInfo.processInfo.beginActivity(
                                options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
                                reason: "Own native core worker"
                            )
                        }
                        let readyMs = Self.elapsedMs(since: readyStartNs)
                        timings["readyMs"] = readyMs
                        timings["totalMs"] = Self.elapsedMs(since: applyStartedNs)
                        result.timingMs = timings
                    } catch {
                        signposter.endInterval("inPlaceReload", reloadInterval)
                        let reloadMs = Self.elapsedMs(since: reloadStartNs)
                        timings["stopCoreMs"] = 0
                        timings["reloadMs"] = reloadMs
                        timings["coreActionMs"] = reloadMs

                        let stillHealthy: Bool
                        if let old, let oldWorker {
                            if let tunWorker = oldWorker as? NativeTUNWorker {
                                stillHealthy = await tunOrchestrator.verifyWorkerHealthyAfterFailedReload(
                                    tunWorker,
                                    expectedDigest: old.descriptor.coreDigest,
                                    expectedLength: old.descriptor.byteCount
                                )
                            } else if let sessionWorker = oldWorker as? CoreWorkerSession {
                                stillHealthy = sessionWorker.probeEngineRunning(
                                    digest: old.descriptor.coreDigest,
                                    length: old.descriptor.byteCount
                                )
                            } else {
                                stillHealthy = false
                            }
                        } else {
                            stillHealthy = false
                        }

                        if stillHealthy, let oldWorker {
                            worker = oldWorker
                            workerPin = oldPin
                            effective = oldID
                            result.priorWorker = oldWorker.receipt()
                            result.priorExecutionBinding = oldWorker.executionBinding()
                            result.worker = nil
                            result.reloadMode = "inPlaceReload"
                            result.stage = token.isCancelled ? "cancelledComplete" : "applyFailed"
                            result.childrenJoined = true
                            timings["totalMs"] = Self.elapsedMs(since: applyStartedNs)
                            result.timingMs = timings
                            throw error
                        }

                        if token.isCancelled || closed {
                            if let broken = worker {
                                do {
                                    result.worker = try await stopWorkerConfirmed(broken)
                                    result.executionBinding = broken.executionBinding()
                                } catch {
                                    result.stage = "recoveryRequired"
                                    result.childrenJoined = false
                                    throw error
                                }
                            }
                            worker = nil
                            workerPin = nil
                            effective = nil
                            result.stage = "restoring"
                            store(result)
                            var stopReconciled = true
                            do {
                                try await tunOrchestrator.reconcileStop()
                            } catch {
                                stopReconciled = false
                                Self.logger.error("reconcileStop failed during inPlaceReload rollback: \(String(describing: error), privacy: .public)")
                                let hasClaim = await tunOrchestrator.hasActiveClaim
                                result.stage = hasClaim ? "recoveryRequired" : (token.isCancelled ? "cancelledComplete" : "applyFailed")
                                result.childrenJoined = !hasClaim
                                result.diagnostics = String(describing: error)
                            }
                            if stopReconciled {
                                if !closed, let old, let oldID, let oldPin {
                                    try await restorePriorSnapshot(
                                        old: old,
                                        oldID: oldID,
                                        oldPin: oldPin,
                                        request: request,
                                        result: &result
                                    )
                                } else {
                                    result.stage = token.isCancelled ? "cancelledComplete" : "applyFailed"
                                }
                                result.childrenJoined = true
                            }
                            timings["totalMs"] = Self.elapsedMs(since: applyStartedNs)
                            result.timingMs = timings
                            throw error
                        }

                        // Original worker is no longer running the old snapshot; fall back to full restart.
                        shouldRunFullRestart = true
                    }
                }

                if shouldRunFullRestart {
                    let stopStartNs = DispatchTime.now().uptimeNanoseconds
                    let stopInterval = signposter.beginInterval("stopCore", id: signposter.makeSignpostID())
                    do {
                        await apiObserver.closeAll()
                        if let oldWorker {
                            result.priorWorker = try await stopWorkerConfirmed(oldWorker)
                            result.priorExecutionBinding = oldWorker.executionBinding()
                            if result.priorWorker?.reaped == true {
                                await apiObserver.markWorkerRetired(oldWorker.instanceID)
                            }
                            guard oldWorker.cleanupConfirmed else {
                                throw NativeRuntimeFailure("tunRecoveryRequired", "舊 worker／接管尚未回復；保留狀態並停止切換")
                            }
                        }
                        signposter.endInterval("stopCore", stopInterval)
                    } catch {
                        signposter.endInterval("stopCore", stopInterval)
                        throw error
                    }
                    timings["stopCoreMs"] = Self.elapsedMs(since: stopStartNs)
                    worker = nil
                    workerPin = nil
                    effective = nil
                    result.stage = "starting"
                    result.reloadMode = "fullRestart"
                    store(result)

                    let startCoreNs = DispatchTime.now().uptimeNanoseconds
                    let startInterval = signposter.beginInterval("startCore", id: signposter.makeSignpostID())
                    var startIntervalEnded = false
                    func endStartInterval() {
                        if !startIntervalEnded {
                            startIntervalEnded = true
                            signposter.endInterval("startCore", startInterval)
                        }
                    }

                    do {
                        guard !token.isCancelled else {
                            throw NativeRuntimeFailure("cancelled", "停止後取消，開始恢復舊快照")
                        }
                        _ = try lease(request)
                        let next: any NativeWorker
                        if tunPlan != nil {
                            next = try await tunOrchestrator.startTUNWorker(
                                bytes: snapshot.bytes,
                                descriptor: snapshot.descriptor,
                                sessionID: request.sessionID,
                                ownerID: runtimeOwnerID,
                                cancellation: token
                            )
                        } else {
                            next = try await coreCoordinator.startWorker(
                                bytes: snapshot.bytes,
                                descriptor: snapshot.descriptor,
                                corePin: corePin,
                                manifest: manifest,
                                contents: compositionContents,
                                ownerID: runtimeOwnerID,
                                cancellation: token
                            )
                        }
                        endStartInterval()
                        let startMs = Self.elapsedMs(since: startCoreNs)
                        timings["startMs"] = startMs
                        timings["coreActionMs"] = startMs

                        let readyStartNs = DispatchTime.now().uptimeNanoseconds
                        worker = next
                        workerPin = corePin
                        result.worker = next.receipt()
                        result.executionBinding = next.executionBinding()
                        if let tunWorker = next as? NativeTUNWorker {
                            result.tun = tunWorker.link.last
                        }
                        store(result)

                        guard result.worker?.inputLength == snapshot.descriptor.byteCount,
                              result.worker?.inputSHA256 == snapshot.descriptor.coreDigest else {
                            throw NativeRuntimeFailure("coreInputMismatch", "start 配置與 check 快照不符")
                        }
                        guard !token.isCancelled, !closed else {
                            throw NativeRuntimeFailure("cancelled", "提交前取消／owner 關閉，開始恢復已核定快照")
                        }
                        result.outputObservations = try captureOutputs(snapshot.descriptor, operationID: request.operationID, process: result.worker!)
                        _ = try lease(request)
                        effective = id
                        result.stage = result.worker?.ready == true ? "effective" : "runningReadinessUnknown"
                        if let oldID, oldID != id { retiredLeases.insert(oldID) }
                        if activity == nil {
                            activity = ProcessInfo.processInfo.beginActivity(
                                options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
                                reason: "Own native core worker"
                            )
                        }
                        timings["readyMs"] = Self.elapsedMs(since: readyStartNs)
                        timings["totalMs"] = Self.elapsedMs(since: applyStartedNs)
                        result.timingMs = timings
                    } catch {
                        endStartInterval()
                        if let startup = error as? NativeWorkerStartFailure {
                            result.failedStartupChildren = (result.failedStartupChildren ?? []) + [
                                NativeRuntimeStartupFailure(
                                    sessionID: request.sessionID,
                                    operationID: request.operationID,
                                    snapshotID: id,
                                    phase: "newConfiguration",
                                    evidence: startup.evidence
                                )
                            ]
                            if !startup.evidence.cleanup.confirmed {
                                result.stage = "recoveryRequired"
                                result.childrenJoined = false
                                throw startup.cause
                            }
                        }
                        let initial: Error = (error as? NativeWorkerStartFailure)?.cause ?? error
                        if let next = worker {
                            do {
                                result.worker = try await stopWorkerConfirmed(next)
                                result.executionBinding = next.executionBinding()
                            } catch {
                                result.stage = "recoveryRequired"
                                result.childrenJoined = false
                                throw error
                            }
                        }
                        worker = nil
                        workerPin = nil
                        result.stage = "restoring"
                        store(result)
                        var stopReconciled = true
                        do {
                            try await tunOrchestrator.reconcileStop()
                        } catch {
                            stopReconciled = false
                            Self.logger.error("reconcileStop failed during apply rollback: \(String(describing: error), privacy: .public)")
                            let hasClaim = await tunOrchestrator.hasActiveClaim
                            result.stage = hasClaim ? "recoveryRequired" : (token.isCancelled ? "cancelledComplete" : "applyFailed")
                            result.childrenJoined = !hasClaim && (result.failedStartupChildren ?? []).allSatisfy { $0.evidence.cleanup.confirmed }
                            result.diagnostics = String(describing: error)
                        }
                        if stopReconciled {
                            if !closed, let old, let oldID, let oldPin {
                                try await restorePriorSnapshot(
                                    old: old,
                                    oldID: oldID,
                                    oldPin: oldPin,
                                    request: request,
                                    result: &result
                                )
                            } else {
                                result.stage = token.isCancelled ? "cancelledComplete" : "applyFailed"
                            }
                            result.childrenJoined = (result.failedStartupChildren ?? []).allSatisfy { $0.evidence.cleanup.confirmed }
                        }
                        timings["totalMs"] = Self.elapsedMs(since: applyStartedNs)
                        result.timingMs = timings
                        throw initial
                    }
                }
            case "stop", "shutdown":
                guard !applyBusy else {
                    throw NativeRuntimeFailure("busy", "套用中請先取消並 reconcile，再停止")
                }
                coreRecoveryBusy = true
                defer { coreRecoveryBusy = false }
                guard await retireNativeScripts() else {
                    throw NativeRuntimeFailure("scriptCleanupOutcomeUnknown", "原腳本責任未回收；目前核心保留")
                }
                if request.command == "shutdown" {
                    closed = true
                    await toolOwner?.terminate()
                }
                await apiObserver.setClosing(true)
                defer { Task { await apiObserver.setClosing(false) } }
                await apiObserver.closeAll()
                for token in cancellations.values { token.cancel() }
                try await coreCoordinator.stopAllChecksConfirmed()
                if let owned = worker {
                    result.worker = try await stopWorkerConfirmed(owned)
                    if owned is NativeTUNWorker { result.executionBinding = owned.executionBinding() }
                    if result.worker?.reaped == true {
                        await apiObserver.markWorkerRetired(owned.instanceID)
                    }
                }
                if let worker, !worker.cleanupConfirmed {
                    throw NativeRuntimeFailure("tunRecoveryRequired", "停止後 worker／網路回復尚未確認")
                }
                do {
                    try await tunOrchestrator.reconcileStop()
                } catch {
                    Self.logger.error("reconcileStop failed during \(request.command, privacy: .public): \(String(describing: error), privacy: .public)")
                    result.stage = closed ? "shutdownRecoveryRequired" : "recoveryRequired"
                    result.childrenJoined = false
                    throw error
                }
                worker = nil
                workerPin = nil
                effective = nil
                cancellations.removeAll()
                transfers.removeAll()
                uploads.removeAll()
                leases.removeAll()
                metadata.removeAll()
                checked.removeAll()
                retiredLeases.removeAll()
                if let activity {
                    ProcessInfo.processInfo.endActivity(activity)
                    self.activity = nil
                }
                result.stage = closed ? "shutdown" : "stopped"
                result.childrenJoined = true
            case "testOutbounds":
                guard !closed, !applyBusy, !coreRecoveryBusy,
                      let expectedEffective = effective,
                      let activeWorker = worker,
                      activeWorker.running else {
                    throw NativeRuntimeFailure("noEffectiveWorker", "核心尚未啟動或正在切換，無法執行節點連通性測試")
                }
                guard let connectivityRequest = request.connectivityRequest else {
                    throw NativeRuntimeFailure("invalidConnectivityRequest", "缺少節點連通性測試請求")
                }
                try CoreWorkerSession.validateConnectivityRequest(connectivityRequest)
                let expectedWorkerID = activeWorker.instanceID
                let results: [NativeNodeConnectivityResult]
                if let sessionWorker = activeWorker as? CoreWorkerSession {
                    results = try await sessionWorker.testOutbounds(
                        tags: connectivityRequest.tags,
                        testURL: connectivityRequest.testURL,
                        timeoutMs: connectivityRequest.timeoutMs
                    )
                } else if let tunWorker = activeWorker as? NativeTUNWorker {
                    results = try await tunOrchestrator.testOutbounds(
                        tags: connectivityRequest.tags,
                        testURL: connectivityRequest.testURL,
                        timeoutMs: connectivityRequest.timeoutMs,
                        worker: tunWorker.instanceID
                    )
                } else {
                    throw NativeRuntimeFailure("unsupportedBackend", "目前核心啟動模式不支援節點雙輪連通性基準測試")
                }
                guard !closed, !applyBusy, !coreRecoveryBusy,
                      effective == expectedEffective,
                      let postWorker = worker,
                      postWorker.instanceID == expectedWorkerID,
                      postWorker.running else {
                    throw NativeRuntimeFailure("cancelled", "測速期間核心已切換或停止，捨棄過時連通性結果")
                }
                result = view(request, "tested", identity)
                result.connectivityResults = results
                result.childrenJoined = true
            default:
                throw NativeRuntimeFailure("unknownCommand", "原生通道沒有此 command")
            }
        } catch {
            if let preparation = error as? NativeCorePreparationFailure {
                result.failedStartupChildren = (result.failedStartupChildren ?? []) + [
                    NativeRuntimeStartupFailure(
                        sessionID: request.sessionID,
                        operationID: request.operationID,
                        snapshotID: request.snapshotID,
                        phase: "coldCheckPreparation",
                        evidence: NativeStartupCleanup(
                            failureCode: preparation.cause.code,
                            child: nil,
                            execution: nil,
                            cleanup: preparation.cleanup
                        )
                    )
                ]
                result.childrenJoined = preparation.cleanup.confirmed
                result.stage = preparation.cleanup.confirmed ? "checkFailed" : "recoveryRequired"
            }
            let failure = (error as? NativeCorePreparationFailure)?.cause
                ?? (error as? NativeRuntimeFailure)
                ?? NativeRuntimeFailure("unavailable", String(describing: error))
            result.code = failure.code
            result.message = failure.message
            if failure.code == "cancelled", result.stage == "beforeStop" {
                result.stage = "cancelledComplete"
                result.childrenJoined = true
            }
        }

        await releaseRetired()
        if !["testOutbounds", "tunHealth", "tunRepair", "wakeNotify"].contains(request.command) {
            result.tun = await tunOrchestrator.resetSummaryForReceipt()
        } else if request.command != "testOutbounds", result.tun == nil {
            result.tun = await tunOrchestrator.resetSummaryForReceipt()
        }
        await attachCoreResponsibility(&result, requiresClean: ["stop", "shutdown"].contains(request.command))
        if let lifecycle {
            if result.code == nil, ["effective", "runningReadinessUnknown"].contains(result.stage) {
                var pending = NativeScriptReply(id: request.operationID)
                pending.code = "lifecyclePending"
                pending.message = "Core已提交，原腳本批次仍在銜接；只回讀原operation"
                pending.data = try? NativeWire.canonical(
                    NativeScriptLifecycleReceipt(
                        header: lifecycle.transfer.header,
                        preparation: lifecycle.id,
                        state: "postCommitPending",
                        trigger: lifecycle.trigger.rawValue
                    )
                )
                result.script = pending
                store(result)
            }
            result.script = await finishNativeLifecycle(
                lifecycle,
                request: request,
                identity: identity,
                core: result,
                preservedAcrossReload: preservedScriptsForLifecycle
            )
        }
        if ["stop", "shutdown", "selectComposition"].contains(request.command), result.code == nil {
            lifecyclePreparation = nil
        }
        if request.command == "apply", result.code != nil,
           lifecycle == nil,
           let prepared = lifecyclePreparation,
           prepared.pages.header.applyOperationID == request.operationID {
            lifecyclePreparation = nil
            if result.script == nil {
                let joined = !scriptsRetiring && scriptInitialization == nil && (scriptOwner == nil || (effective != nil && worker?.running == true))
                var scriptReply = NativeScriptReply(id: request.operationID)
                scriptReply.complete = false
                scriptReply.code = "lifecycleCoreUnknown"
                scriptReply.message = result.message
                scriptReply.joined = joined
                let trigger: NativeAutomationTrigger = (worker?.running == true ? .profileReloaded : .engineStarted)
                scriptReply.data = try? NativeWire.canonical(
                    NativeScriptLifecycleReceipt(
                        header: prepared.pages.header,
                        preparation: prepared.pages.id,
                        state: joined ? "failedBeforeDispatch" : "outcomeUnknownNoReplay",
                        trigger: trigger.rawValue
                    )
                )
                result.script = scriptReply
            }
        }
        result.ownedBytes = ownedBytes
        if result.notifications == nil {
            let notes = await drainPendingNotifications()
            if !notes.isEmpty { result.notifications = notes }
        }
        let returned = scriptReceipt(result)
        if ["testOutbounds", "tunHealth", "tunStatus", "wakeNotify", "notifications"].contains(request.command) {
            return returned
        }
        if ["release", "stop", "shutdown"].contains(request.command) || fingerprints[request.operationID] != nil {
            store(returned)
        } else {
            fingerprints[request.operationID] = request.fingerprint
            store(returned)
        }
        return returned
    }

    // MARK: - Helpers

    private func handleQuery(_ request: NativeControl, identity: NativeConnectionIdentity) async -> NativeRuntimeReceipt {
        if let target = request.targetOperationID {
            guard var existing = receipts[target] else {
                var fail = view(request, "rejected", identity)
                fail.code = "outcomeUnknown"
                fail.message = "owner 沒有該 operation 回條，禁止盲目重送套用"
                return scriptReceipt(fail)
            }
            existing.originalSessionID = existing.sessionID
            existing.originalOperationID = existing.operationID
            existing.sessionID = request.sessionID
            existing.operationID = request.operationID
            if let receipt = await coreCoordinator.checkReceipt(for: target) {
                existing.check = receipt
            }
            existing.currentWorker = worker?.receipt()
            existing.currentSnapshotID = effective
            existing.currentSourceDigest = effective.flatMap { leases[$0]?.descriptor.coreDigest }
            await attachCoreResponsibility(&existing)
            return scriptReceipt(existing)
        }
        var result = view(
            request,
            closed ? "shutdown"
                : applyBusy ? "applying"
                : worker?.running == true ? (worker?.receipt().ready == true ? "effective" : "runningReadinessUnknown")
                : effective == nil ? "idle" : "workerExited",
            identity
        )
        result.snapshotID = effective
        result.worker = worker?.receipt()
        if let effective, let lease = leases[effective] {
            applyDescriptor(lease.descriptor, to: &result)
        }
        if let tunWorker = worker as? NativeTUNWorker {
            result.tun = tunWorker.link.last
            if let failure = tunWorker.failure {
                result.code = failure.code
                result.message = failure.message
                result.stage = "tunOutcomeUnknown"
            }
        }
        if effective != nil && worker?.running != true {
            result.code = "workerExited"
            result.message = "核心已退出；執行與觀測狀態未知"
        }
        await attachCoreResponsibility(&result, statusQuery: true)
        return scriptReceipt(result)
    }

    private func handleCancel(_ request: NativeControl, identity: NativeConnectionIdentity) async -> NativeRuntimeReceipt {
        guard let target = request.targetOperationID else {
            var fail = view(request, "rejected", identity)
            fail.code = "operationIdentity"
            fail.message = "取消缺少原 operation"
            return scriptReceipt(fail)
        }
        guard let original = receipts[target], original.sessionID == request.sessionID else {
            var fail = view(request, "rejected", identity)
            fail.code = "operationIdentity"
            fail.message = "找不到此 session 的原 operation，尚未確認取消"
            return scriptReceipt(fail)
        }
        if original.stage == "effective" || original.stage == "runningReadinessUnknown" {
            var committed = original
            committed.originalOperationID = original.operationID
            committed.originalSessionID = original.sessionID
            committed.operationID = request.operationID
            committed.currentWorker = worker?.receipt()
            committed.currentSnapshotID = effective
            committed.currentSourceDigest = effective.flatMap { leases[$0]?.descriptor.coreDigest }
            committed.cancellationAccepted = false
            committed.childrenJoined = false
            committed.message = "此 operation 已提交；請查詢目前 owner 狀態或明確停止"
            return scriptReceipt(committed)
        }
        if let token = cancellations[target] { token.cancel() }
        await coreCoordinator.cancelChecks(for: target)
        if uploads[target] != nil { discardUpload(target) }
        let ids = transfers.filter { $0.value.operationID == target && $0.value.connectionID == identity.id }.map(\.key)
        for id in ids { transfers[id] = nil }
        metadata = metadata.filter { $0.value.operationID != target || $0.value.sessionID != request.sessionID }
        if lifecyclePreparation?.pages.header.applyOperationID == target {
            lifecyclePreparation = nil
        }
        if cancellations[target] == nil {
            let pending = leases.filter {
                ($0.value.operationID == target || $0.key == original.snapshotID) &&
                $0.key != effective && !applyingLeases.contains($0.key) && !checkingLeases.contains($0.key)
            }.map(\.key)
            for id in pending {
                leases[id] = nil
                checked.remove(id)
            }
        }
        var result = view(request, cancellations[target] == nil ? "cancelledComplete" : "cancellationAccepted", identity)
        result.cancellationAccepted = true
        result.childrenJoined = cancellations[target] == nil
        if var old = receipts[target], cancellations[target] == nil {
            old.stage = "cancelledComplete"
            old.cancellationAccepted = true
            old.childrenJoined = true
            await attachCoreResponsibility(&old)
            old.ownedBytes = ownedBytes
            store(old)
        }
        await attachCoreResponsibility(&result)
        return scriptReceipt(result)
    }

    private func handleScriptCommand(
        _ script: NativeScriptRequest,
        identity: NativeConnectionIdentity,
        sessionID: UUID
    ) async throws -> NativeScriptReply {
        if ["prepareLifecycle", "lifecycleItemBegin", "lifecycleItemInput", "lifecycleItemSeal",
            "commitLifecycle", "discardLifecycle", "queryLifecycle"].contains(script.command) {
            return try prepareNativeLifecycle(script, identity: identity, session: sessionID)
        }
        let readback = ["query", "result", "logs", "panels"].contains(script.command)
        let lifecycleReadback = ["query", "result", "logs"].contains(script.command) ||
            (script.command == "panels" && script.panelOpen != true && script.sourceID == nil)
        guard (lifecycleTransition == nil && lifecyclePreparation == nil) || lifecycleReadback else {
            throw NativeRuntimeFailure("lifecycleBusy", "原批次準備／銜接中；只回讀原責任")
        }
        if !lifecycleReadback { scriptMutationsInFlight += 1 }
        defer { if !lifecycleReadback { scriptMutationsInFlight -= 1 } }
        guard (!closed && !scriptsRetiring) || (readback && scriptOwner != nil),
              !compositionBusy,
              let contents = compositionContents,
              let sha = manifest.scriptWorkerSHA256 else {
            throw NativeRuntimeFailure("scriptUnavailable", "本組合未包含固定隔離 ScriptWorker 或正在退役")
        }
        if scriptOwner == nil {
            guard scriptInitialization == nil else {
                throw NativeRuntimeFailure("scriptInitializing", "同一腳本 owner 正在初始化；請回讀原責任")
            }
            guard let root = script.root else {
                throw NativeRuntimeFailure("scriptRoot", "需明示目前原生資料根")
            }
            try NativeFiles.verify(root)
            let pin = try NativeCodePin.inspect(
                contents.appendingPathComponent("Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker"),
                expectedSHA256: sha
            )
            let initialization = UUID()
            scriptInitialization = initialization
            defer { if scriptInitialization == initialization { scriptInitialization = nil } }

            let next = try await NativeScriptOwner(
                root: root,
                pin: pin,
                validate: { [weak self] binding in
                    guard let self else { throw NativeRuntimeFailure("scriptRetired", "原生 owner 已離開") }
                    try await self.validateScriptBinding(binding)
                },
                control: { [weak self] data, run in
                    await self?.nativeScriptControl(data, run: run) ?? Data("{\"error\":\"native-owner-offline\"}".utf8)
                },
                network: { [weak self] binding in
                    guard let self else { throw NativeRuntimeFailure("scriptRetired", "原生網路 owner 已離開") }
                    return try await self.scriptNetworkContext(binding)
                }
            )
            await next.configureReadinessListener { [weak self] binding, condition in
                guard let self else { throw NativeRuntimeFailure("scriptRetired", "原生就緒 owner 已離開") }
                return try await self.scriptReadinessListener(binding, condition: condition)
            }
            guard !closed, !scriptsRetiring, scriptOwner == nil else {
                if !(await next.retire()) {
                    scriptOwner = next
                    scriptRoot = root
                    scriptsRetiring = true
                }
                throw NativeRuntimeFailure("scriptRetired", "初始化後基準已變更；未回收的原 owner 持續保留")
            }
            scriptOwner = next
            scriptRoot = root
        }
        guard script.root == nil || script.root == scriptRoot else {
            throw NativeRuntimeFailure("scriptRootChanged", "執行資料根不可隱式改變")
        }
        return await scriptOwner!.handle(script)
    }

    private func prepareNativeLifecycle(
        _ request: NativeScriptRequest,
        identity: NativeConnectionIdentity,
        session: UUID
    ) throws -> NativeScriptReply {
        guard !closed, !scriptsRetiring, !compositionBusy, !coreRecoveryBusy, !applyBusy,
              lifecycleTransition == nil, scriptMutationsInFlight == 0,
              manifest.scriptWorkerSHA256 != nil,
              let root = request.root else {
            throw NativeRuntimeFailure("lifecycleUnavailable", "目前原責任／準備基準不明")
        }
        try NativeFiles.verify(root)
        var reply = NativeScriptReply(id: request.id)
        if request.command == "prepareLifecycle" {
            guard lifecyclePreparation == nil, let data = request.data else {
                throw NativeRuntimeFailure("lifecyclePreparationRetained", "原批次仍保留；只回讀原ID")
            }
            let header = try NativeWire.decode(NativeScriptLifecycleHeader.self, data)
            try header.verify()
            guard fingerprints[header.applyOperationID] == nil,
                  checked.contains(header.snapshotID),
                  let lease = leases[header.snapshotID],
                  lease.descriptor.revision == header.revision,
                  manifest.manifestDigest == header.manifestDigest else {
                throw NativeRuntimeFailure("lifecycleBatchIdentity", "原 checked snapshot／operation 已失效")
            }
            guard scriptRoot == nil || scriptRoot == root else {
                throw NativeRuntimeFailure("scriptRootChanged", "資料根不可隱式改變")
            }
            lifecyclePreparation = LifecyclePreparation(
                connectionID: identity.id,
                sessionID: session,
                root: root,
                pages: try NativeScriptLifecyclePreparation(id: request.id, header: header)
            )
            reply.complete = true
            return reply
        }
        guard var prepared = lifecyclePreparation,
              prepared.connectionID == identity.id,
              prepared.sessionID == session,
              prepared.root == root else {
            throw NativeRuntimeFailure("lifecyclePreparationUnknown", "沒有同一 owner／session／root 的原準備；不重送")
        }
        let header = prepared.pages.header
        guard checked.contains(header.snapshotID),
              leases[header.snapshotID]?.descriptor.revision == header.revision,
              manifest.manifestDigest == header.manifestDigest else {
            throw NativeRuntimeFailure("lifecycleBatchIdentity", "原批次基準已失效；保留原準備")
        }
        switch request.command {
        case "lifecycleItemBegin":
            guard let data = request.data else { throw NativeRuntimeFailure("lifecyclePageIdentity", "缺原來源頁 header") }
            try prepared.pages.begin(id: request.id, header: NativeWire.decode(NativeScriptLifecycleItemHeader.self, data))
            reply.nextOffset = 0
        case "lifecycleItemInput":
            guard let id = request.runID, let offset = request.offset, let data = request.data else {
                throw NativeRuntimeFailure("lifecyclePageIdentity", "缺原頁")
            }
            reply.nextOffset = try prepared.pages.input(id: id, offset: offset, bytes: data)
        case "lifecycleItemSeal":
            guard let id = request.runID else { throw NativeRuntimeFailure("lifecyclePageIdentity", "缺原 upload") }
            try prepared.pages.seal(id: id)
            reply.complete = true
        case "commitLifecycle":
            guard request.runID == prepared.pages.id else { throw NativeRuntimeFailure("lifecycleBatchIdentity", "缺原 preparation") }
            try prepared.pages.commit()
            reply.complete = true
        case "discardLifecycle":
            guard request.runID == prepared.pages.id else { throw NativeRuntimeFailure("lifecycleBatchIdentity", "缺原 preparation") }
            lifecyclePreparation = nil
            reply.complete = true
            return reply
        case "queryLifecycle":
            guard request.runID == prepared.pages.id else { throw NativeRuntimeFailure("lifecycleBatchIdentity", "缺原 preparation") }
            reply.complete = prepared.pages.committed
        default:
            throw NativeRuntimeFailure("scriptMethodUnsupported", "沒有此局部準備操作")
        }
        reply.data = try NativeWire.canonical(
            NativeScriptLifecycleReceipt(
                header: header,
                preparation: prepared.pages.id,
                state: prepared.pages.committed ? "prepared" : "receiving",
                sources: prepared.pages.entries.map { $0.choice.definition.sourceID }
            )
        )
        lifecyclePreparation = prepared
        return reply
    }

    private func finishNativeLifecycle(
        _ pending: (id: UUID, transfer: NativeScriptLifecycleTransfer, trigger: NativeAutomationTrigger, consumption: NativeScriptLifecycleConsumption),
        request: NativeControl,
        identity: NativeConnectionIdentity,
        core: NativeRuntimeReceipt,
        preservedAcrossReload: Bool = false
    ) async -> NativeScriptReply {
        var reply = NativeScriptReply(id: request.operationID)
        let transfer = pending.transfer
        var binding: NativeScriptBinding?
        var created: NativeScriptOwner?
        var dispatchAttempted = false
        func detail(_ state: String) throws -> Data {
            try NativeWire.canonical(
                NativeScriptLifecycleReceipt(
                    header: transfer.header,
                    preparation: pending.id,
                    state: state,
                    trigger: pending.trigger.rawValue,
                    binding: binding,
                    sources: reply.activeSources,
                    runs: reply.runIDs
                )
            )
        }
        do {
            guard core.successful, core.stage == "effective", lifecycleTransition == request.operationID,
                  !closed, !scriptsRetiring, effective == transfer.header.snapshotID,
                  manifest.manifestDigest == transfer.header.manifestDigest,
                  let worker, worker.running else {
                throw NativeRuntimeFailure("lifecycleCoreUnknown", "Core 未成功提交／readiness UNKNOWN；此事件不派送")
            }
            let current = worker.receipt()
            let proof = worker.executionBinding()
            guard current.ready, current.alive, !current.reaped,
                  proof.state == "kernelObservedCurrent", proof.reason.isEmpty,
                  proof.executionVersion != nil, proof.matches(current) else {
                throw NativeRuntimeFailure("lifecycleCoreUnknown", "新 Core readiness／kernel 身分尚未驗明；不重播")
            }
            binding = NativeScriptBinding(api: try apiBinding(), manifestDigest: manifest.manifestDigest)
            try NativeFiles.verify(transfer.root)
            if transfer.entries.isEmpty {
                reply.complete = true
                reply.data = try detail("closedEmpty")
                return reply
            }
            if preservedAcrossReload {
                try validateNativeLifecycle(binding!, root: transfer.root, operation: request.operationID)
                guard lifecycleTransition == request.operationID,
                      !scriptsRetiring,
                      let owner = scriptOwner,
                      scriptRoot == transfer.root else {
                    throw NativeRuntimeFailure("lifecycleOwnerUnknown", "熱重載保留之原 script owner 不可用；不建立替代者")
                }
                created = owner
                try await owner.rebindActiveScripts(to: binding!)
            } else {
                var initialize = NativeScriptRequest("query")
                initialize.root = transfer.root
                var controlReq = NativeControl("scripts", sessionID: request.sessionID)
                controlReq.script = initialize
                let initialized = await self.control(controlReq, identity: identity)
                try validateNativeLifecycle(binding!, root: transfer.root, operation: request.operationID)
                guard lifecycleTransition == request.operationID, initialized.successful,
                      initialized.script?.complete == true, let owner = scriptOwner, scriptRoot == transfer.root else {
                    throw NativeRuntimeFailure("lifecycleOwnerUnknown", "原 script owner 建立未確認；不建立替代者")
                }
                created = owner
                try await owner.restoreLifecycle(transfer.entries, binding: binding!, operation: request.operationID)
            }
            try validateNativeLifecycle(binding!, root: transfer.root, operation: request.operationID)
            guard lifecycleTransition == request.operationID, let owner = created, scriptOwner === owner else {
                throw NativeRuntimeFailure("lifecycleRetired", "整批恢復 await 後 owner 已改變")
            }
            dispatchAttempted = true
            reply = try await owner.dispatchLifecycle(
                pending.trigger,
                eventID: request.operationID,
                binding: binding!,
                allowActiveLifetime: preservedAcrossReload
            )
            try validateNativeLifecycle(binding!, root: transfer.root, operation: request.operationID)
            guard lifecycleTransition == request.operationID, scriptOwner === owner else {
                throw NativeRuntimeFailure("lifecycleRetired", "派送 await 後 owner 已改變；不重播")
            }
            reply.data = try detail("dispatched")
            return reply
        } catch {
            let failure = (error as? NativeRuntimeFailure) ?? NativeRuntimeFailure("lifecycleRestoreUnknown", String(describing: error))
            reply.complete = false
            reply.code = failure.code
            reply.message = failure.message
            if created != nil || scriptOwner != nil {
                reply.joined = await retireNativeScripts()
            }
            reply.activeSources = []
            let retiredNoDispatch = NativeScriptLifecycleEmptyTerminal.retiredOwnerNoDispatch(
                created: created != nil,
                dispatchAttempted: dispatchAttempted,
                joined: reply.joined
            )
            let responsibility = NativeScriptLifecycleResponsibility(
                closed: closed,
                hasOwner: scriptOwner != nil,
                hasRoot: scriptRoot != nil,
                initializing: scriptInitialization != nil,
                retiring: scriptsRetiring,
                mutationsInFlight: scriptMutationsInFlight,
                hasPreparation: lifecyclePreparation != nil,
                created: created != nil,
                dispatchAttempted: dispatchAttempted
            )
            var emptyNoDispatch = false
            if pending.id == pending.consumption.preparationID,
               lifecycleTransition == request.operationID,
               (try? NativeFiles.verify(transfer.root)) != nil {
                emptyNoDispatch = pending.consumption.confirmsEmptyNoDispatch(
                    transfer: transfer,
                    connectionID: identity.id,
                    sessionID: sessions[identity.id] ?? request.sessionID,
                    ownerEpoch: runtimeOwnerID,
                    operationID: request.operationID,
                    transitionToken: lifecycleTransitionToken,
                    snapshotID: effective,
                    revision: effective.flatMap { leases[$0]?.descriptor.revision },
                    manifestDigest: manifest.manifestDigest,
                    failureCode: failure.code,
                    core: core,
                    current: worker?.receipt(),
                    execution: worker?.executionBinding(),
                    responsibility: responsibility
                )
            }
            let preDispatchCoreFailureNoDispatch = !dispatchAttempted
                && created == nil
                && responsibility.absent
                && !core.successful
                && NativeScriptLifecycleEmptyTerminal.preDispatchFailureStages.contains(core.stage)
                && lifecycleTransition == request.operationID
            if emptyNoDispatch || preDispatchCoreFailureNoDispatch { reply.joined = true }
            reply.data = try? detail((retiredNoDispatch || emptyNoDispatch || preDispatchCoreFailureNoDispatch) ? "failedBeforeDispatch" : "outcomeUnknownNoReplay")
            return reply
        }
    }

    private func apiBinding() throws -> NativeAPIBinding {
        guard !closed, !applyBusy, !compositionBusy, !coreRecoveryBusy,
              let effective, let snapshot = leases[effective], let worker, worker.running else {
            throw NativeRuntimeFailure("noEffectiveWorker", "核心尚未執行或正在切換，觀察資料未知")
        }
        return NativeAPIBinding(
            snapshotID: effective,
            workerID: worker.instanceID,
            revision: snapshot.descriptor.revision,
            sourceDigest: snapshot.descriptor.coreDigest
        )
    }

    private func validateNativeLifecycle(_ binding: NativeScriptBinding, root: NativeDirectoryPin, operation: UUID) throws {
        try validateScriptBinding(binding)
        try NativeFiles.verify(root)
        guard lifecycleTransition == operation, let worker, worker.running else {
            throw NativeRuntimeFailure("lifecycleRetired", "原 post-commit 基準已退役")
        }
        let current = worker.receipt()
        let proof = worker.executionBinding()
        guard current.ready, current.alive, !current.reaped,
              proof.state == "kernelObservedCurrent", proof.reason.isEmpty,
              proof.executionVersion != nil, proof.matches(current) else {
            throw NativeRuntimeFailure("lifecycleCoreUnknown", "await 後原 Core readiness／kernel 身分未知；不重播")
        }
    }

    private func validateScriptBinding(_ binding: NativeScriptBinding) throws {
        guard !scriptsRetiring, try apiBinding() == binding.api, binding.manifestDigest == manifest.manifestDigest else {
            throw NativeRuntimeFailure("scriptBindingExpired", "原生文件／revision／有效快照／worker／組合已變更")
        }
    }

    private func retireNativeScripts() async -> Bool {
        scriptsRetiring = true
        while scriptInitialization != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        if let scriptOwner, !(await scriptOwner.retire()) {
            return false
        }
        scriptOwner = nil
        scriptRoot = nil
        scriptsRetiring = false
        return true
    }

    private func scriptNetworkContext(_ binding: NativeScriptBinding) async throws -> NativeScriptBrokerConfiguration? {
        try validateScriptBinding(binding)
        guard let id = effective, let lease = leases[id], let worker else {
            throw NativeRuntimeFailure("scriptBindingExpired", "實際 current worker 缺失")
        }
        try (workerPin ?? corePin).revalidate()
        let current = worker.receipt()
        let execution = worker.executionBinding()
        guard execution.state == "kernelObservedCurrent", execution.reason.isEmpty,
              execution.executionVersion != nil, execution.matches(current), current.alive, !current.reaped else {
            throw NativeRuntimeFailure("scriptWorkerIdentityUnknown", "原 current worker kernel 身分尚未確認")
        }
        guard let broker = try NativeScriptBrokerConfiguration.inspect(lease.bytes, descriptor: lease.descriptor) else { return nil }
        _ = try broker.listener(in: await worker.ownedTCPListeners())
        return broker
    }

    private func scriptReadinessListener(_ binding: NativeScriptBinding, condition: NativeScriptReadiness) async throws -> NativeScriptReadinessListener {
        try validateScriptBinding(binding)
        guard let id = effective, let lease = leases[id], let worker else {
            throw NativeRuntimeFailure("scriptReadinessBindingExpired", "就緒的實際 current worker 缺失")
        }
        try (workerPin ?? corePin).revalidate()
        let current = worker.receipt()
        let execution = worker.executionBinding()
        guard execution.state == "kernelObservedCurrent", execution.reason.isEmpty,
              execution.executionVersion != nil, execution.matches(current), current.alive, !current.reaped,
              current.inputSHA256 == lease.descriptor.coreDigest,
              current.inputLength == UInt64(lease.bytes.count) else {
            throw NativeRuntimeFailure("scriptReadinessIdentityUnknown", "原核心 kernel／完整實際配置身分未確認")
        }
        let dns = condition.kind == "dns"
        let target = try NativeScriptReadinessConfiguration.target(condition.target, dns: dns)
        var declared = try NativeScriptReadinessConfiguration.inlets(lease.bytes, dns: dns)
        if !dns, let tag = condition.policy, !tag.isEmpty {
            declared = declared.filter { $0.0 == tag }
        }
        let sockets = try await worker.ownedTCPListeners()
        let candidates = sockets.filter { socket in
            declared.contains { $0.1.matches(socket) } &&
                (target.map { $0.port == socket.port && $0.host == NativeAPIEndpoints.canonicalIP(socket.connectHost) } ?? true)
        }.sorted { $0.identity < $1.identity }
        guard let listener = candidates.first, !dns || candidates.count == 1, target == nil || candidates.count == 1 else {
            throw NativeRuntimeFailure("scriptReadinessListenerUnknown", "就緒入口未唯一對上原配置與 current 核心 socket")
        }
        let context = NativeScriptReadinessListener(worker: worker, socket: listener, process: current, execution: execution)
        try await context.verify()
        try validateScriptBinding(binding)
        return context
    }

    private func nativeScriptControl(_ data: Data, run: ScriptRunIdentity) async -> Data {
        func reply(_ object: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)) ?? Data()
        }
        guard let scriptOwner, let binding = await scriptOwner.binding(run) else {
            return reply(["error": "script-run-retired"])
        }
        do {
            try validateScriptBinding(binding)
        } catch {
            return reply(["error": "script-binding-expired"])
        }
        return reply(["error": "native-control-not-mapped"])
    }

    private func stopWorkerConfirmed(_ owned: any NativeWorker) async throws -> NativeProcessReceipt {
        if let tunWorker = owned as? NativeTUNWorker {
            return try await tunOrchestrator.stopWorkerAndReconcile(tunWorker)
        }
        return try await NativeWorkerStop.confirmed(owned)
    }

    private func lease(_ request: NativeControl) throws -> (UUID, Lease) {
        guard let id = request.snapshotID,
              let lease = leases[id],
              request.expectedRevision == lease.descriptor.revision,
              latest[lease.descriptor.revision.documentID] == lease.descriptor.revision,
              lease.descriptor.coreManifestDigest == manifest.manifestDigest else {
            throw NativeRuntimeFailure("staleSnapshot", "revision／核心／資產基準已改變，請重新 check")
        }
        try NativeRuntimeResources.verifySource(lease.bytes, descriptor: lease.descriptor)
        try NativeFiles.verifyAssets(lease.descriptor, outputObservations: Array(outputObservations.values))
        try corePin.revalidate()
        return (id, lease)
    }

    private func captureOutputs(_ descriptor: NativeSnapshotDescriptor, operationID: UUID, process: NativeProcessReceipt) throws -> [NativeCoreOutputObservation] {
        var values: [NativeCoreOutputObservation] = []
        for output in descriptor.coreOutputs ?? [] {
            if let prior = outputObservations[output.fingerprint], prior.fileIdentity != nil, let base = descriptor.workDirectorySelection {
                try output.verify(nativePath: try JSONDecoder().decode(String.self, from: output.originalLexeme), workDirectory: base, observed: prior)
            }
            let value = try output.observeAfterCore(
                operationID: operationID,
                processID: process.pid,
                processInstanceID: process.instanceID,
                executableDigest: process.executableSHA256
            )
            outputObservations[output.fingerprint] = value
            values.append(value)
        }
        return values
    }

    private func releaseRetired() async {
        for id in Array(retiredLeases) where id != effective && !checkingLeases.contains(id) && !applyingLeases.contains(id) {
            leases[id] = nil
            checked.remove(id)
            retiredLeases.remove(id)
        }
    }

    private func upload(_ request: NativeControl, _ identity: NativeConnectionIdentity) throws -> Upload? {
        guard let root = request.parentOperationID else { return nil }
        guard let group = uploads[root], group.connectionID == identity.id, group.sessionID == request.sessionID else {
            throw NativeRuntimeFailure("uploadClosed", "上傳已取消／過期或不屬於此 authenticated connection")
        }
        return group
    }

    private func discardUpload(_ root: UUID) {
        let operations = Set(transfers.values.filter { $0.parentOperationID == root }.map(\.operationID)).union([root])
        transfers = transfers.filter { !operations.contains($0.value.operationID) }
        metadata = metadata.filter { !operations.contains($0.value.operationID) }
        uploads[root] = nil
    }

    private func descriptorBytes(_ descriptor: NativeSnapshotDescriptor?) -> UInt64 {
        descriptor.map { UInt64((try! NativeWire.canonical($0)).count) } ?? 0
    }

    private var ownedBytes: UInt64 {
        transfers.values.reduce(0) { $0 + UInt64($1.bytes.count) + UInt64($1.chunks.count) * 192 + descriptorBytes($1.descriptor) }
            + leases.values.reduce(0) { $0 + UInt64($1.bytes.count) + descriptorBytes($1.descriptor) }
            + metadata.values.reduce(0) { $0 + descriptorBytes($1.descriptor) }
    }

    private func applyDescriptor(_ descriptor: NativeSnapshotDescriptor, to result: inout NativeRuntimeReceipt) {
        result.descriptor = descriptor
        result.descriptorRevision = descriptor.revision
        result.descriptorByteCount = descriptor.byteCount
        result.descriptorSourceDigest = descriptor.sourceDigest
        result.descriptorDirectory = descriptor.directory
        result.descriptorFingerprint = descriptor.fingerprint
        result.assetCount = descriptor.assets.count
        result.listenerCount = descriptor.listeners.count
    }

    private func view(_ request: NativeControl, _ stage: String, _ identity: NativeConnectionIdentity) -> NativeRuntimeReceipt {
        var result = NativeRuntimeReceipt(sessionID: request.sessionID, operationID: request.operationID, stage: stage)
        result.byteBudget = budget
        result.ownedBytes = ownedBytes
        result.agentPID = ProcessInfo.processInfo.processIdentifier
        result.fileDescriptorBudget = manifest.fileDescriptorBudget
        result.retainedReceiptBytes = retainedReceiptBytes
        result.peerPID = identity.peerPID
        result.effectiveUID = identity.effectiveUID
        result.peerRequirement = identity.peerRequirement
        result.serviceRequirement = identity.serviceRequirement
        result.manifestDigest = manifest.manifestDigest
        result.snapshotID = request.snapshotID
        result.transferID = request.transferID
        result.ownerEpoch = runtimeOwnerID
        result.executionBinding = worker?.executionBinding()
        return result
    }

    private func bindingReceipt(_ input: NativeRuntimeReceipt) -> NativeRuntimeReceipt {
        var result = input
        let rawObservation = worker?.executionBinding()
        let current = worker?.receipt()
        let observed: NativeExecutionBinding?
        if let current, let rawObservation, rawObservation.matches(current),
           rawObservation.state == "unknown" || (current.alive ? rawObservation.state == "kernelObservedCurrent" : rawObservation.state == "kernelObservedRetired") {
            observed = rawObservation
        } else {
            observed = current.map { .unknown($0, reason: "owned execution changed while producing receipt") }
        }
        if let current, result.worker?.instanceID == current.instanceID { result.worker = current }
        if let current, result.priorWorker?.instanceID == current.instanceID { result.priorWorker = current }
        result.currentWorker = current
        result.currentExecutionBinding = observed
        result.currentSnapshotID = effective
        result.currentSourceDigest = effective.flatMap { leases[$0]?.descriptor.coreDigest }
        func paired(_ receipt: NativeProcessReceipt?, _ previous: NativeExecutionBinding?) -> NativeExecutionBinding? {
            guard let receipt else { return nil }
            if let current, let observed, current.instanceID == receipt.instanceID, observed.matches(receipt) { return observed }
            if !receipt.alive, let previous, previous.matches(receipt), previous.state == "kernelObservedRetired" { return previous }
            return .unknown(receipt, reason: "reported child has no matching fresh owned execution; current owner proof is separate")
        }
        result.executionBinding = paired(result.worker, result.executionBinding)
        result.priorExecutionBinding = paired(result.priorWorker, result.priorExecutionBinding)
        return result
    }

    private func scriptReceipt(_ input: NativeRuntimeReceipt) -> NativeRuntimeReceipt {
        var result = bindingReceipt(input)
        result.scriptResponsibilityRetained = scriptsRetiring ? true : nil
        if scriptsRetiring {
            result.childrenJoined = false
            if result.code == nil {
                result.code = "scriptCleanupOutcomeUnknown"
                result.message = "原 ScriptWorker／callback／持久排程責任尚未確認；保留原 owner，禁止替換"
            }
        }
        return result
    }

    private func attachCoreResponsibility(
        _ result: inout NativeRuntimeReceipt,
        statusQuery: Bool = false,
        requiresClean: Bool = false
    ) async {
        let claim = NativeCoreArbiter.shared.observation(ownerID: runtimeOwnerID)
        let checkingChildren = await coreCoordinator.checkingChildrenIDs()
        let hasDeadChecks = await coreCoordinator.hasRunningChecks()
        guard claim != nil || !checkingChildren.isEmpty else {
            result.coreResponsibility = nil
            return
        }
        let state = hasDeadChecks ? "unknown" : (claim?.state ?? "checking")
        let responsibility = NativeRuntimeCoreResponsibility(
            claim: claim,
            retainedChildren: [],
            checkingChildren: checkingChildren,
            state: state
        )
        result.coreResponsibility = responsibility
        result.childrenJoined = false
        if requiresClean || (statusQuery && (closed || responsibility.state == "unknown")) {
            result.stage = closed ? "shutdownRecoveryRequired" : "recoveryRequired"
            result.code = result.code ?? "cleanupOutcomeUnknown"
            result.message = result.message ?? "原核心／子程序責任尚未確認回收；保留原 binding，禁止替代"
        } else if statusQuery && worker == nil {
            result.stage = responsibility.state == "prepared" ? "corePrepared" : responsibility.state == "owned" ? "coreOwned" : "checking"
            if responsibility.state != "checking" {
                result.code = result.code ?? "coreResponsibilityRetained"
                result.message = result.message ?? "此 runtime 仍持有原核心責任，尚無已提交 worker handle"
            }
        }
    }

    private func store(_ receipt: NativeRuntimeReceipt) {
        let summary = NativeWire.summary(receipt)
        let size = UInt64((try? NativeWire.canonical(summary).count) ?? 4096)
        if receipts[receipt.operationID] != nil, let previous = receiptSizes[receipt.operationID] {
            retainedReceiptBytes -= min(retainedReceiptBytes, previous)
            order.removeAll { $0 == receipt.operationID }
        }
        receipts[receipt.operationID] = summary
        receiptSizes[receipt.operationID] = size
        retainedReceiptBytes += size
        order.append(receipt.operationID)
        let pinned = Set(cancellations.keys)
            .union(uploads.keys)
            .union(transfers.values.map(\.operationID))
            .union(effective.flatMap { leases[$0]?.descriptor.revision.documentID }.map { _ in [] } ?? [])
        while receipts.count > 128 || retainedReceiptBytes > 2 * 1024 * 1024 {
            guard let evict = order.first(where: { !pinned.contains($0) && $0 != receipt.operationID }) else { break }
            order.removeAll { $0 == evict }
            receipts[evict] = nil
            fingerprints[evict] = nil
            if let oldSize = receiptSizes.removeValue(forKey: evict) {
                retainedReceiptBytes -= min(retainedReceiptBytes, oldSize)
            }
        }
    }

    private func restorePriorSnapshot(
        old: Lease,
        oldID: UUID,
        oldPin: NativeCodePin,
        request: NativeControl,
        result: inout NativeRuntimeReceipt
    ) async throws {
        do {
            try NativeFiles.verifyAssets(old.descriptor, outputObservations: Array(outputObservations.values))
            try oldPin.revalidate()
            let restored: any NativeWorker
            if (try? NativeTUNPlan.inspect(old.bytes)) != nil {
                restored = try await tunOrchestrator.startTUNWorker(
                    bytes: old.bytes,
                    descriptor: old.descriptor,
                    sessionID: request.sessionID,
                    ownerID: runtimeOwnerID,
                    cancellation: NativeRuntimeCancellation()
                )
            } else {
                restored = try await coreCoordinator.startWorker(
                    bytes: old.bytes,
                    descriptor: old.descriptor,
                    corePin: oldPin,
                    manifest: manifest,
                    contents: compositionContents,
                    ownerID: runtimeOwnerID,
                    cancellation: NativeRuntimeCancellation()
                )
            }
            worker = restored
            workerPin = oldPin
            result.priorWorker = restored.receipt()
            result.priorExecutionBinding = restored.executionBinding()
            if let tunWorker = restored as? NativeTUNWorker {
                result.tun = tunWorker.link.last
            }
            guard !closed else {
                throw NativeRuntimeFailure("shutdown", "owner 關閉，不能重新提交恢復 worker")
            }
            effective = oldID
            result.stage = "restored"
        } catch {
            if let restored = worker {
                do {
                    result.priorWorker = try await stopWorkerConfirmed(restored)
                    result.priorExecutionBinding = restored.executionBinding()
                } catch {
                    result.stage = "recoveryRequired"
                    result.childrenJoined = false
                    throw error
                }
            }
            worker = nil
            workerPin = nil
            result.stage = "restoreFailed"
            result.diagnostics = String(describing: error)
        }
    }

    private static func elapsedMs(since startNs: UInt64) -> Int {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now >= startNs else { return 0 }
        return Int((now - startNs) / 1_000_000)
    }

    private func drainPendingNotifications() async -> [NativeProductNotificationPayload] {
        if let scriptNotes = await scriptOwner?.drainPendingNotifications(), !scriptNotes.isEmpty {
            return scriptNotes
        }
        return []
    }
}
