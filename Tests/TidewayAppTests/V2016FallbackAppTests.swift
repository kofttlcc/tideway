import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("v20.16 Fallback Policy Group App Coordinator, Pin/Unpin, Rule Explain & Hot-Reload Tests", .serialized)
struct V2016FallbackAppTests {
    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    private final class MockFallbackLiveHarness: @unchecked Sendable {
        private let lock = NSLock()
        let manifest: NativeRuntimeManifest
        let isolatedScratch: URL
        let singBoxBinary: URL

        private var receivingChunks: [UUID: Data] = [:]
        private var receivingDescriptors: [UUID: NativeSnapshotDescriptor] = [:]
        private var sealedMetadata: [UUID: NativeSnapshotDescriptor] = [:]
        private var sealedSnapshots: [UUID: (bytes: Data, descriptor: NativeSnapshotDescriptor)] = [:]
        private var checkedSnapshots: Set<UUID> = []
        private var lastApplyReceipt: NativeRuntimeReceipt?
        private var currentWorkerID: UUID = UUID()
        private var currentSnapshotID: UUID = UUID()
        private var currentCoreDigest: String = String(repeating: "a", count: 64)
        private var currentRevision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: String(repeating: "a", count: 64),
            sidecarDigest: String(repeating: "b", count: 64),
            assetBaseDigest: String(repeating: "c", count: 64)
        )

        // Observation state
        private let channelID = UUID()
        private let choiceID = "tideway-api"
        private let listenerID = "listener-1"
        private var pendingEvents: [(event: NativeAPIEvent, payload: Data)] = []
        private var eventSequence: UInt64 = 1
        private var activeGroupTag = "Failover"
        private var groupMembers = ["US-Primary", "HK-Backup"]
        private var currentSelected = "US-Primary"
        private var itemTimes: [String: UInt64] = ["US-Primary": 1000, "HK-Backup": 1000]

        private(set) var selectOutboundCalls: [(group: String, outbound: String)] = []
        private(set) var urlTestCalls: [String] = []
        private(set) var applyReloadModes: [String] = []
        private(set) var checkCount = 0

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
            let checkDir = isolatedScratch.appendingPathComponent("sb-check-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: checkDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { APFSCoWTestSupport.removeTreeForce(checkDir) }
            let cfgFile = checkDir.appendingPathComponent("effective.json")
            try configBytes.write(to: cfgFile, options: .atomic)

            let proc = Process()
            proc.executableURL = singBoxBinary
            proc.arguments = ["check", "-c", cfgFile.path]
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

        private func encodedSubscribeGroupsPayloadLocked() -> Data {
            var groupMsg = Data()
            groupMsg += ProtoMessage.field(1, activeGroupTag)
            groupMsg += ProtoMessage.field(2, "fallback")
            groupMsg += ProtoMessage.field(3, UInt64(1)) // selectable
            groupMsg += ProtoMessage.field(4, currentSelected)
            groupMsg += ProtoMessage.field(5, UInt64(1)) // expanded
            for member in groupMembers {
                var itemMsg = Data()
                itemMsg += ProtoMessage.field(1, member)
                itemMsg += ProtoMessage.field(2, "socks")
                itemMsg += ProtoMessage.field(3, itemTimes[member] ?? 1000)
                itemMsg += ProtoMessage.field(4, UInt64(member == "US-Primary" ? 120 : 25))
                groupMsg += ProtoMessage.field(6, itemMsg)
            }
            return ProtoMessage.field(1, groupMsg)
        }

        private func enqueueSubscribeGroupsLocked() {
            let payload = encodedSubscribeGroupsPayloadLocked()
            let seq = eventSequence
            eventSequence += 1
            let event = NativeAPIEvent(
                id: UUID(),
                method: "SubscribeGroups",
                length: payload.count,
                digest: NativeWire.digest(payload),
                at: Date(),
                sequence: seq
            )
            pendingEvents.append((event, payload))
        }

        private func currentBindingLocked() -> NativeAPIBinding {
            NativeAPIBinding(
                snapshotID: currentSnapshotID,
                workerID: currentWorkerID,
                revision: currentRevision,
                sourceDigest: currentCoreDigest
            )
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
            reply.coreResponsibility = NativeRuntimeCoreResponsibility(claim: nil, retainedChildren: [], checkingChildren: [], state: "owned")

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
            case "check":
                guard let snapID = req.snapshotID else {
                    reply.stage = "checkFailed"
                    reply.code = "missingSnapshot"
                    return reply
                }
                lock.lock()
                checkCount += 1
                let entry = sealedSnapshots[snapID]
                lock.unlock()
                guard let entry else {
                    reply.stage = "checkFailed"
                    reply.code = "unknownSnapshot"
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
            case "apply":
                guard let snapID = req.snapshotID else {
                    reply.stage = "applyFailed"
                    reply.code = "missingSnapshot"
                    return reply
                }
                lock.lock()
                let wasRunning = lastApplyReceipt != nil
                let entry = sealedSnapshots[snapID]
                guard let entry, checkedSnapshots.contains(snapID) else {
                    lock.unlock()
                    reply.stage = "applyFailed"
                    reply.code = "notChecked"
                    return reply
                }
                let reloadMode = wasRunning ? "eligibleTUN" : "coldStart"
                applyReloadModes.append(reloadMode)
                if !wasRunning {
                    currentWorkerID = UUID()
                }
                currentSnapshotID = snapID
                currentCoreDigest = entry.descriptor.coreDigest
                currentRevision = entry.descriptor.revision
                if let obj = try? JSONSerialization.jsonObject(with: entry.bytes) as? [String: Any],
                   let outbounds = obj["outbounds"] as? [[String: Any]],
                   let fb = outbounds.first(where: { ($0["type"] as? String) == "fallback" }),
                   let members = fb["outbounds"] as? [String],
                   !members.isEmpty {
                    activeGroupTag = (fb["tag"] as? String) ?? activeGroupTag
                    groupMembers = members
                    currentSelected = members[0]
                    enqueueSubscribeGroupsLocked()
                }
                let worker = NativeProcessReceipt(
                    pid: getpid(),
                    instanceID: currentWorkerID,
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
                reply.reloadMode = reloadMode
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
                lastApplyReceipt = reply
                lock.unlock()
                return reply
            case "stop", "shutdown":
                lock.lock()
                lastApplyReceipt = nil
                lock.unlock()
                reply.stage = req.command == "shutdown" ? "shutdown" : "stopped"
                reply.childrenJoined = true
                return reply
            case "testOutbounds":
                let tags = req.connectivityRequest?.tags ?? []
                reply.stage = "tested"
                reply.connectivityResults = tags.map {
                    NativeNodeConnectivityResult(tag: $0, reachable: true, latencyMs: $0 == "US-Primary" ? 120 : 25)
                }
                return reply
            case "tunStatus", "tunHealth", "tunRepair":
                reply.stage = "effective"
                reply.tun = Self.healthyTUNResponse(sessionID: req.sessionID, stage: "active")
                return reply
            case "query":
                lock.lock()
                let saved = lastApplyReceipt
                lock.unlock()
                if var saved {
                    saved.sessionID = req.sessionID
                    saved.operationID = req.operationID
                    return saved
                }
                reply.stage = "idle"
                return reply
            default:
                reply.stage = "idle"
                return reply
            }
        }

        func observe(_ req: NativeAPIRequest) throws -> NativeAPIReply {
            lock.lock()
            defer { lock.unlock() }
            let binding = currentBindingLocked()
            var reply = NativeAPIReply(sessionID: req.sessionID, id: req.id)
            reply.binding = binding
            reply.complete = true

            switch req.command {
            case "discover":
                let choice = NativeAPIChoice(
                    id: choiceID,
                    label: "tideway-api",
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
                            id: listenerID,
                            host: "127.0.0.1",
                            port: 19090,
                            ipv6: false,
                            display: "127.0.0.1:19090",
                            connectionHost: "127.0.0.1"
                        )
                    ]
                    reply.discoveryDigest = "disc-1"
                }
                return reply
            case "open":
                reply.channel = channelID
                reply.selectedListener = NativeAPIListenerChoice(
                    id: listenerID,
                    host: "127.0.0.1",
                    port: 19090,
                    ipv6: false,
                    display: "127.0.0.1:19090",
                    connectionHost: "127.0.0.1"
                )
                enqueueSubscribeGroupsLocked()
                return reply
            case "poll":
                reply.events = pendingEvents.map(\.event)
                reply.activeStreams = 1
                return reply
            case "page":
                if let targetID = req.eventID,
                   let match = pendingEvents.first(where: { $0.event.id == targetID }) {
                    reply.data = match.payload
                    reply.nextOffset = match.payload.count
                    reply.complete = true
                }
                return reply
            case "ack":
                if let targetID = req.eventID {
                    pendingEvents.removeAll { $0.event.id == targetID }
                }
                return reply
            case "mutate":
                reply.acknowledged = true
                if req.method == "SelectOutbound", let raw = req.message, let proto = try? ProtoMessage(raw) {
                    let groupTag = proto.string(1)
                    let target = proto.string(2)
                    selectOutboundCalls.append((groupTag, target))
                    if target.isEmpty {
                        // Unpin restores primary #1
                        currentSelected = groupMembers.first ?? "US-Primary"
                    } else {
                        currentSelected = target
                    }
                    enqueueSubscribeGroupsLocked()
                } else if req.method == "URLTest", let raw = req.message, let proto = try? ProtoMessage(raw) {
                    let groupTag = proto.string(1)
                    urlTestCalls.append(groupTag)
                    for m in groupMembers {
                        itemTimes[m] = (itemTimes[m] ?? 1000) + 10
                    }
                    enqueueSubscribeGroupsLocked()
                }
                return reply
            case "close":
                return reply
            default:
                return reply
            }
        }
    }

    @Test("TidewayPolicyGroupEditorSheet validates fallback ranges cleanly")
    @MainActor
    func editorSheetValidationForFallback() {
        var draft = TidewayPolicyGroupDraft()
        draft.tag = "Failover-Line"
        draft.kind = .fallback
        draft.interval = "180s"
        draft.maxDelay = 800
        draft.failTimes = 2
        draft.recoverTimes = 2
        draft.interruptExistConnections = true
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(draft) == nil)

        var badMaxDelay = draft
        badMaxDelay.maxDelay = -1
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(badMaxDelay) != nil)

        var badFail = draft
        badFail.failTimes = 0
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(badFail) != nil)

        var badRecover = draft
        badRecover.recoverTimes = 11
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(badRecover) != nil)

        var badInterval = draft
        badInterval.interval = "45m"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(badInterval) != nil)
    }

    @Test("TidewayRuleExplainEngine resolves fallback policy groups offline (#1 primary) and live (active backup)")
    func ruleExplainEngineResolvesFallback() async throws {
        let config: [String: Any] = [
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "socks", "tag": "US-Residential", "server": "198.51.100.1", "server_port": 1080],
                ["type": "socks", "tag": "HK-Backup", "server": "198.51.100.2", "server_port": 1080],
                ["type": "fallback", "tag": "Main-Failover", "outbounds": ["US-Residential", "HK-Backup"]],
                ["type": "selector", "tag": "Proxy", "outbounds": ["Main-Failover", "DIRECT"], "default": "Main-Failover"]
            ],
            "route": [
                "rules": [
                    ["domain_suffix": ["example.com"], "action": "route", "outbound": "Proxy"]
                ],
                "final": "DIRECT"
            ]
        ]
        let configBytes = try JSONSerialization.data(withJSONObject: config)

        let offlineReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "api.example.com"),
            configData: configBytes,
            liveGroupSelected: [:],
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(offlineReport.outboundChain == ["Proxy", "Main-Failover", "US-Residential"])
        #expect(offlineReport.resolvedLeafOutbound == "US-Residential")
        #expect(offlineReport.leafType == "socks")

        let liveBackupReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "api.example.com"),
            configData: configBytes,
            liveGroupSelected: ["Main-Failover": "HK-Backup"],
            isEngineRunning: true,
            allowLiveDNSProbe: false
        )
        #expect(liveBackupReport.outboundChain == ["Proxy", "Main-Failover", "HK-Backup"])
        #expect(liveBackupReport.resolvedLeafOutbound == "HK-Backup")
    }

    @Test("Coordinator supports ephemeral Pin/Unpin without disk mutation, promoteMemberToPrimary via eligibleTUN hot-reload, and testPolicyGroup on fallback")
    @MainActor
    func coordinatorFallbackPinUnpinPromoteAndProbe() async throws {
        let isolated = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2016", label: "fallback-coord")
        defer { APFSCoWTestSupport.removeTreeForce(isolated) }

        let dataRoot = isolated.appendingPathComponent("data", isDirectory: true)
        let workDir = isolated.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            distribution: "sing-box-1.14.2+tideway.local.1",
            coreOriginalSHA256: String(repeating: "1", count: 64),
            coreSHA256: String(repeating: "2", count: 64),
            workerOriginalSHA256: String(repeating: "3", count: 64),
            workerSHA256: String(repeating: "4", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "test-fallback",
            schemaSHA256: NativeEditorController.fixedSchemaSHA256,
            adapterVersion: "native-executable-1",
            fileDescriptorBudget: 4096,
            scriptWorkerSHA256: String(repeating: "e", count: 64)
        )
        let harness = MockFallbackLiveHarness(
            manifest: manifest,
            isolatedScratch: isolated,
            singBoxBinary: Self.repoRootURL.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        )

        let configObj: [String: Any] = [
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
                ["type": "socks", "tag": "US-Primary", "server": "198.51.100.1", "server_port": 1080],
                ["type": "socks", "tag": "HK-Backup", "server": "198.51.100.2", "server_port": 1080],
                [
                    "type": "fallback",
                    "tag": "Failover",
                    "outbounds": ["US-Primary", "HK-Backup"],
                    "url": "https://www.gstatic.com/generate_204",
                    "interval": "180s",
                    "max_delay": 800,
                    "fail_times": 2,
                    "recover_times": 2,
                    "interrupt_exist_connections": true
                ]
            ],
            "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
            "route": ["find_process": true, "final": "Failover", "rules": [["action": "sniff"]]]
        ]
        let configBytes = try JSONSerialization.data(withJSONObject: configObj, options: [.prettyPrinted, .sortedKeys])
        let cfgURL = isolated.appendingPathComponent("fallback.jsonc")
        try configBytes.write(to: cfgURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        let corePin = NativeCodePin(binary: isolated.appendingPathComponent("sing-box"), sha256: manifest.coreSHA256, cdhash: String(repeating: "b", count: 40), requirement: "test-peer")
        let agentPin = NativeCodePin(binary: isolated.appendingPathComponent("agent"), sha256: manifest.workerSHA256 ?? String(repeating: "c", count: 64), cdhash: String(repeating: "d", count: 40), requirement: "test-service")
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: isolated,
                clientPin: corePin,
                agentPin: agentPin,
                transport: .init(
                    control: { req in try harness.control(req) },
                    pushRaw: { raw in try harness.pushRaw(raw) },
                    observe: { req in try harness.observe(req) }
                )
            )
        }

        await ws.start()
        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "fallback-live",
            origin: cfgURL.path,
            workDirectory: workDir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let started = await ws.tideway.ensurePureTUNConfigurationAndStart()
        #expect(started == true, "start failed: banner=\(ws.tideway.bannerMessage ?? "nil") runtime=\(ws.runtime.failure ?? "nil")")
        #expect(harness.checkCount == 1)

        // Connect live observation stream
        let client = try #require(ws.runtime.client)
        await ws.runtime.observation.connect(client)
        _ = await ws.runtime.observation.poll()
        #expect(ws.runtime.observation.live == true)
        #expect(ws.runtime.observation.groups.first(where: { $0.tag == "Failover" })?.selected == "US-Primary")

        // 1. Ephemeral Pin does NOT rewrite disk config!
        let bytesBeforePin = try #require(ws.editor.snapshot?.source.bytes)
        let savedRevBeforePin = ws.editor.snapshot?.revision.savedRevision
        await ws.tideway.selectNodeInGroup(groupTag: "Failover", memberTag: "HK-Backup")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == "HK-Backup")
        #expect(ws.editor.snapshot?.source.bytes == bytesBeforePin)
        #expect(ws.editor.snapshot?.revision.savedRevision == savedRevBeforePin)
        #expect(ws.tideway.projection.policyGroups.first(where: { $0.tag == "Failover" })?.members == ["US-Primary", "HK-Backup"])
        #expect(harness.selectOutboundCalls.last?.group == "Failover")
        #expect(harness.selectOutboundCalls.last?.outbound == "HK-Backup")

        // 2. Clicking already-pinned member restores auto fallback (sends "")
        await ws.tideway.selectNodeInGroup(groupTag: "Failover", memberTag: "HK-Backup")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == nil)
        #expect(harness.selectOutboundCalls.last?.group == "Failover")
        #expect(harness.selectOutboundCalls.last?.outbound == "")
        #expect(ws.runtime.observation.groups.first(where: { $0.tag == "Failover" })?.selected == "US-Primary")

        // 3. Explicit unpinFallbackGroup also clears pin
        await ws.tideway.selectNodeInGroup(groupTag: "Failover", memberTag: "HK-Backup")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == "HK-Backup")
        await ws.tideway.unpinFallbackGroup("Failover")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == nil)

        // 4. testPolicyGroup on .fallback runs dual-round connectivity probe without triggering redundant 3rd-round Clash URLTest
        await ws.tideway.testPolicyGroup("Failover")
        #expect(ws.tideway.nodeTestResults["US-Primary"]?.reachable == true)
        #expect(ws.tideway.nodeTestResults["HK-Backup"]?.reachable == true)
        #expect(!harness.urlTestCalls.contains("Failover"))

        // 5. promoteMemberToPrimary reorders #1, saves, hot-reloads via eligibleTUN, and clears pin
        await ws.tideway.selectNodeInGroup(groupTag: "Failover", memberTag: "HK-Backup")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == "HK-Backup")
        await ws.tideway.promoteMemberToPrimary(groupTag: "Failover", memberTag: "HK-Backup")
        #expect(ws.tideway.bannerMessage == nil, "promote banner: \(ws.tideway.bannerMessage ?? "")")
        #expect(ws.tideway.projection.policyGroups.first(where: { $0.tag == "Failover" })?.members == ["HK-Backup", "US-Primary"])
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == nil)
        #expect(harness.applyReloadModes.last == "eligibleTUN")
        #expect(harness.checkCount == 2)

        // 6. Core stop clears pinnedFallbackGroups
        await ws.tideway.selectNodeInGroup(groupTag: "Failover", memberTag: "US-Primary")
        #expect(ws.tideway.pinnedFallbackGroups["Failover"] == "US-Primary")
        await ws.tideway.stopEngine(confirmedOverride: true)
        #expect(ws.tideway.pinnedFallbackGroups.isEmpty)

        ws.tideway.watchdog.stopForTermination()
        await ws.cancelActiveWorkForClose()
    }
}
