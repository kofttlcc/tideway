import AppKit
import Combine
import TidewayCore
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

enum NativeModuleOrderingConflictError: LocalizedError {
    case conflict
    var errorDescription: String? { "模組修改相同 Tideway 位置，順序未保證；須明確採用 App 原生排序並檢視差異" }
}

struct NativeModuleCandidate {
    let id:UUID,basis:String,epoch:UInt64
    let state:NativeModuleState,materials:[NativeProvidedAsset],origins:[NativeModuleSourceRef],affected:[UUID]
    let previous:String,next:String
    let layers:NativeEditableOverlayState,reports:[UUID:NativeModuleAnalysis]
}

/// Native metadata and supplied assets are the only persistent store. Remote
/// inputs remain inert candidates until a separate ordinary adoption action.
@MainActor final class NativeAppModules:ObservableObject {
    unowned let workspace:NativeAppWorkspace
    @Published var selectedID:UUID?
    @Published var rollbackSelection=""
    @Published private(set) var showParameterValues=false
    @Published private(set) var inputOrigin=""
    @Published private(set) var draftParameters:[String:String]=[:]
    @Published private(set) var parameterResetGeneration:UInt64=0
    @Published private(set) var rawEditor=""
    @Published private(set) var showRaw=false
    @Published private(set) var candidate:NativeModuleCandidate?
    @Published private(set) var busy=false
    @Published private(set) var status="新增本地或 URL 模組；取得來源只建立候選，不啟用或執行"
    @Published private(set) var failure:String?
    @Published private(set) var reports:[UUID:NativeModuleAnalysis]=[:]
    @Published var fetchMode: NativeRemoteFetchMode = .automatic
    private var reportVersions:[UUID:UUID]=[:]
    private var rawBaseline="",epoch:UInt64=0,lastFetchRouteDescription="直連 (DIRECT)"
    private var task:Task<Void,Never>?,session:HTTPTransportSession?
    var state:NativeModuleState{workspace.editor.nativeModules}
    var selected:NativeModuleRecord?{state.modules.first{$0.id==selectedID} ?? state.modules.first}
    var pendingInputs:Bool{candidate != nil || rawEditor != rawBaseline || parametersChanged}
    var hasUnsubmitted:Bool{busy || pendingInputs}
    var parametersChanged:Bool{selected.map{draftParameters != $0.parameters} ?? false}
    var transferJoined:Bool{session==nil && task==nil && !busy}
    var canAdopt:Bool{candidate.map{$0.epoch==epoch && $0.basis==(try? identity())} ?? false}
    private var regenerationReady:Bool{!state.modules.isEmpty && !pendingInputs && !workspace.busy && !workspace.runtime.busy && !workspace.overlays.busy && !workspace.scripts.hasUnsubmitted}
    var canRegenerate:Bool{!busy && regenerationReady}
    func owns(_ id:UUID)->Bool{state.modules.contains{$0.id==id}}
    init(workspace:NativeAppWorkspace){self.workspace=workspace}
    func identity() throws->String{try workspace.overlays.identity(manifest:workspace.activeManifest)}
    func originChanged(_ value:String){inputOrigin=value;showParameterValues=false;invalidateCandidate()}
    func parameterChanged(_ name:String,_ value:String){draftParameters[name]=value;invalidateCandidate()}
    func rawChanged(_ value:String){rawEditor=value;invalidateCandidate()}
    private func invalidateCandidate(){epoch &+= 1;candidate=nil;session?.invalidateAndCancel();task?.cancel();workspace.runtime.invalidateOverlayCheck()}
    @discardableResult func select(_ id:UUID)->Bool {
        guard !pendingInputs,!busy else{failure="請先採用或撤回目前原文／參數／候選，再切換模組；輸入已保留";return false}
        selectedID=id;showRaw=false;showParameterValues=false;rawEditor="";rawBaseline="";draftParameters=selected?.parameters ?? [:];invalidateCandidate();failure=nil;return true
    }
    func toggleParameterValues(){showParameterValues.toggle();workspace.record("native module explicit current parameter display toggle; values not logged")}
    func revealRaw() throws {
        if showRaw{return}
        guard candidate==nil else{throw NativeProductFailure.message("請先採用或撤回候選，再編輯目前原文；候選已保留")}
        guard let record=selected,let version=record.current else{throw NativeUIFailure.noSelection}
        rawEditor=String(decoding:try workspace.editor.moduleSourceBytes(version.source),as:UTF8.self);rawBaseline=rawEditor;showRaw=true
    }
    func discardInputs(){
        invalidateCandidate();draftParameters=selected?.parameters ?? [:];rawEditor=rawBaseline;failure=nil
        status="未採用的來源與參數輸入已撤回；目前有效版本保留"
        parameterResetGeneration &+= 1
    }
    func analysis(_ record:NativeModuleRecord)->NativeModuleAnalysis {
        if reportVersions[record.id]==record.currentID,
           let report=reports[record.id],
           (!record.nativeDifferencesAccepted || report.differenceBlockers.isEmpty) {
            return report
        }
        do {
            guard let current=record.current else{throw NativeUIFailure.stale}
            let bytes=try workspace.editor.moduleSourceBytes(current.source)
            var report=try NativeModuleAdapter.analyzeStatic(record,bytes:bytes,base:workspace.editor.snapshot,dependencies:current.blockedDependencies)
            for script in report.scripts {
                guard !report.excludedLines.contains(script.line) else{continue}
                guard let path=script.options["script-path"],let base=Self.sourceURL(record.origin),
                      let uri=URL(string:path,relativeTo:base)?.absoluteURL.absoluteString,
                      let child=current.children[uri] else {
                    report.blockers.append("第 \(script.line) 行 Script 缺目前群組的固定 child 來源；完整原件保留停用")
                    report.excludedLines.insert(script.line)
                    continue
                }
                if child.byteCount>4*1024*1024 {
                    report.blockers.append("第 \(script.line) 行 Script 超過隔離執行器 4 MiB 界線；原件保留停用")
                    report.excludedLines.insert(script.line)
                }
            }
            return report
        } catch {
            var value=NativeModuleAnalysis();value.blockers=["來源解析未通過；完整原文與版本快照仍保留"];return value
        }
    }
    func refreshReports() async {
        guard !state.modules.isEmpty,workspace.editor.snapshot != nil,workspace.activeManifest != nil else{return}
        let expectedVersions=Dictionary(uniqueKeysWithValues:state.modules.map{($0.id,$0.currentID)})
        let expectedAccepted=Dictionary(uniqueKeysWithValues:state.modules.map{($0.id,$0.nativeDifferencesAccepted)})
        let expectedBasis=try? identity()
        guard let (_,_,freshReports)=try? await compile(state,materials:[]) else{return}
        let currentVersions=Dictionary(uniqueKeysWithValues:state.modules.map{($0.id,$0.currentID)})
        let currentAccepted=Dictionary(uniqueKeysWithValues:state.modules.map{($0.id,$0.nativeDifferencesAccepted)})
        guard currentVersions==expectedVersions,currentAccepted==expectedAccepted,(try? identity())==expectedBasis else{return}
        self.reports=freshReports
        self.reportVersions=currentVersions
    }
    func sourceDisplay(_ record:NativeModuleRecord)->String {
        guard let ref=record.current?.source,let data=try? workspace.editor.moduleSourceBytes(ref) else{return "來源快照未驗證"}
        return NativeModuleDisplay.source(String(decoding:data,as:UTF8.self))
    }
    func run(_ action:@escaping @MainActor () async throws->Void) {
        guard !busy,!workspace.overlays.busy,!workspace.runtime.busy,!workspace.scripts.hasUnsubmitted else{return};busy=true;failure=nil
        task=Task{defer{self.session=nil;self.busy=false;self.task=nil};do{try await action()}catch{if Task.isCancelled || error is CancellationError{self.failure=nil}else{self.failure="模組操作未完成；已保存版本保留，已確認停止的執行不會自動重啟。"+NativeModuleDisplay.source(NativeProductEnvironment.displayError(error))}}}
    }
    func chooseLocal() async throws {
        guard let window=workspace.window else{throw NativeUIFailure.noDocument}
        let hostWindow=NativeTUNInstallation.sheetHostWindow(for:window)
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false;panel.message="選取模組原文副本；來源可能含憑證，採用後仍保持停用。";panel.prompt="讀取候選"
        let response=await withCheckedContinuation{continuation in panel.beginSheetModal(for:hostWindow){continuation.resume(returning:$0)}}
        guard response == .OK,let url=panel.url else{return}
        inputOrigin=url.absoluteString;try await fetchCandidate()
    }
    func fetchCandidate() async throws {
        guard !pendingInputs else{throw NativeProductFailure.message("請先採用或撤回目前原文／參數／候選，再取得其他來源；輸入已保留")}
        let origin=inputOrigin.isEmpty ? (selected?.origin ?? ""):inputOrigin
        guard let url=Self.sourceURL(origin) else{throw NativeProductFailure.message("來源須為明示本地檔案或 HTTP/HTTPS URL")}
        let target=(selected?.origin==url.absoluteString ? selected:nil) ?? state.modules.first{$0.origin==url.absoluteString}
        if target?.current?.excludedFrom != nil{throw NativeProductFailure.message("排除後副本有獨立身分；請以原文編輯建立其候選，不以遠端原件覆蓋")}
        let owner=epoch,basis=try identity(),started=Date()
        let bytes=try await fetch(url,started:started)
        try await makeCandidate(target:target,origin:url.absoluteString,bytes:bytes,parameters:target?.parameters ?? [:],owner:owner,basis:basis,started:started)
    }
    func previewParameters() async throws {
        guard rawEditor==rawBaseline else{throw NativeProductFailure.message("原文仍有未採用編輯；請使用原文候選一併處理參數，或先撤回原文")}
        guard let record=selected,let current=record.current else{throw NativeUIFailure.noSelection}
        try await makeCandidate(target:record,origin:record.origin,bytes:workspace.editor.moduleSourceBytes(current.source),parameters:draftParameters,
            owner:epoch,basis:identity(),started:Date(),reuseSource:current.source)
    }
    func previewRaw() async throws {
        guard showRaw,let record=selected else{throw NativeUIFailure.noSelection}
        try await makeCandidate(target:record,origin:record.origin,bytes:Data(rawEditor.utf8),parameters:draftParameters,
            owner:epoch,basis:identity(),started:Date())
    }
    private static func sourceURL(_ origin:String)->URL? {
        if origin.hasPrefix("/"){return URL(fileURLWithPath:origin)}
        guard let url=URL(string:origin),["file","http","https"].contains(url.scheme ?? ""),url.user==nil,url.password==nil else{return nil};return url
    }
    private func fetch(_ url:URL,started:Date) async throws->Data {
        try Task.checkCancellation();guard Date().timeIntervalSince(started)<60 else{throw NativeProductFailure.message("來源群組超過 60 秒下載界線")}
        let bytes:Data
        if url.isFileURL {
            guard !["key","pem","p12","pfx","keystore"].contains(url.pathExtension.lowercased()) else{throw NativeProductFailure.message("受保護的私鑰類檔案不可讀取")}
            bytes=try NativeDataFileIO.read(url,maximumBytes:16*1024*1024)
        }else{
            let route=try NativeRemoteFetch.resolve(mode:fetchMode,url:url,runningCoreHTTPPort:NativeRemoteFetch.runningCoreHTTPPort(in:workspace))
            lastFetchRouteDescription=route.description
            let timeout=min(20,max(1,60-Date().timeIntervalSince(started)))
            let connection=try HTTPTransport.session(endpoint:route.endpoint,redirects:true,cookies:false,timeout:timeout);session=connection
            defer{self.session=nil;connection.invalidateAndCancel()}
            // Await the actual libcurl task. Task.cancel alone cannot end it.
            let response:HTTPResult
            do{response=try await HTTPTransport.request(session:connection,url:url,limit:16*1024*1024)}
            catch{throw NativeRemoteFetch.wrapTransportError(error,route:route)}
            self.session=nil;try Task.checkCancellation()
            guard (200..<300).contains(response.status) else{throw NativeProductFailure.message("取得模組來源失敗（HTTP \(response.status)，路徑：\(route.description)）")};bytes=response.data
        }
        guard bytes.count<=16*1024*1024,String(data:bytes,encoding:.utf8) != nil,!bytes.contains(0) else{throw NativeProductFailure.message("來源須為 ≤16 MiB 的 UTF-8 原文")}
        try Task.checkCancellation();return bytes
    }
    private func makeCandidate(target:NativeModuleRecord?,origin:String,bytes:Data,parameters:[String:String],owner:UInt64,basis:String,started:Date,reuseSource:NativeModuleSourceRef?=nil,
                               derivativeOf:UUID?=nil,exclusions:[Int]=[]) async throws {
        guard owner==epoch,basis==(try identity()),bytes.count<=16*1024*1024,String(data:bytes,encoding:.utf8) != nil,!bytes.contains(0) else{throw NativeUIFailure.stale}
        let initial=(try? NativeModuleParser.analyze(bytes,arguments:[:])) ?? NativeModuleAnalysis()
        var resolvedParameters=initial.parameters
        for (name,value) in parameters where resolvedParameters[name] != nil{resolvedParameters[name]=value}
        let id=target?.id ?? UUID(),group=UUID()
        var next=state,materials:[NativeProvidedAsset]=[],origins:[NativeModuleSourceRef]=[],cache:[String:NativeModuleSourceRef]=[:],used=0
        func capture(_ data:Data,_ uri:String,_ role:String) throws->NativeModuleSourceRef {
            used+=data.count;guard used<=64*1024*1024 else{throw NativeProductFailure.message("來源群組超過 64 MiB 界線")}
            let ref=NativeModuleSourceRef(origin:uri,role:role,bytes:data);materials.append(.init(id:ref.id,bytes:data));origins.append(ref);return ref
        }
        let main=try reuseSource ?? capture(bytes,origin,"moduleSource")
        let seed=NativeModuleRecord(id:id,name:NativeModuleDisplay.source((target?.name ?? initial.metadata["name"] ?? "原生模組")+(derivativeOf != nil ? "（排除副本）":"")),origin:origin,
            version:.init(groupID:group,source:main,excludedFrom:derivativeOf,excludedLines:exclusions,parameters:resolvedParameters),parameters:resolvedParameters)
        var records=[seed],sourceBytes:[UUID:Data]=[id:bytes],affected=Set([id]),allChildren=Set<String>()
        var cursor=0
        while cursor<records.count {
            try Task.checkCancellation();guard owner==epoch,basis==(try identity()) else{throw NativeUIFailure.stale}
            let record=records[cursor],raw=sourceBytes[record.id]!,parsed=try? NativeModuleParser.analyze(raw,arguments:record.parameters)
            var children:[String:NativeModuleSourceRef]=[:],dependencies:[Int:String]=[:]
            for script in parsed?.scripts ?? [] {
                guard let path=script.options["script-path"],let base=Self.sourceURL(record.origin),let child=URL(string:path,relativeTo:base)?.absoluteURL,
                      ["file","http","https"].contains(child.scheme ?? ""),child.user==nil,child.password==nil else{dependencies[script.line]="無法解析為 HTTP/HTTPS 或有明示目錄授權的本地來源";continue}
                if child.isFileURL {
                    guard base.isFileURL else{dependencies[script.line]="遠端 parent 不得讀取本機 child；未讀取內容，完整來源保持停用";continue}
                    let directory=base.deletingLastPathComponent().standardizedFileURL.path
                    guard child.standardizedFileURL.path.hasPrefix(directory+"/"),!["key","pem","p12","pfx","keystore"].contains(child.pathExtension.lowercased()) else{dependencies[script.line]="本機 child 超出明示選取的來源目錄或屬受保護檔案；未讀取內容，完整來源保持停用";continue}
                }
                let uri=child.absoluteString;allChildren.insert(uri);guard allChildren.count<=64 else{throw NativeProductFailure.message("來源群組最多 64 個 child scripts")}
                if let ref=cache[uri]{children[uri]=ref}else{let data=try await fetch(child,started:started);let ref=try capture(data,uri,"moduleScriptSource");cache[uri]=ref;children[uri]=ref}
            }
            let version=NativeModuleVersion(groupID:group,source:record.current!.source,children:children,excludedFrom:record.current!.excludedFrom,excludedLines:record.current!.excludedLines,parameters:record.parameters,blockedDependencies:dependencies)
            var updated=record;updated.versions=[version];updated.currentID=version.id;updated.enabled=false;records[cursor]=updated
            // A shared child connects all parents into one atomic candidate.
            for parent in state.modules where !affected.contains(parent.id) && !(Set(parent.current?.children.keys.map{$0} ?? []).isDisjoint(with:allChildren)) {
                guard let previous=parent.current else{throw NativeUIFailure.stale}
                affected.insert(parent.id);sourceBytes[parent.id]=try workspace.editor.moduleSourceBytes(previous.source)
                var clone=parent;clone.versions=[.init(groupID:group,source:previous.source,excludedFrom:previous.excludedFrom,excludedLines:previous.excludedLines,parameters:parent.parameters)];clone.currentID=clone.versions[0].id;clone.enabled=false;records.append(clone)
            }
            cursor+=1
        }
        for record in records {
            if let index=next.modules.firstIndex(where:{$0.id==record.id}) {next.modules[index].versions.append(record.current!);next.modules[index].currentID=record.currentID;next.modules[index].parameters=record.parameters;next.modules[index].enabled=false;next.modules[index].nativeDifferencesAccepted=false}
            else{next.modules.append(record)}
        }
        next.groups.append(.init(id:group,members:Dictionary(uniqueKeysWithValues:records.map{($0.id.uuidString,$0.currentID)})))
        let (previewState,previewLayers,previewReports)=try await compile(next,materials:materials)
        guard owner==epoch,basis==(try identity()) else{throw NativeUIFailure.stale}
        let previous=(target?.current ?? state.modules.flatMap(\.versions).first{$0.id==derivativeOf}).flatMap{try? workspace.editor.moduleSourceBytes($0.source)}.map{NativeModuleDisplay.source(String(decoding:$0,as:UTF8.self))} ?? "（新來源）"
        candidate = .init(id:UUID(),basis:basis,epoch:owner,state:previewState,materials:materials,origins:origins,affected:records.map(\.id),previous:previous,next:NativeModuleDisplay.source(String(decoding:bytes,as:UTF8.self)),layers:previewLayers,reports:previewReports)
        selectedID=id;status="來源差異候選已取得（\(lastFetchRouteDescription)）· \(records.count) 個 parent 作同群組切換 · 尚未採用／啟用；不保存 cookies"
    }
    func adopt() async throws {
        guard let pending=candidate,canAdopt else{throw NativeUIFailure.stale}
        let expected=try identity();try await install(pending.state,materials:pending.materials,origins:pending.origins,expected:expected)
        candidate=nil;epoch &+= 1;draftParameters=selected?.parameters ?? [:];showRaw=false;showParameterValues=false;rawEditor="";rawBaseline=""
        status="新群組目前版本已採用且停用；舊腳本啟用選擇保留。檢視影響、啟用模組並重新套用後，另行明示啟用新腳本"
    }
    func setEnabled(_ id:UUID,_ enabled:Bool,acceptDifferences:Bool=false,acceptOrdering:Bool=false) async throws {
        guard !pendingInputs else{throw NativeProductFailure.message("請先採用或撤回來源／參數候選")}
        var next=state;guard let index=next.modules.firstIndex(where:{$0.id==id}) else{throw NativeUIFailure.noSelection}
        next.modules[index].enabled=enabled
        if enabled && acceptDifferences{next.modules[index].nativeDifferencesAccepted=true}
        if enabled && acceptOrdering{next.nativeOrderingAccepted=true}
        try await install(next,expected:identity(),stopping:enabled ? []:Set([id]));workspace.record("native module explicit "+(enabled ? "enable":"disable"))
    }
    func acceptDifferences(_ id:UUID) async throws {
        var next=state;guard let index=next.modules.firstIndex(where:{$0.id==id}) else{throw NativeUIFailure.noSelection};next.modules[index].nativeDifferencesAccepted=true;try await install(next,expected:identity())
    }
    func acceptOrdering() async throws {var next=state;next.nativeOrderingAccepted=true;try await install(next,expected:identity())}
    func move(_ id:UUID,_ offset:Int) async throws {
        var next=state;guard let i=next.modules.firstIndex(where:{$0.id==id}),next.modules.indices.contains(i+offset) else{throw NativeUIFailure.noSelection};next.modules.swapAt(i,i+offset);try await install(next,expected:identity())
    }
    func rollback(_ versionID:UUID) async throws {
        guard !pendingInputs else{throw NativeProductFailure.message("請先採用或撤回目前編輯，再回退群組；輸入已保留")}
        guard let record=selected,let version=record.versions.first(where:{$0.id==versionID}),let group=state.groups.first(where:{$0.id==version.groupID}) else{throw NativeUIFailure.noSelection}
        var next=state
        var affected=Set(group.members.keys),children=Set<String>()
        for (moduleID,targetID) in group.members {
            guard let parent=state.modules.first(where:{$0.id.uuidString==moduleID}),let target=parent.versions.first(where:{$0.id==targetID}) else{throw NativeUIFailure.stale}
            children.formUnion(target.children.keys)
        }
        var changed=true
        while changed {
            changed=false
            for parent in state.modules {
                let keys=Set(parent.current?.children.keys.map{$0} ?? [])
                if affected.contains(parent.id.uuidString) || !keys.isDisjoint(with:children) {
                    if affected.insert(parent.id.uuidString).inserted{changed=true}
                    let old=children.count;children.formUnion(keys);if children.count != old{changed=true}
                }
            }
        }
        guard affected.isSubset(of:Set(group.members.keys)) else{throw NativeProductFailure.message("目前共享 child 的 parent 閉包比此歷史群組完整；沒有一致歷史可全組回退，有效組與所有 parent 保持不變")}
        for (moduleID,currentID) in group.members {
            guard let id=UUID(uuidString:moduleID),let index=next.modules.firstIndex(where:{$0.id==id}),next.modules[index].versions.contains(where:{$0.id==currentID}) else{throw NativeUIFailure.stale}
            next.modules[index].currentID=currentID;next.modules[index].parameters=next.modules[index].current!.parameters;next.modules[index].enabled=false;next.modules[index].nativeDifferencesAccepted=false
        }
        try await install(next,expected:identity(),stopping:Set(group.members.keys.compactMap{UUID(uuidString:$0)}));draftParameters=selected?.parameters ?? [:];invalidateCandidate();status="原 owner 停止已確認，群組已原子回退並保持停用；共享 child 與所有 parent 同步恢復，仍需重新啟用／check"
    }
    func excludedDerivative() async throws {
        guard !pendingInputs else{throw NativeProductFailure.message("請先採用或撤回目前編輯，再建立排除副本；輸入已保留")}
        guard let record=selected,let version=record.current else{throw NativeUIFailure.noSelection}
        let parsed=analysis(record),lines=parsed.excludedLines.sorted();guard !lines.isEmpty else{throw NativeProductFailure.message("沒有可明示排除的未支援來源行；原件保留")}
        let raw=String(decoding:try workspace.editor.moduleSourceBytes(version.source),as:UTF8.self)
        let derived=raw.components(separatedBy:.newlines).enumerated().filter{!parsed.excludedLines.contains($0.offset+1)}.map(\.element).joined(separator:"\n")
        try await makeCandidate(target:nil,origin:record.origin,bytes:Data(derived.utf8),parameters:record.parameters,owner:epoch,basis:identity(),started:Date(),derivativeOf:version.id,exclusions:lines)
        status="已建立獨立排除副本候選與逐行差異；原模組完整保留停用，採用不會啟用副本"
    }
    private func compositionBasis(_ state:NativeModuleState,unmanaged:[NativeEditableOverlayLayer],staticBasis:StaticPanelBasis?=nil) throws->String {
        struct Basis:Encodable{let source:String,manifest:String,modules:[NativeModuleRecord],groups:[NativeModuleGroupRevision],ordered:Bool,layers:[NativeEditableOverlayLayer]}
        guard let source=staticBasis?.snapshot.source.digest.hex ?? workspace.editor.snapshot?.source.digest.hex else{throw NativeUIFailure.noDocument}
        return NativeWire.digest(try NativeWire.canonical(Basis(source:source,manifest:staticBasis?.manifest.manifestDigest ?? workspace.activeManifest?.manifestDigest ?? "unavailable",modules:state.modules,groups:state.groups,ordered:state.nativeOrderingAccepted,layers:unmanaged)))
    }
    private struct StaticPanelBasis {
        let scope:NativeModuleStaticPanelScope
        let editor:NativeEditorController,snapshot:NativeDocumentSnapshot
        let manifest:NativeRuntimeManifest,upstreamCommit:String
        let layers:NativeEditableOverlayState,sources:[UUID:Data]
    }
    private func requireStaticPanelBasis(_ basis:StaticPanelBasis)throws {
        try basis.scope.verify(.init(epoch:epoch,identity:identity(),root:workspace.dataRoot.standardizedFileURL,
            documentID:workspace.activeDocument?.id,editor:ObjectIdentifier(workspace.editor)))
        try Task.checkCancellation()
    }
    func staticPanelConfigurations() async throws->[NativeModuleStaticPanelConfiguration] {
        let adopted=state
        guard adopted.modules.contains(where:{$0.enabled}) else{return []}
        let editor=workspace.editor
        guard !editor.loading,!editor.saving,let snapshot=editor.snapshot,let metadata=editor.metadata,
              let selected=workspace.activeComposition else{throw NativeUIFailure.noDocument}
        try adopted.verify(assets:metadata.assets)
        // Capture only the jointly published module state and supplied originals.
        // Draft fields, candidates and the mutable reports cache are not consulted.
        var sources:[UUID:Data]=[:]
        for module in adopted.modules {
            guard let version=module.current else{throw NativeUIFailure.stale}
            sources[module.id]=try editor.moduleSourceBytes(version.source)
        }
        let scope=NativeModuleStaticPanelScope(epoch:epoch,identity:try identity(),root:workspace.dataRoot.standardizedFileURL,
            documentID:workspace.activeDocument?.id,editor:ObjectIdentifier(editor))
        let basis=StaticPanelBasis(scope:scope,editor:editor,snapshot:snapshot,manifest:selected.manifest,
            upstreamCommit:Self.resolvedUpstreamCommit(selected.upstreamCommit,selected.manifest.coreBuild,editor.metadata?.core.commit,coreVersion:selected.manifest.coreVersion),layers:editor.editableOverlayState,sources:sources)
        try requireStaticPanelBasis(basis)
        let (compiled,_,freshReports)=try await compile(adopted,materials:[],staticBasis:basis)
        try requireStaticPanelBasis(basis)
        return try NativeModuleStaticPanelConfiguration.configurations(compiled,reports:freshReports)
    }
    private static func isValidHex(_ value:String?,count:Int)->Bool {
        guard let value else{return false}
        let bytes=value.utf8
        return bytes.count==count && bytes.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }
    private static func resolvedUpstreamCommit(_ candidates:String?...,coreVersion:String)->String {
        for candidate in candidates where isValidHex(candidate,count:40) {return candidate!}
        return coreVersion=="1.14.1" ? "1ac1a339cb1223e9c70eae14c44411c75033c02d":"af6e64c3b69e6132ebaee0e1a3d24e93903f6709"
    }
    private var reconciledMetadataCore:NativeCoreIdentityRecord? {
        guard let metadata=workspace.editor.metadata else{return nil}
        return workspace.editor.reconciledRecordedCoreMetadata(metadata).core
    }
    private func resolvedSchemaDigest(_ manifest:NativeRuntimeManifest)->String {
        let candidates:[String?]=[manifest.schemaSHA256,reconciledMetadataCore?.schemaIdentity,NativeEditorController.fixedSchemaSHA256]
        return candidates.compactMap{$0}.first{Self.isValidHex($0,count:64)} ?? NativeEditorController.fixedSchemaSHA256
    }
    private func resolvedContractSHA()->String {
        if let adapter=reconciledMetadataCore?.adapterIdentity,!adapter.isEmpty{return adapter}
        return workspace.editor.activeAdapterIdentity
    }
    private func resolvedBuildIdentity(_ manifest:NativeRuntimeManifest)->String {
        if !manifest.coreBuild.isEmpty{return manifest.coreBuild}
        if let build=reconciledMetadataCore?.buildIdentity,!build.isEmpty{return build}
        return "sing-box-"+manifest.coreVersion
    }
    private func compile(_ proposed:NativeModuleState,materials:[NativeProvidedAsset],staticBasis:StaticPanelBasis?=nil) async throws->(NativeModuleState,NativeEditableOverlayState,[UUID:NativeModuleAnalysis]) {
        guard let manifest=staticBasis?.manifest ?? workspace.activeManifest else{throw NativeProductFailure.message("請先選取原生核心組合")}
        let own=Set(proposed.modules.map(\.id)),unmanaged=(staticBasis?.layers ?? workspace.overlays.state).layers.filter{!own.contains($0.id)}
        let commit=Self.resolvedUpstreamCommit(staticBasis?.upstreamCommit,workspace.activeComposition?.upstreamCommit,manifest.coreBuild,reconciledMetadataCore?.commit,coreVersion:manifest.coreVersion)
        let pin=try NativePinnedCoreVector(tag:"v"+manifest.coreVersion,commit:commit,binaryDigest:manifest.coreSHA256,buildIdentity:resolvedBuildIdentity(manifest),schemaDigest:resolvedSchemaDigest(manifest),adapterVersion:resolvedContractSHA(),identityEvidenceDigest:manifest.manifestDigest)
        var result=proposed,general:[String:[String]]=[:],prefix=NativeEditableOverlayState(layers:unmanaged.filter{$0.kind != .runtimeExtension}),positions=Set<String>(),reports:[UUID:NativeModuleAnalysis]=[:]
        for record in proposed.modules {
            guard let version=record.current else{throw NativeUIFailure.stale}
            let bytes:Data,effective:NativeEffectiveCandidate,documentID:UUID
            if let staticBasis {
                try requireStaticPanelBasis(staticBasis)
                guard let source=staticBasis.sources[record.id] else{throw NativeUIFailure.stale};bytes=source
                effective=try await staticBasis.editor.generateCommittedModuleOverlay(pin:pin,state:prefix)
                try requireStaticPanelBasis(staticBasis);documentID=staticBasis.snapshot.revision.documentID
            } else {
                bytes=try materials.first(where:{$0.id==version.source.id})?.bytes ?? workspace.editor.moduleSourceBytes(version.source)
                effective=try await workspace.editor.generateOverlay(pin:pin,state:prefix);documentID=workspace.editor.snapshot!.revision.documentID
            }
            let actor=NativeDocumentSession(source:effective.source,documentID:documentID)
            let compilation=try await NativeModuleAdapter.compile(record,bytes:bytes,base:actor.snapshot(),general:general,dependencies:version.blockedDependencies)
            var report=compilation.analysis
            for script in report.scripts {
                guard !report.excludedLines.contains(script.line) else{continue}
                guard let path=script.options["script-path"],let base=Self.sourceURL(record.origin),let uri=URL(string:path,relativeTo:base)?.absoluteURL.absoluteString,
                      let child=version.children[uri] else{
                    report.blockers.append("第 \(script.line) 行 Script 缺目前群組的固定 child 來源；完整原件保留停用");report.excludedLines.insert(script.line);continue
                }
                if child.byteCount>4*1024*1024 {
                    report.blockers.append("第 \(script.line) 行 Script 超過隔離執行器 4 MiB 界線；原件保留停用")
                    report.excludedLines.insert(script.line)
                }
            }
            if record.enabled {
                guard report.canEnable else{throw NativeProductFailure.message(report.blockers.joined(separator:"；"))}
                var keys=Set<String>()
                for entry in compilation.analysis.entries {if entry.section=="Rule"{keys.insert("Rule:prepend")}else if let assignment=try? TidewayLexer.assignment(entry.text){keys.insert(entry.section+":"+(entry.section=="Host" ? assignment.0.lowercased():assignment.0))}}
                guard proposed.nativeOrderingAccepted || positions.isDisjoint(with:keys) else{throw NativeModuleOrderingConflictError.conflict};positions.formUnion(keys);general=compilation.general
            }
            reports[record.id]=report;prefix.layers.append(compilation.layer)
        }
        result.appGeneral=general;result.compositionBasis=try compositionBasis(result,unmanaged:unmanaged,staticBasis:staticBasis)
        return (result,.init(layers:prefix.layers+unmanaged.filter{$0.kind == .runtimeExtension}),reports)
    }
    private struct ScriptDependency:Encodable {
        let parentID:UUID,parentVersionID:UUID,groupID:UUID,parentDigest:String
        let name:String,parameters:[String:String],child:NativeModuleSourceRef,options:NativeScriptOptions
    }
    private func scriptVersion(_ parent:NativeModuleRecord,_ script:NativeModuleScript,report:NativeModuleAnalysis)throws->NativeScriptVersion? {
        guard let version=parent.current,let path=script.options["script-path"],let base=Self.sourceURL(parent.origin),
              let uri=URL(string:path,relativeTo:base)?.absoluteURL.absoluteString,let child=version.children[uri],
              child.role=="moduleScriptSource",child.byteCount<=4*1024*1024 else{return nil}
        var options=NativeScriptOptions();options.type=script.options["type"] ?? "generic";options.engine=script.options["engine"] ?? "jsc"
        options.timeout=script.options["timeout"].flatMap(Double.init) ?? 5;options.argument=script.options["argument"]
        options.cronexp=options.type=="cron" ? script.options["cronexp"]:nil;options.eventName=options.type=="event" ? script.options["event-name"]:nil
        if let panel=report.panels.first(where:{$0.scriptName==script.name && !report.excludedLines.contains($0.line)}) {
            options.automation=try panel.automationOptions()
        }
        try options.verify()
        let dependency=NativeWire.digest(try NativeWire.canonical(ScriptDependency(parentID:parent.id,parentVersionID:version.id,groupID:version.groupID,
            parentDigest:version.source.digest,name:script.name,parameters:version.parameters,child:child,options:options)))
        return NativeScriptVersion(id:NativeModuleIdentity.uuid("module-script-version:"+dependency),source:child,options:options,dependencyDigest:dependency)
    }
    private func scriptWorkspace(_ proposed:NativeModuleState,materials:[NativeProvidedAsset],reports:[UUID:NativeModuleAnalysis],basis:NativeScriptState) throws->NativeScriptState {
        var result=basis
        for parent in proposed.modules {
            guard parent.current != nil,let report=reports[parent.id] else{throw NativeUIFailure.stale}
            for script in report.scripts where !report.excludedLines.contains(script.line) {
                guard let current=try scriptVersion(parent,script,report:report) else{continue};let child=current.source
                let bytes=try materials.first(where:{$0.id==child.id})?.bytes ?? workspace.editor.moduleSourceBytes(child)
                guard bytes.count==child.byteCount,NativeDigest.hash(bytes).hex==child.digest else{throw NativeUIFailure.stale}
                let index=result.records.firstIndex{$0.moduleID==parent.id && $0.moduleScriptName==script.name}
                if let index {
                    if let existing=result.records[index].versions.first(where:{$0.id==current.id}){guard existing==current else{throw NativeUIFailure.stale}}
                    else{result.records[index].versions.append(current)}
                    result.records[index].currentID=current.id;result.records[index].origin=child.origin
                    result.records[index].name=NativeModuleDisplay.source(parent.name+" / "+script.name)
                    // The old activation is retained until a separate explicit
                    // activation or a confirmed original-owner stop.
                }else{result.records.append(.init(id:NativeModuleIdentity.uuid("module-script:"+parent.id.uuidString+":"+script.name),
                    name:NativeModuleDisplay.source(parent.name+" / "+script.name),origin:child.origin,version:current,moduleID:parent.id,moduleScriptName:script.name))}
            }
        }
        return result
    }
    func validateLinkedCurrent(_ record:NativeScriptRecord,version:NativeScriptVersion) async throws {
        guard let id=record.moduleID,let parent=state.modules.first(where:{$0.id==id}),parent.enabled,
              record.moduleScriptName != nil,record.currentID==version.id,!hasUnsubmitted else{throw NativeProductFailure.message("關聯腳本須先從原模組確認完整來源、啟用目前模組版本並套用；舊啟用選擇保留")}
        try await validateForRuntime()
        let (_,_,reports)=try await compile(state,materials:[])
        guard let report=reports[id],let script=report.scripts.first(where:{$0.name==record.moduleScriptName}),let current=try scriptVersion(parent,script,report:report),current==version else{
            throw NativeProductFailure.message("此腳本不屬於目前模組的完整可執行來源；請回模組處理阻擋或版本關係")
        }
        guard reports[id]?.canEnable==true,reports[id]?.scripts.contains(where:{$0.name==record.moduleScriptName && !(reports[id]?.excludedLines.contains($0.line) ?? true)})==true else{
            throw NativeProductFailure.message("完整模組仍有未知或未支援內容；不能從腳本頁旁路執行原件")
        }
    }
    func linkedScripts(_ id:UUID)->[NativeScriptRecord]{workspace.scripts.state.records.filter{$0.moduleID==id}}
    func linkedCurrentBelongsToModule(_ script:NativeScriptRecord)->Bool {
        guard let id=script.moduleID,let parent=state.modules.first(where:{$0.id==id}) else{return false}
        let report=analysis(parent)
        guard let definition=report.scripts.first(where:{$0.name==script.moduleScriptName}),!report.excludedLines.contains(definition.line),
              let expected=try? scriptVersion(parent,definition,report:report) else{return false}
        return expected==script.current
    }
    func linkedVersionStatus(_ script:NativeScriptRecord)->String {
        if !linkedCurrentBelongsToModule(script){return script.activation==nil ? "目前模組未包含／未確認的歷史來源":"已不屬於目前模組或關係未確認的舊啟用來源；仍可停止"}
        if script.activation==nil{return "目前腳本未啟用"}
        return script.active?.id==script.currentID ? "目前腳本已有啟用選擇":"舊腳本啟用選擇保留；新版未啟用"
    }
    func canEnableLinkedCurrent(_ script:NativeScriptRecord)->Bool {
        guard let id=script.moduleID,let parent=state.modules.first(where:{$0.id==id}),parent.enabled,!hasUnsubmitted else{return false}
        let report=analysis(parent)
        return report.canEnable && linkedCurrentBelongsToModule(script)
    }
    func showScript(_ id:UUID)throws {try workspace.scripts.selectSource(id);workspace.tideway.selectedTab = .more}
    private func install(_ proposed:NativeModuleState,materials:[NativeProvidedAsset]=[],origins:[NativeModuleSourceRef]=[],expected:String,stopping:Set<UUID>=[],regenerating:Bool=false) async throws {
        guard expected==(try identity()) else{throw NativeUIFailure.stale}
        let (next,layers,reports)=try await compile(proposed,materials:materials)
        var scripts=try scriptWorkspace(next,materials:materials,reports:reports,basis:workspace.scripts.state)
        guard expected==(try identity()),!Task.isCancelled else{throw NativeUIFailure.stale}
        if regenerating{try requireRegenerationReady()}
        let visible=try origins.map{ref ->NativeModuleSourceRef in
            guard let bytes=materials.first(where:{$0.id==ref.id})?.bytes else{throw NativeUIFailure.stale}
            return NativeModuleSourceRef(id:ref.id,origin:NativeModuleDisplay.origin(ref.origin),role:ref.role,bytes:bytes)
        }
        if !stopping.isEmpty {
            let result=await workspace.scripts.stopModuleSources(stopping)
            guard expected==(try identity()) else{throw NativeUIFailure.stale}
            if !result.complete {
                try workspace.editor.installModuleScriptWorkspace(modules:state,scripts:result.state,layers:workspace.overlays.state,materials:[],origins:[])
                workspace.scripts.moduleWorkspaceDidChange()
                throw NativeProductFailure.message(result.message)
            }
            for index in scripts.records.indices {
                if let id=scripts.records[index].moduleID,stopping.contains(id){scripts.records[index].activation=result.state.records.first(where:{$0.id==scripts.records[index].id})?.activation}
            }
        }
        try workspace.editor.installModuleScriptWorkspace(modules:next,scripts:scripts,layers:layers,materials:materials,origins:visible)
        workspace.scripts.moduleWorkspaceDidChange()
        self.reports=reports;reportVersions=Dictionary(uniqueKeysWithValues:next.modules.map{($0.id,$0.currentID)})
        workspace.overlays.cancelPreview();workspace.record("native module/script atomic metadata/assets/layer publication; no apply or new script execution")
    }
    private func requireRegenerationReady()throws {
        guard regenerationReady else{throw NativeProductFailure.message("請先採用或撤回模組候選、原文與參數修改，並等待設定／核心／腳本操作完成，再重新產生已採用模組的設定；目前輸入與版本保留")}
    }
    func regenerate() async throws {
        // run() already owns busy; only the UI predicate checks our own busy.
        try requireRegenerationReady();try Task.checkCancellation()
        try await install(state,expected:identity(),regenerating:true)
        status="已依目前原生配置重新產生已採用模組的設定；請重新預覽、確認與保存，尚未套用核心或啟用新腳本"
    }
    func validateForRuntime() async throws {
        guard state.modules.contains(where:{$0.enabled}) else{return}
        let own=Set(state.modules.map(\.id)),unmanaged=workspace.overlays.state.layers.filter{!own.contains($0.id)}
        guard !hasUnsubmitted,state.compositionBasis==(try compositionBasis(state,unmanaged:unmanaged)) else{throw NativeProductFailure.message("模組來源、參數、原生文件、層或核心組合已改變；請重新產生 patch，預覽／確認並保存")}
        let (_,expected,_)=try await compile(state,materials:[])
        guard expected.layers==workspace.overlays.state.layers else{throw NativeUIFailure.stale}
    }
    func cancelAndJoin(clearCandidate:Bool=false) async {
        epoch &+= 1;session?.invalidateAndCancel();task?.cancel();let active=task;await active?.value
        session=nil;task=nil;busy=false;if clearCandidate{candidate=nil}
        status="來源 transfer 已取消並 await join；有效舊版本與 worker 保留"
        workspace.record("native module session.invalidateAndCancel and actual awaited transfer/task join")
    }
    func closeAndJoin() async->Bool{await cancelAndJoin();return transferJoined}
    func documentChanged(){epoch &+= 1;session?.invalidateAndCancel();task?.cancel();candidate=nil;reports=[:];reportVersions=[:];selectedID=nil;draftParameters=selected?.parameters ?? [:];inputOrigin="";showRaw=false;showParameterValues=false;rawEditor="";rawBaseline=""}
}
