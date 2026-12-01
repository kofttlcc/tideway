import Darwin
import Foundation
import Security
import Testing
import XiliuTestSupport
@testable import XiliuCore
@testable import XiliuNativeDocument
@testable import XiliuNativeTransport

private enum V20TransportFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v20-transport", label: label)
    }

    static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }

    static func builtScriptWorkerURL() throws -> URL {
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
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/spm-overhaul/out/Products/Debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/swift-scratch-default/out/Products/Debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/swift-scratch-default/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/swift-scratch/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(URL(fileURLWithPath: "/tmp/xiliu-shared-scratch/scratch/arm64-apple-macosx/debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/debug/ScriptWorker"))
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw XiliuError.unavailable("ScriptWorker built binary not found")
    }

    static func prepareSandboxedWorkerPin(in dir: URL) throws -> NativeCodePin {
        let built = try builtScriptWorkerURL()
        let entitlements = repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let (_, binary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: built,
            entitlements: entitlements,
            into: dir
        )
        return try NativeCodePin.inspect(binary)
    }

    static func makeScriptDefinition(
        id: UUID = UUID(),
        name: String,
        source: String,
        type: String = "generic",
        eventName: String? = nil,
        panel: Bool = false,
        panelName: String? = nil
    ) throws -> (record: NativeScriptRecord, version: NativeScriptVersion, definition: NativeScriptDefinition, bytes: Data) {
        let bytes = Data(source.utf8)
        let sourceRef = NativeModuleSourceRef(origin: "https://example.invalid/\(name).js", role: "nativeScriptSource", bytes: bytes)
        var options = NativeScriptOptions()
        options.type = type
        options.eventName = eventName
        options.timeout = 10
        if panel {
            var auto = NativeScriptAutomationOptions()
            auto.panel = true
            auto.panelInterval = 300
            auto.presentation = NativeScriptPanelPresentation(name: panelName ?? name)
            options.automation = auto
        }
        let version = NativeScriptVersion(
            source: sourceRef,
            options: options,
            dependencyDigest: NativeWire.digest(Data("deps-\(name)".utf8))
        )
        var record = NativeScriptRecord(id: id, name: name, origin: sourceRef.origin, version: version)
        record.activation = NativeScriptActivation(versionID: version.id, definitionDigest: try version.definitionDigest)
        let definition = try NativeScriptDefinition(record: record, version: version)
        return (record, version, definition, bytes)
    }

    static func makeBinding(documentID: UUID = UUID(), savedRevision: UInt64 = 1) -> NativeScriptBinding {
        let zeroDigest = String(repeating: "a", count: 64)
        let revision = NativeRuntimeRevision(
            documentID: documentID,
            savedRevision: savedRevision,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: zeroDigest,
            sidecarDigest: zeroDigest,
            assetBaseDigest: zeroDigest
        )
        return NativeScriptBinding(
            snapshotID: UUID(),
            workerID: UUID(),
            revision: revision,
            sourceDigest: zeroDigest,
            manifestDigest: String(repeating: "b", count: 64)
        )
    }

    static func sealSource(_ bytes: Data, definition: NativeScriptDefinition, into owner: NativeScriptOwner) async throws {
        var begin = NativeScriptRequest("begin")
        begin.definition = definition
        let beginReply = await owner.handle(begin)
        #expect(beginReply.code == nil, "begin failed: \(beginReply.code ?? "") \(beginReply.message ?? "")")

        var offset = 0
        while offset < bytes.count {
            let end = min(bytes.count, offset + 32768)
            var input = NativeScriptRequest("input")
            input.runID = begin.id
            input.offset = offset
            input.data = bytes.subdata(in: offset..<end)
            let inReply = await owner.handle(input)
            #expect(inReply.code == nil, "input failed: \(inReply.code ?? "")")
            offset = end
        }

        var seal = NativeScriptRequest("seal")
        seal.runID = begin.id
        let sealReply = await owner.handle(seal)
        #expect(sealReply.code == nil && sealReply.complete == true, "seal failed: \(sealReply.code ?? "")")
    }

    static func waitUntilFinished(runID: UUID, on owner: NativeScriptOwner, requireJoined: Bool = false) async throws -> NativeScriptReply {
        let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        var lastReply: NativeScriptReply?
        while DispatchTime.now().uptimeNanoseconds < deadline {
            var q = NativeScriptRequest("query")
            q.runID = runID
            let reply = await owner.handle(q)
            lastReply = reply
            if reply.receipt?.finishedAt != nil, (!requireJoined || reply.joined) {
                return reply
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        throw XiliuError.unavailable("timeout waiting for \(runID); lastReply=\(String(describing: lastReply))")
    }
}

@Suite("V20 Transport, NativeScriptOwner, CodePin, ReloadEligibility & CoreWorkerSession Tests", .serialized)
struct V20TransportHotReloadAndScriptTests {
    @Test("NativeScriptOwner sustains >300 consecutive runs without 256 cap, prunes receipts <= 128 with EncryptedValues + script-rpc cleanup")
    func scriptOwnerHighVolumeRunsAndSynchronizedPruning() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("script-owner-320")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let workerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: dir)

        let owner = try await NativeScriptOwner(
            root: dirPin,
            pin: workerPin,
            validate: { _ in },
            control: { _, _ in Data("{\"ok\":true}".utf8) }
        )
        let (_, _, definition, bytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "fast-echo",
            source: #"$done({ ok: true, id: ($script && $script.sessionID) || "" });"#
        )
        try await V20TransportFixtures.sealSource(bytes, definition: definition, into: owner)

        let totalRuns = 320
        var runIDs: [UUID] = []
        runIDs.reserveCapacity(totalRuns)

        // Dispatch in pairs matching NativeScriptOwner's 2-slot active concurrency budget.
        var index = 0
        while index < totalRuns {
            let batchCount = min(2, totalRuns - index)
            var batchIDs: [UUID] = []
            for _ in 0..<batchCount {
                let runID = UUID()
                var runReq = NativeScriptRequest("run")
                runReq.definition = definition
                runReq.mock = true
                runReq.runID = runID
                let admitted = await owner.handle(runReq)
                #expect(admitted.code == nil && admitted.complete == true, "run \(index) rejected: \(admitted.code ?? "") \(admitted.message ?? "")")
                #expect(admitted.receipt != nil)
                batchIDs.append(runID)
                runIDs.append(runID)
                index += 1
            }
            for runID in batchIDs {
                let done = try await V20TransportFixtures.waitUntilFinished(runID: runID, on: owner)
                #expect(done.receipt?.status == "success", "run status was \(done.receipt?.status ?? "nil")")
            }
        }

        // Wait until the final execute() finishes clearing tasks/script-rpc and pruning receipts.
        var queryAllReply: NativeScriptReply?
        let joinDeadline = DispatchTime.now().uptimeNanoseconds + 5_000_000_000
        while DispatchTime.now().uptimeNanoseconds < joinDeadline {
            let q = await owner.handle(NativeScriptRequest("query"))
            if q.joined {
                queryAllReply = q
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        let allQuery = try #require(queryAllReply)
        #expect(allQuery.runIDs.count == 128)
        let retainedSet = Set(allQuery.runIDs)

        let runsFile = ownerRoot.appendingPathComponent("native-script-runs.json")
        let persistedReceipts = try JSONDecoder().decode([NativeScriptRunReceipt].self, from: Data(contentsOf: runsFile))
        #expect(persistedReceipts.count == 128)
        #expect(Set(persistedReceipts.map(\.id)) == retainedSet)

        // Old evicted receipts and their EncryptedValues entries must both be removed.
        let vault = PrivateFileVault(file: ownerRoot.appendingPathComponent("native-script-vault-v1.json"))
        let resultsStore = EncryptedValues(file: ownerRoot.appendingPathComponent("native-script-results.encrypted.json"), vault: vault)
        for evictedID in runIDs.prefix(10) {
            #expect(!retainedSet.contains(evictedID))
            #expect(try resultsStore.read("result-" + evictedID.uuidString) == nil)
            #expect(try resultsStore.read("logs-" + evictedID.uuidString) == nil)
        }
        let newestID = try #require(runIDs.last)
        #expect(retainedSet.contains(newestID))
        #expect(try resultsStore.read("result-" + newestID.uuidString) != nil)

        let rpcDir = ownerRoot.appendingPathComponent("script-rpc", isDirectory: true)
        let remainingRPCEntries = (try? FileManager.default.contentsOfDirectory(atPath: rpcDir.path)) ?? []
        #expect(remainingRPCEntries.isEmpty)

        #expect(await owner.retire() == true)
    }

    @Test("NativeScriptOwner runs execute -> values.write -> panelResult decode path and forwards notifications to drainPendingNotifications")
    func scriptOwnerPanelDecodeAndNotificationDrain() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("script-owner-panel-notify")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let workerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: dir)

        let owner = try await NativeScriptOwner(
            root: dirPin,
            pin: workerPin,
            validate: { _ in },
            control: { _, _ in Data("{\"ok\":true}".utf8) }
        )
        let binding = V20TransportFixtures.makeBinding()

        // 1. Valid panel script that also invokes $notification.post
        let goodJS = #"""
        const n = $notification.post("面板通知標題", "通知副標", "通知內文");
        $done({
          title: "面板標題",
          content: "狀態:" + (n && n.presentation),
          style: "good",
          icon: "bolt.fill",
          "icon-color": "#34C759"
        });
        """#
        let (_, _, goodDef, goodBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "panel-good",
            source: goodJS,
            type: "generic",
            panel: true,
            panelName: "panel-good"
        )
        try await V20TransportFixtures.sealSource(goodBytes, definition: goodDef, into: owner)

        var activateGood = NativeScriptRequest("activate")
        activateGood.definition = goodDef
        activateGood.binding = binding
        let actGoodReply = await owner.handle(activateGood)
        #expect(actGoodReply.code == nil && actGoodReply.complete == true)

        var pressGood = NativeScriptRequest("panels")
        pressGood.panelOpen = false
        pressGood.sourceID = goodDef.sourceID
        let pressGoodReply = await owner.handle(pressGood)
        #expect(pressGoodReply.code == nil)
        let pressGoodRuns = (pressGoodReply.automation?.active ?? []) + (pressGoodReply.automation?.pending ?? [])
        let goodRunID = try #require(pressGoodRuns.first(where: { $0.scriptID == goodDef.sourceID })?.runID)

        let goodDone = try await V20TransportFixtures.waitUntilFinished(runID: goodRunID, on: owner, requireJoined: true)
        #expect(goodDone.receipt?.status == "success")

        let panelsReply = await owner.handle(NativeScriptRequest("panels"))
        let panel = try #require(panelsReply.panels.first(where: { $0.scriptID == goodDef.sourceID }))
        #expect(panel.title == "面板標題")
        #expect(panel.content == "狀態:forwarded")
        #expect(panel.style == "good")
        #expect(panel.icon == "bolt.fill")
        #expect(panel.iconColor == "#34C759")
        #expect(panel.freshness == .fresh)

        let drained = await owner.drainPendingNotifications()
        #expect(drained.count == 1)
        #expect(drained[0].title == "面板通知標題")
        #expect(drained[0].subtitle == "通知副標")
        #expect(drained[0].body == "通知內文")
        #expect(drained[0].category == "script")
        #expect(await owner.drainPendingNotifications().isEmpty)

        // 2. Malformed panel result fails panelResult decode cleanly without losing receipt
        let badPanelJS = #"$done({ title: 123, content: "bad" });"#
        let (_, _, badDef, badBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "panel-bad",
            source: badPanelJS,
            type: "generic",
            panel: true,
            panelName: "panel-bad"
        )
        try await V20TransportFixtures.sealSource(badBytes, definition: badDef, into: owner)

        var activateBad = NativeScriptRequest("activate")
        activateBad.definition = badDef
        activateBad.binding = binding
        let actBadReply = await owner.handle(activateBad)
        #expect(actBadReply.code == nil && actBadReply.complete == true)

        var pressBad = NativeScriptRequest("panels")
        pressBad.panelOpen = false
        pressBad.sourceID = badDef.sourceID
        let pressBadReply = await owner.handle(pressBad)
        #expect(pressBadReply.code == nil)
        let pressBadRuns = (pressBadReply.automation?.active ?? []) + (pressBadReply.automation?.pending ?? [])
        let badRunID = try #require(pressBadRuns.first(where: { $0.scriptID == badDef.sourceID })?.runID)

        let badDone = try await V20TransportFixtures.waitUntilFinished(runID: badRunID, on: owner, requireJoined: true)
        #expect(badDone.receipt?.status == "panelResultRejected")

        #expect(await owner.retire() == true)
    }

    @Test("B2 NativeCodePin stat-fingerprint revalidation hits cache when unchanged and detects file mutation, symlink, or re-sign")
    func codePinStatFingerprintRevalidation() throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("b2-codepin")
        defer { try? FileManager.default.removeItem(at: dir) }

        let binA = dir.appendingPathComponent("worker-bin")
        let sourceWorker = V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker")
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: sourceWorker,
            identifier: "local.xiliu.test.pin",
            options: "runtime",
            to: binA
        )
        let pin = try NativeCodePin.inspect(binA)

        // 1. Unchanged file passes cached stat fingerprint fast path
        try pin.revalidate()

        // 2. Re-copy same bytes (new inode/ctime, identical sha256 + cdhash) still passes fallback inspect
        let copyTmp = dir.appendingPathComponent("worker-copy")
        try V20TransportFixtures.copyExecutable(binA, to: copyTmp)
        try FileManager.default.removeItem(at: binA)
        try FileManager.default.moveItem(at: copyTmp, to: binA)
        try pin.revalidate()

        // 3. Re-signing with altered identifier/CDHash immediately fails with identityMismatch
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: sourceWorker,
            identifier: "local.xiliu.test.pin.mutated",
            options: "runtime",
            to: binA
        )
        var resignedFailed = false
        do {
            try pin.revalidate()
        } catch let failure as NativeRuntimeFailure {
            resignedFailed = failure.code == "identityMismatch"
        }
        #expect(resignedFailed == true)

        // 4. Replacing binary with different content fails
        let otherBinary = try V20TransportFixtures.builtScriptWorkerURL()
        try FileManager.default.removeItem(at: binA)
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: otherBinary,
            identifier: "local.xiliu.test.pin",
            options: "runtime",
            to: binA
        )
        #expect(throws: (any Error).self) {
            try pin.revalidate()
        }

        // 5. Replacing binary with symlink fails
        let realTarget = dir.appendingPathComponent("real-target")
        try APFSCoWTestSupport.stageAdHocSignedBinary(
            from: sourceWorker,
            identifier: "local.xiliu.test.pin",
            options: "runtime",
            to: realTarget
        )
        let symlinkPin = try NativeCodePin.inspect(realTarget)
        let linkPath = dir.appendingPathComponent("sym-worker")
        try FileManager.default.createSymbolicLink(at: linkPath, withDestinationURL: realTarget)
        let symPin = NativeCodePin(
            binary: linkPath,
            sha256: symlinkPin.sha256,
            cdhash: symlinkPin.cdhash,
            requirement: symlinkPin.requirement,
            statFingerprint: NativeFileStatFingerprint.capture(realTarget)
        )
        #expect(throws: (any Error).self) {
            try symPin.revalidate()
        }
    }

    @Test("C1 NativeReloadEligibility evaluates in-place reload vs fullRestart for all TUN and listener mutations")
    func reloadEligibilityUnitMatrix() throws {
        let dirPin = NativeDirectoryPin(path: "/tmp", device: 1, inode: 2)
        let pinSHA = String(repeating: "a", count: 64)
        let manifestDigest = String(repeating: "m", count: 64)
        let listeners = [
            NativeListenerExpectation(port: 7890, udp: false, ipv6: false),
            NativeListenerExpectation(port: 7890, udp: true, ipv6: false),
        ]

        let tunRuntime = NativeReloadRuntimeState(
            workerRunning: true,
            workerReady: true,
            workerKind: .tunWorker,
            workerPinSHA256: pinSHA,
            corePinSHA256: pinSHA,
            effectiveManifestDigest: manifestDigest,
            manifestDigest: manifestDigest,
            effectiveDirectory: dirPin,
            nextDirectory: dirPin,
            effectiveListeners: listeners,
            nextListeners: listeners
        )
        let nonTUNRuntime = NativeReloadRuntimeState(
            workerRunning: true,
            workerReady: true,
            workerKind: .coreWorkerSession,
            workerPinSHA256: pinSHA,
            corePinSHA256: pinSHA,
            effectiveManifestDigest: manifestDigest,
            manifestDigest: manifestDigest,
            effectiveDirectory: dirPin,
            nextDirectory: dirPin,
            effectiveListeners: listeners,
            nextListeners: listeners
        )

        func makeConfig(
            includeTUN: Bool = true,
            address: [String] = ["172.16.0.1/30"],
            mtu: Int = 9000,
            stack: String = "system",
            autoRoute: Bool = true,
            strictRoute: Bool = true,
            mixedPort: Int = 7890,
            clashController: String? = "127.0.0.1:9090",
            v2rayListen: String? = nil,
            servicePort: Int? = nil,
            dnsHijackPortRule: Bool = true,
            fakeIPRange: String? = "198.18.0.0/15",
            outboundServer: String = "198.51.100.1",
            comment: String = "// base comment\n"
        ) throws -> Data {
            var inbounds: [[String: Any]] = [
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort]
            ]
            if includeTUN {
                inbounds.append([
                    "type": "tun",
                    "tag": "tun-in",
                    "address": address,
                    "mtu": mtu,
                    "stack": stack,
                    "auto_route": autoRoute,
                    "strict_route": strictRoute,
                ])
            }
            var experimental: [String: Any] = [:]
            if let clashController {
                experimental["clash_api"] = ["external_controller": clashController]
            }
            if let v2rayListen {
                experimental["v2ray_api"] = ["listen": v2rayListen]
            }
            var rules: [[String: Any]] = [["action": "sniff"]]
            if dnsHijackPortRule {
                rules.append(["protocol": "dns", "action": "hijack-dns"])
            }
            var obj: [String: Any] = [
                "inbounds": inbounds,
                "outbounds": [
                    ["type": "socks", "tag": "proxy", "server": outboundServer, "server_port": 443],
                    ["type": "direct", "tag": "DIRECT"],
                ],
                "route": [
                    "rules": rules,
                    "final": "DIRECT",
                    "find_process": true,
                ],
                "experimental": experimental,
            ]
            if let fakeIPRange {
                obj["dns"] = [
                    "servers": [
                        ["tag": "fakeip-dns", "type": "fakeip", "inet4_range": fakeIPRange]
                    ]
                ]
            }
            if let servicePort {
                obj["services"] = [["type": "derp", "tag": "derp-s", "listen": "127.0.0.1", "listen_port": servicePort]]
            }
            let jsonData = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
            return Data((comment + String(decoding: jsonData, as: UTF8.self)).utf8)
        }

        let baseTUN = try makeConfig()
        let editedOutboundsTUN = try makeConfig(outboundServer: "203.0.113.99", comment: "// edited comment\n")
        let decisionTUN = NativeReloadEligibility.evaluate(old: baseTUN, new: editedOutboundsTUN, runtime: tunRuntime)
        #expect(decisionTUN == .eligible(isTUN: true))

        let baseNonTUN = try makeConfig(includeTUN: false)
        let editedNonTUN = try makeConfig(includeTUN: false, outboundServer: "203.0.113.88")
        let decisionNonTUN = NativeReloadEligibility.evaluate(old: baseNonTUN, new: editedNonTUN, runtime: nonTUNRuntime)
        #expect(decisionNonTUN == .eligible(isTUN: false))

        // Mutating each TUN takeover field or listener forces .fullRestart
        let tunMutations: [(String, Data)] = [
            ("address", try makeConfig(address: ["172.16.8.1/30"])),
            ("mtu", try makeConfig(mtu: 1500)),
            ("stack", try makeConfig(stack: "gvisor")),
            ("auto_route", try makeConfig(autoRoute: false)),
            ("strict_route", try makeConfig(strictRoute: false)),
            ("dnsHijack", try makeConfig(dnsHijackPortRule: false)),
            ("fakeIPRange", try makeConfig(fakeIPRange: "198.19.0.0/16")),
            ("inboundPort", try makeConfig(mixedPort: 7891)),
            ("clashAPI", try makeConfig(clashController: "127.0.0.1:9091")),
            ("v2rayAPI", try makeConfig(v2rayListen: "127.0.0.1:10085")),
            ("servicePort", try makeConfig(servicePort: 10443)),
        ]
        for (label, mutated) in tunMutations {
            let decision = NativeReloadEligibility.evaluate(old: baseTUN, new: mutated, runtime: tunRuntime)
            #expect(!decision.isEligible, "expected .fullRestart for \(label), got \(decision)")
        }

        // Listener expectation mismatch on runtime forces .fullRestart
        var changedExpectation = tunRuntime
        changedExpectation.nextListeners = [NativeListenerExpectation(port: 7891, udp: false, ipv6: false)]
        #expect(!NativeReloadEligibility.evaluate(old: baseTUN, new: baseTUN, runtime: changedExpectation).isEligible)
    }

    @Test("C4 CoreWorkerSession.reloadAndAwaitReady swaps Box in-place (boxCreations==2, boxCloses==1, same PID) and preserves Box on invalid config")
    func coreWorkerSessionReloadAndFailurePreservation() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("c4-coreworker-reload")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box")
        )
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let workerPin = try #require(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents))
        let dirPin = try NativeFiles.directory(workDir)

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let port = try CoreNetworkHelpers.availablePort()
        let makeConfig: (String, String) throws -> Data = { logLevel, outboundTag in
            try JSONSerialization.data(withJSONObject: [
                "log": ["level": logLevel],
                "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": port]],
                "outbounds": [["type": "direct", "tag": outboundTag]],
                "route": ["find_process": true, "final": outboundTag]
            ])
        }
        let config1 = try makeConfig("warn", "DIRECT-1")
        let config2 = try makeConfig("error", "DIRECT-2")
        let expectedListeners = [
            NativeListenerExpectation(port: UInt16(port), udp: false, ipv6: false),
        ]

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: sv[1])
        defer { Task { _ = await session.stop() } }

        let startReceipt = try await session.startAndAwaitReady(
            configuration: config1,
            workingDir: workDir.path,
            expectedListeners: expectedListeners,
            cancellation: NativeRuntimeCancellation()
        )
        let pidBefore = startReceipt.pid
        #expect(session.latestStatus?.boxCreations == 1)
        #expect(session.latestStatus?.boxCloses == 0)

        let reloadReceipt = try await session.reloadAndAwaitReady(
            configuration: config2,
            workingDir: workDir.path,
            expectedListeners: expectedListeners,
            cancellation: NativeRuntimeCancellation()
        )
        #expect(reloadReceipt.pid == pidBefore)
        #expect(reloadReceipt.ready == true)
        #expect(reloadReceipt.inputSHA256 == NativeWire.digest(config2))

        let statusAfter = try session.sendWire(method: "status", timeoutSeconds: 5)
        #expect(statusAfter.status.workerPID == Int(pidBefore))
        #expect(statusAfter.status.boxCreations == 2)
        #expect(statusAfter.status.boxCloses == 1)
        #expect(statusAfter.status.state == "running")
        #expect(statusAfter.status.sourceDigest == NativeWire.digest(config2))
        #expect(session.isHealthyRunning(digest: NativeWire.digest(config2), length: UInt64(config2.count)))
        #expect(session.probeEngineRunning(digest: NativeWire.digest(config2), length: UInt64(config2.count)))

        // Failed reload (invalid configuration) must throw while keeping existing running Box alive
        let invalidConfig = Data(#"{"inbounds":[{"type":"nonexistent-proto"}]}"#.utf8)
        var reloadFailed = false
        do {
            _ = try await session.reloadAndAwaitReady(
                configuration: invalidConfig,
                workingDir: workDir.path,
                expectedListeners: expectedListeners,
                cancellation: NativeRuntimeCancellation()
            )
        } catch {
            reloadFailed = true
        }
        #expect(reloadFailed == true)
        #expect(session.pid == pidBefore)
        #expect(session.running == true)
        #expect(session.probeEngineRunning(digest: NativeWire.digest(config2), length: UInt64(config2.count)))

        let stopped = await session.stop()
        #expect(stopped.reaped == true)
    }

    @Test("C3 NativeScriptOwner.canPreserveAcrossReload and rebindActiveScripts keep running scripts alive across binding updates")
    func scriptOwnerCanPreserveAndRebindAcrossReload() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("c3-rebind-scripts")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let workerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: dir)

        let docID = UUID()
        let binding1 = V20TransportFixtures.makeBinding(documentID: docID, savedRevision: 1)
        let binding2 = V20TransportFixtures.makeBinding(documentID: docID, savedRevision: 2)

        let owner = try await NativeScriptOwner(
            root: dirPin,
            pin: workerPin,
            validate: { _ in },
            control: { _, _ in Data("{\"ok\":true}".utf8) }
        )

        let js = #"setTimeout(() => { $done({ ok: true, state: "alive" }); }, 350);"#
        let (record, _, definition, bytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "c3-rebind-generic",
            source: js,
            type: "generic",
            panel: false
        )
        try await V20TransportFixtures.sealSource(bytes, definition: definition, into: owner)

        var activate = NativeScriptRequest("activate")
        activate.definition = definition
        activate.binding = binding1
        let actReply = await owner.handle(activate)
        #expect(actReply.code == nil && actReply.complete == true)

        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let matchingEntry = NativeScriptLifecycleEntry(choice: choice, bytes: bytes)
        #expect(await owner.canPreserveAcrossReload(entries: [matchingEntry]) == true)
        #expect(await owner.canPreserveAcrossReload(entries: []) == false)
        let tamperedEntry = NativeScriptLifecycleEntry(choice: choice, bytes: Data("console.log('tampered');".utf8))
        #expect(await owner.canPreserveAcrossReload(entries: [tamperedEntry]) == false)

        // Start a non-mock run under binding1, then rebind while it is still running.
        var runReq1 = NativeScriptRequest("run")
        runReq1.definition = definition
        runReq1.binding = binding1
        runReq1.mock = false
        let runReply1 = await owner.handle(runReq1)
        let runID1 = try #require(runReply1.admittedRunID)

        do {
            try await owner.rebindActiveScripts(to: binding2)
        } catch {
            let diag = await owner.handle(NativeScriptRequest("query"))
            Issue.record("rebindActiveScripts failed: \(error); query.automation=\(String(describing: diag.automation))")
            throw error
        }

        // In-flight run must complete without being cancelled/restarted by rebind.
        let completed1 = try await V20TransportFixtures.waitUntilFinished(runID: runID1, on: owner, requireJoined: true)
        #expect(completed1.receipt?.status == "success")

        // Stale binding1 is rejected after rebind; updated binding2 is accepted immediately.
        var staleRun = NativeScriptRequest("run")
        staleRun.definition = definition
        staleRun.binding = binding1
        staleRun.mock = false
        let staleReply = await owner.handle(staleRun)
        #expect(staleReply.code == "scriptNotEnabled")

        var freshRun = NativeScriptRequest("run")
        freshRun.definition = definition
        freshRun.binding = binding2
        freshRun.mock = false
        let freshReply = await owner.handle(freshRun)
        #expect(freshReply.code == nil)
        let runID2 = try #require(freshReply.admittedRunID)
        let completed2 = try await V20TransportFixtures.waitUntilFinished(runID: runID2, on: owner, requireJoined: true)
        #expect(completed2.receipt?.status == "success")

        #expect(await owner.retire() == true)
    }

    @Test("CoreWireFrameIO enforces deadlines on stalled readFrame and large >64KB AF_UNIX writeFrame, and round-trips SCM_RIGHTS + large payload")
    func coreWireFrameIODeadlineAndLargeWriteNonBlocking() async throws {
        // 1. Stalled readFrame on silent AF_UNIX socketpair must throw wireTimeout promptly.
        do {
            var sv: [Int32] = [-1, -1]
            #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
            defer {
                Darwin.close(sv[0])
                Darwin.close(sv[1])
            }
            let start = ContinuousClock.now
            var caughtCode: String?
            do {
                _ = try CoreWireFrameIO.readFrame(from: sv[0], deadline: .now() + .milliseconds(150))
            } catch let err as NativeRuntimeFailure {
                caughtCode = err.code
            }
            let elapsed = ContinuousClock.now - start
            #expect(caughtCode == "wireTimeout")
            #expect(elapsed < .seconds(2))
        }

        // 2. Large (>64KB, well above macOS 8KB AF_UNIX SO_SNDBUF) writeFrame on a blocking socket
        //    whose peer is NOT reading must throw wireTimeout promptly instead of deadlocking in send().
        do {
            var sv: [Int32] = [-1, -1]
            #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
            defer {
                Darwin.close(sv[0])
                Darwin.close(sv[1])
            }
            let largePayload = Data(repeating: 0x41, count: 131_072)
            let start = ContinuousClock.now
            var caughtCode: String?
            do {
                try CoreWireFrameIO.writeFrame(largePayload, to: sv[0], deadline: .now() + .milliseconds(200))
            } catch let err as NativeRuntimeFailure {
                caughtCode = err.code
            }
            let elapsed = ContinuousClock.now - start
            #expect(caughtCode == "wireTimeout")
            #expect(elapsed < .seconds(2))
        }

        // 3. Large (>64KB) writeFrame with attachingFD (SCM_RIGHTS) round-trips intact when peer reads.
        do {
            var sv: [Int32] = [-1, -1]
            var pipeFDs: [Int32] = [-1, -1]
            #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
            #expect(Darwin.pipe(&pipeFDs) == 0)
            defer {
                Darwin.close(sv[0])
                Darwin.close(sv[1])
                Darwin.close(pipeFDs[0])
                Darwin.close(pipeFDs[1])
            }
            let payload = Data((0..<70_000).map { UInt8($0 & 0xff) })
            let readerFD = sv[1]
            let readerTask = Task.detached {
                try CoreWireFrameIO.readFrame(from: readerFD, deadline: .now() + .seconds(5))
            }
            try CoreWireFrameIO.writeFrame(payload, to: sv[0], attachingFD: pipeFDs[0], deadline: .now() + .seconds(5))
            let received = try await readerTask.value
            #expect(received == payload)
        }
    }

    @Test("NativeScriptOwner preserved hot reload dispatches profile-reloaded repeatedly across multiple reloads while keeping guardrails")
    func scriptOwnerPreservedReloadDispatchesProfileReloadedRepeatedlyAndEnforcesGuardrails() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("preserved-dispatch-lifecycle")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let workerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: dir)

        let docID = UUID()
        let binding1 = V20TransportFixtures.makeBinding(documentID: docID, savedRevision: 1)
        let binding2 = V20TransportFixtures.makeBinding(documentID: docID, savedRevision: 2)
        let binding3 = V20TransportFixtures.makeBinding(documentID: docID, savedRevision: 3)

        let owner = try await NativeScriptOwner(
            root: dirPin,
            pin: workerPin,
            validate: { _ in },
            control: { _, _ in Data("{\"ok\":true}".utf8) }
        )

        let (record, _, definition, bytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "network-changed-lifecycle",
            source: #"$done({ ok: true, rev: 1 });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let entry = NativeScriptLifecycleEntry(choice: choice, bytes: bytes)

        // Initial cold start: lifetime starts as nil, restoreLifecycle + dispatchLifecycle(.engineStarted) arms lifetime != nil.
        try await owner.restoreLifecycle([entry], binding: binding1, operation: UUID())
        let startReply = try await owner.dispatchLifecycle(.engineStarted, eventID: UUID(), binding: binding1)
        #expect(startReply.complete == true)
        #expect(Set(startReply.activeSources) == [definition.sourceID])
        #expect(Set(startReply.automation?.enabled ?? []) == [definition.sourceID])

        // Preserved Hot Reload #1 with active automation lifetime != nil.
        #expect(await owner.canPreserveAcrossReload(entries: [entry]) == true)
        try await owner.rebindActiveScripts(to: binding2)
        let reloadReply1 = try await owner.dispatchLifecycle(
            .profileReloaded,
            eventID: UUID(),
            binding: binding2,
            allowActiveLifetime: true
        )
        #expect(reloadReply1.complete == true)
        #expect(Set(reloadReply1.activeSources) == [definition.sourceID])
        #expect(Set(reloadReply1.automation?.enabled ?? []) == [definition.sourceID])

        // Preserved Hot Reload #2 (repeat consecutive hot reload).
        let reloadOp2 = UUID()
        #expect(await owner.canPreserveAcrossReload(entries: [entry]) == true)
        try await owner.rebindActiveScripts(to: binding3)
        let reloadReply2 = try await owner.dispatchLifecycle(
            .profileReloaded,
            eventID: reloadOp2,
            binding: binding3,
            allowActiveLifetime: true
        )
        #expect(reloadReply2.complete == true)
        #expect(Set(reloadReply2.activeSources) == [definition.sourceID])
        #expect(Set(reloadReply2.automation?.enabled ?? []) == [definition.sourceID])

        // Guardrail 1: allowActiveLifetime == false still rejects when lifetime != nil.
        var disallowedCode: String?
        do {
            _ = try await owner.dispatchLifecycle(.profileReloaded, eventID: UUID(), binding: binding3, allowActiveLifetime: false)
        } catch let err as NativeRuntimeFailure {
            disallowedCode = err.code
        }
        #expect(disallowedCode == "lifecycleRetired")

        // Guardrail 2: .engineStarted still rejects when allowActiveLifetime == true and lifetime != nil.
        var wrongTriggerCode: String?
        do {
            _ = try await owner.dispatchLifecycle(.engineStarted, eventID: UUID(), binding: binding3, allowActiveLifetime: true)
        } catch let err as NativeRuntimeFailure {
            wrongTriggerCode = err.code
        }
        #expect(wrongTriggerCode == "lifecycleRetired")

        // Guardrail 3: Duplicate eventID is rejected with lifecycleDispatchUnknown (never replayed).
        var duplicateCode: String?
        do {
            _ = try await owner.dispatchLifecycle(.profileReloaded, eventID: reloadOp2, binding: binding3, allowActiveLifetime: true)
        } catch let err as NativeRuntimeFailure {
            duplicateCode = err.code
        }
        #expect(duplicateCode == "lifecycleDispatchUnknown")

        #expect(await owner.retire() == true)
    }

    @Test("NativeRuntimeOwner preserves active scripts across repeated in-place hot reloads (including adding an Aether node) without lifecyclePreparationRetained")
    func runtimeOwnerPreservesActiveScriptsAcrossRepeatedInPlaceHotReloadsIncludingAetherOutbound() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try V20TransportFixtures.makeIsolatedTempDir("runtime-owner-preserved-aether")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        let scriptRoot = dir.appendingPathComponent("script-root", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scriptRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let bundledCore = resources.appendingPathComponent("native-sing-box")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box"),
            to: bundledCore
        )
        let scriptWorkerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: resources)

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
            scriptWorkerSHA256: scriptWorkerPin.sha256
        )
        let workPin = try NativeFiles.directory(workDir)
        let scriptRootPin = try NativeFiles.directory(scriptRoot)

        let owner = NativeRuntimeOwner(
            manifest: manifest,
            corePin: corePin,
            compositionContents: contents
        )
        var terminated = false
        defer {
            if !terminated {
                Task { _ = await owner.terminate() }
            }
        }

        let sessionID = UUID()
        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: getpid(),
            effectiveUID: geteuid(),
            peerRequirement: "test-peer",
            serviceRequirement: "test-service"
        )

        var helloReq = NativeControl("hello", sessionID: sessionID)
        helloReq.manifestDigest = manifest.manifestDigest
        let helloReceipt = await owner.control(helloReq, identity: identity)
        #expect(helloReceipt.successful == true)

        let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "hot-reload-preserved-event",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let choiceBytes = try NativeWire.canonical(choice)
        let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
        try item.verify()
        let docID = UUID()
        let mixedPort = try CoreNetworkHelpers.availablePort()

        func makeConfigJSON(extraOutbounds: [[String: Any]]) throws -> Data {
            var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct-1"]]
            outbounds.append(contentsOf: extraOutbounds)
            let obj: [String: Any] = [
                "log": ["level": "warn"],
                "inbounds": [
                    [
                        "type": "mixed",
                        "tag": "mixed-in",
                        "listen": "127.0.0.1",
                        "listen_port": Int(mixedPort)
                    ]
                ],
                "outbounds": outbounds,
                "route": [
                    "find_process": true,
                    "final": "direct-1"
                ]
            ]
            return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        }

        func runCycle(savedRevision: UInt64, extraOutbounds: [[String: Any]], expectedReloadMode: String?) async throws -> NativeRuntimeReceipt {
            let configData = try makeConfigJSON(extraOutbounds: extraOutbounds)
            let configDigest = NativeWire.digest(configData)
            let revision = NativeRuntimeRevision(
                documentID: docID,
                savedRevision: savedRevision,
                draftGeneration: savedRevision,
                identityGeneration: 1,
                sourceDigest: configDigest,
                sidecarDigest: configDigest,
                assetBaseDigest: configDigest
            )
            var descriptor = NativeSnapshotDescriptor(
                revision: revision,
                byteCount: UInt64(configData.count),
                sourceDigest: configDigest,
                coreDigest: configDigest,
                coreManifestDigest: manifest.manifestDigest,
                directory: workPin,
                assets: [],
                listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
            )
            descriptor.resources = []
            descriptor.coreOutputs = []

            let parentOpID = UUID()
            let transferID = UUID()
            var beginUpload = NativeControl("beginUpload", sessionID: sessionID, operationID: parentOpID)
            beginUpload.declaredDigest = descriptor.fingerprint
            #expect((await owner.control(beginUpload, identity: identity)).successful == true)

            var begin = NativeControl("begin", sessionID: sessionID)
            begin.parentOperationID = parentOpID
            begin.transferID = transferID
            begin.descriptor = descriptor
            #expect((await owner.control(begin, identity: identity)).successful == true)

            let frame = NativeChunkFrame(transferID: transferID, operationID: begin.operationID, sessionID: sessionID, offset: 0, payload: configData)
            #expect((await owner.push(try frame.encoded(), identity: identity)).successful == true)

            var seal = NativeControl("seal", sessionID: sessionID)
            seal.parentOperationID = parentOpID
            seal.transferID = transferID
            let sealReceipt = await owner.control(seal, identity: identity)
            #expect(sealReceipt.successful == true)
            let snapshotID = try #require(sealReceipt.snapshotID)

            var check = NativeControl("check", sessionID: sessionID)
            check.snapshotID = snapshotID
            check.expectedRevision = revision
            let checkReceipt = await owner.control(check, identity: identity)
            #expect(checkReceipt.successful == true && checkReceipt.stage == "checked")

            let applyOpID = UUID()
            let header = try NativeScriptLifecycleHeader(
                operation: applyOpID,
                snapshot: snapshotID,
                revision: revision,
                manifest: manifest.manifestDigest,
                items: [item]
            )
            var prepReq = NativeScriptRequest("prepareLifecycle")
            prepReq.root = scriptRootPin
            prepReq.data = try NativeWire.canonical(header)
            var prepCtrl = NativeControl("scripts", sessionID: sessionID)
            prepCtrl.script = prepReq
            let prepReceipt = await owner.control(prepCtrl, identity: identity)
            #expect(prepReceipt.successful == true && prepReceipt.script?.code == nil && prepReceipt.script?.complete == true,
                    "rev \(savedRevision) prepareLifecycle failed: \(prepReceipt.script?.code ?? prepReceipt.code ?? "")")

            var itemBeginReq = NativeScriptRequest("lifecycleItemBegin")
            itemBeginReq.root = scriptRootPin
            itemBeginReq.data = try NativeWire.canonical(NativeScriptLifecycleItemHeader(preparationID: prepReq.id, index: 0, item: item))
            var itemBeginCtrl = NativeControl("scripts", sessionID: sessionID)
            itemBeginCtrl.script = itemBeginReq
            let itemBeginReceipt = await owner.control(itemBeginCtrl, identity: identity)
            #expect(itemBeginReceipt.successful == true && itemBeginReceipt.script?.nextOffset == 0)

            let blob = choiceBytes + scriptBytes
            var offset = 0
            while offset < blob.count {
                let end = min(blob.count, offset + 32768)
                var pageReq = NativeScriptRequest("lifecycleItemInput")
                pageReq.root = scriptRootPin
                pageReq.runID = itemBeginReq.id
                pageReq.offset = offset
                pageReq.data = blob.subdata(in: offset..<end)
                var pageCtrl = NativeControl("scripts", sessionID: sessionID)
                pageCtrl.script = pageReq
                let pageReceipt = await owner.control(pageCtrl, identity: identity)
                #expect(pageReceipt.successful == true && pageReceipt.script?.nextOffset == end)
                offset = end
            }

            var itemSealReq = NativeScriptRequest("lifecycleItemSeal")
            itemSealReq.root = scriptRootPin
            itemSealReq.runID = itemBeginReq.id
            var itemSealCtrl = NativeControl("scripts", sessionID: sessionID)
            itemSealCtrl.script = itemSealReq
            let itemSealReceipt = await owner.control(itemSealCtrl, identity: identity)
            #expect(itemSealReceipt.successful == true && itemSealReceipt.script?.complete == true)

            var commitReq = NativeScriptRequest("commitLifecycle")
            commitReq.root = scriptRootPin
            commitReq.runID = prepReq.id
            var commitCtrl = NativeControl("scripts", sessionID: sessionID)
            commitCtrl.script = commitReq
            let commitReceipt = await owner.control(commitCtrl, identity: identity)
            #expect(commitReceipt.successful == true && commitReceipt.script?.complete == true)

            var apply = NativeControl("apply", sessionID: sessionID, operationID: applyOpID)
            apply.snapshotID = snapshotID
            apply.expectedRevision = revision
            let applyReceipt = await owner.control(apply, identity: identity)
            #expect(applyReceipt.successful == true && applyReceipt.stage == "effective",
                    "rev \(savedRevision) apply failed: \(applyReceipt.code ?? "") \(applyReceipt.message ?? "")")
            if let expectedReloadMode {
                #expect(applyReceipt.reloadMode == expectedReloadMode)
            }
            let scriptReply = try #require(applyReceipt.script)
            #expect(scriptReply.complete == true && scriptReply.code == nil,
                    "rev \(savedRevision) script reply failed: \(scriptReply.code ?? "") \(scriptReply.message ?? "")")
            let proofData = try #require(scriptReply.data)
            let proof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, proofData)
            #expect(proof.state == "dispatched")
            #expect(proof.count == 1)
            #expect(Set(proof.restoredSources) == [definition.sourceID])
            return applyReceipt
        }

        // Cycle 1: Initial start
        _ = try await runCycle(savedRevision: 1, extraOutbounds: [], expectedReloadMode: nil)

        // Cycle 2: First in-place hot reload (reproducing rev 44 in live logs)
        _ = try await runCycle(savedRevision: 2, extraOutbounds: [["type": "direct", "tag": "direct-2"]], expectedReloadMode: "inPlaceReload")

        // Cycle 3: Second in-place hot reload adding an Aether v2 outbound (reproducing user's exact scenario)
        _ = try await runCycle(
            savedRevision: 3,
            extraOutbounds: [
                ["type": "direct", "tag": "direct-2"],
                [
                    "type": "aether",
                    "tag": "Aether-1",
                    "server": "198.51.100.1",
                    "server_port": 8443,
                    "password": "aether-passphrase-sixteen-plus-chars",
                    "cipher": "chacha20-poly1305",
                    "disable_shaping": true
                ]
            ],
            expectedReloadMode: "inPlaceReload"
        )

        var queryReq = NativeScriptRequest("query")
        queryReq.root = scriptRootPin
        var queryCtrl = NativeControl("scripts", sessionID: sessionID)
        queryCtrl.script = queryReq
        let queryReceipt = await owner.control(queryCtrl, identity: identity)
        #expect(queryReceipt.successful == true && queryReceipt.script?.complete == true)
        #expect(Set(queryReceipt.script?.activeSources ?? []) == [definition.sourceID])
        #expect(Set(queryReceipt.script?.automation?.enabled ?? []) == [definition.sourceID])

        let stopReq = NativeControl("stop", sessionID: sessionID)
        let stopReceipt = await owner.control(stopReq, identity: identity)
        #expect(stopReceipt.successful == true && stopReceipt.childrenJoined == true)
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("CoreWorkerSession.stop(skipGracefulWireStop: true) bypasses 15s+10s wire RPCs on hung SIGSTOP child and joins arbiter cleanly")
    func coreWorkerSessionFastStopBypassesWireRPCsOnStoppedWorker() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("c4-fast-stop-sigstop")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box")
        )
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let workerPin = try #require(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents))
        let dirPin = try NativeFiles.directory(workDir)

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let port = try CoreNetworkHelpers.availablePort()
        let config = try JSONSerialization.data(withJSONObject: [
            "log": ["level": "warn"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": port]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ])
        let claim = try NativeCoreArbiter.shared.reserve(
            session: UUID(),
            instance: UUID(),
            generation: UUID(),
            backend: "native-core-worker-v1",
            ownerID: UUID()
        )
        let session = try CoreWorkerSession.spawn(
            workerPin: workerPin,
            directory: dirPin,
            originAgentFD: sv[1],
            claim: claim
        )
        var cleanedUp = false
        defer {
            if !cleanedUp {
                _ = Darwin.kill(session.pid, SIGKILL)
                Task { _ = await session.stop(skipGracefulWireStop: true) }
            }
        }

        _ = try await session.startAndAwaitReady(
            configuration: config,
            workingDir: workDir.path,
            expectedListeners: [NativeListenerExpectation(port: UInt16(port), udp: false, ipv6: false)],
            cancellation: NativeRuntimeCancellation()
        )
        #expect(session.running == true)

        // Freeze worker with SIGSTOP so wire RPC stop/shutdown would stall for 25s if not skipped.
        #expect(Darwin.kill(session.pid, SIGSTOP) == 0)

        let stopStart = ContinuousClock.now
        let receipt = await session.stop(skipGracefulWireStop: true)
        let elapsed = ContinuousClock.now - stopStart
        cleanedUp = true

        #expect(elapsed < .seconds(5))
        #expect(receipt.reaped == true)
        #expect(receipt.alive == false)
        #expect(session.cleanupConfirmed == true)
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("NativeTUNService caches verified check credentials with TTL/pin/stop invalidation and bounds diagnostic logs")
    func nativeTUNServiceVerifiedCheckCacheAndBoundedDiagnostics() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("tun-cache-diag")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let rootDir = dir.appendingPathComponent("tun-root", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let bundledCore = helpers.appendingPathComponent("sing-box")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box"),
            to: bundledCore
        )
        let corePin = try NativeCodePin.inspect(bundledCore)
        let manifest = NativeRuntimeManifest(
            serviceName: "local.xiliu.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        try NativeWire.canonical(manifest).write(to: resources.appendingPathComponent("NativeRuntime.json"))

        let diagURL = dir.appendingPathComponent("tun-diag.log")
        let service = try NativeTUNService(
            contents: contents,
            root: rootDir,
            core: corePin,
            diagnosticLogURL: diagURL,
            diagnosticLogMaxBytes: 1024
        )
        await service.recover()

        // 1. Verified check credential reuse & invalidation rules
        let t0 = Date(timeIntervalSince1970: 1_760_001_000)
        let digest = String(repeating: "a", count: 64)
        let sha = String(repeating: "b", count: 64)
        let cdhash = String(repeating: "c", count: 40)
        await service.recordVerifiedCheck(
            digest: digest,
            length: 512,
            workerSHA256: sha,
            workerCDHash: cdhash,
            workingDir: "/private/tmp/work-1",
            verifiedAt: t0
        )
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0) == true)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(120)) == true)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(120.1)) == false)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(-0.1)) == false)
        #expect(await service.canReuseVerifiedCheck(digest: String(repeating: "d", count: 64), length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(1)) == false)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 513, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(1)) == false)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-2", now: t0.addingTimeInterval(1)) == false)

        // Mismatched workerPin must clear cached entry for the original pin too
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: String(repeating: "e", count: 64), workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(1)) == false)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(1)) == false)

        await service.recordVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", verifiedAt: t0)
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(2)) == true)
        await service.shutdown()
        #expect(await service.canReuseVerifiedCheck(digest: digest, length: 512, workerSHA256: sha, workerCDHash: cdhash, workingDir: "/private/tmp/work-1", now: t0.addingTimeInterval(3)) == false)
        let stopLogText = String(decoding: try Data(contentsOf: diagURL), as: UTF8.self)
        #expect(stopLogText.contains("event=stop"))
        #expect(stopLogText.contains("outcome=ok"))

        // 2. Bounded diagnostic log keeps latest entries <= maxBytes and rejects unwritable paths silently
        for idx in 0..<40 {
            service.diagnosticLog.record(
                event: "reload",
                outcome: idx == 39 ? "failed" : "ok",
                durationMs: 10 + idx,
                code: idx == 39 ? "reloadTimeout" : nil,
                message: "cycle-\(idx)",
                stderrTail: "tail-marker-\(idx)"
            )
        }
        let diagData = try Data(contentsOf: diagURL)
        #expect(!diagData.isEmpty)
        #expect(diagData.count <= 1024)
        let diagText = String(decoding: diagData, as: UTF8.self)
        #expect(diagText.contains("cycle-39"))
        #expect(diagText.contains("tail-marker-39"))
        #expect(!diagText.contains("cycle-0"))

        let attrs = try FileManager.default.attributesOfItem(atPath: diagURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let unwritableLog = NativeTUNBoundedDiagnosticLog(url: URL(fileURLWithPath: "/dev/null/cannot-create/diag.log"))
        unwritableLog.record(event: "start", outcome: "failed", durationMs: 12, code: "test", message: "no throw")
    }

    @Test("V20.8 NativeScriptAutomationDriver reopens legacy v1 and volumeUUID bindings across APFS reboot st_dev shift and refreshes binding atomically")
    func v208ScriptAutomationDriverReopensAcrossAPFSRebootDeviceShiftAndRefreshesBinding() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("v208-reboot-driver-ok")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let currentVolumeUUID = NativeFiles.volumeUUID(for: ownerRoot)
        let markerURL = ownerRoot.appendingPathComponent("native-automation-binding-v1.json")
        let storeURL = ownerRoot.appendingPathComponent("native-automation-v1", isDirectory: true)

        let binding = V20TransportFixtures.makeBinding(documentID: UUID(), savedRevision: 1)
        let (_, _, definition, _) = try V20TransportFixtures.makeScriptDefinition(
            name: "v208-reboot-event",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )

        // 1. Initial creation populates native-automation-binding-v1.json (with volumeUUID) and writes checkpoints.
        let initialDriver = try NativeScriptAutomationDriver(
            root: dirPin,
            execute: { run in .init(identity: run.scriptHostIdentity, outcome: .completed, childTerminated: .yes, callbacksJoined: .yes) },
            cancel: { _ in },
            probe: { _, _, _ in (.yes, .yes) }
        )
        try await initialDriver.activate(definition, binding: binding, confirmation: UUID())
        let statusBeforeRetire = await initialDriver.status()
        #expect(statusBeforeRetire.checkpointSequence > 0)
        #expect(Set(statusBeforeRetire.enabled) == [definition.sourceID])
        #expect(await initialDriver.retire() == true)
        let statusAfterRetire = await initialDriver.status()
        let savedCheckpointSeq = statusAfterRetire.checkpointSequence
        #expect(savedCheckpointSeq >= statusBeforeRetire.checkpointSequence)

        let createdJSON = try #require(try JSONSerialization.jsonObject(with: try Data(contentsOf: markerURL)) as? [String: Any])
        #expect((createdJSON["version"] as? Int) == 1)
        #expect((createdJSON["volumeUUID"] as? String) == currentVolumeUUID)
        let originalOwnership = try #require(createdJSON["ownership"] as? [String: Any])

        let checkpointsBefore = try FileManager.default.contentsOfDirectory(atPath: storeURL.path)
            .filter { $0.hasPrefix("checkpoint-v1-") }
            .sorted()
        #expect(!checkpointsBefore.isEmpty)

        // 2. Simulate a legacy v1 binding file (no volumeUUID) after macOS APFS reboot reassigns st_dev.
        let shiftedDevice1 = dirPin.device &+ 2
        let legacyPayload: [String: Any] = [
            "version": 1,
            "root": [
                "path": dirPin.path,
                "device": shiftedDevice1,
                "inode": dirPin.inode
            ],
            "ownership": originalOwnership
        ]
        let legacyBytes = try JSONSerialization.data(withJSONObject: legacyPayload, options: [.sortedKeys])
        try DurableFile.write(legacyBytes, to: markerURL)

        let reopenedDriver1 = try NativeScriptAutomationDriver(
            root: dirPin,
            execute: { run in .init(identity: run.scriptHostIdentity, outcome: .completed, childTerminated: .yes, callbacksJoined: .yes) },
            cancel: { _ in },
            probe: { _, _, _ in (.yes, .yes) }
        )
        let reopenedStatus1 = await reopenedDriver1.status()
        #expect(reopenedStatus1.persistence == "ready")
        #expect(reopenedStatus1.checkpointSequence == savedCheckpointSeq)

        // Binding file must have been atomically refreshed with current st_dev and volumeUUID.
        let refreshedJSON1 = try #require(try JSONSerialization.jsonObject(with: try Data(contentsOf: markerURL)) as? [String: Any])
        let refreshedRoot1 = try #require(refreshedJSON1["root"] as? [String: Any])
        #expect((refreshedRoot1["device"] as? NSNumber)?.uint64Value == dirPin.device)
        #expect((refreshedRoot1["inode"] as? NSNumber)?.uint64Value == dirPin.inode)
        #expect((refreshedRoot1["path"] as? String) == dirPin.path)
        #expect((refreshedJSON1["volumeUUID"] as? String) == currentVolumeUUID)
        #expect(await reopenedDriver1.retire() == true)

        let checkpointsAfter = try FileManager.default.contentsOfDirectory(atPath: storeURL.path)
            .filter { $0.hasPrefix("checkpoint-v1-") }
            .sorted()
        #expect(checkpointsAfter.count >= checkpointsBefore.count)

        // 3. Simulate a second reboot when volumeUUID is already present and matches, while st_dev shifts again.
        if let currentVolumeUUID {
            let shiftedDevice2 = dirPin.device &+ 7
            let v1WithVolumePayload: [String: Any] = [
                "version": 1,
                "root": [
                    "path": dirPin.path,
                    "device": shiftedDevice2,
                    "inode": dirPin.inode
                ],
                "ownership": originalOwnership,
                "volumeUUID": currentVolumeUUID
            ]
            try DurableFile.write(try JSONSerialization.data(withJSONObject: v1WithVolumePayload, options: [.sortedKeys]), to: markerURL)

            let reopenedDriver2 = try NativeScriptAutomationDriver(
                root: dirPin,
                execute: { run in .init(identity: run.scriptHostIdentity, outcome: .completed, childTerminated: .yes, callbacksJoined: .yes) },
                cancel: { _ in },
                probe: { _, _, _ in (.yes, .yes) }
            )
            #expect(await reopenedDriver2.status().checkpointSequence >= savedCheckpointSeq)
            let refreshedJSON2 = try #require(try JSONSerialization.jsonObject(with: try Data(contentsOf: markerURL)) as? [String: Any])
            let refreshedRoot2 = try #require(refreshedJSON2["root"] as? [String: Any])
            #expect((refreshedRoot2["device"] as? NSNumber)?.uint64Value == dirPin.device)
            #expect((refreshedJSON2["volumeUUID"] as? String) == currentVolumeUUID)
            #expect(await reopenedDriver2.retire() == true)
        }
    }

    @Test("V20.8 NativeScriptAutomationDriver rejects tampered inode/path/volumeUUID/ownership without overwriting and unopened NativeScriptOwner.retire does not deadlock")
    func v208ScriptAutomationDriverRejectsTamperedIdentityAndRetireDoesNotDeadlockUnopenedOwner() async throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("v208-reboot-driver-neg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ownerRoot = dir.appendingPathComponent("owner", isDirectory: true)
        try FileManager.default.createDirectory(at: ownerRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dirPin = try NativeFiles.directory(ownerRoot)
        let currentVolumeUUID = NativeFiles.volumeUUID(for: ownerRoot)
        let markerURL = ownerRoot.appendingPathComponent("native-automation-binding-v1.json")

        // Strict single-process TOCTOU verify(_:) must STILL reject st_dev change.
        let shiftedPin = NativeDirectoryPin(path: dirPin.path, device: dirPin.device &+ 2, inode: dirPin.inode)
        var verifyCode: String?
        do {
            try NativeFiles.verify(shiftedPin)
        } catch let err as NativeRuntimeFailure {
            verifyCode = err.code
        }
        #expect(verifyCode == "assetChanged")
        #expect(NativeFiles.matchesPersistentDirectory(saved: shiftedPin, savedVolumeUUID: UUID().uuidString, current: dirPin, currentVolumeUUID: nil) == false)

        // Establish valid binding and store.
        let initialDriver = try NativeScriptAutomationDriver(
            root: dirPin,
            execute: { run in .init(identity: run.scriptHostIdentity, outcome: .completed, childTerminated: .yes, callbacksJoined: .yes) },
            cancel: { _ in },
            probe: { _, _, _ in (.yes, .yes) }
        )
        #expect(await initialDriver.retire() == true)

        let baseJSON = try #require(try JSONSerialization.jsonObject(with: try Data(contentsOf: markerURL)) as? [String: Any])
        let validOwnership = try #require(baseJSON["ownership"] as? [String: Any])

        func expectAutomationOwnershipRejection(payload: [String: Any], label: String) throws {
            let tamperedBytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            try DurableFile.write(tamperedBytes, to: markerURL)
            var thrownCode: String?
            do {
                _ = try NativeScriptAutomationDriver(
                    root: dirPin,
                    execute: { run in .init(identity: run.scriptHostIdentity, outcome: .completed, childTerminated: .yes, callbacksJoined: .yes) },
                    cancel: { _ in },
                    probe: { _, _, _ in (.yes, .yes) }
                )
            } catch let err as NativeRuntimeFailure {
                thrownCode = err.code
            }
            #expect(thrownCode == "automationOwnership", Comment(rawValue: "Expected automationOwnership for \(label), got \(String(describing: thrownCode))"))
            #expect(try Data(contentsOf: markerURL) == tamperedBytes, Comment(rawValue: "Tampered binding file must not be overwritten for \(label)"))
        }

        // Negative 1: Tampered inode
        try expectAutomationOwnershipRejection(
            payload: [
                "version": 1,
                "root": ["path": dirPin.path, "device": dirPin.device, "inode": dirPin.inode &+ 1],
                "ownership": validOwnership
            ],
            label: "tampered inode"
        )

        // Negative 2: Tampered path
        try expectAutomationOwnershipRejection(
            payload: [
                "version": 1,
                "root": ["path": dirPin.path + "-tampered", "device": dirPin.device, "inode": dirPin.inode],
                "ownership": validOwnership
            ],
            label: "tampered path"
        )

        // Negative 3: Tampered volumeUUID (different UUID)
        try expectAutomationOwnershipRejection(
            payload: [
                "version": 1,
                "root": ["path": dirPin.path, "device": dirPin.device, "inode": dirPin.inode],
                "ownership": validOwnership,
                "volumeUUID": UUID().uuidString
            ],
            label: "tampered volumeUUID"
        )

        // Negative 4: Tampered volumeUUID (empty string)
        try expectAutomationOwnershipRejection(
            payload: [
                "version": 1,
                "root": ["path": dirPin.path, "device": dirPin.device, "inode": dirPin.inode],
                "ownership": validOwnership,
                "volumeUUID": ""
            ],
            label: "empty volumeUUID"
        )

        // Negative 5: Tampered ownership capability
        var tamperedOwnershipPayload: [String: Any] = [
            "version": 1,
            "root": ["path": dirPin.path, "device": dirPin.device, "inode": dirPin.inode],
            "ownership": [
                "storeID": validOwnership["storeID"] ?? UUID().uuidString,
                "capability": UUID().uuidString
            ]
        ]
        if let currentVolumeUUID {
            tamperedOwnershipPayload["volumeUUID"] = currentVolumeUUID
        }
        try expectAutomationOwnershipRejection(payload: tamperedOwnershipPayload, label: "tampered ownership")

        // Anti-deadlock check: unopened NativeScriptOwner with zero active/in-flight/unjoined work
        // reports automationOwnership on query, leaves bad binding untouched, and retires cleanly (returns true).
        let workerPin = try V20TransportFixtures.prepareSandboxedWorkerPin(in: dir)
        let badMarkerBytesBefore = try Data(contentsOf: markerURL)
        let scriptOwner = try await NativeScriptOwner(
            root: dirPin,
            pin: workerPin,
            validate: { _ in },
            control: { _, _ in Data("{\"ok\":true}".utf8) }
        )
        let queryReply = await scriptOwner.handle(NativeScriptRequest("query"))
        #expect(queryReply.complete == false)
        #expect(queryReply.code == "automationOwnership")
        #expect(await scriptOwner.retire() == true)
        #expect(try Data(contentsOf: markerURL) == badMarkerBytesBefore)
    }

    // MARK: - M1.1 (F7) Lifecycle Deadlock & Empty Terminal Regression Tests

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

    private static func makeRuntimeOwnerHarness(
        label: String,
        withScriptWorker: Bool = true,
        tunTestingHooks: TUNOrchestratorClient.TestingHooks? = nil
    ) throws -> (
        dir: URL,
        workPin: NativeDirectoryPin,
        scriptRootPin: NativeDirectoryPin,
        manifest: NativeRuntimeManifest,
        owner: NativeRuntimeOwner,
        sessionID: UUID,
        identity: NativeConnectionIdentity
    ) {
        let dir = try V20TransportFixtures.makeIsolatedTempDir(label)
        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        let scriptRoot = dir.appendingPathComponent("script-root", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scriptRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let bundledCore = resources.appendingPathComponent("native-sing-box")
        try V20TransportFixtures.copyExecutable(
            V20TransportFixtures.repoRoot.appendingPathComponent("Vendor/xiliu-core-1.14.2/sing-box"),
            to: bundledCore
        )
        let scriptWorkerSHA: String?
        if withScriptWorker {
            scriptWorkerSHA = try V20TransportFixtures.prepareSandboxedWorkerPin(in: resources).sha256
        } else {
            scriptWorkerSHA = nil
        }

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
            scriptWorkerSHA256: scriptWorkerSHA
        )
        let workPin = try NativeFiles.directory(workDir)
        let scriptRootPin = try NativeFiles.directory(scriptRoot)
        let owner = NativeRuntimeOwner(
            manifest: manifest,
            corePin: corePin,
            compositionContents: contents,
            tunTestingHooks: tunTestingHooks
        )
        let sessionID = UUID()
        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: getpid(),
            effectiveUID: geteuid(),
            peerRequirement: "test-peer",
            serviceRequirement: "test-service"
        )
        return (dir, workPin, scriptRootPin, manifest, owner, sessionID, identity)
    }

    private static func uploadAndCheckConfig(
        owner: NativeRuntimeOwner,
        sessionID: UUID,
        identity: NativeConnectionIdentity,
        manifest: NativeRuntimeManifest,
        workPin: NativeDirectoryPin,
        docID: UUID,
        savedRevision: UInt64,
        configData: Data,
        listeners: [NativeListenerExpectation]
    ) async throws -> (snapshotID: UUID, revision: NativeRuntimeRevision) {
        let configDigest = NativeWire.digest(configData)
        let revision = NativeRuntimeRevision(
            documentID: docID,
            savedRevision: savedRevision,
            draftGeneration: savedRevision,
            identityGeneration: 1,
            sourceDigest: configDigest,
            sidecarDigest: configDigest,
            assetBaseDigest: configDigest
        )
        var descriptor = NativeSnapshotDescriptor(
            revision: revision,
            byteCount: UInt64(configData.count),
            sourceDigest: configDigest,
            coreDigest: configDigest,
            coreManifestDigest: manifest.manifestDigest,
            directory: workPin,
            assets: [],
            listeners: listeners
        )
        descriptor.resources = []
        descriptor.coreOutputs = []

        let parentOpID = UUID()
        let transferID = UUID()
        var beginUpload = NativeControl("beginUpload", sessionID: sessionID, operationID: parentOpID)
        beginUpload.declaredDigest = descriptor.fingerprint
        let beginUploadReceipt = await owner.control(beginUpload, identity: identity)
        #expect(beginUploadReceipt.successful == true)

        var begin = NativeControl("begin", sessionID: sessionID)
        begin.parentOperationID = parentOpID
        begin.transferID = transferID
        begin.descriptor = descriptor
        let beginReceipt = await owner.control(begin, identity: identity)
        #expect(beginReceipt.successful == true)

        let frame = NativeChunkFrame(transferID: transferID, operationID: begin.operationID, sessionID: sessionID, offset: 0, payload: configData)
        let pushReceipt = await owner.push(try frame.encoded(), identity: identity)
        #expect(pushReceipt.successful == true)

        var seal = NativeControl("seal", sessionID: sessionID)
        seal.parentOperationID = parentOpID
        seal.transferID = transferID
        let sealReceipt = await owner.control(seal, identity: identity)
        #expect(sealReceipt.successful == true)
        let snapshotID = try #require(sealReceipt.snapshotID)

        var check = NativeControl("check", sessionID: sessionID)
        check.snapshotID = snapshotID
        check.expectedRevision = revision
        let checkReceipt = await owner.control(check, identity: identity)
        #expect(checkReceipt.successful == true)
        #expect(checkReceipt.stage == "checked")
        return (snapshotID, revision)
    }

    private static func prepareAndCommitScripts(
        owner: NativeRuntimeOwner,
        sessionID: UUID,
        identity: NativeConnectionIdentity,
        manifest: NativeRuntimeManifest,
        scriptRootPin: NativeDirectoryPin,
        applyOpID: UUID,
        snapshotID: UUID,
        revision: NativeRuntimeRevision,
        items: [(item: NativeScriptLifecycleItem, choiceBytes: Data, scriptBytes: Data)]
    ) async throws -> UUID {
        let header = try NativeScriptLifecycleHeader(
            operation: applyOpID,
            snapshot: snapshotID,
            revision: revision,
            manifest: manifest.manifestDigest,
            items: items.map(\.item)
        )
        var prepReq = NativeScriptRequest("prepareLifecycle")
        prepReq.root = scriptRootPin
        prepReq.data = try NativeWire.canonical(header)
        var prepCtrl = NativeControl("scripts", sessionID: sessionID)
        prepCtrl.script = prepReq
        let prepReceipt = await owner.control(prepCtrl, identity: identity)
        #expect(prepReceipt.successful == true)
        #expect(prepReceipt.script?.code == nil)
        #expect(prepReceipt.script?.complete == true)

        for (index, entry) in items.enumerated() {
            var itemBeginReq = NativeScriptRequest("lifecycleItemBegin")
            itemBeginReq.root = scriptRootPin
            itemBeginReq.data = try NativeWire.canonical(NativeScriptLifecycleItemHeader(preparationID: prepReq.id, index: index, item: entry.item))
            var itemBeginCtrl = NativeControl("scripts", sessionID: sessionID)
            itemBeginCtrl.script = itemBeginReq
            let itemBeginReceipt = await owner.control(itemBeginCtrl, identity: identity)
            #expect(itemBeginReceipt.successful == true)
            #expect(itemBeginReceipt.script?.nextOffset == 0)

            let blob = entry.choiceBytes + entry.scriptBytes
            var offset = 0
            while offset < blob.count {
                let end = min(blob.count, offset + 32768)
                var pageReq = NativeScriptRequest("lifecycleItemInput")
                pageReq.root = scriptRootPin
                pageReq.runID = itemBeginReq.id
                pageReq.offset = offset
                pageReq.data = blob.subdata(in: offset..<end)
                var pageCtrl = NativeControl("scripts", sessionID: sessionID)
                pageCtrl.script = pageReq
                let pageReceipt = await owner.control(pageCtrl, identity: identity)
                #expect(pageReceipt.successful == true)
                #expect(pageReceipt.script?.nextOffset == end)
                offset = end
            }

            var itemSealReq = NativeScriptRequest("lifecycleItemSeal")
            itemSealReq.root = scriptRootPin
            itemSealReq.runID = itemBeginReq.id
            var itemSealCtrl = NativeControl("scripts", sessionID: sessionID)
            itemSealCtrl.script = itemSealReq
            let itemSealReceipt = await owner.control(itemSealCtrl, identity: identity)
            #expect(itemSealReceipt.successful == true)
            #expect(itemSealReceipt.script?.complete == true)
        }

        var commitReq = NativeScriptRequest("commitLifecycle")
        commitReq.root = scriptRootPin
        commitReq.runID = prepReq.id
        var commitCtrl = NativeControl("scripts", sessionID: sessionID)
        commitCtrl.script = commitReq
        let commitReceipt = await owner.control(commitCtrl, identity: identity)
        #expect(commitReceipt.successful == true)
        #expect(commitReceipt.script?.complete == true)
        return prepReq.id
    }

    @Test("M1.1 Test 1: 0-script apply succeeds without prepareLifecycle and allows subsequent 1-script apply")
    func zeroScriptApplyWithoutPrepareAndSubsequentOneScriptApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let h = try Self.makeRuntimeOwnerHarness(label: "m1-zero-script-apply")
        defer { try? FileManager.default.removeItem(at: h.dir) }
        var terminated = false
        defer {
            if !terminated {
                Task { _ = await h.owner.terminate() }
            }
        }

        var helloReq = NativeControl("hello", sessionID: h.sessionID)
        helloReq.manifestDigest = h.manifest.manifestDigest
        let helloReceipt = await h.owner.control(helloReq, identity: h.identity)
        #expect(helloReceipt.successful == true)

        let docID = UUID()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        func makeConfig(tag: String) throws -> Data {
            let obj: [String: Any] = [
                "log": ["level": "warn"],
                "inbounds": [[
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": Int(mixedPort)
                ]],
                "outbounds": [["type": "direct", "tag": tag]],
                "route": ["find_process": true, "final": tag]
            ]
            return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        }

        // Cycle 1: initial start with 0 scripts and no prepareLifecycle
        let (snap1, rev1) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 1,
            configData: try makeConfig(tag: "direct-1"),
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        var apply1 = NativeControl("apply", sessionID: h.sessionID)
        apply1.snapshotID = snap1
        apply1.expectedRevision = rev1
        let receipt1 = await h.owner.control(apply1, identity: h.identity)
        #expect(receipt1.successful == true)
        #expect(receipt1.stage == "effective")
        #expect(receipt1.script == nil)

        // Cycle 2: in-place reload with 0 scripts and no prepareLifecycle
        let (snap2, rev2) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 2,
            configData: try makeConfig(tag: "direct-2"),
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        var apply2 = NativeControl("apply", sessionID: h.sessionID)
        apply2.snapshotID = snap2
        apply2.expectedRevision = rev2
        let receipt2 = await h.owner.control(apply2, identity: h.identity)
        #expect(receipt2.successful == true)
        #expect(receipt2.stage == "effective")
        #expect(receipt2.script == nil)

        // Cycle 3: 1 active script prepareLifecycle -> apply succeeds cleanly
        let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "m1-cycle3-script",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let choiceBytes = try NativeWire.canonical(choice)
        let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
        try item.verify()

        let (snap3, rev3) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 3,
            configData: try makeConfig(tag: "direct-3"),
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        let apply3OpID = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: apply3OpID, snapshotID: snap3, revision: rev3,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var apply3 = NativeControl("apply", sessionID: h.sessionID, operationID: apply3OpID)
        apply3.snapshotID = snap3
        apply3.expectedRevision = rev3
        let receipt3 = await h.owner.control(apply3, identity: h.identity)
        #expect(receipt3.successful == true)
        #expect(receipt3.stage == "effective")
        let scriptReply3 = try #require(receipt3.script)
        #expect(scriptReply3.complete == true)
        #expect(scriptReply3.code == nil)
        let proof3 = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(scriptReply3.data))
        #expect(proof3.state == "dispatched")
        #expect(proof3.count == 1)

        let stopReceipt = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(stopReceipt.successful == true)
        #expect(stopReceipt.childrenJoined == true)
        _ = await h.owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 2: restored and applyFailed settle as failedBeforeDispatch and allow immediate 2nd apply for both 0-script and 1-script")
    func restoredAndApplyFailedSettleFailedBeforeDispatchAndAllowImmediateSecondApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        // Part A: 0-script empty prepareLifecycle -> applyFailed on initial start -> immediate 2nd apply succeeds
        do {
            let h = try Self.makeRuntimeOwnerHarness(label: "m1-applyfailed-0script")
            defer { try? FileManager.default.removeItem(at: h.dir) }
            var terminated = false
            defer {
                if !terminated { Task { _ = await h.owner.terminate() } }
            }

            var helloReq = NativeControl("hello", sessionID: h.sessionID)
            helloReq.manifestDigest = h.manifest.manifestDigest
            #expect((await h.owner.control(helloReq, identity: h.identity)).successful == true)

            let portA = try CoreNetworkHelpers.availablePort()
            let configA = try JSONSerialization.data(withJSONObject: [
                "log": ["level": "warn"],
                "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(portA)]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["find_process": true, "final": "DIRECT"]
            ], options: [.sortedKeys])

            let (snap1, rev1) = try await Self.uploadAndCheckConfig(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                workPin: h.workPin, docID: UUID(), savedRevision: 1, configData: configA,
                listeners: [NativeListenerExpectation(port: UInt16(portA))]
            )

            // Bind portA after check passes so startWorker fails with address in use -> applyFailed
            var blockerFD = try Self.bindBlockingLoopbackPort(UInt16(portA))
            defer { if blockerFD >= 0 { Darwin.close(blockerFD) } }

            let op1 = UUID()
            _ = try await Self.prepareAndCommitScripts(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                scriptRootPin: h.scriptRootPin, applyOpID: op1, snapshotID: snap1, revision: rev1, items: []
            )
            var apply1 = NativeControl("apply", sessionID: h.sessionID, operationID: op1)
            apply1.snapshotID = snap1
            apply1.expectedRevision = rev1
            let failReceipt = await h.owner.control(apply1, identity: h.identity)
            #expect(failReceipt.successful == false)
            #expect(failReceipt.stage == "applyFailed")
            let failScript = try #require(failReceipt.script)
            #expect(failScript.code == "lifecycleCoreUnknown")
            #expect(failScript.joined == true)
            let failProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(failScript.data))
            #expect(failProof.state == "failedBeforeDispatch")

            // Unblock portA and immediately run 2nd apply without stop/discard
            Darwin.close(blockerFD)
            blockerFD = -1

            let op2 = UUID()
            _ = try await Self.prepareAndCommitScripts(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                scriptRootPin: h.scriptRootPin, applyOpID: op2, snapshotID: snap1, revision: rev1, items: []
            )
            var apply2 = NativeControl("apply", sessionID: h.sessionID, operationID: op2)
            apply2.snapshotID = snap1
            apply2.expectedRevision = rev1
            let okReceipt = await h.owner.control(apply2, identity: h.identity)
            #expect(okReceipt.successful == true)
            #expect(okReceipt.stage == "effective")

            let stopReceipt = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
            #expect(stopReceipt.successful == true && stopReceipt.childrenJoined == true)
            _ = await h.owner.terminate()
            terminated = true
            #expect(NativeCoreArbiter.shared.state == "idle")
        }

        // Part B: 1-script restored rollback -> failedBeforeDispatch -> immediate 2nd apply succeeds
        do {
            let h = try Self.makeRuntimeOwnerHarness(label: "m1-restored-1script")
            defer { try? FileManager.default.removeItem(at: h.dir) }
            var terminated = false
            defer {
                if !terminated { Task { _ = await h.owner.terminate() } }
            }

            var helloReq = NativeControl("hello", sessionID: h.sessionID)
            helloReq.manifestDigest = h.manifest.manifestDigest
            #expect((await h.owner.control(helloReq, identity: h.identity)).successful == true)

            let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
                name: "m1-restored-script",
                source: #"$done({ ok: true });"#,
                type: "event",
                eventName: "network-changed",
                panel: false
            )
            let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
            let choiceBytes = try NativeWire.canonical(choice)
            let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
            try item.verify()

            let docID = UUID()
            let port1 = try CoreNetworkHelpers.availablePort()
            let port2 = try CoreNetworkHelpers.availablePort()
            func makePortConfig(_ port: UInt16) throws -> Data {
                try JSONSerialization.data(withJSONObject: [
                    "log": ["level": "warn"],
                    "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(port)]],
                    "outbounds": [["type": "direct", "tag": "DIRECT"]],
                    "route": ["find_process": true, "final": "DIRECT"]
                ], options: [.sortedKeys])
            }

            // Cycle 1: effective on port1 with 1 script
            let (snap1, rev1) = try await Self.uploadAndCheckConfig(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                workPin: h.workPin, docID: docID, savedRevision: 1, configData: try makePortConfig(UInt16(port1)),
                listeners: [NativeListenerExpectation(port: UInt16(port1))]
            )
            let op1 = UUID()
            _ = try await Self.prepareAndCommitScripts(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                scriptRootPin: h.scriptRootPin, applyOpID: op1, snapshotID: snap1, revision: rev1,
                items: [(item, choiceBytes, scriptBytes)]
            )
            var apply1 = NativeControl("apply", sessionID: h.sessionID, operationID: op1)
            apply1.snapshotID = snap1
            apply1.expectedRevision = rev1
            let r1 = await h.owner.control(apply1, identity: h.identity)
            #expect(r1.successful == true && r1.stage == "effective")

            // Check rev 2 on port2, then block port2 so fullRestart fails and restores port1 -> stage == "restored"
            let (snap2, rev2) = try await Self.uploadAndCheckConfig(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                workPin: h.workPin, docID: docID, savedRevision: 2, configData: try makePortConfig(UInt16(port2)),
                listeners: [NativeListenerExpectation(port: UInt16(port2))]
            )
            var blockerFD = try Self.bindBlockingLoopbackPort(UInt16(port2))
            defer { if blockerFD >= 0 { Darwin.close(blockerFD) } }

            let op2 = UUID()
            _ = try await Self.prepareAndCommitScripts(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                scriptRootPin: h.scriptRootPin, applyOpID: op2, snapshotID: snap2, revision: rev2,
                items: [(item, choiceBytes, scriptBytes)]
            )
            var apply2 = NativeControl("apply", sessionID: h.sessionID, operationID: op2)
            apply2.snapshotID = snap2
            apply2.expectedRevision = rev2
            let restoredReceipt = await h.owner.control(apply2, identity: h.identity)
            #expect(restoredReceipt.successful == false)
            #expect(restoredReceipt.stage == "restored")
            let restoredScript = try #require(restoredReceipt.script)
            #expect(restoredScript.code == "lifecycleCoreUnknown")
            #expect(restoredScript.joined == true)
            let restoredProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(restoredScript.data))
            #expect(restoredProof.state == "failedBeforeDispatch")

            // Unblock port2 and immediately run 2nd prepareLifecycle + apply -> effective (zero lifecyclePreparationRetained)
            Darwin.close(blockerFD)
            blockerFD = -1

            let op3 = UUID()
            _ = try await Self.prepareAndCommitScripts(
                owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
                scriptRootPin: h.scriptRootPin, applyOpID: op3, snapshotID: snap2, revision: rev2,
                items: [(item, choiceBytes, scriptBytes)]
            )
            var apply3 = NativeControl("apply", sessionID: h.sessionID, operationID: op3)
            apply3.snapshotID = snap2
            apply3.expectedRevision = rev2
            let recoveredReceipt = await h.owner.control(apply3, identity: h.identity)
            #expect(recoveredReceipt.successful == true)
            #expect(recoveredReceipt.stage == "effective")
            let recoveredProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(recoveredReceipt.script?.data))
            #expect(recoveredProof.state == "dispatched")

            let stopReceipt = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
            #expect(stopReceipt.successful == true && stopReceipt.childrenJoined == true)
            _ = await h.owner.terminate()
            terminated = true
            #expect(NativeCoreArbiter.shared.state == "idle")
        }
    }

    @Test("M1.1 Test 3: pre-apply TUN rejection and discardLifecycle release lifecyclePreparation cleanly for immediate 2nd apply")
    func preApplyTunRejectionAndDiscardLifecycleReleasePreparation() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let h = try Self.makeRuntimeOwnerHarness(label: "m1-preapply-tun-discard")
        defer { try? FileManager.default.removeItem(at: h.dir) }
        var terminated = false
        defer {
            if !terminated { Task { _ = await h.owner.terminate() } }
        }

        var helloReq = NativeControl("hello", sessionID: h.sessionID)
        helloReq.manifestDigest = h.manifest.manifestDigest
        #expect((await h.owner.control(helloReq, identity: h.identity)).successful == true)

        let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "m1-discard-script",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let choiceBytes = try NativeWire.canonical(choice)
        let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
        try item.verify()

        let docID = UUID()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let mixedConfig = try JSONSerialization.data(withJSONObject: [
            "log": ["level": "warn"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(mixedPort)]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ], options: [.sortedKeys])

        // Subcase A: prepareLifecycle + commitLifecycle -> discardLifecycle -> immediate re-prepare succeeds
        let (snapMixed, revMixed) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 1, configData: mixedConfig,
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        let prepID1 = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: UUID(), snapshotID: snapMixed, revision: revMixed,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var discardReq = NativeScriptRequest("discardLifecycle")
        discardReq.runID = prepID1
        discardReq.root = h.scriptRootPin
        var discardCtrl = NativeControl("scripts", sessionID: h.sessionID)
        discardCtrl.script = discardReq
        let discardReceipt = await h.owner.control(discardCtrl, identity: h.identity)
        #expect(discardReceipt.successful == true)
        #expect(discardReceipt.script?.complete == true)

        // Subcase B: TUN config checked, prepareLifecycle + commitLifecycle, then apply WITHOUT tunConfirmation (fails before line 841)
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
        let (snapTUN, revTUN) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 2, configData: tunConfig, listeners: []
        )
        let opTUN = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opTUN, snapshotID: snapTUN, revision: revTUN,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyTUN = NativeControl("apply", sessionID: h.sessionID, operationID: opTUN)
        applyTUN.snapshotID = snapTUN
        applyTUN.expectedRevision = revTUN
        applyTUN.tunConfirmation = nil
        let tunFailReceipt = await h.owner.control(applyTUN, identity: h.identity)
        #expect(tunFailReceipt.successful == false)
        #expect(tunFailReceipt.stage == "rejected")
        let tunFailScript = try #require(tunFailReceipt.script)
        #expect(tunFailScript.code == "lifecycleCoreUnknown")
        #expect(tunFailScript.joined == true)
        let tunFailProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(tunFailScript.data))
        #expect(tunFailProof.state == "failedBeforeDispatch")

        // Immediate 2nd prepareLifecycle + apply on mixedConfig succeeds without lifecyclePreparationRetained
        let (snapMixed2, revMixed2) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 3, configData: mixedConfig,
            listeners: [NativeListenerExpectation(port: UInt16(mixedPort))]
        )
        let opFinal = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opFinal, snapshotID: snapMixed2, revision: revMixed2,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyFinal = NativeControl("apply", sessionID: h.sessionID, operationID: opFinal)
        applyFinal.snapshotID = snapMixed2
        applyFinal.expectedRevision = revMixed2
        let okReceipt = await h.owner.control(applyFinal, identity: h.identity)
        #expect(okReceipt.successful == true)
        #expect(okReceipt.stage == "effective")

        let stopReceipt = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(stopReceipt.successful == true && stopReceipt.childrenJoined == true)
        _ = await h.owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 4: confirmsEmptyNoDispatch and NativeScriptLifecycleEmptyTerminal.matches enforce preDispatchFailureStages matrix")
    func emptyTerminalAndConfirmsEmptyNoDispatchMatrix() throws {
        let dir = try V20TransportFixtures.makeIsolatedTempDir("m1-empty-terminal-matrix")
        defer { try? FileManager.default.removeItem(at: dir) }
        let rootPin = try NativeFiles.directory(dir)

        let connID = UUID()
        let sessionID = UUID()
        let ownerEpoch = UUID()
        let transitionToken = UUID()
        let editorEpoch = UUID()
        let prepID = UUID()
        let opID = UUID()
        let snapID = UUID()
        let manifestDigest = String(repeating: "a", count: 64)
        let digest = String(repeating: "b", count: 64)
        let rev = NativeRuntimeRevision(
            documentID: UUID(), savedRevision: 1, draftGeneration: 1, identityGeneration: 1,
            sourceDigest: digest, sidecarDigest: digest, assetBaseDigest: digest
        )
        let header = try NativeScriptLifecycleHeader(
            operation: opID, snapshot: snapID, revision: rev, manifest: manifestDigest, items: []
        )
        var prep = try NativeScriptLifecyclePreparation(id: prepID, header: header)
        try prep.commit()
        let consumption = try NativeScriptLifecycleConsumption(
            preparation: prep, root: rootPin, connectionID: connID, sessionID: sessionID,
            ownerEpoch: ownerEpoch, transitionToken: transitionToken
        )
        let transfer = NativeScriptLifecycleTransfer(header: header, root: rootPin, entries: [])
        let absent = NativeScriptLifecycleResponsibility(
            closed: false, hasOwner: false, hasRoot: false, initializing: false, retiring: false,
            mutationsInFlight: 0, hasPreparation: false, created: false, dispatchAttempted: false
        )
        let proof = NativeScriptLifecycleReceipt(header: header, preparation: prepID, state: "failedBeforeDispatch")
        var reply = NativeScriptReply(id: opID)
        reply.complete = false
        reply.joined = true
        reply.code = "lifecycleCoreUnknown"

        for stage in NativeScriptLifecycleEmptyTerminal.preDispatchFailureStages {
            var failCore = NativeRuntimeReceipt(sessionID: sessionID, operationID: opID, stage: stage)
            failCore.ownerEpoch = ownerEpoch
            failCore.snapshotID = snapID
            failCore.manifestDigest = manifestDigest
            failCore.code = "applyFailed"

            let confirmsFail = consumption.confirmsEmptyNoDispatch(
                transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
                manifestDigest: manifestDigest, failureCode: "lifecycleCoreUnknown", core: failCore,
                current: nil, execution: nil, responsibility: absent
            )
            let matchesFail = NativeScriptLifecycleEmptyTerminal.matches(
                header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
                receipt: failCore, reply: reply, proof: proof
            )
            #expect(confirmsFail == true, "confirmsEmptyNoDispatch must accept !successful \(stage)")
            #expect(matchesFail == true, "EmptyTerminal.matches must accept !successful \(stage)")

            // Same stage with successful == true (code == nil) must be rejected
            var okCore = failCore
            okCore.code = nil
            #expect(consumption.confirmsEmptyNoDispatch(
                transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
                manifestDigest: manifestDigest, failureCode: "lifecycleCoreUnknown", core: okCore,
                current: nil, execution: nil, responsibility: absent
            ) == false)
            #expect(NativeScriptLifecycleEmptyTerminal.matches(
                header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
                receipt: okCore, reply: reply, proof: proof
            ) == false)
        }

        // runningReadinessUnknown must still require successful == true + live worker & kernelObservedCurrent execution proof
        var unknownCore = NativeRuntimeReceipt(sessionID: sessionID, operationID: opID, stage: "runningReadinessUnknown")
        unknownCore.ownerEpoch = ownerEpoch
        unknownCore.snapshotID = snapID
        unknownCore.manifestDigest = manifestDigest
        #expect(consumption.confirmsEmptyNoDispatch(
            transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
            manifestDigest: manifestDigest, failureCode: "lifecycleCoreUnknown", core: unknownCore,
            current: nil, execution: nil, responsibility: absent
        ) == false)

        let workerID = UUID()
        let liveWorker = NativeProcessReceipt(
            pid: getpid(), instanceID: workerID, executableSHA256: digest, cdhash: String(repeating: "c", count: 40),
            startedAt: 1, bootID: "boot", inputLength: 64, inputSHA256: digest, cwd: rootPin,
            exitStatus: nil, reaped: false, alive: true, ready: false
        )
        unknownCore.worker = liveWorker
        let liveExec = NativeExecutionBinding(
            instanceID: workerID, pid: getpid(), executableSHA256: digest, cdhash: String(repeating: "c", count: 40),
            executionVersion: 1, startedAt: 1, bootID: "boot", state: "kernelObservedCurrent", reason: ""
        )
        #expect(consumption.confirmsEmptyNoDispatch(
            transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
            manifestDigest: manifestDigest, failureCode: "lifecycleCoreUnknown", core: unknownCore,
            current: liveWorker, execution: liveExec, responsibility: absent
        ) == true)
        #expect(NativeScriptLifecycleEmptyTerminal.matches(
            header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
            receipt: unknownCore, reply: reply, proof: proof
        ) == true)

        // runningReadinessUnknown with !successful must fail
        var failedUnknownCore = unknownCore
        failedUnknownCore.code = "unknownErr"
        #expect(NativeScriptLifecycleEmptyTerminal.matches(
            header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
            receipt: failedUnknownCore, reply: reply, proof: proof
        ) == false)

        // Non-terminal stage "effective" with !successful must fail
        var effectiveErrCore = unknownCore
        effectiveErrCore.stage = "effective"
        effectiveErrCore.code = "err"
        #expect(NativeScriptLifecycleEmptyTerminal.matches(
            header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
            receipt: effectiveErrCore, reply: reply, proof: proof
        ) == false)

        // P0-4 (3B): verify new stages are present and non-lifecycleCoreUnknown codes are accepted for preDispatchFailureStages
        for requiredStage in ["restoring", "recoveryRequired", "beforeStop", "starting"] {
            #expect(NativeScriptLifecycleEmptyTerminal.preDispatchFailureStages.contains(requiredStage))
            var preFail = NativeRuntimeReceipt(sessionID: sessionID, operationID: opID, stage: requiredStage)
            preFail.ownerEpoch = ownerEpoch
            preFail.snapshotID = snapID
            preFail.manifestDigest = manifestDigest
            preFail.code = "tunOutcomeUnknown"

            var altReply = reply
            altReply.code = "tunOutcomeUnknown"

            #expect(consumption.confirmsEmptyNoDispatch(
                transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
                manifestDigest: manifestDigest, failureCode: "tunOutcomeUnknown", core: preFail,
                current: nil, execution: nil, responsibility: absent
            ) == true)
            #expect(NativeScriptLifecycleEmptyTerminal.matches(
                header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
                receipt: preFail, reply: altReply, proof: proof
            ) == true)

            // Retained script responsibility must still be rejected
            preFail.scriptResponsibilityRetained = true
            #expect(consumption.confirmsEmptyNoDispatch(
                transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
                manifestDigest: manifestDigest, failureCode: "tunOutcomeUnknown", core: preFail,
                current: nil, execution: nil, responsibility: absent
            ) == false)
            #expect(NativeScriptLifecycleEmptyTerminal.matches(
                header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
                root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
                receipt: preFail, reply: altReply, proof: proof
            ) == false)
        }

        // runningReadinessUnknown must still require failureCode == "lifecycleCoreUnknown"
        #expect(consumption.confirmsEmptyNoDispatch(
            transfer: transfer, connectionID: connID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            operationID: opID, transitionToken: transitionToken, snapshotID: snapID, revision: rev,
            manifestDigest: manifestDigest, failureCode: "tunOutcomeUnknown", core: unknownCore,
            current: liveWorker, execution: liveExec, responsibility: absent
        ) == false)
        var nonCoreUnknownReply = reply
        nonCoreUnknownReply.code = "tunOutcomeUnknown"
        #expect(NativeScriptLifecycleEmptyTerminal.matches(
            header: header, preparationID: prepID, sessionID: sessionID, ownerEpoch: ownerEpoch,
            root: rootPin, currentRoot: rootPin, editorEpoch: editorEpoch, currentEditorEpoch: editorEpoch,
            receipt: unknownCore, reply: nonCoreUnknownReply, proof: proof
        ) == false)
    }

    @Test("P0-4 (3A-3C): startTUNWorker upload/launch timeout + reconcileStop timeout never stalls in restoring and self-heals for 0-script and 1-script")
    func tunStartAndReconcileStopFaultInjectionSelfHeals() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        final class FaultState: @unchecked Sendable {
            private let lock = NSLock()
            var failUpload = false
            var failLaunch = false
            var failReconcileStop = false
        }
        let fault = FaultState()
        let hooks = TUNOrchestratorClient.TestingHooks(
            uploadConfiguration: { bytes in
                if fault.failUpload {
                    throw NativeRuntimeFailure("tunOutcomeUnknown", "injected upload timeout")
                }
                return NativeWire.digest(bytes)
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

        let h = try Self.makeRuntimeOwnerHarness(label: "p04-fault-injection", tunTestingHooks: hooks)
        defer { try? FileManager.default.removeItem(at: h.dir) }
        var terminated = false
        defer {
            if !terminated { Task { _ = await h.owner.terminate() } }
        }

        var helloReq = NativeControl("hello", sessionID: h.sessionID)
        helloReq.manifestDigest = h.manifest.manifestDigest
        #expect((await h.owner.control(helloReq, identity: h.identity)).successful == true)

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
        let tunPlan = try #require(try NativeTUNPlan.inspect(tunConfig))
        let port = try CoreNetworkHelpers.availablePort()
        let mixedConfig = try JSONSerialization.data(withJSONObject: [
            "log": ["level": "warn"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(port)]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["find_process": true, "final": "DIRECT"]
        ], options: [.sortedKeys])

        let docID = UUID()

        // Part A: 0-script uploadConfiguration failure + reconcileStop failure -> cancelPreparation frees claim, stage == "applyFailed" (NOT "restoring")
        let (snapA, revA) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 1, configData: tunConfig, listeners: []
        )
        fault.failUpload = true
        fault.failReconcileStop = true
        let opA = UUID()
        var applyA = NativeControl("apply", sessionID: h.sessionID, operationID: opA)
        applyA.snapshotID = snapA
        applyA.expectedRevision = revA
        applyA.tunConfirmation = tunPlan.sourceDigest
        let receiptA = await h.owner.control(applyA, identity: h.identity)
        #expect(receiptA.successful == false)
        #expect(receiptA.stage == "applyFailed")
        #expect(receiptA.stage != "restoring")
        #expect(NativeCoreArbiter.shared.state == "idle")

        // Part B: 1-script launchStart failure + reconcileStop failure -> stage == "recoveryRequired" (NOT "restoring"), script settles failedBeforeDispatch & joined == true
        let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "p04-fault-script",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let choiceBytes = try NativeWire.canonical(choice)
        let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
        try item.verify()

        let (snapB, revB) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 2, configData: tunConfig, listeners: []
        )
        fault.failUpload = false
        fault.failLaunch = true
        fault.failReconcileStop = true
        let opB = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opB, snapshotID: snapB, revision: revB,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyB = NativeControl("apply", sessionID: h.sessionID, operationID: opB)
        applyB.snapshotID = snapB
        applyB.expectedRevision = revB
        applyB.tunConfirmation = tunPlan.sourceDigest
        let receiptB = await h.owner.control(applyB, identity: h.identity)
        #expect(receiptB.successful == false)
        #expect(receiptB.stage == "recoveryRequired")
        #expect(receiptB.stage != "restoring")
        #expect(receiptB.coreResponsibility != nil)
        let scriptB = try #require(receiptB.script)
        #expect(scriptB.joined == true)
        let proofB = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(scriptB.data))
        #expect(proofB.state == "failedBeforeDispatch")

        // Stop while reconcileStop still fails -> settles to "recoveryRequired" cleanly
        let badStop = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(badStop.successful == false)
        #expect(badStop.stage == "recoveryRequired")
        #expect(badStop.childrenJoined == false)

        // Clear fault -> stop succeeds and releases claim, then 2nd apply reaches "effective"
        fault.failLaunch = false
        fault.failReconcileStop = false
        let goodStop = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(goodStop.successful == true)
        #expect(goodStop.stage == "stopped")
        #expect(NativeCoreArbiter.shared.state == "idle")

        let (snapC, revC) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 3, configData: mixedConfig,
            listeners: [NativeListenerExpectation(port: UInt16(port))]
        )
        let opC = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opC, snapshotID: snapC, revision: revC,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyC = NativeControl("apply", sessionID: h.sessionID, operationID: opC)
        applyC.snapshotID = snapC
        applyC.expectedRevision = revC
        let receiptC = await h.owner.control(applyC, identity: h.identity)
        #expect(receiptC.successful == true)
        #expect(receiptC.stage == "effective")

        let finalStop = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(finalStop.successful == true && finalStop.childrenJoined == true)
        _ = await h.owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("M1.1 Test 10: pre-line-841 apply rejection while scriptOwner is active settles failedBeforeDispatch and allows immediate 2nd apply")
    func preLine841RejectionWhileScriptOwnerActiveSettlesFailedBeforeDispatchAndAllowsImmediateSecondApply() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")
        let h = try Self.makeRuntimeOwnerHarness(label: "m1-test10-running-preline841")
        defer { try? FileManager.default.removeItem(at: h.dir) }
        var terminated = false
        defer {
            if !terminated { Task { _ = await h.owner.terminate() } }
        }

        var helloReq = NativeControl("hello", sessionID: h.sessionID)
        helloReq.manifestDigest = h.manifest.manifestDigest
        #expect((await h.owner.control(helloReq, identity: h.identity)).successful == true)

        let (record, _, definition, scriptBytes) = try V20TransportFixtures.makeScriptDefinition(
            name: "m1-test10-script",
            source: #"$done({ ok: true });"#,
            type: "event",
            eventName: "network-changed",
            panel: false
        )
        let choice = NativeScriptLifecycleChoice(activation: try #require(record.activation), definition: definition)
        let choiceBytes = try NativeWire.canonical(choice)
        let item = NativeScriptLifecycleItem(choice: choice, bytes: choiceBytes)
        try item.verify()

        let docID = UUID()
        let port1 = try CoreNetworkHelpers.availablePort()
        let port2 = try CoreNetworkHelpers.availablePort()
        func makeMixedConfig(_ port: UInt16) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "log": ["level": "warn"],
                "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": Int(port)]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["find_process": true, "final": "DIRECT"]
            ], options: [.sortedKeys])
        }

        // Cycle 1: Start core with 1 active script so scriptOwner != nil and effective != nil
        let (snap1, rev1) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 1, configData: try makeMixedConfig(UInt16(port1)),
            listeners: [NativeListenerExpectation(port: UInt16(port1))]
        )
        let op1 = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: op1, snapshotID: snap1, revision: rev1,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var apply1 = NativeControl("apply", sessionID: h.sessionID, operationID: op1)
        apply1.snapshotID = snap1
        apply1.expectedRevision = rev1
        let r1 = await h.owner.control(apply1, identity: h.identity)
        #expect(r1.successful == true && r1.stage == "effective")

        // Cycle 2: Pre-line-841 TUN confirmation rejection while scriptOwner is running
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
        let (snapTUN, revTUN) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 2, configData: tunConfig, listeners: []
        )
        let opTUN = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opTUN, snapshotID: snapTUN, revision: revTUN,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyTUN = NativeControl("apply", sessionID: h.sessionID, operationID: opTUN)
        applyTUN.snapshotID = snapTUN
        applyTUN.expectedRevision = revTUN
        applyTUN.tunConfirmation = nil
        let tunFailReceipt = await h.owner.control(applyTUN, identity: h.identity)
        #expect(tunFailReceipt.successful == false)
        #expect(tunFailReceipt.stage == "rejected")
        #expect(tunFailReceipt.currentWorker?.alive == true)
        let tunFailScript = try #require(tunFailReceipt.script)
        #expect(tunFailScript.code == "lifecycleCoreUnknown")
        #expect(tunFailScript.joined == true)
        let tunFailProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(tunFailScript.data))
        #expect(tunFailProof.state == "failedBeforeDispatch")

        // Prior active script remains running untouched
        var queryReq = NativeScriptRequest("query")
        queryReq.root = h.scriptRootPin
        var queryCtrl = NativeControl("scripts", sessionID: h.sessionID)
        queryCtrl.script = queryReq
        let queryReceipt = await h.owner.control(queryCtrl, identity: h.identity)
        #expect(queryReceipt.successful == true)
        #expect(queryReceipt.script?.activeSources == [definition.sourceID])

        // Cycle 3: Immediate 2nd prepareLifecycle + apply succeeds without stopping core
        let (snap2, rev2) = try await Self.uploadAndCheckConfig(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            workPin: h.workPin, docID: docID, savedRevision: 3, configData: try makeMixedConfig(UInt16(port2)),
            listeners: [NativeListenerExpectation(port: UInt16(port2))]
        )
        let opFinal = UUID()
        _ = try await Self.prepareAndCommitScripts(
            owner: h.owner, sessionID: h.sessionID, identity: h.identity, manifest: h.manifest,
            scriptRootPin: h.scriptRootPin, applyOpID: opFinal, snapshotID: snap2, revision: rev2,
            items: [(item, choiceBytes, scriptBytes)]
        )
        var applyFinal = NativeControl("apply", sessionID: h.sessionID, operationID: opFinal)
        applyFinal.snapshotID = snap2
        applyFinal.expectedRevision = rev2
        let okReceipt = await h.owner.control(applyFinal, identity: h.identity)
        #expect(okReceipt.successful == true)
        #expect(okReceipt.stage == "effective")
        let okProof = try NativeWire.decode(NativeScriptLifecycleReceipt.self, try #require(okReceipt.script?.data))
        #expect(okProof.state == "dispatched")

        let stopReceipt = await h.owner.control(NativeControl("stop", sessionID: h.sessionID), identity: h.identity)
        #expect(stopReceipt.successful == true && stopReceipt.childrenJoined == true)
        _ = await h.owner.terminate()
        terminated = true
        #expect(NativeCoreArbiter.shared.state == "idle")
    }
}
