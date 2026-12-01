import Foundation

package enum NativeAutomationTraceCodec {
    package static func encode<T:Encodable>(_ value:T)throws->Data {try NativeLogbookCodec.encode(value)}
    package static func digest(_ bytes:Data)->String {NativeLogbookCodec.digest(bytes)}
    package static func validDigest(_ value:String?,count:Int=64)->String? {
        guard let value,value.utf8.count==count,value.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{return nil};return value
    }
    package static func milliseconds(_ date:Date)throws->Int64 {try NativeLogbookCodec.milliseconds(date)}
    package static func eventID(_ digest:String)throws->UUID {
        guard validDigest(digest) != nil else{throw NativeLogbookFailure(.ownershipMismatch,"trace identity pin")}
        let s=Array(digest.prefix(32));let groups=[String(s[0..<8]),String(s[8..<12]),String(s[12..<16]),String(s[16..<20]),String(s[20..<32])]
        guard let id=UUID(uuidString:groups.joined(separator:"-")) else{throw NativeLogbookFailure(.ownershipMismatch,"trace identity UUID")};return id
    }
    package static func identity(sourceSessionID:UUID,payload:NativeAutomationTracePayload)throws->String {
        struct Identity:Encodable {let sourceSessionID:UUID,payload:NativeAutomationTracePayload}
        return digest(try encode(Identity(sourceSessionID:sourceSessionID,payload:payload)))
    }
}
package struct NativeAutomationTraceBinding:Codable,Equatable,Sendable {
    package let snapshotID,workerID,documentID:UUID
    package let savedRevision,draftGeneration,identityGeneration:UInt64
    package let sourceDigest,sidecarDigest,assetBaseDigest,coreInputSHA256,manifestDigest:String
    package init(snapshotID:UUID,workerID:UUID,documentID:UUID,savedRevision:UInt64,draftGeneration:UInt64,identityGeneration:UInt64,sourceDigest:String,sidecarDigest:String,assetBaseDigest:String,coreInputSHA256:String,manifestDigest:String) {
        self.snapshotID=snapshotID;self.workerID=workerID;self.documentID=documentID;self.savedRevision=savedRevision;self.draftGeneration=draftGeneration;self.identityGeneration=identityGeneration
        self.sourceDigest=sourceDigest;self.sidecarDigest=sidecarDigest;self.assetBaseDigest=assetBaseDigest;self.coreInputSHA256=coreInputSHA256;self.manifestDigest=manifestDigest
    }
    package func validate()throws {
        guard [sourceDigest,sidecarDigest,assetBaseDigest,coreInputSHA256,manifestDigest].allSatisfy({NativeAutomationTraceCodec.validDigest($0) != nil}) else{throw NativeLogbookFailure(.ownershipMismatch,"trace core binding pins")}
    }
}
package enum NativeAutomationTraceCommand: String, Codable, Sendable {
    case run, syntax, activate, disable, cancel, panels, receipt, unknown
}
package enum NativeAutomationTraceScriptState: String, Codable, Sendable {
    case requested, acknowledged, admitted, running, success, failed, cancelled, outcomeUnknown, rejected, unknown
    case admissionRejected,resultStorageFailed,timeout,exception
    case memoryLimit="memory-limit",outputLimit="output-limit",workerExited="worker-exited",brokerInterrupted="broker-interrupted",concurrencyLimit="concurrency-limit",invalidRun="invalid-run"
    package init(_ value: String) { self = Self(rawValue: value) ?? .unknown }
    package var observedFailure:Bool {![Self.requested,.acknowledged,.admitted,.running,.success,.cancelled,.outcomeUnknown,.unknown].contains(self)}
}
package enum NativeAutomationTraceTrigger: String, Codable, Sendable {
    case syntax, editor, manual, button, cron
    case engineStarted = "engine-started", profileReloaded = "profile-reloaded", notification
    case networkChanged = "network-changed", panelMenuOpen = "panel-menu-open", panelButton = "panel-button", unknown
    package init(_ value: String) { self = Self(rawValue: value) ?? .unknown }
}
package enum NativeAutomationTraceExternalOutcome: String, Codable, Sendable { case none, confirmed, unknown }

package struct NativeAutomationTraceWorker: Codable, Equatable, Sendable {
    package let pid: Int32?, startedAt: UInt64?, bootID: UUID?, executionVersion: UInt32?
    package let executableSHA256: String?, cdhash: String?
    package let processLaunchThreadID: UInt64?, processWaitThreadID: UInt64?
    package let ownWait, readerReturned, callbacksJoined, didNotLaunch: Bool
    package let descriptorCount, closedDescriptorCount, closeReturnCount: Int
    package let exitStatus: Int32?
    package init(_ value: NativeScriptWorkerOwnership) {
        pid=value.pid;startedAt=value.startedAt;bootID=value.bootID.flatMap(UUID.init(uuidString:))
        executionVersion=value.executionVersion
        executableSHA256=NativeAutomationTraceCodec.validDigest(value.executableSHA256)
        cdhash=NativeAutomationTraceCodec.validDigest(value.cdhash,count:40)
        processLaunchThreadID=value.processLaunchThreadID;processWaitThreadID=value.processWaitThreadID
        ownWait=value.ownWait;readerReturned=value.readerReturned;callbacksJoined=value.callbacksJoined
        didNotLaunch=value.didNotLaunch;exitStatus=value.exitStatus
        descriptorCount=value.descriptors.count
        closedDescriptorCount=value.descriptors.filter(\.closed).count
        closeReturnCount=value.descriptors.filter{$0.closed && $0.closeReturned==true && $0.errorCode==nil}.count
    }
    package var originalJoinConfirmed: Bool {
        (didNotLaunch || ownWait) && readerReturned && callbacksJoined &&
        (didNotLaunch || descriptorCount==6) && closedDescriptorCount==descriptorCount && closeReturnCount==descriptorCount
    }
    package func validate() throws {
        guard pid==nil || pid!>0,(0...6).contains(descriptorCount),(0...descriptorCount).contains(closedDescriptorCount),(0...descriptorCount).contains(closeReturnCount),
              processLaunchThreadID==nil || processLaunchThreadID!>0,processWaitThreadID==nil || processWaitThreadID!>0,
              executableSHA256==nil || NativeAutomationTraceCodec.validDigest(executableSHA256) != nil,
              cdhash==nil || NativeAutomationTraceCodec.validDigest(cdhash,count:40) != nil else {
            throw NativeLogbookFailure(.ownershipMismatch,"script worker typed metadata")
        }
    }
}
package struct NativeAutomationTraceScript: Codable, Equatable, Sendable {
    package let command: NativeAutomationTraceCommand, state: NativeAutomationTraceScriptState
    package let requestID: UUID?, requestSessionID: UUID?, runID: UUID?, sourceID: UUID?, versionID: UUID?
    package let sourceSHA256: String?, definitionSHA256: String?, dependencySHA256: String?
    package let binding: NativeAutomationTraceBinding?, mock: Bool
    package let trigger: NativeAutomationTraceTrigger
    package let automationRun: NativeAutomationRunSpec?
    package let originalReceiptSHA256: String?
    package let startedMilliseconds: Int64?, finishedMilliseconds: Int64?
    package let worker: NativeAutomationTraceWorker?
    package let workerTermination: TriState?, callbackCompletion: TriState?
    package let hostHTTPJoined: Bool?, controlsJoined: Bool?, childReaped: Bool?
    package let externalOutcome: NativeAutomationTraceExternalOutcome
    package init(command:NativeAutomationTraceCommand,state:NativeAutomationTraceScriptState,requestID:UUID?,requestSessionID:UUID?,runID:UUID?,sourceID:UUID?,versionID:UUID?,sourceSHA256:String?,definitionSHA256:String?,dependencySHA256:String?,binding:NativeAutomationTraceBinding?,mock:Bool,trigger:NativeAutomationTraceTrigger,automationRun:NativeAutomationRunSpec?,originalReceiptSHA256:String?,startedMilliseconds:Int64?,finishedMilliseconds:Int64?,worker:NativeAutomationTraceWorker?,workerTermination:TriState?,callbackCompletion:TriState?,hostHTTPJoined:Bool?,controlsJoined:Bool?,childReaped:Bool?,externalOutcome:NativeAutomationTraceExternalOutcome) {
        self.command=command;self.state=state;self.requestID=requestID;self.requestSessionID=requestSessionID;self.runID=runID;self.sourceID=sourceID;self.versionID=versionID
        self.sourceSHA256=sourceSHA256;self.definitionSHA256=definitionSHA256;self.dependencySHA256=dependencySHA256;self.binding=binding;self.mock=mock;self.trigger=trigger;self.automationRun=automationRun;self.originalReceiptSHA256=originalReceiptSHA256
        self.startedMilliseconds=startedMilliseconds;self.finishedMilliseconds=finishedMilliseconds;self.worker=worker;self.workerTermination=workerTermination;self.callbackCompletion=callbackCompletion;self.hostHTTPJoined=hostHTTPJoined;self.controlsJoined=controlsJoined;self.childReaped=childReaped;self.externalOutcome=externalOutcome
    }

    package var fullyJoined: Bool {
        finishedMilliseconds != nil && workerTermination == .yes && callbackCompletion == .yes &&
        hostHTTPJoined==true && controlsJoined==true && worker?.originalJoinConfirmed==true &&
        (childReaped==true || worker?.didNotLaunch==true)
    }
    package func validate() throws {
        try binding?.validate()
        guard [sourceSHA256,definitionSHA256,dependencySHA256,originalReceiptSHA256].allSatisfy({$0==nil || NativeAutomationTraceCodec.validDigest($0) != nil}),
              [startedMilliseconds,finishedMilliseconds].allSatisfy({$0==nil || (0..<32_503_680_000_000).contains($0!)}),
              command != .receipt || (runID != nil && sourceID != nil && versionID != nil && sourceSHA256 != nil),
              binding.map({NativeAutomationTraceCodec.validDigest($0.manifestDigest) != nil && NativeAutomationTraceCodec.validDigest($0.sourceDigest) != nil}) ?? true else {
            throw NativeLogbookFailure(.ownershipMismatch,"script event typed metadata")
        }
        try worker?.validate()
    }
}

package struct NativeAutomationTraceNetwork:Codable,Equatable,Sendable {
    package struct Component:Codable,Equatable,Sendable {
        package let component:NativeAutomationChangeComponent,source:NativeAutomationChangeSource
        package let mutationID:UUID?,evidenceSHA256:String?
    }
    package let observationID,producerGeneration,sourceGeneration:UUID
    package let sourceSequence,observationSequence,networkEpoch,droppedCaptures:UInt64
    package let capturedMilliseconds:Int64
    package let source:NativeAutomationChangeSource,origin:NativeAutomationOrigin
    package let evidenceSHA256:String?,ownMutationID:UUID?
    package let pathState,storeState:NativeNetworkReadState
    package let components:[Component],reasons:[NativeNetworkReason]
    package init(_ receipt:NativeNetworkObservationReceipt,networkEpoch:UInt64)throws {
        let observation=receipt.observation
        observationID=observation.observationID;producerGeneration=receipt.producerGeneration;sourceGeneration=receipt.sourceGeneration
        sourceSequence=receipt.sourceSequence;observationSequence=observation.sequence;self.networkEpoch=networkEpoch;droppedCaptures=receipt.droppedCaptures
        capturedMilliseconds=try NativeAutomationTraceCodec.milliseconds(receipt.capturedAt)
        source=observation.source;origin=observation.origin;evidenceSHA256=observation.evidenceSHA256;ownMutationID=observation.ownMutationID
        pathState=receipt.pathState;storeState=receipt.storeState;reasons=receipt.reasons
        components=receipt.componentProvenance.map{.init(component:$0.component,source:$0.source,mutationID:$0.mutationID,evidenceSHA256:$0.evidenceSHA256)}
            .sorted{($0.component.rawValue,$0.mutationID?.uuidString ?? "")<($1.component.rawValue,$1.mutationID?.uuidString ?? "")}
        try validate()
    }
    package func validate()throws {
        guard (0..<32_503_680_000_000).contains(capturedMilliseconds),components.count<=16,reasons.count<=64,
              evidenceSHA256==nil || NativeAutomationTraceCodec.validDigest(evidenceSHA256) != nil,
              components.allSatisfy({$0.evidenceSHA256==nil || NativeAutomationTraceCodec.validDigest($0.evidenceSHA256) != nil}) else {
            throw NativeLogbookFailure(.ownershipMismatch,"trace network typed metadata")
        }
    }
}
package struct NativeAutomationTracePayload:Codable,Equatable,Sendable {
    package enum Kind:String,Codable,Sendable {case networkObserved,admission,admissionRejected,runOutcome,scriptControl,scriptReceipt,projectionRejected}
    package let kind:Kind,originalEventID:UUID?
    package let scriptID:UUID?,version:NativeAutomationVersion?,definitionSHA256:String?
    package let binding:NativeAutomationTraceBinding?,run:NativeAutomationRunSpec?
    package let trigger:NativeAutomationTrigger?,origin:NativeAutomationOrigin?,reason:NativeAutomationReason?,outcome:NativeAutomationOutcome?
    package let network:NativeAutomationTraceNetwork?,script:NativeAutomationTraceScript?
    package let projectionFailureKind:NativeLogbookIssueKind?
    package init(kind:Kind,originalEventID:UUID?=nil,scriptID:UUID?=nil,version:NativeAutomationVersion?=nil,definitionSHA256:String?=nil,binding:NativeAutomationTraceBinding?=nil,run:NativeAutomationRunSpec?=nil,trigger:NativeAutomationTrigger?=nil,origin:NativeAutomationOrigin?=nil,reason:NativeAutomationReason?=nil,outcome:NativeAutomationOutcome?=nil,network:NativeAutomationTraceNetwork?=nil,script:NativeAutomationTraceScript?=nil,projectionFailureKind:NativeLogbookIssueKind?=nil) {
        self.kind=kind;self.originalEventID=originalEventID;self.scriptID=scriptID;self.version=version;self.definitionSHA256=definitionSHA256;self.binding=binding;self.run=run;self.trigger=trigger;self.origin=origin;self.reason=reason;self.outcome=outcome;self.network=network;self.script=script;self.projectionFailureKind=projectionFailureKind
    }
    package func validate()throws {
        try binding?.validate();try network?.validate();try script?.validate()
        guard definitionSHA256==nil || NativeAutomationTraceCodec.validDigest(definitionSHA256) != nil,
              version.map({NativeAutomationTraceCodec.validDigest($0.scriptSHA256) != nil}) ?? true,
              run.map({NativeAutomationTraceCodec.validDigest($0.version.scriptSHA256) != nil && NativeAutomationTraceCodec.validDigest($0.definitionSHA256) != nil && ($0.sourceEvidenceSHA256==nil || NativeAutomationTraceCodec.validDigest($0.sourceEvidenceSHA256) != nil)}) ?? true,
              kind != .networkObserved || network != nil,kind != .scriptReceipt || script?.command == .receipt,kind != .projectionRejected || (originalEventID != nil && projectionFailureKind != nil) else {
            throw NativeLogbookFailure(.ownershipMismatch,"trace payload typed pins")
        }
    }
}
package struct NativeAutomationTracePage:Codable,Sendable {
    package let sourceSessionID:UUID,afterSequence,throughSequence:UInt64
    package let byteCount:Int,sha256:String,offset,nextOffset:Int,complete:Bool,data:Data?
    package let state:NativeLogbookState,lastPersistedSequence,pendingRecords:UInt64
    package let drops:[NativeLogbookDropReason:UInt64],failureKind:NativeLogbookIssueKind?,uncertainEventID:UUID?
    package init(sourceSessionID:UUID,afterSequence:UInt64,throughSequence:UInt64,byteCount:Int,sha256:String,offset:Int,nextOffset:Int,complete:Bool,data:Data?,status:NativeLogbookStatus) {
        self.sourceSessionID=sourceSessionID;self.afterSequence=afterSequence;self.throughSequence=throughSequence;self.byteCount=byteCount;self.sha256=sha256;self.offset=offset;self.nextOffset=nextOffset;self.complete=complete;self.data=data
        state=status.state;lastPersistedSequence=status.lastPersistedSequence;pendingRecords=UInt64(status.pendingRecords);drops=status.drops;failureKind=status.lastFailure?.kind;uncertainEventID=status.uncertainEventID
    }
}
