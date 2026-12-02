import Foundation
import TidewayCore
import TidewayNativeTransport

// Closed projections share the original source journal types; this is App wiring.
typealias NativeSavedScriptCommand = NativeAutomationTraceCommand
typealias NativeSavedScriptState = NativeAutomationTraceScriptState
typealias NativeSavedScriptTrigger = NativeAutomationTraceTrigger
typealias NativeSavedExternalOutcome = NativeAutomationTraceExternalOutcome
typealias NativeSavedScriptWorker = NativeAutomationTraceWorker
typealias NativeSavedScriptEvent = NativeAutomationTraceScript

extension NativeAutomationTraceScript {
    var productTitle:String {command == .receipt ? "腳本 "+trigger.rawValue+" · "+state.rawValue:"腳本 "+command.rawValue+" · "+state.rawValue}
}
extension NativeSavedObservation {
    var traceIdentitySHA256: String? {
        if let sourceTrace{return try? NativeWire.digest(NativeWire.canonical(sourceTrace))}
        if let scriptEvent {return try? NativeWire.digest(NativeWire.canonical(scriptEvent))}
        return nil
    }
    static func source(_ record:NativeLogbookRecord)throws->Self {
        guard let payload=record.automationTrace,let session=record.context.sessionID else{throw NativeObservationFailure(.ownershipMismatch,"original source trace missing")}
        try payload.validate()
        let script=payload.script,binding=script?.binding ?? payload.binding
        var saved=Self(schemaVersion:1,id:record.eventID,createdMilliseconds:record.timeMilliseconds,source:record.source,
            command:payload.network==nil ? .script:.networkEvent,stage:script?.state == .success ? .completed:script.map{.init(observed:$0.state.rawValue)} ?? .unknown,
            failureCode:nil,correlationID:record.context.correlationID,sessionID:session,workerID:script?.runID ?? payload.run?.runID,
            coreExecutionGeneration:nil,configurationDraftGeneration:binding?.draftGeneration,documentID:binding?.documentID,revision:binding?.savedRevision,
            receiptSHA256:NativeWire.digest(try NativeWire.canonical(record)),coreSHA256:nil,coreCDHash:nil,inputSHA256:script?.sourceSHA256 ?? payload.version?.scriptSHA256,
            pid:script?.worker?.pid,processStart:script?.worker?.startedAt,bootID:script?.worker?.bootID,exitCode:script?.worker?.exitStatus,
            reaped:script?.childReaped,alive:nil,ready:nil,childrenJoined:script?.fullyJoined,priorWorker:nil,currentWorker:nil,
            toolKind:nil,mock:script?.mock ?? (payload.network?.origin == .syntheticFixture || payload.run?.origin == .syntheticFixture),outputs:[],freeTextOmitted:true)
        saved.sourceTrace=record;saved.scriptEvent=script;try saved.validate();return saved
    }
    static func traceID(_ sha: String) throws -> UUID {
        guard digest(sha) != nil else {throw NativeObservationFailure(.ownershipMismatch,"trace identity pin")}
        let s=Array(sha.prefix(32));let groups=[String(s[0..<8]),String(s[8..<12]),String(s[12..<16]),String(s[16..<20]),String(s[20..<32])]
        guard let id=UUID(uuidString:groups.joined(separator:"-")) else {throw NativeObservationFailure(.ownershipMismatch,"trace identity UUID")}
        return id
    }
    static func script(_ event: NativeSavedScriptEvent, session: UUID) throws -> Self {
        try event.validate();let pin=NativeWire.digest(try NativeWire.canonical(event)),id=try traceID(pin)
        let stage:NativeObservedStage = event.state == .success ? .completed : event.state == .outcomeUnknown ? .unknown : .init(observed:event.state.rawValue)
        var value=Self(schemaVersion:1,id:id,createdMilliseconds:event.finishedMilliseconds ?? event.startedMilliseconds ?? now,
            source:.script,command:.script,stage:stage,failureCode:nil,correlationID:event.runID ?? event.requestID ?? id,
            sessionID:session,workerID:event.runID,coreExecutionGeneration:nil,configurationDraftGeneration:event.binding?.draftGeneration,
            documentID:event.binding?.documentID,revision:event.binding?.savedRevision,
            receiptSHA256:event.originalReceiptSHA256,coreSHA256:nil,coreCDHash:nil,inputSHA256:event.sourceSHA256,
            pid:event.worker?.pid,processStart:event.worker?.startedAt,bootID:event.worker?.bootID,exitCode:event.worker?.exitStatus,
            reaped:event.childReaped,alive:nil,ready:nil,childrenJoined:event.fullyJoined,priorWorker:nil,currentWorker:nil,
            toolKind:nil,mock:event.mock,outputs:[],freeTextOmitted:true)
        value.scriptEvent=event;return value
    }
}
