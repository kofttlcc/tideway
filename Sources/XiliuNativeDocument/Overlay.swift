import Foundation

package enum NativeOverlayKind: String, Codable, Sendable {
    case local, module, runtimeExtension
    var stage: Int { self == .local ? 0 : (self == .module ? 1 : 2) }
}
package enum NativeOverlayAction: String, Codable, Sendable { case replaceValue, upsertMember, removeMember, appendElement, prependElement }
package struct NativeOverlayPatch: Sendable {
    package let id: UUID
    package let action: NativeOverlayAction
    package let pointer: String
    package let keyToken: Data?
    package let payload: NativeSourceSnapshot
    package let originMap: NativeProvenanceMap?
    package let originArchives: [NativeSourceSnapshot]
    package let expectedValueDigest: String?
    package let rule: String
    package init(id: UUID = UUID(), action: NativeOverlayAction, pointer: String, keyToken: Data? = nil,
        payload: NativeSourceSnapshot, originMap: NativeProvenanceMap? = nil, originArchives: [NativeSourceSnapshot] = [],
        expectedValueDigest: String? = nil, rule: String) {
        self.id = id; self.action = action; self.pointer = pointer; self.keyToken = keyToken
        self.payload = payload; self.expectedValueDigest = expectedValueDigest; self.rule = rule
        self.originMap = originMap; self.originArchives = originArchives
    }
}
package struct NativeOverlayLayer: Sendable {
    package let id: UUID
    package let name: String
    package let kind: NativeOverlayKind
    package let enabled: Bool
    package let source: NativeSourceSnapshot
    package let adapterVersion: String
    package let patches: [NativeOverlayPatch]
    /// Declared effects are traceable input, not proof of runtime behavior. Empty enabled effects require classification.
    package let impacts: [String]
    package init(id: UUID = UUID(), name: String, kind: NativeOverlayKind, enabled: Bool = false,
        source: NativeSourceSnapshot, adapterVersion: String, patches: [NativeOverlayPatch], impacts: [String]) {
        self.id = id; self.name = name; self.kind = kind; self.enabled = enabled; self.source = source
        self.adapterVersion = adapterVersion; self.patches = patches; self.impacts = impacts
    }
    package func settingEnabled(_ enabled: Bool) -> Self {
        .init(id: id, name: name, kind: kind, enabled: enabled, source: source,
            adapterVersion: adapterVersion, patches: patches, impacts: impacts)
    }
}
private struct OverlayPatchFingerprint: Codable {
    let id: UUID; let action: NativeOverlayAction; let pointer: String; let keyToken: Data?
    let payloadDigest: String; let expectedValueDigest: String?; let rule: String
    let originMap: NativeProvenanceMap?; let originArchives: [NativeSourceArchiveRecord]
}
private struct OverlayLayerFingerprint: Codable {
    let id: UUID; let name: String; let kind: NativeOverlayKind; let enabled: Bool
    let sourceDigest: String; let adapterVersion: String; let patches: [OverlayPatchFingerprint]; let impacts: [String]
}
package struct NativePinnedCoreVector: Codable, Equatable, Sendable {
    package let tag: String
    package let commit: String
    package let binaryDigest: String
    package let buildIdentity: String
    package let schemaDigest: String
    package let adapterVersion: String
    package let identityEvidenceDigest: String
    package init(tag: String, commit: String, binaryDigest: String, buildIdentity: String,
        schemaDigest: String, adapterVersion: String, identityEvidenceDigest: String) throws {
        guard !tag.isEmpty, nativeValidHex(commit, count: 40), nativeValidHex(binaryDigest, count: 64), !buildIdentity.isEmpty,
              nativeValidHex(schemaDigest, count: 64), !adapterVersion.isEmpty, nativeValidHex(identityEvidenceDigest, count: 64) else { throw NativeImportFailure.staleVector }
        self.tag = tag; self.commit = commit; self.binaryDigest = binaryDigest; self.buildIdentity = buildIdentity
        self.schemaDigest = schemaDigest; self.adapterVersion = adapterVersion; self.identityEvidenceDigest = identityEvidenceDigest
    }
}
package struct NativeEffectiveVector: Codable, Equatable, Sendable {
    package let documentID: UUID
    package let savedRevision: UInt64
    package let draftGeneration: UInt64
    package let identityGeneration: UInt64
    package let sourceDigest: String
    package let sidecarDigest: String
    package let core: NativePinnedCoreVector
    package let assetVectorDigest: String
    package let overlayVectorDigest: String
    package let workDirectoryDigest: String
    package var digest: String { get throws { NativeDigest.hash(try storeEncode(self)).hex } }
}
package struct NativeOverlayChange: Codable, Sendable {
    package let layerID: UUID
    package let patchID: UUID
    package let kind: NativeOverlayKind
    package let pointer: String
    package let memberKeyToken: Data?
    package let rule: String
    package let sourceDigest: String
    package let payloadDigest: String
    package let originalToken: Data?
    package let effectiveToken: Data?
    package let beforeDigest: String
    package let afterDigest: String
    package let oldWindows: [NativeSpanRecord]
    package let newWindows: [NativeSpanRecord]
    package let inputOrigins: [NativeOriginSpan]
    package let impacts: [String]
}
package struct NativeEffectiveCandidate: Sendable {
    package let id: UUID
    package let source: NativeByteSource
    package let vector: NativeEffectiveVector
    package let provenance: NativeProvenanceMap
    package let archives: [NativeSourceSnapshot]
    package let changes: [NativeOverlayChange]
    package let overlayRecords: [NativeOverlayMetadataRecord]
    package let blockers: [String]
    package let status = "candidateUnvalidated"
    package func requireFresh(_ current: NativeEffectiveVector) throws {
        guard try vector.digest == current.digest else { throw NativeImportFailure.staleVector }
    }
}
package enum NativeOverlayEngine {
    package static func vector(snapshot: NativeDocumentSnapshot, metadata: NativeMetadataDraft, pin: NativePinnedCoreVector,
        workDirectory: NativeWorkDirectorySelection?, assets: [NativeAssetReferenceRecord], layers: [NativeOverlayLayer]) throws -> NativeEffectiveVector {
        guard snapshot.revision.documentID == metadata.documentID else { throw NativeImportFailure.staleVector }
        if let workDirectory {
            do { try workDirectory.verifyAttached() } catch { throw NativeImportFailure.staleVector }
            guard Data(metadata.workDirectory.utf8) == Data(workDirectory.record.path.utf8) else { throw NativeImportFailure.staleVector }
        } else if !metadata.workDirectory.isEmpty { throw NativeImportFailure.staleVector }
        if let selected = metadata.documentContext?.workDirectorySelection {
            guard let workDirectory, Data(selected.path.utf8) == Data(workDirectory.record.path.utf8),
                  selected.identity.sameObject(workDirectory.record.identity), selected.selection == "callerExplicit" else { throw NativeImportFailure.staleVector }
        }
        guard Set(assets.map(\.id)).count == assets.count else { throw NativeImportFailure.staleVector }
        for asset in assets {
            guard asset.documentID == snapshot.revision.documentID, asset.draftGeneration == snapshot.revision.draftGeneration,
                  asset.sourceDigest == snapshot.source.digest.hex, case let .unique(ref) = snapshot.resolve(asset.pointer),
                  ref.entryOrElementID == asset.nodeID, ref.expectedValueDigest.hex == asset.valueDigest,
                  case let .string(value) = try snapshot.value(ref), value.rawToken == asset.originalLexeme else { throw NativeImportFailure.staleVector }
            // Absolute and remote refs do not depend on a selected base. Relative snapshots do.
            if let scalar = value.scalarValue, !scalar.hasPrefix("/"), URLComponents(string: scalar)?.scheme == nil {
                if let selected = asset.selectedBase {
                    guard let workDirectory, Data(selected.path.utf8) == Data(workDirectory.record.path.utf8),
                          selected.identity.sameObject(workDirectory.record.identity) else { throw NativeImportFailure.staleVector }
                } else if workDirectory != nil || asset.state == .snapshotReady { throw NativeImportFailure.staleVector }
            }
        }
        guard [(metadata.core.tag, pin.tag), (metadata.core.commit, pin.commit), (metadata.core.binaryDigest, pin.binaryDigest),
               (metadata.core.schemaIdentity, pin.schemaDigest), (metadata.core.adapterIdentity, pin.adapterVersion),
               (metadata.core.buildIdentity, pin.buildIdentity)]
            .allSatisfy({ $0.0 == nil || $0.0 == $0.1 }) else { throw NativeImportFailure.staleVector }
        return .init(documentID: snapshot.revision.documentID, savedRevision: snapshot.revision.savedRevision,
            draftGeneration: snapshot.revision.draftGeneration, identityGeneration: snapshot.revision.identityGeneration,
            sourceDigest: snapshot.source.digest.hex, sidecarDigest: NativeDigest.hash(try storeEncode(metadata)).hex,
            core: pin, assetVectorDigest: NativeDigest.hash(try storeEncode(assets)).hex,
            overlayVectorDigest: NativeDigest.hash(try storeEncode(layers.map(fingerprint))).hex,
            workDirectoryDigest: NativeDigest.hash(try storeEncode(workDirectory?.record)).hex)
    }
    package static func generate(session: NativeDocumentSession, sourceArchive: NativeSourceSnapshot,
        baseProvenance: NativeProvenanceMap? = nil, provenanceArchives: [NativeSourceSnapshot] = [],
        metadata: NativeMetadataDraft, pin: NativePinnedCoreVector, workDirectory: NativeWorkDirectorySelection?,
        assets: [NativeAssetReferenceRecord] = [], layers: [NativeOverlayLayer] = [], expected: NativeEffectiveVector,
        budget: NativeResourceBudget = .init(), cancellation: NativeCancellation? = nil) async throws -> NativeEffectiveCandidate {
        try storeCheckpoint(cancellation)
        let original = await session.snapshot()
        let vector = try vector(snapshot: original, metadata: metadata, pin: pin, workDirectory: workDirectory, assets: assets, layers: layers)
        guard try vector.digest == expected.digest, original.source.bytes == sourceArchive.source.bytes else {
            throw NativeImportFailure.staleVector
        }
        guard Set(layers.map(\.id)).count == layers.count,
              Set(layers.flatMap(\.patches).map(\.id)).count == layers.flatMap(\.patches).count else { throw NativeImportFailure.duplicateLayer }
        var activeStage = -1
        for layer in layers where layer.enabled {
            guard layer.kind.stage >= activeStage else { throw NativeImportFailure.invalidLayerOrder }; activeStage = layer.kind.stage
            guard !layer.adapterVersion.isEmpty else { throw NativeImportFailure.invalidLayerOrder }
        }
        let candidateSession = NativeDocumentSession(source: original.source, documentID: original.revision.documentID, budget: budget, cancellation: cancellation)
        let initial = await candidateSession.snapshot()
        if case let .resourceUnavailable(required, limit) = initial.parseFailure { throw NativeStoreFailure.resourceUnavailable(required: required, budget: limit) }
        if case .cancelled = initial.parseFailure { throw NativeStoreFailure.cancelled }
        var mapping = baseProvenance ?? .identity(sourceArchive, adapterVersion: pin.adapterVersion)
        var archives = provenanceArchives
        if !archives.contains(where: { $0.record.id == sourceArchive.record.id }) { archives.append(sourceArchive) }
        try mapping.verify(output: original.source, archives: archives, cancellation: cancellation)
        var changes: [NativeOverlayChange] = [], blockers: [String] = []
        if metadata.classification.kind != .syntaxValid { blockers.append("draftClassification:" + metadata.classification.kind.rawValue) }
        if initial.document == nil { blockers.append("invalidRawDraft") }
        if let state = metadata.documentContext?.legacy?.state, state != "baseDraft" { blockers.append("legacy:" + state) }
        for asset in assets where asset.state != .snapshotReady { blockers.append("asset:" + asset.id.uuidString + ":" + asset.state.rawValue) }
        if workDirectory == nil { blockers.append("workDirectoryRequiredBeforeApply") }
        var records: [NativeOverlayMetadataRecord] = []
        for (order, layer) in layers.enumerated() {
            try storeCheckpoint(cancellation)
            let definition = NativeDigest.hash(try storeEncode(fingerprint(layer))).hex
            records.append(.init(id: layer.id, kind: layer.kind.rawValue, order: order, enabled: layer.enabled,
                definitionDigest: definition, sourceDigest: layer.source.source.digest.hex, impacts: layer.impacts))
            if !archives.contains(where: { $0.record.id == layer.source.record.id }) { archives.append(layer.source) }
            if !layer.enabled { continue }
            if layer.impacts.isEmpty && !layer.patches.isEmpty { blockers.append("impactClassificationRequired:" + layer.id.uuidString) }
            for patch in layer.patches {
                try storeCheckpoint(cancellation)
                let before = await candidateSession.snapshot()
                let edit = try edit(patch, snapshot: before, budget: budget, cancellation: cancellation)
                let originalToken = try changeToken(before, patch: patch, budget: budget, cancellation: cancellation)
                let preview = try await candidateSession.preview(edits: [edit], expected: before.revision,
                    budget: budget, cancellation: cancellation)
                let committed = try await candidateSession.commit(preview, acknowledgedEffects: preview.requiredAcknowledgements)
                let after = committed.snapshot
                if !archives.contains(where: { $0.record.id == patch.payload.record.id }) { archives.append(patch.payload) }
                if let originMap = patch.originMap { try originMap.verify(output: patch.payload.source, archives: patch.originArchives, cancellation: cancellation) }
                for origin in patch.originArchives where !archives.contains(where: { $0.record.id == origin.record.id }) { archives.append(origin) }
                let origins = mapping.segments.filter { segment in preview.patches.contains { p in
                    p.oldSpan.lower < segment.output.upper && segment.output.lower < p.oldSpan.upper
                } }.flatMap(\.inputs)
                mapping = try mapping.applying(patches: preview.patches, output: after.source, payload: patch.payload,
                    generatedInputs: patch.originMap?.segments.flatMap(\.inputs) ?? [],
                    rule: patch.rule, adapterVersion: layer.adapterVersion, cancellation: cancellation)
                var offset = 0, newWindows: [NativeSpanRecord] = []
                for p in preview.patches {
                    let start = p.oldSpan.lower + offset; newWindows.append(.init(start, start + p.replacement.count))
                    offset += p.replacement.count - p.oldSpan.count
                }
                changes.append(.init(layerID: layer.id, patchID: patch.id, kind: layer.kind, pointer: patch.pointer,
                    memberKeyToken: patch.keyToken,
                    rule: patch.rule, sourceDigest: layer.source.source.digest.hex, payloadDigest: patch.payload.source.digest.hex,
                    originalToken: originalToken, effectiveToken: try changeToken(after, patch: patch, budget: budget, cancellation: cancellation),
                    beforeDigest: before.source.digest.hex, afterDigest: after.source.digest.hex,
                    oldWindows: preview.patches.map { .init($0.oldSpan) }, newWindows: newWindows, inputOrigins: origins,
                    impacts: layer.impacts.isEmpty ? ["unclassified"] : layer.impacts))
            }
        }
        let candidate = await candidateSession.snapshot()
        try mapping.verify(output: candidate.source, archives: archives, cancellation: cancellation)
        // The source session is never mutated by generation. A late form/raw edit invalidates this result.
        let latest = await session.snapshot()
        guard latest.revision == original.revision else { throw NativeImportFailure.staleVector }
        return .init(id: UUID(), source: candidate.source, vector: vector, provenance: mapping, archives: archives,
            changes: changes, overlayRecords: records, blockers: blockers)
    }
    package static func records(_ layers: [NativeOverlayLayer]) throws -> [NativeOverlayMetadataRecord] {
        try layers.enumerated().map { order, layer in
            .init(id: layer.id, kind: layer.kind.rawValue, order: order, enabled: layer.enabled,
                definitionDigest: NativeDigest.hash(try storeEncode(fingerprint(layer))).hex,
                sourceDigest: layer.source.source.digest.hex, impacts: layer.impacts)
        }
    }
    private static func fingerprint(_ layer: NativeOverlayLayer) -> OverlayLayerFingerprint {
        .init(id: layer.id, name: layer.name, kind: layer.kind, enabled: layer.enabled,
            sourceDigest: layer.source.source.digest.hex, adapterVersion: layer.adapterVersion,
            patches: layer.patches.map { .init(id: $0.id, action: $0.action, pointer: $0.pointer, keyToken: $0.keyToken,
                payloadDigest: $0.payload.source.digest.hex, expectedValueDigest: $0.expectedValueDigest, rule: $0.rule,
                originMap: $0.originMap, originArchives: $0.originArchives.map(\.record)) }, impacts: layer.impacts)
    }
    private static func valueToken(_ snapshot: NativeDocumentSnapshot, pointer: String) throws -> Data? {
        switch snapshot.resolve(pointer) {
        case let .unique(ref):
            guard let doc = snapshot.document else { return nil }
            let index = try doc.checkedIndex(ref, documentID: snapshot.revision.documentID, generation: snapshot.revision.draftGeneration)
            return try snapshot.source.data(in: doc.nodes[index].span)
        case .missing: return nil
        case .ambiguousMembers: throw NativeDocumentFailure.ambiguous
        case let .invalid(e): throw e
        }
    }
    private static func changeToken(_ snapshot: NativeDocumentSnapshot, patch: NativeOverlayPatch,
        budget: NativeResourceBudget, cancellation: NativeCancellation?) throws -> Data? {
        guard patch.action == .upsertMember, let key = patch.keyToken else { return try valueToken(snapshot, pointer: patch.pointer) }
        let literal = try storeParse(.init(key), budget: budget, cancellation: cancellation)
        guard let keyDoc = literal.document, keyDoc.nodes[keyDoc.rootIndex].kind == .string,
              case let .unique(ref) = snapshot.resolve(patch.pointer), let doc = snapshot.document else { throw NativeDocumentFailure.invalidEditValue }
        let identity = try keyDoc.decodedString(at: keyDoc.nodes[keyDoc.rootIndex].tokenIndex)
        let index = try doc.checkedIndex(ref, documentID: snapshot.revision.documentID, generation: snapshot.revision.draftGeneration)
        let matches = doc.nodes[index].memberIndices.filter { doc.members[$0].key == identity }
        guard matches.count <= 1 else { throw NativeDocumentFailure.ambiguous }
        return try matches.first.map { try snapshot.source.data(in: doc.nodes[doc.members[$0].valueNodeIndex].span) }
    }
    private static func edit(_ patch: NativeOverlayPatch, snapshot: NativeDocumentSnapshot,
        budget: NativeResourceBudget, cancellation: NativeCancellation?) throws -> NativeEdit {
        guard case let .unique(ref) = snapshot.resolve(patch.pointer) else { throw NativeImportFailure.invalidSource("overlay pointer missing or ambiguous") }
        if let expected = patch.expectedValueDigest, ref.expectedValueDigest.hex != expected { throw NativeImportFailure.staleVector }
        switch patch.action {
        case .replaceValue: return .replaceValue(ref, token: patch.payload.source.bytes)
        case .removeMember: return .removeMember(ref)
        case .appendElement: return .insertElement(parent: ref, token: patch.payload.source.bytes, beforeIndex: nil)
        case .prependElement: return .insertElement(parent: ref, token: patch.payload.source.bytes, beforeIndex: 0)
        case .upsertMember:
            guard let key = patch.keyToken else { throw NativeImportFailure.invalidSource("overlay member key missing") }
            let literal = try storeParse(.init(key), budget: budget, cancellation: cancellation)
            guard let keyDoc = literal.document, keyDoc.nodes[keyDoc.rootIndex].kind == .string,
                  keyDoc.nodes[keyDoc.rootIndex].span == .init(unchecked: 0, key.count), let doc = snapshot.document else {
                throw NativeImportFailure.invalidSource("invalid overlay key")
            }
            let identity = try keyDoc.decodedString(at: keyDoc.nodes[keyDoc.rootIndex].tokenIndex)
            let index = try doc.checkedIndex(ref, documentID: snapshot.revision.documentID, generation: snapshot.revision.draftGeneration)
            guard doc.nodes[index].kind == .object else { throw NativeDocumentFailure.wrongKind }
            let members = doc.nodes[index].memberIndices.filter { doc.members[$0].key == identity }
            if members.count > 1 { throw NativeDocumentFailure.ambiguous }
            if let member = members.first {
                let child = try doc.reference(at: doc.members[member].valueNodeIndex, documentID: snapshot.revision.documentID, generation: snapshot.revision.draftGeneration)
                return .replaceValue(child, token: patch.payload.source.bytes)
            }
            return .insertMember(parent: ref, member: .init(keyToken: key, valueToken: patch.payload.source.bytes), beforeMemberID: nil)
        }
    }
}
