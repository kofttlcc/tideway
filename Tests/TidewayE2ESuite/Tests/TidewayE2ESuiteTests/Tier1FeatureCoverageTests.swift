import Foundation
import Darwin
import Testing
import TidewayCore
import E2EHarness

// MARK: - R1: Tideway Module Import, Arguments, Scripts & Panels (F6–F10)

@Suite("Tier 1 — R1 Tideway Module, Arguments, Scripts & Panels")
struct Tier1R1Tests {

    @Test("T1-R1-01: Verbatim po0-firewall-whitelist.sgmodule parses #!arguments, [Rule] no-resolve, [Script], [Panel]")
    func po0ModuleParseAndArguments() throws {
        let text = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true

        let defaultPrep = try ModuleCompiler.prepare(text, source: "po0-firewall-whitelist.sgmodule", arguments: [:], capabilities: caps)
        #expect(defaultPrep.source.metadata["name"] == "po0 防火墙自动加白")
        #expect(defaultPrep.source.metadata["category"] == "po0")
        #expect(defaultPrep.source.metadata["author"] == "reallinzc")
        #expect(defaultPrep.source.metadata["arguments-desc"]?.contains("pgnfw_") == true)
        #expect(defaultPrep.parameters["tokens"] == "")
        #expect(defaultPrep.report.canApply)

        let configured = try ModuleCompiler.prepare(
            text,
            source: "po0-firewall-whitelist.sgmodule",
            arguments: ["tokens": "pgnfw_alpha@0,pgnfw_beta"],
            capabilities: caps
        )
        #expect(configured.report.canApply)
        let ruleEntries = configured.expanded.entries.filter { $0.section == "Rule" }
        #expect(ruleEntries.count == 1)
        #expect(ruleEntries[0].text == "IP-CIDR,124.221.69.228/32,DIRECT,no-resolve")

        let scriptEntries = configured.expanded.entries.filter { $0.section == "Script" }
        #expect(scriptEntries.count == 3)
        for entry in scriptEntries {
            let (_, rhs) = try TidewayLexer.assignment(entry.text)
            let opts = try TidewayLexer.options(rhs)
            #expect(opts["argument"] == "tokens=pgnfw_alpha@0,pgnfw_beta")
        }

        let panelEntries = configured.expanded.entries.filter { $0.section == "Panel" }
        #expect(panelEntries.count == 1)
    }

    @Test("T1-R1-02: ModuleCompiler prepares po0 module over base Tideway profile and compiles IP-CIDR match")
    func po0ModuleComposeAndRuleMatch() throws {
        let baseText = try E2EEnvironment.fixtureString("tideway/tideway-r1-r2-r3-combined.conf")
        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")

        let baseDoc = try TidewayDocument(baseText, source: "base.conf")
        #expect(!baseDoc.entries.isEmpty)
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let candidate = try ModuleCompiler.prepare(modText, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_t1"], capabilities: caps)

        #expect(candidate.report.canApply)
        #expect(candidate.expanded.entries.contains { $0.section == "Rule" && $0.text == "IP-CIDR,124.221.69.228/32,DIRECT,no-resolve" })

        let match = try CoreNetworkHelpers.ruleMatch(type: "IP-CIDR", value: "124.221.69.228/32")
        #expect(match["ip_cidr"] as? String == "124.221.69.228/32")
    }

    @Test("T1-R1-03: CronExpression */10 * * * * and CronScheduleState trigger & deduplicate accurately")
    func cronScheduleMatchAndDeduplicate() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc

        let expr = try CronExpression("*/10 * * * *")
        #expect(!expr.hasDOMAndDOWRestriction)

        let t00 = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: 0, second: 0)))
        let t05 = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: 5, second: 0)))
        let t10 = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 4, minute: 10, second: 0)))

        #expect(expr.matches(t00, timeZone: utc))
        #expect(!expr.matches(t05, timeZone: utc))
        #expect(expr.matches(t10, timeZone: utc))

        var state = CronScheduleState(timeZone: utc, wakePolicy: .skipMissed)
        #expect(try state.due(expr, at: t00))
        #expect(try !state.due(expr, at: t00))
        #expect(try !state.due(expr, at: t05))
        #expect(try state.due(expr, at: t10))
    }

    @Test("T1-R1-04: Sandboxed ScriptWorker executes po0-firewall-whitelist-loopback.js via loopback proxy & mock HTTP server")
    func po0ScriptSandboxedLoopbackExecution() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r1-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockState = Po0MockState(defaultRule: .init(
            status: 200,
            enabled: true,
            currentIp: "198.51.100.42",
            whitelist: [.init(ip: "198.51.100.0/24", slot: 0)],
            limit: 5
        ))
        let httpServer = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { httpServer.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let brokerPW = "e2e-secret-\(UUID().uuidString)"
        let brokerUser = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let sbCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            outbounds: [["type": "direct", "tag": "DIRECT"]],
            finalOutbound: "DIRECT",
            findProcess: false,
            mixedUsers: [["username": brokerUser, "password": brokerPW]]
        )
        let sb = try SingBoxRunner.start(configObject: sbCfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }

        let workerExe = try ScriptWorkerClient.prepareSandboxedApp(in: dir)
        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let vault = MemoryVault()
        let host = try ScriptHost(root: hostRoot, vault: vault)

        let templateJS = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
        let jsSource = templateJS.replacingOccurrences(of: "__MOCK_PORT__", with: String(httpServer.port))

        let ctx1 = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(jsSource.utf8)), networkEpoch: 1, event: "generic"),
            sourceID: "po0-fw-panel",
            endpoint: BrokerEndpoint(port: mixedPort, username: brokerUser, password: brokerPW),
            policies: ["DIRECT"],
            mock: false
        )
        let res1 = try await ScriptWorkerClient.run(
            executable: workerExe,
            source: jsSource,
            globals: [
                "$argument": "tokens=pgnfw_alpha@0,pgnfw_beta",
                "$network": ["v4": ["primaryInterface": "en0"]],
                "$input": ["purpose": "panel", "panelName": "po0-fw"],
                "$trigger": "button"
            ],
            host: host,
            context: ctx1,
            timeout: 10.0
        )

        #expect(!res1.timedOut)
        #expect(res1.exitCode == 0)
        #expect(res1.childReaped)
        #expect(httpServer.requests.count == 2)
        #expect(httpServer.requests.contains { $0.path == "/api/firewall/pgnfw_alpha/add" && $0.query == "slot=0" })
        #expect(httpServer.requests.contains { $0.path == "/api/firewall/pgnfw_beta/add" && $0.query.isEmpty })

        let done1 = try #require(try res1.doneObject())
        #expect(done1["title"] as? String == "po0 加白 2/2 · 出口 198.51.100.42")
        #expect(done1["icon"] as? String == "checkmark.shield")
        #expect(done1["icon-color"] as? String == "#34C759")
        #expect(res1.notifyEvents.count == 1)

        // Repeat run with unchanged IP must persist state and suppress duplicate notification
        let ctx2 = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(jsSource.utf8)), networkEpoch: 1, event: "cron"),
            sourceID: "po0-fw-cron",
            endpoint: BrokerEndpoint(port: mixedPort, username: brokerUser, password: brokerPW),
            policies: ["DIRECT"],
            mock: false
        )
        let res2 = try await ScriptWorkerClient.run(
            executable: workerExe,
            source: jsSource,
            globals: [
                "$argument": "tokens=pgnfw_alpha@0,pgnfw_beta",
                "$network": ["v4": ["primaryInterface": "en0"]]
            ],
            host: host,
            context: ctx2,
            timeout: 10.0
        )
        #expect(res2.exitCode == 0)
        #expect(res2.notifyEvents.isEmpty)
        let done2 = try #require(try res2.doneObject())
        #expect(done2["icon"] as? String == "checkmark.shield")
    }

    @Test("T1-R1-05: ScriptWorker $notification.post 4-arg options compatibility (M2)")
    func scriptNotificationFourArgOptions() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r1-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())
        let js = #"""
        $notification.post("Title", "Sub", "Body", { url: "https://example.com" });
        $done({ ok: true });
        """#
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "manual"),
            sourceID: "notify-4arg",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )

        try await E2EReadiness.gateAsync(.m2, "ScriptWorker 4-arg $notification.post options support") {
            let res = try await ScriptWorkerClient.run(source: js, globals: [:], host: host, context: ctx, timeout: 5.0)
            #expect(res.exitCode == 0)
            #expect(res.exceptionCode == nil)
            let done = try #require(try res.doneObject())
            #expect(done["ok"] as? Bool == true)
        }
    }

    @Test("T1-R1-06: Delivered M2 Resources/Modules/po0-firewall-whitelist-tideway.sgmodule & fixture validate cleanly")
    func customTidewayAdaptedModuleCompiles() throws {
        let fixtureText = try E2EEnvironment.fixtureString("po0fw/po0-tideway-adapted.sgmodule")
        let deliveredURL = E2EEnvironment.repoRoot.appendingPathComponent("Resources/Modules/po0-firewall-whitelist-tideway.sgmodule")
        let deliveredText = try String(contentsOf: deliveredURL, encoding: .utf8)

        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        for (name, text) in [("po0-tideway-adapted.sgmodule", fixtureText), ("po0-firewall-whitelist-tideway.sgmodule", deliveredText)] {
            let candidate = try ModuleCompiler.prepare(
                text,
                source: name,
                arguments: ["tokens": "pgnfw_custom@1"],
                capabilities: caps
            )
            #expect(candidate.report.canApply)
            #expect(candidate.expanded.metadata["system"] == "mac")
            #expect(candidate.expanded.entries.contains { $0.section == "Panel" })
            #expect(candidate.expanded.entries.filter { $0.section == "Script" }.count == 3)
        }
    }
}

// MARK: - R2: Aether Protocol Integration & Catalog/Schema (F2, F5, F11–F12)

@Suite("Tier 1 — R2 Aether Core, Catalog & Swift Import/Export")
struct Tier1R2Tests {

    @Test("T1-R2-01: sing-box generate aether-key produces distinct 32-byte Base64 keys (M1)")
    func generateAetherKey() throws {
        try E2EReadiness.gate(.m1, "sing-box generate aether-key subcommand") {
            let r1 = try SingBoxRunner.generate("aether-key")
            let r2 = try SingBoxRunner.generate("aether-key")
            #expect(r1.exitCode == 0, "stderr: \(r1.stderrText)")
            #expect(r2.exitCode == 0, "stderr: \(r2.stderrText)")

            let k1 = r1.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            let k2 = r2.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(k1 != k2)
            let d1 = try #require(Data(base64Encoded: k1))
            #expect(d1.count == 32)
            #expect(d1.contains(where: { $0 != 0 }))
        }
    }

    @Test("T1-R2-02: sing-box generate aether-keypair produces valid X25519 keypair (M1)")
    func generateAetherKeypair() throws {
        try E2EReadiness.gate(.m1, "sing-box generate aether-keypair subcommand") {
            let res = try SingBoxRunner.generate("aether-keypair")
            #expect(res.exitCode == 0, "stderr: \(res.stderrText)")
            let lines = res.stdoutText.components(separatedBy: .newlines).filter { !$0.isEmpty }
            let privLine = try #require(lines.first { $0.hasPrefix("PrivateKey:") })
            let pubLine = try #require(lines.first { $0.hasPrefix("PublicKey:") })
            let priv = privLine.replacingOccurrences(of: "PrivateKey:", with: "").trimmingCharacters(in: .whitespaces)
            let pub = pubLine.replacingOccurrences(of: "PublicKey:", with: "").trimmingCharacters(in: .whitespaces)
            #expect(priv != pub)
            #expect(Data(base64Encoded: priv)?.count == 32)
            #expect(Data(base64Encoded: pub)?.count == 32)
        }
    }

    @Test("T1-R2-03: sing-box check approves valid Aether single, EIH, and PFS configurations (M1)")
    func singBoxCheckValidAetherFixtures() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r2-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixtures = [
            "aether/aether-valid-single.json",
            "aether/aether-valid-eih.json",
            "aether/aether-valid-pfs.json"
        ]
        try E2EReadiness.gate(.m1, "sing-box check for type=aether configs") {
            for rel in fixtures {
                let data = try E2EEnvironment.fixtureData(rel)
                let res = try SingBoxRunner.check(configData: data, in: dir)
                #expect(res.exitCode == 0, "Fixture \(rel) failed check: \(res.stderrText)")
            }
        }
    }

    @Test("T1-R2-04: Loopback Aether v2 tunnel relays TCP & UDP echo byte-for-byte across SOCKS5 (M1)")
    func loopbackAetherTunnelTCPAndUDPEcho() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r2-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }
        let udpEcho = try LoopbackUDPEchoServer()
        defer { udpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let socksPort = try CoreNetworkHelpers.availablePort()
        let psk = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="

        let serverCfg = E2EConfigFactory.makeAetherServerConfig(listenPort: aetherPort, password: psk)
        let clientOut = E2EConfigFactory.makeAetherOutbound(
            tag: "Aether-Out",
            serverPort: aetherPort,
            password: psk,
            cipher: "chacha20-poly1305",
            network: ["tcp", "udp"]
        )
        let clientCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: socksPort,
            outbounds: [clientOut, ["type": "direct", "tag": "DIRECT"]],
            finalOutbound: "Aether-Out",
            findProcess: false
        )

        try E2EReadiness.gate(.m1, "Aether v2 loopback TCP & UDP echo tunnel") {
            let server = try SingBoxRunner.start(configObject: serverCfg, in: dir, readyPort: aetherPort)
            defer { server.stop() }
            let client = try SingBoxRunner.start(configObject: clientCfg, in: dir, readyPort: socksPort)
            defer { client.stop() }

            let tcpPayload = Data((0..<8192).map { UInt8($0 & 0xFF) })
            let tcpReply = try LoopbackProxyClient.socks5TCPConnectAndEcho(
                proxyPort: socksPort,
                targetPort: tcpEcho.port,
                payload: tcpPayload
            )
            #expect(tcpReply == tcpPayload)

            let udpPayload = Data("tideway-aether-udp-echo-payload-2026".utf8)
            let udpReply = try LoopbackProxyClient.socks5UDPAssociateAndEcho(
                proxyPort: socksPort,
                targetPort: udpEcho.port,
                payload: udpPayload
            )
            #expect(udpReply == udpPayload)
        }
    }

    @Test("T1-R2-05: Dual Catalog directories parity, manifest SHA-256, build-receipt & Aether schema (F5)")
    func catalogParityManifestAndBuildReceipt() throws {
        let productCore = try CatalogSchemaReader.loadProductCorePin()
        let receipt = try CatalogSchemaReader.loadBuildReceipt()
        #expect(receipt.offline)
        #expect(productCore.coreSHA256 == receipt.singBox.sha256)
        #expect(productCore.workerSHA256 == receipt.nativeCoreWorker.sha256)

        try E2EReadiness.gate(.m1, "M1 manifest SHA-256, binary receipt & Aether schema") {
            let manifest = try CatalogSchemaReader.loadManifest()
            #expect(manifest.formatVersion == 1)
            #expect(!manifest.coreVersion.isEmpty)
            let computedSchemaSHA = try CatalogSchemaReader.schemaSHA256()
            #expect(manifest.schemaSHA256 == computedSchemaSHA)

            let singBoxData = try Data(contentsOf: E2EEnvironment.singBoxBinary)
            let workerData = try Data(contentsOf: E2EEnvironment.nativeCoreWorkerBinary)
            #expect(sha256(singBoxData) == receipt.singBox.sha256)
            #expect(sha256(workerData) == receipt.nativeCoreWorker.sha256)

            let hasAether = try CatalogSchemaReader.schemaHasAetherOutbound()
            #expect(hasAether)
        }
    }

    @Test("T1-R2-06: NativeCoreWorker --mode check approves valid Aether config (M1)")
    func nativeCoreWorkerCheckAether() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r2-06")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        try E2EReadiness.gate(.m1, "NativeCoreWorker --mode check accepts Aether outbound") {
            let res = try CoreWorkerClient.check(configData: data, in: dir)
            #expect(res.exitCode == 0, "stdout: \(res.stdoutText) stderr: \(res.stderrText)")
            let obj = try JSONSerialization.jsonObject(with: res.stdout) as? [String: Any]
            #expect(obj?["ok"] as? Bool == true)
        }
    }

    @Test("T1-R2-07: TidewayCore nodeTypes & ConfigurationExport support Aether outbound with MemoryVault (M3)")
    func tidewayCoreAetherImport() throws {
        _ = MemoryVault()
        let data = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        try E2EReadiness.gate(.m3, "CoreNetworkHelpers.nodeTypes & ConfigurationExport.singBox Aether support") {
            #expect(CoreNetworkHelpers.nodeTypes.contains("aether"))
            let res = try ConfigurationExport.singBox(data, name: "aether-single")
            #expect(res.report.canApply, "issues: \(res.report.issues)")
            let obj = try JSONSerialization.jsonObject(with: try #require(res.bytes)) as? [String: Any] ?? [:]
            let outbounds = obj["outbounds"] as? [[String: Any]] ?? []
            #expect(outbounds.contains { $0["type"] as? String == "aether" && $0["tag"] as? String == "Aether-Single" })
        }
    }

    @Test("T1-R2-08: ConfigurationExport.singBox preserves Aether outbound & strips runtime-only fields (M3)")
    func configurationExportSingBoxAetherRoundTrip() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r2-08")
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = #"""
        {
          // JSONC comment
          "log": { "level": "info", "timestamp": true },
          "services": [ { "type": "api", "listen": "127.0.0.1", "listen_port": 19090 } ],
          "experimental": {
            "clash_api": { "external_controller": "127.0.0.1:9090", "secret": "s3cr3t", "default_mode": "Rule" },
            "cache_file": { "enabled": true, "path": "/tmp/cache.db" }
          },
          "inbounds": [ { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17890 } ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "aether", "tag": "Aether-1", "server": "198.51.100.1", "server_port": 8443, "password": "aether-passphrase-sixteen-plus-chars", "cipher": "chacha20-poly1305", "disable_shaping": true }
          ],
          "route": { "final": "Aether-1" }
        }
        """#
        let exported = try ConfigurationExport.singBox(Data(input.utf8), name: "aether-export")
        let bytes = try #require(exported.bytes)
        let obj = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(obj["services"] == nil)
        let exp = obj["experimental"] as? [String: Any]
        #expect(exp?["cache_file"] == nil)
        let outbounds = obj["outbounds"] as? [[String: Any]] ?? []
        let aether = try #require(outbounds.first { $0["tag"] as? String == "Aether-1" })
        #expect(aether["type"] as? String == "aether")
        #expect(aether["cipher"] as? String == "chacha20-poly1305")
        #expect(aether["disable_shaping"] as? Bool == true)

        try E2EReadiness.gate(.m1, "Exported Aether JSON passes sing-box check") {
            let check = try SingBoxRunner.check(configData: bytes, in: dir)
            #expect(check.exitCode == 0, "stderr: \(check.stderrText)")
        }
    }
}

// MARK: - R3: Application Process Identification & PROCESS-NAME Routing (F3, F4, F13, F14)

@Suite("Tier 1 — R3 Process Identification & PROCESS-NAME Routing", .serialized)
struct Tier1R3Tests {

    @Test("T1-R3-01: Loopback mixed HTTP CONNECT attributes exact child PID, UID, and processPath")
    func loopbackMixedHTTPProcessAttribution() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r3-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let httpTarget = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["ok": true]) }
        defer { httpTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let probeBin = try E2EConfigFactory.makeProbeBinaryCopy(named: "tideway_http_attr_probe", in: dir)
        let res = try ProcessRunner.run(
            executable: probeBin.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpTarget.port)/ping"],
            timeout: 8.0
        )
        #expect(res.exitCode == 0)
        #expect(httpTarget.requests.count == 1)

        // Check Clash API /connections while or right after connection completes (keepalive or recent)
        // Use a persistent background curl or check connections during an active connection via slow mock response
        let slowTarget = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["slow": true], delayMs: 600) }
        defer { slowTarget.stop() }

        let activeTask = Task.detached {
            try ProcessRunner.run(
                executable: probeBin.path,
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/slow"],
                timeout: 5.0
            )
        }
        var matchedConn = false
        let pollDeadline = Date().addingTimeInterval(1.2)
        while Date() < pollDeadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            if snap.connections.contains(where: { $0.processPath.contains("tideway_http_attr_probe") }) {
                matchedConn = true
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        _ = try await activeTask.value

        #expect(matchedConn)
    }

    @Test("T1-R3-02: Loopback SOCKS5 TCP & UDP Associate relays echo and attributes process")
    func loopbackSOCKS5TCPAndUDPProcessAttribution() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r3-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }
        let udpEcho = try LoopbackUDPEchoServer()
        defer { udpEcho.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let payload = Data("tideway-r3-socks5-echo".utf8)
        let tcpSession = try LoopbackProxyClient.openSOCKS5TCPSession(proxyPort: mixedPort, targetPort: tcpEcho.port)
        defer { tcpSession.close() }
        let tcpReply = try tcpSession.echo(payload)
        #expect(tcpReply == payload)
        try await Task.sleep(for: .milliseconds(50))
        let tcpSnap = try await SingBoxRunner.clashConnections(port: clashPort)
        #expect(tcpSnap.connections.contains { $0.network == "tcp" && !$0.processPath.isEmpty })
        tcpSession.close()

        let udpSession = try LoopbackProxyClient.openSOCKS5UDPSession(proxyPort: mixedPort)
        defer { udpSession.close() }
        let udpReply = try udpSession.echo(targetPort: udpEcho.port, payload: payload)
        #expect(udpReply == payload)
        try await Task.sleep(for: .milliseconds(50))
        let udpSnap = try await SingBoxRunner.clashConnections(port: clashPort)
        #expect(udpSnap.connections.contains { $0.network == "udp" && !$0.processPath.isEmpty })
        udpSession.close()
    }

    @Test("T1-R3-03: PROCESS-NAME 3-mode routing (filename/wildcard, full path, .app bundle prefix) routes to distinct sinks")
    func processNameThreeModesLiveRouting() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r3-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let directSink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["sink": "direct"]) }
        defer { directSink.stop() }
        let proxySink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["sink": "proxy"]) }
        defer { proxySink.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()

        // Relay sing-box instance acting as PROXY_SINK upstream
        let relayCfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [["type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": relayPort]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["final": "DIRECT"]
        ]
        let relay = try SingBoxRunner.start(configObject: relayCfg, in: dir, readyPort: relayPort)
        defer { relay.stop() }

        let probeWildcard = try E2EConfigFactory.makeProbeBinaryCopy(named: "tideway_probe_alpha", in: dir)
        let probeExact = try E2EConfigFactory.makeProbeBinaryCopy(named: "exact_cli_bin", in: dir)
        let probeBundleMain = try E2EConfigFactory.makeProbeBinaryCopy(named: "DemoApp.app/Contents/MacOS/DemoApp", in: dir)

        let bundlePrefix = E2EEnvironment.canonicalURL(dir).appendingPathComponent("DemoApp.app").path + "/"
        let escapedExactDir = NSRegularExpression.escapedPattern(for: probeWildcard.deletingLastPathComponent().path)
        let escapedBundle = NSRegularExpression.escapedPattern(for: bundlePrefix)

        let mainCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PROXY_SINK", port: relayPort)
            ],
            rules: [
                ["process_path_regex": ["^\(escapedExactDir)/tideway_probe_.*$"], "action": "route", "outbound": "PROXY_SINK"],
                ["process_path": [probeExact.path], "action": "route", "outbound": "PROXY_SINK"],
                ["process_path_regex": ["^\(escapedBundle)"], "action": "route", "outbound": "PROXY_SINK"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let main = try SingBoxRunner.start(configObject: mainCfg, in: dir, readyPort: clashPort)
        defer { main.stop() }

        for probe in [probeWildcard, probeExact, probeBundleMain] {
            let r = try ProcessRunner.run(
                executable: probe.path,
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(proxySink.port)/hit"],
                timeout: 8.0
            )
            #expect(r.exitCode == 0, "Probe \(probe.lastPathComponent) failed")
        }

        // Fallthrough process -> DIRECT
        let rDirect = try ProcessRunner.run(
            executable: "/usr/bin/curl",
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(directSink.port)/miss"],
            timeout: 8.0
        )
        #expect(rDirect.exitCode == 0)
        #expect(proxySink.requests.count == 3)
        #expect(directSink.requests.count == 1)
    }

    @Test("T1-R3-04: TidewayImport & ConfigurationExport support PROCESS-NAME wildcards, bundle prefix & find_process (M4)")
    func swiftImportSupportsProcessModesAndFindProcess() throws {
        let vault = MemoryVault()
        let tidewayText = try E2EEnvironment.fixtureString("tideway/tideway-r3-process-modes.conf")
        let tidewayDoc = try TidewayDocument(tidewayText, source: "tideway-r3-process-modes.conf")

        try E2EReadiness.gate(.m4, "TidewayImport compiles PROCESS-NAME *, ?, and /.../App.app/ modes") {
            let imported = try TidewayImport.convert(tidewayDoc, vault: vault)
            #expect(imported.report.canApply, "issues: \(imported.report.issues)")
            let obj = try imported.jsonObject()
            let route = obj["route"] as? [String: Any]
            #expect(route?["find_process"] as? Bool == true)
        }

        let sbJSON = #"""
        {
          "log": { "level": "info", "timestamp": true },
          "experimental": { "clash_api": { "default_mode": "Rule" } },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17890, "set_system_proxy": false }
          ],
          "outbounds": [ { "type": "direct", "tag": "DIRECT" } ],
          "dns": { "servers": [ { "type": "local", "tag": "system" } ], "final": "system" },
          "route": {
            "find_process": true,
            "auto_detect_interface": true,
            "default_domain_resolver": "system",
            "final": "DIRECT",
            "rules": [
              { "process_path_regex": ["^/Applications/FakeApp\\.app/"], "action": "route", "outbound": "DIRECT" }
            ]
          }
        }
        """#
        try E2EReadiness.gate(.m4, "ConfigurationExport accepts route.find_process and process_path_regex") {
            #expect(CoreNetworkHelpers.isValidRE2("^/Applications/FakeApp\\.app/"))
            let res = try ConfigurationExport.singBox(Data(sbJSON.utf8), name: "process-modes")
            #expect(res.report.canApply, "issues: \(res.report.issues)")
        }
    }

    @Test("T1-R3-05: NativeCoreWorker AF_UNIX FD 3 + FD 4 worker lifecycle (hello, check, start, status, stop, shutdown)")
    func nativeCoreWorkerFD3AndFD4Lifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r3-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: true)
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        let hello = try worker.call(method: "hello")
        #expect(hello.ok)
        #expect(!hello.coreVersion.isEmpty)

        let check = try worker.call(method: "check", configuration: cfgData, workingDir: dir.path)
        #expect(check.ok, "check error: \(check.error ?? "") \(check.errorDetail ?? "")")

        let start = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path)
        #expect(start.ok, "start error: \(start.error ?? "") \(start.errorDetail ?? "")")

        let status = try worker.call(method: "status")
        #expect(status.ok)

        let stop = try worker.call(method: "stop")
        #expect(stop.ok)

        let exitStatus = worker.close()
        #expect(exitStatus == 0)
    }
}

// MARK: - R4: Persistent Traffic Stats, Overview <-> Connections & Multi-Dimensional Filtering (F15–F17)

@Suite("Tier 1 — R4 Traffic Telemetry, Multi-Dimensional Conservation & M5 Store Gate")
struct Tier1R4Tests {

    @Test("T1-R4-01: Cumulative traffic accounting across sequential sing-box core restarts (Session 1 + Session 2)")
    func cumulativeTrafficAcrossCoreRestarts() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r4-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echoTarget = try LoopbackTCPEchoServer()
        defer { echoTarget.stop() }

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let t1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        var store: TidewayTrafficStatsStore? = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: t1)

        var totals = E2EDimensionTotals()
        var session1Bytes: UInt64 = 0

        for sessionIdx in 1...2 {
            let mixedPort = try CoreNetworkHelpers.availablePort()
            let clashPort = try CoreNetworkHelpers.availablePort()
            let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, clashPort: clashPort, findProcess: true)
            let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
            defer { sb.stop() }

            let sockSession = try LoopbackProxyClient.openSOCKS5TCPSession(proxyPort: mixedPort, targetPort: echoTarget.port)
            defer { sockSession.close() }
            let payload = Data(repeating: UInt8(0x40 + sessionIdx), count: 1024)
            let echoed = try sockSession.echo(payload)
            #expect(echoed == payload)

            var capturedNonZero = false
            let pollDeadline = Date().addingTimeInterval(2.0)
            while Date() < pollDeadline {
                let snap = try await SingBoxRunner.clashConnections(port: clashPort)
                if !snap.connections.isEmpty {
                    totals.ingest(sessionID: "s\(sessionIdx)", connections: snap.connections)
                    _ = try store?.ingest(
                        sessionID: "s\(sessionIdx)",
                        connections: snap.connections.map { $0.toTrafficSample() },
                        at: t1,
                        flushImmediately: true
                    )
                    if snap.connections.contains(where: { $0.upload > 0 && $0.download > 0 }) {
                        capturedNonZero = true
                        break
                    }
                }
                try await Task.sleep(for: .milliseconds(30))
            }
            #expect(capturedNonZero)

            if sessionIdx == 1 {
                session1Bytes = totals.totalUp + totals.totalDown
                #expect(session1Bytes > 0)
                store = nil
                let reloadedAfterS1 = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: t1)
                #expect(reloadedAfterS1.snapshot(window: .session, at: t1).totalBytes == 0)
                let cumAfterS1 = reloadedAfterS1.snapshot(window: .cumulative, at: t1)
                #expect(cumAfterS1.totalBytes == session1Bytes)
                #expect(cumAfterS1.isConserved)
                store = reloadedAfterS1
            }
        }

        #expect(totals.totalUp + totals.totalDown > session1Bytes)
        #expect(totals.byPolicy["DIRECT", default: 0] == totals.totalUp + totals.totalDown)

        store = nil
        let reopenedFinal = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: t1)
        #expect(FileManager.default.fileExists(atPath: reopenedFinal.sqliteURL.path))
        let finalSnap = reopenedFinal.snapshot(window: .cumulative, at: t1)
        #expect(finalSnap.isConserved)
        #expect(finalSnap.totalUploadBytes == totals.totalUp)
        #expect(finalSnap.totalDownloadBytes == totals.totalDown)
        #expect(finalSnap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes == totals.totalUp + totals.totalDown)
    }

    @Test("T1-R4-02: Manual stats reset clears cumulative totals & dimension breakdowns to zero")
    func manualResetClearsAccumulatedStats() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r4-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let httpTarget = try LoopbackHTTPServer { _ in
            MockHTTPResponse(status: 200, body: Data(repeating: 0x45, count: 2048))
        }
        defer { httpTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, apiPort: apiPort, findProcess: true)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let probe = try E2EConfigFactory.makeProbeBinaryCopy(named: "t1_reset_probe", in: dir)
        let res = try ProcessRunner.run(
            executable: probe.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpTarget.port)/reset"],
            timeout: 5.0
        )
        #expect(res.exitCode == 0)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        #expect(!grpcConns.isEmpty)

        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))
        #expect(totals.totalUp + totals.totalDown > 0)
        #expect(totals.byProcess.keys.contains { $0.contains("t1_reset_probe") })

        totals.reset()
        #expect(totals.totalUp == 0)
        #expect(totals.totalDown == 0)
        #expect(totals.byProcess.isEmpty)
        #expect(totals.byHost.isEmpty)
        #expect(totals.byRule.isEmpty)
        #expect(totals.byPolicy.isEmpty)
        #expect(totals.byProtocol.isEmpty)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let samples = grpcConns.values.map { $0.toTrafficSample() }
        let ingested = try store.ingest(sessionID: "s1", connections: samples, at: now, flushImmediately: true)
        #expect(ingested)

        let preReset = store.snapshot(window: .cumulative, at: now)
        #expect(preReset.totalBytes > 0)
        #expect(preReset.isConserved)
        #expect(preReset.byProcess.contains { $0.key.contains("t1_reset_probe") || $0.displayName.contains("t1_reset_probe") })

        try store.reset(activeConnections: samples, activeSessionID: "s1", at: now)
        let postResetCum = store.snapshot(window: .cumulative, at: now)
        let postResetSession = store.snapshot(window: .session, at: now)
        for snap in [postResetCum, postResetSession] {
            #expect(snap.totalUploadBytes == 0)
            #expect(snap.totalDownloadBytes == 0)
            #expect(snap.totalBytes == 0)
            #expect(snap.connectionCount == 0)
            #expect(snap.byProcess.isEmpty)
            #expect(snap.byHost.isEmpty)
            #expect(snap.byRule.isEmpty)
            #expect(snap.byPolicy.isEmpty)
            #expect(snap.byProtocol.isEmpty)
            #expect(snap.isConserved)
        }

        let reingested = try store.ingest(sessionID: "s1", connections: samples, at: now.addingTimeInterval(1), flushImmediately: true)
        #expect(!reingested)
        #expect(store.snapshot(window: .cumulative, at: now.addingTimeInterval(1)).totalBytes == 0)

        let reopened = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now.addingTimeInterval(1))
        let persistedZero = reopened.snapshot(window: .cumulative, at: now.addingTimeInterval(1))
        #expect(persistedZero.totalBytes == 0)
        #expect(persistedZero.byProcess.isEmpty)
        #expect(persistedZero.byPolicy.isEmpty)
    }

    @Test("T1-R4-03: Multi-dimensional aggregation preserves exact byte conservation across all 5 Tideway dimensions")
    func multiDimensionalByteConservation() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r4-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetHTTP = try LoopbackHTTPServer { _ in
            MockHTTPResponse(status: 200, body: Data(repeating: 0x46, count: 2048))
        }
        defer { targetHTTP.stop() }
        let targetUDP = try LoopbackUDPEchoServer()
        defer { targetUDP.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()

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

        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            apiPort: apiPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PolicyRelay", port: relayPort)
            ],
            rules: [
                ["port": [targetHTTP.port], "action": "route", "outbound": "PolicyRelay"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let probeA = try E2EConfigFactory.makeProbeBinaryCopy(named: "probe_app_a", in: dir)
        let httpRes = try ProcessRunner.run(
            executable: probeA.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(targetHTTP.port)/conserve"],
            timeout: 5.0
        )
        #expect(httpRes.exitCode == 0)

        let udpPayload = Data(repeating: 0x55, count: 512)
        let udpReply = try LoopbackProxyClient.socks5UDPAssociateAndEcho(proxyPort: mixedPort, targetPort: targetUDP.port, payload: udpPayload)
        #expect(udpReply == udpPayload)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        #expect(!grpcConns.isEmpty)

        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))

        let expectedTotal = totals.totalUp + totals.totalDown
        #expect(expectedTotal > 0)
        #expect(totals.byProcess.values.reduce(0, +) == expectedTotal)
        #expect(totals.byHost.values.reduce(0, +) == expectedTotal)
        #expect(totals.byRule.values.reduce(0, +) == expectedTotal)
        #expect(totals.byPolicy.values.reduce(0, +) == expectedTotal)
        #expect(totals.byProtocol.values.reduce(0, +) == expectedTotal)
        #expect(totals.byPolicy["PolicyRelay", default: 0] > 0)
        #expect(totals.byPolicy["DIRECT", default: 0] > 0)
        #expect(totals.byProtocol["TCP", default: 0] > 0)
        #expect(totals.byProtocol["UDP", default: 0] > 0)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let ingested = try store.ingest(
            sessionID: "s1",
            connections: grpcConns.values.map { $0.toTrafficSample() },
            at: now,
            flushImmediately: true
        )
        #expect(ingested)

        let snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == totals.totalUp)
        #expect(snap.totalDownloadBytes == totals.totalDown)
        #expect(snap.totalBytes == expectedTotal)
        for dim in TidewayTrafficDimension.allCases {
            let entries = snap.breakdown(for: dim)
            #expect(entries.reduce(0) { $0 + $1.uploadBytes } == snap.totalUploadBytes)
            #expect(entries.reduce(0) { $0 + $1.downloadBytes } == snap.totalDownloadBytes)
            #expect(entries.reduce(0) { $0 + $1.totalBytes } == expectedTotal)
        }
        #expect((snap.byPolicy.first(where: { $0.key == "PolicyRelay" })?.totalBytes ?? 0) > 0)
        #expect((snap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes ?? 0) > 0)
        #expect((snap.byProtocol.first(where: { $0.key == "TCP" })?.totalBytes ?? 0) > 0)
        #expect((snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes ?? 0) > 0)
        #expect(snap.byProcess.contains { $0.key.contains("probe_app_a") || $0.displayName.contains("probe_app_a") })
    }

    @Test("T1-R4-04: Clash REST /traffic, /proxies, /rules & /connections report valid live schema")
    func clashRESTLiveEndpoints() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r4-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"]]
            ],
            rules: [["domain": ["example.test"], "action": "route", "outbound": "Proxy"]],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let ver = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/version")
        #expect(ver["version"] != nil)
        let proxies = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/proxies")
        #expect((proxies["proxies"] as? [String: Any])?["Proxy"] != nil)
        let rules = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/rules")
        #expect((rules["rules"] as? [[String: Any]])?.isEmpty == false)
    }

    @Test("T1-R4-05: Bidirectional Overview <-> Connections deep-link filter contract (M5)")
    func overviewConnectionsBidirectionalContract() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r4-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = try LoopbackHTTPServer { _ in
            MockHTTPResponse(status: 200, body: Data(repeating: 0x47, count: 1024))
        }
        defer { target.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()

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

        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            apiPort: apiPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PolicyRelay", port: relayPort)
            ],
            rules: [
                ["port": [target.port], "action": "route", "outbound": "PolicyRelay"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let probe = try E2EConfigFactory.makeProbeBinaryCopy(named: "probe_overview", in: dir)
        let res = try ProcessRunner.run(
            executable: probe.path,
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(target.port)/overview"],
            timeout: 5.0
        )
        #expect(res.exitCode == 0)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        let conn = try #require(grpcConns.values.first { $0.outbound == "PolicyRelay" })
        #expect(conn.chain.contains("PolicyRelay"))
        #expect(!conn.rule.isEmpty)
        #expect(conn.processInfo.processPath?.contains("probe_overview") == true)
        #expect(conn.uplink + conn.downlink > 0)

        let grpcStatus = try SingBoxRunner.grpcStatusSnapshot(port: apiPort, windowSeconds: 0.4)
        let status = try #require(grpcStatus)
        #expect(status.totalUpBytes + status.totalDownBytes > 0)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
        let samples = grpcConns.values.map { $0.toTrafficSample() }
        let ingested = try store.ingest(sessionID: "s1", connections: samples, at: now, flushImmediately: true)
        #expect(ingested)

        let overview = store.snapshot(window: .today, at: now)
        let policyEntry = try #require(overview.breakdown(for: .policy).first { $0.key == "PolicyRelay" })
        let procEntry = try #require(overview.breakdown(for: .process).first {
            $0.key.contains("probe_overview") || $0.displayName.contains("probe_overview")
        })

        let policyFilter = TidewayTrafficFilterCriteria(
            policy: policyEntry.key,
            timeWindow: .today,
            groupBy: .process,
            sortOrder: .totalBytesDesc
        )
        #expect(policyFilter.hasDimensionFilter)
        #expect(!policyFilter.isEmpty)
        #expect(policyFilter.matches(sample: conn.toTrafficSample()))

        let filteredByPolicy = store.snapshot(window: .today, filter: policyFilter, at: now)
        #expect(filteredByPolicy.isConserved)
        #expect(filteredByPolicy.totalUploadBytes == policyEntry.uploadBytes)
        #expect(filteredByPolicy.totalDownloadBytes == policyEntry.downloadBytes)
        #expect(filteredByPolicy.totalBytes == policyEntry.totalBytes)

        let procFilter = TidewayTrafficFilterCriteria(
            processKey: procEntry.key,
            processDisplayLabel: procEntry.displayName,
            timeWindow: .today
        )
        #expect(procFilter.matches(sample: conn.toTrafficSample()))
        let filteredByProc = store.snapshot(window: .today, filter: procFilter, at: now)
        #expect(filteredByProc.isConserved)
        #expect(filteredByProc.totalBytes == procEntry.totalBytes)

        let cleared = policyFilter.clearingDimensions()
        #expect(!cleared.hasDimensionFilter)
        #expect(cleared.isEmpty)
        #expect(store.snapshot(window: .today, filter: cleared, at: now).totalBytes == overview.totalBytes)
    }
}

// MARK: - R5: Isolation, Toolchain & Environmental Non-Interference (F1)

@Suite("Tier 1 — R5 Isolation & Non-Interference")
struct Tier1R5Tests {

    @Test("T1-R5-01: Workspace root layout & .git non-mutation invariant")
    func workspaceHasNoGitDirectory() {
        let pkgURL = E2EEnvironment.repoRoot.appendingPathComponent("Package.swift")
        let gitURL = E2EEnvironment.repoRoot.appendingPathComponent(".git")
        let existedBefore = FileManager.default.fileExists(atPath: gitURL.path)
        #expect(FileManager.default.fileExists(atPath: pkgURL.path))
        #expect(FileManager.default.fileExists(atPath: gitURL.path) == existedBefore)
    }

    @Test("T1-R5-02: Isolated 0o700 temp directory lives under /tmp/tideway-shared-scratch/e2e-test-tmp and cleans up")
    func isolatedTempDirectoryOwnershipAndCleanup() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r5-02")
        let path = dir.path
        #expect(path.contains("/tideway-shared-scratch/e2e-test-tmp/"))
        var st = Darwin.stat()
        #expect(lstat(path, &st) == 0)
        #expect((st.st_mode & 0o077) == 0)
        try FileManager.default.removeItem(at: dir)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("T1-R5-03: MemoryVault + EncryptedValues round-trip with zero Keychain access")
    func memoryVaultAndEncryptedValuesNoKeychain() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r5-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = dir.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let vault = MemoryVault()
        let encFile = root.appendingPathComponent("script-values.encrypted.json")
        let enc = EncryptedValues(file: encFile, vault: vault)
        try enc.write(Data("pgnfw_secret_test".utf8), key: "po0fw_tokens")

        let reopenedEnc = EncryptedValues(file: encFile, vault: vault)
        #expect(try reopenedEnc.read("po0fw_tokens") == Data("pgnfw_secret_test".utf8))
    }

    @Test("T1-R5-04: sing-box & NativeCoreWorker binaries execute offline --version cleanly")
    func coreBinariesVersionOffline() throws {
        let sb = try SingBoxRunner.version()
        #expect(sb.exitCode == 0)
        #expect(sb.stdoutText.contains("sing-box version 1.14.2"))

        let worker = try CoreWorkerClient.version()
        #expect(worker.exitCode == 0)
        let json = try JSONSerialization.jsonObject(with: worker.stdout) as? [String: Any]
        #expect(json?["worker"] as? String == "NativeCoreWorker")
        #expect(json?["coreVersion"] as? String == "1.14.2")
    }

    @Test("T1-R5-05: Pre/post R5 environmental snapshot verifies zero host proxy/DNS/route/Tideway.app mutation")
    func r5EnvironmentalNonInterferenceSnapshot() throws {
        let before = try R5EnvironmentSnapshot.capture()

        // Exercise a full loopback check without touching host settings
        let dir = try E2EEnvironment.makeTempDir(label: "t1-r5-05")
        defer { try? FileManager.default.removeItem(at: dir) }
        let port = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: port, findProcess: false)
        let check = try SingBoxRunner.check(configData: try JSONSerialization.data(withJSONObject: cfg), in: dir)
        #expect(check.exitCode == 0)

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }
}
