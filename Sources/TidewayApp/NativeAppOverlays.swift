import AppKit
import Combine
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

struct NativeOverlayAssetItem: Identifiable {
    let id: String
    let role: NativeAssetRole
    let mutability: NativeAssetMutability
    let path: String
    let disposition: String
}

@MainActor
enum NativeOverlayAssetScanner {
    static func assets(for model: NativeEditorController) -> [NativeOverlayAssetItem] {
        guard let snapshot = model.snapshot else { return [] }
        do {
            return try NativeRuntimeResources.locations(snapshot.source.bytes).map { item in
                let protected = NativeProductAssetSecurity.protectedRole(item.pointer)
                let role: NativeAssetRole = protected ?? (
                    item.disposition == "publicDirectory" ? .publicDirectory :
                    (item.policyID.hasPrefix("ruleset-") || item.policyID == "native-remote-rule-set-url") ? .ruleSet :
                    ["shared-tls-certificates", "certificate-file", "openconnect-material-files", "openvpn-material-files"].contains(item.policyID) ? .publicCertificate :
                    ["cache-file", "service-ssm-cache"].contains(item.policyID) ? .cache :
                    item.policyID == "missing-log-output" ? .logDestination : .genericFile
                )
                let mutability: NativeAssetMutability = role == .cache ? .derivedCache :
                    item.locationRole == "remoteURL" ? .remoteMutable :
                    ["publicFile", "publicDirectory"].contains(item.disposition) ? .localSnapshot : .unknown
                return NativeOverlayAssetItem(id: item.pointer, role: role, mutability: mutability, path: item.nativePath, disposition: item.disposition)
            }
        } catch {
            return []
        }
    }
}

struct NativeOverlayRuntimeConfiguration {
    let bytes:Data
    let model:NativeEditorController
    let proof:NativeComposedConfigurationProof?
    let identity:String
}
@MainActor final class NativeAppOverlays:ObservableObject {
    unowned let workspace:NativeAppWorkspace
    @Published var selectedID:UUID?
    @Published var name="本地覆寫"
    @Published var newKind:NativeOverlayKind = .local
    @Published var patchAction:NativeOverlayAction = .replaceValue
    @Published var patchPointer="/inbounds/0/listen_port"
    @Published var payloadPointer="/inbounds/0/listen_port"
    @Published var memberKey=""
    @Published private(set) var valueEditor:NativeEditorController?
    @Published private(set) var editingPatchID:UUID?
    @Published private(set) var pending:NativeEffectiveCandidate?
    @Published private(set) var resourceEditor:NativeEditorController?
    @Published var resourcePointer=""
    @Published var resourcePath=""
    @Published var publicMaterialConfirmed=false
    @Published var crossBasisConfirmed=false
    private var resourceSelection:[String]?
    @Published private(set) var busy=false
    @Published private(set) var status="所有層關閉時，核心使用原始文件 bytes"
    @Published private(set) var failure:String?
    private var cache:NativeOverlayRuntimeConfiguration?
    private struct CandidateCache {
        let editorID:ObjectIdentifier
        let basis:String
        let manifestDigest:String
        let candidate:NativeEffectiveCandidate
        let resourceEditor:NativeEditorController?
        let overlayResources:NativeOverlayResourceAuthorization?
    }
    private var candidateCache:CandidateCache?
    private var validatedDependenciesBasis:String?
    private var pendingIdentity:String?
    private var epoch:UInt64=0
    private var cancellation:NativeCancellation?
    private var task:Task<Void,Never>?
    init(workspace:NativeAppWorkspace){self.workspace=workspace}
    func isScriptBrokerLayer(_ id:UUID)->Bool {state.layers.contains{$0.id==id && NativeAppScriptBroker.owns($0)}}
    private func managedOwnerMessage(_ id:UUID)->String {isScriptBrokerLayer(id) ? "此層由腳本連線策略設定產生，請回腳本頁更新或關閉；認證材料不在通用表單編輯":"此層由模組原文與參數產生，請使用模組入口修改與排序"}
    var state:NativeEditableOverlayState {workspace.editor.editableOverlayState}
    var selected:NativeEditableOverlayLayer? {state.layers.first{$0.id==selectedID} ?? state.layers.first}
    var hasUnsubmittedValue:Bool {valueEditor != nil || pending != nil || busy}
    var canUsePending:Bool {pending != nil && pendingIdentity == (try? identity(manifest:workspace.activeManifest))}
    var runningStatus:String {
        guard let worker=workspace.runtime.receipt?.worker else{return "核心執行狀態尚未回讀"}
        guard worker.alive else{return "核心已停止；層定義與保存內容保留"}
        guard let descriptor=workspace.runtime.lastEffectiveDescriptor,descriptor.coreDigest==worker.inputSHA256,
              descriptor.sourceDigest==workspace.editor.snapshot?.source.digest.hex,descriptor.revision.documentID==workspace.editor.snapshot?.revision.documentID else{return "核心正在使用先前提交的配置；目前文件須 fresh check／apply"}
        guard !workspace.hasUnsavedState,let revision=workspace.editor.snapshot?.revision,
              descriptor.revision.savedRevision==revision.savedRevision,descriptor.revision.draftGeneration==revision.draftGeneration,
              descriptor.revision.identityGeneration==revision.identityGeneration,descriptor.revision.sidecarDigest==revision.sidecarDigest.hex,
              descriptor.revision.assetBaseDigest==revision.assetBaseDigest.hex else{return "先前提交的配置仍在運行；目前草稿、層或資產尚未套用"}
        if !state.enabled,descriptor.representation=="original-jsonc" {return "核心正在使用精確原始文件；所有欄位層停用"}
        if let proof=descriptor.composedProof,let confirmation=state.confirmation,proof.confirmation==confirmation,
           confirmation.compositionDigest==workspace.activeManifest?.manifestDigest {return "核心正在使用這組已確認層的有效配置"}
        return "核心正在使用先前確認的層配置；目前定義或組合已改變"
    }
    func identity(manifest:NativeRuntimeManifest?) throws ->String {
        try baseIdentity(manifest:manifest)
    }
    func baseIdentity(manifest:NativeRuntimeManifest?) throws ->String {
        guard let snapshot=workspace.editor.snapshot,let metadata=workspace.editor.metadata else{throw NativeUIFailure.noDocument}
        let r=snapshot.revision
        let revision=NativeRuntimeRevision(documentID:r.documentID,savedRevision:r.savedRevision,draftGeneration:r.draftGeneration,
            identityGeneration:r.identityGeneration,sourceDigest:r.draftSourceDigest.hex,sidecarDigest:r.sidecarDigest.hex,assetBaseDigest:r.assetBaseDigest.hex)
        return NativeWire.digest(try NativeWire.canonical(Identity(revision:revision,metadata:metadata,
            manifest:manifest?.manifestDigest ?? "unavailable")))
    }
    private struct Identity:Codable {let revision:NativeRuntimeRevision;let metadata:NativeMetadataDraft;let manifest:String}
    private struct GenerationBasis:Codable {
        let documentID:UUID
        let sourceDigest:String
        let definitionsDigest:String
        let assetDigest:String
        let core:NativeCoreIdentityRecord
        let manifest:String
        let enabled:Bool
        let modulesBasis:String?
    }
    private var reconciledMetadataCore:NativeCoreIdentityRecord? {
        guard let metadata=workspace.editor.metadata else{return nil}
        return workspace.editor.reconciledRecordedCoreMetadata(metadata).core
    }
    private func generationBasis(manifest:NativeRuntimeManifest?) throws ->String {
        guard let snapshot=workspace.editor.snapshot,let metadata=workspace.editor.metadata else{throw NativeUIFailure.noDocument}
        return NativeWire.digest(try NativeWire.canonical(GenerationBasis(
            documentID:snapshot.revision.documentID,
            sourceDigest:snapshot.source.digest.hex,
            definitionsDigest:try state.definitionsDigest,
            assetDigest:try assetDigest(),
            core:workspace.editor.reconciledRecordedCoreMetadata(metadata).core,
            manifest:manifest?.manifestDigest ?? "unavailable",
            enabled:state.enabled,
            modulesBasis:workspace.modules.state.compositionBasis
        )))
    }
    func isConfirmedCurrent(manifest:NativeRuntimeManifest? = nil)->Bool {
        guard !hasUnsubmittedValue,
              !workspace.scriptBroker.hasUnsubmitted,
              !workspace.editor.hasUnpreviewedInputs,
              workspace.editor.pendingPreview == nil,
              let snapshot=workspace.editor.snapshot else {
            return false
        }
        guard state.enabled else { return true }
        guard let resolvedManifest = manifest ?? workspace.activeManifest,
              let confirmation = state.confirmation,
              (try? confirmation.verify()) != nil,
              confirmation.sourceDigest == snapshot.source.digest.hex,
              (try? confirmation.definitionsDigest == state.definitionsDigest) == true,
              confirmation.compositionDigest == resolvedManifest.manifestDigest,
              (try? confirmation.assetDigest == assetDigest()) == true else {
            return false
        }
        return true
    }
    func hasValidatedDependencies(manifest:NativeRuntimeManifest? = nil)->Bool {
        guard !workspace.modules.hasUnsubmitted,
              !workspace.scriptBroker.hasUnsubmitted,
              let basis = try? generationBasis(manifest: manifest ?? workspace.activeManifest) else {
            return false
        }
        return validatedDependenciesBasis == basis
    }
    func markDependenciesValidated(manifest:NativeRuntimeManifest? = nil) {
        validatedDependenciesBasis = try? generationBasis(manifest: manifest ?? workspace.activeManifest)
    }
    func validateDependenciesOnce(manifest:NativeRuntimeManifest? = nil) async throws {
        if hasValidatedDependencies(manifest: manifest) { return }
        try await workspace.modules.validateForRuntime()
        try await workspace.scriptBroker.validateForRuntime()
        markDependenciesValidated(manifest: manifest)
    }
    private static func isValidHex(_ value:String?,count:Int)->Bool {
        guard let value else{return false}
        let bytes=value.utf8
        return bytes.count==count && bytes.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }
    private func pin(_ manifest:NativeRuntimeManifest) throws ->NativePinnedCoreVector {
        let core=reconciledMetadataCore
        let commitCandidates:[String?]=[workspace.activeComposition?.upstreamCommit,manifest.coreBuild,core?.commit]
        let commit=commitCandidates.compactMap{$0}.first{Self.isValidHex($0,count:40)} ?? (manifest.coreVersion=="1.14.1" ? "1ac1a339cb1223e9c70eae14c44411c75033c02d":"af6e64c3b69e6132ebaee0e1a3d24e93903f6709")
        let schemaCandidates:[String?]=[manifest.schemaSHA256,core?.schemaIdentity,NativeEditorController.fixedSchemaSHA256]
        let schemaDigest=schemaCandidates.compactMap{$0}.first{Self.isValidHex($0,count:64)} ?? NativeEditorController.fixedSchemaSHA256
        let adapterVersion=(core?.adapterIdentity).flatMap{$0.isEmpty ? nil:$0} ?? workspace.editor.activeAdapterIdentity
        let buildIdentity = !manifest.coreBuild.isEmpty ? manifest.coreBuild : ((core?.buildIdentity).flatMap{$0.isEmpty ? nil:$0} ?? "sing-box-"+manifest.coreVersion)
        return try .init(tag:"v"+manifest.coreVersion,commit:commit,
            binaryDigest:manifest.coreSHA256,buildIdentity:buildIdentity,schemaDigest:schemaDigest,
            adapterVersion:adapterVersion,identityEvidenceDigest:manifest.manifestDigest)
    }
    private func assetDigest() throws ->String {
        guard let metadata=workspace.editor.metadata else{throw NativeUIFailure.noDocument}
        return NativeWire.digest(try NativeWire.canonical(Assets(assets:metadata.assets,context:metadata.productData,
            workDirectory:metadata.workDirectory)))
    }
    private struct Assets:Encodable {
        let assets:[NativeAssetBasis];let context:NativeProductDataContext?;let workDirectory:String
        func encode(to encoder:Encoder) throws {
            var c=encoder.container(keyedBy:Keys.self)
            try c.encode(assets,forKey:.assets);try c.encode(workDirectory,forKey:.workDirectory)
            var resource=context;resource?.overlayState=nil
            try c.encodeIfPresent(resource,forKey:.resources)
        }
        enum Keys:String,CodingKey {case assets,resources,workDirectory}
    }
    func invalidateDefaultOutputCarrier() {
        cache=nil
        candidateCache=nil
        validatedDependenciesBasis=nil
        workspace.runtime.invalidateOverlayCheck()
    }
    private func invalidate() {
        epoch &+= 1;cancellation?.cancel();pending=nil;pendingIdentity=nil;cache=nil;candidateCache=nil;validatedDependenciesBasis=nil;resourceEditor=nil;resourceSelection=nil
        workspace.runtime.invalidateOverlayCheck()
    }
    private func install(_ next:NativeEditableOverlayState) throws {
        invalidate();try workspace.editor.installOverlayState(next)
        status="層定義已更新；目前預覽、保存與核心執行狀態見頁首及下方"
    }
    func scriptBrokerCandidate(_ next:NativeEditableOverlayState)async throws->NativeEffectiveCandidate {
        guard let manifest=workspace.activeManifest else{throw NativeUIFailure.noDocument}
        return try await workspace.editor.generateOverlay(pin:pin(manifest),state:next)
    }
    func installScriptBrokerState(_ next:NativeEditableOverlayState,editor:NativeEditorController,identity expected:String)throws {
        guard !busy,valueEditor==nil,pending==nil,workspace.editor === editor,
              try identity(manifest:workspace.activeManifest)==expected else{throw NativeUIFailure.stale}
        try next.verify()
        guard state.layers.filter({!NativeAppScriptBroker.owns($0)})==next.layers.filter({!NativeAppScriptBroker.owns($0)}) else{throw NativeUIFailure.stale}
        try install(next)
    }
    func createLayer() throws {
        guard !busy else{throw NativeUIFailure.busy}
        var next=state;next.confirmation=nil
        let layer=NativeEditableOverlayLayer(name:name.isEmpty ? "原生欄位層":name,kind:newKind,
            sourceOrigin:"GUI "+newKind.rawValue)
        let stage = newKind == .local ? 0:(newKind == .module ? 1:2)
        let insertion=next.layers.firstIndex{($0.kind == .local ? 0:($0.kind == .module ? 1:2))>stage} ?? next.layers.count
        next.layers.insert(layer,at:insertion);try install(next);selectedID=layer.id
    }
    func editLayer(_ id:UUID,name:String?=nil,enabled:Bool?=nil) throws {
        guard !isScriptBrokerLayer(id) && !workspace.modules.owns(id) else{throw NativeProductFailure.message(managedOwnerMessage(id))}
        guard !busy,var next=Optional(state),let index=next.layers.firstIndex(where:{$0.id==id}) else{throw NativeUIFailure.busy}
        if let name {guard !name.isEmpty else{throw NativeUIFailure.catalog("層名稱不可為空")};next.layers[index].name=name}
        if let enabled {next.layers[index].enabled=enabled}
        next.confirmation=nil;try install(next)
    }
    func moveLayer(_ id:UUID,offset:Int) throws {
        var next=state;guard !busy,let i=next.layers.firstIndex(where:{$0.id==id}),next.layers.indices.contains(i+offset),next.layers[i].kind==next.layers[i+offset].kind else{throw NativeUIFailure.catalog("層只能在同類別內排序；本地、模組、運行擴充順序固定")}
        guard !isScriptBrokerLayer(id) && !workspace.modules.owns(id),!isScriptBrokerLayer(next.layers[i+offset].id) && !workspace.modules.owns(next.layers[i+offset].id) else{throw NativeProductFailure.message(managedOwnerMessage(workspace.modules.owns(id) ? id:next.layers[i+offset].id))}
        next.layers.swapAt(i,i+offset);next.confirmation=nil;try install(next)
    }
    func movePatch(_ id:UUID,offset:Int) throws {
        guard selected.map({!isScriptBrokerLayer($0.id) && !workspace.modules.owns($0.id)}) ?? true else{throw NativeProductFailure.message(managedOwnerMessage(selected!.id))}
        var next=state;guard !busy,let layer=selected,let i=next.layers.firstIndex(where:{$0.id==layer.id}),let p=next.layers[i].patches.firstIndex(where:{$0.id==id}),next.layers[i].patches.indices.contains(p+offset) else{throw NativeUIFailure.busy}
        next.layers[i].patches.swapAt(p,p+offset);next.confirmation=nil;try install(next)
    }
    func withdrawPatch(_ id:UUID) throws {
        guard selected.map({!isScriptBrokerLayer($0.id) && !workspace.modules.owns($0.id)}) ?? true else{throw NativeProductFailure.message(managedOwnerMessage(selected!.id))}
        var next=state;guard !busy,let layer=selected,let i=next.layers.firstIndex(where:{$0.id==layer.id}) else{throw NativeUIFailure.busy}
        next.layers[i].patches.removeAll{$0.id==id};next.confirmation=nil;try install(next)
    }
    func beginValue(editing id:UUID?=nil) async throws {
        guard selected.map({!isScriptBrokerLayer($0.id) && !workspace.modules.owns($0.id)}) ?? true else{throw NativeProductFailure.message(managedOwnerMessage(selected!.id))}
        guard valueEditor==nil else{throw NativeUIFailure.busy}
        guard let selected,let snapshot=workspace.editor.snapshot else{throw NativeUIFailure.busy}
        let originalEditor=workspace.editor,owner=epoch,original=try identity(manifest:workspace.activeManifest)
        var bytes=snapshot.source.bytes
        if id==nil,state.enabled,let manifest=workspace.activeManifest {
            bytes=try await workspace.editor.generateOverlay(pin:pin(manifest),state:state).source.bytes
        }
        if let id,let patch=selected.patches.first(where:{$0.id==id}) {
            patchAction=patch.action;patchPointer=patch.pointer;payloadPointer=patch.pointer
            if let key=patch.keyToken {memberKey=(try? JSONDecoder().decode(String.self,from:key)) ?? ""}
            if patch.action != .removeMember {
                guard let manifest=workspace.activeManifest else{throw NativeUIFailure.noDocument}
                var editing=state;editing.confirmation=nil
                let layerIndex=editing.layers.firstIndex{$0.id==selected.id}!,patchIndex=selected.patches.firstIndex{$0.id==id}!
                for i in editing.layers.indices where i>layerIndex {editing.layers[i].enabled=false}
                editing.layers[layerIndex].enabled=true;editing.layers[layerIndex].patches=Array(selected.patches.prefix(patchIndex+1))
                bytes=try await workspace.editor.generateOverlay(pin:pin(manifest),state:editing).source.bytes
                if patch.action == .upsertMember {payloadPointer += "/"+memberKey.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1")}
            }
        }
        let model=try await workspace.overlayValueEditor(bytes:bytes,from:originalEditor)
        guard owner==epoch,workspace.editor===originalEditor,try identity(manifest:workspace.activeManifest)==original else{throw NativeUIFailure.stale}
        if let id,let patch=selected.patches.first(where:{$0.id==id}),patch.action == .appendElement {
            let arrayRef = try model.unique(patch.pointer)
            let arrayCount: Int = {
                guard case .array(let items) = try? model.snapshot?.value(arrayRef) else { return 1 }
                return max(1, items.count)
            }()
            payloadPointer = patch.pointer + "/" + String(arrayCount - 1)
        }
        if let ref=try? model.unique(payloadPointer){model.selectedID=ref.entryOrElementID}
        editingPatchID=id;valueEditor=model;status="在完整原生結構表單編輯值；完成後保存明確 patch"
    }
    func captureValue() throws {
        guard selected.map({!isScriptBrokerLayer($0.id) && !workspace.modules.owns($0.id)}) ?? true else{throw NativeProductFailure.message(managedOwnerMessage(selected!.id))}
        guard let valueEditor,valueEditor.pendingPreview==nil,!valueEditor.hasUnpreviewedInputs,
              let selected,let index=state.layers.firstIndex(where:{$0.id==selected.id}) else{throw NativeUIFailure.catalog("請先確認原生表單值的預覽")}
        let payload=patchAction == .removeMember ? Data("null".utf8):try valueEditor.serializedNative(valueEditor.unique(payloadPointer))
        let key=patchAction == .upsertMember ? try JSONEncoder().encode(memberKey):nil
        let patch=NativeEditableOverlayPatch(id:editingPatchID ?? UUID(),action:patchAction,pointer:patchPointer,keyToken:key,payload:payload)
        var next=state;next.confirmation=nil
        if let editingPatchID,let p=next.layers[index].patches.firstIndex(where:{$0.id==editingPatchID}) {next.layers[index].patches[p]=patch}
        else {next.layers[index].patches.append(patch)}
        next.layers[index].impacts=Array(Set(next.layers[index].impacts+["原生路徑 "+patchPointer])).sorted()
        try install(next);self.valueEditor=nil;editingPatchID=nil
    }
    func cancelValue(){valueEditor=nil;editingPatchID=nil;status="未加入的值已撤回；原始文件與既有層保留"}
    func run(_ action:@escaping @MainActor () async throws ->Void) {
        guard !busy else{return};busy=true;failure=nil
        task=Task{defer{self.busy=false;self.task=nil};do{try await action()}catch{self.failure=NativeProductEnvironment.displayError(error)}}
    }
    func preview(validateDependencies:Bool = true) async throws {
        if validateDependencies {
            try await validateDependenciesOnce(manifest:workspace.activeManifest)
        } else {
            guard !workspace.modules.hasUnsubmitted,!workspace.scriptBroker.hasUnsubmitted else {
                throw NativeProductFailure.message("模組或連線策略仍有未完成變更")
            }
        }
        guard valueEditor==nil,!workspace.editor.hasUnpreviewedInputs,workspace.editor.pendingPreview==nil,
              let manifest=workspace.activeManifest else{throw NativeUIFailure.catalog("請先提交表單值，並選用相容核心")}
        epoch &+= 1;let owner=epoch,original=try identity(manifest:manifest),basis=try generationBasis(manifest:manifest),token=NativeCancellation();cancellation=token
        let editorID=ObjectIdentifier(workspace.editor)
        let result:NativeEffectiveCandidate
        let cachedHit:CandidateCache? = {
            guard let cached=candidateCache,cached.editorID==editorID,cached.basis==basis,cached.manifestDigest==manifest.manifestDigest else{return nil}
            return cached
        }()
        if let cachedHit {
            result=cachedHit.candidate
        } else {
            result=try await workspace.editor.generateOverlay(pin:pin(manifest),cancellation:token)
        }
        guard owner==epoch,!token.isCancelled,try identity(manifest:manifest)==original else{throw NativeUIFailure.stale}
        let needsResources=try NativeRuntimeResources.locations(result.source.bytes).contains{["publicFile","publicDirectory","logOutput","cacheOutput"].contains($0.disposition)}
        let currentOverlayResources=workspace.editor.metadata?.productData?.overlayResources
        let resource:NativeEditorController?
        if needsResources {
            if let cachedHit,let existingResource=cachedHit.resourceEditor,cachedHit.overlayResources==currentOverlayResources {
                resource=existingResource
            } else {
                resource=try await workspace.overlayValueEditor(bytes:result.source.bytes)
            }
        } else {
            resource=nil
        }
        guard owner==epoch,!token.isCancelled,try identity(manifest:manifest)==original else{throw NativeUIFailure.stale}
        candidateCache=CandidateCache(editorID:editorID,basis:basis,manifestDigest:manifest.manifestDigest,candidate:result,resourceEditor:resource,overlayResources:currentOverlayResources)
        pending=result;pendingIdentity=original;resourceEditor=resource
        if let resource {resourcePointer="";selectResource(NativeOverlayAssetScanner.assets(for: resource).first?.id ?? "")}
        status="有效配置預覽已完成 · 有效資產須另行明確確認；尚未套用"
    }
    func confirm() throws {
        guard !workspace.scriptBroker.hasUnsubmitted,canUsePending,let pending,let manifest=workspace.activeManifest,pending.blockers.isEmpty else{throw NativeUIFailure.catalog("預覽已過期或仍有阻擋，請重新檢查")}
        var next=state
        if next.enabled {
            next.confirmation = .init(sourceDigest:pending.vector.sourceDigest,definitionsDigest:try next.definitionsDigest,
                compositionDigest:manifest.manifestDigest,assetDigest:try assetDigest(),effectiveDigest:pending.source.digest.hex,
                provenanceDigest:NativeWire.digest(try NativeWire.canonical(pending.provenance)),sourceArchives:pending.archives.map(\.record),
                enabledLayers:pending.overlayRecords.filter(\.enabled))
        }else{next.confirmation=nil}
        let preserved=next.layers==state.layers ? candidateCache : nil
        try workspace.editor.installOverlayState(next);self.pending=nil;pendingIdentity=nil;cache=nil;resourceEditor=nil;candidateCache=preserved
        status="此預覽已明確確認；目前保存、核心 check 與執行狀態見頁首"
    }
    func cancelPreview(){invalidate();status="有效配置預覽已撤回；原件與 worker 保留"}
    func resourceItems()->[NativeOverlayAssetItem] {resourceEditor.map{NativeOverlayAssetScanner.assets(for: $0)} ?? []}
    func selectResource(_ pointer:String) {
        resourcePointer=pointer;resourceSelection=nil;publicMaterialConfirmed=false;crossBasisConfirmed=false;resourceEditor?.cancelDataAssetPreview()
        guard let item=resourceItems().first(where:{$0.id==pointer}) else{resourcePath="";return}
        resourcePath=item.path.hasPrefix("/") ? item.path:(resourceEditor?.metadata?.workDirectory ?? "")+"/"+item.path
    }
    func confirmResourceWorkDirectory() throws {
        guard canUsePending,let resourceEditor,let path=workspace.editor.metadata?.workDirectory else{throw NativeUIFailure.stale}
        try resourceEditor.selectDataWorkDirectory(URL(fileURLWithPath:path,isDirectory:true))
        resourceSelection=nil;status="已明確确认有效配置的原有工作目錄；尚未保存資產授權"
    }
    private var currentResourceSelection:[String] {[resourcePointer,resourcePath,publicMaterialConfirmed ? "public":"unknown",crossBasisConfirmed ? "cross":"same"]}
    func previewResource() throws {
        guard canUsePending,let model=resourceEditor,let item=resourceItems().first(where:{$0.id==resourcePointer}),["publicFile","publicDirectory"].contains(item.disposition),resourcePath.hasPrefix("/") else{throw NativeUIFailure.stale}
        try model.previewDataAsset(pointer:item.id,role:item.role,sensitivity:publicMaterialConfirmed ? .callerVerifiedNonSecret:.unknown,
            mutability:item.mutability,selectedURL:URL(fileURLWithPath:resourcePath),allowsCrossBasis:crossBasisConfirmed)
        resourceSelection=currentResourceSelection;status="有效公開資產身分預覽："+(model.dataAssetPreview?.state.rawValue ?? "未知")+"；尚未讀取內容"
    }
    func authorizeResource() throws {
        guard canUsePending,let model=resourceEditor,let pending,let manifest=workspace.activeManifest,
              model.snapshot?.source.digest==pending.source.digest,let item=resourceItems().first(where:{$0.id==resourcePointer}) else{throw NativeUIFailure.stale}
        if ["logOutput","cacheOutput"].contains(item.disposition) {
            guard resourcePath.hasPrefix("/") else{throw NativeUIFailure.stale}
            try model.confirmDataOutput(pointer:item.id,kind:item.disposition,selectedURL:URL(fileURLWithPath:resourcePath),allowsCrossBasis:crossBasisConfirmed)
        }else{guard currentResourceSelection==resourceSelection else{throw NativeUIFailure.stale};try model.snapshotDataAsset()}
        try workspace.editor.adoptOverlayResources(from:model,definitionsDigest:state.definitionsDigest,compositionDigest:manifest.manifestDigest)
        invalidate();status="有效資產／精確輸出目的地已明確確認 · 請重新預覽、確認有效配置並保存；原始資產授權保持"
    }
    func prepareRuntime(manifest:NativeRuntimeManifest,cancellation:NativeCancellation?=nil,validateDependencies:Bool = true) async throws {
        let owner=epoch
        let currentIdentity=try identity(manifest:manifest)
        if let existing=cache,existing.identity==currentIdentity {
            guard !busy,valueEditor==nil,pending==nil else{throw NativeUIFailure.catalog("請先完成或撤回層預覽")}
            if validateDependencies {
                try await validateDependenciesOnce(manifest:manifest)
            } else {
                guard !workspace.modules.hasUnsubmitted,!workspace.scriptBroker.hasUnsubmitted else {
                    throw NativeProductFailure.message("模組或連線策略仍有未完成變更")
                }
            }
            if state.enabled {
                guard isConfirmedCurrent(manifest:manifest) else{throw NativeRuntimeFailure("overlayConfirmationRequired","文件、層、資產或核心組合已變更；請重新預覽、確認並保存")}
            }
            guard owner==epoch,cancellation?.isCancelled != true,try identity(manifest:manifest)==currentIdentity else{throw NativeUIFailure.stale}
            return
        }
        cache=nil
        let prepared=try await prepareConfiguration(manifest:manifest,cancellation:cancellation,validateDependencies:validateDependencies)
        guard owner==epoch,cancellation?.isCancelled != true,try identity(manifest:manifest)==prepared.identity else{throw NativeUIFailure.stale}
        cache=prepared
    }
    private func prepareConfiguration(manifest:NativeRuntimeManifest,cancellation:NativeCancellation?,validateDependencies:Bool) async throws ->NativeOverlayRuntimeConfiguration {
        let preparationOwner=epoch,preparationEditor=workspace.editor
        if validateDependencies {
            try await validateDependenciesOnce(manifest:manifest)
        } else {
            guard !workspace.modules.hasUnsubmitted,!workspace.scriptBroker.hasUnsubmitted else {
                throw NativeProductFailure.message("模組或連線策略仍有未完成變更")
            }
        }
        guard preparationOwner==epoch,workspace.editor===preparationEditor,cancellation?.isCancelled != true else{throw NativeUIFailure.stale}
        guard !busy,valueEditor==nil,pending==nil else{throw NativeUIFailure.catalog("請先完成或撤回層預覽")}
        let current=try baseIdentity(manifest:manifest)
        if !state.enabled {
            guard let snapshot=workspace.editor.snapshot else{throw NativeUIFailure.noDocument}
            return .init(bytes:snapshot.source.bytes,model:workspace.editor,proof:nil,identity:current)
        }
        guard let confirmation=state.confirmation,let snapshot=workspace.editor.snapshot,
              confirmation.sourceDigest==snapshot.source.digest.hex,try confirmation.definitionsDigest==state.definitionsDigest,
              confirmation.compositionDigest==manifest.manifestDigest,try confirmation.assetDigest==assetDigest() else{throw NativeRuntimeFailure("overlayConfirmationRequired","文件、層、資產或核心組合已變更；請重新預覽、確認並保存")}
        let confirmedState=state,original=try baseIdentity(manifest:manifest),owner=epoch
        let basis=try generationBasis(manifest:manifest),editorID=ObjectIdentifier(workspace.editor)
        let basisEditor=workspace.editor
        let result:NativeEffectiveCandidate
        if let cached=candidateCache,cached.editorID==editorID,cached.basis==basis,cached.manifestDigest==manifest.manifestDigest,
           cached.candidate.blockers.isEmpty,
           cached.candidate.source.digest.hex==confirmation.effectiveDigest,
           (try? NativeWire.digest(NativeWire.canonical(cached.candidate.provenance)))==confirmation.provenanceDigest {
            result=cached.candidate
        } else {
            let generated=try await workspace.editor.generateOverlay(pin:pin(manifest),cancellation:cancellation)
            result=generated
            if generated.blockers.isEmpty {
                candidateCache=CandidateCache(editorID:editorID,basis:basis,manifestDigest:manifest.manifestDigest,candidate:generated,resourceEditor:nil,overlayResources:workspace.editor.metadata?.productData?.overlayResources)
            }
        }
        guard cancellation?.isCancelled != true,owner==epoch,try baseIdentity(manifest:manifest)==original else{throw NativeUIFailure.stale}
        guard result.blockers.isEmpty else{throw NativeProductFailure.message("模組或疊加層檢查未通過："+result.blockers.joined(separator:"；"))}
        guard result.source.digest.hex==confirmation.effectiveDigest,
              NativeWire.digest(try NativeWire.canonical(result.provenance))==confirmation.provenanceDigest else{
            throw NativeRuntimeFailure("overlayConfirmationRequired","有效配置的溯源或核心配對摘要已過期；請重新預覽、確認並保存")
        }
        let model=try await workspace.overlayValueEditor(bytes:result.source.bytes,from:basisEditor)
        guard cancellation?.isCancelled != true,owner==epoch,workspace.editor===basisEditor,try baseIdentity(manifest:manifest)==original else{throw NativeUIFailure.stale}
        guard model.metadata != nil,confirmedState==state else{throw NativeUIFailure.stale}
        if try identity(manifest:manifest) != current{throw NativeUIFailure.stale}
        return .init(bytes:result.source.bytes,model:model,proof:.init(documentID:snapshot.revision.documentID,confirmation:confirmation),identity:current)
    }
    func configuration(manifest:NativeRuntimeManifest) throws ->NativeOverlayRuntimeConfiguration {
        if !state.enabled,cache?.identity != (try identity(manifest:manifest)) {
            cache=nil
            guard let snapshot=workspace.editor.snapshot else{throw NativeUIFailure.noDocument}
            let current=try baseIdentity(manifest:manifest)
            cache = .init(bytes:snapshot.source.bytes,model:workspace.editor,proof:nil,identity:current)
        }
        do {
            guard let cache,cache.identity == (try identity(manifest:manifest)) else{throw NativeRuntimeFailure("overlayStale","配置或預設快取確認已變更；請重新核心 check")}
            return cache
        }catch{cache=nil;throw error}
    }
    func cancelAndJoin() async ->Bool {
        invalidate()
        if let task {await task.value}
        return !busy
    }
    func documentChanged(){invalidate();cancelValue();selectedID=nil;workspace.scriptBroker.documentChanged()}
    func reconfirmRestoredBasis(_ proof:NativeComposedConfigurationProof?) async throws {
        guard state.enabled else{return}
        guard let proof,let manifest=workspace.activeManifest,
              proof.originalSourceDigest==workspace.editor.snapshot?.source.digest.hex,
              try proof.confirmation.definitionsDigest==state.definitionsDigest,
              proof.confirmation.compositionDigest==manifest.manifestDigest else{throw NativeRuntimeFailure("rollbackLayers","保存基準與恢復層定義不符")}
        let original=try identity(manifest:manifest),result=try await workspace.editor.generateOverlay(pin:pin(manifest))
        guard try identity(manifest:manifest)==original,result.blockers.isEmpty,result.source.digest.hex==proof.effectiveDigest else{throw NativeUIFailure.stale}
        var next=state
        next.confirmation = .init(sourceDigest:result.vector.sourceDigest,definitionsDigest:try next.definitionsDigest,
            compositionDigest:manifest.manifestDigest,assetDigest:try assetDigest(),effectiveDigest:result.source.digest.hex,
            provenanceDigest:NativeWire.digest(try NativeWire.canonical(result.provenance)),sourceArchives:result.archives.map(\.record),enabledLayers:result.overlayRecords.filter(\.enabled))
        try workspace.editor.installOverlayState(next);try await workspace.save()
        status="已按驗證通過的完整回復基準重建層身分；執行狀態見頁首"
    }
}
