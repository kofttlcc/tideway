import Foundation
import Combine
import OSLog
import TidewayCore
import TidewayNativeTransport
import TidewayNativeDocument

private struct NativeLogbookPending: Sendable {
    var draft: NativeLogbookDraft
    let artifact: NativeSavedObservation?
}
private struct NativeLogbookReadback: Sendable {
    let status: NativeLogbookStatus
    let journal: NativeLogbookQuery?
    let artifacts: NativeObservationArchiveQuery?
    let artifactFailure: NativeObservationFailure?
}

// All disk work and replay run off the UI actor. The producer queue below is
// bounded and carries only typed metadata or an already masked output copy.
private actor NativeAppLogbookPersistence {
    private var store: NativeDurableLogbook?
    private var archive: NativeObservationArchive?
    private var artifactFailure: NativeObservationFailure?
    private var scriptArtifacts: [UUID: NativeSavedObservation]?
    private var savedArtifactsSincePrune = 0
    func open(_ root: URL, protectedSessionID: UUID) async throws -> NativeLogbookReadback {
        guard store == nil else { throw NativeObservationFailure(.externalConflict, "logbook already opened") }
        let parent = try NativeObservationDirectory(root)
        let marker = "native-logbook-binding-v1.json"
        let reopening = try parent.exists(marker)
        let ownership: NativeLogbookOwnership?
        if reopening { ownership = try JSONDecoder().decode(NativeLogbookOwnership.self, from: parent.read(marker, maximum: 4096)) }
        else {
            guard !(try parent.exists("native-logbook-v1")), !(try parent.exists("native-observation-artifacts-v1")) else {
                throw NativeObservationFailure(.ownershipMismatch, "existing logbook assets without confirmed binding; retained")
            }
            ownership = nil
        }
        let next = try NativeDurableLogbook(directory: root.appendingPathComponent("native-logbook-v1"),
            mode: ownership.map(NativeLogbookOpenMode.reopen) ?? .createNew)
        do {
            archive = try NativeObservationArchive(root: root.appendingPathComponent("native-observation-artifacts-v1"),
                storeID: next.ownership.storeID, create: !reopening)
            if reopening {
                _ = try? archive?.pruneIfNeeded(protectedSessionID: protectedSessionID)
            }
            if !reopening {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                try parent.writeNew(marker, bytes: encoder.encode(next.ownership))
            }
            store = next
            return try initialRead()
        } catch {
            _ = await next.close(); archive?.close(); archive = nil
            throw error
        }
    }
    private func initialRead() throws -> NativeLogbookReadback {
        guard let store else { throw NativeObservationFailure(.io, "logbook not opened") }
        let journal = try store.initialQuery()
        var result: NativeObservationArchiveQuery?
        do { result = try archive?.query(maximum: 256) }
        catch { artifactFailure = error as? NativeObservationFailure ?? .init(.io, "observation archive read") }
        return .init(status: store.status(), journal: journal, artifacts: result, artifactFailure: artifactFailure)
    }
    func append(_ events: [NativeLogbookPending], protectedIDs: Set<UUID>, protectedSessionID: UUID) async throws -> NativeLogbookReadback {
        guard let store else { throw NativeObservationFailure(.io, "logbook not opened") }
        for event in events {
            var draft = event.draft
            var artifact = event.artifact
            if let proposed=artifact,let identity=proposed.traceIdentitySHA256 {
                guard let archive else {throw NativeObservationFailure(.io,"script archive not opened")}
                if scriptArtifacts==nil {
                    scriptArtifacts=Dictionary(uniqueKeysWithValues:try archive.query(maximum:4096).records.filter{$0.traceIdentitySHA256 != nil}.map{($0.id,$0)})
                }
                if let prior=scriptArtifacts?[proposed.id] {
                    guard prior.traceIdentitySHA256==identity else {throw NativeObservationFailure(.externalConflict,"script complete identity collision")}
                    if let existing = try store.committedEvidence(for: proposed.id) {
                        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
                        guard existing.count==1,existing.evidenceID==prior.id,existing.evidenceSHA256==NativeWire.digest(try encoder.encode(prior)) else {
                            throw NativeObservationFailure(.externalConflict,"script persisted reference mismatch")
                        }
                        continue // Same original event/full identity; preserve its first readback session.
                    }
                    // A prior archive save without a confirmed journal record
                    // does not count as a successful Logbook write.
                    artifact=prior;draft.context.sessionID=prior.sessionID
                }
            }
            if let artifact {
                do {
                    guard let archive else { throw NativeObservationFailure(.io, "observation archive not opened") }
                    let digest: String
                    do {
                        digest = try archive.save(artifact)
                    } catch let err as NativeObservationFailure where err.kind == .resourceLimit {
                        let pruned = (try? archive.pruneIfNeeded(protectedIDs: protectedIDs, protectedSessionID: protectedSessionID)) ?? 0
                        if pruned > 0 {
                            digest = try archive.save(artifact)
                        } else {
                            throw err
                        }
                    }
                    draft.context.evidenceID = artifact.id
                    draft.context.evidenceSHA256 = digest
                    if artifact.traceIdentitySHA256 != nil {scriptArtifacts?[artifact.id]=artifact}
                    savedArtifactsSincePrune += 1
                    if savedArtifactsSincePrune >= 32 {
                        savedArtifactsSincePrune = 0
                        _ = try? archive.pruneIfNeeded(protectedIDs: protectedIDs, protectedSessionID: protectedSessionID)
                    }
                } catch {
                    artifactFailure = error as? NativeObservationFailure ?? .init(.io, "observation archive save")
                    if artifact.traceIdentitySHA256 != nil {continue} // Never pair a trace journal record with a failed archive write.
                    // Retain the receipt digest in the general event. A failed
                    // artifact save is displayed separately and is never success.
                }
            }
            _ = store.enqueue(draft)
        }
        _ = await store.flush()
        return .init(status: store.status(), journal: nil, artifacts: nil, artifactFailure: artifactFailure)
    }
    func read(_ filter: NativeLogbookFilter) throws -> NativeLogbookReadback {
        guard let store else { throw NativeObservationFailure(.io, "logbook not opened") }
        let journal = try store.query(filter)
        var result: NativeObservationArchiveQuery?
        do { result = try archive?.query(maximum: filter.maximumResults) }
        catch { artifactFailure = error as? NativeObservationFailure ?? .init(.io, "observation archive read") }
        return .init(status: store.status(), journal: journal, artifacts: result, artifactFailure: artifactFailure)
    }
    func confirmedTrace(_ value:NativeSavedObservation)throws->Bool {
        guard let store,let archive,let (saved,sha)=try archive.read(id:value.id),saved.traceIdentitySHA256==value.traceIdentitySHA256 else{return false}
        guard let existing = try store.committedEvidence(for: value.id) else { return false }
        return existing.count == 1 && existing.evidenceID == value.id && existing.evidenceSHA256 == sha
    }
    func confirmedTraces(_ values:[NativeSavedObservation])throws->Set<UUID> {
        guard let store,let archive,!values.isEmpty else{return []}
        let committed = try store.committedEvidenceMap(for: Set(values.map(\.id)))
        var confirmed: Set<UUID> = []
        confirmed.reserveCapacity(values.count)
        for value in values {
            guard let entry = committed[value.id],
                  entry.count == 1,
                  entry.evidenceID == value.id,
                  let (saved, sha) = try archive.read(id: value.id),
                  saved.traceIdentitySHA256 == value.traceIdentitySHA256,
                  entry.evidenceSHA256 == sha else { continue }
            confirmed.insert(value.id)
        }
        return confirmed
    }
    func sourceCursor(_ session:UUID)throws->UInt64 {
        try Task.checkCancellation()
        guard let store,let archive else{return 0}
        let values = try archive.queryWithDigests(maximum: 4096)
            .filter { $0.record.sourceTrace?.context.sessionID == session }
            .sorted { ($0.record.sourceTrace?.sequence ?? 0) < ($1.record.sourceTrace?.sequence ?? 0) }
        try Task.checkCancellation()
        guard !values.isEmpty else { return 0 }
        let committed = try store.committedEvidenceMap(for: Set(values.map(\.record.id)))
        var sequence: UInt64 = 0
        for item in values {
            try Task.checkCancellation()
            let value = item.record
            guard value.sourceTrace?.sequence == sequence + 1,
                  let entry = committed[value.id],
                  entry.count == 1,
                  entry.evidenceID == value.id,
                  entry.evidenceSHA256 == item.sha256 else { break }
            sequence += 1
        }
        return sequence
    }
    func flush(cancellation: NativeLogbookCancellation? = nil) async throws -> NativeLogbookReadback {
        guard let store else { throw NativeObservationFailure(.io, "logbook not opened") }
        _ = await store.flush(cancellation: cancellation)
        return .init(status: store.status(), journal: nil, artifacts: nil, artifactFailure: artifactFailure)
    }
    func close(cancellation: NativeLogbookCancellation? = nil) async throws -> NativeLogbookReadback {
        guard let store else { throw NativeObservationFailure(.io, "logbook not opened") }
        _ = await store.close(cancellation: cancellation); archive?.close()
        return .init(status: store.status(), journal: nil, artifacts: nil, artifactFailure: artifactFailure)
    }
}

@MainActor final class NativeAppLogbook: ObservableObject {
    private static let perfLogger = Logger(subsystem: "local.tideway.native.app", category: "Logbook")
    let applicationSessionID = UUID(), applicationInstanceID = UUID()
    private let root: URL
    private let persistence = NativeAppLogbookPersistence()
    @Published private(set) var status: NativeLogbookStatus?
    @Published private(set) var records: [NativeLogbookRecord] = []
    @Published private(set) var artifacts: [NativeSavedObservation] = []
    @Published private(set) var totalMatching: UInt64 = 0
    @Published private(set) var resultTruncated = false
    @Published private(set) var artifactTotal = 0
    @Published private(set) var artifactsTruncated = false
    @Published private(set) var failure: String?
    @Published private(set) var artifactFailure: String?
    @Published private(set) var producerDrops: UInt64 = 0
    @Published private(set) var opening = false
    @Published private(set) var querying = false
    @Published private(set) var closed = false
    @Published private(set) var sourceTraceFailure:String?
    @Published private(set) var tracePersistenceFailure:String?
    @Published var search = ""
    @Published var sourceFilter = "all"
    @Published var severityFilter = "all"
    @Published var correlationFilter = ""
    @Published var sessionFilter = ""
    @Published var instanceFilter = ""
    @Published var generationFilter = ""
    @Published var maximumResults = "256"
    @Published var afterSequence = "0"
    @Published var generationBasisFilter = "all"
    @Published var selectedArtifact: UUID?
    private var opened = false
    private var queue: [NativeLogbookPending] = []
    private var queuedBytes = 0
    private var pump: Task<Void, Never>?
    private var refreshEpoch = UUID()
    private struct APILogThrottleState {
        var workerID: UUID?
        var lastLoggedAt: Date
        var lastWasError: Bool
    }
    static let throttledStreamingAPIMethods: Set<String> = [
        "SubscribeStatus",
        "SubscribeConnections",
        "SubscribeLog",
        "SubscribeGroups",
        "SubscribeOutbounds"
    ]
    var streamingAPILogInterval: TimeInterval = 30
    private var commands: [UUID: NativeObservedCommand] = [:]
    private var lastAPIDigests: [String: String] = [:]
    private var lastAPILogged: [String: APILogThrottleState] = [:]
    private var completedTools: Set<UUID> = []
    private var submittedScriptIdentities: Set<String> = []
    private var pendingScriptIdentities:Set<String> = []
    var runtimeFixture = false
    init(root: URL) { self.root = root }
    var selectedObservation: NativeSavedObservation? { artifacts.first { $0.id == selectedArtifact } }
    var persistenceLabel: String {
        guard let status else { return opening ? "正在開啟持久記錄" : failure == nil ? "尚未開啟 · 持久記錄未驗證" : "持久記錄不可用" }
        switch status.state {
        case .ready: return "持久記錄可寫入"
        case .capacityFull: return "容量已滿 · 停止持久寫入，歷史保留"
        case .segmentLimit: return "記錄分段上限已滿 · 歷史保留"
        case .ioFailure: return "寫入失敗 · 部分結果未知，歷史保留"
        case .readFailure: return "讀回失敗 · 未重建或覆寫历史"
        case .closed: return "持久記錄已關閉"
        }
    }
    private static func safeFailure(_ error: Error) -> String {
        if let value = error as? NativeObservationFailure { return value.kind.rawValue + " · " + value.operation + value.errnoCode.map { " · errno " + String($0) }.orEmpty }
        if let value = error as? NativeLogbookFailure { return value.kind.rawValue + " · " + value.operation + value.errnoCode.map { " · errno " + String($0) }.orEmpty }
        return "io · 記錄操作未確認；錯誤全文未保存"
    }
    private func adopt(_ value: NativeLogbookReadback) {
        status = value.status
        artifactFailure = value.artifactFailure.map(Self.safeFailure)
        if let journal = value.journal {
            records = journal.records; totalMatching = journal.matchingRecords; resultTruncated = journal.resultTruncated
        }
        if let saved = value.artifacts {
            artifacts = saved.records; artifactTotal = saved.totalRecords; artifactsTruncated = saved.resultTruncated
        }
    }
    func start() async {
        guard !opened, !opening, !closed else { return }
        opening = true; defer { opening = false }
        do { adopt(try await persistence.open(root, protectedSessionID: applicationSessionID)); opened = true; schedulePump() }
        catch { failure = Self.safeFailure(error);producerDrops += UInt64(queue.count);queue.removeAll();queuedBytes=0 }
    }
    @discardableResult private func submit(_ draft: NativeLogbookDraft, artifact: NativeSavedObservation? = nil) -> Bool {
        // Draft free text is used only by the Core admission redactor. Do not
        // place it in the App queue either; mark omission with a static token.
        var safe = draft
        if safe.freeText != nil { safe.freeText = "omitted" }
        if safe.configuration != nil { safe.configuration = "omitted" }
        if safe.errorDump != nil { safe.errorDump = "omitted" }
        let bytes = artifact.flatMap { try? JSONEncoder().encode($0) }.map(\.count) ?? 1024
        guard !closed, !(failure != nil && !opened && !opening), queue.count < 128, queuedBytes + bytes <= 1_048_576 else {
            producerDrops = producerDrops == UInt64.max ? UInt64.max : producerDrops + 1
            failure = closed ? "closed · 事件未入場" : "queueFull · App 事件佇列已滿；此程序未保存筆數見下方"
            return false
        }
        queue.append(.init(draft: safe, artifact: artifact)); queuedBytes += bytes
        schedulePump()
        return true
    }
    private func schedulePump() {
        guard opened, pump == nil, !queue.isEmpty, !closed else { return }
        pump = Task { [weak self] in
            guard let self else { return }
            defer { self.pump = nil }
            while !self.queue.isEmpty {
                let count = min(32, self.queue.count), batch = Array(self.queue.prefix(count))
                self.queue.removeFirst(count)
                self.queuedBytes = self.queue.reduce(0) { $0 + ($1.artifact.flatMap { try? JSONEncoder().encode($0) }.map(\.count) ?? 1024) }
                do {
                    let protectedIDs = Set(self.selectedArtifact.map { [$0] } ?? [])
                    self.adopt(try await self.persistence.append(batch, protectedIDs: protectedIDs, protectedSessionID: self.applicationSessionID))
                    let traceEvents: [(saved: NativeSavedObservation, identity: String)] = batch.compactMap { event in
                        guard let saved = event.artifact, let identity = saved.traceIdentitySHA256 else { return nil }
                        return (saved, identity)
                    }
                    if !traceEvents.isEmpty {
                        let confirmedIDs = try await self.persistence.confirmedTraces(traceEvents.map(\.saved))
                        for item in traceEvents {
                            self.pendingScriptIdentities.remove(item.identity)
                            if confirmedIDs.contains(item.saved.id) { self.submittedScriptIdentities.insert(item.identity) }
                            else { self.tracePersistenceFailure = "traceWriteUnknown · 原事件尚未確認持久保存；讀回位置保留" }
                        }
                    }
                }
                catch {
                    for event in batch {if let identity=event.artifact?.traceIdentitySHA256 {self.pendingScriptIdentities.remove(identity)}}
                    self.producerDrops += UInt64(batch.count)
                    self.failure = Self.safeFailure(error)
                }
            }
        }
    }
    func flushAndJoin() async -> Bool {
        schedulePump()
        if let pump { await pump.value }
        guard opened else { return false }
        do { adopt(try await persistence.flush()); return status?.pendingRecords == 0 && queue.isEmpty }
        catch { failure = Self.safeFailure(error); return false }
    }
    func closeAndJoin(timeout: TimeInterval? = nil) async -> Bool {
        let cancellation: NativeLogbookCancellation? = timeout != nil ? NativeLogbookCancellation() : nil
        let timerTask: Task<Void, Never>? = timeout.map { seconds in
            Task.detached { [cancellation] in
                try? await Task.sleep(for: .milliseconds(max(1, Int(seconds * 1000))))
                cancellation?.cancel()
            }
        }
        defer { timerTask?.cancel() }
        if timeout == nil {
            _ = await flushAndJoin()
        } else {
            schedulePump()
            if let pump {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await pump.value }
                    group.addTask {
                        try? await Task.sleep(for: .milliseconds(max(1, Int((timeout ?? 5) * 1000))))
                    }
                    await group.next()
                    group.cancelAll()
                }
            }
        }
        guard opened else { closed = true; return queue.isEmpty }
        do {
            adopt(try await persistence.close(cancellation: cancellation)); closed = true
            return queue.isEmpty && status?.pendingRecords == 0
        } catch { failure = Self.safeFailure(error); return false }
    }
    func refresh() async {
        guard opened, !closed else { if !opening { await start() }; return }
        let epoch = UUID(); refreshEpoch = epoch; querying = true
        defer { if refreshEpoch == epoch { querying = false } }
        _ = await flushAndJoin()
        do {
            var filter = NativeLogbookFilter()
            filter.search = search
            if let source = NativeLogbookSource(rawValue: sourceFilter) { filter.sources = [source] }
            if let severity = NativeLogbookSeverity(rawValue: severityFilter) { filter.severities = [severity] }
            if !correlationFilter.isEmpty {
                guard let id = UUID(uuidString: correlationFilter) else { throw NativeObservationFailure(.resourceLimit, "請填完整 operation UUID") }
                filter.correlationID = id
            }
            filter.maximumResults = Int(maximumResults) ?? 0
            guard let after=UInt64(afterSequence) else{throw NativeObservationFailure(.resourceLimit,"請填有效記錄序號")}
            filter.afterSequence=after
            filter.generationBasis=NativeLogbookGenerationBasis(rawValue:generationBasisFilter)
            // These three fields are added to the private filter at A2 merge.
            if !sessionFilter.isEmpty { guard let id = UUID(uuidString: sessionFilter) else { throw NativeObservationFailure(.resourceLimit, "請填完整 session UUID") }; filter.sessionID = id }
            if !instanceFilter.isEmpty { guard let id = UUID(uuidString: instanceFilter) else { throw NativeObservationFailure(.resourceLimit, "請填完整 instance UUID") }; filter.instanceID = id }
            if !generationFilter.isEmpty { guard let value = UInt64(generationFilter) else { throw NativeObservationFailure(.resourceLimit, "請填數字代次") }; filter.generation = value }
            let result = try await persistence.read(filter)
            guard refreshEpoch == epoch else { return }
            adopt(result); failure = nil
        } catch { guard refreshEpoch == epoch else { return }; failure = Self.safeFailure(error) }
    }
    func legacy(_ text: String) {
        submit(.init(source: .unknown, action: .legacyEvent, outcome: .unknown,
            context: .init(correlationID: UUID(), sessionID: applicationSessionID, instanceID: applicationInstanceID, observation: .legacyProductEvent), freeText: text))
    }
    func configurationSaved(_ snapshot: NativeDocumentSnapshot) {
        let revision = snapshot.revision
        var context = NativeLogbookContext(correlationID: revision.documentID, sessionID: applicationSessionID,
            instanceID: applicationInstanceID, generation: revision.savedRevision, observation: .fileReceipt,
            evidenceID: revision.documentID, evidenceSHA256: snapshot.source.digest.hex)
        context.generationBasis = .fileCommitReceipt
        submit(.init(source: .configuration, action: .configurationSaved, outcome: .observedSuccess, context: context,
            metrics: .init(revision: revision.savedRevision, byteCount: UInt64(snapshot.source.bytes.count))))
    }
    func intent(_ command: NativeObservedCommand, operation: UUID, session: UUID?) {
        if commands.count >= 4096 { failure = "resourceLimit · 控制來源記憶體索引已滿；新請求仍會以未知分類記錄" }
        else { commands[operation] = command }
        submit(.init(source: command == .query ? .recovery : .core, action: command == .query ? .recoveryAttempted : .coreControlRequested,
            outcome: .requested, context: .init(correlationID: operation, sessionID: session, observation: .guiIntent)))
    }
    private static func extractDurationMilliseconds(from timingMs: [String: Int]?) -> UInt64? {
        guard let timingMs, !timingMs.isEmpty else { return nil }
        for key in ["totalMs", "total", "applyMs", "reloadMs"] {
            if let value = timingMs[key], value >= 0 {
                return UInt64(value)
            }
        }
        let summed = timingMs.values.filter { $0 >= 0 }.reduce(0, +)
        return summed > 0 ? UInt64(summed) : nil
    }

    private static func sanitizedToken(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty, raw.count <= 32,
              raw.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" }) else {
            return "none"
        }
        return raw
    }

    func syncPerformanceRecorded(
        correlationID: UUID = UUID(),
        durationMilliseconds: UInt64,
        phaseCount: UInt64? = nil,
        revision: UInt64?,
        byteCount: UInt64?,
        reloadMode: String?,
        successful: Bool
    ) {
        let modeToken = Self.sanitizedToken(reloadMode)
        Self.perfLogger.info(
            "sync_perf success=\(successful, privacy: .public) mode=\(modeToken, privacy: .public) total_ms=\(durationMilliseconds, privacy: .public) phases=\(phaseCount ?? 0, privacy: .public)"
        )
        submit(.init(
            source: successful ? .configuration : .failure,
            action: .configurationActivated,
            severity: successful ? .info : .error,
            outcome: successful ? .unknown : .observedFailure,
            context: .init(
                correlationID: correlationID,
                sessionID: applicationSessionID,
                instanceID: applicationInstanceID,
                generation: revision,
                generationBasis: revision == nil ? .unknown : .configurationDraft,
                observation: .guiIntent
            ),
            metrics: .init(
                revision: revision,
                itemCount: phaseCount,
                byteCount: byteCount,
                durationMilliseconds: durationMilliseconds
            )
        ))
    }

    func runtimeReceipt(_ value: NativeRuntimeReceipt,composition:NativeCompatibleComposition? = nil) {
        let operation = value.originalOperationID ?? value.operationID
        let command = commands[operation] ?? .unknown
        let worker = value.worker ?? value.currentWorker ?? value.check
        var outcome: NativeLogbookOutcome = value.successful ? .unknown : .observedFailure
        if value.stage == "cancelledComplete", value.childrenJoined { outcome = .cancelled }
        else if value.successful, ["effective", "checked", "stopped", "shutdown", "compositionSelected"].contains(value.stage) { outcome = .observedSuccess }
        let action: NativeLogbookAction = !value.successful ? .operationFailed : value.stage == "effective" ? .coreStarted : ["stopped", "shutdown"].contains(value.stage) ? .coreStopped : .coreControlChanged
        let saved=NativeSavedObservation.runtime(value,command:command,mock:runtimeFixture,composition:composition)
        if value.coreResponsibility?.state=="unknown" {outcome = .unknown}
        let durationMs = Self.extractDurationMilliseconds(from: value.timingMs)
        if value.reloadMode != nil || value.timingMs != nil {
            let stageToken = Self.sanitizedToken(value.stage)
            let modeToken = Self.sanitizedToken(value.reloadMode)
            let reportedMs = durationMs ?? 0
            Self.perfLogger.info(
                "runtime_receipt stage=\(stageToken, privacy: .public) reload_mode=\(modeToken, privacy: .public) duration_ms=\(reportedMs, privacy: .public) success=\(value.successful, privacy: .public)"
            )
        }
        let context = NativeLogbookContext(correlationID: operation, sessionID: value.originalSessionID ?? value.sessionID,
            instanceID: worker?.instanceID ?? value.coreResponsibility?.claim?.instance, generation: saved.coreExecutionGeneration,
            generationBasis:saved.coreExecutionGeneration==nil ? .unknown:.coreExecutionReceipt,observation: .coreReceipt, evidenceID: value.operationID,
            evidenceSHA256: (try? NativeWire.canonical(value)).map(NativeWire.digest))
        let artifact = ["checked", "effective", "restored", "restoreFailed", "applyFailed", "cancelledComplete", "stopped", "shutdown", "rejected","recoveryRequired","shutdownRecoveryRequired","corePrepared","coreOwned"].contains(value.stage) ? saved : nil
        submit(.init(source: value.stage == "restored" ? .recovery : !value.successful ? .failure : .core, action: action,
            severity: value.successful ? .info : .error, outcome: outcome, context: context,
            metrics: .init(revision: value.descriptor?.revision.savedRevision ?? value.descriptorRevision?.savedRevision,
                          byteCount: value.descriptor?.byteCount ?? value.descriptorByteCount,
                          durationMilliseconds: durationMs,
                          exitCode: worker?.exitStatus),
            errorDump: value.message == nil && value.diagnostics == nil ? nil : "omitted"), artifact: artifact)
    }
    func apiEvent(_ event: NativeAPIEvent, binding: NativeAPIBinding?, sessionID: UUID?) {
        // The producer invokes this only after exact length/digest readback.
        // Always keep lastAPIDigests current so captureDiagnostics() embeds the latest evidence digest.
        let previousDigest = lastAPIDigests[event.method]
        if previousDigest != nil || lastAPIDigests.count < 128 {
            lastAPIDigests[event.method] = event.digest
        }
        let prior = lastAPILogged[event.method]
        let sameWorker = prior != nil && prior?.workerID == binding?.workerID
        let isError = event.code != nil
        if event.operationID == nil, sameWorker, previousDigest == event.digest, prior?.lastWasError == isError {
            return
        }
        if event.operationID == nil,
           !isError,
           Self.throttledStreamingAPIMethods.contains(event.method),
           sameWorker,
           let prior,
           !prior.lastWasError {
            let elapsed = event.at.timeIntervalSince(prior.lastLoggedAt)
            if elapsed >= 0 && elapsed < streamingAPILogInterval {
                return
            }
        }
        if lastAPILogged[event.method] != nil || lastAPILogged.count < 128 {
            lastAPILogged[event.method] = .init(workerID: binding?.workerID, lastLoggedAt: event.at, lastWasError: isError)
        }
        submit(.init(eventID: event.id, time: event.at, source: event.code == nil ? .network : .failure,
            action: .apiStatusObserved, severity: event.code == nil ? .info : .error,
            outcome: event.code == nil ? .unknown : .observedFailure,
            context: .init(correlationID: event.operationID ?? event.id, sessionID: sessionID, instanceID: binding?.workerID,
                generation: nil, observation: .coreReceipt, evidenceID: event.id, evidenceSHA256: event.digest),
            metrics: .init(itemCount: event.sequence, byteCount: UInt64(max(event.length, 0)))))
    }
    func apiIntent(_ value: NativeAPIRequest) {
        submit(.init(source: .network, action: .coreControlRequested, outcome: .requested,
            context: .init(correlationID: value.id, sessionID: value.sessionID, instanceID: value.binding?.workerID, observation: .guiIntent)))
    }
    func apiReadback(_ value: NativeAPIRequest, reply: NativeAPIReply, effectConfirmed: Bool) {
        submit(.init(source: reply.successful ? .network : .failure, action: .coreControlChanged,
            severity: reply.successful ? .info : .error, outcome: effectConfirmed ? .observedSuccess : reply.successful ? .unknown : .observedFailure,
            context: .init(correlationID: value.id, sessionID: value.sessionID, instanceID: value.binding?.workerID,
                generation: nil, observation: .coreReceipt, evidenceID: reply.id,
                evidenceSHA256: (try? NativeWire.canonical(reply)).map(NativeWire.digest))))
    }
    func toolFinished(_ value: NativeToolResult, sessionID: UUID?, outputs: [String: Data]) {
        guard value.completed, !completedTools.contains(value.jobID) else { return }
        guard completedTools.count < 4096 else {
            producerDrops = producerDrops == UInt64.max ? UInt64.max : producerDrops + 1
            failure = "resourceLimit · 此程序的工具完成索引已滿；本次工具記錄未保存"
            return
        }
        completedTools.insert(value.jobID)
        let saved = NativeSavedObservation.tool(value, sessionID: sessionID, outputs: outputs)
        submit(.init(source: value.stage == "failed" || value.stage == "rejected" ? .failure : .tool, action: .toolFinished,
            severity: value.stage == "failed" || value.stage == "rejected" ? .error : .info,
            outcome: value.stage == "cancelled" ? .cancelled : value.stage == "completed" && value.process?.exit == 0 && value.childrenJoined ? .observedSuccess : .observedFailure,
            context: .init(correlationID: value.jobID, sessionID: sessionID, generation: nil, observation: .toolReceipt,
                evidenceID: value.jobID, evidenceSHA256: saved.receiptSHA256),
            metrics: .init(itemCount: UInt64(value.outputs.count), byteCount: UInt64(value.outputs.reduce(0, { $0 + max(0, $1.byteCount) })), exitCode: value.process?.exit)), artifact: saved)
    }
    func toolIntent(_ id: UUID, sessionID: UUID?) {
        submit(.init(source: .tool, action: .toolStarted, outcome: .requested,
            context: .init(correlationID: id, sessionID: sessionID, observation: .guiIntent)))
    }
    func selectedOutputSaved(jobID:UUID,encryptedSHA256:String,byteCount:Int) {
        // Only the encrypted file's digest/size enters the automatic log.
        // Path, password, complete plaintext and its fields remain outside it.
        submit(.init(source:.tool,action:.toolFinished,outcome:.unknown,
            context:.init(correlationID:jobID,sessionID:applicationSessionID,instanceID:applicationInstanceID,
                observation:.fileReceipt,evidenceID:jobID,evidenceSHA256:encryptedSHA256),metrics:.init(byteCount:UInt64(max(0,byteCount)))))
    }
    func failureObserved(sessionID: UUID?, operationID: UUID?) {
        submit(.init(source: .failure, action: .operationFailed, severity: .error, outcome: .unknown,
            context: .init(correlationID: operationID ?? UUID(), sessionID: sessionID, observation: .unknown), errorDump: "omitted"))
    }
    func scriptIntent(_ request: NativeScriptRequest,session: UUID) {
        guard NativeSavedScriptCommand(rawValue:request.command) != nil else{return}
        guard request.command != "panels" || request.panelOpen==true || request.sourceID != nil else{return}
        scriptTrace(.request(request,session:session,state:.requested),session:session)
    }
    func scriptReply(_ request: NativeScriptRequest,reply: NativeScriptReply?,session: UUID,accepted: Bool) {
        if NativeSavedScriptCommand(rawValue:request.command) != nil && (request.command != "panels" || request.panelOpen==true || request.sourceID != nil) {
            scriptTrace(.request(request,session:session,state:reply==nil ? .outcomeUnknown:accepted ? .acknowledged:.rejected),session:session)
        }
        if let receipt=reply?.receipt {scriptReceipt(receipt,session:session)}
    }
    func scriptReceipt(_ receipt: NativeScriptRunReceipt,session: UUID) {
        do {scriptTrace(try .receipt(receipt),session:session)}
        catch {failure=Self.safeFailure(error)}
    }
    private func scriptTrace(_ event: NativeSavedScriptEvent,session: UUID) {
        do {
            let saved=try NativeSavedObservation.script(event,session:session)
            guard let identity=saved.traceIdentitySHA256,!submittedScriptIdentities.contains(identity),!pendingScriptIdentities.contains(identity) else{return}
            guard submittedScriptIdentities.count<4096 else {throw NativeObservationFailure(.resourceLimit,"script trace index full; original receipts retained")}
            let terminal=[NativeSavedScriptState.success,.cancelled,.outcomeUnknown].contains(event.state) || event.state.observedFailure
            let outcome:NativeLogbookOutcome
            if event.state == .requested {outcome = .requested}
            else if event.state == .success,event.fullyJoined,event.externalOutcome != .unknown {outcome = .observedSuccess}
            else if event.state == .cancelled,event.fullyJoined,event.externalOutcome != .unknown {outcome = .cancelled}
            else if event.state.observedFailure {outcome = .observedFailure}
            else {outcome = .unknown}
            let generation=event.worker?.executionVersion.map(UInt64.init)
            let draft=NativeLogbookDraft(eventID:saved.id,time:Date(timeIntervalSince1970:Double(saved.createdMilliseconds)/1000),
                source:.script,action:terminal ? .scriptFinished:.scriptStarted,
                severity:event.state.observedFailure ? .error:outcome == .unknown ? .warning:.info,
                outcome:outcome,context:.init(correlationID:saved.correlationID,sessionID:session,instanceID:event.runID,
                    generation:generation,generationBasis:generation==nil ? .unknown:.scriptExecutionReceipt,
                    observation:event.command == .receipt ? .scriptReceipt:.guiIntent,evidenceID:saved.id,evidenceSHA256:identity),
                metrics:.init(revision:event.binding?.savedRevision,networkEpoch:event.automationRun?.networkEpoch,exitCode:event.worker?.exitStatus))
            if submit(draft,artifact:saved){pendingScriptIdentities.insert(identity)}
        } catch {failure=Self.safeFailure(error)}
    }
    func scriptReadbackUnavailable() {sourceTraceFailure="scriptTraceUnknown · 原事件回讀未確認；沒有重送工作"}
    func sourceTraceCursor(session:UUID)async throws->UInt64 {try await persistence.sourceCursor(session)}
    func acceptSourceTrace(_ records:[NativeLogbookRecord])async->Bool {
        do {
            var originals:[NativeSavedObservation]=[]
            for record in records {
                let saved=try NativeSavedObservation.source(record);originals.append(saved)
                guard let identity=saved.traceIdentitySHA256 else{throw NativeObservationFailure(.ownershipMismatch,"source trace pin missing")}
                if submittedScriptIdentities.contains(identity) || pendingScriptIdentities.contains(identity){continue}
                var draft=NativeLogbookDraft(eventID:saved.id,time:Date(timeIntervalSince1970:Double(record.timeMilliseconds)/1000),
                    source:record.source,action:record.action,severity:record.severity,outcome:record.outcome,context:record.context,metrics:record.metrics)
                draft.automationTrace=record.automationTrace
                guard submit(draft,artifact:saved) else{return false};pendingScriptIdentities.insert(identity)
            }
            guard await flushAndJoin() else{return false}
            let confirmedIDs = try await persistence.confirmedTraces(originals)
            for saved in originals {
                guard confirmedIDs.contains(saved.id) else{tracePersistenceFailure="traceWriteUnknown · 原事件的副本／日誌配對尚未確認";return false}
                if let identity=saved.traceIdentitySHA256{submittedScriptIdentities.insert(identity)}
            }
            tracePersistenceFailure=nil;return true
        }catch{tracePersistenceFailure=Self.safeFailure(error);return false}
    }
    func sourceTraceStatus(_ page:NativeAutomationTracePage,projectionFailure:NativeLogbookIssueKind?) {
        if page.state != .ready || page.failureKind != nil || page.uncertainEventID != nil || !page.drops.isEmpty || projectionFailure != nil {
            sourceTraceFailure="sourceTrace · "+page.state.rawValue+" · "+((projectionFailure ?? page.failureKind)?.rawValue ?? "未知")+" · 未保存計數 "+String(page.drops.values.reduce(UInt64(0)){ $1>UInt64.max-$0 ? UInt64.max:$0+$1 })+" · 原事件寫入部分未知；原工作狀態保持"
        }else{sourceTraceFailure=nil}
    }
    func lifecycle(_ command: NativeObservedCommand) {
        submit(.init(source: .recovery, action: .recoveryAttempted, outcome: .requested,
            context: .init(correlationID: UUID(), sessionID: applicationSessionID, instanceID: applicationInstanceID, observation: .guiIntent)))
    }
    func captureDiagnostics(_ receipt: NativeRuntimeReceipt?,api:NativeAppObservation? = nil,composition:NativeCompatibleComposition? = nil) async {
        guard let receipt else { failure = "unknown · 尚未取得核心回條；沒有建立診斷副本"; return }
        var saved = NativeSavedObservation.runtime(receipt, command: .diagnostics,mock:runtimeFixture,composition:composition)
        if let api,let worker=saved.workerID,api.binding?.workerID==worker,api.live {
            func current(_ method:String)->Bool {api.errors[method]==nil && api.updates[method] != nil}
            let version=current("GetVersion") ? api.version.flatMap {$0.range(of:"^[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}$",options:.regularExpression) != nil ? $0:nil}:nil
            let milliseconds=current("GetStartedAt") ? api.startedAt.map {$0.timeIntervalSince1970*1000}:nil
            let start=milliseconds.flatMap {$0.isFinite && $0>=0 && $0<32_503_680_000_000 ? Int64($0):nil}
            var evidence:[String:String]=[:]
            for method in NativeSavedCoreDiagnostics.methods {if current(method),let digest=lastAPIDigests[method],NativeSavedObservation.digest(digest) != nil {evidence[method]=digest}}
            let traffic=api.trafficCurrent ? api.traffic:nil
            saved.diagnostic = .init(workerID:worker,coreVersion:version,apiVersion:current("GetVersion") ? api.apiVersion:nil,startedMilliseconds:start,
                nativeLogLevel:current("GetDefaultLogLevel") ? api.logLevel.flatMap {$0<=6 ? $0:nil}:nil,running:current("SubscribeServiceStatus") && api.service=="執行中" ? true:nil,
                memoryBytes:traffic?.number(1),goroutineCount:traffic?.number(2),incomingConnections:traffic?.number(3),
                outgoingConnections:traffic?.number(4),uplinkBytes:traffic?.number(8),downlinkBytes:traffic?.number(9),APIEvidenceSHA256:evidence)
        }
        submit(.init(source: .core, action: .diagnosticsCaptured, outcome: .unknown,
            context: .init(correlationID: receipt.originalOperationID ?? receipt.operationID, sessionID: receipt.sessionID,
                instanceID: (receipt.worker ?? receipt.currentWorker ?? receipt.check)?.instanceID ?? receipt.coreResponsibility?.claim?.instance,
                generation:saved.coreExecutionGeneration,generationBasis:saved.coreExecutionGeneration==nil ? .unknown:.coreExecutionReceipt,
                observation: .coreReceipt, evidenceID: saved.id, evidenceSHA256: saved.receiptSHA256)), artifact: saved)
        _ = await flushAndJoin(); await refresh(); selectedArtifact = saved.id
    }
}
private extension Optional where Wrapped == String { var orEmpty: String { self ?? "" } }
