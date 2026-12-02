import Foundation
import Combine
import AppKit
import TidewayCore
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

@MainActor final class NativeAppScripts:ObservableObject,CustomReflectable,CustomDebugStringConvertible {
    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection())
    }
    nonisolated var debugDescription: String {
        "NativeAppScripts(...)"
    }
    struct Candidate {let record:NativeScriptRecord,version:NativeScriptVersion,bytes:Data,basis:String,editorDigest:String;var syntax:NativeScriptRunReceipt?}
    struct PanelPresentationDraft:Equatable {
        var configured=false,name="",titleProvided=false,title="",contentProvided=false,content=""
        var styleProvided=false,style="",iconProvided=false,icon="",iconColorProvided=false,iconColor=""
        init(_ presentation:NativeScriptPanelPresentation?=nil) {
            guard let presentation else{return}
            configured=true;name=presentation.name;titleProvided=presentation.title != nil;title=presentation.title ?? ""
            contentProvided=presentation.content != nil;content=presentation.content ?? ""
            styleProvided=presentation.style != nil;style=presentation.style ?? ""
            iconProvided=presentation.icon != nil;icon=presentation.icon ?? ""
            iconColorProvided=presentation.iconColor != nil;iconColor=presentation.iconColor ?? ""
        }
        var exactStrings:[String] {[configured ? "1":"0",name,titleProvided ? "1":"0",title,contentProvided ? "1":"0",content,
            styleProvided ? "1":"0",style,iconProvided ? "1":"0",icon,iconColorProvided ? "1":"0",iconColor]}
        static func ==(a:Self,b:Self)->Bool {zip(a.exactStrings,b.exactStrings).allSatisfy{$0.0.utf8.elementsEqual($0.1.utf8)}}
        func presentation()throws->NativeScriptPanelPresentation? {
            guard configured else{return nil}
            guard !name.isEmpty else{throw NativeProductFailure.message("請填面板名稱；此名稱供腳本辨識，不會自動使用腳本來源名稱")}
            if styleProvided,!["good","info","alert","error"].contains(style){throw NativeProductFailure.message("請選良好、資訊、注意或錯誤樣式；原輸入保留")}
            if iconProvided,icon.isEmpty || icon.utf8.count>256 || !icon.utf8.allSatisfy({(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==46 || $0==45 || $0==95}) {
                throw NativeProductFailure.message("請填有效 SF Symbol 名稱（英數字、點、連字號或底線，最多 256 UTF-8 bytes）；原輸入保留")
            }
            if iconColorProvided,!NativeScriptPanelPresentation.isRGBHex(iconColor){throw NativeProductFailure.message("圖示顏色需為六位 HEX，例如 #12AB34 或 12AB34；原輸入保留")}
            let value=NativeScriptPanelPresentation(name:name,title:titleProvided ? title:nil,content:contentProvided ? content:nil,
                style:styleProvided ? style:nil,icon:iconProvided ? icon:nil,iconColor:iconColorProvided ? iconColor:nil)
            do{try value.verify()}catch{throw NativeProductFailure.message("面板名稱最多 4096 UTF-8 bytes、文字不可含 NUL，完整面板資訊最多 16 KiB；原版本保留")}
            return value
        }
    }
    private struct EditorDraft:Equatable {
        let location,text,name,type,argument,cron,event,timeout,interval:String
        let argumentConfigured,panel:Bool
        let automation:NativeScriptAutomationForm
        let panelPresentation:PanelPresentationDraft
        static func ==(lhs:Self,rhs:Self)->Bool {
            guard lhs.argumentConfigured==rhs.argumentConfigured,lhs.panel==rhs.panel,lhs.automation==rhs.automation,lhs.panelPresentation==rhs.panelPresentation else{return false}
            // Source and parameter drafts preserve exact UTF-8 input, including
            // canonically equivalent Unicode spellings with different bytes.
            return zip([lhs.location,lhs.text,lhs.name,lhs.type,lhs.argument,lhs.cron,lhs.event,lhs.timeout,lhs.interval],
                       [rhs.location,rhs.text,rhs.name,rhs.type,rhs.argument,rhs.cron,rhs.event,rhs.timeout,rhs.interval])
                .allSatisfy{$0.0.utf8.elementsEqual($0.1.utf8)}
        }
        var digest:String {
            let values=[location,text,name,type,argument,cron,event,timeout,interval,argumentConfigured ? "1":"0",panel ? "1":"0"]+automation.exactStrings+panelPresentation.exactStrings
            var bytes=Data(String(values.count).utf8)+Data(":".utf8)
            for value in values{bytes += Data(String(value.utf8.count).utf8)+Data(":".utf8)+Data(value.utf8)}
            return NativeDigest.hash(bytes).hex
        }
    }
    unowned let workspace:NativeAppWorkspace
    weak var logbook:NativeAppLogbook?
    @Published var location=""
    @Published var fetchMode: NativeRemoteFetchMode = .automatic
    @Published var editorText=""
    @Published var name="原生腳本"
    @Published var type="generic"
    @Published var argument=""
    @Published var argumentConfigured=false
    @Published var cronexp="* * * * *"
    @Published var eventName="network-changed"
    @Published var timeout="5"
    @Published var asPanel=false
    @Published var panelInterval="600"
    @Published var panelPresentation=PanelPresentationDraft()
    @Published var automationForm=NativeScriptAutomationForm()
    @Published private(set) var readinessEntries:[String]=[]
    @Published private(set) var dnsReadinessEntries:[String]=[]
    @Published private(set) var readinessInfo="尚未讀取目前有效配置的就緒入口；讀取清單不會執行探測"
    private var readinessContext:(editor:NativeEditorController,identity:String)?
    @Published private(set) var creatingSource=false
    @Published var selectedID:UUID? {didSet{if selectedID != oldValue{invalidateOutput()}}}
    @Published var candidate:Candidate? {didSet{if candidateOutputIdentity(candidate) != candidateOutputIdentity(oldValue){invalidateOutput()}}}
    @Published var input="{}"
    @Published var reveal=false
    @Published var resultReveal=false
    @Published var busy=false
    @Published var status="取得、採用與執行啟用分開；既有模組不會自動執行"
    @Published var failure:String?
    @Published var run:NativeScriptRunReceipt?
    @Published private(set) var outputState:NativeScriptRunOutputState = .empty
    var result:Data{currentOutputSnapshot?.result ?? Data()}
    var logs:Data{currentOutputSnapshot?.logs ?? Data()}
    var outputDisplaySourceID:UUID? {
        // Real execution may legitimately use a selected old active source
        // while a different unadopted candidate is present. Show its own source.
        if let context=outputContext,(try? requireOutputScope(context.scope,owner:context.owner,checkCancellation:false)) != nil{return context.scope.source.id}
        return candidate?.record.id ?? selected?.id
    }
    // The visible guard also covers editor replacements which do not invoke
    // documentChanged (version commit/restore/failed rollback context).
    var visibleOutputState:NativeScriptRunOutputState {
        guard let context=outputContext,(try? requireOutputScope(context.scope,owner:context.owner,checkCancellation:false)) != nil else{return .empty}
        if case .ready(let snapshot)=outputState {
            guard let run,snapshot.matches(run),snapshot.receipt.definition.sourceID==context.scope.source.id else{return .empty}
        }
        return outputState
    }
    var currentOutputSnapshot:NativeScriptRunOutputSnapshot? {
        if case .ready(let snapshot)=visibleOutputState{return snapshot};return nil
    }
    private struct ScriptOutputOwner {
        let client:NativeRuntimeClient,root:NativeDirectoryPin
    }
    private final class OutputContext {
        let scope:NativeScriptRunOutputScope
        weak var editor:NativeEditorController?
        var owner:ScriptOutputOwner?
        init(scope:NativeScriptRunOutputScope,editor:NativeEditorController){self.scope=scope;self.editor=editor}
    }
    private var outputContext:OutputContext?,outputGeneration=UUID(),runOwner:ScriptOutputOwner?
    private func candidateOutputIdentity(_ value:Candidate?)->NativeScriptRunOutputSource? {
        value.flatMap{try? .candidate(record:$0.record,version:$0.version,bytes:$0.bytes,editorDigest:$0.editorDigest,basis:$0.basis)}
    }
    private func invalidateOutput(){outputGeneration=UUID();outputContext=nil;outputState = .empty;resultReveal=false}
    private func currentOutputScope(for source:NativeScriptRunOutputSource)throws->NativeScriptRunOutputScope {
        let current:NativeScriptRunOutputSource
        switch source {
        case .selected:
            guard let selected else{throw NativeScriptRunOutputFailure.scopeExpired};current = .selected(id:selected.id)
        case .candidate:
            guard let candidate,fresh,let candidateSource=candidateOutputIdentity(candidate) else{throw NativeScriptRunOutputFailure.scopeExpired};current=candidateSource
        }
        return .init(epoch:epoch,generation:outputGeneration,editor:ObjectIdentifier(workspace.editor),basis:try workspace.overlays.identity(manifest:workspace.activeManifest),
                     root:try NativeFiles.directory(workspace.dataRoot),source:current)
    }
    private func requireOutputScope(_ scope:NativeScriptRunOutputScope,owner:ScriptOutputOwner?,checkCancellation:Bool=true)throws {
        if checkCancellation{try Task.checkCancellation()}
        guard let outputContext,outputContext.scope==scope,outputContext.editor === workspace.editor else{throw NativeScriptRunOutputFailure.scopeExpired}
        try scope.verify(currentOutputScope(for:scope.source),ownerValid:owner.map{!$0.client.isInvalidated && $0.root==scope.root} ?? true)
    }
    @Published private(set) var moduleStopOutcomes:[UUID:String]=[:]
    private(set) var moduleStopReplies:[NativeScriptReply]=[]
    private var moduleStopUnresolved:Set<UUID>=[]
    private var lastLogbookTraceHadActivity=false
    private var task:Task<Void,Never>?,session:HTTPTransportSession?,transfer:Task<HTTPResult,Error>?,client:NativeRuntimeClient?
    private var epoch=UUID()
    private var logbookReadback:Task<Void,Never>?
    private var logbookReadbackID:UUID?,logbookReadbackClosing=false
    var logbookReadbackOperationID:UUID?{logbookReadbackID}
    var logbookReadbackBusy:Bool{logbookReadback != nil}
    private var logbookReadbackClient:NativeRuntimeClient?
    private(set) var logbookReadbackOriginalJoinReturned=true
    private(set) var lastJoinedLogbookReadbackID:UUID?
    private var logbookSourceSession:UUID?,logbookSourceCursor:UInt64=0
    private(set) var traceMaximumEnvelopeBytes=0
    private(set) var traceReadPageCount=0
    var logbookReadbackJoined:Bool{logbookReadback==nil && logbookReadbackOriginalJoinReturned}
    var logbookReadbackClientAbsent:Bool{client==nil && logbookReadbackClient==nil}
    private var editorBaseline:EditorDraft?
    private var runtimeEnabled:Set<UUID>=[]
    private var ownerScriptsMayBeActive=false
    var observedRuntimeEnabled:Set<UUID>{runtimeEnabled}
    private struct LifecyclePending {
        let header:NativeScriptLifecycleHeader,preparation:UUID,root:NativeDirectoryPin,descriptor:NativeSnapshotDescriptor,owner:NativeRuntimeClient
        let editor:NativeEditorController,basis:String,epoch:UUID
        var coreSent=false
        var ownerEpoch:UUID?
    }
    private var lifecyclePending:LifecyclePending?
    var pendingLifecycleReference:(header:NativeScriptLifecycleHeader,id:UUID)?{lifecyclePending.map{($0.header,$0.preparation)}}
    private(set) var lifecyclePreparationEnvelopeMaximum=0
    private var panelBinding:NativeScriptBinding?
    private var panelConfigurationScope:NativeScriptPanelConfigurationScope?
    private var currentRunID:UUID?
    private struct CancellationRun {
        let id:UUID,definition:NativeScriptDefinition,binding:NativeScriptBinding?,mock:Bool
        func matches(_ receipt:NativeScriptRunReceipt)->Bool {
            receipt.id==id && receipt.definition==definition && receipt.binding==binding && receipt.mock==mock
        }
    }
    private var cancellationRun:CancellationRun?
    private var taskID:UUID?,taskFailure:(id:UUID,cancelled:Bool,message:String)?
    private var cancellationTask:Task<Void,Never>?
    private var cancellationJoinConfirmed=true
    // Ownership begins before the run/syntax request awaits. A lost reply is
    // retained independently of the UI Task or the presence of a run ID.
    private final class AdmissionResponsibility {
        let requestID:UUID,command:String,definition:NativeScriptDefinition,binding:NativeScriptBinding?,mock:Bool
        var run:CancellationRun?,cancelRequested=false,replyUnknown=true,owner:ScriptOutputOwner?
        init(_ request:NativeScriptRequest,definition:NativeScriptDefinition) {
            requestID=request.id;command=request.command;self.definition=definition
            mock=request.command=="syntax" || request.mock;binding=mock ? nil:request.binding
        }
    }
    private var admission:AdmissionResponsibility?
    private func admit(_ request:NativeScriptRequest,outputScope:NativeScriptRunOutputScope?=nil)async throws->(CancellationRun,AdmissionResponsibility) {
        try Task.checkCancellation()
        guard admission==nil,let definition=request.definition else{throw NativeRuntimeFailure("scriptAdmissionUnknown","原入場責任尚未確認；禁止新增或重送")}
        let owned=AdmissionResponsibility(request,definition:definition)
        admission=owned;cancellationJoinConfirmed=false
        do {
            // Capture the owner before control awaits, including lost replies.
            // A legitimate late admission must still be retained for cancellation.
            let received=try await callReturningOwner(request,verify:outputScope.map{scope in {[weak self] in
                guard let self else{throw NativeScriptRunOutputFailure.scopeExpired};try self.requireOutputScope(scope,owner:nil)
            }},verifyAfter:false,observed:{owned.owner=$0})
            let reply=received.reply
            guard reply.complete,let id=reply.admittedRunID ?? reply.receipt?.id,
                  reply.admittedRunID==nil || reply.receipt==nil || reply.admittedRunID==reply.receipt?.id else{throw NativeRuntimeFailure("scriptAdmissionUnknown","入場回覆遺失或身分有歧義；原責任保留，禁止重送")}
            let context=CancellationRun(id:id,definition:definition,binding:owned.binding,mock:owned.mock)
            guard reply.receipt.map({context.matches($0)}) ?? true else{throw NativeRuntimeFailure("scriptAdmissionUnknown","入場回覆完整來源／binding 不符；原責任保留")}
            owned.run=context;owned.replyUnknown=false;currentRunID=id;cancellationRun=context;runOwner=received.owner
            if outputScope==nil || outputScope.map({(try? requireOutputScope($0,owner:received.owner)) != nil})==true {
                if let receipt=reply.receipt{run=receipt}
            }
            return(context,owned)
        }catch{owned.replyUnknown=true;throw error}
    }
    private func finishAdmission(_ owned:AdmissionResponsibility) {
        guard admission === owned,!owned.cancelRequested,let expected=owned.run,let receipt=run,
              confirmsCancellationJoin(receipt,expected:expected) else{return}
        admission=nil;cancellationJoinConfirmed=true
        if currentRunID==expected.id{currentRunID=nil;cancellationRun=nil;runOwner=nil}
    }
    private func cancellationReply(_ command:String,runID:UUID)async throws->NativeScriptReply {
        var request=NativeScriptRequest(command);request.runID=runID
        let owned=admission?.owner ?? runOwner
        guard let client=owned?.client ?? client,!client.isInvalidated else{throw NativeRuntimeFailure("scriptOutcomeUnknown","原腳本連線已失效；回收尚未確認")}
        request.root=try owned?.root ?? NativeFiles.directory(workspace.dataRoot)
        var control=NativeControl("scripts",sessionID:client.sessionID);control.script=request
        let receipt:NativeRuntimeReceipt
        do{receipt=try await client.control(control)}catch{logbook?.scriptReply(request,reply:nil,session:client.sessionID,accepted:false);throw error}
        if receipt.script?.traceSourceSessionID==nil {logbook?.scriptReply(request,reply:receipt.script?.id==request.id ? receipt.script:nil,session:client.sessionID,accepted:receipt.successful && receipt.script?.id==request.id && receipt.script?.code==nil)}
        guard receipt.successful,let value=receipt.script,value.id==request.id,value.code==nil else{throw NativeRuntimeFailure(receipt.script?.code ?? receipt.code ?? "scriptOutcomeUnknown",receipt.script?.message ?? receipt.message ?? "腳本回收尚未確認")}
        return value
    }
    lazy var panelAdapter=NativeScriptPanelAdapter(loadStatic:{[weak self] in
        guard let self else{throw NativeUIFailure.stale}
        let configurations=try await self.workspace.modules.staticPanelConfigurations()
        let names=Dictionary(self.workspace.modules.state.modules.map{($0.id,$0.name)},uniquingKeysWith:{first,_ in first})
        return NativeScriptStaticPanelSnapshot(configurations:configurations,moduleNames:names)
    }){[weak self] reason in
        guard let self else{throw NativeRuntimeFailure("scriptPanelClosed","面板 owner 已離開")}
        return try await self.loadPanels(reason)
    }
    lazy var panelMenu=NativeScriptPanelMenu(adapter:panelAdapter)
    init(workspace:NativeAppWorkspace){self.workspace=workspace;editorBaseline=editorDraft}
    private var editorDraft:EditorDraft{.init(location:location,text:editorText,name:name,type:type,argument:argument,cron:cronexp,event:eventName,timeout:timeout,interval:panelInterval,argumentConfigured:argumentConfigured,panel:asPanel,automation:automationForm,panelPresentation:panelPresentation)}
    var hasEditedSource:Bool{editorBaseline != editorDraft}
    var state:NativeScriptState{workspace.editor.nativeScripts}
    var selected:NativeScriptRecord?{creatingSource ? nil:(state.records.first{$0.id==selectedID} ?? state.records.first)}
    var selectedModuleID:UUID?{selected?.moduleID}
    var selectedIsModuleLinked:Bool{selected?.moduleID != nil || selected?.moduleScriptName != nil}
    private func requireIndependentSource(_ record:NativeScriptRecord?)throws {
        guard record?.moduleID==nil && record?.moduleScriptName==nil else{
            throw NativeProductFailure.message("此腳本由模組管理；來源、參數與版本請回原模組修改，目前輸入及有效版本保留")
        }
    }
    private func requireParameterEditing()throws {
        try requireIndependentSource(selected)
        guard !busy,candidate==nil else{throw NativeProductFailure.message("請先撤回候選或等待目前操作，再修改參數")}
    }
    func setTriggerType(_ value:String)throws {
        try requireParameterEditing()
        guard ["generic","cron","event"].contains(value) else{throw NativeProductFailure.message("觸發方式無效")}
        type=value;if value != "generic"{asPanel=false}
    }
    func setPanelEnabled(_ value:Bool)throws {
        try requireParameterEditing()
        guard !value || type=="generic" else{throw NativeProductFailure.message("資訊面板需使用一般腳本")}
        asPanel=value
        if value{panelPresentation.configured=true}
    }
    func configurePanelPresentation()throws {
        try requireParameterEditing()
        guard type=="generic",asPanel else{throw NativeProductFailure.message("請先選擇一般腳本並作為資訊面板")}
        panelPresentation.configured=true
    }
    func setPanelTitleProvided(_ value:Bool)throws {try configurePanelPresentation();panelPresentation.titleProvided=value}
    func setPanelContentProvided(_ value:Bool)throws {try configurePanelPresentation();panelPresentation.contentProvided=value}
    func setPanelStyleProvided(_ value:Bool)throws {try configurePanelPresentation();panelPresentation.styleProvided=value}
    func setPanelIconProvided(_ value:Bool)throws {try configurePanelPresentation();panelPresentation.iconProvided=value}
    func setPanelIconColorProvided(_ value:Bool)throws {try configurePanelPresentation();panelPresentation.iconColorProvided=value}
    func beginNewSource()throws {
        guard candidate==nil,!busy,!hasEditedSource else{throw NativeProductFailure.message("請先預覽並採用目前編輯，或明示放棄修改，再新增腳本")}
        creatingSource=true;selectedID=nil;location="";editorText="";name="新腳本";type="generic"
        argument="";argumentConfigured=false;cronexp="* * * * *";eventName="network-changed";timeout="5";asPanel=false;panelInterval="600"
        automationForm=NativeScriptAutomationForm();panelPresentation=PanelPresentationDraft()
        editorBaseline=editorDraft;failure=nil;status="正在新增腳本；取得或編輯來源後先預覽，尚未建立來源版本"
        invalidateOutput()
    }
    func selectSource(_ id:UUID)throws {
        guard candidate==nil,!busy,!hasEditedSource,let record=state.records.first(where:{$0.id==id}),let version=record.current else{throw NativeProductFailure.message("請先預覽並採用目前編輯，或明示放棄修改，再選擇來源")}
        let bytes=try workspace.editor.moduleSourceBytes(version.source)
        guard let text=String(data:bytes,encoding:.utf8) else{throw NativeProductFailure.message("來源不是完整 UTF-8；保留原來源版本")}
        invalidateOutput()
        creatingSource=false;selectedID=id;name=record.name;location=record.origin;editorText=text;type=version.options.type
        argumentConfigured=version.options.argument != nil;argument=version.options.argument ?? "";cronexp=version.options.cronexp ?? "* * * * *"
        eventName=version.options.eventName ?? "network-changed";timeout=String(version.options.timeout)
        asPanel=version.options.automation?.panel==true;panelInterval=String(version.options.automation?.panelInterval ?? 600)
        panelPresentation=PanelPresentationDraft(version.options.automation?.presentation)
        automationForm=NativeScriptAutomationForm(version.options.automation)
        editorBaseline=editorDraft;failure=nil;status="已載入完整來源及參數；編輯與預覽不會變更已啟用版本"
    }
    func showModuleSource()throws {
        guard !hasUnsubmitted,let id=selectedModuleID,workspace.modules.owns(id) else{
            throw NativeProductFailure.message("請先處理目前輸入；原模組須仍在同一設定檔，來源與版本保留")
        }
        guard workspace.modules.select(id) else{throw NativeProductFailure.message(workspace.modules.failure ?? "模組仍有未處理輸入")}
        workspace.tideway.selectedTab = .more
    }
    func discardEditorChanges()throws {
        guard candidate==nil,!busy,let old=editorBaseline else{throw NativeProductFailure.message("請先撤回候選，再放棄未預覽修改")}
        location=old.location;editorText=old.text;name=old.name;type=old.type;argument=old.argument;argumentConfigured=old.argumentConfigured
        cronexp=old.cron;eventName=old.event;timeout=old.timeout;panelInterval=old.interval;asPanel=old.panel
        automationForm=old.automation;panelPresentation=old.panelPresentation
        failure=nil;status="已明示放棄未預覽修改；來源版本與執行啟用保持"
        workspace.reconcileResolvedScriptDraftFailure()
    }
    var hasUnsubmitted:Bool{candidate != nil || busy || hasEditedSource}
    var fresh:Bool{candidate.map{$0.basis==(try? basis()) && $0.editorDigest==editorDraft.digest} ?? false}
    var readinessPolicies:[String]{workspace.scriptBroker.savedPolicyNames}
    func clearNetworkConditions(){automationForm.conditions=[]}
    func clearReadiness(){let empty=NativeScriptAutomationForm();automationForm.readinessKind=empty.readinessKind;automationForm.readinessTarget=empty.readinessTarget;automationForm.readinessPolicy=empty.readinessPolicy;automationForm.readinessTimeout=empty.readinessTimeout}
    func reloadReadinessContext()async throws {
        let editor=workspace.editor,identity=try workspace.overlays.identity(manifest:workspace.activeManifest)
        let candidate=try await workspace.overlays.scriptBrokerCandidate(workspace.overlays.state)
        guard candidate.blockers.isEmpty else{throw NativeProductFailure.message("有效配置仍有阻擋；先修正覆寫與來源，再讀取就緒入口")}
        let listeners=try NativeScriptAutomationForm.entries(candidate.source.bytes,dns:false),dns=try NativeScriptAutomationForm.entries(candidate.source.bytes,dns:true)
        guard editor === workspace.editor,try workspace.overlays.identity(manifest:workspace.activeManifest)==identity else{throw NativeUIFailure.stale}
        readinessContext=(editor,identity);readinessEntries=listeners;dnsReadinessEntries=dns
        readinessInfo="已讀取有效配置：TCP 入口 \(listeners.count) 個、DNS 路由入口 \(dns.count) 個；實際歸屬與就緒仍須由目前核心驗證"
    }
    private func verifyReadinessChoice(_ readiness:NativeScriptReadiness)throws {
        if readiness.kind=="http" {
            guard let policy=readiness.policy,readinessPolicies.contains(policy) else{throw NativeProductFailure.message("找不到已選用的具名連線策略；原值保留，請到腳本連線策略配置或選取現有策略")}
            return
        }
        guard let context=readinessContext,context.editor === workspace.editor,
              context.identity==(try? workspace.overlays.identity(manifest:workspace.activeManifest)) else{throw NativeProductFailure.message("就緒入口清單尚未讀取或已過期；請先讀取目前有效配置，原資料保留")}
        let dns=readiness.kind=="dns",entries=dns ? dnsReadinessEntries:readinessEntries
        if let target=readiness.target,!target.isEmpty,(!dns || target.contains("://")) {
            let endpoint=try NativeScriptAutomationForm.endpoint(target,dns:dns)
            guard entries.contains(endpoint) else{throw NativeProductFailure.message("有效配置找不到指定的核心 loopback TCP／DNS 路由入口；原值保留，不會自動新增入口")}
        }else{guard entries.count==1 else{throw NativeProductFailure.message(dns ? "核心 DNS 路由入口不唯一或尚未配置；請指定既有 dns://本機入口/網域":"核心 TCP 入口不唯一或尚未配置；請指定既有本機入口，空值只適用唯一候選")}}
    }
    private func basis()throws->String {
        guard let snapshot=workspace.editor.snapshot,let metadata=workspace.editor.metadata else{throw NativeUIFailure.stale}
        return NativeDigest.hash(snapshot.source.bytes+(try NativeWire.canonical(metadata))).hex
    }
    private func options(base:NativeScriptOptions?=nil)throws->NativeScriptOptions {
        var value=base ?? NativeScriptOptions();value.type=type;value.argument=argumentConfigured ? argument:nil;value.cronexp=type=="cron" ? cronexp:nil;value.eventName=type=="event" ? eventName:nil
        guard let duration=Double(timeout) else{throw NativeProductFailure.message("timeout 無效")};value.timeout=duration
        let baseline=base == nil ? NativeScriptAutomationForm():(editorBaseline?.automation ?? NativeScriptAutomationForm())
        value.automation=try automationForm.applying(value.automation,baseline:baseline,type:type,event:eventName,triggerChanged:base.map{$0.type != type || (type=="event" && $0.eventName != eventName)} ?? true)
        let old=[baseline.readinessKind,baseline.readinessTarget,baseline.readinessPolicy,baseline.readinessTimeout]
        let current=[automationForm.readinessKind,automationForm.readinessTarget,automationForm.readinessPolicy,automationForm.readinessTimeout]
        if !zip(old,current).allSatisfy({$0.0.utf8.elementsEqual($0.1.utf8)}),let readiness=value.automation?.readiness{try verifyReadinessChoice(readiness)}
        if asPanel {
            guard type=="generic",let interval=Double(panelInterval),interval.isFinite,(0...86400).contains(interval) else{throw NativeProductFailure.message("資訊面板需使用一般腳本，刷新間隔為 0…86400 秒")}
            var automation=value.automation ?? NativeScriptAutomationOptions();automation.panel=true;automation.panelInterval=interval;automation.presentation=try panelPresentation.presentation();value.automation=automation
        }else {
            if value.automation?.panel==true{value.automation?.panel=false}
            value.automation?.presentation=nil
        }
        try value.verify();if type=="cron"{_ = try CronExpression(cronexp)};return value
    }
    func perform(_ action:@escaping @MainActor () async throws->Void) {
        guard !busy,cancellationTask==nil,admission==nil,!workspace.modules.busy else{return};busy=true;failure=nil;taskFailure=nil
        let id=UUID();taskID=id
        task=Task {
            defer{self.busy=self.cancellationTask != nil;self.task=nil;self.taskID=nil;self.workspace.reconcileResolvedScriptDraftFailure()}
            do{try await action()}
            catch{let message=NativeProductEnvironment.displayError(error);self.taskFailure=(id,error is CancellationError,message);self.failure=message}
        }
    }
    private func candidate(_ bytes:Data,origin:String,target:NativeScriptRecord?=nil)throws {
        try requireIndependentSource(target)
        guard !bytes.isEmpty,bytes.count<=4*1024*1024,String(data:bytes,encoding:.utf8) != nil else{throw NativeProductFailure.message("腳本需 UTF-8，完整原文最多4MiB")}
        let source=NativeModuleSourceRef(origin:origin,role:"nativeScriptSource",bytes:bytes)
        let version=NativeScriptVersion(source:source,options:try options(base:target?.current?.options),dependencyDigest:NativeDigest.hash(Data(origin.utf8)).hex)
        var record=target ?? NativeScriptRecord(name:name,origin:origin,version:version);record.name=name
        candidate=Candidate(record:record,version:version,bytes:bytes,basis:try basis(),editorDigest:editorDraft.digest);reveal=false;resultReveal=false;status="完整原文候選保留；先隔離語法檢查，再手動採用"
    }
    func fetch()async throws {
        try requireIndependentSource(selected)
        guard candidate==nil else{throw NativeProductFailure.message("先撤回或採用現有候選")}
        let token=epoch,original=try basis()
        let bytes:Data,origin:String
        if let url=URL(string:location),["http","https"].contains(url.scheme ?? ""),url.host != nil,url.user==nil,url.password==nil {
            let route=try NativeRemoteFetch.resolve(mode:fetchMode,url:url,runningCoreHTTPPort:NativeRemoteFetch.runningCoreHTTPPort(in:workspace))
            let session=try HTTPTransport.session(endpoint:route.endpoint,redirects:true,cookies:false,timeout:20);self.session=session
            let operation=Task{try await HTTPTransport.request(session:session,url:url,limit:4*1024*1024)};transfer=operation
            defer{session.invalidateAndCancel();self.session=nil;transfer=nil}
            let value:HTTPResult
            do{value=try await operation.value}
            catch{throw NativeRemoteFetch.wrapTransportError(error,route:route)}
            guard (200...299).contains(value.status) else{throw NativeProductFailure.message("取得腳本來源失敗（HTTP \(value.status)，路徑：\(route.description)）")};bytes=value.data;origin=url.absoluteString
        }else {
            let url=location.hasPrefix("file:") ? URL(string:location):URL(fileURLWithPath:location)
            guard let url,url.isFileURL,url.path.hasPrefix("/"),["js","mjs","cjs","txt"].contains(url.pathExtension.lowercased()),
                  try FileManager.default.attributesOfItem(atPath:url.path)[.type] as? FileAttributeType == .typeRegular else{throw NativeProductFailure.message("本地來源需明示的一般腳本檔；禁止私鑰／材料檔與連結")}
            bytes=try Data(contentsOf:url);origin=url.absoluteString
        }
        try Task.checkCancellation();guard token==epoch,original==(try basis()) else{throw NativeUIFailure.stale}
        try candidate(bytes,origin:origin,target:selected.flatMap{$0.origin==origin ? $0:nil})
    }
    func previewEditor()throws {
        try requireIndependentSource(selected)
        guard candidate==nil else{throw NativeProductFailure.message("先撤回或採用候選")}
        let record=selected;try candidate(Data(editorText.utf8),origin:record?.origin ?? "local-editor://"+UUID().uuidString,target:record)
    }
    func choose()async throws {
        try requireIndependentSource(selected)
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        guard await panel.begin() == .OK,let url=panel.url else{return};location=url.absoluteString;try await fetch()
    }
    private func connection()async throws->NativeRuntimeClient {
        let next=try await workspace.runtime.toolConnection();client=next;return next
    }
    private func call(_ request:NativeScriptRequest)async throws->NativeScriptReply {
        try await callReturningOwner(request).reply
    }
    private func callReturningOwner(_ request:NativeScriptRequest,verify:(()throws->Void)?=nil,verifyAfter:Bool=true,
                                    observed:((ScriptOutputOwner)->Void)?=nil)async throws->(reply:NativeScriptReply,owner:ScriptOutputOwner) {
        try verify?()
        let next=try await connection();try verify?()
        let owner=ScriptOutputOwner(client:next,root:try NativeFiles.directory(workspace.dataRoot));observed?(owner)
        let reply=try await sendScript(request,owner:owner)
        if verifyAfter{try verify?()}
        return(reply,owner)
    }
    private func ownedCall(_ request:NativeScriptRequest,owner:ScriptOutputOwner)async throws->NativeScriptReply {
        guard !owner.client.isInvalidated else{throw NativeRuntimeFailure("scriptOutcomeUnknown","原輸出 owner 已失效；不重新連線或重送")}
        return try await sendScript(request,owner:owner)
    }
    private func sendScript(_ request:NativeScriptRequest,owner:ScriptOutputOwner)async throws->NativeScriptReply {
        let next=owner.client;var request=request;request.root=owner.root
        var control=NativeControl("scripts",sessionID:next.sessionID);control.script=request
        let receipt:NativeRuntimeReceipt
        do{receipt=try await next.control(control)}catch{logbook?.scriptReply(request,reply:nil,session:next.sessionID,accepted:false);throw error}
        let accepted=receipt.successful && receipt.script?.id==request.id && receipt.script?.code==nil
        if receipt.script?.traceSourceSessionID==nil {logbook?.scriptReply(request,reply:receipt.script?.id==request.id ? receipt.script:nil,session:next.sessionID,accepted:accepted)}
        // Start the background journal reader only after explicit activation.
        // Syntax/upload may precede Core apply, which retires that script owner;
        // an early reader must not race the next owner initialization.
        else if !runtimeEnabled.isEmpty {startLogbookReadback(next)}
        guard accepted,let value=receipt.script else{throw NativeRuntimeFailure(receipt.script?.code ?? receipt.code ?? "scriptOutcomeUnknown",receipt.script?.message ?? receipt.message ?? "腳本操作尚未確認；禁止重送")}
        return value
    }
    private func upload(_ definition:NativeScriptDefinition,bytes:Data,verify:(()throws->Void)?=nil)async throws {
        var begin=NativeScriptRequest("begin");begin.definition=definition;let id=begin.id;let admitted=try await callReturningOwner(begin,verify:verify).reply;guard admitted.nextOffset==0 else{throw NativeUIFailure.stale}
        var offset=0
        while offset<bytes.count {
            try Task.checkCancellation();var request=NativeScriptRequest("input");request.runID=id;request.offset=offset
            let end=min(bytes.count,offset+32768);request.data=bytes.subdata(in:offset..<end)
            guard try await callReturningOwner(request,verify:verify).reply.nextOffset==end else{throw NativeUIFailure.stale};offset=end
        }
        var seal=NativeScriptRequest("seal");seal.runID=id;guard try await callReturningOwner(seal,verify:verify).reply.complete else{throw NativeUIFailure.stale}
    }
    private func awaitRun(_ id:UUID)async throws->NativeScriptRunReceipt {
        while true {
            var query=NativeScriptRequest("query");query.runID=id
            let reply=try await call(query)
            if let receipt=reply.receipt{run=receipt;if receipt.finishedAt != nil{return receipt}}
            else {
                guard reply.automation.map({($0.active+$0.pending).contains{$0.runID==id}})==true else{throw NativeRuntimeFailure("scriptOutcomeUnknown","原 run 尚無回條；禁止重送")}
            }
            try Task.checkCancellation();try await Task.sleep(for:.milliseconds(30))
        }
    }
    private func awaitOutputRun(_ expected:CancellationRun,owner:ScriptOutputOwner,scope:NativeScriptRunOutputScope)async throws->NativeScriptRunReceipt {
        while true {
            try requireOutputScope(scope,owner:owner)
            var query=NativeScriptRequest("query");query.runID=expected.id
            let reply=try await ownedCall(query,owner:owner)
            try requireOutputScope(scope,owner:owner)
            if let receipt=reply.receipt {
                guard expected.matches(receipt),receipt.execution.map({$0.identity.runID==expected.id && $0.identity.scriptHash==expected.definition.rawSHA256 && $0.identity.revision==(expected.binding?.api.revision.savedRevision ?? 0)}) ?? true else{
                    throw NativeRuntimeFailure("scriptReceiptIdentity","原執行回條的完整 definition/binding/mock/run 不符；原責任保留")
                }
                run=receipt;if receipt.finishedAt != nil{return receipt}
            } else {
                guard reply.automation.map({($0.active+$0.pending).contains{$0.runID==expected.id}})==true else{throw NativeRuntimeFailure("scriptOutcomeUnknown","原 run 尚無回條；禁止重送")}
            }
            try requireOutputScope(scope,owner:owner)
            try await Task.sleep(for:.milliseconds(30))
            try requireOutputScope(scope,owner:owner)
        }
    }
    func syntaxCheck()async throws {
        guard let candidate,fresh else{throw NativeUIFailure.stale};let definition=try NativeScriptDefinition(record:candidate.record,version:candidate.version)
        try await upload(definition,bytes:candidate.bytes);guard fresh else{throw NativeUIFailure.stale}
        var request=NativeScriptRequest("syntax");request.definition=definition
        let (context,owned)=try await admit(request),id=context.id
        defer{finishAdmission(owned)}
        if owned.cancelRequested{throw CancellationError()};try Task.checkCancellation()
        let receipt=try await awaitRun(id);guard fresh,receipt.status=="success",receipt.execution?.childReaped==true,receipt.hostHTTPJoined else{throw NativeProductFailure.message("隔離語法檢查未通過："+receipt.status)}
        self.candidate?.syntax=receipt;status="隔離 JSC 語法檢查通過，真實 child 已回收；候選尚未採用"
    }
    func adopt()throws {
        guard let candidate,fresh,candidate.syntax?.status=="success" else{throw NativeProductFailure.message("需 fresh 隔離語法檢查")}
        try requireIndependentSource(candidate.record)
        try requireIndependentSource(state.records.first{$0.id==candidate.record.id})
        var next=state
        if let index=next.records.firstIndex(where:{$0.id==candidate.record.id}){next.records[index].name=candidate.record.name;next.records[index].versions.append(candidate.version);next.records[index].currentID=candidate.version.id}
        else{next.records.append(candidate.record)}
        try workspace.editor.installNativeScripts(next,materials:[try NativeProvidedAsset(id:candidate.version.source.id,bytes:candidate.bytes)],origins:[candidate.version.source])
        if candidate.version.options.automation?.panel != true{panelPresentation=PanelPresentationDraft()}
        creatingSource=false;selectedID=candidate.record.id;self.candidate=nil;location=candidate.record.origin;editorText=String(decoding:candidate.bytes,as:UTF8.self);editorBaseline=editorDraft;status="來源已採用；新程式碼需另行明示執行啟用，原配置 bytes 保留"
        workspace.reconcileResolvedScriptDraftFailure()
    }
    private func verifyAppliedModuleConfiguration(_ descriptor:NativeSnapshotDescriptor,manifest:NativeRuntimeManifest)throws {
        guard let snapshot=workspace.editor.snapshot,let metadata=workspace.editor.metadata,
              !workspace.editor.hasUnpreviewedInputs,workspace.editor.pendingPreview==nil,
              !workspace.overlays.hasUnsubmittedValue,
              descriptor.coreManifestDigest==manifest.manifestDigest,
              try descriptor.directory==NativeFiles.directory(URL(fileURLWithPath:metadata.workDirectory)),
              descriptor.sourceDigest==snapshot.source.digest.hex else{throw NativeProductFailure.message("目前文件、資產或核心組合尚未套用；請重新檢查並套用模組配置")}
        try descriptor.verifyRepresentation()
        let layers=workspace.overlays.state
        if layers.enabled {
            guard let confirmation=layers.confirmation,let proof=descriptor.composedProof,proof.confirmation==confirmation,
                  confirmation.sourceDigest==snapshot.source.digest.hex,try confirmation.definitionsDigest==layers.definitionsDigest,
                  confirmation.compositionDigest==manifest.manifestDigest,confirmation.effectiveDigest==descriptor.coreDigest else{
                throw NativeProductFailure.message("實際核心仍使用先前層配置；目前模組須重新預覽、確認並套用")
            }
        }else{guard descriptor.representation=="original-jsonc",descriptor.coreDigest==snapshot.source.digest.hex else{throw NativeUIFailure.stale}}
        let effective=descriptor.composedProof == nil ? nil:metadata.productData?.overlayResources
        if let effective {
            guard effective.originalSourceDigest==snapshot.source.digest.hex,try effective.definitionsDigest==layers.definitionsDigest,
                  effective.compositionDigest==manifest.manifestDigest,effective.effectiveDigest==descriptor.coreDigest else{throw NativeUIFailure.stale}
        }
        let references=effective?.assetReferences ?? metadata.productData?.assetReferences ?? []
        let selection=effective?.workDirectorySelection ?? metadata.productData?.workDirectorySelection
        guard descriptor.workDirectorySelection==selection,let resources=descriptor.resources else{throw NativeUIFailure.stale}
        for asset in descriptor.assets {
            guard let pointer=asset.pointer,let reference=references.first(where:{$0.pointer==pointer}),asset.confirmation==reference,
                  metadata.assets.contains(where:{$0.id==reference.id && $0.digest==asset.sha256 && $0.byteCount==Int(asset.byteCount) && $0.verification=="verifiedSuppliedSnapshot"}) else{throw NativeProductFailure.message("有效配置的公開資產授權或快照已變更；須重新套用")}
        }
        let outputs=(effective?.coreOutputs ?? metadata.productData?.coreOutputs ?? []).filter {output in resources.contains{$0.pointer==output.pointer && ["logOutput","cacheOutput"].contains($0.disposition)}}
        guard (descriptor.coreOutputs ?? [])==outputs else{throw NativeProductFailure.message("有效配置輸出位置已變更；須重新確認並套用")}
        // Script activation is an execution choice, not a core configuration
        // change. Compare the applied bytes/layer/resource vector above rather
        // than requiring the whole sidecar to remain equal after activation.
    }
    private func binding(requireModuleFreshness:Bool=false)async throws->NativeScriptBinding {
        await workspace.runtime.refresh()
        let next=try await connection()
        if workspace.runtime.unknownOperation==nil,
           !workspace.runtime.requiresCoreRecovery,
           workspace.runtime.receipt?.currentWorker?.alive != true || workspace.runtime.receipt?.currentWorker?.reaped == true {
            throw NativeProductFailure.message("代理核心尚未啟動；請先於總覽頁啟動代理核心後，再啟用腳本執行。")
        }
        guard workspace.runtime.unknownOperation==nil,!workspace.runtime.requiresCoreRecovery,let value=workspace.runtime.receipt,
              value.sessionID==next.sessionID,value.successful,let worker=value.currentWorker,worker.alive,!worker.reaped,
              let descriptor=workspace.runtime.resolvedEffectiveDescriptor(for:value),let id=value.currentSnapshotID ?? value.snapshotID,
              descriptor.revision.documentID==workspace.editor.snapshot?.revision.documentID,
              descriptor.revision.sourceDigest==workspace.editor.snapshot?.source.digest.hex,
              descriptor.coreDigest==worker.inputSHA256 else{throw NativeProductFailure.message("需同一原生文件的實際有效核心；草稿變更須先 check／套用")}
        if requireModuleFreshness{try verifyAppliedModuleConfiguration(descriptor,manifest:next.manifest)}
        return NativeScriptBinding(snapshotID:id,workerID:worker.instanceID,revision:descriptor.revision,sourceDigest:descriptor.coreDigest,manifestDigest:next.manifest.manifestDigest)
    }
    var requiresLifecyclePreparation: Bool {
        state.records.contains { $0.activation != nil } || !runtimeEnabled.isEmpty || ownerScriptsMayBeActive
    }
    var hasRetainedLifecycleResponsibility: Bool {
        lifecyclePending != nil || busy || admission != nil || !moduleStopUnresolved.isEmpty
    }
    func ensureNoRetainedLifecycleResponsibility() throws {
        guard lifecyclePending == nil, !busy, admission == nil, moduleStopUnresolved.isEmpty else {
            throw NativeRuntimeFailure("lifecyclePreparationRetained", "原準備／入場／停止責任未確認；先回讀或停止原owner")
        }
    }
    func discardLifecycleIfPending(for operationID: UUID, via owner: NativeRuntimeClient) async {
        guard let pending = lifecyclePending,
              pending.header.applyOperationID == operationID,
              !pending.coreSent else {
            return
        }
        guard pending.owner === owner, !owner.isInvalidated else {
            if pending.owner.isInvalidated {
                lifecyclePending = nil
            }
            return
        }
        var request = NativeScriptRequest("discardLifecycle")
        request.runID = pending.preparation
        request.root = pending.root
        var control = NativeControl("scripts", sessionID: owner.sessionID)
        control.script = request
        do {
            let receipt = try await owner.control(control)
            let accepted = receipt.successful && receipt.script?.id == request.id && receipt.script?.code == nil
            logbook?.scriptReply(request, reply: receipt.script, session: owner.sessionID, accepted: accepted)
            if (accepted && receipt.script?.complete == true) || (receipt.script?.code ?? receipt.code) == "lifecyclePreparationUnknown" {
                if lifecyclePending?.preparation == pending.preparation {
                    lifecyclePending = nil
                }
            }
        } catch {
            logbook?.scriptReply(request, reply: nil, session: owner.sessionID, accepted: false)
        }
    }
    // Separate from enable(): restore only an existing saved activation, even
    // when currentID now points at unconfirmed code. Preparing cannot execute.
    func prepareLifecycle(_ apply:NativeControl,descriptor:NativeSnapshotDescriptor,via owner:NativeRuntimeClient)async throws {
        guard lifecyclePending==nil,!busy,admission==nil,moduleStopUnresolved.isEmpty,let snapshotID=apply.snapshotID,
              descriptor.revision.documentID==workspace.editor.snapshot?.revision.documentID else{
            throw NativeRuntimeFailure("lifecyclePreparationRetained","原準備／入場／停止責任未確認；先回讀或停止原owner")
        }
        let original=try basis(),generation=epoch,editor=workspace.editor,root=try NativeFiles.directory(workspace.dataRoot)
        let records=state.records.filter{$0.activation != nil}.sorted{$0.id.uuidString<$1.id.uuidString}
        var versions:[NativeScriptVersion]=[],choices:[NativeScriptLifecycleChoice]=[],encoded:[Data]=[],items:[NativeScriptLifecycleItem]=[]
        func fresh()throws {
            guard editor === workspace.editor,original==(try basis()),generation==epoch,!owner.isInvalidated,
                  owner.manifest.manifestDigest==descriptor.coreManifestDigest else{throw NativeUIFailure.stale}
            try NativeFiles.verify(root)
        }
        for record in records {
            guard let activation=record.activation,let version=record.active else{throw NativeRuntimeFailure("lifecycleSavedChoice","舊保存choice找不到exact版本；不選current")}
            if record.moduleID != nil || record.moduleScriptName != nil {
                // Only a local view for the existing full source verifier. The
                // actual module must compile to this exact version; no metadata
                // is published and a newer version cannot stand in for it.
                var exact=record;exact.currentID=version.id
                try await workspace.modules.validateLinkedCurrent(exact,version:version);try fresh()
            }
            let choice=NativeScriptLifecycleChoice(activation:activation,definition:try .init(record:record,version:version));try choice.verify()
            let bytes=try NativeWire.canonical(choice),item=NativeScriptLifecycleItem(choice:choice,bytes:bytes);try item.verify()
            choices.append(choice);encoded.append(bytes);items.append(item);versions.append(version)
        }
        try fresh()
        try Task.checkCancellation()
        let header=try NativeScriptLifecycleHeader(operation:apply.operationID,snapshot:snapshotID,revision:descriptor.revision,manifest:owner.manifest.manifestDigest,items:items)
        var begin=NativeScriptRequest("prepareLifecycle");begin.data=try NativeWire.canonical(header)
        lifecyclePending=LifecyclePending(header:header,preparation:begin.id,root:root,descriptor:descriptor,owner:owner,editor:editor,basis:original,epoch:generation)
        client=owner
        var beginOwnerControlInvoked = false
        var beginOwnerExplicitlyRejected = false
        func send(_ input:NativeScriptRequest)async throws->NativeScriptReply {
            try fresh();var request=input;request.root=root
            var control=NativeControl("scripts",sessionID:owner.sessionID);control.script=request
            let length=try NativeWire.canonical(control).count
            guard length<=NativeWire.controlLimit else{throw NativeRuntimeFailure("controlTooLarge","局部生命週期頁超過64KiB；原批次保留")}
            lifecyclePreparationEnvelopeMaximum=max(lifecyclePreparationEnvelopeMaximum,length)
            if request.command=="prepareLifecycle" { beginOwnerControlInvoked = true }
            let receipt:NativeRuntimeReceipt
            do{receipt=try await owner.control(control)}catch{logbook?.scriptReply(request,reply:nil,session:owner.sessionID,accepted:false);throw error}
            let accepted=receipt.successful && receipt.script?.id==request.id && receipt.script?.code==nil
            logbook?.scriptReply(request,reply:receipt.script,session:owner.sessionID,accepted:accepted)
            if request.command=="prepareLifecycle",lifecyclePending?.preparation==begin.id,accepted {
                lifecyclePending?.ownerEpoch=receipt.ownerEpoch
            }
            guard accepted,let reply=receipt.script else{
                if request.command=="prepareLifecycle" { beginOwnerExplicitlyRejected = true }
                throw NativeRuntimeFailure(receipt.script?.code ?? receipt.code ?? "lifecyclePreparationUnknown",receipt.script?.message ?? receipt.message ?? "原準備回覆未知；不重送")
            }
            try fresh()
            return reply
        }
        let beginReply: NativeScriptReply
        do {
            beginReply = try await send(begin)
        } catch let err as NativeRuntimeFailure where !beginOwnerControlInvoked || beginOwnerExplicitlyRejected || err.code == "sessionMismatch" || err.code == "unavailable" {
            if lifecyclePending?.preparation == begin.id { lifecyclePending = nil }
            throw err
        } catch where !beginOwnerControlInvoked || beginOwnerExplicitlyRejected {
            if lifecyclePending?.preparation == begin.id { lifecyclePending = nil }
            throw error
        }
        guard beginReply.complete else {
            throw NativeRuntimeFailure("lifecyclePreparationUnknown","原批次begin未確認")
        }
        for index in choices.indices {
            try fresh();let source=try workspace.editor.moduleSourceBytes(versions[index].source)
            guard source.count==items[index].sourceByteCount,NativeWire.digest(source)==items[index].sourceSHA256 else{throw NativeUIFailure.stale}
            var start=NativeScriptRequest("lifecycleItemBegin");start.data=try NativeWire.canonical(NativeScriptLifecycleItemHeader(preparationID:begin.id,index:index,item:items[index]))
            guard try await send(start).nextOffset==0 else{throw NativeUIFailure.stale}
            let blob=encoded[index]+source;var offset=0
            while offset<blob.count {
                try Task.checkCancellation();let end=min(blob.count,offset+32768)
                var page=NativeScriptRequest("lifecycleItemInput");page.runID=start.id;page.offset=offset;page.data=blob.subdata(in:offset..<end)
                guard try await send(page).nextOffset==end else{throw NativeUIFailure.stale};offset=end
            }
            var seal=NativeScriptRequest("lifecycleItemSeal");seal.runID=start.id
            guard try await send(seal).complete else{throw NativeUIFailure.stale}
        }
        var commit=NativeScriptRequest("commitLifecycle");commit.runID=begin.id
        let reply=try await send(commit)
        guard reply.complete,let data=reply.data else{throw NativeRuntimeFailure("lifecycleBatchIncomplete","原完整批次未提交")}
        let proof=try NativeWire.decode(NativeScriptLifecycleReceipt.self,data)
        guard proof.preparationID==begin.id,proof.operationID==apply.operationID,proof.count==header.count,proof.itemsSHA256==header.itemsSHA256,
              proof.state=="prepared",Set(proof.restoredSources)==Set(choices.map{$0.definition.sourceID}) else{throw NativeRuntimeFailure("lifecycleBatchIncomplete","原完整count／digest／來源集合不符")}
        try fresh();await joinLogbookReadback();try fresh()
        status="原保存choice已完整準備；尚未代表原生啟用或事件執行成功"
    }
    func lifecycleValidateForSend(_ operation:UUID)throws {
        guard let pending=lifecyclePending,pending.header.applyOperationID==operation,!pending.owner.isInvalidated,
              pending.editor === workspace.editor,pending.basis==(try basis()),pending.epoch==epoch,
              pending.header.manifestDigest==pending.owner.manifest.manifestDigest,moduleStopUnresolved.isEmpty else{
            throw NativeRuntimeFailure("lifecyclePreparationUnknown","送Core前原授權集合／editor／basis已失效；原準備保留，不apply")
        }
        try NativeFiles.verify(pending.root)
    }
    // Only after synchronous preflight/journal succeeded, immediately before
    // the original Core call awaits. This does not create a new confirmation.
    func lifecycleWillSend(_ operation:UUID) {
        guard lifecyclePending?.header.applyOperationID==operation else{return}
        lifecyclePending?.coreSent=true
    }
    func lifecycleReadback(_ receipt:NativeRuntimeReceipt,via owner:NativeRuntimeClient)async {
        guard let pending=lifecyclePending,pending.owner === owner,!owner.isInvalidated else{return}
        do {
            guard pending.coreSent else {
                var request=NativeScriptRequest("queryLifecycle");request.runID=pending.preparation;request.root=pending.root
                var control=NativeControl("scripts",sessionID:owner.sessionID);control.script=request
                let original=try await owner.control(control)
                guard lifecyclePending?.preparation==pending.preparation,original.successful,let data=original.script?.data else{throw NativeRuntimeFailure("lifecyclePreparationUnknown","原準備仍未確認")}
                let proof=try NativeWire.decode(NativeScriptLifecycleReceipt.self,data)
                guard proof.preparationID==pending.preparation,proof.operationID==pending.header.applyOperationID,proof.itemsSHA256==pending.header.itemsSHA256 else{throw NativeUIFailure.stale}
                status="已回讀原未執行準備："+proof.state+"；先停止原owner再重新套用";return
            }
            var receipt=receipt
            if (receipt.originalOperationID ?? receipt.operationID) != pending.header.applyOperationID || receipt.script==nil {
                var query=NativeControl("query",sessionID:owner.sessionID);query.targetOperationID=pending.header.applyOperationID
                receipt=try await owner.control(query)
            }
            guard lifecyclePending?.preparation==pending.preparation,!owner.isInvalidated,
                  (receipt.originalSessionID ?? receipt.sessionID)==owner.sessionID,
                  (receipt.originalOperationID ?? receipt.operationID)==pending.header.applyOperationID,let reply=receipt.script,let data=reply.data else{
                throw NativeRuntimeFailure("lifecycleOutcomeUnknown","原session／operation回條尚未確認；只回讀")
            }
            try NativeFiles.verify(pending.root)
            let proof=try NativeWire.decode(NativeScriptLifecycleReceipt.self,data)
            guard proof.preparationID==pending.preparation,proof.operationID==pending.header.applyOperationID,proof.snapshotID==pending.header.snapshotID,
                  proof.count==pending.header.count,proof.itemsSHA256==pending.header.itemsSHA256 else{throw NativeUIFailure.stale}
            if reply.complete,proof.state=="closedEmpty" {runtimeEnabled=[];ownerScriptsMayBeActive=false;panelBinding=nil;syncPanelConfiguration();lifecyclePending=nil;status="初載／重載空授權集合已結束；之後啟用不補事件";return}
            if proof.state=="postCommitPending" {runtimeEnabled=[];panelBinding=nil;syncPanelConfiguration();status="Core已提交，原腳本批次仍銜接中；只回讀同一operation";return}
            guard reply.complete,proof.state=="dispatched",let binding=proof.binding,receipt.successful,!workspace.runtime.requiresCoreRecovery else{
                let preservedUntouchedPriorOwner = receipt.stage=="rejected"
                    && !receipt.successful
                    && proof.state=="failedBeforeDispatch"
                    && reply.joined
                    && receipt.scriptResponsibilityRetained != true
                    && receipt.currentWorker?.alive == true
                    && !workspace.runtime.requiresCoreRecovery
                if !preservedUntouchedPriorOwner {
                    runtimeEnabled=[];panelBinding=nil;syncPanelConfiguration()
                    if proof.state=="failedBeforeDispatch",reply.joined,receipt.scriptResponsibilityRetained != true {
                        ownerScriptsMayBeActive=false
                    }
                }
                failure=reply.code ?? "lifecycleOutcomeUnknown"
                status="Core與腳本結果分開："+(reply.message ?? "原事件結果未知，只回讀，不補送")
                if proof.state=="failedBeforeDispatch",reply.joined,receipt.scriptResponsibilityRetained != true {
                    if pending.header.count>0 {
                        // Preserve the original nonempty owner-retirement terminal.
                        lifecyclePending=nil
                    }else if pending.editor === workspace.editor,pending.basis==(try basis()),
                        NativeScriptLifecycleEmptyTerminal.matches(header:pending.header,preparationID:pending.preparation,sessionID:owner.sessionID,
                            ownerEpoch:pending.ownerEpoch,root:pending.root,currentRoot:try NativeFiles.directory(workspace.dataRoot),
                            editorEpoch:pending.epoch,currentEditorEpoch:epoch,receipt:receipt,reply:reply,proof:proof) {
                        lifecyclePending=nil
                        status="Core readiness仍UNKNOWN；原空腳本批次未派送且責任已結，不補送事件"
                    }
                };return
            }
            guard binding.api.snapshotID==pending.header.snapshotID,binding.api.revision==pending.header.revision,binding.manifestDigest==pending.header.manifestDigest,
                  binding.api.sourceDigest==pending.descriptor.coreDigest else{throw NativeUIFailure.stale}
            var query=NativeScriptRequest("query");query.root=pending.root
            var control=NativeControl("scripts",sessionID:owner.sessionID);control.script=query
            let observed=try await owner.control(control)
            guard lifecyclePending?.preparation==pending.preparation,observed.successful,let actual=observed.script,actual.complete,
                  Set(actual.activeSources)==Set(proof.restoredSources),Set(actual.automation?.enabled ?? [])==Set(proof.restoredSources) else{
                throw NativeRuntimeFailure("lifecycleRuntimeEnabledUnknown","原owner實際啟用集合未匹配；不以stored choice填入")
            }
            runtimeEnabled=Set(actual.activeSources);ownerScriptsMayBeActive = !runtimeEnabled.isEmpty;panelBinding=binding;syncPanelConfiguration();lifecyclePending=nil;failure=nil
            if !runtimeEnabled.isEmpty{startLogbookReadback(owner)}
            status="原保存版本已由同一原生owner銜接；事件已入場，腳本完成結果仍依原回條"
        }catch{runtimeEnabled=[];panelBinding=nil;syncPanelConfiguration();failure=NativeProductEnvironment.displayError(error);status="原腳本銜接回讀UNKNOWN；不重送"}
    }
    func lifecycleStopped(via owner:NativeRuntimeClient){if lifecyclePending?.owner === owner || lifecyclePending?.owner.isInvalidated == true{lifecyclePending=nil};runtimeEnabled=[];ownerScriptsMayBeActive=false;panelBinding=nil;syncPanelConfiguration()}
    func enable()async throws {
        guard candidate==nil,!hasEditedSource,let record=selected,let version=record.current else{throw NativeProductFailure.message("請先預覽並採用目前編輯，再明示啟用已保存版本")}
        if record.moduleID != nil || record.moduleScriptName != nil{try await workspace.modules.validateLinkedCurrent(record,version:version)}
        guard !moduleStopUnresolved.contains(record.id) else{throw NativeProductFailure.message("原來源停止收尾仍為 UNKNOWN；先回讀原 owner，禁止啟用新版本")}
        let linked=record.moduleID != nil || record.moduleScriptName != nil
        let definition=try NativeScriptDefinition(record:record,version:version),original=try basis(),token=epoch
        let bytes=try workspace.editor.moduleSourceBytes(version.source)
        try await upload(definition,bytes:bytes);let binding=try await binding(requireModuleFreshness:record.moduleID != nil || record.moduleScriptName != nil)
        guard original==(try basis()),token==epoch else{throw NativeUIFailure.stale}
        var request=NativeScriptRequest("activate");request.definition=definition;request.binding=binding
        let reply:NativeScriptReply
        do{reply=try await call(request)}catch{
            if linked{moduleStopUnresolved.insert(record.id);moduleStopOutcomes[record.id]="啟用操作未確認；原 owner 狀態／收尾 UNKNOWN"};throw error
        }
        if linked{runtimeEnabled=Set(reply.activeSources);if !runtimeEnabled.isEmpty{ownerScriptsMayBeActive=true}}
        guard reply.complete,(!linked || reply.activeSources.contains(record.id)),original==(try basis()),token==epoch else{
            if linked{moduleStopUnresolved.insert(record.id);moduleStopOutcomes[record.id]="原 owner 啟用回覆與 metadata 發佈未一致；待回讀"};throw NativeUIFailure.stale
        }
        var state=state;let index=state.records.firstIndex{$0.id==record.id}!;state.records[index].activation = .init(versionID:version.id,definitionDigest:try version.definitionDigest)
        do{try workspace.editor.installNativeScripts(state,materials:[],origins:[])}catch{
            if linked{moduleStopUnresolved.insert(record.id);moduleStopOutcomes[record.id]="原 owner 已回覆啟用；metadata 發佈失敗，待停止／回讀"};throw error
        }
        if linked{moduleStopOutcomes[record.id]=nil}
        runtimeEnabled=Set(reply.activeSources);ownerScriptsMayBeActive = !runtimeEnabled.isEmpty;panelBinding=binding;syncPanelConfiguration()
        if let client{startLogbookReadback(client)}
        status="明示啟用此來源／版本／參數；執行由原生 owner 管理"
    }
    func disable()async throws {
        if let id=selected?.moduleID {
            let stopped=await stopModuleSources(Set([id]),sourceIDs:Set([selected!.id]))
            try workspace.editor.installNativeScripts(stopped.state,materials:[],origins:[])
            moduleWorkspaceDidChange();status=stopped.message
            guard stopped.complete else{throw NativeProductFailure.message(stopped.message)};return
        }
        guard let record=selected else{return};var request=NativeScriptRequest("disable");request.sourceID=record.id
        let reply=try await call(request);guard reply.complete else{throw NativeUIFailure.stale}
        var state=state;state.records[state.records.firstIndex{$0.id==record.id}!].activation=nil
        try workspace.editor.installNativeScripts(state,materials:[],origins:[])
        runtimeEnabled=Set(reply.activeSources);ownerScriptsMayBeActive = !runtimeEnabled.isEmpty;syncPanelConfiguration()
        if runtimeEnabled.isEmpty{await joinLogbookReadback()}
        status=reply.joined ? "執行已停用，工作與 HTTP 已等待回收；舊結果保留":"此來源已停用；仍有原工作或 UNKNOWN 責任待回讀"
    }
    struct ModuleStopResult {let state:NativeScriptState,complete:Bool,message:String}
    private func moduleOwnerCall(_ request:NativeScriptRequest,owner:NativeRuntimeClient)async throws->NativeScriptReply {
        guard client === owner,!owner.isInvalidated else{throw NativeRuntimeFailure("moduleScriptOwnerUnknown","原腳本 owner 連線未確認；不建立替代 owner 宣稱已停")}
        var request=request;request.root=try NativeFiles.directory(workspace.dataRoot)
        var control=NativeControl("scripts",sessionID:owner.sessionID);control.script=request
        let receipt:NativeRuntimeReceipt
        do{receipt=try await owner.control(control)}catch{logbook?.scriptReply(request,reply:nil,session:owner.sessionID,accepted:false);throw error}
        let accepted=receipt.successful && receipt.script?.id==request.id && receipt.script?.code==nil
        logbook?.scriptReply(request,reply:receipt.script?.id==request.id ? receipt.script:nil,session:owner.sessionID,accepted:accepted)
        guard accepted,client === owner,!owner.isInvalidated,let reply=receipt.script else{throw NativeRuntimeFailure(receipt.script?.code ?? "moduleScriptStopUnknown",receipt.script?.message ?? "原 owner 停止回覆未確認")}
        moduleStopReplies.append(reply);return reply
    }
    func stopModuleSources(_ modules:Set<UUID>,sourceIDs:Set<UUID>?=nil)async->ModuleStopResult {
        var next=state
        let records=next.records.filter {record in record.moduleID.map(modules.contains)==true && (sourceIDs?.contains(record.id) ?? true) &&
            (record.activation != nil || runtimeEnabled.contains(record.id) || moduleStopUnresolved.contains(record.id))}
        guard !records.isEmpty else{return .init(state:next,complete:true,message:"此模組沒有待停止的腳本啟用責任")}
        let ids=Set(records.map(\.id));moduleStopReplies=[]
        if client == nil,
           runtimeEnabled.isDisjoint(with: ids),
           moduleStopUnresolved.isDisjoint(with: ids),
           workspace.runtime.receipt?.currentWorker?.alive != true,
           !workspace.runtime.requiresCoreRecovery,
           workspace.runtime.unknownOperation == nil,
           cancellationTask == nil,
           admission == nil {
            for record in records {
                if let index = next.records.firstIndex(where: { $0.id == record.id }) {
                    next.records[index].activation = nil
                }
            }
            return .init(state: next, complete: true, message: "核心未運行；已清除離線預先記錄的模組腳本啟用選擇")
        }
        guard cancellationTask==nil,admission==nil,let owner=client,!owner.isInvalidated else{
            for id in ids{moduleStopUnresolved.insert(id);moduleStopOutcomes[id]="原 owner 未確認；停止／收尾 UNKNOWN"}
            return .init(state:next,complete:false,message:"原 owner 未確認；啟用選擇與版本保留，停止／收尾 UNKNOWN")
        }
        var disabled=Set<UUID>(),confirmed=Set<UUID>(),initial:NativeScriptReply?
        do {
            initial=try await moduleOwnerCall(NativeScriptRequest("query"),owner:owner)
            guard initial?.complete==true else{throw NativeUIFailure.stale}
            for record in records {
                var request=NativeScriptRequest("disable");request.sourceID=record.id
                let reply=try await moduleOwnerCall(request,owner:owner)
                runtimeEnabled=Set(reply.activeSources)
                if !runtimeEnabled.isEmpty{ownerScriptsMayBeActive=true}
                guard reply.complete,!reply.activeSources.contains(record.id),reply.automation?.enabled.contains(record.id) != true else{throw NativeRuntimeFailure("moduleScriptStopUnknown","此來源停用尚未確認")}
                disabled.insert(record.id);moduleStopUnresolved.insert(record.id)
                next.records[next.records.firstIndex{$0.id==record.id}!].activation=nil
                moduleStopOutcomes[record.id]="原 owner 已停止此來源排程；收尾待確認"
            }
            let final=try await moduleOwnerCall(NativeScriptRequest("query"),owner:owner)
            guard final.complete else{throw NativeUIFailure.stale}
            runtimeEnabled=Set(final.activeSources)
            ownerScriptsMayBeActive = !runtimeEnabled.isEmpty
            var receipts:[UUID:NativeScriptRunReceipt]=[:]
            for id in Set((initial?.runIDs ?? [])+final.runIDs) {
                var query=NativeScriptRequest("query");query.runID=id
                let reply=try await moduleOwnerCall(query,owner:owner)
                guard reply.complete,let receipt=reply.receipt,receipt.id==id else{throw NativeRuntimeFailure("moduleScriptReceiptUnknown","原 run 回條不完整；停止結果保留")}
                if ids.contains(receipt.definition.sourceID){receipts[id]=receipt}
            }
            for id in disabled {
                let active=(final.automation?.active ?? [])+(final.automation?.pending ?? [])
                guard !final.activeSources.contains(id),final.automation?.enabled.contains(id) != true,!active.contains(where:{$0.scriptID==id}) else{continue}
                let own=receipts.values.filter{$0.definition.sourceID==id}
                let joined=own.allSatisfy{receipt in confirmsCancellationJoin(receipt,expected:.init(id:receipt.id,definition:receipt.definition,binding:receipt.binding,mock:receipt.mock))}
                let earlier=initial?.automation?.active.filter{$0.scriptID==id} ?? []
                // The global joined bit may be false because an unrelated
                // source is running. Only missing evidence for this source
                // keeps its cleanup unknown; pending intents never launched.
                guard joined,(final.joined || earlier.allSatisfy({receipts[$0.runID] != nil})) else{continue}
                confirmed.insert(id);moduleStopUnresolved.remove(id)
                moduleStopOutcomes[id]="此來源排程已停；原 run／HTTP／控制與回呼收尾已確認"
            }
        }catch{
            for id in ids.subtracting(disabled){moduleStopUnresolved.insert(id);moduleStopOutcomes[id]="停止回覆 UNKNOWN；啟用選擇保留"}
            failure=NativeProductEnvironment.displayError(error)
        }
        for id in disabled.subtracting(confirmed){moduleStopOutcomes[id]="此來源排程已停；原 run 或回呼收尾 UNKNOWN"}
        syncPanelConfiguration()
        if runtimeEnabled.isEmpty{await joinLogbookReadback()}
        let complete=confirmed==ids
        return .init(state:next,complete:complete,message:complete ? "此模組腳本已由原 owner 停止並確認收尾；其他來源保持":"模組停止未全部確認：\(disabled.count)/\(ids.count) 來源已停，\(confirmed.count)/\(ids.count) 收尾已確認；版本切換未發佈，UNKNOWN 保留，不自動重啟")
    }
    func activateLinkedModuleScripts(moduleID:UUID,onlyScriptNames:Set<String>?=nil)throws {
        if let onlyScriptNames,onlyScriptNames.isEmpty{return}
        var next=state
        var changed=false
        for index in next.records.indices where next.records[index].moduleID==moduleID {
            let record=next.records[index]
            if let onlyScriptNames,!onlyScriptNames.contains(record.moduleScriptName ?? ""){continue}
            guard workspace.modules.canEnableLinkedCurrent(record),let current=record.current else{continue}
            let activation=NativeScriptActivation(versionID:current.id,definitionDigest:try current.definitionDigest)
            if next.records[index].activation != activation {
                next.records[index].activation=activation
                changed=true
            }
        }
        if changed {
            try workspace.editor.installNativeScripts(next,materials:[],origins:[])
            moduleWorkspaceDidChange()
            status="已預先記錄模組關聯腳本的啟用選擇；啟動代理核心後將自動載入執行"
        }
    }
    func moduleWorkspaceDidChange() {
        if !hasEditedSource,candidate==nil,!busy,let id=selected?.id{try? selectSource(id)}
        syncPanelConfiguration()
        panelAdapter.staticSourcesChanged()
    }
    func execute(mock:Bool)async throws {
        guard candidate != nil || !hasEditedSource else{throw NativeProductFailure.message("請先預覽目前編輯；mock 使用候選，實際執行使用已明示啟用版本")}
        if !mock,selected?.active?.options.automation?.panel==true {
            throw NativeRuntimeFailure("scriptPanelUsesRefresh","資訊面板請使用「顯示 → 資訊面板」的重新整理按鈕；一般腳本才使用手動執行")
        }
        let definition:NativeScriptDefinition,bytes:Data
        if mock,let candidate {guard fresh else{throw NativeUIFailure.stale};definition=try NativeScriptDefinition(record:candidate.record,version:candidate.version);bytes=candidate.bytes}
        else{guard let record=selected,let version=mock ? record.current:record.active else{throw NativeProductFailure.message("目前程式碼未明示啟用")};definition=try NativeScriptDefinition(record:record,version:version);bytes=try workspace.editor.moduleSourceBytes(version.source)}
        invalidateOutput()
        let source:NativeScriptRunOutputSource
        if mock,let candidate,let identity=candidateOutputIdentity(candidate){source=identity}
        else{guard let record=selected else{throw NativeScriptRunOutputFailure.scopeExpired};source = .selected(id:record.id)}
        let scope=try currentOutputScope(for:source),display=OutputContext(scope:scope,editor:workspace.editor)
        outputContext=display
        let verify={try self.requireOutputScope(scope,owner:display.owner)}
        try verify()
        try await upload(definition,bytes:bytes,verify:verify)
        try verify()
        var request=NativeScriptRequest("run");request.definition=definition;request.mock=mock
        if mock{request.input=Data(input.utf8)}else{
            if let record=selected,record.moduleID != nil || record.moduleScriptName != nil {
                guard runtimeEnabled.contains(record.id),!moduleStopUnresolved.contains(record.id) else{throw NativeProductFailure.message("此來源未由目前 owner 確認啟用，或仍有 UNKNOWN 收尾；不能旁路執行")}
                if record.active?.id==record.currentID,workspace.modules.linkedCurrentBelongsToModule(record),let active=record.active{
                    try verify();try await workspace.modules.validateLinkedCurrent(record,version:active);try verify()
                }
            }
            let currentLinked=selected.map{$0.moduleID != nil && $0.active?.id==$0.currentID && workspace.modules.linkedCurrentBelongsToModule($0)} ?? false
            try verify();request.binding=try await binding(requireModuleFreshness:currentLinked);try verify()
        }
        try verify()
        let (context,owned)=try await admit(request,outputScope:scope),id=context.id
        defer{finishAdmission(owned)}
        guard let owner=owned.owner else{throw NativeRuntimeFailure("scriptOutcomeUnknown","原入場 owner/root 未確認；責任保留")}
        display.owner=owner
        if owned.cancelRequested{throw CancellationError()};try Task.checkCancellation()
        do {
            try verify();outputState = .reading(runID:id)
            let receipt=try await awaitOutputRun(context,owner:owner,scope:scope)
            try verify();run=receipt
            let snapshot=try await NativeScriptRunOutputCollector.collect(receipt,reader:{command,offset in
                var page=NativeScriptRequest(command);page.runID=id;page.offset=offset
                let reply=try await self.ownedCall(page,owner:owner)
                guard let data=reply.data,let nextOffset=reply.nextOffset else{throw NativeScriptRunOutputFailure.invalidPage}
                return .init(data:data,nextOffset:nextOffset,complete:reply.complete)
            },verify:verify)
            try verify();guard let run,snapshot.matches(run),context.matches(run) else{throw NativeScriptRunOutputFailure.scopeExpired}
            outputState = .ready(snapshot);resultReveal=false
            status=(mock ? "明示 mock":"實際隔離 JSC")+" · "+receipt.status+" · child已回收 "+String(receipt.execution?.childReaped ?? false)
        } catch {
            // A stale/invalidated owner cannot publish even an unavailable state.
            if (try? verify()) != nil {outputState = .unavailable(runID:id,message:NativeProductEnvironment.displayError(error))}
            throw error
        }
    }
    func withdraw(){candidate=nil;reveal=false;resultReveal=false;status="未採用候選已撤回；舊來源／執行啟用保持";workspace.reconcileResolvedScriptDraftFailure()}
    private func syncPanelConfiguration() {
        let configurations=NativeScriptPanelConfiguration.active(state.records,runtimeEnabled:runtimeEnabled)
        let scope=NativeScriptPanelConfigurationScope(configurations:configurations,binding:panelBinding)
        guard scope != panelConfigurationScope else{return}
        panelConfigurationScope=scope
        panelAdapter.replaceConfiguration(configurations:configurations)
    }
    // Read original durable run IDs independently of the visible page. Short
    // scheduled/Panel runs remain in the original owner receipts between reads.
    // No command here uploads, enables, dispatches or re-sends a script.
    private func readLogbookReceipts(_ original:NativeRuntimeClient)async throws {
        guard !original.isInvalidated,let logbook else{throw NativeRuntimeFailure("scriptTraceUnknown","原回讀連線或日誌已失效")}
        let root=try NativeFiles.directory(workspace.dataRoot)
        func query(after:UInt64,through:UInt64?=nil,digest:String?=nil,offset:Int?=nil)async throws->NativeScriptReply {
            var request=NativeScriptRequest("query");request.root=root;request.traceAfterSequence=after
            request.traceThroughSequence=through;request.traceSHA256=digest;request.traceOffset=offset
            var control=NativeControl("scripts",sessionID:original.sessionID);control.script=request
            let envelope=try await original.control(control,timeout:15,cancelOnTaskCancellation:true)
            let count=try NativeWire.canonical(envelope).count
            guard count<=NativeWire.controlLimit,envelope.successful,let reply=envelope.script,reply.id==request.id,reply.code==nil,reply.complete else{
                throw NativeRuntimeFailure("scriptTraceUnknown","原事件 readback／envelope 未確認")
            }
            traceMaximumEnvelopeBytes=max(traceMaximumEnvelopeBytes,count)
            return reply
        }
        lastLogbookTraceHadActivity=false
        for _ in 0..<64 {
            try Task.checkCancellation()
            let reply=try await query(after:logbookSourceCursor)
            guard let metadata=reply.tracePage,metadata.afterSequence==logbookSourceCursor,
                  metadata.byteCount>=2,metadata.byteCount<=16_384,NativeAutomationTraceCodec.validDigest(metadata.sha256) != nil,
                  metadata.throughSequence>=metadata.afterSequence,metadata.throughSequence<=metadata.lastPersistedSequence else{
                throw NativeRuntimeFailure("scriptTraceUnknown","原來源頁 metadata 不符")
            }
            logbook.sourceTraceStatus(metadata,projectionFailure:reply.traceFailureKind)
            if logbookSourceSession==nil {
                logbookSourceSession=metadata.sourceSessionID
                let confirmed=try await logbook.sourceTraceCursor(session:metadata.sourceSessionID)
                if confirmed != logbookSourceCursor {logbookSourceCursor=confirmed;continue}
            }
            guard logbookSourceSession==metadata.sourceSessionID else{throw NativeRuntimeFailure("scriptTraceUnknown","來源 journal session 改變；原位置保留")}
            if metadata.throughSequence==metadata.afterSequence {
                guard metadata.byteCount==2,metadata.sha256==NativeWire.digest(Data("[]".utf8)),metadata.afterSequence==metadata.lastPersistedSequence else{throw NativeRuntimeFailure("scriptTraceUnknown","原來源空頁 pin 不符")}
                return
            }
            lastLogbookTraceHadActivity=true
            var bytes=Data()
            repeat {
                try Task.checkCancellation()
                let chunk=try await query(after:metadata.afterSequence,through:metadata.throughSequence,digest:metadata.sha256,offset:bytes.count)
                guard let page=chunk.tracePage,page.sourceSessionID==metadata.sourceSessionID,page.afterSequence==metadata.afterSequence,
                      page.throughSequence==metadata.throughSequence,page.sha256==metadata.sha256,page.byteCount==metadata.byteCount,
                      page.offset==bytes.count,let data=page.data,data.count<=8192,page.nextOffset==bytes.count+data.count,
                      page.nextOffset<=metadata.byteCount,!data.isEmpty || page.complete else{
                    throw NativeRuntimeFailure("scriptTraceUnknown","原事件分頁 pin／offset 不符")
                }
                bytes.append(data);if page.complete{break}
            }while bytes.count<metadata.byteCount
            guard bytes.count==metadata.byteCount,NativeAutomationTraceCodec.digest(bytes)==metadata.sha256 else{
                throw NativeRuntimeFailure("scriptTraceUnknown","原事件完整 bytes／SHA 不符")
            }
            let records=try JSONDecoder().decode([NativeLogbookRecord].self,from:bytes)
            var sequence=metadata.afterSequence
            for record in records {
                guard record.sequence==sequence+1,record.context.sessionID==metadata.sourceSessionID,record.automationTrace != nil else{
                    throw NativeRuntimeFailure("scriptTraceUnknown","原事件 sequence／來源 session 不符")
                }
                sequence=record.sequence
            }
            guard sequence==metadata.throughSequence else{throw NativeRuntimeFailure("scriptTraceUnknown","原事件頁尾 sequence 不符")}
            try Task.checkCancellation()
            guard await logbook.acceptSourceTrace(records) else{throw NativeRuntimeFailure("scriptTraceUnknown","原事件持久配對未確認；不前移位置")}
            logbookSourceCursor=metadata.throughSequence;traceReadPageCount+=1
            if logbookSourceCursor>=metadata.lastPersistedSequence{return}
        }
        // A bounded turn yields to the owned readback loop; it does not lose
        // the original durable cursor or start new work.
    }
    func refreshLogbookTrace()async {
        guard !logbookReadbackClosing,logbookReadback==nil,logbook?.closed==false else{return}
        guard FileManager.default.fileExists(atPath:workspace.dataRoot.appendingPathComponent("native-automation-trace-binding-v1.json").path) else{return}
        let id=UUID();logbookReadbackID=id;logbookReadbackOriginalJoinReturned=false
        // Save this original Task before the first await, including hello.
        let original=Task{[weak self] in
            guard let self else{return}
            do {
                try Task.checkCancellation()
                let client=try await self.connection();self.logbookReadbackClient=client
                try Task.checkCancellation();try await self.readLogbookReceipts(client)
            }catch is CancellationError{return}
            catch{self.logbook?.scriptReadbackUnavailable()}
        }
        logbookReadback=original
        await original.value
        lastJoinedLogbookReadbackID=id
        if logbookReadbackID==id{logbookReadback=nil;logbookReadbackID=nil;logbookReadbackOriginalJoinReturned=true}
    }
    func resumeLogbookAfterCancelledClose(){logbookReadbackClosing=false}
    private func startLogbookReadback(_ original:NativeRuntimeClient) {
        guard !logbookReadbackClosing,logbook != nil,logbookReadback==nil else{return}
        logbookReadbackID=UUID();logbookReadbackClient=original;logbookReadbackOriginalJoinReturned=false
        logbookReadback=Task{[weak self] in
            guard let self else{return}
            while !Task.isCancelled {
                do {
                    try await self.readLogbookReceipts(original)
                    let hasActiveScript = self.lastLogbookTraceHadActivity
                        || self.admission != nil
                        || self.currentRunID != nil
                        || self.busy
                        || (self.run != nil && self.run?.finishedAt == nil)
                        || self.panelAdapter.states.contains(where: \.isLoading)
                    try await Task.sleep(for:.milliseconds(hasActiveScript ? 300 : 1500))
                }
                catch is CancellationError{return}
                catch{self.logbook?.scriptReadbackUnavailable();if original.isInvalidated{return};do{try await Task.sleep(for:.seconds(1))}catch{return}}
            }
        }
    }
    private func joinLogbookReadback()async {
        let original=logbookReadback,originalID=logbookReadbackID
        original?.cancel()
        if let original{await original.value;lastJoinedLogbookReadbackID=originalID}
        let originalClient=logbookReadbackClient
        logbookReadback=nil;logbookReadbackID=nil;logbookReadbackClient=nil;logbookReadbackOriginalJoinReturned=true
        if !Task.isCancelled, let originalClient, !originalClient.isInvalidated {
            do{try await readLogbookReceipts(originalClient)}catch{logbook?.scriptReadbackUnavailable()}
        }
    }
    private func loadPanels(_ reason:NativeScriptPanelLoadReason)async throws->[NativeScriptPanelReceipt] {
        let targets=panelAdapter.dynamicScriptIDs
        guard !targets.isEmpty else{return []}
        if case .explicitRefresh(let id)=reason,!targets.contains(id){return []}
        let token=epoch,configuration=panelConfigurationScope
        guard let expected=panelBinding,try await binding()==expected,token==epoch,configuration==panelConfigurationScope else{throw NativeRuntimeFailure("scriptPanelBindingExpired","目前配置／有效核心或已啟用面板版本已變更；需重新明示啟用")}
        var request=NativeScriptRequest("panels")
        switch reason{case .menuOpened:request.panelOpen=true;case .explicitRefresh(let id):request.panelOpen=false;request.sourceID=id}
        var reply=try await call(request)
        let deadline=Date().addingTimeInterval(305)
        var waitPolls=0
        while true {
            while reply.automation.map({($0.active+$0.pending).contains{targets.contains($0.scriptID)}})==true {
                guard token==epoch,panelBinding==expected,configuration==panelConfigurationScope,Date()<deadline else{throw NativeRuntimeFailure("scriptPanelUnknown","原面板結果仍待確認；保留上次內容")}
                waitPolls += 1
                let delayMs = waitPolls > 12 ? 500 : 250
                try await Task.sleep(for:.milliseconds(delayMs))
                var query=NativeScriptRequest("panels");query.panelOpen=false
                reply=try await call(query)
            }
            // The panels tuple precedes automation status in the owner reply.
            // A completion between them can pair old content with idle status.
            // Read the same owner's cache once after that quiescent status;
            // this is a pure poll, with no menu-open or refresh admission.
            guard token==epoch,panelBinding==expected,configuration==panelConfigurationScope,Date()<deadline else{throw NativeRuntimeFailure("scriptPanelUnknown","原面板結果仍待確認；保留上次內容")}
            var settled=NativeScriptRequest("panels");settled.panelOpen=false
            reply=try await call(settled)
            if reply.automation.map({($0.active+$0.pending).contains{targets.contains($0.scriptID)}}) != true {break}
        }
        guard token==epoch,panelBinding==expected,configuration==panelConfigurationScope,try await binding()==expected else{throw NativeRuntimeFailure("scriptPanelBindingExpired","回條返回後原完整配置／啟用面板版本已變更")}
        return reply.panels.filter{targets.contains($0.scriptID)}
    }
    func documentChanged(){invalidateOutput();epoch=UUID();candidate=nil;creatingSource=false;selectedID=nil;location="";editorText="";name="原生腳本";type="generic";argument="";argumentConfigured=false;cronexp="* * * * *";eventName="network-changed";timeout="5";asPanel=false;panelInterval="600";panelPresentation=PanelPresentationDraft();automationForm=NativeScriptAutomationForm();readinessContext=nil;readinessEntries=[];dnsReadinessEntries=[];readinessInfo="尚未讀取目前有效配置的就緒入口；讀取清單不會執行探測";editorBaseline=editorDraft;reveal=false;resultReveal=false;run=nil;runtimeEnabled=[];panelBinding=nil;panelConfigurationScope=nil;panelAdapter.replaceConfiguration(panelIDs:[])
        panelAdapter.staticSourcesChanged()
        if let record=state.records.first{do{try selectSource(record.id)}catch{failure=NativeProductEnvironment.displayError(error)}}
    }
    // Only the catch belonging to this exact UI operation may be replaced.
    // Other script/global errors and nonexplicit CancellationError stay visible.
    private func replaceCancellationFailure(_ message:String?,taskID:UUID?) {
        guard failure==nil || (taskFailure?.id==taskID && taskFailure?.cancelled==true && failure==taskFailure?.message) else{return}
        failure=message
    }
    private func confirmsCancellationJoin(_ receipt:NativeScriptRunReceipt,expected:CancellationRun)->Bool {
        guard expected.matches(receipt),receipt.finishedAt != nil,receipt.workerTermination == .yes,
              receipt.callbackCompletion == .yes,receipt.hostHTTPJoined,receipt.controlsJoined,
              let execution=receipt.execution,execution.identity.runID==expected.id,
              execution.identity.scriptHash==expected.definition.rawSHA256,
              execution.identity.revision==(expected.binding?.api.revision.savedRevision ?? 0),
              execution.childReaped || receipt.didNotLaunch==true else{return false}
        return true
    }
    func cancelAndJoin()async {await cancelAndJoin(userInitiated:true)}
    private func cancelAndJoin(userInitiated:Bool)async {
        invalidateOutput()
        if let cancellationTask{await cancellationTask.value;return}
        // Keep these original references across control/query awaits. A nil
        // task dictionary or Task.cancel() is not an acknowledgement of join.
        let originalTask=task,originalTransfer=transfer,originalTaskID=taskID
        let initialExpected=cancellationRun,initialID=currentRunID
        admission?.cancelRequested=true
        epoch=UUID();session?.invalidateAndCancel();originalTask?.cancel()
        let operation=Task {
            var expected=initialExpected,id=initialID
            var cancelReply:NativeScriptReply?,queryReply:NativeScriptReply?,controlFailure:String?
            if let id {
                do{cancelReply=try await self.cancellationReply("cancel",runID:id);queryReply=try await self.cancellationReply("query",runID:id)}
                catch{controlFailure=NativeProductEnvironment.displayError(error)}
            }
            if let originalTransfer{_ = try? await originalTransfer.value}
            if let originalTask{await originalTask.value}
            // The original UI Task may publish its legitimate late admission
            // while cancellation is awaiting that Task. Re-read only the owned
            // context; never infer a native join from a nil captured ID.
            if let late=self.admission?.run ?? self.cancellationRun,late.id != id {
                expected=late;id=late.id
                do{cancelReply=try await self.cancellationReply("cancel",runID:late.id);queryReply=try await self.cancellationReply("query",runID:late.id);controlFailure=nil}
                catch{controlFailure=NativeProductEnvironment.displayError(error)}
            }
            self.session=nil;self.transfer=nil;self.resultReveal=false
            let matched=expected.flatMap{context in queryReply?.receipt.flatMap{context.matches($0) ? $0:nil}}
            if let matched{self.run=matched} // Preserve the complete original receipt and externalOutcome.
            let joined=expected.map{context in
                cancelReply?.complete==true && cancelReply?.joined==true && queryReply?.complete==true &&
                matched.map{self.confirmsCancellationJoin($0,expected:context)}==true
            } ?? (id==nil && self.admission==nil)
            self.cancellationJoinConfirmed=joined
            if joined {
                self.currentRunID=nil;self.cancellationRun=nil;self.runOwner=nil
                if self.admission?.run?.id==id{self.admission=nil}
            }else if let expected{self.currentRunID=expected.id;self.cancellationRun=expected}
            guard userInitiated,originalTask != nil || id != nil || self.admission != nil else{return}
            guard let matched,joined else{
                self.status="已提出取消；原生工作回收尚未確認"
                self.replaceCancellationFailure(controlFailure.map{"取消回覆未確認："+$0} ?? "原工作、HTTP、控制或回呼回收尚未確認；保留原結果，禁止當作成功取消。",taskID:originalTaskID);return
            }
            guard matched.status=="cancelled",matched.execution?.status=="cancelled" else{
                self.status="取消要求已處理；原執行結果："+matched.status
                self.replaceCancellationFailure("原執行結果："+matched.status+"；回收已確認，原結果仍保留。",taskID:originalTaskID);return
            }
            guard let outcome=matched.execution?.externalOutcome,["none","confirmed"].contains(outcome) else{
                self.status="取消後外部結果未知（"+(matched.execution?.externalOutcome ?? "unknown")+"）；原值保留"
                self.replaceCancellationFailure("外部操作結果尚未確認；保留原 externalOutcome，不能當作成功取消。",taskID:originalTaskID);return
            }
            guard self.taskFailure==nil || (self.taskFailure?.id==originalTaskID && self.taskFailure?.cancelled==true) else{
                self.status="取消回收已確認；原工作錯誤仍保留";return
            }
            self.status=outcome=="confirmed" ? "已取消；已確認的外部結果（confirmed）保留":"已取消"
            self.replaceCancellationFailure(nil,taskID:originalTaskID)
        }
        cancellationTask=operation;await operation.value;cancellationTask=nil
        busy=false;workspace.reconcileResolvedScriptDraftFailure()
    }
    func stopLogbookReadbackForTermination() async {
        logbookReadbackClosing = true
        let original = logbookReadback, originalID = logbookReadbackID
        original?.cancel()
        if let original {
            await original.value
            lastJoinedLogbookReadbackID = originalID
        }
        logbookReadback = nil
        logbookReadbackID = nil
        logbookReadbackClient = nil
        logbookReadbackOriginalJoinReturned = true
    }
    func closeAndJoin()async->Bool {
        logbookReadbackClosing=true
        panelAdapter.menuClosed();await cancelAndJoin(userInitiated:false);await panelAdapter.joinOwnCallbacks()
        await joinLogbookReadback()
        return !busy && transfer==nil && panelAdapter.ownedCallbackCount==0 && cancellationJoinConfirmed && admission==nil && logbookReadbackOriginalJoinReturned
    }
    func shutdownPanelAndJoin()async {panelMenu.detach();await panelAdapter.shutdownAndJoin()}
}
