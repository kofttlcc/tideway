import Foundation
import IOKit
import IOKit.pwr_mgt
import XiliuCore
import XiliuNativeDocument

package struct NativeScriptPhysicalCompletion:Sendable {
    package let identity:ScriptRunIdentity
    package let outcome:NativeAutomationOutcome
    package let childTerminated,callbacksJoined:TriState
    package let panel:PanelCache.Content?
    package let panelResult:NativeScriptPanelResult?
    package init(identity:ScriptRunIdentity,outcome:NativeAutomationOutcome,childTerminated:TriState,callbacksJoined:TriState,panel:PanelCache.Content?=nil,panelResult:NativeScriptPanelResult?=nil){self.identity=identity;self.outcome=outcome;self.childTerminated=childTerminated;self.callbacksJoined=callbacksJoined;self.panel=panel;self.panelResult=panelResult}
}
private struct NativeScriptAutomationOwnership:Codable {
    let version:Int
    let root:NativeDirectoryPin
    let ownership:NativeLogbookOwnership
    let volumeUUID:String?
}
package struct NativeScriptPanelReceipt:Codable,Sendable {
    package let scriptID:UUID
    package let title,content:String?
    package let updatedAt,expiresAt:Date?
    package let freshness:NativeScriptPanelFreshness
    package let style,icon,iconColor:String?
    package init(scriptID:UUID,title:String?,content:String?,updatedAt:Date?,expiresAt:Date?,freshness:NativeScriptPanelFreshness,style:String?=nil,icon:String?=nil,iconColor:String?=nil){self.scriptID=scriptID;self.title=title;self.content=content;self.updatedAt=updatedAt;self.expiresAt=expiresAt;self.freshness=freshness;self.style=style;self.icon=icon;self.iconColor=iconColor}
}
package enum NativeScriptPanelFreshness:String,Codable,Sendable {
    case neverSucceeded,fresh,expired,failedRefresh,clockRollback,unknown
}
package struct NativeScriptAutomationReceipt:Codable,Sendable {
    package let persistence:String,checkpointSequence:UInt64,networkEpoch:UInt64,networkSource:String
    package let sleeping:Bool
    package let enabled:[UUID],active:[NativeAutomationRunSpec],pending:[NativeAutomationRunSpec]
    package let outcomes:[UUID:String],reasons:[String:UInt64],phases:[UUID:String]
    package let monitorRunning:Bool
    package let ownedRunCount,ownedProbeCount:Int
}
// The coordinator proposes work; this actor owns every executor/probe await.
// A persisted phase or a process lookup never supplies a physical join receipt.
package actor NativeScriptAutomationDriver {
    package typealias Execute=@Sendable (NativeAutomationRunSpec) async->NativeScriptPhysicalCompletion
    package typealias Cancel=@Sendable (NativeAutomationRunSpec) async->Void
    package typealias Probe=@Sendable (NativeAutomationRunSpec,UUID,Double) async->(TriState,TriState)
    private let root:NativeDirectoryPin,coordinator:NativeAutomationCoordinator,producer:NativeNetworkObservationProducer
    private let execute:Execute,cancel:Cancel,probe:Probe
    private let now:@Sendable ()->NativeAutomationClock
    private var runs:[UUID:Task<NativeScriptPhysicalCompletion,Never>]=[:]
    private struct RunJoin {
        let run:NativeAutomationRunSpec,token:UUID
        let executor:Task<NativeScriptPhysicalCompletion,Never>,receiver:Task<Void,Never>
    }
    // Retain both original Tasks until their own values return, including the
    // interval after finished removes runs but before its completion receiver returns.
    private var runJoins:[UUID:RunJoin]=[:]
    private var completedRunReceivers:Set<UUID>=[]
    private var probes:[UUID:Task<(TriState,TriState),Never>]=[:]
    // Exact original probe Task return; memory-only, never inferred from an empty task dictionary.
    private var completedProbeJoins:[UUID:(run:NativeAutomationRunSpec,callbacksJoined:TriState)]=[:]
    private var timer:Task<Void,Never>?,sleepObserver:NativeScriptSleepObserver?
    private var lifetime:UUID?,retired=false
    private var network:NativeNetworkObservationReceipt?
    private var panelIDs:Set<UUID>=[]
    private var boundProfiles:[UUID:UUID]=[:]
    private var pendingRebinds:[UUID:(definition:NativeScriptDefinition,binding:NativeScriptBinding)]=[:]
    private var panelProjection=NativeScriptPanelProjection()
    private var retirementJoined:Bool?
    private var notificationPayloads:[UUID:[String:String]]=[:]
    package init(root:NativeDirectoryPin,source:any NativeNetworkCaptureSource=NativeNetworkOSCaptureSource(),
                 clock:@escaping @Sendable ()->NativeAutomationClock={.init(wallTime:Date(),uptime:ProcessInfo.processInfo.systemUptime)},
                 trace:NativeAutomationTraceStore?=nil,
                 execute:@escaping Execute,cancel:@escaping Cancel,probe:@escaping Probe)throws {
        try NativeFiles.verify(root)
        self.root=root;self.execute=execute;self.cancel=cancel;self.probe=probe;now=clock
        let directory=URL(fileURLWithPath:root.path),marker=directory.appendingPathComponent("native-automation-binding-v1.json")
        let store=directory.appendingPathComponent("native-automation-v1",isDirectory:true)
        let currentVolumeUUID=NativeFiles.volumeUUID(for:directory)
        if FileManager.default.fileExists(atPath:marker.path) {
            let bytes=try NativeDataFileIO.read(marker,maximumBytes:4096)
            let saved=try JSONDecoder().decode(NativeScriptAutomationOwnership.self,from:bytes)
            guard saved.version==1,
                  NativeFiles.matchesPersistentDirectory(saved:saved.root,savedVolumeUUID:saved.volumeUUID,current:root,currentVolumeUUID:currentVolumeUUID) else{
                throw NativeRuntimeFailure("automationOwnership","排程資料根身分不符；保留既有資料")
            }
            do {
                coordinator=try NativeAutomationCoordinator(directory:store,mode:.reopen(saved.ownership),trace:trace)
            } catch let error as NativeLogbookFailure where error.kind == .ownershipMismatch {
                throw NativeRuntimeFailure("automationOwnership","排程資料 owner 身分不符；保留既有資料")
            }
            if saved.root != root || saved.volumeUUID != currentVolumeUUID {
                do {
                    try NativeFiles.verify(root)
                    let refreshed=NativeScriptAutomationOwnership(version:1,root:root,ownership:saved.ownership,volumeUUID:currentVolumeUUID)
                    try DurableFile.write(NativeWire.canonical(refreshed),to:marker)
                } catch {
                    coordinator.close()
                    throw error
                }
            }
        }else{
            guard !FileManager.default.fileExists(atPath:store.path) else{throw NativeRuntimeFailure("automationOwnership","排程目錄缺少精確 owner；保留資料並阻擋覆寫")}
            coordinator=try NativeAutomationCoordinator(directory:store,mode:.createNew,trace:trace)
            do{try NativeDataFileIO.writeNew(NativeWire.canonical(NativeScriptAutomationOwnership(version:1,root:root,ownership:coordinator.ownership,volumeUUID:currentVolumeUUID)),to:marker)}
            catch{coordinator.close();throw error}
        }
        producer=try NativeNetworkObservationProducer(source:source,initialSequence:coordinator.status().networkEpoch)
    }
    package static func descriptor(_ definition:NativeScriptDefinition,binding:NativeScriptBinding)throws->NativeAutomationScriptDescriptor {
        try definition.options.verify()
        let options=definition.options.automation
        let conditions=try (options?.conditions ?? []).map {item->NetworkCondition in
            guard let field=NetworkCondition.Field(rawValue:item.field) else{throw NativeRuntimeFailure("automationCondition","未知網路條件欄位")}
            return NetworkCondition(field,equals:item.value,inverted:item.inverted)
        }
        let version=NativeAutomationVersion(versionID:definition.versionID,revision:binding.api.revision.savedRevision,scriptSHA256:definition.rawSHA256)
        return try NativeAutomationAdapters.descriptor(scriptID:definition.sourceID,profileID:binding.api.revision.documentID,
            configurationRevision:binding.api.revision.savedRevision,nativeType:options?.panel==true ? "panel":definition.options.type,
            nativeEvent:definition.options.eventName,versions:[version],cron:definition.options.cronexp,timeZoneID:options?.timeZoneID,
            wakePolicy:options?.wakePolicy,conditions:conditions,readinessPolicyID:options?.readiness?.id,
            readinessTimeoutSeconds:options?.readiness?.timeout,panelIntervalSeconds:options?.panelInterval ?? 600,workerTimeoutSeconds:definition.options.timeout)
    }
    package func activate(_ definition:NativeScriptDefinition,binding:NativeScriptBinding,confirmation:UUID) async throws {
        guard !retired else{throw NativeRuntimeFailure("automationRetired","排程 owner 已退役")}
        let descriptor=try Self.descriptor(definition,binding:binding)
        try coordinator.setTraceBinding(descriptor:descriptor,binding:.init(binding))
        let registered=coordinator.register(descriptor,at:now());try accepted(registered)
        if descriptor.kind == .panel {panelIDs.insert(descriptor.scriptID)}else{panelIDs.remove(descriptor.scriptID)}
        await process(registered)
        let enabled=coordinator.enable(scriptID:descriptor.scriptID,version:descriptor.versions[0],confirmationID:confirmation,userConfirmed:true,at:now())
        try accepted(enabled);boundProfiles[descriptor.scriptID]=binding.api.revision.documentID;await process(enabled);await startIfEnabled()
    }
    package func rebind(definitions:[NativeScriptDefinition],binding:NativeScriptBinding) async throws {
        guard !retired else{throw NativeRuntimeFailure("automationRetired","排程 owner 已退役")}
        let initial=coordinator.status()
        let expectedIDs=Set(definitions.map(\.sourceID))
        guard initial.enabledScriptIDs==expectedIDs else{
            throw NativeRuntimeFailure("lifecycleBatchIdentity","排程已啟用腳本集合與熱重載保留集合不符")
        }
        var pairs:[(definition:NativeScriptDefinition,descriptor:NativeAutomationScriptDescriptor)]=[]
        pairs.reserveCapacity(definitions.count)
        for definition in definitions {
            guard let selected=initial.selectedVersions[definition.sourceID],
                  selected.versionID==definition.versionID,
                  selected.scriptSHA256==definition.rawSHA256 else{
                throw NativeRuntimeFailure("lifecycleBatchIdentity","排程已啟用版本與熱重載定義不符")
            }
            pairs.append((definition,try Self.descriptor(definition,binding:binding)))
        }
        for (definition,descriptor) in pairs {
            guard !retired else{throw NativeRuntimeFailure("automationRetired","排程重綁期間已退役")}
            let currentStatus=coordinator.status()
            let hasInFlight=currentStatus.active.contains(where:{$0.scriptID==descriptor.scriptID}) ||
                currentStatus.pending.contains(where:{$0.scriptID==descriptor.scriptID})
            let needsVersionRebind=currentStatus.selectedVersions[descriptor.scriptID] != descriptor.versions[0] ||
                boundProfiles[descriptor.scriptID] != binding.api.revision.documentID
            if hasInFlight && needsVersionRebind {
                pendingRebinds[descriptor.scriptID]=(definition,binding)
                continue
            }
            pendingRebinds[descriptor.scriptID]=nil
            try await applyRebind(definition:definition,descriptor:descriptor,binding:binding)
        }
        guard !retired else{throw NativeRuntimeFailure("automationRetired","排程重綁後已退役")}
        await startIfEnabled()
    }
    private func applyRebind(definition:NativeScriptDefinition,descriptor:NativeAutomationScriptDescriptor,binding:NativeScriptBinding) async throws {
        try coordinator.setTraceBinding(descriptor:descriptor,binding:.init(binding))
        let currentStatus=coordinator.status()
        let needsVersionRebind=currentStatus.selectedVersions[descriptor.scriptID] != descriptor.versions[0] ||
            boundProfiles[descriptor.scriptID] != binding.api.revision.documentID
        if needsVersionRebind {
            let registered=coordinator.register(descriptor,at:now())
            guard !registered.blocked,!registered.reasons.contains(.invalidDescriptor),!registered.reasons.contains(.confirmationRequired) else{
                throw NativeRuntimeFailure("automationAdmission","排程重綁定義或持久化尚未確認")
            }
            await process(registered)
            guard !retired else{throw NativeRuntimeFailure("automationRetired","排程重綁 await 後已退役")}
            let enabled=coordinator.enable(scriptID:descriptor.scriptID,version:descriptor.versions[0],confirmationID:definition.versionID,userConfirmed:true,at:now())
            try accepted(enabled);await process(enabled)
        }
        if descriptor.kind == .panel {panelIDs.insert(descriptor.scriptID)}else{panelIDs.remove(descriptor.scriptID)}
        boundProfiles[descriptor.scriptID]=binding.api.revision.documentID
    }
    private func flushPendingRebind(for scriptID:UUID) async {
        guard !retired,let pending=pendingRebinds[scriptID] else{return}
        let status=coordinator.status()
        guard !status.active.contains(where:{$0.scriptID==scriptID}),
              !status.pending.contains(where:{$0.scriptID==scriptID}) else{return}
        pendingRebinds[scriptID]=nil
        if let descriptor=try? Self.descriptor(pending.definition,binding:pending.binding) {
            try? await applyRebind(definition:pending.definition,descriptor:descriptor,binding:pending.binding)
        }
    }
    private func accepted(_ batch:NativeAutomationBatch)throws {
        guard !batch.blocked,!batch.reasons.contains(.invalidDescriptor),!batch.reasons.contains(.staleVersion),!batch.reasons.contains(.confirmationRequired) else{
            throw NativeRuntimeFailure("automationAdmission","排程定義／版本／持久入場尚未確認")
        }
    }
    package func disable(_ id:UUID?) async {
        let ids=id.map {[$0]} ?? Array(coordinator.status().enabledScriptIDs)
        for id in ids {pendingRebinds[id]=nil;boundProfiles[id]=nil;await process(coordinator.disable(scriptID:id,at:now()))}
        if id==nil {pendingRebinds.removeAll()}
        if coordinator.status().enabledScriptIDs.isEmpty {await stopSources()}
    }
    package func isRunning(_ run:NativeAutomationRunSpec)->Bool {
        !retired && coordinator.status().active.contains(run) && coordinator.status().activePhases[run.runID] == .running
    }
    package func manual(_ id:UUID,eventID:UUID=UUID()) async throws->UUID {
        await joinCompletedRuns()
        await flushPendingRebind(for:id)
        if pendingRebinds[id] != nil {
            throw NativeRuntimeFailure("lifecycleOwnerBusy","原版本執行尚未收束，排程重綁待完成")
        }
        let batch=coordinator.manual(scriptID:id,eventID:eventID,at:now());try accepted(batch)
        guard let run=(coordinator.status().active+coordinator.status().pending).first(where:{$0.scriptID==id && $0.eventID==eventID}) else{
            throw NativeRuntimeFailure("automationDisabled","此版本排程未啟用或工作未入場")
        }
        await process(batch);return run.runID
    }
    package func event(_ trigger:NativeAutomationTrigger,eventID:UUID=UUID()) async {
        guard !retired else{return};await process(coordinator.event(trigger,eventID:eventID,at:now()))
    }
    // Restore proof is the existing saved choice, not a new GUI confirmation.
    // No process/startIfEnabled is called until every descriptor is registered.
    package func restoreSavedChoices(_ choices:[NativeScriptLifecycleChoice],binding:NativeScriptBinding)throws {
        let initial=coordinator.status()
        guard !retired,lifetime==nil,initial.persistence == .ready,initial.active.isEmpty,initial.pending.isEmpty,initial.enabledScriptIDs.isEmpty else{
            throw NativeRuntimeFailure("lifecyclePriorResponsibilityUnknown","原持久工作／啟用責任尚未收束；不建立新執行")
        }
        guard choices.count<=NativeAutomationLimits().maximumScripts else{
            throw NativeRuntimeFailure("lifecycleBackendCapacity","完整批次超過既有64筆排程容量；全批拒絕，原保存choice保留")
        }
        let descriptors=try choices.map{choice in try choice.verify();return try Self.descriptor(choice.definition,binding:binding)}
        for (choice,descriptor) in zip(choices,descriptors) {
            try coordinator.setTraceBinding(descriptor:descriptor,binding:.init(binding))
            let registered=coordinator.register(descriptor,at:now());try accepted(registered)
            guard registered.actions.isEmpty,registered.reasons.allSatisfy({[.disabled,.definitionChanged,.noAction].contains($0)}) else{
                throw NativeRuntimeFailure("lifecyclePriorResponsibilityUnknown","register仍有原責任或時鐘歧義；不派送部分集合")
            }
            // The legacy checkpoint field is a correlation. The saved version
            // UUID identifies the already-proven choice; it is not claimed to
            // be the original confirmation UUID or a new human confirmation.
            let enabled=coordinator.enable(scriptID:descriptor.scriptID,version:descriptor.versions[0],confirmationID:choice.activation.versionID,userConfirmed:true,at:now())
            try accepted(enabled)
            guard enabled.actions.isEmpty,enabled.reasons.allSatisfy({$0 == .noAction}) else{throw NativeRuntimeFailure("lifecycleRestoreUnknown","整批恢復尚未確認")}
            if descriptor.kind == .panel {panelIDs.insert(descriptor.scriptID)}
            boundProfiles[descriptor.scriptID]=binding.api.revision.documentID
        }
        guard coordinator.status().enabledScriptIDs==Set(choices.map{$0.definition.sourceID}) else{throw NativeRuntimeFailure("lifecycleBatchIncomplete","完整啟用集合未匹配")}
    }
    package func dispatchLifecycle(_ trigger:NativeAutomationTrigger,eventID:UUID,allowActiveLifetime:Bool=false)async throws->[UUID] {
        let lifetimeValid = allowActiveLifetime ? (trigger == .profileReloaded) : (lifetime == nil)
        guard !retired,lifetimeValid,[.engineStarted,.profileReloaded].contains(trigger) else{throw NativeRuntimeFailure("lifecycleRetired","原批次已退役／派送")}
        let batch=coordinator.event(trigger,eventID:eventID,at:now());try accepted(batch)
        guard batch.checkpointWritten,!batch.reasons.contains(.duplicateEvent),!batch.reasons.contains(.sleeping),
              !batch.reasons.contains(.clockRollback),!batch.reasons.contains(.monotonicRollback) else{throw NativeRuntimeFailure("lifecycleDispatchUnknown","該次事件未完成原checkpoint／已消耗／時鐘不明；不重播")}
        let runs=(coordinator.status().active+coordinator.status().pending).filter{$0.eventID==eventID}.map(\.runID)
        await process(batch)
        guard !retired else{throw NativeRuntimeFailure("lifecycleRetired","事件入場await後已退役；不重播")}
        await startIfEnabled()
        guard !retired else{throw NativeRuntimeFailure("lifecycleRetired","事件sources await後已退役；不重播")}
        return runs
    }
    package func notification(_ identity:ScriptRunIdentity,payload:[String:String]=[:]) async->Bool {
        guard !retired,let run=coordinator.status().active.first(where:{$0.scriptHostIdentity==identity}) else{return false}
        guard notificationPayloads.count<128,Set(payload.keys).isSubset(of:["title","subtitle","body","identifier"]),
              payload["identifier"].map({UUID(uuidString:$0) != nil}) ?? true,payload.values.allSatisfy({$0.count<=12000}) else{return false}
        let payloadID=UUID()
        let batch=NativeAutomationAdapters.scriptNotification(identity:identity,expected:run,eventID:UUID(),payloadID:payloadID,coordinator:coordinator,clock:now())
        guard let batch,!batch.blocked,!batch.reasons.contains(.notificationLoop) else{return false}
        notificationPayloads[payloadID]=payload
        await process(batch);return true
    }
    package func accepts(_ run:NativeAutomationRunSpec)->Bool {isRunning(run) && run.networkEpoch==coordinator.status().networkEpoch}
    package func notificationPayload(for run:NativeAutomationRunSpec)->[String:String]? {
        guard accepts(run),let id=run.notificationPayloadID else{return nil};return notificationPayloads[id]
    }
    package func panels(open:Bool,scriptID:UUID?=nil,eventID:UUID=UUID()) async->[NativeScriptPanelReceipt] {
        guard !retired else{return []}
        if open {
            let clock=now(),status=coordinator.status()
            let incomplete=Set(status.enabledScriptIDs.intersection(panelIDs).filter{
                panelProjection.needsMenuRefresh(scriptID:$0,panel:coordinator.panelStatus(scriptID:$0,at:clock.wallTime),version:status.selectedVersions[$0])
            })
            await process(coordinator.panelMenuOpened(at:clock,eventID:eventID,refreshIncomplete:incomplete))
        }
        else if let scriptID,panelIDs.contains(scriptID) {await process(coordinator.panelButton(scriptID:scriptID,at:now(),eventID:eventID))}
        return coordinator.status().enabledScriptIDs.intersection(panelIDs).sorted {$0.uuidString<$1.uuidString}.map {
            let p=coordinator.panelStatus(scriptID:$0,at:now().wallTime)
            return panelProjection.receipt(scriptID:$0,panel:p,persistence:coordinator.status().persistence)
        }
    }
    package func status()->NativeScriptAutomationReceipt {
        let s=coordinator.status()
        return .init(persistence:s.persistence.rawValue,checkpointSequence:s.checkpointSequence,networkEpoch:s.networkEpoch,networkSource:s.networkSource.rawValue,sleeping:s.sleeping,
            enabled:Array(s.enabledScriptIDs),active:s.active,pending:s.pending,outcomes:s.outcomes.mapValues(\.rawValue),reasons:Dictionary(uniqueKeysWithValues:s.reasons.map{($0.key.rawValue,$0.value)}),phases:s.activePhases.mapValues(\.rawValue),monitorRunning:producer.status().running,ownedRunCount:Set(runs.keys).union(runJoins.keys).count,ownedProbeCount:probes.count)
    }
    package func snapshot(for run:NativeAutomationRunSpec)->NetworkSnapshot? {
        guard isRunning(run),run.networkEpoch==coordinator.status().networkEpoch else{return nil};return network?.observation.snapshot
    }
    private func startIfEnabled() async {
        guard !retired,lifetime==nil,!coordinator.status().enabledScriptIDs.isEmpty else{return}
        let token=UUID();lifetime=token
        producer.start {[weak self] receipt in Task {await self?.receiveNetwork(receipt,lifetime:token)}}
        sleepObserver = NativeScriptSleepObserver { [weak self] asleep in
            Task { await self?.sleepChanged(asleep, lifetime: token) }
        }
        timer=Task {[weak self] in
            while !Task.isCancelled {
                do{try await Task.sleep(for:.milliseconds(200))}catch{return}
                await self?.tick(lifetime:token)
            }
        }
    }
    private func receiveNetwork(_ receipt:NativeNetworkObservationReceipt,lifetime token:UUID) async {
        guard !retired,lifetime==token,producer.status().generation==receipt.producerGeneration else{return}
        network=receipt
        let batch=NativeNetworkObservationAdapter.consume(receipt,coordinator:coordinator,at:now())
        coordinator.traceNetwork(receipt,batch:batch)
        await process(batch)
    }
    private func tick(lifetime token:UUID) async {
        guard !retired,lifetime==token else{return};await process(coordinator.tick(at:now()))
    }
    private func sleepChanged(_ asleep:Bool,lifetime token:UUID) async {
        guard !retired,lifetime==token else{return}
        await process(asleep ? coordinator.sleep(at:now()):coordinator.wake(at:now()))
        if !asleep {producer.refresh()}
    }
    private func process(_ batch:NativeAutomationBatch) async {
        await joinCompletedRuns()
        guard !batch.blocked else{return}
        for action in batch.actions {
            switch action {
            case .start(let run):
                guard !retired,runs[run.runID]==nil,coordinator.claimStart(run,at:now()) else{continue}
                let executor=execute
                let task=Task {await executor(run)};runs[run.runID]=task
                let token=UUID()
                let receiver=Task {[weak self] in
                    let receipt=await task.value
                    await self?.finished(run,receipt:receipt)
                    await self?.receiverCompleted(run,token:token)
                }
                runJoins[run.runID]=RunJoin(run:run,token:token,executor:task,receiver:receiver)
            case .cancel(let run):
                await cancel(run)
                await joinRun(run.runID)
                if let task=probes[run.runID] {
                    let result=await task.value;probes[run.runID]=nil
                    await process(coordinator.acknowledgeJoin(run,terminated:.yes,callbacksJoined:result.1,at:now()))
                }else if runs[run.runID]==nil,let joined=completedProbeJoins[run.runID],joined.run==run {
                    // Unknown readiness may have returned before timeout/cancel.
                    // Its own observed callback join remains authoritative for this exact unlaunched run.
                    await process(coordinator.acknowledgeJoin(run,terminated:.yes,callbacksJoined:joined.callbacksJoined,at:now()))
                }
            case .checkReadiness(let run,let policy,let deadline):
                guard !retired,probes[run.runID]==nil,coordinator.claimReadinessProbe(run,at:now()) else{continue}
                let executor=probe,task=Task {await executor(run,policy,deadline)};probes[run.runID]=task
                Task {[weak self] in let result=await task.value;await self?.probeFinished(run,result:result)}
            case .checkSubscription,.cancelSubscription:
                // Node-source owner is a separate product adapter; never claim
                // completion or auto-apply a core in this script-only driver.
                break
            }
        }
        let retained=Set((coordinator.status().active+coordinator.status().pending).compactMap(\.notificationPayloadID))
        notificationPayloads=notificationPayloads.filter{retained.contains($0.key)}
        pruneCompletedProbeJoins()
        for scriptID in Array(pendingRebinds.keys) {await flushPendingRebind(for:scriptID)}
    }
    private func receiverCompleted(_ run:NativeAutomationRunSpec,token:UUID) {
        guard let owned=runJoins[run.runID],owned.run==run,owned.token==token else{return}
        completedRunReceivers.insert(run.runID)
    }
    package func joinRun(_ id:UUID) async {
        guard let owned=runJoins[id] else{return}
        _ = await owned.executor.value
        await owned.receiver.value
        // A concurrent waiter may have consumed this exact original ownership.
        guard let current=runJoins[id],current.run==owned.run,current.token==owned.token else{return}
        runJoins[id]=nil;completedRunReceivers.remove(id)
    }
    package func joinCompletedRuns() async {
        // This marker is set after finished returns. Never await the receiver
        // from its own nested process calls, and never use the marker as a join.
        for id in Array(completedRunReceivers){await joinRun(id)}
    }
    private func pruneCompletedProbeJoins() {
        let active=coordinator.status().active
        completedProbeJoins=completedProbeJoins.filter{runs[$0.key]==nil && active.contains($0.value.run)}
    }
    private func finished(_ run:NativeAutomationRunSpec,receipt:NativeScriptPhysicalCompletion) async {
        guard runs[run.runID] != nil,receipt.identity==run.scriptHostIdentity else{return}
        runs[run.runID]=nil
        if let batch=panelProjection.complete(run,receipt:receipt,coordinator:coordinator,at:now()) {
            await process(batch)
            await process(coordinator.acknowledgeJoin(run,terminated:receipt.childTerminated,callbacksJoined:receipt.callbacksJoined,at:now()))
        }
        let retained=Set((coordinator.status().active+coordinator.status().pending).compactMap(\.notificationPayloadID))
        notificationPayloads=notificationPayloads.filter{retained.contains($0.key)}
        await flushPendingRebind(for:run.scriptID)
    }
    private func probeFinished(_ run:NativeAutomationRunSpec,result:(TriState,TriState)) async {
        guard probes[run.runID] != nil else{return};probes[run.runID]=nil
        completedProbeJoins[run.runID]=(run,result.1)
        await process(coordinator.readiness(run,result:result.0,probeJoined:result.1,at:now()))
        if coordinator.status().activePhases[run.runID] == .awaitingJoin || coordinator.status().activePhases[run.runID] == .cancelling {
            await process(coordinator.acknowledgeJoin(run,terminated:.yes,callbacksJoined:result.1,at:now()))
        }
        pruneCompletedProbeJoins()
        await flushPendingRebind(for:run.scriptID)
    }
    private func stopSources() async {
        lifetime=nil;network=nil;producer.stop()
        let timer=timer;self.timer=nil;timer?.cancel()
        let observer = sleepObserver; sleepObserver = nil; observer?.stop()
        if let timer {await timer.value}
    }
    package func retire() async->Bool {
        guard !retired else{return retirementJoined==true}
        retired=true;pendingRebinds.removeAll();await stopSources()
        for id in coordinator.status().enabledScriptIDs {await process(coordinator.disable(scriptID:id,at:now()))}
        if coordinator.status().persistence != .ready {
            for join in Array(runJoins.values) where runs[join.run.runID] != nil {
                await cancel(join.run)
            }
        }
        for task in Array(runs.values){_ = await task.value}
        for task in Array(probes.values){_ = await task.value}
        // Each original receiver performs the exact completion/acknowledgement.
        // Retirement must wait that Task instead of invoking finished in parallel.
        for id in Array(runJoins.keys){await joinRun(id)}
        for run in coordinator.status().active {
            if let task=probes[run.runID] {await probeFinished(run,result:await task.value)}
        }
        let status=coordinator.status()
        let joined=runs.isEmpty && runJoins.isEmpty && probes.isEmpty && status.active.isEmpty && status.pending.isEmpty && status.subscriptions.values.allSatisfy{$0.activeCheckID==nil}
        // A recovered durable intent is outcomeUnknown until its own original
        // child/callback evidence arrives; an empty task dictionary is not proof.
        retirementJoined=joined;panelProjection.retire();coordinator.close();return joined
    }
}
private final class NativeScriptSleepObserver: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.xiliu.tideway.script.powerobserver", qos: .utility)
    private let handler: @Sendable (Bool) -> Void
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var selfBox: Unmanaged<NativeScriptSleepObserver>?
    private var live = true

    init(_ handler: @escaping @Sendable (Bool) -> Void) {
        self.handler = handler
        var port: IONotificationPortRef?
        var object: io_object_t = 0
        let retained = Unmanaged.passRetained(self)
        let conn = IORegisterForSystemPower(
            retained.toOpaque(),
            &port,
            NativeScriptSleepObserver.powerCallback,
            &object
        )
        guard conn != 0, let port else {
            retained.release()
            return
        }
        lock.withLock {
            self.rootPort = conn
            self.notifyPort = port
            self.notifier = object
            self.selfBox = retained
        }
        IONotificationPortSetDispatchQueue(port, queue)
    }

    private static let powerCallback: IOServiceInterestCallback = { refCon, _, messageType, messageArgument in
        guard let refCon else { return }
        let observer = Unmanaged<NativeScriptSleepObserver>.fromOpaque(refCon).takeUnretainedValue()
        observer.handlePowerMessage(type: messageType, argument: messageArgument)
    }

    private func handlePowerMessage(type messageType: UInt32, argument: UnsafeMutableRawPointer?) {
        // IOKit 電源常數（於 Swift 中以數值明確對應，避免巨集展開差異）
        // kIOMessageCanSystemSleep = 0xe0000270
        // kIOMessageSystemWillSleep = 0xe0000280
        // kIOMessageSystemHasPoweredOn = 0xe0000300
        let kCanSleep: UInt32 = 0xe000_0270
        let kWillSleep: UInt32 = 0xe000_0280
        let kHasPoweredOn: UInt32 = 0xe000_0300

        let (isLive, conn) = lock.withLock { (live, rootPort) }
        switch messageType {
        case kCanSleep:
            if conn != 0 {
                IOAllowPowerChange(conn, Int(bitPattern: argument))
            }
        case kWillSleep:
            if isLive {
                handler(true)
            }
            if conn != 0 {
                IOAllowPowerChange(conn, Int(bitPattern: argument))
            }
        case kHasPoweredOn:
            if isLive {
                handler(false)
            }
        default:
            break
        }
    }

    func stop() {
        let resources = lock.withLock { () -> (io_connect_t, IONotificationPortRef?, io_object_t, Unmanaged<NativeScriptSleepObserver>?) in
            live = false
            let captured = (rootPort, notifyPort, notifier, selfBox)
            rootPort = 0
            notifyPort = nil
            notifier = 0
            selfBox = nil
            return captured
        }
        if resources.0 != 0 {
            var notifierRef = resources.2
            IODeregisterForSystemPower(&notifierRef)
            IOServiceClose(resources.0)
        }
        if let port = resources.1 {
            IONotificationPortSetDispatchQueue(port, nil)
            IONotificationPortDestroy(port)
        }
        if let retained = resources.3 {
            // 等候 queue 上進行中的回呼結束後再釋放，避免與 powerCallback 競爭
            queue.async {
                retained.release()
            }
        }
    }

    deinit {
        stop()
    }
}
