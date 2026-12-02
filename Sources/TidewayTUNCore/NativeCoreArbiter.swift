import Foundation

// Private arbiter shared by the official executable and NativeCoreWorker.
// A cold construction check never acquires a running-core lease.
package final class NativeCoreArbiter: @unchecked Sendable {
    package static let shared = NativeCoreArbiter()
    package struct Claim: Equatable, Sendable {
        package let session: UUID, instance: UUID, generation: UUID, token: UUID
        package let backend: String
        package let ownerID: UUID?
        package init(session:UUID,instance:UUID,generation:UUID,token:UUID,backend:String,ownerID:UUID?) {
            self.session=session;self.instance=instance;self.generation=generation;self.token=token;self.backend=backend;self.ownerID=ownerID
        }
    }
    package struct Observation: Codable, Sendable, Equatable {
        package let session: UUID, instance: UUID, generation: UUID
        package let backend, state: String
        package init(session: UUID, instance: UUID, generation: UUID, backend: String, state: String) {
            self.session = session
            self.instance = instance
            self.generation = generation
            self.backend = backend
            self.state = state
        }
    }
    private let lock = NSLock()
    private var held: Claim?
    private var dirty = false
    private var prepared = false
    package func reserve(session: UUID, instance: UUID, generation: UUID, backend: String, ownerID: UUID? = nil) throws -> Claim {
        try lock.withLock {
            guard held == nil, !dirty else { throw NativeRuntimeFailure("sessionAlreadyOwnsCore", "原核心責任尚未確認回收") }
            let claim = Claim(session: session, instance: instance, generation: generation, token: UUID(), backend: backend, ownerID: ownerID)
            held = claim; prepared = true; return claim
        }
    }
    package func launched(_ claim: Claim) throws {
        try lock.withLock {
            guard held == claim, prepared, !dirty else { throw NativeRuntimeFailure("staleBinding", "核心 claim 已失效") }
            prepared = false
        }
    }
    package func cancelPreparation(_ claim: Claim) throws {
        try lock.withLock {
            guard held == claim, prepared, !dirty else { throw NativeRuntimeFailure("cleanupOutcomeUnknown", "已啟動或未知的核心不能當未啟動釋放") }
            held = nil; prepared = false
        }
    }
    // A retained constructor scope may recover an unknown prepared claim only
    // after its own resources are released. Launched/stale claims cannot use it.
    package func recoverPreparation(_ claim: Claim, resourcesReleased: Bool) throws {
        try lock.withLock {
            guard held == claim, prepared, resourcesReleased else {
                throw NativeRuntimeFailure("cleanupOutcomeUnknown", "原準備 claim 或資源關閉證據不符")
            }
            held=nil; prepared=false; dirty=false
        }
    }
    package func markUnknown(_ claim: Claim) {
        lock.withLock { if held == claim { dirty = true } }
    }
    package func bindRunningInstance(_ claim:Claim,instance:UUID,generation:UUID) throws ->Claim {
        try lock.withLock {
            guard held==claim,!prepared,!dirty else{throw NativeRuntimeFailure("staleBinding","未確認的 helper claim 不能重新綁定")}
            let bound=Claim(session:claim.session,instance:instance,generation:generation,token:claim.token,backend:claim.backend,ownerID:claim.ownerID)
            held=bound;return bound
        }
    }
    package func release(_ claim: Claim, ownedChildReaped: Bool, channelJoined: Bool, effectsReadback: Bool) throws {
        try lock.withLock {
            guard held == claim, !prepared, ownedChildReaped, channelJoined, effectsReadback else {
                if held == claim { dirty = true }
                throw NativeRuntimeFailure("cleanupOutcomeUnknown", "子程序、通道或系統效果仍未知；保留原 claim")
            }
            held = nil; dirty = false
        }
    }
    package var state: String { lock.withLock { held == nil ? "idle" : dirty ? "unknown" : prepared ? "prepared" : "owned" } }
    package func observation(ownerID: UUID) -> Observation? {
        lock.withLock {
            guard let held, held.ownerID == ownerID else { return nil }
            return .init(session: held.session, instance: held.instance, generation: held.generation,
                         backend: held.backend, state: dirty ? "unknown" : prepared ? "prepared" : "owned")
        }
    }
}
