import Foundation
import Combine
import TidewayCore
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

/// Product adapter only. Credentials stay in the existing private layer payload.
@MainActor final class NativeAppScriptBroker:ObservableObject {
    struct Route:Identifiable,Equatable {var id=UUID();var policy:String;var outbound:String}
    private struct Prepared {let editor:NativeEditorController;let identity:String;let draft:String;let state:NativeEditableOverlayState;let id:UUID;let created:[String]}
    private struct Saved {let id:UUID;let port:UInt16;let routes:[Route];let created:[String]}
    private static let prefix="Tideway/script-broker-setup/v1/"
    private static let rule="ownedScriptBrokerSetupV1"
    unowned let workspace:NativeAppWorkspace
    @Published var port=""
    @Published var routes:[Route]=[]
    @Published var useBroker=false
    @Published private(set) var choices:[String]=[]
    @Published private(set) var busy=false
    @Published private(set) var status="尚未選用腳本連線策略"
    private var prepared:Prepared?
    private var baseline=""
    init(workspace:NativeAppWorkspace){self.workspace=workspace;baseline=draftIdentity}
    private static func marked(_ layer:NativeEditableOverlayLayer)->Bool {layer.sourceOrigin==prefix+layer.id.uuidString.lowercased()}
    static func owns(_ layer:NativeEditableOverlayLayer)->Bool {marked(layer) && (try? saved(layer)) != nil}
    var hasUnsubmitted:Bool {busy || prepared != nil || draftIdentity != baseline}
    var hasPrepared:Bool {prepared != nil}
    var createdArrays:[String] {prepared?.created ?? []}
    var canSelectPrepared:Bool {guard let p=prepared else{return false};return p.editor === workspace.editor && p.draft==draftIdentity && p.identity==(try? workspace.overlays.identity(manifest:workspace.activeManifest))}
    private var draftIdentity:String {NativeWire.digest((try? JSONSerialization.data(withJSONObject:["port":port,"enabled":useBroker,"routes":routes.map{["policy":$0.policy,"outbound":$0.outbound]}],options:[.sortedKeys])) ?? Data())}
    private var ownedLayers:[NativeEditableOverlayLayer] {workspace.overlays.state.layers.filter(Self.marked)}
    var selectedLayer:NativeEditableOverlayLayer? {ownedLayers.count==1 && Self.owns(ownedLayers[0]) ? ownedLayers[0]:nil}
    var savedPolicyNames:[String] {guard let layer=selectedLayer,layer.enabled,let value=try? Self.saved(layer) else{return []};return value.routes.map(\.policy)}
    func documentChanged(){prepared=nil;port="";routes=[];choices=[];useBroker=false;baseline=draftIdentity;status="尚未選用腳本連線策略"}
    func suggestPort()throws {port=String(try CoreNetworkHelpers.availablePort())}
    func addRoute(){guard let tag=choices.first else{return};routes.append(.init(policy:tag,outbound:tag))}
    func discard(){prepared=nil;restoreFields()}
    private func restoreFields() {
        if let layer=selectedLayer,let saved=try? Self.saved(layer){port=String(saved.port);routes=saved.routes;useBroker=layer.enabled}
        else{port="";routes=[];useBroker=false}
        baseline=draftIdentity
    }
    private func requireIdle()throws {
        guard !busy,!workspace.runtime.busy,!workspace.overlays.busy,!workspace.overlays.hasUnsubmittedValue,
              !workspace.editor.hasUnpreviewedInputs,workspace.editor.pendingPreview==nil else{throw NativeProductFailure.message("請先完成目前表單或有效設定預覽")}
        guard ownedLayers.count<=1 else{throw NativeProductFailure.message("有多份腳本連線策略層；請先到覆寫頁核對來源")}
        guard ownedLayers.isEmpty || selectedLayer != nil else{throw NativeProductFailure.message("連線策略材料無法可靠辨識；請在原通用覆寫入口核對或修正，這裡不接管")}
    }
    func reload()async throws {
        guard !hasUnsubmitted else{throw NativeProductFailure.message("請先選用或放棄連線策略草稿")}
        try requireIdle();busy=true;defer{busy=false}
        let editor=workspace.editor,identity=try workspace.overlays.identity(manifest:workspace.activeManifest)
        restoreFields()
        let base=try await baseCandidate()
        let tree=try Tree(base.source.bytes),tags=try tree.outboundTags(requireNonEmpty:false)
        if selectedLayer==nil{try tree.rejectForeignBroker()}
        if let layer=selectedLayer{_ = try Self.saved(layer)}
        guard editor === workspace.editor,try workspace.overlays.identity(manifest:workspace.activeManifest)==identity else{throw NativeUIFailure.stale}
        choices=tags;restoreFields()
        if routes.isEmpty,let tag=tags.first {routes=[.init(policy:tag,outbound:tag)]}
        if port.isEmpty{try suggestPort()}
        baseline=draftIdentity;status="選擇配置中已有的出站，再預覽連線策略"
    }
    private func baseCandidate()async throws->NativeEffectiveCandidate {
        var state=workspace.overlays.state;state.confirmation=nil
        for i in state.layers.indices where Self.owns(state.layers[i]) {state.layers[i].enabled=false}
        return try await workspace.overlays.scriptBrokerCandidate(state)
    }
    func prepare()async throws {
        try requireIdle();busy=true;defer{busy=false}
        let editor=workspace.editor,identity=try workspace.overlays.identity(manifest:workspace.activeManifest),draft=draftIdentity
        if !useBroker {
            guard let layer=selectedLayer else{prepared=nil;baseline=draftIdentity;status="尚未選用；原配置保持不變";return}
            var next=workspace.overlays.state;next.confirmation=nil
            next.layers[next.layers.firstIndex{$0.id==layer.id}!].enabled=false
            let result=try await workspace.overlays.scriptBrokerCandidate(next)
            guard result.blockers.isEmpty else{throw NativeProductFailure.message("剩餘有效設定仍有阻擋；原層保留，請到覆寫頁檢查")}
            guard editor === workspace.editor,draft==draftIdentity,try workspace.overlays.identity(manifest:workspace.activeManifest)==identity else{throw NativeUIFailure.stale}
            prepared = .init(editor:editor,identity:identity,draft:draft,state:next,id:layer.id,created:[])
            status="關閉草稿已檢查；選用、保存並套用後才會移除入口";return
        }
        guard let number=UInt16(port),number>0 else{throw NativeProductFailure.message("連線入口埠需為 1…65535 的整數")}
        let base=try await baseCandidate(),tree=try Tree(base.source.bytes),tags=try tree.outboundTags()
        try tree.rejectForeignBroker()
        guard !routes.isEmpty,routes.count<=64,routes.allSatisfy({tags.contains($0.outbound) && !$0.policy.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.policy==$0.policy.trimmingCharacters(in:.whitespacesAndNewlines)}) else{throw NativeProductFailure.message("請填策略名稱，並選取目前配置中存在的唯一出站")}
        let old=selectedLayer
        if let old{_ = try Self.saved(old)}
        let material=try NativeScriptBrokerMaterial(id:old?.id ?? UUID(),port:number,routes:routes.map{.init(policy:$0.policy,outbound:$0.outbound)})
        let created=try tree.missingArrays()
        var patches:[NativeEditableOverlayPatch]=[]
        func patch(_ action:NativeOverlayAction,_ pointer:String,_ bytes:Data,_ key:String?=nil)->NativeEditableOverlayPatch {
            .init(action:action,pointer:pointer,keyToken:key.flatMap{try? JSONEncoder().encode($0)},payload:bytes,sourceOrigin:Self.prefix+material.id.uuidString.lowercased(),rule:Self.rule)
        }
        if created.contains("/inbounds"){patches.append(patch(.upsertMember,"",Data("[]".utf8),"inbounds"))}
        if created.contains("/route"){patches.append(patch(.upsertMember,"",Data("{}".utf8),"route"))}
        if created.contains("/route/rules"){patches.append(patch(.upsertMember,"/route",Data("[]".utf8),"rules"))}
        patches.append(patch(.appendElement,"/inbounds",try material.inboundBytes()))
        for bytes in try material.routeBytes().reversed(){patches.append(patch(.prependElement,"/route/rules",bytes))}
        let layer=NativeEditableOverlayLayer(id:material.id,name:"腳本連線策略",kind:.runtimeExtension,enabled:useBroker,
            sourceOrigin:Self.prefix+material.id.uuidString.lowercased(),patches:patches,
            impacts:routes.map{"script-policy:"+$0.policy}+created.map{"script-broker-created:"+$0})
        var next=workspace.overlays.state;next.confirmation=nil
        next.layers.removeAll{$0.id==material.id};next.layers.append(layer)
        let effective=try await workspace.overlays.scriptBrokerCandidate(next)
        guard effective.blockers.isEmpty else{throw NativeProductFailure.message("有效設定仍有阻擋；原配置與層保留，請到覆寫頁檢查")}
        if useBroker{try Self.verifyEffect(base:tree,effective:Tree(effective.source.bytes),layer:layer)}
        guard editor === workspace.editor,draft==draftIdentity,try workspace.overlays.identity(manifest:workspace.activeManifest)==identity else{throw NativeUIFailure.stale}
        prepared = .init(editor:editor,identity:identity,draft:draft,state:next,id:material.id,created:created)
        status="連線策略草稿已檢查；選用後仍須確認、保存與套用有效設定"
    }
    func selectPrepared()throws {
        guard canSelectPrepared,let p=prepared else{throw NativeProductFailure.message("連線策略預覽已過期；請重新預覽，原配置保留")}
        try workspace.overlays.installScriptBrokerState(p.state,editor:p.editor,identity:p.identity)
        prepared=nil;restoreFields();status=useBroker ? "已選用，尚待確認與套用":"已選用關閉設定，保存與套用後才會移除入口"
    }
    /// Re-check missing-array assumptions before any generic preview/check/apply.
    func validateForRuntime()async throws {
        let managed=ownedLayers.filter(Self.owns)
        guard !managed.isEmpty else{return}
        guard managed.count==1,let layer=managed.first else{throw NativeProductFailure.message("腳本連線策略層來源不唯一")}
        let saved=try Self.saved(layer)
        guard layer.enabled else{return}
        let editor=workspace.editor,identity=try workspace.overlays.identity(manifest:workspace.activeManifest)
        let base=try await baseCandidate(),tree=try Tree(base.source.bytes),tags=try tree.outboundTags()
        try tree.rejectForeignBroker()
        guard saved.routes.allSatisfy({tags.contains($0.outbound)}),try tree.missingArrays()==saved.created else{throw NativeProductFailure.message("連線策略的出站或原設定結構已改變；請重新預覽連線策略，原層保留")}
        let effective=try await workspace.overlays.scriptBrokerCandidate(workspace.overlays.state)
        try Self.verifyEffect(base:tree,effective:Tree(effective.source.bytes),layer:layer)
        guard editor === workspace.editor,try workspace.overlays.identity(manifest:workspace.activeManifest)==identity else{throw NativeUIFailure.stale}
    }
    var configurationStatus:String {
        guard let layer=selectedLayer else{return "尚未選用；原設定不會加入腳本連線入口"}
        let state=workspace.overlays.state
        if !layer.enabled{return "已選用關閉設定；仍須保存並套用"}
        if state.confirmation != nil{return "已確認設定；仍須保存、檢查並套用至核心"}
        return "已選用草稿；尚未確認有效設定"
    }
    var appliedStatus:String {
        guard let receipt=workspace.runtime.receipt,let worker=receipt.currentWorker,worker.alive,!worker.reaped,
              let descriptor=workspace.runtime.resolvedEffectiveDescriptor(for:receipt) ?? workspace.runtime.lastEffectiveDescriptor,
              descriptor.coreDigest==worker.inputSHA256,
              descriptor.revision.documentID==workspace.editor.snapshot?.revision.documentID else{return "核心連線策略狀態尚未回讀；設定開關不代表入口已停止"}
        let applied=descriptor.composedProof?.confirmation.enabledLayers.contains{Self.prefix+$0.id.uuidString.lowercased()==selectedLayer?.sourceOrigin} ?? false
        if applied {
            if selectedLayer?.enabled != true{return "執行中的核心仍保留先前連線策略；套用關閉設定後才會移除"}
            if descriptor.composedProof?.confirmation==workspace.overlays.state.confirmation && descriptor.sourceDigest==workspace.editor.snapshot?.source.digest.hex && !workspace.hasUnsavedState{return "這份連線策略已套用至目前核心"}
            return "核心仍使用先前連線策略；目前草稿尚未套用"
        }
        return "目前核心配置沒有這份連線策略；入口狀態仍以核心回讀為準"
    }
    private static func saved(_ layer:NativeEditableOverlayLayer)throws->Saved {
        func invalid()->NativeProductFailure {.message("連線策略層無法可靠辨識；請到原覆寫入口核對，這裡不接管或改寫")}
        guard marked(layer),layer.kind == .runtimeExtension,layer.adapterVersion=="native-overlay-1",Set(layer.patches.map(\.id)).count==layer.patches.count,
              layer.patches.allSatisfy({$0.sourceOrigin==layer.sourceOrigin && $0.rule==rule && ($0.action == .upsertMember || $0.keyToken==nil)}),
              let inlet=layer.patches.first(where:{$0.action == .appendElement && $0.pointer=="/inbounds"}),
              layer.patches.filter({$0.action == .appendElement}).count==1,
              let obj=try JSONSerialization.jsonObject(with:inlet.payload) as? [String:Any],Set(obj.keys)==["type","tag","listen","listen_port","users"],
              obj["type"] as? String=="mixed",obj["listen"] as? String=="127.0.0.1",obj["tag"] as? String=="tideway-script-broker-v1-"+layer.id.uuidString.lowercased(),
              let number=obj["listen_port"] as? Int,number>0,number<=65535,let users=obj["users"] as? [[String:String]],!users.isEmpty else{throw invalid()}
        let policies=layer.impacts.filter{$0.hasPrefix("script-policy:")}.map{String($0.dropFirst("script-policy:".count))}
        let creates=layer.impacts.filter{$0.hasPrefix("script-broker-created:")}.map{String($0.dropFirst("script-broker-created:".count))}
        guard Set(policies).count==policies.count,policies.count==users.count,policies.count<=64,
              policies.allSatisfy({!$0.isEmpty && $0==$0.trimmingCharacters(in:.whitespacesAndNewlines)}),
              layer.impacts==policies.map({"script-policy:"+$0})+creates.map({"script-broker-created:"+$0}),
              creates==["/inbounds","/route","/route/rules"].filter({creates.contains($0)}),
              !creates.contains("/route") || creates.contains("/route/rules") else{throw invalid()}
        let rulePatches=layer.patches.filter{$0.action == .prependElement && $0.pointer=="/route/rules"}
        let rules=try rulePatches.reversed().map{try JSONSerialization.jsonObject(with:$0.payload) as? [String:Any]}
        guard rules.count==policies.count+1,let last=rules.last ?? nil,Set(last.keys)==["inbound","action"],last["action"] as? String=="reject",last["inbound"] as? [String]==[obj["tag"] as! String] else{throw invalid()}
        var routes:[Route]=[]
        for (i,policy) in policies.enumerated(){
            guard let row=rules[i],Set(row.keys)==["inbound","auth_user","action","outbound"],row["inbound"] as? [String]==[obj["tag"] as! String],row["action"] as? String=="route",
                  row["auth_user"] as? [String]==[CoreNetworkHelpers.brokerUsername(for:policy)],let outbound=row["outbound"] as? String,!outbound.isEmpty,
                  users[i]["username"]==CoreNetworkHelpers.brokerUsername(for:policy),Set(users[i].keys)==["username","password"],let password=users[i]["password"],password.utf8.count>=32,users.allSatisfy({$0["password"]==password}) else{throw invalid()}
            routes.append(.init(policy:policy,outbound:outbound))
        }
        let createsPatches=layer.patches.filter{$0.action == .upsertMember}
        guard layer.patches.count==1+rules.count+creates.count,createsPatches.count==creates.count else{throw invalid()}
        var createdPaths:[String]=[]
        for p in createsPatches {
            guard let key=p.keyToken,let name=try? JSONDecoder().decode(String.self,from:key),creates.contains(p.pointer+"/"+name),
                  p.payload==Data((name=="route" ? "{}":"[]").utf8) else{throw invalid()}
            createdPaths.append(p.pointer+"/"+name)
        }
        guard createdPaths==creates,layer.patches.map(\.id)==createsPatches.map(\.id)+[inlet.id]+rulePatches.map(\.id) else{throw invalid()}
        return .init(id:layer.id,port:UInt16(number),routes:routes,created:creates)
    }
    private static func verifyEffect(base:Tree,effective:Tree,layer:NativeEditableOverlayLayer)throws {
        _ = try saved(layer)
        let old=try base.elements("inbounds"),new=try effective.elements("inbounds")
        let oldRules=try base.ruleElements(),newRules=try effective.ruleElements()
        let inlet=layer.patches.first{$0.action == .appendElement}!,rules=layer.patches.filter{$0.action == .prependElement}.reversed()
        guard new.count==old.count+1,newRules.count==oldRules.count+rules.count,
              try old.map({try base.bytes($0)})==Array(new.dropLast()).map({try effective.bytes($0)}),
              try oldRules.map({try base.bytes($0)})==Array(newRules.suffix(oldRules.count)).map({try effective.bytes($0)}),
              try effective.json(new.last!)==canonical(inlet.payload),
              try zip(newRules.prefix(rules.count),rules).allSatisfy({try effective.json($0.0)==canonical($0.1.payload)}) else{throw NativeProductFailure.message("其他入站或路由已改變，或連線策略不在路由最前；原層保留")}
    }
    nonisolated private static func canonical(_ bytes:Data)throws->Data {try JSONSerialization.data(withJSONObject:JSONSerialization.jsonObject(with:bytes),options:[.sortedKeys,.withoutEscapingSlashes])}
    private struct Tree {
        let source:Data;let doc:NativeParsedDocument
        init(_ bytes:Data)throws {let parsed=NativeDocumentParser.parse(.init(bytes));guard let doc=parsed.document,doc.nodes[doc.rootIndex].kind == .object else{throw NativeProductFailure.message("配置須為可可靠解析的原生物件")};source=bytes;self.doc=doc}
        func member(_ parent:Int,_ key:String)throws->Int? {
            guard doc.nodes[parent].kind == .object else{throw NativeProductFailure.message("配置中的 "+key+" 所屬位置須為物件")}
            let nodes=doc.nodes[parent].memberIndices.map{doc.members[$0]}.filter{$0.key.scalarProjection==key}
            guard nodes.count<=1 else{throw NativeProductFailure.message("配置中的 "+key+" 重複；請先在原設定處理")};return nodes.first?.valueNodeIndex
        }
        func array(_ node:Int?,_ label:String)throws->[Int] {guard let node else{return []};guard doc.nodes[node].kind == .array else{throw NativeProductFailure.message(label+" 必須為陣列；不會覆寫現有內容")};return doc.nodes[node].childIndices}
        func elements(_ key:String)throws->[Int] {try array(member(doc.rootIndex,key),key)}
        func ruleElements()throws->[Int] {guard let route=try member(doc.rootIndex,"route") else{return []};return try array(member(route,"rules"),"route.rules")}
        func missingArrays()throws->[String] {
            var result:[String]=[]
            if try member(doc.rootIndex,"inbounds")==nil{result.append("/inbounds")}else{_ = try elements("inbounds")}
            if let route=try member(doc.rootIndex,"route") {if try member(route,"rules")==nil{result.append("/route/rules")}else{_ = try ruleElements()}}
            else{result += ["/route","/route/rules"]};return result
        }
        func string(_ node:Int?)throws->String? {guard let node else{return nil};guard doc.nodes[node].kind == .string else{throw NativeProductFailure.message("出站或入站名稱須為文字")};return try JSONDecoder().decode(String.self,from:bytes(node))}
        func outboundTags(requireNonEmpty:Bool=true)throws->[String] {
            let tags=try elements("outbounds").compactMap{try string(member($0,"tag"))}.filter{!$0.isEmpty}
            guard (!requireNonEmpty || !tags.isEmpty),Set(tags).count==tags.count else{throw NativeProductFailure.message("請先配置具有唯一名稱的原生出站")};return tags
        }
        func rejectForeignBroker()throws {
            var tags=Set<String>()
            for inlet in try elements("inbounds") {
                if let tag=try string(member(inlet,"tag")) {
                    guard tags.insert(tag).inserted else{throw NativeProductFailure.message("配置中的入站名稱重複；請先在原設定處理")}
                    if tag.hasPrefix("tideway-script-broker-v1-"){throw NativeProductFailure.message("有效配置已有其他腳本認證入口；請到原覆寫入口核對，這裡不接管")}
                }
            }
            _ = try ruleElements()
        }
        func bytes(_ node:Int)throws->Data {try doc.source.data(in:doc.nodes[node].span)}
        func json(_ node:Int)throws->Data {try NativeAppScriptBroker.canonical(bytes(node))}
    }
}
