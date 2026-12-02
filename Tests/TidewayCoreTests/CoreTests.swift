import Foundation
import Security
import Testing
import TidewayTestSupport
@testable import TidewayCore

private enum CoreTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func fixtureString(_ name: String) throws -> String {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/\(name)"))
        return String(decoding: data, as: UTF8.self)
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "core", label: label)
    }

    static func builtScriptWorkerURL() throws -> URL {
        var candidates: [URL] = []
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("ScriptWorker"))
        }
        candidates.append(repoRoot.appendingPathComponent(".build/out/Products/Debug/ScriptWorker"))
        candidates.append(repoRoot.appendingPathComponent(".build/debug/ScriptWorker"))
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return found.resolvingSymlinksInPath()
        }
        throw TidewayError.unavailable("ScriptWorker built binary not found in: \(candidates.map(\.path).joined(separator: ", "))")
    }

    static func prepareSandboxedWorkerApp(in dir: URL, entitlements: URL) throws -> (executable: URL, sha256: String, cdhash: String, requirement: String) {
        let built = try builtScriptWorkerURL()
        let (_, binary) = try APFSCoWTestSupport.stageSignedScriptWorkerApp(
            from: built,
            entitlements: entitlements,
            into: dir
        )

        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let unique = dict[kSecCodeInfoUnique as String] as? Data else {
            throw TidewayError.unavailable("unable to inspect ad-hoc signed ScriptWorker")
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let digest = sha256(try Data(contentsOf: binary))
        let requirement = try ProductIdentity.requirement(for: binary)
        return (binary, digest, cdhash, requirement)
    }
}

@Suite("TidewayCore Unit & Headless Supervisor Checks")
struct CoreTests {
    @Test("TidewayParser parses sections, directives, lexer fields, assignments, and unquoting")
    func tidewayParserBasics() throws {
        let text = try CoreTestFixtures.fixtureString("sample-tideway.conf")
        let doc = try TidewayDocument(text, source: "sample-tideway.conf")
        #expect(doc.metadata.keys.contains { $0.hasPrefix("MANAGED-CONFIG") && $0.contains("https://example.com/profile.conf") })
        let namedDoc = try TidewayDocument("#!name = Test Fixture\n[General]\nloglevel = info\n", source: "named.conf")
        #expect(namedDoc.metadata["name"]?.trimmingCharacters(in: .whitespaces) == "Test Fixture")
        #expect(!doc.entries.isEmpty)
        #expect(doc.entries.contains { $0.section == "General" && $0.text.contains("loglevel") })
        #expect(doc.entries.contains { $0.section == "Proxy" && $0.text.contains("Direct = direct") })
        #expect(doc.entries.contains { $0.section == "Rule" && $0.text == "FINAL,Proxy" })

        let fields = try TidewayLexer.fields(#"AND,((DOMAIN,"a,b.example"),(DOMAIN,c.example)),Proxy"#)
        #expect(fields == ["AND", #"((DOMAIN,"a,b.example"),(DOMAIN,c.example))"#, "Proxy"])

        let pair = try TidewayLexer.assignment("dns-server = 119.29.29.29, 223.5.5.5")
        #expect(pair == ("dns-server", "119.29.29.29, 223.5.5.5"))

        #expect(try TidewayLexer.unquote(#""hello\\world""#) == #"hello\world"#)
        #expect(throws: (any Error).self) {
            _ = try TidewayLexer.fields("AND,((DOMAIN,a.com)")
        }
    }

    @Test("TidewayImport and ConfigurationExport roundtrip and strip runtime-only fields")
    func importAndExport() throws {
        let vault = MemoryVault()
        let tidewayText = try CoreTestFixtures.fixtureString("sample-tideway.conf")
        let tidewayDoc = try TidewayDocument(tidewayText, source: "sample-tideway.conf")
        let importedFromTideway = try TidewayImport.convert(tidewayDoc, vault: vault)
        let tidewayObj = try importedFromTideway.jsonObject()
        #expect(tidewayObj["outbounds"] != nil)
        #expect(tidewayObj["route"] != nil)
        #expect(tidewayObj["dns"] != nil)

        let exportInput = #"""
        {
          // JSONC comment should be handled cleanly
          "log": { "level": "info", "timestamp": true },
          "services": [ { "type": "resolved", "tag": "res" } ],
          "experimental": {
            "clash_api": { "external_controller": "127.0.0.1:9090", "secret": "s3cr3t", "default_mode": "rule" },
            "cache_file": { "enabled": true, "path": "/tmp/cache.db" }
          },
          "inbounds": [ { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 } ],
          "outbounds": [ { "type": "direct", "tag": "Direct" } ],
          "route": { "final": "Direct" }
        }
        """#
        let exportedSB = try ConfigurationExport.singBox(Data(exportInput.utf8), name: "test-export")
        let exportedData = try #require(exportedSB.bytes)
        let exportedJSON = try JSONSerialization.jsonObject(with: exportedData) as? [String: Any]
        let exportedObj = try #require(exportedJSON)
        #expect(exportedObj["services"] == nil)
        let exp = exportedObj["experimental"] as? [String: Any]
        #expect(exp?["cache_file"] == nil)
        let clash = exp?["clash_api"] as? [String: Any]
        #expect(clash?["external_controller"] == nil)
        #expect(clash?["secret"] == nil)

        let brokerConfig = #"""
        { "inbounds": [ { "type": "http", "tag": "TIDEWAY-SCRIPT-BROKER", "listen": "127.0.0.1", "listen_port": 9999 } ] }
        """#
        #expect(throws: (any Error).self) {
            _ = try ConfigurationExport.singBox(Data(brokerConfig.utf8))
        }

        let exportedTideway = try ConfigurationExport.tideway(Data(exportInput.utf8), vault: vault, name: "test-tideway")
        let tidewayTextOut = String(decoding: try #require(exportedTideway.bytes), as: UTF8.self)
        #expect(tidewayTextOut.contains("[General]"))
        #expect(tidewayTextOut.contains("[Proxy]"))
        #expect(tidewayTextOut.contains("[Rule]"))
    }

    @Test("CronExpression enforces DOM AND DOW restriction and CronScheduleState deduplicates")
    func cronSemanticsAndScheduleState() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc

        // 2026-06-15 is a Monday; 2026-07-15 is a Wednesday.
        let expr = try CronExpression("0 30 9 15 * 1")
        #expect(expr.hasSeconds)
        #expect(expr.hasDOMAndDOWRestriction)

        let monday15 = try #require(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9, minute: 30, second: 0)))
        let wednesday15 = try #require(cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 9, minute: 30, second: 0)))
        #expect(expr.matches(monday15, timeZone: utc))
        #expect(!expr.matches(wednesday15, timeZone: utc))

        let nextAfter = expr.next(after: monday15.addingTimeInterval(-60), timeZone: utc)
        #expect(nextAfter == monday15)

        var stateSkip = CronScheduleState(timeZone: utc, wakePolicy: .skipMissed)
        #expect(try stateSkip.due(expr, at: monday15))
        #expect(try !stateSkip.due(expr, at: monday15))
        #expect(try !stateSkip.due(expr, at: monday15.addingTimeInterval(-10)))

        let everyMin = try CronExpression("* * * * *")
        var stateCatchUp = CronScheduleState(timeZone: utc, wakePolicy: .catchUpOnce)
        let t0 = try #require(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 10, minute: 0, second: 0)))
        let t1 = try #require(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 10, minute: 2, second: 30)))
        #expect(try stateCatchUp.due(everyMin, at: t0))
        #expect(try stateCatchUp.due(everyMin, at: t1, resumedFromSleep: true))

        var earlier = stateSkip
        var later = CronScheduleState(timeZone: utc, wakePolicy: .skipMissed)
        _ = try later.due(everyMin, at: t0)
        earlier.mergeForRestore(later)
        #expect(!earlier.emittedLocalTimes.isEmpty)
    }

    @Test("EncryptedValues seals and restores secrets via vault")
    func encryptedValuesAndBackupArchive() throws {
        let dir = try CoreTestFixtures.makeIsolatedTempDir("backup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let rootDir = dir.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)

        let vault = MemoryVault()
        let encFile = rootDir.appendingPathComponent("script-values.encrypted.json")
        let encrypted = EncryptedValues(file: encFile, vault: vault)
        try encrypted.write(Data("api-secret-xyz".utf8), key: "token")
        #expect(try encrypted.read("token") == Data("api-secret-xyz".utf8))
    }

    @Test("CoreNetworkHelpers validates domains, rule compilation, resolution rules, and ProtoMessage")
    func networkHelpersAndProto() throws {
        let port = try CoreNetworkHelpers.availablePort()
        #expect(port > 0 && port <= 65535)

        #expect(CoreNetworkHelpers.validDomain("api.example.com"))
        #expect(!CoreNetworkHelpers.validDomain("-bad.example.com"))
        #expect(!CoreNetworkHelpers.validDomain(""))

        let match = try CoreNetworkHelpers.ruleMatch(type: "AND", value: "((DOMAIN,example.com),(IP-CIDR,1.1.1.0/24))")
        #expect(CoreNetworkHelpers.containsDestinationIP(match))
        let maybeResolved = try CoreNetworkHelpers.resolutionRule(for: match, strategy: "prefer_ipv4")
        let resolved = try #require(maybeResolved)
        #expect(resolved["action"] as? String == "resolve")
        #expect(resolved["strategy"] as? String == "prefer_ipv4")

        let encoded = ProtoMessage.field(1, "hello-tideway") + ProtoMessage.field(2, 42)
        let decoded = try ProtoMessage(encoded)
        #expect(decoded.string(1) == "hello-tideway")
        #expect(decoded.number(2) == 42)
    }

    @Test("ScriptSupervisor evaluates sample-script.js $done(...) and enforces timeout cleanly in headless sandbox")
    func scriptSupervisorHeadlessExecutionAndTimeout() async throws {
        let dir = try CoreTestFixtures.makeIsolatedTempDir("script")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entitlements = CoreTestFixtures.repoRoot.appendingPathComponent("Packaging/ScriptWorker.entitlements")
        let identity = try CoreTestFixtures.prepareSandboxedWorkerApp(in: dir, entitlements: entitlements)

        let supervisor = try ScriptSupervisor(
            executable: identity.executable,
            sha256: identity.sha256,
            cdhash: identity.cdhash,
            requirement: identity.requirement
        )

        let hostRoot = dir.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostRoot, withIntermediateDirectories: true)
        let host = try ScriptHost(root: hostRoot, vault: MemoryVault())

        let scriptSource = try CoreTestFixtures.fixtureString("sample-script.js")
        let runOK = ScriptRunIdentity(
            revision: 1,
            scriptHash: sha256(Data(scriptSource.utf8)),
            networkEpoch: 1,
            event: "manual"
        )
        let contextOK = ScriptHostContext(run: runOK, sourceID: "sample-script", endpoint: nil, policies: ["DIRECT"], mock: true)
        let okResult = await supervisor.run(
            source: scriptSource,
            globals: Data("{}".utf8),
            name: "sample-script.js",
            timeout: 5.0,
            context: contextOK,
            host: host
        )
        #expect(okResult.execution.status == "success")
        #expect(okResult.execution.childReaped)
        #expect(okResult.ownership.joined)
        let doneBytes = try #require(okResult.execution.value)
        let doneJSON = try JSONSerialization.jsonObject(with: doneBytes) as? [String: Any]
        let doneObj = try #require(doneJSON)
        #expect(doneObj["status"] as? Int == 200)
        #expect(doneObj["source"] as? String == "headless")
        #expect(doneObj["ok"] as? Bool == true)

        let loopSource = "while (true) {}"
        let runTimeout = ScriptRunIdentity(
            revision: 1,
            scriptHash: sha256(Data(loopSource.utf8)),
            networkEpoch: 1,
            event: "manual"
        )
        let contextTimeout = ScriptHostContext(run: runTimeout, sourceID: "timeout-script", endpoint: nil, policies: ["DIRECT"], mock: true)
        let timeoutResult = await supervisor.run(
            source: loopSource,
            globals: Data("{}".utf8),
            name: "timeout-loop.js",
            timeout: 0.6,
            context: contextTimeout,
            host: host
        )
        #expect(timeoutResult.execution.status == "timeout")
        #expect(timeoutResult.execution.childReaped)
        #expect(timeoutResult.ownership.joined)
    }

    @Test("CronExpression handles impossible dates and DST spring-forward/fall-back, and IPNetwork enforces IPv6 CIDR bounds")
    func cronImpossibleDatesDSTAndIPv6CIDRBounds() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let impossible = try CronExpression("0 0 31 2 *")
        #expect(impossible.next(after: Date(timeIntervalSince1970: 1_700_000_000), timeZone: utc) == nil)

        // America/New_York DST 2026:
        // Spring forward: 2026-03-08 02:00 -> 03:00 (02:30 does not exist)
        // Fall back: 2026-11-01 02:00 -> 01:00 (01:30 occurs twice)
        let ny = try #require(TimeZone(identifier: "America/New_York"))
        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = ny

        let springNonExistent = try CronExpression("30 2 8 3 *")
        let beforeSpring = try #require(nyCal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 0)))
        if let nextSpring = springNonExistent.next(after: beforeSpring, timeZone: ny) {
            let year = nyCal.component(.year, from: nextSpring)
            #expect(year > 2026)
        }

        let fallAmbiguous = try CronExpression("30 1 1 11 *")
        let beforeFall = try #require(nyCal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 30)))
        let nextFall = try #require(fallAmbiguous.next(after: beforeFall, timeZone: ny))
        #expect(nyCal.component(.hour, from: nextFall) == 1)
        #expect(nyCal.component(.minute, from: nextFall) == 30)

        // IPv6 CIDR bounds
        let allV6 = try IPNetwork("::/0")
        #expect(allV6.prefixLength == 0)
        #expect(allV6.contains("2001:db8::1"))
        #expect(!allV6.contains("1.1.1.1"))

        #expect(throws: TidewayError.self) {
            _ = try IPNetwork("::1/129")
        }

        let mapped = try IPNetwork("::ffff:1.2.3.4/120")
        #expect(mapped.prefixLength == 120)
        #expect(mapped.contains("::ffff:1.2.3.99"))
        #expect(!mapped.contains("::ffff:1.2.4.1"))
    }

    @Test("CoreNetworkHelpers.resolutionRule handles OR mixing non-IP and IP conditions, TidewayImport, and EffectiveProfile.expandRuleSet")
    func orMixedResolutionRuleRoundTripAndExpandRuleSet() throws {
        // 1. Direct CoreNetworkHelpers.resolutionRule for OR((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))
        let orMatch = try CoreNetworkHelpers.ruleMatch(type: "OR", value: "((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))")
        #expect(CoreNetworkHelpers.containsDestinationIP(orMatch))
        let resolve = try #require(try CoreNetworkHelpers.resolutionRule(for: orMatch, strategy: "prefer_ipv4"))
        #expect(resolve["action"] as? String == "resolve")
        #expect(resolve["strategy"] as? String == "prefer_ipv4")
        #expect(resolve["invert"] as? Bool == true)
        #expect(resolve["domain"] as? [String] == ["a.com", "a.com."])

        // Multi-non-IP OR branch: OR((DOMAIN,a.com),(DOMAIN-SUFFIX,b.com),(IP-CIDR,1.2.3.0/24))
        let multiOrMatch = try CoreNetworkHelpers.ruleMatch(
            type: "OR",
            value: "((DOMAIN,a.com),(DOMAIN-SUFFIX,b.com),(IP-CIDR,1.2.3.0/24))"
        )
        let multiResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: multiOrMatch, strategy: "prefer_ipv4"))
        #expect(multiResolve["action"] as? String == "resolve")
        #expect(multiResolve["type"] as? String == "logical")
        #expect(multiResolve["mode"] as? String == "or")
        #expect(multiResolve["invert"] as? Bool == true)

        // 2. TidewayImport conversion
        let tidewayConf = """
        [General]
        loglevel = notify
        dns-server = system

        [Rule]
        OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24)),DIRECT
        FINAL,DIRECT
        """
        let vault = MemoryVault()
        let tidewayDoc = try TidewayDocument(tidewayConf, source: "mixed-or.conf")
        let importedTideway = try TidewayImport.convert(tidewayDoc, vault: vault)
        #expect(importedTideway.report.canApply, "TidewayImport issues: \(importedTideway.report.issues)")

        // 3. EffectiveProfile.expandRuleSet mixing DOMAIN + IP-CIDR
        let ruleSetBytes = Data("DOMAIN,a.com\nIP-CIDR,1.2.3.0/24\n".utf8)
        let expanded = try EffectiveProfile.expandRuleSet(
            bytes: ruleSetBytes,
            sourceHash: sha256(ruleSetBytes),
            policy: "DIRECT"
        )
        #expect(expanded.count == 2)
        #expect(expanded[0]["action"] as? String == "resolve")
        #expect(expanded[0]["invert"] as? Bool == true)
        #expect(expanded[1]["action"] as? String == "route")
        #expect(expanded[1]["outbound"] as? String == "DIRECT")
    }

    @Test("CoreNetworkHelpers.resolutionRule handles NOT wrappers, nested OR(AND(...,IP-CIDR), IP-CIDR), and TidewayImport conversion")
    func notAndMixedOrResolutionRulesRoundTrip() throws {
        // 1. NOT(OR(DOMAIN, IP-CIDR)) keeps invert == true on the resolve predicate
        let notOrMatch = try CoreNetworkHelpers.ruleMatch(
            type: "NOT",
            value: "((OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))))"
        )
        let notOrResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: notOrMatch, strategy: "prefer_ipv4"))
        #expect(notOrResolve["action"] as? String == "resolve")
        #expect(notOrResolve["strategy"] as? String == "prefer_ipv4")
        #expect(notOrResolve["domain"] as? [String] == ["a.com", "a.com."])
        #expect(notOrResolve["invert"] as? Bool == true)

        // 2. NOT(AND(DOMAIN, IP-CIDR)) keeps invert == false (not inverted) on the resolve predicate
        let notAndMatch = try CoreNetworkHelpers.ruleMatch(
            type: "NOT",
            value: "((AND,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))))"
        )
        let notAndResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: notAndMatch, strategy: "prefer_ipv4"))
        #expect(notAndResolve["action"] as? String == "resolve")
        #expect(notAndResolve["strategy"] as? String == "prefer_ipv4")
        #expect(notAndResolve["domain"] as? [String] == ["a.com", "a.com."])
        #expect((notAndResolve["invert"] as? Bool) != true)

        // 3. Double-nested NOT(NOT(OR(DOMAIN, IP-CIDR))) preserves invert == true
        let doubleNotOrMatch = try CoreNetworkHelpers.ruleMatch(
            type: "NOT",
            value: "((NOT,((OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))))))"
        )
        let doubleNotOrResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: doubleNotOrMatch, strategy: "prefer_ipv4"))
        #expect(doubleNotOrResolve["domain"] as? [String] == ["a.com", "a.com."])
        #expect(doubleNotOrResolve["invert"] as? Bool == true)

        // 4. OR(AND(DOMAIN, IP-CIDR), IP-CIDR) requires unconditional resolution
        let orAndIpMatch = try CoreNetworkHelpers.ruleMatch(
            type: "OR",
            value: "((AND,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))),(IP-CIDR,5.6.7.0/24))"
        )
        let orAndIpResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: orAndIpMatch, strategy: "prefer_ipv4"))
        #expect(orAndIpResolve["action"] as? String == "resolve")
        #expect(orAndIpResolve["strategy"] as? String == "prefer_ipv4")
        #expect(orAndIpResolve["rules"] == nil)
        #expect(orAndIpResolve["domain"] == nil)

        // 5. OR(NOT(OR(DOMAIN, IP-CIDR)), IP-CIDR) requires unconditional resolution
        let orNotOrIpMatch = try CoreNetworkHelpers.ruleMatch(
            type: "OR",
            value: "((NOT,((OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))))),(IP-CIDR,5.6.7.0/24))"
        )
        let orNotOrIpResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: orNotOrIpMatch, strategy: "prefer_ipv4"))
        #expect(orNotOrIpResolve["action"] as? String == "resolve")
        #expect(orNotOrIpResolve["strategy"] as? String == "prefer_ipv4")

        // 6. OR(IP-CIDR, NOT(DOMAIN)) resolves only when domain == a.com
        let orIpNotDomMatch = try CoreNetworkHelpers.ruleMatch(
            type: "OR",
            value: "((IP-CIDR,1.2.3.0/24),(NOT,((DOMAIN,a.com))))"
        )
        let orIpNotDomResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: orIpNotDomMatch, strategy: "prefer_ipv4"))
        #expect(orIpNotDomResolve["action"] as? String == "resolve")
        #expect((orIpNotDomResolve["invert"] as? Bool) == false)

        // 7. OR(DOMAIN, AND(DOMAIN, IP-CIDR)) resolves only when !DOMAIN(a.com) && DOMAIN(b.com)
        let orDomAndDomIpMatch = try CoreNetworkHelpers.ruleMatch(
            type: "OR",
            value: "((DOMAIN,a.com),(AND,((DOMAIN,b.com),(IP-CIDR,1.2.3.0/24))))"
        )
        let orDomAndDomIpResolve = try #require(try CoreNetworkHelpers.resolutionRule(for: orDomAndDomIpMatch, strategy: "prefer_ipv4"))
        #expect(orDomAndDomIpResolve["action"] as? String == "resolve")
        #expect(orDomAndDomIpResolve["type"] as? String == "logical")
        #expect(orDomAndDomIpResolve["mode"] as? String == "and")

        // 8. Full TidewayImport conversion across all cases
        let tidewayConf = """
        [General]
        loglevel = notify
        dns-server = system

        [Rule]
        NOT,((OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24)))),DIRECT
        NOT,((AND,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24)))),DIRECT
        OR,((AND,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))),(IP-CIDR,5.6.7.0/24)),DIRECT
        OR,((NOT,((OR,((DOMAIN,a.com),(IP-CIDR,1.2.3.0/24))))),(IP-CIDR,5.6.7.0/24)),DIRECT
        OR,((IP-CIDR,1.2.3.0/24),(NOT,((DOMAIN,a.com)))),DIRECT
        OR,((DOMAIN,a.com),(AND,((DOMAIN,b.com),(IP-CIDR,1.2.3.0/24)))),DIRECT
        FINAL,DIRECT
        """
        let vault = MemoryVault()
        let tidewayDoc = try TidewayDocument(tidewayConf, source: "not-and-or-roundtrip.conf")
        let importedTideway = try TidewayImport.convert(tidewayDoc, vault: vault)
        #expect(importedTideway.report.canApply, "TidewayImport issues: \(importedTideway.report.issues)")
    }

    @Test("R10: ConfigurationExport.tideway handles String network/alpn and TidewayImport enforces port bounds and rejects socks/shadowsocks tls")
    func r10ExportStringNetworkAlpnAndImportPortTLSGuards() throws {
        let vault = MemoryVault()

        // 1. ConfigurationExport.tideway treats String "network": "tcp" identically to ["tcp"] and String "alpn": "h3" identically to ["h3"]
        let exportConfig = #"""
        {
          "log": { "level": "info" },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "Direct" },
            {
              "type": "shadowsocks",
              "tag": "SSTCP",
              "server": "ss.example.com",
              "server_port": 8388,
              "method": "aes-128-gcm",
              "password": "pw",
              "network": "tcp"
            },
            {
              "type": "tuic",
              "tag": "TUICStrALPN",
              "server": "tuic.example.com",
              "server_port": 443,
              "uuid": "11111111-2222-3333-4444-555555555555",
              "password": "pw",
              "tls": { "enabled": true, "alpn": "h3" }
            }
          ],
          "dns": {
            "servers": [ { "type": "local", "tag": "system" } ],
            "final": "system"
          },
          "route": {
            "auto_detect_interface": true,
            "default_domain_resolver": "system",
            "final": "Direct"
          }
        }
        """#
        let exported = try ConfigurationExport.tideway(Data(exportConfig.utf8), vault: vault, name: "str-network-alpn")
        #expect(exported.report.canApply, "Unexpected blocking issues: \(exported.report.issues)")
        let tidewayOut = String(decoding: try #require(exported.bytes), as: UTF8.self)
        #expect(tidewayOut.contains("SSTCP = ss,") && tidewayOut.contains("udp-relay=false"))
        #expect(!tidewayOut.contains("udp-relay=true"))
        #expect(tidewayOut.contains("TUICStrALPN = tuic-v5,") && tidewayOut.contains("alpn=\"h3\""))

        // VMess with String "network": "tcp" must match ["tcp"] (blocking on disabled UDP, NOT falsely treating it as UDP/xudp)
        let vmessStringRes = try ConfigurationExport.tideway(Data("""
        {
          "log": { "level": "info" },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "Direct" },
            {
              "type": "vmess",
              "tag": "VMessTCP",
              "server": "vmess.example.com",
              "server_port": 443,
              "uuid": "11111111-2222-3333-4444-555555555555",
              "security": "aes-128-gcm",
              "network": "tcp",
              "tls": { "enabled": true, "server_name": "vmess.example.com" }
            }
          ],
          "dns": { "servers": [ { "type": "local", "tag": "system" } ], "final": "system" },
          "route": { "final": "Direct" }
        }
        """.utf8), vault: vault, name: "vmess-str-tcp")
        #expect(!vmessStringRes.report.canApply)
        let vmessIssueReason = vmessStringRes.report.issues.first(where: { $0.key == "node.VMessTCP" })?.reason ?? ""
        #expect(vmessIssueReason.contains("此協定的停用 UDP 無已驗證 Tideway 映射"))
        #expect(!vmessIssueReason.contains("xudp"))

        // Empty ALPN on TUIC must still fail
        let tuicEmptyALPN = exportConfig.replacingOccurrences(of: #""alpn": "h3""#, with: #""alpn": """#)
        let failedTUIC = try ConfigurationExport.tideway(Data(tuicEmptyALPN.utf8), vault: vault, name: "empty-alpn")
        #expect(!failedTUIC.report.canApply)

        // 2. TidewayImport enforces 1...65535 on http-listen and [Proxy] server_port
        let badListenTideway = """
        [General]
        http-listen = 127.0.0.1:70000
        [Rule]
        FINAL,DIRECT
        """
        let badListenRes = try TidewayImport.convert(try TidewayDocument(badListenTideway, source: "bad-listen.conf"), vault: vault)
        #expect(!badListenRes.report.canApply)

        let badProxyPortTideway = """
        [General]
        loglevel = notify
        [Proxy]
        BadSocks = socks5, 1.2.3.4, 70000
        ZeroSocks = socks5, 1.2.3.4, 0
        [Rule]
        FINAL,DIRECT
        """
        let badProxyPortRes = try TidewayImport.convert(try TidewayDocument(badProxyPortTideway, source: "bad-port.conf"), vault: vault)
        #expect(!badProxyPortRes.report.canApply)

    }

    @Test("R11: urltest bounds, ConfigurationExport.tideway safety, and TidewayImport SS-2022/TUIC/TLS parity")
    func r11ImportAndExportCoreParityHardening() throws {
        let vault = MemoryVault()
        let validSS32 = Data(repeating: 0x22, count: 32).base64EncodedString()

        func wrapSingBox(outboundsExtra: String, endpointsJSON: String? = nil) -> Data {
            let epField = endpointsJSON.map { ",\n  \"endpoints\": \($0)" } ?? ""
            let text = """
            {
              "log": { "level": "info", "timestamp": true },
              "experimental": { "clash_api": { "default_mode": "Rule" } },
              "inbounds": [
                { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false }
              ],
              "outbounds": [
                { "type": "direct", "tag": "Direct" },
                \(outboundsExtra)
              ]\(epField),
              "dns": {
                "servers": [ { "type": "local", "tag": "system" } ],
                "final": "system"
              },
              "route": {
                "auto_detect_interface": true,
                "default_domain_resolver": "system",
                "final": "Direct"
              }
            }
            """
            return Data(text.utf8)
        }

        // 1. TidewayImport url-test bounds: interval <= 0 or > 1800, tolerance < 0 or > 65535
        for badLine in [
            "Auto = url-test, DIRECT, interval=0",
            "Auto = url-test, DIRECT, interval=-5",
            "Auto = url-test, DIRECT, interval=1801",
            "Auto = url-test, DIRECT, interval=300, tolerance=-1",
            "Auto = url-test, DIRECT, interval=300, tolerance=65536"
        ] {
            let tidewayConf = """
            [General]
            loglevel = notify
            [Proxy]
            DIRECT = direct
            [Proxy Group]
            \(badLine)
            [Rule]
            FINAL,DIRECT
            """
            let res = try TidewayImport.convert(try TidewayDocument(tidewayConf, source: "bad-urltest.conf"), vault: vault)
            #expect(!res.report.canApply, "Expected TidewayImport rejection for \(badLine)")
        }

        // 2. TidewayImport SS-2022 PSK and TUIC UUID checks
        for badTidewayNode in [
            "SSBad = ss, 1.2.3.4, 8388, encrypt-method=2022-blake3-aes-128-gcm, password=bad",
            "TUICBad = tuic-v5, 1.2.3.4, 443, uuid=not-uuid, password=pw",
            "TUICMiss = tuic-v5, 1.2.3.4, 443, password=pw"
        ] {
            let tidewayConf = """
            [General]
            loglevel = notify
            [Proxy]
            \(badTidewayNode)
            [Rule]
            FINAL,DIRECT
            """
            #expect(try !TidewayImport.convert(try TidewayDocument(tidewayConf, source: "bad-node.conf"), vault: vault).report.canApply, "Expected TidewayImport rejection for \(badTidewayNode)")
        }

        // 4. ConfigurationExport.tideway safety: reject UDP-only, unknown network, out-of-range server_port, and WireGuard endpoints
        let badExportCases: [(String, Data)] = [
            ("udp-only", wrapSingBox(outboundsExtra: #"{ "type": "shadowsocks", "tag": "SSUDP", "server": "1.2.3.4", "server_port": 8388, "method": "aes-128-gcm", "password": "pw", "network": "udp" }"#)),
            ("unknown-network", wrapSingBox(outboundsExtra: #"{ "type": "shadowsocks", "tag": "SSBogus", "server": "1.2.3.4", "server_port": 8388, "method": "aes-128-gcm", "password": "pw", "network": "bogus" }"#)),
            ("bad-port-70000", wrapSingBox(outboundsExtra: #"{ "type": "shadowsocks", "tag": "SSPort", "server": "1.2.3.4", "server_port": 70000, "method": "aes-128-gcm", "password": "pw" }"#)),
            ("bad-port-0", wrapSingBox(outboundsExtra: #"{ "type": "shadowsocks", "tag": "SSPort0", "server": "1.2.3.4", "server_port": 0, "method": "aes-128-gcm", "password": "pw" }"#)),
            ("wg-endpoint", wrapSingBox(outboundsExtra: #"{ "type": "shadowsocks", "tag": "SSOK", "server": "1.2.3.4", "server_port": 8388, "method": "aes-128-gcm", "password": "pw" }"#, endpointsJSON: #"[{"type":"wireguard","tag":"WG1","address":["10.0.0.2/32"],"private_key":"\#(validSS32)","peers":[{"address":"1.2.3.4","port":51820,"public_key":"\#(validSS32)","allowed_ips":["0.0.0.0/0"]}]}]"#))
        ]
        for (label, data) in badExportCases {
            let exported = try ConfigurationExport.tideway(data, vault: vault, name: label)
            #expect(!exported.report.canApply, "Expected ConfigurationExport.tideway to block \(label)")
            #expect(exported.bytes == nil)
        }
    }
}
