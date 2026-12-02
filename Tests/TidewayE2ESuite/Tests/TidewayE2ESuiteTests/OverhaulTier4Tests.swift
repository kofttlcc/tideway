import Foundation
import Testing
import TidewayCore
import E2EHarness

@Suite("Overhaul Tier 4 — M1–M3 Real-World Application Scenarios", .serialized)
struct OverhaulTier4Tests {

    @Test("OT4-01: Pure-TUN gaming profile + compiled game rule-sets + CoreWorkerClient lifecycle + TrafficStatsStore persistence")
    func pureTunGamingProfileEndToEndScenario() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Compile both .list and Clash YAML gaming rule-sets
        let listConverted = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list"),
            sourceName: "gaming-classical.list"
        )
        let yamlConverted = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml"),
            sourceName: "gaming-clash.yaml"
        )

        let listRS = dir.appendingPathComponent("gaming-classical.json")
        let yamlRS = dir.appendingPathComponent("gaming-clash.json")
        try listConverted.outputBytes.write(to: listRS)
        try yamlConverted.outputBytes.write(to: yamlRS)

        // 2. Load pure-tun-gaming-profile.jsonc and attach compiled rule-sets + loopback-safe mixed port
        let gamingRaw = try E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")
        let gamingStripped = try JSONCDocument(gamingRaw).jsonData()
        var gamingObj = try #require(try JSONSerialization.jsonObject(with: gamingStripped) as? [String: Any])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        var inbounds = gamingObj["inbounds"] as? [[String: Any]] ?? []
        if let mixedIdx = inbounds.firstIndex(where: { $0["type"] as? String == "mixed" }) {
            inbounds[mixedIdx]["listen_port"] = mixedPort
        }
        gamingObj["inbounds"] = inbounds

        var route = gamingObj["route"] as? [String: Any] ?? [:]
        var rules = route["rules"] as? [[String: Any]] ?? []
        rules.append(["rule_set": ["gaming-classical", "gaming-clash"], "action": "route", "outbound": "hy2-gaming"])
        route["rules"] = rules
        route["rule_set"] = [
            ["tag": "gaming-classical", "type": "local", "format": "source", "path": listRS.path],
            ["tag": "gaming-clash", "type": "local", "format": "source", "path": yamlRS.path]
        ]
        gamingObj["route"] = route

        // Check full pure-TUN + rule-sets config via sing-box check & CoreWorkerClient check
        let fullCheck = try SingBoxRunner.check(configObject: gamingObj, in: dir)
        #expect(fullCheck.exitCode == 0, "pure-TUN gaming check failed: \(fullCheck.stderrText)")

        let fullData = try JSONSerialization.data(withJSONObject: gamingObj, options: [.sortedKeys])
        let workerCheck = try CoreWorkerClient.check(configData: fullData, in: dir)
        #expect(workerCheck.exitCode == 0)

        // 3. Start non-privileged loopback worker instance (without utun root requirement) to verify worker lifecycle
        var loopbackObj = gamingObj
        loopbackObj["inbounds"] = inbounds.filter { ($0["type"] as? String) != "tun" }
        let loopbackData = try JSONSerialization.data(withJSONObject: loopbackObj, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "check", configuration: loopbackData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "start", configuration: loopbackData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "status")).ok)

        // 4. Persist gaming traffic sample and verify reload conservation
        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_135_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot4-01", connections: [
            TidewayTrafficConnectionSample(
                id: "gaming-udp-1",
                uploadBytes: 65_536,
                downloadBytes: 262_144,
                processPath: "/Applications/Steam.app/Contents/MacOS/steam_osx",
                domain: "login.steampowered.com",
                rule: "rule_set=gaming-classical",
                outbound: "hy2-gaming",
                chain: ["hy2-gaming", "Proxy"],
                network: "udp",
                inboundType: "tun"
            )
        ], at: now)
        try store.flush(at: now)

        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 65_536)
        #expect(snap.totalDownloadBytes == 262_144)
        #expect(snap.isConserved)
    }

    @Test("OT4-02: Remote rule-set resilience pipeline (404 HTML blocked without corrupting prior valid state -> .list & Clash YAML compiled & live)")
    func remoteRuleSetResiliencePipeline() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let htmlData = try E2EEnvironment.overhaulFixtureData("rulesets/malformed-html-error.html")
        let listData = try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list")
        let yamlData = try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml")

        let server = try LoopbackHTTPServer { req in
            switch req.path {
            case "/ruleset-bad.list":
                return MockHTTPResponse(status: 404, headers: ["Content-Type": "text/html"], body: htmlData)
            case "/ruleset-good.list":
                return MockHTTPResponse(status: 200, headers: ["Content-Type": "text/plain"], body: listData)
            case "/ruleset-good.yaml":
                return MockHTTPResponse(status: 200, headers: ["Content-Type": "text/yaml"], body: yamlData)
            default:
                return MockHTTPResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("not found".utf8))
            }
        }
        defer { server.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }

        // Step 1: Seed valid rule-set on disk
        let listPath = dir.appendingPathComponent("active-list.json")
        let (goodListBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/ruleset-good.list")!)
        let listCompiled = try TidewayRuleSetConverter.sniffAndCompile(data: goodListBytes, sourceName: "ruleset-good.list")
        try listCompiled.outputBytes.write(to: listPath)
        let originalSha = sha256(listCompiled.outputBytes)

        // Step 2: Subsequent remote update returns 404 HTML -> preflight rejects and leaves active-list.json untouched
        let (badBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/ruleset-bad.list")!)
        #expect(throws: TidewayError.self) {
            let bad = try TidewayRuleSetConverter.sniffAndCompile(data: badBytes, sourceName: "ruleset-bad.list")
            try bad.outputBytes.write(to: listPath)
        }
        let preservedSha = sha256(try Data(contentsOf: listPath))
        #expect(preservedSha == originalSha)

        // Step 3: Fetch Clash YAML rule-set, compile to JSON + .srs, start live sing-box & verify Clash API
        let yamlPath = dir.appendingPathComponent("active-yaml.json")
        let (goodYAMLBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/ruleset-good.yaml")!)
        let yamlCompiled = try TidewayRuleSetConverter.sniffAndCompile(data: goodYAMLBytes, sourceName: "ruleset-good.yaml")
        try yamlCompiled.outputBytes.write(to: yamlPath)

        let srsOut = dir.appendingPathComponent("active-yaml.srs")
        let srsCompileRes = try ProcessRunner.run(
            executable: E2EEnvironment.singBoxBinary.path,
            arguments: ["rule-set", "compile", yamlPath.path, "-o", srsOut.path],
            cwd: dir,
            timeout: 10.0
        )
        #expect(srsCompileRes.exitCode == 0)

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayListPort = try CoreNetworkHelpers.availablePort()
        let relayList = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "list-relay-in", "listen": "127.0.0.1", "listen_port": relayListPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayListPort
        )
        defer { relayList.stop() }

        let relayYamlPort = try CoreNetworkHelpers.availablePort()
        let relayYaml = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "yaml-relay-in", "listen": "127.0.0.1", "listen_port": relayYamlPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayYamlPort
        )
        defer { relayYaml.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": [
                        "store.epicgames.com": ["127.0.0.1"],
                        "auth.xboxlive.com": ["127.0.0.1"]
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
                E2EConfigFactory.makeSocksOutbound(tag: "OUTBOUND_LIST", port: relayListPort),
                E2EConfigFactory.makeSocksOutbound(tag: "OUTBOUND_YAML", port: relayYamlPort)
            ],
            "route": [
                "default_domain_resolver": "local-hosts",
                "rule_set": [
                    ["tag": "active-list", "type": "local", "format": "source", "path": listPath.path],
                    ["tag": "active-yaml", "type": "local", "format": "binary", "path": srsOut.path]
                ],
                "rules": [
                    ["action": "resolve"],
                    ["rule_set": ["active-list"], "action": "route", "outbound": "OUTBOUND_LIST"],
                    ["rule_set": ["active-yaml"], "action": "route", "outbound": "OUTBOUND_YAML"]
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

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let versionJSON = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/version")
        #expect((versionJSON["version"] as? String)?.isEmpty == false)

        // Drive live loopback SOCKS5 traffic matching BOTH compiled rule-sets (active-list & active-yaml.srs)
        let listSession = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "store.epicgames.com",
            targetPort: echoTarget.port
        )
        defer { listSession.close() }
        let listPayload = Data("ot4-02-active-list-live-echo-payload".utf8)
        #expect(try listSession.echo(listPayload) == listPayload)

        let yamlSession = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "auth.xboxlive.com",
            targetPort: echoTarget.port
        )
        defer { yamlSession.close() }
        let yamlPayload = Data("ot4-02-active-yaml-srs-live-echo-payload".utf8)
        #expect(try yamlSession.echo(yamlPayload) == yamlPayload)

        var listConn: E2EClashConnectionsSnapshot.Item?
        var yamlConn: E2EClashConnectionsSnapshot.Item?
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if listConn == nil {
                listConn = snap.connections.first(where: {
                    $0.host == "store.epicgames.com" && $0.upload > 0 && $0.download > 0
                })
            }
            if yamlConn == nil {
                yamlConn = snap.connections.first(where: {
                    $0.host == "auth.xboxlive.com" && $0.upload > 0 && $0.download > 0
                })
            }
            if listConn != nil && yamlConn != nil { break }
            try await Task.sleep(for: .milliseconds(30))
        }

        let obsList = try #require(listConn, "Expected Clash API connection matching active-list")
        let obsYaml = try #require(yamlConn, "Expected Clash API connection matching active-yaml.srs")
        #expect(obsList.rule.contains("active-list") && obsList.rule.lowercased() != "final")
        #expect(obsList.chains.contains("OUTBOUND_LIST"))
        #expect(obsList.upload >= UInt64(listPayload.count) && obsList.download >= UInt64(listPayload.count))
        #expect(obsYaml.rule.contains("active-yaml") && obsYaml.rule.lowercased() != "final")
        #expect(obsYaml.chains.contains("OUTBOUND_YAML"))
        #expect(obsYaml.upload >= UInt64(yamlPayload.count) && obsYaml.download >= UInt64(yamlPayload.count))
    }

    @Test("OT4-03: Isolated /tmp & st_dev-shifted stock-data upgrade compatibility (documents.json, 0400 current.json, preferences & TidewayTrafficStatsStore)")
    func isolatedTmpStockDataUpgradeCompatibility() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let envStockPath = ProcessInfo.processInfo.environment["TIDEWAY_E2E_STOCK_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usingExternalStock = (envStockPath?.isEmpty == false)
        let targetStore: URL

        if let envStockPath, !envStockPath.isEmpty {
            let realHostStore = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/TidewayNativeEditor")
                .standardizedFileURL.path
            let candidateURL = URL(fileURLWithPath: envStockPath, isDirectory: true).standardizedFileURL
            #expect(candidateURL.path != realHostStore, "Safety violation: TIDEWAY_E2E_STOCK_DIR must never point to real host TidewayNativeEditor")
            targetStore = candidateURL
        } else {
            let srcStore = E2EEnvironment.overhaulFixtureURL("stock_upgrade/synthetic_store")
            let clonedStore = dir.appendingPathComponent("TidewayNativeEditor", isDirectory: true)
            try FileManager.default.copyItem(at: srcStore, to: clonedStore)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: clonedStore.path)

            // Simulate M1 upgrade deleting deprecated catalog & old form selection state
            for fname in ["native-catalog.json.zlib", "ui-form-selections-v1.json"] {
                let url = clonedStore.appendingPathComponent(fname)
                if FileManager.default.fileExists(atPath: url.path) {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    try FileManager.default.removeItem(at: url)
                }
            }
            targetStore = clonedStore
        }

        // Assert deprecated files absence & single-schema layout
        #expect(!FileManager.default.fileExists(atPath: targetStore.appendingPathComponent("native-catalog.json.zlib").path))
        #expect(!FileManager.default.fileExists(atPath: targetStore.appendingPathComponent("ui-form-selections-v1.json").path))
        let layoutIssues = try CatalogSchemaReader.verifySingleSchemaOnlyLayout()
        #expect(layoutIssues.isEmpty, "Layout issues: \(layoutIssues)")

        // 1. Read documents.json -> resolve UUID(s) -> read 0400 documents/<UUID>/current.json -> validate JSON/commit/payload
        let docsURL = targetStore.appendingPathComponent("documents.json")
        let docsData = try Data(contentsOf: docsURL)
        let docsArr = try #require(try JSONSerialization.jsonObject(with: docsData) as? [[String: Any]])
        #expect(!docsArr.isEmpty)

        var validatedDocsCount = 0
        for entry in docsArr {
            let docID = try #require(entry["id"] as? String)
            #expect(UUID(uuidString: docID) != nil)
            let docDir = targetStore.appendingPathComponent("documents/\(docID)", isDirectory: true)
            let currentURL = docDir.appendingPathComponent("current.json")
            let currentData = try Data(contentsOf: currentURL)
            let currentObj = try #require(try JSONSerialization.jsonObject(with: currentData) as? [String: Any])
            let commitObj = try #require(currentObj["commit"] as? [String: Any])
            let revID = try #require(commitObj["revisionID"] as? String)
            #expect(UUID(uuidString: revID) != nil)
            #expect((commitObj["sourceDigest"] as? String)?.count == 64)
            #expect((commitObj["commitDigest"] as? String)?.count == 64 || (currentObj["commitDigest"] as? String)?.count == 64)

            // If a JSON/JSONC profile work file exists inside the store, validate via JSONCDocument + SingBoxRunner
            let workConfigURL = docDir.appendingPathComponent("work/source.json")
            if FileManager.default.fileExists(atPath: workConfigURL.path) {
                let rawCfg = try Data(contentsOf: workConfigURL)
                let stripped = try JSONCDocument(rawCfg).jsonData()
                #expect(try SingBoxRunner.check(configData: stripped, in: dir).exitCode == 0)
            }
            validatedDocsCount += 1
        }
        #expect(validatedDocsCount == docsArr.count)

        // 2. Read guardian-preferences.json & native-version-selection-v1.json
        let guardianData = try Data(contentsOf: targetStore.appendingPathComponent("guardian-preferences.json"))
        let guardianObj = try #require(try JSONSerialization.jsonObject(with: guardianData) as? [String: Any])
        #expect(guardianObj["watchdogEnabled"] as? Bool != nil)

        let versionSelURL = targetStore.appendingPathComponent("native-version-selection-v1.json")
        if FileManager.default.fileExists(atPath: versionSelURL.path) {
            let verData = try Data(contentsOf: versionSelURL)
            let verObj = try #require(try JSONSerialization.jsonObject(with: verData) as? [String: Any])
            #expect((verObj["selectedID"] as? String)?.isEmpty == false)
        }

        // 3. Open TidewayTrafficStatsStore directly on targetStore (across st_dev when TIDEWAY_E2E_STOCK_DIR is mounted)
        let now = Date(timeIntervalSince1970: 1_764_140_000)
        let store = try TidewayTrafficStatsStore(
            dataRoot: targetStore,
            fileName: TidewayTrafficStatsStore.defaultFileName,
            flushDebounceInterval: 0,
            now: now
        )
        let initialSnap = store.snapshot(window: .cumulative, at: now)
        let baseCount = initialSnap.connectionCount
        let baseUp = initialSnap.totalUploadBytes
        let baseDown = initialSnap.totalDownloadBytes
        #expect(baseCount > 0)
        #expect(initialSnap.isConserved)
        if !usingExternalStock {
            #expect(baseCount == 42)
            #expect(baseUp == 10_485_760)
            #expect(baseDown == 104_857_600)
        }

        // 4. Test writable ingest -> flush -> re-open SECOND TidewayTrafficStatsStore directly on targetStore (if writable) or /tmp clone
        let writableStoreDir: URL
        if Darwin.access(targetStore.path, W_OK) == 0 {
            writableStoreDir = targetStore
        } else {
            let writableClone = dir.appendingPathComponent("TidewayNativeEditor-writable", isDirectory: true)
            try FileManager.default.copyItem(at: targetStore, to: writableClone)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: writableClone.path)
            writableStoreDir = writableClone
        }

        let writableStore = try TidewayTrafficStatsStore(
            dataRoot: writableStoreDir,
            fileName: TidewayTrafficStatsStore.defaultFileName,
            flushDebounceInterval: 0,
            now: now
        )
        try writableStore.ingest(sessionID: "ot4-03", connections: [
            TidewayTrafficConnectionSample(
                id: "post-upgrade-conn-\(UUID().uuidString)",
                uploadBytes: 1024,
                downloadBytes: 2048,
                domain: "api.example.com",
                rule: "FINAL",
                outbound: "hy2-gaming",
                chain: ["hy2-gaming", "Proxy"],
                network: "tcp"
            )
        ], at: now)
        try writableStore.flush(at: now)

        let reopened = try TidewayTrafficStatsStore(
            dataRoot: writableStoreDir,
            fileName: TidewayTrafficStatsStore.defaultFileName,
            flushDebounceInterval: 0,
            now: now
        )
        let afterSnap = reopened.snapshot(window: .cumulative, at: now)
        #expect(afterSnap.connectionCount == baseCount + 1)
        #expect(afterSnap.totalUploadBytes == baseUp + 1024)
        #expect(afterSnap.totalDownloadBytes == baseDown + 2048)
        #expect(afterSnap.isConserved)
    }

    @Test("OT4-04: Full Tests/TidewayE2ESuite zero banned-brand scan & R5 environment non-interference")
    func fullE2ESuiteZeroBannedBrandAndR5NonInterference() throws {
        let before = try R5EnvironmentSnapshot.capture()

        let suiteDir = E2EEnvironment.packageRoot
        let allFiles = try FileManager.default.subpathsOfDirectory(atPath: suiteDir.path)
            .filter { $0.hasSuffix(".swift") }
        #expect(!allFiles.isEmpty)

        let bannedBrand = String(bytes: [0x73, 0x75, 0x72, 0x67, 0x65], encoding: .utf8)!
        for rel in allFiles {
            #expect(!rel.lowercased().contains(bannedBrand), "Banned brand in filename \(rel)")
            let content = try String(contentsOf: suiteDir.appendingPathComponent(rel), encoding: .utf8)
            #expect(!content.lowercased().contains(bannedBrand), "Banned brand in \(rel)")
        }

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    // MARK: - M2 Real-World Application Scenarios (Scenario 2 & Scenario 10)

    @Test("OT4-05 (Scenario 2): Multi-format airport subscription onboarding (Clash YAML + Base64 + Userinfo + Regex grouping + Loopback traffic conservation)")
    func multiFormatAirportSubscriptionOnboardingScenario() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-05")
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

        let clashYAML = try E2EEnvironment.overhaulFixtureData("subscriptions/clash-mihomo-proxies.yaml")
        let b64URIs = try E2EEnvironment.overhaulFixtureData("subscriptions/base64-uris.txt")
        let liveRelayYAML = """
        proxies:
          - name: "JP Live Game Relay"
            type: socks5
            server: 127.0.0.1
            port: \(relayPort)
          - name: "HK Backup Relay"
            type: socks5
            server: 127.0.0.1
            port: \(relayPort)
        """

        let server = try LoopbackHTTPServer { req in
            switch req.path {
            case "/airport/clash.yaml":
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/yaml",
                        "Subscription-Userinfo": "upload=1073741824; download=21474836480; total=107374182400; expire=1893456000"
                    ],
                    body: clashYAML
                )
            case "/airport/sub.txt":
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/plain",
                        "Subscription-Userinfo": "upload=2147483648; download=4294967296; total=53687091200; expire=1893456000"
                    ],
                    body: b64URIs
                )
            case "/airport/live.yaml":
                return MockHTTPResponse(
                    status: 200,
                    headers: [
                        "Content-Type": "text/yaml",
                        "Subscription-Userinfo": "upload=0; download=0; total=107374182400; expire=1893456000"
                    ],
                    body: Data(liveRelayYAML.utf8)
                )
            default:
                return MockHTTPResponse(status: 404)
            }
        }
        defer { server.stop() }

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }

        // 1. Fetch Clash YAML & Base64 subscriptions with Subscription-Userinfo
        let (clashBytes, clashRespRaw) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/airport/clash.yaml")!)
        let clashResp = try #require(clashRespRaw as? HTTPURLResponse)
        var clashHdrs: [String: String] = [:]
        for (k, v) in clashResp.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { clashHdrs[ks] = vs }
        }
        let clashInfo = try #require(TidewaySubscriptionImporter.extractUserinfo(fromHeaders: clashHdrs))
        let refNow = Date(timeIntervalSince1970: 1_893_456_000 - (10 * 86_400 + 60))
        let clashDays = clashInfo.remainingDays(relativeTo: refNow)
        #expect(clashDays == 10)

        let clashParsed = try TidewaySubscriptionImporter.parse(data: clashBytes, sourceName: "clash.yaml")
        let clashCount = clashParsed.nodeCount
        #expect(clashCount == 7)
        let clashNodes = try clashParsed.decodedNodeObjects()

        let (b64Bytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/airport/sub.txt")!)
        let b64Parsed = try TidewaySubscriptionImporter.parse(
            data: b64Bytes,
            sourceName: "sub.txt",
            excludeKeywords: "剩余, 重置, 官网",
            reservedTags: Set(clashNodes.compactMap { $0["tag"] as? String })
        )
        let b64Count = b64Parsed.nodeCount
        let b64Excluded = b64Parsed.excludedCount
        #expect(b64Count == 10)
        #expect(b64Excluded == 3)
        let b64Nodes = try b64Parsed.decodedNodeObjects()

        // 2. Fetch live loopback subscription & combine with compiled rule-sets
        let (liveBytes, _) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)/airport/live.yaml")!)
        let liveParsed = try TidewaySubscriptionImporter.parse(
            data: liveBytes,
            sourceName: "live.yaml",
            reservedTags: Set((clashNodes + b64Nodes).compactMap { $0["tag"] as? String })
        )
        let liveNodes = try liveParsed.decodedNodeObjects()

        let combinedNodes = clashNodes + b64Nodes + liveNodes
        let allTags = combinedNodes.compactMap { $0["tag"] as? String }
        let jpRegex = try NSRegularExpression(pattern: "JP|日本")
        let jpGroupTags = allTags.filter { tag in
            let r = NSRange(tag.startIndex..<tag.endIndex, in: tag)
            return jpRegex.firstMatch(in: tag, range: r) != nil
        }
        #expect(jpGroupTags.contains("JP Live Game Relay"))
        #expect(jpGroupTags.count >= 4)

        let listRS = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-classical.list"),
            sourceName: "sample-classical.list"
        )
        let yamlRS = try TidewayRuleSetConverter.sniffAndCompile(
            data: try E2EEnvironment.overhaulFixtureData("rulesets/sample-clash-payload.yaml"),
            sourceName: "sample-clash-payload.yaml"
        )
        let listURL = dir.appendingPathComponent("ot4-05-list.json")
        let yamlURL = dir.appendingPathComponent("ot4-05-yaml.json")
        try listRS.outputBytes.write(to: listURL)
        try yamlRS.outputBytes.write(to: yamlURL)

        var outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT"]]
        var endpoints: [[String: Any]] = []
        for node in combinedNodes {
            if (node["type"] as? String) == "wireguard" {
                endpoints.append(node)
            } else {
                outbounds.append(node)
            }
        }
        outbounds.append(["type": "selector", "tag": "Proxy", "outbounds": allTags, "default": allTags[0]])
        outbounds.append(["type": "selector", "tag": "JP-Auto", "outbounds": jpGroupTags, "default": jpGroupTags[0]])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let fullCfg: [String: Any] = [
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
                "rule_set": [
                    ["tag": "rs-list", "type": "local", "format": "source", "path": listURL.path],
                    ["tag": "rs-yaml", "type": "local", "format": "source", "path": yamlURL.path]
                ],
                "rules": [
                    ["rule_set": ["rs-list", "rs-yaml"], "action": "route", "outbound": "JP-Auto"]
                ],
                "final": "JP Live Game Relay"
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        ]

        let fullData = try JSONSerialization.data(withJSONObject: fullCfg, options: [.sortedKeys])
        let sbCheck = try SingBoxRunner.check(configData: fullData, in: dir)
        #expect(sbCheck.exitCode == 0, "sing-box check failed: \(sbCheck.stderrText)")

        // 3. Validate via CoreWorkerClient & run live loopback proxy traffic + TidewayTrafficStatsStore conservation
        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "check", configuration: fullData, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)

        let sb = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [[
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": mixedPort,
                    "set_system_proxy": false
                ]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]] + liveNodes + [
                    ["type": "selector", "tag": "JP-Auto", "outbounds": liveNodes.compactMap { $0["tag"] as? String }, "default": "JP Live Game Relay"]
                ],
                "route": [
                    "rule_set": [
                        ["tag": "rs-list", "type": "local", "format": "source", "path": listURL.path],
                        ["tag": "rs-yaml", "type": "local", "format": "source", "path": yamlURL.path]
                    ],
                    "rules": [
                        ["rule_set": ["rs-list", "rs-yaml"], "action": "route", "outbound": "JP-Auto"]
                    ],
                    "final": "JP Live Game Relay"
                ],
                "experimental": [
                    "clash_api": [
                        "external_controller": "127.0.0.1:\(clashPort)",
                        "default_mode": "Rule"
                    ]
                ]
            ],
            in: dir,
            readyPort: mixedPort
        )
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let sockSession = try LoopbackProxyClient.openSOCKS5TCPSession(proxyPort: mixedPort, targetPort: echoTarget.port)
        defer { sockSession.close() }
        let payload = Data("ot4-05-airport-onboarding-traffic-check-4096".utf8)
        let echoed = try sockSession.echo(payload)
        #expect(echoed == payload)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_155_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        var captured = false
        let pollDeadline = Date().addingTimeInterval(2.0)
        while Date() < pollDeadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if snap.connections.contains(where: { $0.upload > 0 && $0.download > 0 }) {
                try store.ingest(
                    sessionID: "ot4-05",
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
        #expect(totalBytes > 0)
        #expect(conserved)
    }

    @Test("OT4-06 (Scenario 10): LaunchDaemon Interactive QoS & P0-1..P0-4 contract with clean R5EnvironmentSnapshot invariance")
    func launchDaemonInteractiveQoSAndP0ContractsScenario() throws {
        let before = try R5EnvironmentSnapshot.capture()

        // 1. Plist ProcessType == Interactive
        let plistURL = E2EEnvironment.repoRoot
            .appendingPathComponent("Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plistDict = try #require(
            try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        )
        let plistProcType = plistDict["ProcessType"] as? String
        let plistLabel = plistDict["Label"] as? String
        #expect(plistLabel == "local.tideway.native.tunhelper")
        #expect(plistProcType == "Interactive")

        // 2. Packager scripts enforce Interactive & zero Background
        for rel in ["scripts/package_local_self_use.py", "scripts/package_local_update.py"] {
            let txt = try String(contentsOf: E2EEnvironment.repoRoot.appendingPathComponent(rel), encoding: .utf8)
            let hasInteractive = txt.contains("\"ProcessType\": \"Interactive\"")
            let hasBG = txt.contains("\"ProcessType\": \"Background\"") || txt.contains("<string>Background</string>")
            #expect(hasInteractive, "Missing Interactive ProcessType in \(rel)")
            #expect(!hasBG, "Unexpected Background ProcessType in \(rel)")
        }

        // 3. P0-1..P0-4 source contract invariants (comment-stripped AST/regex checks)
        let helperMain = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/NativeTUNHelper/main.swift"),
            encoding: .utf8
        ))
        let lifecycleCoord = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/CoreLifecycleCoordinator.swift"),
            encoding: .utf8
        ))
        let tunLink = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeTUNLink.swift"),
            encoding: .utf8
        ))
        let tunService = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeTUNService.swift"),
            encoding: .utf8
        ))
        let transfer = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeScriptLifecycleTransfer.swift"),
            encoding: .utf8
        ))
        let coordinator = stripSwiftComments(try String(
            contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayApp/TidewayConfigCoordinator.swift"),
            encoding: .utf8
        ))

        let prioRegex = #"\bsetpriority\s*\(\s*(?:Darwin\.)?PRIO_DARWIN_PROCESS\s*,[^,\n]+,\s*0\s*\)"#
        #expect(helperMain.range(of: prioRegex, options: .regularExpression) != nil)
        #expect(lifecycleCoord.range(of: prioRegex, options: .regularExpression) != nil)
        #expect(tunLink.contains("userInitiatedAllowingIdleSystemSleep"))

        // Parse comment-stripped tick() body for heartbeat timeout >= 45.0 (never raw substring match)
        let tickBody = try #require(extractSwiftFunctionBody(tunService, named: "tick"))
        #expect(tickBody.range(of: #"lastHeartbeatUptime\)\s*>\s*15(?:\.0)?\b"#, options: .regularExpression) == nil)
        let heartbeatTimeout = resolveHeartbeatTimeoutSeconds(inStrippedService: tunService, tickBody: tickBody)
        #expect((heartbeatTimeout ?? 0) >= 45.0, "Expected heartbeat timeout >= 45.0 in tick(), got \(String(describing: heartbeatTimeout))")

        #expect(transfer.contains("\"restoring\""))
        #expect(transfer.contains("\"recoveryRequired\""))
        #expect(transfer.contains("\"beforeStop\""))
        #expect(transfer.contains("\"starting\""))

        let ensureBody = try #require(extractSwiftFunctionBody(coordinator, named: "ensurePureTUNConfigurationAndStart"))
        #expect(ensureBody.contains("isFullyHealthy"))

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    // MARK: - M3 Real-World Application Scenarios (Scenario 5 & Scenario 7)

    @Test("OT4-07 (Scenario 5): Rule Explain + Clash API /dns/query + /connections quick-rule feedback loop -> reload -> verified route change & stats conservation")
    func ruleExplainDNSQueryAndQuickRuleFeedbackLoopScenario() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-07")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let relayAlphaPort = try CoreNetworkHelpers.availablePort()
        let relayAlpha = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "dns": [
                    "servers": [[
                        "type": "hosts",
                        "tag": "local-hosts",
                        "predefined": ["feedback.example.test": ["127.0.0.1"]]
                    ]],
                    "final": "local-hosts"
                ],
                "inbounds": [["type": "socks", "tag": "alpha-in", "listen": "127.0.0.1", "listen_port": relayAlphaPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayAlphaPort
        )
        defer { relayAlpha.stop() }

        let relayBetaPort = try CoreNetworkHelpers.availablePort()
        let relayBeta = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "dns": [
                    "servers": [[
                        "type": "hosts",
                        "tag": "local-hosts",
                        "predefined": ["feedback.example.test": ["127.0.0.1"]]
                    ]],
                    "final": "local-hosts"
                ],
                "inbounds": [["type": "socks", "tag": "beta-in", "listen": "127.0.0.1", "listen_port": relayBetaPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayBetaPort
        )
        defer { relayBeta.stop() }

        func makeConfig(mixedPort: Int, clashPort: Int, rules: [[String: Any]]) -> [String: Any] {
            [
                "log": ["level": "warn", "timestamp": true],
                "dns": [
                    "servers": [[
                        "type": "hosts",
                        "tag": "local-hosts",
                        "predefined": [
                            "explain.example.test": ["203.0.113.55"],
                            "feedback.example.test": ["127.0.0.1"]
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
                    E2EConfigFactory.makeSocksOutbound(tag: "Relay-Alpha", port: relayAlphaPort),
                    E2EConfigFactory.makeSocksOutbound(tag: "Relay-Beta", port: relayBetaPort)
                ],
                "route": [
                    "default_domain_resolver": "local-hosts",
                    "rules": [["action": "resolve"]] + rules,
                    "final": "Relay-Alpha"
                ],
                "experimental": [
                    "clash_api": [
                        "external_controller": "127.0.0.1:\(clashPort)",
                        "default_mode": "Rule"
                    ]
                ]
            ]
        }

        // Phase 1: Initial traffic hits route.final -> Relay-Alpha
        let mixedPort1 = try CoreNetworkHelpers.availablePort()
        let clashPort1 = try CoreNetworkHelpers.availablePort()
        let cfg1 = makeConfig(mixedPort: mixedPort1, clashPort: clashPort1, rules: [])
        let sb1 = try SingBoxRunner.start(configObject: cfg1, in: dir, readyPort: mixedPort1)
        try SingBoxRunner.waitForLoopback(port: clashPort1)

        let dnsResp = try await SingBoxRunner.clashGetJSON(port: clashPort1, path: "/dns/query?name=explain.example.test&type=A")
        let dnsAnswers = (dnsResp["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }
        #expect(dnsAnswers.contains("203.0.113.55"))

        let feedbackDNS = try await SingBoxRunner.clashGetJSON(port: clashPort1, path: "/dns/query?name=feedback.example.test&type=A")
        let feedbackIP = try #require((feedbackDNS["Answer"] as? [[String: Any]] ?? []).compactMap { $0["data"] as? String }.first)
        #expect(feedbackIP == "127.0.0.1")

        let session1 = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort1,
            targetHost: "feedback.example.test",
            targetPort: echoTarget.port
        )
        let payload1 = Data("ot4-07-phase1-relay-alpha-traffic".utf8)
        let echo1 = try session1.echo(payload1)
        #expect(echo1 == payload1)

        var conn1: E2EClashConnectionsSnapshot.Item?
        let deadline1 = Date().addingTimeInterval(2.0)
        while Date() < deadline1 {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort1)
            if let hit = snap.connections.first(where: { $0.host == "feedback.example.test" && $0.upload > 0 && $0.download > 0 }) {
                conn1 = hit
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        session1.close()
        sb1.stop()

        let observed1 = try #require(conn1)
        let obs1Chains = observed1.chains
        let obs1Host = observed1.host
        #expect(obs1Chains.contains("Relay-Alpha"))
        #expect(obs1Host == "feedback.example.test")

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_165_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot4-07-p1", connections: [observed1.toTrafficSample()], at: now, flushImmediately: true)

        // Phase 2: Synthesize DOMAIN-SUFFIX & IP-CIDR quick rules targeting Relay-Beta, validate & hot-reload via CoreWorkerClient
        let quickRules: [[String: Any]] = [
            ["domain_suffix": ["example.test"], "action": "route", "outbound": "Relay-Beta"],
            ["ip_cidr": ["\(feedbackIP)/32"], "action": "route", "outbound": "Relay-Beta"]
        ]
        let workerPort = try CoreNetworkHelpers.availablePort()
        let workerClashPort = try CoreNetworkHelpers.availablePort()
        let workerCfg1 = try JSONSerialization.data(withJSONObject: makeConfig(mixedPort: workerPort, clashPort: workerClashPort, rules: []), options: [.sortedKeys])
        let workerCfg2 = try JSONSerialization.data(withJSONObject: makeConfig(mixedPort: workerPort, clashPort: workerClashPort, rules: quickRules), options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        #expect((try worker.call(method: "start", configuration: workerCfg1, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "check", configuration: workerCfg2, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "reload", configuration: workerCfg2, workingDir: dir.path)).ok)
        #expect((try worker.call(method: "stop")).ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)

        // Phase 3: Run updated config in SingBoxRunner & confirm new traffic routes via Relay-Beta
        let mixedPort2 = try CoreNetworkHelpers.availablePort()
        let clashPort2 = try CoreNetworkHelpers.availablePort()
        let cfg2 = makeConfig(mixedPort: mixedPort2, clashPort: clashPort2, rules: quickRules)
        let chk2 = try SingBoxRunner.check(configObject: cfg2, in: dir)
        #expect(chk2.exitCode == 0, "sing-box check failed on Phase 2 quick-rule config: \(chk2.stderrText)")

        let sb2 = try SingBoxRunner.start(configObject: cfg2, in: dir, readyPort: mixedPort2)
        defer { sb2.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort2)

        let session2 = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort2,
            targetHost: "feedback.example.test",
            targetPort: echoTarget.port
        )
        defer { session2.close() }
        let payload2 = Data("ot4-07-phase2-relay-beta-traffic".utf8)
        let echo2 = try session2.echo(payload2)
        #expect(echo2 == payload2)

        var conn2: E2EClashConnectionsSnapshot.Item?
        let deadline2 = Date().addingTimeInterval(2.0)
        while Date() < deadline2 {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort2)
            if let hit = snap.connections.first(where: { $0.host == "feedback.example.test" && $0.upload > 0 && $0.download > 0 }) {
                conn2 = hit
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let observed2 = try #require(conn2)
        let obs2Chains = observed2.chains
        let obs2Rule = observed2.rule
        #expect(obs2Chains.contains("Relay-Beta"))
        #expect(!obs2Chains.contains("Relay-Alpha"))
        #expect(obs2Rule.lowercased() != "final" && !obs2Rule.isEmpty)

        try store.ingest(sessionID: "ot4-07-p2", connections: [observed2.toTrafficSample()], at: now, flushImmediately: true)
        let reloadedStats = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let finalSnap = reloadedStats.snapshot(window: .cumulative, at: now)
        let finalConns = finalSnap.connectionCount
        let finalBytes = finalSnap.totalBytes
        let finalConserved = finalSnap.isConserved
        let finalPolicies = Set(finalSnap.byPolicy.map(\.key))
        #expect(finalConns == 2)
        #expect(finalBytes > 0)
        #expect(finalConserved)
        #expect(finalPolicies.contains("Relay-Alpha"))
        #expect(finalPolicies.contains("Relay-Beta"))
    }

    @Test("OT4-08 (Scenario 7): Go core slimming parity, multi-cycle CoreWorkerClient start -> stop -> shutdown clean exit, and R5 invariance")
    func goCoreSlimmingAndCleanShutdownScenario() throws {
        let before = try R5EnvironmentSnapshot.capture()
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-08")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Vendor/product-core.json & build-receipt.json parity
        let productCore = try CatalogSchemaReader.loadProductCorePin()
        let receipt = try CatalogSchemaReader.loadBuildReceipt()
        let actualCoreSHA = sha256(try Data(contentsOf: E2EEnvironment.singBoxBinary))
        let actualWorkerSHA = sha256(try Data(contentsOf: E2EEnvironment.nativeCoreWorkerBinary))
        let receiptSHA = sha256(try Data(contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/build-receipt.json")))
        #expect(productCore.coreSHA256 == actualCoreSHA)
        #expect(productCore.workerSHA256 == actualWorkerSHA)
        #expect(productCore.buildReceiptSHA256 == receiptSHA)
        #expect(receipt.singBox.sha256 == actualCoreSHA)
        #expect(receipt.nativeCoreWorker.sha256 == actualWorkerSHA)

        // 2. Pruned tags absent & retained tags present
        let verOut = try SingBoxRunner.version().stdoutText
        let tagsLine = verOut.components(separatedBy: .newlines).first { $0.hasPrefix("Tags:") } ?? ""
        let tags = Set(tagsLine.replacingOccurrences(of: "Tags:", with: "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        for pruned in ["with_ccm", "with_ocm", "with_usbip", "with_openvpn", "with_openconnect", "with_cloudflared"] {
            #expect(!tags.contains(pruned), "Unexpected pruned tag \(pruned)")
        }
        for retained in ["with_gvisor", "with_quic", "with_dhcp", "with_wireguard", "with_utls", "with_clash_api"] {
            #expect(tags.contains(retained), "Missing retained tag \(retained)")
        }

        // 3. Multi-cycle CoreWorkerClient rapid start -> stop -> shutdown clean exit
        for cycle in 1...3 {
            let mixedPort = try CoreNetworkHelpers.availablePort()
            let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: false)
            let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

            let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
            defer { _ = worker.close() }

            let h = try worker.call(method: "hello")
            let s1 = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)
            let s2 = try worker.call(method: "stop")
            let sd = try worker.call(method: "shutdown")
            let rc = worker.close()
            #expect(h.ok, "cycle \(cycle) hello failed")
            #expect(s1.ok, "cycle \(cycle) start failed")
            #expect(s2.ok, "cycle \(cycle) stop failed")
            #expect(sd.ok, "cycle \(cycle) shutdown failed")
            #expect(rc == 0, "cycle \(cycle) close returned non-zero \(rc)")
        }

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("OT4-09 (Scenario 3): Lossless JSONC Config Round-Trip + Schema Check + sing-box Check + Live Traffic Stats Conservation")
    func losslessJSONCRoundTripSchemaSingBoxAndStatsConservation() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot4-09")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Load commented-with-unknown-fields.jsonc and perform multi-leaf CST edits
        let rawText = try E2EEnvironment.overhaulFixtureString("jsonc/commented-with-unknown-fields.jsonc")
        var doc = try JSONCDocument(rawText)
        doc = try doc.replacing(at: ["log", "level"], with: "\"warn\"")
        doc = try doc.replacing(at: ["inbounds", "0", "mtu"], with: "1400")
        doc = try doc.replacing(at: ["outbounds", "2", "hop_interval"], with: "\"45s\"")

        let editedText = String(decoding: doc.source, as: UTF8.self)
        #expect(editedText.contains("// Tideway JSONC lossless CST fixture with comments, unknown fields, and advanced options"))
        #expect(editedText.contains("/* Top-level unknown metadata preserved across GUI edits */"))
        #expect(editedText.contains("// Inline log level comment"))
        #expect(editedText.contains("/* Hysteria 2 with port hopping and custom note */"))
        #expect(editedText.contains("// Fake-IP game & local exclusion whitelist"))
        #expect(editedText.contains("// Logical AND rule for Steam UDP game ports"))
        #expect(editedText.contains("\"x-tideway-note\""))
        #expect(editedText.contains("\"x-tideway-node-note\": \"Seoul gaming node\""))

        // 2. Canonical schema check + strip comments & x-tideway-* metadata -> sing-box check & CoreWorkerClient check
        let schemaIssues = try CatalogSchemaReader.verifySingleSchemaOnlyLayout()
        #expect(schemaIssues.isEmpty, "Schema layout issues: \(schemaIssues)")

        let strippedData = try doc.jsonData()
        var obj = try #require(try JSONSerialization.jsonObject(with: strippedData) as? [String: Any])
        #expect((obj["log"] as? [String: Any])?["level"] as? String == "warn")
        #expect((obj["inbounds"] as? [[String: Any]])?.first?["mtu"] as? Int == 1400)
        #expect((obj["outbounds"] as? [[String: Any]])?[2]["hop_interval"] as? String == "45s")

        obj.removeValue(forKey: "x-tideway-note")
        let cleanOutbounds = (obj["outbounds"] as? [[String: Any]] ?? []).map { item -> [String: Any] in
            var copy = item
            copy.removeValue(forKey: "x-tideway-node-note")
            return copy
        }
        obj["outbounds"] = cleanOutbounds
        let cleanData = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])

        let sbCheck = try SingBoxRunner.check(configData: cleanData, in: dir)
        #expect(sbCheck.exitCode == 0, "sing-box check failed: \(sbCheck.stderrText)")
        let wkCheck = try CoreWorkerClient.check(configData: cleanData, in: dir)
        let wkOK = (try? JSONSerialization.jsonObject(with: wkCheck.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wkCheck.exitCode == 0 && wkOK == true)

        // 3. Start loopback runtime derived from edited config -> proxy live echo -> Clash /connections -> TidewayTrafficStatsStore conservation
        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()

        var liveObj = obj
        liveObj["dns"] = [
            "servers": [["type": "hosts", "tag": "dns-local", "predefined": ["roundtrip.example.test": ["127.0.0.1"]]]],
            "final": "dns-local"
        ]
        liveObj["inbounds"] = [[
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": mixedPort,
            "set_system_proxy": false
        ]]
        liveObj["route"] = [
            "default_domain_resolver": "dns-local",
            "rules": [
                ["action": "resolve"],
                ["domain": ["roundtrip.example.test"], "action": "route", "outbound": "direct"]
            ],
            "final": "direct"
        ]
        liveObj["experimental"] = [
            "clash_api": [
                "external_controller": "127.0.0.1:\(clashPort)",
                "default_mode": "Rule"
            ]
        ]

        let sb = try SingBoxRunner.start(configObject: liveObj, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let sock = try LoopbackProxyClient.openSOCKS5TCPSession(
            proxyPort: mixedPort,
            targetHost: "roundtrip.example.test",
            targetPort: echoTarget.port
        )
        defer { sock.close() }
        let payload = Data("ot4-09-jsonc-roundtrip-live-stats-conservation-4096".utf8)
        let echoed = try sock.echo(payload)
        #expect(echoed == payload)

        var capturedConn: E2EClashConnectionsSnapshot.Item?
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if let hit = snap.connections.first(where: {
                $0.host == "roundtrip.example.test" && $0.upload > 0 && $0.download > 0
            }) {
                capturedConn = hit
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let realConn = try #require(capturedConn)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_764_185_000)
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        try store.ingest(sessionID: "ot4-09", connections: [realConn.toTrafficSample()], at: now, flushImmediately: true)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let statsSnap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(statsSnap.connectionCount == 1)
        #expect(statsSnap.totalBytes >= UInt64(payload.count * 2))
        #expect(statsSnap.isConserved)
        #expect(Set(statsSnap.byHost.map(\.key)).contains("roundtrip.example.test"))
    }

    // MARK: - Comment-Stripped Source Inspection Helpers

    private func stripSwiftComments(_ text: String) -> String {
        var out = ""
        let chars = Array(text)
        var i = 0
        let n = chars.count
        var inStr = false
        var esc = false
        var blockDepth = 0
        while i < n {
            let c = chars[i]
            if blockDepth > 0 {
                if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                    blockDepth += 1
                    i += 2
                } else if c == "*" && i + 1 < n && chars[i + 1] == "/" {
                    blockDepth -= 1
                    i += 2
                } else {
                    if c == "\n" { out.append("\n") }
                    i += 1
                }
                continue
            }
            if inStr {
                out.append(c)
                if esc { esc = false }
                else if c == "\\" { esc = true }
                else if c == "\"" { inStr = false }
                i += 1
                continue
            }
            if c == "\"" {
                inStr = true
                out.append(c)
                i += 1
            } else if c == "/" && i + 1 < n && chars[i + 1] == "/" {
                i += 2
                while i < n && chars[i] != "\n" { i += 1 }
            } else if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                blockDepth = 1
                i += 2
            } else {
                out.append(c)
                i += 1
            }
        }
        return out
    }

    private func extractSwiftFunctionBody(_ strippedText: String, named funcName: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\bfunc\\s+" + NSRegularExpression.escapedPattern(for: funcName) + "\\s*\\("),
              let match = regex.firstMatch(in: strippedText, range: NSRange(strippedText.startIndex..<strippedText.endIndex, in: strippedText)),
              let startRange = Range(match.range, in: strippedText) else {
            return nil
        }
        let chars = Array(strippedText[startRange.upperBound...])
        var i = 0
        let n = chars.count
        var inStr = false
        var esc = false
        var depth = 0
        var bodyStart: Int?
        while i < n {
            let c = chars[i]
            if inStr {
                if esc { esc = false }
                else if c == "\\" { esc = true }
                else if c == "\"" { inStr = false }
                i += 1
                continue
            }
            if c == "\"" {
                inStr = true
            } else if c == "{" {
                if depth == 0 { bodyStart = i }
                depth += 1
            } else if c == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0, let bs = bodyStart {
                        return String(chars[bs...i])
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private func resolveHeartbeatTimeoutSeconds(inStrippedService svc: String, tickBody: String) -> Double? {
        if let m = tickBody.range(of: #"lastHeartbeatUptime\)\s*(?:>|>=)\s*(\d+(?:\.\d+)?)\b"#, options: .regularExpression) {
            let sub = String(tickBody[m])
            if let numRange = sub.range(of: #"\d+(?:\.\d+)?$"#, options: .regularExpression) {
                return Double(sub[numRange])
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"lastHeartbeatUptime\)\s*(?:>|>=)\s*([A-Za-z_][A-Za-z0-9_.]*)"#),
           let match = regex.firstMatch(in: tickBody, range: NSRange(tickBody.startIndex..<tickBody.endIndex, in: tickBody)),
           let r1 = Range(match.range(at: 1), in: tickBody) {
            let ident = String(tickBody[r1]).split(separator: ".").last.map(String.init) ?? ""
            if let constRegex = try? NSRegularExpression(pattern: "\\b(?:let|var)\\s+" + NSRegularExpression.escapedPattern(for: ident) + "\\b(?:\\s*:\\s*[A-Za-z0-9_]+)?\\s*=\\s*(\\d+(?:\\.\\d+)?)"),
               let cm = constRegex.firstMatch(in: svc, range: NSRange(svc.startIndex..<svc.endIndex, in: svc)),
               let cr = Range(cm.range(at: 1), in: svc) {
                return Double(svc[cr])
            }
        }
        return nil
    }
}
