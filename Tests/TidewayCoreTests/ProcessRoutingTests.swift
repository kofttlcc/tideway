import Foundation
import Testing
@testable import TidewayCore

private enum ProcessRoutingFixtures {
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
            .appendingPathComponent("tideway-core-proc-\(label)-\(UUID().uuidString)", isDirectory: true)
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

@Suite("R3 Process Routing & Tideway PROCESS-NAME 3-Mode Tests")
struct ProcessRoutingTests {
    @Test("CoreNetworkHelpers.ruleMatch compiles Tideway PROCESS-NAME 3 modes and rejects invalid patterns")
    func coreNetworkHelpersThreeModeCompilation() throws {
        // Mode 1a: exact filename
        let m1a = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "Safari")
        #expect(m1a["process_name"] as? String == "Safari")
        #expect(m1a["process_path_regex"] == nil)

        // Mode 1b: wildcard filename (* and ?) with RE2 metacharacters escaped
        let m1bStar = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "tideway_probe_*")
        #expect(m1bStar["process_path_regex"] as? String == "(^|/)tideway_probe_[^/]*$")

        let m1bQ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "probe_?")
        #expect(m1bQ["process_path_regex"] as? String == "(^|/)probe_[^/]$")

        let m1bEsc = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "foo.bar[1]?*")
        #expect(m1bEsc["process_path_regex"] as? String == "(^|/)foo\\.bar\\[1\\][^/][^/]*$")

        // Mode 2: full path
        let m2 = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "/tmp/exact_probe_bin")
        #expect(m2["process_path"] as? String == "/tmp/exact_probe_bin")

        let m2Path = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH", value: "/usr/bin/curl")
        #expect(m2Path["process_path"] as? String == "/usr/bin/curl")

        // Mode 3: .app bundle / directory prefix
        let m3 = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "/Applications/FakeApp.app/")
        #expect(m3["process_path_regex"] as? String == "^/Applications/FakeApp\\.app/")

        // Logical nesting preserves 3-mode PROCESS-NAME compilation
        let logical = try CoreNetworkHelpers.ruleMatch(
            type: "AND",
            value: "((PROCESS-NAME,Google Chrome*),(PROTOCOL,TCP))"
        )
        #expect(logical["type"] as? String == "logical")
        let subRules = try #require(logical["rules"] as? [[String: Any]])
        #expect(subRules.count == 2)
        #expect(subRules[0]["process_path_regex"] as? String == "(^|/)Google Chrome[^/]*$")

        // Negative validation cases
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "   ")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "\t\u{00A0}")
        }
        // Intentional internal spaces in legitimate app names remain accepted
        let spacedExact = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "Google Chrome")
        #expect(spacedExact["process_name"] as? String == "Google Chrome")
        let spacedWildcard = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "My App*")
        #expect(spacedWildcard["process_path_regex"] as? String == "(^|/)My App[^/]*$")
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "foo/bar")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "/")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "//")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: "Safari\ncurl")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH", value: "relative/curl")
        }
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH", value: "/")
        }
        // Public ruleMatch rejects PROCESS-PATH-REGEX in Tideway configs
        #expect(throws: TidewayError.self) {
            _ = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-PATH-REGEX", value: "^/Applications/.*")
        }
    }

    @Test("TidewayImport enables find_process, compiles 3-mode PROCESS-NAME, passes sing-box check, and round-trips via ConfigurationExport.tideway")
    func tidewayImportAndExportThreeModeRoundTrip() throws {
        let dir = try ProcessRoutingFixtures.makeTempDir("tideway-rt")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tidewayConf = """
        [General]
        loglevel = notify
        ipv6 = false
        http-listen = 127.0.0.1:17890
        dns-server = system

        [Proxy]
        NodeA = trojan, 127.0.0.1, 8443, password=secret

        [Proxy Group]
        Proxy = select, NodeA, DIRECT

        [Rule]
        PROCESS-NAME,Safari,Proxy
        PROCESS-NAME,tideway_probe_*,Proxy
        PROCESS-NAME,probe_?,Proxy
        PROCESS-NAME,/tmp/exact_probe_bin,Proxy
        PROCESS-NAME,/Applications/FakeApp.app/,Proxy
        FINAL,DIRECT
        """

        let vault = MemoryVault()
        let doc = try TidewayDocument(tidewayConf, source: "modes.conf")
        let imported = try TidewayImport.convert(doc, vault: vault)
        #expect(imported.report.canApply, "issues: \(imported.report.issues)")

        let jsonObj = try imported.jsonObject()
        let route = try #require(jsonObj["route"] as? [String: Any])
        #expect(route["find_process"] as? Bool == true)

        let rules = try #require(route["rules"] as? [[String: Any]])
        #expect(rules.count == 5)
        #expect(rules[0]["process_name"] as? String == "Safari")
        #expect(rules[1]["process_path_regex"] as? String == "(^|/)tideway_probe_[^/]*$")
        #expect(rules[2]["process_path_regex"] as? String == "(^|/)probe_[^/]$")
        #expect(rules[3]["process_path"] as? String == "/tmp/exact_probe_bin")
        #expect(rules[4]["process_path_regex"] as? String == "^/Applications/FakeApp\\.app/")

        let checkResult = try ProcessRoutingFixtures.runSingBoxCheck(configBytes: imported.bytes, in: dir)
        #expect(checkResult.exitCode == 0, "sing-box check stderr: \(checkResult.stderr)")

        let exported = try ConfigurationExport.tideway(imported.bytes, vault: vault, name: "modes-export")
        #expect(exported.report.canApply, "export issues: \(exported.report.issues)")
        let tidewayOut = String(decoding: try #require(exported.bytes), as: UTF8.self)
        #expect(tidewayOut.contains("PROCESS-NAME,\"Safari\",Proxy"))
        #expect(tidewayOut.contains("PROCESS-NAME,\"tideway_probe_*\",Proxy"))
        #expect(tidewayOut.contains("PROCESS-NAME,\"probe_?\",Proxy"))
        #expect(tidewayOut.contains("PROCESS-PATH,\"/tmp/exact_probe_bin\",Proxy"))
        #expect(tidewayOut.contains("PROCESS-NAME,\"/Applications/FakeApp.app/\",Proxy"))

        let reimported = try TidewayImport.convert(try TidewayDocument(tidewayOut, source: "reimport.conf"), vault: vault)
        #expect(reimported.report.canApply, "reimport issues: \(reimported.report.issues)")
    }

    @Test("ConfigurationExport accepts boolean find_process and process_path_regex while preserving M3 Aether")
    func configurationExportFindProcessAndProcessPathRegex() throws {
        let dir = try ProcessRoutingFixtures.makeTempDir("sb-export")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = MemoryVault()
        let rawKey = Data(repeating: 0x42, count: 32).base64EncodedString()

        let sbJSON = """
        {
          "log": { "level": "info", "timestamp": true },
          "experimental": { "clash_api": { "default_mode": "Rule" } },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17891, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            {
              "type": "aether",
              "tag": "AetherEdge",
              "server": "127.0.0.1",
              "server_port": 8443,
              "password": "\(rawKey)"
            }
          ],
          "dns": { "servers": [ { "type": "local", "tag": "system" } ], "final": "system" },
          "route": {
            "find_process": false,
            "auto_detect_interface": true,
            "default_domain_resolver": "system",
            "final": "DIRECT",
            "rules": [
              { "process_path_regex": ["^/Applications/FakeApp\\\\.app/"], "action": "route", "outbound": "AetherEdge" },
              {
                "type": "logical",
                "mode": "and",
                "rules": [
                  { "process_path_regex": ".*Helper.*" },
                  { "network": "tcp" }
                ],
                "action": "route",
                "outbound": "DIRECT"
              }
            ]
          }
        }
        """

        let rawBytes = Data(sbJSON.utf8)
        let singBoxOut = try ConfigurationExport.singBox(rawBytes, name: "sb-export")
        let singBoxBytes = try #require(singBoxOut.bytes)
        let exportedObj = try #require(try JSONSerialization.jsonObject(with: singBoxBytes) as? [String: Any])
        #expect((exportedObj["route"] as? [String: Any])?["find_process"] as? Bool == false)

        let check = try ProcessRoutingFixtures.runSingBoxCheck(configBytes: singBoxBytes, in: dir)
        #expect(check.exitCode == 0, "stderr: \(check.stderr)")

        // ConfigurationExport.tideway rejects non-canonical regex and multi-element arrays cleanly
        let badTidewayExport = try ConfigurationExport.tideway(rawBytes, vault: vault, name: "non-canonical")
        #expect(!badTidewayExport.report.canApply)
    }

    @Test("ConfigurationExport.tideway rejects multi-element process arrays and literal wildcards in process_name")
    func tidewayExportRejectsMultiElementAndNonCanonical() throws {
        let vault = MemoryVault()
        let config: [String: Any] = [
            "log": ["level": "info", "timestamp": true],
            "experimental": ["clash_api": ["default_mode": "Rule"]],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17892, "set_system_proxy": false]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
            "route": [
                "find_process": true,
                "final": "DIRECT",
                "rules": [
                    ["process_name": ["Safari", "curl"], "action": "route", "outbound": "DIRECT"],
                    ["process_name": "bad*name", "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: config)
        let res = try ConfigurationExport.tideway(bytes, vault: vault, name: "bad-export")
        #expect(!res.report.canApply)
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.0" })
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.1" })
    }

    @Test("ConfigurationExport.tideway rejects multi-key, inverted, and multi-domain rules instead of silently dropping keys")
    func tidewayExportRejectsMultiKeyAndInvertedRules() throws {
        let vault = MemoryVault()
        let config: [String: Any] = [
            "log": ["level": "info", "timestamp": true],
            "experimental": ["clash_api": ["default_mode": "Rule"]],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17893, "set_system_proxy": false]],
            "outbounds": [["type": "direct", "tag": "DIRECT"]],
            "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
            "route": [
                "find_process": true,
                "final": "DIRECT",
                "rules": [
                    ["process_name": "Safari", "network": "tcp", "action": "route", "outbound": "DIRECT"],
                    ["domain": ["a.com", "b.com"], "action": "route", "outbound": "DIRECT"],
                    ["process_name": "curl", "invert": true, "action": "route", "outbound": "DIRECT"]
                ]
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: config)
        let res = try ConfigurationExport.tideway(bytes, vault: vault, name: "multi-key-export")
        #expect(!res.report.canApply)
        #expect(res.bytes == nil)
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.0" })
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.1" })
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.2" })
    }

    @Test("Native literal process_name (including slashes) passes sing-box check and CoreNetworkHelpers.isValidRE2 aligns 100% with sing-box check")
    func literalProcessNameAndRE2Parity() throws {
        let dir = try ProcessRoutingFixtures.makeTempDir("re2-parity")
        defer { try? FileManager.default.removeItem(at: dir) }

        func makeSingBoxConfig(rule: [String: Any]) throws -> Data {
            let obj: [String: Any] = [
                "log": ["level": "info", "timestamp": true],
                "experimental": ["clash_api": ["default_mode": "Rule"]],
                "inbounds": [
                    ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17894, "set_system_proxy": false]
                ],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
                "route": [
                    "find_process": true,
                    "default_domain_resolver": "system",
                    "auto_detect_interface": true,
                    "final": "DIRECT",
                    "rules": [rule]
                ]
            ]
            return try JSONSerialization.data(withJSONObject: obj)
        }

        // 1. Native sing-box literal process_name containing '/' or '*' passes sing-box check
        for literalName in ["foo/bar", "Safari*"] {
            let data = try makeSingBoxConfig(rule: ["process_name": literalName, "action": "route", "outbound": "DIRECT"])
            let check = try ProcessRoutingFixtures.runSingBoxCheck(configBytes: data, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed for '\(literalName)': \(check.stderr)")
        }

        // 2. All 13 differential RE2 vs ICU cases + edge cases match Vendor/tideway-core-1.14.2/sing-box check
        let differentialCases: [(label: String, pattern: String, expectedValid: Bool)] = [
            ("simple_app", "^/Applications/Safari\\.app/", true),
            ("wildcard_basename", "(^|/)Google Chrome[^/]*$", true),
            ("posix_alnum", "^/usr/bin/[[:alnum:]_-]+$", true),
            ("quoted_Q_E", "^/Applications/\\QApp[1](v2)+?\\E/", true),
            ("re2_named_P", "(?P<app>Safari)$", true),
            ("re2_ungreedy", "(?U)^/Applications/.*Helper", true),
            ("re2_scoped_flags", "(?i-U:Safari)$", true),
            ("icu_lookahead", "^(?=.*Safari)/Applications/.*", false),
            ("icu_neg_lookahead", "^(?!.*Helper).*Safari$", false),
            ("icu_lookbehind", "(?<=/Applications/)Safari$", false),
            ("icu_backref", "^/(Safari)\\1$", false),
            ("icu_possessive", "^/Applications/a++b$", false),
            ("unclosed_group", "^/Applications/(Safari", false),
            ("bad_range", "[z-a]", false),
            ("empty_neg_flags", "(?-)a", false),
            ("empty_Q_star", "\\Q\\E*", false),
            ("brace_bad_count", "a{5,2}", false),
            ("brace_literal", "{foo}", true),
            ("unicode_prop", "\\p{Han}+", true),
            ("unicode_prop_bad", "\\p{BogusProp}", false),
            ("neg_range_digit_escape", "[a-\\d]", false),
            ("neg_range_posix_class", "[a-[:digit:]]", false),
            ("unicode_prop_negated_han", "\\p{^Han}", true),
            ("unicode_prop_double_negated_L", "\\P{^L}", true),
            ("empty_Q_after_atom_star", "a\\Q\\E*", true),
            ("brace_leading_zero_valid", "a{01001}", true),
            ("brace_leading_zero_max_valid", "a{1,01001}", true),
            ("brace_over_1000_invalid", "a{1001}", false)
        ]

        for entry in differentialCases {
            let data = try makeSingBoxConfig(rule: ["process_path_regex": entry.pattern, "action": "route", "outbound": "DIRECT"])
            let check = try ProcessRoutingFixtures.runSingBoxCheck(configBytes: data, in: dir)
            let singBoxOK = (check.exitCode == 0)
            #expect(singBoxOK == entry.expectedValid, "[\(entry.label)] sing-box check=\(singBoxOK) expected=\(entry.expectedValid) stderr=\(check.stderr)")
            #expect(CoreNetworkHelpers.isValidRE2(entry.pattern) == singBoxOK, "[\(entry.label)] isValidRE2 != sing-box check")
        }
    }

    @Test("T5-04b: ConfigurationExport.tideway rejects non-String rule action instead of defaulting to route")
    func configurationExportTidewayRejectsNonStringRuleAction() throws {
        let vault = MemoryVault()
        let config: [String: Any] = [
            "log": ["level": "info", "timestamp": true],
            "inbounds": [
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17895, "set_system_proxy": false]
            ],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"]
            ],
            "dns": [
                "servers": [["type": "local", "tag": "system"]],
                "final": "system"
            ],
            "route": [
                "final": "DIRECT",
                "rules": [
                    ["domain": "example.com", "action": 123, "outbound": "DIRECT"]
                ]
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: config)
        let res = try ConfigurationExport.tideway(bytes, vault: vault, name: "bad-action-export")
        #expect(!res.report.canApply)
        #expect(res.bytes == nil)
        #expect(res.report.issues.contains { $0.severity == .blocking && $0.key == "rule.0" })
    }
}
