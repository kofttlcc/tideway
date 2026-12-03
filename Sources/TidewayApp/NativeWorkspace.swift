import AppKit
import Combine
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

struct NativeAppDocument: Codable,Identifiable {
    let id:UUID
    var name:String
    let origin:String
    var workspaceName:String {id.uuidString}
}
struct NativeDataRestoreMapping: Codable, Sendable {
    let documentID: UUID
    let revisionMappings: [NativePortableRevisionMapping]
    init(_ result: NativePortableReconstruction) {
        documentID = result.documentID
        revisionMappings = result.mappings
    }
}

@MainActor final class NativeAppWorkspace: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "NativeAppWorkspace(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    let runtime = NativeAppRuntime()
    let tools = NativeAppTools()
    lazy var backup = TidewayDataBackup()
    lazy var overlays = NativeAppOverlays(workspace:self)
    lazy var modules = NativeAppModules(workspace:self)
    lazy var scripts = NativeAppScripts(workspace:self)
    lazy var scriptBroker = NativeAppScriptBroker(workspace:self)
    lazy var logbook = NativeAppLogbook(root:dataRoot)
    private var _tideway: TidewayConfigCoordinator?
    var tideway: TidewayConfigCoordinator {
        if let existing = _tideway { return existing }
        let created = TidewayConfigCoordinator(workspace: self)
        _tideway = created
        return created
    }
    @Published private(set) var editor=NativeEditorController()
    @Published private(set) var documents:[NativeAppDocument]=[]
    @Published private(set) var activeDocument:NativeAppDocument?
    @Published private(set) var indexPending=false
    @Published private(set) var busy=false
    @Published var failure:String?
    let dataRoot:URL
    weak var window:NSWindow?

    private var cachedDefaultRegistry: NativeCompatibleRegistry?

    var activeComposition: NativeCompatibleComposition? {
        if let observed = runtime.observedComposition { return observed }
        if let preferred = runtime.preferredComposition { return preferred }
        if let cached = cachedDefaultRegistry?.defaultEntry { return cached }
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        if let loaded = try? NativeCompatibleRegistry.load(contents: contents) {
            cachedDefaultRegistry = loaded
            return loaded.defaultEntry
        }
        if let manifest = runtime.client?.manifest {
            return NativeCompatibleComposition(
                id: manifest.distribution ?? "sing-box-\(manifest.coreVersion)",
                title: "sing-box \(manifest.coreVersion)",
                origin: "runtime-client",
                corePath: "Helpers/NativeCoreWorker",
                manifest: manifest,
                upstreamCommit: manifest.coreBuild
            )
        }
        return nil
    }

    var activeManifest: NativeRuntimeManifest? {
        runtime.client?.manifest ?? activeComposition?.manifest
    }

    var interaction:((String)->Void)?
    private var transitionDiscarded=false
    private var lastVisibleSavedID:UUID?
    private static let pendingScriptDraftTaskMessage="請先預覽並採用腳本編輯，或撤回候選／放棄未預覽修改，並等待工作回收。"
    func reconcileResolvedScriptDraftFailure(){
        // Resolve only this guard once the original editor/task state is clean.
        // Other workspace errors and the script/runtime errors remain visible.
        if !scripts.hasUnsubmitted,failure==Self.pendingScriptDraftTaskMessage{failure=nil}
    }
    private var stores:URL{dataRoot.appendingPathComponent("documents",isDirectory:true)}
    init(dataRoot:URL){self.dataRoot=dataRoot}
    private var logbookStartTask: Task<Void, Never>?
    func cancelActiveWorkForClose() async {
        _tideway?.cancelObservationAutoReconnect()
        _tideway?.cancelSubscriptionAutoRefresh()
        await logbookStartTask?.value
        logbookStartTask = nil
        await scripts.cancelAndJoin()
        await modules.cancelAndJoin()
        _ = await overlays.cancelAndJoin()
        _ = await runtime.cancelAndJoin()
        await tools.cancelAndJoin()
    }
    func record(_ event:String){interaction?(event);logbook.legacy(event)}
    var hasUnsavedState:Bool{editor.hasUnsavedWorkspaceState || indexPending || overlays.hasUnsubmittedValue || modules.hasUnsubmitted || scripts.hasUnsubmitted || scriptBroker.hasUnsubmitted}
    var savedStatus:String{
        if indexPending && editor.receipt?.currentlyComplete==true && !editor.hasUnsavedWorkspaceState{return "文件內容已保存 · 文件清單待保存"}
        return editor.savedStatus+(editor.hasUnsavedWorkspaceState ? " · 目前仍有待保存變更":"")
    }
    var draftStatus:String {
        if indexPending && !editor.hasUnsavedWorkspaceState{return "文件清單待保存"}
        if editor.hasUnsavedWorkspaceState && editor.draftStatus.hasPrefix("已儲存"){return "文件資訊或工作副本待保存"}
        return editor.draftStatus
    }
    func start() async {
        busy=true;defer{busy=false}
        do {
            try FileManager.default.createDirectory(at:dataRoot,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try FileManager.default.createDirectory(at:stores,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            runtime.logbook=logbook;runtime.observation.logbook=logbook;tools.logbook=logbook;scripts.logbook=logbook
            logbookStartTask = Task { @MainActor [weak self] in
                await self?.logbook.start()
            }
            let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
            if cachedDefaultRegistry == nil {
                cachedDefaultRegistry = try? NativeCompatibleRegistry.load(contents: contents, skipCoreBinaryInspect: true)
            }
            let index=dataRoot.appendingPathComponent("documents.json")
            if FileManager.default.fileExists(atPath:index.path){documents=try JSONDecoder().decode([NativeAppDocument].self,from:Data(contentsOf:index))}
            wire(editor)
            if let latest=documents.last{try await reopenDocument(latest)}
            else{try await createDocument(bytes:Data("{}\n".utf8),name:"未命名設定",origin:"native new document",workDirectory:nil);try? await tideway.bootstrapBlankDocumentIfNeeded()}
            record("native editor started; RuntimeAgent/core/helper/system network not started")
        }catch{failure=NativeProductEnvironment.displayError(error);record("native startup failed: "+(failure ?? ""))}
    }
    private func wire(_ model:NativeEditorController){model.onInteraction={[weak self] event in self?.record(event)}}
    private func index(_ entries:[NativeAppDocument]) throws {
        try indexBytes(entries).write(to:dataRoot.appendingPathComponent("documents.json"),options:.atomic)
    }
    private func indexBytes(_ entries:[NativeAppDocument]) throws->Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        return try encoder.encode(entries)
    }
    private func candidate() -> NativeEditorController {
        let model=NativeEditorController();wire(model);return model
    }
    func overlayValueEditor(bytes:Data,from basis:NativeEditorController?=nil) async throws ->NativeEditorController {
        let original=basis ?? editor,resources=original.metadata?.productData?.overlayResources
        let retained=resources.flatMap{value in value.compositionDigest==activeManifest?.manifestDigest && value.effectiveDigest==NativeWire.digest(bytes) ? value:nil}
        let model=candidate();try await model.loadOverlayValue(from:original,bytes:bytes,resources:retained);return model
    }
    private func createDocument(bytes:Data,name:String,origin:String,workDirectory:URL?,sources:[NativeProductSourceInput]? = nil,transformation:NativeProductTransformation? = nil) async throws {
        let descriptor=NativeAppDocument(id:UUID(),name:name,origin:origin)
        // Prepare everything before publication. Failure leaves the old editor,
        // its pending preview and all staged inputs alive and unchanged.
        let model=candidate()
        let actual=stores.appendingPathComponent(descriptor.workspaceName,isDirectory:true)
        let requestedWorkDirectory=workDirectory ?? actual.appendingPathComponent("work",isDirectory:true)
        try FileManager.default.createDirectory(at:actual,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try FileManager.default.createDirectory(at:requestedWorkDirectory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let resolvedWorkDirectory:URL
        if let real=realpath(requestedWorkDirectory.path,nil) {
            defer{free(real)}
            resolvedWorkDirectory=URL(fileURLWithPath:String(cString:real),isDirectory:true)
        }else{
            resolvedWorkDirectory=requestedWorkDirectory.resolvingSymlinksInPath()
        }
        try await model.load(bytes:bytes,name:name,sourceOrigin:origin,workspace:actual,workDirectory:resolvedWorkDirectory)
        if let sources,let transformation{try model.installDataSources(sources,transformation:transformation)}
        // The saved-document index contains committed, reopenable documents only.
        // A new/imported unsaved descriptor lives solely in this active editor.
        activeDocument=descriptor;editor=model;indexPending=true
        overlays.documentChanged();modules.documentChanged();scripts.documentChanged();backup.documentChanged(self);tideway.documentChanged()
        await modules.refreshReports()
        record("native document activated: "+descriptor.id.uuidString)
    }
    private func reopenDocument(_ descriptor:NativeAppDocument) async throws {
        let model=candidate();let root=stores.appendingPathComponent(descriptor.workspaceName,isDirectory:true)
        try await model.reopen(workspace:root)
        editor=model;activeDocument=descriptor;indexPending=false
        overlays.documentChanged();modules.documentChanged();scripts.documentChanged();backup.documentChanged(self);tideway.documentChanged()
        await modules.refreshReports()
        let canBackfillFindProcess = model.canAutoBackfillDefaultFindProcessAfterReopen
        let canSaveBackfillFindProcess = model.canAutoSaveBackfillAfterReopen
        let shouldSaveRelocatedWorkDirectory = model.canAutoSaveRelocatedWorkDirectoryAfterReopen
        var needsAutoSave = shouldSaveRelocatedWorkDirectory
        if canBackfillFindProcess {
            do {
                if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                    model,
                    preferredDefault: tideway.defaultFindProcessForNewProfiles
                ) {
                    if canSaveBackfillFindProcess || shouldSaveRelocatedWorkDirectory {
                        needsAutoSave = true
                    }
                    tideway.refreshProjection()
                }
            } catch {
                record("default find_process backfill skipped: " + NativeProductEnvironment.displayError(error))
            }
        }
        if needsAutoSave {
            do {
                try await save()
            } catch {
                record("reopen metadata auto-save skipped: " + NativeProductEnvironment.displayError(error))
            }
        }
        record("native saved document reopened: "+descriptor.id.uuidString)
    }
    func restoreDataBackup(_ payload:NativeDataBackupPayload,archive:Data,to destination:URL,
                           hooks:NativePortableRestoreHooks = .init()) async throws -> NativeDataRestoreMapping {
        guard !hasUnsavedState,let originalID=activeDocument?.id,let id=UUID(uuidString:destination.lastPathComponent),
              destination.deletingLastPathComponent().standardizedFileURL==stores.standardizedFileURL else{throw NativeProductFailure.message("請先保存目前編輯，再按「準備新副本位置」選取新的還原位置。")}
        let originalEditor=editor,originalRevision=editor.snapshot?.revision
        let validator=candidate()
        try validator.validateDataPortable(payload.workspace)
        guard !hasUnsavedState,activeDocument?.id==originalID,editor===originalEditor,
              editor.snapshot?.revision==originalRevision else{throw NativeProductFailure.message("還原準備期間目前文件已改變；沒有建立副本。")}
        let stage=try NativeDataFileIO.createStage(for:destination)
        var published=false
        do {
            let mapping=NativeDataRestoreMapping(try await validator.reconstructDataPortable(payload.workspace,stagingRoot:stage,finalRoot:destination,hooks:hooks))
            try NativeDataFileIO.writeNew(archive,to:stage.appendingPathComponent("portable-origin/encrypted-input-v1.json"))
            try await validator.reopen(workspace:stage)
            guard !hasUnsavedState,!validator.hasUnsavedWorkspaceState,
                  editor===originalEditor,editor.snapshot?.revision==originalRevision else{throw NativeProductFailure.message("還原期間目前文件已改變；目的地未發布。")}
            let scope=try NativeDataBackup.localScope(dataRoot)
            let preferences=payload.apiPreferences.map{$0.restored(sameLocalScope:scope==payload.localScope)}
            let before=try NativeEndpointPreference.portable(root:dataRoot,document:mapping.documentID)
            guard before.isEmpty else{throw NativeProductFailure.message("新副本識別已有 API 偏好；沒有覆寫或發布。")}
            guard activeDocument?.id==originalID else{throw NativeProductFailure.message("還原期間目前文件已變更；目的地未發布。")}
            try NativeDataFileIO.publishStage(stage,to:destination)
            published=true
            try await validator.reopen(workspace:destination)
            if !validator.hasUnsavedWorkspaceState {
                do {
                    if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                        validator,
                        preferredDefault: tideway.defaultFindProcessForNewProfiles
                    ) {
                        try await validator.save()
                    }
                } catch {
                    record("default find_process backfill on backup restore skipped: " + NativeProductEnvironment.displayError(error))
                }
            }
            try NativeEndpointPreference.restorePortable(preferences,root:dataRoot,document:mapping.documentID,sameLocalScope:true)
            let descriptor=NativeAppDocument(id:id,name:validator.title+"（還原副本）",origin:"native encrypted portable restore")
            let entries=documents.filter{$0.id != descriptor.id}+[descriptor]
            try index(entries)
            documents=entries;activeDocument=descriptor;editor=validator;indexPending=false
            overlays.documentChanged();modules.documentChanged();scripts.documentChanged();backup.documentChanged(self);tideway.documentChanged()
            record("native encrypted restore published new document; prior document untouched; not applied")
            return mapping
        }catch{
            if !published{try? FileManager.default.removeItem(at:stage)}
            record("native restore stopped; old editor retained")
            if let failure=error as? NativeRuntimeFailure{throw NativeProductFailure.message(failure.code+" · "+failure.message+"；目前資料與目的地保留。")}
            throw error
        }
    }
    func perform(_ action:@escaping @MainActor () async throws -> Void){
        guard !busy else{return};busy=true
        Task{defer{busy=false};do{try await action()}catch{failure=NativeProductEnvironment.displayError(error);record("native operation failed; active editor retained: "+(failure ?? ""))}}
    }
    func save() async throws {
        guard !scriptBroker.hasUnsubmitted else{throw NativeProductFailure.message("請先選用或放棄腳本連線策略草稿，再保存。")}
        guard !scripts.hasUnsubmitted else{throw NativeProductFailure.message(Self.pendingScriptDraftTaskMessage)}
        guard !modules.hasUnsubmitted else{throw NativeProductFailure.message("請先採用或撤回模組候選／原文／參數，再保存。") }
        guard !overlays.busy,overlays.valueEditor==nil,overlays.pending==nil else{throw NativeProductFailure.message("請先完成或撤回覆寫層的值編輯與預覽，再保存。")}
        guard activeDocument != nil,editor.snapshot != nil else{throw NativeProductFailure.message("目前文件沒有工作區識別。")}
        indexPending=true
        try await editor.save()
        try finishSavedIndex()
        reconcileResolvedScriptDraftFailure()
    }
    private func finishSavedIndex() throws {
        guard editor.receipt?.currentlyComplete==true,!editor.hasUnsavedWorkspaceState else{
            throw NativeProductFailure.message("尚有未保存內容或工作副本同步問題。保留目前文件，請處理後再繼續。")
        }
        guard var descriptor=activeDocument else{throw NativeProductFailure.message("目前文件沒有工作區識別。")}
        descriptor.name=editor.title
        var entries=documents.filter{$0.id != descriptor.id};entries.append(descriptor)
        indexPending=true
        try index(entries);documents=entries;activeDocument=descriptor;indexPending=false
        record("native source and work copy saved; not applied")
        if let snapshot=editor.snapshot{logbook.configurationSaved(snapshot)}
    }
    private func resolveTransition(_ reason:String) async throws -> Bool {
        await scripts.cancelAndJoin()
        if modules.busy{await modules.cancelAndJoin()}
        transitionDiscarded=false
        guard hasUnsavedState else{return true}
        guard let window else{return false}
        let alert=NSAlert();alert.messageText="保留目前設定的變更？";alert.informativeText="即將"+reason+"。尚未預覽的輸入、待確認變更與未保存來源都仍在目前文件。"
        alert.addButton(withTitle:"繼續編輯").identifier=NSUserInterfaceItemIdentifier("s3-transition-cancel")
        alert.addButton(withTitle:"捨棄這次編輯並繼續").identifier=NSUserInterfaceItemIdentifier("s3-transition-discard")
        alert.addButton(withTitle:"保存後繼續").identifier=NSUserInterfaceItemIdentifier("s3-transition-save")
        let response=await withCheckedContinuation{continuation in alert.beginSheetModal(for:window.attachedSheet ?? window){continuation.resume(returning:$0)}}
        if response == .alertFirstButtonReturn{return false}
        if response == .alertThirdButtonReturn{try await save()}
        transitionDiscarded=response == .alertSecondButtonReturn
        record(response == .alertThirdButtonReturn ? "transition after verified save":"transition explicitly discards old editing only after destination prepared")
        return true
    }
    func createAndActivateDocument(bytes:Data,name:String,origin:String,workDirectory:URL? = nil,autoSaveScaffolding:Bool = true) async throws {
        try await createDocument(bytes:bytes,name:name,origin:origin,workDirectory:workDirectory)
        if autoSaveScaffolding {
            try? await tideway.bootstrapBlankDocumentIfNeeded()
            try await save()
        }
    }
    func newDocument(){perform{guard try await self.resolveTransition("建立新設定") else{return};try await self.createDocument(bytes:Data("{}\n".utf8),name:"未命名設定",origin:"native new document",workDirectory:nil);try? await self.tideway.bootstrapBlankDocumentIfNeeded()}}
    func adoptToolCopy(bytes:Data,name:String,origin:String,workDirectory:URL,sources:[NativeProductSourceInput]? = nil,transformation:NativeProductTransformation? = nil) async throws {
        guard try await resolveTransition("採用核心工具的新設定副本") else{return}
        try await createDocument(bytes:bytes,name:name,origin:origin,workDirectory:workDirectory,sources:sources,transformation:transformation)
        record("native tool result adopted as a new draft; source preserved; not applied")
    }
    func importCopy(){perform{
        guard let window=self.window else{return}
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false;panel.prompt="匯入副本";panel.message="讀取所選原生配置的副本；來源檔與相對資產目錄保持原樣。"
        let response=await withCheckedContinuation{continuation in
            panel.beginSheetModal(for:window.attachedSheet ?? window){continuation.resume(returning:$0)}
        }
        guard response == .OK,let source=panel.url else{return}
        guard try await self.resolveTransition("匯入設定副本") else{return}
        try await self.loadImport(source)
    }}
    private func loadImport(_ source:URL) async throws {
        guard source.isFileURL,["json","jsonc"].contains(source.pathExtension.lowercased()) else{throw NativeProductFailure.message("請選取一般 JSON／JSONC 原生設定檔；原文件及目前編輯保留。")}
        let bytes=try NativeDataFileIO.read(source)
        try await createDocument(bytes:bytes,name:source.deletingPathExtension().lastPathComponent,origin:source.path,workDirectory:source.deletingLastPathComponent())
        do {
            if try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(
                editor,
                preferredDefault: tideway.defaultFindProcessForNewProfiles
            ) {
                tideway.refreshProjection()
            }
        } catch {
            record("default find_process backfill on import skipped: " + NativeProductEnvironment.displayError(error))
        }
    }
    func importCopy(from source:URL){perform{guard try await self.resolveTransition("匯入設定副本") else{return};try await self.loadImport(source)}}
    func reopen(){guard let activeDocument else{return};switchDocument(activeDocument)}
    func switchDocument(_ document:NativeAppDocument){perform{guard try await self.resolveTransition("切換或重開設定") else{return};try await self.reopenDocument(document)}}
    func switchDocumentAndAwait(_ document: NativeAppDocument, automated: Bool = false) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            if automated {
                guard !hasUnsavedState else { return false }
            } else {
                guard try await resolveTransition("切換或重開設定") else { return false }
            }
            try await reopenDocument(document)
            return true
        } catch {
            failure = NativeProductEnvironment.displayError(error)
            record("native operation failed; active editor retained: " + (failure ?? ""))
            return false
        }
    }
    func leave(_ reason:String,completion:@escaping @MainActor (Bool)->Void){
        guard !busy else{completion(false);return};busy=true
        Task{defer{busy=false};do{
            let allowed=try await resolveTransition(reason)
            if allowed {
                lastVisibleSavedID=activeDocument.flatMap{current in documents.contains{$0.id==current.id} ? current.id:nil}
                let empty=NativeEditorController();wire(empty)
                editor=empty;activeDocument=nil;indexPending=false
                overlays.documentChanged();modules.documentChanged();scripts.documentChanged();backup.documentChanged(self);tideway.documentChanged()
                record(transitionDiscarded ? "explicit leave discard released active editing; saved index and files retained":"leave released active editor after clean or verified saved state; saved files retained")
            }
            completion(allowed)
        }catch{failure=NativeProductEnvironment.displayError(error);record("leave cancelled after failure; editor retained");completion(false)}}
    }
    func resumeWindow() {
        if editor.snapshot == nil {
            perform {
                if let saved = self.documents.first(where: { $0.id == self.lastVisibleSavedID }) ?? self.documents.last {
                    try await self.reopenDocument(saved)
                } else {
                    try await self.createDocument(bytes: Data("{}\n".utf8), name: "未命名設定", origin: "native new document", workDirectory: nil)
                    try? await self.tideway.bootstrapBlankDocumentIfNeeded()
                }
                await self.tideway.ensureObservationConnectedIfNeeded()
            }
        } else if _tideway?.isEngineRunning == true && !runtime.observation.live {
            Task { @MainActor [weak self] in
                await self?.tideway.ensureObservationConnectedIfNeeded()
            }
        }
    }
}
