import CryptoKit
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum AetherNodeTestHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func singBoxBinaryURL() -> URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "aether-ui", label: label)
    }

    @MainActor
    static func makeEditor(initialJSONC: String, label: String) async throws -> (controller: NativeEditorController, tempDir: URL) {
        let dir = try makeIsolatedTempDir(label)
        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let controller = NativeEditorController()
        try await controller.load(
            bytes: Data(initialJSONC.utf8),
            name: "\(label).jsonc",
            sourceOrigin: "headless-test:\(label)",
            workspace: workspace,
            workDirectory: workDir
        )
        return (controller, dir)
    }

    @MainActor
    static func rootJSONObject(_ controller: NativeEditorController) throws -> [String: Any] {
        let rootRef = try controller.rootReference()
        let jsonBytes = try controller.serializedNative(rootRef)
        let parsed = try JSONSerialization.jsonObject(with: jsonBytes, options: [])
        return try #require(parsed as? [String: Any])
    }

    @MainActor
    static func rawText(_ controller: NativeEditorController) throws -> String {
        let bytes = try #require(controller.snapshot?.source.bytes)
        return String(decoding: bytes, as: UTF8.self)
    }

    static func loadValidationContext() throws -> NativeValidationContext {
        let catalogDir = repoRoot.appendingPathComponent("Resources/Catalog", isDirectory: true)
        let schemaBytes = try Data(contentsOf: catalogDir.appendingPathComponent("sing-box.schema.json"))
        return try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .fixed
        )
    }

    static func runSingBoxCheck(jsonData: Data) throws -> (exitCode: Int32, stderr: String) {
        let bin = singBoxBinaryURL()
        let dir = try makeIsolatedTempDir("singbox-check")
        defer { try? FileManager.default.removeItem(at: dir) }
        let configURL = dir.appendingPathComponent("config.json")
        try jsonData.write(to: configURL)

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = ["check", "-c", configURL.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, errText)
    }
}

@Suite("Aether Node CST, Validation & Keygen Tests")
struct AetherNodeUITests {
    @Test("Lossless JSONC CST add, edit, rename, reload round-trip and sing-box check conformance")
    @MainActor
    func aetherLosslessCSTRoundTripAndSingBoxCheck() async throws {
        let initialJSONC = """
        // Aether 節點 CST 測試
        {
          /* 保留區塊註解 */
        }
        """
        let (editor, tempDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: initialJSONC, label: "roundtrip")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyPair = TidewayCSTModel.generateAetherKeyPair()
        let psk = try TidewayCSTModel.generateAetherKey()

        var draft = TidewayProxyNodeDraft()
        draft.proto = .aether
        draft.tag = "Aether-HK-01"
        draft.server = "hk.aether.example.com"
        draft.serverPort = 18443
        draft.password = psk
        draft.aetherCipher = "chacha20-poly1305"
        draft.aetherPublicKey = keyPair.publicKey
        draft.aetherNetwork = "tcp,udp"
        draft.aetherHeartbeatInterval = "45s"
        draft.aetherDisableShaping = true
        draft.aetherMultiplexEnabled = true
        draft.aetherMultiplexProtocol = "h2mux"
        draft.aetherMultiplexMaxConnections = 4
        draft.aetherMultiplexMinStreams = 2
        draft.aetherMultiplexMaxStreams = 16
        draft.aetherMultiplexPadding = true
        draft.aetherUDPOverTCPEnabled = true
        draft.aetherUDPOverTCPVersion = 2
        draft.tcpFastOpen = true
        draft.udpFragment = true
        draft.detour = "DIRECT"

        try await TidewayCSTModel.upsertProxyNode(editor, draft: draft, addToDefaultGroup: true)
        #expect(editor.snapshot?.state == .syntaxValid)

        var root = try AetherNodeTestHarness.rootJSONObject(editor)
        #expect(root["endpoints"] == nil)
        var outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let aetherObj = try #require(outbounds.first { ($0["tag"] as? String) == "Aether-HK-01" })
        #expect((aetherObj["type"] as? String) == "aether")
        #expect(aetherObj["tls"] == nil)
        #expect(aetherObj["transport"] == nil)
        #expect(aetherObj["fallback"] == nil)
        #expect((aetherObj["cipher"] as? String) == "chacha20-poly1305")
        #expect((aetherObj["public_key"] as? String) == keyPair.publicKey)
        #expect((aetherObj["network"] as? [String]) == ["tcp", "udp"])
        #expect((aetherObj["heartbeat_interval"] as? String) == "45s")
        #expect((aetherObj["disable_shaping"] as? Bool) == true)

        let proxyGroup = try #require(outbounds.first { ($0["tag"] as? String) == "Proxy" })
        #expect((proxyGroup["outbounds"] as? [String])?.contains("Aether-HK-01") == true)

        // Schema validation + native sing-box check
        let context = try AetherNodeTestHarness.loadValidationContext()
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)
        let snapshot = try #require(editor.snapshot)
        let validationReport = await NativeValidation.evaluate(snapshot, context: context, policy: policy)
        #expect(validationReport.state == .conforms, "diags=\(validationReport.diagnostics)")
        #expect(validationReport.diagnostics.filter { $0.severity == .error }.isEmpty)

        let rootRef = try editor.rootReference()
        let nativeBytes = try editor.serializedNative(rootRef)
        let check = try AetherNodeTestHarness.runSingBoxCheck(jsonData: nativeBytes)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")

        // Inspect reload round-trip
        let projection = TidewayCSTModel.inspect(editor)
        let summary = try #require(projection.nodes.first { $0.tag == "Aether-HK-01" })
        #expect(summary.protocolBadge == "Aether")
        #expect(summary.tlsBadge == nil)
        #expect(summary.endpointSummary == "hk.aether.example.com:18443")
        var reloadedDraft = try #require(summary.draft)
        #expect(reloadedDraft.proto == .aether)
        #expect(reloadedDraft.password == psk)
        #expect(reloadedDraft.aetherCipher == "chacha20-poly1305")
        #expect(reloadedDraft.aetherPublicKey == keyPair.publicKey)
        #expect(reloadedDraft.aetherNetwork == "tcp,udp")
        #expect(reloadedDraft.aetherHeartbeatInterval == "45s")
        #expect(reloadedDraft.aetherDisableShaping == true)
        #expect(reloadedDraft.aetherMultiplexEnabled == true)
        #expect(reloadedDraft.aetherMultiplexProtocol == "h2mux")
        #expect(reloadedDraft.aetherMultiplexMaxConnections == 4)
        #expect(reloadedDraft.aetherMultiplexMinStreams == 2)
        #expect(reloadedDraft.aetherMultiplexMaxStreams == 16)
        #expect(reloadedDraft.aetherMultiplexPadding == true)
        #expect(reloadedDraft.aetherUDPOverTCPEnabled == true)
        #expect(reloadedDraft.aetherUDPOverTCPVersion == 2)
        #expect(reloadedDraft.tcpFastOpen == true)
        #expect(reloadedDraft.udpFragment == true)
        #expect(reloadedDraft.detour == "DIRECT")

        // Edit: rename tag, clear heartbeat_interval, switch udp_over_tcp from object to bool, disable multiplex
        reloadedDraft.tag = "Aether-HK-02"
        reloadedDraft.aetherHeartbeatInterval = ""
        reloadedDraft.aetherNetwork = "udp"
        reloadedDraft.aetherDisableShaping = false
        reloadedDraft.aetherMultiplexEnabled = false
        reloadedDraft.aetherUDPOverTCPVersion = nil
        try await TidewayCSTModel.upsertProxyNode(editor, draft: reloadedDraft, addToDefaultGroup: false)

        root = try AetherNodeTestHarness.rootJSONObject(editor)
        outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let editedObj = try #require(outbounds.first { ($0["tag"] as? String) == "Aether-HK-02" })
        #expect(editedObj["heartbeat_interval"] == nil)
        #expect(editedObj["disable_shaping"] == nil)
        #expect(editedObj["multiplex"] == nil)
        #expect((editedObj["network"] as? String) == "udp")
        #expect((editedObj["udp_over_tcp"] as? Bool) == true)

        let rawText = try AetherNodeTestHarness.rawText(editor)
        #expect(rawText.contains("// Aether 節點 CST 測試"))
        #expect(rawText.contains("/* 保留區塊註解 */"))
    }

    @Test("Preserves manual multiplex on non-Aether nodes and strips legacy v1 fields when switching to Aether")
    @MainActor
    func nonAetherMultiplexPreservedAndProtocolSwitchStripsV1Fields() async throws {
        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            {
              "type": "vless",
              "tag": "Manual-VLESS",
              "server": "vless.example.com",
              "server_port": 443,
              "uuid": "11111111-2222-3333-4444-555555555555",
              "multiplex": { "enabled": true, "protocol": "smux" },
              "tls": { "enabled": true, "server_name": "vless.example.com" },
              "transport": { "type": "ws", "path": "/ws" },
              "x_node_keep": "preserved"
            },
            { "type": "selector", "tag": "Proxy", "outbounds": ["Manual-VLESS", "DIRECT"], "default": "Manual-VLESS" }
          ],
          "route": { "final": "Proxy" }
        }
        """
        let (editor, tempDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: initialJSONC, label: "switch")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let proj1 = TidewayCSTModel.inspect(editor)
        let vlessNode = try #require(proj1.nodes.first { $0.tag == "Manual-VLESS" })
        var vlessDraft = try #require(vlessNode.draft)
        vlessDraft.serverPort = 8443
        try await TidewayCSTModel.upsertProxyNode(editor, draft: vlessDraft, addToDefaultGroup: false)

        var root = try AetherNodeTestHarness.rootJSONObject(editor)
        var outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let editedVless = try #require(outbounds.first { ($0["tag"] as? String) == "Manual-VLESS" })
        #expect((editedVless["server_port"] as? Int) == 8443)
        // Non-Aether node MUST keep its manual multiplex block
        #expect((editedVless["multiplex"] as? [String: Any])?["protocol"] as? String == "smux")

        // Now switch protocol from VLESS (with tls + transport) to Aether
        var switchDraft = try #require(TidewayCSTModel.inspect(editor).nodes.first { $0.tag == "Manual-VLESS" }?.draft)
        switchDraft.proto = .aether
        switchDraft.password = try TidewayCSTModel.generateAetherKey()
        switchDraft.aetherCipher = "auto"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: switchDraft, addToDefaultGroup: false)

        root = try AetherNodeTestHarness.rootJSONObject(editor)
        outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let switched = try #require(outbounds.first { ($0["tag"] as? String) == "Manual-VLESS" })
        #expect((switched["type"] as? String) == "aether")
        #expect(switched["tls"] == nil)
        #expect(switched["transport"] == nil)
        #expect(switched["fallback"] == nil)
        #expect(switched["uuid"] == nil)
        #expect((switched["multiplex"] as? [String: Any])?["protocol"] as? String == "smux")
        #expect((switched["x_node_keep"] as? String) == "preserved")
    }

    @Test("Keygen helpers, credential/public-key/duration validation, and legacy v1 dictionary rejection")
    @MainActor
    func keygenAndValidationGuards() async throws {
        let key = try TidewayCSTModel.generateAetherKey()
        #expect(key.count == 44)
        #expect(TidewayCSTModel.validateAetherSecret(key) == nil)

        let pair = TidewayCSTModel.generateAetherKeyPair()
        #expect(pair.privateKey.count == 44)
        #expect(pair.publicKey.count == 44)
        #expect(TidewayCSTModel.validateAetherPublicKey(pair.publicKey) == nil)
        let privData = try #require(Data(base64Encoded: pair.privateKey))
        let ckPriv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privData)
        #expect(ckPriv.publicKey.rawRepresentation.base64EncodedString() == pair.publicKey)

        // EIH dual key validation
        let key2 = try TidewayCSTModel.generateAetherKey()
        #expect(TidewayCSTModel.validateAetherSecret("\(key):\(key2)") == nil)
        #expect(TidewayCSTModel.validateAetherSecret("short") != nil)
        #expect(TidewayCSTModel.validateAetherSecret("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=") != nil)
        #expect(TidewayCSTModel.validateAetherPublicKey("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=") != nil)
        #expect(TidewayCSTModel.validateAetherPublicKey("AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=") != nil)
        #expect(TidewayCSTModel.validateAetherPublicKey("bad") != nil)

        // Reject legacy v1 fields via validateAetherOutboundDictionary & NativeValidation
        for legacyKey in ["tls", "transport", "fallback"] {
            let badDict: [String: Any] = [
                "type": "aether",
                "tag": "Bad-V1",
                "server": "127.0.0.1",
                "server_port": 18443,
                "password": key,
                legacyKey: legacyKey == "fallback" ? "DIRECT" : ["enabled": true]
            ]
            #expect(throws: (any Error).self) {
                try TidewayCSTModel.validateAetherOutboundDictionary(badDict)
            }
        }

        // Reject conflicting password + key and invalid duration in upsertProxyNode
        let (editor, tempDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: "{}", label: "invalid-draft")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var conflictDraft = TidewayProxyNodeDraft()
        conflictDraft.proto = .aether
        conflictDraft.tag = "Bad-Conflict"
        conflictDraft.server = "127.0.0.1"
        conflictDraft.serverPort = 18443
        conflictDraft.password = key
        conflictDraft.aetherKey = key2
        await #expect(throws: (any Error).self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: conflictDraft, addToDefaultGroup: false)
        }

        var badDurationDraft = TidewayProxyNodeDraft()
        badDurationDraft.proto = .aether
        badDurationDraft.tag = "Bad-Heartbeat"
        badDurationDraft.server = "127.0.0.1"
        badDurationDraft.serverPort = 18443
        badDurationDraft.password = key
        badDurationDraft.aetherHeartbeatInterval = "30sec"
        await #expect(throws: (any Error).self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badDurationDraft, addToDefaultGroup: false)
        }

        // Preserve "key"-only config in CST round-trip
        var keyOnlyDraft = TidewayProxyNodeDraft()
        keyOnlyDraft.proto = .aether
        keyOnlyDraft.tag = "Key-Only-Aether"
        keyOnlyDraft.server = "key.example.com"
        keyOnlyDraft.serverPort = 18444
        keyOnlyDraft.aetherKey = "\(key):\(key2)"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: keyOnlyDraft, addToDefaultGroup: false)
        let root = try AetherNodeTestHarness.rootJSONObject(editor)
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let savedKeyNode = try #require(outbounds.first { ($0["tag"] as? String) == "Key-Only-Aether" })
        #expect((savedKeyNode["key"] as? String) == "\(key):\(key2)")
        #expect(savedKeyNode["password"] == nil)

        // validateAetherHeartbeatInterval direct helper checks
        #expect(TidewayCSTModel.validateAetherHeartbeatInterval("") == nil)
        #expect(TidewayCSTModel.validateAetherHeartbeatInterval("  ") == nil)
        #expect(TidewayCSTModel.validateAetherHeartbeatInterval("30s") == nil)
        #expect(TidewayCSTModel.validateAetherHeartbeatInterval("-1s") == nil)
        #expect(TidewayCSTModel.validateAetherHeartbeatInterval("30sec") != nil)

        // validateAetherOutboundDictionary rejects empty/non-string heartbeat_interval and bad multiplex/brutal
        let invalidDictionaries: [(desc: String, extra: [String: Any])] = [
            ("empty heartbeat_interval", ["heartbeat_interval": ""]),
            ("non-string heartbeat_interval", ["heartbeat_interval": 30]),
            ("negative multiplex.max_connections", ["multiplex": ["enabled": true, "max_connections": -1]]),
            ("bool multiplex.min_streams", ["multiplex": ["enabled": true, "min_streams": true]]),
            ("string multiplex.max_streams", ["multiplex": ["enabled": true, "max_streams": "4"]]),
            ("negative multiplex.brutal.up_mbps", ["multiplex": ["enabled": true, "brutal": ["enabled": true, "up_mbps": -10, "down_mbps": 50]]]),
            ("negative multiplex.brutal.down_mbps", ["multiplex": ["enabled": true, "brutal": ["enabled": true, "up_mbps": 50, "down_mbps": -1]]]),
            ("zero multiplex.brutal.up_mbps when enabled", ["multiplex": ["enabled": true, "brutal": ["enabled": true, "up_mbps": 0, "down_mbps": 100]]]),
            ("zero multiplex.brutal.down_mbps when enabled", ["multiplex": ["enabled": true, "brutal": ["enabled": true, "up_mbps": 100, "down_mbps": 0]]]),
            ("non-bool multiplex.brutal.enabled", ["multiplex": ["enabled": true, "brutal": ["enabled": "yes", "up_mbps": 50]]]),
            ("float server_port", ["server_port": 443.5]),
            ("non-string cipher", ["cipher": 123]),
            ("non-string public_key", ["public_key": 123]),
            ("non-string key alongside password", ["key": 123]),
            ("non-bool disable_shaping", ["disable_shaping": "yes"]),
            ("non-bool udp_over_tcp.enabled", ["udp_over_tcp": ["enabled": "yes", "version": 2]]),
            ("float udp_over_tcp.version", ["udp_over_tcp": ["enabled": true, "version": 1.9]]),
            ("string udp_over_tcp.version", ["udp_over_tcp": ["enabled": true, "version": "2"]])
        ]
        for entry in invalidDictionaries {
            var dict: [String: Any] = [
                "type": "aether",
                "tag": "Bad-Dict",
                "server": "127.0.0.1",
                "server_port": 18443,
                "password": key
            ]
            for (k, v) in entry.extra {
                dict[k] = v
            }
            #expect(throws: (any Error).self, "Expected rejection for \(entry.desc)") {
                try TidewayCSTModel.validateAetherOutboundDictionary(dict)
            }
        }

        // Valid multiplex + brutal dictionary passes
        try TidewayCSTModel.validateAetherOutboundDictionary([
            "type": "aether",
            "tag": "Good-Mux-Brutal",
            "server": "127.0.0.1",
            "server_port": 18443,
            "password": key,
            "heartbeat_interval": "30s",
            "multiplex": [
                "enabled": true,
                "protocol": "h2mux",
                "max_connections": 2,
                "min_streams": 4,
                "max_streams": 8,
                "padding": true,
                "brutal": ["enabled": true, "up_mbps": 100, "down_mbps": 200]
            ]
        ])

        // parseNodeSummary normalizes ["udp", "tcp"] to "tcp,udp" for Picker tag parity
        let reversedNetJSONC = """
        {
          "outbounds": [
            {
              "type": "aether",
              "tag": "Aether-Net-Reversed",
              "server": "net.example.com",
              "server_port": 18443,
              "password": "\(key)",
              "network": ["udp", "tcp"]
            }
          ]
        }
        """
        let (netEditor, netDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: reversedNetJSONC, label: "net-order")
        defer { try? FileManager.default.removeItem(at: netDir) }
        let netProj = TidewayCSTModel.inspect(netEditor)
        let netNode = try #require(netProj.nodes.first { $0.tag == "Aether-Net-Reversed" })
        let netDraft = try #require(netNode.draft)
        #expect(netDraft.aetherNetwork == "tcp,udp")
    }

    @Test("TidewayCSTModel.upsertProxyNode strips legacy alter_id and network on protocol switch while preserving on same-protocol edit")
    @MainActor
    func vmessProtocolSwitchStripsAlterIDAndNetwork() async throws {
        let initialJSONC = """
        {
          "log": { "level": "info", "timestamp": true },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["MyVMess", "DIRECT"], "default": "MyVMess" },
            {
              "type": "vmess",
              "tag": "MyVMess",
              "server": "example.com",
              "server_port": 443,
              "domain_resolver": "system",
              "network": ["tcp", "udp"],
              "uuid": "11111111-2222-3333-4444-555555555555",
              "security": "aes-128-gcm",
              "alter_id": 0,
              "tls": { "enabled": true }
            }
          ],
          "route": { "final": "Proxy", "rules": [] }
        }
        """

        // 1. Same-protocol VMess edit preserves alter_id and network
        let (sameEditor, sameDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: initialJSONC, label: "vmess-same")
        defer { try? FileManager.default.removeItem(at: sameDir) }
        var sameDraft = try #require(TidewayCSTModel.inspect(sameEditor).nodes.first { $0.tag == "MyVMess" }?.draft)
        sameDraft.serverPort = 8443
        try await TidewayCSTModel.upsertProxyNode(sameEditor, draft: sameDraft, addToDefaultGroup: false)
        let sameRoot = try AetherNodeTestHarness.rootJSONObject(sameEditor)
        let sameNode = try #require((sameRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "MyVMess" })
        #expect((sameNode["alter_id"] as? Int) == 0)
        #expect((sameNode["network"] as? [String]) == ["tcp", "udp"])
        let sameBytes = try sameEditor.serializedNative(try sameEditor.rootReference())
        let sameCheck = try AetherNodeTestHarness.runSingBoxCheck(jsonData: sameBytes)
        #expect(sameCheck.exitCode == 0, "sing-box check failed for same-proto VMess: \(sameCheck.stderr)")

        // 2. Switch VMess -> Aether removes alter_id, network, uuid, security, tls and passes sing-box check
        let (aetherEditor, aetherDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: initialJSONC, label: "vmess-to-aether")
        defer { try? FileManager.default.removeItem(at: aetherDir) }
        var aetherDraft = try #require(TidewayCSTModel.inspect(aetherEditor).nodes.first { $0.tag == "MyVMess" }?.draft)
        aetherDraft.proto = .aether
        aetherDraft.password = Data(repeating: 0x33, count: 32).base64EncodedString()
        aetherDraft.aetherCipher = "auto"
        aetherDraft.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(aetherEditor, draft: aetherDraft, addToDefaultGroup: false)
        let aetherRoot = try AetherNodeTestHarness.rootJSONObject(aetherEditor)
        let aetherNode = try #require((aetherRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "MyVMess" })
        #expect(aetherNode["type"] as? String == "aether")
        #expect(aetherNode["alter_id"] == nil)
        #expect(aetherNode["network"] == nil)
        #expect(aetherNode["uuid"] == nil)
        #expect(aetherNode["security"] == nil)
        #expect(aetherNode["tls"] == nil)
        let aetherBytes = try aetherEditor.serializedNative(try aetherEditor.rootReference())
        let aetherCheck = try AetherNodeTestHarness.runSingBoxCheck(jsonData: aetherBytes)
        #expect(aetherCheck.exitCode == 0, "sing-box check failed for VMess->Aether: \(aetherCheck.stderr)")

        // 3. Switch VMess -> HTTP removes alter_id and network and passes sing-box check
        let (httpEditor, httpDir) = try await AetherNodeTestHarness.makeEditor(initialJSONC: initialJSONC, label: "vmess-to-http")
        defer { try? FileManager.default.removeItem(at: httpDir) }
        var httpDraft = try #require(TidewayCSTModel.inspect(httpEditor).nodes.first { $0.tag == "MyVMess" }?.draft)
        httpDraft.proto = .http
        httpDraft.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(httpEditor, draft: httpDraft, addToDefaultGroup: false)
        let httpRoot = try AetherNodeTestHarness.rootJSONObject(httpEditor)
        let httpNode = try #require((httpRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "MyVMess" })
        #expect(httpNode["type"] as? String == "http")
        #expect(httpNode["alter_id"] == nil)
        #expect(httpNode["network"] == nil)
        let httpBytes = try httpEditor.serializedNative(try httpEditor.rootReference())
        let httpCheck = try AetherNodeTestHarness.runSingBoxCheck(jsonData: httpBytes)
        #expect(httpCheck.exitCode == 0, "sing-box check failed for VMess->HTTP: \(httpCheck.stderr)")
    }

    @Test("TidewayCSTModel cleans all protocol-specific fields across HTTP/Snell/TUIC/AnyTLS/Hysteria2 switches and Snell v4->v6 / TUIC udp_over_stream edits")
    @MainActor
    func crossProtocolSwitchAndSnellTUICCleanupPassesSingBoxCheck() async throws {
        let aetherKey = Data(repeating: 0x44, count: 32).base64EncodedString()

        func makeSingleNodeConfig(_ nodeJSON: String) -> String {
            """
            {
              "log": { "level": "info", "timestamp": true },
              "outbounds": [
                { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
                { "type": "selector", "tag": "Proxy", "outbounds": ["TestNode", "DIRECT"], "default": "TestNode" },
                \(nodeJSON)
              ],
              "route": { "final": "Proxy", "rules": [] }
            }
            """
        }

        // 1. HTTP (path, headers) -> .aether
        let httpNodeJSON = """
        {
          "type": "http",
          "tag": "TestNode",
          "server": "http.example.com",
          "server_port": 8080,
          "path": "/proxy",
          "headers": { "X-Custom": "1" }
        }
        """
        let (httpSwitchEditor, httpSwitchDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(httpNodeJSON),
            label: "switch-http"
        )
        defer { try? FileManager.default.removeItem(at: httpSwitchDir) }
        var httpToAether = try #require(TidewayCSTModel.inspect(httpSwitchEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        httpToAether.proto = .aether
        httpToAether.password = aetherKey
        try await TidewayCSTModel.upsertProxyNode(httpSwitchEditor, draft: httpToAether, addToDefaultGroup: false)
        let httpSwitchRoot = try AetherNodeTestHarness.rootJSONObject(httpSwitchEditor)
        let httpSwitched = try #require((httpSwitchRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(httpSwitched["path"] == nil)
        #expect(httpSwitched["headers"] == nil)
        let httpSwitchCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try httpSwitchEditor.serializedNative(try httpSwitchEditor.rootReference())
        )
        #expect(httpSwitchCheck.exitCode == 0, "sing-box check failed for HTTP->Aether: \(httpSwitchCheck.stderr)")

        // 2. Snell v4 (obfs_host, reuse, userkey) -> .aether AND same-protocol v4 -> v6
        let snellNodeJSON = """
        {
          "type": "snell",
          "tag": "TestNode",
          "server": "snell.example.com",
          "server_port": 6160,
          "version": 4,
          "psk": "snell-secret-psk",
          "userkey": "snell-user-key",
          "reuse": true,
          "obfs_mode": "http",
          "obfs_host": "cdn.example.com"
        }
        """
        let (snellToAetherEditor, snellToAetherDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(snellNodeJSON),
            label: "switch-snell"
        )
        defer { try? FileManager.default.removeItem(at: snellToAetherDir) }
        var snellToAether = try #require(TidewayCSTModel.inspect(snellToAetherEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        snellToAether.proto = .aether
        snellToAether.password = aetherKey
        try await TidewayCSTModel.upsertProxyNode(snellToAetherEditor, draft: snellToAether, addToDefaultGroup: false)
        let snellAetherRoot = try AetherNodeTestHarness.rootJSONObject(snellToAetherEditor)
        let snellAetherNode = try #require((snellAetherRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(snellAetherNode["obfs_host"] == nil)
        #expect(snellAetherNode["reuse"] == nil)
        #expect(snellAetherNode["userkey"] == nil)
        let snellAetherCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try snellToAetherEditor.serializedNative(try snellToAetherEditor.rootReference())
        )
        #expect(snellAetherCheck.exitCode == 0, "sing-box check failed for Snell->Aether: \(snellAetherCheck.stderr)")

        let (snellV6Editor, snellV6Dir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(snellNodeJSON),
            label: "snell-v4-to-v6"
        )
        defer { try? FileManager.default.removeItem(at: snellV6Dir) }
        var snellV6Draft = try #require(TidewayCSTModel.inspect(snellV6Editor).nodes.first { $0.tag == "TestNode" }?.draft)
        snellV6Draft.snellVersion = 6
        snellV6Draft.obfsMode = "default"
        try await TidewayCSTModel.upsertProxyNode(snellV6Editor, draft: snellV6Draft, addToDefaultGroup: false)
        let snellV6Root = try AetherNodeTestHarness.rootJSONObject(snellV6Editor)
        let snellV6Node = try #require((snellV6Root["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(snellV6Node["version"] as? Int == 6)
        #expect(snellV6Node["obfs_host"] == nil)
        #expect(snellV6Node["obfs_mode"] == nil)
        #expect(snellV6Node["reuse"] as? Bool == true)
        let snellV6Check = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try snellV6Editor.serializedNative(try snellV6Editor.rootReference())
        )
        #expect(snellV6Check.exitCode == 0, "sing-box check failed for Snell v4->v6: \(snellV6Check.stderr)")

        // 3. TUIC (udp_over_stream + QUICOptions) -> same-protocol preserve, same-protocol relay mode switch, and -> .aether
        let tuicNodeJSON = """
        {
          "type": "tuic",
          "tag": "TestNode",
          "server": "tuic.example.com",
          "server_port": 443,
          "uuid": "11111111-2222-3333-4444-555555555555",
          "password": "tuic-password",
          "congestion_control": "bbr",
          "udp_over_stream": true,
          "zero_rtt_handshake": true,
          "heartbeat": "10s",
          "idle_timeout": "30s",
          "keep_alive_period": "10s",
          "stream_receive_window": "1m",
          "connection_receive_window": "2m",
          "max_concurrent_streams": 100,
          "initial_packet_size": 1200,
          "disable_path_mtu_discovery": true,
          "tls": { "enabled": true }
        }
        """
        // 3a. Same-protocol edit preserving udp_over_stream
        let (tuicSameEditor, tuicSameDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(tuicNodeJSON),
            label: "tuic-same-uot"
        )
        defer { try? FileManager.default.removeItem(at: tuicSameDir) }
        var tuicSameDraft = try #require(TidewayCSTModel.inspect(tuicSameEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        tuicSameDraft.serverPort = 8443
        try await TidewayCSTModel.upsertProxyNode(tuicSameEditor, draft: tuicSameDraft, addToDefaultGroup: false)
        let tuicSameRoot = try AetherNodeTestHarness.rootJSONObject(tuicSameEditor)
        let tuicSameNode = try #require((tuicSameRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(tuicSameNode["udp_over_stream"] as? Bool == true)
        #expect(tuicSameNode["udp_relay_mode"] == nil)
        let tuicSameCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try tuicSameEditor.serializedNative(try tuicSameEditor.rootReference())
        )
        #expect(tuicSameCheck.exitCode == 0, "sing-box check failed for TUIC same-protocol udp_over_stream: \(tuicSameCheck.stderr)")

        // 3b. Same-protocol edit setting udp_relay_mode = "native" strips udp_over_stream cleanly
        let (tuicRelayEditor, tuicRelayDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(tuicNodeJSON),
            label: "tuic-same-relay"
        )
        defer { try? FileManager.default.removeItem(at: tuicRelayDir) }
        var tuicRelayDraft = try #require(TidewayCSTModel.inspect(tuicRelayEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        tuicRelayDraft.udpRelayMode = "native"
        try await TidewayCSTModel.upsertProxyNode(tuicRelayEditor, draft: tuicRelayDraft, addToDefaultGroup: false)
        let tuicRelayRoot = try AetherNodeTestHarness.rootJSONObject(tuicRelayEditor)
        let tuicRelayNode = try #require((tuicRelayRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(tuicRelayNode["udp_relay_mode"] as? String == "native")
        #expect(tuicRelayNode["udp_over_stream"] == nil)
        let tuicRelayCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try tuicRelayEditor.serializedNative(try tuicRelayEditor.rootReference())
        )
        #expect(tuicRelayCheck.exitCode == 0, "sing-box check failed for TUIC same-protocol relay mode: \(tuicRelayCheck.stderr)")

        // 3c. Cross-protocol switch TUIC -> .aether strips udp_over_stream + QUICOptions
        let (tuicAetherEditor, tuicAetherDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(tuicNodeJSON),
            label: "switch-tuic"
        )
        defer { try? FileManager.default.removeItem(at: tuicAetherDir) }
        var tuicToAether = try #require(TidewayCSTModel.inspect(tuicAetherEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        tuicToAether.proto = .aether
        tuicToAether.password = aetherKey
        tuicToAether.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(tuicAetherEditor, draft: tuicToAether, addToDefaultGroup: false)
        let tuicAetherCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try tuicAetherEditor.serializedNative(try tuicAetherEditor.rootReference())
        )
        #expect(tuicAetherCheck.exitCode == 0, "sing-box check failed for TUIC->Aether: \(tuicAetherCheck.stderr)")

        // 4. AnyTLS (client_metadata + session options) -> .aether
        let anytlsNodeJSON = """
        {
          "type": "anytls",
          "tag": "TestNode",
          "server": "anytls.example.com",
          "server_port": 443,
          "password": "anytls-password",
          "idle_session_check_interval": "30s",
          "idle_session_timeout": "30s",
          "min_idle_session": 2,
          "client_metadata": "tideway-client",
          "tls": { "enabled": true }
        }
        """
        let (anytlsEditor, anytlsDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(anytlsNodeJSON),
            label: "switch-anytls"
        )
        defer { try? FileManager.default.removeItem(at: anytlsDir) }
        var anytlsToAether = try #require(TidewayCSTModel.inspect(anytlsEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        anytlsToAether.proto = .aether
        anytlsToAether.password = aetherKey
        anytlsToAether.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(anytlsEditor, draft: anytlsToAether, addToDefaultGroup: false)
        let anytlsRoot = try AetherNodeTestHarness.rootJSONObject(anytlsEditor)
        let anytlsSwitched = try #require((anytlsRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(anytlsSwitched["client_metadata"] == nil)
        let anytlsCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try anytlsEditor.serializedNative(try anytlsEditor.rootReference())
        )
        #expect(anytlsCheck.exitCode == 0, "sing-box check failed for AnyTLS->Aether: \(anytlsCheck.stderr)")

        // 5. Hysteria2 (server_ports, hop_interval*, bbr_profile, disable_chrome_parrot, realm, QUICOptions) -> .aether
        let hy2NodeJSON = """
        {
          "type": "hysteria2",
          "tag": "TestNode",
          "server": "hy2.example.com",
          "server_port": 443,
          "server_ports": ["20000:30000"],
          "hop_interval": "30s",
          "hop_interval_max": "60s",
          "password": "hy2-password",
          "bbr_profile": "standard",
          "brutal_debug": true,
          "disable_chrome_parrot": true,
          "idle_timeout": "30s",
          "keep_alive_period": "10s",
          "stream_receive_window": "1m",
          "connection_receive_window": "2m",
          "max_concurrent_streams": 100,
          "initial_packet_size": 1200,
          "disable_path_mtu_discovery": true,
          "tls": { "enabled": true }
        }
        """
        let (hy2Editor, hy2Dir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(hy2NodeJSON),
            label: "switch-hy2"
        )
        defer { try? FileManager.default.removeItem(at: hy2Dir) }
        var hy2ToAether = try #require(TidewayCSTModel.inspect(hy2Editor).nodes.first { $0.tag == "TestNode" }?.draft)
        hy2ToAether.proto = .aether
        hy2ToAether.password = aetherKey
        hy2ToAether.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(hy2Editor, draft: hy2ToAether, addToDefaultGroup: false)
        let hy2Check = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try hy2Editor.serializedNative(try hy2Editor.rootReference())
        )
        #expect(hy2Check.exitCode == 0, "sing-box check failed for Hysteria2->Aether: \(hy2Check.stderr)")
    }

    @Test("TidewayCSTModel strips tcp_fast_open when switching to or saving .anytls and passes sing-box check")
    @MainActor
    func anytlsStripsTCPFastOpenOnSwitchAndSave() async throws {
        func makeSingleNodeConfig(_ nodeJSON: String, key: String = "outbounds") -> String {
            """
            {
              "\(key)": [
                \(nodeJSON)\(key == "outbounds" ? ",\n                { \"type\": \"direct\", \"tag\": \"DIRECT\" }" : "")
              ],
              \(key == "endpoints" ? "\"outbounds\": [{ \"type\": \"direct\", \"tag\": \"DIRECT\" }],\n              " : "")"route": { "final": "DIRECT", "rules": [] }
            }
            """
        }

        // 1. HTTP with tcp_fast_open: true -> .anytls removes tcp_fast_open and passes sing-box check
        let httpWithTFO = """
        {
          "type": "http",
          "tag": "TestNode",
          "server": "proxy.example.com",
          "server_port": 443,
          "tcp_fast_open": true,
          "udp_fragment": true
        }
        """
        let (httpEditor, httpDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(httpWithTFO),
            label: "http-tfo-to-anytls"
        )
        defer { try? FileManager.default.removeItem(at: httpDir) }

        var draft = try #require(TidewayCSTModel.inspect(httpEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        #expect(draft.tcpFastOpen == true)
        draft.proto = .anytls
        draft.password = "anytls-secret"
        draft.tlsEnabled = true
        try await TidewayCSTModel.upsertProxyNode(httpEditor, draft: draft, addToDefaultGroup: false)

        let httpRoot = try AetherNodeTestHarness.rootJSONObject(httpEditor)
        let anytlsNode = try #require((httpRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(anytlsNode["type"] as? String == "anytls")
        #expect(anytlsNode["tcp_fast_open"] == nil)
        #expect(anytlsNode["udp_fragment"] as? Bool == true)
        let httpCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try httpEditor.serializedNative(try httpEditor.rootReference())
        )
        #expect(httpCheck.exitCode == 0, "sing-box check failed for HTTP(TFO)->AnyTLS: \(httpCheck.stderr)")

        // 2. WireGuard endpoint with tcp_fast_open: true -> .anytls omits tcp_fast_open and passes sing-box check
        let wgWithTFO = """
        {
          "type": "wireguard",
          "tag": "TestNode",
          "address": ["10.0.0.2/32"],
          "private_key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
          "mtu": 1408,
          "tcp_fast_open": true,
          "peers": [
            {
              "address": "wg.example.com",
              "port": 51820,
              "public_key": "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
              "allowed_ips": ["0.0.0.0/0"]
            }
          ]
        }
        """
        let (wgEditor, wgDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(wgWithTFO, key: "endpoints"),
            label: "wg-tfo-to-anytls"
        )
        defer { try? FileManager.default.removeItem(at: wgDir) }

        var wgDraft = try #require(TidewayCSTModel.inspect(wgEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        #expect(wgDraft.tcpFastOpen == true)
        wgDraft.proto = .anytls
        wgDraft.server = "anytls.example.com"
        wgDraft.serverPort = 443
        wgDraft.password = "anytls-secret"
        wgDraft.tlsEnabled = true
        try await TidewayCSTModel.upsertProxyNode(wgEditor, draft: wgDraft, addToDefaultGroup: false)

        let wgRoot = try AetherNodeTestHarness.rootJSONObject(wgEditor)
        let wgSwitched = try #require((wgRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(wgSwitched["type"] as? String == "anytls")
        #expect(wgSwitched["tcp_fast_open"] == nil)
        let wgCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try wgEditor.serializedNative(try wgEditor.rootReference())
        )
        #expect(wgCheck.exitCode == 0, "sing-box check failed for WireGuard(TFO)->AnyTLS: \(wgCheck.stderr)")

        // 3. Raw .anytls with stale tcp_fast_open: true inspects as false and strips on save
        let staleAnytls = """
        {
          "type": "anytls",
          "tag": "TestNode",
          "server": "anytls.example.com",
          "server_port": 443,
          "password": "anytls-secret",
          "tcp_fast_open": true,
          "tls": { "enabled": true }
        }
        """
        let (staleEditor, staleDir) = try await AetherNodeTestHarness.makeEditor(
            initialJSONC: makeSingleNodeConfig(staleAnytls),
            label: "stale-anytls-tfo"
        )
        defer { try? FileManager.default.removeItem(at: staleDir) }

        var staleDraft = try #require(TidewayCSTModel.inspect(staleEditor).nodes.first { $0.tag == "TestNode" }?.draft)
        #expect(staleDraft.tcpFastOpen == false)
        staleDraft.tcpFastOpen = true
        try await TidewayCSTModel.upsertProxyNode(staleEditor, draft: staleDraft, addToDefaultGroup: false)

        let staleRoot = try AetherNodeTestHarness.rootJSONObject(staleEditor)
        let staleSaved = try #require((staleRoot["outbounds"] as? [[String: Any]])?.first { ($0["tag"] as? String) == "TestNode" })
        #expect(staleSaved["tcp_fast_open"] == nil)
        let staleCheck = try AetherNodeTestHarness.runSingBoxCheck(
            jsonData: try staleEditor.serializedNative(try staleEditor.rootReference())
        )
        #expect(staleCheck.exitCode == 0, "sing-box check failed for AnyTLS save with tcpFastOpen=true: \(staleCheck.stderr)")
    }
}
