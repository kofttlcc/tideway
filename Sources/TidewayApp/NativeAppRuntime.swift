import AppKit
import Foundation
import OSLog
import TidewayCore
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

@MainActor final class NativeAppRuntime: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection())
    }
    nonisolated var debugDescription: String {
        "NativeAppRuntime(...)"
    }
    private static let signposter = OSSignposter(subsystem: "local.tideway.native.app", category: "Runtime")
    private static let perfLogger = Logger(subsystem: "local.tideway.native.app", category: "Runtime")
    let observation = NativeAppObservation()
    let tunInstallation = NativeTUNInstallation()
    @Published var showTUN = false
    @Published var tunPreview: String?
    @Published var showObservation = false
    @Published var showTools = false
    @Published private(set) var busy = false
    @Published private(set) var status = "核心未啟動"
    @Published private(set) var checkStatus = "尚未執行核心 check"
    @Published private(set) var failure: String?
    @Published private(set) var receipt: NativeRuntimeReceipt?
    @Published private(set) var unknownOperation: UUID?

    private(set) var client: NativeRuntimeClient?
    private(set) var checkedSnapshot: UUID?
    private(set) var checkedDescriptor: NativeSnapshotDescriptor?
    private(set) var lastEffectiveDescriptor: NativeSnapshotDescriptor?
    private(set) var effectiveSnapshotID: UUID?
    private(set) var confirmedActiveTUNPlan: NativeTUNPlan?
    private(set) var confirmedActiveTUNWorkerID: UUID?
    private var admittedDescriptors: [UUID: NativeSnapshotDescriptor] = [:]
    private var checkedSourceIdentity: String?
    private var cachedPreparedSource: CachedPreparedSource?
    private(set) var preparedSourceBuildCount = 0
    private(set) var lastApplyReusedPreparedSource = false
    private var preparationCancellation: NativeCancellation?
    private var preSendApplyCancel: (() -> Void)?
    private(set) var currentOperation: UUID?
    private(set) var outputObservations: [NativeCoreOutputObservation] = []

    var observer: ((NativeRuntimeReceipt) -> Void)?
    weak var logbook: NativeAppLogbook?
    var preferredComposition: NativeCompatibleComposition?
    var compositionConfirmed: ((NativeCompatibleComposition) -> Void)?
    private weak var lifecycleScripts: NativeAppScripts?
    private(set) var lifecycleApplyReceipt: NativeRuntimeReceipt?
    private var inFlightConnectionTask: Task<NativeRuntimeClient, Error>?
    private var inFlightObservationReconnectTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private(set) var lastCheckTimingMs: [String: Int] = [:]
    private(set) var lastApplyTimingMs: [String: Int] = [:]
    var testingClientProvider: (@MainActor () async throws -> NativeRuntimeClient)?
    var hasTestingClient: Bool { testingClientProvider != nil }

    static var available: Bool {
        Bundle.main.infoDictionary?["TidewayComposition"] as? String == "native"
    }

    private static func hasVerifiedSchemaContext(_ workspace: NativeAppWorkspace) -> Bool {
        guard let expectedSchemaSHA = try? NativeProductEnvironment.verifiedSchemaSHA256(),
              expectedSchemaSHA == NativeEditorController.fixedSchemaSHA256 else {
            return false
        }
        if let preparedSHA = workspace.editor.preparedValidationSchemaSHA256,
           preparedSHA != expectedSchemaSHA {
            return false
        }
        return true
    }

    var isRunning: Bool {
        guard let receipt else { return false }
        return Self.isReceiptRunning(receipt)
    }

    private static func isReceiptRunning(_ value: NativeRuntimeReceipt) -> Bool {
        (value.currentWorker?.alive ?? value.worker?.alive) == true
    }

    var requiresCoreRecovery: Bool {
        guard let receipt else { return false }
        if receipt.scriptResponsibilityRetained == true { return true }
        return Self.requiresCoreRecovery(receipt)
    }

    static func requiresCoreRecovery(_ value: NativeRuntimeReceipt) -> Bool {
        if ["recoveryRequired", "shutdownRecoveryRequired", "corePrepared", "coreOwned"].contains(value.stage) {
            return true
        }
        guard let responsibility = value.coreResponsibility else {
            return value.currentWorker.map { !$0.reaped } ?? false
        }
        if !isReceiptRunning(value),
           responsibility.claim != nil
            || !responsibility.retainedChildren.isEmpty
            || !responsibility.checkingChildren.isEmpty
            || responsibility.retainedPreparations?.isEmpty == false
            || responsibility.state != "owned" {
            return true
        }
        return responsibility.state == "owned" &&
            (!responsibility.retainedChildren.isEmpty ||
             !responsibility.checkingChildren.isEmpty ||
             responsibility.retainedPreparations?.isEmpty == false)
    }

    var observedComposition: NativeCompatibleComposition? {
        guard let client else { return nil }
        return client.compositions?.entries.first { $0.manifest.manifestDigest == client.manifest.manifestDigest }
    }

    func invalidateOverlayCheck() {
        checkedDescriptor = nil
        checkedSourceIdentity = nil
        cachedPreparedSource = nil
        checkStatus = "覆寫層或配置已變更 · 請重新核心 check"
    }

    func hasCurrentCheck(_ workspace: NativeAppWorkspace) -> Bool {
        guard unknownOperation == nil,
              !requiresCoreRecovery,
              Self.hasVerifiedSchemaContext(workspace),
              let descriptor = checkedDescriptor,
              let sourceIdentity = checkedSourceIdentity,
              checkedSnapshot != nil,
              let snapshot = workspace.editor.snapshot,
              descriptor.coreManifestDigest == client?.manifest.manifestDigest,
              sourceIdentity == (try? workspace.overlays.identity(manifest: client?.manifest)),
              !workspace.hasUnsavedState,
              !workspace.editor.hasUnpreviewedInputs,
              workspace.editor.pendingPreview == nil else {
            return false
        }
        let token = snapshot.revision
        return descriptor.revision.documentID == token.documentID &&
            descriptor.revision.savedRevision == token.savedRevision &&
            descriptor.revision.draftGeneration == token.draftGeneration &&
            descriptor.revision.identityGeneration == token.identityGeneration &&
            descriptor.revision.sourceDigest == token.draftSourceDigest.hex &&
            descriptor.revision.sidecarDigest == token.sidecarDigest.hex &&
            descriptor.revision.assetBaseDigest == token.assetBaseDigest.hex
    }

    func checkDisplay(_ workspace: NativeAppWorkspace) -> String {
        guard workspace.editor.snapshot != nil else { return "尚未載入草稿 · 執行狀態獨立回讀" }
        if unknownOperation != nil { return "操作結果尚未確認 · 請回讀原操作" }
        if checkedSnapshot != nil && !hasCurrentCheck(workspace) { return "草稿或文件已變更 · 核心 check 已過期" }
        return checkStatus
    }

    nonisolated private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds)
        return max(0, Int((seconds * 1000.0 + attoseconds / 1e15).rounded()))
    }

    func prewarm() {
        guard (Self.available || hasTestingClient),
              !busy,
              unknownOperation == nil,
              !requiresCoreRecovery,
              client == nil || client?.isInvalidated == true,
              prewarmTask == nil else {
            return
        }
        prewarmTask = Task { [weak self] in
            defer { self?.prewarmTask = nil }
            guard let self else { return }
            let state = Self.signposter.beginInterval("prewarm")
            defer { Self.signposter.endInterval("prewarm", state) }
            _ = try? await self.connection()
        }
    }

    func prewarmAndAwait() async {
        prewarm()
        await prewarmTask?.value
    }

    func cancelPrewarm() {
        prewarmTask?.cancel()
        prewarmTask = nil
    }

    private func connection() async throws -> NativeRuntimeClient {
        if let client, !client.isInvalidated { return client }
        if let existing = inFlightConnectionTask {
            return try await existing.value
        }
        client?.disconnect()
        self.client = nil
        if let testingClientProvider {
            let onInvalidation: @MainActor @Sendable () -> Void = { [weak self] in
                self?.client = nil
            }
            let task = Task<NativeRuntimeClient, Error> {
                let next = try await testingClientProvider()
                self.logbook?.runtimeFixture = false
                NativeProductNotificationBridge.shared.attach(to: next)
                next.setInvalidationHandler(onInvalidation)
                let hello = try await next.hello()
                self.observer?(hello)
                self.logbook?.runtimeReceipt(hello)
                self.client = next
                return next
            }
            inFlightConnectionTask = task
            defer { inFlightConnectionTask = nil }
            return try await task.value
        }
        guard Self.available else { throw NativeRuntimeFailure("unavailable", "此編輯版本未附原生 runtime") }
        let contentsURL = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let onInvalidation: @MainActor @Sendable () -> Void = { [weak self] in
            self?.client = nil
        }
        let task = Task<NativeRuntimeClient, Error> {
            let next = try await Task.detached(priority: .userInitiated) {
                try NativeRuntimeClient(contents: contentsURL)
            }.value
            self.logbook?.runtimeFixture = false
            NativeProductNotificationBridge.shared.attach(to: next)
            next.setInvalidationHandler(onInvalidation)
            let hello = try await next.hello()
            self.observer?(hello)
            self.logbook?.runtimeReceipt(hello)
            self.client = next
            if self.unknownOperation == nil, !self.requiresCoreRecovery,
               let preferredComposition = self.preferredComposition,
               next.manifest.manifestDigest != preferredComposition.manifest.manifestDigest {
                let selected = try await next.selectComposition(preferredComposition)
                self.observer?(selected)
                self.logbook?.runtimeReceipt(selected)
            }
            return next
        }
        inFlightConnectionTask = task
        defer { inFlightConnectionTask = nil }
        return try await task.value
    }

    func toolConnection() async throws -> NativeRuntimeClient {
        try await connection()
    }

    func testOutbounds(tags: [String], testURL: String, timeoutMs: Int) async throws -> [NativeNodeConnectivityResult] {
        try Task.checkCancellation()
        let client = try await connection()
        try Task.checkCancellation()
        return try await client.testOutbounds(tags: tags, testURL: testURL, timeoutMs: timeoutMs)
    }

    func selectComposition(_ entry: NativeCompatibleComposition) async throws {
        guard !busy, unknownOperation == nil, !requiresCoreRecovery else {
            throw NativeRuntimeFailure("busy", "請先完成或回讀目前核心操作及恢復責任")
        }
        busy = true
        defer { busy = false }
        let client = try await connection()
        cancelObservationReconnect()
        clearActiveTUNConfirmation()
        checkedSnapshot = nil
        checkedDescriptor = nil
        checkedSourceIdentity = nil
        cachedPreparedSource = nil
        checkStatus = "選用要求已送出 · 舊 check 已失效"
        await observation.close()
        let id = UUID()
        currentOperation = id
        defer { currentOperation = nil }
        logbook?.intent(.selectComposition, operation: id, session: client.sessionID)
        let result = try await client.selectComposition(entry, operationID: id)
        receive(result)
        guard !requiresCoreRecovery else {
            throw NativeRuntimeFailure("coreResponsibilityRetained", "已收到選用回條，但原核心回收責任尚未確認")
        }
        preferredComposition = entry
        compositionConfirmed?(entry)
        checkStatus = "組合已變更 · 請重新核心 check"
        status = result.worker?.alive == true ? "已選用新組合 · 原 worker 仍運行，尚未套用" : "組合已選用 · 核心未啟動"
    }

    func descriptor(_ workspace: NativeAppWorkspace, manifest: NativeRuntimeManifest, validateContext: Bool = true) throws -> NativeSnapshotDescriptor {
        try preparedSource(workspace, manifest: manifest, validateContext: validateContext).descriptor
    }

    struct PreparedSource {
        let configuration: NativeOverlayRuntimeConfiguration
        let descriptor: NativeSnapshotDescriptor
    }

    private struct CachedPreparedSource {
        let workspaceID: ObjectIdentifier
        let snapshotID: UUID
        let sourceIdentity: String
        let revision: NativeRuntimeRevision
        let manifestDigest: String
        let outputObservations: [NativeCoreOutputObservation]
        let prepared: PreparedSource
    }

    private struct PreparedSourceInput: Sendable {
        let configurationBytes: Data
        let proof: NativeComposedConfigurationProof?
        let token: NativeRuntimeRevision
        let manifestDigest: String
        let workDirectory: String
        let sourceDigestHex: String
        let definitionsDigest: String?
        let productData: NativeProductDataContext?
        let metadataAssets: [NativeAssetBasis]
        let outputObservations: [NativeCoreOutputObservation]
        let originalBytesCount: Int
    }

    private static func revisionToken(from snapshot: NativeDocumentSnapshot) -> NativeRuntimeRevision {
        let revision = snapshot.revision
        return NativeRuntimeRevision(
            documentID: revision.documentID,
            savedRevision: revision.savedRevision,
            draftGeneration: revision.draftGeneration,
            identityGeneration: revision.identityGeneration,
            sourceDigest: revision.draftSourceDigest.hex,
            sidecarDigest: revision.sidecarDigest.hex,
            assetBaseDigest: revision.assetBaseDigest.hex
        )
    }

    private func prepareSourceInput(
        _ workspace: NativeAppWorkspace,
        configuration: NativeOverlayRuntimeConfiguration,
        manifest: NativeRuntimeManifest,
        validateContext: Bool
    ) throws -> PreparedSourceInput {
        guard !validateContext || Self.hasVerifiedSchemaContext(workspace) else {
            throw NativeRuntimeFailure("compositionContext", "已選用核心與完整表單 context 尚未一致")
        }
        let original = workspace.editor
        guard let snapshot = original.snapshot, case .syntaxValid = snapshot.state,
              !workspace.hasUnsavedState, !original.hasUnpreviewedInputs, original.pendingPreview == nil,
              let metadata = original.metadata else {
            throw NativeRuntimeFailure("draftIncomplete", "請先確認表單預覽並保存完整草稿")
        }
        let definitionsDigest = configuration.proof == nil ? nil : try workspace.editor.editableOverlayState.definitionsDigest
        return PreparedSourceInput(
            configurationBytes: configuration.bytes,
            proof: configuration.proof,
            token: Self.revisionToken(from: snapshot),
            manifestDigest: manifest.manifestDigest,
            workDirectory: metadata.workDirectory,
            sourceDigestHex: snapshot.source.digest.hex,
            definitionsDigest: definitionsDigest,
            productData: metadata.productData,
            metadataAssets: metadata.assets,
            outputObservations: outputObservations,
            originalBytesCount: snapshot.source.bytes.count
        )
    }

    nonisolated private static func extractListeners(from bytes: Data) -> [NativeListenerExpectation] {
        guard let doc = NativeDocumentParser.parse(.init(bytes)).document,
              doc.nodes[doc.rootIndex].kind == .object else {
            return []
        }
        return extractListenersFromRootDoc(doc)
    }

    nonisolated private static func extractListenersFromRootDoc(_ doc: NativeParsedDocument) -> [NativeListenerExpectation] {
        func uniqueMemberNode(_ parentIndex: Int, key: String) -> Int? {
            let parent = doc.nodes[parentIndex]
            guard parent.kind == .object else { return nil }
            var foundIndex: Int?
            for memberIdx in parent.memberIndices {
                if doc.members[memberIdx].key.scalarProjection == key {
                    if foundIndex != nil { return nil }
                    foundIndex = doc.members[memberIdx].valueNodeIndex
                }
            }
            return foundIndex
        }

        func normalizedSlice(_ nodeIndex: Int) -> Data? {
            guard let raw = try? doc.source.data(in: doc.nodes[nodeIndex].span) else { return nil }
            return (try? JSONCDocument(raw).jsonData()) ?? raw
        }

        func scalar(_ parentIndex: Int, key: String) -> String? {
            guard let valueIndex = uniqueMemberNode(parentIndex, key: key),
                  let data = normalizedSlice(valueIndex) else { return nil }
            if let string = try? JSONDecoder().decode(String.self, from: data) { return string }
            if let number = try? JSONDecoder().decode(UInt16.self, from: data) { return String(number) }
            return nil
        }

        guard let inboundsIndex = uniqueMemberNode(doc.rootIndex, key: "inbounds"),
              doc.nodes[inboundsIndex].kind == .array else {
            return []
        }

        var listeners: [NativeListenerExpectation] = []
        for itemIndex in doc.nodes[inboundsIndex].childIndices {
            let listen = scalar(itemIndex, key: "listen")
            if ["127.0.0.1", "::1"].contains(listen),
               let port = scalar(itemIndex, key: "listen_port").flatMap(UInt16.init),
               port > 0 {
                let type = scalar(itemIndex, key: "type")
                var networks: [String] = []
                if ["mixed", "http"].contains(type ?? "") { networks = ["tcp"] }
                if type == "direct" {
                    if let netIndex = uniqueMemberNode(itemIndex, key: "network"),
                       let data = normalizedSlice(netIndex) {
                        networks = (try? JSONDecoder().decode([String].self, from: data)) ??
                            (try? JSONDecoder().decode(String.self, from: data)).map { [$0] } ?? []
                    }
                    if networks.isEmpty { networks = ["tcp", "udp"] }
                }
                for network in Set(networks) where ["tcp", "udp"].contains(network) {
                    listeners.append(.init(port: port, udp: network == "udp", ipv6: listen == "::1"))
                }
            }
        }
        return listeners
    }

    nonisolated private static func buildDescriptor(from input: PreparedSourceInput) throws -> NativeSnapshotDescriptor {
        let directory = try NativeFiles.directory(URL(fileURLWithPath: input.workDirectory))
        let listeners = extractListeners(from: input.configurationBytes)
        let resources = try NativeRuntimeResources.locations(input.configurationBytes)
        if let blocked = resources.first(where: { ["protectedReference", "executableResponsibility", "platformResponsibility"].contains($0.disposition) }) {
            throw NativeRuntimeFailure("humanResourceResponsibilityRequired", "請由你處理此保護材料、執行程式或平台責任；原生引用保留，尚未讀取／啟動：" + blocked.pointer)
        }
        var assets: [NativeRuntimeAsset] = []
        let effectiveResources = input.proof == nil ? nil : input.productData?.overlayResources
        if let effectiveResources {
            guard effectiveResources.originalSourceDigest == input.sourceDigestHex,
                  effectiveResources.definitionsDigest == input.definitionsDigest,
                  effectiveResources.effectiveDigest == NativeWire.digest(input.configurationBytes),
                  effectiveResources.compositionDigest == input.manifestDigest else {
                throw NativeRuntimeFailure("effectiveResourcesStale", "有效資產／輸出授權已過期；請重新確認")
            }
        }
        let referenceBasis = effectiveResources?.assetReferences ?? input.productData?.assetReferences ?? []
        for item in resources where ["publicFile", "publicDirectory"].contains(item.disposition) {
            guard let confirmed = referenceBasis.first(where: { $0.pointer == item.pointer }),
                  confirmed.originalLexeme == (try NativeRuntimeResources.lexeme(input.configurationBytes, pointer: item.pointer)),
                  let digest = confirmed.snapshotDigest,
                  let basis = input.metadataAssets.first(where: { $0.id == confirmed.id }),
                  basis.verification == "verifiedSuppliedSnapshot",
                  basis.digest == digest,
                  let byteCount = basis.byteCount, byteCount >= 0 else {
                throw NativeRuntimeFailure("assetConfirmationRequired", "此原生引用尚未取得已保存的公開材料快照：" + item.pointer + "；請至資料頁選取位置、預覽並確認")
            }
            assets.append(.init(
                relativePath: item.nativePath,
                role: item.disposition,
                byteCount: UInt64(byteCount),
                sha256: digest,
                pointer: item.pointer,
                policyID: item.policyID,
                confirmation: confirmed
            ))
        }
        let sortedListeners = Array(Set(listeners)).sorted { $0.port < $1.port }
        var descriptor: NativeSnapshotDescriptor
        if let proof = input.proof {
            descriptor = .init(
                composed: input.token,
                byteCount: UInt64(input.configurationBytes.count),
                proof: proof,
                coreManifestDigest: input.manifestDigest,
                directory: directory,
                assets: assets,
                listeners: sortedListeners
            )
        } else {
            descriptor = NativeSnapshotDescriptor(
                revision: input.token,
                byteCount: UInt64(input.originalBytesCount),
                sourceDigest: input.token.sourceDigest,
                coreDigest: input.token.sourceDigest,
                coreManifestDigest: input.manifestDigest,
                directory: directory,
                assets: assets,
                listeners: sortedListeners
            )
        }
        descriptor.resources = resources
        descriptor.workDirectorySelection = effectiveResources?.workDirectorySelection ?? input.productData?.workDirectorySelection
        descriptor.coreOutputs = (effectiveResources?.coreOutputs ?? input.productData?.coreOutputs ?? []).filter { output in
            resources.contains { $0.pointer == output.pointer && ["logOutput", "cacheOutput"].contains($0.disposition) }
        }
        try NativeRuntimeResources.verifySource(input.configurationBytes, descriptor: descriptor)
        try NativeFiles.verifyAssets(descriptor, requireResourceVector: true, outputObservations: input.outputObservations)
        return descriptor
    }

    private func preparedSource(_ workspace: NativeAppWorkspace, manifest: NativeRuntimeManifest, validateContext: Bool = true) throws -> PreparedSource {
        let configuration = try workspace.overlays.configuration(manifest: manifest)
        let input = try prepareSourceInput(workspace, configuration: configuration, manifest: manifest, validateContext: validateContext)
        preparedSourceBuildCount += 1
        let descriptor = try Self.buildDescriptor(from: input)
        return .init(configuration: configuration, descriptor: descriptor)
    }

    private func preparedSourceOffMain(
        _ workspace: NativeAppWorkspace,
        manifest: NativeRuntimeManifest,
        validateContext: Bool = true,
        requireClientManifestMatch: Bool = true
    ) async throws -> PreparedSource {
        let configuration = try workspace.overlays.configuration(manifest: manifest)
        let input = try prepareSourceInput(workspace, configuration: configuration, manifest: manifest, validateContext: validateContext)
        preparedSourceBuildCount += 1
        let descriptor = try await Task.detached(priority: .userInitiated) {
            try Self.buildDescriptor(from: input)
        }.value
        guard try hasMatchingPreparedIdentity(
            workspace,
            manifest: manifest,
            expectedIdentity: configuration.identity,
            expectedRevision: input.token,
            validateContext: validateContext,
            requireClientManifestMatch: requireClientManifestMatch
        ) else {
            throw NativeRuntimeFailure("staleSnapshot", "配置準備期間草稿或層已改變")
        }
        return .init(configuration: configuration, descriptor: descriptor)
    }

    func storeCheckedPreparedSourceForTesting(
        _ workspace: NativeAppWorkspace,
        snapshotID: UUID,
        manifest: NativeRuntimeManifest,
        validateContext: Bool = true
    ) throws -> PreparedSource {
        let observationsAtBuild = outputObservations
        let prepared = try preparedSource(workspace, manifest: manifest, validateContext: validateContext)
        checkedSnapshot = snapshotID
        checkedDescriptor = prepared.descriptor
        checkedSourceIdentity = prepared.configuration.identity
        cachedPreparedSource = (observationsAtBuild == outputObservations)
            ? CachedPreparedSource(
                workspaceID: ObjectIdentifier(workspace),
                snapshotID: snapshotID,
                sourceIdentity: prepared.configuration.identity,
                revision: prepared.descriptor.revision,
                manifestDigest: manifest.manifestDigest,
                outputObservations: observationsAtBuild,
                prepared: prepared
            )
            : nil
        return prepared
    }

    func resolvePreparedSourceForApply(
        _ workspace: NativeAppWorkspace,
        snapshotID: UUID,
        descriptor: NativeSnapshotDescriptor,
        sourceIdentity: String,
        manifest: NativeRuntimeManifest,
        validateContext: Bool = true,
        requireClientManifestMatch: Bool = true
    ) async throws -> PreparedSource {
        guard try hasMatchingPreparedIdentity(
            workspace,
            manifest: manifest,
            expectedIdentity: sourceIdentity,
            expectedRevision: descriptor.revision,
            validateContext: validateContext,
            requireClientManifestMatch: requireClientManifestMatch
        ) else {
            throw NativeRuntimeFailure("checkRequired", "草稿、資產或核心身分已改變，請重新 check")
        }
        if let cached = cachedPreparedSource,
           cached.workspaceID == ObjectIdentifier(workspace),
           cached.snapshotID == snapshotID,
           cached.sourceIdentity == sourceIdentity,
           cached.revision == descriptor.revision,
           cached.manifestDigest == manifest.manifestDigest,
           cached.outputObservations == outputObservations,
           cached.prepared.descriptor == descriptor,
           cached.prepared.configuration.identity == sourceIdentity {
            lastApplyReusedPreparedSource = true
            return cached.prepared
        }
        cachedPreparedSource = nil
        lastApplyReusedPreparedSource = false
        return try await preparedSourceOffMain(
            workspace,
            manifest: manifest,
            validateContext: validateContext,
            requireClientManifestMatch: requireClientManifestMatch
        )
    }

    private func hasMatchingPreparedIdentity(
        _ workspace: NativeAppWorkspace,
        manifest: NativeRuntimeManifest,
        expectedIdentity: String,
        expectedRevision: NativeRuntimeRevision,
        validateContext: Bool = true,
        requireClientManifestMatch: Bool = true
    ) throws -> Bool {
        guard !validateContext || Self.hasVerifiedSchemaContext(workspace) else {
            return false
        }
        guard (!requireClientManifestMatch || client?.manifest.manifestDigest == manifest.manifestDigest),
              let snapshot = workspace.editor.snapshot,
              case .syntaxValid = snapshot.state,
              !workspace.hasUnsavedState,
              !workspace.editor.hasUnpreviewedInputs,
              workspace.editor.pendingPreview == nil else {
            return false
        }
        guard Self.revisionToken(from: snapshot) == expectedRevision else {
            return false
        }
        return try workspace.overlays.identity(manifest: manifest) == expectedIdentity
    }

    private static func visibleMessage(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{001B}\\[[0-9;]*m", with: "", options: .regularExpression)
    }

    func isEffectiveSnapshot(_ id: UUID) -> Bool {
        id == effectiveSnapshotID || id == receipt?.currentSnapshotID
    }

    func canReuseActiveTUNConfirmation(for plan: NativeTUNPlan) -> Bool {
        guard unknownOperation == nil,
              !requiresCoreRecovery,
              let confirmedPlan = confirmedActiveTUNPlan,
              let confirmedWorkerID = confirmedActiveTUNWorkerID,
              let currentWorker = receipt?.currentWorker ?? receipt?.worker,
              currentWorker.alive,
              currentWorker.instanceID == confirmedWorkerID else {
            return false
        }
        return plan.hasSameTakeoverParameters(as: confirmedPlan)
    }

    func recordTUNApplyResult(plan: NativeTUNPlan?, receipt result: NativeRuntimeReceipt) {
        if let plan,
           result.successful,
           result.stage == "effective",
           result.tun?.isActiveAndHealthy == true,
           let worker = result.currentWorker ?? result.worker,
           worker.alive,
           !requiresCoreRecovery {
            confirmedActiveTUNPlan = plan
            confirmedActiveTUNWorkerID = worker.instanceID
        } else {
            clearActiveTUNConfirmation()
        }
    }

    private func clearActiveTUNConfirmation() {
        confirmedActiveTUNPlan = nil
        confirmedActiveTUNWorkerID = nil
    }

    func recordAdmittedDescriptor(_ descriptor: NativeSnapshotDescriptor, for snapshotID: UUID) {
        admittedDescriptors[snapshotID] = descriptor
    }

    func resolvedEffectiveDescriptor(for receipt: NativeRuntimeReceipt) -> NativeSnapshotDescriptor? {
        func matches(_ candidate: NativeSnapshotDescriptor) -> Bool {
            if let fp = receipt.descriptorFingerprint, fp != candidate.fingerprint { return false }
            if let rev = receipt.descriptorRevision, rev != candidate.revision { return false }
            if let src = receipt.descriptorSourceDigest, src != candidate.sourceDigest { return false }
            if let cur = receipt.currentSourceDigest, cur != candidate.coreDigest { return false }
            if let man = receipt.manifestDigest, man != candidate.coreManifestDigest { return false }
            return true
        }
        if let inline = receipt.descriptor {
            return matches(inline) ? inline : nil
        }
        guard let fingerprint = receipt.descriptorFingerprint else { return nil }
        let candidates: [NativeSnapshotDescriptor] = [
            receipt.currentSnapshotID.flatMap { admittedDescriptors[$0] },
            receipt.snapshotID.flatMap { admittedDescriptors[$0] },
            lastEffectiveDescriptor
        ].compactMap { $0 }
        return candidates.first { $0.fingerprint == fingerprint && matches($0) }
    }

    func receive(_ result: NativeRuntimeReceipt) {
        receipt = result
        observer?(result)
        logbook?.runtimeReceipt(result, composition: observedComposition)
        if let currentSnapshotID = result.currentSnapshotID {
            effectiveSnapshotID = currentSnapshotID
        } else if ["stopped", "shutdown", "idle"].contains(result.stage) {
            effectiveSnapshotID = nil
            lastEffectiveDescriptor = nil
        } else if result.successful, result.stage == "effective", let snapshotID = result.snapshotID {
            effectiveSnapshotID = snapshotID
        }
        if ["effective", "runningReadinessUnknown", "restored"].contains(result.stage),
           let worker = result.currentWorker ?? result.worker, worker.alive,
           let descriptor = resolvedEffectiveDescriptor(for: result),
           worker.inputSHA256 == descriptor.coreDigest {
            lastEffectiveDescriptor = descriptor
        }
        if let confirmedWorkerID = confirmedActiveTUNWorkerID {
            let currentWorker = result.currentWorker ?? result.worker
            let invalidatedStage = ["stopped", "shutdown", "idle", "applyFailed", "restoreFailed", "recoveryRequired", "shutdownRecoveryRequired"].contains(result.stage)
            let tunDegraded = result.tun.map { !$0.isActiveAndHealthy } ?? false
            if invalidatedStage ||
               requiresCoreRecovery ||
               tunDegraded ||
               currentWorker?.alive != true ||
               currentWorker?.instanceID != confirmedWorkerID {
                clearActiveTUNConfirmation()
            }
        }
        if let observations = result.outputObservations {
            let previousObservations = outputObservations
            for value in observations {
                outputObservations.removeAll { $0.authorizationDigest == value.authorizationDigest }
                outputObservations.append(value)
            }
            if outputObservations != previousObservations {
                cachedPreparedSource = nil
            }
        }
        if let code = result.code {
            failure = code + "：" + Self.visibleMessage(result.message ?? "核心操作失敗")
        }
    }

    private func release(_ id: UUID, via client: NativeRuntimeClient) async throws {
        var request = NativeControl("release", sessionID: client.sessionID)
        request.snapshotID = id
        let result = try await client.control(request)
        observer?(result)
        logbook?.runtimeReceipt(result)
        guard result.successful || result.code == "busy" else {
            throw NativeRuntimeFailure(result.code ?? "releaseUnknown", result.message ?? "快照釋放尚未確認")
        }
        if result.sessionID == request.sessionID,
           result.operationID == request.operationID,
           result.snapshotID == id,
           result.stage == "released",
           result.successful,
           result.childrenJoined {
            admittedDescriptors.removeValue(forKey: id)
        }
    }

    func check(_ workspace: NativeAppWorkspace, validatedOverlayDependencies: Bool = false) async {
        guard unknownOperation == nil else {
            failure = "請先回讀尚未確認的操作結果"
            return
        }
        guard !requiresCoreRecovery else {
            failure = "原核心責任尚未確認回收，請先停止並回讀恢復狀態"
            return
        }
        guard !busy else { return }
        busy = true
        failure = nil
        lastCheckTimingMs = [:]
        let checkSignpost = Self.signposter.beginInterval("runtime.check")
        let checkStart = ContinuousClock.now
        var phaseMs: [String: Int] = [:]
        defer {
            phaseMs["totalMs"] = Self.elapsedMilliseconds(since: checkStart)
            lastCheckTimingMs = phaseMs
            Self.signposter.endInterval("runtime.check", checkSignpost)
            Self.perfLogger.info(
                "runtime_check total_ms=\(phaseMs["totalMs", default: 0], privacy: .public) prepare_ms=\(phaseMs["prepareRuntimeMs", default: 0], privacy: .public) descriptor_ms=\(phaseMs["preparedSourceMs", default: 0], privacy: .public) upload_ms=\(phaseMs["uploadMs", default: 0], privacy: .public) core_check_ms=\(phaseMs["coreCheckMs", default: 0], privacy: .public)"
            )
            busy = false
            currentOperation = nil
        }
        let previous = checkedSnapshot
        let preparation = NativeCancellation()
        preparationCancellation = preparation
        defer { preparationCancellation = nil }
        var provisional: UUID?
        checkStatus = "正在執行核心 check"
        checkedSnapshot = nil
        checkedDescriptor = nil
        checkedSourceIdentity = nil
        cachedPreparedSource = nil
        do {
            let connStart = ContinuousClock.now
            let client = try await connection()
            phaseMs["connectMs"] = Self.elapsedMilliseconds(since: connStart)
            if let previous, !isEffectiveSnapshot(previous) { try await release(previous, via: client) }
            if workspace.hasUnsavedState {
                try await workspace.save()
            }
            let prepInterval = Self.signposter.beginInterval("runtime.check.prepareRuntime")
            let prepStart = ContinuousClock.now
            try await workspace.overlays.prepareRuntime(
                manifest: client.manifest,
                cancellation: preparation,
                validateDependencies: !validatedOverlayDependencies
            )
            phaseMs["prepareRuntimeMs"] = Self.elapsedMilliseconds(since: prepStart)
            Self.signposter.endInterval("runtime.check.prepareRuntime", prepInterval)
            guard !preparation.isCancelled else {
                throw NativeRuntimeFailure("localPreparationCancelled", "本地有效配置準備已取消")
            }
            let sourceInterval = Self.signposter.beginInterval("runtime.check.preparedSource")
            let sourceStart = ContinuousClock.now
            let observationsAtPrepared = outputObservations
            let prepared = try await preparedSourceOffMain(workspace, manifest: client.manifest)
            phaseMs["preparedSourceMs"] = Self.elapsedMilliseconds(since: sourceStart)
            Self.signposter.endInterval("runtime.check.preparedSource", sourceInterval)
            let descriptor = prepared.descriptor
            let bytes = prepared.configuration.bytes
            let uploadOperation = UUID()
            currentOperation = uploadOperation
            logbook?.intent(.check, operation: uploadOperation, session: client.sessionID)
            let uploadInterval = Self.signposter.beginInterval("runtime.check.sendSnapshot")
            let uploadStart = ContinuousClock.now
            let sealed = try await client.sendSnapshot(bytes, descriptor: descriptor, operationID: uploadOperation)
            phaseMs["uploadMs"] = Self.elapsedMilliseconds(since: uploadStart)
            Self.signposter.endInterval("runtime.check.sendSnapshot", uploadInterval)
            receive(sealed)
            guard sealed.successful, let id = sealed.snapshotID else {
                throw NativeRuntimeFailure(sealed.code ?? "checkUpload", sealed.message ?? "上傳／接收資料尚未確認；核心 check 未通過")
            }
            provisional = id
            admittedDescriptors[id] = descriptor
            let checkOperation = UUID()
            currentOperation = checkOperation
            logbook?.intent(.check, operation: checkOperation, session: client.sessionID)
            let coreCheckInterval = Self.signposter.beginInterval("runtime.check.core")
            let coreCheckStart = ContinuousClock.now
            let result = try await client.checkConfiguration(snapshotID: id, expectedRevision: descriptor.revision, operationID: checkOperation)
            phaseMs["coreCheckMs"] = Self.elapsedMilliseconds(since: coreCheckStart)
            Self.signposter.endInterval("runtime.check.core", coreCheckInterval)
            receive(result)
            guard try hasMatchingPreparedIdentity(
                workspace,
                manifest: client.manifest,
                expectedIdentity: prepared.configuration.identity,
                expectedRevision: descriptor.revision
            ) else {
                throw NativeRuntimeFailure("staleSnapshot", "check 完成時草稿已改變，需重新檢查")
            }
            if result.successful, result.stage == "checked" {
                checkedSnapshot = id
                checkedDescriptor = descriptor
                checkedSourceIdentity = prepared.configuration.identity
                cachedPreparedSource = (observationsAtPrepared == outputObservations)
                    ? CachedPreparedSource(
                        workspaceID: ObjectIdentifier(workspace),
                        snapshotID: id,
                        sourceIdentity: prepared.configuration.identity,
                        revision: descriptor.revision,
                        manifestDigest: client.manifest.manifestDigest,
                        outputObservations: observationsAtPrepared,
                        prepared: prepared
                    )
                    : nil
                provisional = nil
                checkStatus = "核心 check 通過 · 尚未套用"
            } else {
                checkStatus = result.stage == "cancelledComplete" ? "核心 check 已取消並回收子程序" : "核心 check 未通過"
            }
        } catch {
            logbook?.failureObserved(sessionID: client?.sessionID, operationID: currentOperation)
            failure = NativeProductEnvironment.displayError(error)
            checkStatus = "核心 check 未確認通過"
        }
        if let provisional, let client, !client.isInvalidated {
            do { try await release(provisional, via: client) } catch { failure = NativeProductEnvironment.displayError(error) }
        }
    }

    func previewTUN(_ workspace: NativeAppWorkspace) async {
        do {
            let client = try await connection()
            let bytes = try workspace.overlays.configuration(manifest: client.manifest).bytes
            tunPreview = try NativeTUNPlan.inspect(bytes)?.preview ?? "目前原生配置沒有 TUN；一般核心流程保持。"
        } catch {
            failure = NativeProductEnvironment.displayError(error)
        }
    }

    func helperStatus() async {
        _ = await tunInstallation.verifyManagementReadyForWatchdog()
        do {
            let client = try await connection()
            let result = try await client.tunStatus()
            applyObservedTUNHealth(result)
            if result.successful {
                status = "helper 連通 · " + (result.tun?.stage ?? "未知")
            }
        } catch {
            failure = NativeProductEnvironment.displayError(error)
        }
    }

    func tunHealth(forcePFCheck: Bool = false) async throws -> NativeRuntimeReceipt {
        let client = try await connection()
        let result = try await client.tunHealth(forcePFCheck: forcePFCheck)
        applyObservedTUNHealth(result)
        return result
    }

    func applyObservedTUNHealth(_ result: NativeRuntimeReceipt) {
        let currentWorker = result.worker ?? result.currentWorker
        let currentAlive = currentWorker?.alive == true
        let previousWorker = receipt?.worker ?? receipt?.currentWorker
        let previousAlive = previousWorker?.alive == true
        let workerIdentityChanged = previousWorker?.instanceID != currentWorker?.instanceID
        let incomingRecovery = Self.requiresCoreRecovery(result) || result.scriptResponsibilityRetained == true
        let recoveryChanged = incomingRecovery != requiresCoreRecovery
        let tunDegraded = result.tun.map { !$0.isActiveAndHealthy } ?? false
        let tunChanged = (receipt?.tun?.isActiveAndHealthy != result.tun?.isActiveAndHealthy)
            || (receipt?.tun?.health != result.tun?.health)
            || (receipt?.tun?.stage != result.tun?.stage)
        let snapshotChanged = receipt?.currentSnapshotID != result.currentSnapshotID

        if let confirmedWorkerID = confirmedActiveTUNWorkerID {
            if tunDegraded || !currentAlive || incomingRecovery || currentWorker?.instanceID != confirmedWorkerID {
                clearActiveTUNConfirmation()
            }
        }

        let advisoryStages: Set<String> = ["tunHealth", "tunStatus", "tunRepair", "wakeNotify"]
        let explicitRecoveryStages: Set<String> = ["recoveryRequired", "shutdownRecoveryRequired", "corePrepared", "coreOwned"]
        func resolvedObservedStage(fallback: String) -> String {
            if explicitRecoveryStages.contains(result.stage) {
                return result.stage
            }
            if !currentAlive {
                return result.currentSnapshotID == nil ? "idle" : "workerExited"
            }
            if ["effective", "runningReadinessUnknown"].contains(fallback) {
                return fallback
            }
            return currentWorker?.ready == true ? "effective" : "runningReadinessUnknown"
        }

        guard let existing = receipt else {
            var initial = result
            if advisoryStages.contains(initial.stage) {
                initial.stage = resolvedObservedStage(fallback: initial.stage)
            }
            receipt = initial
            if let currentSnapshotID = initial.currentSnapshotID {
                effectiveSnapshotID = currentSnapshotID
            } else if !currentAlive {
                effectiveSnapshotID = nil
            }
            if incomingRecovery || !currentAlive {
                updateStatus(initial)
            }
            observer?(initial)
            return
        }

        let nextStage = resolvedObservedStage(fallback: existing.stage)
        let stageChanged = existing.stage != nextStage
        guard previousAlive != currentAlive
                || workerIdentityChanged
                || recoveryChanged
                || tunChanged
                || snapshotChanged
                || stageChanged else {
            // Steady-state periodic health poll: keep active receipt/stage intact and avoid
            // redundant SwiftUI re-renders or durable logbook spam every 8 seconds.
            return
        }

        var updated = existing
        updated.worker = result.worker
        updated.currentWorker = result.currentWorker
        updated.currentSnapshotID = result.currentSnapshotID
        updated.tun = result.tun
        updated.coreResponsibility = result.coreResponsibility
        updated.scriptResponsibilityRetained = result.scriptResponsibilityRetained
        updated.stage = nextStage
        if incomingRecovery || result.code != nil {
            updated.code = result.code
            updated.message = result.message
        } else if recoveryChanged {
            updated.code = nil
            updated.message = nil
        }
        if !currentAlive {
            if result.currentSnapshotID == nil {
                effectiveSnapshotID = nil
            }
        } else if let currentSnapshotID = result.currentSnapshotID {
            effectiveSnapshotID = currentSnapshotID
        }
        receipt = updated
        if previousAlive != currentAlive || recoveryChanged || stageChanged {
            updateStatus(updated)
        }
        observer?(updated)
    }

    func tunRepair() async throws -> NativeRuntimeReceipt {
        let client = try await connection()
        let result = try await client.tunRepair()
        applyObservedTUNHealth(result)
        return result
    }

    func notifyWake() async throws -> NativeRuntimeReceipt {
        let client = try await connection()
        let result = try await client.notifyWake()
        applyObservedTUNHealth(result)
        return result
    }

    func cancelObservationReconnect() {
        inFlightObservationReconnectTask?.cancel()
        inFlightObservationReconnectTask = nil
    }

    func reconnectObservationIfNeeded(force: Bool = false) async {
        if let existing = inFlightObservationReconnectTask {
            if force {
                existing.cancel()
                inFlightObservationReconnectTask = nil
            } else {
                await existing.value
                return
            }
        }
        guard !busy,
              unknownOperation == nil,
              !requiresCoreRecovery,
              !observation.connecting else {
            return
        }
        let currentWorker = receipt?.currentWorker ?? receipt?.worker
        let hasStaleWorkerBinding: Bool = {
            guard let workerID = currentWorker?.instanceID,
                  let boundWorkerID = observation.binding?.workerID else {
                return false
            }
            if workerID != boundWorkerID { return true }
            if let inputDigest = currentWorker?.inputSHA256,
               let boundDigest = observation.binding?.sourceDigest,
               inputDigest != boundDigest {
                return true
            }
            return false
        }()
        let streamDegraded = observation.connectionsStreamUnavailableCode != nil
        guard force || !observation.live || hasStaleWorkerBinding || streamDegraded else { return }
        if !force,
           !hasStaleWorkerBinding,
           !streamDegraded,
           observation.shouldBlockAutoReconnect(
               workerID: currentWorker?.instanceID,
               sourceDigest: currentWorker?.inputSHA256
           ) {
            return
        }

        let task = Task { @MainActor [weak self] in
            defer { self?.inFlightObservationReconnectTask = nil }
            guard let self,
                  !Task.isCancelled,
                  !self.busy,
                  self.unknownOperation == nil,
                  !self.requiresCoreRecovery else {
                return
            }
            let activeClient: NativeRuntimeClient
            let reconnectedClient: Bool
            if let existingClient = self.client, !existingClient.isInvalidated {
                activeClient = existingClient
                reconnectedClient = false
            } else {
                guard (Self.available || self.hasTestingClient), let connected = try? await self.connection() else { return }
                activeClient = connected
                reconnectedClient = true
            }
            guard !Task.isCancelled,
                  !self.busy,
                  self.unknownOperation == nil,
                  !self.requiresCoreRecovery else {
                return
            }
            if self.receipt == nil || reconnectedClient {
                let query = NativeControl("query", sessionID: activeClient.sessionID)
                if let queried = try? await activeClient.control(query) {
                    guard !Task.isCancelled,
                          !self.busy,
                          self.unknownOperation == nil,
                          !self.requiresCoreRecovery else {
                        return
                    }
                    self.receive(queried)
                    self.updateStatus(queried)
                }
            }
            guard !Task.isCancelled,
                  !self.busy,
                  self.unknownOperation == nil,
                  !self.requiresCoreRecovery else {
                return
            }
            let latestWorker = self.receipt?.currentWorker ?? self.receipt?.worker
            guard latestWorker?.alive == true else { return }
            if !force,
               self.observation.connectionsStreamUnavailableCode == nil,
               self.observation.shouldBlockAutoReconnect(
                   workerID: latestWorker?.instanceID,
                   sourceDigest: latestWorker?.inputSHA256
               ) {
                return
            }
            await self.observation.connect(activeClient)
        }
        inFlightObservationReconnectTask = task
        await task.value
    }

    func prepareScriptsLifecycle(_ workspace: NativeAppWorkspace, request: NativeControl, descriptor: NativeSnapshotDescriptor, via owner: NativeRuntimeClient) async throws {
        lifecycleScripts = workspace.scripts
        try await workspace.scripts.prepareLifecycle(request, descriptor: descriptor, via: owner)
    }

    func runCancellablePreSend<T: Sendable>(
        cancellation: NativeCancellation,
        _ operation: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        guard !cancellation.isCancelled else {
            throw NativeRuntimeFailure("cancelled", "套用前準備已取消")
        }
        let task = Task<T, Error> { @MainActor in
            try await operation()
        }
        preSendApplyCancel = { task.cancel() }
        defer { preSendApplyCancel = nil }
        do {
            let value = try await task.value
            guard !cancellation.isCancelled else {
                throw NativeRuntimeFailure("cancelled", "套用前準備已取消")
            }
            return value
        } catch is CancellationError {
            throw NativeRuntimeFailure("cancelled", "套用前準備已取消")
        }
    }

    struct PreparedTUNApply: Equatable {
        let plan: NativeTUNPlan
        let confirmationDigest: String
    }

    func prepareTUNForApply(
        configBytes: Data,
        cancellation: NativeCancellation
    ) async throws -> PreparedTUNApply? {
        let inspectedPlan = try await runCancellablePreSend(cancellation: cancellation) {
            try await Task.detached(priority: .userInitiated, operation: {
                try NativeTUNPlan.inspect(configBytes)
            }).value
        }
        guard let plan = inspectedPlan else { return nil }
        tunPreview = plan.preview
        showTUN = true
        return PreparedTUNApply(plan: plan, confirmationDigest: plan.sourceDigest)
    }

    func apply(_ workspace: NativeAppWorkspace) async {
        lifecycleApplyReceipt = nil
        guard unknownOperation == nil else {
            failure = "請先回讀原 operation，不能盲目重送套用"
            return
        }
        guard !requiresCoreRecovery else {
            failure = "原核心責任或 kernel 身分尚未確認，請先回讀／停止原責任"
            return
        }
        guard !busy else { return }
        busy = true
        failure = nil
        lastApplyTimingMs = [:]
        let applySignpost = Self.signposter.beginInterval("runtime.apply")
        let applyStart = ContinuousClock.now
        var phaseMs: [String: Int] = [:]
        defer {
            phaseMs["totalMs"] = Self.elapsedMilliseconds(since: applyStart)
            lastApplyTimingMs = phaseMs
            Self.signposter.endInterval("runtime.apply", applySignpost)
            Self.perfLogger.info(
                "runtime_apply total_ms=\(phaseMs["totalMs", default: 0], privacy: .public) descriptor_ms=\(phaseMs["preparedSourceMs", default: 0], privacy: .public) scripts_ms=\(phaseMs["scriptsPrepareMs", default: 0], privacy: .public) apply_xpc_ms=\(phaseMs["applyXPCMs", default: 0], privacy: .public) observe_ms=\(phaseMs["observeConnectMs", default: 0], privacy: .public)"
            )
            busy = false
            currentOperation = nil
        }
        let preparation = NativeCancellation()
        preparationCancellation = preparation
        defer {
            preparationCancellation = nil
            preSendApplyCancel = nil
        }
        var applySent = false
        var activeClient: NativeRuntimeClient?
        var pendingOperationID: UUID?
        var preparedScriptsLifecycle = false
        do {
            let client = try await runCancellablePreSend(cancellation: preparation) {
                try await self.connection()
            }
            activeClient = client
            let prepInterval = Self.signposter.beginInterval("runtime.apply.preparedSource")
            let prepStart = ContinuousClock.now
            guard let id = checkedSnapshot,
                  let descriptor = checkedDescriptor,
                  let sourceIdentity = checkedSourceIdentity,
                  try hasMatchingPreparedIdentity(
                      workspace,
                      manifest: client.manifest,
                      expectedIdentity: sourceIdentity,
                      expectedRevision: descriptor.revision
                  ) else {
                Self.signposter.endInterval("runtime.apply.preparedSource", prepInterval)
                throw NativeRuntimeFailure("checkRequired", "草稿、資產或核心身分已改變，請重新 check")
            }
            let prepared = try await runCancellablePreSend(cancellation: preparation) {
                try await self.resolvePreparedSourceForApply(
                    workspace,
                    snapshotID: id,
                    descriptor: descriptor,
                    sourceIdentity: sourceIdentity,
                    manifest: client.manifest
                )
            }
            phaseMs["preparedSourceMs"] = Self.elapsedMilliseconds(since: prepStart)
            Self.signposter.endInterval("runtime.apply.preparedSource", prepInterval)
            guard prepared.descriptor == descriptor,
                  prepared.configuration.identity == sourceIdentity else {
                throw NativeRuntimeFailure("checkRequired", "草稿、資產或核心身分已改變，請重新 check")
            }
            var tunConfirmation: String?
            var pendingTUNPlan: NativeTUNPlan?
            var request = NativeControl("apply", sessionID: client.sessionID)
            request.snapshotID = id
            request.expectedRevision = descriptor.revision
            pendingOperationID = request.operationID
            if let preparedTUN = try await prepareTUNForApply(
                configBytes: prepared.configuration.bytes,
                cancellation: preparation
            ) {
                guard try hasMatchingPreparedIdentity(
                    workspace,
                    manifest: client.manifest,
                    expectedIdentity: sourceIdentity,
                    expectedRevision: descriptor.revision
                ) else {
                    throw NativeRuntimeFailure("staleSnapshot", "TUN 預檢期間配置已變更，請重新 check")
                }
                pendingTUNPlan = preparedTUN.plan
                tunConfirmation = preparedTUN.confirmationDigest
                request.tunConfirmation = preparedTUN.confirmationDigest
            }
            let scriptsStart = ContinuousClock.now
            if workspace.scripts.requiresLifecyclePreparation {
                let applyRequest = request
                try await runCancellablePreSend(cancellation: preparation) {
                    try await self.prepareScriptsLifecycle(workspace, request: applyRequest, descriptor: descriptor, via: client)
                }
                preparedScriptsLifecycle = true
            } else {
                lifecycleScripts = workspace.scripts
                try workspace.scripts.ensureNoRetainedLifecycleResponsibility()
            }
            phaseMs["scriptsPrepareMs"] = Self.elapsedMilliseconds(since: scriptsStart)
            guard try hasMatchingPreparedIdentity(
                workspace,
                manifest: client.manifest,
                expectedIdentity: sourceIdentity,
                expectedRevision: descriptor.revision
            ) else {
                throw NativeRuntimeFailure("staleSnapshot", "腳本準備後配置已變更；請重新 check")
            }
            try await runCancellablePreSend(cancellation: preparation) {
                self.cancelObservationReconnect()
                await self.observation.close()
            }
            guard try hasMatchingPreparedIdentity(
                workspace,
                manifest: client.manifest,
                expectedIdentity: sourceIdentity,
                expectedRevision: descriptor.revision
            ) else {
                throw NativeRuntimeFailure("staleSnapshot", "送 Core 前原 checked descriptor 已變更")
            }
            if preparedScriptsLifecycle {
                try workspace.scripts.lifecycleValidateForSend(request.operationID)
            }
            preparationCancellation = nil
            currentOperation = request.operationID
            status = "正在套用 · 可能中斷現有連線"
            logbook?.intent(.apply, operation: request.operationID, session: client.sessionID)
            if preparedScriptsLifecycle {
                workspace.scripts.lifecycleWillSend(request.operationID)
            }
            applySent = true
            let xpcInterval = Self.signposter.beginInterval("runtime.apply.xpc")
            let xpcStart = ContinuousClock.now
            let result = try await client.applyConfiguration(snapshotID: id, expectedRevision: descriptor.revision, tunConfirmation: tunConfirmation, operationID: request.operationID)
            phaseMs["applyXPCMs"] = Self.elapsedMilliseconds(since: xpcStart)
            Self.signposter.endInterval("runtime.apply.xpc", xpcInterval)
            lifecycleApplyReceipt = result
            receive(result)
            recordTUNApplyResult(plan: pendingTUNPlan, receipt: result)
            updateStatus(result)
            if preparedScriptsLifecycle {
                await workspace.scripts.lifecycleReadback(result, via: client)
            }
            if unknownOperation == nil, !requiresCoreRecovery, result.successful {
                checkStatus = "核心 check 通過 · 已提交同一快照"
            }
            let obsStart = ContinuousClock.now
            await observation.connect(client)
            phaseMs["observeConnectMs"] = Self.elapsedMilliseconds(since: obsStart)
        } catch {
            failure = NativeProductEnvironment.displayError(error)
            logbook?.failureObserved(sessionID: client?.sessionID, operationID: currentOperation)
            if !applySent, let discardClient = activeClient, let discardOpID = pendingOperationID {
                await workspace.scripts.discardLifecycleIfPending(for: discardOpID, via: discardClient)
            }
            if applySent, let id = currentOperation {
                clearActiveTUNConfirmation()
                cachedPreparedSource = nil
                unknownOperation = id
                status = "套用結果未知 · 請查詢執行狀態"
            }
        }
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let client = try await connection()
            if let id = unknownOperation {
                var query = NativeControl("query", sessionID: client.sessionID)
                query.targetOperationID = id
                let reconciled = try await client.control(query)
                let terminal = [
                    "effective", "runningReadinessUnknown", "restored", "restoreFailed",
                    "applyFailed", "cancelledComplete", "compositionSelected", "rejected",
                    "checked", "checkFailed", "stopped", "shutdown",
                    "recoveryRequired", "shutdownRecoveryRequired"
                ]
                if terminal.contains(reconciled.stage) {
                    receive(reconciled)
                    await lifecycleScripts?.lifecycleReadback(reconciled, via: client)
                    unknownOperation = nil
                    failure = reconciled.code.map { $0 + "：" + Self.visibleMessage(reconciled.message ?? "") }
                }
            }
            let request = NativeControl("query", sessionID: client.sessionID)
            logbook?.intent(.query, operation: request.operationID, session: client.sessionID)
            let result = try await client.control(request)
            if unknownOperation == nil, let entry = try client.reconcileComposition(result) {
                preferredComposition = entry
                compositionConfirmed?(entry)
            }
            receive(result)
            updateStatus(result)
            await lifecycleScripts?.lifecycleReadback(result, via: client)
            if observation.channel == nil || observation.binding?.workerID != result.worker?.instanceID {
                await observation.connect(client)
            }
            if unknownOperation != nil {
                status = "原操作結果仍未知 · 尚未允許再次套用"
            }
        } catch {
            failure = NativeProductEnvironment.displayError(error)
            status = "執行狀態未知"
        }
    }

    private func updateStatus(_ result: NativeRuntimeReceipt) {
        if Self.requiresCoreRecovery(result) {
            status = "原核心責任尚未確認回收 · 停止／回讀後再操作"
            return
        }
        switch result.stage {
        case "effective":
            status = result.tun?.isActiveAndHealthy == true ? "TUN 核心與 helper 已確認 · 實際流量另行驗證" : "核心與 listener 已就緒 · 實際流量另行驗證"
        case "runningReadinessUnknown":
            status = "核心程序存活 · 就緒尚未確認"
        case "stopped", "shutdown", "idle":
            status = "核心已停止"
        case "restored":
            status = "套用失敗 · 已恢復上一份有效快照"
        default:
            status = result.successful ? "執行狀態：" + result.stage : "核心操作未通過：" + result.stage
        }
    }

    func stop(shutdown: Bool = false) async -> Bool {
        cancelObservationReconnect()
        guard await cancelAndJoin() else { return false }
        await observation.close()
        if unknownOperation != nil {
            await refresh()
            if unknownOperation != nil {
                failure = "原操作結果尚未確認，不能宣稱全部 owned child 已停止"
                return false
            }
        }
        guard let client else {
            status = "核心未啟動"
            return true
        }
        do {
            if let operation = currentOperation {
                let accepted = try await client.cancelOperation(operation)
                observer?(accepted)
                logbook?.runtimeReceipt(accepted)
                while busy { try await Task.sleep(for: .milliseconds(25)) }
            }
            let opID = UUID()
            logbook?.intent(shutdown ? .shutdown : .stop, operation: opID, session: client.sessionID)
            let result = try await (shutdown ? client.shutdownCore(operationID: opID) : client.stopCore(operationID: opID))
            receive(result)
            updateStatus(result)
            guard result.stage == (shutdown ? "shutdown" : "stopped"),
                  result.successful,
                  result.childrenJoined else {
                throw NativeRuntimeFailure("stopUnknown", "停止結果或子程序回收尚未確認")
            }
            lifecycleScripts?.lifecycleStopped(via: client)
            await observation.reconcile(via: client)
            effectiveSnapshotID = nil
            clearActiveTUNConfirmation()
            checkedSnapshot = nil
            checkedDescriptor = nil
            checkedSourceIdentity = nil
            cachedPreparedSource = nil
            checkStatus = "執行快照已釋放 · 需重新核心 check"
            if shutdown {
                cancelPrewarm()
                admittedDescriptors = [:]
                client.disconnect()
                self.client = nil
            }
            return true
        } catch {
            failure = NativeProductEnvironment.displayError(error)
            status = "停止結果未知 · 尚未確認子程序回收"
            return false
        }
    }

    func cancel() async {
        preparationCancellation?.cancel()
        tunInstallation.cancelPendingConfirmation()
        preSendApplyCancel?()
        guard let client, let operation = currentOperation else { return }
        logbook?.intent(.cancel, operation: operation, session: client.sessionID)
        do {
            receive(try await client.cancelOperation(operation))
        } catch {
            failure = NativeProductEnvironment.displayError(error)
        }
    }

    func cancelAndJoin() async -> Bool {
        cancelPrewarm()
        guard busy else { return true }
        await cancel()
        let deadline = Date().addingTimeInterval(12)
        while busy {
            guard Date() < deadline else {
                failure = "目前有效配置／核心操作尚未回收；保留視窗與文件"
                return false
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return unknownOperation == nil
    }
}
