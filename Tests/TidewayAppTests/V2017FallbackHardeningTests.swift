import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("v20.17 Fallback Live Pin Protobuf Truth & Non-Wedging URLTest Tests", .serialized)
struct V2017FallbackHardeningTests {
    private static func makeGroupsPayload(
        tag: String = "Failover",
        type: String = "fallback",
        selected: String,
        pinned: String,
        pinSupported: Bool,
        items: [(tag: String, time: UInt64, delay: UInt64)]
    ) -> Data {
        var groupMsg = Data()
        groupMsg += ProtoMessage.field(1, tag)
        groupMsg += ProtoMessage.field(2, type)
        groupMsg += ProtoMessage.field(3, UInt64(1))
        groupMsg += ProtoMessage.field(4, selected)
        groupMsg += ProtoMessage.field(5, UInt64(1))
        for item in items {
            var itemMsg = Data()
            itemMsg += ProtoMessage.field(1, item.tag)
            itemMsg += ProtoMessage.field(2, "socks")
            itemMsg += ProtoMessage.field(3, item.time)
            itemMsg += ProtoMessage.field(4, item.delay)
            groupMsg += ProtoMessage.field(6, itemMsg)
        }
        if !pinned.isEmpty {
            groupMsg += ProtoMessage.field(7, pinned)
        }
        if pinSupported {
            groupMsg += ProtoMessage.field(8, UInt64(1))
        }
        return ProtoMessage.field(1, groupMsg)
    }

    @Test("TidewayAboutInfo fallbackShortVersion is updated to 20.17")
    func versionIs2017() {
        #expect(TidewayAboutInfo.fallbackShortVersion == "20.17")
    }

    @Test("NativeAPIGroup.read decodes pinned (field 7) and pinSupported (field 8) cleanly")
    func nativeAPIGroupDecodesPinFields() throws {
        let pinnedData = Self.makeGroupsPayload(
            selected: "HK-Backup",
            pinned: "HK-Backup",
            pinSupported: true,
            items: [("US-Primary", 1700000100, 120), ("HK-Backup", 1700000100, 30)]
        )
        let decodedPinned = try NativeAPIGroup.read(pinnedData)
        #expect(decodedPinned.count == 1)
        #expect(decodedPinned[0].pinned == "HK-Backup")
        #expect(decodedPinned[0].pinSupported == true)

        let unpinnedData = Self.makeGroupsPayload(
            selected: "US-Primary",
            pinned: "",
            pinSupported: true,
            items: [("US-Primary", 1700000100, 120), ("HK-Backup", 1700000100, 30)]
        )
        let decodedUnpinned = try NativeAPIGroup.read(unpinnedData)
        #expect(decodedUnpinned.count == 1)
        #expect(decodedUnpinned[0].pinned == "")
        #expect(decodedUnpinned[0].pinSupported == true)
    }

    @Test("NativeAppObservation.test handles offline time==0 members and same-second updates without wedging canMutate")
    @MainActor
    func observationURLTestHandlesOfflineMembersWithoutWedgingCanMutate() async throws {
        let isolated = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2017-obs-test", label: "urltest")
        defer { APFSCoWTestSupport.removeTreeForce(isolated) }

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            distribution: "sing-box-1.14.2+tideway.local.1",
            coreOriginalSHA256: String(repeating: "1", count: 64),
            coreSHA256: String(repeating: "2", count: 64),
            workerOriginalSHA256: String(repeating: "3", count: 64),
            workerSHA256: String(repeating: "4", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "test-v2017",
            schemaSHA256: NativeEditorController.fixedSchemaSHA256,
            adapterVersion: "native-executable-1",
            fileDescriptorBudget: 4096,
            scriptWorkerSHA256: String(repeating: "e", count: 64)
        )
        let channelID = UUID()
        let binding = NativeAPIBinding(
            snapshotID: UUID(),
            workerID: UUID(),
            revision: NativeRuntimeRevision(
                documentID: UUID(),
                savedRevision: 1,
                draftGeneration: 1,
                identityGeneration: 1,
                sourceDigest: String(repeating: "a", count: 64),
                sidecarDigest: String(repeating: "b", count: 64),
                assetBaseDigest: String(repeating: "c", count: 64)
            ),
            sourceDigest: String(repeating: "a", count: 64)
        )

        let obs = NativeAppObservation()
        let corePin = NativeCodePin(binary: isolated.appendingPathComponent("sing-box"), sha256: manifest.coreSHA256, cdhash: String(repeating: "b", count: 40), requirement: "test-peer")
        let agentPin = NativeCodePin(binary: isolated.appendingPathComponent("agent"), sha256: manifest.workerSHA256 ?? String(repeating: "c", count: 64), cdhash: String(repeating: "d", count: 40), requirement: "test-service")

        let client = NativeRuntimeClient(
            forTestingManifest: manifest,
            contents: isolated,
            clientPin: corePin,
            agentPin: agentPin,
            transport: .init(
                control: { req in
                    var r = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "authenticated")
                    r.manifestDigest = manifest.manifestDigest
                    r.effectiveUID = geteuid()
                    r.peerPID = getpid()
                    r.peerRequirement = "test-peer"
                    r.serviceRequirement = "test-service"
                    r.childrenJoined = true
                    return r
                },
                pushRaw: { _ in NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "chunk") },
                observe: { req in
                    var reply = NativeAPIReply(sessionID: req.sessionID, id: req.id)
                    reply.binding = binding
                    reply.complete = true
                    switch req.command {
                    case "discover":
                        let choice = NativeAPIChoice(
                            id: "api-1",
                            label: "api-1",
                            availability: "available",
                            nativeListen: "127.0.0.1",
                            nativePort: 19090,
                            tlsEnabled: false,
                            mappingConfirmed: true
                        )
                        reply.choices = [choice]
                        if req.choice != nil {
                            reply.listeners = [
                                NativeAPIListenerChoice(
                                    id: "l-1",
                                    host: "127.0.0.1",
                                    port: 19090,
                                    ipv6: false,
                                    display: "127.0.0.1:19090",
                                    connectionHost: "127.0.0.1"
                                )
                            ]
                            reply.discoveryDigest = "disc-1"
                        }
                    case "open":
                        reply.channel = channelID
                        reply.selectedListener = NativeAPIListenerChoice(
                            id: "l-1",
                            host: "127.0.0.1",
                            port: 19090,
                            ipv6: false,
                            display: "127.0.0.1:19090",
                            connectionHost: "127.0.0.1"
                        )
                    case "mutate":
                        reply.acknowledged = true
                        // Simulate SubscribeGroups push within the SAME Unix second AND with an offline node (time=0, delay=0)!
                        let nowUnix = UInt64(max(1, Int64(Date().timeIntervalSince1970)))
                        let payload = Self.makeGroupsPayload(
                            selected: "HK-Backup",
                            pinned: "",
                            pinSupported: true,
                            items: [
                                ("Dead-Primary", 0, 0),
                                ("HK-Backup", nowUnix, 38)
                            ]
                        )
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(40))
                            let ev = NativeAPIEvent(
                                id: UUID(),
                                method: "SubscribeGroups",
                                length: payload.count,
                                digest: NativeWire.digest(payload),
                                at: Date(),
                                sequence: 2
                            )
                            try? obs.ingestForTesting(ev, bytes: payload)
                        }
                    default:
                        break
                    }
                    return reply
                }
            )
        )

        await obs.connect(client)
        let nowUnix = UInt64(max(1, Int64(Date().timeIntervalSince1970)))
        let initialPayload = Self.makeGroupsPayload(
            selected: "Dead-Primary",
            pinned: "",
            pinSupported: true,
            items: [
                ("Dead-Primary", nowUnix, 150),
                ("HK-Backup", nowUnix, 42)
            ]
        )
        try obs.ingestForTesting(
            NativeAPIEvent(id: UUID(), method: "SubscribeGroups", length: initialPayload.count, digest: NativeWire.digest(initialPayload), at: Date(), sequence: 1),
            bytes: initialPayload
        )
        let initialGroup = try #require(obs.groups.first)
        #expect(obs.canMutate == true)

        await obs.test(initialGroup)

        #expect(obs.pendingMutation == nil)
        #expect(obs.unknownAction == nil)
        #expect(obs.canMutate == true)

        // Verify freshly untested group (all prev.time == 0) waits for slower sibling instead of aborting after 1st push!
        @MainActor final class StepBox: Sendable {
            var step = 0
        }
        let probePush = StepBox()
        let freshPayload = Self.makeGroupsPayload(
            selected: "Fast-Primary",
            pinned: "",
            pinSupported: true,
            items: [
                ("Fast-Primary", 0, 0),
                ("Slow-Backup", 0, 0)
            ]
        )
        try obs.ingestForTesting(
            NativeAPIEvent(id: UUID(), method: "SubscribeGroups", length: freshPayload.count, digest: NativeWire.digest(freshPayload), at: Date(), sequence: 3),
            bytes: freshPayload
        )
        let freshClient = NativeRuntimeClient(
            forTestingManifest: manifest,
            contents: isolated,
            clientPin: corePin,
            agentPin: agentPin,
            transport: .init(
                control: { req in
                    var r = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "authenticated")
                    r.manifestDigest = manifest.manifestDigest
                    r.effectiveUID = geteuid()
                    r.peerPID = getpid()
                    r.peerRequirement = "test-peer"
                    r.serviceRequirement = "test-service"
                    r.childrenJoined = true
                    return r
                },
                pushRaw: { _ in NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "chunk") },
                observe: { req in
                    var reply = NativeAPIReply(sessionID: req.sessionID, id: req.id)
                    reply.binding = binding
                    reply.complete = true
                    switch req.command {
                    case "discover":
                        reply.choices = [.init(id: "api-1", label: "api-1", availability: "available", nativeListen: "127.0.0.1", nativePort: 19090, tlsEnabled: false, mappingConfirmed: true)]
                        if req.choice != nil {
                            reply.listeners = [.init(id: "l-1", host: "127.0.0.1", port: 19090, ipv6: false, display: "127.0.0.1:19090", connectionHost: "127.0.0.1")]
                            reply.discoveryDigest = "disc-1"
                        }
                    case "open":
                        reply.channel = channelID
                        reply.selectedListener = .init(id: "l-1", host: "127.0.0.1", port: 19090, ipv6: false, display: "127.0.0.1:19090", connectionHost: "127.0.0.1")
                    case "mutate":
                        reply.acknowledged = true
                        let ts = UInt64(max(1, Int64(Date().timeIntervalSince1970)))
                        Task { @MainActor in
                            // Push 1 (30ms): Fast-Primary finished, Slow-Backup still in flight (0, 0)
                            try? await Task.sleep(for: .milliseconds(30))
                            probePush.step = 1
                            let p1 = Self.makeGroupsPayload(
                                selected: "Fast-Primary",
                                pinned: "",
                                pinSupported: true,
                                items: [("Fast-Primary", ts, 25), ("Slow-Backup", 0, 0)]
                            )
                            try? obs.ingestForTesting(NativeAPIEvent(id: UUID(), method: "SubscribeGroups", length: p1.count, digest: NativeWire.digest(p1), at: Date(), sequence: 10), bytes: p1)

                            // Push 2 (220ms): Slow-Backup also finishes!
                            try? await Task.sleep(for: .milliseconds(190))
                            probePush.step = 2
                            let p2 = Self.makeGroupsPayload(
                                selected: "Fast-Primary",
                                pinned: "",
                                pinSupported: true,
                                items: [("Fast-Primary", ts, 25), ("Slow-Backup", ts, 180)]
                            )
                            try? obs.ingestForTesting(NativeAPIEvent(id: UUID(), method: "SubscribeGroups", length: p2.count, digest: NativeWire.digest(p2), at: Date(), sequence: 11), bytes: p2)
                        }
                    default:
                        break
                    }
                    return reply
                }
            )
        )
        await obs.connect(freshClient)
        try obs.ingestForTesting(
            NativeAPIEvent(id: UUID(), method: "SubscribeGroups", length: freshPayload.count, digest: NativeWire.digest(freshPayload), at: Date(), sequence: 9),
            bytes: freshPayload
        )
        let freshGroup = try #require(obs.groups.first)
        await obs.test(freshGroup)
        let finalStep = probePush.step
        #expect(finalStep == 2, "test() must wait for Slow-Backup instead of aborting on 1st partial push")
        #expect(obs.actionStatus?.contains("2／2") == true)
        #expect(obs.canMutate == true)
        await obs.close()
    }

    @Test("Real host latest current.json revision loads cleanly in isolated CoW workspace and passes v20.17 sing-box check")
    @MainActor
    func realHostLatestCurrentRevisionLoadsAndPassesSingBoxCheck() async throws {
        let fm = FileManager.default
        let realHostRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TidewayNativeEditor", isDirectory: true)
        let realDocDir = realHostRoot.appendingPathComponent("documents/26441E3F-CD3C-4CE1-809D-F0491DBD8346", isDirectory: true)
        let currentURL = realDocDir.appendingPathComponent("current.json")
        guard fm.fileExists(atPath: currentURL.path) else { return }

        struct CurrentEnvelope: Decodable {
            struct CommitInfo: Decodable {
                let revisionID: String
                let sourceRevisionID: String
                let sourceDigest: String
            }
            let commit: CommitInfo
        }
        struct RawRevisionMetadataFile: Decodable {
            let draft: NativeMetadataDraft
            let sourceDigest: String
        }

        let currentBefore = try Data(contentsOf: currentURL)
        let env = try JSONDecoder().decode(CurrentEnvelope.self, from: currentBefore)
        let revDir = realDocDir.appendingPathComponent("revisions/\(env.commit.revisionID)", isDirectory: true)
        let srcRevDir = realDocDir.appendingPathComponent("revisions/\(env.commit.sourceRevisionID)", isDirectory: true)
        let sourceURL = fm.fileExists(atPath: srcRevDir.appendingPathComponent("config.jsonc").path)
            ? srcRevDir.appendingPathComponent("config.jsonc")
            : realDocDir.appendingPathComponent("work/config.jsonc")
        guard fm.fileExists(atPath: revDir.appendingPathComponent("metadata.json").path),
              fm.fileExists(atPath: sourceURL.path) else { return }

        let isolated = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2017-host-live", label: "latest-rev")
        defer { APFSCoWTestSupport.removeTreeForce(isolated) }

        let clonedRoot = isolated.appendingPathComponent("TidewayNativeEditor", isDirectory: true)
        let dstDocDir = clonedRoot.appendingPathComponent("documents/26441E3F-CD3C-4CE1-809D-F0491DBD8346", isDirectory: true)
        try fm.createDirectory(at: dstDocDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in ["documents.json", "guardian-preferences.json", "native-version-selection-v1.json"] {
            let src = realHostRoot.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                try APFSCoWTestSupport.cloneFile(src, to: clonedRoot.appendingPathComponent(name), mode: 0o600)
            }
        }

        let metaBytes = try Data(contentsOf: revDir.appendingPathComponent("metadata.json"))
        let storedMeta = try JSONDecoder().decode(RawRevisionMetadataFile.self, from: metaBytes)
        let sourceBytes = try Data(contentsOf: sourceURL)
        #expect(NativeDigest.hash(sourceBytes).hex == storedMeta.sourceDigest)
        #expect(storedMeta.sourceDigest == env.commit.sourceDigest)

        var suppliedAssets: [NativeProvidedAsset] = []
        for asset in storedMeta.draft.assets where asset.verification == "verifiedSuppliedSnapshot" {
            let assetURL = revDir.appendingPathComponent("asset.\(asset.id.uuidString).bin")
            if fm.fileExists(atPath: assetURL.path) {
                suppliedAssets.append(NativeProvidedAsset(id: asset.id, bytes: try Data(contentsOf: assetURL)))
            }
        }

        let dstStore = try NativeWorkspaceStore(root: dstDocDir)
        let initView = try await dstStore.open()
        _ = try await dstStore.save(.init(
            basis: initView.basis,
            source: NativeByteSource(sourceBytes),
            metadata: storedMeta.draft,
            suppliedAssets: suppliedAssets,
            allowInvalidOrIncomplete: true
        ))

        let ws = NativeAppWorkspace(dataRoot: clonedRoot)
        await ws.start()
        #expect(ws.failure == nil)

        // Verify newly compiled v20.17 sing-box binary validates the rendered configuration
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
        let singBoxBin = repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        if fm.isExecutableFile(atPath: singBoxBin.path), ws.editor.snapshot != nil {
            let checkDir = isolated.appendingPathComponent("sb-check", isDirectory: true)
            let workDir = checkDir.appendingPathComponent("work", isDirectory: true)
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let cfgFile = checkDir.appendingPathComponent("live.jsonc")
            try APFSCoWTestSupport.cloneFile(sourceURL, to: cfgFile, mode: 0o600)
            let proc = Process()
            proc.executableURL = singBoxBin
            proc.arguments = ["check", "-c", cfgFile.path, "-D", workDir.path]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            proc.waitUntilExit()
            #expect(proc.terminationStatus == 0)
        }

        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()

        let currentAfter = try Data(contentsOf: currentURL)
        #expect(currentAfter == currentBefore)
    }
}
