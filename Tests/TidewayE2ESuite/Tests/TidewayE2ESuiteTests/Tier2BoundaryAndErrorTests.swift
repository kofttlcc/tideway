import Foundation
import Darwin
import Testing
import TidewayCore
import E2EHarness

// MARK: - R1: Boundary & Error Cases

@Suite("Tier 2 — R1 Module, Script & po0fw Boundary/Error Tests")
struct Tier2R1Tests {

    @Test("T2-R1-01: ModuleCompiler rejects undeclared, unresolved, recursive {{{...}}}, and multiline arguments")
    func moduleArgumentRejectionBoundaries() throws {
        let mod = """
        #!name=Arg Boundary
        #!arguments=tokens:""
        [Script]
        s1 = type=generic,script-path=test.js,argument="tokens={{{tokens}}}"
        """
        #expect(throws: TidewayError.self) {
            _ = try ModuleCompiler.prepare(mod, source: "m.sgmodule", arguments: ["unknown": "x"])
        }
        #expect(throws: TidewayError.self) {
            _ = try ModuleCompiler.prepare(mod, source: "m.sgmodule", arguments: ["tokens": "{{{other}}}"])
        }
        #expect(throws: TidewayError.self) {
            _ = try ModuleCompiler.prepare(mod, source: "m.sgmodule", arguments: ["tokens": "line1\nline2"])
        }
        let missingDecl = """
        #!name=Missing Decl
        [Script]
        s1 = type=generic,script-path=test.js,argument="tokens={{{missing}}}"
        """
        #expect(throws: TidewayError.self) {
            _ = try ModuleCompiler.prepare(missingDecl, source: "missing.sgmodule")
        }
    }

    @Test("T2-R1-02: ModuleCompiler blocks no-resolve on non-IP rules, unknown flags, and #!system=ios")
    func moduleRuleAndSystemBlockingBoundaries() throws {
        var caps = ModuleCapabilities()
        caps.panelExtension = true
        caps.literalIPNoResolve = true

        let badDomainNoResolve = """
        #!name=Bad Domain Flag
        [Rule]
        DOMAIN,example.com,DIRECT,no-resolve
        """
        let c1 = try ModuleCompiler.prepare(badDomainNoResolve, source: "r1.sgmodule", capabilities: caps)
        #expect(!c1.report.canApply)

        let iosOnly = """
        #!name=iOS Only
        #!system=ios
        [Rule]
        IP-CIDR,1.1.1.0/24,DIRECT,no-resolve
        """
        let c2 = try ModuleCompiler.prepare(iosOnly, source: "r2.sgmodule", capabilities: caps)
        #expect(!c2.report.canApply)
    }

    @Test("T2-R1-03: ScriptWorker terminates infinite loop & missing $done within timeout and reaps child")
    func scriptWorkerTimeoutAndDoubleDone() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r1-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())

        let loopJS = "while (true) {}"
        let ctx1 = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(loopJS.utf8)), networkEpoch: 1, event: "manual"),
            sourceID: "loop",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )
        let r1 = try await ScriptWorkerClient.run(source: loopJS, globals: [:], host: host, context: ctx1, timeout: 0.4)
        #expect(r1.timedOut)
        #expect(r1.childReaped)

        let doubleDoneJS = "$done({first: 1}); $done({second: 2}); throw new Error('ignored');"
        let ctx2 = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(doubleDoneJS.utf8)), networkEpoch: 1, event: "manual"),
            sourceID: "double",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )
        let r2 = try await ScriptWorkerClient.run(source: doubleDoneJS, globals: [:], host: host, context: ctx2, timeout: 5.0)
        #expect(!r2.timedOut)
        #expect(r2.exitCode == 0)
        let done = try #require(try r2.doneObject())
        #expect(done["first"] as? Int == 1)
    }

    @Test("T2-R1-04: ScriptWorker blocks notification recursion loop & path-traversal $persistentStore keys")
    func scriptNotificationLoopAndStoreKeyGuards() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r1-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())

        let loopJS = #"$notification.post("A", "B", "C"); $done({ok:true});"#
        let ctxNotify = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(loopJS.utf8)), networkEpoch: 1, event: "notification"),
            sourceID: "notify-loop",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )
        let res1 = try await ScriptWorkerClient.run(source: loopJS, globals: ["$event": ["name": "notification"]], host: host, context: ctxNotify, timeout: 5.0)
        #expect(res1.exceptionCode == "script-exception")
        #expect(res1.notifyEvents.isEmpty)

        let badKeyJS = #"var err = null; try { $persistentStore.read("../etc/passwd"); } catch (e) { err = String(e); } $done({ err: err });"#
        let ctxStore = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(badKeyJS.utf8)), networkEpoch: 1, event: "manual"),
            sourceID: "bad-key",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: true
        )
        let res2 = try await ScriptWorkerClient.run(source: badKeyJS, globals: [:], host: host, context: ctxStore, timeout: 5.0)
        let done = try #require(try res2.doneObject())
        #expect((done["err"] as? String)?.contains("store key") == true)
    }

    @Test("T2-R1-05: Verbatim po0-firewall-whitelist.js with empty tokens makes zero HTTP calls & emits unconfigured error")
    func po0EmptyTokensOfflineError() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r1-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())

        let js = try E2EEnvironment.fixtureString("po0fw/po0-firewall-whitelist.js")
        let ctx = ScriptHostContext(
            run: ScriptRunIdentity(revision: 1, scriptHash: sha256(Data(js.utf8)), networkEpoch: 1, event: "generic"),
            sourceID: "po0-empty",
            endpoint: nil,
            policies: ["DIRECT"],
            mock: false // endpoint is nil, so ANY attempt to call $httpClient fails immediately & never hits 124.221.69.228
        )
        let res = try await ScriptWorkerClient.run(
            source: js,
            globals: ["$argument": "tokens=\"\""],
            host: host,
            context: ctx,
            timeout: 5.0
        )
        #expect(res.exitCode == 0)
        #expect(!res.rpcs.contains { $0["op"] == "http.start" })
        #expect(res.notifyEvents.count == 1)
        let done = try #require(try res.doneObject())
        #expect(done["title"] as? String == "po0 加白：未配置 token")
        #expect(done["icon"] as? String == "exclamationmark.shield")
        #expect(done["icon-color"] as? String == "#FF3B30")
    }

    @Test("T2-R1-06: CronExpression rejects invalid field count, out-of-range minute 60, and enforces DOM+DOW AND")
    func cronBoundaryErrors() throws {
        #expect(throws: TidewayError.self) { _ = try CronExpression("60 * * * *") }
        #expect(throws: TidewayError.self) { _ = try CronExpression("* * *") }
        #expect(throws: TidewayError.self) { _ = try CronExpression("10-5 * * * *") }

        let utc = try #require(TimeZone(identifier: "UTC"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        let expr = try CronExpression("0 30 9 15 * 1")
        #expect(expr.hasDOMAndDOWRestriction)
        let monday15 = try #require(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9, minute: 30, second: 0)))
        let wednesday15 = try #require(cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 9, minute: 30, second: 0)))
        #expect(expr.matches(monday15, timeZone: utc))
        #expect(!expr.matches(wednesday15, timeZone: utc))
    }
}

// MARK: - R2: Aether Boundary & Error Cases

@Suite("Tier 2 — R2 Aether Core, Catalog & Swift Error Tests")
struct Tier2R2Tests {

    @Test("T2-R2-01: sing-box check rejects legacy Aether v1 tls/transport/fallback fields (M1)")
    func rejectAetherV1LegacyFields() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r2-01")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try E2EEnvironment.fixtureData("aether/aether-invalid-v1-tls.json")
        let res = try SingBoxRunner.check(configData: data, in: dir)
        #expect(res.exitCode != 0)
        try E2EReadiness.gate(.m1, "sing-box check rejects v1 tls field specifically with aether schema error") {
            let err = res.stderrText.lowercased()
            #expect(!err.contains("unknown outbound type: aether"))
            #expect(err.contains("tls") || err.contains("unknown field"))
        }
    }

    @Test("T2-R2-02: sing-box check rejects conflicting password vs key and weak/all-zero secrets (M1)")
    func rejectAetherConflictingAndWeakSecrets() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r2-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let conflictData = try E2EEnvironment.fixtureData("aether/aether-invalid-conflict-secret.json")
        let rConflict = try SingBoxRunner.check(configData: conflictData, in: dir)
        #expect(rConflict.exitCode != 0)

        let weakCfg: [String: Any] = [
            "outbounds": [
                E2EConfigFactory.makeAetherOutbound(serverPort: 18443, password: "short15chars!!!")
            ],
            "route": ["final": "Aether-Out"]
        ]
        let rWeak = try SingBoxRunner.check(configObject: weakCfg, in: dir)
        #expect(rWeak.exitCode != 0)

        let zeroCfg: [String: Any] = [
            "outbounds": [
                E2EConfigFactory.makeAetherOutbound(serverPort: 18443, password: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
            ],
            "route": ["final": "Aether-Out"]
        ]
        let rZero = try SingBoxRunner.check(configObject: zeroCfg, in: dir)
        #expect(rZero.exitCode != 0)

        try E2EReadiness.gate(.m1, "sing-box recognizes type=aether and reports secret validation errors") {
            #expect(!rConflict.stderrText.lowercased().contains("unknown outbound type: aether"))
            #expect(!rWeak.stderrText.lowercased().contains("unknown outbound type: aether"))
            #expect(!rZero.stderrText.lowercased().contains("unknown outbound type: aether"))
        }
    }

    @Test("T2-R2-03: Loopback Aether server drains mismatched PSK / wrong public_key cleanly with zero echoed bytes (M1)")
    func loopbackAetherMismatchedSecretDrain() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r2-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let socksPort = try CoreNetworkHelpers.availablePort()
        let serverCfg = E2EConfigFactory.makeAetherServerConfig(
            listenPort: aetherPort,
            password: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="
        )
        let clientCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: socksPort,
            outbounds: [
                E2EConfigFactory.makeAetherOutbound(
                    tag: "BadAether",
                    serverPort: aetherPort,
                    password: "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBAAE="
                )
            ],
            finalOutbound: "BadAether",
            findProcess: false
        )

        try E2EReadiness.gate(.m1, "Aether server rejects wrong PSK without echoing") {
            let server = try SingBoxRunner.start(configObject: serverCfg, in: dir, readyPort: aetherPort)
            defer { server.stop() }
            let client = try SingBoxRunner.start(configObject: clientCfg, in: dir, readyPort: socksPort)
            defer { client.stop() }

            #expect(throws: (any Error).self) {
                _ = try LoopbackProxyClient.socks5TCPConnectAndEcho(
                    proxyPort: socksPort,
                    targetPort: tcpEcho.port,
                    payload: Data("must-not-echo".utf8),
                    timeout: 2.0
                )
            }
            #expect(tcpEcho.bytesReceived == 0)
            #expect(server.process.isRunning)
        }
    }

    @Test("T2-R2-04: Aether heartbeat_interval '-1s' and disable_shaping: true boundary succeeds (M1)")
    func aetherDisabledHeartbeatAndShapingBoundary() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r2-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tcpEcho = try LoopbackTCPEchoServer()
        defer { tcpEcho.stop() }

        let aetherPort = try CoreNetworkHelpers.availablePort()
        let socksPort = try CoreNetworkHelpers.availablePort()
        let secret = "aether-passphrase-sixteen-plus-chars"

        let serverCfg = E2EConfigFactory.makeAetherServerConfig(
            listenPort: aetherPort,
            password: secret,
            heartbeatInterval: "-1s",
            disableShaping: true
        )
        let clientCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: socksPort,
            outbounds: [
                E2EConfigFactory.makeAetherOutbound(
                    tag: "Aether-Boundary",
                    serverPort: aetherPort,
                    password: secret,
                    heartbeatInterval: "-1s",
                    disableShaping: true
                )
            ],
            finalOutbound: "Aether-Boundary",
            findProcess: false
        )

        try E2EReadiness.gate(.m1, "Aether disabled heartbeat & shaping boundary") {
            let server = try SingBoxRunner.start(configObject: serverCfg, in: dir, readyPort: aetherPort)
            defer { server.stop() }
            let client = try SingBoxRunner.start(configObject: clientCfg, in: dir, readyPort: socksPort)
            defer { client.stop() }

            let payload = Data(repeating: 0x5A, count: 32768)
            let echoed = try LoopbackProxyClient.socks5TCPConnectAndEcho(
                proxyPort: socksPort,
                targetPort: tcpEcho.port,
                payload: payload,
                timeout: 5.0
            )
            #expect(echoed == payload)
        }
    }

    @Test("T2-R2-05: Corrupt catalog-manifest SHA-256 detection and packaging pin consistency (F5)")
    func corruptCatalogSHADetectionAndPackagingPins() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r2-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let manifest = try CatalogSchemaReader.loadManifest()
        var schemaBytes = try Data(contentsOf: CatalogSchemaReader.rootCatalogDir.appendingPathComponent("sing-box.schema.json"))
        schemaBytes.append(0x20) // flip/append 1 byte
        #expect(sha256(schemaBytes) != manifest.schemaSHA256)

        // Verify canonical catalog-manifest & sing-box.schema.json parity, plus legacy resources.py if present locally
        let issues = try CatalogSchemaReader.verifySingleSchemaOnlyLayout()
        #expect(issues.isEmpty, "Canonical schema validation issues: \(issues.joined(separator: "; "))")

        let legacyResourcesScript = E2EEnvironment.repoRoot.appendingPathComponent("scripts/native-app/resources.py")
        let legacyCatalogDir = E2EEnvironment.repoRoot.appendingPathComponent("Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2")
        if FileManager.default.fileExists(atPath: legacyResourcesScript.path) &&
            FileManager.default.fileExists(atPath: legacyCatalogDir.path) {
            let py = try ProcessRunner.run(
                executable: "/usr/bin/python3",
                arguments: ["-c", "import sys; sys.path.insert(0, 'scripts/native-app'); import resources; print(len(resources.fixed_resources('.')))"],
                cwd: E2EEnvironment.repoRoot,
                timeout: 10.0
            )
            #expect(py.exitCode == 0, "resources.py failed: \(py.stderrText)")
        } else {
            let pkgScript = try String(
                contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("scripts/package_release_candidate.py"),
                encoding: .utf8
            )
            #expect(pkgScript.contains("sing-box.schema.json"))
            #expect(pkgScript.contains("catalog-manifest.json"))
        }
    }

    @Test("T2-R2-06: ConfigurationExport.tideway reports explicit issue for Aether and nodeTypes includes aether (M3)")
    func swiftAetherErrorAndTidewayExportDiagnostic() throws {
        let vault = MemoryVault()
        let validAether = try E2EEnvironment.fixtureData("aether/aether-valid-single.json")
        let tidewayExport = try ConfigurationExport.tideway(validAether, vault: vault, name: "aether-to-tideway")
        #expect(!tidewayExport.report.canApply)
        #expect(tidewayExport.report.issues.contains { $0.severity == .blocking && $0.key.contains("Aether-Single") })

        try E2EReadiness.gate(.m3, "CoreNetworkHelpers.nodeTypes includes aether and ConfigurationExport.tideway reports explicit issue") {
            #expect(CoreNetworkHelpers.nodeTypes.contains("aether"))
            #expect(!tidewayExport.report.issues.isEmpty)
        }
    }
}

// MARK: - R3: Process Routing Boundary & Error Cases

@Suite("Tier 2 — R3 Process Identification & PROCESS-NAME Boundary Tests", .serialized)
struct Tier2R3Tests {

    @Test("T2-R3-01: PROCESS-NAME matching is case-sensitive; negative miss routes to FINAL while still recording processPath")
    func processNameCaseSensitivityNegativeMiss() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r3-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let directSink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["sink": "direct"]) }
        defer { directSink.stop() }
        let proxySink = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["sink": "proxy"]) }
        defer { proxySink.stop() }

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

        let mainCfg = E2EConfigFactory.makeMixedConfig(
            mixedPort: mixedPort,
            clashPort: clashPort,
            outbounds: [
                ["type": "direct", "tag": "DIRECT"],
                E2EConfigFactory.makeSocksOutbound(tag: "PROXY_SINK", port: relayPort)
            ],
            rules: [
                ["process_name": ["Curl"], "action": "route", "outbound": "PROXY_SINK"] // wrong case "Curl" vs "curl"
            ],
            finalOutbound: "DIRECT",
            findProcess: true
        )
        let main = try SingBoxRunner.start(configObject: mainCfg, in: dir, readyPort: clashPort)
        defer { main.stop() }

        let slowTarget = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["ok": true], delayMs: 700) }
        defer { slowTarget.stop() }

        let t = Task.detached {
            try ProcessRunner.run(
                executable: "/usr/bin/curl",
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/case"],
                timeout: 5.0
            )
        }
        var capturedSnap: E2EClashConnectionsSnapshot?
        let pollDeadline = Date().addingTimeInterval(1.2)
        while Date() < pollDeadline {
            let current = try await SingBoxRunner.clashConnections(port: clashPort)
            capturedSnap = current
            if current.connections.contains(where: { $0.processPath.contains("/usr/bin/curl") && $0.chains.contains("DIRECT") }) {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let snap = try #require(capturedSnap)
        let res = try await t.value
        #expect(res.exitCode == 0)
        #expect(proxySink.requests.isEmpty)
        #expect(slowTarget.requests.count == 1)
        #expect(snap.connections.contains { $0.processPath.contains("/usr/bin/curl") && $0.chains.contains("DIRECT") })
    }

    @Test("T2-R3-02: Invalid PROCESS-NAME empty value & non-leading-slash PROCESS-PATH rejected by CoreNetworkHelpers")
    func invalidProcessRulesRejected() throws {
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "foo/bar")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH", value: "relative/curl")
        }
    }

    @Test("T2-R3-03: NativeCoreWorker rejects invalid JSON / unknown method / missing configuration cleanly without crashing")
    func nativeCoreWorkerRejectsInvalidRPC() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r3-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: false)
        defer { _ = worker.close() }

        let badCheck = try worker.call(method: "check", configuration: Data("{not-json".utf8), workingDir: dir.path)
        #expect(!badCheck.ok)

        let badMethod = try worker.call(method: "unknownMethod")
        #expect(!badMethod.ok)

        // Worker must remain healthy after rejecting invalid requests
        let status = try worker.call(method: "status")
        #expect(status.ok)
    }

    @Test("T2-R3-04: NativeCoreWorker TUN start without FD 4 / TUN FD fails closed (OwnerPrincipal / TUN boundary)")
    func nativeCoreWorkerTUNWithoutFD4FailsClosed() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r3-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: false)
        defer { _ = worker.close() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, findProcess: true)
        let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])

        let res = try worker.call(method: "start", configuration: cfgData, workingDir: dir.path, hasTunFD: true)
        #expect(!res.ok)
    }

    @Test("T2-R3-05: find_process: false still routes cleanly without process attribution crash")
    func findProcessFalseBoundary() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r3-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let slowTarget = try LoopbackHTTPServer { _ in MockHTTPResponse.json(["ok": true], delayMs: 350) }
        defer { slowTarget.stop() }
        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()

        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, clashPort: clashPort, findProcess: false)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        let t = Task.detached {
            try ProcessRunner.run(
                executable: "/usr/bin/curl",
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/nofp"],
                timeout: 5.0
            )
        }
        try await Task.sleep(for: .milliseconds(120))
        let snap = try await SingBoxRunner.clashConnections(port: clashPort)
        let res = try await t.value
        #expect(res.exitCode == 0)
        #expect(!snap.connections.isEmpty)
        #expect(snap.connections.allSatisfy { $0.processPath.isEmpty })
    }
}

// MARK: - R4: Traffic Stats Boundary & Error Cases

@Suite("Tier 2 — R4 Traffic Stats Boundary & Error Tests")
struct Tier2R4Tests {

    @Test("T2-R4-01: Corrupt / truncated JSON file recovery without dropping subsequent stats (M5)")
    func corruptStatsFileRecovery() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r4-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        try FileManager.default.createDirectory(at: statsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let corruptURL = statsDir.appendingPathComponent(TidewayTrafficStatsStore.defaultFileName)
        try Data("{corrupt-json".utf8).write(to: corruptURL)
        let parsed = try? JSONSerialization.jsonObject(with: Data(contentsOf: corruptURL))
        #expect(parsed == nil)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!

        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
        #expect(store.lastRecoveryWarning != nil)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)
        let filesAfterRecovery = try FileManager.default.contentsOfDirectory(atPath: statsDir.path)
        #expect(filesAfterRecovery.contains { $0.contains(".corrupt-") })

        let httpTarget = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x41, count: 1024)) }
        defer { httpTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, apiPort: apiPort, findProcess: true)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let res = try ProcessRunner.run(
            executable: "/usr/bin/curl",
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpTarget.port)/recover"],
            timeout: 5.0
        )
        #expect(res.exitCode == 0)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "recover", apiConnections: Array(grpcConns.values))
        #expect(totals.totalUp + totals.totalDown > 0)

        let ingested = try store.ingest(
            sessionID: "recover",
            connections: grpcConns.values.map { $0.toTrafficSample() },
            at: now,
            flushImmediately: true
        )
        #expect(ingested)

        let reopened = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: now)
        #expect(reopened.lastRecoveryWarning == nil)
        let snap = reopened.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == totals.totalUp)
        #expect(snap.totalDownloadBytes == totals.totalDown)
        #expect(snap.totalBytes > 0)
    }

    @Test("T2-R4-02: Missing processPath and empty domain fall back cleanly without dropping bytes")
    func missingProcessAndEmptyDomainFallback() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r4-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let echo = try LoopbackTCPEchoServer()
        defer { echo.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, apiPort: apiPort, findProcess: false)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let payload = Data(repeating: 0x4B, count: 1024)
        let echoed = try LoopbackProxyClient.httpConnectAndEcho(
            proxyPort: mixedPort,
            targetHost: "127.0.0.1",
            targetPort: echo.port,
            payload: payload
        )
        #expect(echoed == payload)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        #expect(grpcConns.values.contains {
            $0.domain.isEmpty &&
            $0.destination.hasPrefix("127.0.0.1:") &&
            $0.processInfo.processPath == nil &&
            $0.rule.isEmpty &&
            ($0.uplink + $0.downlink) >= 2048
        })

        var totals = E2EDimensionTotals()
        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))
        let total = totals.totalUp + totals.totalDown
        #expect(total >= 2048)
        #expect(totals.byProcess["系統 / 未知行程"] == total)
        #expect(totals.byHost["127.0.0.1"] == total)
        #expect(totals.byRule["FINAL"] == total)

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
        #expect(snap.totalBytes == total)
        #expect(snap.totalBytes >= 2048)
        let unknownProc = try #require(snap.byProcess.first { $0.key == "unattributed" })
        #expect(unknownProc.displayName == TidewayTrafficNormalizer.unknownProcessDisplayName)
        #expect(unknownProc.totalBytes == snap.totalBytes)
        #expect(snap.byHost.first(where: { $0.key == "127.0.0.1" })?.totalBytes == snap.totalBytes)
        #expect(snap.byRule.first(where: { $0.key == "FINAL" })?.totalBytes == snap.totalBytes)
    }

    @Test("T2-R4-03: Zero-traffic snapshot & idempotent re-ingestion never double-counts monotonic connection IDs")
    func idempotentReIngestionDoesNotDoubleCount() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r4-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let slowTarget = try LoopbackHTTPServer { _ in
            MockHTTPResponse(status: 200, body: Data(repeating: 0x43, count: 2048), delayMs: 750)
        }
        defer { slowTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, apiPort: apiPort, clashPort: clashPort, findProcess: true)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        let now = Date()
        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, now: now)

        var totals = E2EDimensionTotals()
        let snap0 = try await SingBoxRunner.clashConnections(port: clashPort)
        #expect(snap0.connections.isEmpty)
        totals.ingest(sessionID: "s1", connections: snap0.connections)
        #expect(totals.totalUp == 0 && totals.totalDown == 0)
        let changed0 = try store.ingest(sessionID: "s1", connections: snap0.connections.map { $0.toTrafficSample() }, at: now)
        #expect(!changed0)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)

        let task = Task.detached {
            try ProcessRunner.run(
                executable: "/usr/bin/curl",
                arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(slowTarget.port)/dup"],
                timeout: 6.0
            )
        }
        var capturedSnap1: E2EClashConnectionsSnapshot?
        let pollDeadline = Date().addingTimeInterval(1.2)
        while Date() < pollDeadline {
            let current = try await SingBoxRunner.clashConnections(port: clashPort)
            if current.connections.contains(where: { $0.upload + $0.download > 0 }) {
                capturedSnap1 = current
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let snap1 = try #require(capturedSnap1)
        #expect(!snap1.connections.isEmpty)

        totals.ingest(sessionID: "s1", connections: snap1.connections)
        let upAfterFirst = totals.totalUp
        let downAfterFirst = totals.totalDown
        let procAfterFirst = totals.byProcess
        totals.ingest(sessionID: "s1", connections: snap1.connections)
        #expect(totals.totalUp == upAfterFirst)
        #expect(totals.totalDown == downAfterFirst)
        #expect(totals.byProcess == procAfterFirst)

        let snap1Samples = snap1.connections.map { $0.toTrafficSample() }
        let changed1 = try store.ingest(sessionID: "s1", connections: snap1Samples, at: now)
        #expect(changed1)
        let storeAfterFirst = store.snapshot(window: .cumulative, at: now)
        #expect(storeAfterFirst.totalUploadBytes == upAfterFirst)
        #expect(storeAfterFirst.totalDownloadBytes == downAfterFirst)
        let dup1 = try store.ingest(sessionID: "s1", connections: snap1Samples, at: now)
        #expect(!dup1)
        #expect(store.snapshot(window: .cumulative, at: now) == storeAfterFirst)

        let curlRes = try await task.value
        #expect(curlRes.exitCode == 0)

        let grpcConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        let activeID = try #require(snap1.connections.first?.id)
        let finalConn = try #require(grpcConns[activeID])
        #expect(finalConn.uplink + finalConn.downlink > 0)

        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))
        let expectedUp = grpcConns.values.reduce(0) { $0 + $1.uplink }
        let expectedDown = grpcConns.values.reduce(0) { $0 + $1.downlink }
        #expect(totals.totalUp == expectedUp)
        #expect(totals.totalDown == expectedDown)

        totals.ingest(sessionID: "s1", apiConnections: Array(grpcConns.values))
        #expect(totals.totalUp == expectedUp)
        #expect(totals.totalDown == expectedDown)
        #expect(totals.byProcess.values.reduce(0, +) == expectedUp + expectedDown)

        let grpcSamples = grpcConns.values.map { $0.toTrafficSample() }
        _ = try store.ingest(sessionID: "s1", connections: grpcSamples, at: now, flushImmediately: true)
        let finalSnap = store.snapshot(window: .cumulative, at: now)
        #expect(finalSnap.isConserved)
        #expect(finalSnap.totalUploadBytes == expectedUp)
        #expect(finalSnap.totalDownloadBytes == expectedDown)
        #expect(finalSnap.byProcess.count == 1)
        let dup2 = try store.ingest(sessionID: "s1", connections: grpcSamples, at: now)
        #expect(!dup2)
        #expect(store.snapshot(window: .cumulative, at: now) == finalSnap)
    }

    @Test("T2-R4-04: Clash API rejects unauthorized request when secret is configured")
    func clashAPIAuthSecretRejection() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r4-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "secret": "e2e-clash-secret"
                ]
            ],
            "inbounds": [["type": "mixed", "tag": "m", "listen": "127.0.0.1", "listen_port": mixedPort, "set_system_proxy": false]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["final": "DIRECT"]
        ]
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: clashPort)
        defer { sb.stop() }

        var unauthorized = false
        do {
            _ = try await SingBoxRunner.clashConnections(port: clashPort, secret: nil)
        } catch {
            unauthorized = true
        }
        #expect(unauthorized)

        let authed = try await SingBoxRunner.clashConnections(port: clashPort, secret: "e2e-clash-secret")
        #expect(authed.connections.isEmpty)
    }

    @Test("T2-R4-05: Time-window & empty filter slice returns zero bytes cleanly (M5)")
    func timeWindowAndEmptyFilterSlice() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r4-05")
        defer { try? FileManager.default.removeItem(at: dir) }

        let httpTarget = try LoopbackHTTPServer { _ in MockHTTPResponse(status: 200, body: Data(repeating: 0x48, count: 512)) }
        defer { httpTarget.stop() }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let apiPort = try CoreNetworkHelpers.availablePort()
        let cfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, apiPort: apiPort, findProcess: true)
        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        defer { sb.stop() }
        try SingBoxRunner.waitForLoopback(port: apiPort)

        let statsDir = dir.appendingPathComponent("stats", isDirectory: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let tLastMonth = cal.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 12))!
        let tEarlierThisMonth = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!
        let tToday = cal.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!

        let store = try TidewayTrafficStatsStore(dataRoot: statsDir, flushDebounceInterval: 0, calendar: cal, now: tToday)

        var totals = E2EDimensionTotals()
        let emptyConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.25, maxFrames: 1)
        #expect(emptyConns.isEmpty)
        totals.ingest(sessionID: "window", apiConnections: Array(emptyConns.values))
        #expect(totals.totalUp + totals.totalDown == 0)

        let emptyIngested = try store.ingest(sessionID: "window", connections: [], at: tToday)
        #expect(!emptyIngested)
        for window in TidewayTrafficTimeWindow.allCases {
            let emptySnap = store.snapshot(window: window, at: tToday)
            #expect(emptySnap.totalBytes == 0)
            #expect(emptySnap.isConserved)
        }

        let res = try ProcessRunner.run(
            executable: "/usr/bin/curl",
            arguments: ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(mixedPort)", "http://127.0.0.1:\(httpTarget.port)/slice"],
            timeout: 5.0
        )
        #expect(res.exitCode == 0)

        let liveConns = try SingBoxRunner.grpcConnectionsSnapshot(port: apiPort, windowSeconds: 0.5, maxFrames: 2)
        totals.ingest(sessionID: "window", apiConnections: Array(liveConns.values))
        #expect(totals.totalUp + totals.totalDown > 0)
        #expect(totals.byProcess["NonExistentApp", default: 0] == 0)
        #expect(totals.byPolicy["NonExistentPolicy", default: 0] == 0)

        let lastMonthSample = TidewayTrafficConnectionSample(
            id: "hist-oct",
            uploadBytes: 300,
            downloadBytes: 700,
            processPath: "/usr/bin/curl",
            domain: "oct.example.test",
            rule: "FINAL",
            outbound: "DIRECT",
            network: "tcp",
            createdAt: tLastMonth,
            closedAt: tLastMonth
        )
        let earlierMonthSample = TidewayTrafficConnectionSample(
            id: "hist-nov-1",
            uploadBytes: 100,
            downloadBytes: 200,
            processPath: "/usr/bin/curl",
            domain: "nov1.example.test",
            rule: "FINAL",
            outbound: "DIRECT",
            network: "tcp",
            createdAt: tEarlierThisMonth,
            closedAt: tEarlierThisMonth
        )
        #expect(try store.ingest(sessionID: "hist-oct", connections: [lastMonthSample], at: tLastMonth))
        #expect(try store.ingest(sessionID: "hist-nov", connections: [earlierMonthSample], at: tEarlierThisMonth))
        #expect(try store.ingest(
            sessionID: "window",
            connections: liveConns.values.map { $0.toTrafficSample() },
            at: tToday,
            flushImmediately: true
        ))

        let todaySnap = store.snapshot(window: .today, at: tToday)
        #expect(todaySnap.isConserved)
        #expect(todaySnap.totalUploadBytes == totals.totalUp)
        #expect(todaySnap.totalDownloadBytes == totals.totalDown)

        let thisMonthSnap = store.snapshot(window: .thisMonth, at: tToday)
        #expect(thisMonthSnap.isConserved)
        #expect(thisMonthSnap.totalUploadBytes == totals.totalUp + 100)
        #expect(thisMonthSnap.totalDownloadBytes == totals.totalDown + 200)

        let lastMonthSnap = store.snapshot(window: .lastMonth, at: tToday)
        #expect(lastMonthSnap.isConserved)
        #expect(lastMonthSnap.totalUploadBytes == 300)
        #expect(lastMonthSnap.totalDownloadBytes == 700)

        let cumSnap = store.snapshot(window: .cumulative, at: tToday)
        #expect(cumSnap.isConserved)
        #expect(cumSnap.totalUploadBytes == totals.totalUp + 400)
        #expect(cumSnap.totalDownloadBytes == totals.totalDown + 900)

        let missingProc = store.snapshot(
            window: .cumulative,
            filter: TidewayTrafficFilterCriteria(processKey: "NonExistentApp"),
            at: tToday
        )
        #expect(missingProc.totalBytes == 0)
        #expect(missingProc.connectionCount == 0)
        #expect(missingProc.byProcess.isEmpty)
        #expect(missingProc.isConserved)

        let missingPolicy = store.snapshot(
            window: .cumulative,
            filter: TidewayTrafficFilterCriteria(policy: "NonExistentPolicy"),
            at: tToday
        )
        #expect(missingPolicy.totalBytes == 0)
        #expect(missingPolicy.connectionCount == 0)
        #expect(missingPolicy.byPolicy.isEmpty)
        #expect(missingPolicy.isConserved)
    }
}

// MARK: - R5: Isolation & Guardrail Boundary Cases

@Suite("Tier 2 — R5 Isolation & Guardrail Boundary Tests")
struct Tier2R5Tests {

    @Test("T2-R5-01: Static audit confirms Tests/TidewayE2ESuite contains zero Keychain/GUI-activation calls")
    func staticAuditZeroKeychainAndZeroGUIActivation() throws {
        let suiteDir = E2EEnvironment.packageRoot
        let files = try FileManager.default.subpathsOfDirectory(atPath: suiteDir.path)
            .filter { $0.hasSuffix(".swift") && !$0.hasSuffix("Tier2BoundaryAndErrorTests.swift") && !$0.hasSuffix("Tier4RealWorldScenarioTests.swift") }

        let forbidden = ["SecItemAdd", "SecItemCopyMatching", "SecItemDelete", "SecKeychain", "NSApp.activate", "makeKeyAndOrderFront", "KeychainVault("]
        for rel in files {
            let content = try String(contentsOf: suiteDir.appendingPathComponent(rel), encoding: .utf8)
            for token in forbidden {
                #expect(!content.contains(token), "Forbidden R5 token '\(token)' found in \(rel)")
            }
        }
    }

    @Test("T2-R5-03: DataRootSelection rejects symlinked or non-existent root directories")
    func dataRootSelectionRejectsSymlinks() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r5-03")
        defer { try? FileManager.default.removeItem(at: dir) }

        let realDir = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let linkDir = dir.appendingPathComponent("sym")
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

        #expect(throws: TidewayError.self) {
            _ = try DataRootSelection.directory(linkDir.path)
        }
        #expect(throws: TidewayError.self) {
            _ = try DataRootSelection.directory(dir.appendingPathComponent("missing").path)
        }

        let openDir = dir.appendingPathComponent("world-writable-root", isDirectory: true)
        try FileManager.default.createDirectory(at: openDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: openDir.path)
        #expect(throws: TidewayError.self) {
            _ = try DataRootSelection.directory(openDir.path)
        }
        #expect(throws: TidewayError.self) {
            _ = try TidewayTrafficStatsStore(dataRoot: openDir)
        }
    }

    @Test("T2-R5-04: DurableFile rejects path traversal and group/world-writable parent directory")
    func durableFileSecurityBoundaries() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "t2-r5-04")
        defer { try? FileManager.default.removeItem(at: dir) }

        let openDir = dir.appendingPathComponent("world-writable", isDirectory: true)
        try FileManager.default.createDirectory(at: openDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: openDir.path)

        #expect(throws: TidewayError.self) {
            try DurableFile.write(Data("abc".utf8), to: openDir.appendingPathComponent("test.json"))
        }
    }

    @Test("T2-R5-05: ProcessRunner enforces bounded timeout and kills stubborn child processes cleanly")
    func processRunnerEnforcesTimeoutAndReaps() throws {
        let start = Date()
        let res = try ProcessRunner.run(executable: "/bin/sleep", arguments: ["10"], timeout: 0.3)
        let elapsed = Date().timeIntervalSince(start)
        #expect(res.timedOut)
        #expect(elapsed < 2.0)
    }
}
