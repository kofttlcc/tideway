import Foundation
import TidewayTUNCore

package enum NativeWorkerStartup {
    package static func official(pin: NativeCodePin, bytes: Data, descriptor: NativeSnapshotDescriptor, cancellation: NativeRuntimeCancellation, ownerID: UUID?) async throws -> NativeCoreProcess {
        let next: NativeCoreProcess
        do {
            next = try NativeCoreProcess(codePin: pin, command: "run", bytes: bytes, directory: descriptor.directory, cancellation: cancellation, runtimeOwnerID: ownerID)
        } catch let preparation as NativeCorePreparationFailure {
            throw NativeWorkerStartFailure(cause: preparation.cause, evidence: .init(failureCode: preparation.cause.code, child: nil, execution: nil, cleanup: preparation.cleanup))
        } catch {
            let cause = error as? NativeRuntimeFailure ?? .init("startFailed", String(describing: error))
            throw NativeWorkerStartFailure(cause: cause, evidence: .init(failureCode: cause.code, child: nil, execution: nil, cleanup: .unobserved()))
        }
        do {
            _ = try await next.awaitReady(descriptor.listeners)
            return next
        } catch {
            let cause = error as? NativeRuntimeFailure ?? .init("startFailed", String(describing: error))
            let receipt = await next.stop(), cleanup = next.cleanupEvidence()
            throw NativeWorkerStartFailure(cause: cause, evidence: .init(failureCode: cause.code, child: receipt, execution: next.executionBinding(), cleanup: cleanup))
        }
    }
}
