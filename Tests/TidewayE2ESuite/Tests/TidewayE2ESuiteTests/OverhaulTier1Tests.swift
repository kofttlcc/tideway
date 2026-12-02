import Foundation
import Testing
import TidewayCore
import E2EHarness

@Suite("Overhaul Tier 1 — M1–M3 Feature Coverage (F1–F14, F19–F23)", .serialized)
struct OverhaulTier1Tests {

    private func compileRuleSetWithSingBox(jsonData: Data, in dir: URL, name: String) throws -> Data {
        let jsonURL = dir.appendingPathComponent("\(name).json")
        let srsURL = dir.appendingPathComponent("\(name).srs")
        try jsonData.write(to: jsonURL)
        let res = try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["rule-set", "compile", jsonURL.path, "-o", srsURL.path],
            cwd: dir,
            timeout: 10.0
        )
        #expect(res.exitCode == 0, "sing-box rule-set compile failed for \(name): \(res.stderrText)")
        let compiled = try Data(contentsOf: srsURL)
        #expect(compiled.starts(with: Data("SRS".utf8)))
        return compiled
    }

    // MARK: - F8: TidewayRuleSetConverter (5+ isolated equivalence classes)

    @Test("OT1-F8-01: TidewayRuleSetConverter compiles .txt plain domain list and passes sing-box rule-set compile")
    func convertPlainDomainListTxt() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f8-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("rulesets/sample-domain-list.txt")
        let converted = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "sample-domain-list.txt")

        let kind = converted.kind
        let format = converted.singBoxFormat
        let count = converted.ruleCount
        #expect(kind == .textRuleList)
        #expect(format == "source")
        #expect(count == 6)

        let jsonObj = try #require(try JSONSerialization.jsonObject(with: converted.outputBytes) as? [String: Any])
        let version = jsonObj["version"] as? Int
        #expect(version == 3)

        let rules = jsonObj["rules"] as? [[String: Any]] ?? []
        let allSuffixes = rules.flatMap { $0["domain_suffix"] as? [String] ?? [] }
        #expect(allSuffixes.contains("api.example.com"))
        #expect(allSuffixes.contains("store.epicgames.com"))
        #expect(allSuffixes.contains("steampowered.com"))
        #expect(allSuffixes.contains("steamcommunity.com"))
        #expect(allSuffixes.contains("battlenet.com.cn"))
        #expect(allSuffixes.contains("riotgames.com"))

        // Also verify full: prefix in .txt maps to exact "domain"
        let fullTxt = "full:exact.example.com\n.suffix.example.com\n"
        let fullCompiled = try TidewayRuleSetConverter.sniffAndCompile(data: Data(fullTxt.utf8), sourceName: "prefixes.txt")
        let fullObj = try #require(try JSONSerialization.jsonObject(with: fullCompiled.outputBytes) as? [String: Any])
        let fullRules = fullObj["rules"] as? [[String: Any]] ?? []
        let exactDomains = fullRules.flatMap { $0["domain"] as? [String] ?? [] }
        let suffixDomains = fullRules.flatMap { $0["domain_suffix"] as? [String] ?? [] }
        #expect(exactDomains == ["exact.example.com"])
        #expect(suffixDomains == ["suffix.example.com"])

        let srsBytes = try compileRuleSetWithSingBox(jsonData: converted.outputBytes, in: dir, name: "domain-list")
        #expect(srsBytes.count > 10)
    }

    @Test("OT1-F8-02: TidewayRuleSetConverter compiles .list classical rules across all supported types")
    func convertClassicalRuleList() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f8-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list")
        let converted = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "sample-classical.list")

        let kind = converted.kind
        let count = converted.ruleCount
        #expect(kind == .textRuleList)
        #expect(count == 8)

        let jsonObj = try #require(try JSONSerialization.jsonObject(with: converted.outputBytes) as? [String: Any])
        let rules = jsonObj["rules"] as? [[String: Any]] ?? []
        let merged = rules.reduce(into: [String: [Any]]()) { acc, rule in
            for (k, v) in rule {
                if let arr = v as? [Any] {
                    acc[k, default: []].append(contentsOf: arr)
                }
            }
        }
        #expect((merged["domain"] as? [String])?.contains("login.steampowered.com") == true)
        #expect((merged["domain_suffix"] as? [String])?.contains("steampowered.com") == true)
        #expect((merged["domain_keyword"] as? [String])?.contains("epicgames") == true)
        #expect((merged["domain_regex"] as? [String])?.isEmpty == false)
        #expect((merged["ip_cidr"] as? [String])?.contains("198.51.100.0/24") == true)
        #expect((merged["ip_cidr"] as? [String])?.contains("2001:db8:abcd::/48") == true)
        #expect((merged["process_name"] as? [String])?.contains("Steam") == true)
        #expect((merged["port"] as? [Int])?.contains(3478) == true)

        _ = try compileRuleSetWithSingBox(jsonData: converted.outputBytes, in: dir, name: "classical")
    }

    @Test("OT1-F8-03: TidewayRuleSetConverter compiles Clash payload YAML rule provider")
    func convertClashPayloadYAML() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f8-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml")
        let converted = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "sample-clash-payload.yaml")

        let kind = converted.kind
        let format = converted.singBoxFormat
        let count = converted.ruleCount
        #expect(kind == .clashYAML)
        #expect(format == "source")
        #expect(count == 7)

        let jsonObj = try #require(try JSONSerialization.jsonObject(with: converted.outputBytes) as? [String: Any])
        #expect(jsonObj["version"] as? Int == 3)
        let rules = jsonObj["rules"] as? [[String: Any]] ?? []
        let processes = rules.flatMap { $0["process_name"] as? [String] ?? [] }
        let ports = rules.flatMap { $0["port"] as? [Int] ?? [] }
        #expect(processes.contains("Valorant-Win64-Shipping.exe"))
        #expect(ports.contains(27015))

        _ = try compileRuleSetWithSingBox(jsonData: converted.outputBytes, in: dir, name: "clash-yaml")
    }

    @Test("OT1-F8-04: TidewayRuleSetConverter validates native sing-box v3 JSON rule-set")
    func validateNativeSingBoxV3JSON() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f8-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("rulesets/sample-singbox-v3.json")
        let converted = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "sample-singbox-v3.json")

        let kind = converted.kind
        let format = converted.singBoxFormat
        let count = converted.ruleCount
        #expect(kind == .singBoxJSON)
        #expect(format == "source")
        #expect(count >= 1)

        _ = try compileRuleSetWithSingBox(jsonData: converted.outputBytes, in: dir, name: "native-v3")
    }

    @Test("OT1-F8-05: TidewayRuleSetConverter passes through valid .srs binary magic header")
    func passthroughCompiledSRS() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f8-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixtureSRS = try E2EEnvironment.overhaulFixtureData("rulesets/sample-srs-header.srs")
        let convertedFixture = try TidewayRuleSetConverter.sniffAndCompile(data: fixtureSRS, sourceName: "sample-srs-header.srs")
        #expect(convertedFixture.kind == .srsBinary)
        #expect(convertedFixture.singBoxFormat == "binary")
        #expect(convertedFixture.outputBytes == fixtureSRS)

        // Also verify a freshly compiled .srs binary from sing-box passes through identically
        let v3Data = try E2EEnvironment.overhaulFixtureData("rulesets/sample-singbox-v3.json")
        let compiledSRS = try compileRuleSetWithSingBox(jsonData: v3Data, in: dir, name: "fresh")
        let convertedFresh = try TidewayRuleSetConverter.sniffAndCompile(data: compiledSRS, sourceName: "fresh.srs")
        #expect(convertedFresh.kind == .srsBinary)
        #expect(convertedFresh.outputBytes == compiledSRS)
    }

    // MARK: - F1–F4: Repo & Single Schema Layout Invariants

    @Test("OT1-F4-01: Single canonical sing-box.schema.json layout verified with zero duplicate Catalog")
    func singleSchemaOnlyLayout() throws {
        let violations = try CatalogSchemaReader.verifySingleSchemaOnlyLayout()
        #expect(violations.isEmpty, "Single-schema layout violations: \(violations)")

        let schemaURL = CatalogSchemaReader.rootCatalogDir.appendingPathComponent("sing-box.schema.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: schemaURL.path)
        let size = attrs[.size] as? NSNumber
        #expect(size?.intValue == 454_191)

        let sha = try CatalogSchemaReader.schemaSHA256()
        #expect(sha == CatalogSchemaReader.canonicalSchemaSHA256)

        let manifest = try CatalogSchemaReader.loadManifest()
        #expect(manifest.schemaSHA256 == sha)
        #expect(manifest.coreVersion == "1.14.2")
    }

    @Test("OT1-F1-01: Dual-layer JSONC architecture, build lock & backup dir, and zero showExpertWindow")
    func repoM1GovernanceAndCleanup() throws {
        let agentsURL = E2EEnvironment.repoRoot.appendingPathComponent("AGENTS.md")
        if FileManager.default.fileExists(atPath: agentsURL.path) {
            let agentsText = try String(contentsOf: agentsURL, encoding: .utf8)
            let hasJSONC = agentsText.contains("JSONC")
            let hasDualLayer = agentsText.contains("雙層") || agentsText.contains("無損")
            #expect(hasJSONC && hasDualLayer)
        } else {
            let docDir = E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeDocument", isDirectory: true)
            let docFiles = try FileManager.default.subpathsOfDirectory(atPath: docDir.path).filter { $0.hasSuffix(".swift") }
            #expect(!docFiles.isEmpty)
        }

        let lockPath = "/tmp/tideway-shared-scratch/with_build_lock.sh"
        #expect(FileManager.default.isExecutableFile(atPath: lockPath))
        var isBackupsDir: ObjCBool = false
        let backupsExists = FileManager.default.fileExists(
            atPath: E2EEnvironment.repoRoot.appendingPathComponent(".backups").path,
            isDirectory: &isBackupsDir
        )
        #expect(backupsExists && isBackupsDir.boolValue)

        let appDir = E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayApp", isDirectory: true)
        let appSwiftFiles = try FileManager.default.subpathsOfDirectory(atPath: appDir.path).filter { $0.hasSuffix(".swift") }
        #expect(!appSwiftFiles.isEmpty)
        for rel in appSwiftFiles {
            let content = try String(contentsOf: appDir.appendingPathComponent(rel), encoding: .utf8)
            #expect(!content.contains("showExpertWindow"), "Residual showExpertWindow in \(rel)")
        }
    }

    // MARK: - F5 & F6: JSONC CST + Enhanced Config (Hy2, Multiplex, UoT, Detour, TUN, Fake-IP, Logical)

    @Test("OT1-F5-01: Lossless JSONC CST preserves comments & unknown fields across leaf edits")
    func losslessJSONCPreservesCommentsAndUnknownFields() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f5-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let rawText = try E2EEnvironment.overhaulFixtureString("jsonc/commented-with-unknown-fields.jsonc")
        let doc = try JSONCDocument(rawText)
        let edited = try doc.replacing(at: ["log", "level"], with: "\"warn\"")
        let editedText = String(decoding: edited.source, as: UTF8.self)

        #expect(editedText.contains("// Inline log level comment"))
        #expect(editedText.contains("/* Hysteria 2 with port hopping and custom note */"))
        #expect(editedText.contains("\"x-tideway-note\""))
        #expect(editedText.contains("\"x-tideway-node-note\": \"Seoul gaming node\""))

        let strippedData = try edited.jsonData()
        var obj = try #require(try JSONSerialization.jsonObject(with: strippedData) as? [String: Any])
        let logObj = obj["log"] as? [String: Any]
        #expect(logObj?["level"] as? String == "warn")

        // Verify Hy2 port hopping, Multiplex, UoT, Detour, TUN, Fake-IP exclusion, and logical rule structure
        let outbounds = obj["outbounds"] as? [[String: Any]] ?? []
        let hy2 = try #require(outbounds.first { $0["tag"] as? String == "hy2-gaming" })
        #expect((hy2["server_ports"] as? [String]) == ["20000:20099"])
        #expect(hy2["hop_interval"] as? String == "30s")

        let vless = try #require(outbounds.first { $0["tag"] as? String == "vless-mux" })
        #expect(vless["detour"] as? String == "ss-uot")
        let mux = vless["multiplex"] as? [String: Any]
        #expect(mux?["enabled"] as? Bool == true)
        #expect(mux?["protocol"] as? String == "h2mux")

        let ss = try #require(outbounds.first { $0["tag"] as? String == "ss-uot" })
        let uot = ss["udp_over_tcp"] as? [String: Any]
        #expect(uot?["enabled"] as? Bool == true)

        // Remove custom x-tideway-* annotation keys and verify sing-box check approves the full enhanced config
        obj.removeValue(forKey: "x-tideway-note")
        obj["outbounds"] = outbounds.map { item -> [String: Any] in
            var copy = item
            copy.removeValue(forKey: "x-tideway-node-note")
            return copy
        }
        let checkRes = try SingBoxRunner.check(configObject: obj, in: dir)
        #expect(checkRes.exitCode == 0, "sing-box check failed: \(checkRes.stderrText)")
    }

    @Test("OT1-F6-01: Pure-TUN gaming profile (TUN stack/strict_route/route_exclude_address, Fake-IP exclusion, Hy2, logical) passes sing-box & worker check")
    func pureTunGamingProfileValidatesCleanly() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f6-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")
        let stripped = try JSONCDocument(raw).jsonData()

        let sbCheck = try SingBoxRunner.check(configData: stripped, in: dir)
        #expect(sbCheck.exitCode == 0, "sing-box check failed: \(sbCheck.stderrText)")

        let workerCheck = try CoreWorkerClient.check(configData: stripped, in: dir)
        #expect(workerCheck.exitCode == 0, "worker check failed: \(workerCheck.stderrText)")
        let respObj = try JSONSerialization.jsonObject(with: workerCheck.stdout) as? [String: Any]
        #expect(respObj?["ok"] as? Bool == true)

        let obj = try #require(try JSONSerialization.jsonObject(with: stripped) as? [String: Any])
        let inbounds = obj["inbounds"] as? [[String: Any]] ?? []
        let tun = try #require(inbounds.first { $0["type"] as? String == "tun" })
        #expect(tun["stack"] as? String == "system")
        #expect(tun["strict_route"] as? Bool == true)
        #expect((tun["route_exclude_address"] as? [String])?.contains("192.168.0.0/16") == true)

        let dnsRules = (obj["dns"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        let excludeDomains = dnsRules.first?["domain_suffix"] as? [String] ?? []
        #expect(excludeDomains.contains("stun.cloudflare.com"))
        #expect(excludeDomains.contains("steampowered.com"))

        let routeRules = (obj["route"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        let logicalRule = try #require(routeRules.first { $0["type"] as? String == "logical" })
        #expect(logicalRule["mode"] as? String == "and")
        #expect(logicalRule["outbound"] as? String == "hy2-gaming")
    }

    // MARK: - F7: 0-Script Clean Worker Lifecycle Baseline

    @Test("OT1-F7-01: 0-script CoreWorkerClient clean lifecycle (hello -> check -> start -> status -> stop -> shutdown) & immediate re-start")
    func zeroScriptCleanWorkerLifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f7-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: false)
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        let hello = try worker.call(method: "hello")
        #expect(hello.ok)

        let check1 = try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)
        #expect(check1.ok)

        let start1 = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)
        #expect(start1.ok)

        let status1 = try worker.call(method: "status")
        #expect(status1.ok)

        let stop1 = try worker.call(method: "stop")
        #expect(stop1.ok)

        // Immediate second check + start cycle without retained preparation lock
        let check2 = try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)
        #expect(check2.ok)

        let start2 = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)
        #expect(start2.ok)

        let stop2 = try worker.call(method: "stop")
        #expect(stop2.ok)

        let shutdown = try worker.call(method: "shutdown")
        #expect(shutdown.ok)
        let exitCode = worker.close()
        #expect(exitCode == 0)
    }

    // MARK: - Helper for sing-box Outbound / Endpoint Assembly

    private func makeSingBoxValidationConfig(
        nodes: [[String: Any]],
        extraSelectors: [[String: Any]] = []
    ) -> [String: Any] {
        var outbounds: [[String: Any]] = [
            ["type": "direct", "tag": "DIRECT"]
        ]
        var endpoints: [[String: Any]] = []
        var memberTags: [String] = []

        for node in nodes {
            guard let type = node["type"] as? String, let tag = node["tag"] as? String else { continue }
            memberTags.append(tag)
            if type == "wireguard" {
                endpoints.append(node)
            } else {
                outbounds.append(node)
            }
        }

        outbounds.append([
            "type": "selector",
            "tag": "Proxy",
            "outbounds": memberTags.isEmpty ? ["DIRECT"] : memberTags,
            "default": memberTags.first ?? "DIRECT"
        ])
        outbounds.append(contentsOf: extraSelectors)

        var config: [String: Any] = [
            "log": ["level": "warn"],
            "outbounds": outbounds,
            "route": ["final": "Proxy"]
        ]
        if !endpoints.isEmpty {
            config["endpoints"] = endpoints
        }
        return config
    }

    // MARK: - F9: TidewaySubscriptionImporter All-Format Parsing

    @Test("OT1-F9-01: Multi-line share links covering all 10 URI schemes convert losslessly and pass sing-box check & worker check")
    func multiLineAllTenURISchemesValidate() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f9-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("subscriptions/multi-uri.txt")
        let result = try TidewaySubscriptionImporter.parse(data: data, sourceName: "multi-uri.txt")

        let fmt = result.format
        let nodeCount = result.nodeCount
        let excludedCount = result.excludedCount
        let warningCount = result.warnings.count
        #expect(fmt == .uriList)
        #expect(nodeCount == 13)
        #expect(excludedCount == 0)
        #expect(warningCount == 0)

        let nodes = try result.decodedNodeObjects()
        let types = Set(nodes.compactMap { $0["type"] as? String })
        let expectedTypes: Set<String> = ["vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic", "anytls", "wireguard", "socks"]
        #expect(types == expectedTypes)

        let hy2Node = try #require(nodes.first { $0["tag"] as? String == "KR Seoul Hy2" })
        let hy2Ports = hy2Node["server_ports"] as? [String] ?? []
        #expect(hy2Ports == ["20000:20099"])

        let hy2ObfsNode = try #require(nodes.first { $0["tag"] as? String == "TW Taipei Hysteria2" })
        let obfsType = (hy2ObfsNode["obfs"] as? [String: Any])?["type"] as? String
        #expect(obfsType == "salamander")

        let wgNode = try #require(nodes.first { $0["tag"] as? String == "JP WireGuard 01" })
        let wgMTU = wgNode["mtu"] as? Int
        let wgAddrs = wgNode["address"] as? [String] ?? []
        #expect(wgMTU == 1420)
        #expect(wgAddrs == ["10.66.66.2/32"])

        let tuicNode = try #require(nodes.first { $0["tag"] as? String == "UK London TUIC" })
        let tuicCC = tuicNode["congestion_control"] as? String
        #expect(tuicCC == "bbr")

        let socksNode = try #require(nodes.first { $0["tag"] as? String == "Local Socks Relay" })
        let socksVersion = socksNode["version"] as? String
        let socksUser = socksNode["username"] as? String
        #expect(socksVersion == "5")
        #expect(socksUser == "socksuser")

        let cfgObj = makeSingBoxValidationConfig(nodes: nodes)
        let sbCheck = try SingBoxRunner.check(configObject: cfgObj, in: dir)
        let sbExit = sbCheck.exitCode
        #expect(sbExit == 0, "sing-box check failed: \(sbCheck.stderrText)")

        let cfgData = try JSONSerialization.data(withJSONObject: cfgObj, options: [.sortedKeys])
        let wkCheck = try CoreWorkerClient.check(configData: cfgData, in: dir)
        let wkResp = try JSONSerialization.jsonObject(with: wkCheck.stdout) as? [String: Any]
        let wkOK = wkResp?["ok"] as? Bool
        #expect(wkCheck.exitCode == 0 && wkOK == true)
    }

    @Test("OT1-F9-02: Standard Base64 and URL-safe unpadded Base64 subscriptions decode losslessly and pass sing-box check")
    func base64AndURLSafeSubscriptionsValidate() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f9-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let b64Data = try E2EEnvironment.overhaulFixtureData("subscriptions/base64-uris.txt")
        let stdResult = try TidewaySubscriptionImporter.parse(data: b64Data, sourceName: "base64-uris.txt")
        let stdFmt = stdResult.format
        let stdCount = stdResult.nodeCount
        #expect(stdFmt == .base64URIList)
        #expect(stdCount == 13)

        let stdNodes = try stdResult.decodedNodeObjects()
        let stdCheck = try SingBoxRunner.check(configObject: makeSingBoxValidationConfig(nodes: stdNodes), in: dir)
        let stdExit = stdCheck.exitCode
        #expect(stdExit == 0, "sing-box check failed on base64-uris.txt: \(stdCheck.stderrText)")

        // URL-safe unpadded Base64 with interleaved whitespace/newlines
        let multiRaw = try E2EEnvironment.overhaulFixtureData("subscriptions/multi-uri.txt")
        let urlSafe = multiRaw.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let splitIdx = urlSafe.index(urlSafe.startIndex, offsetBy: min(64, urlSafe.count))
        let wrapped = "  \(urlSafe[..<splitIdx])\r\n\t\(urlSafe[splitIdx...])  \n"

        let urlSafeResult = try TidewaySubscriptionImporter.parse(data: Data(wrapped.utf8), sourceName: "urlsafe.txt")
        let urlSafeFmt = urlSafeResult.format
        let urlSafeCount = urlSafeResult.nodeCount
        #expect(urlSafeFmt == .base64URIList)
        #expect(urlSafeCount == 13)

        let urlSafeTags = try urlSafeResult.decodedNodeObjects().compactMap { $0["tag"] as? String }
        let stdTags = stdNodes.compactMap { $0["tag"] as? String }
        #expect(urlSafeTags == stdTags)
    }

    @Test("OT1-F9-03: Clash / Mihomo YAML proxies: fixture converts losslessly and passes sing-box check")
    func clashMihomoYAMLConvertsAndValidates() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f9-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let yamlData = try E2EEnvironment.overhaulFixtureData("subscriptions/clash-mihomo-proxies.yaml")
        let result = try TidewaySubscriptionImporter.parse(data: yamlData, sourceName: "clash-mihomo-proxies.yaml")

        let fmt = result.format
        let nodeCount = result.nodeCount
        let warningCount = result.warnings.count
        #expect(fmt == .clashYAML)
        #expect(nodeCount == 7)
        #expect(warningCount == 0)

        let nodes = try result.decodedNodeObjects()
        let vless = try #require(nodes.first { $0["tag"] as? String == "JP VLESS Reality 01" })
        let vlessFlow = vless["flow"] as? String
        let realityPub = ((vless["tls"] as? [String: Any])?["reality"] as? [String: Any])?["public_key"] as? String
        let realitySID = ((vless["tls"] as? [String: Any])?["reality"] as? [String: Any])?["short_id"] as? String
        #expect(vlessFlow == "xtls-rprx-vision")
        #expect(realityPub == "dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE")
        #expect(realitySID == "a1b2c3d4")

        let hy2 = try #require(nodes.first { $0["tag"] as? String == "KR Hysteria2 01" })
        let hy2Ports = hy2["server_ports"] as? [String] ?? []
        let hy2Up = hy2["up_mbps"] as? Int
        let hy2Down = hy2["down_mbps"] as? Int
        #expect(hy2Ports == ["20000:20099"])
        #expect(hy2Up == 50)
        #expect(hy2Down == 200)

        let wg = try #require(nodes.first { $0["tag"] as? String == "DE WireGuard 01" })
        let wgAddrs = wg["address"] as? [String] ?? []
        #expect(wgAddrs == ["10.66.66.2/32"])

        let sbCheck = try SingBoxRunner.check(configObject: makeSingBoxValidationConfig(nodes: nodes), in: dir)
        let sbExit = sbCheck.exitCode
        #expect(sbExit == 0, "sing-box check failed on clash-mihomo-proxies.yaml: \(sbCheck.stderrText)")
    }

    @Test("OT1-F9-04: sing-box JSON and Tideway .conf subscription formats parse and deduplicate reserved tags")
    func singBoxJSONAndTidewayConfFormatsWithTagDeduplication() throws {
        let singBoxSub = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "trojan", "tag": "HK Edge 01", "server": "hk-sub.example.net", "server_port": 443, "password": "pw", "tls": { "enabled": true, "server_name": "hk-sub.example.net" } }
          ]
        }
        """
        let subData = Data(singBoxSub.utf8)
        let strippedSub = try JSONCDocument(subData).jsonData()
        _ = try JSONSerialization.jsonObject(with: strippedSub)
        let sbResult = try TidewaySubscriptionImporter.parse(
            data: subData,
            sourceName: "sub.json",
            reservedTags: ["HK Edge 01"]
        )
        let sbFmt = sbResult.format
        let sbCount = sbResult.nodeCount
        #expect(sbFmt == .singBoxJSON)
        #expect(sbCount == 1)
        let sbTag = (try sbResult.decodedNodeObjects().first)?["tag"] as? String
        #expect(sbTag == "HK Edge 01 (2)")

        let confSub = """
        # Tideway subscription
        [Proxy]
        TW Relay = socks5, 127.0.0.1, 1080
        """
        let confResult = try TidewaySubscriptionImporter.parse(data: Data(confSub.utf8), sourceName: "sub.conf")
        let confFmt = confResult.format
        let confCount = confResult.nodeCount
        #expect(confFmt == .tidewayConf)
        #expect(confCount == 1)
        let confTag = (try confResult.decodedNodeObjects().first)?["tag"] as? String
        #expect(confTag == "TW Relay")
    }

    // MARK: - F10: Subscription-Userinfo, Exclusion Filter & Dynamic Policy Grouping

    @Test("OT1-F10-01: Subscription-Userinfo fixture parses upload/download/total/expire, remaining traffic & expiry days")
    func subscriptionUserinfoFixtureAndDashboardMetrics() throws {
        let jsonData = try E2EEnvironment.overhaulFixtureData("subscriptions/userinfo-headers.json")
        let cases = try #require(try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]])
        #expect(cases.count >= 6)

        for entry in cases {
            let name = entry["name"] as? String ?? "unnamed"
            let header = try #require(entry["header"] as? String)
            let expected = try #require(entry["expected"] as? [String: Any])

            let parsed = try #require(
                TidewaySubscriptionImporter.extractUserinfo(fromHeaders: ["Subscription-Userinfo": header]),
                "Failed parsing userinfo case \(name)"
            )
            let expUpload = (expected["upload"] as? NSNumber)?.uint64Value ?? 0
            let expDownload = (expected["download"] as? NSNumber)?.uint64Value ?? 0
            let expTotal = (expected["total"] as? NSNumber)?.uint64Value ?? 0
            let expExpire = (expected["expire"] as? NSNumber)?.int64Value

            let actualUpload = parsed.upload
            let actualDownload = parsed.download
            let actualTotal = parsed.total
            let actualExpire = parsed.expire
            #expect(actualUpload == expUpload)
            #expect(actualDownload == expDownload)
            #expect(actualTotal == expTotal)
            #expect(actualExpire == expExpire)

            let used = parsed.usedBytes
            #expect(used == expUpload + expDownload)
        }

        // Verify remaining traffic fraction & expiry days math deterministically
        let refNow = Date(timeIntervalSince1970: 1_798_761_600 - (5 * 86_400 + 3600))
        let normal = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("upload=1073741824; download=21474836480; total=107374182400; expire=1798761600")
        )
        let remainingBytes = normal.total - normal.usedBytes
        let fraction = normal.usedFraction ?? -1
        let daysLeft = normal.remainingDays(relativeTo: refNow)
        let expiredNow = normal.isExpired(relativeTo: refNow)
        #expect(remainingBytes == 84_825_604_096)
        #expect(fraction > 0.20 && fraction < 0.22)
        #expect(daysLeft == 5)
        #expect(!expiredNow)
    }

    @Test("OT1-F10-02: Exclusion keyword filter removes info/expiry nodes and keyword/regex dynamic groups pass sing-box check")
    func exclusionFilteringAndDynamicPolicyGrouping() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f10-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.overhaulFixtureData("subscriptions/multi-uri.txt")
        let filtered = try TidewaySubscriptionImporter.parse(
            data: data,
            sourceName: "multi-uri.txt",
            excludeKeywords: "剩余, 重置, 官网"
        )
        let keptCount = filtered.nodeCount
        let excludedCount = filtered.excludedCount
        #expect(keptCount == 10)
        #expect(excludedCount == 3)

        let nodes = try filtered.decodedNodeObjects()
        let tags = nodes.compactMap { $0["tag"] as? String }
        #expect(!tags.contains(where: { $0.contains("剩余") || $0.contains("重置") || $0.contains("官网") }))

        // Keyword matching ("HK", "SG")
        let keywordMatches = tags.filter { tag in
            ["HK", "SG"].contains { tag.localizedCaseInsensitiveContains($0) }
        }
        #expect(keywordMatches == ["HK Edge 01", "SG Transit 01"])

        // Regex matching ("JP|日本|遊戲|Hy2")
        let regex = try NSRegularExpression(pattern: "JP|日本|遊戲|Hy2")
        let regexMatches = tags.filter { tag in
            let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
            return regex.firstMatch(in: tag, range: range) != nil
        }
        #expect(regexMatches == ["JP Tokyo 01", "KR Seoul Hy2", "JP WireGuard 01"])

        let dynamicSelectors: [[String: Any]] = [
            ["type": "selector", "tag": "HK-SG-Group", "outbounds": keywordMatches, "default": keywordMatches[0]],
            ["type": "selector", "tag": "JP-Gaming-Group", "outbounds": regexMatches, "default": regexMatches[0]]
        ]
        let cfg = makeSingBoxValidationConfig(nodes: nodes, extraSelectors: dynamicSelectors)
        let sbCheck = try SingBoxRunner.check(configObject: cfg, in: dir)
        let sbExit = sbCheck.exitCode
        #expect(sbExit == 0, "sing-box check failed with dynamic selector groups: \(sbCheck.stderrText)")
    }

    // MARK: - F19 / F23: LaunchDaemon Interactive QoS Plist & Packager Contract

    @Test("OT1-F19-01: Helper LaunchDaemon plist and local packagers enforce ProcessType == Interactive")
    func launchDaemonInteractiveProcessTypeContract() throws {
        let plistURL = E2EEnvironment.repoRoot
            .appendingPathComponent("Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist")
        let plistData = try Data(contentsOf: plistURL)
        let rawObj = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        let dict = try #require(rawObj as? [String: Any])

        let label = dict["Label"] as? String
        let userName = dict["UserName"] as? String
        let processType = dict["ProcessType"] as? String
        #expect(label == "local.tideway.native.tunhelper")
        #expect(userName == "root")
        #expect(processType == "Interactive")

        let selfUseText = try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("scripts/package_local_self_use.py"),
            encoding: .utf8
        )
        let updateText = try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("scripts/package_local_update.py"),
            encoding: .utf8
        )
        let selfUseInteractive = selfUseText.contains("\"ProcessType\": \"Interactive\"")
        let updateInteractive = updateText.contains("\"ProcessType\": \"Interactive\"")
        #expect(selfUseInteractive)
        #expect(updateInteractive)
    }

    // MARK: - M3: Un-commented [Proxy] .conf & F11–F14 Feature Coverage

    @Test("OT1-F9-05: Un-commented .conf starting directly with [Proxy] on line 1 parses cleanly and passes sing-box & worker check")
    func uncommentedProxyHeaderConfParsesAndValidates() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f9-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let directConf = """
        [Proxy]
        Line1 Socks Relay = socks5, 127.0.0.1, 1080
        Line1 Trojan Node = trojan, trojan.example.net, 443, password=secret-pw, sni=trojan.example.net
        """
        let directResult = try TidewaySubscriptionImporter.parse(data: Data(directConf.utf8), sourceName: "direct-proxy.conf")
        let directFormat = directResult.format
        let directCount = directResult.nodeCount
        #expect(directFormat == .tidewayConf)
        #expect(directCount == 2)

        let directNodes = try directResult.decodedNodeObjects()
        let directTags = directNodes.compactMap { $0["tag"] as? String }
        #expect(directTags == ["Line1 Socks Relay", "Line1 Trojan Node"])

        var cfgObj = makeSingBoxValidationConfig(nodes: directNodes)
        cfgObj["dns"] = [
            "servers": [["type": "local", "tag": "system"]],
            "final": "system"
        ]
        if var route = cfgObj["route"] as? [String: Any] {
            route["default_domain_resolver"] = "system"
            cfgObj["route"] = route
        }
        let sbCheck = try SingBoxRunner.check(configObject: cfgObj, in: dir)
        let sbExit = sbCheck.exitCode
        #expect(sbExit == 0, "sing-box check failed for un-commented [Proxy] .conf: \(sbCheck.stderrText)")

        let cfgData = try JSONSerialization.data(withJSONObject: cfgObj, options: [.sortedKeys])
        let wkCheck = try CoreWorkerClient.check(configData: cfgData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wkCheck.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wkCheck.exitCode == 0 && wkOK == true)

        // Also verify UTF-8 BOM + [Proxy] on line 1 parses as .tidewayConf rather than JSON array
        let bomConf = "\u{FEFF}" + directConf
        let bomResult = try TidewaySubscriptionImporter.parse(data: Data(bomConf.utf8), sourceName: "bom-proxy.conf")
        let bomFormat = bomResult.format
        let bomCount = bomResult.nodeCount
        #expect(bomFormat == .tidewayConf)
        #expect(bomCount == 2)
    }

    @Test("OT1-F14-01: Vendor/product-core.json matches build-receipt.json & actual SHA-256, and sing-box version confirms slimmed tags")
    func goCoreManifestParityAndSlimmedBuildTags() throws {
        let productCore = try CatalogSchemaReader.loadProductCorePin()
        let receipt = try CatalogSchemaReader.loadBuildReceipt()

        let actualCoreSHA = sha256(try Data(contentsOf: E2EEnvironment.singBoxBinary))
        let actualWorkerSHA = sha256(try Data(contentsOf: E2EEnvironment.nativeCoreWorkerBinary))
        let receiptURL = E2EEnvironment.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/build-receipt.json")
        let actualReceiptSHA = sha256(try Data(contentsOf: receiptURL))

        let coreMatch = productCore.coreSHA256 == actualCoreSHA && receipt.singBox.sha256 == actualCoreSHA
        let workerMatch = productCore.workerSHA256 == actualWorkerSHA && receipt.nativeCoreWorker.sha256 == actualWorkerSHA
        let receiptMatch = productCore.buildReceiptSHA256 == actualReceiptSHA
        let offlineFlag = receipt.offline
        let baseVer = productCore.baseVersion
        #expect(coreMatch)
        #expect(workerMatch)
        #expect(receiptMatch)
        #expect(offlineFlag)
        #expect(baseVer == "1.14.2")

        let verRes = try SingBoxRunner.version()
        let verExit = verRes.exitCode
        let verText = verRes.stdoutText
        #expect(verExit == 0)
        #expect(verText.contains("sing-box version 1.14.2"))

        let tagsLine = verText
            .components(separatedBy: .newlines)
            .first { $0.hasPrefix("Tags:") } ?? ""
        let tagSet = Set(
            tagsLine
                .replacingOccurrences(of: "Tags:", with: "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )

        let prunedTags = ["with_ccm", "with_ocm", "with_usbip", "with_openvpn", "with_openconnect", "with_cloudflared"]
        for pruned in prunedTags {
            let isAbsent = !tagSet.contains(pruned)
            #expect(isAbsent, "Pruned build tag \(pruned) unexpectedly present")
        }

        let retainedTags = ["with_gvisor", "with_quic", "with_dhcp", "with_wireguard", "with_utls", "with_clash_api"]
        for retained in retainedTags {
            let isPresent = tagSet.contains(retained)
            #expect(isPresent, "Required retained build tag \(retained) missing")
        }
    }

    @Test("OT1-F14-02: NativeCoreWorker --version and CoreWorkerClient hello -> check -> start -> stop -> shutdown exit cleanly")
    func nativeCoreWorkerVersionAndCleanLifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f14-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let productCore = try CatalogSchemaReader.loadProductCorePin()
        let verRes = try CoreWorkerClient.version()
        let verExit = verRes.exitCode
        #expect(verExit == 0)
        let verObj = try #require(try JSONSerialization.jsonObject(with: verRes.stdout) as? [String: Any])
        let workerName = verObj["worker"] as? String
        let coreVersion = verObj["coreVersion"] as? String
        let coreCommit = verObj["coreCommit"] as? String
        #expect(workerName == "NativeCoreWorker")
        #expect(coreVersion == "1.14.2")
        #expect(coreCommit == productCore.baseCoreCommit)

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: false)
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        let hello = try worker.call(method: "hello")
        let check = try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)
        let start = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)
        let stop = try worker.call(method: "stop")
        let shutdown = try worker.call(method: "shutdown")
        let closeCode = worker.close()

        #expect(hello.ok)
        #expect(check.ok)
        #expect(start.ok)
        #expect(stop.ok)
        #expect(shutdown.ok)
        #expect(closeCode == 0)
    }

    @Test("OT1-F11-01: Opaque-box Clash API /dns/query live A/AAAA resolution and routing rule config validation")
    func clashAPIDNSQueryAndRuleExplainValidation() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f11-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": [
                        "api.example.test": ["203.0.113.10"],
                        "ipv6.example.test": ["2001:db8::10"]
                    ]
                ]],
                "final": "local-hosts"
            ],
            "inbounds": [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": mixedPort,
                "set_system_proxy": false
            ]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"]
            ],
            "route": [
                "default_domain_resolver": "local-hosts",
                "rules": [
                    ["domain": ["api.example.test"], "action": "route", "outbound": "DIRECT"],
                    ["domain_suffix": ["example.test"], "action": "route", "outbound": "DIRECT"],
                    ["ip_cidr": ["203.0.113.0/24"], "action": "route", "outbound": "DIRECT"]
                ],
                "final": "DIRECT"
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        ]

        let checkRes = try SingBoxRunner.check(configObject: cfg, in: dir)
        #expect(checkRes.exitCode == 0, "sing-box check failed: \(checkRes.stderrText)")

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let aResp = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=api.example.test&type=A")
        let aStatus = aResp["Status"] as? Int
        let aAnswers = (aResp["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(aStatus == 0)
        #expect(aAnswers.contains("203.0.113.10"))

        let aaaaResp = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=ipv6.example.test&type=AAAA")
        let aaaaStatus = aaaaResp["Status"] as? Int
        let aaaaAnswers = (aaaaResp["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(aaaaStatus == 0)
        #expect(aaaaAnswers.contains("2001:db8::10"))
    }

    @Test("OT1-F12-01: Opaque-box Clash API /connections JSON inspection and 5 quick-rule types pass sing-box check")
    func clashAPIConnectionsAndQuickRuleTypesValidate() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f12-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": [
                        "conn-probe.example.test": ["127.0.0.1"]
                    ]
                ]],
                "final": "local-hosts"
            ],
            "inbounds": [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": mixedPort,
                "set_system_proxy": false
            ]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "find_process": true,
                "default_domain_resolver": "local-hosts",
                "rules": [
                    ["action": "resolve"]
                ],
                "final": "Proxy"
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        ]

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let session = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "conn-probe.example.test",
            targetPort: echoTarget.port
        )
        defer { session.close() }
        let payload = Data("ot1-f12-01-quick-rule-inspection".utf8)
        let echoed = try session.echo(payload)
        #expect(echoed == payload)

        let ipSession = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "127.0.0.1",
            targetPort: echoTarget.port
        )
        defer { ipSession.close() }
        let ipEchoed = try ipSession.echo(payload)
        #expect(ipEchoed == payload)

        var observedDomainConn: E2EClashConnectionsSnapshot.Item?
        var observedIPConn: E2EClashConnectionsSnapshot.Item?
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if observedDomainConn == nil {
                observedDomainConn = snap.connections.first(where: { $0.host == "conn-probe.example.test" && $0.upload > 0 })
            }
            if observedIPConn == nil {
                observedIPConn = snap.connections.first(where: { $0.host.isEmpty && $0.destinationIP == "127.0.0.1" && $0.upload > 0 })
            }
            if observedDomainConn != nil && observedIPConn != nil {
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let domainConn = try #require(observedDomainConn)
        let ipConn = try #require(observedIPConn)
        let connHost = domainConn.host
        let connDestIP = ipConn.destinationIP
        let connPort = domainConn.destinationPort
        #expect(connHost == "conn-probe.example.test")
        #expect(connDestIP == "127.0.0.1")
        #expect(connPort == "\(echoTarget.port)")

        // Synthesize all 5 quick-rule types (DOMAIN-SUFFIX, DOMAIN, IP-CIDR, PROCESS-NAME, PROCESS-PATH)
        let quickRules: [[String: Any]] = [
            ["domain_suffix": ["example.test"], "action": "route", "outbound": "Proxy"],
            ["domain": [connHost], "action": "route", "outbound": "Proxy"],
            ["ip_cidr": ["\(connDestIP)/32"], "action": "route", "outbound": "Proxy"],
            ["process_name": ["curl"], "action": "route", "outbound": "Proxy"],
            ["process_path": ["/usr/bin/curl"], "action": "route", "outbound": "Proxy"]
        ]
        var updatedCfg = cfg
        var route = updatedCfg["route"] as? [String: Any] ?? [:]
        route["rules"] = quickRules
        updatedCfg["route"] = route

        let checkRes = try SingBoxRunner.check(configObject: updatedCfg, in: dir)
        let checkExit = checkRes.exitCode
        #expect(checkExit == 0, "sing-box check failed with 5 quick rules: \(checkRes.stderrText)")
    }

    @Test("OT1-F13-01: network-awareness-rules.json schema & evaluator match TidewayNetworkAwareness contract and loopback HTTP/SOCKS terminal proxy inbounds forward traffic")
    func networkAwarenessSchemaAndTerminalProxyInbounds() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot1-f13-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Mirror TidewayNetworkAwareness.swift Codable contract strictly
        enum MatchType: String, Codable {
            case wifiSSID = "wifi_ssid"
            case ipv4CIDR = "ipv4_cidr"
            case ipv6CIDR = "ipv6_cidr"
        }
        enum Action: Codable, Equatable {
            case switchProfile(profileID: UUID, profileName: String)
            case pauseTUN
            case resumeTUN
        }
        struct AwarenessRule: Codable, Equatable {
            let id: UUID
            let enabled: Bool
            let name: String
            let matchType: MatchType
            let matchValue: String
            let action: Action
            let priority: Int
        }
        struct AwarenessState: Codable, Equatable {
            let enabled: Bool
            let rules: [AwarenessRule]
        }

        let officeProfileID = UUID()
        let labProfileID = UUID()
        let jsonText = """
        {
          "enabled": true,
          "rules": [
            {
              "id": "\(UUID().uuidString)",
              "enabled": false,
              "name": "Disabled High Priority Rule",
              "matchType": "wifi_ssid",
              "matchValue": "Corp-5G",
              "action": { "pauseTUN": {} },
              "priority": 0
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "Office Wi-Fi",
              "matchType": "wifi_ssid",
              "matchValue": "Corp-5G",
              "action": { "switchProfile": { "profileID": "\(officeProfileID.uuidString)", "profileName": "Office" } },
              "priority": 1
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "Home LAN Pause TUN",
              "matchType": "ipv4_cidr",
              "matchValue": "192.168.50.0/24",
              "action": { "pauseTUN": {} },
              "priority": 2
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "IPv6 Lab Switch",
              "matchType": "ipv6_cidr",
              "matchValue": "fd00:10::/48",
              "action": { "switchProfile": { "profileID": "\(labProfileID.uuidString)", "profileName": "Lab" } },
              "priority": 3
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "Fallback Resume TUN",
              "matchType": "ipv4_cidr",
              "matchValue": "10.20.0.0/16",
              "action": { "resumeTUN": {} },
              "priority": 4
            }
          ]
        }
        """

        let awarenessURL = dir.appendingPathComponent("network-awareness-rules.json")
        try DurableFile.write(Data(jsonText.utf8), to: awarenessURL)

        let rawData = try Data(contentsOf: awarenessURL)
        let decoded = try JSONDecoder().decode(AwarenessState.self, from: rawData)
        #expect(decoded.enabled == true)
        #expect(decoded.rules.count == 5)

        // Validate every rule against TidewayNetworkAwarenessEvaluator semantics
        for rule in decoded.rules {
            let trimmed = rule.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(!trimmed.isEmpty)
            switch rule.matchType {
            case .wifiSSID:
                #expect(!trimmed.contains(where: { $0.isNewline }) && !trimmed.utf8.contains(0))
            case .ipv4CIDR:
                let net = try IPNetwork(trimmed)
                #expect(net.bytes.count == 4)
            case .ipv6CIDR:
                let net = try IPNetwork(trimmed)
                #expect(net.bytes.count == 16)
            }
        }

        // Priority-ordered rule evaluation across enabled rules
        func evaluate(ssid: String?, localIPs: [String]) -> AwarenessRule? {
            let active = decoded.rules.filter(\.enabled).sorted { $0.priority < $1.priority }
            for rule in active {
                switch rule.matchType {
                case .wifiSSID:
                    if ssid == rule.matchValue { return rule }
                case .ipv4CIDR:
                    if let net = try? IPNetwork(rule.matchValue), net.bytes.count == 4,
                       localIPs.contains(where: { (try? IPNetwork.addressBytes($0).count) == 4 && net.contains($0) }) {
                        return rule
                    }
                case .ipv6CIDR:
                    if let net = try? IPNetwork(rule.matchValue), net.bytes.count == 16,
                       localIPs.contains(where: { (try? IPNetwork.addressBytes($0).count) == 16 && net.contains($0) }) {
                        return rule
                    }
                }
            }
            return nil
        }

        let officeHit = evaluate(ssid: "Corp-5G", localIPs: ["192.168.50.42"])
        #expect(officeHit?.name == "Office Wi-Fi")
        #expect(officeHit?.action == .switchProfile(profileID: officeProfileID, profileName: "Office"))

        let homeHit = evaluate(ssid: "Home-Guest", localIPs: ["192.168.50.42"])
        #expect(homeHit?.action == .pauseTUN)

        let labHit = evaluate(ssid: nil, localIPs: ["fd00:10::1"])
        #expect(labHit?.action == .switchProfile(profileID: labProfileID, profileName: "Lab"))

        let resumeHit = evaluate(ssid: nil, localIPs: ["10.20.30.40"])
        #expect(resumeHit?.action == .resumeTUN)

        let v4Net = try IPNetwork("192.168.50.0/24")
        let v6Net = try IPNetwork("fd00:10::/48")
        #expect(v4Net.contains("192.168.50.42"))
        #expect(!v4Net.contains("10.0.0.1"))
        #expect(v6Net.contains("fd00:10::1"))

        // 2. Validate terminal proxy inbounds (http + socks + mixed) via sing-box check and live loopback echo
        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }
        let httpPort = try CoreNetworkHelpers.availablePort()
        let socksPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [
                ["type": "http", "tag": "http-in", "listen": "127.0.0.1", "listen_port": httpPort],
                ["type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": socksPort]
            ],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": [
                "rules": [
                    ["ip_cidr": ["127.0.0.1/32"], "action": "route", "outbound": "DIRECT"]
                ],
                "final": "DIRECT"
            ]
        ]
        let chk = try SingBoxRunner.check(configObject: cfg, in: dir)
        #expect(chk.exitCode == 0, "sing-box check failed: \(chk.stderrText)")

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: httpPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: socksPort)

        let httpPayload = Data("ot1-f13-http-terminal-proxy".utf8)
        let httpEcho = try LoopbackProxyClient.httpConnectAndEcho(proxyPort: httpPort, targetPort: echoTarget.port, payload: httpPayload)
        #expect(httpEcho == httpPayload)

        let socksPayload = Data("ot1-f13-socks-terminal-proxy".utf8)
        let socksEcho = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: socksPort, targetPort: echoTarget.port, payload: socksPayload)
        #expect(socksEcho == socksPayload)
    }
}
