import Darwin
import Foundation
import Testing
import XiliuTestSupport
@testable import XiliuApp
@testable import XiliuCore
@testable import XiliuNativeDocument
@testable import XiliuNativeTransport
@testable import XiliuNativeUI

@Suite("App Reload, TUN Confirmation & Logbook Throttling Tests")
struct AppReloadAndLogbookTests {
    private static func makePrivateTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "reload-logbook", label: label)
    }

    private static func makeConfigData(
        tunAddress: String = "172.16.0.1/30",
        tunMTU: Int = 9000,
        dnsMode: String = "hijack",
        autoRoute: Bool = true,
        mixedPort: Int = 7890,
        proxyServer: String = "198.51.100.10",
        proxyPort: Int = 443
    ) throws -> Data {
        let object: [String: Any] = [
            "inbounds": [
                [
                    "type": "tun",
                    "tag": "tun-in",
                    "address": [tunAddress],
                    "mtu": tunMTU,
                    "dns_mode": dnsMode,
                    "auto_route": autoRoute
                ],
                [
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": mixedPort
                ]
            ],
            "outbounds": [
                [
                    "type": "socks",
                    "tag": "proxy-out",
                    "server": proxyServer,
                    "server_port": proxyPort
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func makeWorkerReceipt(
        instanceID: UUID,
        alive: Bool = true
    ) -> NativeProcessReceipt {
        NativeProcessReceipt(
            pid: 4242,
            instanceID: instanceID,
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 64),
            startedAt: 1,
            bootID: "boot-1",
            inputLength: 512,
            inputSHA256: String(repeating: "c", count: 64),
            cwd: NativeDirectoryPin(path: "/private/tmp", device: 1, inode: 2),
            exitStatus: alive ? nil : 0,
            reaped: !alive,
            alive: alive,
            ready: alive
        )
    }

    private static func makeTUNResponse(
        stage: String,
        joined: Bool = false,
        journalPhase: String? = nil,
        code: String? = nil
    ) throws -> NativeTUNResponse {
        var payload: [String: Any] = [
            "format": 1,
            "id": UUID().uuidString,
            "session": UUID().uuidString,
            "instance": UUID().uuidString,
            "command": "status",
            "stage": stage,
            "joined": joined
        ]
        if let journalPhase { payload["journalPhase"] = journalPhase }
        if let code { payload["code"] = code }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try JSONDecoder().decode(NativeTUNResponse.self, from: data)
    }

    @Test("NativeTUNPlan.hasSameTakeoverParameters ignores proxy node edits and detects TUN changes")
    func tunPlanTakeoverParameterComparison() throws {
        let basePlan = try #require(NativeTUNPlan.inspect(try Self.makeConfigData()))
        let proxyEditedPlan = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(proxyServer: "203.0.113.20", proxyPort: 8443)
        ))
        let sameParams = basePlan.hasSameTakeoverParameters(as: proxyEditedPlan)
        let sameDigest = basePlan.sourceDigest == proxyEditedPlan.sourceDigest
        #expect(sameParams == true)
        #expect(sameDigest == false)

        let addressChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(tunAddress: "172.16.4.1/30")
        ))
        let mtuChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(tunMTU: 1500)
        ))
        let dnsModeChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(dnsMode: "native")
        ))
        let autoRouteChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(autoRoute: false)
        ))
        let mixedPortChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(mixedPort: 7891)
        ))

        let addressSame = basePlan.hasSameTakeoverParameters(as: addressChanged)
        let mtuSame = basePlan.hasSameTakeoverParameters(as: mtuChanged)
        let dnsSame = basePlan.hasSameTakeoverParameters(as: dnsModeChanged)
        let routeSame = basePlan.hasSameTakeoverParameters(as: autoRouteChanged)
        let portSame = basePlan.hasSameTakeoverParameters(as: mixedPortChanged)
        #expect(addressSame == false)
        #expect(mtuSame == false)
        #expect(dnsSame == false)
        #expect(routeSame == false)
        #expect(portSame == false)
    }

    @Test("NativeTUNInstallation.resolveTopmostSheet walks nested sheets and handles cycles")
    func topmostSheetResolution() {
        final class MockSheetNode {
            var attached: MockSheetNode?
            init(attached: MockSheetNode? = nil) { self.attached = attached }
        }

        let rootOnly = MockSheetNode()
        let leaf = MockSheetNode()
        let mid = MockSheetNode(attached: leaf)
        let rootNested = MockSheetNode(attached: mid)

        let resolvedRoot = NativeTUNInstallation.resolveTopmostSheet(from: rootOnly, attachedSheet: \.attached)
        let resolvedMid = NativeTUNInstallation.resolveTopmostSheet(from: mid, attachedSheet: \.attached)
        let resolvedNested = NativeTUNInstallation.resolveTopmostSheet(from: rootNested, attachedSheet: \.attached)
        let isRootSame = resolvedRoot === rootOnly
        let isMidLeaf = resolvedMid === leaf
        let isNestedLeaf = resolvedNested === leaf
        #expect(isRootSame == true)
        #expect(isMidLeaf == true)
        #expect(isNestedLeaf == true)

        let cycleB = MockSheetNode()
        let cycleA = MockSheetNode(attached: cycleB)
        cycleB.attached = cycleA
        let resolvedCycle = NativeTUNInstallation.resolveTopmostSheet(from: cycleA, attachedSheet: \.attached)
        let isCycleSafe = resolvedCycle === cycleB
        #expect(isCycleSafe == true)
    }

    @Test("NativeAppRuntime tracks effective snapshot, reuses unchanged TUN consent, and invalidates on degradation")
    @MainActor
    func runtimeConsentReuseAndEffectiveSnapshot() throws {
        let runtime = NativeAppRuntime()
        let planBase = try #require(NativeTUNPlan.inspect(try Self.makeConfigData()))
        let planProxyEdit = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(proxyServer: "203.0.113.55", proxyPort: 9443)
        ))
        let planMTUChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(tunMTU: 1400)
        ))

        let initialReuse = runtime.canReuseActiveTUNConfirmation(for: planBase)
        #expect(initialReuse == false)

        let sessionID = UUID()
        let snapshot1 = UUID()
        let snapshot2 = UUID()
        let worker1ID = UUID()
        let worker1 = Self.makeWorkerReceipt(instanceID: worker1ID, alive: true)
        let tunEffective = try Self.makeTUNResponse(stage: "effective")
        let cleanOwnedResponsibility = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )

        var applyReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        applyReceipt.snapshotID = snapshot1
        applyReceipt.currentSnapshotID = snapshot1
        applyReceipt.worker = worker1
        applyReceipt.currentWorker = worker1
        applyReceipt.tun = tunEffective
        applyReceipt.coreResponsibility = cleanOwnedResponsibility

        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)

        let effectiveSnap1 = runtime.isEffectiveSnapshot(snapshot1)
        let effectiveSnap2 = runtime.isEffectiveSnapshot(snapshot2)
        let reuseOnProxyEdit = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        let reuseOnMTUChange = runtime.canReuseActiveTUNConfirmation(for: planMTUChanged)
        #expect(effectiveSnap1 == true)
        #expect(effectiveSnap2 == false)
        #expect(reuseOnProxyEdit == true)
        #expect(reuseOnMTUChange == false)

        // Intermediate check receipt preserves active TUN confirmation while worker stays alive.
        var checkReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "checked")
        checkReceipt.snapshotID = snapshot2
        checkReceipt.currentSnapshotID = snapshot1
        checkReceipt.currentWorker = worker1
        checkReceipt.coreResponsibility = cleanOwnedResponsibility
        runtime.receive(checkReceipt)

        let reuseAfterCheck = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        let snap1StillEffective = runtime.isEffectiveSnapshot(snapshot1)
        let snap2NotEffective = runtime.isEffectiveSnapshot(snapshot2)
        #expect(reuseAfterCheck == true)
        #expect(snap1StillEffective == true)
        #expect(snap2NotEffective == false)

        // Missing coreResponsibility with un-reaped worker fails closed (requiresCoreRecovery == true).
        var orphanWorkerReceipt = applyReceipt
        orphanWorkerReceipt.operationID = UUID()
        orphanWorkerReceipt.coreResponsibility = nil
        runtime.receive(orphanWorkerReceipt)
        let reuseAfterOrphanWorker = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterOrphanWorker == false)

        // Worker instance change invalidates reuse.
        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        var switchedWorkerReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "checked")
        switchedWorkerReceipt.currentSnapshotID = snapshot1
        switchedWorkerReceipt.currentWorker = Self.makeWorkerReceipt(instanceID: UUID(), alive: true)
        switchedWorkerReceipt.coreResponsibility = cleanOwnedResponsibility
        runtime.receive(switchedWorkerReceipt)
        let reuseAfterWorkerSwitch = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterWorkerSwitch == false)

        // Re-arm, then degrade TUN stage.
        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        var tunDegradedReceipt = applyReceipt
        tunDegradedReceipt.operationID = UUID()
        tunDegradedReceipt.tun = try Self.makeTUNResponse(stage: "stopped", joined: true)
        runtime.receive(tunDegradedReceipt)
        let reuseAfterTUNDegrade = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterTUNDegrade == false)

        // Re-arm, then fail apply.
        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        var applyFailedReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "applyFailed")
        applyFailedReceipt.code = "applyFailed"
        applyFailedReceipt.message = "reload failed"
        applyFailedReceipt.currentSnapshotID = snapshot1
        applyFailedReceipt.currentWorker = worker1
        applyFailedReceipt.coreResponsibility = cleanOwnedResponsibility
        runtime.receive(applyFailedReceipt)
        let reuseAfterApplyFailed = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterApplyFailed == false)

        // Stop clears effective snapshot and consent.
        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        var stoppedReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "stopped")
        stoppedReceipt.worker = Self.makeWorkerReceipt(instanceID: worker1ID, alive: false)
        stoppedReceipt.currentWorker = stoppedReceipt.worker
        stoppedReceipt.tun = try Self.makeTUNResponse(stage: "stopped", joined: true)
        runtime.receive(stoppedReceipt)
        let reuseAfterStop = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        let snap1AfterStop = runtime.isEffectiveSnapshot(snapshot1)
        #expect(reuseAfterStop == false)
        #expect(snap1AfterStop == false)
    }

    @Test("NativeAppLogbook throttles high-frequency streaming API events while preserving errors, recoveries, operations, and worker changes")
    @MainActor
    func logbookStreamingAPIThrottling() async throws {
        let tempRoot = try Self.makePrivateTempDir("logbook-throttle")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let logbook = NativeAppLogbook(root: tempRoot)
        await logbook.start()
        let startFailure = logbook.failure
        #expect(startFailure == nil)

        let sessionID = UUID()
        let snapshotID = UUID()
        let worker1ID = UUID()
        let worker2ID = UUID()
        let digestBytes = String(repeating: "d", count: 64)
        let revision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: digestBytes,
            sidecarDigest: digestBytes,
            assetBaseDigest: digestBytes
        )
        let bindingW1 = NativeAPIBinding(snapshotID: snapshotID, workerID: worker1ID, revision: revision, sourceDigest: digestBytes)
        let bindingW2 = NativeAPIBinding(snapshotID: snapshotID, workerID: worker2ID, revision: revision, sourceDigest: digestBytes)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        func digestHex(_ label: String) -> String {
            NativeWire.digest(Data(label.utf8))
        }

        // Burst: 50 distinct ticks for each of 3 throttled streaming methods within 5 seconds -> 3 persisted records total.
        for method in ["SubscribeConnections", "SubscribeLog", "SubscribeStatus"] {
            for index in 0..<50 {
                let event = NativeAPIEvent(
                    id: UUID(),
                    method: method,
                    length: 100 + index,
                    digest: digestHex("\(method)-\(index)"),
                    at: t0.addingTimeInterval(Double(index) * 0.08),
                    sequence: UInt64(index + 1)
                )
                logbook.apiEvent(event, binding: bindingW1, sessionID: sessionID)
            }
        }

        // After 30s cooldown on SubscribeStatus -> persisted (4th).
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 200,
                digest: digestHex("status-after-cooldown"),
                at: t0.addingTimeInterval(31),
                sequence: 51
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        // Error tick on SubscribeStatus -> persisted immediately (5th).
        let errorDigest = digestHex("status-error")
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 12,
                digest: errorDigest,
                at: t0.addingTimeInterval(32),
                sequence: 52,
                code: "grpc14"
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        // Identical duplicate error tick -> suppressed (still 5).
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 12,
                digest: errorDigest,
                at: t0.addingTimeInterval(33),
                sequence: 53,
                code: "grpc14"
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        // Recovery to OK on SubscribeStatus -> persisted immediately (6th).
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 210,
                digest: digestHex("status-recovered"),
                at: t0.addingTimeInterval(34),
                sequence: 54
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        // Explicit operationID on SubscribeStatus -> persisted immediately (7th).
        let explicitOpID = UUID()
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 220,
                digest: digestHex("status-op"),
                at: t0.addingTimeInterval(35),
                sequence: 55,
                operationID: explicitOpID
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        // New workerID on SubscribeStatus -> persisted immediately (8th).
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeStatus",
                length: 230,
                digest: digestHex("status-worker2"),
                at: t0.addingTimeInterval(36),
                sequence: 56
            ),
            binding: bindingW2,
            sessionID: sessionID
        )

        // Non-throttled method (SubscribeClashMode) emits every distinct digest -> +2 (10th).
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeClashMode",
                length: 30,
                digest: digestHex("clash-mode-1"),
                at: t0.addingTimeInterval(37),
                sequence: 57
            ),
            binding: bindingW1,
            sessionID: sessionID
        )
        logbook.apiEvent(
            NativeAPIEvent(
                id: UUID(),
                method: "SubscribeClashMode",
                length: 31,
                digest: digestHex("clash-mode-2"),
                at: t0.addingTimeInterval(38),
                sequence: 58
            ),
            binding: bindingW1,
            sessionID: sessionID
        )

        let flushed = await logbook.flushAndJoin()
        #expect(flushed == true)
        await logbook.refresh()

        let apiRecords = logbook.records.filter { $0.action == .apiStatusObserved }
        let totalCount = apiRecords.count
        let errorCount = apiRecords.filter { $0.severity == .error }.count
        let opMatchCount = apiRecords.filter { $0.context.correlationID == explicitOpID }.count
        let worker2MatchCount = apiRecords.filter { $0.context.instanceID == worker2ID }.count
        let closed = await logbook.closeAndJoin()

        #expect(totalCount == 10)
        #expect(errorCount == 1)
        #expect(opMatchCount == 1)
        #expect(worker2MatchCount == 1)
        #expect(closed == true)
    }

    @Test("NativeAppRuntime resolves inline and admitted summary descriptors fail-closed and clears on stop")
    @MainActor
    func runtimeDescriptorResolutionAndFailClosedChecks() {
        let runtime = NativeAppRuntime()
        let docID = UUID()
        let sourceHex = String(repeating: "a", count: 64)
        let sidecarHex = String(repeating: "b", count: 64)
        let assetHex = String(repeating: "c", count: 64)
        let manifestHex = String(repeating: "d", count: 64)
        let rev = NativeRuntimeRevision(
            documentID: docID,
            savedRevision: 3,
            draftGeneration: 2,
            identityGeneration: 1,
            sourceDigest: sourceHex,
            sidecarDigest: sidecarHex,
            assetBaseDigest: assetHex
        )
        let dirPin = NativeDirectoryPin(path: "/private/tmp", device: 1, inode: 2)
        let descriptor = NativeSnapshotDescriptor(
            revision: rev,
            byteCount: 256,
            sourceDigest: sourceHex,
            coreDigest: sourceHex,
            coreManifestDigest: manifestHex,
            directory: dirPin
        )
        let worker = NativeProcessReceipt(
            pid: 5150,
            instanceID: UUID(),
            executableSHA256: String(repeating: "e", count: 64),
            cdhash: String(repeating: "f", count: 64),
            startedAt: 1,
            bootID: "boot-1",
            inputLength: 256,
            inputSHA256: sourceHex,
            cwd: dirPin,
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )

        var inlineReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        inlineReceipt.descriptor = descriptor
        inlineReceipt.descriptorFingerprint = descriptor.fingerprint
        inlineReceipt.descriptorRevision = rev
        inlineReceipt.descriptorSourceDigest = sourceHex
        inlineReceipt.currentSourceDigest = sourceHex
        inlineReceipt.manifestDigest = manifestHex
        inlineReceipt.worker = worker

        let inlineResolvedMatch = runtime.resolvedEffectiveDescriptor(for: inlineReceipt) == descriptor
        #expect(inlineResolvedMatch == true)

        runtime.receive(inlineReceipt)
        let cachedAfterInline = runtime.lastEffectiveDescriptor == descriptor
        #expect(cachedAfterInline == true)

        var stoppedReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "stopped")
        stoppedReceipt.childrenJoined = true
        runtime.receive(stoppedReceipt)
        let clearedAfterStop = runtime.lastEffectiveDescriptor == nil
        #expect(clearedAfterStop == true)

        let snapID = UUID()
        runtime.recordAdmittedDescriptor(descriptor, for: snapID)
        var summaryReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        summaryReceipt.descriptor = nil
        summaryReceipt.snapshotID = snapID
        summaryReceipt.currentSnapshotID = snapID
        summaryReceipt.descriptorFingerprint = descriptor.fingerprint
        summaryReceipt.descriptorRevision = rev
        summaryReceipt.descriptorSourceDigest = sourceHex
        summaryReceipt.currentSourceDigest = sourceHex
        summaryReceipt.manifestDigest = manifestHex
        summaryReceipt.worker = nil
        summaryReceipt.currentWorker = worker

        let summaryResolvedMatch = runtime.resolvedEffectiveDescriptor(for: summaryReceipt) == descriptor
        #expect(summaryResolvedMatch == true)

        runtime.receive(summaryReceipt)
        let cachedAfterSummaryCurrentWorker = runtime.lastEffectiveDescriptor == descriptor
        #expect(cachedAfterSummaryCurrentWorker == true)

        var badFingerprintReceipt = summaryReceipt
        badFingerprintReceipt.descriptorFingerprint = String(repeating: "0", count: 64)
        let badFPIsNil = runtime.resolvedEffectiveDescriptor(for: badFingerprintReceipt) == nil
        #expect(badFPIsNil == true)

        var badDigestReceipt = summaryReceipt
        badDigestReceipt.currentSourceDigest = String(repeating: "9", count: 64)
        let badDigestIsNil = runtime.resolvedEffectiveDescriptor(for: badDigestReceipt) == nil
        #expect(badDigestIsNil == true)
    }

    @Test("TidewayConfigCoordinator.needsCoreSyncBeforeScriptEnable skips reload when running descriptor matches saved document")
    @MainActor
    func scriptEnableSkipsRedundantCoreSyncWhenMatching() async throws {
        let dir = try Self.makePrivateTempDir("script-sync-check")
        defer { try? FileManager.default.removeItem(at: dir) }

        let configBytes = try Self.makeConfigData()
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        let wsStartedClean = ws.failure == nil
        #expect(wsStartedClean == true)

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "script-sync-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let snap = try #require(ws.editor.snapshot)
        let token = snap.revision
        let runtimeRev = NativeRuntimeRevision(
            documentID: token.documentID,
            savedRevision: token.savedRevision,
            draftGeneration: token.draftGeneration,
            identityGeneration: token.identityGeneration,
            sourceDigest: token.draftSourceDigest.hex,
            sidecarDigest: token.sidecarDigest.hex,
            assetBaseDigest: token.assetBaseDigest.hex
        )
        let dirPin = NativeDirectoryPin(path: dir.path, device: 1, inode: 2)
        let manifestHex = String(repeating: "m", count: 64)
        let matchingDescriptor = NativeSnapshotDescriptor(
            revision: runtimeRev,
            byteCount: UInt64(snap.source.bytes.count),
            sourceDigest: snap.source.digest.hex,
            coreDigest: snap.source.digest.hex,
            coreManifestDigest: manifestHex,
            directory: dirPin
        )

        let needsWhenMatching = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: matchingDescriptor)
        let needsWhenNil = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: nil)
        #expect(needsWhenMatching == false)
        #expect(needsWhenNil == true)

        let staleDescriptor = NativeSnapshotDescriptor(
            revision: runtimeRev,
            byteCount: UInt64(snap.source.bytes.count),
            sourceDigest: String(repeating: "f", count: 64),
            coreDigest: snap.source.digest.hex,
            coreManifestDigest: manifestHex,
            directory: dirPin
        )
        let needsWhenStaleDigest = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: staleDescriptor)
        #expect(needsWhenStaleDigest == true)

        ws.editor.setWorkspaceDisplayName("unsaved-rename")
        let needsWhenDirty = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: matchingDescriptor)
        #expect(needsWhenDirty == true)

        await ws.cancelActiveWorkForClose()
    }

    @Test("NativeAppRuntime.recordTUNApplyResult handles currentWorker fallback and clears when tun receipt is nil")
    @MainActor
    func tunApplyResultCurrentWorkerAndMissingTUN() throws {
        let runtime = NativeAppRuntime()
        let planBase = try #require(NativeTUNPlan.inspect(try Self.makeConfigData()))
        let planProxyEdit = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(proxyServer: "203.0.113.99", proxyPort: 9443)
        ))
        let planMTUChanged = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(tunMTU: 1440)
        ))

        let sessionID = UUID()
        let snapshot1 = UUID()
        let worker1 = Self.makeWorkerReceipt(instanceID: UUID(), alive: true)
        let tunEffective = try Self.makeTUNResponse(stage: "effective")
        let cleanOwnedResponsibility = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )

        var currentWorkerOnlyReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        currentWorkerOnlyReceipt.snapshotID = snapshot1
        currentWorkerOnlyReceipt.currentSnapshotID = snapshot1
        currentWorkerOnlyReceipt.worker = nil
        currentWorkerOnlyReceipt.currentWorker = worker1
        currentWorkerOnlyReceipt.tun = tunEffective
        currentWorkerOnlyReceipt.coreResponsibility = cleanOwnedResponsibility

        runtime.receive(currentWorkerOnlyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: currentWorkerOnlyReceipt)

        let reuseProxy = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        let reuseMTU = runtime.canReuseActiveTUNConfirmation(for: planMTUChanged)
        #expect(reuseProxy == true)
        #expect(reuseMTU == false)

        var missingTUNReceipt = currentWorkerOnlyReceipt
        missingTUNReceipt.tun = nil
        runtime.recordTUNApplyResult(plan: planBase, receipt: missingTUNReceipt)
        let reuseWhenTUNNil = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseWhenTUNNil == false)
    }

    @Test("TidewayConfigCoordinator config edits save cleanly and flag hasPendingConfigChanges without reloading running core")
    @MainActor
    func configEditsSaveWithoutReloadAndFlagPendingChanges() async throws {
        let dir = try Self.makePrivateTempDir("tideway-pending-reload")
        defer { try? FileManager.default.removeItem(at: dir) }

        let configBytes = try Self.makeConfigData()
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        let startedClean = ws.failure == nil
        #expect(startedClean == true)

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "pending-reload-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let stoppedPending = ws.tideway.hasPendingConfigChanges
        #expect(stoppedPending == false)

        let snap = try #require(ws.editor.snapshot)
        let token = snap.revision
        let runtimeRev = NativeRuntimeRevision(
            documentID: token.documentID,
            savedRevision: token.savedRevision,
            draftGeneration: token.draftGeneration,
            identityGeneration: token.identityGeneration,
            sourceDigest: token.draftSourceDigest.hex,
            sidecarDigest: token.sidecarDigest.hex,
            assetBaseDigest: token.assetBaseDigest.hex
        )
        let matchingDescriptor = NativeSnapshotDescriptor(
            revision: runtimeRev,
            byteCount: UInt64(snap.source.bytes.count),
            sourceDigest: snap.source.digest.hex,
            coreDigest: snap.source.digest.hex,
            coreManifestDigest: String(repeating: "m", count: 64),
            directory: NativeDirectoryPin(path: dir.path, device: 1, inode: 2)
        )
        let snapshotID = UUID()
        let worker = Self.makeWorkerReceipt(instanceID: UUID(), alive: true)
        let cleanOwnedResponsibility = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )
        let inspectedBase = try NativeTUNPlan.inspect(configBytes)
        let planBase = try #require(inspectedBase)
        var applyReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        applyReceipt.descriptor = matchingDescriptor
        applyReceipt.snapshotID = snapshotID
        applyReceipt.currentSnapshotID = snapshotID
        applyReceipt.worker = worker
        applyReceipt.currentWorker = worker
        applyReceipt.tun = try Self.makeTUNResponse(stage: "effective")
        applyReceipt.coreResponsibility = cleanOwnedResponsibility

        ws.runtime.receive(applyReceipt)
        ws.runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)

        let isRunningBeforeEdit = ws.tideway.isEngineRunning
        let pendingBeforeEdit = ws.tideway.hasPendingConfigChanges
        let syncNeededBeforeEdit = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: matchingDescriptor)
        #expect(isRunningBeforeEdit == true)
        #expect(pendingBeforeEdit == false)
        #expect(syncNeededBeforeEdit == false)

        var nodeDraft = TidewayProxyNodeDraft()
        nodeDraft.proto = .vmess
        nodeDraft.tag = "PendingHotReloadNode"
        nodeDraft.server = "203.0.113.77"
        nodeDraft.serverPort = 443
        nodeDraft.uuid = "11111111-2222-3333-4444-555555555555"
        await ws.tideway.saveProxyNode(nodeDraft, addToDefaultGroup: false)

        let bannerAfterSave = ws.tideway.bannerMessage
        let hasUnsavedAfterNodeEdit = ws.hasUnsavedState
        let nodeProjected = ws.tideway.projection.nodes.contains(where: { $0.tag == "PendingHotReloadNode" })
        let stillRunningAfterNodeEdit = ws.tideway.isEngineRunning
        let pendingAfterNodeEdit = ws.tideway.hasPendingConfigChanges
        let syncNeededAfterNodeEdit = ws.tideway.needsCoreSyncBeforeScriptEnable(runningDescriptor: matchingDescriptor)
        let editedBytes = try #require(ws.editor.snapshot?.source.bytes)
        let inspectedEdited = try NativeTUNPlan.inspect(editedBytes)
        let editedPlan = try #require(inspectedEdited)
        let tunConsentStillReusable = ws.runtime.canReuseActiveTUNConfirmation(for: editedPlan)

        #expect(bannerAfterSave == nil)
        #expect(hasUnsavedAfterNodeEdit == false)
        #expect(nodeProjected == true)
        #expect(stillRunningAfterNodeEdit == true)
        #expect(pendingAfterNodeEdit == true)
        #expect(syncNeededAfterNodeEdit == true)
        #expect(tunConsentStillReusable == true)

        await ws.tideway.saveInboundSettings(mixedPort: 7895, allowLAN: false)
        let updatedPort = ws.tideway.projection.networkDNS.mixedPort
        let pendingAfterInboundEdit = ws.tideway.hasPendingConfigChanges
        let unsavedAfterInboundEdit = ws.hasUnsavedState
        #expect(updatedPort == 7895)
        #expect(pendingAfterInboundEdit == true)
        #expect(unsavedAfterInboundEdit == false)

        await ws.cancelActiveWorkForClose()
    }

    @Test("NativeAppWorkspace gracefully ignores legacy native-version-selection-v1.json on startup")
    @MainActor
    func versionSelectionLegacyFilesGracefullyIgnored() async throws {
        let dir = try Self.makePrivateTempDir("version-selection-legacy-ignore")
        defer { try? FileManager.default.removeItem(at: dir) }

        let selectionURL = dir.appendingPathComponent("native-version-selection-v1.json")

        for payload in [
            #"{"digest":"\#(String(repeating: "0", count: 64))","format":1,"selectedID":"sing-box-1.14.2+xiliu.local.1"}"#,
            #"{"basisID":"\#(UUID().uuidString)","digest":"\#(String(repeating: "2", count: 64))","format":1,"selectedID":"sing-box-1.14.2+xiliu.local.1"}"#,
            #"{"format":99,"selectedID":"unknown-1.0"}"#,
            #"{"corrupt":"#
        ] {
            try Data(payload.utf8).write(to: selectionURL, options: .atomic)
            let ws = NativeAppWorkspace(dataRoot: dir)
            await ws.start()
            let failure = ws.failure
            let hasDoc = ws.activeDocument != nil
            let hasSnapshot = ws.editor.snapshot != nil
            let schemaSHA = try NativeProductEnvironment.verifiedSchemaSHA256()
            #expect(failure == nil)
            #expect(hasDoc == true)
            #expect(hasSnapshot == true)
            #expect(schemaSHA == NativeEditorController.fixedSchemaSHA256)
            await ws.cancelActiveWorkForClose()
        }
    }

    @Test("NativeAppRuntime preserves TUN confirmation across active/observed/verified helper receipts and invalidates on degradation")
    @MainActor
    func tunConfirmationPreservedAcrossHealthyHelperMaintenanceStages() async throws {
        let runtime = NativeAppRuntime()
        let planBase = try #require(NativeTUNPlan.inspect(try Self.makeConfigData()))
        let planProxyEdit = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(proxyServer: "203.0.113.88", proxyPort: 9443)
        ))

        let sessionID = UUID()
        let snapshot1 = UUID()
        let snapshot2 = UUID()
        let workerID = UUID()
        let worker = Self.makeWorkerReceipt(instanceID: workerID, alive: true)
        let cleanOwned = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )

        var applyReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        applyReceipt.snapshotID = snapshot1
        applyReceipt.currentSnapshotID = snapshot1
        applyReceipt.worker = worker
        applyReceipt.currentWorker = worker
        applyReceipt.tun = try Self.makeTUNResponse(stage: "effective", journalPhase: "active")
        applyReceipt.coreResponsibility = cleanOwned

        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        let initialReuse = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(initialReuse == true)

        // Healthy helper responses produced by heartbeat / diagnostics / listener observation / reload upload
        // must NOT wipe active TUN consent during subsequent check/query receipts.
        for healthyStage in ["active", "observed", "verified", "uploading", "effective"] {
            var intermediate = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "checked")
            intermediate.snapshotID = snapshot2
            intermediate.currentSnapshotID = snapshot1
            intermediate.currentWorker = worker
            intermediate.tun = try Self.makeTUNResponse(stage: healthyStage, joined: false, journalPhase: "active")
            intermediate.coreResponsibility = cleanOwned
            runtime.receive(intermediate)

            let stillReusable = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
            #expect(stillReusable == true, "stage '\(healthyStage)' must preserve active TUN confirmation")
        }

        // Degraded journalPhase (e.g. "restored") must invalidate consent even if stage looks active.
        var restoredPhase = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "checked")
        restoredPhase.currentSnapshotID = snapshot1
        restoredPhase.currentWorker = worker
        restoredPhase.tun = try Self.makeTUNResponse(stage: "active", joined: false, journalPhase: "restored")
        restoredPhase.coreResponsibility = cleanOwned
        runtime.receive(restoredPhase)
        let reuseAfterRestoredPhase = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterRestoredPhase == false)

        // Re-arm and verify helper error code invalidates consent.
        runtime.receive(applyReceipt)
        runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
        let erroredTUN = try Self.makeTUNResponse(
            stage: "observed",
            joined: false,
            journalPhase: "active",
            code: "tunOwnershipUnavailable"
        )
        var errorReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "checked")
        errorReceipt.currentSnapshotID = snapshot1
        errorReceipt.currentWorker = worker
        errorReceipt.tun = erroredTUN
        errorReceipt.coreResponsibility = cleanOwned
        runtime.receive(errorReceipt)
        let reuseAfterHelperError = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reuseAfterHelperError == false)
    }

    @Test("NativeAppLogbook sourceTraceCursor and acceptSourceTrace avoid O(N*M) full replays, respect gaps, and fail closed on tamper")
    @MainActor
    func logbookSourceTraceCursorPerformanceAndIntegrity() async throws {
        let tempRoot = try Self.makePrivateTempDir("logbook-trace-cursor")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceDir = tempRoot.appendingPathComponent("source-trace", isDirectory: true)
        let appRoot = tempRoot.appendingPathComponent("app-root", isDirectory: true)
        try FileManager.default.createDirectory(at: appRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let sourceSessionID = UUID()
        let traceStore = try NativeDurableLogbook(directory: sourceDir, mode: .createNew)
        let traceCount = 120
        for index in 1...traceCount {
            let correlationID = UUID()
            let payload = NativeAutomationTracePayload(
                kind: .runOutcome,
                originalEventID: correlationID,
                scriptID: UUID(),
                trigger: .profileReloaded,
                origin: .osProducer,
                outcome: .completed
            )
            let traceIdentity = try NativeAutomationTraceCodec.identity(sourceSessionID: sourceSessionID, payload: payload)
            let eventID = try NativeAutomationTraceCodec.eventID(traceIdentity)
            var draft = NativeLogbookDraft(
                eventID: eventID,
                time: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)),
                source: .script,
                action: .scriptFinished,
                severity: .info,
                outcome: .unknown,
                context: .init(
                    correlationID: correlationID,
                    sessionID: sourceSessionID,
                    instanceID: eventID,
                    observation: .scriptReceipt
                )
            )
            draft.automationTrace = payload
            let receipt = traceStore.enqueue(draft)
            #expect(receipt.queued == true)
        }
        _ = await traceStore.flush()
        var queryFilter = NativeLogbookFilter()
        queryFilter.maximumResults = 4096
        let sourceRecords = try traceStore.query(queryFilter).records
        _ = await traceStore.close()
        let sourceRecordCount = sourceRecords.count
        #expect(sourceRecordCount == traceCount)

        let logbook = NativeAppLogbook(root: appRoot)
        await logbook.start()
        let startFail = logbook.failure
        #expect(startFail == nil)

        // Seed additional non-trace records in bounded batches to create realistic logbook size.
        for batchStart in stride(from: 0, to: 200, by: 40) {
            for i in batchStart..<(batchStart + 40) {
                logbook.legacy("background-event-\(i)")
            }
            let flushed = await logbook.flushAndJoin()
            #expect(flushed == true)
        }

        // Accept first 100 contiguous records (in batches of 25, matching real trace paging).
        let firstBatch = Array(sourceRecords.prefix(100))
        for start in stride(from: 0, to: firstBatch.count, by: 25) {
            let slice = Array(firstBatch[start..<min(start + 25, firstBatch.count)])
            let accepted = await logbook.acceptSourceTrace(slice)
            #expect(accepted == true)
        }

        // Duplicate re-submission must remain idempotent and succeed cleanly.
        let acceptedDup = await logbook.acceptSourceTrace(Array(firstBatch.prefix(10)))
        #expect(acceptedDup == true)

        // Insert record 102 (sequence 102) without 101 -> cursor must stop at 100.
        let acceptedGap = await logbook.acceptSourceTrace([sourceRecords[101]])
        #expect(acceptedGap == true)

        let cursorBeforeGapFill = try await logbook.sourceTraceCursor(session: sourceSessionID)
        #expect(cursorBeforeGapFill == 100)

        // Fill gap (101) and remaining (103..120), then verify reopen + sourceTraceCursor speed.
        let remaining = [sourceRecords[100]] + Array(sourceRecords.dropFirst(102))
        let acceptedRest = await logbook.acceptSourceTrace(remaining)
        #expect(acceptedRest == true)
        let closedFirst = await logbook.closeAndJoin()
        #expect(closedFirst == true)

        let reopened = NativeAppLogbook(root: appRoot)
        await reopened.start()
        let reopenFail = reopened.failure
        #expect(reopenFail == nil)

        let cursorStart = ContinuousClock.now
        let cursorAfterReopen = try await reopened.sourceTraceCursor(session: sourceSessionID)
        let cursorElapsed = ContinuousClock.now - cursorStart
        #expect(cursorAfterReopen == UInt64(traceCount))
        #expect(cursorElapsed < .seconds(5), "sourceTraceCursor took \(cursorElapsed), expected O(1) index lookup")

        // External tamper on a logbook segment must still be caught fail-closed by committedEvidenceMap.
        let logbookDir = appRoot.appendingPathComponent("native-logbook-v1", isDirectory: true)
        let segmentURL = logbookDir.appendingPathComponent("segment-v1-0000000000000001.jsonl")
        let handle = try FileHandle(forUpdating: segmentURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("tampered\n".utf8))
        try handle.close()

        var tamperCaught = false
        do {
            _ = try await reopened.sourceTraceCursor(session: sourceSessionID)
        } catch {
            tamperCaught = true
        }
        #expect(tamperCaught == true)
        _ = await reopened.closeAndJoin()
    }

    @Test("NativeAppRuntime.recordTUNApplyResult preserves confirmation when helper maintenance updated stage to active/observed")
    @MainActor
    func recordTUNApplyResultAcceptsHealthyMaintenanceStages() throws {
        let runtime = NativeAppRuntime()
        let planBase = try #require(NativeTUNPlan.inspect(try Self.makeConfigData()))
        let planProxyEdit = try #require(NativeTUNPlan.inspect(
            try Self.makeConfigData(proxyServer: "203.0.113.99", proxyPort: 8443)
        ))

        let sessionID = UUID()
        let snapshot1 = UUID()
        let worker = Self.makeWorkerReceipt(instanceID: UUID(), alive: true)
        let cleanOwned = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )

        for healthyStage in ["effective", "active", "observed", "verified"] {
            var applyReceipt = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
            applyReceipt.snapshotID = snapshot1
            applyReceipt.currentSnapshotID = snapshot1
            applyReceipt.worker = worker
            applyReceipt.currentWorker = worker
            applyReceipt.tun = try Self.makeTUNResponse(stage: healthyStage, joined: false, journalPhase: "active")
            applyReceipt.coreResponsibility = cleanOwned

            runtime.receive(applyReceipt)
            runtime.recordTUNApplyResult(plan: planBase, receipt: applyReceipt)
            let reusable = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
            #expect(reusable == true, "recordTUNApplyResult must preserve consent for healthy stage '\(healthyStage)'")
        }

        // Degraded journalPhase must clear confirmation even if stage is "active".
        var degradedApply = NativeRuntimeReceipt(sessionID: sessionID, operationID: UUID(), stage: "effective")
        degradedApply.snapshotID = snapshot1
        degradedApply.currentSnapshotID = snapshot1
        degradedApply.worker = worker
        degradedApply.currentWorker = worker
        degradedApply.tun = try Self.makeTUNResponse(stage: "active", joined: false, journalPhase: "restored")
        degradedApply.coreResponsibility = cleanOwned
        runtime.receive(degradedApply)
        runtime.recordTUNApplyResult(plan: planBase, receipt: degradedApply)
        let reusableAfterDegraded = runtime.canReuseActiveTUNConfirmation(for: planProxyEdit)
        #expect(reusableAfterDegraded == false)
    }

    @Test("NativeAppRuntime.cancel aborts blocked pre-send apply preparation immediately")
    @MainActor
    func runtimePreSendCancellationAbortsPromptly() async throws {
        let runtime = NativeAppRuntime()
        let preparation = NativeCancellation()
        let start = ContinuousClock.now

        let preSend = Task { @MainActor () -> String? in
            do {
                _ = try await runtime.runCancellablePreSend(cancellation: preparation) {
                    try await Task.sleep(for: .seconds(30))
                    return "should-not-complete"
                }
                return nil
            } catch let err as NativeRuntimeFailure {
                return err.code
            } catch {
                return String(describing: error)
            }
        }

        try await Task.sleep(for: .milliseconds(40))
        preparation.cancel()
        await runtime.cancel()

        let code = await preSend.value
        let elapsed = ContinuousClock.now - start
        #expect(code == "cancelled")
        #expect(elapsed < .seconds(2))
    }

    @Test("NativeDurableLogbook tracks duplicate eventIDs, supports initialQuery + afterSequence tail fast-path, and detects earlier-segment tamper")
    func logbookDuplicateEventIDAndTailQueryAndTamper() async throws {
        let tempRoot = try Self.makePrivateTempDir("logbook-tail-dup")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storeDir = tempRoot.appendingPathComponent("journal", isDirectory: true)
        var limits = NativeLogbookLimits()
        limits.maximumSegmentBytes = 12_288 // Force multiple segments quickly
        let store = try NativeDurableLogbook(directory: storeDir, mode: .createNew, limits: limits)

        let dupEventID = UUID()
        let uniqueEventID = UUID()
        let evidenceSHA = String(repeating: "a", count: 64)
        for i in 0..<25 {
            let eid: UUID
            if i == 3 || i == 18 {
                eid = dupEventID
            } else if i == 10 {
                eid = uniqueEventID
            } else {
                eid = UUID()
            }
            let draft = NativeLogbookDraft(
                eventID: eid,
                source: .core,
                action: .legacyEvent,
                context: .init(
                    correlationID: UUID(),
                    observation: .legacyProductEvent,
                    evidenceID: eid,
                    evidenceSHA256: evidenceSHA
                )
            )
            let receipt = store.enqueue(draft)
            #expect(receipt.queued == true)
        }
        _ = await store.flush()
        let ownership = store.ownership
        _ = await store.close()

        let reopened = try NativeDurableLogbook(directory: storeDir, mode: .reopen(ownership), limits: limits)
        let initPage = try reopened.initialQuery()
        #expect(initPage.records.count == 25)
        #expect(initPage.matchingRecords == 25)

        let dupRef = try reopened.committedEvidence(for: dupEventID)
        let uniqueRef = try reopened.committedEvidence(for: uniqueEventID)
        #expect(dupRef?.count == 2)
        #expect(uniqueRef?.count == 1)

        // Tail fast-path: afterSequence >= lastSequence returns empty without full replay.
        var atTip = NativeLogbookFilter()
        atTip.afterSequence = 25
        let emptyTip = try reopened.query(atTip)
        #expect(emptyTip.records.isEmpty)
        #expect(emptyTip.matchingRecords == 0)

        // Tail fast-path: afterSequence in later segment returns exact tail records.
        var tailFilter = NativeLogbookFilter()
        tailFilter.afterSequence = 20
        let tailPage = try reopened.query(tailFilter)
        #expect(tailPage.records.map(\.sequence) == [21, 22, 23, 24, 25])

        // Tamper segment 1; querying afterSequence == 20 or 25 must still fail closed via verifyInventory!
        let seg1 = storeDir.appendingPathComponent("segment-v1-0000000000000001.jsonl")
        let handle = try FileHandle(forUpdating: seg1)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("tamper\n".utf8))
        try handle.close()

        var tailTamperCaught = false
        do {
            _ = try reopened.query(atTip)
        } catch {
            tailTamperCaught = true
        }
        #expect(tailTamperCaught == true)
        _ = await reopened.close()
    }

    @Test("NativeAppRuntime reuses checked PreparedSource across unchanged apply and invalidates on overlay/draft/observation/stop changes")
    @MainActor
    func runtimePreparedSourceReuseAndInvalidation() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "app-reload", label: "prepared-cache")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let configBytes = try Self.makeConfigData()
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "runtime-cache-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            distribution: "sing-box-1.14.2+xiliu.local.1",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "b", count: 64),
            coreVersion: "1.14.2",
            coreBuild: String(repeating: "c", count: 40)
        )
        try await ws.overlays.prepareRuntime(manifest: manifest)

        let snapID1 = UUID()
        let prepared1 = try ws.runtime.storeCheckedPreparedSourceForTesting(
            ws,
            snapshotID: snapID1,
            manifest: manifest,
            validateContext: false
        )
        #expect(ws.runtime.preparedSourceBuildCount == 1)

        // Unchanged state must hit cached PreparedSource without rebuilding descriptor
        let hit = try await ws.runtime.resolvePreparedSourceForApply(
            ws,
            snapshotID: snapID1,
            descriptor: prepared1.descriptor,
            sourceIdentity: prepared1.configuration.identity,
            manifest: manifest,
            validateContext: false,
            requireClientManifestMatch: false
        )
        #expect(ws.runtime.lastApplyReusedPreparedSource == true)
        #expect(ws.runtime.preparedSourceBuildCount == 1)
        #expect(hit.descriptor == prepared1.descriptor)
        #expect(hit.configuration.identity == prepared1.configuration.identity)

        // New outputObservations from core invalidates cache and forces rebuild on resolve
        var obsReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "checked")
        obsReceipt.outputObservations = [
            NativeCoreOutputObservation(
                authorizationDigest: String(repeating: "d", count: 64),
                resolvedPath: dir.appendingPathComponent("out.log").path,
                fileIdentity: nil,
                operationID: UUID(),
                processID: getpid(),
                processInstanceID: UUID(),
                executableDigest: String(repeating: "e", count: 64),
                basis: "test observation"
            )
        ]
        ws.runtime.receive(obsReceipt)

        let missedAfterObs = try await ws.runtime.resolvePreparedSourceForApply(
            ws,
            snapshotID: snapID1,
            descriptor: prepared1.descriptor,
            sourceIdentity: prepared1.configuration.identity,
            manifest: manifest,
            validateContext: false,
            requireClientManifestMatch: false
        )
        #expect(ws.runtime.lastApplyReusedPreparedSource == false)
        #expect(ws.runtime.preparedSourceBuildCount == 2)
        #expect(missedAfterObs.descriptor == prepared1.descriptor)

        // Re-store matching latest outputObservations, then test unsaved draft edit fails closed
        let snapID2 = UUID()
        let prepared2 = try ws.runtime.storeCheckedPreparedSourceForTesting(
            ws,
            snapshotID: snapID2,
            manifest: manifest,
            validateContext: false
        )
        let buildsAfterSecondStore = ws.runtime.preparedSourceBuildCount
        #expect(buildsAfterSecondStore == 3)

        // Unsaved draft edit must fail closed with checkRequired even if cache exists
        ws.editor.setWorkspaceDisplayName("unsaved-edit")
        var checkRequiredThrown = false
        do {
            _ = try await ws.runtime.resolvePreparedSourceForApply(
                ws,
                snapshotID: snapID2,
                descriptor: prepared2.descriptor,
                sourceIdentity: prepared2.configuration.identity,
                manifest: manifest,
                validateContext: false,
                requireClientManifestMatch: false
            )
        } catch let failure as NativeRuntimeFailure {
            checkRequiredThrown = failure.code == "checkRequired"
        }
        #expect(checkRequiredThrown == true)
        #expect(ws.runtime.preparedSourceBuildCount == buildsAfterSecondStore)

        // Save updated state and verify overlay invalidation clears checked state + cache
        try await ws.save()
        let snapID3 = UUID()
        _ = try ws.runtime.storeCheckedPreparedSourceForTesting(
            ws,
            snapshotID: snapID3,
            manifest: manifest,
            validateContext: false
        )
        ws.runtime.invalidateOverlayCheck()
        #expect(ws.runtime.checkedDescriptor == nil)
        #expect(ws.runtime.hasCurrentCheck(ws) == false)

        await ws.cancelActiveWorkForClose()
    }

    // MARK: - M1.1 (F7) In-Process Runtime, Schema SHA & TUN Rollback Regression Tests

    private final class InProcessRuntimeSpy: @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [String] = []
        private var _scriptCommands: [String] = []

        func record(_ request: NativeControl) {
            lock.withLock {
                _commands.append(request.command)
                if request.command == "scripts", let scriptCmd = request.script?.command {
                    _scriptCommands.append(scriptCmd)
                }
            }
        }

        func reset() {
            lock.withLock {
                _commands.removeAll()
                _scriptCommands.removeAll()
            }
        }

        var commands: [String] { lock.withLock { _commands } }
        var scriptCommands: [String] { lock.withLock { _scriptCommands } }
    }

    private static func availableLoopbackPort() throws -> UInt16 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(fd, sa, &len)
            }
        }
        guard nameRes == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return UInt16(bigEndian: bound.sin_port)
    }

    private static func bindBlockingLoopbackPort(_ port: UInt16) throws -> Int32 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindOK = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOK == 0, Darwin.listen(fd, 4) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        return fd
    }

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    private static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }

    private static func builtScriptWorkerURL() throws -> URL {
        var candidates: [URL] = []
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--test-bundle-path"), idx + 1 < args.count {
            var cursor = URL(fileURLWithPath: args[idx + 1]).resolvingSymlinksInPath()
            for _ in 0..<5 {
                cursor = cursor.deletingLastPathComponent()
                candidates.append(cursor.appendingPathComponent("ScriptWorker"))
            }
        }
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("ScriptWorker"))
        }
        if let arg0 = args.first, !arg0.isEmpty {
            var cursor = URL(fileURLWithPath: arg0).resolvingSymlinksInPath()
            for _ in 0..<6 {
                cursor = cursor.deletingLastPathComponent()
                candidates.append(cursor.appendingPathComponent("ScriptWorker"))
            }
        }
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/spm-overhaul/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/spm-overhaul/out/Products/Debug/ScriptWorker"))
        candidates.append(repoRootURL.appendingPathComponent(".build/debug/ScriptWorker"))
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw XiliuError.unavailable("ScriptWorker built binary not found")
    }

    private static func makeInProcessOwnerClient(
        in dir: URL,
        spy: InProcessRuntimeSpy,
        tunTestingHooks: TUNOrchestratorClient.TestingHooks? = nil,
        onControlReply: (@Sendable (NativeControl, NativeRuntimeReceipt) async -> Void)? = nil,
        controlInterceptor: (@Sendable (NativeControl, @escaping @Sendable (NativeControl) async -> NativeRuntimeReceipt) async throws -> NativeRuntimeReceipt)? = nil
    ) throws -> (
        owner: NativeRuntimeOwner,
        manifest: NativeRuntimeManifest,
        makeClient: @MainActor () -> NativeRuntimeClient
    ) {
        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try copyExecutable(repoRootURL.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"), to: bundledWorker)
        let bundledCore = resources.appendingPathComponent("native-sing-box")
        try copyExecutable(repoRootURL.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box"), to: bundledCore)

        let scriptWorkerBuilt = try builtScriptWorkerURL()
        let (_, scriptBinary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: scriptWorkerBuilt,
            entitlements: repoRootURL.appendingPathComponent("Packaging/ScriptWorker.entitlements"),
            into: resources
        )
        let scriptPin = try NativeCodePin.inspect(scriptBinary)
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(bundledCore)
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test",
            scriptWorkerSHA256: scriptPin.sha256
        )
        let owner = NativeRuntimeOwner(manifest: manifest, corePin: corePin, compositionContents: contents, tunTestingHooks: tunTestingHooks)
        let clientPin = NativeCodePin(binary: bundledCore, sha256: corePin.sha256, cdhash: corePin.cdhash, requirement: "test-peer")
        let agentPin = NativeCodePin(binary: bundledWorker, sha256: workerSHA, cdhash: corePin.cdhash, requirement: "test-service")
        let makeClient: @MainActor () -> NativeRuntimeClient = {
            let identity = NativeConnectionIdentity(
                id: UUID(),
                peerPID: getpid(),
                effectiveUID: geteuid(),
                peerRequirement: "test-peer",
                serviceRequirement: "test-service"
            )
            return NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: contents,
                clientPin: clientPin,
                agentPin: agentPin,
                transport: .init(
                    control: { request in
                        spy.record(request)
                        let forward: @Sendable (NativeControl) async -> NativeRuntimeReceipt = { forwarded in
                            await owner.control(forwarded, identity: identity)
                        }
                        let receipt: NativeRuntimeReceipt
                        if let controlInterceptor {
                            receipt = try await controlInterceptor(request, forward)
                        } else {
                            receipt = await forward(request)
                        }
                        if let onControlReply {
                            await onControlReply(request, receipt)
                        }
                        return receipt
                    },
                    pushRaw: { bytes in
                        await owner.push(bytes, identity: identity)
                    }
                )
            )
        }
        return (owner, manifest, makeClient)
    }

    private static func makeMixedSingBoxConfig(port: UInt16, apiPort: UInt16? = nil) throws -> Data {
        var obj: [String: Any] = [
            "log": ["level": "warn"],
            "inbounds": [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": Int(port)
            ]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ]
        if let apiPort {
            obj["services"] = [[
                "type": "api",
                "tag": "xiliu-api",
                "listen": "127.0.0.1",
                "listen_port": Int(apiPort)
            ]]
        }
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }

    private static func makePrivateCacheDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "app-reload", label: label)
    }

    @Test("M1.1 Test 5: 0-script NativeAppRuntime.apply skips prepareScriptsLifecycle XPC and reaches effective")
    @MainActor
    func zeroScriptAppRuntimeApplySkipsPrepareScriptsLifecycle() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test5-0script-skip")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(in: ownerDir, spy: spy)
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let port = try Self.availableLoopbackPort()
        let configBytes = try Self.makeMixedSingBoxConfig(port: port)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "test5-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        try await ws.save()

        await ws.runtime.check(ws)
        let checkFailure = ws.runtime.failure
        let hasCheck = ws.runtime.hasCurrentCheck(ws)
        #expect(checkFailure == nil)
        #expect(hasCheck == true)

        spy.reset()
        await ws.runtime.apply(ws)
        let applyFailure = ws.runtime.failure
        let applyStage = ws.runtime.receipt?.stage
        let applySuccess = ws.runtime.receipt?.successful
        let commands = spy.commands
        let scriptCommands = spy.scriptCommands
        #expect(applyFailure == nil)
        #expect(applyStage == "effective")
        #expect(applySuccess == true)
        #expect(commands.contains("apply") == true)
        #expect(scriptCommands.isEmpty == true)

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 6: pre-send failure after prepareScriptsLifecycle triggers discardLifecycle without masking error")
    @MainActor
    func preSendFailureTriggersDiscardLifecycleWithoutMaskingError() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test6-presend-discard")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let port = try Self.availableLoopbackPort()
        let configBytes = try Self.makeMixedSingBoxConfig(port: port)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        let spy = InProcessRuntimeSpy()
        final class MutateGate: @unchecked Sendable {
            var armed = true
        }
        let gate = MutateGate()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(in: ownerDir, spy: spy) { req, receipt in
            if req.command == "scripts",
               req.script?.command == "commitLifecycle",
               receipt.successful,
               gate.armed {
                gate.armed = false
                await MainActor.run {
                    ws.editor.setWorkspaceDisplayName("mutated-after-commitLifecycle")
                }
            }
        }
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "test6-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t6.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t6".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t6-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.hasCurrentCheck(ws) == true)

        spy.reset()
        await ws.runtime.apply(ws)
        let applyErr = ws.runtime.failure
        let scriptCmds = spy.scriptCommands
        let pendingRefIsNil = ws.scripts.pendingLifecycleReference == nil
        #expect(applyErr?.contains("stale") == true)
        #expect(scriptCmds.contains("commitLifecycle") == true)
        #expect(scriptCmds.contains("discardLifecycle") == true)
        #expect(pendingRefIsNil == true)
        #expect(spy.commands.contains("apply") == false)

        try await ws.editor.discardDraft()
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        let recoveredFailure = ws.runtime.failure
        let recoveredStage = ws.runtime.receipt?.stage
        #expect(recoveredFailure == nil)
        #expect(recoveredStage == "effective")

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 7: NativeAppRuntime + NativeAppScripts rollback clears pendingLifecycleReference and allows immediate 2nd apply")
    @MainActor
    func appRuntimeScriptsRollbackAllowsImmediateSecondApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test7-app-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(in: ownerDir, spy: spy)
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let port1 = try Self.availableLoopbackPort()
        let port2 = try Self.availableLoopbackPort()
        let apiPort = try Self.availableLoopbackPort()
        let config1 = try Self.makeMixedSingBoxConfig(port: port1, apiPort: apiPort)
        let config2 = try Self.makeMixedSingBoxConfig(port: port2, apiPort: apiPort)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try config1.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: config1,
            name: "test7-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t7.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t7".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t7-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")

        // Update mixedPort to port2, save, check passes, then block port2 to force restored rollback
        try await TidewayCSTModel.setInboundSettings(ws.editor, mixedPort: Int(port2), allowLAN: false)
        try await ws.save()
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)

        var blockerFD = try Self.bindBlockingLoopbackPort(port2)
        defer { if blockerFD >= 0 { Darwin.close(blockerFD) } }

        await ws.runtime.apply(ws)
        let stageAfterFail = ws.runtime.receipt?.stage
        let failureAfterFail = ws.runtime.failure
        let pendingCleared = ws.scripts.pendingLifecycleReference == nil
        #expect(stageAfterFail == "restored")
        #expect(failureAfterFail != nil)
        #expect(pendingCleared == true)

        // Unblock port2 and immediately check + apply (no stop needed)
        Darwin.close(blockerFD)
        blockerFD = -1

        _ = config2
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        let recoveredFailure = ws.runtime.failure
        let recoveredStage = ws.runtime.receipt?.stage
        #expect(recoveredFailure == nil)
        #expect(recoveredStage == "effective")

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 8: direct sing-box.schema.json SHA-256 check fails closed on contextUnavailable or validation pin mismatch")
    @MainActor
    func directSchemaSHA256VerificationAndFailClosedGuards() async throws {
        let verifiedSHA = try NativeProductEnvironment.verifiedSchemaSHA256()
        let fixedSHA = NativeEditorController.fixedSchemaSHA256
        #expect(verifiedSHA == fixedSHA)

        let dir = try Self.makePrivateCacheDir("m1-test8-schema-sha")
        defer { try? FileManager.default.removeItem(at: dir) }
        let configBytes = try Self.makeMixedSingBoxConfig(port: 17890)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "test8-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            distribution: "sing-box-1.14.2+xiliu.local.1",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "b", count: 64),
            coreVersion: "1.14.2",
            coreBuild: String(repeating: "c", count: 40)
        )
        try await ws.overlays.prepareRuntime(manifest: manifest)
        let snapID = UUID()
        let prepared = try ws.runtime.storeCheckedPreparedSourceForTesting(ws, snapshotID: snapID, manifest: manifest, validateContext: true)
        #expect(ws.runtime.checkedDescriptor != nil)

        // Mismatched validationContext pin fails closed in resolvePreparedSourceForApply & hasCurrentCheck
        try await ws.editor.prepareCallerSchemaForTesting(Data("{\"type\":\"object\"}".utf8))
        let preparedMismatchSHA = ws.editor.preparedValidationSchemaSHA256
        #expect(preparedMismatchSHA != nil)
        #expect(preparedMismatchSHA != fixedSHA)
        #expect(ws.runtime.hasCurrentCheck(ws) == false)
        var threwPinMismatch = false
        do {
            _ = try await ws.runtime.resolvePreparedSourceForApply(
                ws, snapshotID: snapID, descriptor: prepared.descriptor,
                sourceIdentity: prepared.configuration.identity, manifest: manifest,
                validateContext: true, requireClientManifestMatch: false
            )
        } catch let err as NativeRuntimeFailure {
            threwPinMismatch = (err.code == "checkRequired")
        }
        #expect(threwPinMismatch == true)

        await ws.cancelActiveWorkForClose()
    }

    @Test("M1.1 Test 9: TidewayConfigCoordinator.setEnhancedTUN rolls back atomically on invalid input, check failure, and apply failure")
    @MainActor
    func setEnhancedTUNAtomicRollbackOnInvalidInputCheckAndApplyFailure() async throws {
        let dir = try Self.makePrivateCacheDir("m1-test9-tun-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }
        let configBytes = try Self.makeMixedSingBoxConfig(port: 17891)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        final class MockPhase: @unchecked Sendable {
            var failCheck = true
            var failApply = false
            let workerID = UUID()
        }
        let phase = MockPhase()
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "a", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let corePin = NativeCodePin(
            binary: dir.appendingPathComponent("sing-box"),
            sha256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            requirement: "test-peer"
        )
        let agentPin = NativeCodePin(
            binary: dir.appendingPathComponent("agent"),
            sha256: String(repeating: "c", count: 64),
            cdhash: String(repeating: "d", count: 40),
            requirement: "test-service"
        )
        let snapshotID = UUID()
        let ws = NativeAppWorkspace(dataRoot: dir)
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: dir,
                clientPin: corePin,
                agentPin: agentPin,
                transport: .init(
                    control: { req in
                        var reply = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "rejected")
                        reply.manifestDigest = manifest.manifestDigest
                        reply.effectiveUID = geteuid()
                        reply.peerPID = getpid()
                        reply.peerRequirement = "test-peer"
                        reply.serviceRequirement = "test-service"
                        reply.childrenJoined = true
                        reply.coreResponsibility = NativeRuntimeCoreResponsibility(claim: nil, retainedChildren: [], checkingChildren: [], state: "owned")
                        switch req.command {
                        case "hello":
                            reply.stage = "authenticated"
                        case "beginUpload":
                            reply.stage = "uploading"
                        case "begin":
                            reply.stage = "receiving"
                        case "seal":
                            reply.stage = "sealed"
                            reply.snapshotID = snapshotID
                        case "release":
                            reply.stage = "released"
                            reply.snapshotID = req.snapshotID
                        case "check":
                            if phase.failCheck {
                                reply.stage = "checkFailed"
                                reply.code = "checkFailed"
                                reply.message = "simulated check failure"
                            } else {
                                reply.stage = "checked"
                                reply.snapshotID = req.snapshotID
                            }
                        case "apply":
                            let worker = Self.makeWorkerReceipt(instanceID: phase.workerID, alive: true)
                            reply.currentWorker = worker
                            reply.worker = worker
                            reply.currentSnapshotID = snapshotID
                            if phase.failApply {
                                reply.stage = "applyFailed"
                                reply.code = "applyFailed"
                                reply.message = "simulated apply failure"
                            } else {
                                reply.stage = "effective"
                                reply.snapshotID = req.snapshotID
                                reply.tun = try? Self.makeTUNResponse(stage: "effective")
                            }
                        default:
                            reply.stage = "idle"
                        }
                        return reply
                    },
                    pushRaw: { bytes in
                        let frame = try NativeChunkFrame.decode(bytes)
                        var ack = NativeRuntimeReceipt(sessionID: frame.sessionID, operationID: frame.operationID, stage: "chunk")
                        ack.receivedOffset = frame.offset + UInt64(frame.payload.count)
                        ack.window = 1
                        return ack
                    }
                )
            )
        }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "test9-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let preRev = ws.editor.dataSavedVersionID
        let preDigest = ws.editor.snapshot?.source.digest
        let preAddr = ws.tideway.projection.networkDNS.tunAddress
        let preEnabled = ws.tideway.projection.networkDNS.enhancedTUNEnabled

        // 1. Invalid CIDR fails immediately without leaving unsaved draft
        let okInvalid = await ws.tideway.setEnhancedTUN(true, address: "not-a-cidr", mtu: 9000)
        #expect(okInvalid == false)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.editor.dataSavedVersionID == preRev)
        #expect(ws.tideway.projection.networkDNS.tunAddress == preAddr)
        #expect(ws.tideway.projection.networkDNS.enhancedTUNEnabled == preEnabled)
        #expect(ws.tideway.bannerMessage != nil)

        // 2. Runtime check failure rolls back document to pre-edit content
        let okCheckFail = await ws.tideway.setEnhancedTUN(true, address: "198.18.0.1/15", mtu: 9000, applyToRunningCore: true)
        #expect(okCheckFail == false)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.editor.snapshot?.source.digest == preDigest)
        #expect(ws.tideway.projection.networkDNS.enhancedTUNEnabled == false)
        #expect(ws.tideway.projection.networkDNS.tunAddress == preAddr)

        // 3. Simulate running core, then fail apply -> syncAndReload rolls back document to pre-edit content
        phase.failCheck = false
        phase.failApply = true
        var runningReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        runningReceipt.currentWorker = Self.makeWorkerReceipt(instanceID: phase.workerID, alive: true)
        runningReceipt.coreResponsibility = NativeRuntimeCoreResponsibility(claim: nil, retainedChildren: [], checkingChildren: [], state: "owned")
        ws.runtime.receive(runningReceipt)
        #expect(ws.tideway.isEngineRunning == true)

        let okApplyFail = await ws.tideway.setEnhancedTUN(true, address: "198.18.0.1/15", mtu: 9000, applyToRunningCore: true)
        #expect(okApplyFail == false)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.editor.snapshot?.source.digest == preDigest)
        #expect(ws.tideway.projection.networkDNS.enhancedTUNEnabled == false)
        #expect(ws.tideway.projection.networkDNS.tunAddress == preAddr)

        // 4. Subsequent valid setEnhancedTUN with apply succeeding commits cleanly
        phase.failApply = false
        let okValid = await ws.tideway.setEnhancedTUN(true, address: "198.18.0.1/15", mtu: 9000, applyToRunningCore: true)
        #expect(okValid == true)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.tideway.projection.networkDNS.enhancedTUNEnabled == true)
        #expect(ws.tideway.projection.networkDNS.tunAddress == "198.18.0.1/15")
        #expect(ws.tideway.bannerMessage == nil)

        await ws.cancelActiveWorkForClose()
    }

    @Test("M1.1 Test 10 (App): pre-line-841 apply rejection while scriptOwner is active clears pendingLifecycleReference, preserves observedRuntimeEnabled, and allows 2nd apply")
    @MainActor
    func appPreLine841RejectionWhileScriptOwnerActiveAllowsImmediateSecondApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test10-app-preline841")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        final class StripGate: @unchecked Sendable {
            var armed = false
        }
        let gate = StripGate()
        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(
            in: ownerDir,
            spy: spy,
            controlInterceptor: { request, forward in
                if request.command == "apply", gate.armed {
                    gate.armed = false
                    var stripped = request
                    stripped.tunConfirmation = nil
                    return await forward(stripped)
                }
                return await forward(request)
            }
        )
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let port1 = try Self.availableLoopbackPort()
        let port2 = try Self.availableLoopbackPort()
        let apiPort = try Self.availableLoopbackPort()
        let config1 = try Self.makeMixedSingBoxConfig(port: port1, apiPort: apiPort)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try config1.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: config1,
            name: "test10-app-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t10.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t10".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t10-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        // Enable TUN and save, then strip tunConfirmation in transport so NativeRuntimeOwner rejects before line 841
        try await TidewayCSTModel.setEnhancedTUN(ws.editor, enabled: true, address: "198.18.0.1/15", mtu: 9000)
        try await ws.save()
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)

        gate.armed = true
        await ws.runtime.apply(ws)
        #expect(ws.runtime.receipt?.stage == "rejected")
        #expect(ws.runtime.failure != nil)
        #expect(ws.scripts.pendingLifecycleReference == nil)
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        // Disable TUN back to mixed on port2 and immediately apply without stopping core
        try await TidewayCSTModel.setEnhancedTUN(ws.editor, enabled: false)
        try await TidewayCSTModel.setInboundSettings(ws.editor, mixedPort: Int(port2), allowLAN: false)
        try await ws.save()
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 11 (PROBE_A): switching 1-script profile to 0-script profile + in-place reload retires old scriptOwner")
    @MainActor
    func profileSwitchOneScriptToZeroScriptInPlaceReloadRetiresScriptOwner() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test11-probe-a")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(in: ownerDir, spy: spy)
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let sharedPort = try Self.availableLoopbackPort()
        func makeProfileConfig(outboundTag: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "log": ["level": "warn"],
                "inbounds": [[
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": Int(sharedPort)
                ]],
                "outbounds": [["type": "direct", "tag": outboundTag]],
                "route": ["find_process": true, "final": outboundTag]
            ], options: [.sortedKeys])
        }

        let p1URL = dir.appendingPathComponent("profile1.jsonc")
        let p2URL = dir.appendingPathComponent("profile2.jsonc")
        try makeProfileConfig(outboundTag: "DIRECT-1").write(to: p1URL, options: .atomic)
        try makeProfileConfig(outboundTag: "DIRECT-2").write(to: p2URL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        // Profile 1 with 1 active script -> effective
        try await ws.createAndActivateDocument(
            bytes: Data(contentsOf: p1URL),
            name: "probe-a-p1",
            origin: p1URL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t11.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t11".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t11-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        // Switch to Profile 2 (0 scripts, same inbound port -> eligible for inPlaceReload)
        try await ws.createAndActivateDocument(
            bytes: Data(contentsOf: p2URL),
            name: "probe-a-p2",
            origin: p2URL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        try await ws.save()
        #expect(ws.scripts.requiresLifecyclePreparation == true)

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        spy.reset()
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.runtime.receipt?.reloadMode == "inPlaceReload")
        #expect(ws.scripts.observedRuntimeEnabled.isEmpty)
        #expect(ws.scripts.requiresLifecyclePreparation == false)

        // Verify directly on NativeRuntimeOwner that Profile 1's scriptOwner was retired
        let queryClient = makeClient()
        var hello = NativeControl("hello", sessionID: queryClient.sessionID)
        hello.manifestDigest = queryClient.manifest.manifestDigest
        _ = try await queryClient.control(hello)
        var queryReq = NativeScriptRequest("query")
        queryReq.root = try NativeFiles.directory(dataRoot)
        var queryCtrl = NativeControl("scripts", sessionID: queryClient.sessionID)
        queryCtrl.script = queryReq
        let ownerQuery = try await queryClient.control(queryCtrl)
        #expect(ownerQuery.successful == true)
        #expect(ownerQuery.script?.activeSources.isEmpty == true)
        #expect((ownerQuery.script?.automation?.enabled ?? []).isEmpty == true)

        // Subsequent 0-script reload on Profile 2 now skips prepareScriptsLifecycle
        try await ws.createAndActivateDocument(
            bytes: try makeProfileConfig(outboundTag: "DIRECT-3"),
            name: "probe-a-p2-rev2",
            origin: p2URL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        try await ws.save()
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        spy.reset()
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.runtime.receipt?.reloadMode == "inPlaceReload")
        #expect(spy.scriptCommands.isEmpty == true)

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 12 (PROBE_B1): prepareLifecycle outcomeUnknown clears pendingLifecycleReference on lifecyclePreparationUnknown without script reply")
    @MainActor
    func prepareLifecycleOutcomeUnknownClearsPendingOnLifecyclePreparationUnknown() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test12-probe-b1")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        final class FailBeginGate: @unchecked Sendable {
            var armed = true
        }
        let gate = FailBeginGate()
        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(
            in: ownerDir,
            spy: spy,
            controlInterceptor: { request, forward in
                if request.command == "scripts",
                   request.script?.command == "prepareLifecycle",
                   gate.armed {
                    gate.armed = false
                    throw NativeRuntimeFailure("outcomeUnknown", "simulated lost prepareLifecycle reply")
                }
                return await forward(request)
            }
        )
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let port = try Self.availableLoopbackPort()
        let configBytes = try Self.makeMixedSingBoxConfig(port: port)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "probe-b1-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t12.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t12".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t12-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)

        spy.reset()
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure?.contains("outcomeUnknown") == true)
        #expect(spy.scriptCommands == ["prepareLifecycle", "discardLifecycle"])
        #expect(spy.commands.contains("apply") == false)
        #expect(ws.scripts.pendingLifecycleReference == nil)

        // Immediate 2nd apply must succeed without lifecyclePreparationRetained
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 13 (PROBE_C): post-control fresh() stale during prepareLifecycle triggers discardLifecycle and allows immediate 2nd check + apply")
    @MainActor
    func postControlFreshStaleDuringPrepareLifecycleTriggersDiscardAndAllowsImmediateSecondApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let dir = try Self.makePrivateCacheDir("m1-test13-probe-c")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
        let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        final class StaleAfterBeginGate: @unchecked Sendable {
            var armed = true
            var prepareAcceptedByOwner = false
            var discardAcceptedByOwner = false
            var rotateEpoch: (@Sendable () async -> Void)?
        }
        let gate = StaleAfterBeginGate()
        let spy = InProcessRuntimeSpy()
        let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(
            in: ownerDir,
            spy: spy,
            controlInterceptor: { request, forward in
                if request.command == "scripts",
                   request.script?.command == "prepareLifecycle",
                   gate.armed {
                    gate.armed = false
                    let reply = await forward(request)
                    gate.prepareAcceptedByOwner = reply.successful && reply.script?.complete == true
                    if let rotateEpoch = gate.rotateEpoch {
                        await rotateEpoch()
                    }
                    return reply
                }
                let reply = await forward(request)
                if request.command == "scripts",
                   request.script?.command == "discardLifecycle" {
                    gate.discardAcceptedByOwner = reply.successful && reply.script?.complete == true
                }
                return reply
            }
        )
        var terminated = false
        defer {
            if !terminated { Task { _ = await owner.terminate() } }
        }

        let port = try Self.availableLoopbackPort()
        let configBytes = try Self.makeMixedSingBoxConfig(port: port)
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        gate.rotateEpoch = { @MainActor in
            await ws.scripts.cancelAndJoin()
        }
        ws.runtime.testingClientProvider = { makeClient() }
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "probe-c-doc",
            origin: configURL.path,
            workDirectory: dataRoot,
            autoSaveScaffolding: false
        )
        let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/m1-t13.js", role: "nativeScriptSource", bytes: scriptBytes)
        var options = NativeScriptOptions()
        options.type = "event"
        options.eventName = "network-changed"
        options.timeout = 10
        let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-t13".utf8)))
        var record = NativeScriptRecord(id: UUID(), name: "m1-t13-script", origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        var scriptState = NativeScriptState()
        scriptState.records = [record]
        try ws.editor.installNativeScripts(
            scriptState,
            materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
            origins: [sourceRef]
        )
        try await ws.save()

        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)

        spy.reset()
        await ws.runtime.apply(ws)
        #expect(gate.prepareAcceptedByOwner == true)
        #expect(ws.runtime.failure?.contains("stale") == true)
        #expect(spy.scriptCommands == ["prepareLifecycle", "discardLifecycle"])
        #expect(spy.commands.contains("apply") == false)
        #expect(gate.discardAcceptedByOwner == true)
        #expect(ws.scripts.pendingLifecycleReference == nil)

        // Verify directly on NativeRuntimeOwner that lifecyclePreparation was released (non-readback script probe is not blocked by lifecycleBusy)
        let probeClient = makeClient()
        var hello = NativeControl("hello", sessionID: probeClient.sessionID)
        hello.manifestDigest = probeClient.manifest.manifestDigest
        _ = try await probeClient.control(hello)
        var probeReq = NativeScriptRequest("panels")
        probeReq.panelOpen = true
        probeReq.root = try NativeFiles.directory(dataRoot)
        var probeCtrl = NativeControl("scripts", sessionID: probeClient.sessionID)
        probeCtrl.script = probeReq
        let probeReply = try await probeClient.control(probeCtrl)
        #expect(probeReply.successful == true)
        #expect(probeReply.code != "lifecycleBusy")

        // Immediate 2nd check + apply must reach effective without lifecyclePreparationRetained
        await ws.runtime.check(ws)
        #expect(ws.runtime.failure == nil)
        await ws.runtime.apply(ws)
        #expect(ws.runtime.failure == nil)
        #expect(ws.runtime.receipt?.stage == "effective")
        #expect(ws.scripts.observedRuntimeEnabled == [record.id])

        _ = await ws.runtime.stop(shutdown: true)
        await ws.cancelActiveWorkForClose()
        _ = await owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("P0-4 App-level fault injection: startTUNWorker + reconcileStop timeout never causes lifecyclePreparationRetained and self-heals on retry (0-script and 1-script)")
    @MainActor
    func appLevelFaultInjectionZeroAndOneScriptSelfHealsWithoutLifecyclePreparationRetained() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        final class FaultController: @unchecked Sendable {
            private let lock = NSLock()
            var failLaunch = true
            var failReconcileStop = true
        }

        for includeScript in [false, true] {
            let dir = try Self.makePrivateCacheDir(includeScript ? "p04-app-1script" : "p04-app-0script")
            defer { try? FileManager.default.removeItem(at: dir) }

            let ownerDir = dir.appendingPathComponent("owner-bundle", isDirectory: true)
            let dataRoot = dir.appendingPathComponent("app-data", isDirectory: true)
            try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

            let fault = FaultController()
            let hooks = TUNOrchestratorClient.TestingHooks(
                uploadConfiguration: { bytes in
                    NativeWire.digest(bytes)
                },
                launchStart: { _, _, _ in
                    if fault.failLaunch {
                        throw NativeRuntimeFailure("tunOutcomeUnknown", "injected start timeout")
                    }
                    throw NativeRuntimeFailure("tunUnavailable", "not simulating real TUN start")
                },
                reconcileStatus: {
                    NativeTUNResponse(
                        id: UUID(),
                        session: UUID(),
                        instance: UUID(),
                        command: "status",
                        stage: "active",
                        joined: false
                    )
                },
                reconcileStop: { _ in
                    if fault.failReconcileStop {
                        throw NativeRuntimeFailure("tunOutcomeUnknown", "injected reconcileStop timeout")
                    }
                    var done = NativeTUNResponse(
                        id: UUID(),
                        session: UUID(),
                        instance: UUID(),
                        command: "stop",
                        stage: "restored",
                        journalPhase: "restored"
                    )
                    done.joined = true
                    return done
                }
            )

            let spy = InProcessRuntimeSpy()
            let (owner, _, makeClient) = try Self.makeInProcessOwnerClient(in: ownerDir, spy: spy, tunTestingHooks: hooks)
            var terminated = false
            defer {
                if !terminated { Task { _ = await owner.terminate() } }
            }

            let tunConfig = try JSONSerialization.data(withJSONObject: [
                "log": ["level": "warn"],
                "inbounds": [[
                    "type": "tun",
                    "tag": "tun-in",
                    "address": ["198.18.0.1/15"],
                    "mtu": 9000,
                    "auto_route": true
                ]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["find_process": true, "final": "DIRECT"]
            ], options: [.sortedKeys])
            let configURL = dir.appendingPathComponent("tun.jsonc")
            try tunConfig.write(to: configURL, options: .atomic)

            let ws = NativeAppWorkspace(dataRoot: dataRoot)
            ws.runtime.testingClientProvider = { makeClient() }
            await ws.start()

            try await ws.createAndActivateDocument(
                bytes: tunConfig,
                name: "p04-app-doc",
                origin: configURL.path,
                workDirectory: dataRoot,
                autoSaveScaffolding: false
            )
            if includeScript {
                let scriptBytes = Data(#"$done({ ok: true });"#.utf8)
                let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/p04-app.js", role: "nativeScriptSource", bytes: scriptBytes)
                var options = NativeScriptOptions()
                options.type = "event"
                options.eventName = "network-changed"
                options.timeout = 10
                let version = NativeScriptVersion(source: sourceRef, options: options, dependencyDigest: NativeWire.digest(Data("deps-p04".utf8)))
                var record = NativeScriptRecord(id: UUID(), name: "p04-app-script", origin: sourceRef.origin, version: version)
                record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
                var scriptState = NativeScriptState()
                scriptState.records = [record]
                try ws.editor.installNativeScripts(
                    scriptState,
                    materials: [NativeProvidedAsset(id: sourceRef.id, bytes: scriptBytes)],
                    origins: [sourceRef]
                )
            }
            try await ws.save()

            let suiteName = "xiliu.p04.app.test.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let coordinator = TidewayConfigCoordinator(workspace: ws, connectivityDefaults: defaults)
            defer { coordinator.watchdog.stopForTermination() }

            // Cycle 1: apply fails during startTUNWorker AND reconcileStop throws -> must settle to recoveryRequired (NOT restoring) and clear script lifecycle!
            let firstOK = await coordinator.syncAndReload(autoStartIfNeeded: true, applyToRunningCore: false)
            #expect(firstOK == false)
            #expect(ws.runtime.receipt?.stage == "recoveryRequired")
            #expect(ws.runtime.receipt?.stage != "restoring")
            #expect(ws.runtime.requiresCoreRecovery == true)
            #expect(ws.scripts.pendingLifecycleReference == nil)
            #expect(ws.scripts.hasRetainedLifecycleResponsibility == false)

            // Verify ws.runtime.check refuses while requiresCoreRecovery == true, AND even if a receipt has stage == "checked", !isRunning && coreResponsibility.claim != nil keeps requiresCoreRecovery == true!
            await ws.runtime.check(ws)
            #expect(ws.runtime.failure != nil)
            var syntheticChecked = try #require(ws.runtime.receipt)
            syntheticChecked.stage = "checked"
            #expect(ws.runtime.isRunning == false)
            #expect(syntheticChecked.coreResponsibility?.claim != nil)
            #expect(NativeAppRuntime.requiresCoreRecovery(syntheticChecked) == true)

            // Cycle 2: switch back to mixed config + clear fault -> syncAndReload runs reconcileRuntimeForRecoveryIfNeeded() BEFORE check, clears claim, and succeeds without lifecyclePreparationRetained!
            fault.failLaunch = false
            fault.failReconcileStop = false

            let mixedPort = try Self.availableLoopbackPort()
            try await TidewayCSTModel.setEnhancedTUN(ws.editor, enabled: false)
            try await TidewayCSTModel.setInboundSettings(ws.editor, mixedPort: Int(mixedPort), allowLAN: false)
            try await ws.save()

            spy.reset()
            let healed = await coordinator.syncAndReload(autoStartIfNeeded: true, applyToRunningCore: true)
            #expect(healed == true)
            #expect(ws.runtime.failure == nil)
            #expect(ws.runtime.receipt?.stage == "effective")
            #expect(ws.scripts.hasRetainedLifecycleResponsibility == false)
            #expect(spy.commands.first == "query" || spy.commands.contains("stop"))

            _ = await ws.runtime.stop(shutdown: true)
            await ws.cancelActiveWorkForClose()
            _ = await owner.terminate()
            terminated = true
            #expect(NativeCoreArbiter.shared.state == "idle")
        }
    }
}
