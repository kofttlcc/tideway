import Foundation

// Uses the existing logbook container, with independent capacity and IO state.
// No tracing write consumes a control checkpoint or changes scheduler admission.
package final class NativeAutomationTraceStore:@unchecked Sendable {
    private struct Binding:Codable {let version:Int,ownership:NativeLogbookOwnership}
    private let journal:NativeDurableLogbook,lock=NSLock()
    private var persisted:[UUID:String]=[:],pending:[UUID:String]=[:]
    private var pump:Task<Void,Never>?,originalPumps:[Task<Void,Never>]=[]
    private var closing=false
    private var projectionFailure:NativeLogbookFailure?
    private var acknowledgedSequence:UInt64=0
    package let sourceSessionID:UUID
    package init(root:URL,limits:NativeLogbookLimits = .init())throws {
        let parent=try NativeLogbookDirectory.openAbsolute(root.path),marker="native-automation-trace-binding-v1.json"
        let names=try parent.names(maximum:4096),directory=root.appendingPathComponent("native-automation-trace-v1")
        if names.contains(marker) {
            let binding=try JSONDecoder().decode(Binding.self,from:parent.read(marker,maximumBytes:4096))
            guard binding.version==1 else{throw NativeLogbookFailure(.ownershipMismatch,"trace binding version")}
            journal=try NativeDurableLogbook(directory:directory,mode:.reopen(binding.ownership),limits:limits)
        }else{
            guard !names.contains(directory.lastPathComponent) else{throw NativeLogbookFailure(.ownershipMismatch,"trace directory without binding retained")}
            let next=try NativeDurableLogbook(directory:directory,mode:.createNew,limits:limits)
            do{try parent.writeNew(marker,data:NativeAutomationTraceCodec.encode(Binding(version:1,ownership:next.ownership)))}
            catch{next.closeDiscardingPending();throw error}
            journal=next
        }
        sourceSessionID=journal.ownership.storeID
        var after:UInt64=0
        while true {
            var filter=NativeLogbookFilter();filter.afterSequence=after;filter.maximumResults=4096
            let page=try journal.query(filter)
            for record in page.records {
                guard let payload=record.automationTrace,record.context.sessionID==sourceSessionID else{throw NativeLogbookFailure(.ownershipMismatch,"trace source record binding")}
                let sha=try NativeAutomationTraceCodec.identity(sourceSessionID:sourceSessionID,payload:payload)
                guard try NativeAutomationTraceCodec.eventID(sha)==record.eventID,persisted[record.eventID]==nil else{throw NativeLogbookFailure(.ownershipMismatch,"trace source record identity")}
                persisted[record.eventID]=sha
                if let failure=payload.projectionFailureKind{projectionFailure = .init(failure,"original trace projection rejected") }
            }
            guard let last=page.records.last else{break};after=last.sequence
            if !page.resultTruncated{break}
        }
        acknowledgedSequence=after
    }
    package func record(_ payload:NativeAutomationTracePayload,at time:Date) {
        do {
            try payload.validate();let milliseconds=try NativeAutomationTraceCodec.milliseconds(time)
            let sha=try NativeAutomationTraceCodec.identity(sourceSessionID:sourceSessionID,payload:payload),id=try NativeAutomationTraceCodec.eventID(sha)
            lock.withLock {
                guard !closing else{return}
                if let prior=persisted[id] ?? pending[id] {
                    if prior != sha{projectionFailure = .init(.externalConflict,"trace complete identity collision")};return
                }
                let script=payload.script,network=payload.network
                let source:NativeLogbookSource=network==nil ? .script:.network
                let generation=script?.worker?.executionVersion.map(UInt64.init)
                let success=script?.state == .success && script?.fullyJoined==true && script?.externalOutcome != .unknown
                let failed=payload.kind == .admissionRejected || script?.state.observedFailure==true || payload.outcome == .failed
                let cancelled=script?.state == .cancelled && script?.fullyJoined==true && script?.externalOutcome != .unknown
                let outcome:NativeLogbookOutcome=script?.state == .requested ? .requested:success ? .observedSuccess:failed ? .observedFailure:cancelled ? .cancelled:.unknown
                let action:NativeLogbookAction
                if let network {action=network.source == .knownPhysical && network.origin == .osProducer && (network.reasons.contains(.physicalTupleChanged) || network.reasons.contains(.physicalStoreChanged)) ? .networkChanged:.apiStatusObserved}
                else if payload.kind == .scriptControl || payload.kind == .admission || payload.kind == .admissionRejected || payload.kind == .projectionRejected {action = .legacyEvent}
                else if let script {action=script.state == .success || script.state == .cancelled || script.state == .outcomeUnknown || script.state.observedFailure ? .scriptFinished:.scriptStarted}
                else {action = .scriptFinished}
                var draft=NativeLogbookDraft(eventID:id,time:Date(timeIntervalSince1970:Double(milliseconds)/1000),source:source,action:action,
                    severity:failed ? .error:outcome == .unknown ? .warning:.info,outcome:outcome,
                    context:.init(correlationID:payload.originalEventID ?? payload.run?.eventID ?? script?.runID ?? script?.requestID ?? id,
                        sessionID:sourceSessionID,instanceID:network?.producerGeneration ?? payload.run?.runID ?? script?.runID,
                        generation:generation,generationBasis:generation==nil ? .unknown:.scriptExecutionReceipt,
                        observation:network==nil ? .scriptReceipt:.platformReceipt,evidenceID:id,evidenceSHA256:sha),
                    metrics:.init(revision:payload.run?.configurationRevision ?? payload.binding?.savedRevision ?? script?.binding?.savedRevision,
                        networkEpoch:network?.networkEpoch ?? payload.run?.networkEpoch ?? script?.automationRun?.networkEpoch,exitCode:script?.worker?.exitStatus))
                draft.automationTrace=payload
                let admitted=journal.enqueue(draft)
                guard admitted.queued else{return}
                pending[id]=sha
                if pump==nil {
                    let task=Task.detached{[weak self] in guard let self else{return};await self.drain()}
                    pump=task;originalPumps.append(task)
                }
            }
        } catch {
            lock.withLock{projectionFailure=error as? NativeLogbookFailure ?? .init(.ownershipMismatch,"trace projection failed; original event not persisted")}
        }
    }
    package func recordProjectionFailure(eventID:UUID,kind:NativeLogbookIssueKind) {
        lock.withLock{projectionFailure = .init(kind,"original trace projection rejected")}
        // This time belongs to the rejection itself. Invalid original dates
        // are never converted or presented as an observed receipt time.
        record(.init(kind:.projectionRejected,originalEventID:eventID,reason:.invalidDescriptor,projectionFailureKind:kind),at:Date())
    }
    private func drain()async {
        while true {
            _ = await journal.flush()
            let done=lock.withLock {()->Bool in
                do {
                    var filter=NativeLogbookFilter();filter.maximumResults=4096;filter.afterSequence=acknowledgedSequence
                    let page=try journal.query(filter)
                    for record in page.records {
                        guard let payload=record.automationTrace else{throw NativeLogbookFailure(.ownershipMismatch,"trace persisted projection missing")}
                        let sha=try NativeAutomationTraceCodec.identity(sourceSessionID:sourceSessionID,payload:payload)
                        guard pending[record.eventID]==sha || persisted[record.eventID]==sha else{throw NativeLogbookFailure(.ownershipMismatch,"trace persisted acknowledgement pin")}
                        persisted[record.eventID]=sha;pending[record.eventID]=nil;acknowledgedSequence=record.sequence
                    }
                }catch{projectionFailure=error as? NativeLogbookFailure ?? .init(.io,"trace persisted acknowledgement unknown")}
                let status=journal.status()
                if status.state == .ready,status.pendingRecords>0{return false}
                pump=nil;return true
            }
            if done{return}
        }
    }
    package func page(after:UInt64,through:UInt64?=nil,digest:String?=nil,offset:Int?=nil)async throws->NativeAutomationTracePage {
        let original=lock.withLock{pump}
        if let original{await original.value}
        _ = await journal.flush()
        return try lock.withLock {
            let status=journal.status()
            var filter=NativeLogbookFilter();filter.afterSequence=after;filter.maximumResults=32
            let result=try journal.query(filter)
            var records:[NativeLogbookRecord]=[]
            for record in result.records where through==nil || record.sequence<=through! {
                let next=records+[record]
                let bytes=try NativeAutomationTraceCodec.encode(next)
                guard bytes.count<=16_384 else{if records.isEmpty{throw NativeLogbookFailure(.resourceLimit,"trace single page exceeds bound")};break}
                records=next
            }
            let raw=try NativeAutomationTraceCodec.encode(records),sha=NativeAutomationTraceCodec.digest(raw),upper=records.last?.sequence ?? after
            if let through {guard through==upper,NativeAutomationTraceCodec.validDigest(digest)==sha else{throw NativeLogbookFailure(.changedFile,"trace immutable page pin")}}
            guard after<=status.lastPersistedSequence,through==nil || through!<=status.lastPersistedSequence else{throw NativeLogbookFailure(.sequenceMismatch,"trace cursor range")}
            if let offset {
                guard through != nil,offset>=0,offset<=raw.count else{throw NativeLogbookFailure(.resourceLimit,"trace page offset")}
                let end=min(raw.count,offset+8192)
                return .init(sourceSessionID:sourceSessionID,afterSequence:after,throughSequence:upper,byteCount:raw.count,sha256:sha,offset:offset,nextOffset:end,complete:end==raw.count,data:raw.subdata(in:offset..<end),status:status)
            }
            return .init(sourceSessionID:sourceSessionID,afterSequence:after,throughSequence:upper,byteCount:raw.count,sha256:sha,offset:0,nextOffset:0,complete:raw.isEmpty,data:nil,status:status)
        }
    }
    package var failureKind:NativeLogbookIssueKind? {lock.withLock{projectionFailure?.kind ?? journal.status().lastFailure?.kind}}
    package func closeAndJoin()async->Bool {
        let originals=lock.withLock{closing=true;return originalPumps}
        for task in originals{await task.value}
        _ = await journal.close()
        return lock.withLock{pump==nil && journal.status().pendingRecords==0}
    }
}
