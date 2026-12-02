import Foundation
import TidewayCore
import TidewayNativeDocument

/// The native agent owns execution. A window is only an authenticated client.
package actor NativeScriptOwner {
    private struct Upload {let definition:NativeScriptDefinition;var bytes=Data()}
    private struct Activation:Equatable {let definition:NativeScriptDefinition,binding:NativeScriptBinding}
    private static let maxPendingNotifications=64
    private static let maxPendingNotificationUTF8Bytes=32_768
    private static let retainedReceiptLimit=128
    private static let retainedReceiptMaxAge:TimeInterval=7*86400
    private let root:NativeDirectoryPin,pin:NativeCodePin,supervisor:ScriptSupervisor,host:ScriptHost,values:EncryptedValues
    private let validate:@Sendable (NativeScriptBinding) async throws->Void
    private var uploads:[UUID:Upload]=[:],sources:[String:Data]=[:],active:[UUID:Activation]=[:]
    private var receipts:[UUID:NativeScriptRunReceipt]=[:],tasks:[UUID:Task<Void,Never>]=[:],tokens:[UUID:ScriptCancellation]=[:]
    private var identities:[UUID:ScriptRunIdentity]=[:]
    private var automation:NativeScriptAutomationDriver?
    private var scheduled:[UUID:NativeAutomationRunSpec]=[:]
    private var preservedRunBindings:[UUID:NativeScriptBinding]=[:]
    private var pendingNotifications:[NativeProductNotificationPayload]=[]
    private var retirementJoined:Bool?
    private var activationOperations:[UUID:UUID]=[:]
    private var retiring=false
    private var lifecycleRestore:UUID?
    private let trace:NativeAutomationTraceStore?
    private var admissions:Set<UUID>=[],controlCounts:[UUID:Int]=[:],adapterReplies:[UUID:Data]=[:],outcomes:[UUID:String]=[:]
    private let nativeControl:@Sendable (Data,ScriptRunIdentity) async->Data
    private let networkContext:@Sendable (NativeScriptBinding) async throws->NativeScriptBrokerConfiguration?
    private var readinessListener:(@Sendable (NativeScriptBinding,NativeScriptReadiness) async throws->NativeScriptReadinessListener)?
    private var readinessOperations:[UUID:NativeScriptReadinessOperation]=[:]
    func configureReadinessListener(_ callback:@escaping @Sendable (NativeScriptBinding,NativeScriptReadiness) async throws->NativeScriptReadinessListener){readinessListener=callback}
    package init(root:NativeDirectoryPin,pin:NativeCodePin,validate:@escaping @Sendable (NativeScriptBinding) async throws->Void,
                 control:@escaping @Sendable (Data,ScriptRunIdentity) async->Data,
                 network:@escaping @Sendable (NativeScriptBinding) async throws->NativeScriptBrokerConfiguration?={_ in nil}) async throws {
        try NativeFiles.verify(root);self.root=root;self.pin=pin;self.validate=validate
        trace=try? NativeAutomationTraceStore(root:URL(fileURLWithPath:root.path))
        nativeControl=control;networkContext=network
        supervisor=try ScriptSupervisor(executable:pin.binary,sha256:pin.sha256,cdhash:pin.cdhash,requirement:pin.requirement)
        let directory=URL(fileURLWithPath:root.path)
        let vault=PrivateFileVault(file:directory.appendingPathComponent("native-script-vault-v1.json"))
        host=try ScriptHost(root:directory,vault:vault)
        values=EncryptedValues(file:directory.appendingPathComponent("native-script-results.encrypted.json"),vault:vault)
        let file=directory.appendingPathComponent("native-script-runs.json")
        if FileManager.default.fileExists(atPath:file.path) {
            for var receipt in try JSONDecoder().decode([NativeScriptRunReceipt].self,from:Data(contentsOf:file)) {
                if ["admitted","running"].contains(receipt.status){receipt.status="outcomeUnknown";receipt.finishedAt=Date()}
                receipts[receipt.id]=receipt
            }
            try persist()
        }
        await host.setNotificationForwarder{[weak self] title,subtitle,body in
            await self?.enqueueForwardedNotification(title:title,subtitle:subtitle,body:body)
        }
        cleanupOrphanScriptRPCDirectories(in:directory)
        await pruneCompletedReceipts()
    }
    private func persist()throws {
        try NativeFiles.verify(root)
        try DurableFile.write(JSONEncoder().encode(receipts.values.sorted{$0.startedAt<$1.startedAt}),to:URL(fileURLWithPath:root.path).appendingPathComponent("native-script-runs.json"))
    }
    package func accepts(_ run:ScriptRunIdentity) async->Bool {
        guard !retiring,identities[run.runID]==run,let receipt=receipts[run.runID],tasks[run.runID] != nil,!receipt.mock else{return false}
        if let spec=scheduled[run.runID],await automation?.accepts(spec) != true{return false}
        return effectiveBindingForRun(run.runID,sourceID:receipt.definition.sourceID,definition:receipt.definition,expectedBinding:receipt.binding) != nil &&
            tokens[run.runID]?.cancelled==false
    }
    package func binding(_ run:ScriptRunIdentity) async->NativeScriptBinding? {
        guard await accepts(run),let receipt=receipts[run.runID] else{return nil}
        return active[receipt.definition.sourceID]?.binding ?? receipt.binding
    }
    private func effectiveBindingForRun(_ runID:UUID,sourceID:UUID,definition:NativeScriptDefinition,expectedBinding:NativeScriptBinding?)->NativeScriptBinding? {
        guard let current=active[sourceID],current.definition==definition else{return nil}
        if current.binding==expectedBinding {return current.binding}
        if let expectedBinding,preservedRunBindings[runID]==expectedBinding {return current.binding}
        return nil
    }
    private func effectiveBindingForScheduledRun(_ run:NativeAutomationRunSpec)->(receiptBinding:NativeScriptBinding,liveBinding:NativeScriptBinding)? {
        guard let current=active[run.scriptID],
              current.definition.versionID==run.version.versionID,
              current.definition.rawSHA256==run.version.scriptSHA256 else{return nil}
        if current.binding.api.revision.documentID==run.profileID &&
            current.binding.api.revision.savedRevision==run.configurationRevision {
            return (preservedRunBindings[run.runID] ?? current.binding,current.binding)
        }
        if let prior=preservedRunBindings[run.runID],
           prior.api.revision.documentID==run.profileID &&
           prior.api.revision.savedRevision==run.configurationRevision {
            return (prior,current.binding)
        }
        return nil
    }
    private func driver() async throws->NativeScriptAutomationDriver {
        if let automation{return automation}
        let next=try NativeScriptAutomationDriver(root:root,source:NativeNetworkOSCaptureSource(),trace:trace,
            execute:{[weak self] run in await self?.executeScheduled(run) ?? .init(identity:run.scriptHostIdentity,outcome:.outcomeUnknown,childTerminated:.unknown,callbacksJoined:.unknown)},
            cancel:{[weak self] run in await self?.cancelRun(run.runID,joinAutomation:false)},probe:{[weak self] run,policy,deadline in await self?.probeReadiness(run,policy:policy,deadline:deadline) ?? (.unknown,.unknown)})
        automation=next
        await host.nativeNotificationHandler{[weak self] data,run in await self?.notification(data,run:run) ?? false}
        return next
    }
    private func notification(_ payload:[String:String],run:ScriptRunIdentity) async->Bool {
        guard await accepts(run) else{return false};return await automation?.notification(run,payload:payload) ?? false
    }
    private func enqueueForwardedNotification(title:String?,subtitle:String?,body:String?) {
        let payload=NativeProductNotificationPayload(title:title ?? "",subtitle:subtitle,body:body ?? "",category:"script")
        pendingNotifications.append(payload)
        if pendingNotifications.count>Self.maxPendingNotifications {
            pendingNotifications.removeFirst(pendingNotifications.count-Self.maxPendingNotifications)
        }
        var totalBytes=pendingNotifications.reduce(0){$0+$1.title.utf8.count+($1.subtitle?.utf8.count ?? 0)+$1.body.utf8.count}
        while pendingNotifications.count>1 && totalBytes>Self.maxPendingNotificationUTF8Bytes {
            let dropped=pendingNotifications.removeFirst()
            totalBytes-=dropped.title.utf8.count+(dropped.subtitle?.utf8.count ?? 0)+dropped.body.utf8.count
        }
    }
    package func drainPendingNotifications()->[NativeProductNotificationPayload] {
        let drained=pendingNotifications
        pendingNotifications.removeAll()
        return drained
    }
    package func canPreserveAcrossReload(entries:[NativeScriptLifecycleEntry])->Bool {
        guard !retiring,lifecycleRestore==nil,activationOperations.isEmpty,!active.isEmpty,entries.count==active.count else{return false}
        var seen:Set<UUID>=[]
        for entry in entries {
            guard (try? entry.choice.verify()) != nil else{return false}
            let def=entry.choice.definition
            guard seen.insert(def.sourceID).inserted,
                  entry.bytes.count==def.rawByteCount,
                  NativeWire.digest(entry.bytes)==def.rawSHA256,
                  String(data:entry.bytes,encoding:.utf8) != nil,
                  sources[def.rawSHA256]==entry.bytes,
                  let current=active[def.sourceID],
                  current.definition==def else{return false}
        }
        return seen==Set(active.keys)
    }
    package func rebindActiveScripts(to binding:NativeScriptBinding)async throws {
        guard !retiring,lifecycleRestore==nil,activationOperations.isEmpty else{
            throw NativeRuntimeFailure("lifecycleOwnerBusy","原腳本owner尚有啟用或恢復操作")
        }
        let snapshot=active
        try await validate(binding)
        guard !retiring,lifecycleRestore==nil,activationOperations.isEmpty,active==snapshot else{
            throw NativeRuntimeFailure("lifecycleRetired","熱重載驗證await後原腳本基準已改變")
        }
        guard !snapshot.isEmpty else{return}
        if automation==nil,FileManager.default.fileExists(atPath:URL(fileURLWithPath:root.path).appendingPathComponent("native-automation-binding-v1.json").path) {
            _ = try await driver()
        }
        if let automation {
            try await automation.rebind(definitions:snapshot.values.map(\.definition),binding:binding)
        }
        try await validate(binding)
        let autoStatus=await automation?.status()
        guard !retiring,lifecycleRestore==nil,activationOperations.isEmpty,active==snapshot else{
            throw NativeRuntimeFailure("lifecycleRetired","熱重載重綁await後原腳本基準已改變")
        }
        let trackedRunIDs=Set(tasks.keys).union(admissions).union(readinessOperations.keys).union(scheduled.keys)
        for (sourceID,item) in snapshot {
            for runID in trackedRunIDs where receipts[runID]?.definition.sourceID==sourceID || scheduled[runID]?.scriptID==sourceID {
                if preservedRunBindings[runID]==nil {
                    preservedRunBindings[runID]=receipts[runID]?.binding ?? item.binding
                }
            }
            for run in (autoStatus?.active ?? [])+(autoStatus?.pending ?? []) where run.scriptID==sourceID {
                if preservedRunBindings[run.runID]==nil {
                    preservedRunBindings[run.runID]=receipts[run.runID]?.binding ?? item.binding
                }
            }
            active[sourceID]=Activation(definition:item.definition,binding:binding)
        }
    }
    package func restoreLifecycle(_ entries:[NativeScriptLifecycleEntry],binding:NativeScriptBinding,operation:UUID)async throws {
        guard !retiring,lifecycleRestore==nil,active.isEmpty,tasks.isEmpty,admissions.isEmpty else{throw NativeRuntimeFailure("lifecycleOwnerBusy","原腳本owner尚有責任")}
        lifecycleRestore=operation
        defer{if lifecycleRestore==operation{lifecycleRestore=nil}}
        for entry in entries {
            try entry.choice.verify();let d=entry.choice.definition
            guard entry.bytes.count==d.rawByteCount,NativeWire.digest(entry.bytes)==d.rawSHA256,String(data:entry.bytes,encoding:.utf8) != nil else{throw NativeRuntimeFailure("lifecycleSourceIdentity","原版本來源未驗明")}
        }
        try await validate(binding)
        guard !retiring,lifecycleRestore==operation else{throw NativeRuntimeFailure("lifecycleRetired","驗證await後已退役")}
        let next=try await driver()
        guard !retiring,lifecycleRestore==operation else{throw NativeRuntimeFailure("lifecycleRetired","driver await後已退役")}
        try await next.restoreSavedChoices(entries.map(\.choice),binding:binding)
        guard !retiring,lifecycleRestore==operation else{throw NativeRuntimeFailure("lifecycleRetired","整批register await後已退役")}
        try await validate(binding)
        guard !retiring,lifecycleRestore==operation else{throw NativeRuntimeFailure("lifecycleRetired","提交前await後已退役")}
        for entry in entries {
            let d=entry.choice.definition;sources[d.rawSHA256]=entry.bytes;active[d.sourceID]=Activation(definition:d,binding:binding)
        }
    }
    package func dispatchLifecycle(_ trigger:NativeAutomationTrigger,eventID:UUID,binding:NativeScriptBinding,allowActiveLifetime:Bool=false)async throws->NativeScriptReply {
        try await validate(binding)
        guard !retiring,lifecycleRestore==nil,let automation,active.values.allSatisfy({$0.binding==binding}) else{throw NativeRuntimeFailure("lifecycleRetired","完整集合／binding未確認")}
        let runs=try await automation.dispatchLifecycle(trigger,eventID:eventID,allowActiveLifetime:allowActiveLifetime)
        try await validate(binding)
        guard !retiring,active.values.allSatisfy({$0.binding==binding}) else{throw NativeRuntimeFailure("lifecycleRetired","派送await後已退役；不重播")}
        var reply=NativeScriptReply(id:eventID);reply.complete=true;reply.activeSources=Array(active.keys);reply.runIDs=runs;reply.automation=await automation.status()
        guard !retiring else{throw NativeRuntimeFailure("lifecycleRetired","回讀await後已退役")};return reply
    }
    package func handle(_ request:NativeScriptRequest) async->NativeScriptReply {
        var reply=NativeScriptReply(id:request.id)
        let traced=NativeAutomationTraceCommand(rawValue:request.command) != nil &&
            (request.command != "panels" || request.panelOpen==true || request.sourceID != nil)
        if traced{trace?.record(.init(kind:.scriptControl,originalEventID:request.id,script:.request(request,session:nil,state:.requested)),at:Date())}
        do {
            try NativeFiles.verify(root)
            if automation==nil,FileManager.default.fileExists(atPath:URL(fileURLWithPath:root.path).appendingPathComponent("native-automation-binding-v1.json").path){_ = try await driver()}
            switch request.command {
            case "begin":
                guard !retiring,uploads.count<2,let definition=request.definition,definition.rawByteCount>0,definition.rawByteCount<=4*1024*1024,
                      !definition.namespace.contains("/"),!definition.namespace.contains("\\"),definition.namespace.utf8.count<=1024 else{throw NativeRuntimeFailure("scriptAdmission","來源入場身分／預算不符")}
                try definition.options.verify();if definition.options.type=="cron"{_ = try CronExpression(definition.options.cronexp!)}
                guard uploads[request.id]==nil else{throw NativeRuntimeFailure("operationReuseConflict","來源 upload 已入場；只可回讀原 ID")}
                uploads[request.id]=Upload(definition:definition);reply.nextOffset=0
            case "input":
                guard let id=request.runID,var upload=uploads[id],let bytes=request.data,bytes.count<=32768,request.offset==upload.bytes.count,
                      upload.bytes.count+bytes.count<=upload.definition.rawByteCount else{throw NativeRuntimeFailure("scriptPageIdentity","來源頁身分／offset 不符")}
                upload.bytes.append(bytes);uploads[id]=upload;reply.nextOffset=upload.bytes.count
            case "seal":
                guard let id=request.runID,let upload=uploads[id],upload.bytes.count==upload.definition.rawByteCount,
                      NativeWire.digest(upload.bytes)==upload.definition.rawSHA256,String(data:upload.bytes,encoding:.utf8) != nil else{throw NativeRuntimeFailure("scriptSourceIdentity","完整原文 UTF-8／length／SHA 不符")}
                guard sources.count<256 || sources[upload.definition.rawSHA256] != nil else{throw NativeRuntimeFailure("scriptSourceBudget","來源快照預算已滿")}
                sources[upload.definition.rawSHA256]=upload.bytes;uploads[id]=nil;reply.complete=true
            case "activate":
                guard !retiring,let definition=request.definition,let binding=request.binding,sources[definition.rawSHA256] != nil else{throw NativeRuntimeFailure("scriptActivation","來源／明示啟用尚未確認")}
                let sourceID=definition.sourceID
                guard activationOperations[sourceID]==nil else{throw NativeRuntimeFailure("scriptActivationBusy","原來源啟用仍在等待回收")}
                activationOperations[sourceID]=request.id
                defer{if activationOperations[sourceID]==request.id{activationOperations[sourceID]=nil}}
                try await validate(binding);guard !retiring,activationOperations[sourceID]==request.id else{throw NativeRuntimeFailure("scriptRetired","啟用期間已退役")}
                await automation?.disable(sourceID)
                await cancel(sourceID:definition.sourceID,disable:true)
                try await validate(binding);guard !retiring,activationOperations[sourceID]==request.id else{throw NativeRuntimeFailure("scriptRetired","啟用期間已退役")}
                active[definition.sourceID]=Activation(definition:definition,binding:binding)
                do{try await driver().activate(definition,binding:binding,confirmation:request.id)}catch{
                    if activationOperations[sourceID]==request.id,active[sourceID]?.definition==definition,active[sourceID]?.binding==binding{active[sourceID]=nil}
                    throw error
                }
                guard !retiring,activationOperations[sourceID]==request.id,active[sourceID]?.definition==definition,active[sourceID]?.binding==binding else{throw NativeRuntimeFailure("scriptRetired","排程啟用 await 後原確認已失效")}
                reply.complete=true;reply.activeSources=Array(active.keys)
            case "disable":
                if let id=request.sourceID{activationOperations[id]=nil}else{activationOperations.removeAll()}
                await automation?.disable(request.sourceID)
                await cancel(sourceID:request.sourceID,disable:true);reply.complete=true;reply.joined=await joined();reply.activeSources=Array(active.keys)
            case "cancel":
                if let id=request.runID{await cancelRun(id)}else{await cancel(sourceID:request.sourceID,disable:false)}
                reply.complete=true;reply.joined=await joined()
            case "run","syntax":
                if request.command=="run",!request.mock {
                    guard !retiring,let definition=request.definition,let binding=request.binding,
                          active[definition.sourceID]?.definition==definition,active[definition.sourceID]?.binding==binding else{throw NativeRuntimeFailure("scriptNotEnabled","需同一已確認來源／版本／binding")}
                    try await validate(binding)
                    let id=try await driver().manual(definition.sourceID,eventID:request.id)
                    reply.admittedRunID=id;reply.receipt=receipts[id];reply.complete=true;break
                }
                guard !retiring,tasks.count+admissions.count<2,let definition=request.definition,let raw=sources[definition.rawSHA256],let source=String(data:raw,encoding:.utf8) else{throw NativeRuntimeFailure("scriptUnavailable","來源未入場、已退役或兩個 worker 預算已滿")}
                let syntax=request.command=="syntax",mock=request.mock || syntax,binding=mock ? nil:request.binding
                let id=request.runID ?? UUID();guard receipts[id]==nil else{throw NativeRuntimeFailure("operationRetired","原 run 已入場，禁止自動重送；只能查詢")}
                admissions.insert(id);let cancellation=ScriptCancellation();tokens[id]=cancellation
                defer{admissions.remove(id)}
                let trigger=syntax ? "syntax":mock ? "editor":"manual"
                let event=definition.options.type=="event" ? (mock ? request.event ?? "manually":"manually"):trigger
                let identity=ScriptRunIdentity(runID:id,revision:binding?.api.revision.savedRevision ?? 0,scriptHash:definition.rawSHA256,networkEpoch:request.networkEpoch,event:event)
                let globals=try Self.globals(definition,run:id,event:event,mock:mock,input:request.input)
                let execution=syntax ? "new Function("+Self.literal(source)+");$done({syntax:true});":Self.prelude+"\n"+source
                guard execution.utf8.count<=4*1024*1024 else{throw NativeRuntimeFailure("scriptExecutionLimit","完整原文保留；adapter＋source 執行 bytes 超過既有4MiB限制")}
                var receipt=NativeScriptRunReceipt(id:id,definition:definition,binding:binding,mock:mock,trigger:trigger,globalsSHA256:NativeWire.digest(globals),executionSHA256:NativeWire.digest(Data(execution.utf8)),executionByteCount:execution.utf8.count,status:"admitted",execution:nil)
                receipts[id]=receipt;try persist() // Durable admission precedes every await and launch.
                if !mock {
                    guard let binding,let activation=active[definition.sourceID],activation.definition==definition,activation.binding==binding else{throw NativeRuntimeFailure("scriptNotEnabled","目前來源版本／參數未明示啟用")}
                    try await validate(binding)
                }
                guard !retiring,!cancellation.cancelled,tasks.count+admissions.count<=2,
                      mock || (active[definition.sourceID]?.definition==definition && active[definition.sourceID]?.binding==binding) else{throw NativeRuntimeFailure("scriptRetired","await後完整啟用／binding／worker預算已變更")}
                guard await host.begin(id) else{throw NativeRuntimeFailure("scriptRetired","HTTP host 已退役此run")}
                guard !retiring,!cancellation.cancelled,tasks.count+admissions.count<=2,
                      mock || (active[definition.sourceID]?.definition==definition && active[definition.sourceID]?.binding==binding) else{await host.cancel(id);throw NativeRuntimeFailure("scriptRetired","HTTP入場await後已退役")}
                receipt.status="running";receipts[id]=receipt
                identities[id]=identity
                tasks[id]=Task{await self.execute(id,source:execution,globals:globals,identity:identity,cancellation:cancellation)}
                reply.receipt=receipt;reply.complete=true
            case "query":
                if let after=request.traceAfterSequence {
                    guard let trace else{throw NativeRuntimeFailure("scriptTraceUnavailable","來源追溯尚未開啟；原工作不受影響")}
                    reply.tracePage=try await trace.page(after:after,through:request.traceThroughSequence,digest:request.traceSHA256,offset:request.traceOffset)
                    reply.traceFailureKind=trace.failureKind;reply.traceSourceSessionID=trace.sourceSessionID;reply.complete=true
                    guard try NativeWire.canonical(reply).count<=32_768 else{throw NativeRuntimeFailure("scriptTracePageBound","追溯頁超過保留的 envelope 預算")}
                    return reply // Pure trace read; no fixture tick, dispatch or other query side effect.
                }
                reply.runIDs=Array(receipts.keys);reply.activeSources=Array(active.keys)
                if let id=request.runID {
                    if let receipt=receipts[id]{reply.receipt=receipt}
                    else {
                        let status=await automation?.status()
                        guard status.map({($0.active+$0.pending).contains{$0.runID==id}})==true else{throw NativeRuntimeFailure("outcomeUnknown","原 run 無回條或未執行意圖已撤回；禁止重送")}
                        reply.admittedRunID=id
                    }
                }
                reply.complete=true;reply.joined=await joined()
            case "panels":
                reply.panels=await automation?.panels(open:request.panelOpen==true,scriptID:request.sourceID,eventID:request.id) ?? []
                reply.complete=true
            case "result","logs":
                guard let id=request.runID,let receipt=receipts[id],receipt.finishedAt != nil else{throw NativeRuntimeFailure("scriptNotFinished","原run尚未完成")}
                let data=try values.read((request.command=="result" ? "result-":"logs-")+id.uuidString) ?? Data(),offset=request.offset ?? 0
                guard offset>=0,offset<=data.count else{throw NativeRuntimeFailure("pageRange","結果頁身分不符")}
                let end=min(data.count,offset+32768);reply.data=data.subdata(in:offset..<end);reply.nextOffset=end;reply.complete=end==data.count
            case "externalOperations":
                reply.externalOperations=Self.boundedOperationSummaries(await host.externalOperations())
                reply.complete=true
            case "authorizeRetry":
                guard !retiring else{throw NativeRuntimeFailure("scriptRetired","腳本 owner 正在退役")}
                guard let digest=request.digest,digest.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else{
                    throw NativeRuntimeFailure("scriptInput","重試授權缺少有效 digest")
                }
                _ = try await host.authorizeRetry(digest:digest)
                reply.complete=true
            default:throw NativeRuntimeFailure("scriptMethodUnsupported","沒有此原生腳本操作")
            }
        }catch{reply.code=(error as? NativeRuntimeFailure)?.code ?? "scriptRejected";reply.message=String(describing:error)}
        if traced{trace?.record(.init(kind:.scriptControl,originalEventID:request.id,script:.request(request,session:nil,state:reply.code==nil ? .acknowledged:.rejected)),at:Date())}
        if let receipt=reply.receipt{recordTraceReceipt(receipt)}
        reply.traceSourceSessionID=trace?.sourceSessionID;reply.traceFailureKind=trace?.failureKind
        reply.automation=await automation?.status();return reply
    }
    private func executeScheduled(_ run:NativeAutomationRunSpec) async->NativeScriptPhysicalCompletion {
        let identity=run.scriptHostIdentity
        guard let activation=active[run.scriptID],
              let matched=effectiveBindingForScheduledRun(run),
              let bytes=sources[activation.definition.rawSHA256],let source=String(data:bytes,encoding:.utf8) else{
            return .init(identity:identity,outcome:.cancelled,childTerminated:.yes,callbacksJoined:.yes)
        }
        let id=run.runID,definition=activation.definition,receiptBinding=matched.receiptBinding,cancellation=ScriptCancellation()
        guard !retiring,receipts[id]==nil,tasks.count+admissions.count<2,await automation?.isRunning(run)==true else{
            return .init(identity:identity,outcome:.cancelled,childTerminated:.yes,callbacksJoined:.yes)
        }
        admissions.insert(id);tokens[id]=cancellation;scheduled[id]=run
        defer{admissions.remove(id);scheduled[id]=nil}
        do {
            let snapshot=await automation?.snapshot(for:run),payload=await automation?.notificationPayload(for:run)
            let globals=try Self.globals(definition,run:id,event:definition.options.type=="event" && run.trigger == .manual ? "manually":run.trigger.rawValue,mock:false,input:nil,network:snapshot,eventData:payload,panelTrigger:run.trigger)
            let execution=Self.prelude+"\n"+source
            guard execution.utf8.count<=4*1024*1024 else{throw NativeRuntimeFailure("scriptExecutionLimit","adapter＋source bytes 超過限制")}
            var receipt=NativeScriptRunReceipt(id:id,definition:definition,binding:receiptBinding,mock:false,trigger:run.trigger.rawValue,globalsSHA256:NativeWire.digest(globals),executionSHA256:NativeWire.digest(Data(execution.utf8)),executionByteCount:execution.utf8.count,status:"admitted",execution:nil)
            receipt.automationRun=run;receipts[id]=receipt;try persist()
            guard let liveBinding=effectiveBindingForRun(id,sourceID:run.scriptID,definition:definition,expectedBinding:receiptBinding) else{
                throw NativeRuntimeFailure("scriptRetired","排程入場前完整版本已退役")
            }
            try await validate(liveBinding)
            guard !retiring,!cancellation.cancelled,
                  effectiveBindingForRun(id,sourceID:run.scriptID,definition:definition,expectedBinding:receiptBinding) != nil,
                  await automation?.isRunning(run)==true else{throw NativeRuntimeFailure("scriptRetired","排程入場 await 後完整版本已退役")}
            guard await host.begin(id) else{throw NativeRuntimeFailure("scriptRetired","排程 HTTP host 已退役")}
            guard !retiring,!cancellation.cancelled,tasks.count+admissions.count<=2,
                  effectiveBindingForRun(id,sourceID:run.scriptID,definition:definition,expectedBinding:receiptBinding) != nil,
                  await automation?.isRunning(run)==true else{await host.cancel(id);throw NativeRuntimeFailure("scriptRetired","排程 HTTP 入場 await 後已退役")}
            receipt.status="running";receipts[id]=receipt;identities[id]=identity
            let task=Task{await self.execute(id,source:execution,globals:globals,identity:identity,cancellation:cancellation)}
            tasks[id]=task;admissions.remove(id);await task.value
            guard let completed=receipts[id] else{return .init(identity:identity,outcome:.outcomeUnknown,childTerminated:.unknown,callbacksJoined:.unknown)}
            var outcome=Self.completionOutcome(status:completed.status,externalOutcome:completed.execution?.externalOutcome)
            var panelResult:NativeScriptPanelResult?
            if outcome == .completed,definition.options.automation?.panel==true {
                do {
                    guard let bytes=try values.read("result-"+id.uuidString) else{throw NativeRuntimeFailure("panelResultRejected","Panel 原結果不存在；原回條保留")}
                    guard bytes.count==completed.resultBytes,NativeWire.digest(bytes)==completed.resultSHA256 else{throw NativeRuntimeFailure("panelResultRejected","Panel 原結果 bytes/digest 不符；原結果保留")}
                    panelResult=try NativeScriptPanelResult.decode(bytes,name:definition.options.automation?.presentation?.name ?? definition.name)
                } catch {
                    // This is a completed worker with a rejected Panel value,
                    // never an admission failure or a claim that it did not launch.
                    outcome = .failed
                    var rejected=completed;rejected.status="panelResultRejected";receipts[id]=rejected;try? persist();recordTraceReceipt(rejected)
                }
            }
            return .init(identity:identity,outcome:outcome,childTerminated:completed.workerTermination ?? .unknown,callbacksJoined:completed.callbackCompletion ?? .unknown,panel:panelResult?.text,panelResult:panelResult)
        }catch {
            cancellation.cancel();await host.cancel(id);await host.discardFinished(id)
            if var receipt=receipts[id] {receipt.status="admissionRejected";receipt.finishedAt=Date();receipt.didNotLaunch=true;receipt.workerTermination = .yes;receipt.callbackCompletion = .yes;receipts[id]=receipt;try? persist();recordTraceReceipt(receipt)}
            tokens[id]=nil;identities[id]=nil;preservedRunBindings[id]=nil
            return .init(identity:identity,outcome:.cancelled,childTerminated:.yes,callbacksJoined:.yes)
        }
    }
    private func execute(_ id:UUID,source:String,globals:Data,identity:ScriptRunIdentity,cancellation:ScriptCancellation) async {
        guard let before=receipts[id] else{return}
        var result:ScriptExecution,supervisorEntered=false,ownership:NativeScriptWorkerOwnership?
        let ipcRoot=URL(fileURLWithPath:root.path).appendingPathComponent("script-rpc",isDirectory:true).appendingPathComponent(id.uuidString,isDirectory:true)
        var rpcDirectoryCreated=false
        do {
            try pin.revalidate()
            if let beforeBinding=before.binding {
                guard let liveBinding=effectiveBindingForRun(id,sourceID:before.definition.sourceID,definition:before.definition,expectedBinding:beforeBinding) else{
                    throw NativeRuntimeFailure("scriptRetired","launch await 前啟用已退役")
                }
                try await validate(liveBinding)
            }
            guard !retiring,!cancellation.cancelled,
                  before.mock || effectiveBindingForRun(id,sourceID:before.definition.sourceID,definition:before.definition,expectedBinding:before.binding) != nil else{throw NativeRuntimeFailure("scriptRetired","launch await 後啟用已退役")}
            // This per-run host is a transport adapter only. Its empty private
            // directory never stores source, values or HTTP outcomes. All such
            // APIs below are delegated to the one shared existing ScriptHost.
            try FileManager.default.createDirectory(at:ipcRoot,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            rpcDirectoryCreated=true
            let rpcHost=try ScriptHost(root:ipcRoot,vault:MemoryVault())
            await rpcHost.setControl{[weak self] data,run in await self?.adapterCall(data,run:run) ?? Data("{\"error\":\"native-owner-offline\"}".utf8)}
            guard !retiring,!cancellation.cancelled else{throw NativeRuntimeFailure("scriptRetired","adapter await 後已退役")}
            supervisorEntered=true
            let owned=await supervisor.run(source:source,globals:globals,name:before.definition.name,timeout:before.definition.options.timeout,
                context:ScriptHostContext(run:identity,sourceID:before.definition.namespace,endpoint:nil,policies:[],mock:false),host:rpcHost,cancellation:cancellation,externalCancel:{await self.host.cancel(id)},observed:{await self.recordOwnership($0)})
            result=owned.execution;ownership=owned.ownership
            while !(await rpcHost.idle){try? await Task.sleep(for:.milliseconds(10))}
            try? FileManager.default.removeItem(at:ipcRoot)
            rpcDirectoryCreated=false
        }catch{
            cancellation.cancel();result=ScriptExecution.nativeCancelled(identity:identity,name:before.definition.name)
        }
        if rpcDirectoryCreated {try? FileManager.default.removeItem(at:ipcRoot)}
        await host.cancel(id)
        // Counters retain every delegated HTTP/control/notification task until
        // its actual await completes; they are per run, not host.idle snapshots.
        while (controlCounts[id] ?? 0)>0{try? await Task.sleep(for:.milliseconds(10))}
        await host.discardFinished(id)
        var receipt=before;receipt.status=result.status;receipt.execution=result;receipt.finishedAt=Date();receipt.hostHTTPJoined=true;receipt.controlsJoined=true
        receipt.workerOwnership=ownership
        receipt.didNotLaunch = !supervisorEntered || ownership?.didNotLaunch==true
        receipt.workerTermination = !supervisorEntered || ownership?.joined==true ? .yes:.unknown
        receipt.callbackCompletion = !supervisorEntered || ownership?.callbacksJoined==true ? .yes:.unknown
        if let outcome=outcomes[id],receipt.execution?.externalOutcome != "unknown"{receipt.execution?.externalOutcome=outcome}
        let value=result.value ?? Data(),logs=Data(result.logs.joined(separator:"\n").utf8)
        receipt.resultBytes=value.count;receipt.resultSHA256=NativeWire.digest(value);receipt.logBytes=logs.count;receipt.logSHA256=NativeWire.digest(logs)
        do{try values.write(value,key:"result-"+id.uuidString);try values.write(logs,key:"logs-"+id.uuidString)}catch{receipt.status="resultStorageFailed"}
        receipt.execution?.value=nil;receipt.execution?.logs=[];receipts[id]=receipt
        try? persist();recordTraceReceipt(receipt);tokens[id]=nil;tasks[id]=nil;identities[id]=nil;adapterReplies[id]=nil;controlCounts[id]=nil;outcomes[id]=nil;preservedRunBindings[id]=nil
        await pruneCompletedReceipts()
    }
    package func pruneCompletedReceipts(now:Date=Date()) async {
        let status=await automation?.status()
        let heldByAutomation=Set((status?.active ?? []).map(\.runID)+(status?.pending ?? []).map(\.runID))
        let cutoff=now.addingTimeInterval(-Self.retainedReceiptMaxAge)
        let eligible=receipts.values.filter { receipt in
            guard let finished=receipt.finishedAt,
                  tasks[receipt.id]==nil,
                  !admissions.contains(receipt.id),
                  readinessOperations[receipt.id]==nil,
                  (controlCounts[receipt.id] ?? 0)==0,
                  scheduled[receipt.id]==nil,
                  !heldByAutomation.contains(receipt.id),
                  receipt.workerTermination != .unknown,
                  !(receipt.status=="outcomeUnknown" && receipt.execution?.childReaped != true && receipt.didNotLaunch != true) else{
                return false
            }
            _ = finished
            return true
        }.sorted { lhs, rhs in
            let lTime=lhs.finishedAt ?? lhs.startedAt,rTime=rhs.finishedAt ?? rhs.startedAt
            if lTime != rTime {return lTime>rTime}
            if lhs.startedAt != rhs.startedAt {return lhs.startedAt>rhs.startedAt}
            return lhs.id.uuidString>rhs.id.uuidString
        }
        var evictedIDs:[UUID]=[]
        for (index,receipt) in eligible.enumerated() {
            let finished=receipt.finishedAt ?? receipt.startedAt
            if index>=Self.retainedReceiptLimit || finished<cutoff {
                evictedIDs.append(receipt.id)
            }
        }
        guard !evictedIDs.isEmpty else{return}
        for id in evictedIDs {
            receipts[id]=nil
            removeScriptRPCDirectory(id)
        }
        try? persist()
        let keys=evictedIDs.flatMap{["result-"+$0.uuidString,"logs-"+$0.uuidString]}
        try? values.remove(keys:keys)
    }
    private func removeScriptRPCDirectory(_ id:UUID) {
        let rpcRoot=URL(fileURLWithPath:root.path).appendingPathComponent("script-rpc",isDirectory:true).appendingPathComponent(id.uuidString,isDirectory:true)
        try? FileManager.default.removeItem(at:rpcRoot)
    }
    private func cleanupOrphanScriptRPCDirectories(in directory:URL) {
        let rpcBase=directory.appendingPathComponent("script-rpc",isDirectory:true)
        guard let children=try? FileManager.default.contentsOfDirectory(at:rpcBase,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles]) else{return}
        for child in children {
            guard let id=UUID(uuidString:child.lastPathComponent) else{continue}
            guard tasks[id]==nil,!admissions.contains(id) else{continue}
            if receipts[id]==nil || receipts[id]?.finishedAt != nil {
                try? FileManager.default.removeItem(at:child)
            }
        }
    }
    private static func boundedOperationSummaries(_ operations:[ExternalOperation])->[NativeExternalOperationSummary] {
        let prioritized=operations.sorted { lhs, rhs in
            let lhsActive=lhs.state == .unknown || lhs.state == .submitted
            let rhsActive=rhs.state == .unknown || rhs.state == .submitted
            if lhsActive != rhsActive {return lhsActive}
            if lhs.recordedAt != rhs.recordedAt {return lhs.recordedAt>rhs.recordedAt}
            return lhs.id.uuidString<rhs.id.uuidString
        }
        var result:[NativeExternalOperationSummary]=[]
        result.reserveCapacity(min(prioritized.count,160))
        let byteBudget=44*1024
        var estimatedBytes=2
        for op in prioritized {
            let summary=NativeExternalOperationSummary(id:op.id,requestDigest:op.requestDigest,state:op.state.rawValue,recordedAt:op.recordedAt,scriptHash:op.run.scriptHash)
            let itemBytes=(try? NativeWire.canonical(summary).count) ?? 300
            if !result.isEmpty && estimatedBytes+itemBytes+1>byteBudget {break}
            result.append(summary)
            estimatedBytes+=itemBytes+1
        }
        return result
    }
    private func recordOwnership(_ ownership:NativeScriptWorkerOwnership) {
        let id=ownership.run.runID
        guard identities[id]==ownership.run,tasks[id] != nil,var receipt=receipts[id],receipt.status=="running" else{return}
        receipt.workerOwnership=ownership;receipts[id]=receipt;try? persist();recordTraceReceipt(receipt)
    }
    private func recordTraceReceipt(_ receipt:NativeScriptRunReceipt) {
        do {
            let value=try NativeAutomationTraceScript.receipt(receipt)
            trace?.record(.init(kind:.scriptReceipt,originalEventID:receipt.automationRun?.eventID ?? receipt.id,script:value),at:receipt.finishedAt ?? receipt.startedAt)
        }catch{trace?.recordProjectionFailure(eventID:receipt.id,kind:(error as? NativeLogbookFailure)?.kind ?? .ownershipMismatch)}
    }
    private func joined()async->Bool {
        let idle=await host.idle,unjoined=receipts.values.contains{$0.workerTermination == .unknown || ($0.status=="outcomeUnknown" && $0.execution?.childReaped != true && $0.didNotLaunch != true)}
        await automation?.joinCompletedRuns()
        let status=await automation?.status()
        let driverJoined=status.map{$0.active.isEmpty && $0.pending.isEmpty && $0.ownedRunCount==0 && $0.ownedProbeCount==0} ?? true
        return tasks.isEmpty && readinessOperations.isEmpty && admissions.isEmpty && controlCounts.values.allSatisfy{$0==0} && idle && !unjoined && driverJoined
    }
    private func readinessActivation(_ run:NativeAutomationRunSpec,policy:UUID)async throws->(Activation,NativeScriptReadiness) {
        guard !retiring,let value=active[run.scriptID],let matched=effectiveBindingForScheduledRun(run),
              let readiness=value.definition.options.automation?.readiness,readiness.id==policy,
              value.definition.sourceID==run.scriptID,value.definition.versionID==run.version.versionID,value.definition.rawSHA256==run.version.scriptSHA256
        else{throw NativeRuntimeFailure("scriptReadinessExpired","就緒條件的原來源／版本／完整配置已失效")}
        try await validate(matched.liveBinding)
        // Exact membership in the original coordinator's active run includes
        // definitionSHA256; do not reimplement its private digest contract.
        guard !retiring,effectiveBindingForRun(run.runID,sourceID:run.scriptID,definition:value.definition,expectedBinding:matched.receiptBinding) != nil,
              let state=await automation?.status(),state.active.contains(run),state.networkEpoch==run.networkEpoch,state.phases[run.runID]=="awaitingReadiness"
        else{throw NativeRuntimeFailure("scriptReadinessExpired","就緒 await 後原完整 run／epoch 已失效")}
        return (Activation(definition:value.definition,binding:matched.liveBinding),readiness)
    }
    private func probeReadiness(_ run:NativeAutomationRunSpec,policy:UUID,deadline:Double)async->(TriState,TriState) {
        guard readinessOperations[run.runID]==nil else{return (.unknown,.unknown)}
        let operation=NativeScriptReadinessOperation();readinessOperations[run.runID]=operation
        let started=ProcessInfo.processInfo.systemUptime
        var result=NativeScriptReadinessResult(.unknown),kind="unknown",targetSHA="",policySHA="",binding:NativeScriptBinding?
        do {
            let (activation,condition)=try await readinessActivation(run,policy:policy)
            binding=activation.binding;kind=condition.kind;targetSHA=NativeWire.digest(Data((condition.target ?? "").utf8));policySHA=NativeWire.digest(Data((condition.policy ?? "").utf8))
            guard deadline.isFinite,deadline>started else{throw NativeRuntimeFailure("scriptReadinessTimeout","就緒條件已到期")}
            var attempts=0
            while ProcessInfo.processInfo.systemUptime<deadline,!operation.cancellation.cancelled {
                attempts+=1;_ = try await readinessActivation(run,policy:policy)
                if kind=="http" {
                    guard let raw=condition.target,let url=URL(string:raw),["http","https"].contains(url.scheme ?? ""),url.host != nil,url.user==nil,url.password==nil,
                          let selected=condition.policy,!selected.isEmpty,let broker=try await networkContext(activation.binding),broker.policies.contains(selected)
                    else{throw NativeRuntimeFailure("scriptReadinessPolicyUnknown","HTTP 就緒需明示有效網址與已確認的具名策略；不自動使用 DIRECT")}
                    _ = try await readinessActivation(run,policy:policy)
                    let remaining=min(3,deadline-ProcessInfo.processInfo.systemUptime)
                    guard remaining>0 else{break}
                    let session=try HTTPTransport.session(endpoint:.init(port:Int(broker.port),username:CoreNetworkHelpers.brokerUsername(for:selected),password:broker.password),redirects:false,cookies:false,timeout:remaining)
                    operation.use(session)
                    do {
                        let response=try await HTTPTransport.request(session:session,url:url,limit:65536)
                        session.invalidateAndCancel();operation.use(nil)
                        let after=try await networkContext(activation.binding)
                        guard let after,after.id==broker.id,after.sourceSHA256==broker.sourceSHA256,after.port==broker.port,after.policies==broker.policies else{throw NativeRuntimeFailure("scriptReadinessExpired","HTTP 返回後原具名策略入口已失效")}
                        result = .init((200..<300).contains(response.status) ? .yes:.no,.yes,["basis":"GET through exact verified named current Core broker; no redirect/cookie/DIRECT fallback","HTTPStatus":String(response.status),"HTTPTransportReturned":"true","responseSHA256":NativeWire.digest(response.data),"responseBytes":String(response.data.count),"brokerID":broker.id.uuidString,"brokerSourceSHA256":broker.sourceSHA256])
                    }catch{
                        session.invalidateAndCancel();operation.use(nil)
                        result = .init(.unknown,.yes,["basis":"original HTTPTransport Task returned","HTTPTransportReturned":"true","error":(error as? NativeRuntimeFailure)?.code ?? "http-transport-unknown"])
                    }
                }else {
                    guard let readinessListener else{throw NativeRuntimeFailure("scriptReadinessListenerUnknown","原核心 listener 觀察未配置")}
                    let context=try await readinessListener(activation.binding,condition)
                    _ = try await readinessActivation(run,policy:policy)
                    if kind=="listener"{result=try await NativeScriptReadinessProbe.listener(context)}
                    else if kind=="dns" {
                        guard condition.policy==nil || condition.policy=="",let target=condition.target else{throw NativeRuntimeFailure("scriptReadinessDNSPolicyUnknown","DNS 就緒使用目前核心既有路由；不能推定單次 policy 覆寫")}
                        let name=try NativeScriptReadinessConfiguration.target(target,dns:true)?.name ?? target
                        result=await NativeScriptReadinessProbe.dns(context,name:name,deadline:deadline,operation:operation)
                    }else{throw NativeRuntimeFailure("scriptReadinessTarget","未知就緒種類")}
                    try await context.verify()
                }
                result.details["attempts"]=String(attempts)
                _ = try await readinessActivation(run,policy:policy)
                if operation.cancellation.cancelled || ProcessInfo.processInfo.systemUptime>=deadline{result = .init(.unknown,result.callbacksJoined,result.details);break}
                if result.result == .yes || result.callbacksJoined != .yes{break}
                try? await Task.sleep(for:.milliseconds(100))
            }
            if operation.cancellation.cancelled || ProcessInfo.processInfo.systemUptime>=deadline{result = .init(.unknown,result.callbacksJoined,result.details)}
        }catch{var info=result.details;info["error"]=(error as? NativeRuntimeFailure)?.code ?? "readiness-unknown";result = .init(.unknown,result.callbacksJoined,info)}
        operation.use(nil)
        if result.callbacksJoined == .yes{readinessOperations[run.runID]=nil}
        return (result.result,result.callbacksJoined)
    }
    private func recordExternalOutcome(_ object:[String:Any],runID:UUID) {
        guard let outcome=object["externalOutcome"] as? String,["confirmed","unknown"].contains(outcome),outcomes[runID] != "unknown" else{return}
        outcomes[runID]=outcome
    }
    private func adapterCall(_ data:Data,run:ScriptRunIdentity)async->Data {
        func json(_ value:[String:Any])->Data{(try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys)) ?? Data()}
        let id=run.runID
        guard !retiring,identities[id]==run,let receipt=receipts[id],tasks[id] != nil,tokens[id]?.cancelled==false,
              let request=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{return json(["error":"script-run-retired"])}
        controlCounts[id,default:0]+=1;defer{controlCounts[id,default:0]-=1}
        do {
            var liveBinding:NativeScriptBinding?
            if let receiptBinding=receipt.binding {
                guard let resolved=effectiveBindingForRun(id,sourceID:receipt.definition.sourceID,definition:receipt.definition,expectedBinding:receiptBinding) else{
                    throw NativeRuntimeFailure("scriptRetired","RPC 前完整基準已退役")
                }
                try await validate(resolved)
                liveBinding=resolved
            }
            guard !retiring,tokens[id]?.cancelled==false,
                  receipt.mock || effectiveBindingForRun(id,sourceID:receipt.definition.sourceID,definition:receipt.definition,expectedBinding:receipt.binding) != nil else{throw NativeRuntimeFailure("scriptRetired","RPC await 後完整基準已退役")}
            if !receipt.mock {guard await accepts(run) else{throw NativeRuntimeFailure("scriptRunExpired","完整 run／revision／source／network epoch 已失效")}}
            let broker:NativeScriptBrokerConfiguration?
            if let liveBinding{broker=try await networkContext(liveBinding)}else{broker=nil}
            guard !retiring,tokens[id]?.cancelled==false,identities[id]==run else{throw NativeRuntimeFailure("scriptRetired","網路入口 await 後原 run 已退役")}
            if !receipt.mock {guard await accepts(run) else{throw NativeRuntimeFailure("scriptRunExpired","網路入口 await 後完整 run／network epoch 已失效")}}
            let context=ScriptHostContext(run:run,sourceID:receipt.definition.namespace,endpoint:broker?.endpoint,policies:receipt.mock ? ["DIRECT"]:broker?.policies ?? [],mock:receipt.mock)
            if request["op"] as? String=="tideway.logbook",let text=request["content"] as? String,text.hasPrefix(Self.syncPrefix),let bytes=String(text.dropFirst(Self.syncPrefix.count)).data(using:.utf8),let body=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
                ["store.read","store.write","notify"].contains(body["op"] as? String ?? "") {
                let result=await host.call(bytes,context:context);adapterReplies[id]=result;return json(["ok":true])
            }
            if request["op"] as? String=="tideway.groups",let result=adapterReplies.removeValue(forKey:id){return json(["value":["$nativeReply":try JSONSerialization.jsonObject(with:result)]])}
            if request["op"] as? String=="tideway.retest",let text=request["group"] as? String,text.hasPrefix(Self.httpPrefix),let bytes=String(text.dropFirst(Self.httpPrefix.count)).data(using:.utf8),let body=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],body["op"] as? String=="http.start" {
                let result=await host.call(bytes,context:context),object=(try? JSONSerialization.jsonObject(with:result)) as? [String:Any] ?? ["error":"native-http-error"]
                recordExternalOutcome(object,runID:id)
                return json(["value":object,"externalOutcome":object["externalOutcome"] ?? "none"])
            }
            if receipt.mock{return json(["error":"control-disabled-in-editor-mock"])}
            let result=await nativeControl(data,run)
            if let object=(try? JSONSerialization.jsonObject(with:result)) as? [String:Any]{recordExternalOutcome(object,runID:id)}
            return result
        }catch{return json(["error":String(describing:error)])}
    }
    // Driver-owned cancel actions already wait their own executor/receiver.
    // Only external callers wait automation here, avoiding a callback cycle.
    private func cancelRun(_ id:UUID,joinAutomation:Bool=true) async {
        readinessOperations[id]?.cancel()
        tokens[id]?.cancel();await host.cancel(id)
        if let task=tasks[id]{await task.value}
        while admissions.contains(id){try? await Task.sleep(for:.milliseconds(10))}
        if joinAutomation{await automation?.joinRun(id)}
    }
    package func cancel(sourceID:UUID?=nil,disable:Bool) async {
        let ids=receipts.values.filter{(tasks[$0.id] != nil || admissions.contains($0.id)) && (sourceID==nil || $0.definition.sourceID==sourceID)}.map(\.id)
        if disable{if let sourceID{active[sourceID]=nil}else{active.removeAll()}}
        for id in ids{tokens[id]?.cancel()}
        for id in ids{await cancelRun(id)}
    }
    package func retire() async->Bool {
        if let retirementJoined{return retirementJoined}
        retiring=true;uploads.removeAll();activationOperations.removeAll()
        var driverJoined=true
        let hadNoOwnedAutomationWork = automation == nil
            && active.isEmpty
            && tasks.isEmpty
            && admissions.isEmpty
            && readinessOperations.isEmpty
            && scheduled.isEmpty
            && controlCounts.values.allSatisfy { $0 == 0 }
        if automation==nil,FileManager.default.fileExists(atPath:URL(fileURLWithPath:root.path).appendingPathComponent("native-automation-binding-v1.json").path) {
            do {
                _ = try await driver()
            } catch {
                let isUnopenedOwnershipOrDecodeFailure: Bool = {
                    if let failure = error as? NativeRuntimeFailure, failure.code == "automationOwnership" {
                        return true
                    }
                    if error is DecodingError {
                        return true
                    }
                    return false
                }()
                if !(hadNoOwnedAutomationWork && isUnopenedOwnershipOrDecodeFailure) {
                    driverJoined=false
                }
            }
        }
        if let automation {
            driverJoined = await automation.retire() && driverJoined
        }
        active.removeAll()
        await cancel(disable:true)
        while !(await host.idle){try? await Task.sleep(for:.milliseconds(10))}
        let hostJoined=await joined(),complete=driverJoined && hostJoined
        _ = await trace?.closeAndJoin() // Original writer Tasks return; trace IO never changes control retirement.
        retirementJoined=complete;return complete
    }
    private static func literal(_ value:String)->String{String(decoding:try! JSONEncoder().encode(value),as:UTF8.self)}
    private static let syncPrefix="TIDEWAY_NATIVE_HOST_V1:",httpPrefix="TIDEWAY_NATIVE_HTTP_V1:"
    private static let prelude="""
    globalThis.$environment=Object.freeze({system:"macOS",language:"zh-Hant",compatibility:"Tideway Tideway native/JSC"});
    globalThis.$utils=Object.freeze({});
    (function(){
      const native=$tideway,originalLog=console.log;
      function rawCall(body){if(!native.logbook("TIDEWAY_NATIVE_HOST_V1:"+JSON.stringify(body)))throw new Error("native-host-rejected");return native.selectGroupDetails().$nativeReply;}
      function call(body){const result=rawCall(body);if(result&&result.error)throw new Error(result.error);return result;}
      function normalizeResponse(resp){if(!resp||typeof resp!=="object")return resp||null;const code=resp.statusCode!==undefined?resp.statusCode:resp.status;const status=resp.status!==undefined?resp.status:resp.statusCode;return Object.assign({},resp,{status:status,statusCode:code});}
      const defer=fn=>{try{if(typeof setTimeout==="function"){setTimeout(fn,0);return;}}catch(_){}Promise.resolve().then(fn);};
      globalThis.console=Object.freeze({log:(...v)=>originalLog(v.map(x=>{if(typeof x==='object'){try{return JSON.stringify(x);}catch(_){return String(x);}}return String(x);}).join(' '))});
      globalThis.$persistentStore=Object.freeze({read:key=>{const result=rawCall({op:"store.read",key:key===undefined?null:key});if(result&&result.error){if(result.code==="storageIO")return null;throw new Error(result.error);}return result.value;},write:(value,key)=>{const result=rawCall({op:"store.write",value:value===undefined?null:value,key:key===undefined?null:key});if(result&&result.error){if(result.code==="storageIO")return false;throw new Error(result.error);}return result.ok;}});
      globalThis.$notification=Object.freeze({post:(title,subtitle,body,options,...extra)=>{if(globalThis.$event&&$event.name==="notification")throw new Error("notification-loop");if(extra.some(v=>v!==undefined))throw new Error("unsupported-notification-options");if(options!==undefined&&options!==null&&(typeof options!=="object"||Array.isArray(options)))throw new Error("unsupported-notification-options");const request={op:"notify"};if(title!==undefined&&title!==null)request.title=String(title);if(subtitle!==undefined&&subtitle!==null)request.subtitle=String(subtitle);if(body!==undefined&&body!==null)request.body=String(body);return call(request);}});
      const http={};for(const method of ["get","post","put","delete","head","options","patch"]){http[method]=(options,callback)=>{if(typeof callback!=="function")throw new Error("callback-required");try{native.retestGroup("TIDEWAY_NATIVE_HTTP_V1:"+JSON.stringify({op:"http.start",method,options:typeof options==="string"?{url:options}:options}),value=>callback(value.error||null,normalizeResponse(value.response),value.data===undefined?null:value.data));}catch(err){const message=String((err&&err.message)||err);defer(()=>callback(message,null,null));}};}globalThis.$httpClient=Object.freeze(http);
      globalThis.$httpAPI=function(method,path,bodyOrCallback,maybeCallback){
        let body=bodyOrCallback,callback=maybeCallback;
        if(typeof bodyOrCallback==="function"&&maybeCallback===undefined){callback=bodyOrCallback;body=null;}
        if(typeof callback!=="function")throw new Error("callback-required");
        const m=String(method||"GET").toUpperCase(),p=String(path||"");
        defer(()=>{
          try{
            if(m==="GET"&&p==="/v1/policies"){const details=native.selectGroupDetails();callback(null,{status:200,statusCode:200},JSON.stringify(details));return;}
            if(m==="POST"&&p==="/v1/policies/select"){const payload=typeof body==="string"?JSON.parse(body):(body||{});const ok=native.setSelectGroupPolicy(payload.group_name||payload.group||"",payload.policy||"");callback(null,{status:200,statusCode:200},JSON.stringify({ok:!!ok}));return;}
            if(m==="GET"&&p==="/v1/outbound"){const details=native.selectGroupDetails();callback(null,{status:200,statusCode:200},JSON.stringify({mode:(details&&details.mode)||"rule",details}));return;}
            if(m==="POST"&&p==="/v1/outbound"){const payload=typeof body==="string"?JSON.parse(body):(body||{});const ok=native.setOutboundMode(payload.mode||"");callback(null,{status:200,statusCode:200},JSON.stringify({ok:!!ok}));return;}
          }catch(e){callback({error:String((e&&e.message)||e)},null,null);return;}
          callback({error:"unsupported-http-api:"+m+" "+p},null,null);
        });
      };
    })();
    """
    package struct PanelGlobals:Equatable,Sendable {package let input:[String:String],trigger:String}
    package static func completionOutcome(status:String,externalOutcome:String?)->NativeAutomationOutcome {
        externalOutcome=="unknown" ? .outcomeUnknown:status=="success" ? .completed:status=="cancelled" ? .cancelled:.failed
    }
    package static func panelGlobals(_ definition:NativeScriptDefinition,trigger:NativeAutomationTrigger,mock:Bool=false)throws->PanelGlobals? {
        guard !mock,definition.options.automation?.panel==true,let presentation=definition.options.automation?.presentation,
              trigger == .panelMenuOpen || trigger == .panelButton else{return nil}
        try definition.options.verify()
        return .init(input:["purpose":"panel","panelName":presentation.name],trigger:trigger == .panelButton ? "button":"auto-interval")
    }
    private static func globals(_ definition:NativeScriptDefinition,run:UUID,event:String,mock:Bool,input:Data?,network:NetworkSnapshot?=nil,eventData:[String:String]?=nil,panelTrigger:NativeAutomationTrigger?=nil)throws->Data {
        var value:[String:Any]=["$script":["name":definition.name,"type":definition.options.type,"startTime":Date().timeIntervalSince1970,"sessionID":String(run.uuidString.prefix(8)),"binaryBodyMode":false],
                               "$network":["wifi":["ssid":NSNull(),"bssid":NSNull()],"v4":["primaryAddress":NSNull(),"primaryInterface":NSNull(),"primaryRouter":NSNull()],"v6":["primaryAddress":NSNull(),"primaryInterface":NSNull()],"dns":NSNull(),"availability":"unknown; unavailable fields are null"]]
        if let argument=definition.options.argument{value["$argument"]=argument}
        if let network {
            func nullable(_ string:String?)->Any{string.map{$0 as Any} ?? NSNull()}
            value["$network"]=["wifi":["ssid":nullable(network.ssid),"bssid":nullable(network.bssid)],
                "v4":["primaryAddress":nullable(network.addresses.first{!$0.contains(":")}),"primaryInterface":nullable(network.interfaceName),"primaryRouter":nullable(network.router)],
                "v6":["primaryAddress":nullable(network.addresses.first{$0.contains(":")}),"primaryInterface":nullable(network.interfaceName)],"dns":NSNull(),"availability":"observed physical snapshot; unavailable fields are null"]
        }
        if definition.options.type=="event"{var body:[String:Any]=["name":event];if let eventData{body["data"]=eventData};value["$event"]=body}
        if definition.options.type=="cron"{value["$cronexp"]=definition.options.cronexp}
        if mock{value["$trigger"]="editor"}
        if let panelTrigger,let panel=try panelGlobals(definition,trigger:panelTrigger,mock:mock) {
            value["$input"]=panel.input;value["$trigger"]=panel.trigger
            // Mac position is UNKNOWN. No position or caller-provided event/network is invented.
        }
        if let input {
            guard input.count<=16384,let object=try JSONSerialization.jsonObject(with:input) as? [String:Any],Set(object.keys).isSubset(of:["$event","$input","$network","$cronexp"]) else{throw NativeRuntimeFailure("scriptInput","輸入僅接受明示模擬／類型欄位，最多16KiB")}
            guard mock || object.isEmpty else{throw NativeRuntimeFailure("scriptInput","真實手動工作不接受偽造事件／網路輸入")}
            for (key,item) in object{value[key]=item}
        }
        return try JSONSerialization.data(withJSONObject:value,options:.sortedKeys)
    }
}
