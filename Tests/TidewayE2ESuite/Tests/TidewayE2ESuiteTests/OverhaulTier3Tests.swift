import Foundation
import Testing
import TidewayCore
import E2EHarness

@Suite("Overhaul Tier 3 — M1–M3 Cross-Feature Pairwise Combinations", .serialized)
struct OverhaulTier3Tests {

    @Test("OT3-01 (F8 x F14 x TrafficStats): Loopback HTTP rule-set fetch -> compile -> live sing-box routing -> TrafficStatsStore attribution")
    func loopbackRuleSetFetchCompileLiveRouteAndStats() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let listData = try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list")
        let httpServer = try LoopbackHTTPServer { req in
            if req.path == "/classical.list" {
                return MockHTTPResponse(status: 200, headers: ["Content-Type": "text/plain"], body: listData)
            }
            return MockHTTPResponse(status: 404, headers: ["Content-Type": "text/html"], body: Data("<html>404</html>".utf8))
        }
        defer { httpServer.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }
        let fetchURL = URL(string: "http://127.0.0.1:\(httpServer.port)/classical.list")!
        let (fetchedData, httpResp) = try await session.data(from: fetchURL)
        #expect((httpResp as? HTTPURLResponse)?.statusCode == 200)

        let compiled = try TidewayRuleSetConverter.sniffAndCompile(data: fetchedData, sourceName: "classical.list")
        let rsFile = dir.appendingPathComponent("classical-ruleset.json")
        try compiled.outputBytes.write(to: rsFile)

        // Start upstream SOCKS relay and TCP echo target to verify rule_set routing behavior
        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let relay = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "relay-in", "listen": "127.0.0.1", "listen_port": relayPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort
        )
        defer { relay.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let mainCfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": [
                        "login.steampowered.com": ["127.0.0.1"]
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
                E2EConfigFactory.makeSocksOutbound(tag: "GAME_RELAY", port: relayPort)
            ],
            "route": [
                "default_domain_resolver": "local-hosts",
                "rule_set": [[
                    "tag": "game-classical",
                    "type": "local",
                    "format": compiled.singBoxFormat,
                    "path": rsFile.path
                ]],
                "rules": [
                    ["action": "resolve"],
                    ["rule_set": ["game-classical"], "action": "route", "outbound": "GAME_RELAY"]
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

        let checkRes = try SingBoxRunner.check(configObject: mainCfg, in: dir)
        #expect(checkRes.exitCode == 0, "sing-box check failed: \(checkRes.stderrText)")

        let sb = try SingBoxRunner.start(configObject: mainCfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        // Route SOCKS5 traffic to "login.steampowered.com" which matches DOMAIN,login.steampowered.com in game-classical
        // while hosts DNS resolves it to 127.0.0.1:echoTarget.port
        let payload = Data("ot3-01-ruleset-live-payload-1234567890".utf8)
        let sockSession = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "login.steampowered.com",
            targetPort: echoTarget.port
        )
        defer { sockSession.close() }
        let echoed = try sockSession.echo(payload)
        #expect(echoed == payload)

        // Poll Clash API /connections while session is open; require real rule-set match & GAME_RELAY chain (no synthetic fallback!)
        var matchedConn: E2EClashConnectionsSnapshot.Item?
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            let clashSnapshot = try await SingBoxRunner.clashConnections(port: clashPort)
            if let hit = clashSnapshot.connections.first(where: {
                $0.host == "login.steampowered.com" && $0.upload > 0 && $0.download > 0
            }) {
                matchedConn = hit
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let realConn = try #require(matchedConn, "Expected live Clash API connection for login.steampowered.com")
        let matchedRule = realConn.rule
        let matchedChains = realConn.chains
        #expect(!matchedRule.isEmpty)
        #expect(matchedRule.lowercased() != "final")
        #expect(matchedRule.contains("game-classical"), "Expected rule to match game-classical, got '\(matchedRule)'")
        #expect(matchedChains.contains("GAME_RELAY"), "Expected chains to include GAME_RELAY, got \(matchedChains)")

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_130_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot3-01", connections: [realConn.toTrafficSample()], at: now, flushImmediately: true)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        let totalBytes = snap.totalBytes
        let conserved = snap.isConserved
        let policies = Set(snap.byPolicy.map(\.key))
        #expect(totalBytes >= UInt64(payload.count * 2))
        #expect(conserved)
        #expect(policies.contains("GAME_RELAY"))
    }

    @Test("OT3-02 (F8 x TidewayConfImport x PrivateFileVault x CoreWorkerClient): Imported config + compiled rule-set runs through CoreWorkerClient")
    func confImportVaultRuleSetAndCoreWorker() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vaultFile = dir.appendingPathComponent("private-vault.json")
        let vault = PrivateFileVault(file: vaultFile)

        let confText = """
        [General]
        loglevel = info
        http-listen = 127.0.0.1:18999

        [Proxy]
        Relay = socks5, 127.0.0.1, 19001, username=u1, password=secret-pass-value

        [Proxy Group]
        Proxy = select, Relay, DIRECT

        [Rule]
        DOMAIN-SUFFIX,steampowered.com,Proxy
        FINAL,DIRECT
        """
        let doc = try TidewayDocument(confText, source: "ot3.conf")
        let imported = try TidewayImport.convert(doc, vault: vault)
        #expect(imported.report.canApply)

        let attrs = try FileManager.default.attributesOfItem(atPath: vaultFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let yamlBytes = try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml")
        let compiled = try TidewayRuleSetConverter.sniffAndCompile(data: yamlBytes, sourceName: "clash.yaml")
        let rsURL = dir.appendingPathComponent("clash-ruleset.json")
        try compiled.outputBytes.write(to: rsURL)

        var cfgObj = try imported.jsonObject()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        cfgObj["inbounds"] = [[
            "type": "mixed",
            "tag": "TIDEWAY-MIXED",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false
        ]]
        var route = cfgObj["route"] as? [String: Any] ?? [:]
        var rules = route["rules"] as? [[String: Any]] ?? []
        rules.insert(["rule_set": ["clash-game"], "action": "route", "outbound": "Proxy"], at: 0)
        route["rules"] = rules
        route["rule_set"] = [[
            "tag": "clash-game",
            "type": "local",
            "format": "source",
            "path": rsURL.path
        ]]
        cfgObj["route"] = route
        let finalCfgData = try JSONSerialization.data(withJSONObject: cfgObj, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        #expect((try worker.call(method: "hello")).ok)
        let chk = try worker.call(method: "check", configuration: finalCfgData, workingDir: dir.path)
        #expect(chk.ok, "check failed: \(chk.error ?? "") \(chk.errorDetail ?? "")")
        let started = try worker.call(method: "start", configuration: finalCfgData, workingDir: dir.path)
        #expect(started.ok, "start failed: \(started.error ?? "")")
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-03 (F7 x F8): Remote HTML failure preflight aborts before write, then immediate valid .list retry succeeds")
    func failedHTMLFetchThenImmediateValidRetry() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let htmlData = try E2EEnvironment.overhaulFixtureData("rulesets/malformed-html-error.html")
        let validTxtData = try E2EEnvironment.overhaulFixtureData("rulesets/sample-domain-list.txt")

        let server = try LoopbackHTTPServer { req in
            if req.path == "/fail-html" {
                return MockHTTPResponse(status: 404, headers: ["Content-Type": "text/html"], body: htmlData)
            }
            return MockHTTPResponse(status: 200, headers: ["Content-Type": "text/plain"], body: validTxtData)
        }
        defer { server.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }
        let targetRS = dir.appendingPathComponent("managed-ruleset.json")

        // Attempt 1: HTML response -> preflight rejects BEFORE touching targetRS
        let (badBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/fail-html")!)
        #expect(throws: TidewayError.self) {
            let compiled = try TidewayRuleSetConverter.sniffAndCompile(data: badBytes, sourceName: "fail-html.txt")
            try compiled.outputBytes.write(to: targetRS)
        }
        #expect(!FileManager.default.fileExists(atPath: targetRS.path))

        // Attempt 2: Immediate valid retry -> compiles & passes worker check/start/stop
        let (goodBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/good-txt")!)
        let compiled = try TidewayRuleSetConverter.sniffAndCompile(data: goodBytes, sourceName: "good.txt")
        try compiled.outputBytes.write(to: targetRS)
        #expect(FileManager.default.fileExists(atPath: targetRS.path))

        let mixedPort = try CoreNetworkHelpers.availablePort()
        var cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            rules: [["rule_set": ["good-txt"], "action": "route", "outbound": "DIRECT"]],
            finalOutbound: "DIRECT",
            findProcess: false
        )
        var route = cfg["route"] as? [String: Any] ?? [:]
        route["rule_set"] = [["tag": "good-txt", "type": "local", "format": "source", "path": targetRS.path]]
        cfg["route"] = route
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-04 (F5 x F6): Sequential JSONC CST edits on pure-tun-gaming-profile preserve comments and pass sing-box check")
    func sequentialJSONCEditsPreserveCommentsAndValidate() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureString("jsonc/pure-tun-gaming-profile.jsonc")
        var doc = try JSONCDocument(raw)
        doc = try doc.replacing(at: ["log", "level"], with: "\"warn\"")
        doc = try doc.replacing(at: ["inbounds", "0", "mtu"], with: "1400")
        doc = try doc.replacing(at: ["outbounds", "2", "hop_interval"], with: "\"45s\"")

        let updatedText = String(decoding: doc.source, as: UTF8.self)
        #expect(updatedText.hasPrefix("// Pure-TUN gaming profile compatible with sing-box 1.14.2 check"))

        let stripped = try doc.jsonData()
        let obj = try #require(try JSONSerialization.jsonObject(with: stripped) as? [String: Any])
        let inbounds = obj["inbounds"] as? [[String: Any]] ?? []
        #expect(inbounds.first?["mtu"] as? Int == 1400)
        let outbounds = obj["outbounds"] as? [[String: Any]] ?? []
        #expect(outbounds[2]["hop_interval"] as? String == "45s")

        let checkRes = try SingBoxRunner.check(configData: stripped, in: dir)
        #expect(checkRes.exitCode == 0, "sing-box check failed after sequential CST edits: \(checkRes.stderrText)")
    }

    // MARK: - M2 Cross-Feature Pairwise Combinations

    @Test("OT3-05 (F9 x F10 x F8 x F5 x F14): Loopback HTTP Base64/Clash subscription + Userinfo + regex grouping + compiled .list + JSONC passes sing-box & worker check")
    func loopbackSubscriptionRegexGroupingAndCompiledRuleSet() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let b64Body = try E2EEnvironment.overhaulFixtureData("subscriptions/base64-uris.txt")
        let clashBody = try E2EEnvironment.overhaulFixtureData("subscriptions/clash-mihomo-proxies.yaml")
        let listData = try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list")

        let httpServer = try LoopbackHTTPServer { req in
            switch req.path {
            case "/sub/base64":
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/plain; charset=utf-8",
                        "Subscription-Userinfo": "upload=1073741824; download=21474836480; total=107374182400; expire=1893456000"
                    ],
                    body: b64Body
                )
            case "/sub/clash":
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/yaml; charset=utf-8",
                        "Subscription-Userinfo": "upload=536870912; download=1073741824; total=53687091200; expire=1893456000"
                    ],
                    body: clashBody
                )
            default:
                return MockHTTPResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("not found".utf8))
            }
        }
        defer { httpServer.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }

        // 1. Fetch Base64 subscription + Subscription-Userinfo over loopback HTTP
        let (fetchedB64, b64RespRaw) = try await session.data(from: URL(string: "http://127.0.0.1:\(httpServer.port)/sub/base64")!)
        let b64HTTP = try #require(b64RespRaw as? HTTPURLResponse)
        let b64Status = b64HTTP.statusCode
        #expect(b64Status == 200)

        var b64Headers: [String: String] = [:]
        for (k, v) in b64HTTP.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { b64Headers[ks] = vs }
        }
        let b64Userinfo = try #require(TidewaySubscriptionImporter.extractUserinfo(fromHeaders: b64Headers))
        let b64Used = b64Userinfo.usedBytes
        let b64Total = b64Userinfo.total
        #expect(b64Used == 22_548_578_304)
        #expect(b64Total == 107_374_182_400)

        let b64Parsed = try TidewaySubscriptionImporter.parse(
            data: fetchedB64,
            sourceName: "sub-base64",
            excludeKeywords: "剩余, 重置, 官网"
        )
        let b64Fmt = b64Parsed.format
        let b64Count = b64Parsed.nodeCount
        let b64Excluded = b64Parsed.excludedCount
        #expect(b64Fmt == .base64URIList)
        #expect(b64Count == 10)
        #expect(b64Excluded == 3)

        // 2. Fetch Clash YAML subscription + deduplicate against existing tags
        let b64Nodes = try b64Parsed.decodedNodeObjects()
        let b64Tags = Set(b64Nodes.compactMap { $0["tag"] as? String })

        let (fetchedClash, clashRespRaw) = try await session.data(from: URL(string: "http://127.0.0.1:\(httpServer.port)/sub/clash")!)
        let clashHTTP = try #require(clashRespRaw as? HTTPURLResponse)
        #expect(clashHTTP.statusCode == 200)
        let clashParsed = try TidewaySubscriptionImporter.parse(
            data: fetchedClash,
            sourceName: "sub-clash.yaml",
            reservedTags: b64Tags
        )
        let clashFmt = clashParsed.format
        let clashCount = clashParsed.nodeCount
        #expect(clashFmt == .clashYAML)
        #expect(clashCount == 7)

        let allNodes = b64Nodes + (try clashParsed.decodedNodeObjects())

        // 3. Apply regex dynamic policy grouping (JP|日本|KR)
        let jpKrRegex = try NSRegularExpression(pattern: "^(JP|KR)\\b")
        let allTags = allNodes.compactMap { $0["tag"] as? String }
        let jpKrTags = allTags.filter { tag in
            let r = NSRange(tag.startIndex..<tag.endIndex, in: tag)
            return jpKrRegex.firstMatch(in: tag, range: r) != nil
        }
        #expect(jpKrTags.count >= 4)

        // 4. Compile M1 .list rule-set & assemble JSONC config with comments
        let compiledRS = try TidewayRuleSetConverter.sniffAndCompile(data: listData, sourceName: "classical.list")
        let rsURL = dir.appendingPathComponent("ot3-05-classical.json")
        try compiledRS.outputBytes.write(to: rsURL)

        var outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT"]]
        var endpoints: [[String: Any]] = []
        for node in allNodes {
            if (node["type"] as? String) == "wireguard" {
                endpoints.append(node)
            } else {
                outbounds.append(node)
            }
        }
        outbounds.append([
            "type": "selector",
            "tag": "Proxy",
            "outbounds": allTags,
            "default": allTags[0]
        ])
        outbounds.append([
            "type": "selector",
            "tag": "JP-KR-Auto",
            "outbounds": jpKrTags,
            "default": jpKrTags[0]
        ])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        var cfgObj: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": mixedPort,
                "set_system_proxy": false
            ]],
            "outbounds": outbounds,
            "endpoints": endpoints,
            "route": [
                "rule_set": [[
                    "tag": "classical-rs",
                    "type": "local",
                    "format": compiledRS.singBoxFormat,
                    "path": rsURL.path
                ]],
                "rules": [[
                    "rule_set": ["classical-rs"],
                    "action": "route",
                    "outbound": "JP-KR-Auto"
                ]],
                "final": "Proxy"
            ]
        ]

        let rawJSONData = try JSONSerialization.data(withJSONObject: cfgObj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let jsoncText = "// OT3-05 pairwise JSONC config\n" + String(decoding: rawJSONData, as: UTF8.self)
        let doc = try JSONCDocument(jsoncText)
        let stripped = try doc.jsonData()

        let sbCheck = try SingBoxRunner.check(configData: stripped, in: dir)
        let sbExit = sbCheck.exitCode
        #expect(sbExit == 0, "sing-box check failed: \(sbCheck.stderrText)")

        let wkCheck = try CoreWorkerClient.check(configData: stripped, in: dir)
        let wkResp = try JSONSerialization.jsonObject(with: wkCheck.stdout) as? [String: Any]
        let wkOK = wkResp?["ok"] as? Bool
        #expect(wkCheck.exitCode == 0 && wkOK == true)
        _ = cfgObj.removeValue(forKey: "log")
    }

    @Test("OT3-06 (F9 x F10 x TrafficStats x F14): Imported loopback subscription node routes live echo traffic and records conserved TidewayTrafficStatsStore totals")
    func importedSubscriptionLiveLoopbackTrafficAttribution() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-06")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let relay = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "relay-in", "listen": "127.0.0.1", "listen_port": relayPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort
        )
        defer { relay.stop() }

        let rawSub = """
        socks://127.0.0.1:\(relayPort)#JP%20Relay%2001
        socks://127.0.0.1:\(relayPort)#US%20Relay%2002
        trojan://info@info.example.net:443#%E5%89%A9%E9%A4%98%E6%B5%81%E9%87%8F%EF%BC%9A50GB
        """
        let encodedSub = Data(rawSub.utf8).base64EncodedString()
        let httpServer = try LoopbackHTTPServer { req in
            if req.path == "/airport" {
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/plain",
                        "Subscription-Userinfo": "upload=100; download=200; total=10000; expire=1893456000"
                    ],
                    body: Data(encodedSub.utf8)
                )
            }
            return MockHTTPResponse(status: 404)
        }
        defer { httpServer.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }
        let (subData, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(httpServer.port)/airport")!)
        let parsed = try TidewaySubscriptionImporter.parse(
            data: subData,
            sourceName: "airport",
            excludeKeywords: "剩餘流量"
        )
        let keptCount = parsed.nodeCount
        let exclCount = parsed.excludedCount
        #expect(keptCount == 2)
        #expect(exclCount == 1)

        let importedNodes = try parsed.decodedNodeObjects()
        let jpRegex = try NSRegularExpression(pattern: "JP|日本")
        let jpTags = importedNodes.compactMap { $0["tag"] as? String }.filter { tag in
            let r = NSRange(tag.startIndex..<tag.endIndex, in: tag)
            return jpRegex.firstMatch(in: tag, range: r) != nil
        }
        #expect(jpTags == ["JP Relay 01"])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let mainCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [["type": "direct", "tag": "DIRECT"]] + importedNodes + [
                ["type": "selector", "tag": "JP-Group", "outbounds": jpTags, "default": jpTags[0]]
            ],
            finalOutbound: "JP-Group",
            findProcess: false
        )

        let sb = try SingBoxRunner.start(configObject: mainCfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let sockSession = try LoopbackProxyClient.openSOCKS5TCPSession(proxyPort: mixedPort, targetPort: echoTarget.port)
        defer { sockSession.close() }
        let payload = Data("ot3-06-subscription-live-echo-payload-2048".utf8)
        let echoed = try sockSession.echo(payload)
        #expect(echoed == payload)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_150_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        var captured = false
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if snap.connections.contains(where: { $0.upload > 0 && $0.download > 0 }) {
                try store.ingest(
                    sessionID: "ot3-06",
                    connections: snap.connections.map { $0.toTrafficSample() },
                    at: now,
                    flushImmediately: true
                )
                captured = true
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(captured)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let trafficSnap = reloaded.snapshot(window: .cumulative, at: now)
        let totalBytes = trafficSnap.totalBytes
        let conserved = trafficSnap.isConserved
        let policies = Set(trafficSnap.byPolicy.map(\.key))
        #expect(totalBytes > 0)
        #expect(conserved)
        #expect(policies.contains("JP Relay 01") || policies.contains("JP-Group"))
    }

    // MARK: - M3 Cross-Feature Pairwise Combinations

    @Test("OT3-07 (F9 x F8 x F11 x F12 x F14): Un-commented [Proxy] .conf + .list rule-set + Clash API /dns/query & /connections + quick-rule injection + TrafficStatsStore")
    func m3PairwiseConfDnsConnectionsQuickRuleAndStats() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-07")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let relay = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "dns": [
                    "servers": [[
                        "type": "hosts",
                        "tag": "local-hosts",
                        "predefined": ["m3-probe.example.test": ["127.0.0.1"]]
                    ]],
                    "final": "local-hosts"
                ],
                "inbounds": [["type": "socks", "tag": "relay-in", "listen": "127.0.0.1", "listen_port": relayPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort
        )
        defer { relay.stop() }

        // 1. Parse un-commented [Proxy] .conf on line 1
        let confText = """
        [Proxy]
        M3 Relay = socks5, 127.0.0.1, \(relayPort)
        """
        let subResult = try TidewaySubscriptionImporter.parse(data: Data(confText.utf8), sourceName: "m3-direct.conf")
        let subFormat = subResult.format
        let subCount = subResult.nodeCount
        #expect(subFormat == .tidewayConf)
        #expect(subCount == 1)
        let importedNodes = try subResult.decodedNodeObjects()

        // 2. Compile .list rule-set
        let listRS = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list"),
            sourceName: "sample-classical.list"
        )
        let rsFile = dir.appendingPathComponent("m3-classical.json")
        try listRS.outputBytes.write(to: rsFile)

        // 3. Start SingBoxRunner with Clash API + hosts DNS + rule_set
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let baseCfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": [
                        "m3-probe.example.test": ["127.0.0.1"]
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
            "outbounds": [["type": "direct", "tag": "DIRECT"]] + importedNodes,
            "route": [
                "default_domain_resolver": "local-hosts",
                "rule_set": [[
                    "tag": "m3-classical",
                    "type": "local",
                    "format": listRS.singBoxFormat,
                    "path": rsFile.path
                ]],
                "rules": [
                    ["action": "resolve"],
                    ["rule_set": ["m3-classical"], "action": "route", "outbound": "M3 Relay"]
                ],
                "final": "M3 Relay"
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        ]

        let sb = try SingBoxRunner.start(configObject: baseCfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        // 4. Query Clash API /dns/query
        let dnsJSON = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=m3-probe.example.test&type=A")
        let dnsAnswers = (dnsJSON["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(dnsAnswers.contains("127.0.0.1"))
        let resolvedIP = try #require(dnsAnswers.first)

        // 5. Drive loopback traffic and inspect Clash API /connections
        let sock = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "m3-probe.example.test",
            targetPort: echoTarget.port
        )
        defer { sock.close() }
        let payload = Data("ot3-07-pairwise-m3-loopback-echo-payload".utf8)
        let echoed = try sock.echo(payload)
        #expect(echoed == payload)

        var capturedItem: E2EClashConnectionsSnapshot.Item?
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if let hit = snap.connections.first(where: { $0.host == "m3-probe.example.test" && $0.upload > 0 && $0.download > 0 }) {
                capturedItem = hit
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let conn = try #require(capturedItem)
        let connHost = conn.host
        #expect(connHost == "m3-probe.example.test")

        // 6. Synthesize quick rules from observed connection + DNS answer and validate via sing-box check & CoreWorkerClient
        var updatedCfg = baseCfg
        var updatedRoute = updatedCfg["route"] as? [String: Any] ?? [:]
        var updatedRules = updatedRoute["rules"] as? [[String: Any]] ?? []
        updatedRules.insert(["domain_suffix": ["example.test"], "action": "route", "outbound": "M3 Relay"], at: 0)
        updatedRules.insert(["ip_cidr": ["\(resolvedIP)/32"], "action": "route", "outbound": "M3 Relay"], at: 1)
        updatedRoute["rules"] = updatedRules
        updatedCfg["route"] = updatedRoute

        let chkRes = try SingBoxRunner.check(configObject: updatedCfg, in: dir)
        #expect(chkRes.exitCode == 0, "sing-box check failed after quick-rule injection: \(chkRes.stderrText)")

        let updatedData = try JSONSerialization.data(withJSONObject: updatedCfg, options: [.sortedKeys])
        let wkRes = try CoreWorkerClient.check(configData: updatedData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wkRes.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wkRes.exitCode == 0 && wkOK == true)

        // 7. Persist into TidewayTrafficStatsStore and verify conservation
        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_160_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot3-07", connections: [conn.toTrafficSample()], at: now, flushImmediately: true)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let statsSnap = reloaded.snapshot(window: .cumulative, at: now)
        let totalBytes = statsSnap.totalBytes
        let conserved = statsSnap.isConserved
        let policies = Set(statsSnap.byPolicy.map(\.key))
        #expect(totalBytes > 0)
        #expect(conserved)
        #expect(policies.contains("M3 Relay"))
    }

    @Test("OT3-08 (F5 x F6 x F14): JSONC CST Hysteria2 port-hopping edit preserves comments/unknown keys and passes sing-box & CoreWorker check")
    func jsoncHy2PortHoppingAndWorkerCheck() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-08")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureString("jsonc/commented-with-unknown-fields.jsonc")
        var doc = try JSONCDocument(raw)
        doc = try doc.replacing(at: ["outbounds", "2", "hop_interval"], with: "\"60s\"")
        doc = try doc.replacing(at: ["outbounds", "2", "server_ports", "0"], with: "\"21000:21099\"")

        let updatedText = String(decoding: doc.source, as: UTF8.self)
        #expect(updatedText.contains("/* Hysteria 2 with port hopping and custom note */"))
        #expect(updatedText.contains("\"x-tideway-node-note\": \"Seoul gaming node\""))

        let stripped = try doc.jsonData()
        var obj = try #require(try JSONSerialization.jsonObject(with: stripped) as? [String: Any])
        obj.removeValue(forKey: "x-tideway-note")
        let outbounds = (obj["outbounds"] as? [[String: Any]] ?? []).map { item -> [String: Any] in
            var copy = item
            copy.removeValue(forKey: "x-tideway-node-note")
            return copy
        }
        obj["outbounds"] = outbounds
        let cleanData = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])

        #expect(try SingBoxRunner.check(configData: cleanData, in: dir).exitCode == 0)
        let wk = try CoreWorkerClient.check(configData: cleanData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wk.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wk.exitCode == 0 && wkOK == true)
    }

    @Test("OT3-09 (F5 x F6 x F11): JSONC Fake-IP & hosts DNS exclusion edit -> live Clash API /dns/query verification")
    func jsoncFakeIPExclusionAndClashDNSQuery() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-09")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureString("jsonc/pure-tun-gaming-profile.jsonc")
        var doc = try JSONCDocument(raw)
        doc = try doc.replacing(at: ["dns", "rules", "0", "domain_suffix", "2"], with: "\"epicgames.com\"")
        let updatedText = String(decoding: doc.source, as: UTF8.self)
        #expect(updatedText.contains("// Pure-TUN gaming profile"))

        let stripped = try doc.jsonData()
        #expect(try SingBoxRunner.check(configData: stripped, in: dir).exitCode == 0)

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let dnsCfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [
                    ["type": "hosts", "tag": "dns-local", "predefined": ["epicgames.com": ["203.0.113.77"]]],
                    ["type": "fakeip", "tag": "dns-fakeip", "inet4_range": "198.18.0.0/15"]
                ],
                "rules": [
                    ["domain_suffix": ["epicgames.com"], "server": "dns-local"],
                    ["query_type": ["A"], "server": "dns-fakeip"]
                ],
                "final": "dns-local"
            ],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort, "set_system_proxy": false]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["default_domain_resolver": "dns-local", "final": "DIRECT"],
            "experimental": ["clash_api": ["external_controller": "127.0.0.1:\(clashPort)", "default_mode": "Rule"]]
        ]
        let sb = try SingBoxRunner.start(configObject: dnsCfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let excludedRes = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=epicgames.com&type=A")
        let excludedAns = (excludedRes["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(excludedAns.contains("203.0.113.77"))

        let fakeRes = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=proxied.example.net&type=A")
        let fakeAns = (fakeRes["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(fakeAns.contains(where: { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") }))
    }

    @Test("OT3-10 (F5 x F6 x F14): JSONC Multiplex + UDP-over-TCP + detour edit passes sing-box check & loopback echo")
    func jsoncMultiplexUoTDetourAndLoopback() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-10")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureString("jsonc/commented-with-unknown-fields.jsonc")
        let doc = try JSONCDocument(raw).replacing(at: ["outbounds", "3", "multiplex", "max_connections"], with: "8")
        let stripped = try doc.jsonData()
        var obj = try #require(try JSONSerialization.jsonObject(with: stripped) as? [String: Any])
        obj.removeValue(forKey: "x-tideway-note")
        let cleanOutbounds = (obj["outbounds"] as? [[String: Any]] ?? []).map { item -> [String: Any] in
            var copy = item
            copy.removeValue(forKey: "x-tideway-node-note")
            return copy
        }
        obj["outbounds"] = cleanOutbounds

        let vless = try #require(cleanOutbounds.first(where: { $0["tag"] as? String == "vless-mux" }))
        #expect(vless["detour"] as? String == "ss-uot")
        #expect((vless["multiplex"] as? [String: Any])?["max_connections"] as? Int == 8)

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }
        let mixedPort = try CoreNetworkHelpers.availablePort()
        obj["inbounds"] = [[
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false
        ]]
        obj["dns"] = [
            "servers": [["type": "local", "tag": "dns-local"]],
            "final": "dns-local"
        ]
        obj["route"] = [
            "default_domain_resolver": "dns-local",
            "final": "direct"
        ]
        #expect(try SingBoxRunner.check(configObject: obj, in: dir).exitCode == 0)

        let sb = try SingBoxRunner.start(configObject: obj, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        let payload = Data("ot3-10-mux-uot-detour-loopback".utf8)
        let echoed = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: mixedPort, targetPort: echoTarget.port, payload: payload)
        #expect(echoed == payload)
    }

    @Test("OT3-11 (F5 x F6 x F8): JSONC logical AND rule + compiled .list rule-set preserves comments & validates via CoreWorkerClient")
    func jsoncLogicalRuleAndCompiledRuleSet() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-11")
        defer { try? FileManager.default.removeItem(at: dir) }

        let compiled = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list"),
            sourceName: "sample-classical.list"
        )
        let rsFile = dir.appendingPathComponent("ot3-11.json")
        try compiled.outputBytes.write(to: rsFile)

        let raw = try E2EEnvironment.overhaulFixtureString("jsonc/pure-tun-gaming-profile.jsonc")
        let edited = try JSONCDocument(raw).replacing(at: ["route", "rules", "2", "outbound"], with: "\"Proxy\"")
        let text = String(decoding: edited.source, as: UTF8.self)
        #expect(text.contains("// Pure-TUN gaming profile compatible with sing-box 1.14.2 check"))

        var obj = try #require(try JSONSerialization.jsonObject(with: try edited.jsonData()) as? [String: Any])
        var route = obj["route"] as? [String: Any] ?? [:]
        var rules = route["rules"] as? [[String: Any]] ?? []
        rules.append(["rule_set": ["game-classical"], "action": "route", "outbound": "hy2-gaming"])
        route["rules"] = rules
        route["rule_set"] = [["tag": "game-classical", "type": "local", "format": "source", "path": rsFile.path]]
        obj["route"] = route

        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        #expect(try SingBoxRunner.check(configData: data, in: dir).exitCode == 0)
        let wk = try CoreWorkerClient.check(configData: data, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wk.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wk.exitCode == 0 && wkOK == true)
    }

    @Test("OT3-12 (F9 x F10 x F14): Multi-URI all 10 schemes + exclusion keywords + regex dynamic group passes sing-box & CoreWorker check")
    func multiURIExclusionRegexAndCoreCheck() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-12")
        defer { try? FileManager.default.removeItem(at: dir) }

        let subData = try E2EEnvironment.overhaulFixtureData("subscriptions/multi-uri.txt")
        let parsed = try TidewaySubscriptionImporter.parse(
            data: subData,
            sourceName: "multi-uri.txt",
            excludeKeywords: "剩余, 重置, 官网"
        )
        #expect(parsed.nodeCount == 10)
        #expect(parsed.excludedCount == 3)

        let nodes = try parsed.decodedNodeObjects()
        let tags = nodes.compactMap { $0["tag"] as? String }
        let hkRegex = try NSRegularExpression(pattern: "(HK|JP)")
        let hkJpTags = tags.filter { t in
            hkRegex.firstMatch(in: t, range: NSRange(t.startIndex..<t.endIndex, in: t)) != nil
        }
        #expect(hkJpTags.count >= 2)

        var outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT"]]
        var endpoints: [[String: Any]] = []
        for n in nodes {
            if (n["type"] as? String) == "wireguard" { endpoints.append(n) }
            else { outbounds.append(n) }
        }
        outbounds.append(["type": "selector", "tag": "HK-JP", "outbounds": hkJpTags, "default": hkJpTags[0]])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        var cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, outbounds: outbounds, finalOutbound: "HK-JP", findProcess: false)
        cfg["endpoints"] = endpoints
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])
        #expect(try SingBoxRunner.check(configData: cfgData, in: dir).exitCode == 0)
        let wk = try CoreWorkerClient.check(configData: cfgData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wk.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wk.exitCode == 0 && wkOK == true)
    }

    @Test("OT3-13 (F9 x F10 x F11): Base64 subscription + Userinfo metadata + Clash API /proxies & /dns/query")
    func base64UserinfoAndClashProxiesDNS() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-13")
        defer { try? FileManager.default.removeItem(at: dir) }

        let b64Data = try E2EEnvironment.overhaulFixtureData("subscriptions/base64-uris.txt")
        let parsed = try TidewaySubscriptionImporter.parse(data: b64Data, sourceName: "sub.txt", excludeKeywords: "剩余, 重置, 官网")
        let userinfo = try #require(TidewaySubscriptionImporter.parseUserinfoHeader("upload=1048576; download=2097152; total=10485760; expire=1893456000"))
        #expect(userinfo.usedBytes == 3_145_728)
        #expect(parsed.nodeCount == 10)

        let nodes = try parsed.decodedNodeObjects().filter { ($0["type"] as? String) != "wireguard" }
        let tags = nodes.compactMap { $0["tag"] as? String }
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        var cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [["type": "direct", "tag": "DIRECT"]] + nodes + [["type": "selector", "tag": "AutoPool", "outbounds": tags, "default": tags[0]]],
            finalOutbound: "AutoPool",
            findProcess: false
        )
        cfg["dns"] = [
            "servers": [["type": "hosts", "tag": "local-hosts", "predefined": ["subcheck.example.test": ["203.0.113.88"]]]],
            "final": "local-hosts"
        ]
        var route = cfg["route"] as? [String: Any] ?? [:]
        route["default_domain_resolver"] = "local-hosts"
        cfg["route"] = route

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let proxiesJSON = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/proxies")
        let proxiesMap = proxiesJSON["proxies"] as? [String: Any] ?? [:]
        #expect(proxiesMap["AutoPool"] != nil)

        let dnsJSON = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=subcheck.example.test&type=A")
        let ans = (dnsJSON["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(ans.contains("203.0.113.88"))
    }

    @Test("OT3-14 (F8 x F9 x F10): Clash YAML proxies + Clash YAML rule-set compiled to .srs + TrafficStatsStore conservation")
    func clashYAMLProxiesRuleSetSRSAndTrafficStats() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-14")
        defer { try? FileManager.default.removeItem(at: dir) }

        let sub = try TidewaySubscriptionImporter.parse(
            data: try E2EEnvironment.overhaulFixtureData("subscriptions/clash-mihomo-proxies.yaml"),
            sourceName: "clash.yaml"
        )
        #expect(sub.format == .clashYAML)
        #expect(sub.nodeCount == 7)

        let rsCompiled = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml"),
            sourceName: "rs.yaml"
        )
        let rsJSON = dir.appendingPathComponent("rs.json")
        let rsSRS = dir.appendingPathComponent("rs.srs")
        try rsCompiled.outputBytes.write(to: rsJSON)
        let srsProc = try ProcessRunner.run(executable: E2EEnvironment.singBoxBinary.path, arguments: ["rule-set", "compile", rsJSON.path, "-o", rsSRS.path], cwd: dir, timeout: 10.0)
        #expect(srsProc.exitCode == 0)

        let nodes = try sub.decodedNodeObjects()
        var outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT"]]
        var endpoints: [[String: Any]] = []
        for n in nodes {
            if (n["type"] as? String) == "wireguard" { endpoints.append(n) }
            else { outbounds.append(n) }
        }
        let mixedPort = try CoreNetworkHelpers.availablePort()
        var cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: outbounds,
            rules: [["rule_set": ["clash-yaml-srs"], "action": "route", "outbound": "DIRECT"]],
            finalOutbound: "DIRECT",
            findProcess: false
        )
        cfg["endpoints"] = endpoints
        var route = cfg["route"] as? [String: Any] ?? [:]
        route["rule_set"] = [["tag": "clash-yaml-srs", "type": "local", "format": "binary", "path": rsSRS.path]]
        cfg["route"] = route
        #expect(try SingBoxRunner.check(configObject: cfg, in: dir).exitCode == 0)

        let now = Date(timeIntervalSince1970: 1_764_170_000)
        let store = try TidewayTrafficStatsStore(dataRoot: dir.appendingPathComponent("stats", isDirectory: true), flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot3-14", connections: [
            TidewayTrafficConnectionSample(id: "c1", uploadBytes: 1200, downloadBytes: 4800, domain: "api.steampowered.com", rule: "rule_set=clash-yaml-srs", outbound: "DIRECT", chain: ["DIRECT"], network: "tcp")
        ], at: now, flushImmediately: true)
        let snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.totalBytes == 6000)
        #expect(snap.isConserved)
    }

    @Test("OT3-15 (F8 x F9 x F14): Un-commented [Proxy] .conf + .txt plain domain rule-set runs through CoreWorkerClient start -> stop -> shutdown")
    func uncommentedConfAndTxtRuleSetCoreWorkerLifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-15")
        defer { try? FileManager.default.removeItem(at: dir) }

        let txtRS = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-domain-list.txt"),
            sourceName: "sample-domain-list.txt"
        )
        let rsPath = dir.appendingPathComponent("txt-rs.json")
        try txtRS.outputBytes.write(to: rsPath)

        let conf = """
        [Proxy]
        DirectSocks = socks5, 127.0.0.1, 18888
        """
        let sub = try TidewaySubscriptionImporter.parse(data: Data(conf.utf8), sourceName: "direct.conf")
        let nodes = try sub.decodedNodeObjects()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        var cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: [["type": "direct", "tag": "DIRECT"]] + nodes,
            rules: [["rule_set": ["txt-domains"], "action": "route", "outbound": "DirectSocks"]],
            finalOutbound: "DIRECT",
            findProcess: false
        )
        var route = cfg["route"] as? [String: Any] ?? [:]
        route["rule_set"] = [["tag": "txt-domains", "type": "local", "format": "source", "path": rsPath.path]]
        cfg["route"] = route
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-16 (F11 x F12 x F14): Rule Explain /dns/query -> IP-CIDR quick-rule synthesis -> CoreWorkerClient reload")
    func ruleExplainDNSQueryToIPCIDRQuickRuleReload() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-16")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg1: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [["type": "hosts", "tag": "local-hosts", "predefined": ["cidr-explain.example.test": ["198.51.100.77"]]]],
                "final": "local-hosts"
            ],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": mixedPort, "set_system_proxy": false]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"],
            "experimental": ["clash_api": ["external_controller": "127.0.0.1:\(clashPort)", "default_mode": "Rule"]]
        ]
        let sb = try SingBoxRunner.start(configObject: cfg1, in: dir, readyPort: mixedPort)
        try SingBoxRunner.waitForLoopback(port: clashPort)
        let dnsJSON = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=cidr-explain.example.test&type=A")
        sb.stop()

        let resolvedIP = try #require((dnsJSON["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }.first)
        #expect(resolvedIP == "198.51.100.77")

        let cidrRule = try CoreNetworkHelpers.ruleMatch(type: "IP-CIDR", value: "\(resolvedIP)/32")
        var cfg2 = cfg1
        cfg2["route"] = [
            "default_domain_resolver": "local-hosts",
            "rules": [cidrRule.merging(["action": "route", "outbound": "DIRECT"]) { a, _ in a }],
            "final": "DIRECT"
        ]
        cfg2.removeValue(forKey: "experimental")
        let d1 = try JSONSerialization.data(withJSONObject: cfg1.filter { $0.key != "experimental" }, options: [.sortedKeys])
        let d2 = try JSONSerialization.data(withJSONObject: cfg2, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "start", configuration: d1, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "reload", configuration: d2, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-17 (F11 x F12 x F6): PROCESS-NAME quick rule + find_process + live Clash /connections process inspection")
    func processNameQuickRuleAndLiveProcessInspection() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-17")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let selfProcessName = Bundle.main.executableURL?.lastPathComponent ?? ProcessInfo.processInfo.processName
        let procRule = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: selfProcessName)
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [
                ["type": "direct", "tag": "direct-proc"],
                ["type": "block", "tag": "block-fallback"]
            ],
            rules: [procRule.merging(["action": "route", "outbound": "direct-proc"]) { a, _ in a }],
            finalOutbound: "block-fallback",
            findProcess: true
        )
        #expect(try SingBoxRunner.check(configObject: cfg, in: dir).exitCode == 0)

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let session = try LoopbackProxyClient.openSOCKS5TCPSession(proxyPort: mixedPort, targetPort: echoTarget.port)
        defer { session.close() }
        let payload = Data("ot3-17-process-name-check".utf8)
        #expect(try session.echo(payload) == payload)

        let snap = try await SingBoxRunner.clashConnections(port: clashPort)
        #expect(!snap.connections.isEmpty)
        #expect(snap.connections.contains {
            $0.chains.contains("direct-proc")
                && !$0.chains.contains("block-fallback")
                && !$0.rule.isEmpty
                && $0.rule.lowercased() != "final"
        })
    }

    @Test("OT3-18 (F12 x F5 x F14): DOMAIN quick rule injected via JSONCDocument CST preserves comments & reloads via CoreWorkerClient")
    func quickRuleInjectedViaJSONCCSTAndReloaded() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-18")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let jsoncTemplate = """
        // Quick-rule JSONC profile
        {
          "log": { "level": "warn", "timestamp": true },
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": \(mixedPort), "set_system_proxy": false }],
          "outbounds": [{ "type": "direct", "tag": "DIRECT" }],
          "route": {
            "rules": [
              { "domain": ["initial.example.test"], "action": "route", "outbound": "DIRECT" }
            ],
            "final": "DIRECT"
          }
        }
        """
        let doc1 = try JSONCDocument(jsoncTemplate)
        let doc2 = try doc1.replacing(at: ["route", "rules", "0", "domain", "0"], with: "\"quickadded.example.test\"")
        let text2 = String(decoding: doc2.source, as: UTF8.self)
        #expect(text2.hasPrefix("// Quick-rule JSONC profile"))
        #expect(text2.contains("quickadded.example.test"))

        let d1 = try doc1.jsonData()
        let d2 = try doc2.jsonData()
        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "start", configuration: d1, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "reload", configuration: d2, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-19 (F12 x F6 x F14): PROCESS-PATH quick rule + logical AND rule passes sing-box check & CoreWorkerClient check")
    func processPathQuickRuleAndLogicalRuleCheck() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-19")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pathRule = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH", value: "/Applications/Steam.app/Contents/MacOS/steam_osx")
        let logicalRule: [String: Any] = [
            "type": "logical",
            "mode": "and",
            "rules": [
                ["network": "udp"],
                ["port_range": ["27000:27100"]]
            ],
            "action": "route",
            "outbound": "DIRECT"
        ]
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            rules: [pathRule.merging(["action": "route", "outbound": "DIRECT"]) { a, _ in a }, logicalRule],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])
        #expect(try SingBoxRunner.check(configData: cfgData, in: dir).exitCode == 0)
        let wk = try CoreWorkerClient.check(configData: cfgData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wk.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wk.exitCode == 0 && wkOK == true)
    }

    @Test("OT3-20 (F13 x F14 x F11): Network awareness IPv4/IPv6 CIDR matching + http/socks terminal proxy + Clash API /version")
    func networkAwarenessCIDRAndTerminalProxyWithClashAPI() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-20")
        defer { try? FileManager.default.removeItem(at: dir) }

        let v4 = try IPNetwork("192.168.100.0/24")
        let v6 = try IPNetwork("fd00:42::/48")
        #expect(v4.contains("192.168.100.15"))
        #expect(!v4.contains("172.16.0.1"))
        #expect(v6.contains("fd00:42::99"))

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }
        let httpPort = try CoreNetworkHelpers.availablePort()
        let socksPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [
                ["type": "http", "tag": "http-in", "listen": "127.0.0.1", "listen_port": httpPort],
                ["type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": socksPort]
            ],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["final": "DIRECT"],
            "experimental": ["clash_api": ["external_controller": "127.0.0.1:\(clashPort)", "default_mode": "Rule"]]
        ]
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: httpPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: socksPort)
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let payload = Data("ot3-20-terminal-proxy".utf8)
        #expect(try LoopbackProxyClient.httpConnectAndEcho(proxyPort: httpPort, targetPort: echoTarget.port, payload: payload) == payload)
        #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: socksPort, targetPort: echoTarget.port, payload: payload) == payload)

        let ver = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/version")
        #expect((ver["version"] as? String)?.isEmpty == false)
    }

    @Test("OT3-21 (F4 x F14): Slim Go core Vendor/product-core.json + single canonical schema + CoreWorkerClient lifecycle")
    func slimCorePinSingleSchemaAndWorkerLifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-21")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(try CatalogSchemaReader.verifySingleSchemaOnlyLayout().isEmpty)
        let pin = try CatalogSchemaReader.loadProductCorePin()
        #expect(pin.coreSHA256 == sha256(try Data(contentsOf: E2EEnvironment.singBoxBinary)))
        #expect(pin.workerSHA256 == sha256(try Data(contentsOf: E2EEnvironment.nativeCoreWorkerBinary)))

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfgData = try JSONSerialization.data(
            withJSONObject: E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: false),
            options: [.sortedKeys]
        )
        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT3-22 (F9 x F14 x PrivateFileVault): PrivateFileVault 0o600 + TidewayImport .conf + .txt rule-set + live SingBoxRunner echo")
    func privateVaultTidewayImportRuleSetAndLiveEcho() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-22")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let relay = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [[
                    "type": "socks",
                    "tag": "relay-in",
                    "listen": "127.0.0.1",
                    "listen_port": relayPort,
                    "users": [["username": "u1", "password": "vault-secret-value"]]
                ]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort
        )
        defer { relay.stop() }

        let vaultFile = dir.appendingPathComponent("vault-0600.json")
        let vault = PrivateFileVault(file: vaultFile)
        let confText = """
        [General]
        loglevel = warn

        [Proxy]
        VaultRelay = socks5, 127.0.0.1, \(relayPort), username=u1, password=vault-secret-value

        [Rule]
        FINAL,VaultRelay
        """
        let doc = try TidewayDocument(confText, source: "ot3-22.conf")
        let imported = try TidewayImport.convert(doc, vault: vault)
        #expect(imported.report.canApply)

        let attrs = try FileManager.default.attributesOfItem(atPath: vaultFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let txtRS = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-domain-list.txt"),
            sourceName: "sample-domain-list.txt"
        )
        let rsURL = dir.appendingPathComponent("ot3-22-rs.json")
        try txtRS.outputBytes.write(to: rsURL)

        var cfgObj = try imported.jsonObject()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        cfgObj["inbounds"] = [[
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false
        ]]
        var route = cfgObj["route"] as? [String: Any] ?? [:]
        route["rule_set"] = [["tag": "txt-rs", "type": "local", "format": "source", "path": rsURL.path]]
        route["rules"] = [["rule_set": ["txt-rs"], "action": "route", "outbound": "VaultRelay"]]
        route["final"] = "VaultRelay"
        cfgObj["route"] = route

        let sb = try SingBoxRunner.start(configObject: cfgObj, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        let payload = Data("ot3-22-vault-import-echo".utf8)
        #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: mixedPort, targetPort: echoTarget.port, payload: payload) == payload)
    }

    @Test("OT3-23 (F4 x F16 x TrafficStats): Stock store upgrade with deprecated catalog removed + single schema check + live TrafficStatsStore conservation")
    func stockStoreNoCatalogAndTrafficStatsConservation() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot3-23")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cloned = dir.appendingPathComponent("TidewayNativeEditor", isDirectory: true)
        try FileManager.default.copyItem(at: E2EEnvironment.overhaulFixtureURL("stock_upgrade/synthetic_store"), to: cloned)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cloned.path)
        for deprecated in ["native-catalog.json.zlib", "ui-form-selections-v1.json"] {
            try? FileManager.default.removeItem(at: cloned.appendingPathComponent(deprecated))
        }

        #expect(try CatalogSchemaReader.verifySingleSchemaOnlyLayout().isEmpty)

        let now = Date(timeIntervalSince1970: 1_764_175_000)
        let store = try TidewayTrafficStatsStore(dataRoot: cloned, flushDebounceInterval: 0, now: now)
        let base = store.snapshot(window: .cumulative, at: now)
        #expect(base.connectionCount == 42)
        #expect(base.isConserved)

        try store.ingest(sessionID: "ot3-23", connections: [
            TidewayTrafficConnectionSample(id: "ot3-23-c1", uploadBytes: 256, downloadBytes: 512, domain: "check.example.test", rule: "FINAL", outbound: "DIRECT", chain: ["DIRECT"], network: "tcp")
        ], at: now, flushImmediately: true)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: cloned, flushDebounceInterval: 0, now: now)
        let after = reloaded.snapshot(window: .cumulative, at: now)
        #expect(after.connectionCount == 43)
        #expect(after.totalUploadBytes == base.totalUploadBytes + 256)
        #expect(after.totalDownloadBytes == base.totalDownloadBytes + 512)
        #expect(after.isConserved)
    }
}
