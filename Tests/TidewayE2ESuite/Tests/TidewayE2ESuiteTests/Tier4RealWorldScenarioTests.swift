import Foundation
import Darwin
import Testing
import TidewayCore
import E2EHarness

@Suite("Tier 4 — Real-World End-to-End Application Scenarios", .serialized)
struct Tier4RealWorldScenarioTests {

    @Test("T4-01: Full po0-firewall-whitelist.sgmodule lifecycle (Import -> Args -> Rule -> Script/Panel -> Re-Run)")
    func t4_01_fullPo0FirewallLifecycle() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Parse and configure verbatim po0-firewall-whitelist.sgmodule
        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let prepared = try ModuleCompiler.prepare(
            modText,
            source: "po0-firewall-whitelist.sgmodule",
            arguments: ["tokens": "pgnfw_alpha@0,pgnfw_beta"],
            capabilities: caps
        )
        #expect(prepared.report.canApply)

        let baseDoc = try TidewayDocument(try E2EEnvironment.fixtureString("tideway/tideway-r1-r2-r3-combined.conf"), source: "base.conf")
        #expect(!baseDoc.entries.isEmpty)

        // 2. Start local mock po0 firewall API + loopback sing-box proxy
        let mockState = Po0MockState(defaultRule: .init(
            status: 200,
            enabled: true,
            currentIp: "203.0.113.10",
            whitelist: [.init(ip: "203.0.113.0/24", slot: 0)],
            limit: 5
        ))
        let mockServer = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { mockServer.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let pw = "t4-01-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let sb = try SingBoxRunner.start(
            configObject: E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, findProcess: false, mixedUsers: [["username": user, "password": pw]]),
            in: dir,
            readyPort: mixedPort
        )
        defer { sb.stop() }

        // 3. Run cron, event, and generic panel invocations in sandboxed ScriptWorker
        let workerExe = try ScriptWorkerClient.prepareSandboxedApp(in: dir)
        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())

        let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
            .replacingOccurrences(of: "__MOCK_PORT__", with: String(mockServer.port))

        let scriptEntries = prepared.expanded.entries.filter { $0.section == "Script" }
        #expect(scriptEntries.count == 3)

        for (idx, entry) in scriptEntries.enumerated() {
            let opts = try TidewayLexer.options(try TidewayLexer.assignment(entry.text).1)
            let arg = try #require(opts["argument"])
            let triggerType = opts["type"] ?? "generic"
            let ctx = ScriptHostContext(
                run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: UInt64(idx + 1), event: triggerType),
                sourceID: "po0-fw-\(triggerType)",
                endpoint: BrokerEndpoint(port: mixedPort, username: user, password: pw),
                policies: ["DIRECT"],
                mock: false
            )
            let res = try await ScriptWorkerClient.run(
                executable: workerExe,
                source: js,
                globals: [
                    "$argument": arg,
                    "$network": ["v4": ["primaryInterface": "en0"]],
                    "$trigger": triggerType
                ],
                host: host,
                context: ctx,
                timeout: 8.0
            )
            #expect(res.exitCode == 0)
            let done = try #require(try res.doneObject())
            #expect(done["icon"] as? String == "checkmark.shield")
            #expect(done["icon-color"] as? String == "#34C759")
            if idx == 0 {
                #expect(res.notifyEvents.count == 1)
            } else {
                #expect(res.notifyEvents.isEmpty)
            }
        }
        #expect(mockServer.requests.count == 6) // 3 runs * 2 tokens
    }

    @Test("T4-02: Aether v2 keygen -> JSON check -> Swift import/export -> live loopback TCP & UDP echo (M1/M3)")
    func t4_02_aetherEndToEndLifecycle() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }
        let udpEcho = try LoopbackUDPEchoServer()
        defer { udpEcho.stop() }

        try E2EReadiness.gate(.m1, "Aether v2 keypair + loopback TCP/UDP + schema check") {
            #expect(try CatalogSchemaReader.schemaHasAetherOutbound())

            let kp = try SingBoxRunner.generate("aether-keypair")
            #expect(kp.exitCode == 0, "stderr: \(kp.stderrText)")
            let lines = kp.stdoutText.components(separatedBy: .newlines)
            let priv = lines.first { $0.hasPrefix("PrivateKey:") }?.replacingOccurrences(of: "PrivateKey:", with: "").trimmingCharacters(in: .whitespaces) ?? ""
            let pub = lines.first { $0.hasPrefix("PublicKey:") }?.replacingOccurrences(of: "PublicKey:", with: "").trimmingCharacters(in: .whitespaces) ?? ""
            #expect(!priv.isEmpty && !pub.isEmpty)

            let keyRes = try SingBoxRunner.generate("aether-key")
            let psk = keyRes.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(Data(base64Encoded: psk)?.count == 32)

            let aetherPort = try CoreNetworkHelpers.availablePort()
            let socksPort = try CoreNetworkHelpers.availablePort()

            let srvCfg = E2EConfigFactory.makeAetherServerConfig(listenPort: aetherPort, password: psk, privateKey: priv)
            let cliOut = E2EConfigFactory.makeAetherOutbound(
                tag: "Aether-PFS",
                serverPort: aetherPort,
                password: psk,
                cipher: "chacha20-poly1305",
                publicKey: pub,
                network: ["tcp", "udp"],
                heartbeatInterval: "15s",
                udpOverTCP: true
            )
            let cliCfg = E2EConfigFactory.makeMixedConfig(
                mixedPort: socksPort,
                outbounds: [["type": "direct", "tag": "DIRECT"], cliOut],
                finalOutbound: "Aether-PFS",
                findProcess: false
            )

            #expect(try SingBoxRunner.check(configObject: srvCfg, in: dir).exitCode == 0)
            #expect(try SingBoxRunner.check(configObject: cliCfg, in: dir).exitCode == 0)

            let srv = try SingBoxRunner.start(configObject: srvCfg, in: dir, readyPort: aetherPort)
            defer { srv.stop() }
            let cli = try SingBoxRunner.start(configObject: cliCfg, in: dir, readyPort: socksPort)
            defer { cli.stop() }

            let stream = Data((0..<65536).map { UInt8($0 & 0xFF) })
            let echoed = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: socksPort, targetPort: tcpEcho.port, payload: stream)
            #expect(echoed == stream)

            for i in 0..<10 {
                let dgram = Data("aether-udp-dgram-\(i)".utf8)
                let uEcho = try LoopbackProxyClient.socks5UDPAssociateAndEcho(proxyPort: socksPort, targetPort: udpEcho.port, payload: dgram)
                #expect(uEcho == dgram)
            }
            cli.stop()

            try E2EReadiness.gate(.m3, "ConfigurationExport -> sing-box check -> live Aether echo") {
                let socksPortM3 = try CoreNetworkHelpers.availablePort()
                var cliOutM3 = cliOut
                cliOutM3["domain_resolver"] = "system"
                let cliCfgM3: [String: Any] = [
                    "log": ["level": "info", "timestamp": true],
                    "experimental": ["clash_api": ["default_mode": "Rule"]],
                    "inbounds": [[
                        "type": "mixed",
                        "tag": "mixed-in",
                        "listen": "127.0.0.1",
                        "listen_port": socksPortM3,
                        "set_system_proxy": false
                    ]],
                    "outbounds": [
                        ["type": "direct", "tag": "DIRECT", "domain_resolver": "system"],
                        cliOutM3
                    ],
                    "dns": [
                        "servers": [["type": "local", "tag": "system"]],
                        "final": "system",
                        "strategy": "prefer_ipv4"
                    ],
                    "route": [
                        "auto_detect_interface": true,
                        "default_domain_resolver": "system",
                        "final": "Aether-PFS"
                    ]
                ]
                let cliDataM3 = try JSONSerialization.data(withJSONObject: cliCfgM3, options: [.sortedKeys])
                let exported = try ConfigurationExport.singBox(cliDataM3, name: "t4-02")
                #expect(exported.report.canApply, "issues: \(exported.report.issues)")
                guard exported.report.canApply, let exportedBytes = exported.bytes else { return }
                let check = try SingBoxRunner.check(configData: exportedBytes, in: dir)
                #expect(check.exitCode == 0, "stderr: \(check.stderrText)")
                guard check.exitCode == 0 else { return }

                let cliExported = try SingBoxRunner.start(configData: exportedBytes, in: dir, readyPort: socksPortM3)
                defer { cliExported.stop() }
                let m3TCP = Data("m3-aether-exported-tcp".utf8)
                #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: socksPortM3, targetPort: tcpEcho.port, payload: m3TCP) == m3TCP)
                let m3UDP = Data("m3-aether-exported-udp".utf8)
                #expect(try LoopbackProxyClient.socks5UDPAssociateAndEcho(proxyPort: socksPortM3, targetPort: udpEcho.port, payload: m3UDP) == m3UDP)
            }
        }
    }

    @Test("T4-03: PROCESS-NAME 3-mode routing -> process attribution -> 2-session stats accumulation -> reset")
    func t4_03_processModesStatsRestartAndReset() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let sinkSlow = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x58, count: 2048), delayMs: 900) }
        defer { sinkSlow.stop() }

        let pWild = try E2EConfigFactory.makeProbeBinaryCopy(named: "probe_t4_alpha", in: dir)
        let pExact = try E2EConfigFactory.makeProbeBinaryCopy(named: "exact_t4_cli", in: dir)
        let pBundle = try E2EConfigFactory.makeProbeBinaryCopy(named: "DemoT4.app/Contents/MacOS/DemoT4", in: dir)
        let bundlePrefix = NSRegularExpression.escapedPattern(for: E2EEnvironment.canonicalURL(dir).appendingPathComponent("DemoT4.app").path + "/")
        let wildDir = NSRegularExpression.escapedPattern(for: pWild.deletingLastPathComponent().path)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        var store: TidewayTrafficStatsStore? = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)

        var totals = E2EDimensionTotals()
        var sessionByteTotals: [UInt64] = []
        for sessionIdx in 1...2 {
            let mixedPort = try CoreNetworkHelpers.availablePort()
            let clashPort = try CoreNetworkHelpers.availablePort()
            let apiPort = try CoreNetworkHelpers.availablePort()
            let cfg = E2EConfigFactory.makeMixedConfig(
                mixedPort: mixedPort,
                apiPort: apiPort,
                clashPort: clashPort,
                rules: [
                    ["process_path_regex": ["^\(wildDir)/probe_t4_.*$"], "action": "route", "outbound": "DIRECT"],
                    ["process_path": [pExact.path], "action": "route", "outbound": "DIRECT"],
                    ["process_path_regex": ["^\(bundlePrefix)"], "action": "route", "outbound": "DIRECT"]
                ],
                finalOutbound: "DIRECT",
                findProcess: true
            )
            let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
            defer { sb.stop() }
            try SingBoxRunner.waitForLoopback(port: apiPort)

            let tasks = [pWild, pExact, pBundle].map { bin in
                Task {
                    try await ProcessRunner.runAsync(
                        executable: bin.path,
                        arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(sinkSlow.port)/s\(sessionIdx)"],
                        timeout: 5.0
                    )
                }
            }
            var capturedSnap: E2EClashConnectionsSnapshot?
            let pollDeadline = Date().addingTimeInterval(3.0)
            while Date() < pollDeadline {
                let current = try await SingBoxRunner.clashConnections(port: clashPort)
                capturedSnap = current
                totals.ingest(sessionID: "s\(sessionIdx)", connections: current.connections)
                let seenAll = ["probe_t4_alpha", "exact_t4_cli", "DemoT4"].allSatisfy { name in
                    totals.byProcess.keys.contains { $0.contains(name) }
                }
                if seenAll && totals.totalUp + totals.totalDown > 0 { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            let snap = try #require(capturedSnap)
            for t in tasks { _ = try await t.value }

            let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 4)
            #expect(!grpcConns.isEmpty)
            for name in ["probe_t4_alpha", "exact_t4_cli", "DemoT4"] {
                let conn = try #require(grpcConns.values.first { ($0.processInfo.processPath ?? "").contains(name) })
                #expect(!conn.id.isEmpty)
                #expect(conn.uplink + conn.downlink > 0)
                #expect(!conn.rule.isEmpty, "Empty rule for \(name): proc=\(conn.processInfo.processPath ?? "nil") pExact=\(pExact.path) wildDir=\(wildDir) snapRules=\(snap.connections.map(\.rule))")
                #expect(conn.outbound == "DIRECT")
            }
            let grpcStatus = try SingBoxRunner.grpcStatusSnapshot(port: apiPort, windowSeconds: 0.4)
            let status = try #require(grpcStatus)
            #expect(status.memoryBytes > 0)
            #expect(status.totalUpBytes + status.totalDownBytes > 0)

            let samples = grpcConns.values.map { $0.toTrafficSample() }
            let sessionSum = samples.reduce(UInt64(0)) { $0 + $1.uploadBytes + $1.downloadBytes }
            sessionByteTotals.append(sessionSum)
            #expect(try store?.ingest(sessionID: "s\(sessionIdx)", connections: samples, at: now, flushImmediately: true) == true)

            if sessionIdx == 1 {
                store = nil
                let reopenedAfterS1 = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
                #expect(reopenedAfterS1.snapshot(window: .session, at: now).totalBytes == 0)
                #expect(reopenedAfterS1.snapshot(window: .cumulative, at: now).totalBytes == sessionSum)
                store = reopenedAfterS1
            }
        }

        #expect(totals.totalUp + totals.totalDown > 0)
        #expect(totals.byProcess.keys.contains { $0.contains("probe_t4_alpha") })
        #expect(totals.byProcess.keys.contains { $0.contains("exact_t4_cli") })
        #expect(totals.byProcess.keys.contains { $0.contains("DemoT4") })

        totals.reset()
        #expect(totals.totalUp == 0 && totals.totalDown == 0)

        let totalExpected = sessionByteTotals.reduce(0, +)
        let activeStore = try #require(store)
        #expect(activeStore.snapshot(window: .session, at: now).totalBytes == sessionByteTotals[1])
        #expect(activeStore.snapshot(window: .today, at: now).totalBytes == totalExpected)
        #expect(activeStore.snapshot(window: .thisMonth, at: now).totalBytes == totalExpected)

        let cumSnap = activeStore.snapshot(window: .cumulative, at: now)
        #expect(cumSnap.isConserved)
        #expect(cumSnap.totalBytes == totalExpected)
        #expect(cumSnap.byProcess.contains { $0.key.contains("probe_t4_alpha") })
        #expect(cumSnap.byProcess.contains { $0.key.contains("exact_t4_cli") })
        #expect(cumSnap.byProcess.contains { $0.displayName == "DemoT4" && $0.key.hasSuffix("DemoT4.app") })
        #expect(!cumSnap.byRule.isEmpty)

        let openSocketBeforeReset = TidewayTrafficConnectionSample(
            id: "active-sock",
            uploadBytes: 400,
            downloadBytes: 600,
            processPath: pExact.path,
            domain: "loopback.test",
            rule: "FINAL",
            outbound: "DIRECT",
            network: "tcp"
        )
        #expect(try activeStore.ingest(sessionID: "s-active", connections: [openSocketBeforeReset], at: now, flushImmediately: true))
        try activeStore.reset(activeConnections: [openSocketBeforeReset], activeSessionID: "s-active", at: now)

        // Reload right after reset and re-ingest openSocketBeforeReset on the same active session:
        // zero pre-reset resurrection must occur.
        let reloadedImmediateAfterReset = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
        #expect(try reloadedImmediateAfterReset.ingest(sessionID: "s-active", connections: [openSocketBeforeReset], at: now, flushImmediately: true) == false)
        #expect(reloadedImmediateAfterReset.snapshot(window: .cumulative, at: now).totalBytes == 0)

        let postResetSnap = activeStore.snapshot(window: .cumulative, at: now)
        #expect(postResetSnap.totalBytes == 0)
        #expect(postResetSnap.byProcess.isEmpty)
        #expect(postResetSnap.byHost.isEmpty)
        #expect(postResetSnap.byRule.isEmpty)
        #expect(postResetSnap.byPolicy.isEmpty)
        #expect(postResetSnap.byProtocol.isEmpty)

        #expect(try activeStore.ingest(sessionID: "s-active", connections: [openSocketBeforeReset], at: now, flushImmediately: true) == false)
        #expect(activeStore.snapshot(window: .cumulative, at: now).totalBytes == 0)

        let openSocketAfterReset = TidewayTrafficConnectionSample(
            id: "active-sock",
            uploadBytes: 900,
            downloadBytes: 1400,
            processPath: pExact.path,
            domain: "loopback.test",
            rule: "FINAL",
            outbound: "DIRECT",
            network: "tcp"
        )
        #expect(try activeStore.ingest(sessionID: "s-active", connections: [openSocketAfterReset], at: now, flushImmediately: true))

        store = nil
        let reloadedAfterReset = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
        #expect(try reloadedAfterReset.ingest(sessionID: "s-active", connections: [openSocketAfterReset], at: now, flushImmediately: true) == false)
        let deltaSnap = reloadedAfterReset.snapshot(window: .cumulative, at: now)
        #expect(deltaSnap.totalUploadBytes == 500)
        #expect(deltaSnap.totalDownloadBytes == 800)
        #expect(deltaSnap.totalBytes == 1300)
        #expect(deltaSnap.isConserved)
    }

    @Test("T4-04: Multi-app mixed workload & multi-dimensional breakdown conservation (Process/Host/Rule/Policy/Protocol)")
    func t4_04_multiAppMixedWorkloadBreakdown() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetA = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x41, count: 1500), delayMs: 750) }
        defer { targetA.stop() }
        let targetB = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x42, count: 2500), delayMs: 750) }
        defer { targetB.stop() }
        let udpTarget = try LoopbackUDPEchoServer()
        defer { udpTarget.stop() }

        let relayPort = try CoreNetworkHelpers.availablePort()
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()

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

        let app1 = try E2EConfigFactory.makeProbeBinaryCopy(named: "workload_app1", in: dir)
        let app2 = try E2EConfigFactory.makeProbeBinaryCopy(named: "workload_app2", in: dir)

        let cfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PolicyRelay", port: relayPort)
            ],
            rules: [
                ["port": [targetB.port], "action": "route", "outbound": "PolicyRelay"]
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let udpSession = try LoopbackProxyClient.openSOCKS5UDPSession(proxyPort: mixedPort)
        defer { udpSession.close() }
        let udpPayload = Data(repeating: 0x55, count: 512)
        let udpReply = try udpSession.echo(targetPort: udpTarget.port, payload: udpPayload)
        #expect(udpReply == udpPayload)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        let t1 = Task {
            try await ProcessRunner.runAsync(executable: app1.path, arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(targetA.port)/a"], timeout: 5.0)
        }
        let t2 = Task {
            try await ProcessRunner.runAsync(executable: app2.path, arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(targetB.port)/b"], timeout: 5.0)
        }
        var totals = E2EDimensionTotals()
        let pollDeadline = Date().addingTimeInterval(2.0)
        while Date() < pollDeadline {
            let snap = try await SingBoxRunner.clashConnections(port: clashPort)
            totals.ingest(sessionID: "workload", connections: snap.connections)
            _ = try store.ingest(
                sessionID: "workload",
                connections: snap.connections.map { $0.toTrafficSample() },
                at: now,
                flushImmediately: true
            )
            if totals.byProtocol["TCP", default: 0] > 0 &&
                totals.byProtocol["UDP", default: 0] > 0 &&
                totals.byPolicy["DIRECT", default: 0] > 0 &&
                totals.byPolicy["PolicyRelay", default: 0] > 0 &&
                totals.byProcess.keys.contains(where: { $0.contains("workload_app1") }) &&
                totals.byProcess.keys.contains(where: { $0.contains("workload_app2") }) {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        udpSession.close()
        _ = try await t1.value
        _ = try await t2.value
        let sumAll = totals.totalUp + totals.totalDown
        #expect(sumAll > 0)
        #expect(totals.byProcess.values.reduce(0, +) == sumAll)
        #expect(totals.byHost.values.reduce(0, +) == sumAll)
        #expect(totals.byRule.values.reduce(0, +) == sumAll)
        #expect(totals.byPolicy.values.reduce(0, +) == sumAll)
        #expect(totals.byProtocol.values.reduce(0, +) == sumAll)
        #expect(totals.byProtocol["TCP", default: 0] > 0)
        #expect(totals.byProtocol["UDP", default: 0] > 0)
        #expect(totals.byPolicy["DIRECT", default: 0] > 0)
        #expect(totals.byPolicy["PolicyRelay", default: 0] > 0)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == totals.totalUp)
        #expect(snap.totalDownloadBytes == totals.totalDown)
        #expect(snap.totalBytes == sumAll)
        for dim in TidewayTrafficDimension.allCases {
            let entries = snap.breakdown(for: dim)
            #expect(entries.reduce(0) { $0 + $1.totalBytes } == sumAll)
        }
        #expect(snap.byProcess.contains { $0.key.contains("workload_app1") && $0.totalBytes > 0 })
        #expect(snap.byProcess.contains { $0.key.contains("workload_app2") && $0.totalBytes > 0 })
        #expect((snap.byProtocol.first(where: { $0.key == "TCP" })?.totalBytes ?? 0) > 0)
        #expect((snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes ?? 0) > 0)
        #expect((snap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes ?? 0) > 0)
        #expect((snap.byPolicy.first(where: { $0.key == "PolicyRelay" })?.totalBytes ?? 0) > 0)

        let relayFiltered = reloaded.snapshot(
            window: .cumulative,
            filter: TidewayTrafficFilterCriteria(policy: "PolicyRelay"),
            at: now
        )
        #expect(relayFiltered.isConserved)
        #expect(relayFiltered.totalBytes == snap.byPolicy.first(where: { $0.key == "PolicyRelay" })?.totalBytes)
        #expect(relayFiltered.byProcess.contains { $0.key.contains("workload_app2") })

        let udpFiltered = reloaded.snapshot(
            window: .cumulative,
            filter: TidewayTrafficFilterCriteria(protocolName: "UDP"),
            at: now
        )
        #expect(udpFiltered.isConserved)
        #expect(udpFiltered.totalBytes == snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes)

        let groupedCriteria = TidewayTrafficFilterCriteria(policy: "PolicyRelay", groupBy: .policy, sortOrder: .totalBytesDesc)
        #expect(groupedCriteria.hasDimensionFilter)
        #expect(!groupedCriteria.clearingDimensions().hasDimensionFilter)
    }

    @Test("T4-05: Tideway .conf full import -> module overlay -> sing-box check -> Tideway export round-trip")
    func t4_05_tidewayImportComposeValidateExportRoundTrip() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = MemoryVault()
        let baseText = try E2EEnvironment.fixtureString("tideway/tideway-r1-r2-r3-combined.conf")
        let baseDoc = try TidewayDocument(baseText, source: "combined.conf")

        let modText = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.sgmodule")
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true
        let mod = try ModuleCompiler.prepare(modText, source: "po0.sgmodule", arguments: ["tokens": "pgnfw_rt"], capabilities: caps)

        // TidewayImport converts [General], [Proxy], [Proxy Group], [Host], [Rule] (while [Script]/[Panel] are managed by ScriptHost/Panel layers)
        let combinedEntries = mod.expanded.entries + baseDoc.entries
        let coreImportEntries = combinedEntries.filter {
            ["General", "Proxy", "Proxy Group", "Host", "Rule"].contains($0.section)
        }
        let composedDoc = TidewayDocument(composedEntries: coreImportEntries)
        let imported = try TidewayImport.convert(composedDoc, vault: vault)
        #expect(imported.report.canApply, "issues: \(imported.report.issues)")

        let check = try SingBoxRunner.check(configData: imported.bytes, in: dir)
        #expect(check.exitCode == 0, "stderr: \(check.stderrText)")

        let exported = try ConfigurationExport.tideway(imported.bytes, vault: vault, name: "rt-export")
        #expect(exported.report.canApply, "issues: \(exported.report.issues)")
        let reDoc = try TidewayDocument(String(decoding: try #require(exported.bytes), as: UTF8.self), source: "reimport.conf")
        let reImported = try TidewayImport.convert(reDoc, vault: vault)
        #expect(reImported.report.canApply)
    }

    @Test("T4-06: Aether multi-user EIH + multiplex + anti-replay / StealthDrain clean EOF (M1)")
    func t4_06_aetherEIHAndStealthDrain() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-06")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let aliceSocks = try CoreNetworkHelpers.availablePort()
        let bobSocks = try CoreNetworkHelpers.availablePort()
        let iPSK = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="
        let aliceU = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBAAE="
        let bobU = "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCAAE="

        let srvCfg = E2EConfigFactory.makeAetherServerConfig(
            listenPort: aetherPort,
            password: iPSK,
            users: [
                ["name": "alice", "password": aliceU],
                ["name": "bob", "key": bobU]
            ],
            multiplex: ["enabled": true],
            rules: [
                ["auth_user": ["bob"], "action": "reject"]
            ]
        )
        let aliceCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: aliceSocks,
            outbounds: [E2EConfigFactory.makeAetherOutbound(
                tag: "Aether-Alice",
                serverPort: aetherPort,
                key: "\(iPSK):\(aliceU)",
                multiplex: ["enabled": true, "protocol": "h2mux", "max_connections": 2]
            )],
            finalOutbound: "Aether-Alice",
            findProcess: false
        )
        let bobCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: bobSocks,
            outbounds: [E2EConfigFactory.makeAetherOutbound(
                tag: "Aether-Bob",
                serverPort: aetherPort,
                key: "\(iPSK):\(bobU)",
                udpOverTCP: ["enabled": true, "version": 2]
            )],
            finalOutbound: "Aether-Bob",
            findProcess: false
        )

        try E2EReadiness.gate(.m1, "Aether EIH auth_user routing + StealthDrain resistance") {
            let srv = try SingBoxRunner.start(configObject: srvCfg, in: dir, readyPort: aetherPort)
            defer { srv.stop() }
            let cliA = try SingBoxRunner.start(configObject: aliceCfg, in: dir, readyPort: aliceSocks)
            defer { cliA.stop() }
            let cliB = try SingBoxRunner.start(configObject: bobCfg, in: dir, readyPort: bobSocks)
            defer { cliB.stop() }

            let payload = Data("alice-eih-payload".utf8)
            let echoed = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: aliceSocks, targetPort: tcpEcho.port, payload: payload)
            #expect(echoed == payload)

            #expect(throws: (any Error).self) {
                _ = try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: bobSocks, targetPort: tcpEcho.port, payload: payload, timeout: 2.0)
            }

            // Adversarial garbage bytes sent directly to Aether inbound should drain & close cleanly with 0 echoed bytes
            let garbage = Data((0..<128).map { UInt8(($0 * 7 + 3) & 0xFF) })
            let probe = try LoopbackProxyClient.sendRawAndExpectCleanEOF(port: aetherPort, bytes: garbage, timeout: 2.5)
            #expect(probe.received.isEmpty)
            #expect(srv.process.isRunning)
        }
    }

    @Test("T4-07: po0fw script edge cases (argument shapes, 403 conflict, enabled:false, 502 HTML, pdp_ip0 cellular 24h history)")
    func t4_07_po0ScriptEdgeCases() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-07")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mockState = Po0MockState()
        mockState.setRule(token: "pgnfw_conflict", rule: .init(status: 403, currentIp: "198.51.100.42"))
        mockState.setRule(token: "pgnfw_disabled", rule: .init(status: 200, enabled: false, currentIp: "1.2.3.4"))
        mockState.setRule(token: "pgnfw_html502", rule: .init(status: 502, rawHTMLBody: "<html>Bad Gateway</html>"))
        mockState.setRule(token: "pgnfw_cell", rule: .init(status: 200, enabled: true, currentIp: "100.64.1.0/24", whitelist: [.init(ip: "100.64.1.0/24", slot: 0)], limit: 5))

        let mockServer = try E2EConfigFactory.makePo0MockServer(state: mockState)
        defer { mockServer.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let pw = "t4-07-\(UUID().uuidString)"
        let user = CoreNetworkHelpers.brokerUsername(for: "DIRECT")
        let sb = try SingBoxRunner.start(
            configObject: E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, findProcess: false, mixedUsers: [["username": user, "password": pw]]),
            in: dir,
            readyPort: mixedPort
        )
        defer { sb.stop() }

        let host = try ScriptHost(root: dir, vault: MemoryVault())
        let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist-loopback.js")
            .replacingOccurrences(of: "__MOCK_PORT__", with: String(mockServer.port))
        let endpoint = BrokerEndpoint(port: mixedPort, username: user, password: pw)

        // (a) 403 slot conflict
        let r403 = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": ["tokens": "pgnfw_conflict@1"]],
            host: host,
            context: ScriptHostContext(run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"), sourceID: "c403", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            timeout: 8.0
        )
        let d403 = try #require(try r403.doneObject())
        #expect(d403["icon"] as? String == "exclamationmark.shield")
        #expect((d403["content"] as? String)?.contains("槽位冲突") == true)

        // (b) enabled:false + 502 HTML mixed
        let rMixed = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": "tokens=pgnfw_disabled%2Cpgnfw_html502"],
            host: host,
            context: ScriptHostContext(run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 2, event: "generic"), sourceID: "mixed", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            timeout: 8.0
        )
        let dMixed = try #require(try rMixed.doneObject())
        #expect(dMixed["icon"] as? String == "exclamationmark.shield")
        #expect((dMixed["content"] as? String)?.contains("防火墙未启用") == true)
        #expect((dMixed["content"] as? String)?.contains("响应异常") == true)

        // (c) Cellular pdp_ip0 records 24h history, preserved on subsequent en0 run
        let rCell = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": "pgnfw_cell", "$network": ["v4": ["primaryInterface": "pdp_ip0"]]],
            host: host,
            context: ScriptHostContext(run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 3, event: "event"), sourceID: "cell", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            timeout: 8.0
        )
        let dCell = try #require(try rCell.doneObject())
        #expect((dCell["title"] as? String)?.contains("📶") == true)

        let rWifiAfterCell = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": "pgnfw_cell", "$network": ["v4": ["primaryInterface": "en0"]]],
            host: host,
            context: ScriptHostContext(run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 4, event: "cron"), sourceID: "cell", endpoint: endpoint, policies: ["DIRECT"], mock: false),
            timeout: 8.0
        )
        let dWifi = try #require(try rWifiAfterCell.doneObject())
        #expect((dWifi["content"] as? String)?.contains("📶") == true)
    }

    @Test("T4-08: NativeCoreWorker lifecycle, clean shutdown & replacement continuity")
    func t4_08_nativeCoreWorkerReplacementContinuity() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t4-08")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }

        let port1 = try CoreNetworkHelpers.availablePort()
        let cfg1 = try JSONSerialization.data(withJSONObject: E2EConfigFactory.makeMixedConfig(mixedPort: port1, findProcess: true))

        let w1 = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = w1.close() }
        let hello1 = try w1.call(method: "hello")
        #expect(hello1.ok)
        #expect(hello1.hasParentProof == true)
        #expect(hello1.ownerPrincipalAuthorized == true)
        #expect((hello1.principalUID ?? 0) != 0)
        #expect(hello1.principalUID == UInt32(Darwin.getuid()))
        let start1 = try w1.call(method: "start", configuration: cfg1, workingDir: dir.path)
        #expect(start1.ok)
        #expect(start1.ownerPrincipalAuthorized == true)
        #expect(start1.principalUID == UInt32(Darwin.getuid()))
        #expect(SingBoxRunner.canConnectLoopback(port: port1))
        let p1 = Data("worker-a-echo".utf8)
        #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: port1, targetPort: tcpEcho.port, payload: p1) == p1)
        let stop1 = try w1.call(method: "stop")
        #expect(stop1.ok && stop1.result == "stopped")
        #expect(!SingBoxRunner.canConnectLoopback(port: port1))
        let shut1 = try w1.call(method: "shutdown")
        #expect(shut1.ok && shut1.result == "shutdown")
        let exit1 = w1.close()
        #expect(exit1 == 0)

        let port2 = try CoreNetworkHelpers.availablePort()
        let cfg2 = try JSONSerialization.data(withJSONObject: E2EConfigFactory.makeMixedConfig(mixedPort: port2, findProcess: true))
        let w2 = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = w2.close() }
        let hello2 = try w2.call(method: "hello")
        #expect(hello2.ok)
        #expect(hello2.hasParentProof == true)
        #expect(hello2.ownerPrincipalAuthorized == true)
        #expect(hello2.principalUID == UInt32(Darwin.getuid()))
        let start2 = try w2.call(method: "start", configuration: cfg2, workingDir: dir.path)
        #expect(start2.ok)
        #expect(start2.ownerPrincipalAuthorized == true)
        #expect(start2.principalUID == UInt32(Darwin.getuid()))
        #expect(SingBoxRunner.canConnectLoopback(port: port2))
        let p2 = Data("worker-b-echo".utf8)
        #expect(try LoopbackProxyClient.socks5TCPConnectAndEcho(proxyPort: port2, targetPort: tcpEcho.port, payload: p2) == p2)
        let stop2 = try w2.call(method: "stop")
        #expect(stop2.ok && stop2.result == "stopped")
        #expect(!SingBoxRunner.canConnectLoopback(port: port2))
        let shut2 = try w2.call(method: "shutdown")
        #expect(shut2.ok && shut2.result == "shutdown")
        let exit2 = w2.close()
        #expect(exit2 == 0)
    }

    @Test("T4-09: R5 end-to-end environmental non-interference & background execution gate")
    func t4_09_r5EnvironmentalAudit() throws {
        let before = try R5EnvironmentSnapshot.capture()

        // Verify zero forbidden Keychain / UI activation tokens in E2EHarness & Tier1/3
        let suiteDir = E2EEnvironment.packageRoot
        let harnessFiles = try FileManager.default.subpathsOfDirectory(atPath: suiteDir.appendingPathComponent("Sources").path)
            .filter { $0.hasSuffix(".swift") }
        for rel in harnessFiles {
            let text = try String(contentsOf: suiteDir.appendingPathComponent("Sources/\(rel)"), encoding: .utf8)
            #expect(!text.contains("SecItemAdd"))
            #expect(!text.contains("SecItemCopyMatching"))
            #expect(!text.contains("NSApp.activate"))
        }

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }
}
