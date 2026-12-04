import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum TidewayCSTTestHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "tideway-cst", label: label)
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
}

@Suite("TidewayCSTModel Headless Lossless CST & Projection Tests")
struct TidewayCSTTests {
    @Test("Scaffolding, system proxy, TUN toggle, inbound settings and default mode preserve JSONC comments and custom fields")
    @MainActor
    func scaffoldingAndInboundControlsPreserveCommentsAndCustomFields() async throws {
        let initialJSONC = """
        // 保留註解
        {
          /* 保留區塊註解 */
          "x_custom_keep": true, // 保留行尾註解
          "log": {
            "level": "info"
          }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "scaffolding")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)
        #expect(editor.snapshot?.state == .syntaxValid)
        #expect(editor.pendingPreview == nil)

        var root = try TidewayCSTTestHarness.rootJSONObject(editor)
        let services = try #require(root["services"] as? [[String: Any]])
        let apiService = try #require(services.first { ($0["type"] as? String) == "api" })
        #expect(apiService["default_mode"] == nil)
        #expect((apiService["listen_port"] as? Int) != nil)

        let experimental = try #require(root["experimental"] as? [String: Any])
        let clashAPI = try #require(experimental["clash_api"] as? [String: Any])
        #expect((clashAPI["default_mode"] as? String) == "Rule")

        let route = try #require(root["route"] as? [String: Any])
        let scaffoldRules = try #require(route["rules"] as? [[String: Any]])
        #expect(scaffoldRules.contains { ($0["action"] as? String) == "sniff" })
        #expect(scaffoldRules.contains { ($0["action"] as? String) == "hijack-dns" && ($0["protocol"] as? String) == "dns" })
        #expect(scaffoldRules.contains { ($0["clash_mode"] as? String) == "Direct" && ($0["outbound"] as? String) == "DIRECT" })
        #expect(scaffoldRules.contains { ($0["clash_mode"] as? String) == "Global" && ($0["outbound"] as? String) == "Proxy" })

        try await TidewayCSTModel.setSystemProxy(editor, enabled: true)
        try await TidewayCSTModel.setInboundSettings(editor, mixedPort: 7899, allowLAN: true)
        try await TidewayCSTModel.setEnhancedTUN(editor, enabled: true, address: "198.18.0.1/15", mtu: 9000)
        // Re-applying TUN enabled should update in-place and never duplicate the tun inbound.
        try await TidewayCSTModel.setEnhancedTUN(editor, enabled: true, address: "198.18.0.1/15", mtu: 9000)
        try await TidewayCSTModel.setDefaultOutboundMode(editor, mode: "Global")

        #expect(editor.snapshot?.state == .syntaxValid)
        #expect(editor.pendingPreview == nil)

        let enabledProjection = TidewayCSTModel.inspect(editor)
        #expect(enabledProjection.hasAPIService == true)
        #expect(enabledProjection.networkDNS.systemProxyEnabled == true)
        #expect(enabledProjection.networkDNS.enhancedTUNEnabled == true)
        #expect(enabledProjection.networkDNS.mixedPort == 7899)
        #expect(enabledProjection.networkDNS.allowLAN == true)
        #expect(enabledProjection.networkDNS.tunAddress == "198.18.0.1/15")
        #expect(enabledProjection.networkDNS.tunMTU == 9000)
        #expect(enabledProjection.networkDNS.defaultOutboundMode == "Global")

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        var inbounds = try #require(root["inbounds"] as? [[String: Any]])
        let mixedInbound = try #require(inbounds.first { ($0["type"] as? String) == "mixed" })
        #expect((mixedInbound["listen"] as? String) == "0.0.0.0")
        #expect((mixedInbound["listen_port"] as? Int) == 7899)
        #expect((mixedInbound["set_system_proxy"] as? Bool) == true)

        let tunInbounds = inbounds.filter { ($0["type"] as? String) == "tun" }
        #expect(tunInbounds.count == 1)
        let tunInbound = try #require(tunInbounds.first)
        #expect((tunInbound["address"] as? [String]) == ["198.18.0.1/15"])
        #expect((tunInbound["mtu"] as? Int) == 9000)
        #expect((tunInbound["auto_route"] as? Bool) == true)
        #expect(tunInbound["route_address_set"] == nil)

        let updatedExperimental = try #require(root["experimental"] as? [String: Any])
        let updatedClashAPI = try #require(updatedExperimental["clash_api"] as? [String: Any])
        #expect((updatedClashAPI["default_mode"] as? String) == "Global")

        try await TidewayCSTModel.setEnhancedTUN(editor, enabled: false)
        try await TidewayCSTModel.setSystemProxy(editor, enabled: false)
        try await TidewayCSTModel.setInboundSettings(editor, mixedPort: 7890, allowLAN: false)

        let disabledProjection = TidewayCSTModel.inspect(editor)
        #expect(disabledProjection.networkDNS.enhancedTUNEnabled == false)
        #expect(disabledProjection.networkDNS.systemProxyEnabled == false)
        #expect(disabledProjection.networkDNS.mixedPort == 7890)
        #expect(disabledProjection.networkDNS.allowLAN == false)

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        inbounds = try #require(root["inbounds"] as? [[String: Any]])
        #expect(inbounds.filter { ($0["type"] as? String) == "tun" }.isEmpty)
        let revertedMixed = try #require(inbounds.first { ($0["type"] as? String) == "mixed" })
        #expect((revertedMixed["listen"] as? String) == "127.0.0.1")
        #expect((revertedMixed["listen_port"] as? Int) == 7890)
        #expect((revertedMixed["set_system_proxy"] as? Bool) == false)

        #expect((root["x_custom_keep"] as? Bool) == true)
        let text = try TidewayCSTTestHarness.rawText(editor)
        #expect(text.contains("// 保留註解"))
        #expect(text.contains("/* 保留區塊註解 */"))
        #expect(text.contains("// 保留行尾註解"))
        #expect(text.contains("\"x_custom_keep\": true"))
    }

    @Test("Proxy protocols, WireGuard endpoint routing, lossless node edits and policy group cleanup")
    @MainActor
    func proxyProtocolsWireGuardEndpointsAndPolicyGroupCleanup() async throws {
        let ssKeyOld = Data(repeating: 0x01, count: 16).base64EncodedString()
        let ssKeyNew = Data(repeating: 0x02, count: 16).base64EncodedString()
        let ssKeyHK = Data(repeating: 0x03, count: 16).base64EncodedString()
        let realityPubKey = Data(repeating: 0x42, count: 32)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let initialJSONC = """
        // 節點與策略測試
        {
          "outbounds": [
            {
              "type": "direct",
              "tag": "DIRECT",
              "domain_resolver": "system"
            },
            {
              "type": "shadowsocks",
              "tag": "Manual-SS",
              "server": "legacy.example.com",
              "server_port": 8388,
              "method": "2022-blake3-aes-128-gcm",
              "password": "\(ssKeyOld)",
              // 節點內保留註解
              "x_node_keep": "preserved"
            },
            {
              "type": "selector",
              "tag": "Proxy",
              "outbounds": ["Manual-SS", "DIRECT"],
              "default": "Manual-SS"
            }
          ],
          "route": {
            "final": "Proxy"
          }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "nodes-wireguard")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // 1. Edit existing node while preserving unknown manual fields and comments.
        let initialProjection = TidewayCSTModel.inspect(editor)
        let manualNode = try #require(initialProjection.nodes.first { $0.tag == "Manual-SS" })
        var editedManualDraft = try #require(manualNode.draft)
        editedManualDraft.originalTag = "Manual-SS"
        editedManualDraft.tag = "Manual-SS-Edited"
        editedManualDraft.serverPort = 9388
        editedManualDraft.password = ssKeyNew
        try await TidewayCSTModel.upsertProxyNode(editor, draft: editedManualDraft, addToDefaultGroup: true)

        var root = try TidewayCSTTestHarness.rootJSONObject(editor)
        var outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let editedManualObj = try #require(outbounds.first { ($0["tag"] as? String) == "Manual-SS-Edited" })
        #expect((editedManualObj["server_port"] as? Int) == 9388)
        #expect((editedManualObj["password"] as? String) == ssKeyNew)
        #expect((editedManualObj["x_node_keep"] as? String) == "preserved")
        #expect(try TidewayCSTTestHarness.rawText(editor).contains("// 節點內保留註解"))

        // 2. Add Shadowsocks, VLESS+Reality+WS, Hysteria2, Snell, and WireGuard (written to /endpoints).
        var ssDraft = TidewayProxyNodeDraft()
        ssDraft.proto = .shadowsocks
        ssDraft.tag = "HK-SS"
        ssDraft.server = "hk.example.com"
        ssDraft.serverPort = 8388
        ssDraft.method = "2022-blake3-aes-128-gcm"
        ssDraft.password = ssKeyHK
        ssDraft.tcpFastOpen = true
        ssDraft.udpFragment = true
        try await TidewayCSTModel.upsertProxyNode(editor, draft: ssDraft, addToDefaultGroup: true)

        var vlessDraft = TidewayProxyNodeDraft()
        vlessDraft.proto = .vless
        vlessDraft.tag = "JP-VLESS"
        vlessDraft.server = "jp.example.com"
        vlessDraft.serverPort = 443
        vlessDraft.uuid = "11111111-2222-3333-4444-555555555555"
        vlessDraft.flow = "xtls-rprx-vision"
        vlessDraft.packetEncoding = "xudp"
        vlessDraft.tlsEnabled = true
        vlessDraft.tlsServerName = "cdn.example.com"
        vlessDraft.utlsFingerprint = "chrome"
        vlessDraft.realityEnabled = true
        vlessDraft.realityPublicKey = realityPubKey
        vlessDraft.realityShortID = "a1b2c3d4"
        vlessDraft.transportType = "ws"
        vlessDraft.transportPath = "/ws-path"
        vlessDraft.transportHost = "ws.example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: vlessDraft, addToDefaultGroup: true)

        var hy2Draft = TidewayProxyNodeDraft()
        hy2Draft.proto = .hysteria2
        hy2Draft.tag = "US-HY2"
        hy2Draft.server = "us.example.com"
        hy2Draft.serverPort = 8443
        hy2Draft.password = "hy2-password"
        hy2Draft.upMbps = 50
        hy2Draft.downMbps = 200
        hy2Draft.obfsMode = "salamander"
        hy2Draft.obfsPassword = "obfs-password"
        hy2Draft.tlsEnabled = true
        hy2Draft.tlsServerName = "us.example.com"
        hy2Draft.tlsALPN = "h3"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: hy2Draft, addToDefaultGroup: true)

        var snellDraft = TidewayProxyNodeDraft()
        snellDraft.proto = .snell
        snellDraft.tag = "SG-Snell"
        snellDraft.server = "sg.example.com"
        snellDraft.serverPort = 6160
        snellDraft.psk = "snell-psk"
        snellDraft.snellVersion = 4
        try await TidewayCSTModel.upsertProxyNode(editor, draft: snellDraft, addToDefaultGroup: true)

        let wgPrivKey = Data(repeating: 0x11, count: 32).base64EncodedString()
        let wgPeerPubKey = Data(repeating: 0x22, count: 32).base64EncodedString()
        var wgDraft = TidewayProxyNodeDraft()
        wgDraft.proto = .wireguard
        wgDraft.tag = "WG-Home"
        wgDraft.server = "wg.example.com"
        wgDraft.serverPort = 51820
        wgDraft.wgLocalAddress = "10.0.0.2/32"
        wgDraft.wgPrivateKey = wgPrivKey
        wgDraft.wgPeerPublicKey = wgPeerPubKey
        wgDraft.wgMTU = 1408
        try await TidewayCSTModel.upsertProxyNode(editor, draft: wgDraft, addToDefaultGroup: true)

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let endpoints = try #require(root["endpoints"] as? [[String: Any]])

        // WireGuard must be in /endpoints and NOT in /outbounds.
        #expect(outbounds.contains { ($0["tag"] as? String) == "WG-Home" || ($0["type"] as? String) == "wireguard" } == false)
        let wgEndpoint = try #require(endpoints.first { ($0["tag"] as? String) == "WG-Home" })
        #expect((wgEndpoint["type"] as? String) == "wireguard")
        #expect((wgEndpoint["private_key"] as? String) == wgPrivKey)
        #expect((wgEndpoint["mtu"] as? Int) == 1408)
        #expect((wgEndpoint["address"] as? [String]) == ["10.0.0.2/32"])
        let wgPeers = try #require(wgEndpoint["peers"] as? [[String: Any]])
        #expect((wgPeers.first?["address"] as? String) == "wg.example.com")
        #expect((wgPeers.first?["port"] as? Int) == 51820)
        #expect((wgPeers.first?["public_key"] as? String) == wgPeerPubKey)

        // Verify VLESS Reality + WS + uTLS fields.
        let vlessObj = try #require(outbounds.first { ($0["tag"] as? String) == "JP-VLESS" })
        #expect((vlessObj["type"] as? String) == "vless")
        let vlessTLS = try #require(vlessObj["tls"] as? [String: Any])
        #expect((vlessTLS["enabled"] as? Bool) == true)
        #expect((vlessTLS["server_name"] as? String) == "cdn.example.com")
        let vlessReality = try #require(vlessTLS["reality"] as? [String: Any])
        #expect((vlessReality["enabled"] as? Bool) == true)
        #expect((vlessReality["public_key"] as? String) == realityPubKey)
        #expect((vlessReality["short_id"] as? String) == "a1b2c3d4")
        let vlessTransport = try #require(vlessObj["transport"] as? [String: Any])
        #expect((vlessTransport["type"] as? String) == "ws")
        #expect((vlessTransport["path"] as? String) == "/ws-path")

        // Verify Hysteria2 and Snell.
        let hy2Obj = try #require(outbounds.first { ($0["tag"] as? String) == "US-HY2" })
        #expect((hy2Obj["type"] as? String) == "hysteria2")
        #expect((hy2Obj["up_mbps"] as? Int) == 50)
        #expect((hy2Obj["down_mbps"] as? Int) == 200)
        let snellObj = try #require(outbounds.first { ($0["tag"] as? String) == "SG-Snell" })
        #expect((snellObj["type"] as? String) == "snell")
        #expect((snellObj["psk"] as? String) == "snell-psk")

        // Proxy selector group must reference all added nodes including WG-Home.
        let projection = TidewayCSTModel.inspect(editor)
        let proxyGroup = try #require(projection.policyGroups.first { $0.tag == "Proxy" })
        for expectedTag in ["Manual-SS-Edited", "HK-SS", "JP-VLESS", "US-HY2", "SG-Snell", "WG-Home"] {
            #expect(proxyGroup.members.contains(expectedTag))
        }
        let projectedWG = try #require(projection.nodes.first { $0.tag == "WG-Home" })
        #expect(projectedWG.pointer.hasPrefix("/endpoints/"))
        #expect(projectedWG.draft?.proto == .wireguard)

        // 3. Create custom urltest group, set Proxy default to WG-Home, then delete WG-Home and HK-SS.
        var autoGroup = TidewayPolicyGroupDraft()
        autoGroup.tag = "AutoSelect"
        autoGroup.kind = .urltest
        autoGroup.members = ["HK-SS", "US-HY2", "WG-Home"]
        autoGroup.testURL = "https://www.gstatic.com/generate_204"
        autoGroup.interval = "300s"
        autoGroup.tolerance = 50
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: autoGroup)
        try await TidewayCSTModel.setPolicyGroupDefault(editor, groupTag: "Proxy", selectedMember: "WG-Home")

        try await TidewayCSTModel.deleteProxyNode(editor, tag: "WG-Home")
        try await TidewayCSTModel.deleteProxyNode(editor, tag: "HK-SS")

        let afterDelete = TidewayCSTModel.inspect(editor)
        #expect(afterDelete.nodes.contains { $0.tag == "WG-Home" } == false)
        #expect(afterDelete.nodes.contains { $0.tag == "HK-SS" } == false)

        let updatedProxy = try #require(afterDelete.policyGroups.first { $0.tag == "Proxy" })
        #expect(updatedProxy.members.contains("WG-Home") == false)
        #expect(updatedProxy.members.contains("HK-SS") == false)
        #expect(updatedProxy.defaultMember != "WG-Home")

        let updatedAuto = try #require(afterDelete.policyGroups.first { $0.tag == "AutoSelect" })
        #expect(updatedAuto.members == ["US-HY2"])

        // 4. Subscription node replacement & cleanup.
        let subBatch1: [[String: Any]] = [
            ["type": "shadowsocks", "tag": "Sub-01", "server": "s1.example.com", "server_port": 8388, "method": "aes-128-gcm", "password": "p1"],
            ["type": "trojan", "tag": "Sub-02", "server": "s2.example.com", "server_port": 443, "password": "p2"]
        ]
        let installedTags = try await TidewayCSTModel.replaceSubscriptionNodes(
            editor,
            previousTags: [],
            newOutboundJSONObjects: subBatch1,
            attachToGroups: ["Proxy"]
        )
        #expect(installedTags == ["Sub-01", "Sub-02"])
        let afterSub1 = TidewayCSTModel.inspect(editor)
        #expect(afterSub1.nodes.contains { $0.tag == "Sub-01" })
        #expect(afterSub1.nodes.contains { $0.tag == "Sub-02" })

        let subBatch2: [[String: Any]] = [
            ["type": "shadowsocks", "tag": "Sub-03", "server": "s3.example.com", "server_port": 8388, "method": "aes-128-gcm", "password": "p3"]
        ]
        let replacedTags = try await TidewayCSTModel.replaceSubscriptionNodes(
            editor,
            previousTags: installedTags,
            newOutboundJSONObjects: subBatch2,
            attachToGroups: ["Proxy"]
        )
        #expect(replacedTags == ["Sub-03"])
        let afterSub2 = TidewayCSTModel.inspect(editor)
        #expect(afterSub2.nodes.contains { $0.tag == "Sub-01" } == false)
        #expect(afterSub2.nodes.contains { $0.tag == "Sub-02" } == false)
        #expect(afterSub2.nodes.contains { $0.tag == "Sub-03" })
        let proxyAfterSub2 = try #require(afterSub2.policyGroups.first { $0.tag == "Proxy" })
        #expect(proxyAfterSub2.members.contains("Sub-01") == false)
        #expect(proxyAfterSub2.members.contains("Sub-02") == false)
        #expect(proxyAfterSub2.members.contains("Sub-03"))

        // 5. Delete remaining nodes and custom policy group; Proxy must retain valid fallback member.
        try await TidewayCSTModel.deletePolicyGroup(editor, tag: "AutoSelect")
        for tag in ["Manual-SS-Edited", "JP-VLESS", "US-HY2", "SG-Snell", "Sub-03"] {
            try await TidewayCSTModel.deleteProxyNode(editor, tag: tag)
        }
        let finalProjection = TidewayCSTModel.inspect(editor)
        #expect(finalProjection.nodes.isEmpty)
        #expect(finalProjection.policyGroups.contains { $0.tag == "AutoSelect" } == false)
        let fallbackProxy = try #require(finalProjection.policyGroups.first { $0.tag == "Proxy" })
        #expect(!fallbackProxy.members.isEmpty)
    }

    @Test("Rules three-step CRUD, reorder, FINAL outbound, lossless compound rule edits and Rule-Set CRUD")
    @MainActor
    func rulesCompoundLosslessAndRuleSets() async throws {
        let initialJSONC = """
        // 規則與規則集測試
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": {
            "rules": [
              {
                "type": "logical",
                "mode": "and",
                "rules": [
                  { "domain_suffix": ["corp.example.com"] },
                  { "port": [8443] }
                ],
                "action": "route",
                "outbound": "Proxy",
                // 複合規則保留註解
                "x_compound_keep": { "tier": 2 }
              }
            ],
            "final": "Proxy"
          }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "rules-and-sets")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // 1. Compound rule target edit preserves unknown fields, sub-rules and comment.
        let initialRules = TidewayCSTModel.inspect(editor).rules
        #expect(initialRules.count == 1)
        #expect(initialRules[0].isCompound == true)
        #expect(initialRules[0].kind == .compound)

        try await TidewayCSTModel.updateRuleTarget(editor, index: 0, targetPolicy: "DIRECT")
        var root = try TidewayCSTTestHarness.rootJSONObject(editor)
        var route = try #require(root["route"] as? [String: Any])
        var rules = try #require(route["rules"] as? [[String: Any]])
        #expect((rules[0]["type"] as? String) == "logical")
        #expect((rules[0]["mode"] as? String) == "and")
        #expect((rules[0]["outbound"] as? String) == "DIRECT")
        let compoundExtra = try #require(rules[0]["x_compound_keep"] as? [String: Any])
        #expect((compoundExtra["tier"] as? Int) == 2)
        #expect(try TidewayCSTTestHarness.rawText(editor).contains("// 複合規則保留註解"))

        // 2. Rule-Set add, edit and delete.
        var remoteRS = TidewayRuleSetDraft()
        remoteRS.tag = "geosite-cn"
        remoteRS.isRemote = true
        remoteRS.format = "binary"
        remoteRS.url = "https://example.com/geosite-cn.srs"
        remoteRS.updateInterval = "1d"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: remoteRS)

        var localRS = TidewayRuleSetDraft()
        localRS.tag = "local-lan"
        localRS.isRemote = false
        localRS.format = "source"
        localRS.path = "rules/local-lan.json"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: localRS)

        var rsProjection = TidewayCSTModel.inspect(editor)
        #expect(rsProjection.ruleSets.count == 2)

        remoteRS.originalTag = "geosite-cn"
        remoteRS.updateInterval = "12h"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: remoteRS)
        try await TidewayCSTModel.deleteRuleSet(editor, tag: "local-lan")

        rsProjection = TidewayCSTModel.inspect(editor)
        #expect(rsProjection.ruleSets.count == 1)
        #expect(rsProjection.ruleSets[0].tag == "geosite-cn")
        #expect(rsProjection.ruleSets[0].draft.updateInterval == "12h")

        // 3. Three-step rules: DOMAIN-SUFFIX, IP-PRIVATE, RULE-SET.
        var rDomain = TidewayRuleDraft()
        rDomain.kind = .domainSuffix
        rDomain.matchValue = "apple.com"
        rDomain.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: rDomain)

        var rPrivate = TidewayRuleDraft()
        rPrivate.kind = .ipPrivate
        rPrivate.matchValue = ""
        rPrivate.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: rPrivate)

        var rRuleSet = TidewayRuleDraft()
        rRuleSet.kind = .ruleSet
        rRuleSet.matchValue = "geosite-cn"
        rRuleSet.targetPolicy = "REJECT"
        try await TidewayCSTModel.upsertRule(editor, draft: rRuleSet)

        let afterInsert = TidewayCSTModel.inspect(editor)
        #expect(afterInsert.rules.count == 4)
        #expect(afterInsert.rules[1].kind == .domainSuffix)
        #expect(afterInsert.rules[2].kind == .ipPrivate)
        #expect(afterInsert.rules[3].kind == .ruleSet)

        // Inline target update on DOMAIN-SUFFIX rule and full draft edit in-place.
        try await TidewayCSTModel.updateRuleTarget(editor, index: 1, targetPolicy: "Proxy")
        var editDomain = TidewayCSTModel.inspect(editor).rules[1].draft
        editDomain.index = 1
        editDomain.matchValue = "icloud.com"
        try await TidewayCSTModel.upsertRule(editor, draft: editDomain)

        // Move RULE-SET rule from index 3 to index 1.
        try await TidewayCSTModel.moveRule(editor, fromIndex: 3, toIndex: 1)
        let afterMove = TidewayCSTModel.inspect(editor)
        #expect(afterMove.rules[1].kind == .ruleSet)
        #expect(afterMove.rules[2].kind == .domainSuffix)
        #expect(afterMove.rules[2].draft.matchValue == "icloud.com")
        #expect(afterMove.rules[2].draft.targetPolicy == "Proxy")
        #expect(afterMove.rules[3].kind == .ipPrivate)

        // Delete moved icloud.com rule at index 2 and verify remaining rules.
        try await TidewayCSTModel.deleteRule(editor, index: 2)
        let afterDelete = TidewayCSTModel.inspect(editor)
        #expect(afterDelete.rules.count == 3)
        #expect(afterDelete.rules.map(\.kind) == [.compound, .ruleSet, .ipPrivate])

        // Modify FINAL outbound.
        try await TidewayCSTModel.setFinalOutbound(editor, target: "DIRECT")
        let afterFinal = TidewayCSTModel.inspect(editor)
        #expect(afterFinal.finalOutbound == "DIRECT")

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        route = try #require(root["route"] as? [String: Any])
        rules = try #require(route["rules"] as? [[String: Any]])
        #expect((route["final"] as? String) == "DIRECT")
        #expect((rules[1]["rule_set"] as? [String]) == ["geosite-cn"])
        #expect((rules[1]["action"] as? String) == "reject")
        #expect((rules[2]["ip_is_private"] as? Bool) == true)
    }

    @Test("DNS DoH (https), FakeIP (fakeip) and Hosts (hosts) never emit deprecated address format")
    @MainActor
    func dnsDoHFakeIPAndHostsModernFormat() async throws {
        let initialJSONC = """
        // DNS 測試設定
        {
          "log": { "level": "info" }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "dns-modern")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)
        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .cloudflare,
            customDoHURL: "",
            fakeIP: true,
            strategy: "prefer_ipv4",
            hosts: [TidewayHostMapping(domain: "nas.local", ips: ["192.168.1.50", "fd00::50"])]
        )

        #expect(editor.snapshot?.state == .syntaxValid)
        var root = try TidewayCSTTestHarness.rootJSONObject(editor)
        var dns = try #require(root["dns"] as? [String: Any])
        var servers = try #require(dns["servers"] as? [[String: Any]])
        var dnsRules = try #require(dns["rules"] as? [[String: Any]])

        // Must never emit legacy `"address": "https://..."` or any `"address"` key in dns.servers.
        for server in servers {
            #expect(server["address"] == nil)
        }

        let localServer = try #require(servers.first { ($0["type"] as? String) == "local" })
        #expect((localServer["tag"] as? String) == "system")

        let dohServer = try #require(servers.first { ($0["type"] as? String) == "https" })
        #expect(((dohServer["server"] as? String) ?? "").isEmpty == false)
        #expect((dohServer["server_port"] as? Int) == 443)

        let fakeIPServer = try #require(servers.first { ($0["type"] as? String) == "fakeip" })
        let fakeIPTag = try #require(fakeIPServer["tag"] as? String)
        #expect(dnsRules.contains { rule in
            let qtypes = rule["query_type"] as? [String] ?? []
            return qtypes.contains("A") && (rule["action"] as? String) == "route" && (rule["server"] as? String) == fakeIPTag
        })

        let hostsServer = try #require(servers.first { ($0["type"] as? String) == "hosts" })
        let hostsTag = try #require(hostsServer["tag"] as? String)
        let predefined = try #require(hostsServer["predefined"] as? [String: Any])
        #expect((predefined["nas.local"] as? [String]) == ["192.168.1.50", "fd00::50"])
        #expect(dnsRules.contains { rule in
            let domains = rule["domain"] as? [String] ?? []
            return domains.contains("nas.local") && (rule["action"] as? String) == "route" && (rule["server"] as? String) == hostsTag
        })
        #expect((dns["strategy"] as? String) == "prefer_ipv4")

        let projection1 = TidewayCSTModel.inspect(editor)
        #expect(projection1.networkDNS.dnsPreset == .cloudflare)
        #expect(projection1.networkDNS.fakeIPEnabled == true)
        #expect(projection1.networkDNS.dnsStrategy == "prefer_ipv4")
        #expect(projection1.networkDNS.hosts.contains { $0.domain == "nas.local" && $0.ips == ["192.168.1.50", "fd00::50"] })

        // Switch to custom domain-based DoH URL without FakeIP/Hosts.
        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .custom,
            customDoHURL: "https://dns.quad9.net/dns-query",
            fakeIP: false,
            strategy: "ipv4_only",
            hosts: []
        )

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        dns = try #require(root["dns"] as? [String: Any])
        servers = try #require(dns["servers"] as? [[String: Any]])
        dnsRules = try #require(dns["rules"] as? [[String: Any]])

        for server in servers {
            #expect(server["address"] == nil)
        }
        let customDoH = try #require(servers.first { ($0["type"] as? String) == "https" })
        #expect((customDoH["server"] as? String) == "dns.quad9.net")
        #expect((customDoH["path"] as? String) == "/dns-query")
        #expect((customDoH["domain_resolver"] as? String) == "system")
        #expect(servers.contains { ($0["type"] as? String) == "fakeip" } == false)
        #expect(servers.contains { ($0["type"] as? String) == "hosts" } == false)
        #expect((dns["strategy"] as? String) == "ipv4_only")

        let projection2 = TidewayCSTModel.inspect(editor)
        #expect(projection2.networkDNS.dnsPreset == .custom)
        #expect(projection2.networkDNS.fakeIPEnabled == false)
        #expect(projection2.networkDNS.dnsStrategy == "ipv4_only")
        #expect(projection2.networkDNS.hosts.isEmpty)
    }

    @Test("Direct local DNS presets, custom formats, direct-rule auto-sync, pure-IP filtering, and sing-box check")
    @MainActor
    func directLocalDNSConfigAndRuleSync() async throws {
        func runCoreChecks(label: String, data: Data, dir: URL) throws {
            let cfgFile = dir.appendingPathComponent("\(label).json")
            try data.write(to: cfgFile)
            for (name, binName, args) in [
                ("sing-box", "sing-box", ["check", "-c", cfgFile.path]),
                ("NativeCoreWorker", "NativeCoreWorker", ["--mode", "check", "--config", cfgFile.path])
            ] {
                let proc = Process()
                proc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/\(binName)")
                proc.arguments = args
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                try proc.run()
                proc.waitUntilExit()
                let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                #expect(proc.terminationStatus == 0, "\(name) failed for \(label): \(errText)")
            }
        }

        let initialJSONC = """
        {
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": {
            "servers": [
              { "type": "local", "tag": "system" },
              { "type": "https", "tag": "remote-dns", "server": "1.1.1.1", "server_port": 443, "path": "/dns-query" }
            ],
            "rules": [
              { "domain_suffix": ["corp.internal"], "action": "route", "server": "system" }
            ],
            "final": "remote-dns"
          },
          "route": {
            "default_domain_resolver": "remote-dns",
            "final": "Proxy",
            "rule_set": [
              { "tag": "cn-direct", "type": "inline", "rules": [{ "domain_suffix": ["cn", "qq.com"] }] },
              { "tag": "geoip-cn", "type": "inline", "rules": [{ "ip_cidr": ["114.114.114.0/24"] }] }
            ],
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" },
              { "clash_mode": "Direct", "action": "route", "outbound": "DIRECT" },
              { "clash_mode": "Global", "action": "route", "outbound": "Proxy" },
              { "domain_suffix": ["baidu.com"], "action": "route", "outbound": "DIRECT" },
              { "rule_set": ["cn-direct", "geoip-cn"], "action": "route", "outbound": "DIRECT" },
              { "rule_set": ["geoip-cn"], "action": "route", "outbound": "DIRECT" },
              { "ip_is_private": true, "action": "route", "outbound": "DIRECT" },
              { "process_name": ["WeChat"], "action": "route", "outbound": "DIRECT" },
              {
                "type": "logical",
                "mode": "and",
                "rules": [{ "domain_suffix": ["steampowered.com"] }, { "port": [27015] }],
                "action": "route",
                "outbound": "DIRECT"
              },
              {
                "type": "logical",
                "mode": "or",
                "rules": [{ "domain_suffix": ["apple.com"] }, { "ip_cidr": ["17.0.0.0/8"] }],
                "action": "route",
                "outbound": "DIRECT"
              }
            ]
          }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "direct-local-dns")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Apply Cloudflare DoH + AliDNS 223.5.5.5 UDP direct local DNS + FakeIP + Hosts.
        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .cloudflare,
            customDoHURL: "",
            directPreset: .alidnsUDP,
            customDirectDNS: "",
            fakeIP: true,
            strategy: "prefer_ipv4",
            hosts: [TidewayHostMapping(domain: "nas.local", ips: ["192.168.1.10"])]
        )

        var root = try TidewayCSTTestHarness.rootJSONObject(editor)
        var dns = try #require(root["dns"] as? [String: Any])
        var servers = try #require(dns["servers"] as? [[String: Any]])
        var dnsRules = try #require(dns["rules"] as? [[String: Any]])
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let route = try #require(root["route"] as? [String: Any])

        // Direct server configured cleanly without detour (sing-box 1.14 forbids empty direct detour).
        let directServer = try #require(servers.first { ($0["tag"] as? String) == "direct-dns" })
        #expect((directServer["type"] as? String) == "udp")
        #expect((directServer["server"] as? String) == "223.5.5.5")
        #expect((directServer["server_port"] as? Int) == 53)
        #expect(directServer["detour"] == nil)

        // DIRECT outbound and route.default_domain_resolver must switch away from remote-dns -> direct-dns.
        let directOutbound = try #require(outbounds.first { ($0["tag"] as? String) == "DIRECT" })
        #expect((directOutbound["domain_resolver"] as? String) == "direct-dns")
        #expect((route["default_domain_resolver"] as? String) == "direct-dns")

        // Verify rule ordering: tideway-hosts -> user corp.internal -> direct-dns rules -> fakeip-dns.
        let hostsIdx = try #require(dnsRules.firstIndex { ($0["server"] as? String) == "tideway-hosts" })
        let userIdx = try #require(dnsRules.firstIndex { ($0["domain_suffix"] as? [String]) == ["corp.internal"] })
        let directBaiduIdx = try #require(dnsRules.firstIndex {
            ($0["server"] as? String) == "direct-dns" && ($0["domain_suffix"] as? [String]) == ["baidu.com"]
        })
        let directRSIdx = try #require(dnsRules.firstIndex {
            ($0["server"] as? String) == "direct-dns" && ($0["rule_set"] as? [String]) == ["cn-direct"]
        })
        let directAppleIdx = try #require(dnsRules.firstIndex {
            ($0["server"] as? String) == "direct-dns" && ($0["domain_suffix"] as? [String]) == ["apple.com"]
        })
        let fakeIPIdx = try #require(dnsRules.firstIndex { ($0["server"] as? String) == "fakeip-dns" })
        #expect(hostsIdx < userIdx)
        #expect(userIdx < directBaiduIdx)
        #expect(directBaiduIdx < fakeIPIdx)
        #expect(directRSIdx < fakeIPIdx)
        #expect(directAppleIdx < fakeIPIdx)
        #expect(dnsRules.contains { ($0["server"] as? String) == "direct-dns" && ($0["clash_mode"] as? String) == "Direct" })

        // Pure-IP rule_set, ip_is_private, process_name, and port-bound logical AND must NOT enter dns.rules.
        #expect(!dnsRules.contains { ($0["rule_set"] as? [String] ?? []).contains("geoip-cn") })
        #expect(!dnsRules.contains { $0["ip_is_private"] != nil })
        #expect(!dnsRules.contains { $0["process_name"] != nil })
        #expect(!dnsRules.contains { ($0["domain_suffix"] as? [String]) == ["steampowered.com"] })

        let proj1 = TidewayCSTModel.inspect(editor)
        #expect(proj1.networkDNS.dnsPreset == .cloudflare)
        #expect(proj1.networkDNS.directDNSPreset == .alidnsUDP)
        #expect(proj1.networkDNS.customDirectDNSAddress.isEmpty)

        try runCoreChecks(label: "direct-dns-alidns-udp", data: try editor.serializedNative(try editor.rootReference()), dir: tempDir)

        // 2. Dynamic rule sync: adding a DIRECT rule mirrors to dns.rules; switching target to Proxy removes it.
        var newDirect = TidewayRuleDraft()
        newDirect.kind = .domainSuffix
        newDirect.matchValue = "bilibili.com"
        newDirect.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: newDirect)

        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        dns = try #require(root["dns"] as? [String: Any])
        dnsRules = try #require(dns["rules"] as? [[String: Any]])
        #expect(dnsRules.contains {
            ($0["server"] as? String) == "direct-dns" && ($0["domain_suffix"] as? [String]) == ["bilibili.com"]
        })

        let addedIdx = try #require(TidewayCSTModel.rawRouteRules(editor).firstIndex {
            ($0["domain_suffix"] as? [String]) == ["bilibili.com"]
        })
        try await TidewayCSTModel.updateRuleTarget(editor, index: addedIdx, targetPolicy: "Proxy")
        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        dns = try #require(root["dns"] as? [String: Any])
        dnsRules = try #require(dns["rules"] as? [[String: Any]])
        #expect(!dnsRules.contains { ($0["domain_suffix"] as? [String]) == ["bilibili.com"] })

        // 3. Custom direct DNS formats: IP:port, domain-based DoH/DoT, and round-trip inspect + sing-box check.
        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .custom,
            customDoHURL: "https://dns.quad9.net/dns-query",
            directPreset: .custom,
            customDirectDNS: "192.168.1.1:5353",
            fakeIP: false,
            strategy: "prefer_ipv4",
            hosts: []
        )
        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        dns = try #require(root["dns"] as? [String: Any])
        servers = try #require(dns["servers"] as? [[String: Any]])
        let customDirectUDP = try #require(servers.first { ($0["tag"] as? String) == "direct-dns" })
        #expect((customDirectUDP["type"] as? String) == "udp")
        #expect((customDirectUDP["server"] as? String) == "192.168.1.1")
        #expect((customDirectUDP["server_port"] as? Int) == 5353)
        let remoteQuad9 = try #require(servers.first { ($0["tag"] as? String) == "remote-dns" })
        #expect((remoteQuad9["domain_resolver"] as? String) == "direct-dns")
        let proj2 = TidewayCSTModel.inspect(editor)
        #expect(proj2.networkDNS.directDNSPreset == .custom)
        #expect(proj2.networkDNS.customDirectDNSAddress == "192.168.1.1:5353")
        try runCoreChecks(label: "direct-dns-custom-ip-port", data: try editor.serializedNative(try editor.rootReference()), dir: tempDir)

        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .cloudflare,
            customDoHURL: "",
            directPreset: .custom,
            customDirectDNS: "tls://dns.alidns.com",
            fakeIP: false,
            strategy: "prefer_ipv4",
            hosts: []
        )
        root = try TidewayCSTTestHarness.rootJSONObject(editor)
        dns = try #require(root["dns"] as? [String: Any])
        servers = try #require(dns["servers"] as? [[String: Any]])
        let customDirectDoT = try #require(servers.first { ($0["tag"] as? String) == "direct-dns" })
        #expect((customDirectDoT["type"] as? String) == "tls")
        #expect((customDirectDoT["server"] as? String) == "dns.alidns.com")
        #expect((customDirectDoT["server_port"] as? Int) == 853)
        #expect((customDirectDoT["domain_resolver"] as? String) == "system")
        let proj3 = TidewayCSTModel.inspect(editor)
        #expect(proj3.networkDNS.directDNSPreset == .custom)
        #expect(proj3.networkDNS.customDirectDNSAddress == "tls://dns.alidns.com")
        try runCoreChecks(label: "direct-dns-custom-dot", data: try editor.serializedNative(try editor.rootReference()), dir: tempDir)

        // 4. Invalid custom direct DNS addresses reject cleanly with zero CST mutation.
        let beforeBadBytes = try editor.serializedNative(try editor.rootReference())
        for bad in ["", "ftp://223.5.5.5", "223.5.5.5:99999", "223.5.5.5:0", "not-an-ip-without-scheme"] {
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.applyDNSSettings(
                    editor,
                    preset: .cloudflare,
                    customDoHURL: "",
                    directPreset: .custom,
                    customDirectDNS: bad,
                    fakeIP: false,
                    strategy: "prefer_ipv4",
                    hosts: []
                )
            }
        }
        let afterBadBytes = try editor.serializedNative(try editor.rootReference())
        #expect(afterBadBytes == beforeBadBytes)
    }

    @Test("T5-CST: DST-PORT validates multi-range, mixed, and invalid tokens and upsertProxyNode rejects policy group/reserved tag collisions")
    @MainActor
    func dstPortValidationAndOutboundTagCollision() async throws {
        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": { "final": "Proxy", "rules": [] }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "t5-cst")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // 1. Invalid / mixed DST-PORT tokens must fail with NativeUIFailure
        for badPortExpr in ["80, bogus", "100, 200-300", "bad:port", "443-80", "0", "65536", "80,,443"] {
            var badRule = TidewayRuleDraft()
            badRule.kind = .dstPort
            badRule.matchValue = badPortExpr
            badRule.targetPolicy = "DIRECT"
            await #expect(throws: NativeUIFailure.self, "Expected rejection for dstPort=\(badPortExpr)") {
                try await TidewayCSTModel.upsertRule(editor, draft: badRule)
            }
        }

        // 2. Valid multi-range DST-PORT emits split array ["80:443", "8000:8080"]
        var multiRangeRule = TidewayRuleDraft()
        multiRangeRule.kind = .dstPort
        multiRangeRule.matchValue = "80-443, 8000:8080"
        multiRangeRule.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: multiRangeRule)

        let rootAfterRule = try TidewayCSTTestHarness.rootJSONObject(editor)
        let rules = try #require((rootAfterRule["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        let rangeRuleObj = try #require(rules.first { $0["port_range"] != nil })
        #expect(rangeRuleObj["port_range"] as? [String] == ["80:443", "8000:8080"])

        // Verify with NativeCoreWorker --mode check
        let rootRef = try editor.rootReference()
        let serialized = try editor.serializedNative(rootRef)
        let workerPath = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let cfgFile = tempDir.appendingPathComponent("check-dstport.json")
        try serialized.write(to: cfgFile)
        let checkProc = Process()
        checkProc.executableURL = workerPath
        checkProc.arguments = ["--mode", "check", "--config", cfgFile.path]
        let stderrPipe = Pipe()
        checkProc.standardError = stderrPipe
        checkProc.standardOutput = Pipe()
        try checkProc.run()
        checkProc.waitUntilExit()
        let checkErr = String(decoding: stderrPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(checkProc.terminationStatus == 0, "NativeCoreWorker --mode check failed: \(checkErr)")

        // 3. Proxy node tag collision against policy group "Proxy" and reserved "REJECT"
        for collidingTag in ["Proxy", "DIRECT", "REJECT"] {
            var badNode = TidewayProxyNodeDraft()
            badNode.proto = .socks
            badNode.tag = collidingTag
            badNode.server = "127.0.0.1"
            badNode.serverPort = 1080
            await #expect(throws: NativeUIFailure.self, "Expected tag collision rejection for \(collidingTag)") {
                try await TidewayCSTModel.upsertProxyNode(editor, draft: badNode, addToDefaultGroup: false)
            }
        }

        // Valid node created, then rename attempt to "Proxy" also fails
        var okNode = TidewayProxyNodeDraft()
        okNode.proto = .socks
        okNode.tag = "Node-1"
        okNode.server = "127.0.0.1"
        okNode.serverPort = 1080
        try await TidewayCSTModel.upsertProxyNode(editor, draft: okNode, addToDefaultGroup: true)

        var renameToProxy = okNode
        renameToProxy.originalTag = "Node-1"
        renameToProxy.tag = "Proxy"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: renameToProxy, addToDefaultGroup: false)
        }
    }

    @Test("T5-CST: upsertPolicyGroup and upsertRuleSet prevent silent overwrite, endpoint/outbound/reserved tag collisions, and rename collisions")
    @MainActor
    func policyGroupAndRuleSetUniquenessGuards() async throws {
        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "socks", "tag": "Node-1", "server": "127.0.0.1", "server_port": 1080 },
            { "type": "selector", "tag": "Proxy", "outbounds": ["Node-1", "DIRECT"], "default": "Node-1" }
          ],
          "endpoints": [
            {
              "type": "wireguard",
              "tag": "WG-Home",
              "address": ["10.0.0.2/32"],
              "private_key": "dGVzdC1wcml2YXRlLWtleS0xMjM0NTY3ODkwMTIzNDU2",
              "peers": [
                {
                  "address": "127.0.0.1",
                  "port": 51820,
                  "public_key": "dGVzdC1wdWJsaWMta2V5LTEyMzQ1Njc4OTAxMjM0NTY=",
                  "allowed_ips": ["0.0.0.0/0"]
                }
              ]
            }
          ],
          "route": {
            "final": "Proxy",
            "rule_set": [
              { "tag": "rs-a", "type": "remote", "format": "binary", "url": "https://example.com/a.srs" },
              { "tag": "rs-b", "type": "remote", "format": "binary", "url": "https://example.com/b.srs" }
            ],
            "rules": [
              { "rule_set": ["rs-b"], "action": "route", "outbound": "Proxy" }
            ]
          }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "t5-group-ruleset-guard")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // 1. Policy group create with originalTag == nil must NOT overwrite existing group/node/endpoint or use reserved tags
        for blockedGroupTag in ["Proxy", "Node-1", "WG-Home", "DIRECT", "direct", "REJECT", "selector", "urltest", "block", "dns"] {
            var badCreate = TidewayPolicyGroupDraft()
            badCreate.originalTag = nil
            badCreate.tag = blockedGroupTag
            badCreate.kind = .urltest
            badCreate.members = ["Node-1"]
            await #expect(throws: NativeUIFailure.self, "Expected create rejection for policy group tag \(blockedGroupTag)") {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badCreate)
            }
        }
        let afterBlockedCreates = TidewayCSTModel.inspect(editor)
        #expect(afterBlockedCreates.policyGroups.count == 1)
        #expect(afterBlockedCreates.policyGroups[0].kind == .selector)

        // 2. Create valid group "HK", then reject rename to existing outbound/group/endpoint/reserved tags
        var hkGroup = TidewayPolicyGroupDraft()
        hkGroup.tag = "HK"
        hkGroup.kind = .selector
        hkGroup.members = ["Node-1", "DIRECT"]
        hkGroup.defaultMember = "Node-1"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: hkGroup)

        for collidingRename in ["Proxy", "Node-1", "WG-Home", "REJECT", "direct"] {
            var badRename = hkGroup
            badRename.originalTag = "HK"
            badRename.tag = collidingRename
            await #expect(throws: NativeUIFailure.self, "Expected rename rejection for HK -> \(collidingRename)") {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badRename)
            }
        }

        // Valid rename "HK" -> "HK-Select" succeeds
        var validRename = hkGroup
        validRename.originalTag = "HK"
        validRename.tag = "HK-Select"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: validRename)
        #expect(TidewayCSTModel.inspect(editor).policyGroups.contains { $0.tag == "HK-Select" })

        // 3. Rule-set create with originalTag == nil must NOT overwrite "rs-a"; rename "rs-b" -> "rs-a" must throw
        var overwriteRS = TidewayRuleSetDraft()
        overwriteRS.originalTag = nil
        overwriteRS.tag = "rs-a"
        overwriteRS.isRemote = true
        overwriteRS.url = "https://example.com/override.srs"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRuleSet(editor, draft: overwriteRS)
        }
        let rsAfterCreateCollision = TidewayCSTModel.inspect(editor).ruleSets
        #expect(rsAfterCreateCollision.first { $0.tag == "rs-a" }?.draft.url == "https://example.com/a.srs")

        var renameCollideRS = try #require(rsAfterCreateCollision.first { $0.tag == "rs-b" }?.draft)
        renameCollideRS.tag = "rs-a"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRuleSet(editor, draft: renameCollideRS)
        }

        // Valid rule-set rename "rs-b" -> "rs-c" updates rule reference cleanly
        var validRenameRS = try #require(TidewayCSTModel.inspect(editor).ruleSets.first { $0.tag == "rs-b" }?.draft)
        validRenameRS.tag = "rs-c"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: validRenameRS)
        let finalProj = TidewayCSTModel.inspect(editor)
        #expect(finalProj.ruleSets.map(\.tag) == ["rs-a", "rs-c"])
        #expect(finalProj.rules.contains { $0.kind == .ruleSet && $0.draft.matchValue == "rs-c" })

        // Verify resulting JSON passes NativeCoreWorker --mode check
        let rootRef = try editor.rootReference()
        let serialized = try editor.serializedNative(rootRef)
        let cfgFile = tempDir.appendingPathComponent("check-group-rs.json")
        try serialized.write(to: cfgFile)
        let checkProc = Process()
        checkProc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        checkProc.arguments = ["--mode", "check", "--config", cfgFile.path]
        let stderrPipe = Pipe()
        checkProc.standardError = stderrPipe
        checkProc.standardOutput = Pipe()
        try checkProc.run()
        checkProc.waitUntilExit()
        let checkErr = String(decoding: stderrPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(checkProc.terminationStatus == 0, "NativeCoreWorker --mode check failed: \(checkErr)")
    }

    @Test("T5-CST: applyTLSFields gates TLS on tlsEnabled and gates tls.reality strictly on VLESS + realityEnabled")
    @MainActor
    func tlsAndRealityStrictGating() async throws {
        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": { "final": "Proxy", "rules": [] }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "t5-tls-gate")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // 1. .http with tlsEnabled == false and stale TLS/Reality subfields must omit "tls"
        var httpDraft = TidewayProxyNodeDraft()
        httpDraft.proto = .http
        httpDraft.tag = "HTTP-NoTLS"
        httpDraft.server = "proxy.example.com"
        httpDraft.serverPort = 8080
        httpDraft.tlsEnabled = false
        httpDraft.tlsServerName = "stale-sni.example.com"
        httpDraft.tlsInsecure = true
        httpDraft.tlsALPN = "h2"
        httpDraft.utlsFingerprint = "chrome"
        httpDraft.realityEnabled = false
        httpDraft.realityPublicKey = "stale-reality-pub"
        httpDraft.realityShortID = "abcd"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: httpDraft, addToDefaultGroup: false)

        // 2. .http with realityEnabled == true (even if mutated directly) must still NOT enable TLS/reality
        var httpBadRealityDraft = httpDraft
        httpBadRealityDraft.tag = "HTTP-IgnoreReality"
        httpBadRealityDraft.realityEnabled = true
        try await TidewayCSTModel.upsertProxyNode(editor, draft: httpBadRealityDraft, addToDefaultGroup: false)

        // 3. .trojan with tlsEnabled == true, realityEnabled == false, stale realityPublicKey must omit tls.reality
        var trojanDraft = TidewayProxyNodeDraft()
        trojanDraft.proto = .trojan
        trojanDraft.tag = "Trojan-NoReality"
        trojanDraft.server = "trojan.example.com"
        trojanDraft.serverPort = 443
        trojanDraft.password = "secret"
        trojanDraft.tlsEnabled = true
        trojanDraft.tlsServerName = "trojan.example.com"
        trojanDraft.realityEnabled = false
        trojanDraft.realityPublicKey = "leaked-reality-pub"
        trojanDraft.realityShortID = "01ab"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: trojanDraft, addToDefaultGroup: false)

        // 4. .http initially TLS-enabled, then edited to tlsEnabled == false with stale SNI removes "tls"
        var httpWasTLS = TidewayProxyNodeDraft()
        httpWasTLS.proto = .http
        httpWasTLS.tag = "HTTP-ToggleOff"
        httpWasTLS.server = "tls.example.com"
        httpWasTLS.serverPort = 443
        httpWasTLS.tlsEnabled = true
        httpWasTLS.tlsServerName = "tls.example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: httpWasTLS, addToDefaultGroup: false)

        var httpTurnOff = try #require(TidewayCSTModel.inspect(editor).nodes.first { $0.tag == "HTTP-ToggleOff" }?.draft)
        httpTurnOff.tlsEnabled = false
        try await TidewayCSTModel.upsertProxyNode(editor, draft: httpTurnOff, addToDefaultGroup: false)

        let root = try TidewayCSTTestHarness.rootJSONObject(editor)
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])

        let httpNoTLS = try #require(outbounds.first { ($0["tag"] as? String) == "HTTP-NoTLS" })
        #expect(httpNoTLS["tls"] == nil)

        let httpIgnoreReality = try #require(outbounds.first { ($0["tag"] as? String) == "HTTP-IgnoreReality" })
        #expect(httpIgnoreReality["tls"] == nil)

        let trojanObj = try #require(outbounds.first { ($0["tag"] as? String) == "Trojan-NoReality" })
        let trojanTLS = try #require(trojanObj["tls"] as? [String: Any])
        #expect((trojanTLS["enabled"] as? Bool) == true)
        #expect(trojanTLS["reality"] == nil)

        let httpToggledOff = try #require(outbounds.first { ($0["tag"] as? String) == "HTTP-ToggleOff" })
        #expect(httpToggledOff["tls"] == nil)
    }

    @Test("R10: VLESS Reality uTLS/public_key, Hysteria2 realm cleanup, Snell v4->v6 mode, SS2022 PSK, TUIC UUID, and urltest interval validation")
    @MainActor
    func r10ProtocolAndGroupValidationHardening() async throws {
        func runCoreChecks(label: String, editor: NativeEditorController, dir: URL) throws {
            let data = try editor.serializedNative(try editor.rootReference())
            let cfgFile = dir.appendingPathComponent("\(label).json")
            try data.write(to: cfgFile)
            for (name, binName, args) in [
                ("sing-box", "sing-box", ["check", "-c", cfgFile.path]),
                ("NativeCoreWorker", "NativeCoreWorker", ["--mode", "check", "--config", cfgFile.path])
            ] {
                let proc = Process()
                proc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/\(binName)")
                proc.arguments = args
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                try proc.run()
                proc.waitUntilExit()
                let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                #expect(proc.terminationStatus == 0, "\(name) failed for \(label): \(errText)")
            }
        }

        let validRealityPK = Data(repeating: 0x3A, count: 32)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let validSS16 = Data(repeating: 0x11, count: 16).base64EncodedString()
        let validSS32 = Data(repeating: 0x22, count: 32).base64EncodedString()

        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" },
            {
              "type": "hysteria2",
              "tag": "HY2-Realm",
              "realm": {
                "server_url": "https://realm.example.com",
                "realm_id": "test",
                "stun_servers": ["stun.example.com:3478"]
              },
              "password": "hy2-password",
              "tls": { "enabled": true }
            },
            {
              "type": "snell",
              "tag": "Snell-Upgrade",
              "version": 4,
              "server": "snell.example.com",
              "server_port": 6160,
              "psk": "snell-psk",
              "obfs_mode": "http",
              "obfs_host": "cdn.example.com"
            }
          ],
          "route": { "final": "Proxy", "rules": [] }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "r10-hardening")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)
        let baselineBytes = try editor.serializedNative(try editor.rootReference())

        // 1. VLESS + Reality rejects empty utlsFingerprint, empty public_key, and standard/padded public_key without mutating CST
        var badRealityNoUTLS = TidewayProxyNodeDraft()
        badRealityNoUTLS.proto = .vless
        badRealityNoUTLS.tag = "Bad-VLESS-NoUTLS"
        badRealityNoUTLS.server = "vless.example.com"
        badRealityNoUTLS.serverPort = 443
        badRealityNoUTLS.uuid = "11111111-2222-3333-4444-555555555555"
        badRealityNoUTLS.realityEnabled = true
        badRealityNoUTLS.realityPublicKey = validRealityPK
        badRealityNoUTLS.utlsFingerprint = ""
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badRealityNoUTLS, addToDefaultGroup: false)
        }

        for badPK in ["", "not-base64", Data(repeating: 0x3A, count: 32).base64EncodedString(), "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"] {
            var badRealityPK = badRealityNoUTLS
            badRealityPK.tag = "Bad-VLESS-PK"
            badRealityPK.utlsFingerprint = "chrome"
            badRealityPK.realityPublicKey = badPK
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.upsertProxyNode(editor, draft: badRealityPK, addToDefaultGroup: false)
            }
        }

        // 2. Shadowsocks 2022 rejects invalid PSKs
        for (method, badPassword) in [
            ("2022-blake3-aes-128-gcm", "plain-password"),
            ("2022-blake3-aes-128-gcm", ""),
            ("2022-blake3-aes-128-gcm", validSS32),
            ("2022-blake3-aes-256-gcm", validSS16),
            ("2022-blake3-chacha20-poly1305", "\(validSS32):\(validSS32)")
        ] {
            var badSS = TidewayProxyNodeDraft()
            badSS.proto = .shadowsocks
            badSS.tag = "Bad-SS2022"
            badSS.server = "ss.example.com"
            badSS.serverPort = 8388
            badSS.method = method
            badSS.password = badPassword
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.upsertProxyNode(editor, draft: badSS, addToDefaultGroup: false)
            }
        }

        // 3. TUIC rejects malformed/empty UUID
        for badUUID in ["", "not-a-uuid", "11111111-2222-3333-4444-55555555555"] {
            var badTUIC = TidewayProxyNodeDraft()
            badTUIC.proto = .tuic
            badTUIC.tag = "Bad-TUIC"
            badTUIC.server = "tuic.example.com"
            badTUIC.serverPort = 443
            badTUIC.uuid = badUUID
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.upsertProxyNode(editor, draft: badTUIC, addToDefaultGroup: false)
            }
        }

        // 4. urltest group rejects invalid/non-positive interval durations
        for badInterval in ["bad-duration", "-5s", "0", "0s", "10x", "999999999999h"] {
            var badGroup = TidewayPolicyGroupDraft()
            badGroup.tag = "Bad-URLTest"
            badGroup.kind = .urltest
            badGroup.members = ["DIRECT"]
            badGroup.interval = badInterval
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badGroup)
            }
        }

        // Confirm none of the rejected operations mutated the CST
        let afterRejectsBytes = try editor.serializedNative(try editor.rootReference())
        #expect(afterRejectsBytes == baselineBytes)

        // 5. Same-protocol Hysteria2 edit strips stale "realm"
        var hy2Draft = try #require(TidewayCSTModel.inspect(editor).nodes.first { $0.tag == "HY2-Realm" }?.draft)
        hy2Draft.server = "hy2.example.com"
        hy2Draft.serverPort = 8443
        try await TidewayCSTModel.upsertProxyNode(editor, draft: hy2Draft, addToDefaultGroup: false)

        // 6. Direct TidewayCSTModel Snell v4->v6 switch strips v4 "obfs_mode": "http" and "obfs_host" without emitting invalid v6 "mode": "http"
        var snellDraft = try #require(TidewayCSTModel.inspect(editor).nodes.first { $0.tag == "Snell-Upgrade" }?.draft)
        #expect(snellDraft.obfsMode == "http")
        snellDraft.snellVersion = 6
        try await TidewayCSTModel.upsertProxyNode(editor, draft: snellDraft, addToDefaultGroup: false)

        // 7. Valid VLESS+Reality, SS2022 (single + EIH), TUIC, and urltest all commit and pass sing-box & NativeCoreWorker checks
        var validVLESS = badRealityNoUTLS
        validVLESS.tag = "Valid-VLESS-Reality"
        validVLESS.utlsFingerprint = "chrome"
        validVLESS.tlsServerName = "example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: validVLESS, addToDefaultGroup: true)

        var validSS128 = TidewayProxyNodeDraft()
        validSS128.proto = .shadowsocks
        validSS128.tag = "Valid-SS128-EIH"
        validSS128.server = "ss.example.com"
        validSS128.serverPort = 8388
        validSS128.method = "2022-blake3-aes-128-gcm"
        validSS128.password = "\(validSS16):\(validSS16)"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: validSS128, addToDefaultGroup: true)

        var validSSChaCha = TidewayProxyNodeDraft()
        validSSChaCha.proto = .shadowsocks
        validSSChaCha.tag = "Valid-SSChaCha"
        validSSChaCha.server = "ss2.example.com"
        validSSChaCha.serverPort = 8388
        validSSChaCha.method = "2022-blake3-chacha20-poly1305"
        validSSChaCha.password = validSS32
        try await TidewayCSTModel.upsertProxyNode(editor, draft: validSSChaCha, addToDefaultGroup: true)

        var validTUIC = TidewayProxyNodeDraft()
        validTUIC.proto = .tuic
        validTUIC.tag = "Valid-TUIC"
        validTUIC.server = "tuic.example.com"
        validTUIC.serverPort = 443
        validTUIC.uuid = "11111111-2222-3333-4444-555555555555"
        validTUIC.password = "tuic-pw"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: validTUIC, addToDefaultGroup: true)

        var validURLTest = TidewayPolicyGroupDraft()
        validURLTest.tag = "Valid-URLTest"
        validURLTest.kind = .urltest
        validURLTest.members = ["Valid-VLESS-Reality", "Valid-TUIC"]
        validURLTest.interval = "2m30s"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: validURLTest)

        let root = try TidewayCSTTestHarness.rootJSONObject(editor)
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])
        let hy2Out = try #require(outbounds.first { ($0["tag"] as? String) == "HY2-Realm" })
        #expect(hy2Out["realm"] == nil)
        let snellOut = try #require(outbounds.first { ($0["tag"] as? String) == "Snell-Upgrade" })
        #expect(snellOut["version"] as? Int == 6)
        #expect(snellOut["mode"] == nil)
        #expect(snellOut["obfs_mode"] == nil)
        #expect(snellOut["obfs_host"] == nil)

        try runCoreChecks(label: "r10-valid-all", editor: editor, dir: tempDir)
    }

    @Test("R11: urltest idle_timeout/tolerance/selector switch and WireGuard/SS/HY2/VLESS/Snell/VMess/DNS/TUN/CIDR parity")
    @MainActor
    func r11UrlTestAndCoreParityValidationHardening() async throws {
        func runCoreChecks(label: String, data: Data, dir: URL) throws {
            let cfgFile = dir.appendingPathComponent("\(label).json")
            try data.write(to: cfgFile)
            for (name, binName, args) in [
                ("sing-box", "sing-box", ["check", "-c", cfgFile.path]),
                ("NativeCoreWorker", "NativeCoreWorker", ["--mode", "check", "--config", cfgFile.path])
            ] {
                let proc = Process()
                proc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/\(binName)")
                proc.arguments = args
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()
                try proc.run()
                proc.waitUntilExit()
                let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                #expect(proc.terminationStatus == 0, "\(name) failed for \(label): \(errText)")
            }
        }

        let validWGPriv = Data(repeating: 0x31, count: 32).base64EncodedString()
        let validWGPub = Data(repeating: 0x32, count: 32).base64EncodedString()
        let validRealityPK = Data(repeating: 0x4A, count: 32)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let initialJSONC = """
        {
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 0, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" },
            {
              "type": "urltest",
              "tag": "AutoIdle5m",
              "outbounds": ["DIRECT"],
              "url": "https://www.gstatic.com/generate_204",
              "interval": "3m",
              "tolerance": 50,
              "idle_timeout": "5m"
            }
          ],
          "dns": {
            "servers": [{ "type": "local", "tag": "system" }],
            "final": "system",
            "strategy": "prefer_ipv4"
          },
          "route": {
            "find_process": true,
            "default_domain_resolver": "system",
            "auto_detect_interface": true,
            "final": "Proxy",
            "rules": []
          }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "r11-parity")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baselineBytes = try editor.serializedNative(try editor.rootReference())

        // 1. Group 1 negative checks (zero CST mutation)
        // 1a. urltest interval > 30m default idle_timeout & Int64.max overflow
        for badInterval in ["31m", "1h", "9223372036854775807s"] {
            var badNew = TidewayPolicyGroupDraft()
            badNew.tag = "AutoTooLong"
            badNew.kind = .urltest
            badNew.members = ["DIRECT"]
            badNew.interval = badInterval
            await #expect(throws: NativeUIFailure.self, "Expected urltest rejection for interval=\(badInterval)") {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badNew)
            }
        }

        // 1b. Existing urltest with idle_timeout="5m" rejects interval="10m" when idleTimeout="5m" is kept,
        //     and clearing idleTimeout="" while setting interval="45m" (> 30m default) is also rejected.
        var badEdit = try #require(TidewayCSTModel.inspect(editor).policyGroups.first { $0.tag == "AutoIdle5m" }?.draft)
        badEdit.interval = "10m"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badEdit)
        }
        var badClearEdit = badEdit
        badClearEdit.idleTimeout = ""
        badClearEdit.interval = "45m"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badClearEdit)
        }

        // 1c. urltest tolerance < 0 or > 65535
        for badTol in [-1, 65536, 70000] {
            var badTolGroup = TidewayPolicyGroupDraft()
            badTolGroup.tag = "AutoBadTol"
            badTolGroup.kind = .urltest
            badTolGroup.members = ["DIRECT"]
            badTolGroup.interval = "5m"
            badTolGroup.tolerance = badTol
            await #expect(throws: NativeUIFailure.self, "Expected rejection for tolerance=\(badTol)") {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badTolGroup)
            }
        }

        // 2. Group 2 negative checks (zero CST mutation)
        // 2a. WireGuard invalid keys & invalid CIDRs
        var badWG = TidewayProxyNodeDraft()
        badWG.proto = .wireguard
        badWG.tag = "Bad-WG"
        badWG.server = "wg.example.com"
        badWG.serverPort = 51820
        badWG.wgLocalAddress = "10.0.0.2/32"
        badWG.wgPrivateKey = "wg-private-key"
        badWG.wgPeerPublicKey = validWGPub
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badWG, addToDefaultGroup: false)
        }
        badWG.wgPrivateKey = validWGPriv
        badWG.wgPeerPublicKey = "short-key"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badWG, addToDefaultGroup: false)
        }
        badWG.wgPeerPublicKey = validWGPub
        for badCIDR in ["not-a-cidr", "10.0.0.1/33", "10.0.0.1/01", "fd00::1/129"] {
            badWG.wgLocalAddress = badCIDR
            await #expect(throws: NativeUIFailure.self, "Expected WG rejection for cidr=\(badCIDR)") {
                try await TidewayCSTModel.upsertProxyNode(editor, draft: badWG, addToDefaultGroup: false)
            }
        }

        // 2b. Shadowsocks unsupported cipher
        var badSS = TidewayProxyNodeDraft()
        badSS.proto = .shadowsocks
        badSS.tag = "Bad-SS-Cipher"
        badSS.server = "ss.example.com"
        badSS.serverPort = 8388
        badSS.method = "chacha20-poly1305"
        badSS.password = "pw"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badSS, addToDefaultGroup: false)
        }

        // 2c. Hysteria2 invalid obfsMode
        var badHY2 = TidewayProxyNodeDraft()
        badHY2.proto = .hysteria2
        badHY2.tag = "Bad-HY2-Obfs"
        badHY2.server = "hy2.example.com"
        badHY2.serverPort = 443
        badHY2.password = "pw"
        badHY2.obfsMode = "bogus"
        badHY2.obfsPassword = "obfs"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badHY2, addToDefaultGroup: false)
        }

        // 2d. VLESS Reality & TLS invalid uTLS fingerprint
        var badVLESS = TidewayProxyNodeDraft()
        badVLESS.proto = .vless
        badVLESS.tag = "Bad-VLESS-FP"
        badVLESS.server = "vless.example.com"
        badVLESS.serverPort = 443
        badVLESS.uuid = "11111111-2222-3333-4444-555555555555"
        badVLESS.realityEnabled = true
        badVLESS.realityPublicKey = validRealityPK
        badVLESS.utlsFingerprint = "bogus-fp"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badVLESS, addToDefaultGroup: false)
        }

        // 2e. Snell empty psk & VMess/VLESS empty/bad uuid
        var badSnell = TidewayProxyNodeDraft()
        badSnell.proto = .snell
        badSnell.tag = "Bad-Snell"
        badSnell.server = "snell.example.com"
        badSnell.serverPort = 6160
        badSnell.psk = "   "
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertProxyNode(editor, draft: badSnell, addToDefaultGroup: false)
        }

        for proto in [TidewayNodeProtocol.vmess, .vless] {
            for badUUID in ["", "not-a-uuid"] {
                var badUUIDDraft = TidewayProxyNodeDraft()
                badUUIDDraft.proto = proto
                badUUIDDraft.tag = "Bad-UUID"
                badUUIDDraft.server = "edge.example.com"
                badUUIDDraft.serverPort = 443
                badUUIDDraft.uuid = badUUID
                await #expect(throws: NativeUIFailure.self) {
                    try await TidewayCSTModel.upsertProxyNode(editor, draft: badUUIDDraft, addToDefaultGroup: false)
                }
            }
        }

        // 2f. applyDNSSettings bad port & non-IP hosts
        for badURL in ["https://dns.example.com:99999/dns-query", "https://dns.example.com:0/dns-query"] {
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.applyDNSSettings(
                    editor,
                    preset: .custom,
                    customDoHURL: badURL,
                    fakeIP: false,
                    strategy: "prefer_ipv4",
                    hosts: []
                )
            }
        }
        for badHostIP in ["not-an-ip", "[::1]"] {
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.applyDNSSettings(
                    editor,
                    preset: .systemOnly,
                    customDoHURL: "",
                    fakeIP: false,
                    strategy: "prefer_ipv4",
                    hosts: [TidewayHostMapping(domain: "bad.local", ips: [badHostIP])]
                )
            }
        }

        // 2g. setEnhancedTUN bad CIDR & upsertRule .ipCIDR bad CIDR
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.setEnhancedTUN(editor, enabled: true, address: "not-a-cidr", mtu: 9000)
        }
        var badCIDRRule = TidewayRuleDraft()
        badCIDRRule.kind = .ipCIDR
        badCIDRRule.matchValue = "not-an-ip"
        badCIDRRule.targetPolicy = "DIRECT"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRule(editor, draft: badCIDRRule)
        }

        // Verify ALL negative rejections caused ZERO CST mutation
        let afterRejectsBytes = try editor.serializedNative(try editor.rootReference())
        #expect(afterRejectsBytes == baselineBytes)

        // 3. Positive fixes & core parity:
        // 3a. Switch AutoIdle5m (which has "idle_timeout": "5m") from urltest -> selector strips stale "idle_timeout"
        var switchToSelector = try #require(TidewayCSTModel.inspect(editor).policyGroups.first { $0.tag == "AutoIdle5m" }?.draft)
        switchToSelector.kind = .selector
        switchToSelector.defaultMember = "DIRECT"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: switchToSelector)

        let afterSwitchRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let afterSwitchOutbounds = try #require(afterSwitchRoot["outbounds"] as? [[String: Any]])
        let switchedObj = try #require(afterSwitchOutbounds.first { ($0["tag"] as? String) == "AutoIdle5m" })
        #expect(switchedObj["type"] as? String == "selector")
        #expect(switchedObj["idle_timeout"] == nil)

        // 3b. Valid urltest (interval = "30m", tolerance = 65535) + valid WireGuard (IPv4 + IPv6 CIDR + 32B keys) + valid DNS + valid IP-CIDR rule
        var okURLTest = TidewayPolicyGroupDraft()
        okURLTest.tag = "Auto30m"
        okURLTest.kind = .urltest
        okURLTest.members = ["DIRECT"]
        okURLTest.interval = "30m"
        okURLTest.tolerance = 65535
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: okURLTest)

        var okWG = TidewayProxyNodeDraft()
        okWG.proto = .wireguard
        okWG.tag = "Valid-WG"
        okWG.server = "127.0.0.1"
        okWG.serverPort = 51820
        okWG.wgLocalAddress = "10.0.0.2/32, fd00::2/128"
        okWG.wgPrivateKey = validWGPriv
        okWG.wgPeerPublicKey = validWGPub
        try await TidewayCSTModel.upsertProxyNode(editor, draft: okWG, addToDefaultGroup: true)

        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .custom,
            customDoHURL: "https://1.1.1.1:443/dns-query",
            fakeIP: false,
            strategy: "prefer_ipv4",
            hosts: [TidewayHostMapping(domain: "ok.local", ips: ["127.0.0.1", "::1"])]
        )

        var okCIDRRule = TidewayRuleDraft()
        okCIDRRule.kind = .ipCIDR
        okCIDRRule.matchValue = "10.0.0.0/8, fc00::/7"
        okCIDRRule.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: okCIDRRule)

        let finalBytes = try editor.serializedNative(try editor.rootReference())
        try runCoreChecks(label: "r11-valid-all", data: finalBytes, dir: tempDir)

        // 3c. Verify sing-box run actually starts cleanly on the urltest config (without interval > idle_timeout panic/fatal)
        // Strip wireguard endpoint (not needed for urltest startup) and services (no api listener needed) for ephemeral run probe
        var runObj = try #require(try JSONSerialization.jsonObject(with: finalBytes) as? [String: Any])
        runObj.removeValue(forKey: "endpoints")
        runObj.removeValue(forKey: "services")
        if var runOutbounds = runObj["outbounds"] as? [[String: Any]] {
            for i in runOutbounds.indices where (runOutbounds[i]["tag"] as? String) == "Proxy" {
                if let members = runOutbounds[i]["outbounds"] as? [String] {
                    let filtered = members.filter { $0 != "Valid-WG" }
                    let nextMembers = filtered.isEmpty ? ["DIRECT"] : filtered
                    runOutbounds[i]["outbounds"] = nextMembers
                    if (runOutbounds[i]["default"] as? String) == "Valid-WG" {
                        runOutbounds[i]["default"] = nextMembers.first ?? "DIRECT"
                    }
                }
            }
            runObj["outbounds"] = runOutbounds
        }
        let runData = try JSONSerialization.data(withJSONObject: runObj, options: [.sortedKeys])
        let runCfgFile = tempDir.appendingPathComponent("r11-run-probe.json")
        try runData.write(to: runCfgFile)

        let runProc = Process()
        runProc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        runProc.arguments = ["run", "-c", runCfgFile.path]
        let runErr = Pipe()
        runProc.standardError = runErr
        runProc.standardOutput = Pipe()
        try runProc.run()
        defer {
            if runProc.isRunning {
                runProc.terminate()
                runProc.waitUntilExit()
            }
        }
        try await Task.sleep(for: .milliseconds(350))
        #expect(runProc.isRunning, "sing-box run exited early: \(String(decoding: runErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
    }

    @Test("R12: upsertPolicyGroup persists/validates idle_timeout (create & update -> sing-box run) and setDefaultOutboundMode validates before scaffolding")
    @MainActor
    func r12UrlTestIdleTimeoutPersistenceAndModeGuard() async throws {
        let minimalJSONC = """
        {
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 0, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            {
              "type": "urltest",
              "tag": "Auto5m",
              "outbounds": ["DIRECT"],
              "url": "https://www.gstatic.com/generate_204",
              "interval": "3m",
              "tolerance": 50,
              "idle_timeout": "5m"
            }
          ],
          "route": {
            "final": "DIRECT",
            "rules": []
          }
        }
        """
        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: minimalJSONC, label: "r12-idle-mode")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baselineBytes = try editor.serializedNative(try editor.rootReference())

        // 1. setDefaultOutboundMode rejects empty/whitespace mode BEFORE ensureBaseScaffolding (zero CST mutation)
        for emptyMode in ["", "   ", "\n\t"] {
            await #expect(throws: NativeUIFailure.self) {
                try await TidewayCSTModel.setDefaultOutboundMode(editor, mode: emptyMode)
            }
        }
        #expect(try editor.serializedNative(try editor.rootReference()) == baselineBytes)

        // 2. Invalid draft.idleTimeout rejected BEFORE ensureBaseScaffolding (zero CST mutation)
        for badIdle in ["0", "0s", "-5m", "not-a-duration", "9223372036854775808ns"] {
            var badCreate = TidewayPolicyGroupDraft()
            badCreate.tag = "BadIdleNew"
            badCreate.kind = .urltest
            badCreate.members = ["DIRECT"]
            badCreate.interval = "5m"
            badCreate.idleTimeout = badIdle
            await #expect(throws: NativeUIFailure.self, "Expected rejection for idleTimeout=\(badIdle)") {
                try await TidewayCSTModel.upsertPolicyGroup(editor, draft: badCreate)
            }
        }
        #expect(try editor.serializedNative(try editor.rootReference()) == baselineBytes)

        // 3. Create path: draft.idleTimeout = "1h" + interval = "45m" persists "idle_timeout": "1h"
        var createGroup = TidewayPolicyGroupDraft()
        createGroup.tag = "NewAuto45m"
        createGroup.kind = .urltest
        createGroup.members = ["DIRECT"]
        createGroup.interval = "45m"
        createGroup.idleTimeout = "1h"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: createGroup)

        // 4. Update path: existing Auto5m ("idle_timeout": "5m") updated to idleTimeout = "1h", interval = "45m"
        var editGroup = try #require(TidewayCSTModel.inspect(editor).policyGroups.first { $0.tag == "Auto5m" }?.draft)
        editGroup.interval = "45m"
        editGroup.idleTimeout = "1h"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: editGroup)

        // Verify persisted JSON fields and inspect() round-trip
        let afterUpdateRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let afterUpdateOutbounds = try #require(afterUpdateRoot["outbounds"] as? [[String: Any]])
        let createdObj = try #require(afterUpdateOutbounds.first { ($0["tag"] as? String) == "NewAuto45m" })
        let updatedObj = try #require(afterUpdateOutbounds.first { ($0["tag"] as? String) == "Auto5m" })
        #expect(createdObj["interval"] as? String == "45m")
        #expect(createdObj["idle_timeout"] as? String == "1h")
        #expect(updatedObj["interval"] as? String == "45m")
        #expect(updatedObj["idle_timeout"] as? String == "1h")

        // 5. Update path with empty draft.idleTimeout clears JSON "idle_timeout" back to sing-box 30m default
        //    (rejecting interval > 30m and accepting valid interval <= 30m).
        var clearEdit = try #require(TidewayCSTModel.inspect(editor).policyGroups.first { $0.tag == "Auto5m" }?.draft)
        clearEdit.idleTimeout = ""
        clearEdit.interval = "40m"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: clearEdit)
        }
        clearEdit.interval = "10m"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: clearEdit)
        let afterClearRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let afterClearOutbounds = try #require(afterClearRoot["outbounds"] as? [[String: Any]])
        let clearedObj = try #require(afterClearOutbounds.first { ($0["tag"] as? String) == "Auto5m" })
        #expect(clearedObj["interval"] as? String == "10m")
        #expect(clearedObj["idle_timeout"] == nil)

        // 6. Verify sing-box check, NativeCoreWorker --mode check, and sing-box run all pass
        let finalBytes = try editor.serializedNative(try editor.rootReference())
        let cfgFile = tempDir.appendingPathComponent("r12-urltest-idle.json")
        try finalBytes.write(to: cfgFile)

        for (name, binName, args) in [
            ("sing-box", "sing-box", ["check", "-c", cfgFile.path]),
            ("NativeCoreWorker", "NativeCoreWorker", ["--mode", "check", "--config", cfgFile.path])
        ] {
            let proc = Process()
            proc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/\(binName)")
            proc.arguments = args
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "\(name) failed: \(errText)")
        }

        var runObj = try #require(try JSONSerialization.jsonObject(with: finalBytes) as? [String: Any])
        runObj.removeValue(forKey: "services")
        let runData = try JSONSerialization.data(withJSONObject: runObj, options: [.sortedKeys])
        let runCfgFile = tempDir.appendingPathComponent("r12-urltest-run.json")
        try runData.write(to: runCfgFile)

        let runProc = Process()
        runProc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        runProc.arguments = ["run", "-c", runCfgFile.path]
        let runErr = Pipe()
        runProc.standardError = runErr
        runProc.standardOutput = Pipe()
        try runProc.run()
        defer {
            if runProc.isRunning {
                runProc.terminate()
                runProc.waitUntilExit()
            }
        }
        try await Task.sleep(for: .milliseconds(350))
        #expect(runProc.isRunning, "sing-box run exited early: \(String(decoding: runErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
    }

    @Test("appendImportedNodes and setPolicyGroupMembers preserve existing nodes, comments, and unknown fields")
    @MainActor
    func appendImportedNodesAndSetPolicyGroupMembersPreserveComments() async throws {
        let initialJSONC = """
        // 保留頂部註解
        {
          "x_keep_field": "keep-me", // 保留未知欄位
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "trojan", "tag": "Existing-HK", "server": "hk0.example.net", "server_port": 443, "password": "p0", "tls": { "enabled": true } },
            { "type": "selector", "tag": "Proxy", "outbounds": ["Existing-HK"], "default": "Existing-HK" }
          ]
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "m22-append")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let incoming: [[String: Any]] = [
            ["type": "trojan", "tag": "Existing-HK", "server": "hk1.example.net", "server_port": 443, "password": "p1", "tls": ["enabled": true]],
            ["type": "wireguard", "tag": "WG-JP", "address": ["10.66.66.2/32"], "private_key": "priv", "peers": [["address": "jp.example.net", "port": 51820, "public_key": "pub", "allowed_ips": ["0.0.0.0/0", "::/0"]]]]
        ]

        let added = try await TidewayCSTModel.appendImportedNodes(editor, newOutboundJSONObjects: incoming, attachToGroups: ["Proxy"])
        #expect(added == ["Existing-HK (2)", "WG-JP"])

        let inspection1 = TidewayCSTModel.inspect(editor)
        let nodeTags = inspection1.nodes.map(\.tag)
        #expect(nodeTags.contains("Existing-HK"))
        #expect(nodeTags.contains("Existing-HK (2)"))
        #expect(nodeTags.contains("WG-JP"))

        try await TidewayCSTModel.setPolicyGroupMembers(editor, groupTag: "Proxy", members: ["WG-JP"])
        let inspection2 = TidewayCSTModel.inspect(editor)
        let proxyGroup = try #require(inspection2.policyGroups.first { $0.tag == "Proxy" })
        #expect(proxyGroup.members == ["WG-JP"])
        #expect(proxyGroup.defaultMember == "WG-JP")

        let text = try TidewayCSTTestHarness.rawText(editor)
        #expect(text.contains("// 保留頂部註解"))
        #expect(text.contains("\"x_keep_field\": \"keep-me\""))
    }

    @Test("Gap 2 Regression: upsertRuleSet rename and deleteRuleSet recurse into logical and nested logical rules (route & dns) and pass check")
    @MainActor
    func ruleSetRenameAndDeleteRecurseIntoNestedLogicalAndDNSRules() async throws {
        let initialJSONC = """
        // 複合規則規則集遞迴測試
        {
          "log": { "level": "warn" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": {
            "servers": [{ "type": "local", "tag": "system" }],
            "rules": [
              {
                "type": "logical",
                "mode": "and",
                "rules": [
                  { "rule_set": ["rs-a"] },
                  { "domain_suffix": ["corp.internal"] }
                ],
                "action": "route",
                "server": "system"
              }
            ],
            "final": "system"
          },
          "route": {
            "rule_set": [
              { "tag": "rs-a", "type": "local", "format": "source", "path": "rulesets/rs-a.json" },
              { "tag": "rs-keep", "type": "local", "format": "source", "path": "rulesets/rs-keep.json" },
              { "tag": "rs-only", "type": "local", "format": "source", "path": "rulesets/rs-only.json" },
              { "tag": "rs-leaf", "type": "local", "format": "source", "path": "rulesets/rs-leaf.json" }
            ],
            "rules": [
              {
                // 保留複合規則註解
                "type": "logical",
                "mode": "and",
                "rules": [
                  { "rule_set": ["rs-a"] },
                  { "port": [443] }
                ],
                "action": "route",
                "outbound": "DIRECT"
              },
              {
                "type": "logical",
                "mode": "or",
                "rules": [
                  {
                    "type": "logical",
                    "mode": "and",
                    "rules": [
                      { "rule_set": "rs-a" },
                      { "domain_suffix": ["nested.example.com"] }
                    ]
                  },
                  { "rule_set": ["rs-a", "rs-keep"] }
                ],
                "action": "route",
                "outbound": "DIRECT"
              },
              {
                "type": "logical",
                "mode": "and",
                "rules": [
                  { "rule_set": ["rs-only"] }
                ],
                "action": "route",
                "outbound": "DIRECT"
              },
              {
                "domain_suffix": ["multi.example.com"],
                "rule_set": ["rs-only"],
                "action": "route",
                "outbound": "DIRECT"
              },
              {
                "type": "logical",
                "mode": "and",
                "rules": [
                  {
                    "type": "logical",
                    "mode": "or",
                    "rules": [
                      { "rule_set": ["rs-leaf"] }
                    ]
                  }
                ],
                "action": "route",
                "outbound": "DIRECT"
              }
            ],
            "final": "Proxy"
          }
        }
        """

        let (editor, tempDir) = try await TidewayCSTTestHarness.makeEditor(initialJSONC: initialJSONC, label: "gap2-logical-rs")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let workDir = tempDir.appendingPathComponent("workdir", isDirectory: true)
        let rulesetsDir = workDir.appendingPathComponent("rulesets", isDirectory: true)
        try FileManager.default.createDirectory(at: rulesetsDir, withIntermediateDirectories: true)
        let sampleRS = Data(#"{"version":3,"rules":[{"domain_suffix":["example.com"]}]}"#.utf8)
        for name in ["rs-a.json", "rs-keep.json", "rs-only.json", "rs-leaf.json"] {
            try sampleRS.write(to: rulesetsDir.appendingPathComponent(name), options: .atomic)
        }

        func collectRuleSetRefs(in dict: [String: Any]) -> [String] {
            var found: [String] = []
            if let s = dict["rule_set"] as? String { found.append(s) }
            if let arr = dict["rule_set"] as? [String] { found.append(contentsOf: arr) }
            if let subs = dict["rules"] as? [[String: Any]] {
                for sub in subs {
                    found.append(contentsOf: collectRuleSetRefs(in: sub))
                }
            }
            return found
        }

        func allReferencedRuleSets(in root: [String: Any]) -> [String] {
            var refs: [String] = []
            for r in (root["route"] as? [String: Any])?["rules"] as? [[String: Any]] ?? [] {
                refs.append(contentsOf: collectRuleSetRefs(in: r))
            }
            for r in (root["dns"] as? [String: Any])?["rules"] as? [[String: Any]] ?? [] {
                refs.append(contentsOf: collectRuleSetRefs(in: r))
            }
            return refs
        }

        func runCoreChecks(_ label: String) throws {
            let bytes = try #require(editor.snapshot?.source.bytes)
            let cfgFile = workDir.appendingPathComponent("\(label).json")
            try bytes.write(to: cfgFile, options: .atomic)

            let workerProc = Process()
            workerProc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
            workerProc.arguments = ["--mode", "check", "--config", cfgFile.path, "--working-dir", workDir.path]
            let workerErr = Pipe()
            workerProc.standardError = workerErr
            workerProc.standardOutput = Pipe()
            try workerProc.run()
            workerProc.waitUntilExit()
            #expect(workerProc.terminationStatus == 0, "NativeCoreWorker --mode check (\(label)) failed: \(String(decoding: workerErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")

            let sbProc = Process()
            sbProc.executableURL = TidewayCSTTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
            sbProc.arguments = ["check", "-c", cfgFile.path, "-D", workDir.path]
            let sbErr = Pipe()
            sbProc.standardError = sbErr
            sbProc.standardOutput = Pipe()
            try sbProc.run()
            sbProc.waitUntilExit()
            #expect(sbProc.terminationStatus == 0, "sing-box check (\(label)) failed: \(String(decoding: sbErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
        }

        // 1. Rename rs-a -> rs-b
        var renameDraft = TidewayRuleSetDraft()
        renameDraft.originalTag = "rs-a"
        renameDraft.tag = "rs-b"
        renameDraft.isRemote = false
        renameDraft.format = "source"
        renameDraft.path = "rulesets/rs-a.json"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: renameDraft)

        let afterRenameRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let refsAfterRename = allReferencedRuleSets(in: afterRenameRoot)
        #expect(!refsAfterRename.contains("rs-a"))
        #expect(refsAfterRename.filter { $0 == "rs-b" }.count == 4)

        let rawAfterRename = try TidewayCSTTestHarness.rawText(editor)
        #expect(rawAfterRename.contains("// 保留複合規則註解"))
        try runCoreChecks("after-rename")

        // 2. Delete rs-b -> cleans sub-rules across route/dns logical & nested logical while preserving sibling conditions
        try await TidewayCSTModel.deleteRuleSet(editor, tag: "rs-b")
        let afterDeleteBRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let refsAfterDeleteB = allReferencedRuleSets(in: afterDeleteBRoot)
        #expect(!refsAfterDeleteB.contains("rs-b"))
        #expect(refsAfterDeleteB.contains("rs-keep"))

        let routeRulesAfterB = try #require((afterDeleteBRoot["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(routeRulesAfterB.count == 5)
        let r0Subs = try #require(routeRulesAfterB[0]["rules"] as? [[String: Any]])
        #expect(r0Subs.count == 1)
        #expect((r0Subs[0]["port"] as? [Int]) == [443])

        let r1Subs = try #require(routeRulesAfterB[1]["rules"] as? [[String: Any]])
        #expect(r1Subs.count == 2)
        let r1NestedSubs = try #require(r1Subs[0]["rules"] as? [[String: Any]])
        #expect(r1NestedSubs.count == 1)
        #expect((r1NestedSubs[0]["domain_suffix"] as? [String]) == ["nested.example.com"])
        #expect((r1Subs[1]["rule_set"] as? [String]) == ["rs-keep"])

        let dnsRulesAfterB = try #require((afterDeleteBRoot["dns"] as? [String: Any])?["rules"] as? [[String: Any]])
        let dnsSubs = try #require(dnsRulesAfterB[0]["rules"] as? [[String: Any]])
        #expect(dnsSubs.count == 1)
        #expect((dnsSubs[0]["domain_suffix"] as? [String]) == ["corp.internal"])
        try runCoreChecks("after-delete-b")

        // 3. Delete rs-only -> removes empty logical rule [2] and strips rule_set from multi-key rule [3] without deleting [3]
        try await TidewayCSTModel.deleteRuleSet(editor, tag: "rs-only")
        let afterDeleteOnlyRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let refsAfterOnly = allReferencedRuleSets(in: afterDeleteOnlyRoot)
        #expect(!refsAfterOnly.contains("rs-only"))

        let routeRulesAfterOnly = try #require((afterDeleteOnlyRoot["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(routeRulesAfterOnly.count == 4)
        let multiRule = try #require(routeRulesAfterOnly.first { ($0["domain_suffix"] as? [String]) == ["multi.example.com"] })
        #expect(multiRule["rule_set"] == nil)
        try runCoreChecks("after-delete-only")

        // 4. Delete rs-leaf -> collapses 2-level nested logical rule completely when empty
        try await TidewayCSTModel.deleteRuleSet(editor, tag: "rs-leaf")
        let afterDeleteLeafRoot = try TidewayCSTTestHarness.rootJSONObject(editor)
        let refsAfterLeaf = allReferencedRuleSets(in: afterDeleteLeafRoot)
        #expect(!refsAfterLeaf.contains("rs-leaf"))

        let routeRulesAfterLeaf = try #require((afterDeleteLeafRoot["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(routeRulesAfterLeaf.count == 3)
        try runCoreChecks("after-delete-leaf")
    }
}
