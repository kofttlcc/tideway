import Foundation
import TidewayNativeDocument

package enum NativeValidationState: String, Sendable { case conforms, doesNotConform, indeterminate, syntaxUnavailable, resourceUnavailable, cancelled }
package enum NativeValidationEvidenceKind: String, Sendable {
    case schema, documentAmbiguity, referenceLookup, coreSourceConstraint, sourceGap, osNotApplicable, buildUnverified, appUnimplemented, runtimeUnknown, needsUser, validatorLimitation, resourceUnavailable, cancelled
}
package enum NativeValidationSeverity: String, Sendable { case error, warning, information }
package struct NativeValidationEvidence: Sendable {
    package let source: String
    package let pointerOrLines: String
    package let commit: String?
    package init(source: String, pointerOrLines: String, commit: String? = nil) { self.source=source; self.pointerOrLines=pointerOrLines; self.commit=commit }
}
package struct NativeValidationDiagnostic: Sendable {
    package let code: String
    package let severity: NativeValidationSeverity
    package let evidenceKind: NativeValidationEvidenceKind
    /// Static human text contains no instance values, reference tags, credentials or file paths.
    package let message: String
    package let instancePointer: String
    package let instancePointerIdentity: NativeKeyIdentity
    package let instancePointerRepresentable: Bool
    package let occurrence: Int
    package let reference: NativeNodeReference?
    package let span: NativeByteSpan
    package let schemaPointer: String?
    package let schemaPointerIdentity: NativeKeyIdentity?
    package let missingProperty: NativeKeyIdentity?
    package let evidence: [NativeValidationEvidence]
    package let branchResultIDs: [Int]
}
package enum NativeValidationLocationKind: String, Sendable {case value, memberKey}
package struct NativeValidationBranchResult: Sendable {
    package let id: Int
    /// Nil is an explicitly unrepresentable scalar pointer, never an alias of root ("").
    package let schemaPointer: String?
    package let schemaPointerIdentity: NativeKeyIdentity
    package var schemaPointerRepresentable: Bool { schemaPointer != nil }
    package let schemaSpan: NativeByteSpan
    package let schemaNodeIndex: Int
    package let instancePointer: String?
    package let instancePointerIdentity: NativeKeyIdentity
    package var instancePointerRepresentable: Bool { instancePointer != nil }
    package let span: NativeByteSpan
    package let entryOrElementID: UInt64
    package let occurrence: Int
    package let locationKind: NativeValidationLocationKind
    package let outcome: NativeValidationState
    package let codes: [String]
    package let childIDs: [Int]
}
package struct NativeValidationBudget: Sendable {
    package let maximumEstimatedBytes: Int
    package let maximumWork: Int
    package init(maximumEstimatedBytes: Int = 256*1024*1024, maximumWork: Int = 20_000_000) throws {
        guard maximumEstimatedBytes > 0, maximumWork > 0 else { throw NativeValidationFailure.invalidBudget }
        self.maximumEstimatedBytes=maximumEstimatedBytes; self.maximumWork=maximumWork
    }
    package static var standard: Self { try! Self() }
}
package struct NativeValidationPolicy: Sendable {
    package let targetOS: String
    package let availableBuildTags: Set<String>?
    package let implementedAppIDs: Set<String>?
    package let includeRuntimeReminder: Bool
    package init(targetOS: String = "darwin", availableBuildTags: Set<String>? = nil, implementedAppIDs: Set<String>? = nil, includeRuntimeReminder: Bool = true) {
        self.targetOS=targetOS; self.availableBuildTags=availableBuildTags; self.implementedAppIDs=implementedAppIDs; self.includeRuntimeReminder=includeRuntimeReminder
    }
}
extension NativeValidationPolicy {
    package var digest: NativeDigest {
        struct Identity: Encodable {let targetOS:String;let build:[String]?;let app:[String]?;let reminder:Bool}
        let data=Identity(targetOS:targetOS,build:availableBuildTags?.sorted(),app:implementedAppIDs?.sorted(),reminder:includeRuntimeReminder)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return .hash(try! encoder.encode(data))
    }
}
package struct NativeValidationSchemaPin: Sendable, Encodable {
    package let schemaSHA256: String
    package let schemaByteCount: Int
    package let coreTag: String
    package let coreCommit: String
    package let documentManifestSHA256: String
    package let fixedCoreSchema: Bool
    package init(schemaSHA256: String, schemaByteCount: Int, coreTag: String, coreCommit: String,
                 documentManifestSHA256: String, fixedCoreSchema: Bool) {
        self.schemaSHA256=schemaSHA256; self.schemaByteCount=schemaByteCount; self.coreTag=coreTag; self.coreCommit=coreCommit
        self.documentManifestSHA256=documentManifestSHA256; self.fixedCoreSchema=fixedCoreSchema
    }
    package static let fixed = Self(schemaSHA256:"95ca4a6f0548636d869b8fa326cfb6dd7d30c39b239171809fa47b9f3b9ca19c",schemaByteCount:454191,
        coreTag:"v1.14.2",coreCommit:"af6e64c3b69e6132ebaee0e1a3d24e93903f6709",documentManifestSHA256:"750af88cf96f103b3a1572dbced7d2db17a4742f0226df72882f625a3f427506",fixedCoreSchema:true)
    /// Constructs a dynamic core schema identity directly from loaded schema bytes.
    package static func bundleSchema(_ bytes: Data, coreTag: String, coreCommit: String = "",
                                     documentManifestSHA256: String = "") -> Self {
        .init(schemaSHA256: NativeDigest.hash(bytes).hex, schemaByteCount: bytes.count, coreTag: coreTag,
            coreCommit: coreCommit, documentManifestSHA256: documentManifestSHA256,
            fixedCoreSchema: true)
    }
    /// Explicit caller schema has its own identity; cannot claim validation of the fixed core schema.
    package static func callerSchema(_ bytes: Data) -> Self {
        .init(schemaSHA256:NativeDigest.hash(bytes).hex,schemaByteCount:bytes.count,coreTag:"caller-schema",coreCommit:"",documentManifestSHA256:fixed.documentManifestSHA256,fixedCoreSchema:false)
    }
}
package enum NativeValidationFailure: Error, Sendable { case invalidBudget, pinMismatch, invalidSchema, invalidCatalog, resourceUnavailable, cancelled }
package struct NativeValidationCatalogFact: Codable, Sendable {
    package let id: String
    package let pattern: String
    package let branches: [Branch]
    package let sourceStatus: String
    package let schemaCovered: Bool
    package let operatingSystems: [String]
    package let buildTags: [String]
    package let needsUser: Bool
    package let evidenceRefs: [String]
    package struct Branch: Codable, Sendable { package let at: String; package let type: String }
}
package struct NativeValidationFactoryFact: Codable, Sendable {
    package let id: String; package let category: String; package let type: String; package let status: String; package let root: String
}
/// Nonsecret projection supplied by the caller using the accepted CatalogV2 reader/wire.
/// Digest binds this particular projection; original catalog pins are retained separately.
package struct NativeValidationCatalogProjection: Codable, Sendable {
    package let version: String
    package let catalogManifestSHA256: String
    package let outerContractSHA256: String
    package let schemaSHA256: String
    package let facts: [NativeValidationCatalogFact]
    package let factories: [NativeValidationFactoryFact]
    package let preservedOccurrenceCount: Int
    package let preservedFieldCount: Int
    package let sourceUnknownCount: Int
}
package struct NativeValidationStatistics: Sendable {
    package let objectSchemas: Int; package let booleanSchemas: Int; package let keywordCounts: [String:Int]
    package let assertions: [String]; package let applicators: [String]; package let annotations: [String]
}
package struct NativeValidationReport: Sendable {
    package let version: String
    package let revision: NativeRevisionToken
    package let sourceDigest: NativeDigest
    package let schemaPin: NativeValidationSchemaPin
    package let contextDigest: NativeDigest
    package let policyDigest: NativeDigest
    package let catalogProjectionDigest: NativeDigest?
    package let state: NativeValidationState
    package let diagnostics: [NativeValidationDiagnostic]
    package let branchResults: [NativeValidationBranchResult]
    package let evaluatedSchemaInstancePairs: Int
    package let observedWork: Int
    package let estimatedBytes: Int
    package let coreChecked: Bool = false
    package let canApply: Bool = false
    package func isCurrent(for snapshot: NativeDocumentSnapshot, context: NativeValidationContext, policy: NativeValidationPolicy = .init()) -> Bool {
        revision == snapshot.revision && sourceDigest == snapshot.source.digest && contextDigest == context.digest && policyDigest == policy.digest
    }
}

final class ValidationControl {
    let budget: NativeValidationBudget
    let cancellation: NativeCancellation?
    var work=0; var bytes=0
    init(_ budget: NativeValidationBudget,_ cancellation: NativeCancellation?) { self.budget=budget; self.cancellation=cancellation }
    func tick(_ amount: Int = 1) throws {
        if cancellation?.isCancelled == true || Task.isCancelled { throw NativeValidationFailure.cancelled }
        let (w,o)=work.addingReportingOverflow(amount)
        guard !o, amount>=0, w<=budget.maximumWork else { throw NativeValidationFailure.resourceUnavailable }
        work=w
    }
    func account(_ amount: Int) throws {
        try tick(); let (b,o)=bytes.addingReportingOverflow(amount)
        guard !o,amount>=0,b<=budget.maximumEstimatedBytes else { throw NativeValidationFailure.resourceUnavailable }
        bytes=b
    }
}
