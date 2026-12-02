import Foundation
import Testing
@testable import TidewayCore

@Suite("v20.17 Fallback Import Go-Duration & Idle-Timeout Validation Tests")
struct V2017FallbackImportTests {
    @Test("TidewayImport accepts Go durations >30m when idle-timeout is set and round-trips ConfigurationExporter output")
    func fallbackGoDurationAndExportRoundTrip() throws {
        let conf = """
        [General]
        loglevel = notify
        ipv6 = false
        http-listen = 127.0.0.1:17890
        dns-server = system

        [Proxy]
        US-Primary = trojan, 198.51.100.1, 443, password=secret
        HK-Backup = trojan, 198.51.100.2, 443, password=secret

        [Proxy Group]
        Long-Failover = fallback, US-Primary, HK-Backup, url="https://www.gstatic.com/generate_204", interval=45m, idle-timeout=2h, timeout=1200ms, fail-times=3, recover-times=2, interrupt-exist-connections=true
        Compound-Failover = fallback, US-Primary, HK-Backup, interval=1h30m, idle_timeout=3h

        [Rule]
        FINAL,Long-Failover
        """

        let doc = try TidewayDocument(conf, source: "long-fallback.conf")
        let imported = try TidewayImport.convert(doc)
        #expect(imported.report.canApply, "unexpected issues: \(imported.report.issues)")

        let root = try imported.jsonObject()
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])

        let longGroup = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Long-Failover" }))
        #expect(longGroup["interval"] as? String == "45m")
        #expect(longGroup["idle_timeout"] as? String == "2h")
        #expect(longGroup["max_delay"] as? Int == 1200)

        let compoundGroup = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Compound-Failover" }))
        #expect(compoundGroup["interval"] as? String == "1h30m")
        #expect(compoundGroup["idle_timeout"] as? String == "3h")

        // Round-trip through ConfigurationExport -> TidewayImport.convert
        let importedBytes = try #require(imported.bytes)
        let exported = try ConfigurationExport.tideway(importedBytes, name: "roundtrip")
        let exportedBytes = try #require(exported.bytes)
        let reimportedDoc = try TidewayDocument(String(decoding: exportedBytes, as: UTF8.self), source: "reimported.conf")
        let reimported = try TidewayImport.convert(reimportedDoc)
        #expect(reimported.report.canApply, "round-trip issues: \(reimported.report.issues)")
    }

    @Test("TidewayImport rejects malformed idle-timeout and interval exceeding idle-timeout")
    func fallbackRejectsInvalidIdleTimeoutOrIntervalExceedingIdle() throws {
        let badIdleConf = """
        [Proxy]
        NodeA = socks5, 198.51.100.1, 1080
        NodeB = socks5, 198.51.100.2, 1080

        [Proxy Group]
        Bad-Idle = fallback, NodeA, NodeB, interval=60s, idle-timeout=invalid

        [Rule]
        FINAL,Bad-Idle
        """
        let badIdleImported = try TidewayImport.convert(try TidewayDocument(badIdleConf, source: "bad-idle.conf"))
        #expect(!badIdleImported.report.canApply)

        let intervalExceedsIdleConf = """
        [Proxy]
        NodeA = socks5, 198.51.100.1, 1080
        NodeB = socks5, 198.51.100.2, 1080

        [Proxy Group]
        Exceed-Idle = fallback, NodeA, NodeB, interval=10m, idle-timeout=5m

        [Rule]
        FINAL,Exceed-Idle
        """
        let exceedImported = try TidewayImport.convert(try TidewayDocument(intervalExceedsIdleConf, source: "exceed-idle.conf"))
        #expect(!exceedImported.report.canApply)

        let defaultExceedConf = """
        [Proxy]
        NodeA = socks5, 198.51.100.1, 1080
        NodeB = socks5, 198.51.100.2, 1080

        [Proxy Group]
        Default-Exceed = fallback, NodeA, NodeB, interval=45m

        [Rule]
        FINAL,Default-Exceed
        """
        let defaultExceedImported = try TidewayImport.convert(try TidewayDocument(defaultExceedConf, source: "default-exceed.conf"))
        #expect(!defaultExceedImported.report.canApply)
    }
}
