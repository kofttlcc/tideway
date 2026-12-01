import Foundation

// Product provenance is separate from S1's callerVerifiedNonSecret snapshots.
// Native configurations may contain credentials; hashing never changes that.
package enum NativeProductSourceSensitivity: String, Codable, Sendable {
    case credentialsPossible, callerConfirmedPublic
}
package struct NativeProductSourceRecord: Codable, Equatable, Sendable {
    package let id: UUID
    package let order: Int
    package let origin: String
    package let workDirectory: String
    package let role: String
    package let digest: String
    package let byteCount: Int
    package let snapshotID: UUID
    package let sensitivity: NativeProductSourceSensitivity
    package init(id: UUID = UUID(), order: Int, origin: String, workDirectory: String,
                 role: String = "configuration", snapshotID: UUID, bytes: Data,
                 sensitivity: NativeProductSourceSensitivity = .credentialsPossible) {
        self.id = id; self.order = order; self.origin = origin; self.workDirectory = workDirectory
        self.role = role; self.snapshotID = snapshotID; self.digest = NativeDigest.hash(bytes).hex
        self.byteCount = bytes.count; self.sensitivity = sensitivity
    }
}
package struct NativeProductDataContext: Codable, Equatable, Sendable {
    package let format: Int
    package var sources: [NativeProductSourceRecord]
    package var workDirectorySelection: NativeWorkDirectoryRecord?
    package var assetReferences: [NativeAssetReferenceRecord]
    package var transformation: NativeProductTransformation?
    package var coreOutputs: [NativeCoreOutputAuthorization]? = nil
    /// Omitted when nil: all earlier canonical metadata bytes remain unchanged.
    package var overlayState: NativeEditableOverlayState? = nil
    package var overlayResources: NativeOverlayResourceAuthorization? = nil
    package var modules: NativeModuleState? = nil
    package var subscriptions: NativeSubscriptionState? = nil
    package var scripts: NativeScriptState? = nil
    package init(sources: [NativeProductSourceRecord] = [], workDirectorySelection: NativeWorkDirectoryRecord? = nil,
                 assetReferences: [NativeAssetReferenceRecord] = [], transformation:NativeProductTransformation? = nil) {
        format = 1; self.sources = sources; self.workDirectorySelection = workDirectorySelection
        self.assetReferences = assetReferences
        self.transformation=transformation
    }
    package func verify(assets: [NativeAssetBasis]) throws {
        try overlayState?.verify()
        try overlayResources?.verify(assets:assets)
        try modules?.verify(assets:assets)
        try subscriptions?.verify(assets:assets)
        try scripts?.verify(assets:assets)
        guard format == 1, Set(sources.map(\.id)).count == sources.count,
              sources.enumerated().allSatisfy({ $0.offset == $0.element.order }),
              Set(assetReferences.map(\.id)).count == assetReferences.count else { throw NativeStoreFailure.invalidMetadata }
        if let transformation {
            guard ["format","merge"].contains(transformation.kind),nativeValidHex(transformation.invocationDigest,count:64),
                  nativeValidHex(transformation.coreDigest,count:64),nativeValidHex(transformation.candidateDigest,count:64) else{throw NativeStoreFailure.invalidMetadata}
        }
        for module in modules?.modules ?? [] {
            for version in module.versions {
                for ref in [version.source]+Array(version.children.values) {
                    guard sources.contains(where:{$0.snapshotID==ref.id && $0.digest==ref.digest && $0.role==ref.role && $0.byteCount==ref.byteCount && $0.sensitivity == .credentialsPossible}) else{throw NativeStoreFailure.assetBasisMismatch}
                }
            }
        }
        for source in sources {
            guard !source.origin.isEmpty, !source.role.isEmpty, source.workDirectory.hasPrefix("/"),
                  source.byteCount >= 0, nativeValidHex(source.digest, count: 64),
                  assets.contains(where: { $0.id == source.snapshotID && $0.digest == source.digest &&
                      $0.byteCount == source.byteCount && $0.verification == "verifiedSuppliedSnapshot" }) else {
                throw NativeStoreFailure.assetBasisMismatch
            }
        }
        for subscription in subscriptions?.sources ?? [] {
            for version in subscription.versions {
                let ref=version.source
                guard sources.contains(where:{$0.snapshotID==ref.id && $0.digest==ref.digest && $0.role=="nativeSubscriptionSource" && $0.byteCount==ref.byteCount && $0.sensitivity == .credentialsPossible}) else{throw NativeStoreFailure.assetBasisMismatch}
            }
        }
        for reference in assetReferences where reference.state == .snapshotReady {
            guard reference.sensitivity == .callerVerifiedNonSecret, reference.role != .privateKey,
                  reference.role != .authenticationCredential, reference.role != .oauthCredential,
                  let digest = reference.snapshotDigest,
                  assets.contains(where: { $0.id == reference.id && $0.digest == digest && $0.verification == "verifiedSuppliedSnapshot" }) else {
                throw NativeStoreFailure.assetBasisMismatch
            }
        }
    }
}
package struct NativeProductSourceInput: Sendable {
    package let origin:String
    package let workDirectory:String
    package let role:String
    package let bytes:Data
    package init(origin:String,workDirectory:String,role:String="configuration",bytes:Data) {
        self.origin=origin;self.workDirectory=workDirectory;self.role=role;self.bytes=bytes
    }
}
package struct NativeProductTransformation: Codable, Equatable, Sendable {
    package let kind:String
    package let jobID:UUID
    package let invocationDigest:String
    package let coreDigest:String
    package let candidateDigest:String
    package init(kind:String,jobID:UUID,invocationDigest:String,coreDigest:String,candidateDigest:String) {
        self.kind=kind;self.jobID=jobID;self.invocationDigest=invocationDigest;self.coreDigest=coreDigest;self.candidateDigest=candidateDigest
    }
}

package struct NativeStoredVersion: Sendable {
    package let revision: NativeStoreRevision
    package let suppliedAssets: [NativeProvidedAsset]
}
package struct NativeHistoryWindow: Sendable {
    package static let defaultCount = 10
    package let basis: NativeStoreBasis
    package let versions: [NativeStoredVersion]
    package let totalSuccessful: Int
}
package extension NativeWorkDirectorySelection {
    static func retainedSelection(_ record: NativeWorkDirectoryRecord) throws -> Self {
        guard record.selection == "callerExplicit" else { throw NativeImportFailure.invalidAuthorization }
        let current = try Self(explicitURL: URL(fileURLWithPath: record.path, isDirectory: true))
        guard current.record.identity.device == record.identity.device,
              current.record.identity.inode == record.identity.inode else { throw NativeImportFailure.staleVector }
        return current
    }
}
package enum NativeProductAssetSecurity {
    package static func protectedRole(_ pointer:String)->NativeAssetRole? {
        let parts=pointer.split(separator:"/").map(String.init)
        let key=parts.last.flatMap{Int($0)==nil ? $0:parts.dropLast().last} ?? ""
        if ["private_key_path","key_path","client_key_path","mca_key_path","static_key_path"].contains(key){return .privateKey}
        if ["credential_path","mesh_psk_file","secret_path","usages_path"].contains(key){return .authenticationCredential}
        if key=="config_path",parts.first=="services"{return .authenticationCredential}
        return nil
    }
}
