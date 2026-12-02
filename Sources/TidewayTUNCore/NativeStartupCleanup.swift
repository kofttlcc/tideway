import Foundation

// Optional private evidence. A failed child and a later restored child keep
// separate PID/instance/execution identities. No request can create this proof.
package struct NativeOwnedChildCleanup: Codable, Sendable {
    package let spawnState: String
    package let parentOwnWait, readerJoined, stdinClosed, stdoutStderrClosed: Bool
    package let closeFailures: [String]
    package let confirmed: Bool
    package let preparation: NativeStartupPreparationEvidence?
    package init(spawnState: String, parentOwnWait: Bool, readerJoined: Bool, stdinClosed: Bool, stdoutStderrClosed: Bool, closeFailures: [String], confirmed: Bool, preparation: NativeStartupPreparationEvidence? = nil) {
        self.spawnState = spawnState; self.parentOwnWait = parentOwnWait; self.readerJoined = readerJoined
        self.stdinClosed = stdinClosed; self.stdoutStderrClosed = stdoutStderrClosed; self.closeFailures = closeFailures
        self.confirmed = confirmed; self.preparation = preparation
    }
    package var ownedResourcesConfirmed: Bool {
        parentOwnWait && readerJoined && stdinClosed && stdoutStderrClosed && closeFailures.isEmpty && (preparation?.resourcesReleased ?? true)
    }
    package static func unobserved() -> Self {
        .init(spawnState: "unknown", parentOwnWait: false, readerJoined: false, stdinClosed: false, stdoutStderrClosed: false, closeFailures: ["constructorCleanupUnobserved"], confirmed: false)
    }
}

package struct NativeStartupCleanup: Codable, Sendable {
    package let failureCode: String
    package let child: NativeProcessReceipt?
    package let execution: NativeExecutionBinding?
    package let cleanup: NativeOwnedChildCleanup
    package init(failureCode: String, child: NativeProcessReceipt?, execution: NativeExecutionBinding?, cleanup: NativeOwnedChildCleanup) {
        self.failureCode = failureCode; self.child = child; self.execution = execution; self.cleanup = cleanup
    }
}

package struct NativeRuntimeStartupFailure: Codable, Sendable {
    package let sessionID, operationID: UUID
    package let snapshotID: UUID?
    package let phase: String
    package let evidence: NativeStartupCleanup
    package init(sessionID: UUID, operationID: UUID, snapshotID: UUID?, phase: String, evidence: NativeStartupCleanup) {
        self.sessionID = sessionID; self.operationID = operationID; self.snapshotID = snapshotID
        self.phase = phase; self.evidence = evidence
    }
}

package struct NativeWorkerStartFailure: Error, Sendable {
    package let cause: NativeRuntimeFailure
    package let evidence: NativeStartupCleanup
    package init(cause: NativeRuntimeFailure, evidence: NativeStartupCleanup) {
        self.cause = cause; self.evidence = evidence
    }
}
