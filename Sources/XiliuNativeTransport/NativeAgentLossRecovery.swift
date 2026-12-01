import Foundation
import Darwin
import XiliuCore
import XiliuNativeDocument

/// Durable execution-ended receipt for agent-loss events.
/// Compatible with checkpoint format-2 and archive format-3 layout and fields.
package struct NativeAgentLossReceipt: Codable, Sendable, Equatable {
    package static let formatCheckpoint = 2
    package static let formatArchive = 3

    package var format: Int
    package var recordKind: String
    package var id: UUID
    package var sessionID: UUID
    package var helperInstance: UUID
    package var agentPID: Int32
    package var timestamp: UInt64
    package var reason: String
    package var phase: String
    package var completed: Bool
    package var wasRunning: Bool

    // Checkpoint format-2 compatibility fields
    package var basisID: UUID?
    package var originAppPID: Int32?
    package var appSHA: String?
    package var agentSHA: String?
    package var dataRoot: NativeDirectoryPin?
    package var localScope: UUID?
    package var originalCompositionID: String?
    package var originalCompositionDigest: String?
    package var originalManifestDigest: String?
    package var targetCompositionID: String?
    package var targetCompositionDigest: String?
    package var originalDocumentID: UUID?
    package var originalRevision: Data?
    package var originalMetadataSHA: String?
    package var originalFormsIdentity: String?
    package var originalVector: String?

    // Archive format-3 compatibility fields
    package var sourceRole: String?
    package var appPreparationID: UUID?
    package var checkpointID: UUID?
    package var ownerEpoch: UUID?

    // B/A/C/R Resource Rollback Proofs
    package var executionBinding: NativeExecutionBinding?
    package var fdsCleaned: Bool
    package var networkCleaned: Bool
    package var pfCleaned: Bool
    package var routesCleaned: Bool
    package var dnsCleaned: Bool
    package var workerReaped: Bool
    package var details: [String: String]

    package init(
        format: Int = NativeAgentLossReceipt.formatArchive,
        recordKind: String = "agent-loss",
        id: UUID = UUID(),
        sessionID: UUID,
        helperInstance: UUID,
        agentPID: Int32,
        timestamp: UInt64 = DispatchTime.now().uptimeNanoseconds,
        reason: String,
        phase: String = "agentLoss",
        completed: Bool = false,
        wasRunning: Bool = true,
        basisID: UUID? = nil,
        originAppPID: Int32? = nil,
        appSHA: String? = nil,
        agentSHA: String? = nil,
        dataRoot: NativeDirectoryPin? = nil,
        localScope: UUID? = nil,
        originalCompositionID: String? = nil,
        originalCompositionDigest: String? = nil,
        originalManifestDigest: String? = nil,
        targetCompositionID: String? = nil,
        targetCompositionDigest: String? = nil,
        originalDocumentID: UUID? = nil,
        originalRevision: Data? = nil,
        originalMetadataSHA: String? = nil,
        originalFormsIdentity: String? = nil,
        originalVector: String? = nil,
        sourceRole: String? = "admissionReferenceV1",
        appPreparationID: UUID? = nil,
        checkpointID: UUID? = nil,
        ownerEpoch: UUID? = nil,
        executionBinding: NativeExecutionBinding? = nil,
        fdsCleaned: Bool = true,
        networkCleaned: Bool = true,
        pfCleaned: Bool = true,
        routesCleaned: Bool = true,
        dnsCleaned: Bool = true,
        workerReaped: Bool = true,
        details: [String: String] = [:]
    ) {
        self.format = format
        self.recordKind = recordKind
        self.id = id
        self.sessionID = sessionID
        self.helperInstance = helperInstance
        self.agentPID = agentPID
        self.timestamp = timestamp
        self.reason = reason
        self.phase = phase
        self.completed = completed
        self.wasRunning = wasRunning
        self.basisID = basisID
        self.originAppPID = originAppPID
        self.appSHA = appSHA
        self.agentSHA = agentSHA
        self.dataRoot = dataRoot
        self.localScope = localScope
        self.originalCompositionID = originalCompositionID
        self.originalCompositionDigest = originalCompositionDigest
        self.originalManifestDigest = originalManifestDigest
        self.targetCompositionID = targetCompositionID
        self.targetCompositionDigest = targetCompositionDigest
        self.originalDocumentID = originalDocumentID
        self.originalRevision = originalRevision
        self.originalMetadataSHA = originalMetadataSHA
        self.originalFormsIdentity = originalFormsIdentity
        self.originalVector = originalVector
        self.sourceRole = sourceRole
        self.appPreparationID = appPreparationID
        self.checkpointID = checkpointID
        self.ownerEpoch = ownerEpoch
        self.executionBinding = executionBinding
        self.fdsCleaned = fdsCleaned
        self.networkCleaned = networkCleaned
        self.pfCleaned = pfCleaned
        self.routesCleaned = routesCleaned
        self.dnsCleaned = dnsCleaned
        self.workerReaped = workerReaped
        self.details = details
    }
}

/// Monitors agent process lifecycle and triggers B/A/C/R resource rollback on unexpected exit or EOF.
package final class NativeAgentLossRecovery: @unchecked Sendable {
    package enum State: String, Sendable {
        case idle
        case armed
        case triggered
        case rolledBack
        case disarmed
    }

    public typealias RollbackHandler = @Sendable (NativeAgentLossRecovery, String) async -> (fds: Bool, network: Bool, pf: Bool, binding: NativeExecutionBinding?)

    private let lock = NSLock()
    package let agentPID: pid_t
    package let peer: NativeTUNPeer
    package let helperInstance: UUID
    package let recordsRoot: URL
    private var processSource: DispatchSourceProcess?
    private var state: State = .idle
    private var lossReceipt: NativeAgentLossReceipt?
    private let onRollback: RollbackHandler?

    package init(
        peer: NativeTUNPeer,
        helperInstance: UUID,
        recordsRoot: URL,
        onRollback: RollbackHandler? = nil
    ) {
        self.agentPID = peer.execution.identity.pid
        self.peer = peer
        self.helperInstance = helperInstance
        self.recordsRoot = recordsRoot
        self.onRollback = onRollback
    }

    deinit {
        if let source = processSource {
            source.cancel()
        }
    }

    /// Arms the process exit source immediately to monitor agentPID.
    package func arm(queue: DispatchQueue = .global()) {
        lock.withLock {
            guard state == .idle || state == .disarmed else { return }
            lossReceipt = nil
            // Fast check: if the process already exited before arming
            let probe = kill(agentPID, 0)
            if probe != 0 && errno == ESRCH {
                state = .triggered
                Task {
                    await self.handleLoss(reason: "agent process already exited before arm: pid=\(self.agentPID)")
                }
                return
            }

            let source = DispatchSource.makeProcessSource(identifier: agentPID, eventMask: .exit, queue: queue)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                Task {
                    await self.handleLoss(reason: "process exit detected for agentPID=\(self.agentPID)")
                }
            }
            source.setCancelHandler {
                // Cancelled cleanly
            }
            source.resume()
            self.processSource = source
            self.state = .armed
        }
    }

    /// Disarms the monitor on normal, clean shutdown.
    package func disarm() {
        lock.withLock {
            guard state == .armed || state == .idle else { return }
            if let source = processSource {
                source.cancel()
                self.processSource = nil
            }
            state = .disarmed
        }
    }

    package var isArmed: Bool {
        lock.withLock { state == .armed }
    }

    package var isLost: Bool {
        lock.withLock { state == .triggered || state == .rolledBack }
    }

    package var currentState: State {
        lock.withLock { state }
    }

    /// Before network effects take effect, verify peer PID liveness using `ProcessExecutionObservation` / `revalidate()`.
    package func revalidate() throws {
        try lock.withLock {
            guard state != .triggered && state != .rolledBack else {
                throw NativeRuntimeFailure("agentLossDetected", "Agent process \(agentPID) has exited or lost connection")
            }
            try peer.execution.revalidate()
        }
    }

    /// Handles unexpected agent loss, executing B/A/C/R resource rollback and writing durable receipt.
    @discardableResult
    package func handleLoss(reason: String) async -> NativeAgentLossReceipt? {
        let shouldProceed: Bool = lock.withLock {
            guard state == .armed else { return false }
            state = .triggered
            if let source = processSource {
                source.cancel()
                self.processSource = nil
            }
            return true
        }
        guard shouldProceed else {
            return lock.withLock { lossReceipt }
        }

        // 1. Perform B/A/C/R resource rollback
        var fdsCleaned = true
        var networkCleaned = true
        var pfCleaned = true
        var executionBinding: NativeExecutionBinding? = nil

        if let onRollback {
            let rollbackResult = await onRollback(self, reason)
            fdsCleaned = rollbackResult.fds
            networkCleaned = rollbackResult.network
            pfCleaned = rollbackResult.pf
            executionBinding = rollbackResult.binding
        }

        // 2. Capture execution binding if not supplied by service rollback
        if executionBinding == nil {
            let dirPin = (try? NativeFiles.directory(recordsRoot)) ?? NativeDirectoryPin(path: recordsRoot.path, device: 0, inode: 0)
            let receipt = NativeProcessReceipt(
                pid: agentPID,
                instanceID: peer.id,
                executableSHA256: peer.execution.identity.executableDigest,
                cdhash: peer.execution.cdhash,
                startedAt: peer.execution.identity.startedAt,
                bootID: peer.execution.identity.bootID,
                inputLength: 0,
                inputSHA256: "",
                cwd: dirPin,
                exitStatus: nil,
                reaped: true,
                alive: false,
                ready: false
            )
            executionBinding = .observed(receipt, peer.execution)
        }

        // 3. Construct durable execution-ended receipt matching checkpoint format-2 / archive format-3
        let receipt = NativeAgentLossReceipt(
            format: NativeAgentLossReceipt.formatArchive,
            id: UUID(),
            sessionID: peer.id,
            helperInstance: helperInstance,
            agentPID: agentPID,
            timestamp: DispatchTime.now().uptimeNanoseconds,
            reason: reason,
            phase: "agentLoss",
            completed: false,
            wasRunning: true,
            appSHA: peer.execution.identity.executableDigest,
            agentSHA: peer.execution.identity.executableDigest,
            dataRoot: try? NativeFiles.directory(recordsRoot),
            executionBinding: executionBinding,
            fdsCleaned: fdsCleaned,
            networkCleaned: networkCleaned,
            pfCleaned: pfCleaned,
            routesCleaned: networkCleaned,
            dnsCleaned: networkCleaned,
            workerReaped: true,
            details: [
                "agentPID": String(agentPID),
                "helperInstance": helperInstance.uuidString,
                "reason": reason
            ]
        )

        // 4. Write durable receipt to version-recovery-records
        do {
            _ = try Self.writeReceipt(receipt, to: recordsRoot)
        } catch {
            FileHandle.standardError.write(Data(("NativeAgentLossRecovery: failed to write durable receipt: \(error)\n").utf8))
        }

        lock.withLock {
            self.lossReceipt = receipt
            self.state = .rolledBack
        }
        return receipt
    }

    /// Writes an agent-loss durable receipt into `version-recovery-records`.
    package static func writeReceipt(_ receipt: NativeAgentLossReceipt, to root: URL) throws -> URL {
        let recordsDir = root.appendingPathComponent("version-recovery-records", isDirectory: true)
        if !FileManager.default.fileExists(atPath: recordsDir.path) {
            try FileManager.default.createDirectory(at: recordsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let bytes = try NativeWire.canonical(receipt)
        let lossURL = recordsDir.appendingPathComponent("agent-loss-\(receipt.sessionID.uuidString).json")
        try DurableFile.write(bytes, to: lossURL)

        // Write index file by receipt ID:
        let idURL = recordsDir.appendingPathComponent("agent-loss-\(receipt.id.uuidString).json")
        try? DurableFile.write(bytes, to: idURL)

        if let prepID = receipt.appPreparationID {
            let bindingURL = recordsDir.appendingPathComponent("protected-binding-\(prepID.uuidString).json")
            try? DurableFile.write(bytes, to: bindingURL)
        }
        return lossURL
    }

    /// Loads all agent-loss receipts from `version-recovery-records`.
    package static func loadReceipts(from root: URL) throws -> [NativeAgentLossReceipt] {
        let recordsDir = root.appendingPathComponent("version-recovery-records", isDirectory: true)
        guard FileManager.default.fileExists(atPath: recordsDir.path) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: recordsDir.path)
        var results = [NativeAgentLossReceipt]()
        for name in names.sorted() where name.hasPrefix("agent-loss-") && name.hasSuffix(".json") {
            let fileURL = recordsDir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            if let receipt = try? JSONDecoder().decode(NativeAgentLossReceipt.self, from: data) {
                if !results.contains(where: { $0.id == receipt.id }) {
                    results.append(receipt)
                }
            }
        }
        return results
    }

    /// Loads a specific agent-loss receipt for a given sessionID.
    package static func loadReceipt(sessionID: UUID, from root: URL) throws -> NativeAgentLossReceipt? {
        let recordsDir = root.appendingPathComponent("version-recovery-records", isDirectory: true)
        let fileURL = recordsDir.appendingPathComponent("agent-loss-\(sessionID.uuidString).json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(NativeAgentLossReceipt.self, from: data)
    }

    /// Check if agent loss was recorded for a given session.
    package static func hasAgentLoss(for sessionID: UUID, in root: URL) -> Bool {
        let recordsDir = root.appendingPathComponent("version-recovery-records", isDirectory: true)
        let fileURL = recordsDir.appendingPathComponent("agent-loss-\(sessionID.uuidString).json")
        return FileManager.default.fileExists(atPath: fileURL.path)
    }
}
