import Foundation
import Combine
import XiliuNativeDocument
import XiliuNativeValidation

package enum NativeUIFailure: Error, Sendable { case noDocument, noSelection, invalidToken, ambiguous, stale, busy, catalog(String) }
package enum NativeFieldKind: String, CaseIterable, Identifiable, Sendable {
    case string, number, bool, object, array, null
    package var id: String { rawValue }
    package var label: String {
        switch self { case .string:"文字"; case .number:"精確數值"; case .bool:"布林"; case .object:"物件"; case .array:"陣列"; case .null:"null" }
    }
    package func token(_ text: String = "") throws -> Data {
        switch self {
        case .string: return try JSONEncoder().encode(text)
        case .object: return Data("{}".utf8)
        case .array: return Data("[]".utf8)
        case .null: return Data("null".utf8)
        case .bool:
            guard ["true","false"].contains(text) else { throw NativeUIFailure.invalidToken }
            return Data(text.utf8)
        case .number:
            let source = NativeByteSource(Data(text.utf8)); let parsed = NativeDocumentParser.parse(source)
            guard let doc = parsed.document, doc.nodes[doc.rootIndex].kind == .number,
                doc.nodes[doc.rootIndex].span.count == source.count else { throw NativeUIFailure.invalidToken }
            return source.bytes
        }
    }
}
package struct NativeFormRow: Identifiable, Sendable {
    package let id: UInt64; package let ref: NativeNodeReference; package let key: String
    package let path: String; package let kind: NativeValueKind; package let summary: String
    package let occurrence: Int; package let duplicate: Bool
    package let masked: Bool;package let sensitivity: String
}
package struct NativeDiffRow: Identifiable, Sendable {
    package let id: Int; package let offset: String; package let before: String; package let after: String
}
package struct NativeFormInput: Sendable, Equatable {
    package let nodeID: UInt64
    package var kind: NativeFieldKind
    package var text: String
    package var stringToken: Bool
    package static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.nodeID==rhs.nodeID && lhs.kind==rhs.kind && lhs.stringToken==rhs.stringToken && Data(lhs.text.utf8)==Data(rhs.text.utf8)
    }
}
package struct NativeOperationInputID: Hashable, Sendable {
    package let documentID: UUID
    package let mode: String
    package let nodeID: UInt64
    package let catalogID: String
    package let context: Data // exact UTF-8 identity, without Unicode normalization
}
package struct NativeOperationInput: Sendable {
    package var kind: NativeFieldKind
    package var text: String
    package var serial: UInt64
    package init(kind: NativeFieldKind,text: String,serial: UInt64){self.kind=kind;self.text=text;self.serial=serial}
}

/// The same commands drive the product form, preview host and checks.
@MainActor package final class NativeEditorController: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated package var debugDescription: String {
        "NativeEditorController(\(ObjectIdentifier(self)))"
    }

    nonisolated package var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published package private(set) var snapshot: NativeDocumentSnapshot?
    @Published package private(set) var pendingPreview: NativeEditPreview?
    @Published package private(set) var receipt: NativeSaveResult?
    @Published package private(set) var error: String?
    @Published package var validationReport: NativeValidationReport?
    @Published package var validationStatus = "尚未驗證目前草稿"
    @Published package var validationRunning = false
    @Published package var validationPreparing = false
    @Published package var validationBranchID: Int?
    @Published package var validationLocation: NativeValidationUILocation?
    @Published package var validationNavigationEpoch: UInt64 = 0
    package var validationContext: NativeValidationContext?
    package var schemaOnlyValidationContext: NativeValidationContext?
    package var validationPolicy=NativeValidationPolicy(targetOS:"darwin")
    package var validationCancellation: NativeCancellation?
    package var validationEpoch: UInt64 = 0
    @Published package private(set) var formInputs: [UInt64:NativeFormInput] = [:]
    @Published package private(set) var operationInputs: [NativeOperationInputID:NativeOperationInput] = [:]
    @Published package private(set) var selectedAddKeys: [UInt64:Data] = [:]
    @Published package private(set) var inputDiscardEpoch: UInt64 = 0
    @Published package private(set) var metadata: NativeMetadataDraft?
    @Published package private(set) var saving = false
    @Published package private(set) var loading = false
    @Published package var selectedID: UInt64?
    @Published package var activity: [String] = []
    private var session: NativeDocumentSession?
    private var store: NativeWorkspaceStore?
    private var storeView: NativeStoreView?
    private var providedAssets: [NativeProvidedAsset] = []
    private var overlayResourceEditing=false
    private var dataWorkDirectorySelection: NativeWorkDirectorySelection?
    private var pendingHistoryRestore: NativePendingHistoryRestore?
    private var pendingAssetSnapshot: NativePendingAssetSnapshot?
    @Published package private(set) var dataHistory: [NativeDataHistoryRow] = []
    @Published package private(set) var dataHistoryTotal = 0
    @Published package private(set) var dataHistoryPreview: NativeDataHistoryPreview?
    @Published package private(set) var dataAssetPreview: NativeAssetReferenceRecord?
    package private(set) var dataAssetReadAttempts=0
    private var workspaceRoot: URL?
    private var loadEpoch: UInt64 = 0
    private var documentEpoch: UInt64 = 0
    private var previewEpoch: UInt64 = 0
    private var pendingOperationInput: (operationID: UUID,id: NativeOperationInputID,serial: UInt64)?
    private var inputSerial: UInt64 = 0
    package var onInteraction: ((String) -> Void)?
    package init() {}
    package var activeCoreTag: String { NativeValidationSchemaPin.fixed.coreTag }
    package var activeSchemaSHA: String { NativeValidationSchemaPin.fixed.schemaSHA256 }
    package var activeAdapterIdentity: String { NativeValidationSchemaPin.fixed.documentManifestSHA256 }
    package var editableOverlayState:NativeEditableOverlayState {metadata?.productData?.overlayState ?? .init()}
    package var nativeModules:NativeModuleState {metadata?.productData?.modules ?? .init()}
    package var nativeScripts:NativeScriptState{metadata?.productData?.scripts ?? .init()}
    package func installNativeScripts(_ state:NativeScriptState,materials:[NativeProvidedAsset],origins:[NativeModuleSourceRef])throws {
        guard !loading,!saving,metadata != nil,pendingPreview==nil,!hasUnpreviewedInputs else{throw NativeUIFailure.busy}
        var next=metadata!,provided=providedAssets,context=metadata!.productData ?? .init()
        for asset in materials {
            if let old=provided.first(where:{$0.id==asset.id}){guard old.bytes==asset.bytes else{throw NativeUIFailure.stale}}
            else{provided.append(asset);next.assets.append(.init(id:asset.id,label:"完整原生脚本来源原文",suppliedBytes:asset.bytes))}
        }
        for ref in origins where !context.sources.contains(where:{$0.snapshotID==ref.id}) {
            guard let asset=provided.first(where:{$0.id==ref.id}),asset.bytes.count==ref.byteCount,NativeDigest.hash(asset.bytes).hex==ref.digest else{throw NativeUIFailure.stale}
            context.sources.append(.init(order:context.sources.count,origin:ref.origin,workDirectory:next.workDirectory,role:ref.role,snapshotID:ref.id,bytes:asset.bytes))
        }
        try state.verify(assets:next.assets);context.scripts=state;try context.verify(assets:next.assets)
        next.productData=context;metadata=next;providedAssets=provided;invalidateValidation();record("native script source/execution activation updated; original native bytes preserved")
    }
    package func moduleSourceBytes(_ ref:NativeModuleSourceRef) throws ->Data {
        guard let asset=providedAssets.first(where:{$0.id==ref.id}),asset.bytes.count==ref.byteCount,NativeDigest.hash(asset.bytes).hex==ref.digest else{throw NativeUIFailure.stale}
        return asset.bytes
    }
    package func installModuleWorkspace(_ state:NativeModuleState,layers:NativeEditableOverlayState,materials:[NativeProvidedAsset],origins:[NativeModuleSourceRef]) throws {
        guard !loading,!saving,metadata != nil,pendingPreview==nil,!hasUnpreviewedInputs else{throw NativeUIFailure.busy}
        var next=metadata!,assets=providedAssets
        for material in materials {
            if let previous=assets.first(where:{$0.id==material.id}){guard previous.bytes==material.bytes else{throw NativeUIFailure.stale};continue}
            assets.append(material);next.assets.append(.init(id:material.id,label:"模組原件與版本快照",suppliedBytes:material.bytes))
        }
        try state.verify(assets:next.assets);try layers.verify()
        var context=next.productData ?? .init()
        for ref in origins where !context.sources.contains(where:{$0.snapshotID==ref.id}) {
            guard let material=assets.first(where:{$0.id==ref.id}) else{throw NativeUIFailure.stale}
            context.sources.append(.init(order:context.sources.count,origin:ref.origin,workDirectory:next.workDirectory,
                role:ref.role,snapshotID:ref.id,bytes:material.bytes))
        }
        context.modules=state;context.overlayState=layers;context.overlayResources=nil;next.productData=context
        try context.verify(assets:next.assets)
        metadata=next;providedAssets=assets;invalidateValidation()
        record("native module group/source/parameters/layers changed; original bytes retained; fresh preview/check required")
    }
    /// Module-owned scripts and their source layers are one publication. All
    /// checks use local copies; no partially installed context is observable.
    package func installModuleScriptWorkspace(modules:NativeModuleState,scripts:NativeScriptState,layers:NativeEditableOverlayState,materials:[NativeProvidedAsset],origins:[NativeModuleSourceRef]) throws {
        guard !loading,!saving,metadata != nil,pendingPreview==nil,!hasUnpreviewedInputs else{throw NativeUIFailure.busy}
        var next=metadata!,assets=providedAssets,context=metadata!.productData ?? .init()
        for material in materials {
            if let previous=assets.first(where:{$0.id==material.id}){guard previous.bytes==material.bytes else{throw NativeUIFailure.stale}}
            else{assets.append(material);next.assets.append(.init(id:material.id,label:"模組與關聯腳本版本快照",suppliedBytes:material.bytes))}
        }
        for ref in origins {
            guard let material=assets.first(where:{$0.id==ref.id}),material.bytes.count==ref.byteCount,
                  NativeDigest.hash(material.bytes).hex==ref.digest else{throw NativeUIFailure.stale}
            if let previous=context.sources.first(where:{$0.snapshotID==ref.id}) {
                guard previous.digest==ref.digest,previous.byteCount==ref.byteCount,previous.role==ref.role else{throw NativeUIFailure.stale}
            }else{context.sources.append(.init(order:context.sources.count,origin:ref.origin,workDirectory:next.workDirectory,role:ref.role,snapshotID:ref.id,bytes:material.bytes))}
        }
        try modules.verify(assets:next.assets);try scripts.verify(assets:next.assets);try layers.verify()
        if context.modules != modules || context.overlayState != layers{context.overlayResources=nil}
        context.modules=modules;context.scripts=scripts;context.overlayState=layers
        try context.verify(assets:next.assets);next.productData=context
        metadata=next;providedAssets=assets;invalidateValidation()
        record("native module/script group/source/options/layers published together; fresh preview/check required")
    }
    package func installOverlayState(_ state:NativeEditableOverlayState) throws {
        guard !loading,!saving,metadata != nil else{throw NativeUIFailure.busy}
        try state.verify()
        var context=metadata!.productData ?? .init();context.overlayState=state;metadata!.productData=context
        if let resources=context.overlayResources,try resources.definitionsDigest != state.definitionsDigest {metadata!.productData?.overlayResources=nil}
        invalidateValidation();record("explicit native layers changed; source bytes retained; preview/check require a fresh basis")
    }
    /// In-memory native forms share the full catalog/session. No second store is
    /// created, and this draft cannot save or apply the original document.
    package func loadOverlayValue(from original:NativeEditorController,bytes:Data,resources:NativeOverlayResourceAuthorization?=nil) async throws {
        guard snapshot==nil,let basis=original.snapshot,let metadata=original.metadata else{throw NativeUIFailure.noDocument}
        let actor=NativeDocumentSession(source:.init(bytes),documentID:basis.revision.documentID)
        let next=await actor.snapshot()
        guard case .syntaxValid=next.state else{throw NativeUIFailure.catalog("原生值表單尚不能解析")}
        session=actor;snapshot=next;self.metadata=metadata;providedAssets=original.providedAssets
        overlayResourceEditing=next.source.digest != basis.source.digest
        if overlayResourceEditing,var context=self.metadata?.productData {
            // Never retain an original snapshot ID for a changed effective
            // lexeme. Original refs/blobs stay in the original controller.
            context.assetReferences=context.assetReferences.filter{reference in
                guard case .unique(let ref)=next.resolve(reference.pointer),case .string(let value)=try? next.value(ref) else{return false}
                return value.rawToken==reference.originalLexeme
            }
            context.coreOutputs=context.coreOutputs?.filter{grant in
                guard case .unique(let ref)=next.resolve(grant.pointer),case .string(let value)=try? next.value(ref) else{return false}
                return value.rawToken==grant.originalLexeme
            }
            if let resources {
                guard resources.originalSourceDigest==basis.source.digest.hex,resources.effectiveDigest==next.source.digest.hex,
                      try resources.definitionsDigest==original.editableOverlayState.definitionsDigest,
                      resources.workDirectorySelection.path==metadata.workDirectory else{throw NativeUIFailure.stale}
                for reference in resources.assetReferences {context.assetReferences.removeAll{$0.pointer==reference.pointer};context.assetReferences.append(reference)}
                var outputs=context.coreOutputs ?? []
                for output in resources.coreOutputs {outputs.removeAll{$0.pointer==output.pointer};outputs.append(output)}
                context.coreOutputs=outputs;context.workDirectorySelection=resources.workDirectorySelection
            }
            self.metadata?.productData=context
        }
        dataWorkDirectorySelection=original.dataWorkDirectorySelection
        selectedID=next.document.map{$0.nodes[$0.rootIndex].id}
        record("native overlay value forms prepared in memory; no document store or apply")
    }
    package func generateOverlay(pin:NativePinnedCoreVector,state:NativeEditableOverlayState?=nil,
                                 cancellation:NativeCancellation?=nil) async throws ->NativeEffectiveCandidate {
        guard let session,let snapshot,let metadata,pendingPreview==nil,!hasUnpreviewedInputs else{throw NativeUIFailure.noDocument}
        return try await generateOverlayBody(session:session,snapshot:snapshot,metadata:metadata,pin:pin,state:state ?? editableOverlayState,cancellation:cancellation)
    }
    // Read-only generation for adopted module static content. A UI preview/input
    // does not change the committed session snapshot; the caller additionally
    // pins its editor/epoch/basis before and after this await.
    package func generateCommittedModuleOverlay(pin:NativePinnedCoreVector,state:NativeEditableOverlayState,
                                               cancellation:NativeCancellation?=nil) async throws ->NativeEffectiveCandidate {
        guard !loading,!saving,let session,let snapshot,let metadata else{throw NativeUIFailure.noDocument}
        return try await generateOverlayBody(session:session,snapshot:snapshot,metadata:metadata,pin:pin,state:state,cancellation:cancellation)
    }
    package func reconciledRecordedCoreMetadata(
        _ source:NativeMetadataDraft,
        for pin:NativePinnedCoreVector?=nil
    )->NativeMetadataDraft {
        guard source.core.verification=="recordedUnverified",
              source.core.commit==nil,
              source.core.binaryDigest==nil,
              source.core.buildIdentity==nil,
              source.core.tag != nil || source.core.schemaIdentity != nil || source.core.adapterIdentity != nil,
              !activeCoreTag.isEmpty,!activeSchemaSHA.isEmpty,!activeAdapterIdentity.isEmpty else {
            return source
        }
        if let pin {
            guard pin.tag==activeCoreTag,
                  pin.schemaDigest==activeSchemaSHA,
                  pin.adapterVersion==activeAdapterIdentity else {
                return source
            }
        }
        var updated=source
        if updated.core.tag != nil {updated.core.tag=activeCoreTag}
        if updated.core.schemaIdentity != nil {updated.core.schemaIdentity=activeSchemaSHA}
        if updated.core.adapterIdentity != nil {updated.core.adapterIdentity=activeAdapterIdentity}
        return updated
    }
    private func generateOverlayBody(session:NativeDocumentSession,snapshot:NativeDocumentSnapshot,metadata:NativeMetadataDraft,
                                     pin:NativePinnedCoreVector,state:NativeEditableOverlayState,cancellation:NativeCancellation?) async throws ->NativeEffectiveCandidate {
        try state.verify()
        let layers=try state.layers.map{try $0.materialize()}
        let effectiveMetadata=reconciledRecordedCoreMetadata(metadata,for:pin)
        let selection=try NativeWorkDirectorySelection(explicitURL:URL(fileURLWithPath:effectiveMetadata.workDirectory))
        let vector=try NativeOverlayEngine.vector(snapshot:snapshot,metadata:effectiveMetadata,pin:pin,workDirectory:selection,
            assets:effectiveMetadata.productData?.assetReferences ?? [],layers:layers)
        let source=try NativeSourceSnapshot(productBytes:snapshot.source.bytes,
            originPath:effectiveMetadata.sourceRecords.first?.origin ?? "native working document",role:"nativeConfiguration",id:effectiveMetadata.documentID)
        let moduleSources=try (effectiveMetadata.productData?.sources ?? []).filter{$0.role=="moduleSource" || $0.role=="moduleScriptSource" || $0.role=="nativeSubscriptionSource"}.map{record ->NativeSourceSnapshot in
            guard let asset=providedAssets.first(where:{$0.id==record.snapshotID}) else{throw NativeUIFailure.stale}
            return try .init(productBytes:asset.bytes,originPath:record.origin,role:record.role,id:record.snapshotID)
        }
        return try await NativeOverlayEngine.generate(session:session,sourceArchive:source,provenanceArchives:moduleSources,metadata:effectiveMetadata,pin:pin,
            workDirectory:selection,assets:effectiveMetadata.productData?.assetReferences ?? [],layers:layers,expected:vector,cancellation:cancellation)
    }
    package func adoptOverlayResources(from effective:NativeEditorController,definitionsDigest:String,compositionDigest:String) throws {
        guard !loading,!saving,let snapshot,let next=effective.snapshot,let other=effective.metadata,
              next.revision.documentID==snapshot.revision.documentID,other.workDirectory==metadata?.workDirectory,
              let selection=other.productData?.workDirectorySelection else{throw NativeUIFailure.stale}
        let authorization=NativeOverlayResourceAuthorization(originalSourceDigest:snapshot.source.digest.hex,definitionsDigest:definitionsDigest,
            effectiveDigest:next.source.digest.hex,compositionDigest:compositionDigest,workDirectorySelection:selection,
            assetReferences:other.productData?.assetReferences ?? [],coreOutputs:other.productData?.coreOutputs ?? [])
        // New resource snapshots reuse existing assets/history/portable storage.
        for asset in effective.providedAssets where !providedAssets.contains(where:{$0.id==asset.id}) {
            providedAssets.append(asset)
            guard let basis=other.assets.first(where:{$0.id==asset.id}) else{throw NativeUIFailure.stale}
            metadata!.assets.append(basis)
        }
        try authorization.verify(assets:metadata!.assets)
        var context=metadata!.productData ?? .init();context.overlayResources=authorization
        context.overlayState?.confirmation=nil;metadata!.productData=context
        invalidateValidation();record("explicit effective resources retained separately; original refs unchanged; new overlay preview/confirmation required")
    }
    package var title: String { metadata?.displayName ?? "原生設定" }
    package var draftStatus: String {
        guard let s = snapshot else { return "尚未載入文件" }
        if pendingPreview != nil{return "變更待確認 · 尚未寫入草稿"}
        if hasUnpreviewedInputs{return "表單輸入待預覽 · \(formInputs.count+operationInputs.count) 個欄位／操作"}
        switch s.state {
        case .syntaxValid:
            return s.source.digest == s.savedSource.digest && s.revision.savedRevision > 0 ? "已儲存 · 核心未驗證" : "草稿 · 語法有效，核心未驗證"
        case .structuredIncomplete(let keys): return "未完整草稿 · \(keys.count) 個目前必填缺漏"
        case .rawInvalid: return "來源語法錯誤 · 原文保留"
        case .resourceUnavailable: return "資源不足 · 原文保留"
        case .cancelled: return "已取消解析 · 原文保留"
        }
    }
    package var savedStatus: String {
        guard let r = receipt else {
            if let v = storeView, v.committed != nil { return (v.workSyncKnown ? "工作副本同步已回讀" : "內部版本存在 · 工作副本未確認同步") }
            return "尚未儲存"
        }
        let internalState: String
        switch r.receipt.internalCommit.state {
        case .committed, .unchanged: internalState="內部版本已保存"
        case .notCommitted: internalState="內部版本未保存"
        }
        let workState: String
        switch r.receipt.workCopySync.state {
        case .synchronized, .unchanged: workState="工作副本已同步"
        case .pending: workState="工作副本待同步"
        case .conflict: workState="工作副本有衝突"
        }
        return internalState+" · "+workState+(hasUnpreviewedInputs ? " · 目前表單尚未保存":"")
    }
    package func diagnosticDescription(_ diagnostic: NativeDiagnostic) -> (message: String,line: Int,column: Int) {
        let prefix=Array((snapshot?.source.bytes ?? Data()).prefix(diagnostic.span.lower))
        let line=prefix.filter{$0==10}.count+1
        let tail=prefix.lastIndex(of:10).map{Array(prefix[($0+1)...])} ?? prefix
        let column=String(decoding:tail,as:UTF8.self).unicodeScalars.count+1
        let message: String
        switch diagnostic.code {
        case "expectedValue":message="這裡缺少值。請補上文字、數字、布林、null、物件或陣列。"
        case "expectedObjectKey":message="這裡需要以雙引號括住的欄位名稱。"
        case "expectedColon":message="欄位名稱後需要冒號。"
        case "expectedObjectComma", "expectedArrayComma":message="相鄰欄位或元素之間需要逗號。"
        case "duplicateKey":message="這個欄位名稱重複；編輯時請選擇對應的出現位置。"
        case "resourceUnavailable":message="目前資源不足以解析，原文已保留。"
        case "cancelled":message="解析已取消，原文已保留。"
        default:message="這裡的語法無法解析。請檢查引號、分隔符號及值的格式。"
        }
        return(message,line,column)
    }
    package var runtimeStatus: String { "核心未啟動 · check／套用未驗證" }
    package func record(_ command: String) { activity.append(command); onInteraction?(command) }
    package func report(_ failure: Error) { error = String(describing: failure); record("error: \(failure)") }
    private func publish(_ incoming: NativeDocumentSnapshot,owner: UInt64) throws {
        guard owner==documentEpoch else{throw NativeUIFailure.stale}
        if let current=snapshot {
            guard current.revision.documentID==incoming.revision.documentID,
                current.revision.draftGeneration<=incoming.revision.draftGeneration,
                current.revision.identityGeneration<=incoming.revision.identityGeneration,
                current.revision.savedRevision<=incoming.revision.savedRevision else{throw NativeUIFailure.stale}
        }
        if let current=snapshot,current.revision.draftGeneration != incoming.revision.draftGeneration {
            metadata?.productData?.overlayState?.confirmation=nil;metadata?.productData?.overlayResources=nil
        }
        snapshot=incoming
        reconcileInputs()
    }
    package func clearError() { error = nil }
    package func input(_ ref: NativeNodeReference) -> NativeFormInput {
        guard ref.documentID==snapshot?.revision.documentID else{return .init(nodeID:ref.entryOrElementID,kind:.string,text:"",stringToken:false)}
        if let existing=formInputs[ref.entryOrElementID]{return existing}
        let live=snapshot.flatMap{s in s.document.flatMap{d in d.nodes.firstIndex(where:{$0.id==ref.entryOrElementID}).flatMap{try? d.reference(at:$0,documentID:s.revision.documentID,generation:s.revision.draftGeneration)}}}
        let value=live.flatMap{try? snapshot?.value($0)}
        let kind=NativeFieldKind(rawValue:value?.kind.rawValue ?? "string") ?? .string
        var text=value.map{summary($0)} ?? "";var token=false
        if case .string(let v)=value,v.scalarValue==nil{token=true;text=String(decoding:v.rawToken,as:UTF8.self)}
        return .init(nodeID:ref.entryOrElementID,kind:kind,text:text,stringToken:token)
    }
    package func stageInput(_ ref: NativeNodeReference,text: String? = nil,kind: NativeFieldKind? = nil,stringToken: Bool? = nil) {
        guard !loading else{report(NativeUIFailure.busy);return}
        guard ref.documentID==snapshot?.revision.documentID,snapshot?.document?.nodes.contains(where:{$0.id==ref.entryOrElementID})==true else{report(NativeUIFailure.stale);return}
        var next=input(ref)
        if let text{next.text=text}
        if let kind{next.kind=kind}
        if let stringToken,stringToken != next.stringToken {
            if stringToken{next.text=String(decoding:(try? JSONEncoder().encode(next.text)) ?? Data(),as:UTF8.self)}
            else {
                let parsed=NativeDocumentParser.parse(.init(Data(next.text.utf8)))
                if let d=parsed.document,let r=try? d.reference(at:d.rootIndex,documentID:UUID.zero,generation:0),case .string(let v)=try? d.value(r,documentID:UUID.zero,generation:0),let scalar=v.scalarValue{next.text=scalar}
                else{report(NativeUIFailure.catalog("Unicode token cannot be represented as plain scalar text"));return}
            }
            next.stringToken=stringToken
        }
        formInputs[ref.entryOrElementID]=next;reconcileInputs();record("stage input node \(ref.entryOrElementID)")
    }
    private func reconcileInputs() {
        guard let s=snapshot,let d=s.document else{return}
        for (id,input) in formInputs {
            guard let i=d.nodes.firstIndex(where:{$0.id==id}),let ref=try? d.reference(at:i,documentID:s.revision.documentID,generation:s.revision.draftGeneration),let value=try? s.value(ref) else{continue}
            let wanted:Data?
            if input.kind == .string,input.stringToken{wanted=Data(input.text.utf8)}else{wanted=try? input.kind.token(input.text)}
            if let wanted,let original=try? s.source.data(in:d.nodes[i].span),wanted==original{formInputs.removeValue(forKey:id)}
            else if !input.stringToken,value.kind.rawValue==input.kind.rawValue,Data(summary(value).utf8)==Data(input.text.utf8){formInputs.removeValue(forKey:id)}
        }
    }
    package var hasUnpreviewedInputs: Bool {!formInputs.isEmpty || !operationInputs.isEmpty}
    /// Product file transitions use this read-only state; Preview commands keep
    /// their existing semantics. A historical save receipt alone is insufficient.
    package var hasUnsavedWorkspaceState: Bool {
        guard let snapshot else{return false}
        if hasUnpreviewedInputs || pendingPreview != nil{return true}
        if snapshot.revision.savedRevision==0 || snapshot.source.digest != snapshot.savedSource.digest{return true}
        if storeView?.workSyncKnown != true{return true}
        if let receipt,!receipt.currentlyComplete{return true}
        guard let metadata,let saved=storeView?.committed?.metadata.draft else{return true}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return (try? encoder.encode(metadata)) != (try? encoder.encode(saved))
    }
    package var workspaceWorkSyncKnown: Bool {storeView?.workSyncKnown == true}
    package var canAutoBackfillDefaultFindProcessAfterReopen: Bool {
        guard let snapshot else { return false }
        return !hasUnpreviewedInputs && pendingPreview == nil
            && snapshot.revision.savedRevision > 0
            && snapshot.source.digest == snapshot.savedSource.digest
    }
    package var canAutoSaveBackfillAfterReopen: Bool {
        guard canAutoBackfillDefaultFindProcessAfterReopen, let view = storeView else { return false }
        if !hasUnsavedWorkspaceState { return true }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let metadataMatchesSaved = metadata != nil && view.committed?.metadata.draft != nil
            && ((try? encoder.encode(metadata)) == (try? encoder.encode(view.committed?.metadata.draft)))
        return view.workIssue == nil
            && view.work?.digest == snapshot?.savedSource.digest
            && metadataMatchesSaved
    }
    package func setWorkspaceDisplayName(_ name:String){
        guard !loading,!saving,pendingPreview==nil else{report(NativeUIFailure.busy);return}
        guard metadata != nil,Data((metadata?.displayName ?? "").utf8) != Data(name.utf8) else{return}
        metadata?.displayName=name
        record("workspace display name edited; source bytes unchanged")
    }
    package func addKey(parent: NativeNodeReference) -> String {
        if (try? snapshot?.value(parent).kind) == .array{return ""}
        return String(decoding:selectedAddKeys[parent.entryOrElementID] ?? Data(),as:UTF8.self)
    }
    package func selectAddKey(parent: NativeNodeReference,key: String) {
        guard !loading else{report(NativeUIFailure.busy);return}
        guard parent.documentID==snapshot?.revision.documentID,(try? snapshot?.value(parent)) != nil else{report(NativeUIFailure.stale);return}
        selectedAddKeys[parent.entryOrElementID]=Data(key.utf8)
        if let id=try? addInputID(parent:parent,key:key){stageOperationInput(id)}
    }
    package func addInputID(parent: NativeNodeReference,key: String) throws -> NativeOperationInputID {
        guard let s=snapshot else{throw NativeUIFailure.noDocument}
        let context=try s.value(parent).kind == .array ? "":key
        return .init(documentID:s.revision.documentID,mode:"add",nodeID:parent.entryOrElementID,catalogID:"",context:Data(context.utf8))
    }
    package func operationInput(_ id: NativeOperationInputID,defaultKind: NativeFieldKind = .string) -> NativeOperationInput {
        operationInputs[id] ?? .init(kind:defaultKind,text:"",serial:0)
    }
    package func stageOperationInput(_ id: NativeOperationInputID,kind: NativeFieldKind? = nil,text: String? = nil,defaultKind: NativeFieldKind = .string) {
        guard !loading,id.documentID==snapshot?.revision.documentID else{report(NativeUIFailure.stale);return}
        var input=operationInput(id,defaultKind:defaultKind)
        if let kind{input.kind=kind};if let text{input.text=text}
        inputSerial &+= 1;input.serial=inputSerial;operationInputs[id]=input
        record("stage isolated operation input")
    }
    package func previewOperationInput(_ id: NativeOperationInputID,command: () async throws -> Void) async throws {
        guard !loading,id.documentID==snapshot?.revision.documentID else{throw NativeUIFailure.stale}
        guard pendingPreview==nil else{throw NativeUIFailure.busy}
        let serial=operationInputs[id]?.serial;let epoch=documentEpoch
        try await command()
        guard epoch==documentEpoch else{throw NativeUIFailure.stale}
        if let preview=pendingPreview,let serial{pendingOperationInput=(preview.operationID,id,serial)}
        else if pendingPreview==nil,let serial,operationInputs[id]?.serial==serial{operationInputs.removeValue(forKey:id)}
    }
    /// Batch only scalar edits at an existing, already selected context. The
    /// existing document planner aggregates missing members while preserving
    /// all old members and without implying any type change.
    package func discardInputs(){formInputs=[:];operationInputs=[:];selectedAddKeys=[:];inputDiscardEpoch &+= 1;error=nil;record("discard unpreviewed form and operation inputs")}
    package func load(bytes: Data, name: String, sourceOrigin: String, workspace: URL, workDirectory: URL,
                      budget: NativeResourceBudget = .init(), cancellation: NativeCancellation? = nil,
                      beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard !hasUnpreviewedInputs else{throw NativeUIFailure.catalog("尚有未預覽輸入，請先預覽並寫入草稿，或明確捨棄輸入後換文件。")}
        loadEpoch &+= 1; let epoch = loadEpoch; loading = true
        invalidateValidation()
        let originalRevision=snapshot?.revision;let originalPreviewEpoch=previewEpoch
        defer { if loadEpoch == epoch { loading = false } }
        let st = try NativeWorkspaceStore(root: workspace)
        let view = try await st.open(cancellation: cancellation)
        guard view.committed == nil else { throw NativeUIFailure.catalog("workspace already contains a document; use reopen") }
        let id = UUID(); let source = NativeByteSource(bytes)
        let newSession = NativeDocumentSession(source: source, documentID: id, budget: budget, cancellation: cancellation)
        let snap = await newSession.snapshot()
        if let beforePublish { await beforePublish() }
        guard epoch == loadEpoch,snapshot?.revision==originalRevision,previewEpoch==originalPreviewEpoch else { throw NativeUIFailure.stale }
        documentEpoch &+= 1
        session = newSession; store = st; storeView = view; snapshot = snap
        metadata = .init(documentID: id, displayName: name, workDirectory: workDirectory.path,
            sourceRecords: [.init(origin: sourceOrigin, recordedDigest: source.digest.hex)],
            core: .init(tag: activeCoreTag, schemaIdentity: activeSchemaSHA, adapterIdentity: activeAdapterIdentity))
        let originalID = UUID()
        providedAssets = [.init(id: originalID, bytes: bytes)]
        metadata?.assets = [.init(id: originalID, label: "原始來源", suppliedBytes: bytes)]
        metadata?.productData = .init(sources: [.init(order: 0, origin: sourceOrigin,
            workDirectory: workDirectory.path, snapshotID: originalID, bytes: bytes)])
        dataWorkDirectorySelection=nil;pendingHistoryRestore=nil;pendingAssetSnapshot=nil;dataHistory=[];dataHistoryTotal=0;dataHistoryPreview=nil;dataAssetPreview=nil
        receipt = nil; pendingPreview = nil; pendingOperationInput=nil; formInputs=[:]; operationInputs=[:]
        selectedAddKeys=[:]; workspaceRoot=workspace
        selectedID = snap.document.map { $0.nodes[$0.rootIndex].id }; error = nil
        record("load native source copy: \(bytes.count) bytes; sensitivity not inferred from a digest")
    }
    package func reopen(workspace: URL, cancellation: NativeCancellation? = nil) async throws {
        guard !hasUnpreviewedInputs else{throw NativeUIFailure.catalog("尚有未預覽輸入，請先預覽並寫入草稿，或明確捨棄輸入後重開。")}
        loadEpoch &+= 1; let epoch = loadEpoch;loading=true
        invalidateValidation()
        defer{if loadEpoch==epoch{loading=false}}
        let originalRevision=snapshot?.revision;let originalPreviewEpoch=previewEpoch
        let st = try NativeWorkspaceStore(root: workspace); let view = try await st.open(cancellation: cancellation)
        guard let committed = view.committed else { throw NativeUIFailure.noDocument }
        let draft = committed.metadata.draft
        let materialized = try await st.historicalVersion(committed.id, expectedBasis: view.basis, cancellation: cancellation)
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        let newSession = NativeDocumentSession(source: committed.source, documentID: draft.documentID,
            savedRevision: committed.revision, sidecarDigest: .hash(committed.metadataBytes),
            assetBaseDigest: .hash(try e.encode(draft.assets)), cancellation: cancellation)
        var snap = await newSession.snapshot()
        if draft.classification.kind == .structuredIncomplete, snap.document != nil {
            snap = try await newSession.reclassifyDraft(missingRequiredKeys: draft.classification.missingCodePoints.map { .init(codePoints: $0) },
                classificationID: draft.classification.classificationID ?? "restored", expected: snap.revision).snapshot
        }
        guard epoch == loadEpoch,snapshot?.revision==originalRevision,previewEpoch==originalPreviewEpoch else { throw NativeUIFailure.stale }
        documentEpoch &+= 1
        store = st; storeView = view; session = newSession; snapshot = snap; metadata = draft
        providedAssets=materialized.suppliedAssets
        dataWorkDirectorySelection=draft.productData?.workDirectorySelection.flatMap{try? NativeWorkDirectorySelection.retainedSelection($0)}
        pendingHistoryRestore=nil;pendingAssetSnapshot=nil;dataHistory=[];dataHistoryTotal=0;dataHistoryPreview=nil;dataAssetPreview=nil
        selectedID = snap.document.map { $0.nodes[$0.rootIndex].id }; pendingPreview = nil; receipt = nil; error = nil
        pendingOperationInput=nil;operationInputs=[:];selectedAddKeys=[:];workspaceRoot=workspace
        record("reopen committed revision \(committed.revision); work synchronization \(view.workSyncKnown)")
    }
    package func rootReference() throws -> NativeNodeReference {
        guard let s = snapshot, let d = s.document else { throw NativeUIFailure.noDocument }
        return try d.reference(at: d.rootIndex, documentID: s.revision.documentID, generation: s.revision.draftGeneration)
    }
    package func selectedReference() throws -> NativeNodeReference {
        guard let s = snapshot, let d = s.document, let id = selectedID,
              let i = d.nodes.firstIndex(where: { $0.id == id }) else { throw NativeUIFailure.noSelection }
        return try d.reference(at: i, documentID: s.revision.documentID, generation: s.revision.draftGeneration)
    }
    package func unique(_ path: String) throws -> NativeNodeReference {
        guard let s = snapshot else { throw NativeUIFailure.noDocument }
        switch s.resolve(path) { case .unique(let r):return r; case .ambiguousMembers:throw NativeUIFailure.ambiguous; default:throw NativeUIFailure.noSelection }
    }
    package func path(of ref: NativeNodeReference) -> String {
        guard let d = snapshot?.document, var i = d.nodes.firstIndex(where: { $0.id == ref.entryOrElementID }) else { return "" }
        var pieces: [String] = []
        while let parent = d.nodes[i].parentIndex {
            if let m = d.nodes[i].memberIndex {
                let key = d.members[m].key.scalarProjection ?? String(decoding: (try? d.source.data(in: d.tokens[d.members[m].keyTokenIndex].span)) ?? Data(), as: UTF8.self)
                pieces.append(key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1"))
            } else { pieces.append(String(d.nodes[parent].childIndices.firstIndex(of:i) ?? 0)) }
            i = parent
        }
        return pieces.isEmpty ? "" : "/" + pieces.reversed().joined(separator:"/")
    }
    package func rows(for ref: NativeNodeReference? = nil) -> [NativeFormRow] {
        guard let s = snapshot, let ref = ref ?? (try? selectedReference()), let value = try? s.value(ref) else { return [] }
        let parentPath = path(of: ref)
        func row(_ r: NativeNodeReference, key: String, duplicate: Bool) -> NativeFormRow {
            let p = (try? s.value(r)) ?? .null
            let sensitivity=classification(path:path(of:r),in:s.document)
            return .init(id:r.entryOrElementID,ref:r,key:key,path:path(of:r),kind:p.kind,summary:sensitivity.masked && ![.object,.array].contains(p.kind) ? "••••••••":summary(p),occurrence:r.occurrenceAtGeneration,duplicate:duplicate,masked:sensitivity.masked,sensitivity:sensitivity.label)
        }
        switch value {
        case .object(let members):
            return members.map { m in row(m.value,key:m.key.scalarProjection ?? "Unicode token",duplicate:members.filter{$0.key == m.key}.count > 1) }
        case .array(let elements):return elements.enumerated().map { row($0.element,key:"[\($0.offset)]",duplicate:false) }
        default: return [row(ref,key:parentPath.isEmpty ? "根值" : parentPath,duplicate:false)]
        }
    }
    package func summary(_ value: NativeValueProjection) -> String {
        switch value {
        case .object(let m): "\(m.count) 個欄位"
        case .array(let a): "\(a.count) 個元素"
        case .string(let s): s.scalarValue ?? String(decoding:s.rawToken,as:UTF8.self)
        case .number(let n): n.rawToken
        case .bool(let b): b ? "true" : "false"
        case .null: "null"
        }
    }
    package func parentSelection() {
        guard let d = snapshot?.document, let r = try? selectedReference(), let i=d.nodes.firstIndex(where:{$0.id==r.entryOrElementID}),let p=d.nodes[i].parentIndex else { return }
        selectedID=d.nodes[p].id; record("navigate parent")
    }
    package func prepare(_ edits: [NativeEdit], budget: NativeResourceBudget = .init(), cancellation: NativeCancellation? = nil,
                         beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard !loading else{throw NativeUIFailure.busy}
        guard let s = snapshot, let session else { throw NativeUIFailure.noDocument }
        previewEpoch &+= 1; let epoch = previewEpoch; let owner = documentEpoch
        pendingOperationInput=nil
        if let previous=pendingPreview { _ = try? await session.discardPreview(previous); pendingPreview=nil }
        let p=try await session.preview(edits:edits,expected:s.revision,budget:budget,cancellation:cancellation)
        if let beforePublish { await beforePublish() }
        guard epoch==previewEpoch,owner==documentEpoch,snapshot?.revision==s.revision else {
            _ = try? await session.discardPreview(p); throw NativeUIFailure.stale
        }
        pendingPreview=p; error=nil; record("preview \(p.patches.count) exact patches")
    }
    package func confirm(acknowledgements: Set<Int>) async throws {
        guard !loading else{throw NativeUIFailure.busy}
        guard let p=pendingPreview,let session else { throw NativeUIFailure.noDocument }
        let epoch=documentEpoch; let result=try await session.commit(p,acknowledgedEffects:acknowledgements)
        guard epoch==documentEpoch else { throw NativeUIFailure.stale }
        try publish(result.snapshot,owner:epoch)
        if let input=pendingOperationInput,input.operationID==p.operationID,operationInputs[input.id]?.serial==input.serial{operationInputs.removeValue(forKey:input.id)}
        pendingPreview=nil;pendingOperationInput=nil;previewEpoch &+= 1
        if selectedID == nil || !(snapshot?.document?.nodes.contains{$0.id==selectedID} ?? false) { selectedID=try rootReference().entryOrElementID }
        record("commit structured draft: \(result.receipt.afterSourceDigest.hex)")
    }
    package func discardPreview() async {
        guard !loading else{record("discard preview blocked during load");return}
        previewEpoch &+= 1
        let epoch=documentEpoch;let request=previewEpoch
        if let p=pendingPreview,let session { _ = try? await session.discardPreview(p) }
        guard epoch==documentEpoch,request==previewEpoch else{return}
        pendingPreview=nil;pendingOperationInput=nil;record("discard preview; unsubmitted input retained")
    }
    package func discardDraft(beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard !loading else{throw NativeUIFailure.busy}
        guard let s=snapshot,let session else { throw NativeUIFailure.noDocument }
        let epoch=documentEpoch;let originalFormInputs=formInputs;let originalOperations=operationInputs
        let result=try await session.replaceRawDraft(bytes:s.savedSource.bytes,expected:s.revision)
        if let beforePublish{await beforePublish()}
        guard epoch==documentEpoch else{throw NativeUIFailure.stale}
        for (id,input) in originalFormInputs where formInputs[id]==input{formInputs.removeValue(forKey:id)}
        for (id,input) in originalOperations where operationInputs[id]?.serial==input.serial{operationInputs.removeValue(forKey:id)}
        try publish(result.snapshot,owner:epoch);pendingPreview=nil;pendingOperationInput=nil;selectedID=try rootReference().entryOrElementID;record("discard draft to saved bytes; newer input retained")
    }
    package func replaceRawDraftText(_ bytes: Data, beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard !loading, !saving else { throw NativeUIFailure.busy }
        if pendingPreview != nil {
            await discardPreview()
        }
        guard let s = snapshot, let session else { throw NativeUIFailure.noDocument }
        let epoch = documentEpoch
        let result = try await session.replaceRawDraft(bytes: bytes, expected: s.revision)
        if let beforePublish { await beforePublish() }
        guard epoch == documentEpoch else { throw NativeUIFailure.stale }
        formInputs.removeAll()
        operationInputs.removeAll()
        selectedAddKeys.removeAll()
        pendingOperationInput = nil
        try publish(result.snapshot, owner: epoch)
        selectedID = try? rootReference().entryOrElementID
        invalidateValidation()
        record("replace raw draft text: \(result.receipt.afterSourceDigest.hex)")
    }
    package func set(_ ref: NativeNodeReference, kind: NativeFieldKind, text: String) async throws { try await prepare([.replaceValue(ref,token:try kind.token(text))]) }
    package func add(_ parent: NativeNodeReference, key: String, kind: NativeFieldKind, text: String = "", allowDuplicate: Bool = false) async throws {
        guard let s=snapshot else { throw NativeUIFailure.noDocument }
        let token=try kind.token(text)
        switch try s.value(parent) {
        case .object:try await prepare([.insertMember(parent:parent,member:.init(keyToken:try JSONEncoder().encode(key),valueToken:token),beforeMemberID:nil,allowDuplicate:allowDuplicate)])
        case .array:try await prepare([.insertElement(parent:parent,token:token,beforeIndex:nil)])
        default:throw NativeDocumentFailure.wrongKind
        }
    }
    package func remove(_ ref: NativeNodeReference) async throws {
        guard let d=snapshot?.document,let i=d.nodes.firstIndex(where:{$0.id==ref.entryOrElementID}),let p=d.nodes[i].parentIndex else { throw NativeUIFailure.noSelection }
        try await prepare([d.nodes[p].kind == .array ? .removeElement(ref) : .removeMember(ref)])
    }
    package func rename(_ ref: NativeNodeReference, key: String) async throws { try await prepare([.renameMember(ref,keyToken:try JSONEncoder().encode(key))]) }
    package func move(_ ref: NativeNodeReference, direction: Int) async throws {
        guard let s=snapshot,let d=s.document,let i=d.nodes.firstIndex(where:{$0.id==ref.entryOrElementID}),let p=d.nodes[i].parentIndex else { throw NativeUIFailure.noSelection }
        let parent=try d.reference(at:p,documentID:s.revision.documentID,generation:s.revision.draftGeneration)
        switch try s.value(parent) {
        case .array(let elements):
            guard let index=elements.firstIndex(of:ref),elements.indices.contains(index+direction) else { return }
            try await prepare([.moveElement(ref,toIndexAfterRemoval:index+direction)])
        case .object(let members):
            var ids=members.map{$0.value.entryOrElementID}; guard let idx=ids.firstIndex(of:ref.entryOrElementID),ids.indices.contains(idx+direction) else{return}
            ids.swapAt(idx,idx+direction); try await prepare([.reorderMembers(parent:parent,memberIDs:ids)])
        default:throw NativeDocumentFailure.wrongKind
        }
    }
    package var diffRows: [NativeDiffRow] {
        guard let p=pendingPreview,let s=snapshot else{return[]}
        let candidate=NativeDocumentParser.parse(p.candidateSource).document
        return p.patches.enumerated().map { i,patch in
            let delta=p.patches.filter{$0.oldSpan.upper<=patch.oldSpan.lower && $0.oldSpan != patch.oldSpan}.reduce(0){$0+$1.replacement.count-$1.oldSpan.count}
            let span=try? NativeByteSpan(patch.oldSpan.lower+delta,patch.oldSpan.lower+delta+patch.replacement.count)
            return .init(id:i,offset:"UTF-8 \(patch.oldSpan.lower)..<\(patch.oldSpan.upper)",
                before:displayBytes(s.source,document:s.document,span:patch.oldSpan),
                after:span.map{displayBytes(p.candidateSource,document:candidate,span:$0)} ?? "[無法映射預覽；內容不輸出]")
        }
    }
    package func save(cancellation: NativeCancellation? = nil,hooks: NativeStoreHooks? = nil,
                      beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard !saving,!loading else{throw NativeUIFailure.busy}
        guard !hasUnpreviewedInputs else{throw NativeUIFailure.catalog("尚有未預覽輸入，請先預覽並寫入草稿，或明確捨棄輸入後保存。")}
        guard let s=snapshot,let store,let view=storeView,var m=metadata,let session else{throw NativeUIFailure.noDocument}
        guard pendingPreview==nil else{throw NativeUIFailure.catalog("confirm or discard preview before save")}
        let epoch=documentEpoch;saving=true;defer{saving=false}
        switch s.state {
        case .syntaxValid:m.classification = .init()
        case .structuredIncomplete(let k):m.classification = .init(.structuredIncomplete,classificationID:"native-ui-schema-presence",missingCodePoints:k.map(\.codePoints))
        case .rawInvalid:m.classification = .init(.rawInvalid)
        case .resourceUnavailable:m.classification = .init(.resourceUnavailable)
        case .cancelled:m.classification = .init(.cancelled)
        }
        m=reconciledRecordedCoreMetadata(m)
        let assets=providedAssets
        let r=try await store.save(.init(basis:view.basis,source:s.source,metadata:m,suppliedAssets:assets,allowInvalidOrIncomplete:true),cancellation:cancellation,hooks:hooks)
        if let beforePublish{await beforePublish()}
        guard epoch==documentEpoch else{throw NativeUIFailure.stale}
        receipt=r;storeView=r.currentView
        if r.currentlyComplete {let incoming=try await session.acknowledgeSave(r);try publish(incoming,owner:epoch)}
        // Acknowledgement advances the saved basis and retains a later draft.
        metadata=m; record("save \(r.receipt.status.rawValue); saved is not applied")
    }
    package var dataSavedVersionID: UUID? { storeView?.committed?.id }
    package var dataSavedRevision: UInt64? { storeView?.committed?.revision }
    package var dataSuppliedAssetDigests: [String:String] { Dictionary(uniqueKeysWithValues: providedAssets.map{($0.id.uuidString,NativeDigest.hash($0.bytes).hex)}) }
    private func dataMetadataDigest() throws -> NativeDigest {
        guard let metadata else{throw NativeUIFailure.noDocument}
        let e=JSONEncoder();e.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return .hash(try e.encode(metadata))
    }
    package func refreshDataHistory(all: Bool = false) async throws {
        guard let store else{throw NativeUIFailure.noDocument}
        let epoch=documentEpoch
        let window=try await store.history(limit:all ? nil:NativeHistoryWindow.defaultCount)
        guard documentEpoch==epoch else{throw NativeUIFailure.stale}
        dataHistory=window.versions.map{.init(id:$0.revision.id,revision:$0.revision.revision,
            sourceDigest:$0.revision.source.digest.hex,bytes:$0.revision.source.count,
            assets:$0.revision.metadata.draft.assets.count,displayName:$0.revision.metadata.draft.displayName)}
        dataHistoryTotal=window.totalSuccessful
        record("native history verified; visible \(dataHistory.count), complete ancestors \(dataHistoryTotal)")
    }
    package func previewDataHistory(_ id: UUID) async throws {
        guard !loading,!saving,let snapshot,let store,let view=storeView else{throw NativeUIFailure.busy}
        let expected=snapshot.revision,metadataDigest=try dataMetadataDigest()
        let version=try await store.historicalVersion(id,expectedBasis:view.basis)
        guard self.snapshot?.revision==expected,try dataMetadataDigest()==metadataDigest else{throw NativeUIFailure.stale}
        pendingHistoryRestore = .init(version:version,expected:expected,metadataDigest:metadataDigest,basis:view.basis)
        dataHistoryPreview = .init(id:id,revision:version.revision.revision,sourceDigest:version.revision.source.digest.hex,
            bytes:version.revision.source.count,assets:version.suppliedAssets.count,
            nativeBytesChanged:version.revision.source.bytes != snapshot.source.bytes,
            sidecarChanged:version.revision.metadata.draft != metadata)
        record("preview historical native/source/asset vector; no document mutation")
    }
    package func cancelDataHistoryPreview(){pendingHistoryRestore=nil;dataHistoryPreview=nil;record("history preview cancelled; current document retained")}
    package func restoreDataHistory() async throws {
        guard !loading,!saving,let pending=pendingHistoryRestore,let store,let root=workspaceRoot else{throw NativeUIFailure.busy}
        guard !hasUnsavedWorkspaceState else{throw NativeUIFailure.catalog("目前仍有未保存輸入、預覽或文件變更。請先保存或明確處理目前編輯，再還原歷史。")}
        guard snapshot?.revision==pending.expected,try dataMetadataDigest()==pending.metadataDigest,storeView?.basis==pending.basis else{throw NativeUIFailure.stale}
        saving=true;defer{saving=false}
        let selected=pending.version.revision
        let result=try await store.save(.init(basis:pending.basis,source:selected.source,metadata:selected.metadata.draft,
            suppliedAssets:pending.version.suppliedAssets,allowInvalidOrIncomplete:true))
        receipt=result;storeView=result.currentView
        guard result.currentlyComplete else{throw NativeUIFailure.catalog("歷史來源已保留，但新版本與工作副本同步尚未完成。")}
        try await reopen(workspace:root)
        try await refreshDataHistory()
        record("history restored through normal new commit; original versions and full ancestor chain retained")
    }
    package func selectDataWorkDirectory(_ url: URL) throws {
        guard !loading,!saving,pendingPreview==nil,!hasUnpreviewedInputs,metadata != nil else{throw NativeUIFailure.busy}
        let selection=try NativeWorkDirectorySelection(explicitURL:url)
        var context=metadata!.productData ?? .init()
        // Existing material snapshots remain immutable in old revisions. A new
        // relative basis must be explicitly previewed/read again, never reused.
        let changedIDs=Set(context.assetReferences.filter{ (try? JSONDecoder().decode(String.self,from:$0.originalLexeme).hasPrefix("/")) != true }.map(\.id))
        if metadata!.workDirectory != selection.record.path {
            context.assetReferences.removeAll{changedIDs.contains($0.id)}
            metadata!.assets.removeAll{changedIDs.contains($0.id)}
            providedAssets.removeAll{changedIDs.contains($0.id)}
            context.coreOutputs = nil
        }
        context.workDirectorySelection=selection.record
        metadata!.productData=context;metadata!.workDirectory=selection.record.path
        dataWorkDirectorySelection=selection;pendingAssetSnapshot=nil;dataAssetPreview=nil
        record("explicit native work directory selected; native relative lexemes retained")
    }
    package func previewDataAsset(pointer:String,role:NativeAssetRole,sensitivity:NativeAssetSensitivity,
                                  mutability:NativeAssetMutability,selectedURL:URL,allowsCrossBasis:Bool) throws {
        guard !loading,!saving,pendingPreview==nil,let snapshot else{throw NativeUIFailure.busy}
        let retained=metadata?.productData?.assetReferences.first{$0.pointer==pointer}
        let protected=NativeProductAssetSecurity.protectedRole(pointer)
        let reference=try NativeAssetReference(snapshot:snapshot,pointer:pointer,role:protected ?? role,sensitivity:protected==nil ? sensitivity:.protectedMaterial,
            mutability:mutability,id:overlayResourceEditing ? UUID():(retained?.id ?? UUID()))
        let capability=try NativeAssetReadCapability(reference:reference,explicitlyAllowedURL:selectedURL,
            allowsCrossBasis:allowsCrossBasis,nonSecretAttestation:sensitivity == .callerVerifiedNonSecret ? "explicit user public-material selection":"no public attestation")
        let preview=try NativeAssetResolver.preview(reference:reference,current:snapshot,workDirectory:dataWorkDirectorySelection,capability:capability)
        dataAssetPreview=preview.record
        dataAssetReadAttempts=preview.readAttempts
        pendingAssetSnapshot = .init(reference:reference,selection:dataWorkDirectorySelection,capability:capability,preview:preview,
            expected:snapshot.revision,metadataDigest:try dataMetadataDigest())
        record("native asset metadata preview: "+preview.record.state.rawValue+"; payload not read")
    }
    package func snapshotDataAsset(cancellation:NativeCancellation? = nil) throws {
        guard !loading,!saving,let pending=pendingAssetSnapshot,let snapshot,
              snapshot.revision==pending.expected,try dataMetadataDigest()==pending.metadataDigest else{throw NativeUIFailure.stale}
        let result=try NativeAssetResolver.snapshot(reference:pending.reference,current:snapshot,workDirectory:pending.selection,
            capability:pending.capability,expected:pending.preview,cancellation:cancellation)
        dataAssetPreview=result.record
        dataAssetReadAttempts=result.readAttempts
        guard let asset=result.suppliedAsset else{throw NativeUIFailure.catalog("資產尚未取得有效快照："+result.record.state.rawValue)}
        var context=metadata!.productData ?? .init()
        context.assetReferences.removeAll{$0.id==asset.id || $0.pointer==result.record.pointer};context.assetReferences.append(result.record)
        metadata!.productData=context
        metadata!.assets.removeAll{$0.id==asset.id};metadata!.assets.append(.init(id:asset.id,label:result.record.pointer,suppliedBytes:asset.bytes))
        providedAssets.removeAll{$0.id==asset.id};providedAssets.append(asset)
        pendingAssetSnapshot=nil
        record("native public asset exact snapshot retained; every save supplies its verified bytes")
    }
    package func pruneRuleSetAssetReferences(keepingPointers: Set<String>) {
        guard !loading, !saving, pendingPreview == nil,
              var context = metadata?.productData else { return }
        let staleIDs = Set(context.assetReferences.filter {
            $0.pointer.hasPrefix("/route/rule_set/") && !keepingPointers.contains($0.pointer)
        }.map(\.id))
        guard !staleIDs.isEmpty else { return }
        context.assetReferences.removeAll { staleIDs.contains($0.id) }
        metadata?.productData = context
        let activeIDs = Set(context.assetReferences.map(\.id))
            .union(Set(context.sources.map(\.snapshotID)))
        let orphanIDs = staleIDs.subtracting(activeIDs)
        if !orphanIDs.isEmpty {
            metadata?.assets.removeAll { orphanIDs.contains($0.id) }
            providedAssets.removeAll { orphanIDs.contains($0.id) }
        }
    }

    package func cancelDataAssetPreview(){pendingAssetSnapshot=nil;dataAssetPreview=nil;record("asset preview authorization invalidated; saved snapshots retained")}
    package func confirmDataOutput(pointer: String, kind: String, selectedURL: URL, allowsCrossBasis: Bool) throws {
        guard !loading, !saving, pendingPreview == nil, !hasUnpreviewedInputs, let snapshot, let selection = dataWorkDirectorySelection else { throw NativeUIFailure.busy }
        let reference = try NativeAssetReference(snapshot: snapshot, pointer: pointer, role: .logDestination, sensitivity: .unknown)
        let grant = try NativeCoreOutputAuthorization.confirm(documentID: snapshot.revision.documentID, pointer: pointer, lexeme: reference.originalLexeme, kind: kind,
            workDirectory: selection.record, selectedURL: selectedURL, allowsCrossBasis: allowsCrossBasis)
        var context = metadata!.productData ?? .init()
        var outputs = context.coreOutputs ?? []; outputs.removeAll { $0.pointer == pointer }; outputs.append(grant)
        context.coreOutputs = outputs; metadata!.productData = context
        record("explicit bounded core output confirmed; no output payload read")
    }
    package func installDataSources(_ inputs:[NativeProductSourceInput],transformation:NativeProductTransformation) throws {
        guard !loading,!saving,pendingPreview==nil,!hasUnpreviewedInputs,let snapshot,metadata != nil,!inputs.isEmpty,
              transformation.candidateDigest==snapshot.source.digest.hex else{throw NativeUIFailure.stale}
        var context=metadata!.productData ?? .init()
        let oldIDs=Set(context.sources.map(\.snapshotID))
        metadata!.assets.removeAll{oldIDs.contains($0.id)};providedAssets.removeAll{oldIDs.contains($0.id)}
        context.sources=[]
        for (order,input) in inputs.enumerated() {
            let id=UUID()
            context.sources.append(.init(order:order,origin:input.origin,workDirectory:input.workDirectory,role:input.role,snapshotID:id,bytes:input.bytes))
            metadata!.assets.append(.init(id:id,label:"原始來源 \(order+1)",suppliedBytes:input.bytes));providedAssets.append(.init(id:id,bytes:input.bytes))
        }
        context.transformation=transformation;metadata!.productData=context
        metadata!.sourceRecords=inputs.map{.init(origin:$0.origin,recordedDigest:NativeDigest.hash($0.bytes).hex)}
        record("original native sources retained in exact tool order; credentials possible; transformation identity annotated")
    }
    package func exportDataPortable() async throws -> NativePortableWorkspace {
        guard !loading,!saving,!hasUnsavedWorkspaceState,let store,let snapshot else{throw NativeUIFailure.catalog("請先完整保存目前來源與資產，再建立備份。")}
        let expected=snapshot.revision,metadataDigest=try dataMetadataDigest()
        guard try await store.open().basis==storeView?.basis else{throw NativeUIFailure.stale}
        let document=try await store.portableDocument()
        guard self.snapshot?.revision==expected,try dataMetadataDigest()==metadataDigest,document.versions.last?.id==storeView?.committed?.id else{throw NativeUIFailure.stale}
        guard try await store.open().basis==storeView?.basis else{throw NativeUIFailure.stale}
        return .init(document:document)
    }
    package func validateDataPortable(_ archive:NativePortableWorkspace) throws {
        guard archive.format==2 else{throw NativeUIFailure.catalog("原生備份格式版本不相符。")}
        try NativeWorkspaceStore.validatePortable(archive.document)
    }
    package func reconstructDataPortable(_ archive:NativePortableWorkspace,stagingRoot:URL,finalRoot:URL,
        cancellation:NativeCancellation? = nil,hooks:NativePortableRestoreHooks = .init()) async throws -> NativePortableReconstruction {
        try validateDataPortable(archive)
        return try await NativeWorkspaceStore.reconstructPortable(archive.document,stagingRoot:stagingRoot,finalRoot:finalRoot,cancellation:cancellation,hooks:hooks)
    }
    package func inputValue(_ ref: NativeNodeReference) -> String {
        guard let p=try? snapshot?.value(ref) else{return ""};return summary(p)
    }
    package func classification(path: String,in document: NativeParsedDocument?) -> (masked: Bool,label: String) {
        let key=path.split(separator:"/").last.map{String($0).replacingOccurrences(of:"~1",with:"/").replacingOccurrences(of:"~0",with:"~")}.map{$0.lowercased()} ?? ""
        if ["password","private_key","pre_shared_key","presharedkey","secret","token","auth_key","key"].contains(key) {
            return (true,"敏感名稱保守遮罩")
        }
        return (false,"一般欄位")
    }
    private func documentPath(_ index: Int,in d: NativeParsedDocument) -> String {
        var i=index;var pieces:[String]=[]
        while let p=d.nodes[i].parentIndex {
            if let m=d.nodes[i].memberIndex {
                let key=d.members[m].key.scalarProjection ?? "<Unicode-token>"
                pieces.append(key.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1"))
            }else{pieces.append(String(d.nodes[p].childIndices.firstIndex(of:i) ?? 0))}
            i=p
        }
        return pieces.isEmpty ? "":"/"+pieces.reversed().joined(separator:"/")
    }
    private func displayBytes(_ source: NativeByteSource,document: NativeParsedDocument?,span: NativeByteSpan) -> String {
        guard let d=document,span.upper<=source.count else{return "[內容未顯示；缺少有效 CST]"}
        let redactions=d.nodes.indices.filter{i in
            let n=d.nodes[i]
            return ![.object,.array].contains(n.kind) && n.span.lower<span.upper && n.span.upper>span.lower && classification(path:documentPath(i,in:d),in:d).masked
        }.map{d.nodes[$0].span}.sorted{$0.lower<$1.lower}
        var value=Data();var offset=span.lower
        for redaction in redactions {
            let lower=max(span.lower,redaction.lower);let upper=min(span.upper,redaction.upper)
            if lower>offset,let gap=try? source.data(in:NativeByteSpan(offset,lower)){value.append(gap)}
            value.append(Data("\"[已遮罩]\"".utf8));offset=max(offset,upper)
        }
        if offset<span.upper,let tail=try? source.data(in:NativeByteSpan(offset,span.upper)){value.append(tail)}
        return String(decoding:value,as:UTF8.self)
    }
    package func overlayDisplayToken(_ value:Data?,pointer:String,memberKeyToken:Data?=nil) ->String {
        guard let value else{return "未設定"}
        var path=pointer
        if let memberKeyToken,let key=try? JSONDecoder().decode(String.self,from:memberKeyToken) {
            path += "/"+key.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1")
        }
        // Use every matching catalog branch before parsing final effective bytes;
        // whole structures stay masked so intermediate child secrets never leak.
        if classification(path:path,in:nil).masked {return "敏感欄位值已遮罩"}
        if let first=value.first(where:{![9,10,13,32].contains($0)}),first==123 || first==91 {return "結構值已遮罩 · "+NativeDigest.hash(value).hex.prefix(16)}
        return String(decoding:value.prefix(240),as:UTF8.self)
    }
    package static let referenceRoots: [String:[String]] = [
        "outbound":["/outbounds","/endpoints"],"inbound":["/inbounds"],
        "dns_server":["/dns/servers"],"rule_set":["/route/rule_set"],
        "http_client":["/http_clients"],"certificate_provider":["/certificate_providers"],
        "network_namespace":["/network_namespaces"],"resolved_service":["/services"]]
    package func referenceTags(kind: String) -> [String] {
        guard let roots=Self.referenceRoots[kind] else{return[]}
        guard let snapshot else{return[]}
        var tags:[String]=[]
        for root in roots {
            guard let collection=try? unique(root),case .array(let items)=try? snapshot.value(collection) else{continue}
            for (index,item) in items.enumerated() {
                guard case .object(let members)=try? snapshot.value(item) else{continue}
                if kind=="resolved_service" {
                    let types=members.filter{$0.key == .init("type")}
                    guard types.count==1,case .string(let token)=try? snapshot.value(types[0].value),Data((token.scalarValue ?? "").utf8)==Data("resolved".utf8) else{continue}
                }
                if let tag=referenceDeclarationTag(members,index:index,kind:kind){tags.append(tag)}
            }
        }
        return tags
    }
    func referenceDeclarationTag(_ members:[NativeMemberProjection],index:Int,kind:String) -> String? {
        let implicit=["outbound","inbound","dns_server","certificate_provider","resolved_service"].contains(kind)
        let tags=members.filter{$0.key == .init("tag")}
        if tags.isEmpty{return implicit ? String(index):nil}
        guard tags.count==1,let snapshot,case .string(let token)=try? snapshot.value(tags[0].value),let tag=token.scalarValue else{return nil}
        if tag.isEmpty{return implicit ? String(index):nil}
        return tag
    }
    package func referenceChoices(kinds: [String]) -> [String] {
        var choices:[String]=[]
        for kind in kinds {
            let tags=referenceTags(kind:kind);let counts=Dictionary(grouping:tags,by:{Data($0.utf8)})
            for tag in tags where counts[Data(tag.utf8)]?.count==1 && !choices.contains(where:{Data($0.utf8)==Data(tag.utf8)}){choices.append(tag)}
        }
        return choices
    }
    package func referenceStatus(_ value: String,kinds: [String]) -> String {
        let unknown=kinds.filter{Self.referenceRoots[$0]==nil}
        if !unknown.isEmpty{return "未知引用種類："+unknown.joined(separator:", ")+"；可保留手動草稿。"}
        if value.isEmpty{return "未設定引用。此欄位使用 "+kinds.joined(separator:"／")+" 命名空間。"}
        for kind in kinds {let matches=referenceTags(kind:kind).filter{Data($0.utf8)==Data(value.utf8)}.count
            if matches>1{return "同一命名空間重複："+kind+" · "+value+"；無法唯一定位。"}
            if matches==1{return "已有 "+kind+" 引用："+value+"；核心可執行性未驗證。"}
        }
        let other=Self.referenceRoots.keys.sorted().filter{!kinds.contains($0) && referenceTags(kind:$0).contains(where:{Data($0.utf8)==Data(value.utf8)})}
        if !other.isEmpty{return "不適用的引用："+value+" 屬於 "+other.joined(separator:"／")+"，此欄位需要 "+kinds.joined(separator:"／")+"。"}
        return "引用目標缺失："+value+"；可保存草稿，仍需補上對應 "+kinds.joined(separator:"／")+"。"
    }
    package func referenceDiagnostics(concrete: String,kinds: [String]) -> [String] {
        guard let s=snapshot,let ref=try? unique(concrete),let value=try? s.value(ref) else{return[]}
        switch value {
        case .string(let token):return [referenceStatus(token.scalarValue ?? "",kinds:kinds)]
        case .array(let items):return items.compactMap{r in if case .string(let token)=try? s.value(r){return referenceStatus(token.scalarValue ?? "",kinds:kinds)};return "引用值不是文字；保留原草稿。"}
        default:return [] // object form is a separate accepted schema branch
        }
    }
    /// Produces a structured JSON value from the CST, iteratively, without
    /// comments or numeric conversion. Duplicate identity remains ordered.
    package func serializedNative(_ ref: NativeNodeReference) throws -> Data {
        guard let s=snapshot,let d=s.document else{throw NativeUIFailure.noDocument}
        _ = try s.value(ref)
        guard let index=d.nodes.firstIndex(where:{$0.id==ref.entryOrElementID}) else{throw NativeUIFailure.noSelection}
        enum Part {case node(Int),bytes(Data)}
        var work:[Part]=[.node(index)];var result=Data()
        while let part=work.popLast() {
            switch part {
            case .bytes(let bytes):result.append(bytes)
            case .node(let i):
                let node=d.nodes[i]
                if node.kind == .object {
                    result.append(123);work.append(.bytes(Data([125])))
                    for (offset,m) in node.memberIndices.enumerated().reversed(){
                        work.append(.node(d.members[m].valueNodeIndex));work.append(.bytes(Data([58])))
                        work.append(.bytes(try s.source.data(in:d.tokens[d.members[m].keyTokenIndex].span)))
                        if offset>0{work.append(.bytes(Data([44])))}
                    }
                } else if node.kind == .array {
                    result.append(91);work.append(.bytes(Data([93])))
                    for (offset,item) in node.childIndices.enumerated().reversed(){work.append(.node(item));if offset>0{work.append(.bytes(Data([44])))}}
                } else {result.append(try s.source.data(in:node.span))}
            }
        }
        return result
    }
    package func rawNodeBytes(_ ref: NativeNodeReference) throws -> Data {
        guard let s = snapshot, let d = s.document else { throw NativeUIFailure.noDocument }
        _ = try s.value(ref)
        guard let index = d.nodes.firstIndex(where: { $0.id == ref.entryOrElementID }) else {
            throw NativeUIFailure.noSelection
        }
        return try s.source.data(in: d.nodes[index].span)
    }
    package func nodeUTF8Span(pointer: String) -> NativeByteSpan? {
        guard let s = snapshot,
              let d = s.document,
              let ref = try? unique(pointer),
              let index = d.nodes.firstIndex(where: { $0.id == ref.entryOrElementID }) else {
            return nil
        }
        return d.nodes[index].span
    }
    package func setStringToken(_ ref: NativeNodeReference,token: String) async throws {
        let source=NativeByteSource(Data(token.utf8));let parsed=NativeDocumentParser.parse(source)
        guard let d=parsed.document,d.nodes[d.rootIndex].kind == .string,d.nodes[d.rootIndex].span.count==source.count else{throw NativeUIFailure.invalidToken}
        try await prepare([.replaceValue(ref,token:source.bytes)])
    }
}
private extension UUID {static let zero=UUID(uuidString:"00000000-0000-0000-0000-000000000000")!}
