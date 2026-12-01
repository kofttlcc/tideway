import Foundation

package struct NativeRevisionToken: Sendable, Hashable {
    package let documentID: UUID
    package let savedRevision: UInt64
    package let draftGeneration: UInt64
    /// Session identity/classification changes can occur without a source byte change.
    package let identityGeneration: UInt64
    package let baseSourceDigest: NativeDigest
    package let draftSourceDigest: NativeDigest
    package let sidecarDigest: NativeDigest
    package let assetBaseDigest: NativeDigest
}
package enum NativeDraftState: Sendable, Equatable {
    case syntaxValid
    case structuredIncomplete([NativeKeyIdentity])
    case rawInvalid
    case resourceUnavailable
    case cancelled
}
package struct NativeDocumentSnapshot: Sendable, CustomReflectable, CustomDebugStringConvertible {
    package let source: NativeByteSource
    package let savedSource: NativeByteSource
    package let document: NativeParsedDocument?
    package let lastValidDocument: NativeParsedDocument?
    package let revision: NativeRevisionToken
    package let state: NativeDraftState
    package let diagnostics: [NativeDiagnostic]
    package let parseFailure: NativeDocumentFailure?
    package let rawTokens: [NativeToken]
    package var debugDescription: String {
        "NativeDocumentSnapshot(doc=\(revision.documentID), gen=\(revision.draftGeneration), bytes=\(source.bytes.count), diagnostics=\(diagnostics.count))"
    }
    package var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .struct)
    }
    package func resolve(_ pointer: String) -> NativePointerResolution {
        guard let document else { return .invalid(.invalidRawDraft) }
        return document.resolve(pointer, documentID: revision.documentID, generation: revision.draftGeneration)
    }
    package func occurrences(_ trail: [NativeOccurrenceStep]) throws -> NativeNodeReference {
        guard let document else { throw NativeDocumentFailure.invalidRawDraft }
        return try document.resolveOccurrences(trail, documentID: revision.documentID, generation: revision.draftGeneration)
    }
    package func value(_ ref: NativeNodeReference, budget: NativeResourceBudget = .init()) throws -> NativeValueProjection {
        guard let document else { throw NativeDocumentFailure.invalidRawDraft }
        return try document.value(ref, documentID: revision.documentID, generation: revision.draftGeneration, budget: budget)
    }
}
package struct NativeEditPreview: Sendable {
    package let operationID: UUID
    package let fingerprint: NativeDigest
    package let expected: NativeRevisionToken
    package let patches: [NativeEditPatch]
    package let candidateSource: NativeByteSource
    package let effects: [NativeEditEffect]
    package let archivedAtoms: [NativeArchivedAtom]
    package var requiredAcknowledgements: Set<Int> {
        Set(effects.filter(\.requiresAcknowledgement).map(\.id))
    }
    let sessionID: UUID
    let previewID: UUID
    let candidateDocument: NativeParsedDocument
    let resultingState: NativeDraftState
}
package struct NativeArchiveReference: Sendable, Equatable {
    package let archiveID: UUID
    package let nodeID: UInt64
    package let originalSpan: NativeByteSpan
    package let digest: NativeDigest
    package let byteCount: Int
}
/// Retry ledger stores this compact immutable result, never an entire historical snapshot.
package struct NativeCommitReceipt: Sendable, Equatable {
    package let operationID: UUID
    package let fingerprint: NativeDigest
    package let before: NativeRevisionToken
    package let afterRevision: NativeRevisionToken
    package let afterSourceDigest: NativeDigest
    package let sourceChanged: Bool
    package let identityChanged: Bool
    package let archiveReferences: [NativeArchiveReference]
}
package struct NativeCommitResult: Sendable {
    package let receipt: NativeCommitReceipt
    /// Current session view at return. On a retry it may be newer than receipt.afterRevision.
    package let snapshot: NativeDocumentSnapshot
    package let archivedAtoms: [NativeArchivedAtom]
    package var operationID: UUID { receipt.operationID }
    package var fingerprint: NativeDigest { receipt.fingerprint }
    package var before: NativeRevisionToken { receipt.before }
    package var sourceChanged: Bool { receipt.sourceChanged }
    package var identityChanged: Bool { receipt.identityChanged }
}
package struct NativeSessionPolicy: Sendable {
    package let maximumPendingPreviews: Int
    package init(maximumPendingPreviews: Int = 4) {
        self.maximumPendingPreviews = max(0, maximumPendingPreviews)
    }
}
package struct NativeRetentionStatistics: Sendable {
    package let estimatedOwnedBytes: Int
    package let pendingPreviews: Int
    package let ledgerEntries: Int
    package let archivedAtoms: Int
}
private struct NativeOperationRecord {
    let fingerprint: NativeDigest
    var preview: NativeEditPreview?
    var previewID: UUID?
    var receipt: NativeCommitReceipt?
}

/// In-process draft writer. File commits are performed by the separate store; acknowledgements only advance its saved basis.
package actor NativeDocumentSession {
    private let sessionID = UUID()
    private let documentID: UUID
    private var savedSource: NativeByteSource
    private var source: NativeByteSource
    private var document: NativeParsedDocument?
    private var lastValid: NativeParsedDocument?
    private var revision: NativeRevisionToken
    private var state: NativeDraftState
    private var diagnostics: [NativeDiagnostic]
    private var rawTokens: [NativeToken]
    private var parseFailure: NativeDocumentFailure?
    private var nextNodeID: UInt64
    private var records: [UUID: NativeOperationRecord] = [:]
    private var archives: [UUID: NativeArchivedAtom] = [:]
    private let retentionBudget: NativeResourceBudget
    private let policy: NativeSessionPolicy

    package init(source: NativeByteSource, documentID: UUID = UUID(), savedRevision: UInt64 = 0,
                 initialDraftGeneration: UInt64 = 0, sidecarDigest: NativeDigest = .empty,
                 assetBaseDigest: NativeDigest = .empty, budget: NativeResourceBudget = .init(),
                 cancellation: NativeCancellation? = nil, policy: NativeSessionPolicy = .init()) {
        self.documentID = documentID; self.savedSource = source; self.source = source
        self.retentionBudget = budget; self.policy = policy
        let parsed = NativeDocumentParser.parse(source, budget: budget, cancellation: cancellation)
        document = parsed.document; lastValid = parsed.document; diagnostics = parsed.diagnostics
        rawTokens = parsed.rawTokens
        parseFailure = parsed.failure; state = Self.state(for: parsed.failure)
        nextNodeID = parsed.document?.nextNodeID ?? 1
        revision = .init(documentID: documentID, savedRevision: savedRevision, draftGeneration: initialDraftGeneration,
            identityGeneration: 0, baseSourceDigest: source.digest, draftSourceDigest: source.digest,
            sidecarDigest: sidecarDigest, assetBaseDigest: assetBaseDigest)
    }
    package func snapshot() -> NativeDocumentSnapshot {
        .init(source: source, savedSource: savedSource, document: document, lastValidDocument: lastValid,
            revision: revision, state: state, diagnostics: diagnostics, parseFailure: parseFailure, rawTokens: rawTokens)
    }
    /// Advances the saved basis from a confirmed complete store result. Never replaces a later draft/CST/classification.
    package func acknowledgeSave(_ result: NativeSaveResult) throws -> NativeDocumentSnapshot {
        guard result.currentlyComplete, let committed = result.currentView.committed,
              result.receipt.documentID == documentID, committed.metadata.draft.documentID == documentID,
              committed.revision >= revision.savedRevision else { throw NativeStoreFailure.staleBasis }
        let sourceDigest = committed.source.digest
        let sidecar = NativeDigest.hash(committed.metadataBytes)
        let assets = NativeDigest(hex: committed.metadata.assetBaseDigest)
        if committed.revision == revision.savedRevision, sourceDigest == revision.baseSourceDigest,
           sidecar == revision.sidecarDigest, assets == revision.assetBaseDigest { return snapshot() }
        guard revision.identityGeneration < UInt64.max else { throw NativeDocumentFailure.revisionOverflow }
        // Budget the additional saved snapshot conservatively before publishing the new basis.
        if committed.source.identity != source.identity && committed.source.identity != savedSource.identity {
            try enforce(additional: committed.source.count, budget: retentionBudget)
        }
        savedSource = committed.source
        revision = .init(documentID: documentID, savedRevision: committed.revision,
            draftGeneration: revision.draftGeneration, identityGeneration: revision.identityGeneration + 1,
            baseSourceDigest: sourceDigest, draftSourceDigest: source.digest, sidecarDigest: sidecar, assetBaseDigest: assets)
        invalidatePending()
        return snapshot()
    }
    package func archivedAtoms() -> [NativeArchivedAtom] {
        archives.values.sorted { $0.archiveID.uuidString < $1.archiveID.uuidString }
    }
    package func releaseArchive(_ archiveID: UUID) -> Bool { archives.removeValue(forKey: archiveID) != nil }
    package func committedReceipt(operationID: UUID) -> NativeCommitReceipt? { records[operationID]?.receipt }
    package func retentionStatistics() throws -> NativeRetentionStatistics {
        .init(estimatedOwnedBytes: try ownedEstimate(), pendingPreviews: records.values.filter { $0.preview != nil }.count,
            ledgerEntries: records.count, archivedAtoms: archives.count)
    }
    package func resolve(_ pointer: String, expected: NativeRevisionToken) throws -> NativePointerResolution {
        try require(expected); return snapshot().resolve(pointer)
    }
    package func value(_ ref: NativeNodeReference, expected: NativeRevisionToken) throws -> NativeValueProjection {
        try require(expected); return try snapshot().value(ref)
    }
    package func preview(edits: [NativeEdit], expected: NativeRevisionToken, operationID: UUID = UUID(),
                         budget: NativeResourceBudget = .init(), cancellation: NativeCancellation? = nil) throws -> NativeEditPreview {
        let fingerprint = NativeOperationFingerprint.structured(edits, expected: expected)
        if let old = records[operationID] {
            guard old.fingerprint == fingerprint else { throw NativeDocumentFailure.operationPayloadConflict }
            if let preview = old.preview { return preview }
            if old.receipt != nil { throw NativeDocumentFailure.operationAlreadyCommitted }
        }
        try require(expected)
        guard let document else { throw NativeDocumentFailure.invalidRawDraft }
        if records[operationID] == nil {
            try enforce(additional: 1024, budget: budget)
            records[operationID] = .init(fingerprint: fingerprint, preview: nil, previewID: nil, receipt: nil)
        }
        let pending = records.values.filter { $0.preview != nil }.count
        guard pending < policy.maximumPendingPreviews else {
            throw NativeDocumentFailure.tooManyPreviews(limit: policy.maximumPendingPreviews)
        }
        let planningBudget = try remainingBudget(budget)
        var planner = NativeEditPlanner(document: document, documentID: documentID, generation: revision.draftGeneration,
            budget: planningBudget, cancellation: cancellation)
        let plan = try planner.build(edits)
        let activePatches = try plan.patches.filter { try !source.equals($0.oldSpan, $0.replacement) || !$0.transfers.isEmpty }
        let candidate: NativeByteSource
        var parsed: NativeParsedDocument
        if activePatches.isEmpty {
            candidate = source; parsed = document
        } else {
            var bytesEstimate = source.count
            for patch in activePatches {
                bytesEstimate = try Self.add(bytesEstimate, patch.replacement.count - patch.oldSpan.count)
            }
            let planBytes = try planStorageEstimate(plan)
            try enforce(additional: try Self.add(bytesEstimate, planBytes), budget: budget)
            // ownedEstimate already includes the current source/CST.
            candidate = try document.applying(activePatches, budget: planningBudget, cancellation: cancellation,
                accountCurrentDocument: false)
            let available: NativeResourceBudget
            if let limit = planningBudget.maximumEstimatedBytes {
                available = .init(maximumEstimatedBytes: max(0, limit - planBytes))
            } else { available = planningBudget }
            let result = NativeDocumentParser.parse(candidate, budget: available,
                cancellation: cancellation, firstNodeID: nextNodeID)
            if let failure = result.failure { throw failure }
            guard let newDocument = result.document else { throw NativeDocumentFailure.invalidEditValue }
            parsed = newDocument
            try parsed.reconnectIdentities(from: document, patches: activePatches)
            nextNodeID = parsed.nextNodeID
        }
        let extraSource = candidate.identity == source.identity ? 0 : parsed.estimatedBytes
        try enforce(additional: try Self.add(extraSource, planStorageEstimate(plan)), budget: budget)
        let missing: [NativeKeyIdentity]
        if edits.contains(where: { if case .switchType = $0 { return true }; return false }) { missing = plan.missingRequired }
        else if case let .structuredIncomplete(previous) = state { missing = previous }
        else { missing = [] }
        let preview = NativeEditPreview(operationID: operationID, fingerprint: fingerprint, expected: expected,
            patches: activePatches, candidateSource: candidate, effects: plan.effects, archivedAtoms: plan.archives,
            sessionID: sessionID, previewID: UUID(), candidateDocument: parsed,
            resultingState: missing.isEmpty ? .syntaxValid : .structuredIncomplete(missing))
        records[operationID] = .init(fingerprint: fingerprint, preview: preview, previewID: preview.previewID, receipt: nil)
        return preview
    }
    /// Drops the engine's strong candidate/archive/patch references; caller handles have ordinary value lifetimes.
    package func discardPreview(_ preview: NativeEditPreview) throws -> Bool {
        guard preview.sessionID == sessionID, let record = records[preview.operationID],
              record.fingerprint == preview.fingerprint else { throw NativeDocumentFailure.foreignPreview }
        guard record.receipt == nil, record.previewID == preview.previewID else { return false }
        let hadCandidate = record.preview != nil
        records[preview.operationID]?.preview = nil
        return hadCandidate
    }
    package func commit(_ preview: NativeEditPreview, acknowledgedEffects: Set<Int> = []) throws -> NativeCommitResult {
        guard preview.sessionID == sessionID, let record = records[preview.operationID],
              record.fingerprint == preview.fingerprint else {
            throw NativeDocumentFailure.foreignPreview
        }
        if let receipt = record.receipt { return result(receipt) }
        try require(preview.expected)
        guard record.preview != nil, record.previewID == preview.previewID else { throw NativeDocumentFailure.previewDiscarded }
        guard preview.requiredAcknowledgements.isSubset(of: acknowledgedEffects) else {
            throw NativeDocumentFailure.acknowledgementRequired
        }
        let before = revision
        let changed = !source.bytes.elementsEqual(preview.candidateSource.bytes)
        let identityChanged = document?.nodes.map(\.id) != preview.candidateDocument.nodes.map(\.id)
        let newRevision = try advanced(sourceDigest: preview.candidateSource.digest,
            sourceChanged: changed, identityChanged: !changed && (identityChanged || preview.resultingState != state))
        source = preview.candidateSource; document = preview.candidateDocument; lastValid = document
        revision = newRevision; state = preview.resultingState; diagnostics = document?.diagnostics ?? []
        rawTokens = preview.candidateDocument.tokens
        parseFailure = nil
        for atom in preview.archivedAtoms { archives[atom.archiveID] = atom }
        let receipt = NativeCommitReceipt(operationID: preview.operationID, fingerprint: preview.fingerprint,
            before: before, afterRevision: revision, afterSourceDigest: source.digest,
            sourceChanged: changed, identityChanged: identityChanged,
            archiveReferences: preview.archivedAtoms.map {
                .init(archiveID: $0.archiveID, nodeID: $0.nodeID, originalSpan: $0.originalSpan,
                    digest: $0.digest, byteCount: $0.bytes.count)
            })
        records[preview.operationID]?.receipt = receipt
        records[preview.operationID]?.preview = nil
        if revision != before { invalidatePending() }
        return result(receipt)
    }
    package func replaceRawDraft(bytes: Data, expected: NativeRevisionToken, operationID: UUID = UUID(),
                                 budget: NativeResourceBudget = .init(),
                                 cancellation: NativeCancellation? = nil) throws -> NativeCommitResult {
        let fingerprint = NativeOperationFingerprint.raw(bytes, expected: expected)
        if let record = records[operationID] {
            guard record.fingerprint == fingerprint, let receipt = record.receipt else {
                throw NativeDocumentFailure.operationPayloadConflict
            }
            return result(receipt)
        }
        try require(expected)
        let before = revision
        let previousState = state
        let changed = !source.bytes.elementsEqual(bytes)
        let candidate = changed ? NativeByteSource(bytes) : source
        let parsed: NativeParseResult
        if !changed && document != nil {
            parsed = .init(source: source, document: document, failure: parseFailure, diagnostics: diagnostics)
        } else {
            let available = try remainingBudget(budget)
            parsed = NativeDocumentParser.parse(candidate, budget: available, cancellation: cancellation, firstNodeID: nextNodeID)
        }
        let identityChanged = document?.nodes.map(\.id) != parsed.document?.nodes.map(\.id)
        let newRevision = try advanced(sourceDigest: candidate.digest, sourceChanged: changed,
            identityChanged: !changed && identityChanged)
        source = candidate; document = parsed.document
        if let valid = parsed.document { lastValid = valid; nextNodeID = valid.nextNodeID }
        revision = newRevision
        // Byte-identical raw text is not evidence that known required fields became complete.
        if parsed.document != nil, case .structuredIncomplete = previousState { state = previousState }
        else { state = Self.state(for: parsed.failure) }
        diagnostics = parsed.diagnostics; parseFailure = parsed.failure; rawTokens = parsed.rawTokens
        let receipt = NativeCommitReceipt(operationID: operationID, fingerprint: fingerprint, before: before,
            afterRevision: revision, afterSourceDigest: source.digest, sourceChanged: changed,
            identityChanged: identityChanged, archiveReferences: [])
        records[operationID] = .init(fingerprint: fingerprint, preview: nil, previewID: nil, receipt: receipt)
        if revision != before { invalidatePending() }
        return result(receipt)
    }
    /// Only a caller with an explicit classification may clear known missing requirements.
    /// Syntax success alone does not assert that a branch is complete or accepted by the core.
    package func reclassifyDraft(missingRequiredKeys: [NativeKeyIdentity], classificationID: String,
        expected: NativeRevisionToken, operationID: UUID = UUID()) throws -> NativeCommitResult {
        let fingerprint = NativeOperationFingerprint.classification(missingRequiredKeys, id: classificationID, expected: expected)
        if let record = records[operationID] {
            guard record.fingerprint == fingerprint, let receipt = record.receipt else {
                throw NativeDocumentFailure.operationPayloadConflict
            }
            return result(receipt)
        }
        try require(expected)
        guard document != nil, !classificationID.isEmpty else { throw NativeDocumentFailure.invalidRawDraft }
        try enforce(additional: 1024, budget: .init())
        let before = revision
        let newState: NativeDraftState = missingRequiredKeys.isEmpty ? .syntaxValid : .structuredIncomplete(missingRequiredKeys)
        revision = try advanced(sourceDigest: source.digest, sourceChanged: false, identityChanged: newState != state)
        state = newState
        let receipt = NativeCommitReceipt(operationID: operationID, fingerprint: fingerprint, before: before,
            afterRevision: revision, afterSourceDigest: source.digest, sourceChanged: false, identityChanged: false, archiveReferences: [])
        records[operationID] = .init(fingerprint: fingerprint, preview: nil, previewID: nil, receipt: receipt)
        if revision != before { invalidatePending() }
        return result(receipt)
    }
    private func result(_ receipt: NativeCommitReceipt) -> NativeCommitResult {
        .init(receipt: receipt, snapshot: snapshot(),
            archivedAtoms: receipt.archiveReferences.compactMap { archives[$0.archiveID] })
    }
    private func invalidatePending() {
        for id in Array(records.keys) where records[id]?.preview != nil { records[id]?.preview = nil }
    }
    private func maximumBudget(_ supplied: NativeResourceBudget) -> Int? {
        switch (retentionBudget.maximumEstimatedBytes, supplied.maximumEstimatedBytes) {
        case let (a?, b?): min(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }
    }
    private func remainingBudget(_ supplied: NativeResourceBudget) throws -> NativeResourceBudget {
        guard let limit = maximumBudget(supplied) else { return .init() }
        return .init(maximumEstimatedBytes: max(0, limit - (try ownedEstimate())))
    }
    private func enforce(additional: Int, budget: NativeResourceBudget) throws {
        guard let limit = maximumBudget(budget) else { return }
        let required = try Self.add(ownedEstimate(), additional)
        guard required <= limit else {
            throw NativeDocumentFailure.resourceUnavailable(requiredEstimate: required, budget: limit)
        }
    }
    private func ownedEstimate() throws -> Int {
        var sources: [UUID: Int] = [:]
        func source(_ value: NativeByteSource, estimate: Int? = nil) {
            sources[value.identity] = max(sources[value.identity] ?? 0, estimate ?? value.count)
        }
        source(self.source); source(savedSource)
        if let document { source(document.source, estimate: document.estimatedBytes) }
        if let lastValid { source(lastValid.source, estimate: lastValid.estimatedBytes) }
        var extra = try Self.multiply(records.count, 1024)
        if document == nil {
            extra = try Self.add(extra, Self.add(Self.multiply(rawTokens.count, 64), Self.multiply(diagnostics.count, 96)))
        }
        for record in records.values {
            if let preview = record.preview {
                source(preview.candidateSource, estimate: preview.candidateDocument.estimatedBytes)
                var plan = NativeEditPlan()
                plan.patches = preview.patches; plan.archives = preview.archivedAtoms; plan.effects = preview.effects
                extra = try Self.add(extra, planStorageEstimate(plan))
            }
            if let receipt = record.receipt {
                extra = try Self.add(extra, Self.multiply(receipt.archiveReferences.count, 128))
            }
        }
        for atom in archives.values { extra = try Self.add(extra, atom.bytes.count + 128) }
        for estimate in sources.values { extra = try Self.add(extra, estimate) }
        return extra
    }
    private func planStorageEstimate(_ plan: NativeEditPlan) throws -> Int {
        var total = try Self.multiply(plan.effects.count, 256)
        for patch in plan.patches {
            total = try Self.add(total, Self.add(patch.replacement.count, Self.multiply(patch.transfers.count, 32)))
        }
        for atom in plan.archives { total = try Self.add(total, atom.bytes.count + 128) }
        return total
    }
    private static func add(_ a: Int, _ b: Int) throws -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        guard !overflow, sum >= 0 else { throw NativeDocumentFailure.arithmeticOverflow }
        return sum
    }
    private static func multiply(_ a: Int, _ b: Int) throws -> Int {
        let (product, overflow) = a.multipliedReportingOverflow(by: b)
        guard !overflow, product >= 0 else { throw NativeDocumentFailure.arithmeticOverflow }
        return product
    }
    private func require(_ expected: NativeRevisionToken) throws {
        guard expected == revision else { throw NativeDocumentFailure.staleRevision }
    }
    private func advanced(sourceDigest: NativeDigest, sourceChanged: Bool, identityChanged: Bool) throws -> NativeRevisionToken {
        guard !sourceChanged || revision.draftGeneration < UInt64.max,
              !identityChanged || revision.identityGeneration < UInt64.max else {
            throw NativeDocumentFailure.revisionOverflow
        }
        return .init(documentID: documentID, savedRevision: revision.savedRevision,
            draftGeneration: revision.draftGeneration + (sourceChanged ? 1 : 0),
            identityGeneration: revision.identityGeneration + (identityChanged ? 1 : 0),
            baseSourceDigest: revision.baseSourceDigest, draftSourceDigest: sourceDigest,
            sidecarDigest: revision.sidecarDigest, assetBaseDigest: revision.assetBaseDigest)
    }
    private static func state(for failure: NativeDocumentFailure?) -> NativeDraftState {
        switch failure {
        case nil: .syntaxValid
        case .resourceUnavailable: .resourceUnavailable
        case .cancelled: .cancelled
        default: .rawInvalid
        }
    }
}
