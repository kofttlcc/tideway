import Foundation

/// Editable definitions live in the existing private sidecar/history/portable
/// archive. No separate store or secret-classification downgrade is involved.
package struct NativeEditableOverlayPatch: Codable, Equatable, Sendable {
    package var id: UUID
    package var action: NativeOverlayAction
    package var pointer: String
    package var keyToken: Data?
    package var payload: Data
    package var sourceOrigin: String
    package var rule: String
    package init(id: UUID = UUID(), action: NativeOverlayAction, pointer: String,
                 keyToken: Data? = nil, payload: Data, sourceOrigin: String = "native GUI value", rule: String = "explicitNativePatch") {
        self.id=id; self.action=action; self.pointer=pointer; self.keyToken=keyToken
        self.payload=payload; self.sourceOrigin=sourceOrigin; self.rule=rule
    }
    package func materialize() throws -> NativeOverlayPatch {
        .init(id:id, action:action, pointer:pointer, keyToken:keyToken,
            payload:try .init(productBytes:payload, originPath:sourceOrigin, role:"nativeOverlayValue", id:id), rule:rule)
    }
}
package struct NativeEditableOverlayLayer: Codable, Equatable, Sendable {
    package var id: UUID
    package var name: String
    package var kind: NativeOverlayKind
    package var enabled: Bool
    package var sourceOrigin: String
    package var adapterVersion: String
    package var patches: [NativeEditableOverlayPatch]
    package var impacts: [String]
    package init(id:UUID=UUID(), name:String, kind:NativeOverlayKind, enabled:Bool=false,
                 sourceOrigin:String="native GUI layer", patches:[NativeEditableOverlayPatch]=[], impacts:[String]=[]) {
        self.id=id; self.name=name; self.kind=kind; self.enabled=enabled; self.sourceOrigin=sourceOrigin
        adapterVersion="native-overlay-1"; self.patches=patches; self.impacts=impacts
    }
    package func materialize() throws -> NativeOverlayLayer {
        .init(id:id,name:name,kind:kind,enabled:enabled,
            source:try .init(productBytes:storeEncode(self),originPath:sourceOrigin,role:"nativeOverlayDefinition",id:id),
            adapterVersion:adapterVersion,patches:try patches.map{try $0.materialize()},impacts:impacts)
    }
}
package struct NativeOverlayConfirmation: Codable, Equatable, Sendable {
    package let format: Int
    package let id: UUID
    package let sourceDigest: String
    package let definitionsDigest: String
    package let compositionDigest: String
    package let assetDigest: String
    package let effectiveDigest: String
    package let provenanceDigest: String
    package let sourceArchives: [NativeSourceArchiveRecord]
    package let enabledLayers: [NativeOverlayMetadataRecord]
    package init(id:UUID=UUID(),sourceDigest:String,definitionsDigest:String,compositionDigest:String,
                 assetDigest:String,effectiveDigest:String,provenanceDigest:String,
                 sourceArchives:[NativeSourceArchiveRecord],enabledLayers:[NativeOverlayMetadataRecord]) {
        format=1; self.id=id; self.sourceDigest=sourceDigest; self.definitionsDigest=definitionsDigest
        self.compositionDigest=compositionDigest; self.assetDigest=assetDigest; self.effectiveDigest=effectiveDigest
        self.provenanceDigest=provenanceDigest; self.sourceArchives=sourceArchives; self.enabledLayers=enabledLayers
    }
    package func verify() throws {
        guard format==1, [sourceDigest,definitionsDigest,compositionDigest,assetDigest,effectiveDigest,provenanceDigest].allSatisfy({nativeValidHex($0,count:64)}),
              !enabledLayers.isEmpty, enabledLayers.allSatisfy({$0.enabled}),
              Set(enabledLayers.map(\.id)).count==enabledLayers.count,
              Set(sourceArchives.map(\.id)).count==sourceArchives.count,
              sourceArchives.allSatisfy({$0.verification=="productCredentialsPossible" && $0.byteCount>=0 && nativeValidHex($0.digest,count:64) && !$0.originPath.isEmpty}),
              enabledLayers.allSatisfy({nativeValidHex($0.definitionDigest,count:64) && nativeValidHex($0.sourceDigest,count:64)}) else { throw NativeStoreFailure.invalidMetadata }
    }
}
package struct NativeEditableOverlayState: Codable, Equatable, Sendable {
    package let format: Int
    package var layers: [NativeEditableOverlayLayer]
    package var confirmation: NativeOverlayConfirmation?
    package init(layers:[NativeEditableOverlayLayer]=[],confirmation:NativeOverlayConfirmation?=nil) {
        format=1;self.layers=layers;self.confirmation=confirmation
    }
    package var definitionsDigest:String { get throws {NativeDigest.hash(try storeEncode(layers)).hex} }
    package var enabled:Bool {layers.contains{$0.enabled && !$0.patches.isEmpty}}
    package func verify() throws {
        guard format==1,Set(layers.map(\.id)).count==layers.count,
              Set(layers.flatMap(\.patches).map(\.id)).count==layers.flatMap(\.patches).count,
              layers.allSatisfy({!$0.name.isEmpty && !$0.sourceOrigin.isEmpty && $0.adapterVersion=="native-overlay-1" &&
                $0.patches.allSatisfy({!$0.sourceOrigin.isEmpty && !$0.rule.isEmpty && $0.payload.count<=16*1024*1024})}) else {throw NativeStoreFailure.invalidMetadata}
        let stages=layers.filter(\.enabled).map{ $0.kind == .local ? 0:($0.kind == .module ? 1:2) }
        guard stages==stages.sorted() else{throw NativeImportFailure.invalidLayerOrder}
        try confirmation?.verify()
        if let confirmation {guard try confirmation.definitionsDigest==definitionsDigest else{throw NativeImportFailure.staleVector}}
    }
}
/// Effective resources remain separate from the exact original reference basis.
package struct NativeOverlayResourceAuthorization: Codable, Equatable, Sendable {
    package let format:Int
    package let originalSourceDigest:String,definitionsDigest:String,effectiveDigest:String,compositionDigest:String
    package let workDirectorySelection:NativeWorkDirectoryRecord
    package let assetReferences:[NativeAssetReferenceRecord]
    package let coreOutputs:[NativeCoreOutputAuthorization]
    package init(originalSourceDigest:String,definitionsDigest:String,effectiveDigest:String,compositionDigest:String,
                 workDirectorySelection:NativeWorkDirectoryRecord,assetReferences:[NativeAssetReferenceRecord],coreOutputs:[NativeCoreOutputAuthorization]) {
        format=1;self.originalSourceDigest=originalSourceDigest;self.definitionsDigest=definitionsDigest
        self.effectiveDigest=effectiveDigest;self.compositionDigest=compositionDigest;self.workDirectorySelection=workDirectorySelection
        self.assetReferences=assetReferences;self.coreOutputs=coreOutputs
    }
    package func verify(assets:[NativeAssetBasis]) throws {
        guard format==1,[originalSourceDigest,definitionsDigest,effectiveDigest,compositionDigest].allSatisfy({nativeValidHex($0,count:64)}),
              workDirectorySelection.selection=="callerExplicit",Set(assetReferences.map(\.id)).count==assetReferences.count,
              Set(coreOutputs.map(\.pointer)).count==coreOutputs.count else{throw NativeStoreFailure.invalidMetadata}
        for reference in assetReferences where reference.state == .snapshotReady {
            guard reference.sensitivity == .callerVerifiedNonSecret,NativeProductAssetSecurity.protectedRole(reference.pointer)==nil,
                  ![.privateKey,.authenticationCredential,.oauthCredential].contains(reference.role),let digest=reference.snapshotDigest,
                  assets.contains(where:{$0.id==reference.id && $0.digest==digest && $0.verification=="verifiedSuppliedSnapshot"}) else{throw NativeStoreFailure.assetBasisMismatch}
        }
    }
}
