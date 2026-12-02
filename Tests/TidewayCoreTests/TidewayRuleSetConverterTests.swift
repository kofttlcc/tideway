import Foundation
import Testing
@testable import TidewayCore

private enum RuleSetConverterTestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static var singBoxBinary: URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
    }

    static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-ruleset-conv-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func runSingBoxCheck(configBytes: Data, in dir: URL) throws -> (exitCode: Int32, stderr: String) {
        let cfgURL = dir.appendingPathComponent("config.json")
        try configBytes.write(to: cfgURL, options: .atomic)

        let proc = Process()
        proc.executableURL = singBoxBinary
        proc.arguments = ["check", "-c", cfgURL.path]
        proc.currentDirectoryURL = dir
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, stderr)
    }
}

@Suite("M1.2 TidewayRuleSetConverter Tests")
struct TidewayRuleSetConverterTests {
    @Test("Validates .srs binary magic header and rejects malformed SRS payloads")
    func srsMagicValidation() throws {
        // Valid SRS v3 with RFC 1950 zlib header (0x78, 0x9C)
        let validSRS = Data([0x53, 0x52, 0x53, 0x03, 0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01])
        let res = try TidewayRuleSetConverter.sniffAndCompile(data: validSRS, sourceName: "geosite.srs")
        #expect(res.kind == .srsBinary)
        #expect(res.singBoxFormat == "binary")
        #expect(res.outputBytes == validSRS)

        // Truncated SRS
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data([0x53, 0x52, 0x53, 0x03]), sourceName: "bad.srs")
        }

        // Unsupported version
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data([0x53, 0x52, 0x53, 0x09, 0x78, 0x9C]), sourceName: "badv.srs")
        }

        // Invalid zlib header bytes
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data([0x53, 0x52, 0x53, 0x03, 0x00, 0x00]), sourceName: "badz.srs")
        }
    }

    @Test("Validates native sing-box JSON rule-set and rejects full sing-box configs or action rules")
    func nativeJSONRuleSetValidation() throws {
        let validJSON = """
        // JSONC comment allowed
        {
          "version": 3,
          "rules": [
            { "domain_suffix": ["apple.com", "icloud.com"] },
            { "type": "logical", "mode": "and", "rules": [{ "ip_cidr": ["1.1.1.0/24"] }, { "port": [443] }] }
          ]
        }
        """
        let ok = try TidewayRuleSetConverter.sniffAndCompile(data: Data(validJSON.utf8), sourceName: "apple.json")
        #expect(ok.kind == .singBoxJSON)
        #expect(ok.singBoxFormat == "source")
        #expect(ok.ruleCount == 2)

        let fullConfig = """
        {
          "inbounds": [{ "type": "mixed", "tag": "mixed-in" }],
          "outbounds": [{ "type": "direct", "tag": "DIRECT" }]
        }
        """
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(fullConfig.utf8), sourceName: "config.json")
        }

        let ruleWithAction = """
        {
          "version": 3,
          "rules": [{ "domain_suffix": ["example.com"], "action": "route", "outbound": "Proxy" }]
        }
        """
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(ruleWithAction.utf8), sourceName: "bad.json")
        }
    }

    @Test("Rejects HTML error pages, empty payloads, and unsupported Clash full configs")
    func rejectsHTMLAndInvalidPayloads() throws {
        let html = "<!DOCTYPE html><html><head><title>404 Not Found</title></head><body>Not Found</body></html>"
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(html.utf8), sourceName: "ruleset.list")
        }

        let emptyCommentsOnly = "# comment only\n// another comment\n; semicolon\n"
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(emptyCommentsOnly.utf8), sourceName: "empty.txt")
        }

        let fullClash = """
        mixed-port: 7890
        proxies:
          - name: test
            type: ss
        """
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(fullClash.utf8), sourceName: "clash.yaml")
        }
    }

    @Test("Compiles .txt/.list and Clash payload YAML losslessly into OR-separated sing-box v3 JSON verified by sing-box check")
    func compilesTextAndClashYAMLWithSingBoxParity() throws {
        let textList = """
        # Steam & gaming sample
        // inline comment style
        ; semicolon comment
        DOMAIN,store.steampowered.com
        DOMAIN-SUFFIX,steamcommunity.com,no-resolve
        DOMAIN-KEYWORD,steamstatic
        DOMAIN-REGEX,^cdn\\d+\\.steampowered\\.com$
        IP-CIDR,103.10.124.0/24,no-resolve
        IP-CIDR6,2001:db8::/32,no-resolve
        SRC-IP,192.168.1.0/24
        DST-PORT,443
        DEST-PORT,27000:27050
        SRC-PORT,1024-2048
        PROTOCOL,udp
        PROCESS-NAME,steam_osx
        PROCESS-NAME,/Applications/Steam.app/
        PROCESS-NAME,Helper*
        PROCESS-PATH,/usr/bin/curl
        full:api.valve.net
        domain:valvesoftware.com
        +.steamserver.net
        198.51.100.1
        """

        let textResult = try TidewayRuleSetConverter.sniffAndCompile(data: Data(textList.utf8), sourceName: "steam.list")
        #expect(textResult.kind == .textRuleList)
        #expect(textResult.singBoxFormat == "source")
        #expect(textResult.ruleCount == 19)

        let compiledObj = try #require(JSONSerialization.jsonObject(with: textResult.outputBytes) as? [String: Any])
        #expect((compiledObj["version"] as? Int) == 3)
        let rules = try #require(compiledObj["rules"] as? [[String: Any]])
        // Every distinct match key must be in its own DefaultHeadlessRule so sing-box ORs them!
        #expect(rules.allSatisfy { $0.keys.count == 1 })
        #expect(rules.contains { ($0["domain"] as? [String])?.contains("store.steampowered.com") == true })
        #expect(rules.contains { ($0["domain_suffix"] as? [String])?.contains("steamserver.net") == true })
        #expect(rules.contains { ($0["port_range"] as? [String]) == ["27000:27050"] })
        #expect(rules.contains { ($0["source_port_range"] as? [String]) == ["1024:2048"] })
        #expect(rules.contains { ($0["ip_cidr"] as? [String])?.contains("198.51.100.1/32") == true })

        let clashYAML = """
        payload:
          - 'DOMAIN-SUFFIX,openai.com,no-resolve' # OpenAI
          - 'IP-CIDR,1.1.1.0/24,no-resolve'
          - '+.claude.ai'
          - '.anthropic.com'
          - 'api.gemini.com'
        """
        let yamlResult = try TidewayRuleSetConverter.sniffAndCompile(data: Data(clashYAML.utf8), sourceName: "ai.yaml")
        #expect(yamlResult.kind == .clashYAML)
        #expect(yamlResult.singBoxFormat == "source")
        #expect(yamlResult.ruleCount == 5)
        let yamlObj = try #require(JSONSerialization.jsonObject(with: yamlResult.outputBytes) as? [String: Any])
        let yamlRules = try #require(yamlObj["rules"] as? [[String: Any]])
        #expect(yamlRules.contains { ($0["domain"] as? [String]) == ["api.gemini.com"] })
        #expect(yamlRules.contains { ($0["domain_suffix"] as? [String])?.contains("claude.ai") == true })

        // Verify both compiled files pass real sing-box check!
        let dir = try RuleSetConverterTestFixtures.makeTempDir("parity")
        defer { try? FileManager.default.removeItem(at: dir) }

        let steamPath = dir.appendingPathComponent("steam.json")
        let aiPath = dir.appendingPathComponent("ai.json")
        try textResult.outputBytes.write(to: steamPath, options: .atomic)
        try yamlResult.outputBytes.write(to: aiPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "steam", "type": "local", "format": "source", "path": steamPath.path],
                    ["tag": "ai", "type": "local", "format": "source", "path": aiPath.path]
                ],
                "rules": [
                    ["rule_set": ["steam"], "action": "route", "outbound": "DIRECT"],
                    ["rule_set": ["ai"], "action": "route", "outbound": "Proxy"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Allows RE2 {m,n} quantifiers in .list, Clash YAML, and regexp: rules with sing-box check parity while rejecting non-regex braces")
    func re2QuantifiersInRuleSetsAndSingBoxParity() throws {
        let listPayload = """
        DOMAIN-REGEX,^cdn[0-9]{1,3}\\.example\\.com$
        DOMAIN-REGEX,^edge[0-9]{2,}\\.example\\.org$,no-resolve
        PROCESS-PATH-REGEX,^/Applications/.*[0-9]{1,2}\\.app$
        regexp:^[a-f0-9]{8}\\.test\\.com$
        regexp:^[a-f0-9]{1,8}\\.comma\\.test\\.com$
        """
        let listResult = try TidewayRuleSetConverter.sniffAndCompile(data: Data(listPayload.utf8), sourceName: "re2.list")
        #expect(listResult.kind == .textRuleList)
        #expect(listResult.ruleCount == 5)
        let listObj = try #require(JSONSerialization.jsonObject(with: listResult.outputBytes) as? [String: Any])
        let listRules = try #require(listObj["rules"] as? [[String: Any]])
        let domainRegexes = try #require(listRules.first { $0["domain_regex"] != nil }?["domain_regex"] as? [String])
        #expect(domainRegexes.contains("^cdn[0-9]{1,3}\\.example\\.com$"))
        #expect(domainRegexes.contains("^edge[0-9]{2,}\\.example\\.org$"))
        #expect(domainRegexes.contains("^[a-f0-9]{8}\\.test\\.com$"))
        #expect(domainRegexes.contains("^[a-f0-9]{1,8}\\.comma\\.test\\.com$"))

        let yamlPayload = """
        payload:
          - 'DOMAIN-REGEX,^cdn[0-9]{1,3}\\.yaml\\.example\\.com$'
          - 'regexp:^[a-f0-9]{8}\\.yaml\\.test\\.com$'
        """
        let yamlResult = try TidewayRuleSetConverter.sniffAndCompile(data: Data(yamlPayload.utf8), sourceName: "re2.yaml")
        #expect(yamlResult.kind == .clashYAML)
        #expect(yamlResult.ruleCount == 2)

        // Non-regex rules containing braces must still be rejected
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data("DOMAIN-SUFFIX,bad{1,2}.com\n".utf8), sourceName: "bad.list")
        }

        // Verify both compiled rule-sets pass real sing-box check
        let dir = try RuleSetConverterTestFixtures.makeTempDir("re2-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let listPath = dir.appendingPathComponent("re2-list.json")
        let yamlPath = dir.appendingPathComponent("re2-yaml.json")
        try listResult.outputBytes.write(to: listPath, options: .atomic)
        try yamlResult.outputBytes.write(to: yamlPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "re2-list", "type": "local", "format": "source", "path": listPath.path],
                    ["tag": "re2-yaml", "type": "local", "format": "source", "path": yamlPath.path]
                ],
                "rules": [
                    ["rule_set": ["re2-list", "re2-yaml"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Rejects type-invalid sing-box JSON headless rules and sniffs comment-prefixed JSONC without .json extension")
    func strictHeadlessRuleTypeValidationAndJSONCSniffing() throws {
        let invalidPayloads = [
            #"{"version":3,"rules":[{"domain_suffix":12345}]}"#,
            #"{"version":3,"rules":[{"port":"443"}]}"#,
            #"{"version":3,"rules":[{"port":true}]}"#,
            #"{"version":3,"rules":[{"domain_suffix":["a.com"],"invert":"true"}]}"#,
            #"{"version":3,"rules":[{"domain_suffix":["a.com"],"invert":1}]}"#,
            #"{"version":3,"rules":[{"network":"quic"}]}"#,
            #"{"version":3,"rules":[{"type":"logical","mode":"and","rules":[{"domain_suffix":999}]}]}"#
        ]
        for payload in invalidPayloads {
            #expect(throws: Error.self) {
                _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(payload.utf8), sourceName: "invalid.json")
            }
        }

        let commentPrefixedJSONC = """
        // Remote rule-set without .json suffix
        /* block comment */
        {
          "version": 3,
          "rules": [
            { "domain_suffix": ["example.com"], "invert": false }
          ]
        }
        """
        let sniffed = try TidewayRuleSetConverter.sniffAndCompile(data: Data(commentPrefixedJSONC.utf8), sourceName: "remote-ruleset")
        #expect(sniffed.kind == .singBoxJSON)
        #expect(sniffed.ruleCount == 1)
    }

    @Test("Enforces 1:1 sing-box preflight parity for version, DNSQueryType, port_range, and interface CIDRs")
    func preflightParityForVersionQueryTypePortRangeAndInterfaceCIDRs() throws {
        let invalidJSONPayloads = [
            #"{"version":1.5,"rules":[{"domain_suffix":"a.com"}]}"#,
            #"{"version":1.0,"rules":[{"domain_suffix":"a.com"}]}"#,
            #"{"version":3,"rules":[{"query_type":"BOGUS_TYPE"}]}"#,
            #"{"version":3,"rules":[{"query_type":"a"}]}"#,
            #"{"version":3,"rules":[{"port_range":"not-a-range"}]}"#,
            #"{"version":3,"rules":[{"source_port_range":"99999:100000"}]}"#,
            #"{"version":3,"rules":[{"port_range":"+100:200"}]}"#,
            #"{"version":3,"rules":[{"port_range":"100:200:300"}]}"#,
            #"{"version":3,"rules":[{"network_interface_address":{"wifi":["not-a-cidr"]}}]}"#,
            #"{"version":3,"rules":[{"default_interface_address":["not-a-cidr"]}]}"#,
            #"{"version":3,"rules":[{"ip_cidr":"192.168.1.0/08"}]}"#,
            #"{"version":3,"rules":[{"network_is_expensive":false}]}"#
        ]
        for payload in invalidJSONPayloads {
            #expect(throws: Error.self, "Expected rejection for: \(payload)") {
                _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(payload.utf8), sourceName: "invalid-parity.json")
            }
        }

        let validJSONPayload = """
        {
          "version": 3,
          "rules": [
            { "query_type": ["A", "HTTPS", "None", 65, 0] },
            { "port_range": ["1000:2000", ":1024", "8000:", ":"] },
            { "source_port_range": "1024:65535" },
            { "network_interface_address": { "wifi": ["192.168.1.0/24", "10.0.0.1"] } },
            { "default_interface_address": ["10.0.0.0/8"] }
          ]
        }
        """
        let jsonCompiled = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validJSONPayload.utf8),
            sourceName: "valid-parity.json"
        )
        #expect(jsonCompiled.kind == .singBoxJSON)
        #expect(jsonCompiled.ruleCount == 5)

        let dir = try RuleSetConverterTestFixtures.makeTempDir("json-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let jsonPath = dir.appendingPathComponent("valid-parity.json")
        try jsonCompiled.outputBytes.write(to: jsonPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "valid-parity", "type": "local", "format": "source", "path": jsonPath.path]
                ],
                "rules": [
                    ["rule_set": ["valid-parity"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Tracks RE2 [...] character classes in splitRegexRuleFields with sing-box check parity")
    func re2CharacterClassCommaTrackingAndSingBoxParity() throws {
        let validRegexList = #"""
        DOMAIN-REGEX,^a[,b]\.com$
        DOMAIN-REGEX,^a[,\]]\.com$
        DOMAIN-REGEX,^[]a,b]\.com$
        DOMAIN-REGEX,^[^]a,b]\.com$
        DOMAIN-REGEX,^[a(,b]\.com$
        DOMAIN-REGEX,^[(]a\.com$,no-resolve
        DOMAIN-REGEX,^(foo[)]bar,baz)\.com$
        DOMAIN-REGEX,^a[{1,2},b]\.com$
        DOMAIN-REGEX,^[[:alpha:],]+\.com$
        DOMAIN-REGEX,^a[b]$
        DOMAIN-REGEX,^cdn[0-9]{1,3}\.example\.com$,no-resolve
        """#

        let compiled = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validRegexList.utf8),
            sourceName: "charclass.list"
        )
        #expect(compiled.kind == .textRuleList)
        #expect(compiled.ruleCount == 11)

        let obj = try #require(JSONSerialization.jsonObject(with: compiled.outputBytes) as? [String: Any])
        let rules = try #require(obj["rules"] as? [[String: Any]])
        let domainRegexes = try #require(rules.first { $0["domain_regex"] != nil }?["domain_regex"] as? [String])
        #expect(domainRegexes.contains(#"^a[,b]\.com$"#))
        #expect(domainRegexes.contains(#"^a[,\]]\.com$"#))
        #expect(domainRegexes.contains(#"^[]a,b]\.com$"#))
        #expect(domainRegexes.contains(#"^[^]a,b]\.com$"#))
        #expect(domainRegexes.contains(#"^[a(,b]\.com$"#))
        #expect(domainRegexes.contains(#"^[(]a\.com$"#))
        #expect(domainRegexes.contains(#"^(foo[)]bar,baz)\.com$"#))
        #expect(domainRegexes.contains(#"^a[{1,2},b]\.com$"#))
        #expect(domainRegexes.contains(#"^[[:alpha:],]+\.com$"#))
        #expect(domainRegexes.contains(#"^a[b]$"#))
        #expect(domainRegexes.contains(#"^cdn[0-9]{1,3}\.example\.com$"#))

        // Parenthesis inside [...] must not pollute parenDepth: trailing ,PROXY and top-level ,b] must still split & reject
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(
                data: Data("DOMAIN-REGEX,^[(]a\\.com$,PROXY\n".utf8),
                sourceName: "bad-opt.list"
            )
        }
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(
                data: Data("DOMAIN-REGEX,^[(]a,b]\\.com$\n".utf8),
                sourceName: "top-comma.list"
            )
        }

        let dir = try RuleSetConverterTestFixtures.makeTempDir("charclass-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let listPath = dir.appendingPathComponent("charclass.json")
        try compiled.outputBytes.write(to: listPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "charclass", "type": "local", "format": "source", "path": listPath.path]
                ],
                "rules": [
                    ["rule_set": ["charclass"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Rejects leading-zero and signed CIDR prefixes in .list and Clash YAML while preserving valid /0, /8, and bare IP normalization with sing-box check parity")
    func strictCIDRPrefixParityInListAndClashYAML() throws {
        let invalidListPayloads = [
            "IP-CIDR,192.168.1.0/08\n",
            "IP-CIDR,192.168.1.0/+8\n",
            "IP-CIDR,192.168.1.0/00\n",
            "IP-CIDR,192.168.1.0/\n",
            "IP-CIDR,192.168.1.0/8/1\n",
            "SRC-IP,192.168.1.0/08\n",
            "IP-CIDR6,2001:db8::/08\n",
            "192.168.1.0/08\n",
            "DST-PORT,+443\n",
            "DEST-PORT,+80:443\n"
        ]
        for payload in invalidListPayloads {
            #expect(throws: Error.self, "Expected rejection for list payload: \(payload)") {
                _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(payload.utf8), sourceName: "invalid-cidr.list")
            }
        }

        let invalidClashYAML = """
        payload:
          - 'IP-CIDR,192.168.1.0/08'
        """
        #expect(throws: Error.self) {
            _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(invalidClashYAML.utf8), sourceName: "invalid-cidr.yaml")
        }

        let validListPayload = """
        IP-CIDR,0.0.0.0/0
        IP-CIDR,192.168.1.0/8
        IP-CIDR6,::/0
        IP-CIDR6,::ffff:192.0.2.1/120
        198.51.100.42
        2001:db8::42
        """
        let compiledList = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validListPayload.utf8),
            sourceName: "valid-cidr.list"
        )
        #expect(compiledList.kind == .textRuleList)
        #expect(compiledList.ruleCount == 6)

        let listObj = try #require(JSONSerialization.jsonObject(with: compiledList.outputBytes) as? [String: Any])
        let listRules = try #require(listObj["rules"] as? [[String: Any]])
        let listCIDRs = try #require(listRules.first { $0["ip_cidr"] != nil }?["ip_cidr"] as? [String])
        #expect(listCIDRs.contains("0.0.0.0/0"))
        #expect(listCIDRs.contains("192.168.1.0/8"))
        #expect(listCIDRs.contains("::/0"))
        #expect(listCIDRs.contains("::ffff:192.0.2.1/120"))
        #expect(listCIDRs.contains("198.51.100.42/32"))
        #expect(listCIDRs.contains("2001:db8::42/128"))

        let validClashYAML = """
        payload:
          - 'IP-CIDR,0.0.0.0/0'
          - 'IP-CIDR,192.168.1.0/8'
        """
        let compiledYAML = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validClashYAML.utf8),
            sourceName: "valid-cidr.yaml"
        )
        #expect(compiledYAML.kind == .clashYAML)
        #expect(compiledYAML.ruleCount == 2)

        let dir = try RuleSetConverterTestFixtures.makeTempDir("cidr-prefix-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let listPath = dir.appendingPathComponent("valid-cidr-list.json")
        let yamlPath = dir.appendingPathComponent("valid-cidr-yaml.json")
        try compiledList.outputBytes.write(to: listPath, options: .atomic)
        try compiledYAML.outputBytes.write(to: yamlPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "valid-cidr-list", "type": "local", "format": "source", "path": listPath.path],
                    ["tag": "valid-cidr-yaml", "type": "local", "format": "source", "path": yamlPath.path]
                ],
                "rules": [
                    ["rule_set": ["valid-cidr-list", "valid-cidr-yaml"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }

    @Test("Allows port 0 and 0:80 in .list and Clash YAML with sing-box check parity while rejecting 65536 and signed ports")
    func portZeroParityInListAndClashYAML() throws {
        let validListPayload = """
        DST-PORT,0
        DST-PORT,0:80
        SRC-PORT,0
        SRC-PORT,0:80
        """
        let compiledList = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validListPayload.utf8),
            sourceName: "port-zero.list"
        )
        #expect(compiledList.kind == .textRuleList)
        #expect(compiledList.ruleCount == 4)

        let listObj = try #require(JSONSerialization.jsonObject(with: compiledList.outputBytes) as? [String: Any])
        let listRules = try #require(listObj["rules"] as? [[String: Any]])
        #expect(listRules.contains { ($0["port"] as? [Int]) == [0] })
        #expect(listRules.contains { ($0["port_range"] as? [String]) == ["0:80"] })
        #expect(listRules.contains { ($0["source_port"] as? [Int]) == [0] })
        #expect(listRules.contains { ($0["source_port_range"] as? [String]) == ["0:80"] })

        let validClashYAML = """
        payload:
          - 'DST-PORT,0'
          - 'DST-PORT,0:80'
          - 'SRC-PORT,0'
          - 'SRC-PORT,0:80'
        """
        let compiledYAML = try TidewayRuleSetConverter.sniffAndCompile(
            data: Data(validClashYAML.utf8),
            sourceName: "port-zero.yaml"
        )
        #expect(compiledYAML.kind == .clashYAML)
        #expect(compiledYAML.ruleCount == 4)

        let yamlObj = try #require(JSONSerialization.jsonObject(with: compiledYAML.outputBytes) as? [String: Any])
        let yamlRules = try #require(yamlObj["rules"] as? [[String: Any]])
        #expect(yamlRules.contains { ($0["port"] as? [Int]) == [0] })
        #expect(yamlRules.contains { ($0["port_range"] as? [String]) == ["0:80"] })
        #expect(yamlRules.contains { ($0["source_port"] as? [Int]) == [0] })
        #expect(yamlRules.contains { ($0["source_port_range"] as? [String]) == ["0:80"] })

        let invalidPayloads = [
            "DST-PORT,65536\n",
            "DST-PORT,+443\n",
            "DEST-PORT,+80:443\n",
            "SRC-PORT,65536\n",
            "SRC-PORT,+443\n"
        ]
        for payload in invalidPayloads {
            #expect(throws: Error.self, "Expected rejection for: \(payload)") {
                _ = try TidewayRuleSetConverter.sniffAndCompile(data: Data(payload.utf8), sourceName: "invalid-port.list")
            }
        }

        let dir = try RuleSetConverterTestFixtures.makeTempDir("port-zero-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let listPath = dir.appendingPathComponent("port-zero-list.json")
        let yamlPath = dir.appendingPathComponent("port-zero-yaml.json")
        try compiledList.outputBytes.write(to: listPath, options: .atomic)
        try compiledYAML.outputBytes.write(to: yamlPath, options: .atomic)

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "route": [
                "final": "Proxy",
                "rule_set": [
                    ["tag": "port-zero-list", "type": "local", "format": "source", "path": listPath.path],
                    ["tag": "port-zero-yaml", "type": "local", "format": "source", "path": yamlPath.path]
                ],
                "rules": [
                    ["rule_set": ["port-zero-list", "port-zero-yaml"], "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let check = try RuleSetConverterTestFixtures.runSingBoxCheck(configBytes: configData, in: dir)
        #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
    }
}
