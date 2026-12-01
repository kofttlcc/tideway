import Foundation

// Store contracts are package-scoped. No public core/config API or database is involved.
package enum NativeSavedDraftKind: String, Codable, Sendable {
    case syntaxValid, structuredIncomplete, rawInvalid, resourceUnavailable, cancelled
}
package struct NativeDraftClassification: Codable, Equatable, Sendable {
    package var kind: NativeSavedDraftKind
    package var classificationID: String?
    package var missingCodePoints: [[UInt32]]
    package init(_ kind: NativeSavedDraftKind = .syntaxValid, classificationID: String? = nil,
                 missingCodePoints: [[UInt32]] = []) {
        self.kind = kind; self.classificationID = classificationID; self.missingCodePoints = missingCodePoints
    }
}
package struct NativeSourceRecord: Codable, Equatable, Sendable {
    package var origin: String
    package var recordedDigest: String?
    package var verification: String
    package init(origin: String, recordedDigest: String? = nil) {
        self.origin = origin; self.recordedDigest = recordedDigest; verification = "recordedUnverified"
    }
}
package struct NativeCoreIdentityRecord: Codable, Equatable, Sendable {
    package var tag: String?
    package var commit: String?
    package var binaryDigest: String?
    package var buildIdentity: String?
    package var schemaIdentity: String?
    package var adapterIdentity: String?
    package var verification: String = "recordedUnverified"
    package init(tag: String? = nil, commit: String? = nil, binaryDigest: String? = nil,
        buildIdentity: String? = nil, schemaIdentity: String? = nil, adapterIdentity: String? = nil) {
        self.tag = tag; self.commit = commit; self.binaryDigest = binaryDigest
        self.buildIdentity = buildIdentity; self.schemaIdentity = schemaIdentity; self.adapterIdentity = adapterIdentity
    }
}
package struct NativeAssetBasis: Codable, Equatable, Sendable {
    package let id: UUID
    package let label: String
    package let digest: String?
    package let byteCount: Int?
    package let verification: String
    package init(id: UUID = UUID(), label: String) {
        self.id = id; self.label = label; digest = nil; byteCount = nil; verification = "unknown"
    }
    package init(id: UUID, label: String, suppliedBytes: Data) {
        self.id = id; self.label = label; digest = NativeDigest.hash(suppliedBytes).hex
        byteCount = suppliedBytes.count; verification = "verifiedSuppliedSnapshot"
    }
}
package struct NativeProvidedAsset: Sendable {
    package let id: UUID
    package let bytes: Data
    package init(id: UUID, bytes: Data) { self.id = id; self.bytes = bytes }
}
package struct NativeMergePath: Codable, Hashable, Sendable {
    package let keys: [[UInt32]]
    package init(_ keys: [String]) { self.keys = keys.map { $0.unicodeScalars.map(\.value) } }
    init(points: [[UInt32]]) { keys = points }
    func contains(_ other: Self) -> Bool { keys.count <= other.keys.count && Array(other.keys.prefix(keys.count)) == keys }
}
package struct NativeMergeSafety: Codable, Equatable, Sendable {
    package var classificationID: String
    package var independentPaths: [NativeMergePath]
    package var referenceGroups: [[NativeMergePath]]
    package init(classificationID: String, independentPaths: [NativeMergePath], referenceGroups: [[NativeMergePath]] = []) {
        self.classificationID = classificationID; self.independentPaths = independentPaths; self.referenceGroups = referenceGroups
    }
    func permits(_ paths: [NativeMergePath]) -> Bool {
        !classificationID.isEmpty && paths.allSatisfy { path in independentPaths.contains { $0.contains(path) } }
    }
    func referencesOverlap(_ a: [NativeMergePath], _ b: [NativeMergePath]) -> Bool {
        referenceGroups.contains { group in
            group.contains { p in a.contains { p.contains($0) || $0.contains(p) } } &&
            group.contains { p in b.contains { p.contains($0) || $0.contains(p) } }
        }
    }
}
package struct NativeMetadataDraft: Codable, Equatable, Sendable {
    package var documentID: UUID
    package var displayName: String
    package var sourceRecords: [NativeSourceRecord]
    package var workDirectory: String
    package var workDirectoryVerification: String = "recordedUnverified"
    package var core: NativeCoreIdentityRecord
    package var assets: [NativeAssetBasis]
    package var classification: NativeDraftClassification
    package var mergeSafety: NativeMergeSafety?
    /// Optional versioned document context. Nil encodes no key, preserving DOC-2 canonical sidecars exactly.
    package var documentContext: NativeDocumentContext?
    /// Honest product source/asset annotations; nil preserves earlier canonical sidecars.
    package var productData: NativeProductDataContext?
    package init(documentID: UUID, displayName: String = "Untitled", workDirectory: String,
                 sourceRecords: [NativeSourceRecord] = [], core: NativeCoreIdentityRecord = .init(),
                 assets: [NativeAssetBasis] = [], classification: NativeDraftClassification = .init(),
                 mergeSafety: NativeMergeSafety? = nil, documentContext: NativeDocumentContext? = nil,
                 productData: NativeProductDataContext? = nil) {
        self.documentID = documentID; self.displayName = displayName; self.workDirectory = workDirectory
        self.sourceRecords = sourceRecords; self.core = core; self.assets = assets
        self.classification = classification; self.mergeSafety = mergeSafety
        self.documentContext = documentContext
        self.productData = productData
    }
    package var assetBaseDigest: String { get throws { NativeDigest.hash(try storeEncode(assets)).hex } }
    func verifySupplied(_ supplied: [NativeProvidedAsset]) throws {
        try documentContext?.verify()
        try productData?.verify(assets: assets)
        guard Set(assets.map(\.id)).count == assets.count, Set(supplied.map(\.id)).count == supplied.count,
              supplied.allSatisfy({ item in assets.contains { $0.id == item.id } }) else { throw NativeStoreFailure.invalidMetadata }
        for asset in assets where asset.verification == "verifiedSuppliedSnapshot" {
            guard let proof = supplied.first(where: { $0.id == asset.id }), asset.byteCount == proof.bytes.count,
                  asset.digest == NativeDigest.hash(proof.bytes).hex else { throw NativeStoreFailure.assetBasisMismatch }
        }
        guard core.verification == "recordedUnverified", workDirectoryVerification == "recordedUnverified",
              sourceRecords.allSatisfy({ $0.verification == "recordedUnverified" }),
              assets.allSatisfy({ $0.verification == "unknown" || $0.verification == "verifiedSuppliedSnapshot" }) else {
            throw NativeStoreFailure.invalidMetadata
        }
    }
}
package struct NativeStoredMetadata: Codable, Equatable, Sendable {
    package let format: Int
    package let revision: UInt64
    package let sourceDigest: String
    package let assetBaseDigest: String
    package let draft: NativeMetadataDraft
}

func storeEncode<T: Encodable>(_ value: T) throws -> Data {
    let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try e.encode(value)
}
// Internal sidecars/journals are canonical. Unknown fields/versions fail closed and raw bytes stay on disk.
func storeDecode<T: Codable>(_ type: T.Type, _ data: Data) throws -> T {
    do {
        let value = try JSONDecoder().decode(type, from: data)
        guard try storeEncode(value) == data else { throw NativeStoreFailure.nonCanonicalRecord }
        return value
    } catch let e as NativeStoreFailure { throw e }
    catch { throw NativeStoreFailure.integrityFailure("recordDecode: \(error)") }
}

package enum NativeStoreFailure: Error, Sendable, Equatable {
    case io(String, Int32), unsafePath(String), changedFile(String), integrityFailure(String)
    case nonCanonicalRecord, invalidMetadata, assetBasisMismatch, payloadConflict, staleBasis
    case conflict(UUID), resourceUnavailable(required: Int, budget: Int), cancelled, lockTimeout
    case injected(String), revisionOverflow, recoveryRequired(String)
}
