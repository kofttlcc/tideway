import Foundation
import Testing
@testable import TidewayCore

@Suite("v20.16 Fallback Policy Group Core Import/Export Tests")
struct V2016FallbackCoreTests {
    @Test("TidewaySubscriptionImporter ignores fallback groups when extracting proxy nodes from JSON and .conf")
    func subscriptionImporterIgnoresFallbackGroups() throws {
        let jsonConfig: [String: Any] = [
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"],
                ["type": "socks", "tag": "US-Primary", "server": "198.51.100.1", "server_port": 1080],
                ["type": "socks", "tag": "HK-Backup", "server": "198.51.100.2", "server_port": 1080],
                [
                    "type": "fallback",
                    "tag": "Main-Failover",
                    "outbounds": ["US-Primary", "HK-Backup"],
                    "url": "https://www.gstatic.com/generate_204",
                    "interval": "180s",
                    "max_delay": 800,
                    "fail_times": 2,
                    "recover_times": 2,
                    "interrupt_exist_connections": true
                ]
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: jsonConfig)
        let parsedJSON = try TidewaySubscriptionImporter.parse(data: jsonData, sourceName: "sub.json")
        #expect(parsedJSON.format == .singBoxJSON)
        #expect(parsedJSON.nodeCount == 2)
        let jsonTags = try parsedJSON.decodedNodeObjects().compactMap { $0["tag"] as? String }
        #expect(jsonTags == ["US-Primary", "HK-Backup"])

        let confText = """
        [Proxy]
        US-Primary = socks5, 198.51.100.1, 1080
        HK-Backup = socks5, 198.51.100.2, 1080

        [Proxy Group]
        Main-Failover = fallback, US-Primary, HK-Backup, url=https://www.gstatic.com/generate_204, interval=180, timeout=800
        """
        let parsedConf = try TidewaySubscriptionImporter.parse(data: Data(confText.utf8), sourceName: "sub.conf")
        #expect(parsedConf.format == .tidewayConf)
        #expect(parsedConf.nodeCount == 2)
        let confTags = try parsedConf.decodedNodeObjects().compactMap { $0["tag"] as? String }
        #expect(confTags == ["US-Primary", "HK-Backup"])
    }

    @Test("TidewayImport.convert parses [Proxy Group] fallback entries losslessly preserving order and options")
    func confImportFallbackLossless() throws {
        let conf = """
        [General]
        loglevel = notify
        ipv6 = false
        http-listen = 127.0.0.1:17890
        dns-server = system

        [Proxy]
        US-Primary = trojan, 198.51.100.1, 443, password=secret
        HK-Backup-1 = trojan, 198.51.100.2, 443, password=secret
        JP-Backup-2 = trojan, 198.51.100.3, 443, password=secret

        [Proxy Group]
        Failover-Sec = fallback, US-Primary, HK-Backup-1, JP-Backup-2, url="https://cp.cloudflare.com/generate_204", interval=120, timeout=5
        Failover-MS = fallback, HK-Backup-1, US-Primary, url="https://www.gstatic.com/generate_204", interval=180, timeout=800, fail-times=3, recover-times=4, interrupt-exist-connections=false

        [Rule]
        FINAL,Failover-Sec
        """

        let doc = try TidewayDocument(conf, source: "fallback.conf")
        let imported = try TidewayImport.convert(doc)
        #expect(imported.report.canApply, "issues: \(imported.report.issues)")

        let root = try imported.jsonObject()
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])

        let gSec = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Failover-Sec" }))
        #expect(gSec["type"] as? String == "fallback")
        #expect(gSec["outbounds"] as? [String] == ["US-Primary", "HK-Backup-1", "JP-Backup-2"])
        #expect(gSec["url"] as? String == "https://cp.cloudflare.com/generate_204")
        #expect(gSec["interval"] as? String == "120s")
        #expect(gSec["max_delay"] as? Int == 5000)

        let gMS = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Failover-MS" }))
        #expect(gMS["type"] as? String == "fallback")
        #expect(gMS["outbounds"] as? [String] == ["HK-Backup-1", "US-Primary"])
        #expect(gMS["interval"] as? String == "180s")
        #expect(gMS["max_delay"] as? Int == 800)
        #expect(gMS["fail_times"] as? Int == 3)
        #expect(gMS["recover_times"] as? Int == 4)
        #expect(gMS["interrupt_exist_connections"] as? Bool == false)
    }

    @Test("ConfigurationExport supports lossless .conf round-trip, native JSON export, and vanilla sing-box fallback downgrade")
    func configurationExportNativeVsCompatAndConfRoundTrip() throws {
        let nativeConfig: [String: Any] = [
            "log": ["level": "info", "timestamp": true],
            "services": [["type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": 19090]],
            "experimental": ["clash_api": ["default_mode": "Rule"]],
            "inbounds": [
                ["type": "mixed", "tag": "TIDEWAY-MIXED", "listen": "127.0.0.1", "listen_port": 9090, "set_system_proxy": false]
            ],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT", "domain_resolver": "system"],
                ["type": "trojan", "tag": "US-Primary", "server": "198.51.100.1", "server_port": 443, "password": "pw1", "tls": ["enabled": true, "insecure": false, "disable_sni": false]],
                ["type": "trojan", "tag": "HK-Backup", "server": "198.51.100.2", "server_port": 443, "password": "pw2", "tls": ["enabled": true, "insecure": false, "disable_sni": false]],
                [
                    "type": "fallback",
                    "tag": "Main-Failover",
                    "outbounds": ["US-Primary", "HK-Backup"],
                    "url": "https://www.gstatic.com/generate_204",
                    "interval": "180s",
                    "idle_timeout": "30m",
                    "max_delay": 800,
                    "fail_times": 3,
                    "recover_times": 2,
                    "interrupt_exist_connections": true
                ]
            ],
            "dns": [
                "servers": [["type": "local", "tag": "system"]],
                "rules": [],
                "final": "system",
                "strategy": "ipv4_only"
            ],
            "route": [
                "rules": [],
                "final": "Main-Failover",
                "find_process": true
            ]
        ]
        let inputBytes = try JSONSerialization.data(withJSONObject: nativeConfig, options: [.prettyPrinted, .sortedKeys])

        // 1. Native JSON export (Tideway / Aether-sing-box) keeps fallback losslessly
        let nativeExport = try ConfigurationExport.singBox(inputBytes, name: "native", compatibility: .native)
        let nativeBytes = try #require(nativeExport.bytes)
        let nativeObj = try #require(try JSONSerialization.jsonObject(with: nativeBytes) as? [String: Any])
        #expect(nativeObj["services"] == nil)
        let nativeOutbounds = try #require(nativeObj["outbounds"] as? [[String: Any]])
        let nativeGroup = try #require(nativeOutbounds.first(where: { ($0["tag"] as? String) == "Main-Failover" }))
        #expect(nativeGroup["type"] as? String == "fallback")
        #expect(nativeGroup["outbounds"] as? [String] == ["US-Primary", "HK-Backup"])
        #expect(nativeGroup["max_delay"] as? Int == 800)
        #expect(nativeGroup["fail_times"] as? Int == 3)
        #expect(nativeGroup["recover_times"] as? Int == 2)
        #expect(nativeGroup["interrupt_exist_connections"] as? Bool == true)

        // 2. Vanilla sing-box compatibility export downgrades fallback -> urltest and strips fallback-only fields
        let compatExport = try ConfigurationExport.singBox(inputBytes, name: "compat", compatibility: .vanillaSingBox)
        #expect(compatExport.report.issues.contains(where: { $0.key == "export.fallbackDowngrade" }))
        let compatBytes = try #require(compatExport.bytes)
        let compatObj = try #require(try JSONSerialization.jsonObject(with: compatBytes) as? [String: Any])
        let compatOutbounds = try #require(compatObj["outbounds"] as? [[String: Any]])
        let compatGroup = try #require(compatOutbounds.first(where: { ($0["tag"] as? String) == "Main-Failover" }))
        #expect(compatGroup["type"] as? String == "urltest")
        #expect(compatGroup["outbounds"] as? [String] == ["US-Primary", "HK-Backup"])
        #expect(compatGroup["url"] as? String == "https://www.gstatic.com/generate_204")
        #expect(compatGroup["interval"] as? String == "180s")
        #expect(compatGroup["idle_timeout"] as? String == "30m")
        #expect(compatGroup["interrupt_exist_connections"] as? Bool == true)
        #expect(compatGroup["max_delay"] == nil)
        #expect(compatGroup["fail_times"] == nil)
        #expect(compatGroup["recover_times"] == nil)

        // 3. Tideway .conf lossless export + re-import round-trip
        let confExport = try ConfigurationExport.tideway(inputBytes, name: "conf-export")
        #expect(confExport.report.canApply, "issues: \(confExport.report.issues)")
        let confText = String(decoding: try #require(confExport.bytes), as: UTF8.self)
        #expect(confText.contains("Main-Failover = fallback, US-Primary, HK-Backup"))
        #expect(confText.contains("max-delay=800"))
        #expect(confText.contains("fail-times=3"))
        #expect(confText.contains("recover-times=2"))
        #expect(confText.contains("interrupt-exist-connections=true"))

        let reimported = try TidewayImport.convert(try TidewayDocument(confText, source: "roundtrip.conf"))
        #expect(reimported.report.canApply, "reimport issues: \(reimported.report.issues)")
        let reRoot = try reimported.jsonObject()
        let reOutbounds = try #require(reRoot["outbounds"] as? [[String: Any]])
        let reGroup = try #require(reOutbounds.first(where: { ($0["tag"] as? String) == "Main-Failover" }))
        #expect(reGroup["type"] as? String == "fallback")
        #expect(reGroup["outbounds"] as? [String] == ["US-Primary", "HK-Backup"])
        #expect(reGroup["max_delay"] as? Int == 800)
        #expect(reGroup["fail_times"] as? Int == 3)
        #expect(reGroup["recover_times"] as? Int == 2)
        #expect(reGroup["interrupt_exist_connections"] as? Bool == true)
    }
}
