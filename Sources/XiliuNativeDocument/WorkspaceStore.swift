import Foundation

package enum NativeInternalCommitState: String, Codable, Sendable { case unchanged, committed, notCommitted }
package enum NativeWorkSyncState: String, Codable, Sendable { case unchanged, synchronized, pending, conflict }
package enum NativeSaveStatus: String, Codable, Sendable { case saveComplete, committedWorkPending, committedWorkConflict, externalConflict }
package struct NativeInternalCommitReceipt: Codable, Equatable, Sendable {
    package let state: NativeInternalCommitState
    package let revisionID: UUID?
    package let revision: UInt64
    package let sourceDigest: String
    package let metadataDigest: String
    package let assetBaseDigest: String
}
package struct NativeWorkSyncReceipt: Codable, Equatable, Sendable {
    package let state: NativeWorkSyncState
    package let observed: NativeFileGuard?
    package let conflictID: UUID?
    package let detail: String?
}
package struct NativeSaveReceipt: Codable, Equatable, Sendable {
    package let operationID: UUID
    package let fingerprint: String
    package let documentID: UUID
    package let internalCommit: NativeInternalCommitReceipt
    package let workCopySync: NativeWorkSyncReceipt
    package var status: NativeSaveStatus {
        if internalCommit.state == .notCommitted { return .externalConflict }
        if workCopySync.state == .pending { return .committedWorkPending }
        if workCopySync.state == .conflict { return .committedWorkConflict }
        return .saveComplete
    }
}
package struct NativeStoreBasis: Codable, Equatable, Sendable {
    package let current: NativeFileGuard?
    package let revisionID: UUID?
    package let commonBaseID: UUID?
    package let work: NativeFileGuard?
}
package struct NativeStoreRevision: Sendable {
    package let id: UUID
    package let revision: UInt64
    package let sourceRevisionID: UUID
    package let source: NativeByteSource
    package let metadata: NativeStoredMetadata
    package let metadataBytes: Data
    package let commitDigest: String
}
package struct NativeStoreView: Sendable {
    package let basis: NativeStoreBasis
    package let committed: NativeStoreRevision?
    package let commonBase: NativeStoreRevision?
    package let work: NativeByteSource?
    package let workIssue: String?
    package let workSyncKnown: Bool
}
package struct NativeSaveResult: Sendable {
    // Immutable historical receipt, distinct from the newly observed filesystem view.
    package let receipt: NativeSaveReceipt
    package let currentView: NativeStoreView
    package let historicalRetry: Bool
    package var currentlyComplete: Bool {
        receipt.status == .saveComplete && currentView.committed?.id == receipt.internalCommit.revisionID &&
            currentView.work?.digest.hex == receipt.internalCommit.sourceDigest && currentView.workIssue == nil && currentView.workSyncKnown
    }
}
package struct NativeStorePolicy: Sendable {
    package let maximumSourceBytes: Int?
    package let maximumOperationBytes: Int?
    package let maxRetainedOperations: Int
    package let maxRetainedRevisions: Int
    package init(
        maximumSourceBytes: Int? = nil,
        maximumOperationBytes: Int? = nil,
        maxRetainedOperations: Int = 16,
        maxRetainedRevisions: Int = 20
    ) {
        self.maximumSourceBytes = maximumSourceBytes
        self.maximumOperationBytes = maximumOperationBytes
        self.maxRetainedOperations = max(2, maxRetainedOperations)
        self.maxRetainedRevisions = max(5, maxRetainedRevisions)
    }
}
package enum NativeStoreCut: String, Codable, CaseIterable, Sendable {
    case inputCaptured, revisionReady, beforeCurrentExchange, afterCurrentExchange, currentConfirmed
    case beforeWorkExchange, afterWorkExchange, workConfirmed, resultWritten
}
package struct NativeStoreHooks: Sendable {
    package let action: @Sendable (NativeStoreCut, String) throws -> Void
    package init(_ action: @escaping @Sendable (NativeStoreCut, String) throws -> Void) { self.action = action }
}
package struct NativeStoreSaveRequest: Sendable {
    package let operationID: UUID
    package let basis: NativeStoreBasis
    package let source: NativeByteSource
    package let metadata: NativeMetadataDraft
    package let suppliedAssets: [NativeProvidedAsset]
    package let allowInvalidOrIncomplete: Bool
    package let resolutionOf: UUID?
    package init(operationID: UUID = UUID(), basis: NativeStoreBasis, source: NativeByteSource,
                 metadata: NativeMetadataDraft, suppliedAssets: [NativeProvidedAsset] = [],
                 allowInvalidOrIncomplete: Bool = false, resolutionOf: UUID? = nil) {
        self.operationID = operationID; self.basis = basis; self.source = source; self.metadata = metadata
        self.suppliedAssets = suppliedAssets; self.allowInvalidOrIncomplete = allowInvalidOrIncomplete; self.resolutionOf = resolutionOf
    }
}
struct StoreCommit: Codable, Equatable {
    let format: Int
    let documentID: UUID
    let revisionID: UUID
    let revision: UInt64
    let sourceRevisionID: UUID
    let sourceDigest: String
    let metadataDigest: String
    let assetBaseDigest: String
    let operationID: UUID
    let parentRevisionID: UUID?
    let parentCommitDigest: String?
    let commonBaseID: UUID?
}
struct StoreManifest: Codable, Equatable {
    let format: Int
    let commit: StoreCommit
    let commitDigest: String
}
struct StoreRequestRecord: Codable, Equatable {
    let format: Int
    let fingerprint: String
    let operationID: UUID
    let basis: NativeStoreBasis
    let sourceDigest: String
    let metadataDigest: String
    let suppliedAssets: [NativeAssetBasis]
    let allowInvalidOrIncomplete: Bool
    let resolutionOf: UUID?
}
struct StoreSwapReady: Codable {
    let stagedName: String
    let stagedGuard: NativeFileGuard
    let expected: NativeFileGuard?
    let digest: String
}
struct StoreConfirmation: Codable {
    let guardValue: NativeFileGuard
    let displaced: NativeFileGuard?
}
struct StoreSyncProof: Codable {
    let revisionID: UUID
    let commitDigest: String
    let sourceDigest: String
    let operationID: UUID
    let observed: NativeFileGuard
}
struct StoreConflictRecord: Codable {
    let format: Int
    let id: UUID
    let operationID: UUID
    let reason: String
    let baseDigest: String
    let localDigest: String
    let externalDigest: String?
    let currentObservation: NativeFileGuard?
    let workObservation: NativeFileGuard?
    let workIssue: String?
}
struct StoreHistoryFloor: Codable, Equatable {
    let format: Int
    let documentID: UUID
    let floorRevisionID: UUID
    let floorRevision: UInt64
    let floorCommitDigest: String
}

/// Single actor writer plus advisory cross-instance lock. External writers remain independent.
package actor NativeWorkspaceStore {
    private let root: StoreDirectory
    private let work: StoreDirectory
    private let revisions: StoreDirectory
    private let operations: StoreDirectory
    private let conflicts: StoreDirectory
    private let syncProofs: StoreDirectory
    private let policy: NativeStorePolicy
    package init(root: URL, policy: NativeStorePolicy = .init()) throws {
        self.root = try StoreDirectory.absolute(root.path)
        work = try self.root.directory("work", create: true)
        revisions = try self.root.directory("revisions", create: true)
        operations = try self.root.directory("operations", create: true)
        conflicts = try self.root.directory("conflicts", create: true)
        syncProofs = try self.root.directory("sync-proofs", create: true)
        self.policy = policy
        try self.root.sync()
    }
    package func open(cancellation: NativeCancellation? = nil) throws -> NativeStoreView {
        let lock = try StoreLock(root: root, cancellation: cancellation); defer { withExtendedLifetime(lock) {} }
        return try view(cancellation: cancellation)
    }
    /// Only successful ancestors of the currently verified manifest are history.
    /// Prepared/orphan revisions are never exposed. The full chain is checked
    /// even when the GUI requests its default ten-version window.
    package func history(limit: Int? = NativeHistoryWindow.defaultCount,
                         cancellation: NativeCancellation? = nil) throws -> NativeHistoryWindow {
        let lock = try StoreLock(root: root, cancellation: cancellation); defer { withExtendedLifetime(lock) {} }
        let current = try view(cancellation: cancellation)
        let floor = try readHistoryFloor()
        var result: [NativeStoredVersion] = [], count = 0, next = current.committed
        while let revision = next {
            try storeCheckpoint(cancellation); count += 1
            if limit == nil || result.count < max(0, limit!) { result.append(try materialized(revision, cancellation: cancellation)) }
            if let floor, revision.id == floor.floorRevisionID { break }
            let commit = try storeDecode(StoreCommit.self, required(revisions.directory(revision.id.uuidString), "commit.json").data)
            next = try commit.parentRevisionID.map { try loadRevision($0, expectedCommit: commit.parentCommitDigest, cancellation: cancellation) }
        }
        return .init(basis: current.basis, versions: result, totalSuccessful: count)
    }
    package func historicalVersion(_ id: UUID, expectedBasis: NativeStoreBasis,
                                   cancellation: NativeCancellation? = nil) throws -> NativeStoredVersion {
        let lock = try StoreLock(root: root, cancellation: cancellation); defer { withExtendedLifetime(lock) {} }
        let current = try view(cancellation: cancellation)
        guard current.basis == expectedBasis else { throw NativeStoreFailure.staleBasis }
        let floor = try readHistoryFloor()
        var next = current.committed
        while let revision = next {
            if revision.id == id { return try materialized(revision, cancellation: cancellation) }
            if let floor, revision.id == floor.floorRevisionID { break }
            let commit = try storeDecode(StoreCommit.self, required(revisions.directory(revision.id.uuidString), "commit.json").data)
            next = try commit.parentRevisionID.map { try loadRevision($0, expectedCommit: commit.parentCommitDigest, cancellation: cancellation) }
        }
        throw NativeStoreFailure.staleBasis
    }
    private func materialized(_ revision: NativeStoreRevision, cancellation: NativeCancellation?) throws -> NativeStoredVersion {
        let directory = try revisions.directory(revision.id.uuidString)
        let assets = try revision.metadata.draft.assets.filter { $0.verification == "verifiedSuppliedSnapshot" }.map { asset in
            let file = try required(directory, "asset." + asset.id.uuidString + ".bin", cancellation: cancellation)
            guard file.guardValue.digest == asset.digest, file.data.count == asset.byteCount else { throw NativeStoreFailure.assetBasisMismatch }
            return NativeProvidedAsset(id: asset.id, bytes: file.data)
        }
        try revision.metadata.draft.verifySupplied(assets)
        return .init(revision: revision, suppliedAssets: assets)
    }
    package func portableDocument(cancellation:NativeCancellation? = nil) throws -> NativePortableDocument {
        let lock=try StoreLock(root:root,cancellation:cancellation);defer{withExtendedLifetime(lock){}}
        let current=try view(cancellation:cancellation)
        guard let head=current.committed else{throw NativeStoreFailure.staleBasis}
        let floor = try readHistoryFloor()
        var values:[NativePortableRevision]=[],next:NativeStoreRevision?=head
        while let revision=next {
            let material=try materialized(revision,cancellation:cancellation)
            let commitFile=try required(revisions.directory(revision.id.uuidString),"commit.json")
            let commit=try storeDecode(StoreCommit.self,commitFile.data)
            values.append(.init(id:revision.id,source:revision.source.bytes,metadata:revision.metadataBytes,commit:commitFile.data,
                blobs:material.suppliedAssets.map{.init(id:$0.id,bytes:$0.bytes)}))
            if let floor, revision.id == floor.floorRevisionID { break }
            next=try commit.parentRevisionID.map{try loadRevision($0,expectedCommit:commit.parentCommitDigest,cancellation:cancellation)}
        }
        return .init(documentID:head.metadata.draft.documentID,versions:Array(values.reversed()))
    }
    package static func validatePortable(_ document:NativePortableDocument) throws {
        guard document.format==1,!document.versions.isEmpty,Set(document.versions.map(\.id)).count==document.versions.count else{throw NativeStoreFailure.integrityFailure("portable version vector")}
        var previous:NativePortableRevision?,sourceVersions:[UUID:Data]=[:]
        for (offset,item) in document.versions.enumerated() {
            let commit=try storeDecode(StoreCommit.self,item.commit)
            let metadata=try storeDecode(NativeStoredMetadata.self,item.metadata)
            guard commit.format==1,commit.documentID==document.documentID,commit.revisionID==item.id,
                  commit.operationID==item.id,commit.revision==UInt64(offset+1),commit.sourceDigest==NativeDigest.hash(item.source).hex,
                  commit.metadataDigest==NativeDigest.hash(item.metadata).hex,metadata.format==1,metadata.revision==commit.revision,
                  metadata.draft.documentID==document.documentID,metadata.sourceDigest==commit.sourceDigest,
                  metadata.assetBaseDigest==commit.assetBaseDigest,try metadata.draft.assetBaseDigest==commit.assetBaseDigest,
                  commit.parentRevisionID==previous?.id,commit.parentCommitDigest==previous.map({NativeDigest.hash($0.commit).hex}) else{throw NativeStoreFailure.integrityFailure("portable original commit/source/metadata chain")}
            if commit.sourceRevisionID==item.id {sourceVersions[item.id]=item.source}
            guard sourceVersions[commit.sourceRevisionID]==item.source else{throw NativeStoreFailure.integrityFailure("portable shared source revision")}
            try metadata.draft.verifySupplied(item.blobs.map{.init(id:$0.id,bytes:$0.bytes)})
            previous=item
        }
    }
    /// Rebuild fresh local identities through save. The original commits and
    /// sidecars are retained as provenance, never installed as current markers.
    package static func reconstructPortable(_ document:NativePortableDocument,stagingRoot:URL,finalRoot:URL,
        cancellation:NativeCancellation? = nil,hooks:NativePortableRestoreHooks = .init()) async throws -> NativePortableReconstruction {
        try validatePortable(document)
        let localDocumentID=UUID(),store=try NativeWorkspaceStore(root:stagingRoot)
        let stage=try StoreDirectory.absolute(stagingRoot.path)
        let originals=try stage.directory("portable-origin",create:true)
        try originals.writeNew("document-v1.json",data:storeEncode(document))
        var mappings:[NativePortableRevisionMapping]=[]
        for (index,item) in document.versions.enumerated() {
            try storeCheckpoint(cancellation);try hooks.beforeRevision(index)
            let stored=try storeDecode(NativeStoredMetadata.self,item.metadata)
            var metadata=stored.draft;metadata.documentID=localDocumentID
            let operation=UUID()
            let versionDirectory=try portableDirectory(stage,["portable-materials",operation.uuidString])
            let allReferences=(metadata.productData?.assetReferences ?? [])+(metadata.documentContext?.assetReferences ?? [])
            var references:[NativeAssetReferenceRecord]=[]
            for reference in allReferences {
                if let old=references.first(where:{$0.id==reference.id}){guard old==reference else{throw NativeStoreFailure.assetBasisMismatch}}
                else{references.append(reference)}
            }
            let relative=try references.filter{$0.state == .snapshotReady}.compactMap{reference -> (NativeAssetReferenceRecord,String)? in
                let path=try JSONDecoder().decode(String.self,from:reference.originalLexeme)
                return path.hasPrefix("/") ? nil:(reference,path)
            }
            let depth=try portableBasisDepth(relative.map{$0.1})
            let baseParts=Array(repeating:"basis",count:depth)
            let stageBase=try portableDirectory(versionDirectory,baseParts)
            let finalBase=finalRoot.appendingPathComponent("portable-materials/"+operation.uuidString+"/"+baseParts.joined(separator:"/"))
            let selection=NativeWorkDirectoryRecord(path:finalBase.path,identity:stageBase.identity,selection:"callerExplicit")
            var remapped:[NativeAssetReferenceRecord]=[]
            for reference in references {
                let path=try JSONDecoder().decode(String.self,from:reference.originalLexeme)
                var newPath:String?,identity:NativeFileIdentity?,state=reference.state,directory:NativePublicDirectoryRecord?
                if let entry=relative.first(where:{$0.0.id==reference.id}) {
                    guard NativeProductAssetSecurity.protectedRole(reference.pointer)==nil,
                          reference.sensitivity == .callerVerifiedNonSecret,
                          let blob=item.blobs.first(where:{$0.id==reference.id}) else{throw NativeStoreFailure.assetBasisMismatch}
                    let target=try assetNormalizedPath(stageBase.path+"/"+entry.1)
                    guard target.hasPrefix(versionDirectory.path+"/") else{throw NativeStoreFailure.unsafePath("portable asset escape")}
                    let suffix=String(target.dropFirst(versionDirectory.path.count+1)).split(separator:"/").map(String.init)
                    guard let name=suffix.last else{throw NativeStoreFailure.unsafePath("portable asset name")}
                    let parent=try portableDirectory(versionDirectory,Array(suffix.dropLast()))
                    if reference.directory != nil {
                        let targetDirectory = try parent.directory(name, create: true)
                        directory = try NativePublicDirectory.materialize(blob.bytes, into: targetDirectory)
                        identity = directory!.identity
                    } else if let existing=try parent.read(name) {
                        guard existing.data==blob.bytes else{throw NativeStoreFailure.integrityFailure("portable asset path collision")};identity=existing.guardValue.identity
                    }else{identity=try parent.writeNew(name,data:blob.bytes).identity}
                    newPath=try assetNormalizedPath(finalBase.path+"/"+entry.1)
                }else if path.hasPrefix("/") {newPath=path;if state == .snapshotReady{state = .staleReference}}
                remapped.append(.init(id:reference.id,documentID:localDocumentID,draftGeneration:0,nodeID:reference.nodeID,
                    sourceDigest:NativeDigest.hash(item.source).hex,valueDigest:reference.valueDigest,pointer:reference.pointer,
                    originalLexeme:reference.originalLexeme,role:reference.role,sensitivity:reference.sensitivity,mutability:reference.mutability,
                    selectedBase:path.hasPrefix("/") ? nil:selection,resolvedPath:newPath,state:state,fileIdentity:identity,snapshotDigest:reference.snapshotDigest,
                    directory:directory, crossBasisConsent:reference.crossBasisConsent))
            }
            metadata.workDirectory=finalBase.path
            if var context=metadata.productData{context.workDirectorySelection=selection;context.assetReferences=context.assetReferences.compactMap{old in remapped.first{$0.id==old.id}};context.coreOutputs=nil;context.overlayResources=nil;context.overlayState?.confirmation=nil;metadata.productData=context}
            if let context=metadata.documentContext {
                metadata.documentContext = .init(adapterVersion:context.adapterVersion,sourceArchives:context.sourceArchives,
                    provenanceDigest:context.provenanceDigest,provenanceFile:context.provenanceFile,legacy:context.legacy,
                    workDirectorySelection:selection,assetReferences:context.assetReferences.compactMap{old in remapped.first{$0.id==old.id}},
                    overlays:context.overlays,candidateVectorDigest:context.candidateVectorDigest)
            }
            let before=try await store.open(cancellation:cancellation)
            let result=try await store.save(.init(operationID:operation,basis:before.basis,source:.init(item.source),metadata:metadata,
                suppliedAssets:item.blobs.map{.init(id:$0.id,bytes:$0.bytes)},allowInvalidOrIncomplete:true),cancellation:cancellation)
            guard result.currentlyComplete,let saved=result.currentView.committed,saved.revision==UInt64(index+1) else{throw NativeStoreFailure.integrityFailure("portable local reconstruction")}
            mappings.append(.init(originalID:item.id,localID:saved.id,revision:saved.revision,sourceDigest:saved.source.digest.hex))
        }
        try originals.writeNew("local-revision-map-v1.json",data:storeEncode(mappings))
        return .init(documentID:localDocumentID,mappings:mappings)
    }
    package func save(_ request: NativeStoreSaveRequest, cancellation: NativeCancellation? = nil,
                      hooks: NativeStoreHooks? = nil) throws -> NativeSaveResult {
        try storeCheckpoint(cancellation)
        let lock = try StoreLock(root: root, cancellation: cancellation); defer { withExtendedLifetime(lock) {} }
        try request.metadata.verifySupplied(request.suppliedAssets)
        try enforce(request)
        try classify(request, cancellation: cancellation)
        let record = try requestRecord(request)
        let op = try operations.directory(request.operationID.uuidString, create: true)
        if let old = try op.read("request.json") {
            guard try storeDecode(StoreRequestRecord.self, old.data) == record else { throw NativeStoreFailure.payloadConflict }
            if let result = try op.read("result.json") {
                let receipt = try storeDecode(NativeSaveReceipt.self, result.data)
                guard receipt.fingerprint == record.fingerprint else { throw NativeStoreFailure.integrityFailure("receipt fingerprint") }
                return .init(receipt: receipt, currentView: try view(cancellation: cancellation), historicalRetry: true)
            }
        } else {
            try op.writeNew("request.json", data: storeEncode(record), syncFile: false, syncDirectory: false, verifyReadback: false)
        }
        // Resume only an operation's own prepared, hash-verified revision. Never guess by modification time.
        if let ready = try op.read("revision-ready.json") {
            let manifest = try storeDecode(StoreManifest.self, ready.data)
            guard manifest.commit.operationID == request.operationID else { throw NativeStoreFailure.integrityFailure("operation revision") }
            let candidate = try loadRevision(manifest.commit.revisionID, expectedCommit: manifest.commitDigest, cancellation: cancellation)
            return try finish(request, record: record, op: op, manifest: manifest, candidate: candidate, cancellation: cancellation, hooks: hooks)
        }
        if let raw = try op.read("internal-unchanged.json") {
            let manifest = try storeDecode(StoreManifest.self, raw.data)
            let current = try view(cancellation: cancellation)
            guard current.basis.current == request.basis.current, current.committed?.id == manifest.commit.revisionID else {
                return try conflictResult(request, record: record, op: op, before: current, reason: "syncOnlyCurrentChanged", committed: nil)
            }
            let candidate = try loadRevision(manifest.commit.revisionID, expectedCommit: manifest.commitDigest, cancellation: cancellation)
            return try finishUnchanged(request, record: record, op: op, candidate: candidate, cancellation: cancellation, hooks: hooks)
        }
        if try root.read("current.json")?.guardValue != request.basis.current {
            let observed = try conflictView(request.basis, cancellation: cancellation)
            return try conflictResult(request, record: record, op: op, before: observed, reason: "currentBasisChanged", committed: nil)
        }
        let before = try view(cancellation: cancellation)
        if let existing = before.committed, existing.metadata.draft.documentID != request.metadata.documentID { throw NativeStoreFailure.invalidMetadata }
        if let capturedBasis = try op.read("work-basis.json"),
           try storeDecode(NativeFileGuard?.self, capturedBasis.data) != before.basis.work {
            return try conflictResult(request, record: record, op: op, before: before, reason: "workChangedAfterInputCapture", committed: nil)
        }
        let base = before.commonBase?.source.bytes ?? Data()
        let hasExternalDivergence = before.work?.bytes != before.committed?.source.bytes
        if hasExternalDivergence {
            try ensure(op, "local.config.jsonc", request.source.bytes, cancellation)
            try ensure(op, "local.metadata.json", storeEncode(request.metadata), cancellation)
            try ensure(op, "local.assets.json", storeEncode(request.metadata.assets), cancellation)
            for item in request.suppliedAssets { try ensure(op, "asset." + item.id.uuidString + ".bin", item.bytes, cancellation) }
            try ensure(op, "base.config.jsonc", base, cancellation)
            try ensure(op, "base.metadata.json", before.commonBase?.metadataBytes ?? Data(), cancellation)
            try ensure(op, "base.assets.json", storeEncode(before.commonBase?.metadata.draft.assets ?? []), cancellation)
            try ensure(op, "base.current.json", root.read("current.json")?.data ?? Data(), cancellation)
            if let external = before.work { try ensure(op, "external.config.jsonc", external.bytes, cancellation) }
            try ensure(op, "external.metadata.json", before.committed?.metadataBytes ?? Data(), cancellation)
            try ensure(op, "external.assets.json", storeEncode(before.committed?.metadata.draft.assets ?? []), cancellation)
        }
        try ensure(op, "work-basis.json", storeEncode(before.basis.work), cancellation)
        try fire(.inputCaptured, hooks)
        guard before.basis.current == request.basis.current, before.basis.revisionID == request.basis.revisionID,
              before.basis.commonBaseID == request.basis.commonBaseID else {
            return try conflictResult(request, record: record, op: op, before: before, reason: "currentBasisChanged", committed: nil)
        }
        if let expected = request.basis.work, let actual = before.basis.work,
           !expected.identity.sameObject(actual.identity) {
            return try conflictResult(request, record: record, op: op, before: before, reason: "workIdentityReplaced", committed: nil)
        }
        if before.workIssue != nil || (request.basis.work != nil && before.work == nil) {
            return try conflictResult(request, record: record, op: op, before: before, reason: "unsafeOrMissingWork", committed: nil)
        }
        if let resolution = request.resolutionOf {
            let bundle = try conflicts.directory(resolution.uuidString)
            guard let raw = try bundle.read("conflict.json"), try storeDecode(StoreConflictRecord.self, raw.data).id == resolution else {
                throw NativeStoreFailure.integrityFailure("resolution bundle")
            }
            // Resolution uses a fresh operation and the newly observed guarded basis. Old bundles are immutable.
            guard before.basis.work == request.basis.work else {
                return try conflictResult(request, record: record, op: op, before: before, reason: "resolutionWorkChanged", committed: nil)
            }
        }
        let candidateBytes: Data
        if request.resolutionOf != nil { candidateBytes = request.source.bytes }
        else if let external = before.work?.bytes, before.commonBase != nil {
            switch try NativeThreeWayMerge.merge(base: base, local: request.source.bytes, external: external,
                safety: request.metadata.mergeSafety, budget: .init(maximumEstimatedBytes: policy.maximumOperationBytes), cancellation: cancellation) {
            case let .candidate(data, _): candidateBytes = data
            case let .conflict(conflict):
                return try conflictResult(request, record: record, op: op, before: before, reason: conflict.reason, committed: nil)
            }
        } else { candidateBytes = request.source.bytes }
        // An explicit invalid/incomplete draft remains classified; automatic external changes cannot masquerade as checked/effective.
        if request.metadata.classification.kind == .syntaxValid,
           try storeParse(.init(candidateBytes), budget: .init(maximumEstimatedBytes: policy.maximumOperationBytes), cancellation: cancellation).document == nil {
            throw NativeStoreFailure.invalidMetadata
        }
        if let current = before.committed, current.source.bytes == candidateBytes,
           try storeEncode(current.metadata.draft) == storeEncode(request.metadata) {
            guard try root.read("current.json")?.guardValue == before.basis.current else { throw NativeStoreFailure.staleBasis }
            let manifest = try storeDecode(StoreManifest.self, required(root, "current.json").data)
            try op.writeNew("internal-unchanged.json", data: storeEncode(manifest))
            return try finishUnchanged(request, record: record, op: op, candidate: current, cancellation: cancellation, hooks: hooks)
        }
        guard (before.committed?.revision ?? 0) < UInt64.max else { throw NativeStoreFailure.revisionOverflow }
        let number = (before.committed?.revision ?? 0) + 1
        let revisionID = request.operationID
        let dir = try revisions.directory(revisionID.uuidString, create: true)
        let digest = NativeDigest.hash(candidateBytes).hex
        let sourceID: UUID
        if let old = before.committed, old.source.bytes == candidateBytes { sourceID = old.sourceRevisionID }
        else { sourceID = revisionID; try ensure(dir, "config.jsonc", candidateBytes, cancellation, syncFile: true, syncDirectory: false) }
        let metadata = NativeStoredMetadata(format: 1, revision: number, sourceDigest: digest,
            assetBaseDigest: try request.metadata.assetBaseDigest, draft: request.metadata)
        let metadataBytes = try storeEncode(metadata)
        try ensure(dir, "metadata.json", metadataBytes, cancellation, syncFile: true, syncDirectory: false)
        for asset in request.suppliedAssets { try ensure(dir, "asset." + asset.id.uuidString + ".bin", asset.bytes, cancellation, syncFile: true, syncDirectory: false) }
        let commit = StoreCommit(format: 1, documentID: request.metadata.documentID, revisionID: revisionID, revision: number,
            sourceRevisionID: sourceID, sourceDigest: digest, metadataDigest: NativeDigest.hash(metadataBytes).hex,
            assetBaseDigest: metadata.assetBaseDigest, operationID: request.operationID, parentRevisionID: before.committed?.id,
            parentCommitDigest: before.committed?.commitDigest, commonBaseID: before.commonBase?.id)
        let commitBytes = try storeEncode(commit)
        try ensure(dir, "commit.json", commitBytes, cancellation, syncFile: true, syncDirectory: false)
        try dir.sync(); try revisions.sync()
        let manifest = StoreManifest(format: 1, commit: commit, commitDigest: NativeDigest.hash(commitBytes).hex)
        try op.writeNew("revision-ready.json", data: storeEncode(manifest), syncFile: true, syncDirectory: true, verifyReadback: false)
        try fire(.revisionReady, hooks)
        let candidate = try loadRevision(revisionID, expectedCommit: manifest.commitDigest, cancellation: cancellation)
        // Preserve the observed external basis in the journal for post-commit sync and crash retry.
        return try finish(request, record: record, op: op, manifest: manifest, candidate: candidate, cancellation: cancellation, hooks: hooks)
    }
    private func finish(_ request: NativeStoreSaveRequest, record: StoreRequestRecord, op: StoreDirectory,
                        manifest: StoreManifest, candidate: NativeStoreRevision, cancellation: NativeCancellation?,
                        hooks: NativeStoreHooks?) throws -> NativeSaveResult {
        let bytes = try storeEncode(manifest)
        if try op.read("current-confirmed.json") == nil {
            let ready: StoreSwapReady
            if let old = try op.read("current-ready.json") { ready = try storeDecode(StoreSwapReady.self, old.data) }
            else {
                guard try root.read("current.json")?.guardValue == request.basis.current else {
                    let before = try conflictView(request.basis, cancellation: cancellation)
                    return try conflictResult(request, record: record, op: op, before: before, reason: "currentChangedBeforeCommit", committed: nil)
                }
                let name = "current.swap." + request.operationID.uuidString + ".json"
                let staged = try root.writeNew(name, data: bytes, syncFile: true, syncDirectory: false, verifyReadback: false)
                ready = .init(stagedName: name, stagedGuard: staged, expected: request.basis.current, digest: NativeDigest.hash(bytes).hex)
                try op.writeNew("current-ready.json", data: storeEncode(ready), syncFile: true, syncDirectory: true, verifyReadback: false)
            }
            try fire(.beforeCurrentExchange, hooks)
            let actual = try root.read("current.json")
            var displaced: NativeFileGuard?
            if actual?.guardValue.digest == ready.digest, actual!.guardValue.identity.samePersistedObject(ready.stagedGuard.identity) {
                displaced = try root.read(ready.stagedName)?.guardValue
                guard displacedMatches(displaced, ready.expected) else { throw NativeStoreFailure.recoveryRequired("unconfirmed current exchange raced; versions preserved") }
            } else {
                guard actual?.guardValue == ready.expected else {
                    let before = try conflictView(request.basis, cancellation: cancellation)
                    return try conflictResult(request, record: record, op: op, before: before, reason: "currentLateThirdVersion", committed: nil)
                }
                guard let stagedNow = try root.read(ready.stagedName)?.guardValue, stagedNow.matchesPersisted(ready.stagedGuard) else { throw NativeStoreFailure.integrityFailure("current stage changed") }
                let swap: (matches: Bool, displaced: NativeFileGuard?)
                do {
                    swap = try root.exchange(ready.stagedName, "current.json", expected: ready.expected) {
                        try fire(.afterCurrentExchange, hooks)
                    }
                } catch {
                    // rename may already have committed. Preserve the marker/stage and require observation, never infer no write from a throw.
                    _ = try? op.writeNew("current-exchange-failure.json", data: storeEncode(String(describing: error)))
                    throw NativeStoreFailure.recoveryRequired("current exchange I/O interruption: \(error)")
                }
                displaced = swap.displaced
                guard swap.matches else { throw NativeStoreFailure.recoveryRequired("current exchange race; displaced preserved") }
            }
            guard let now = try root.read("current.json"), now.guardValue.digest == ready.digest,
                  now.guardValue.identity.sameObject(ready.stagedGuard.identity) else { throw NativeStoreFailure.recoveryRequired("current changed after exchange") }
            try op.writeNew("current-confirmed.json", data: storeEncode(StoreConfirmation(guardValue: now.guardValue, displaced: displaced)), syncFile: false, syncDirectory: false, verifyReadback: false)
        }
        try fire(.currentConfirmed, hooks)
        let confirmation = try storeDecode(StoreConfirmation.self, required(op, "current-confirmed.json").data)
        guard let currentNow = try root.read("current.json")?.guardValue, currentNow.matchesPersisted(confirmation.guardValue) else {
            let before = try conflictView(request.basis, cancellation: cancellation)
            return try conflictResult(request, record: record, op: op, before: before, reason: "currentSupersededAfterCommit", committed: candidate)
        }
        let internalPart = internalReceipt(candidate, state: .committed)
        let workPart: NativeWorkSyncReceipt
        do {
            try storeCheckpoint(cancellation)
            workPart = try syncWork(request, op: op, candidate: candidate, cancellation: cancellation, hooks: hooks)
        } catch let failure as NativeStoreFailure {
            if case .injected = failure { throw failure }
            workPart = .init(state: .pending, observed: nil, conflictID: nil, detail: String(describing: failure))
        }
        let receipt = NativeSaveReceipt(operationID: request.operationID, fingerprint: record.fingerprint,
            documentID: request.metadata.documentID, internalCommit: internalPart, workCopySync: workPart)
        try publishSyncProof(workPart, revision: candidate, operationID: request.operationID)
        try op.writeNew("result.json", data: storeEncode(receipt), syncFile: true, syncDirectory: true, verifyReadback: false); try fire(.resultWritten, hooks)
        if receipt.status == .saveComplete {
            try? pruneRetention(head: candidate, headOperationID: request.operationID)
        }
        return .init(receipt: receipt, currentView: try view(cancellation: nil), historicalRetry: false)
    }
    private func finishUnchanged(_ request: NativeStoreSaveRequest, record: StoreRequestRecord, op: StoreDirectory,
                                 candidate: NativeStoreRevision, cancellation: NativeCancellation?, hooks: NativeStoreHooks?) throws -> NativeSaveResult {
        let part: NativeWorkSyncReceipt
        do { part = try syncWork(request, op: op, candidate: candidate, cancellation: cancellation, hooks: hooks) }
        catch let failure as NativeStoreFailure {
            if case .injected = failure { throw failure }
            part = .init(state: .pending, observed: nil, conflictID: nil, detail: String(describing: failure))
        }
        try publishSyncProof(part, revision: candidate, operationID: request.operationID)
        let receipt = NativeSaveReceipt(operationID: request.operationID, fingerprint: record.fingerprint,
            documentID: request.metadata.documentID, internalCommit: internalReceipt(candidate, state: .unchanged), workCopySync: part)
        try op.writeNew("result.json", data: storeEncode(receipt), syncFile: true, syncDirectory: true, verifyReadback: false); try fire(.resultWritten, hooks)
        if receipt.status == .saveComplete {
            try? pruneRetention(head: candidate, headOperationID: request.operationID)
        }
        return .init(receipt: receipt, currentView: try view(cancellation: nil), historicalRetry: false)
    }
    private func publishSyncProof(_ part: NativeWorkSyncReceipt, revision: NativeStoreRevision, operationID: UUID) throws {
        guard part.state == .unchanged || part.state == .synchronized, let observed = part.observed else { return }
        guard observed.digest == revision.source.digest.hex else { throw NativeStoreFailure.integrityFailure("work proof digest") }
        let dir = try syncProofs.directory(revision.id.uuidString, create: true)
        let proof = StoreSyncProof(revisionID: revision.id, commitDigest: revision.commitDigest,
            sourceDigest: revision.source.digest.hex, operationID: operationID, observed: observed)
        try ensure(dir, operationID.uuidString + ".json", storeEncode(proof), nil, syncFile: true, syncDirectory: false)
        try syncProofs.sync()
    }
    private func syncWork(_ request: NativeStoreSaveRequest, op: StoreDirectory, candidate: NativeStoreRevision,
                          cancellation: NativeCancellation?, hooks: NativeStoreHooks?) throws -> NativeWorkSyncReceipt {
        if let raw = try op.read("work-confirmed.json") {
            let old = try storeDecode(NativeWorkSyncReceipt.self, raw.data)
            if try work.read("config.jsonc")?.guardValue == old.observed { return old }
            let observed = try view(cancellation: cancellation)
            return try workConflict(request, op: op, view: observed, reason: "workChangedAfterConfirmation")
        }
        let expected: NativeFileGuard?
        if let raw = try op.read("work-basis.json") { expected = try storeDecode(NativeFileGuard?.self, raw.data) }
        else {
            // Crash after revision-ready before work-basis: only the original guarded work is eligible.
            expected = request.basis.work
            try ensure(op, "work-basis.json", storeEncode(expected), cancellation)
        }
        let observed = try work.read("config.jsonc", budget: policy.maximumSourceBytes, cancellation: cancellation)
        if observed?.guardValue == expected, observed?.data == candidate.source.bytes {
            let part = NativeWorkSyncReceipt(state: .unchanged, observed: observed?.guardValue, conflictID: nil, detail: nil)
            try op.writeNew("work-confirmed.json", data: storeEncode(part), syncFile: false, syncDirectory: false, verifyReadback: false); try fire(.workConfirmed, hooks)
            return part
        }
        let ready: StoreSwapReady
        if let old = try op.read("work-ready.json") { ready = try storeDecode(StoreSwapReady.self, old.data) }
        else {
            guard observed?.guardValue == expected else {
                return try workConflict(request, op: op, view: view(cancellation: cancellation), reason: "lateWorkEdit")
            }
            let name = "config.swap." + request.operationID.uuidString + ".jsonc"
            let staged = try work.writeNew(name, data: candidate.source.bytes, immutable: false, syncFile: true, syncDirectory: false, verifyReadback: false, cancellation: cancellation)
            ready = .init(stagedName: name, stagedGuard: staged, expected: expected, digest: candidate.source.digest.hex)
            try op.writeNew("work-ready.json", data: storeEncode(ready), syncFile: false, syncDirectory: true, verifyReadback: false)
        }
        try fire(.beforeWorkExchange, hooks)
        let actual = try work.read("config.jsonc")
        if actual?.guardValue.digest == ready.digest, actual!.guardValue.identity.samePersistedObject(ready.stagedGuard.identity) {
            guard displacedMatches(try work.read(ready.stagedName)?.guardValue, ready.expected) else {
                throw NativeStoreFailure.recoveryRequired("unconfirmed work exchange raced")
            }
        } else {
            guard actual?.guardValue == ready.expected else {
                return try workConflict(request, op: op, view: view(cancellation: cancellation), reason: "lateWorkEditBeforeExchange")
            }
            guard let stagedNow = try work.read(ready.stagedName)?.guardValue, stagedNow.matchesPersisted(ready.stagedGuard) else { throw NativeStoreFailure.integrityFailure("work stage changed") }
            let swap = try work.exchange(ready.stagedName, "config.jsonc", expected: ready.expected) {
                try fire(.afterWorkExchange, hooks)
            }
            guard swap.matches else { throw NativeStoreFailure.recoveryRequired("work exchange race; displaced preserved") }
        }
        guard let now = try work.read("config.jsonc"), now.guardValue.digest == ready.digest,
              now.guardValue.identity.sameObject(ready.stagedGuard.identity) else {
            return try workConflict(request, op: op, view: view(cancellation: cancellation), reason: "workChangedAfterExchange")
        }
        let part = NativeWorkSyncReceipt(state: .synchronized, observed: now.guardValue, conflictID: nil, detail: nil)
        try op.writeNew("work-confirmed.json", data: storeEncode(part), syncFile: false, syncDirectory: false, verifyReadback: false); try fire(.workConfirmed, hooks)
        return part
    }
    private func view(cancellation: NativeCancellation?) throws -> NativeStoreView {
        let currentFile = try root.read("current.json")
        var committed: NativeStoreRevision?, common: NativeStoreRevision?, known = false
        var workProofs: [NativeFileGuard] = []
        if let currentFile {
            let manifest = try storeDecode(StoreManifest.self, currentFile.data)
            guard manifest.format == 1, manifest.commit.format == 1 else { throw NativeStoreFailure.integrityFailure("manifest format") }
            committed = try loadRevision(manifest.commit.revisionID, expectedCommit: manifest.commitDigest, cancellation: cancellation)
            guard try storeEncode(manifest.commit) == required(revisions.directory(manifest.commit.revisionID.uuidString), "commit.json").data else {
                throw NativeStoreFailure.integrityFailure("manifest/commit mismatch")
            }
            try verifyHistory(manifest.commit, cancellation: cancellation)
            let op = try operations.directory(manifest.commit.operationID.uuidString)
            guard let readyRaw = try op.read("current-ready.json") else { throw NativeStoreFailure.integrityFailure("missing current stage marker") }
            let ready = try storeDecode(StoreSwapReady.self, readyRaw.data)
            guard ready.digest == currentFile.guardValue.digest,
                  ready.stagedGuard.identity.samePersistedObject(currentFile.guardValue.identity) else {
                throw NativeStoreFailure.integrityFailure("current identity/marker changed")
            }
            if try op.read("current-confirmed.json") == nil {
                guard displacedMatches(try root.read(ready.stagedName)?.guardValue, ready.expected) else {
                    throw NativeStoreFailure.recoveryRequired("current exchange unconfirmed")
                }
                // Reopen recognizes a verifiable internal commit, but never invents work sync.
            }
            if let raw = try op.read("work-confirmed.json") {
                let confirmation = try storeDecode(NativeWorkSyncReceipt.self, raw.data)
                if confirmation.state == .synchronized || confirmation.state == .unchanged {
                    guard let observed = confirmation.observed, observed.digest == committed!.source.digest.hex else { throw NativeStoreFailure.integrityFailure("work confirmation/source mismatch") }
                    workProofs.append(observed); common = committed
                }
            }
            let proofs = try syncProofs.directory(manifest.commit.revisionID.uuidString, create: true)
            for name in try proofs.names() {
                guard name.hasSuffix(".json"), UUID(uuidString: String(name.dropLast(5))) != nil else { throw NativeStoreFailure.integrityFailure("unknown work proof") }
                let proof = try storeDecode(StoreSyncProof.self, required(proofs, name).data)
                guard proof.revisionID == committed!.id, proof.commitDigest == committed!.commitDigest,
                      proof.sourceDigest == committed!.source.digest.hex, proof.observed.digest == proof.sourceDigest else {
                    throw NativeStoreFailure.integrityFailure("work proof basis")
                }
                workProofs.append(proof.observed); common = committed
            }
            if common == nil, let id = manifest.commit.commonBaseID { common = try loadRevision(id, expectedCommit: nil, cancellation: cancellation) }
        }
        var workFile: StoreFile?, issue: String?
        do { workFile = try work.read("config.jsonc", budget: policy.maximumSourceBytes, cancellation: cancellation) }
        catch let failure as NativeStoreFailure {
            if case .cancelled = failure { throw failure }
            if case .resourceUnavailable = failure { throw failure }
            issue = String(describing: failure)
        }
        known = workFile.map { file in workProofs.contains { $0.matchesPersisted(file.guardValue) } } ?? false
        return .init(basis: .init(current: currentFile?.guardValue, revisionID: committed?.id,
            commonBaseID: common?.id, work: workFile?.guardValue), committed: committed, commonBase: common,
            work: workFile.map { .init($0.data) }, workIssue: issue, workSyncKnown: known)
    }
    private func conflictView(_ basis: NativeStoreBasis, cancellation: NativeCancellation?) throws -> NativeStoreView {
        // A changed current pointer can be invalid/untrusted. Verify the old immutable basis separately,
        // preserve the observed pointer, and return conflict instead of treating it as a new committed revision.
        let original = try basis.revisionID.map { try loadRevision($0, expectedCommit: nil, cancellation: cancellation) }
        let common = try basis.commonBaseID.map { try loadRevision($0, expectedCommit: nil, cancellation: cancellation) }
        if let original {
            let commit = try storeDecode(StoreCommit.self, required(revisions.directory(original.id.uuidString), "commit.json").data)
            try verifyHistory(commit, cancellation: cancellation)
        }
        let pointer = try root.read("current.json")
        let decoded = pointer.flatMap { try? storeDecode(StoreManifest.self, $0.data) }
        let journal = decoded.flatMap { try? operations.directory($0.commit.operationID.uuidString) }
        let readyFile = try journal?.read("current-ready.json")
        let ready = readyFile.flatMap { try? storeDecode(StoreSwapReady.self, $0.data) }
        if let pointer, let ready, ready.digest == pointer.guardValue.digest,
           ready.stagedGuard.identity.samePersistedObject(pointer.guardValue.identity) {
            // This is an established internal pointer. History corruption must propagate as integrityFailure.
            let verified = try view(cancellation: cancellation)
            // A cooperating writer's newer valid commit supplies the true external sidecar/asset vector.
            // The three-way base remains this request's old common revision.
            return .init(basis: .init(current: verified.basis.current, revisionID: verified.committed?.id,
                commonBaseID: common?.id, work: verified.basis.work), committed: verified.committed, commonBase: common,
                work: verified.work, workIssue: verified.workIssue, workSyncKnown: verified.workSyncKnown)
        }
        var external: StoreFile?, issue: String?
        do { external = try work.read("config.jsonc", cancellation: cancellation) }
        catch {
            if let failure = error as? NativeStoreFailure, failure == .cancelled { throw failure }
            issue = String(describing: error)
        }
        return .init(basis: .init(current: pointer?.guardValue, revisionID: nil, commonBaseID: common?.id, work: external?.guardValue),
            committed: original, commonBase: common, work: external.map { .init($0.data) }, workIssue: issue, workSyncKnown: false)
    }
    private func loadRevision(_ id: UUID, expectedCommit: String?, cancellation: NativeCancellation?) throws -> NativeStoreRevision {
        let directory = try revisions.directory(id.uuidString)
        let file = try required(directory, "commit.json")
        if let expectedCommit, file.guardValue.digest != expectedCommit { throw NativeStoreFailure.integrityFailure("commit digest \(id)") }
        let commit = try storeDecode(StoreCommit.self, file.data)
        guard commit.format == 1, commit.revisionID == id, commit.revision > 0 else { throw NativeStoreFailure.integrityFailure("commit identity") }
        let sourceDir = try revisions.directory(commit.sourceRevisionID.uuidString)
        let source = try required(sourceDir, "config.jsonc", cancellation: cancellation, budget: policy.maximumSourceBytes)
        let meta = try required(directory, "metadata.json")
        guard source.guardValue.digest == commit.sourceDigest, meta.guardValue.digest == commit.metadataDigest else {
            throw NativeStoreFailure.integrityFailure("revision source/sidecar hash \(id)")
        }
        let metadata = try storeDecode(NativeStoredMetadata.self, meta.data)
        guard metadata.format == 1, metadata.sourceDigest == commit.sourceDigest, metadata.revision == commit.revision,
              metadata.draft.documentID == commit.documentID, metadata.assetBaseDigest == commit.assetBaseDigest,
              try metadata.draft.assetBaseDigest == metadata.assetBaseDigest else { throw NativeStoreFailure.integrityFailure("metadata basis") }
        for asset in metadata.draft.assets where asset.verification == "verifiedSuppliedSnapshot" {
            let file = try required(directory, "asset." + asset.id.uuidString + ".bin", cancellation: cancellation)
            guard file.guardValue.digest == asset.digest, file.data.count == asset.byteCount else { throw NativeStoreFailure.integrityFailure("asset basis") }
        }
        return .init(id: id, revision: commit.revision, sourceRevisionID: commit.sourceRevisionID,
            source: .init(source.data), metadata: metadata, metadataBytes: meta.data, commitDigest: file.guardValue.digest)
    }
    private func readHistoryFloor() throws -> StoreHistoryFloor? {
        guard let raw = try root.read("history-floor.json") else { return nil }
        let floor: StoreHistoryFloor
        do {
            floor = try storeDecode(StoreHistoryFloor.self, raw.data)
        } catch {
            throw NativeStoreFailure.integrityFailure("history floor")
        }
        guard floor.format == 1 else {
            throw NativeStoreFailure.integrityFailure("history floor")
        }
        return floor
    }
    private func verifyHistory(_ starting: StoreCommit, cancellation: NativeCancellation?) throws {
        let floor = try readHistoryFloor()
        var current = starting, seen: Set<UUID> = [starting.revisionID]
        var currentDigest = try required(revisions.directory(starting.revisionID.uuidString), "commit.json").guardValue.digest
        while true {
            if let floor, current.revisionID == floor.floorRevisionID {
                guard current.documentID == floor.documentID,
                      current.revision == floor.floorRevision,
                      currentDigest == floor.floorCommitDigest else {
                    throw NativeStoreFailure.integrityFailure("history floor")
                }
                return
            }
            guard let parent = current.parentRevisionID else { break }
            try storeCheckpoint(cancellation)
            guard seen.insert(parent).inserted, let digest = current.parentCommitDigest else { throw NativeStoreFailure.integrityFailure("history cycle") }
            let revision = try loadRevision(parent, expectedCommit: digest, cancellation: cancellation)
            guard revision.revision + 1 == current.revision, revision.metadata.draft.documentID == current.documentID else {
                throw NativeStoreFailure.integrityFailure("history chain")
            }
            let parentCommitFile = try required(revisions.directory(parent.uuidString), "commit.json")
            current = try storeDecode(StoreCommit.self, parentCommitFile.data)
            currentDigest = parentCommitFile.guardValue.digest
        }
        if floor != nil {
            throw NativeStoreFailure.integrityFailure("history floor")
        }
        guard current.parentCommitDigest == nil, current.revision == 1 else { throw NativeStoreFailure.integrityFailure("history origin") }
    }
    private func pruneRetention(head: NativeStoreRevision, headOperationID: UUID) throws {
        let existingFloorFile = try root.read("history-floor.json")
        let existingFloor = try readHistoryFloor()
        var chain: [(commit: StoreCommit, commitDigest: String)] = []
        var cursorID: UUID? = head.id
        while let revID = cursorID {
            let revDir = try revisions.directory(revID.uuidString)
            let commitFile = try required(revDir, "commit.json")
            let commit = try storeDecode(StoreCommit.self, commitFile.data)
            chain.append((commit: commit, commitDigest: commitFile.guardValue.digest))
            if let existingFloor, commit.revisionID == existingFloor.floorRevisionID { break }
            cursorID = commit.parentRevisionID
        }

        var keptRevisions = Set<UUID>()
        var keptOperationIDs = Set<UUID>([headOperationID])

        let retainedWindow = Array(chain.prefix(policy.maxRetainedRevisions))
        for item in retainedWindow {
            keptRevisions.insert(item.commit.revisionID)
            keptRevisions.insert(item.commit.sourceRevisionID)
            keptOperationIDs.insert(item.commit.operationID)
            if let commonBaseID = item.commit.commonBaseID {
                keptRevisions.insert(commonBaseID)
            }
        }
        // Keep transitive sourceRevisionID references for any kept revision.
        var pendingSourceCheck = Array(keptRevisions)
        while let checkID = pendingSourceCheck.popLast() {
            if let revDir = try? revisions.directory(checkID.uuidString),
               let commitRaw = try? revDir.read("commit.json"),
               let commit = try? storeDecode(StoreCommit.self, commitRaw.data) {
                keptOperationIDs.insert(commit.operationID)
                if keptRevisions.insert(commit.sourceRevisionID).inserted {
                    pendingSourceCheck.append(commit.sourceRevisionID)
                }
            }
        }

        if chain.count > policy.maxRetainedRevisions, let floorNode = retainedWindow.last {
            let newFloor = StoreHistoryFloor(
                format: 1,
                documentID: floorNode.commit.documentID,
                floorRevisionID: floorNode.commit.revisionID,
                floorRevision: floorNode.commit.revision,
                floorCommitDigest: floorNode.commitDigest
            )
            if existingFloor != newFloor {
                let stageName = "history-floor.swap.\(headOperationID.uuidString).json"
                let floorData = try storeEncode(newFloor)
                _ = try root.writeNew(stageName, data: floorData, syncFile: true, syncDirectory: false, verifyReadback: false)
                let exchanged = try root.exchange(stageName, "history-floor.json", expected: existingFloorFile?.guardValue)
                guard exchanged.matches else {
                    try? root.removeIfPresent(stageName)
                    return
                }
                try? root.removeIfPresent(stageName)
            }
            for revName in try revisions.names() {
                guard let revUUID = UUID(uuidString: revName), !keptRevisions.contains(revUUID) else { continue }
                try? revisions.removeSubdirectoryRecursive(revName)
                try? syncProofs.removeSubdirectoryRecursive(revName)
            }
        }

        // Prune completed operations beyond policy.maxRetainedOperations while preserving active/incomplete ops and kept revision ops.
        let opNames = try operations.names()
        var completedOps: [(name: String, uuid: UUID, mtime: Double)] = []
        for opName in opNames {
            guard let opUUID = UUID(uuidString: opName), !keptOperationIDs.contains(opUUID) else { continue }
            guard let opDir = try? operations.directory(opName),
                  let resFile = try? opDir.read("result.json") else { continue }
            let mtime = Double(resFile.guardValue.identity.modifiedSeconds) + Double(resFile.guardValue.identity.modifiedNanoseconds) / 1_000_000_000.0
            completedOps.append((name: opName, uuid: opUUID, mtime: mtime))
        }
        completedOps.sort { $0.mtime > $1.mtime }
        let keptOpSlots = max(0, policy.maxRetainedOperations - keptOperationIDs.count)
        let opsToPrune = completedOps.dropFirst(keptOpSlots)
        for item in opsToPrune {
            try? operations.removeSubdirectoryRecursive(item.name)
            try? root.removeIfPresent("current.swap.\(item.name).json")
            try? work.removeIfPresent("config.swap.\(item.name).jsonc")
        }
        // Also clean stale displaced swap files belonging to already-pruned operations.
        let liveOpNames = Set((try? operations.names()) ?? [])
        for name in (try? root.names()) ?? [] where name.hasPrefix("current.swap.") && name.hasSuffix(".json") {
            let opIDStr = String(name.dropFirst("current.swap.".count).dropLast(".json".count))
            if opIDStr != headOperationID.uuidString && !liveOpNames.contains(opIDStr) {
                try? root.removeIfPresent(name)
            }
        }
        for name in (try? work.names()) ?? [] where name.hasPrefix("config.swap.") && name.hasSuffix(".jsonc") {
            let opIDStr = String(name.dropFirst("config.swap.".count).dropLast(".jsonc".count))
            if opIDStr != headOperationID.uuidString && !liveOpNames.contains(opIDStr) {
                try? work.removeIfPresent(name)
            }
        }
    }
    private func conflictResult(_ request: NativeStoreSaveRequest, record: StoreRequestRecord, op: StoreDirectory,
                                before: NativeStoreView, reason: String, committed: NativeStoreRevision?) throws -> NativeSaveResult {
        let id = try persistConflict(request, view: before, reason: reason)
        let internalPart = try committed.map { internalReceipt($0, state: .committed) } ??
            NativeInternalCommitReceipt(state: .notCommitted, revisionID: before.committed?.id,
                revision: before.committed?.revision ?? 0, sourceDigest: request.source.digest.hex,
                metadataDigest: record.metadataDigest, assetBaseDigest: try request.metadata.assetBaseDigest)
        let receipt = NativeSaveReceipt(operationID: request.operationID, fingerprint: record.fingerprint,
            documentID: request.metadata.documentID, internalCommit: internalPart,
            workCopySync: .init(state: .conflict, observed: before.basis.work, conflictID: id, detail: reason))
        try op.writeNew("result.json", data: storeEncode(receipt))
        return .init(receipt: receipt, currentView: before, historicalRetry: false)
    }
    private func workConflict(_ request: NativeStoreSaveRequest, op: StoreDirectory, view: NativeStoreView, reason: String) throws -> NativeWorkSyncReceipt {
        let id = try persistConflict(request, view: view, reason: reason)
        return .init(state: .conflict, observed: view.basis.work, conflictID: id, detail: reason)
    }
    private func persistConflict(_ request: NativeStoreSaveRequest, view: NativeStoreView, reason: String) throws -> UUID {
        let id = UUID(), bundle = try conflicts.directory(id.uuidString, create: true)
        let op = try operations.directory(request.operationID.uuidString)
        let base = try op.read("base.config.jsonc")?.data ?? view.commonBase?.source.bytes ?? Data()
        let baseMeta = try op.read("base.metadata.json")?.data ?? view.commonBase?.metadataBytes ?? Data()
        try bundle.writeNew("base.config.jsonc", data: base)
        try bundle.writeNew("base.metadata.json", data: baseMeta)
        if let originalPointer = try op.read("base.current.json") { try bundle.writeNew("base.current.json", data: originalPointer.data) }
        try bundle.writeNew("base.assets.json", data: op.read("base.assets.json")?.data ?? storeEncode(view.commonBase?.metadata.draft.assets ?? []))
        try bundle.writeNew("local.config.jsonc", data: request.source.bytes)
        try bundle.writeNew("local.metadata.json", data: storeEncode(request.metadata))
        try bundle.writeNew("local.assets.json", data: storeEncode(request.metadata.assets))
        if let external = view.work { try bundle.writeNew("external.config.jsonc", data: external.bytes) }
        try bundle.writeNew("external.metadata.json", data: view.committed?.metadataBytes ?? Data())
        try bundle.writeNew("external.assets.json", data: storeEncode(view.committed?.metadata.draft.assets ?? []))
        if let current = try root.read("current.json") { try bundle.writeNew("current.observed.json", data: current.data) }
        for item in request.suppliedAssets { try bundle.writeNew("asset.local." + item.id.uuidString + ".bin", data: item.bytes) }
        for (label, metadata, revisionID) in [("base", view.commonBase?.metadata, view.commonBase?.id), ("external", view.committed?.metadata, view.committed?.id)] {
            if let metadata, let revisionID {
                let dir = try revisions.directory(revisionID.uuidString)
                for asset in metadata.draft.assets where asset.verification == "verifiedSuppliedSnapshot" {
                    try bundle.writeNew("asset." + label + "." + asset.id.uuidString + ".bin", data: required(dir, "asset." + asset.id.uuidString + ".bin").data)
                }
            }
        }
        let record = StoreConflictRecord(format: 1, id: id, operationID: request.operationID, reason: reason,
            baseDigest: NativeDigest.hash(base).hex, localDigest: request.source.digest.hex, externalDigest: view.work?.digest.hex,
            currentObservation: view.basis.current, workObservation: view.basis.work, workIssue: view.workIssue)
        try bundle.writeNew("conflict.json", data: storeEncode(record)); try bundle.sync(); try conflicts.sync()
        return id
    }
    private func requestRecord(_ r: NativeStoreSaveRequest) throws -> StoreRequestRecord {
        let metadataDigest = NativeDigest.hash(try storeEncode(r.metadata)).hex
        let proofs = r.suppliedAssets.map { NativeAssetBasis(id: $0.id, label: "supplied", suppliedBytes: $0.bytes) }.sorted { $0.id.uuidString < $1.id.uuidString }
        let placeholder = StoreRequestRecord(format: 1, fingerprint: "", operationID: r.operationID, basis: r.basis,
            sourceDigest: r.source.digest.hex, metadataDigest: metadataDigest, suppliedAssets: proofs,
            allowInvalidOrIncomplete: r.allowInvalidOrIncomplete, resolutionOf: r.resolutionOf)
        return .init(format: 1, fingerprint: NativeDigest.hash(try storeEncode(placeholder)).hex,
            operationID: r.operationID, basis: r.basis, sourceDigest: r.source.digest.hex, metadataDigest: metadataDigest,
            suppliedAssets: proofs, allowInvalidOrIncomplete: r.allowInvalidOrIncomplete, resolutionOf: r.resolutionOf)
    }
    private func classify(_ request: NativeStoreSaveRequest, cancellation: NativeCancellation?) throws {
        let kind = request.metadata.classification.kind
        if kind != .syntaxValid, !request.allowInvalidOrIncomplete { throw NativeStoreFailure.invalidMetadata }
        if kind == .syntaxValid || kind == .structuredIncomplete {
            let parsed = try storeParse(request.source, budget: .init(maximumEstimatedBytes: policy.maximumOperationBytes), cancellation: cancellation)
            guard parsed.document != nil else { throw NativeStoreFailure.invalidMetadata }
        }
    }
    private func enforce(_ r: NativeStoreSaveRequest) throws {
        if let limit = policy.maximumSourceBytes, r.source.count > limit { throw NativeStoreFailure.resourceUnavailable(required: r.source.count, budget: limit) }
        // Logical bytes held/staged by this operation, not an RSS measurement or retained-history sum.
        let meta = try storeEncode(r.metadata).count
        var amount = r.source.count.multipliedReportingOverflow(by: 4)
        guard !amount.overflow else { throw NativeStoreFailure.resourceUnavailable(required: Int.max, budget: policy.maximumOperationBytes ?? Int.max) }
        for n in [meta * 4] + r.suppliedAssets.map({ $0.bytes.count * 3 }) {
            let next = amount.partialValue.addingReportingOverflow(n); amount = next
            if next.overflow { throw NativeStoreFailure.resourceUnavailable(required: Int.max, budget: policy.maximumOperationBytes ?? Int.max) }
        }
        if let limit = policy.maximumOperationBytes, amount.partialValue > limit {
            throw NativeStoreFailure.resourceUnavailable(required: amount.partialValue, budget: limit)
        }
    }
    private func internalReceipt(_ r: NativeStoreRevision, state: NativeInternalCommitState) -> NativeInternalCommitReceipt {
        .init(state: state, revisionID: r.id, revision: r.revision, sourceDigest: r.source.digest.hex,
            metadataDigest: NativeDigest.hash(r.metadataBytes).hex, assetBaseDigest: r.metadata.assetBaseDigest)
    }
    private func ensure(
        _ directory: StoreDirectory,
        _ name: String,
        _ bytes: Data,
        _ cancellation: NativeCancellation?,
        syncFile: Bool = false,
        syncDirectory: Bool = false
    ) throws {
        if let existing = try directory.read(name, cancellation: cancellation) {
            guard existing.data == bytes else { throw NativeStoreFailure.integrityFailure("staged input changed \(name)") }
        } else {
            try directory.writeNew(
                name,
                data: bytes,
                syncFile: syncFile,
                syncDirectory: syncDirectory,
                verifyReadback: false,
                skipAttachCheck: true,
                cancellation: cancellation
            )
        }
    }
    private func required(_ directory: StoreDirectory, _ name: String, cancellation: NativeCancellation? = nil, budget: Int? = nil) throws -> StoreFile {
        guard let file = try directory.read(name, budget: budget, cancellation: cancellation) else { throw NativeStoreFailure.integrityFailure("missing \(name)") }
        return file
    }
    private func displacedMatches(_ actual: NativeFileGuard?, _ expected: NativeFileGuard?) -> Bool {
        if expected == nil { return actual == nil }
        guard let actual, let expected else { return false }
        return actual.digest == expected.digest && actual.identity.samePersistedObject(expected.identity) && actual.identity.size == expected.identity.size
    }
    private func fire(_ cut: NativeStoreCut, _ hooks: NativeStoreHooks?) throws { try hooks?.action(cut, root.path) }
}
