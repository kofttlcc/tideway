import Foundation
import Darwin

// Constructor-only ownership, never supplied by a request or a PID lookup.
// A failed real close has ambiguous ownership and is never retried by FD number.
package struct NativePreparationResource: Codable, Sendable {
    package let label, kind: String
    package let descriptor: Int32?
    package let device, inode: UInt64?
    package var state: String
    package var attempts: [String]
}
package struct NativeStartupPreparationEvidence: Codable, Sendable {
    package let instanceID: UUID
    package let phase: String
    package let resources: [NativePreparationResource]
    package let resourcesReleased, claimReleased, confirmed: Bool
    package init(instanceID:UUID,phase:String,resources:[NativePreparationResource],resourcesReleased:Bool,claimReleased:Bool,confirmed:Bool) {
        self.instanceID=instanceID;self.phase=phase;self.resources=resources;self.resourcesReleased=resourcesReleased;self.claimReleased=claimReleased;self.confirmed=confirmed
    }
}
package struct NativeCorePreparationFailure: Error, Sendable {
    package let cause: NativeRuntimeFailure
    package let cleanup: NativeOwnedChildCleanup
}
package final class NativeCorePreparation: @unchecked Sendable {
    package let instanceID: UUID, ownerID: UUID?
    private let lock = NSLock()
    private var resources = [NativePreparationResource]()
    private var phase = "preflight", spawned = false
    private var claim: NativeCoreArbiter.Claim?
    private var claimReleased = true
    package var actions: posix_spawn_file_actions_t?
    package var attributes: posix_spawnattr_t?

    package init(instanceID: UUID, ownerID: UUID?) { self.instanceID=instanceID; self.ownerID=ownerID }
    package func setPhase(_ value: String) { lock.withLock { phase=value } }
    package func holdClaim(_ value: NativeCoreArbiter.Claim) { lock.withLock { claim=value; claimReleased=false } }
    package func acquired(_ label: String, fd: Int32) {
        var info=stat(); let observed=fstat(fd,&info)==0
        lock.withLock { resources.append(.init(label:label,kind:"fd",descriptor:fd,
            device:observed ? UInt64(info.st_dev):nil,inode:observed ? info.st_ino:nil,
            state:"held",attempts:[observed ? "acquired:fstat":"acquired:fstatUnknown"])) }
    }
    package func acquired(_ label: String) {
        lock.withLock { resources.append(.init(label:label,kind:label,descriptor:nil,device:nil,inode:nil,state:"held",attempts:["initialized:0"])) }
    }
    package func transfer(_ label: String) {
        lock.withLock { if let i=resources.firstIndex(where:{$0.label==label}) { resources[i].state="transferredToOwnedChild";resources[i].attempts.append("transferred:ownedChild") } }
    }
    package func didSpawn() { lock.withLock { spawned=true;phase="spawned" } }
    // Only known held resources are eligible; a close error becomes unknown and is never closed again.
    package func cleanup() {
        lock.withLock {
            for i in resources.indices where resources[i].state == "held" {
                if resources[i].kind == "fd", let fd=resources[i].descriptor {
                    let result=Darwin.close(fd), error=result==0 ? 0:errno
                    resources[i].attempts.append("close:\(result):errno:\(error)")
                    resources[i].state=result==0 ? "released":"unknownAfterClose"
                } else if resources[i].label == "spawnActions" {
                    let result=posix_spawn_file_actions_destroy(&actions)
                    resources[i].attempts.append("destroy:\(result)");resources[i].state=result==0 ? "released":"unknownAfterDestroy"
                } else if resources[i].label == "spawnAttributes" {
                    let result=posix_spawnattr_destroy(&attributes)
                    resources[i].attempts.append("destroy:\(result)");resources[i].state=result==0 ? "released":"unknownAfterDestroy"
                }
            }
            let released=resources.allSatisfy{$0.state == "released" || $0.state == "transferredToOwnedChild"}
            if !spawned, let claim {
                if released {
                    do { try NativeCoreArbiter.shared.recoverPreparation(claim,resourcesReleased:true);claimReleased=true }
                    catch { NativeCoreArbiter.shared.markUnknown(claim) }
                } else { NativeCoreArbiter.shared.markUnknown(claim) }
            }
        }
    }
    package func evidence() -> NativeStartupPreparationEvidence {
        lock.withLock {
            let released=resources.allSatisfy{$0.state == "released" || $0.state == "transferredToOwnedChild"}
            return .init(instanceID:instanceID,phase:phase,resources:resources,resourcesReleased:released,
                claimReleased:claimReleased,confirmed:released && (spawned || claimReleased))
        }
    }
    package func failureCleanup() -> NativeOwnedChildCleanup {
        let proof=evidence()
        let input=proof.resources.filter{$0.label.hasPrefix("stdin")}.allSatisfy{$0.state == "released"}
        let output=proof.resources.filter{$0.label.hasPrefix("stdout")}.allSatisfy{$0.state == "released"}
        return .init(spawnState:"neverStarted",parentOwnWait:false,readerJoined:false,stdinClosed:input,stdoutStderrClosed:output,
            closeFailures:proof.resources.filter{$0.state != "released"}.map{$0.label+":"+$0.state},confirmed:proof.confirmed,preparation:proof)
    }
    package func recover(ownerID: UUID) -> NativeStartupPreparationEvidence? {
        guard self.ownerID == ownerID else { return nil }
        cleanup();return evidence()
    }
}
