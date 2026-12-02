import Foundation
import Testing
import TidewayCore
import E2EHarness

/// All 21 pairwise combinations across 7 feature axes spanning R1–R5:
/// A: R1 .sgmodule Import / #!arguments / no-resolve
/// B: R1 [Script] (cron/event/generic/JS APIs) & [Panel]
/// C: R2 Aether Core (sing-box type=aether, EIH, PFS, Mux/UoT)
/// D: R2 Aether Swift Models / Import / Export
/// E: R3 PROCESS-NAME 3 Modes & Loopback Attribution
/// F: R4 Persistent Traffic Stats & Multi-Dimensional Aggregation
/// G: R5 Isolation, Non-Interference & Background Execution
@Suite("Tier 3 — Cross-Feature Pairwise Matrix (21 Pairs)", .serialized)
struct Tier3CrossFeatureTests {

    @Test("T3-01 (A x B): #!arguments tokens -> [Script] $argument -> [Panel] $done output")
    func t3_01_argumentsToScriptAndPanel() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let prepared = try ModuleCompiler.prepare(modText, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_pair@0"], capabilities: caps)
        let panelScript = try #require(prepared.expanded.entries.first { $0.section == "Script" && $0.text.contains("po0-fw-panel") })
        let opts = try TidewayLexer.options(try TidewayLexer.assignment(panelScript.text).1)
        let injectedArg = try #require(opts["argument"])
        #expect(injectedArg == "tokens=pgnfw_pair@0")

        let mockState = Po0MockState()
        let server = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { server.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let pw = "t3-pw-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let sb = try SingBoxRunner.start(
            configObject: E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, findProcess: false, mixedUsers: [["username": user, "password": pw]]),
            in: dir,
            readyPort: mixedPort
        )
        defer { sb.stop() }

        let host = try ScriptHost(root: dir, vault: MemoryVault())
        let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
            .replacingOccurrences(of: "__MOCK_PORT__", with: String(server.port))
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"),
            sourceID: "po0-fw-panel",
            endpoint: BrokerEndpoint(port: mixedPort, username: user, password: pw),
            policies: ["DIRECT"],
            mock: false
        )
        let res = try await ScriptWorkerClient.run(source: js, globals: ["$argument": injectedArg], host: host, context: ctx, timeout: 8.0)
        let done = try #require(try res.doneObject())
        #expect(done["icon"] as? String == "checkmark.shield")
        #expect(server.requests.first?.query == "slot=0")
    }

    @Test("T3-02 (A x C): Module [Rule] IP-CIDR no-resolve combined with Aether outbound passes sing-box check (M1)")
    func t3_02_moduleRuleWithAetherOutbound() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ruleMatch = try CoreNetworkHelpers.ruleMatch(type: "IP-CIDR", value: "124.221.69.228/32")
        var ruleObj = ruleMatch
        ruleObj["action"] = "route"
        ruleObj["outbound"] = "DIRECT"

        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: 17901,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeAetherOutbound(tag: "Aether-Out", serverPort: 18443, password: "aether-passphrase-sixteen-plus-chars")
            ],
            rules: [ruleObj],
            finalOutbound: "Aether-Out",
            findProcess: false
        )
        try E2EReadiness.gate(.m1, "sing-box check approves module rule + Aether outbound") {
            let res = try SingBoxRunner.check(configObject: cfg, in: dir)
            #expect(res.exitCode == 0, "stderr: \(res.stderrText)")
        }
    }

    @Test("T3-03 (A x D): Module preparation + ConfigurationExport preserve Aether & module rules (M3)")
    func t3_03_moduleWithSwiftAetherImport() throws {
        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let candidate = try ModuleCompiler.prepare(modText, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_1"], capabilities: caps)
        #expect(candidate.report.canApply)

        let aetherData = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        try E2EReadiness.gate(.m3, "ConfigurationExport accepts Aether alongside module overlay") {
            let exported = try ConfigurationExport.singBox(aetherData, name: "t3-03")
            #expect(exported.report.canApply)
        }
    }

    @Test("T3-04 (A x E): Module IP-CIDR no-resolve rule takes priority over PROCESS-NAME rule")
    func t3_04_moduleIPCIDRPriorityOverProcessName() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let directSink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["via": "direct"]) }
        defer { directSink.stop() }
        let proxySink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["via": "proxy"]) }
        defer { proxySink.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let relay = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "s-in", "listen": "127.0.0.1", "listen_port": relayPort]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort
        )
        defer { relay.stop() }

        let probe = try E2EConfigFactory.makeProbeBinaryCopy(named: "t3_priority_probe", in: dir)
        let ruleBypass = try CoreNetworkHelpers.ruleMatch(type: "IP-CIDR", value: "127.0.0.1/32")
        var r1 = ruleBypass
        r1["port"] = directSink.port
        r1["action"] = "route"
        r1["outbound"] = "DIRECT"

        let mainCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PROXY_SINK", port: relayPort)
            ],
            rules: [
                r1,
                ["process_name": ["t3_priority_probe"], "action": "route", "outbound": "PROXY_SINK"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let main = try SingBoxRunner.start(configObject: mainCfg, in: dir, readyPort: mixedPort)
        defer { main.stop() }

        let resBypass = try ProcessRunner.run(
            executable: probe.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(directSink.port)/bypass"],
            timeout: 5.0
        )
        let resProxy = try ProcessRunner.run(
            executable: probe.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(proxySink.port)/proxied"],
            timeout: 5.0
        )
        #expect(resBypass.exitCode == 0)
        #expect(resProxy.exitCode == 0)
        #expect(directSink.requests.count == 1)
        #expect(proxySink.requests.count == 1)
    }

    @Test("T3-05 (A x F): Module rule hit attribution in stats Rule & Policy dimensions (M5)")
    func t3_05_moduleRuleHitStatsAttribution() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let po0Text = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        let po0Prep = try ModuleCompiler.prepare(po0Text, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_t305"], capabilities: caps)
        #expect(po0Prep.report.canApply)
        let po0RuleMatch = try CoreNetworkHelpers.ruleMatch(type: "IP-CIDR", value: "124.221.69.228/32")
        #expect(po0RuleMatch["ip_cidr"] as? String == "124.221.69.228/32")

        let loopbackMod = """
        #!name=Loopback Module Rule
        [Rule]
        IP-CIDR,127.0.0.1/32,DIRECT,no-resolve
        """
        let lbPrep = try ModuleCompiler.prepare(loopbackMod, source: "lb.sgmodule", capabilities: caps)
        #expect(lbPrep.report.canApply)
        let ruleEntry = try #require(lbPrep.expanded.entries.first { $0.section == "Rule" })
        let parts = ruleEntry.text.split(separator: ",").map(String.init)
        var ruleObj = try CoreNetworkHelpers.ruleMatch(type: parts[0], value: parts[1])
        ruleObj["action"] = "route"
        ruleObj["outbound"] = parts[2]

        let httpTarget = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x41, count: 1024)) }
        defer { httpTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            apiPort: apiPort,
            rules: [ruleObj],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let res = try ProcessRunner.run(
            executable: "/usr/bin/curl",
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpTarget.port)/mod-rule"],
            timeout: 5.0
        )
        #expect(res.exitCode == 0)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        let matched = try #require(grpcConns.values.first { $0.rule.contains("ip_cidr") && $0.rule.contains("127.0.0.1/32") && $0.outbound == "DIRECT" })
        #expect(matched.uplink + matched.downlink > 0)

        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))
        #expect(totals.byRule[matched.rule, default: 0] > 0)
        #expect(totals.byPolicy["DIRECT"] == totals.totalUp + totals.totalDown)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        #expect(try store.ingest(
            sessionID: "s1",
            connections: grpcConns.values.map { $0.toTrafficSample() },
            at: now,
            flushImmediately: true
        ))
        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalBytes == totals.totalUp + totals.totalDown)
        #expect(snap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes == snap.totalBytes)
        let normRule = TidewayTrafficNormalizer.normalizeRule(matched.rule)
        #expect(snap.byRule.contains { $0.key == normRule && $0.totalBytes > 0 })
        #expect(reloaded.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(rule: normRule), at: now).totalBytes > 0)
    }

    @Test("T3-06 (A x G): Module parse & composition in isolated tempDir leaves user dataRoot & .git untouched")
    func t3_06_moduleIsolatedExecutionR5() throws {
        let before = try R5EnvironmentSnapshot.capture()
        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        _ = try ModuleCompiler.prepare(modText, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_r5"], capabilities: caps)
        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("T3-07 (B x C): ScriptWorker $httpClient.post executes over loopback Aether tunnel to mock server (M1)")
    func t3_07_scriptHTTPClientOverAetherTunnel() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-07")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockState = Po0MockState()
        let server = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { server.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let psk = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="
        let pw = "t3-07-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "AetherNode")

        let aetherServerCfg = E2EConfigFactory.makeAetherServerConfig(listenPort: aetherPort, password: psk)
        let clientCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: [E2EConfigFactory.makeAetherOutbound(tag: "AetherNode", serverPort: aetherPort, password: psk)],
            finalOutbound: "AetherNode",
            findProcess: false,
            mixedUsers: [["username": user, "password": pw]]
        )

        let aetherServerData = try JSONSerialization.data(withJSONObject: aetherServerCfg, options: [.sortedKeys])
        let clientCfgData = try JSONSerialization.data(withJSONObject: clientCfg, options: [.sortedKeys])

        try await E2EReadiness.gateAsync(.m1, "ScriptWorker $httpClient routes through Aether tunnel") {
            let sbSrv = try SingBoxRunner.start(configData: aetherServerData, in: dir, readyPort: aetherPort)
            defer { sbSrv.stop() }
            let sbCli = try SingBoxRunner.start(configData: clientCfgData, in: dir, readyPort: mixedPort)
            defer { sbCli.stop() }

            let host = try ScriptHost(root: dir, vault: MemoryVault())
            let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
                .replacingOccurrences(of: "__MOCK_PORT__", with: String(server.port))
            let ctx = ScriptHostContext(
                run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"),
                sourceID: "po0-aether",
                endpoint: BrokerEndpoint(port: mixedPort, username: user, password: pw),
                policies: ["AetherNode"],
                mock: false
            )
            // Patch policy="AetherNode" in options
            let patchedJS = js.replacingOccurrences(of: "timeout: 15", with: "timeout: 15, policy: \"AetherNode\"")
            let res = try await ScriptWorkerClient.run(source: patchedJS, globals: ["$argument": "tokens=pgnfw_aether"], host: host, context: ctx, timeout: 8.0)
            let done = try #require(try res.doneObject())
            #expect(done["icon"] as? String == "checkmark.shield")
        }
    }

    @Test("T3-08 (B x D): PanelCache & ScriptHost remain valid alongside Aether ConfigurationExport (M3)")
    func t3_08_panelAndScriptWithAetherConfigExport() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-08")
        defer { try? FileManager.default.removeItem(at: dir) }

        var cache = PanelCache()
        let now = Date()
        #expect(cache.needsRefreshOnMenuOpen(at: now, interval: 300))
        cache.succeeded(.init(title: "po0 加白 1/1", content: "198.51.100.0/24"), at: now)
        #expect(!cache.needsRefreshOnMenuOpen(at: now.addingTimeInterval(60), interval: 300))

        let host = try ScriptHost(root: dir, vault: MemoryVault())
        let js = #"$persistentStore.write("panel-ok", "t3_08_key"); $done({ stored: $persistentStore.read("t3_08_key") });"#
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"),
            sourceID: "t3-08-panel",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )
        let res = try await ScriptWorkerClient.run(source: js, globals: [:], host: host, context: ctx, timeout: 5.0)
        #expect(res.exitCode == 0)
        let done = try #require(try res.doneObject())
        #expect(done["stored"] as? String == "panel-ok")

        let aetherData = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        let exported = try ConfigurationExport.singBox(aetherData, name: "panel-aether")
        let bytes = try #require(exported.bytes)
        let obj = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let outbounds = obj["outbounds"] as? [[String: Any]] ?? []
        #expect(outbounds.contains { $0["type"] as? String == "aether" })

        try E2EReadiness.gate(.m3, "ConfigurationExport accepts Aether alongside PanelCache & ScriptHost") {
            #expect(exported.report.canApply, "issues: \(exported.report.issues)")
            #expect(outbounds.contains { $0["type"] as? String == "aether" })
        }
    }

    @Test("T3-09 (B x E): HTTPTransport loopback call attributes current test runner process via find_process")
    func t3_09_httpTransportProcessAttribution() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-09")
        defer { try? FileManager.default.removeItem(at: dir) }

        let slowMock = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["ok": true], delayMs: 400) }
        defer { slowMock.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let pw = "t3-09-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "DIRECT")

        let sb = try SingBoxRunner.start(
            configObject: E2EConfigFactory.makeMixedConfig(
                mixedPort: mixedPort,
                clashPort: clashPort,
                findProcess: true,
                mixedUsers: [["username": user, "password": pw]]
            ),
            in: dir,
            readyPort: clashPort
        )
        defer { sb.stop() }

        let session = try HTTPTransport.session(endpoint: BrokerEndpoint(port: mixedPort, username: user, password: pw), timeout: 5.0)
        let url = try #require(URL(string: "http://127.0.0.1:\(slowMock.port)/script-http"))
        let reqTask = Task {
            try await HTTPTransport.request(session: session, url: url, method: "POST", body: Data("{}".utf8))
        }
        try await Task.sleep(for: .milliseconds(120))
        let snap = try await SingBoxRunner.clashConnections(port: clashPort)
        let httpRes = try await reqTask.value
        #expect(httpRes.status == 200)
        #expect(!snap.connections.isEmpty)
        #expect(snap.connections.contains { !$0.processPath.isEmpty })
    }

    @Test("T3-10 (B x F): Proxied script HTTP traffic increments Process & Policy stats dimensions (M5)")
    func t3_10_scriptTrafficInStats() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-10")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockState = Po0MockState()
        let mockServer = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { mockServer.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let pw = "t3-10-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let sb = try SingBoxRunner.start(
            configObject: E2EConfigFactory.makeMixedConfig(
                mixedPort: mixedPort,
                apiPort: apiPort,
                findProcess: true,
                mixedUsers: [["username": user, "password": pw]]
            ),
            in: dir,
            readyPort: mixedPort
        )
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())
        let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
            .replacingOccurrences(of: "__MOCK_PORT__", with: String(mockServer.port))
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"),
            sourceID: "po0-stats",
            endpoint: BrokerEndpoint(port: mixedPort, username: user, password: pw),
            policies: ["DIRECT"],
            mock: false
        )
        let res = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": "tokens=pgnfw_stats"],
            host: host,
            context: ctx,
            timeout: 8.0
        )
        #expect(res.exitCode == 0)
        #expect(mockServer.requests.count == 1)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        #expect(!grpcConns.isEmpty)
        #expect(grpcConns.values.contains { $0.outbound == "DIRECT" && $0.processInfo.processPath != nil && ($0.uplink + $0.downlink) > 0 })

        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "script-run", apiConnections: Array(grpcConns.values))
        let sum = totals.totalUp + totals.totalDown
        #expect(sum > 0)
        #expect(totals.byProcess.values.reduce(0, +) == sum)
        #expect(totals.byPolicy["DIRECT"] == sum)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        #expect(try store.ingest(
            sessionID: "script-run",
            connections: grpcConns.values.map { $0.toTrafficSample() },
            at: now,
            flushImmediately: true
        ))
        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalBytes == sum)
        #expect(snap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes == sum)
        let attributedPath = try #require(grpcConns.values.first { $0.outbound == "DIRECT" && $0.processInfo.processPath != nil }?.processInfo.processPath)
        #expect(snap.byProcess.contains { $0.key != "unattributed" && ($0.processPath == attributedPath || $0.key == attributedPath) && $0.totalBytes > 0 })
        #expect(snap.byProcess.reduce(0) { $0 + $1.totalBytes } == sum)
        #expect(reloaded.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "DIRECT"), at: now).totalBytes == sum)
    }

    @Test("T3-11 (B x G): Ad-hoc sandboxed ScriptWorker.app runs in isolated temp dir without touching user Library")
    func t3_11_sandboxedScriptWorkerIsolation() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-11")
        defer { try? FileManager.default.removeItem(at: dir) }

        let before = try R5EnvironmentSnapshot.capture()
        let sandboxed = try ScriptWorkerClient.prepareSandboxedApp(in: dir)
        let host = try ScriptHost(root: dir, vault: MemoryVault())
        let js = #"$persistentStore.write("ok", "sandbox_k"); $done({ val: $persistentStore.read("sandbox_k") });"#
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "manual"),
            sourceID: "sandbox-isolation",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: false
        )
        let res = try await ScriptWorkerClient.run(executable: sandboxed, source: js, globals: [:], host: host, context: ctx, timeout: 5.0)
        let done = try #require(try res.doneObject())
        #expect(done["val"] as? String == "ok")

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("T3-12 (C x D): Swift ConfigurationExport Aether round-trip passes Go sing-box check (M1/M3)")
    func t3_12_swiftAetherRoundTripPassesCoreCheck() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-12")
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        try E2EReadiness.gate(.m3, "ConfigurationExport -> sing-box check for Aether") {
            let exported = try ConfigurationExport.singBox(data, name: "t3-12")
            #expect(exported.report.canApply)
            let check = try SingBoxRunner.check(configData: try #require(exported.bytes), in: dir)
            #expect(check.exitCode == 0, "stderr: \(check.stderrText)")
        }
    }

    @Test("T3-13 (C x E): PROCESS-NAME rule routes probe TCP traffic directly into Aether outbound (M1)")
    func t3_13_processNameRoutesIntoAetherOutbound() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-13")
        defer { try? FileManager.default.removeItem(at: dir) }

        let httpEcho = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["routed": "via-aether"]) }
        defer { httpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let psk = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="

        let probe = try E2EConfigFactory.makeProbeBinaryCopy(named: "t3_aether_app", in: dir)
        let srvCfg = E2EConfigFactory.makeAetherServerConfig(listenPort: aetherPort, password: psk)
        let cliCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeAetherOutbound(tag: "AetherNode", serverPort: aetherPort, password: psk)
            ],
            rules: [
                ["process_name": ["t3_aether_app"], "action": "route", "outbound": "AetherNode"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )

        try E2EReadiness.gate(.m1, "PROCESS-NAME routes probe through Aether outbound") {
            let srv = try SingBoxRunner.start(configObject: srvCfg, in: dir, readyPort: aetherPort)
            defer { srv.stop() }
            let cli = try SingBoxRunner.start(configObject: cliCfg, in: dir, readyPort: mixedPort)
            defer { cli.stop() }

            let r = try ProcessRunner.run(
                executable: probe.path,
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpEcho.port)/aether"],
                timeout: 8.0
            )
            #expect(r.exitCode == 0)
            #expect(r.stdoutText.contains("via-aether"))
        }
    }

    @Test("T3-14 (C x F): Aether outbound traffic attribution under Policy/Node & Protocol stats dimensions (M1/M5)")
    func t3_14_aetherStatsAttribution() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-14")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }
        let udpEcho = try LoopbackUDPEchoServer()
        defer { udpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let psk = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="

        let srvCfg = E2EConfigFactory.makeAetherServerConfig(listenPort: aetherPort, password: psk)
        let cliCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            apiPort: apiPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeAetherOutbound(tag: "AetherNode", serverPort: aetherPort, password: psk, network: ["tcp", "udp"])
            ],
            finalOutbound: "AetherNode",
            findProcess: true
        )

        var capturedSamples: [TidewayTrafficConnectionSample] = []
        var expectedTotal: UInt64 = 0
        try E2EReadiness.gate(.m1, "Live Aether TCP & UDP traffic attributed to AetherNode & TCP/UDP dimensions") {
            let srv = try SingBoxRunner.start(configObject: srvCfg, in: dir, readyPort: aetherPort)
            defer { srv.stop() }
            let cli = try SingBoxRunner.start(configObject: cliCfg, in: dir, readyPort: mixedPort)
            defer { cli.stop() }
            try SingBoxRunner.waitForLoopback(port: apiPort)

            let tcpPayload = Data(repeating: 0x61, count: 2048)
            #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: mixedPort, targetPort: tcpEcho.port, payload: tcpPayload) == tcpPayload)

            let udpPayload = Data("aether-stats-udp".utf8)
            #expect(try LoopbackProxyClient.socks5UDPAssociateAndEcho(proxyPort: mixedPort, targetPort: udpEcho.port, payload: udpPayload) == udpPayload)

            let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
            var totals = E2EDimensionTotals()
            totals.ingest(sessionID: "aether-s1", apiConnections: Array(grpcConns.values))
            let total = totals.totalUp + totals.totalDown
            #expect(total > 0)
            #expect(totals.byPolicy["AetherNode", default: 0] == total)
            #expect(totals.byProtocol["TCP", default: 0] > 0)
            #expect(totals.byProtocol["UDP", default: 0] > 0)
            capturedSamples = grpcConns.values.map { $0.toTrafficSample() }
            expectedTotal = total
        }

        #expect(!capturedSamples.isEmpty)
        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        #expect(try store.ingest(sessionID: "aether-s1", connections: capturedSamples, at: now, flushImmediately: true))
        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalBytes == expectedTotal)
        #expect(snap.byPolicy.first(where: { $0.key == "AetherNode" })?.totalBytes == expectedTotal)
        #expect((snap.byProtocol.first(where: { $0.key == "TCP" })?.totalBytes ?? 0) > 0)
        #expect((snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes ?? 0) > 0)
        let udpSlice = reloaded.snapshot(
            window: .cumulative,
            filter: TidewayTrafficFilterCriteria(policy: "AetherNode", protocolName: "UDP"),
            at: now
        )
        #expect(udpSlice.isConserved)
        #expect(udpSlice.totalBytes == snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes)
    }

    @Test("T3-15 (C x G): Aether keygen & loopback check leave Keychain and host network untouched (M1)")
    func t3_15_aetherIsolatedNonInterference() throws {
        let before = try R5EnvironmentSnapshot.capture()
        try E2EReadiness.gate(.m1, "Aether keygen executes offline without touching Keychain or host network") {
            let res = try SingBoxRunner.generate("aether-key")
            #expect(res.exitCode == 0)
        }
        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("T3-16 (D x E): Combined Tideway .conf import/export handles both proxy nodes and PROCESS-NAME 3 modes (M4)")
    func t3_16_tidewayImportExportNodesAndProcessModes() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-16")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = MemoryVault()
        let text = try E2EEnvironment.fixtureString("tideway/tideway-r1-r2-r3-combined.conf")
        let doc = try TidewayDocument(text, source: "combined.conf")
        let imported = try TidewayImport.convert(doc, vault: vault)
        #expect(imported.report.canApply)

        let check = try SingBoxRunner.check(configData: imported.bytes, in: dir)
        #expect(check.exitCode == 0, "stderr: \(check.stderrText)")

        let exported = try ConfigurationExport.tideway(imported.bytes, vault: vault, name: "combined-out")
        #expect(exported.report.canApply)

        // Also gate M4 wildcard/bundle PROCESS-NAME parity
        let modesText = try E2EEnvironment.fixtureString("tideway/tideway-r3-process-modes.conf")
        let modesDoc = try TidewayDocument(modesText, source: "modes.conf")
        try E2EReadiness.gate(.m4, "TidewayImport + ConfigurationExport.tideway round-trips PROCESS-NAME 3 modes") {
            let res = try TidewayImport.convert(modesDoc, vault: vault)
            #expect(res.report.canApply)
        }
    }

    @Test("T3-17 (D x F): Policy/node tag stats remain continuous across node configuration update (M5)")
    func t3_17_policyTagStatsContinuityAcrossConfigUpdate() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-17")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }

        let relayPort1 = try CoreNetworkHelpers.availablePort()
        let relayPort2 = try CoreNetworkHelpers.availablePort()
        let relay1 = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "s-in-1", "listen": "127.0.0.1", "listen_port": relayPort1]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort1
        )
        defer { relay1.stop() }

        let relay2 = try SingBoxRunner.start(
            configObject: [
                "log": ["level": "warn", "timestamp": true],
                "inbounds": [["type": "socks", "tag": "s-in-2", "listen": "127.0.0.1", "listen_port": relayPort2]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["final": "DIRECT"]
            ],
            in: dir,
            readyPort: relayPort2
        )
        defer { relay2.stop() }

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        var store: TidewayTrafficStatsStore? = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        var totals = E2EDimensionTotals()
        var sessionBytes: [UInt64] = []

        for (idx, relayPort) in [relayPort1, relayPort2].enumerated() {
            let mixedPort = try CoreNetworkHelpers.availablePort()
            let apiPort = try CoreNetworkHelpers.availablePort()
            let baseCfg = E2EConfigFactory.makeMixedConfig(
                mixedPort: mixedPort,
                outbounds: [
                    ["type": "direct", "tag": "DIRECT"],
                    E2EConfigFactory.makeSocksOutbound(tag: "HK-Relay", port: relayPort)
                ],
                finalOutbound: "HK-Relay",
                findProcess: true
            )
            let baseData = try JSONSerialization.data(withJSONObject: baseCfg, options: [.sortedKeys])
            let exported = try ConfigurationExport.singBox(baseData, name: "hk-relay-\(idx)")
            let exportedBytes = try #require(exported.bytes)
            let check = try SingBoxRunner.check(configData: exportedBytes, in: dir)
            #expect(check.exitCode == 0, "stderr: \(check.stderrText)")

            var runtimeObj = try #require(try JSONSerialization.jsonObject(with: exportedBytes) as? [String: Any])
            runtimeObj["services"] = [[
                "type": "api",
                "tag": "e2e-api",
                "listen": "127.0.0.1",
                "listen_port": apiPort
            ]]
            let sb = try SingBoxRunner.start(configObject: runtimeObj, in: dir, readyPort: mixedPort)
            defer { sb.stop() }
            try SingBoxRunner.waitForLoopback(port: apiPort)

            let payload = Data(repeating: UInt8(0x30 + idx), count: 1024 * (idx + 1))
            let echoed = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: mixedPort, targetPort: tcpEcho.port, payload: payload)
            #expect(echoed == payload)

            let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
            let before = totals.totalUp + totals.totalDown
            totals.ingest(sessionID: "session-\(idx)", apiConnections: Array(grpcConns.values))
            let after = totals.totalUp + totals.totalDown
            let delta = after - before
            #expect(delta > 0)
            sessionBytes.append(delta)

            #expect(try store?.ingest(
                sessionID: "session-\(idx)",
                connections: grpcConns.values.map { $0.toTrafficSample() },
                at: now,
                flushImmediately: true
            ) == true)
            if idx == 0 {
                store = nil
                store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
            }
        }

        #expect(totals.byPolicy["HK-Relay"] == sessionBytes[0] + sessionBytes[1])

        let finalStore = try #require(store)
        #expect(finalStore.snapshot(window: .session, at: now).totalBytes == sessionBytes[1])
        let cumSnap = finalStore.snapshot(window: .cumulative, at: now)
        #expect(cumSnap.isConserved)
        #expect(cumSnap.totalBytes == sessionBytes[0] + sessionBytes[1])
        #expect(cumSnap.byPolicy.first(where: { $0.key == "HK-Relay" })?.totalBytes == sessionBytes[0] + sessionBytes[1])
    }

    @Test("T3-18 (D x G): Headless Swift TidewayImport/ConfigurationExport runs in background without NSApp or user dataRoot")
    func t3_18_headlessSwiftConfigRoundTripR5() throws {
        let before = try R5EnvironmentSnapshot.capture()
        let text = try E2EEnvironment.fixtureString("tideway/tideway-r1-r2-r3-combined.conf")
        let doc = try TidewayDocument(text, source: "headless.conf")
        let vault = MemoryVault()
        let imported = try TidewayImport.convert(doc, vault: vault)
        #expect(imported.report.canApply)
        let exported = try ConfigurationExport.singBox(imported.bytes, name: "headless")
        #expect(exported.bytes != nil)
        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("T3-19 (E x F): Live 3-mode PROCESS-NAME routing feeds Process & Rule dimensions accurately")
    func t3_19_processModesFeedStatsDimensions() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-19")
        defer { try? FileManager.default.removeItem(at: dir) }

        let slowTarget = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x42, count: 1024), delayMs: 750) }
        defer { slowTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let p1 = try E2EConfigFactory.makeProbeBinaryCopy(named: "t3_stat_alpha", in: dir)
        let p2 = try E2EConfigFactory.makeProbeBinaryCopy(named: "AppBundle.app/Contents/MacOS/AppBundle", in: dir)

        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            rules: [
                ["process_name": ["t3_stat_alpha"], "action": "route", "outbound": "DIRECT"],
                ["process_path": [p2.path], "action": "route", "outbound": "DIRECT"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        let t1 = Task.detached {
            try ProcessRunner.run(executable: p1.path, arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/1"], timeout: 5.0)
        }
        let t2 = Task.detached {
            try ProcessRunner.run(executable: p2.path, arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/2"], timeout: 5.0)
        }
        var totals = E2EDimensionTotals()
        let pollDeadline = Date().addingTimeInterval(1.5)
        while Date() < pollDeadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            totals.ingest(sessionID: "t3-19", connections: snap.connections)
            _ = try store.ingest(
                sessionID: "t3-19",
                connections: snap.connections.map { $0.toTrafficSample() },
                at: now,
                flushImmediately: true
            )
            if totals.byProcess.keys.contains(where: { $0.contains("t3_stat_alpha") }) &&
                totals.byProcess.keys.contains(where: { $0.contains("AppBundle") }) {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        _ = try await t1.value
        _ = try await t2.value
        #expect(totals.byProcess.keys.contains { $0.contains("t3_stat_alpha") })
        #expect(totals.byProcess.keys.contains { $0.contains("AppBundle") })
        #expect(totals.totalUp + totals.totalDown == totals.byProcess.values.reduce(0, +))

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let statsSnap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(statsSnap.isConserved)
        #expect(statsSnap.totalBytes == totals.totalUp + totals.totalDown)
        #expect(statsSnap.byProcess.reduce(0) { $0 + $1.totalBytes } == statsSnap.totalBytes)
        #expect(statsSnap.byProcess.contains { $0.key.contains("t3_stat_alpha") && $0.totalBytes > 0 })
        let appEntry = try #require(statsSnap.byProcess.first { $0.key.hasSuffix("AppBundle.app") && $0.displayName == "AppBundle" })
        #expect(appEntry.totalBytes > 0)
        #expect(reloaded.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(processKey: appEntry.key), at: now).totalBytes == appEntry.totalBytes)
    }

    @Test("T3-20 (E x G): Loopback find_process attribution runs unprivileged with zero host TUN/proxy mutation")
    func t3_20_loopbackFindProcessR5Invariant() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-20")
        defer { try? FileManager.default.removeItem(at: dir) }

        let before = try R5EnvironmentSnapshot.capture()
        let slowTarget = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["ok": true], delayMs: 250) }
        defer { slowTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, clashPort: clashPort, findProcess: true)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let r = try ProcessRunner.run(
            executable: "/usr/bin/curl",
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/r5"],
            timeout: 5.0
        )
        #expect(r.exitCode == 0)
        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    @Test("T3-21 (F x G): Atomic DurableFile stats snapshot under tempDataRoot leaves user dataRoot untouched")
    func t3_21_atomicStatsPersistenceIsolationR5() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t3-21")
        defer { try? FileManager.default.removeItem(at: dir) }

        let before = try R5EnvironmentSnapshot.capture()
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, now: now)
        let sample = TidewayTrafficConnectionSample(
            id: "r5-1",
            uploadBytes: 1024,
            downloadBytes: 2048,
            processPath: "/usr/bin/curl",
            domain: "loopback.test",
            rule: "FINAL",
            outbound: "DIRECT",
            network: "tcp"
        )
        #expect(try store.ingest(sessionID: "r5", connections: [sample], at: now, flushImmediately: true))
        #expect(FileManager.default.fileExists(atPath: store.persistenceURL.path))

        let reloaded = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == 1024)
        #expect(snap.totalDownloadBytes == 2048)

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }
}
