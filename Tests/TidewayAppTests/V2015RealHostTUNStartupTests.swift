import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("v20.15 Real Host TUN Startup & Stale Provenance Healing Tests", .serialized)
struct V2015RealHostTUNStartupTests {
    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    private final class MockFullTUNRuntimeHarness: @unchecked Sendable {
        private let lock = NSLock()
        let manifest: NativeRuntimeManifest
        let isolatedScratch: URL
        let singBoxBinary: URL

        private var receivingChunks: [UUID: Data] = [:]
        private var receivingDescriptors: [UUID: NativeSnapshotDescriptor] = [:]
        private var sealedMetadata: [UUID: NativeSnapshotDescriptor] = [:]
        private var sealedSnapshots: [UUID: (bytes: Data, descriptor: NativeSnapshotDescriptor)] = [:]
        private var checkedSnapshots: Set<UUID> = []

        private struct PendingBatch {
            let preparationID: UUID
            let header: NativeScriptLifecycleHeader
            var itemHeaders: [UUID: NativeScriptLifecycleItemHeader] = [:]
            var itemBuffers: [UUID: Data] = [:]
            var sealedSources: [UUID] = []
            var committed = false
        }

        private var pendingLifecycle: PendingBatch?
        private var activeSources: [UUID] = []
        private var lastApplyReceipt: NativeRuntimeReceipt?
        private(set) var checkInvocations = 0
        private(set) var applyInvocations = 0

        init(manifest: NativeRuntimeManifest, isolatedScratch: URL, singBoxBinary: URL) {
            self.manifest = manifest
            self.isolatedScratch = isolatedScratch
            self.singBoxBinary = singBoxBinary
        }

        private static func healthyTUNResponse(sessionID: UUID, stage: String = "active") -> NativeTUNResponse {
            let health = NativeTUNHealthReport(
                helperReachable: true,
                leaseActive: true,
                workerAlive: true,
                utunFDOwned: true,
                utunInterfaceUp: true,
                utunAddressMatched: true,
                routesIntact: true,
                dnsIntact: true,
                pfAnchorIntact: true,
                networkScopeChanged: false,
                otherVPNConflict: false,
                utunName: "utun99",
                detail: "mock healthy pure tun"
            )
            var resp = NativeTUNResponse(
                id: UUID(),
                session: sessionID,
                instance: UUID(),
                command: "status",
                stage: stage,
                journalPhase: "active"
            )
            resp.joined = false
            resp.health = health
            return resp
        }

        private func runRealSingBoxCheck(configBytes: Data) throws {
            guard FileManager.default.isExecutableFile(atPath: singBoxBinary.path) else { return }
            let checkDir = isolatedScratch.appendingPathComponent("singbox-check-\(UUID().uuidString.prefix(8))", isDirectory: true)
            let workDir = checkDir.appendingPathComponent("work", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { APFSCoWTestSupport.removeTreeForce(checkDir) }

            let cfgFile = checkDir.appendingPathComponent("effective.json")
            try configBytes.write(to: cfgFile, options: .atomic)

            let proc = Process()
            proc.executableURL = singBoxBinary
            proc.arguments = ["check", "-c", cfgFile.path, "-D", workDir.path]
            let errPipe = Pipe()
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                throw NativeRuntimeFailure("coreCheckFailed", errText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        func pushRaw(_ rawFrame: Data) throws -> NativeRuntimeReceipt {
            let frame = try NativeChunkFrame.decode(rawFrame)
            lock.lock()
            var buf = receivingChunks[frame.transferID] ?? Data()
            if UInt64(buf.count) == frame.offset {
                buf.append(frame.payload)
                receivingChunks[frame.transferID] = buf
            }
            let newOffset = UInt64(buf.count)
            lock.unlock()

            var ack = NativeRuntimeReceipt(sessionID: frame.sessionID, operationID: frame.operationID, stage: "chunk")
            ack.receivedOffset = newOffset
            ack.window = 1
            return ack
        }

        func control(_ req: NativeControl) throws -> NativeRuntimeReceipt {
            var reply = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "idle")
            reply.manifestDigest = manifest.manifestDigest
            reply.effectiveUID = geteuid()
            reply.peerPID = getpid()
            reply.peerRequirement = "test-peer"
            reply.serviceRequirement = "test-service"
            reply.childrenJoined = true
            reply.ownerEpoch = UUID(uuidString: "11111111-2222-3333-4444-555555555555")
            reply.coreResponsibility = NativeRuntimeCoreResponsibility(
                claim: nil,
                retainedChildren: [],
                checkingChildren: [],
                state: "owned"
            )

            switch req.command {
            case "hello":
                reply.stage = "authenticated"
                return reply

            case "beginUpload":
                reply.stage = "uploading"
                reply.window = 1
                return reply

            case "beginMetadata":
                if let tid = req.transferID {
                    lock.lock()
                    receivingChunks[tid] = Data()
                    lock.unlock()
                }
                reply.stage = "receivingMetadata"
                reply.window = 1
                return reply

            case "sealMetadata":
                if let tid = req.transferID {
                    lock.lock()
                    let bytes = receivingChunks.removeValue(forKey: tid) ?? Data()
                    if let decoded = try? NativeWire.decode(NativeSnapshotDescriptor.self, bytes) {
                        let metaID = UUID()
                        sealedMetadata[metaID] = decoded
                        reply.metadataID = metaID
                        reply.descriptorFingerprint = decoded.fingerprint
                    }
                    lock.unlock()
                }
                reply.stage = "metadataSealed"
                return reply

            case "begin":
                let key = req.transferID ?? req.operationID
                lock.lock()
                receivingChunks[key] = Data()
                if let desc = req.descriptor {
                    receivingDescriptors[key] = desc
                } else if let metaID = req.metadataID, let desc = sealedMetadata[metaID] {
                    receivingDescriptors[key] = desc
                }
                lock.unlock()
                reply.stage = "receiving"
                reply.window = 1
                return reply

            case "seal":
                let key = req.transferID ?? req.targetOperationID ?? req.operationID
                lock.lock()
                let bytes = receivingChunks.removeValue(forKey: key) ?? Data()
                let desc = req.descriptor ?? receivingDescriptors.removeValue(forKey: key)
                let snapID = UUID()
                if let desc {
                    sealedSnapshots[snapID] = (bytes, desc)
                }
                lock.unlock()
                reply.stage = "sealed"
                reply.snapshotID = snapID
                return reply

            case "cancel":
                reply.stage = "cancelledComplete"
                reply.cancellationAccepted = true
                reply.childrenJoined = true
                return reply

            case "release":
                if let id = req.snapshotID {
                    lock.lock()
                    sealedSnapshots.removeValue(forKey: id)
                    checkedSnapshots.remove(id)
                    lock.unlock()
                }
                reply.stage = "released"
                reply.snapshotID = req.snapshotID
                return reply

            case "check":
                guard let snapID = req.snapshotID else {
                    reply.stage = "checkFailed"
                    reply.code = "missingSnapshot"
                    reply.message = "missing snapshotID"
                    return reply
                }
                lock.lock()
                checkInvocations += 1
                let entry = sealedSnapshots[snapID]
                lock.unlock()
                guard let entry else {
                    reply.stage = "checkFailed"
                    reply.code = "unknownSnapshot"
                    reply.message = "snapshot not found"
                    return reply
                }
                do {
                    try runRealSingBoxCheck(configBytes: entry.bytes)
                } catch let err as NativeRuntimeFailure {
                    reply.stage = "checkFailed"
                    reply.code = err.code
                    reply.message = err.message
                    return reply
                }
                lock.lock()
                checkedSnapshots.insert(snapID)
                lock.unlock()
                reply.stage = "checked"
                reply.snapshotID = snapID
                return reply

            case "scripts":
                guard let scriptReq = req.script else {
                    reply.stage = "rejected"
                    reply.code = "missingScriptRequest"
                    return reply
                }
                var scriptReply = NativeScriptReply(id: scriptReq.id)
                scriptReply.complete = true
                lock.lock()
                defer { lock.unlock() }
                switch scriptReq.command {
                case "prepareLifecycle":
                    let header = try NativeWire.decode(NativeScriptLifecycleHeader.self, scriptReq.data ?? Data())
                    pendingLifecycle = PendingBatch(preparationID: scriptReq.id, header: header)
                case "lifecycleItemBegin":
                    let itemHeader = try NativeWire.decode(NativeScriptLifecycleItemHeader.self, scriptReq.data ?? Data())
                    pendingLifecycle?.itemHeaders[scriptReq.id] = itemHeader
                    pendingLifecycle?.itemBuffers[scriptReq.id] = Data()
                    scriptReply.nextOffset = 0
                case "lifecycleItemInput":
                    if let runID = scriptReq.runID, let chunk = scriptReq.data {
                        var existing = pendingLifecycle?.itemBuffers[runID] ?? Data()
                        existing.append(chunk)
                        pendingLifecycle?.itemBuffers[runID] = existing
                        scriptReply.nextOffset = existing.count
                    }
                case "lifecycleItemSeal":
                    if let runID = scriptReq.runID,
                       let itemHeader = pendingLifecycle?.itemHeaders[runID],
                       let buf = pendingLifecycle?.itemBuffers[runID] {
                        let choiceData = buf.prefix(itemHeader.item.choiceByteCount)
                        let choice = try NativeWire.decode(NativeScriptLifecycleChoice.self, Data(choiceData))
                        pendingLifecycle?.sealedSources.append(choice.definition.sourceID)
                    }
                case "commitLifecycle":
                    if var batch = pendingLifecycle, batch.preparationID == scriptReq.runID {
                        batch.committed = true
                        pendingLifecycle = batch
                        let proof = NativeScriptLifecycleReceipt(
                            header: batch.header,
                            preparation: batch.preparationID,
                            state: "prepared",
                            sources: batch.sealedSources
                        )
                        scriptReply.data = try NativeWire.canonical(proof)
                    }
                case "discardLifecycle":
                    pendingLifecycle = nil
                    scriptReply.joined = true
                case "query":
                    scriptReply.activeSources = activeSources
                    let autoJSON: [String: Any] = [
                        "persistence": "memory",
                        "checkpointSequence": 1,
                        "networkEpoch": 1,
                        "networkSource": "mock",
                        "sleeping": false,
                        "enabled": activeSources.map(\.uuidString),
                        "active": [],
                        "pending": [],
                        "outcomes": [],
                        "reasons": [:],
                        "phases": [],
                        "monitorRunning": true,
                        "ownedRunCount": 0,
                        "ownedProbeCount": 0
                    ]
                    let autoData = try JSONSerialization.data(withJSONObject: autoJSON)
                    scriptReply.automation = try JSONDecoder().decode(NativeScriptAutomationReceipt.self, from: autoData)
                default:
                    break
                }
                reply.stage = "scripts"
                reply.script = scriptReply
                return reply

            case "apply":
                guard let snapID = req.snapshotID else {
                    reply.stage = "applyFailed"
                    reply.code = "missingSnapshot"
                    return reply
                }
                lock.lock()
                applyInvocations += 1
                let entry = sealedSnapshots[snapID]
                let batch = pendingLifecycle
                pendingLifecycle = nil
                guard let entry, checkedSnapshots.contains(snapID) else {
                    lock.unlock()
                    reply.stage = "applyFailed"
                    reply.code = "notChecked"
                    return reply
                }
                let workerID = UUID()
                let worker = NativeProcessReceipt(
                    pid: getpid(),
                    instanceID: workerID,
                    executableSHA256: manifest.coreSHA256,
                    cdhash: String(repeating: "b", count: 40),
                    startedAt: 1_700_000_000,
                    bootID: "boot-test",
                    inputLength: UInt64(entry.bytes.count),
                    inputSHA256: entry.descriptor.coreDigest,
                    cwd: entry.descriptor.directory,
                    exitStatus: nil,
                    reaped: false,
                    alive: true,
                    ready: true
                )
                reply.stage = "effective"
                reply.snapshotID = snapID
                reply.currentSnapshotID = snapID
                reply.descriptor = entry.descriptor
                reply.descriptorFingerprint = entry.descriptor.fingerprint
                reply.descriptorRevision = entry.descriptor.revision
                reply.descriptorSourceDigest = entry.descriptor.sourceDigest
                reply.currentSourceDigest = entry.descriptor.coreDigest
                reply.worker = worker
                reply.currentWorker = worker
                reply.tun = Self.healthyTUNResponse(sessionID: req.sessionID, stage: "active")

                if let batch, batch.committed {
                    activeSources = batch.sealedSources
                    let scriptBinding = NativeScriptBinding(
                        snapshotID: snapID,
                        workerID: workerID,
                        revision: entry.descriptor.revision,
                        sourceDigest: entry.descriptor.coreDigest,
                        manifestDigest: manifest.manifestDigest
                    )
                    let proof = NativeScriptLifecycleReceipt(
                        header: batch.header,
                        preparation: batch.preparationID,
                        state: "dispatched",
                        binding: scriptBinding,
                        sources: batch.sealedSources
                    )
                    var scriptReply = NativeScriptReply(id: batch.preparationID)
                    scriptReply.complete = true
                    scriptReply.joined = true
                    scriptReply.activeSources = batch.sealedSources
                    scriptReply.data = try NativeWire.canonical(proof)
                    reply.script = scriptReply
                }
                lastApplyReceipt = reply
                lock.unlock()
                return reply

            case "query":
                lock.lock()
                let targetOp = req.targetOperationID
                let saved = lastApplyReceipt
                lock.unlock()
                if let targetOp, let saved, (saved.originalOperationID ?? saved.operationID) == targetOp {
                    return saved
                }
                if let saved {
                    var current = saved
                    current.sessionID = req.sessionID
                    current.operationID = req.operationID
                    return current
                }
                reply.stage = "idle"
                return reply

            case "tunStatus", "tunHealth", "tunRepair":
                reply.stage = "effective"
                reply.tun = Self.healthyTUNResponse(sessionID: req.sessionID, stage: "active")
                return reply

            case "stop", "shutdown":
                lock.lock()
                activeSources = []
                lastApplyReceipt = nil
                lock.unlock()
                reply.stage = req.command == "shutdown" ? "shutdown" : "stopped"
                reply.childrenJoined = true
                return reply

            default:
                reply.stage = "idle"
                return reply
            }
        }
    }

    @MainActor
    private static func attachHarness(
        to ws: NativeAppWorkspace,
        manifest: NativeRuntimeManifest,
        isolatedScratch: URL
    ) -> MockFullTUNRuntimeHarness {
        let singBoxURL = repoRootURL.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let harness = MockFullTUNRuntimeHarness(
            manifest: manifest,
            isolatedScratch: isolatedScratch,
            singBoxBinary: singBoxURL
        )
        let corePin = NativeCodePin(
            binary: isolatedScratch.appendingPathComponent("sing-box"),
            sha256: manifest.coreSHA256,
            cdhash: String(repeating: "b", count: 40),
            requirement: "test-peer"
        )
        let agentPin = NativeCodePin(
            binary: isolatedScratch.appendingPathComponent("agent"),
            sha256: manifest.workerSHA256 ?? String(repeating: "c", count: 64),
            cdhash: String(repeating: "d", count: 40),
            requirement: "test-service"
        )
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: isolatedScratch,
                clientPin: corePin,
                agentPin: agentPin,
                transport: .init(
                    control: { req in
                        try harness.control(req)
                    },
                    pushRaw: { raw in
                        try harness.pushRaw(raw)
                    }
                )
            )
        }
        return harness
    }

    private static func loadLiveOrBundledManifest() throws -> NativeRuntimeManifest {
        let installedManifestURL = URL(fileURLWithPath: "/Library/Application Support/TidewayLocal/versions/current/Tideway.app/Contents/Resources/NativeRuntime.json")
        if FileManager.default.fileExists(atPath: installedManifestURL.path),
           let data = try? Data(contentsOf: installedManifestURL),
           let decoded = try? NativeWire.decode(NativeRuntimeManifest.self, data),
           decoded.schemaSHA256 == NativeEditorController.fixedSchemaSHA256 {
            return decoded
        }
        return NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            distribution: "sing-box-1.14.2+tideway.local.1",
            coreOriginalSHA256: "1d99dd815486f4fc278a9115de3083695aa073c4dbada7a45631c8ff01c8258f",
            coreSHA256: "c9326d3355c395be16bb62f3af00637317e4a22349a54b62472d092784efbca9",
            workerOriginalSHA256: "c0f87b8967b39cb25c368f61848e3af7f5e4bd6c361e8686e714bd31ecd7cf2e",
            workerSHA256: "49f0c63b75dc2781f67c824eb89a463c951ec94ffe65db3d2ef7d826127d3f0a5",
            coreVersion: "1.14.2",
            coreBuild: "af6e64c3b69e6132ebaee0e1a3d24e93903f6709",
            schemaSHA256: NativeEditorController.fixedSchemaSHA256,
            adapterVersion: "native-executable-1",
            fileDescriptorBudget: 4096,
            scriptWorkerSHA256: String(repeating: "e", count: 64)
        )
    }

    private static func seedIsolatedWorkspaceFromReadOnlyHostRevision(
        realHostRoot: URL,
        realDocDir: URL,
        revisionIDString: String,
        into isolatedRoot: URL
    ) async throws -> URL {
        let fm = FileManager.default
        let clonedRoot = isolatedRoot.appendingPathComponent("TidewayNativeEditor", isDirectory: true)
        let docIDString = "26441E3F-CD3C-4CE1-809D-F0491DBD8346"
        let dstDocDir = clonedRoot.appendingPathComponent("documents/\(docIDString)", isDirectory: true)
        try fm.createDirectory(at: dstDocDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        for name in ["documents.json", "guardian-preferences.json", "native-version-selection-v1.json"] {
            let src = realHostRoot.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                try APFSCoWTestSupport.cloneFile(src, to: clonedRoot.appendingPathComponent(name), mode: 0o600)
            }
        }

        // Pure read-only extraction (zero locks or writes on realHostRoot)
        struct RawRevisionMetadataFile: Decodable {
            let draft: NativeMetadataDraft
            let sourceDigest: String
        }
        let revDir = realDocDir.appendingPathComponent("revisions/\(revisionIDString)", isDirectory: true)
        let metaBytes = try Data(contentsOf: revDir.appendingPathComponent("metadata.json"))
        let storedMeta = try JSONDecoder().decode(RawRevisionMetadataFile.self, from: metaBytes)
        let draft = storedMeta.draft

        let sourceBytes = try Data(contentsOf: realDocDir.appendingPathComponent("work/config.jsonc"))
        let sourceDigest = NativeDigest.hash(sourceBytes).hex
        #expect(sourceDigest == storedMeta.sourceDigest)

        var suppliedAssets: [NativeProvidedAsset] = []
        for asset in draft.assets where asset.verification == "verifiedSuppliedSnapshot" {
            let assetURL = revDir.appendingPathComponent("asset.\(asset.id.uuidString).bin")
            let assetBytes = try Data(contentsOf: assetURL)
            suppliedAssets.append(NativeProvidedAsset(id: asset.id, bytes: assetBytes))
        }

        let dstStore = try NativeWorkspaceStore(root: dstDocDir)
        let initView = try await dstStore.open()
        _ = try await dstStore.save(.init(
            basis: initView.basis,
            source: NativeByteSource(sourceBytes),
            metadata: draft,
            suppliedAssets: suppliedAssets,
            allowInvalidOrIncomplete: true
        ))
        return clonedRoot
    }

    @Test("Real host APFS CoW copy (both current D029F5A2 and pre-upgrade 43085910) completes ensurePureTUNConfigurationAndStart without stale error")
    @MainActor
    func realHostCoWCopyCurrentAndPreUpgradeStartsPureTUNCleanly() async throws {
        let fm = FileManager.default
        let realHostRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TidewayNativeEditor", isDirectory: true)
        let realDocDir = realHostRoot.appendingPathComponent("documents/26441E3F-CD3C-4CE1-809D-F0491DBD8346", isDirectory: true)
        let realCurrentJSON = realDocDir.appendingPathComponent("current.json")
        guard fm.fileExists(atPath: realCurrentJSON.path),
              fm.fileExists(atPath: realDocDir.appendingPathComponent("revisions/D029F5A2-490B-458E-8983-3649348FEAEC/metadata.json").path) else {
            return
        }

        let hostCurrentBefore = try Data(contentsOf: realCurrentJSON)
        let manifest = try Self.loadLiveOrBundledManifest()

        // Case A: Exact current live state (revision 77 D029F5A2 with poisoned provenanceDigest)
        do {
            let isolatedA = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2015", label: "host-current")
            defer { APFSCoWTestSupport.removeTreeForce(isolatedA) }

            let clonedRoot = try await Self.seedIsolatedWorkspaceFromReadOnlyHostRevision(
                realHostRoot: realHostRoot,
                realDocDir: realDocDir,
                revisionIDString: "D029F5A2-490B-458E-8983-3649348FEAEC",
                into: isolatedA
            )

            let ws = NativeAppWorkspace(dataRoot: clonedRoot)
            let harness = Self.attachHarness(to: ws, manifest: manifest, isolatedScratch: isolatedA)
            await ws.start()
            #expect(ws.failure == nil)

            await ws.tideway.prewarmStartupReadiness()
            let started1 = await ws.tideway.ensurePureTUNConfigurationAndStart()
            let banner1 = ws.tideway.bannerMessage
            let runtimeErr1 = ws.runtime.failure
            let scriptsErr1 = ws.scripts.failure
            let enabledScripts1 = ws.scripts.observedRuntimeEnabled.count
            #expect(started1 == true, "Case A failed: banner=\(banner1 ?? "nil") runtime=\(runtimeErr1 ?? "nil") scripts=\(scriptsErr1 ?? "nil")")
            #expect(banner1 == nil)
            #expect(runtimeErr1 == nil)
            #expect(scriptsErr1 == nil)
            #expect(enabledScripts1 == 3)
            #expect(harness.checkInvocations == 1)
            #expect(harness.applyInvocations == 1)

            // Idempotent second call must succeed immediately without re-saving or throwing stale
            let revAfterFirst = ws.editor.snapshot?.revision.savedRevision
            let started2 = await ws.tideway.ensurePureTUNConfigurationAndStart()
            let revAfterSecond = ws.editor.snapshot?.revision.savedRevision
            #expect(started2 == true)
            #expect(ws.tideway.bannerMessage == nil)
            #expect(ws.runtime.failure == nil)
            #expect(revAfterSecond == revAfterFirst)

            ws.tideway.watchdog.stopForTermination()
            await ws.cancelActiveWorkForClose()
        }

        // Case B: Exact pre-upgrade state (revision 76 43085910, stale adapterIdentity 63f5d0a2...)
        let preUpgradeIDString = "43085910-5C9F-4FF1-8624-930ADC0AEDB6"
        if fm.fileExists(atPath: realDocDir.appendingPathComponent("revisions/\(preUpgradeIDString)/metadata.json").path) {
            let isolatedB = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2015", label: "host-preupgrade")
            defer { APFSCoWTestSupport.removeTreeForce(isolatedB) }

            let clonedRoot = try await Self.seedIsolatedWorkspaceFromReadOnlyHostRevision(
                realHostRoot: realHostRoot,
                realDocDir: realDocDir,
                revisionIDString: preUpgradeIDString,
                into: isolatedB
            )

            let ws = NativeAppWorkspace(dataRoot: clonedRoot)
            let harness = Self.attachHarness(to: ws, manifest: manifest, isolatedScratch: isolatedB)
            await ws.start()
            #expect(ws.failure == nil)
            let initialAdapter = ws.editor.metadata?.core.adapterIdentity
            #expect(initialAdapter == "63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981")

            await ws.tideway.prewarmStartupReadiness()
            let started = await ws.tideway.ensurePureTUNConfigurationAndStart()
            let banner = ws.tideway.bannerMessage
            let runtimeErr = ws.runtime.failure
            let scriptsErr = ws.scripts.failure
            let postUpgradeAdapter = ws.editor.metadata?.core.adapterIdentity
            #expect(started == true, "Case B failed: banner=\(banner ?? "nil") runtime=\(runtimeErr ?? "nil") scripts=\(scriptsErr ?? "nil")")
            #expect(banner == nil)
            #expect(runtimeErr == nil)
            #expect(scriptsErr == nil)
            #expect(ws.scripts.observedRuntimeEnabled.count == 3)
            #expect(postUpgradeAdapter == ws.editor.activeAdapterIdentity)
            #expect(harness.checkInvocations == 1)
            #expect(harness.applyInvocations == 1)

            ws.tideway.watchdog.stopForTermination()
            await ws.cancelActiveWorkForClose()
        }

        // Verify real host current.json is 100% untouched byte-for-byte
        let hostCurrentAfter = try Data(contentsOf: realCurrentJSON)
        #expect(hostCurrentAfter == hostCurrentBefore)
    }

    @Test("Portable CI replica: stale recordedUnverified adapterIdentity + poisoned provenanceDigest self-heal on ensurePureTUNConfigurationAndStart and displayError formats NativeUIFailure.stale clearly")
    @MainActor
    func portableStaleAdapterAndPoisonedProvenanceSelfHeal() async throws {
        let staleDisplay = NativeProductEnvironment.displayError(NativeUIFailure.stale)
        let hasStalePrefix = staleDisplay.contains("stale")
        let hasReadableExplanation = staleDisplay.count > 10
        #expect(hasStalePrefix == true)
        #expect(hasReadableExplanation == true)

        let isolated = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2015", label: "portable-heal")
        defer { APFSCoWTestSupport.removeTreeForce(isolated) }

        let dataRoot = isolated.appendingPathComponent("data", isDirectory: true)
        let workDir = isolated.appendingPathComponent("work", isDirectory: true)
        let modDir = isolated.appendingPathComponent("mod", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let manifest = try Self.loadLiveOrBundledManifest()
        let baseConfigObj: [String: Any] = [
            "log": ["level": "info"],
            "services": [["type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": 19090]],
            "inbounds": [[
                "type": "tun",
                "tag": "tun-in",
                "address": ["198.18.0.1/30"],
                "mtu": 9000,
                "auto_route": true
            ]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT", "domain_resolver": "system"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
            "route": ["find_process": true, "final": "Proxy", "rules": [["action": "sniff"]]]
        ]
        let baseBytes = try JSONSerialization.data(withJSONObject: baseConfigObj, options: [.prettyPrinted, .sortedKeys])
        let cfgURL = isolated.appendingPathComponent("profile.jsonc")
        try baseBytes.write(to: cfgURL, options: .atomic)

        let scriptFile = modDir.appendingPathComponent("fw.js")
        let scriptBytes = Data("$done({});\n".utf8)
        try scriptBytes.write(to: scriptFile, options: .atomic)
        let modFile = modDir.appendingPathComponent("fw.module")
        let modText = """
        #!name=FirewallAutoWhitelist
        #!arguments=tokens:tok_abc
        [Rule]
        IP-CIDR,198.51.100.1/32,DIRECT,no-resolve
        [Script]
        fw-event = type=event,event-name=network-changed,script-path=fw.js,argument=tokens={{{tokens}}}
        """
        let modBytes = Data(modText.utf8)
        try modBytes.write(to: modFile, options: .atomic)

        // Seed document with enabled module + activated module script
        let docID: UUID
        do {
            let wsSeed = NativeAppWorkspace(dataRoot: dataRoot)
            _ = Self.attachHarness(to: wsSeed, manifest: manifest, isolatedScratch: isolated)
            await wsSeed.start()
            try await wsSeed.createAndActivateDocument(
                bytes: baseBytes,
                name: "portable-tun",
                origin: cfgURL.path,
                workDirectory: workDir,
                autoSaveScaffolding: false
            )
            docID = try #require(wsSeed.activeDocument?.id)
            _ = try await wsSeed.runtime.toolConnection()

            wsSeed.modules.originChanged(modFile.path)
            try await wsSeed.modules.fetchCandidate()
            try await wsSeed.modules.adopt()
            let modRecordID = try #require(wsSeed.modules.state.modules.first?.id)
            try await wsSeed.modules.setEnabled(modRecordID, true, acceptDifferences: true)

            try await wsSeed.overlays.preview()
            try wsSeed.overlays.confirm()

            // Activate the linked script choice in metadata
            var scriptState = wsSeed.scripts.state
            let idx = try #require(scriptState.records.indices.first)
            let curVer = try #require(scriptState.records[idx].current)
            scriptState.records[idx].activation = NativeScriptActivation(
                versionID: curVer.id,
                definitionDigest: try curVer.definitionDigest
            )
            try wsSeed.editor.installNativeScripts(scriptState, materials: [], origins: [])
            try await wsSeed.overlays.preview()
            try wsSeed.overlays.confirm()
            try await wsSeed.save()
            await wsSeed.cancelActiveWorkForClose()
        }

        // Corrupt committed revision to simulate pre-upgrade stale adapterIdentity + old compositionDigest
        let docStoreDir = dataRoot.appendingPathComponent("documents/\(docID.uuidString)", isDirectory: true)
        do {
            let store = try NativeWorkspaceStore(root: docStoreDir)
            let view = try await store.open()
            let committed = try #require(view.committed)
            let materialized = try await store.historicalVersion(committed.id, expectedBasis: view.basis)
            var meta = committed.metadata.draft
            meta.core.adapterIdentity = String(repeating: "6", count: 64)
            if let confirmation = meta.productData?.overlayState?.confirmation {
                let outdated = NativeOverlayConfirmation(
                    id: confirmation.id,
                    sourceDigest: confirmation.sourceDigest,
                    definitionsDigest: confirmation.definitionsDigest,
                    compositionDigest: String(repeating: "f", count: 64),
                    assetDigest: confirmation.assetDigest,
                    effectiveDigest: confirmation.effectiveDigest,
                    provenanceDigest: String(repeating: "1", count: 64),
                    sourceArchives: confirmation.sourceArchives,
                    enabledLayers: confirmation.enabledLayers
                )
                meta.productData?.overlayState?.confirmation = outdated
            }
            _ = try await store.save(.init(
                basis: view.basis,
                source: committed.source,
                metadata: meta,
                suppliedAssets: materialized.suppliedAssets,
                allowInvalidOrIncomplete: true
            ))
        }

        // Launch workspace and verify ensurePureTUNConfigurationAndStart upgrades cleanly on first attempt
        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        let harness = Self.attachHarness(to: ws, manifest: manifest, isolatedScratch: isolated)
        await ws.start()
        await ws.tideway.prewarmStartupReadiness()
        let ok = await ws.tideway.ensurePureTUNConfigurationAndStart()
        #expect(ok == true, "Portable upgrade failed: banner=\(ws.tideway.bannerMessage ?? "nil") runtime=\(ws.runtime.failure ?? "nil")")
        #expect(ws.tideway.bannerMessage == nil)
        #expect(ws.runtime.failure == nil)
        #expect(ws.scripts.observedRuntimeEnabled.count == 1)
        #expect(harness.checkInvocations == 1)
        #expect(harness.applyInvocations == 1)

        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()
    }
}
