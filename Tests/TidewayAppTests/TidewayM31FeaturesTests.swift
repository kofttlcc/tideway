import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI
@testable import TidewayNativeValidation

@Suite("Tideway M3.1 Features (F11, F12, F13, H1) Tests", .serialized)
struct TidewayM31FeaturesTests {
    private static func makePrivateTempDir(_ label: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let raw = base.appendingPathComponent("tideway-m31-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let resolved = Darwin.realpath(raw.path, nil) {
            defer { Darwin.free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return raw.resolvingSymlinksInPath()
    }

    private static func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    // MARK: - F11: Rule Explain & DNS Tester

    @Test("F11 Rule Explain evaluates target parsing, 3-tier DNS, non-terminal/terminal rules, logical, invert, rule-sets, and policy chain")
    func ruleExplainEngineComprehensiveEvaluation() async throws {
        let workDir = try Self.makePrivateTempDir("f11-workdir")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let rulesetsDir = workDir.appendingPathComponent("rulesets", isDirectory: true)
        try FileManager.default.createDirectory(at: rulesetsDir, withIntermediateDirectories: true)
        let localJSONRuleSet = """
        {
          "version": 3,
          "rules": [
            { "domain_suffix": ["openai.com", "anthropic.com"] }
          ]
        }
        """
        try Data(localJSONRuleSet.utf8).write(to: rulesetsDir.appendingPathComponent("ai.json"), options: .atomic)

        let configJSON = """
        {
          // M3.1 F11 test configuration
          "experimental": {
            "clash_api": {
              "default_mode": "Rule",
              "external_controller": "127.0.0.1:19091",
              "secret": "test-secret"
            }
          },
          "dns": {
            "servers": [
              { "type": "hosts", "tag": "tideway-hosts", "predefined": { "nas.local": ["192.168.50.10"] } },
              { "type": "fakeip", "tag": "fakeip-dns", "inet4_range": "198.18.0.0/15", "inet6_range": "fc00::/18" },
              { "type": "https", "tag": "remote-doh", "server": "1.1.1.1", "path": "/dns-query" }
            ],
            "rules": [
              { "domain": ["nas.local"], "server": "tideway-hosts" },
              { "domain_suffix": ["fake.example"], "server": "fakeip-dns" }
            ],
            "final": "remote-doh"
          },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "block", "tag": "REJECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["AutoRegion", "US-Node-01"], "default": "AutoRegion" },
            { "type": "urltest", "tag": "AutoRegion", "outbounds": ["HK-Node-01", "JP-Node-01"] },
            { "type": "shadowsocks", "tag": "HK-Node-01", "server": "hk.example.net", "server_port": 8388 },
            { "type": "vless", "tag": "JP-Node-01", "server": "jp.example.net", "server_port": 443 },
            { "type": "trojan", "tag": "US-Node-01", "server": "us.example.net", "server_port": 443 }
          ],
          "route": {
            "rule_set": [
              { "tag": "inline-ads", "type": "inline", "format": "source", "rules": [{ "domain": ["ads.bad.example"] }] },
              { "tag": "ai-local", "type": "local", "format": "source", "path": "rulesets/ai.json" },
              { "tag": "geo-srs", "type": "local", "format": "binary", "path": "rulesets/geo.srs" },
              { "tag": "remote-uncached", "type": "remote", "format": "binary", "url": "https://example.com/list.srs" }
            ],
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" },
              { "clash_mode": "Direct", "outbound": "DIRECT" },
              { "rule_set": ["inline-ads"], "action": "reject" },
              { "rule_set": ["geo-srs"], "outbound": "DIRECT" },
              { "type": "logical", "mode": "and", "rules": [{ "process_name": ["curl"] }, { "port_range": ["8000:9000"] }], "outbound": "DIRECT" },
              { "rule_set": ["ai-local"], "outbound": "Proxy" },
              { "ip_is_private": true, "outbound": "DIRECT" },
              { "ip_cidr": ["203.0.113.0/24"], "outbound": "US-Node-01" },
              { "domain_regex": ["^corp\\\\..*\\\\.internal$"], "invert": true, "port": [8443], "action": "reject" }
            ],
            "final": "DIRECT"
          }
        }
        """
        let configData = Data(configJSON.utf8)

        // 1. Target parsing
        let parsedIPv6 = TidewayRuleExplainEngine.parseTarget("[2001:4860:4860::8888]:853")
        #expect(parsedIPv6.host == "2001:4860:4860::8888")
        #expect(parsedIPv6.port == 853)
        #expect(parsedIPv6.isIPLiteral == true)

        let parsedHostPort = TidewayRuleExplainEngine.parseTarget("API.OpenAI.com.:443")
        #expect(parsedHostPort.host == "api.openai.com")
        #expect(parsedHostPort.port == 443)
        #expect(parsedHostPort.isIPLiteral == false)

        // 2. Local JSON rule-set + policy group chain resolution (live urltest selection) + Tier 1 clash_api mock + .srs warning
        let aiReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "api.openai.com:443", network: "tcp", l7Protocol: "tls", clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            liveGroupSelected: ["AutoRegion": "JP-Node-01"],
            isEngineRunning: true,
            allowLiveDNSProbe: true,
            dnsProbeTransport: { req in
                #expect(req.clashAPIController == "127.0.0.1:19091")
                #expect(req.clashAPISecret == "test-secret")
                return TidewayDNSProbeResponse(sourceLabel: "clash_api /dns/query", answers: ["104.18.7.192"])
            }
        )
        #expect(aiReport.dnsResult?.sourceLabel == "clash_api /dns/query")
        #expect(aiReport.dnsResult?.resolvedIPs == ["104.18.7.192"])
        #expect(aiReport.steps.first?.outcome == .matchedNonTerminal) // sniff non-terminal
        #expect(aiReport.matchedRuleIndex == 6)
        #expect(aiReport.outboundChain == ["Proxy", "AutoRegion", "JP-Node-01"])
        #expect(aiReport.resolvedLeafOutbound == "JP-Node-01")
        #expect(aiReport.leafEndpoint == "jp.example.net:443")
        #expect(aiReport.warnings.contains(where: { $0.contains(".srs") }))

        // 3. Hosts lookup + ip_is_private
        let hostsReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "nas.local", port: 5000, clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(hostsReport.dnsResult?.sourceLabel == "設定 Hosts")
        #expect(hostsReport.dnsResult?.resolvedIPs == ["192.168.50.10"])
        #expect(hostsReport.matchedRuleIndex == 7)
        #expect(hostsReport.resolvedLeafOutbound == "DIRECT")

        // 4. FakeIP simulation
        let fakeIPReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "app.fake.example", port: 443, clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(fakeIPReport.dnsResult?.isFakeIP == true)
        #expect(fakeIPReport.dnsResult?.sourceLabel == "FakeIP 模擬")
        #expect(fakeIPReport.dnsResult?.resolvedIPs.first == "198.18.0.2")

        // 5. Logical AND with process_name + port_range
        let logicalReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "unknown.example", port: 8443, processName: "curl", clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(logicalReport.matchedRuleIndex == 5)
        #expect(logicalReport.resolvedLeafOutbound == "DIRECT")

        // 6. Invert + port match + reject
        let invertReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "public.example", port: 8443, clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(invertReport.matchedRuleIndex == 9)
        #expect(invertReport.terminalAction == "reject")
        #expect(invertReport.resolvedLeafOutbound == "REJECT")

        // 7. Tier 3 DNS probe -> ip_cidr downstream match
        let ipCIDRReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "cidr-test.example", port: 443, clashMode: "Rule"),
            configData: configData,
            workDirectory: workDir,
            isEngineRunning: false,
            allowLiveDNSProbe: true,
            dnsProbeTransport: { _ in
                TidewayDNSProbeResponse(sourceLabel: "DoH 即時查詢 (remote-doh)", answers: ["203.0.113.42"])
            }
        )
        #expect(ipCIDRReport.dnsResult?.sourceLabel == "DoH 即時查詢 (remote-doh)")
        #expect(ipCIDRReport.matchedRuleIndex == 8)
        #expect(ipCIDRReport.resolvedLeafOutbound == "US-Node-01")

        // 8. Policy group cycle detection
        let cycleConfig = """
        {
          "outbounds": [
            { "type": "selector", "tag": "A", "outbounds": ["B"], "default": "B" },
            { "type": "selector", "tag": "B", "outbounds": ["A"], "default": "A" }
          ],
          "route": { "rules": [], "final": "A" }
        }
        """
        let cycleReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "1.1.1.1"),
            configData: Data(cycleConfig.utf8),
            allowLiveDNSProbe: false
        )
        #expect(cycleReport.warnings.contains(where: { $0.contains("循環") }))
    }

    // MARK: - F12: Connection Quick Rules

    @Test("F12 QuickRuleBuilder extracts IPv4/IPv6 CIDR, eTLD+1 suffixes, process rules, and passes sing-box schema validation")
    @MainActor
    func connectionQuickRuleBuilderAndSchemaValidation() async throws {
        // IP extraction & CIDR
        #expect(TidewayConnectionQuickRuleBuilder.buildIPCIDR(from: "104.18.7.192:443") == "104.18.7.192/32")
        #expect(TidewayConnectionQuickRuleBuilder.buildIPCIDR(from: "[2606:4700::1]:443") == "2606:4700::1/128")
        #expect(TidewayConnectionQuickRuleBuilder.buildIPCIDR(from: "[fe80::1%en0]:5353") == "fe80::1/128")
        #expect(TidewayConnectionQuickRuleBuilder.buildIPCIDR(from: "not-an-ip:443") == nil)

        // Domain & eTLD+1 suffixes
        #expect(TidewayConnectionQuickRuleBuilder.extractExactDomain(from: "Api.OpenAI.COM.") == "api.openai.com")
        #expect(TidewayConnectionQuickRuleBuilder.extractExactDomain(from: "8.8.8.8") == nil)
        #expect(TidewayConnectionQuickRuleBuilder.extractDomainSuffix(from: "sub.api.openai.com") == "openai.com")
        #expect(TidewayConnectionQuickRuleBuilder.extractDomainSuffix(from: "www.bbc.co.uk") == "bbc.co.uk")
        #expect(TidewayConnectionQuickRuleBuilder.extractDomainSuffix(from: "portal.edu.tw") == "portal.edu.tw")

        // Process extraction
        #expect(
            TidewayConnectionQuickRuleBuilder.extractProcessNameMatch(
                executableName: "Safari",
                appBundlePath: "/Applications/Safari.app",
                processPath: "/Applications/Safari.app/Contents/MacOS/Safari"
            ) == "/Applications/Safari.app/"
        )
        #expect(
            TidewayConnectionQuickRuleBuilder.extractProcessPathMatch(
                processPath: "/usr/bin/curl"
            ) == "/usr/bin/curl"
        )

        // Missing metadata omits unavailable actions cleanly
        let ipOnlyMeta = TidewayConnectionRuleMetadata(domain: "", destination: "1.1.1.1:443")
        let ipOnlyActions = TidewayConnectionQuickRuleBuilder.availableQuickActions(for: ipOnlyMeta)
        #expect(ipOnlyActions.map(\.kind) == [.ipCIDR])

        // Full metadata produces all 5 rule types & validates against sing-box.schema.json
        let fullMeta = TidewayConnectionRuleMetadata(
            domain: "cdn.example.co.uk",
            destination: "93.184.216.34:443",
            processPath: "/Applications/Safari.app/Contents/MacOS/Safari",
            executableName: "Safari",
            appBundlePath: "/Applications/Safari.app"
        )
        let fullActions = TidewayConnectionQuickRuleBuilder.availableQuickActions(for: fullMeta)
        #expect(fullActions.map(\.kind) == [.domainSuffix, .domain, .ipCIDR, .processName, .processPath])

        let schemaURL = try NativeProductEnvironment.locateSchemaFile()
        let validator = try NativeValidationContext.prepare(schemaBytes: try Data(contentsOf: schemaURL), catalogProjectionBytes: nil)

        var compiledRules: [[String: Any]] = []
        for candidate in fullActions {
            let dict = try TidewayConnectionQuickRuleBuilder.makeSingBoxRuleDictionary(
                kind: candidate.kind,
                matchValue: candidate.matchValue,
                targetPolicy: candidate.kind == .ipCIDR ? "REJECT" : "Proxy"
            )
            compiledRules.append(dict)
        }
        let fullConfig: [String: Any] = [
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "rules": compiledRules,
                "final": "DIRECT"
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: fullConfig, options: [.sortedKeys])
        let session = NativeDocumentSession(source: NativeByteSource(bytes))
        let snapshot = await session.snapshot()
        let validationReport = await NativeValidation.evaluate(
            snapshot,
            context: validator,
            policy: .init(targetOS: "darwin", availableBuildTags: nil, implementedAppIDs: nil, includeRuntimeReminder: false)
        )
        #expect(validationReport.state == .conforms)
        #expect(validationReport.diagnostics.filter { $0.severity == .error }.isEmpty)
    }

    @Test("F12 TidewayConfigCoordinator.addQuickRuleAndHotReload inserts after preamble, preserves comments, and prevents duplicates")
    @MainActor
    func coordinatorQuickRulePriorityInsertionAndDuplicateGuard() async throws {
        let dir = try Self.makePrivateTempDir("f12-coord")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()

        let configText = """
        {
          // Leading comment must be preserved
          "log": { "level": "info" },
          "services": [{ "type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": 19090 }],
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": {
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" },
              { "clash_mode": "Direct", "outbound": "DIRECT" },
              { "clash_mode": "Global", "outbound": "Proxy" },
              { "domain_suffix": ["existing.example"], "action": "route", "outbound": "DIRECT" }
            ],
            "final": "Proxy"
          }
        }
        """
        let cfgURL = dir.appendingPathComponent("config.jsonc")
        try Data(configText.utf8).write(to: cfgURL, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: Data(configText.utf8),
            name: "quick-rule-test",
            origin: cfgURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let draft = TidewayConnectionQuickRuleBuilder.makeRuleDraft(
            kind: .domainSuffix,
            matchValue: "openai.com",
            targetPolicy: "Proxy"
        )
        let firstOutcome = await ws.tideway.addQuickRuleAndHotReload(draft)
        #expect(firstOutcome == .applied(hotReloaded: false))

        let rulesAfterFirst = TidewayCSTModel.rawRouteRules(ws.editor)
        #expect(rulesAfterFirst.count == 6)
        // Inserted right after the 4 preamble rules (index 4), BEFORE existing.example (now index 5)
        #expect((rulesAfterFirst[4]["domain_suffix"] as? [String]) == ["openai.com"])
        #expect((rulesAfterFirst[5]["domain_suffix"] as? [String]) == ["existing.example"])

        let savedText = String(decoding: ws.editor.snapshot?.source.bytes ?? Data(), as: UTF8.self)
        #expect(savedText.contains("// Leading comment must be preserved"))

        // Second identical quick rule should be detected as duplicate at index 4
        let duplicateOutcome = await ws.tideway.addQuickRuleAndHotReload(draft)
        #expect(duplicateOutcome == .duplicate(existingIndex: 4))
        #expect(TidewayCSTModel.rawRouteRules(ws.editor).count == 6)

        await ws.cancelActiveWorkForClose()
    }

    // MARK: - F13: Menu Bar & Network Awareness

    @Test("F13 TerminalProxyCommandBuilder handles mixed, http+socks, IPv6 listen, auth skip, and pure-TUN nil")
    func terminalProxyCommandBuilderCases() throws {
        let mixedCfg = """
        {
          "inbounds": [
            { "type": "tun", "tag": "tun-in", "address": ["198.18.0.1/15"] },
            { "type": "mixed", "tag": "mixed-in", "listen": "0.0.0.0", "listen_port": 7890 }
          ]
        }
        """
        #expect(
            TidewayTerminalProxyCommandBuilder.buildCommand(fromConfigData: Data(mixedCfg.utf8))
                == "export https_proxy=http://127.0.0.1:7890 http_proxy=http://127.0.0.1:7890 all_proxy=socks5://127.0.0.1:7890"
        )

        let ipv6SeparateCfg = """
        {
          "inbounds": [
            { "type": "http", "listen": "::1", "listen_port": 8080 },
            { "type": "socks", "listen": "127.0.0.1", "listen_port": 1080 }
          ]
        }
        """
        #expect(
            TidewayTerminalProxyCommandBuilder.buildCommand(fromConfigData: Data(ipv6SeparateCfg.utf8))
                == "export https_proxy=http://[::1]:8080 http_proxy=http://[::1]:8080 all_proxy=socks5://127.0.0.1:1080"
        )

        let pureTUNAndAuthCfg = """
        {
          "inbounds": [
            { "type": "tun", "tag": "tun-in", "address": ["198.18.0.1/15"] },
            { "type": "mixed", "listen": "127.0.0.1", "listen_port": 7890, "users": [{ "username": "u", "password": "p" }] }
          ]
        }
        """
        #expect(TidewayTerminalProxyCommandBuilder.buildCommand(fromConfigData: Data(pureTUNAndAuthCfg.utf8)) == nil)
    }

    @Test("F13 Network Awareness evaluator, reducer cooldown, interface filter, store, and Watchdog pause/resume coordination")
    @MainActor
    func networkAwarenessEvaluatorReducerAndWatchdogIntegration() async throws {
        // 1. Validation & Evaluator
        let invalidIPv4 = TidewayNetworkAwarenessRule(
            name: "bad",
            matchType: .ipv4CIDR,
            matchValue: "fd00::/8",
            action: .pauseTUN
        )
        #expect(TidewayNetworkAwarenessEvaluator.validate(rule: invalidIPv4) != nil)

        let ssidRule = TidewayNetworkAwarenessRule(
            name: "Office WiFi",
            matchType: .wifiSSID,
            matchValue: "Corp-5G",
            action: .pauseTUN,
            priority: 1
        )
        let v4Rule = TidewayNetworkAwarenessRule(
            name: "Home Subnet",
            matchType: .ipv4CIDR,
            matchValue: "192.168.50.0/24",
            action: .resumeTUN,
            priority: 2
        )
        let v6Rule = TidewayNetworkAwarenessRule(
            name: "Lab IPv6",
            matchType: .ipv6CIDR,
            matchValue: "fd12:3456::/32",
            action: .pauseTUN,
            priority: 0
        )

        #expect(
            TidewayNetworkAwarenessEvaluator.evaluate(
                ssid: "Corp-5G",
                localAddresses: ["192.168.50.10", "fd12:3456::99%en0"],
                rules: [ssidRule, v4Rule, v6Rule]
            )?.id == v6Rule.id
        )
        #expect(
            TidewayNetworkAwarenessEvaluator.evaluate(
                ssid: "Corp-5G",
                localAddresses: ["192.168.50.10"],
                rules: [ssidRule, v4Rule]
            )?.id == ssidRule.id
        )
        #expect(
            TidewayNetworkAwarenessEvaluator.evaluate(
                ssid: nil,
                localAddresses: ["192.168.50.10"],
                rules: [ssidRule, v4Rule]
            )?.id == v4Rule.id
        )

        // 2. Interface & Address filter excludes utun / loopback / link-local
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeInterface(name: "utun4", flags: IFF_UP | IFF_RUNNING) == false)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeInterface(name: "lo0", flags: IFF_UP | IFF_RUNNING | IFF_LOOPBACK) == false)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeInterface(name: "awdl0", flags: IFF_UP | IFF_RUNNING) == false)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeInterface(name: "en0", flags: IFF_UP | IFF_RUNNING) == true)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeAddress("fe80::1%en0") == false)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeAddress("169.254.1.2") == false)
        #expect(TidewayNetworkEnvironmentObserver.shouldIncludeAddress("192.168.50.10") == true)

        // 3. Reducer loop prevention & cooldown
        var reducer = TidewayNetworkAwarenessReducer(cooldownSeconds: 5.0)
        let t0 = Date(timeIntervalSince1970: 1000)
        let snap1 = TidewayNetworkEnvironmentSnapshot(ssid: "Corp-5G", localAddresses: ["10.0.0.5"])
        #expect(reducer.process(snapshot: snap1, rules: [ssidRule, v4Rule], enabled: true, now: t0) == .trigger(ssidRule))
        #expect(reducer.process(snapshot: snap1, rules: [ssidRule, v4Rule], enabled: true, now: t0.addingTimeInterval(1)) == .noChange)

        let snap2 = TidewayNetworkEnvironmentSnapshot(ssid: nil, localAddresses: ["192.168.50.10"])
        #expect(reducer.process(snapshot: snap2, rules: [ssidRule, v4Rule], enabled: true, now: t0.addingTimeInterval(2)) == .throttled)

        let snap3 = TidewayNetworkEnvironmentSnapshot(ssid: nil, localAddresses: ["192.168.50.11"])
        #expect(reducer.process(snapshot: snap3, rules: [ssidRule, v4Rule], enabled: true, now: t0.addingTimeInterval(6)) == .trigger(v4Rule))

        // 4. Store persistence under dataRoot (independent of sing-box JSON)
        let dir = try Self.makePrivateTempDir("f13-store")
        defer { try? FileManager.default.removeItem(at: dir) }
        let awarenessStore = TidewayNetworkAwarenessStore(dataRoot: dir)
        try awarenessStore.save(TidewayNetworkAwarenessState(enabled: true, rules: [ssidRule, v4Rule]))
        let reloaded = awarenessStore.load()
        #expect(reloaded.enabled == true)
        #expect(reloaded.rules == [ssidRule, v4Rule])

        // 5. Watchdog coordination: pauseTUN suppresses Watchdog without erasing alwaysOnProxy
        let guardianStore = TidewayGuardianStore(dataRoot: dir)
        try guardianStore.savePreferences(TidewayGuardianPreferences(autoStartAtLoginAndEnableTUN: false, alwaysOnProxy: true, watchdogEnabled: true, watchdogIntervalSeconds: 8))
        struct NoOpRunner: LaunchAgentCommandRunner {
            func runLaunchctl(_ arguments: [String]) throws -> (exitCode: Int32, output: String) {
                (0, "")
            }
        }
        let watchdog = TidewayTUNWatchdogCoordinator(
            store: guardianStore,
            launchAgentManager: TidewayLaunchAgentManager(
                launchAgentsDirectory: dir.appendingPathComponent("agents", isDirectory: true),
                currentExecutablePath: TidewayLaunchAgentManager.protectedExecutablePath,
                runner: NoOpRunner()
            ),
            allowUninstalledLaunchAgentOverride: true,
            installSystemMonitors: false,
            environment: TidewayTUNWatchdogCoordinator.Environment(
                now: { Date() },
                isRuntimeAvailable: { true },
                isManagementReady: { true },
                managementBlockedCode: { nil },
                isBusyOrUnsaved: { false },
                isEngineRunning: { false },
                isObservationLive: { false },
                reconnectObservation: {},
                queryHealth: {
                    NativeTUNHealthReport(helperReachable: true, leaseActive: false, workerAlive: false, utunFDOwned: false, utunInterfaceUp: false, utunAddressMatched: false, routesIntact: false, dnsIntact: false, pfAnchorIntact: false, networkScopeChanged: false, otherVPNConflict: false, detail: nil)
                },
                repairInPlace: {
                    NativeTUNHealthReport(helperReachable: true, leaseActive: false, workerAlive: false, utunFDOwned: false, utunInterfaceUp: false, utunAddressMatched: false, routesIntact: false, dnsIntact: false, pfAnchorIntact: false, networkScopeChanged: false, otherVPNConflict: false, detail: nil)
                },
                notifyWakeToCore: {},
                ensurePureTUNAndStart: { false },
                rebuildTUN: { false },
                runWakeDataPlaneProbe: { .healthy },
                deliverNotification: { _ in },
                onPureTUNEnforced: {}
            )
        )
        #expect(watchdog.shouldKeepTUNRunning == true)
        watchdog.setNetworkAwarenessTUNPaused(true)
        #expect(watchdog.isTUNPausedByNetworkAwareness == true)
        #expect(watchdog.shouldKeepTUNRunning == false)
        #expect(watchdog.preferences.alwaysOnProxy == true)
        watchdog.setNetworkAwarenessTUNPaused(false)
        #expect(watchdog.isTUNPausedByNetworkAwareness == false)
        #expect(watchdog.shouldKeepTUNRunning == true)
    }

    @Test("F13 Automated profile switch skips unsaved workspace without modal alert and switches clean workspace")
    @MainActor
    func automatedProfileSwitchingBehavior() async throws {
        let dir = try Self.makePrivateTempDir("f13-switch")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()

        let docA = """
        {
          "log": { "level": "info" },
          "outbounds": [{ "type": "direct", "tag": "DIRECT" }],
          "route": { "rules": [], "final": "DIRECT" }
        }
        """
        let docB = """
        {
          "log": { "level": "warn" },
          "outbounds": [{ "type": "direct", "tag": "DIRECT" }],
          "route": { "rules": [], "final": "DIRECT" }
        }
        """
        let fileA = dir.appendingPathComponent("a.jsonc")
        let fileB = dir.appendingPathComponent("b.jsonc")
        try Data(docA.utf8).write(to: fileA, options: .atomic)
        try Data(docB.utf8).write(to: fileB, options: .atomic)

        try await ws.createAndActivateDocument(bytes: Data(docA.utf8), name: "ProfileA", origin: fileA.path, workDirectory: dir, autoSaveScaffolding: false)
        try await ws.save()
        let savedDocA = try #require(ws.activeDocument)

        try await ws.createAndActivateDocument(bytes: Data(docB.utf8), name: "ProfileB", origin: fileB.path, workDirectory: dir, autoSaveScaffolding: false)
        try await ws.save()

        // Make unsaved edit in ProfileB -> automated switch must safely decline without popping NSAlert
        try await TidewayCSTModel.setFinalOutbound(ws.editor, target: "DIRECT")
        #expect(ws.hasUnsavedState == true)
        let declined = await ws.tideway.switchProfile(savedDocA, applyIfRunning: true, automated: true)
        #expect(declined == false)
        #expect(ws.activeDocument?.name == "ProfileB")

        // Save ProfileB -> automated switch succeeds cleanly
        try await ws.save()
        let switched = await ws.tideway.switchProfile(savedDocA, applyIfRunning: true, automated: true)
        #expect(switched == true)
        #expect(ws.activeDocument?.id == savedDocA.id)

        await ws.cancelActiveWorkForClose()
    }

    // MARK: - H1: Version Bump & Xcode Signing Bundle Symlink Guards

    @Test("H1 Version metadata uses 20.14 in About fallback and package_release_candidate.py")
    func versionMetadataUses2014() throws {
        #expect(TidewayAboutInfo.fallbackShortVersion == "20.14")
        #expect(TidewayAboutInfo.fallbackBuildVersion == "20261126")

        let pkgScript = Self.repoRootURL().appendingPathComponent("scripts/package_release_candidate.py")
        let text = try String(contentsOf: pkgScript, encoding: .utf8)
        #expect(text.contains(#"DEFAULT_APP_VERSION = "20.14""#))
        #expect(text.contains(#"DEFAULT_APP_BUILD = "20261126""#))
    }

    @Test("H1 prepare_xcode_signing_bundle.py --overwrite succeeds normally and rejects Candidate/app symlinks")
    func prepareXcodeSigningBundleOverwriteSymlinkGuard() throws {
        let dir = try Self.makePrivateTempDir("h1-signing-bundle")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeApp = dir.appendingPathComponent("SourceApp/TidewayApp.app", isDirectory: true)
        let contents = fakeApp.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "local.tideway.app.native.development", "CFBundleShortVersionString": "20.14"],
            format: .xml,
            options: 0
        )
        try plistData.write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)

        let dest = dir.appendingPathComponent("XcodeSigning", isDirectory: true)
        let externalCanary = dir.appendingPathComponent("ExternalTarget", isDirectory: true)
        try FileManager.default.createDirectory(at: externalCanary, withIntermediateDirectories: true)
        let canaryFile = externalCanary.appendingPathComponent("keep.txt")
        try Data("intact".utf8).write(to: canaryFile, options: .atomic)

        let scriptPath = Self.repoRootURL().appendingPathComponent("scripts/prepare_xcode_signing_bundle.py").path

        func runPrep(extraArgs: [String]) throws -> Int32 {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [scriptPath, "--app", fakeApp.path, "--destination", dest.path] + extraArgs
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        }

        // 1. Initial preparation + normal --overwrite succeeds
        #expect(try runPrep(extraArgs: []) == 0)
        #expect(try runPrep(extraArgs: ["--overwrite"]) == 0)

        // 2. Replace Candidate/TidewayApp.app with a symlink -> --overwrite must fail without touching target
        let candidateApp = dest.appendingPathComponent("Candidate/TidewayApp.app")
        try FileManager.default.removeItem(at: candidateApp)
        try FileManager.default.createSymbolicLink(at: candidateApp, withDestinationURL: externalCanary)
        #expect(try runPrep(extraArgs: ["--overwrite"]) != 0)
        #expect(FileManager.default.fileExists(atPath: canaryFile.path) == true)

        // 3. Replace Candidate itself with a symlink -> --overwrite must fail without touching target
        let candidateParent = dest.appendingPathComponent("Candidate")
        try FileManager.default.removeItem(at: candidateParent)
        try FileManager.default.createSymbolicLink(at: candidateParent, withDestinationURL: externalCanary)
        #expect(try runPrep(extraArgs: ["--overwrite"]) != 0)
        #expect(FileManager.default.fileExists(atPath: canaryFile.path) == true)
    }

    // MARK: - Iteration 2 Regression Tests (Bugs 1–3 & Reviewer Cleanups)

    @Test("F11 Regression: bare-action hijack-dns, reject/block, route, and multi-key AND indeterminate+notMatched")
    func ruleExplainBareActionsAndMultiKeyAndRegression() async throws {
        // 1. Bare hijack-dns + bare reject
        let bareConfigJSON = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "block", "tag": "REJECT" },
            { "type": "shadowsocks", "tag": "US-Node", "server": "us.example.net", "server_port": 8388 }
          ],
          "route": {
            "rules": [
              { "action": "sniff" },
              { "action": "hijack-dns" },
              { "action": "reject", "method": "drop" }
            ],
            "final": "DIRECT"
          }
        }
        """
        let bareData = Data(bareConfigJSON.utf8)

        let dnsQueryReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "example.com:53", port: 53, network: "udp", l7Protocol: "dns"),
            configData: bareData,
            allowLiveDNSProbe: false
        )
        #expect(dnsQueryReport.steps[0].outcome == .matchedNonTerminal)
        #expect(dnsQueryReport.matchedRuleIndex == 1)
        #expect(dnsQueryReport.terminalAction == "hijack-dns")
        #expect(dnsQueryReport.resolvedLeafOutbound == "hijack-dns")

        let tlsQueryReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "example.com:443", port: 443, network: "tcp", l7Protocol: "tls"),
            configData: bareData,
            allowLiveDNSProbe: false
        )
        #expect(tlsQueryReport.steps[1].outcome == .skipped)
        #expect(tlsQueryReport.matchedRuleIndex == 2)
        #expect(tlsQueryReport.terminalAction == "reject")
        #expect(tlsQueryReport.resolvedLeafOutbound == "REJECT")

        // 2. Bare route (explicit action="route" and implicit action with outbound)
        let bareRouteJSON = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "shadowsocks", "tag": "US-Node", "server": "us.example.net", "server_port": 8388 }
          ],
          "route": {
            "rules": [
              { "action": "route", "outbound": "US-Node" }
            ],
            "final": "DIRECT"
          }
        }
        """
        let bareRouteReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "any.example:443"),
            configData: Data(bareRouteJSON.utf8),
            allowLiveDNSProbe: false
        )
        #expect(bareRouteReport.matchedRuleIndex == 0)
        #expect(bareRouteReport.terminalAction == "route")
        #expect(bareRouteReport.resolvedLeafOutbound == "US-Node")

        let implicitBareRouteJSON = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "shadowsocks", "tag": "US-Node", "server": "us.example.net", "server_port": 8388 }
          ],
          "route": {
            "rules": [
              { "outbound": "DIRECT" }
            ],
            "final": "US-Node"
          }
        }
        """
        let implicitReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "any.example:443"),
            configData: Data(implicitBareRouteJSON.utf8),
            allowLiveDNSProbe: false
        )
        #expect(implicitReport.matchedRuleIndex == 0)
        #expect(implicitReport.resolvedLeafOutbound == "DIRECT")

        // 3. Multi-key AND: ip_cidr (indeterminate because no IP) + process_name (notMatched) -> .skipped (not .indeterminate)
        let multiKeyJSON = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": {
            "rules": [
              { "ip_cidr": ["10.0.0.0/8"], "process_name": ["curl"], "outbound": "DIRECT" }
            ],
            "final": "DIRECT"
          }
        }
        """
        let multiKeyReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "unresolved.example", port: 443, processName: "Safari"),
            configData: Data(multiKeyJSON.utf8),
            allowLiveDNSProbe: false
        )
        #expect(multiKeyReport.steps.first?.outcome == .skipped)
        #expect(multiKeyReport.usedFinalFallback == true)
    }

    @Test("F11 Regression: IPv6 clash_api.external_controller hits live [::1] /dns/query without fallback")
    func ruleExplainIPv6ClashAPIControllerLiveLoopback() async throws {
        let p1 = TidewayRuleExplainEngine.parseControllerHostAndPort("[::1]:19091")
        #expect(p1?.host == "::1")
        #expect(p1?.port == 19091)
        let p2 = TidewayRuleExplainEngine.parseControllerHostAndPort("[::1]")
        #expect(p2?.host == "::1")
        #expect(p2?.port == nil)
        let p3 = TidewayRuleExplainEngine.parseControllerHostAndPort("127.0.0.1:9090")
        #expect(p3?.host == "127.0.0.1")
        #expect(p3?.port == 9090)
        let p4 = TidewayRuleExplainEngine.parseControllerHostAndPort("localhost")
        #expect(p4?.host == "localhost")
        #expect(p4?.port == nil)

        // Spin up a real IPv6 loopback HTTP mock on [::1]:<ephemeral>
        let listenFD = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        #expect(listenFD >= 0)
        var reuse: Int32 = 1
        Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = 0
        addr.sin6_addr = in6addr_loopback
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(listenFD, saPtr, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        #expect(bindRC == 0)
        #expect(Darwin.listen(listenFD, 4) == 0)

        var boundAddr = sockaddr_in6()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let nameRC = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.getsockname(listenFD, saPtr, &boundLen)
            }
        }
        #expect(nameRC == 0)
        let port = Int(UInt16(bigEndian: boundAddr.sin6_port))
        #expect(port > 0)

        let serverTask = Task.detached {
            var clientAddr = sockaddr_in6()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in6>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.accept(listenFD, saPtr, &clientLen)
                }
            }
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }

            var reqBuf = [UInt8](repeating: 0, count: 4096)
            _ = Darwin.recv(clientFD, &reqBuf, reqBuf.count, 0)

            let body = #"{"Status":0,"Answer":[{"type":1,"data":"203.0.113.99"}]}"#
            let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            let bytes = Array(response.utf8)
            _ = bytes.withUnsafeBytes { rawBuf in
                Darwin.send(clientFD, rawBuf.baseAddress, rawBuf.count, 0)
            }
        }
        defer {
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
            serverTask.cancel()
        }

        let configJSON = """
        {
          "experimental": {
            "clash_api": {
              "external_controller": "[::1]:\(port)",
              "secret": "v6-secret"
            }
          },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": {
            "rules": [
              { "ip_cidr": ["203.0.113.0/24"], "outbound": "DIRECT" }
            ],
            "final": "DIRECT"
          }
        }
        """

        let report = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "ipv6-api-test.example:443"),
            configData: Data(configJSON.utf8),
            isEngineRunning: true,
            allowLiveDNSProbe: true
        )
        #expect(report.dnsResult?.sourceLabel == "clash_api /dns/query")
        #expect(report.dnsResult?.resolvedIPs == ["203.0.113.99"])
        #expect(report.matchedRuleIndex == 0)
    }

    @Test("F12 Regression: comma-containing .app bundle and binary paths succeed in QuickRuleBuilder, CSTModel, and schema validation")
    @MainActor
    func connectionQuickRuleCommaInAppAndBinaryPath() async throws {
        let meta = TidewayConnectionRuleMetadata(
            domain: "",
            destination: "1.1.1.1:443",
            processPath: "/Applications/Foo, Bar.app/Contents/MacOS/Foo",
            executableName: "Foo",
            appBundlePath: "/Applications/Foo, Bar.app"
        )
        let actions = TidewayConnectionQuickRuleBuilder.availableQuickActions(for: meta)
        let procNameAction = try #require(actions.first { $0.kind == .processName })
        let procPathAction = try #require(actions.first { $0.kind == .processPath })
        #expect(procNameAction.matchValue == "/Applications/Foo, Bar.app/")
        #expect(procPathAction.matchValue == "/Applications/Foo, Bar.app/Contents/MacOS/Foo")

        let nameDict = try TidewayConnectionQuickRuleBuilder.makeSingBoxRuleDictionary(
            kind: .processName,
            matchValue: procNameAction.matchValue,
            targetPolicy: "Proxy"
        )
        #expect((nameDict["process_path_regex"] as? [String]) == ["^/Applications/Foo, Bar\\.app/"])

        let pathDict = try TidewayConnectionQuickRuleBuilder.makeSingBoxRuleDictionary(
            kind: .processPath,
            matchValue: procPathAction.matchValue,
            targetPolicy: "DIRECT"
        )
        #expect((pathDict["process_path"] as? [String]) == ["/Applications/Foo, Bar.app/Contents/MacOS/Foo"])

        // Validate against sing-box.schema.json
        let schemaURL = try NativeProductEnvironment.locateSchemaFile()
        let validator = try NativeValidationContext.prepare(schemaBytes: try Data(contentsOf: schemaURL), catalogProjectionBytes: nil)
        let cfg: [String: Any] = [
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "rules": [nameDict, pathDict],
                "final": "DIRECT"
            ]
        ]
        let cfgBytes = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])
        let session = NativeDocumentSession(source: NativeByteSource(cfgBytes))
        let snapshot = await session.snapshot()
        let report = await NativeValidation.evaluate(
            snapshot,
            context: validator,
            policy: .init(targetOS: "darwin", availableBuildTags: nil, implementedAppIDs: nil, includeRuntimeReminder: false)
        )
        #expect(report.state == .conforms)
        #expect(report.diagnostics.filter { $0.severity == .error }.isEmpty)

        // Manual comma-separated multi-process input in TidewayRulesPage must still split cleanly
        var manualDraft = TidewayRuleDraft()
        manualDraft.kind = .processName
        manualDraft.matchValue = "Safari, curl"
        manualDraft.targetPolicy = "Proxy"
        let manualDict = try TidewayCSTModel.compileRuleDictionary(from: manualDraft)
        #expect((manualDict["process_name"] as? [String]) == ["Safari", "curl"])

        // End-to-end workspace upsert + duplicate check + projection round-trip
        let dir = try Self.makePrivateTempDir("f12-comma-app")
        defer { try? FileManager.default.removeItem(at: dir) }
        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        let baseCfg = """
        {
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": {
            "rules": [],
            "final": "Proxy"
          }
        }
        """
        let cfgURL = dir.appendingPathComponent("config.jsonc")
        try Data(baseCfg.utf8).write(to: cfgURL, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: Data(baseCfg.utf8),
            name: "comma-app-test",
            origin: cfgURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let nameDraft = TidewayConnectionQuickRuleBuilder.makeRuleDraft(
            kind: .processName,
            matchValue: procNameAction.matchValue,
            targetPolicy: "Proxy"
        )
        let pathDraft = TidewayConnectionQuickRuleBuilder.makeRuleDraft(
            kind: .processPath,
            matchValue: procPathAction.matchValue,
            targetPolicy: "DIRECT"
        )
        #expect(await ws.tideway.addQuickRuleAndHotReload(nameDraft) == .applied(hotReloaded: false))
        #expect(await ws.tideway.addQuickRuleAndHotReload(pathDraft) == .applied(hotReloaded: false))
        #expect(await ws.tideway.addQuickRuleAndHotReload(nameDraft) == .duplicate(existingIndex: 1))

        // Verify round-trip decoding preserves explicitMatchItems (pathDraft inserted at 0 before nameDraft at 1)
        let projection = ws.tideway.projection
        #expect(projection.rules.count == 2)
        #expect(projection.rules[0].draft.explicitMatchItems == ["/Applications/Foo, Bar.app/Contents/MacOS/Foo"])
        #expect(projection.rules[1].draft.explicitMatchItems == ["/Applications/Foo, Bar.app/"])

        await ws.cancelActiveWorkForClose()
    }

    @Test("Tier-5 Bug 1 Regression: appendPickedProcessMatchItem preserves comma-containing processName/processPath on new pick and append")
    @MainActor
    func processPickerHelperPreservesCommaContainingEntriesOnNewPickAndAppend() async throws {
        // 1. New pick with comma on empty .processName draft
        var newNameDraft = TidewayRuleDraft()
        newNameDraft.kind = .processName
        newNameDraft.targetPolicy = "Proxy"
        newNameDraft.appendPickedProcessMatchItem("Acme, Inc")
        #expect(newNameDraft.matchValue == "Acme, Inc")
        #expect(newNameDraft.explicitMatchItems == ["Acme, Inc"])
        let newNameDict = try TidewayCSTModel.compileRuleDictionary(from: newNameDraft)
        #expect((newNameDict["process_name"] as? [String]) == ["Acme, Inc"])

        // 2. New pick with comma on empty .processPath draft, followed by appending another comma-containing path
        var newPathDraft = TidewayRuleDraft()
        newPathDraft.kind = .processPath
        newPathDraft.targetPolicy = "DIRECT"
        newPathDraft.appendPickedProcessMatchItem("/Applications/Acme, Inc.app/Contents/MacOS/Acme")
        newPathDraft.appendPickedProcessMatchItem("/Applications/Foo, Bar.app/Contents/MacOS/Foo")
        #expect(newPathDraft.explicitMatchItems == [
            "/Applications/Acme, Inc.app/Contents/MacOS/Acme",
            "/Applications/Foo, Bar.app/Contents/MacOS/Foo"
        ])
        let newPathDict = try TidewayCSTModel.compileRuleDictionary(from: newPathDraft)
        #expect((newPathDict["process_path"] as? [String]) == [
            "/Applications/Acme, Inc.app/Contents/MacOS/Acme",
            "/Applications/Foo, Bar.app/Contents/MacOS/Foo"
        ])

        // 3. Existing rule loaded from CST ("Foo, Bar") + picker append "Safari" + deduplication + workspace round-trip
        let dir = try Self.makePrivateTempDir("tier5-bug1-picker")
        defer { try? FileManager.default.removeItem(at: dir) }
        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        let baseCfg = """
        {
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": {
            "rules": [
              { "process_name": ["Foo, Bar"], "action": "route", "outbound": "Proxy" }
            ],
            "final": "Proxy"
          }
        }
        """
        let cfgURL = dir.appendingPathComponent("config.jsonc")
        try Data(baseCfg.utf8).write(to: cfgURL, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: Data(baseCfg.utf8),
            name: "tier5-bug1",
            origin: cfgURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        var loadedDraft = try #require(ws.tideway.projection.rules.first?.draft)
        #expect(loadedDraft.matchValue == "Foo, Bar")
        #expect(loadedDraft.explicitMatchItems == ["Foo, Bar"])

        loadedDraft.appendPickedProcessMatchItem("Safari")
        loadedDraft.appendPickedProcessMatchItem("Foo, Bar") // duplicate ignored
        #expect(loadedDraft.explicitMatchItems == ["Foo, Bar", "Safari"])
        #expect(loadedDraft.matchValue == "Foo, Bar, Safari")

        try await TidewayCSTModel.upsertRule(ws.editor, draft: loadedDraft)
        ws.tideway.refreshProjection()
        let updatedDraft = try #require(ws.tideway.projection.rules.first?.draft)
        #expect(updatedDraft.explicitMatchItems == ["Foo, Bar", "Safari"])

        let updatedDict = try TidewayCSTModel.compileRuleDictionary(from: updatedDraft)
        #expect((updatedDict["process_name"] as? [String]) == ["Foo, Bar", "Safari"])

        await ws.cancelActiveWorkForClose()
    }

    @Test("Tier-5 Bug 2 Regression: syncAndReload rolls back rollbackRevisionIDOnFailure when reconcileRuntimeForRecoveryIfNeeded fails")
    @MainActor
    func syncAndReloadRollsBackRevisionWhenRecoveryReconciliationFails() async throws {
        let dir = try Self.makePrivateTempDir("tier5-bug2-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }

        let initialConfig = """
        {
          "log": { "level": "warn" },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17890, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT" }
        }
        """
        let cfgURL = dir.appendingPathComponent("config.jsonc")
        try Data(initialConfig.utf8).write(to: cfgURL, options: .atomic)

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "a", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let pin = NativeCodePin(
            binary: URL(fileURLWithPath: "/usr/bin/true"),
            sha256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            requirement: "test-peer"
        )

        let ws = NativeAppWorkspace(dataRoot: dir)
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: dir,
                clientPin: pin,
                agentPin: pin,
                transport: .init(
                    control: { req in
                        var reply = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "rejected")
                        reply.manifestDigest = manifest.manifestDigest
                        reply.effectiveUID = geteuid()
                        reply.peerPID = getpid()
                        reply.peerRequirement = pin.requirement
                        reply.serviceRequirement = pin.requirement
                        reply.childrenJoined = false
                        switch req.command {
                        case "hello":
                            reply.stage = "authenticated"
                        case "query", "stop":
                            reply.stage = "recoveryRequired"
                            reply.code = "cleanupOutcomeUnknown"
                            reply.message = "simulated persistent recoveryRequired"
                        default:
                            reply.stage = "recoveryRequired"
                            reply.code = "cleanupOutcomeUnknown"
                        }
                        return reply
                    },
                    pushRaw: { bytes in
                        let frame = try NativeChunkFrame.decode(bytes)
                        var ack = NativeRuntimeReceipt(sessionID: frame.sessionID, operationID: frame.operationID, stage: "chunk")
                        ack.receivedOffset = frame.offset + UInt64(frame.payload.count)
                        ack.window = 1
                        return ack
                    }
                )
            )
        }
        await ws.start()
        try await ws.createAndActivateDocument(
            bytes: Data(initialConfig.utf8),
            name: "tier5-bug2-doc",
            origin: cfgURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let rev1 = try #require(ws.editor.dataSavedVersionID)
        let digest1 = try #require(ws.editor.snapshot?.source.digest)
        #expect(ws.tideway.projection.networkDNS.mixedPort == 17890)

        var recoveryReceipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "recoveryRequired")
        recoveryReceipt.code = "cleanupOutcomeUnknown"
        recoveryReceipt.message = "simulated unresolved core recovery"
        ws.runtime.receive(recoveryReceipt)
        #expect(ws.runtime.requiresCoreRecovery == true)

        try await TidewayCSTModel.setInboundSettings(ws.editor, mixedPort: 27890, allowLAN: true)
        ws.tideway.refreshProjection()
        #expect(ws.tideway.projection.networkDNS.mixedPort == 27890)

        let syncOK = await ws.tideway.syncAndReload(applyToRunningCore: true, rollbackRevisionIDOnFailure: rev1)
        #expect(syncOK == false)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.editor.snapshot?.source.digest == digest1)
        #expect(ws.tideway.projection.networkDNS.mixedPort == 17890)
        #expect(ws.tideway.bannerMessage != nil)

        await ws.cancelActiveWorkForClose()
    }

    @Test("Gap 3 Regression: TidewayRulesPage.processNameModePreview respects explicitMatchItems containing commas")
    func processNameModePreviewRespectsExplicitMatchItemsWithCommas() {
        // Comma-containing wildcard item must stay single mode1b item rather than splitting into mixed modes
        let wildcardPreview = TidewayRulesPage.processNameModePreview(
            "Foo, Bar*",
            explicitItems: ["Foo, Bar*"]
        )
        #expect(wildcardPreview?.mode == "mode1b")
        #expect(wildcardPreview?.isError == false)

        // Contrast: without explicitItems, the same string splits into "Foo" (mode1a) + "Bar*" (mode1b) -> mixed error
        let splitFallback = TidewayRulesPage.processNameModePreview("Foo, Bar*", explicitItems: nil)
        #expect(splitFallback?.mode == "mixed")
        #expect(splitFallback?.isError == true)

        // Two mode1a items with commas remain valid mode1a
        let multiMode1a = TidewayRulesPage.processNameModePreview(
            "Acme, Inc, Foo, Bar",
            explicitItems: ["Acme, Inc", "Foo, Bar"]
        )
        #expect(multiMode1a?.mode == "mode1a")
        #expect(multiMode1a?.isError == false)

        // Mixed explicitItems (processName + .app bundle prefix) accurately warns mixed
        let mixedPreview = TidewayRulesPage.processNameModePreview(
            "Acme, Inc, /Applications/Safari.app/",
            explicitItems: ["Acme, Inc", "/Applications/Safari.app/"]
        )
        #expect(mixedPreview?.mode == "mixed")
        #expect(mixedPreview?.isError == true)

        // Single .app bundle prefix with comma stays mode3
        let appPrefixPreview = TidewayRulesPage.processNameModePreview(
            "/Applications/Acme, Inc.app/",
            explicitItems: ["/Applications/Acme, Inc.app/"]
        )
        #expect(appPrefixPreview?.mode == "mode3")
        #expect(appPrefixPreview?.isError == false)
    }
}
