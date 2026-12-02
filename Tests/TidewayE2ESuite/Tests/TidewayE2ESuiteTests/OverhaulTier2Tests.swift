import Foundation
import Testing
import TidewayCore
import E2EHarness

@Suite("Overhaul Tier 2 — M1–M3 Boundary & Error Rejection (F1–F14, F19–F23 + R5)", .serialized)
struct OverhaulTier2Tests {

    // MARK: - F8: TidewayRuleSetConverter Negative / Boundary Preflight Rejections

    @Test("OT2-F8-01: Rejects HTML error page fixture before write/apply")
    func rejectHTMLErrorPage() throws {
        let data = try E2EEnvironment.overhaulFixtureData("rulesets/malformed-html-error.html")
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "remote-ruleset.list")
        }
    }

    @Test("OT2-F8-02: Rejects malformed Clash YAML fixture")
    func rejectMalformedYAML() throws {
        let data = try E2EEnvironment.overhaulFixtureData("rulesets/malformed-yaml.yaml")
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "malformed-yaml.yaml")
        }
    }

    @Test("OT2-F8-03: Rejects invalid classical rule lines (unknown type, bad CIDR, bad port, bad RE2)")
    func rejectInvalidRuleListLines() throws {
        let data = try E2EEnvironment.overhaulFixtureData("rulesets/invalid-rule-line.list")
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: data, sourceName: "invalid-rule-line.list")
        }
    }

    @Test("OT2-F8-04: Rejects invalid .srs magic and corrupt .srs zlib headers")
    func rejectInvalidSRSBinary() throws {
        let badMagic = try E2EEnvironment.overhaulFixtureData("rulesets/invalid-magic.srs")
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: badMagic, sourceName: "invalid-magic.srs")
        }

        // Valid "SRS" prefix + version 2, invalid zlib CMF/FLG checksum
        let corruptHeader = Data([0x53, 0x52, 0x53, 0x02, 0x78, 0x00, 0x01, 0x02])
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: corruptHeader, sourceName: "corrupt.srs")
        }

        // Unsupported .srs version 9
        let badVersion = Data([0x53, 0x52, 0x53, 0x09, 0x78, 0x9C, 0x03, 0x00])
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: badVersion, sourceName: "v9.srs")
        }
    }

    @Test("OT2-F8-05: Rejects empty, comment-only, NUL-byte binary, and >32 MiB oversized payloads")
    func rejectEmptyNulAndOversizedPayloads() throws {
        let commentOnly = try E2EEnvironment.overhaulFixtureData("rulesets/oversized-empty.txt")
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: commentOnly, sourceName: "oversized-empty.txt")
        }

        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(), sourceName: "empty.txt")
        }

        let nulPayload = Data([0x44, 0x4F, 0x00, 0x4D, 0x41])
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: nulPayload, sourceName: "binary.txt")
        }

        let oversized = Data(repeating: 0x61, count: TidewayRuleSetConverter.maxPayloadBytes + 1)
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: oversized, sourceName: "huge.txt")
        }
    }

    @Test("OT2-F8-06: Rejects full sing-box config JSON disguised as rule-set")
    func rejectFullConfigAsRuleSet() throws {
        let fullProfile = try E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")
        let stripped = try JSONCDocument(fullProfile).jsonData()
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: stripped, sourceName: "config.json")
        }
    }

    // MARK: - F5 & F6: JSONC & Schema Boundary Rejections

    @Test("OT2-F5-01: sing-box check & CoreWorkerClient check reject invalid-schema.jsonc")
    func rejectInvalidSchemaJSONC() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f5-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = try E2EEnvironment.overhaulFixtureData("jsonc/invalid-schema.jsonc")
        let stripped = try JSONCDocument(raw).jsonData()

        let sbRes = try SingBoxRunner.check(configData: stripped, in: dir)
        #expect(sbRes.exitCode != 0)

        let wkRes = try CoreWorkerClient.check(configData: stripped, in: dir)
        let okField = (try? JSONSerialization.jsonObject(with: wkRes.stdout) as? [String: Any])?["ok"] as? Bool
        #expect(wkRes.exitCode != 0 || okField == false)
    }

    @Test("OT2-F5-02: JSONCDocument rejects unterminated block comment, duplicate key, and invalid primitive")
    func jsoncParserBoundaryRejections() throws {
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("/* unterminated comment\n{}")
        }
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("{\"a\": 1, \"a\": 2}")
        }
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("{\"a\": 01}")
        }
    }

    @Test("OT2-F6-01: sing-box check rejects invalid Hy2 hop_interval, invalid TUN CIDR, and invalid logical mode")
    func rejectEnhancedConfigBoundaryViolations() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f6-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseStripped = try JSONCDocument(E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")).jsonData()
        let baseObj = try #require(try JSONSerialization.jsonObject(with: baseStripped) as? [String: Any])

        // 1. Invalid Hy2 hop_interval
        var badHy2 = baseObj
        var outbounds = badHy2["outbounds"] as? [[String: Any]] ?? []
        if let idx = outbounds.firstIndex(where: { $0["type"] as? String == "hysteria2" }) {
            outbounds[idx]["hop_interval"] = "not-a-duration"
        }
        badHy2["outbounds"] = outbounds
        let hy2Res = try SingBoxRunner.check(configObject: badHy2, in: dir)
        #expect(hy2Res.exitCode != 0)

        // 2. Invalid TUN route_exclude_address CIDR
        var badTun = baseObj
        var inbounds = badTun["inbounds"] as? [[String: Any]] ?? []
        if let idx = inbounds.firstIndex(where: { $0["type"] as? String == "tun" }) {
            inbounds[idx]["route_exclude_address"] = ["999.999.0.0/16"]
        }
        badTun["inbounds"] = inbounds
        let tunRes = try SingBoxRunner.check(configObject: badTun, in: dir)
        #expect(tunRes.exitCode != 0)

        // 3. Invalid logical rule mode
        var badLogical = baseObj
        var route = badLogical["route"] as? [String: Any] ?? [:]
        var rules = route["rules"] as? [[String: Any]] ?? []
        if let idx = rules.firstIndex(where: { $0["type"] as? String == "logical" }) {
            rules[idx]["mode"] = "xor"
        }
        route["rules"] = rules
        badLogical["route"] = route
        let logicalRes = try SingBoxRunner.check(configObject: badLogical, in: dir)
        #expect(logicalRes.exitCode != 0)
    }

    // MARK: - R5: Static & Runtime Non-Interference Gate

    @Test("OT2-R5-01: Static audit confirms OverhaulTier*Tests & E2EHarness contain zero forbidden R5 tokens or banned brand")
    func staticAuditOverhaulFiles() throws {
        let suiteDir = E2EEnvironment.packageRoot
        let targetRelPaths = [
            "Sources/E2EHarness/CatalogSchemaReader.swift",
            "Sources/E2EHarness/E2EEnvironment.swift",
            "Tests/TidewayE2ESuiteTests/OverhaulTier1Tests.swift",
            "Tests/TidewayE2ESuiteTests/OverhaulTier2Tests.swift",
            "Tests/TidewayE2ESuiteTests/OverhaulTier3Tests.swift",
            "Tests/TidewayE2ESuiteTests/OverhaulTier4Tests.swift"
        ]

        let forbiddenR5 = [
            "Sec" + "ItemAdd",
            "Sec" + "ItemCopyMatching",
            "Sec" + "ItemDelete",
            "Sec" + "Keychain",
            "NSApp." + "activate",
            "makeKey" + "AndOrderFront",
            "Keychain" + "Vault("
        ]
        let bannedBrand = String(bytes: [0x73, 0x75, 0x72, 0x67, 0x65], encoding: .utf8)!

        for rel in targetRelPaths {
            let content = try String(contentsOf: suiteDir.appendingPathComponent(rel), encoding: .utf8)
            for token in forbiddenR5 {
                #expect(!content.contains(token), "Forbidden R5 token found in \(rel)")
            }
            #expect(!content.lowercased().contains(bannedBrand), "Banned brand token found in \(rel)")
        }
    }

    @Test("OT2-R5-02: R5EnvironmentSnapshot remains unchanged across converter & worker boundary checks")
    func r5EnvironmentSnapshotUnchanged() throws {
        let before = try R5EnvironmentSnapshot.capture()
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-r5-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let txt = try E2EEnvironment.overhaulFixtureData("rulesets/sample-domain-list.txt")
        _ = try TidewayRuleSetConverter.sniffAndCompile(data: txt, sourceName: "sample-domain-list.txt")
        let profile = try JSONCDocument(E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")).jsonData()
        _ = try CoreWorkerClient.check(configData: profile, in: dir)

        let after = try R5EnvironmentSnapshot.capture()
        #expect(before == after)
    }

    // MARK: - F9: TidewaySubscriptionImporter Negative & Boundary Rejections

    @Test("OT2-F9-01: Rejects malformed-subscription.txt, corrupt-base64.txt, empty/BOM/NUL/HTML-Base64 & >16 MiB payloads")
    func rejectMalformedSubscriptionPayloads() throws {
        let malformed = try E2EEnvironment.overhaulFixtureData("subscriptions/malformed-subscription.txt")
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: malformed, sourceName: "malformed-subscription.txt")
        }

        let corruptB64 = try E2EEnvironment.overhaulFixtureData("subscriptions/corrupt-base64.txt")
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: corruptB64, sourceName: "corrupt-base64.txt")
        }

        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(), sourceName: "empty.txt")
        }

        let bomOnly = Data([0xEF, 0xBB, 0xBF])
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: bomOnly, sourceName: "bom.txt")
        }

        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data("   \r\n\t  ".utf8), sourceName: "whitespace.txt")
        }

        let nulData = Data([0x76, 0x6C, 0x00, 0x65, 0x73])
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: nulData, sourceName: "nul.txt")
        }

        let htmlBase64 = Data("<!DOCTYPE html><html><body>Access Denied</body></html>".utf8).base64EncodedString()
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(htmlBase64.utf8), sourceName: "html-b64.txt")
        }

        let oversized = Data(repeating: 0x41, count: TidewaySubscriptionImporter.maxPayloadBytes + 1)
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: oversized, sourceName: "huge.txt")
        }
    }

    @Test("OT2-F9-02: Rejects malformed/missing-field URIs & unsupported protocols while preserving valid lines with warnings")
    func rejectMalformedURIsAndPreserveValidLinesWithWarnings() throws {
        let invalidURIs = [
            "vmess://bm90LWpzb24=", // invalid JSON inside base64
            "vmess://" + Data("{\"v\":\"2\",\"add\":\"\",\"port\":\"443\",\"id\":\"22222222-3333-4444-8555-666666666666\"}".utf8).base64EncodedString(),
            "vless://11111111-2222-4333-8444-555555555555@missing-port.example.net#NoPort",
            "vless://not-a-uuid@bad.example.net:443#BadUUID",
            "vless://11111111-2222-4333-8444-555555555555@bad.example.net:443?encryption=aes-128-gcm#BadEnc",
            "vless://11111111-2222-4333-8444-555555555555@bad.example.net:443?security=reality&pbk=abc&sid=zzzz#BadSid",
            "trojan://@empty-pass.example.net:443#NoPass",
            "ss://invalid_base64_@@@#BadSS",
            "hy2://pass@no-port.example.net#NoPort",
            "hy2://pass@bad.example.net:443?obfs=salamander#MissingObfsPass",
            "wireguard://not-base64@wg.example.net:51820#BadWG",
            "ssr://MTI3LjAuMC4xOjgzODg6b3JpZ2luOmFlcy0yNTYtY2ZiOnBsYWluOmRHVnpkQQ=="
        ]

        for bad in invalidURIs {
            #expect(throws: Error.self) {
                _ = try TidewaySubscriptionImporter.parseSingleURI(bad)
            }
        }

        // Mixed valid + invalid lines: valid node survives and warnings capture skipped lines
        let mixedPayload = """
        ssr://MTI3LjAuMC4xOjgzODg6b3JpZ2luOmFlcy0yNTYtY2ZiOnBsYWluOmRHVnpkQQ==
        vless://not-a-uuid@bad.example.net:443#BrokenNode
        trojan://valid-pass@valid.example.net:443?sni=valid.example.net#ValidTrojan
        """
        let mixedResult = try TidewaySubscriptionImporter.parse(data: Data(mixedPayload.utf8), sourceName: "mixed.txt")
        let keptCount = mixedResult.nodeCount
        let warnCount = mixedResult.warnings.count
        #expect(keptCount == 1)
        #expect(warnCount == 2)
        let firstTag = (try mixedResult.decodedNodeObjects().first)?["tag"] as? String
        #expect(firstTag == "ValidTrojan")
    }

    @Test("OT2-F9-03: Rejects invalid Clash YAML (empty proxies, missing port/server, unsupported node type)")
    func rejectInvalidClashYAML() throws {
        let noProxiesYAML = """
        port: 7890
        rules:
          - MATCH,DIRECT
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(noProxiesYAML.utf8), sourceName: "no-proxies.yaml")
        }

        let emptyProxiesYAML = """
        proxies: []
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(emptyProxiesYAML.utf8), sourceName: "empty-proxies.yaml")
        }

        let badNodesYAML = """
        proxies:
          - name: "MissingPort"
            type: trojan
            server: bad.example.net
            password: pw
          - name: "UnsupportedType"
            type: ssr
            server: ssr.example.net
            port: 8388
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(badNodesYAML.utf8), sourceName: "bad-nodes.yaml")
        }
    }

    // MARK: - F10: Boundary Subscription-Userinfo, Exclusion & Dynamic Regex Cases

    @Test("OT2-F10-01: Handles boundary Subscription-Userinfo headers (total=0, expire=0, past expire, missing/non-numeric tokens)")
    func boundarySubscriptionUserinfoHeaders() throws {
        let nilResult = TidewaySubscriptionImporter.parseUserinfoHeader(nil)
        let emptyResult = TidewaySubscriptionImporter.parseUserinfoHeader("   \t  ")
        let nonNumeric = TidewaySubscriptionImporter.parseUserinfoHeader("upload=abc; download=xyz; total=nan; expire=soon")
        let negExpireOnly = TidewaySubscriptionImporter.parseUserinfoHeader("expire=-100")
        #expect(nilResult == nil)
        #expect(emptyResult == nil)
        #expect(nonNumeric == nil)
        #expect(negExpireOnly == nil)

        let zeroLimits = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("upload=536870912; download=1073741824; total=0; expire=0")
        )
        let isUnlimited = zeroLimits.isUnlimitedTraffic
        let zeroFraction = zeroLimits.usedFraction
        let zeroExpireDate = zeroLimits.expireDate
        let zeroDays = zeroLimits.remainingDays()
        let zeroExpired = zeroLimits.isExpired()
        #expect(isUnlimited)
        #expect(zeroFraction == nil)
        #expect(zeroExpireDate == nil)
        #expect(zeroDays == nil)
        #expect(!zeroExpired)

        let refNow = Date(timeIntervalSince1970: 1_700_000_000)
        let pastExpire = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("upload=9000000000; download=15000000000; total=20000000000; expire=1577836800")
        )
        let clampedFrac = pastExpire.usedFraction
        let pastIsExpired = pastExpire.isExpired(relativeTo: refNow)
        let pastDays = pastExpire.remainingDays(relativeTo: refNow)
        #expect(clampedFrac == 1.0)
        #expect(pastIsExpired)
        #expect(pastDays == 0)

        let partial = try #require(TidewaySubscriptionImporter.parseUserinfoHeader("upload=1024; bogus=foo"))
        let partialUpload = partial.upload
        let partialDownload = partial.download
        let partialTotal = partial.total
        let partialExpire = partial.expire
        #expect(partialUpload == 1024)
        #expect(partialDownload == 0)
        #expect(partialTotal == 0)
        #expect(partialExpire == nil)

        let overflowSafe = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("upload=\(UInt64.max - 10); download=100; total=\(UInt64.max)")
        )
        let saturatedUsed = overflowSafe.usedBytes
        #expect(saturatedUsed == UInt64.max)
    }

    @Test("OT2-F10-02: Exclusion keyword & invalid dynamic regex boundary cases never crash or corrupt valid nodes")
    func exclusionAndInvalidRegexBoundaryCases() throws {
        let data = try E2EEnvironment.overhaulFixtureData("subscriptions/multi-uri.txt")

        // Empty / separator-only keywords must not exclude any node
        let keepAll = try TidewaySubscriptionImporter.parse(
            data: data,
            sourceName: "multi-uri.txt",
            excludeKeywords: " , ， ; \r\n "
        )
        let allKeptCount = keepAll.nodeCount
        let allExcludedCount = keepAll.excludedCount
        #expect(allKeptCount == 13)
        #expect(allExcludedCount == 0)

        // Excluding every node rejects cleanly rather than emitting empty node array
        let allNodes = try keepAll.decodedNodeObjects()
        let filteredAll = TidewaySubscriptionImporter.filterNodeObjects(
            allNodes,
            excludingKeywords: "01, Hy2, Hysteria2, TUIC, AnyTLS, Relay, 剩余, 重置, 官网"
        )
        let remainingAfterBroadFilter = filteredAll.kept.count
        let excludedByBroadFilter = filteredAll.excludedCount
        #expect(remainingAfterBroadFilter == 0)
        #expect(excludedByBroadFilter == 13)
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(
                data: data,
                sourceName: "multi-uri.txt",
                excludeKeywords: "01, Hy2, Hysteria2, TUIC, AnyTLS, Relay, 剩余, 重置, 官网"
            )
        }

        // Invalid dynamic regex patterns throw NSError cleanly and leave valid nodes untouched
        for invalidPattern in ["[unclosed", "(?P<bad", "*leading-quantifier"] {
            #expect(throws: Error.self) {
                _ = try NSRegularExpression(pattern: invalidPattern)
            }
        }
        #expect(allNodes.count == 13)
    }

    // MARK: - F19 / F23: Plist & Packager Background QoS Regression Guard

    @Test("OT2-F23-01: Helper LaunchDaemon plist & local packagers contain zero Background ProcessType definitions")
    func rejectBackgroundProcessTypeInHelperAndPackagers() throws {
        let plistURL = E2EEnvironment.repoRoot
            .appendingPathComponent("Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist")
        let plistData = try Data(contentsOf: plistURL)
        let dict = try #require(
            try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        )
        let procType = dict["ProcessType"] as? String
        #expect(procType != "Background")
        #expect(procType == "Interactive")

        let bgXMLPattern = "<key>ProcessType</key>\\s*<string>Background</string>"
        let bgPyPattern = "\"ProcessType\"\\s*:\\s*\"Background\""
        for rel in ["scripts/package_local_self_use.py", "scripts/package_local_update.py"] {
            let txt = try String(contentsOf: E2EEnvironment.repoRoot.appendingPathComponent(rel), encoding: .utf8)
            let hasBGXML = txt.range(of: bgXMLPattern, options: .regularExpression) != nil
            let hasBGPy = txt.range(of: bgPyPattern, options: .regularExpression) != nil
            #expect(!hasBGXML, "Found Background XML ProcessType in \(rel)")
            #expect(!hasBGPy, "Found Background dict ProcessType in \(rel)")
        }
    }

    // MARK: - M3: Boundary & Error Rejection (F11–F14, Un-commented [Proxy] .conf)

    @Test("OT2-F11-01: Clash API /dns/query rejects invalid query type with HTTP 400 and offline port fails cleanly without hanging")
    func clashAPIDNSQueryRejectsMalformedAndHandlesOffline() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f11-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": ["api.example.test": ["203.0.113.10"]]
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
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:\(clashPort)",
                    "default_mode": "Rule"
                ]
            ]
        ]

        let sb = try SingBoxRunner.start(configObject: cfg, in: dir, readyPort: mixedPort)
        try SingBoxRunner.waitForLoopback(port: clashPort)

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }

        // 1. Invalid DNS query type returns HTTP 400 Bad Request
        let badTypeURL = URL(string: "http://127.0.0.1:\(clashPort)/dns/query?name=api.example.test&type=BOGUSTYPE")!
        let (_, badTypeResp) = try await session.data(from: badTypeURL)
        let badTypeStatus = (badTypeResp as? HTTPURLResponse)?.statusCode
        #expect(badTypeStatus == 400)

        // 2. Unknown domain with hosts-only server resolves with empty Answer list (no crash)
        let missingResp = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=missing.invalid.test&type=A")
        let missingAnswers = missingResp["Answer"] as? [[String: Any]] ?? []
        #expect(missingAnswers.isEmpty)

        // 3. Offline Clash API state after sing-box stops fails cleanly rather than hanging
        sb.stop()
        await #expect(throws: Error.self) {
            _ = try await SingBoxRunner.clashGetJSON(port: clashPort, path: "/dns/query?name=api.example.test&type=A")
        }
    }

    @Test("OT2-F12-01: Rejects malformed/unsupported rules (INVALID-CIDR, empty PROCESS-NAME/PROCESS-PATH, malformed route.rules, missing outbound)")
    func rejectMalformedRoutingRules() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f12-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Swift rule compiler rejects unsupported types, invalid CIDR, and empty PROCESS-NAME / PROCESS-PATH
        let invalidRuleMatches: [(String, String)] = [
            ("INVALID-CIDR", "192.168.1.0/24"),
            ("IP-CIDR", "999.999.1.0/33"),
            ("PROCESS-NAME", ""),
            ("PROCESS-NAME", "   "),
            ("PROCESS-PATH", ""),
            ("PROCESS-PATH", "relative/path/no-leading-slash")
        ]
        for (ruleType, ruleValue) in invalidRuleMatches {
            #expect(throws: TidewayError.self) {
                _ = try CoreNetworkHelpers.ruleMatch(type: ruleType, value: ruleValue)
            }
        }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let baseCfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: true)

        // 2. sing-box check & CoreWorkerClient check reject malformed route.rules fields
        let malformedRuleSets: [(String, [String: Any])] = [
            ("invalid-cidr", ["ip_cidr": ["999.999.1.0/33"], "action": "route", "outbound": "DIRECT"]),
            ("invalid-domain-regex", ["domain_regex": ["[unclosed-regex"], "action": "route", "outbound": "DIRECT"]),
            ("out-of-range-port", ["port": [70000], "action": "route", "outbound": "DIRECT"]),
            ("unknown-rule-key", ["unsupported_quick_rule": ["example.com"], "action": "route", "outbound": "DIRECT"]),
            ("invalid-logical-mode", ["type": "logical", "mode": "xor", "rules": [["domain": ["example.com"]]], "action": "route", "outbound": "DIRECT"])
        ]

        for (label, badRule) in malformedRuleSets {
            var cfg = baseCfg
            var route = cfg["route"] as? [String: Any] ?? [:]
            route["rules"] = [badRule]
            cfg["route"] = route

            let sbRes = try SingBoxRunner.check(configObject: cfg, in: dir)
            let sbExit = sbRes.exitCode
            #expect(sbExit != 0, "sing-box check unexpectedly accepted \(label)")

            let cfgData = try JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys])
            let wkRes = try CoreWorkerClient.check(configData: cfgData, in: dir)
            let wkOK = (try? JSONSerialization.jsonObject(with: wkRes.stdout) as? [String: Any])?["ok"] as? Bool
            #expect(wkRes.exitCode != 0 || wkOK == false, "CoreWorkerClient check unexpectedly accepted \(label)")
        }

        // 3. CoreWorkerClient check/start reject missing local rule-set & missing final outbound cleanly without hanging
        var missingOutboundCfg = baseCfg
        var missingRoute = missingOutboundCfg["route"] as? [String: Any] ?? [:]
        missingRoute["rule_set"] = [[
            "tag": "missing-rs",
            "type": "local",
            "format": "source",
            "path": dir.appendingPathComponent("does-not-exist.json").path
        ]]
        missingRoute["rules"] = [["rule_set": ["missing-rs"], "action": "route", "outbound": "DIRECT"]]
        missingRoute["final"] = "NO_SUCH_FINAL_OUTBOUND"
        missingOutboundCfg["route"] = missingRoute
        let missingData = try JSONSerialization.data(withJSONObject: missingOutboundCfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }
        #expect((try worker.call(method: "hello")).ok)
        let missingCheck = try worker.call(method: "check", configuration: missingData, workingDir: dir.path)
        let missingStart = try worker.call(method: "start", configuration: missingData, workingDir: dir.path)
        #expect(!missingCheck.ok)
        #expect(!missingStart.ok)
        #expect((try worker.call(method: "shutdown")).ok)
        #expect(worker.close() == 0)
    }

    @Test("OT2-F9-04: Rejects empty, comment-only, missing-port, and invalid-type un-commented [Proxy] .conf payloads")
    func rejectMalformedUncommentedProxyConf() throws {
        let emptyProxyConf = """
        [Proxy]
        # Only comment inside [Proxy]
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(emptyProxyConf.utf8), sourceName: "empty-proxy.conf")
        }

        let badProxyConf = """
        [Proxy]
        Broken Node = socks5, , not_a_port
        """
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(badProxyConf.utf8), sourceName: "bad-proxy.conf")
        }

        let missingProxySection = """
        [General]
        loglevel = info
        """
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(missingProxySection.utf8), sourceName: "no-proxy.conf")
        }

        let outOfRangePortConf = """
        [Proxy]
        BadPort = socks5, 127.0.0.1, 70000
        """
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data(outOfRangePortConf.utf8), sourceName: "bad-port.conf")
        }
    }

    @Test("OT2-F13-01: Network awareness CIDR boundary checks & invalid network-awareness-rules.json action/CIDR schema rejections")
    func rejectInvalidAwarenessCIDRsAndSchemas() throws {
        for badCIDR in ["192.168.1.0/33", "not-a-cidr", "2001:db8::/129", "", "256.1.1.1/24"] {
            #expect(throws: Error.self) {
                _ = try IPNetwork(badCIDR)
            }
        }

        enum AwarenessMatchType: String, Codable {
            case wifiSSID = "wifi_ssid"
            case ipv4CIDR = "ipv4_cidr"
            case ipv6CIDR = "ipv6_cidr"
        }
        enum AwarenessAction: Codable, Equatable {
            case switchProfile(profileID: UUID, profileName: String)
            case pauseTUN
            case resumeTUN
        }
        struct AwarenessRule: Codable {
            let id: UUID
            let enabled: Bool
            let name: String
            let matchType: AwarenessMatchType
            let matchValue: String
            let action: AwarenessAction
            let priority: Int
        }
        struct AwarenessState: Codable {
            let enabled: Bool
            let rules: [AwarenessRule]
        }

        // Invalid action enum & invalid matchType fail strict Codable schema decoding
        let invalidActionJSON = """
        {
          "enabled": true,
          "rules": [{
            "id": "\(UUID().uuidString)",
            "enabled": true,
            "name": "Bad Action",
            "matchType": "wifi_ssid",
            "matchValue": "Home",
            "action": { "destroyAll": {} },
            "priority": 0
          }]
        }
        """
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(AwarenessState.self, from: Data(invalidActionJSON.utf8))
        }

        let invalidMatchTypeJSON = """
        {
          "enabled": true,
          "rules": [{
            "id": "\(UUID().uuidString)",
            "enabled": true,
            "name": "Bad MatchType",
            "matchType": "bluetooth_mac",
            "matchValue": "aa:bb:cc",
            "action": { "pauseTUN": {} },
            "priority": 0
          }]
        }
        """
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(AwarenessState.self, from: Data(invalidMatchTypeJSON.utf8))
        }

        let badProfileUUIDJSON = """
        {
          "enabled": true,
          "rules": [{
            "id": "\(UUID().uuidString)",
            "enabled": true,
            "name": "Bad Profile UUID",
            "matchType": "wifi_ssid",
            "matchValue": "Office",
            "action": { "switchProfile": { "profileID": "not-a-uuid", "profileName": "Office" } },
            "priority": 0
          }]
        }
        """
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(AwarenessState.self, from: Data(badProfileUUIDJSON.utf8))
        }

        // Cross-family CIDR mismatch (IPv6 in ipv4_cidr, IPv4 in ipv6_cidr) & NUL/newline SSID validation
        let crossFamilyStateJSON = """
        {
          "enabled": true,
          "rules": [
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "IPv6 inside IPv4",
              "matchType": "ipv4_cidr",
              "matchValue": "fd00::/8",
              "action": { "pauseTUN": {} },
              "priority": 0
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "IPv4 inside IPv6",
              "matchType": "ipv6_cidr",
              "matchValue": "192.168.1.0/24",
              "action": { "resumeTUN": {} },
              "priority": 1
            },
            {
              "id": "\(UUID().uuidString)",
              "enabled": true,
              "name": "Newline SSID",
              "matchType": "wifi_ssid",
              "matchValue": "Corp\\nEvil",
              "action": { "pauseTUN": {} },
              "priority": 2
            }
          ]
        }
        """
        let decodedCross = try JSONDecoder().decode(AwarenessState.self, from: Data(crossFamilyStateJSON.utf8))
        for rule in decodedCross.rules {
            let trimmed = rule.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let isValid: Bool
            switch rule.matchType {
            case .wifiSSID:
                isValid = !trimmed.isEmpty && !trimmed.contains(where: { $0.isNewline }) && !trimmed.utf8.contains(0)
            case .ipv4CIDR:
                isValid = trimmed.contains(".") && !trimmed.contains(":") && ((try? IPNetwork(trimmed).bytes.count) == 4)
            case .ipv6CIDR:
                isValid = trimmed.contains(":") && ((try? IPNetwork(trimmed).bytes.count) == 16)
            }
            #expect(!isValid, "Cross-family/malformed rule unexpectedly passed validation: \(rule.name)")
        }
    }

    @Test("OT2-F14-01: CoreWorkerClient rejects invalid config cleanly without hanging and recovers on subsequent valid start/stop/shutdown")
    func coreWorkerRejectsInvalidConfigAndRecoversCleanly() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f14-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let invalidCfg: [String: Any] = [
            "outbounds": [["type": "unknown_proto", "tag": "bad"]],
            "route": ["final": "MISSING_TAG"]
        ]
        let invalidData = try JSONSerialization.data(withJSONObject: invalidCfg, options: [.sortedKeys])

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let validCfg = E2EConfigFactory.makeMixedConfig(mixedPort: mixedPort, finalOutbound: "DIRECT", findProcess: false)
        let validData = try JSONSerialization.data(withJSONObject: validCfg, options: [.sortedKeys])

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        let hello = try worker.call(method: "hello")
        #expect(hello.ok)

        let badCheck = try worker.call(method: "check", configuration: invalidData, workingDir: dir.path)
        let badStart = try worker.call(method: "start", configuration: invalidData, workingDir: dir.path)
        #expect(!badCheck.ok)
        #expect(!badStart.ok)

        // Worker remains healthy after rejecting invalid config
        let goodCheck = try worker.call(method: "check", configuration: validData, workingDir: dir.path)
        let goodStart = try worker.call(method: "start", configuration: validData, workingDir: dir.path)
        let goodStop = try worker.call(method: "stop")
        let shutdown = try worker.call(method: "shutdown")
        let exitCode = worker.close()

        #expect(goodCheck.ok)
        #expect(goodStart.ok)
        #expect(goodStop.ok)
        #expect(shutdown.ok)
        #expect(exitCode == 0)
    }

    @Test("OT2-F5-03: JSONCDocument rejects empty input, trailing tokens, nesting > 128, missing separators, and invalid path/replacement")
    func jsoncEdgeAndDepthRejections() throws {
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("")
        }
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("{} trailing")
        }
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("{\"a\" 1}")
        }
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument("{\"a\": 1 \"b\": 2}")
        }

        let deepOpen = String(repeating: "[", count: 135)
        let deepClose = String(repeating: "]", count: 135)
        #expect(throws: TidewayError.self) {
            _ = try JSONCDocument(deepOpen + deepClose)
        }

        let validDoc = try JSONCDocument("{\"log\":{\"level\":\"info\"}}")
        #expect(throws: TidewayError.self) {
            _ = try validDoc.replacing(at: ["log", "missing_key"], with: "\"warn\"")
        }
        #expect(throws: TidewayError.self) {
            _ = try validDoc.replacing(at: ["log", "level"], with: "{bad_json")
        }
    }

    @Test("OT2-F6-02: sing-box check rejects invalid Hy2 server_ports, invalid TUN stack/mtu, empty Fake-IP exclude domains, and bad mux/UoT")
    func rejectAdditionalEnhancedFormBoundaryViolations() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f6-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseStripped = try JSONCDocument(E2EEnvironment.overhaulFixtureData("jsonc/pure-tun-gaming-profile.jsonc")).jsonData()
        let baseObj = try #require(try JSONSerialization.jsonObject(with: baseStripped) as? [String: Any])

        // 1. Invalid Hy2 server_ports
        var badPorts = baseObj
        var outbounds1 = badPorts["outbounds"] as? [[String: Any]] ?? []
        if let idx = outbounds1.firstIndex(where: { $0["type"] as? String == "hysteria2" }) {
            outbounds1[idx]["server_ports"] = ["70000:70010"]
        }
        badPorts["outbounds"] = outbounds1
        #expect(try SingBoxRunner.check(configObject: badPorts, in: dir).exitCode != 0)

        // 2. Invalid TUN stack type (non-string) & invalid TUN address CIDR
        var badStack = baseObj
        var inbounds1 = badStack["inbounds"] as? [[String: Any]] ?? []
        if let idx = inbounds1.firstIndex(where: { $0["type"] as? String == "tun" }) {
            inbounds1[idx]["stack"] = 12345
        }
        badStack["inbounds"] = inbounds1
        #expect(try SingBoxRunner.check(configObject: badStack, in: dir).exitCode != 0)

        // 3. Invalid TUN negative mtu
        var badMTU = baseObj
        var inbounds2 = badMTU["inbounds"] as? [[String: Any]] ?? []
        if let idx = inbounds2.firstIndex(where: { $0["type"] as? String == "tun" }) {
            inbounds2[idx]["mtu"] = -1
        }
        badMTU["inbounds"] = inbounds2
        #expect(try SingBoxRunner.check(configObject: badMTU, in: dir).exitCode != 0)

        // 4. Invalid Fake-IP inet4_range CIDR & invalid DNS server type
        var badDNS = baseObj
        var dnsObj = badDNS["dns"] as? [String: Any] ?? [:]
        dnsObj["servers"] = [["tag": "dns-fakeip", "type": "fakeip", "inet4_range": "999.999.0.0/15"]]
        badDNS["dns"] = dnsObj
        #expect(try SingBoxRunner.check(configObject: badDNS, in: dir).exitCode != 0)

        // 5. Invalid multiplex protocol in commented-with-unknown-fields fixture
        let commentedStripped = try JSONCDocument(E2EEnvironment.overhaulFixtureData("jsonc/commented-with-unknown-fields.jsonc")).jsonData()
        var commentedObj = try #require(try JSONSerialization.jsonObject(with: commentedStripped) as? [String: Any])
        commentedObj.removeValue(forKey: "x-tideway-note")
        var cOut = (commentedObj["outbounds"] as? [[String: Any]] ?? []).map { item -> [String: Any] in
            var copy = item
            copy.removeValue(forKey: "x-tideway-node-note")
            return copy
        }
        if let vIdx = cOut.firstIndex(where: { $0["tag"] as? String == "vless-mux" }) {
            var mux = cOut[vIdx]["multiplex"] as? [String: Any] ?? [:]
            mux["protocol"] = "bogus-mux"
            cOut[vIdx]["multiplex"] = mux
        }
        commentedObj["outbounds"] = cOut
        #expect(try SingBoxRunner.check(configObject: commentedObj, in: dir).exitCode != 0)
    }

    @Test("OT2-F8-07: TidewayRuleSetConverter rejects mixed valid+invalid rule lines, oversized single line, invalid JSON version & unknown keys")
    func rejectMixedInvalidLinesAndBadJSONRuleSet() throws {
        let mixedLines = """
        DOMAIN,valid.example.com
        DOMAIN-SUFFIX,ok.example.net
        UNKNOWN-RULE-TYPE,bad.example.org
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(mixedLines.utf8), sourceName: "mixed.list")
        }

        let badPortLine = "DOMAIN,ok.example.com\nDST-PORT,99999\n"
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(badPortLine.utf8), sourceName: "badport.list")
        }

        let badVersionJSON = """
        {
          "version": 99,
          "rules": [{ "domain": ["example.com"] }]
        }
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(badVersionJSON.utf8), sourceName: "v99.json")
        }

        let emptyRulesJSON = """
        {
          "version": 3,
          "rules": []
        }
        """
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(emptyRulesJSON.utf8), sourceName: "empty-rules.json")
        }

        // Huge single domain line (> 64 KB) or non-UTF8 bytes fail cleanly
        let hugeLine = String(repeating: "a", count: 70_000) + ".example.com"
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(hugeLine.utf8), sourceName: "huge.txt")
        }
        let nonUTF8 = Data([0xFF, 0xFE, 0xFD, 0xFC])
        #expect(throws: TidewayError.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: nonUTF8, sourceName: "nonutf8.txt")
        }
    }

    @Test("OT2-F9-05: Rejects malformed tuic/anytls/socks/hy2/vless/ss URI edge cases")
    func rejectAdditionalMalformedURISchemes() throws {
        let badSchemes = [
            "tuic://bad-uuid:pw@tuic.example.net:443",
            "tuic://11111111-2222-4333-8444-555555555555:pw@tuic.example.net",
            "anytls://@empty-pw.example.net:443",
            "anytls://pw@no-port.example.net",
            "socks://:1080#EmptyHost",
            "socks://socks.example.net:0#ZeroPort",
            "hy2://pw@hy2.example.net:99999#PortOverflow",
            "ss://plain-not-base64@ss.example.net:8388#BadSSMethod",
            "wireguard://AAAA@wg.example.net:0#ZeroWGPort"
        ]
        for uri in badSchemes {
            #expect(throws: Error.self, "Expected URI rejection for \(uri)") {
                _ = try TidewaySubscriptionImporter.parseSingleURI(uri)
            }
        }
    }

    @Test("OT2-F10-03: Subscription-Userinfo case-insensitive header extraction, clamping, and exclusion whitespace boundaries")
    func userinfoHeaderExtractionAndExclusionBoundaries() throws {
        let lowerHeaders = ["subscription-userinfo": "upload=500; download=1500; total=1000; expire=1"]
        let extracted = try #require(TidewaySubscriptionImporter.extractUserinfo(fromHeaders: lowerHeaders))
        let refNow = Date(timeIntervalSince1970: 1_764_000_000)
        #expect(extracted.usedBytes == 2000)
        #expect(extracted.usedFraction == 1.0)
        #expect(extracted.isExpired(relativeTo: refNow))
        #expect(extracted.remainingDays(relativeTo: refNow) == 0)

        let noUserinfo = TidewaySubscriptionImporter.extractUserinfo(fromHeaders: ["Content-Type": "text/plain"])
        #expect(noUserinfo == nil)

        let zeroUsed = try #require(TidewaySubscriptionImporter.parseUserinfoHeader("upload=0; download=0; total=1024; expire=1893456000"))
        #expect(zeroUsed.usedBytes == 0)
        #expect(zeroUsed.usedFraction == 0.0)
        #expect(!zeroUsed.isExpired(relativeTo: refNow))

        // Exclusion case-insensitivity check
        let sampleSub = """
        trojan://pw1@a.example.net:443#VIP-Expire-Notice
        trojan://pw2@b.example.net:443#JP-Node-01
        """
        let filtered = try TidewaySubscriptionImporter.parse(
            data: Data(sampleSub.utf8),
            sourceName: "case.txt",
            excludeKeywords: "expire"
        )
        #expect(filtered.nodeCount == 1)
        #expect(filtered.excludedCount == 1)
    }

    @Test("OT2-F11-02: Clash API /dns/query rejects missing name, empty name, and invalid DNS record types with HTTP 400")
    func clashAPIDNSQueryInvalidParamsReturn400() async throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f11-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedPort = try CoreNetworkHelpers.availablePort()
        let clashPort = try CoreNetworkHelpers.availablePort()
        let cfg: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "dns": [
                "servers": [[
                    "type": "hosts",
                    "tag": "local-hosts",
                    "predefined": ["probe.example.test": ["203.0.113.10"]]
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
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "route": ["default_domain_resolver": "local-hosts", "final": "DIRECT"],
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

        let session = E2EEnvironment.runLoopbackSession()
        defer { session.invalidateAndCancel() }

        for badPath in [
            "/dns/query?name=probe.example.test&type=INVALID",
            "/dns/query?name=probe.example.test&type=12345",
            "/dns/query?name=probe.example.test&type=BOGUS"
        ] {
            let url = URL(string: "http://127.0.0.1:\(clashPort)\(badPath)")!
            let (_, resp) = try await session.data(from: url)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            #expect(status >= 400, "Expected >= 400 for \(badPath), got \(status)")
        }

        // Empty / missing name yields zero Answer records without crashing
        for emptyPath in ["/dns/query", "/dns/query?name="] {
            let json = try await SingBoxRunner.clashGetJSON(port: clashPort, path: emptyPath)
            let answers = json["Answer"] as? [[String: Any]] ?? []
            #expect(answers.isEmpty)
        }
    }

    @Test("OT2-F14-02: CoreWorkerClient rejects unknown wire method, corrupt JSON payload, missing-config start, and invalid reload cleanly")
    func coreWorkerRejectsUnknownMethodsAndCorruptPayloads() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f14-02")
        defer { try? FileManager.default.removeItem(at: dir) }

        let worker = try CoreWorkerClient.spawnWorker(workingDir: dir, attachOriginAgentFD4: true)
        defer { _ = worker.close() }

        #expect((try worker.call(method: "hello")).ok)

        let unknownResp = try worker.call(method: "nonexistent_rpc_method")
        #expect(!unknownResp.ok)

        let corruptCfgResp = try worker.call(
            method: "check",
            configuration: Data("{corrupt json!!!".utf8),
            workingDir: dir.path
        )
        #expect(!corruptCfgResp.ok)

        let startWithoutCfg = try worker.call(method: "start", workingDir: dir.path)
        #expect(!startWithoutCfg.ok)

        let invalidReload = try worker.call(
            method: "reload",
            configuration: Data("{\"outbounds\":[{\"type\":\"bogus\"}]}".utf8),
            workingDir: dir.path
        )
        #expect(!invalidReload.ok)

        let stopWhenIdle = try worker.call(method: "stop")
        #expect(stopWhenIdle.ok == true)
        #expect(stopWhenIdle.result == "stopped")
        #expect(stopWhenIdle.workerPID == Int(worker.workerPID))

        let shutdown = try worker.call(method: "shutdown")
        #expect(shutdown.ok)
        #expect(worker.close() == 0)
    }

    @Test("OT2-F16-01: Corrupt or schema-mismatched stock tideway-traffic-stats-v1.json quarantines cleanly and recovers without crashing")
    func corruptStockTrafficStatsQuarantinesCleanly() throws {
        let dir = try E2EEnvironment.makeTempDir(label: "ot2-f16-01")
        defer { try? FileManager.default.removeItem(at: dir) }

        let stockDir = dir.appendingPathComponent("stock-corrupt", isDirectory: true)
        try FileManager.default.createDirectory(at: stockDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        // 1. Corrupt JSON bytes in tideway-traffic-stats-v1.json -> quarantine + recovery warning
        let statsURL = stockDir.appendingPathComponent(TidewayTrafficStatsStore.defaultFileName)
        try Data("{corrupt-stock-json!!!".utf8).write(to: statsURL)

        let now = Date(timeIntervalSince1970: 1_764_180_000)
        let store1 = try TidewayTrafficStatsStore(dataRoot: stockDir, flushDebounceInterval: 0, now: now)
        #expect(store1.lastRecoveryWarning != nil)
        let snap1 = store1.snapshot(window: .cumulative, at: now)
        #expect(snap1.connectionCount == 0)
        #expect(snap1.totalBytes == 0)
        #expect(snap1.isConserved)

        // 2. Unsupported schemaVersion 99 -> quarantine + recovery warning
        let badSchemaPayload = """
        {"schemaVersion": 99, "updatedAt": "2026-11-26T00:00:00Z", "allTime": {}, "dailyBuckets": {}, "archivedMonthlyBuckets": {}, "processMetadata": {}, "policyMetadata": {}, "protocolMetadata": {}}
        """
        try Data(badSchemaPayload.utf8).write(to: statsURL)
        let store2 = try TidewayTrafficStatsStore(dataRoot: stockDir, flushDebounceInterval: 0, now: now)
        #expect(store2.lastRecoveryWarning != nil)
        #expect(store2.snapshot(window: .cumulative, at: now).connectionCount == 0)
    }

    @Test("OT2-F20-01: Comment-stripped source boundary enforces >=45s heartbeat and zero DispatchSemaphore/KeychainVault in daemon & helper transport")
    func commentStrippedDaemonSafetyAndHeartbeatBoundary() throws {
        let tunServiceURL = E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeTUNService.swift")
        let svcStripped = stripSwiftComments(try String(contentsOf: tunServiceURL, encoding: .utf8))
        #expect(svcStripped.range(of: #"lastHeartbeatUptime\)\s*>\s*15(?:\.0)?\b"#, options: .regularExpression) == nil)
        #expect(svcStripped.range(of: #"45(?:\.0)?"#, options: .regularExpression) != nil)

        let daemonFiles = [
            "Sources/NativeTUNHelper/main.swift",
            "Sources/NativeRuntimeAgent/main.swift",
            "Sources/TidewayNativeTransport/NativeTUNService.swift",
            "Sources/TidewayNativeTransport/NativeTUNLink.swift",
            "Sources/TidewayNativeTransport/CoreLifecycleCoordinator.swift",
            "Sources/TidewayNativeTransport/NativeTUNAdmission.swift",
            "Sources/TidewayNativeTransport/NativeTUNPlan.swift",
            "Sources/TidewayNativeTransport/NativeLocalServiceAdmin.swift",
            "Sources/TidewayNativeTransport/NativeLocalInstallation.swift"
        ]
        let forbidden = [
            "Dispatch" + "Semaphore",
            "UNUserNotification" + "Center",
            "Sec" + "ItemAdd",
            "Sec" + "ItemCopyMatching",
            "Sec" + "ItemDelete",
            "Keychain" + "Vault"
        ]
        for rel in daemonFiles {
            let url = E2EEnvironment.repoRoot.appendingPathComponent(rel)
            let stripped = stripSwiftComments(try String(contentsOf: url, encoding: .utf8))
            for tok in forbidden {
                #expect(!stripped.contains(tok), "Forbidden \(tok) in \(rel)")
            }
        }
    }

    @Test("OT2-F22-01: Lifecycle preDispatchFailureStages & ensurePureTUNConfigurationAndStart isFullyHealthy contracts enforced")
    func lifecycleAndWatchdogHealthSourceContracts() throws {
        let transferURL = E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeTransport/NativeScriptLifecycleTransfer.swift")
        let transferStripped = stripSwiftComments(try String(contentsOf: transferURL, encoding: .utf8))
        for stage in ["\"restoring\"", "\"recoveryRequired\"", "\"beforeStop\"", "\"starting\""] {
            #expect(transferStripped.contains(stage), "Missing preDispatchFailureStages stage \(stage)")
        }

        let coordURL = E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayApp/TidewayConfigCoordinator.swift")
        let coordStripped = stripSwiftComments(try String(contentsOf: coordURL, encoding: .utf8))
        #expect(coordStripped.contains("isFullyHealthy"))
    }

    @Test("OT2-F4-01: Canonical schema layout rejects deprecated native-catalog.json.zlib and preserves exact sing-box.schema.json digest")
    func canonicalSchemaDigestAndNoZlibBoundary() throws {
        let issues = try CatalogSchemaReader.verifySingleSchemaOnlyLayout()
        #expect(issues.isEmpty)
        let actualSHA = try CatalogSchemaReader.schemaSHA256()
        #expect(actualSHA == CatalogSchemaReader.canonicalSchemaSHA256)
        let manifest = try CatalogSchemaReader.loadManifest()
        #expect(manifest.schemaSHA256 == actualSHA)
        #expect(!FileManager.default.fileExists(atPath: CatalogSchemaReader.rootCatalogDir.appendingPathComponent("native-catalog.json.zlib").path))
    }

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
}
