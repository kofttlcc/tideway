import Foundation
import TidewayTUNCore

extension CoreLifecycleCoordinator {
    /// Performs pre-flight configuration check via `Helpers/NativeCoreWorker --mode check`
    /// when bundled and verified; falls back to `corePin` (pointing to the unified worker or test stub) if `resolveWorkerPin` returns `nil`.
    package func preflightCheck(
        operationID: UUID,
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        corePin: NativeCodePin,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        cancellation: NativeRuntimeCancellation
    ) async throws -> (receipt: NativeProcessReceipt, diagnostics: String) {
        activeCancellations[operationID] = cancellation
        defer { activeCancellations[operationID] = nil }

        if let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents) {
            let output = try await runWorkerCheckCLI(
                workerPin: workerPin,
                bytes: bytes,
                workingDir: descriptor.directory.path,
                cancellation: cancellation
            )
            guard output.ok else {
                throw NativeRuntimeFailure("coreCheckRejected", "NativeCoreWorker --mode check 未通過")
            }
            let receipt = NativeProcessReceipt(
                pid: ProcessInfo.processInfo.processIdentifier,
                instanceID: UUID(),
                executableSHA256: workerPin.sha256,
                cdhash: workerPin.cdhash,
                startedAt: nil,
                bootID: nil,
                inputLength: UInt64(bytes.count),
                inputSHA256: NativeWire.digest(bytes),
                cwd: descriptor.directory,
                exitStatus: 0,
                reaped: true,
                alive: false,
                ready: false
            )
            return (receipt, "NativeCoreWorker check ok (\(output.coreVersion))")
        }

        let process = try NativeCoreProcess(
            codePin: corePin,
            command: "check",
            bytes: bytes,
            directory: descriptor.directory,
            cancellation: cancellation
        )
        checks[operationID] = process
        defer { checks[operationID] = nil }

        do {
            let receipt = try await process.joinCheck()
            guard receipt.exitStatus == 0,
                  receipt.inputLength == descriptor.byteCount,
                  receipt.inputSHA256 == descriptor.coreDigest else {
                throw NativeRuntimeFailure("coreCheckRejected", process.diagnostics)
            }
            return (receipt, process.diagnostics)
        } catch {
            _ = await process.stop()
            throw error
        }
    }

    package func startWorker(
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        corePin: NativeCodePin,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        ownerID: UUID,
        tunFD: Int32? = nil,
        cancellation: NativeRuntimeCancellation
    ) async throws -> any NativeWorker {
        if let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents) {
            let claim = try NativeCoreArbiter.shared.reserve(
                session: descriptor.revision.documentID,
                instance: UUID(),
                generation: UUID(),
                backend: "native-core-worker-v1",
                ownerID: ownerID
            )
            let session: CoreWorkerSession
            do {
                session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: descriptor.directory, claim: claim)
            } catch {
                try? NativeCoreArbiter.shared.cancelPreparation(claim)
                throw error
            }
            do {
                _ = try await session.startAndAwaitReady(
                    configuration: bytes,
                    workingDir: descriptor.directory.path,
                    tunFD: tunFD,
                    expectedListeners: descriptor.listeners,
                    cancellation: cancellation
                )
                return session
            } catch {
                let receipt = await session.stop()
                let cause = error as? NativeRuntimeFailure ?? NativeRuntimeFailure("startFailed", String(describing: error))
                let io = session.ioCleanupSnapshot()
                let cleanup = NativeOwnedChildCleanup(
                    spawnState: "spawned",
                    parentOwnWait: receipt.reaped,
                    readerJoined: io.readerJoined,
                    stdinClosed: io.channelClosed,
                    stdoutStderrClosed: io.outputClosed,
                    closeFailures: io.closeFailures,
                    confirmed: session.cleanupConfirmed
                )
                throw NativeWorkerStartFailure(
                    cause: cause,
                    evidence: NativeStartupCleanup(
                        failureCode: cause.code,
                        child: receipt,
                        execution: session.executionBinding(),
                        cleanup: cleanup
                    )
                )
            }
        }

        return try await NativeWorkerStartup.official(
            pin: corePin,
            bytes: bytes,
            descriptor: descriptor,
            cancellation: cancellation,
            ownerID: ownerID
        )
    }

    package func reloadWorker(
        session: CoreWorkerSession,
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        manifest: NativeRuntimeManifest,
        contents: URL?,
        tunFD: Int32? = nil,
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeProcessReceipt {
        guard let workerPin = try Self.resolveWorkerPin(manifest: manifest, contents: contents),
              workerPin.sha256 == session.codePin.sha256,
              workerPin.cdhash == session.codePin.cdhash else {
            throw NativeRuntimeFailure("corePinChanged", "NativeCoreWorker pin 已變更，需完整重啟")
        }
        guard descriptor.directory == session.directory else {
            throw NativeRuntimeFailure("workDirectoryChanged", "工作目錄已變更，需完整重啟")
        }
        return try await session.reloadAndAwaitReady(
            configuration: bytes,
            workingDir: descriptor.directory.path,
            tunFD: tunFD,
            expectedListeners: descriptor.listeners,
            cancellation: cancellation
        )
    }
}
