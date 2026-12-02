import Foundation

// Internal package contract. The helper remains the sole owner/reaper of root children.
package protocol NativeWorker: Sendable {
    var instanceID: UUID { get }
    var running: Bool { get }
    var cleanupConfirmed: Bool { get }
    var diagnostics: String { get }
    var diagnosticsRevision: UInt64 { get }
    func receipt() -> NativeProcessReceipt
    func executionBinding() -> NativeExecutionBinding
    func stop() async -> NativeProcessReceipt
    func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket]
    func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws
    func acceptedAPIPeer(listener: NativeOwnedTCPSocket, localHost: String, localPort: UInt16, remoteHost: String) async throws -> NativeOwnedTCPSocket
    func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws
    func apiOwnershipProofs() async throws -> [NativeAPIConnectionProof]
}
extension NativeWorker {
    package var diagnosticsRevision: UInt64 { 0 }
    package func executionBinding() -> NativeExecutionBinding {
        .unknown(receipt(), reason: "backend has not supplied a kernel executionVersion")
    }
}
extension NativeCoreProcess: NativeWorker {package var cleanupConfirmed:Bool{ownedCleanupConfirmed}}
package enum NativeWorkerStop {
    package static func confirmed(_ worker:any NativeWorker) async throws ->NativeProcessReceipt {
        let receipt=await worker.stop()
        guard worker.cleanupConfirmed,receipt.reaped,!receipt.alive else{throw NativeRuntimeFailure("cleanupOutcomeUnknown","核心停止與接管回復未確認；保留 handle，禁止啟動替代核心")}
        return receipt
    }
}
