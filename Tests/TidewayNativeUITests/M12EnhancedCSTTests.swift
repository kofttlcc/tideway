import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum M12CSTHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static var singBoxBinary: URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
    }

    static var schemaURL: URL {
        repoRoot.appendingPathComponent("Resources/Catalog/sing-box.schema.json")
    }

    static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "m12-cst", label: label)
    }

    @MainActor
    static func makeEditor(initialJSONC: String, label: String) async throws -> (controller: NativeEditorController, tempDir: URL) {
        let dir = try makeTempDir(label)
        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let controller = NativeEditorController()
        try await controller.load(
            bytes: Data(initialJSONC.utf8),
            name: "\(label).jsonc",
            sourceOrigin: "m12-test:\(label)",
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

    static func runSingBoxCheck(jsoncBytes: Data, in dir: URL) throws -> (exitCode: Int32, stderr: String) {
        let cfgURL = dir.appendingPathComponent("check.json")
        try jsoncBytes.write(to: cfgURL, options: .atomic)
        let proc = Process()
        proc.executableURL = singBoxBinary
        proc.arguments = ["check", "-c", cfgURL.path]
        proc.currentDirectoryURL = dir
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, stderr)
    }
}

@Suite("M1.2 Enhanced CST, Rule-Set HTTP Client, Node Extensions, TUN/Fake-IP & Fragment Lossless Tests")
struct M12EnhancedCSTTests {
    @Test("Rule-Set http_client.detour migrates legacy download_detour and passes sing-box check")
    @MainActor
    func ruleSetHTTPClientDetourAndMigration() async throws {
        let initialJSONC = """
        // 頂層註解
        {
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": { "servers": [{ "type": "local", "tag": "system" }], "final": "system" },
          "route": {
            "final": "Proxy",
            "rule_set": [
              {
                // 舊版 download_detour 應自動遷移
                "tag": "legacy-rs",
                "type": "remote",
                "format": "binary",
                "url": "https://example.com/legacy.srs",
                "download_detour": "DIRECT"
              }
            ]
          }
        }
        """
        let (editor, dir) = try await M12CSTHarness.makeEditor(initialJSONC: initialJSONC, label: "ruleset-detour")
        defer { try? FileManager.default.removeItem(at: dir) }

        let beforeProj = TidewayCSTModel.inspect(editor)
        let rs = try #require(beforeProj.ruleSets.first { $0.tag == "legacy-rs" })
        #expect(rs.draft.downloadDetour == "DIRECT")

        var updatedDraft = rs.draft
        updatedDraft.originalTag = rs.tag
        updatedDraft.downloadDetour = "Proxy"
        try await TidewayCSTModel.upsertRuleSet(editor, draft: updatedDraft)

        let root = try M12CSTHarness.rootJSONObject(editor)
        let route = try #require(root["route"] as? [String: Any])
        let ruleSets = try #require(route["rule_set"] as? [[String: Any]])
        let patched = try #require(ruleSets.first)
        #expect(patched["download_detour"] == nil)
        let httpClient = try #require(patched["http_client"] as? [String: Any])
        #expect(httpClient["detour"] as? String == "Proxy")

        let raw = try M12CSTHarness.rawText(editor)
        #expect(raw.contains("// 頂層註解"))
        #expect(raw.contains("// 舊版 download_detour 應自動遷移"))

        let schemaBytes = try Data(contentsOf: M12CSTHarness.schemaURL)
        let schemaDiags = await editor.evaluateEphemeralSchema(bytes: try #require(editor.snapshot?.source.bytes), schemaBytes: schemaBytes)
        #expect(schemaDiags.filter(\.isError).isEmpty, "Schema errors: \(schemaDiags)")

        let check = try M12CSTHarness.runSingBoxCheck(jsoncBytes: try #require(editor.snapshot?.source.bytes), in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Hysteria 2 server_ports/hop_interval, Multiplex+Brutal & UoT gating and protocol-switch cleanup pass sing-box check")
    @MainActor
    func enhancedNodeOptionsAndProtocolCleanup() async throws {
        let initialJSONC = """
        {
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": { "servers": [{ "type": "local", "tag": "system" }], "final": "system" },
          "route": { "final": "Proxy" }
        }
        """
        let (editor, dir) = try await M12CSTHarness.makeEditor(initialJSONC: initialJSONC, label: "node-enhanced")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Hysteria 2 with server_ports (dash normalized to colon) and hop_interval
        var hy2 = TidewayProxyNodeDraft()
        hy2.proto = .hysteria2
        hy2.tag = "hy2-hop"
        hy2.server = "hy2.example.com"
        hy2.serverPort = 443
        hy2.password = "secret-pass"
        hy2.serverPorts = "20000-30000, 40000:45000"
        hy2.hopInterval = "30s"
        hy2.tlsEnabled = true
        hy2.tlsServerName = "hy2.example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: hy2)

        // 2. VLESS with Multiplex + Brutal
        var vless = TidewayProxyNodeDraft()
        vless.proto = .vless
        vless.tag = "vless-mux"
        vless.server = "vless.example.com"
        vless.serverPort = 443
        vless.uuid = "11111111-1111-4111-8111-111111111111"
        vless.tlsEnabled = true
        vless.tlsServerName = "vless.example.com"
        vless.aetherMultiplexEnabled = true
        vless.aetherMultiplexProtocol = "h2mux"
        vless.aetherMultiplexMaxConnections = 4
        vless.multiplexBrutalEnabled = true
        vless.multiplexBrutalUpMbps = 50
        vless.multiplexBrutalDownMbps = 200
        try await TidewayCSTModel.upsertProxyNode(editor, draft: vless)

        // 3. Shadowsocks with UoT + detour
        var ss = TidewayProxyNodeDraft()
        ss.proto = .shadowsocks
        ss.tag = "ss-uot"
        ss.server = "ss.example.com"
        ss.serverPort = 8388
        ss.method = "aes-256-gcm"
        ss.password = "ss-pass"
        ss.aetherUDPOverTCPEnabled = true
        ss.aetherUDPOverTCPVersion = 2
        ss.detour = "DIRECT"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: ss)

        let proj = TidewayCSTModel.inspect(editor)
        let hy2Loaded = try #require(proj.nodes.first { $0.tag == "hy2-hop" }?.draft)
        #expect(hy2Loaded.serverPorts == "20000:30000, 40000:45000")
        #expect(hy2Loaded.hopInterval == "30s")

        let vlessLoaded = try #require(proj.nodes.first { $0.tag == "vless-mux" }?.draft)
        #expect(vlessLoaded.aetherMultiplexEnabled == true)
        #expect(vlessLoaded.multiplexBrutalEnabled == true)
        #expect(vlessLoaded.multiplexBrutalUpMbps == 50)
        #expect(vlessLoaded.multiplexBrutalDownMbps == 200)

        let ssLoaded = try #require(proj.nodes.first { $0.tag == "ss-uot" }?.draft)
        #expect(ssLoaded.aetherUDPOverTCPEnabled == true)
        #expect(ssLoaded.aetherUDPOverTCPVersion == 2)
        #expect(ssLoaded.detour == "DIRECT")

        let check1 = try M12CSTHarness.runSingBoxCheck(jsoncBytes: try #require(editor.snapshot?.source.bytes), in: dir)
        #expect(check1.exitCode == 0, "sing-box check failed: \(check1.stderr)")

        // Protocol switch cleanup: switch ss-uot -> trojan (must remove udp_over_tcp), switch vless-mux -> tuic (must remove multiplex)
        var ssToTrojan = ssLoaded
        ssToTrojan.proto = .trojan
        ssToTrojan.tlsEnabled = true
        ssToTrojan.tlsServerName = "ss.example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: ssToTrojan)

        var vlessToTuic = vlessLoaded
        vlessToTuic.proto = .tuic
        vlessToTuic.tlsEnabled = true
        vlessToTuic.tlsServerName = "vless.example.com"
        try await TidewayCSTModel.upsertProxyNode(editor, draft: vlessToTuic)

        let rootAfter = try M12CSTHarness.rootJSONObject(editor)
        let outboundsAfter = try #require(rootAfter["outbounds"] as? [[String: Any]])
        let trojanObj = try #require(outboundsAfter.first { ($0["tag"] as? String) == "ss-uot" })
        #expect(trojanObj["udp_over_tcp"] == nil)
        let tuicObj = try #require(outboundsAfter.first { ($0["tag"] as? String) == "vless-mux" })
        #expect(tuicObj["multiplex"] == nil)

        let check2 = try M12CSTHarness.runSingBoxCheck(jsoncBytes: try #require(editor.snapshot?.source.bytes), in: dir)
        #expect(check2.exitCode == 0, "sing-box check after protocol switch failed: \(check2.stderr)")
    }

    @Test("Enhanced TUN (stack, strict_route, route_exclude_address), Fake-IP LogicalDNSRule exclusion & compound logical route rule preserve comments and pass sing-box check")
    @MainActor
    func tunFakeIPAndLogicalRouteRule() async throws {
        let initialJSONC = """
        // 保留全局註解
        {
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": {
            "servers": [{ "type": "local", "tag": "system" }],
            "rules": [
              { "domain_suffix": ["corp.internal"], "action": "route", "server": "system" }
            ],
            "final": "system"
          },
          "route": {
            "final": "Proxy",
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" }
            ]
          }
        }
        """
        let (editor, dir) = try await M12CSTHarness.makeEditor(initialJSONC: initialJSONC, label: "tun-fakeip-logical")
        defer { try? FileManager.default.removeItem(at: dir) }

        try await TidewayCSTModel.setEnhancedTUN(
            editor,
            enabled: true,
            address: "198.18.0.1/15",
            mtu: 1500,
            stack: "mixed",
            strictRoute: true,
            routeExcludeAddress: ["192.168.0.0/16", "10.0.0.0/8"]
        )

        try await TidewayCSTModel.applyDNSSettings(
            editor,
            preset: .cloudflare,
            customDoHURL: "",
            fakeIP: true,
            strategy: "prefer_ipv4",
            hosts: [],
            fakeIPExclusions: ["*.stun.l.google.com", "push.apple.com"]
        )

        var logicalRule = TidewayRuleDraft()
        logicalRule.kind = .compound
        logicalRule.logicalMode = "and"
        var sub1 = TidewayRuleDraft()
        sub1.kind = .domainSuffix
        sub1.matchValue = "steampowered.com"
        var sub2 = TidewayRuleDraft()
        sub2.kind = .dstPort
        sub2.matchValue = "27015"
        logicalRule.logicalSubRules = [sub1, sub2]
        logicalRule.actionKind = "route"
        logicalRule.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: logicalRule)

        let proj = TidewayCSTModel.inspect(editor)
        #expect(proj.networkDNS.enhancedTUNEnabled == true)
        #expect(proj.networkDNS.tunStack == "mixed")
        #expect(proj.networkDNS.tunStrictRoute == true)
        #expect(proj.networkDNS.tunRouteExcludeAddress == ["192.168.0.0/16", "10.0.0.0/8"])
        #expect(proj.networkDNS.fakeIPEnabled == true)
        #expect(proj.networkDNS.fakeIPExcludeDomains == ["stun.l.google.com", "push.apple.com"])

        let logicalSummary = try #require(proj.rules.last)
        #expect(logicalSummary.isCompound == true)
        #expect(logicalSummary.draft.logicalMode == "and")
        #expect(logicalSummary.draft.logicalSubRules.count == 2)

        let root = try M12CSTHarness.rootJSONObject(editor)
        let dns = try #require(root["dns"] as? [String: Any])
        let dnsRules = try #require(dns["rules"] as? [[String: Any]])
        // User DNS rule must be preserved!
        #expect(dnsRules.contains { ($0["domain_suffix"] as? [String]) == ["corp.internal"] })

        let raw = try M12CSTHarness.rawText(editor)
        #expect(raw.contains("// 保留全局註解"))

        let check = try M12CSTHarness.runSingBoxCheck(jsoncBytes: try #require(editor.snapshot?.source.bytes), in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Lossless rawNodeBytes, replaceObjectFragment, and replaceRawDraftText preserve comments and unknown fields")
    @MainActor
    func rawDraftAndFragmentReplacementPreservation() async throws {
        let initialJSONC = """
        // 檔案開頭註解
        {
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
          "outbounds": [
            {
              // 節點內部註解
              "type": "direct",
              "tag": "DIRECT",
              "x_keep_node_meta": 42
            },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": { "final": "Proxy" }
        }
        """
        let (editor, dir) = try await M12CSTHarness.makeEditor(initialJSONC: initialJSONC, label: "fragment-edit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ref = try editor.unique("/outbounds/0")
        let rawSlice = String(decoding: try editor.rawNodeBytes(ref), as: UTF8.self)
        #expect(rawSlice.contains("// 節點內部註解"))
        #expect(rawSlice.contains("\"x_keep_node_meta\": 42"))

        // Reject comments outside { ... }
        let badFragment = """
        // 不可在物件外層
        { "type": "direct", "tag": "DIRECT" }
        """
        await #expect(throws: Error.self) {
            try await TidewayCSTModel.replaceObjectFragment(editor, pointer: "/outbounds/0", fragmentBytes: Data(badFragment.utf8))
        }

        // Reject duplicate keys and invalid JSONC syntax diagnostics (note: sing-box JSONC allows trailing commas & # comments)
        let dupKeyFragment = #"{"type":"direct","tag":"a","tag":"b"}"#
        await #expect(throws: Error.self) {
            try await TidewayCSTModel.replaceObjectFragment(editor, pointer: "/outbounds/0", fragmentBytes: Data(dupKeyFragment.utf8))
        }
        let invalidSyntaxFragment = #"{"type":"direct","tag":}"#
        await #expect(throws: Error.self) {
            try await TidewayCSTModel.replaceObjectFragment(editor, pointer: "/outbounds/0", fragmentBytes: Data(invalidSyntaxFragment.utf8))
        }

        // Outer whitespace is trimmed cleanly; inner comments + fields preserved
        let validFragment = """
          {
            // 更新後的註解
            "type": "direct",
            "tag": "DIRECT",
            "domain_resolver": "system",
            "x_keep_node_meta": 99
          }
        """
        try await TidewayCSTModel.replaceObjectFragment(editor, pointer: "/outbounds/0", fragmentBytes: Data(validFragment.utf8))
        let afterFragment = try M12CSTHarness.rawText(editor)
        #expect(afterFragment.contains("// 檔案開頭註解"))
        #expect(afterFragment.contains("// 更新後的註解"))
        #expect(afterFragment.contains("\"x_keep_node_meta\": 99"))

        // Whole-document raw edit preserves savedSource for diff while updating draft
        let editedWhole = afterFragment.replacingOccurrences(of: "\"listen_port\": 7890", with: "\"listen_port\": 7891")
        try await editor.replaceRawDraftText(Data(editedWhole.utf8))
        #expect(TidewayCSTModel.inspect(editor).networkDNS.mixedPort == 7891)
        let savedText = String(decoding: try #require(editor.snapshot?.savedSource.bytes), as: UTF8.self)
        #expect(savedText.contains("7890"))
    }
}
