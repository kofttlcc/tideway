import Foundation

/// Coordinates privileged NativeTUNHelper XPC calls: pre-flight TUN plan checks,
/// core preparation before takeover, atomic start/stop, and deterministic
/// cleanup reconciliation with NativeCoreArbiter.
package actor TUNOrchestratorClient {
    package struct TestingHooks: Sendable {
        package var uploadConfiguration: (@Sendable (Data) async throws -> String)?
        package var launchStart: (@Sendable (String, Int, [NativeListenerExpectation]) async throws -> NativeTUNWorker)?
        package var reconcileStatus: (@Sendable () async throws -> NativeTUNResponse)?
        package var reconcileStop: (@Sendable (UUID?) async throws -> NativeTUNResponse)?
        package var hasSimulatedSession: Bool {
            uploadConfiguration != nil || launchStart != nil || reconcileStatus != nil || reconcileStop != nil
        }

        package init(
            uploadConfiguration: (@Sendable (Data) async throws -> String)? = nil,
            launchStart: (@Sendable (String, Int, [NativeListenerExpectation]) async throws -> NativeTUNWorker)? = nil,
            reconcileStatus: (@Sendable () async throws -> NativeTUNResponse)? = nil,
            reconcileStop: (@Sendable (UUID?) async throws -> NativeTUNResponse)? = nil
        ) {
            self.uploadConfiguration = uploadConfiguration
            self.launchStart = launchStart
            self.reconcileStatus = reconcileStatus
            self.reconcileStop = reconcileStop
        }
    }

    private var tunLink: NativeTUNLink?
    private var verifiedCredentials: NativeTUNLink.VerifiedCredentials?
    private var tunCoreClaim: NativeCoreArbiter.Claim?
    private var tunCoreInstance: UUID?
    private var contentsURL: URL?
    private let testingHooks: TestingHooks?

    package init(contents: URL? = nil, testingHooks: TestingHooks? = nil) {
        self.contentsURL = contents
        self.testingHooks = testingHooks
    }

    package func updateContents(_ contents: URL?) {
        if contentsURL?.standardizedFileURL != contents?.standardizedFileURL {
            verifiedCredentials = nil
        }
        contentsURL = contents
    }

    package var lastResponse: NativeTUNResponse? {
        tunLink?.last
    }

    package var hasActiveClaim: Bool {
        tunCoreClaim != nil
    }

    private func ensureConnectedLink(
        contents: URL,
        sessionID: UUID,
        cancellation: NativeRuntimeCancellation? = nil
    ) async throws -> NativeTUNLink {
        if let existing = tunLink, !existing.isInvalidated {
            return existing
        }
        if let cached = verifiedCredentials,
           cached.contentsURL.standardizedFileURL == contents.standardizedFileURL {
            if (try? cached.revalidate()) == nil {
                verifiedCredentials = nil
            }
        } else {
            verifiedCredentials = nil
        }
        if verifiedCredentials == nil {
            verifiedCredentials = try NativeTUNLink.verifyCredentials(contents: contents)
        }
        do {
            let connected = try await NativeTUNLink.connect(
                contents: contents,
                session: sessionID,
                verifiedCredentials: verifiedCredentials,
                cancellation: cancellation
            )
            tunLink = connected
            return connected
        } catch {
            verifiedCredentials = nil
            throw error
        }
    }

    package func queryStatus(sessionID: UUID) async throws -> NativeTUNResponse {
        guard let contents = contentsURL else {
            throw NativeRuntimeFailure("tunUnavailable", "此版本未附帶 TUN helper")
        }
        let link = try await ensureConnectedLink(contents: contents, sessionID: sessionID)
        return try await link.call("status")
    }

    package func queryHealth(sessionID: UUID, worker: UUID? = nil, forcePFCheck: Bool = false) async throws -> NativeTUNResponse {
        guard let contents = contentsURL else {
            throw NativeRuntimeFailure("tunUnavailable", "此版本未附帶 TUN helper")
        }
        let link = try await ensureConnectedLink(contents: contents, sessionID: sessionID)
        return try await link.call("health", worker: worker ?? tunCoreInstance, timeout: 5) { req in
            req.forcePFCheck = forcePFCheck ? true : nil
        }
    }

    package func repairActiveTUN(sessionID: UUID, worker: UUID? = nil) async throws -> NativeTUNResponse {
        _ = sessionID
        guard let link = tunLink, !link.isInvalidated else {
            throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未就緒或已失效")
        }
        return try await link.call("repair", worker: worker ?? tunCoreInstance, timeout: 20)
    }

    package func notifyWake(sessionID: UUID, worker: UUID? = nil) async throws -> NativeTUNResponse {
        guard let contents = contentsURL else {
            throw NativeRuntimeFailure("tunUnavailable", "此版本未附帶 TUN helper")
        }
        let link = try await ensureConnectedLink(contents: contents, sessionID: sessionID)
        return try await link.call("wakeNotify", worker: worker ?? tunCoreInstance, timeout: 5)
    }

    /// Validates TUN pre-flight confirmation and ensures helper matches pinned core.
    package func prepareForTakeoverIfNeeded(
        bytes: Data,
        confirmationDigest: String?,
        coreSHA256: String,
        sessionID: UUID,
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeTUNPlan? {
        guard let plan = try NativeTUNPlan.inspect(bytes) else {
            return nil
        }
        if testingHooks?.hasSimulatedSession == true {
            guard confirmationDigest == plan.sourceDigest else {
                throw NativeRuntimeFailure("tunPreviewRequired", "需要明確確認此配置的全流量 TUN 接管責任")
            }
            return plan
        }
        guard confirmationDigest == plan.sourceDigest, let contents = contentsURL else {
            throw NativeRuntimeFailure("tunPreviewRequired", "需要明確確認此配置的全流量 TUN 接管責任")
        }
        let link = try await ensureConnectedLink(contents: contents, sessionID: sessionID, cancellation: cancellation)
        guard link.info.coreSHA256 == coreSHA256 else {
            throw NativeRuntimeFailure("tunCompositionMismatch", "所選組合不是 helper 核定固定核心")
        }
        return plan
    }

    /// Starts the TUN-enabled core worker inside the privileged helper after
    /// reserving the single-core arbiter claim.
    package func startTUNWorker(
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        sessionID: UUID,
        ownerID: UUID,
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeTUNWorker {
        if testingHooks?.hasSimulatedSession != true, tunLink == nil {
            throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未準備")
        }
        let claim = try NativeCoreArbiter.shared.reserve(
            session: sessionID,
            instance: UUID(),
            generation: tunLink?.generation ?? UUID(),
            backend: "native-tun-helper",
            ownerID: ownerID
        )
        tunCoreClaim = claim
        var launchedClaim = false
        do {
            let digest: String
            if let uploadHook = testingHooks?.uploadConfiguration {
                digest = try await uploadHook(bytes)
            } else {
                guard let link = tunLink else {
                    throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未準備")
                }
                digest = try await link.uploadConfiguration(bytes)
            }
            try NativeCoreArbiter.shared.launched(claim)
            launchedClaim = true
            let started: NativeTUNWorker
            if let launchHook = testingHooks?.launchStart {
                started = try await launchHook(digest, bytes.count, descriptor.listeners)
            } else {
                guard let link = tunLink else {
                    throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未準備")
                }
                started = try await link.startPrepared(digest: digest, byteCount: bytes.count, listeners: descriptor.listeners)
            }
            tunCoreInstance = started.instanceID
            return started
        } catch {
            if !launchedClaim && tunCoreInstance == nil, let pendingClaim = tunCoreClaim {
                try? NativeCoreArbiter.shared.cancelPreparation(pendingClaim)
                tunCoreClaim = nil
            }
            try? await reconcileStop(activeWorker: nil)
            throw error
        }
    }

    /// Hot-reloads the running TUN-enabled core worker inside the privileged
    /// helper without tearing down the existing utun, routes, DNS, PF anchor,
    /// system proxies, or the retained NativeCoreArbiter claim.
    package func reloadTUNWorker(
        _ worker: NativeTUNWorker,
        bytes: Data,
        descriptor: NativeSnapshotDescriptor,
        coreSHA256: String,
        cancellation: NativeRuntimeCancellation
    ) async throws -> NativeTUNWorker {
        guard !cancellation.isCancelled else {
            throw NativeRuntimeFailure("cancelled", "TUN 熱重載已取消")
        }
        guard let link = tunLink, worker.link === link, !link.isInvalidated else {
            throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未就緒或已失效")
        }
        guard link.info.coreSHA256 == coreSHA256 else {
            throw NativeRuntimeFailure("tunCompositionMismatch", "所選組合不是 helper 核定固定核心")
        }
        guard tunCoreClaim != nil else {
            throw NativeRuntimeFailure("tunRecoveryRequired", "缺少原 root core claim，不能熱重載")
        }
        let ack = try await link.reload(bytes: bytes, listeners: descriptor.listeners, worker: worker.instanceID)
        try await worker.settleReconciliation(ack)
        return worker
    }

    /// Probes the helper after a failed reload to determine whether the
    /// existing TUN worker is still healthy and running the previous snapshot.
    package func verifyWorkerHealthyAfterFailedReload(
        _ worker: NativeTUNWorker,
        expectedDigest: String,
        expectedLength: UInt64
    ) async -> Bool {
        guard let link = tunLink, worker.link === link, !link.isInvalidated else {
            return false
        }
        do {
            let state = try await link.call("status", worker: worker.instanceID, timeout: 5)
            try await worker.settleReconciliation(state)
            let receipt = worker.receipt()
            return !state.joined
                && state.journalPhase == "active"
                && receipt.alive
                && receipt.ready
                && !receipt.reaped
                && receipt.inputSHA256 == expectedDigest
                && receipt.inputLength == expectedLength
        } catch {
            return false
        }
    }

    package func settleWorkerIfConfirmedStopped(_ worker: NativeTUNWorker, from response: NativeTUNResponse) -> Bool {
        guard response.joined, response.health?.leaseActive != true else {
            return false
        }
        if let reported = response.worker?.instanceID, reported != worker.instanceID {
            return false
        }
        do {
            try worker.acceptVerifiedCleanTeardown(from: response)
            return true
        } catch {
            return false
        }
    }

    package func maintain(worker: (any NativeWorker)?) async {
        guard let tunWorker = worker as? NativeTUNWorker else { return }
        if tunWorker.link.isInvalidated && !tunWorker.cleanupConfirmed {
            guard let contents = contentsURL else { return }
            do {
                let link = try await ensureConnectedLink(contents: contents, sessionID: tunWorker.link.session)
                let state = try await link.call("status", worker: tunWorker.instanceID, timeout: 5)
                _ = settleWorkerIfConfirmedStopped(tunWorker, from: state)
            } catch {
                // Helper may still be restarting; retry on next maintenance tick.
            }
            return
        }
        await tunWorker.maintenance()
    }

    package func stopWorkerAndReconcile(_ worker: NativeTUNWorker) async throws -> NativeProcessReceipt {
        try await reconcileStop(activeWorker: worker)
        return try await NativeWorkerStop.confirmed(worker)
    }

    package func reconcileStop(activeWorker: NativeTUNWorker? = nil) async throws {
        if testingHooks?.reconcileStatus != nil || testingHooks?.reconcileStop != nil {
            var state: NativeTUNResponse
            if let statusHook = testingHooks?.reconcileStatus {
                state = try await statusHook()
            } else if let existing = tunLink, !existing.isInvalidated {
                state = try await existing.call("status")
            } else {
                state = NativeTUNResponse(
                    id: UUID(),
                    session: UUID(),
                    instance: UUID(),
                    command: "status",
                    stage: "active",
                    joined: false
                )
            }
            if !state.joined {
                let workerID = state.worker?.instanceID
                if let stopHook = testingHooks?.reconcileStop {
                    state = try await stopHook(workerID)
                } else if let existing = tunLink {
                    state = try await existing.call("stop", worker: workerID, timeout: 20)
                }
            }
            guard state.joined else {
                throw NativeRuntimeFailure("tunRecoveryRequired", "helper 尚未完成確定性復原與回收")
            }
            if let known = tunCoreInstance, let reported = state.worker?.instanceID {
                guard reported == known else {
                    throw NativeRuntimeFailure("tunRecoveryRequired", "helper 清理回條不屬於原 root core instance")
                }
            }
            if let activeWorker {
                try activeWorker.acceptVerifiedCleanTeardown(from: state)
            }
            if let claim = tunCoreClaim {
                let stopped = state.worker.map { $0.reaped && !$0.alive } ?? true
                try NativeCoreArbiter.shared.release(
                    claim,
                    ownedChildReaped: stopped,
                    channelJoined: state.joined,
                    effectsReadback: state.joined
                )
                tunCoreClaim = nil
                tunCoreInstance = nil
            }
            return
        }
        guard let existing = tunLink else {
            if tunCoreClaim != nil {
                throw NativeRuntimeFailure("cleanupOutcomeUnknown", "原 helper claim 保留，但無可驗證的復原連線")
            }
            return
        }
        let target: NativeTUNLink
        if existing.isInvalidated, let contents = contentsURL {
            target = try await ensureConnectedLink(contents: contents, sessionID: existing.session)
        } else {
            target = existing
        }

        var state = try await target.call("status")
        if !state.joined {
            let workerID = state.worker?.instanceID
            state = try await target.call("stop", worker: workerID, timeout: 20)
        }
        guard state.joined else {
            throw NativeRuntimeFailure("tunRecoveryRequired", "helper 尚未完成確定性復原與回收")
        }
        if let known = tunCoreInstance, let reported = state.worker?.instanceID {
            guard reported == known else {
                throw NativeRuntimeFailure("tunRecoveryRequired", "helper 清理回條不屬於原 root core instance")
            }
        }
        if let activeWorker {
            if activeWorker.link === target && activeWorker.link.session == state.session {
                try await activeWorker.settleReconciliation(state)
            } else {
                try activeWorker.acceptVerifiedCleanTeardown(from: state)
            }
        }
        if let claim = tunCoreClaim {
            let stopped = state.worker.map { $0.reaped && !$0.alive } ?? true
            try NativeCoreArbiter.shared.release(
                claim,
                ownedChildReaped: stopped,
                channelJoined: state.joined,
                effectsReadback: state.joined
            )
            tunCoreClaim = nil
            tunCoreInstance = nil
        }
    }

    package func testOutbounds(
        tags: [String],
        testURL: String,
        timeoutMs: Int,
        worker: UUID? = nil
    ) async throws -> [NativeNodeConnectivityResult] {
        guard let link = tunLink, !link.isInvalidated else {
            throw NativeRuntimeFailure("tunUnavailable", "TUN helper 連線未就緒或已失效")
        }
        guard let targetWorker = worker ?? tunCoreInstance else {
            throw NativeRuntimeFailure("noEffectiveWorker", "TUN 核心尚未啟動")
        }
        try CoreWorkerSession.validateConnectivityRequest(
            NativeNodeConnectivityRequest(tags: tags, testURL: testURL, timeoutMs: timeoutMs)
        )
        let rpcTimeout = CoreWorkerSession.connectivityRPCTimeoutSeconds(tagCount: tags.count, timeoutMs: timeoutMs)
        let tunTimeout = Double(min(128, max(20, rpcTimeout + 5)))
        let response = try await link.call("testOutbound", worker: targetWorker, timeout: tunTimeout) { req in
            req.connectivityRequest = NativeNodeConnectivityRequest(
                tags: tags,
                testURL: testURL,
                timeoutMs: timeoutMs
            )
        }
        return response.connectivityResults ?? []
    }

    package func resetSummaryForReceipt() -> NativeTUNResponse? {
        guard var summary = tunLink?.last else { return nil }
        summary.sockets = nil
        summary.proofs = nil
        summary.connectivityResults = nil
        return summary
    }
}
