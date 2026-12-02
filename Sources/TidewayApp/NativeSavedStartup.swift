import Foundation
import TidewayNativeTransport

// App-only persistence. No arbitrary messages, paths, argv or close-error text.
enum NativeSavedStartupPhase:String,Codable,Sendable {case newConfiguration,restorePriorConfiguration,coldCheckPreparation,unknown}
enum NativeSavedSpawnState:String,Codable,Sendable {case spawned,neverStarted,unknown}
enum NativeSavedPreparationState:String,Codable,Sendable {case held,released,transferredToOwnedChild,unknownAfterClose,unknownAfterDestroy,unknown}
enum NativeSavedPreparationLabel:String,Codable,Sendable {case stdinChildRead,stdinParentWrite,stdoutParentRead,stdoutChildWrite,childCwd,spawnActions,spawnAttributes,unknown}
enum NativeSavedPreparationOperation:String,Codable,Sendable {case acquired,initialized,transferred,close,destroy,fixtureCloseNotAttempted,unknown}
struct NativeSavedPreparationAttempt:Codable,Sendable {
    let operation:NativeSavedPreparationOperation
    let result:Int32?
    let errnoCode:Int32?
    init(_ text:String) {
        let fields=text.split(separator:":",omittingEmptySubsequences:false)
        operation=fields.first.flatMap {NativeSavedPreparationOperation(rawValue:String($0))} ?? .unknown
        result=fields.count>1 ? Int32(fields[1]):nil
        errnoCode=fields.count==4 && fields[2]=="errno" ? Int32(fields[3]):nil
    }
}
struct NativeSavedPreparationResource:Codable,Sendable {
    let label:NativeSavedPreparationLabel
    let descriptor:Int32?
    let device,inode:UInt64?
    let state:NativeSavedPreparationState
    let attempts:[NativeSavedPreparationAttempt]
    let attemptCount:Int
    init(_ value:NativePreparationResource) {
        label=NativeSavedPreparationLabel(rawValue:value.label) ?? .unknown
        descriptor=value.descriptor;device=value.device;inode=value.inode
        state=NativeSavedPreparationState(rawValue:value.state) ?? .unknown
        attempts=value.attempts.prefix(16).map(NativeSavedPreparationAttempt.init);attemptCount=value.attempts.count
    }
}
struct NativeSavedStartupPreparation:Codable,Sendable {
    let instanceID:UUID
    let resources:[NativeSavedPreparationResource]
    let resourceCount:Int
    let resourcesReleased,claimReleased,reportedConfirmed:Bool
    init(_ value:NativeStartupPreparationEvidence) {
        instanceID=value.instanceID;resources=value.resources.prefix(32).map(NativeSavedPreparationResource.init)
        resourceCount=value.resources.count;resourcesReleased=value.resourcesReleased
        claimReleased=value.claimReleased;reportedConfirmed=value.confirmed
    }
    var knownResourceRelease:Bool {
        resourceCount==resources.count && resourcesReleased && reportedConfirmed && resources.allSatisfy {
            $0.label != .unknown && $0.attemptCount==$0.attempts.count
                && [.released,.transferredToOwnedChild].contains($0.state)
        }
    }
    func validate() throws {
        guard resources.count<=32,resourceCount>=resources.count,
              resources.allSatisfy({$0.attempts.count<=16 && $0.attemptCount >= $0.attempts.count && ($0.descriptor==nil || $0.descriptor!>=0)}) else {
            throw NativeObservationFailure(.resourceLimit,"saved preparation bounds")
        }
    }
}
struct NativeSavedOwnedChildCleanup:Codable,Sendable {
    let spawnState:NativeSavedSpawnState
    let parentOwnWait,readerJoined,stdinClosed,stdoutStderrClosed,reportedConfirmed:Bool
    let closeFailureCount:Int
    let preparation:NativeSavedStartupPreparation?
    init(_ value:NativeOwnedChildCleanup) {
        spawnState=NativeSavedSpawnState(rawValue:value.spawnState) ?? .unknown
        parentOwnWait=value.parentOwnWait;readerJoined=value.readerJoined;stdinClosed=value.stdinClosed
        stdoutStderrClosed=value.stdoutStderrClosed;reportedConfirmed=value.confirmed;closeFailureCount=value.closeFailures.count
        preparation=value.preparation.map(NativeSavedStartupPreparation.init)
    }
    func confirmed(child:NativeSavedProcessIdentity?,execution:NativeSavedExecutionBinding?)->Bool {
        guard reportedConfirmed,closeFailureCount==0,stdinClosed,stdoutStderrClosed else{return false}
        switch spawnState {
        case .spawned:
            return child?.reaped==true && child?.alive==false && parentOwnWait && readerJoined
                && (preparation?.knownResourceRelease ?? true)
        case .neverStarted:
            return child==nil && execution==nil && !parentOwnWait && !readerJoined
                && preparation?.knownResourceRelease==true && preparation?.claimReleased==true
        case .unknown:return false
        }
    }
    func validate() throws {
        guard closeFailureCount>=0 else{throw NativeObservationFailure(.resourceLimit,"saved cleanup bounds")}
        try preparation?.validate()
    }
}
struct NativeSavedStartupFailure:Codable,Sendable {
    let sessionID,operationID:UUID
    let snapshotID:UUID?
    let phase:NativeSavedStartupPhase
    let failureCode:NativeObservedFailure
    let child:NativeSavedProcessIdentity?
    let execution:NativeSavedExecutionBinding?
    let cleanup:NativeSavedOwnedChildCleanup
    init(_ value:NativeRuntimeStartupFailure) {
        sessionID=value.sessionID;operationID=value.operationID;snapshotID=value.snapshotID
        phase=NativeSavedStartupPhase(rawValue:value.phase) ?? .unknown
        failureCode=NativeObservedFailure(observed:value.evidence.failureCode)
        child=value.evidence.child.map(NativeSavedProcessIdentity.init)
        execution=value.evidence.execution.map {NativeSavedExecutionBinding($0,processes:value.evidence.child.map {[$0]} ?? [])}
        cleanup=NativeSavedOwnedChildCleanup(value.evidence.cleanup)
    }
    var resourcesConfirmed:Bool {cleanup.confirmed(child:child,execution:execution)}
    func validate() throws {
        try child?.validate();try execution?.validate();try cleanup.validate()
        if let execution,!execution.matchesRole(child) {
            throw NativeObservationFailure(.ownershipMismatch,"saved failed child execution role")
        }
    }
    var label:String {
        let identity=child.map {"PID \($0.pid) · instance "+$0.instanceID.uuidString} ?? "沒有啟動 child"
        return "啟動失敗 · "+phase.rawValue+" · "+identity+" · 自身 wait \(cleanup.parentOwnWait) · reader join \(cleanup.readerJoined) · stdin close \(cleanup.stdinClosed) · stdout/stderr close \(cleanup.stdoutStderrClosed) · 回收"+(resourcesConfirmed ? "已確認":"未知")
    }
}
