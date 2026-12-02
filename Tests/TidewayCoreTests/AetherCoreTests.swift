import CryptoKit
import Foundation
import Testing
@testable import TidewayCore

private enum AetherCoreTestSupport {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func singBoxBinaryURL() -> URL {
        repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
    }

    static func makeTempDir(_ label: String) throws -> URL {
        let rawDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tideway-aether-core-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawDir, withIntermediateDirectories: true)
        guard let resolved = realpath(rawDir.path, nil) else {
            return rawDir.resolvingSymlinksInPath()
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    static func runSingBoxCheck(jsonData: Data) throws -> (exitCode: Int32, stderr: String) {
        let bin = singBoxBinaryURL()
        guard FileManager.default.isExecutableFile(atPath: bin.path) else {
            throw TidewayError.unavailable("missing sing-box binary at \(bin.path)")
        }
        let dir = try makeTempDir("check")
        defer { try? FileManager.default.removeItem(at: dir) }
        let configURL = dir.appendingPathComponent("config.json")
        try jsonData.write(to: configURL)

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = ["check", "-c", configURL.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, errText)
    }

    static func validX25519PublicKeyBase64() -> String {
        Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    }
}

@Suite("Aether TidewayCore Import, Export & Validation")
struct AetherCoreTests {
    @Test("CoreNetworkHelpers.nodeTypes includes aether")
    func nodeTypesContainsAether() {
        #expect(CoreNetworkHelpers.nodeTypes.contains("aether"))
    }

    @Test("ConfigurationExport.singBox preserves Aether fields and passes sing-box check while stripping runtime fields")
    func configurationExportSingBoxPreservesAether() throws {
        let pubKey = AetherCoreTestSupport.validX25519PublicKeyBase64()
        let inputJSONC = """
        {
          // 獨立匯出測試
          "log": { "level": "info", "timestamp": true },
          "services": [ { "type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": 19090 } ],
          "experimental": {
            "clash_api": { "external_controller": "127.0.0.1:9090", "secret": "secret-token", "default_mode": "Rule" },
            "cache_file": { "enabled": true, "path": "/tmp/cache.db" }
          },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17890, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            {
              "type": "aether",
              "tag": "Aether-Export",
              "server": "127.0.0.1",
              "server_port": 18445,
              "password": "aether-passphrase-sixteen-plus-chars",
              "cipher": "chacha20-poly1305",
              "public_key": "\(pubKey)",
              "heartbeat_interval": "20s",
              "disable_shaping": true,
              "udp_over_tcp": { "enabled": true, "version": 2 },
              "multiplex": { "enabled": true, "protocol": "h2mux", "max_connections": 2 }
            }
          ],
          "dns": {
            "servers": [ { "type": "local", "tag": "system" } ],
            "final": "system"
          },
          "route": { "final": "Aether-Export" }
        }
        """

        let exported = try ConfigurationExport.singBox(Data(inputJSONC.utf8), name: "aether-export")
        let bytes = try #require(exported.bytes)
        let obj = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(obj["services"] == nil)
        let exp = try #require(obj["experimental"] as? [String: Any])
        #expect(exp["cache_file"] == nil)
        let outbounds = try #require(obj["outbounds"] as? [[String: Any]])
        let aether = try #require(outbounds.first { ($0["tag"] as? String) == "Aether-Export" })
        #expect((aether["cipher"] as? String) == "chacha20-poly1305")
        #expect((aether["disable_shaping"] as? Bool) == true)
        #expect((aether["public_key"] as? String) == pubKey)

        let check = try AetherCoreTestSupport.runSingBoxCheck(jsonData: bytes)
        #expect(check.exitCode == 0, "sing-box check stderr: \(check.stderr)")
    }

    @Test("ConfigurationExport.tideway and TidewayImport reject Aether explicitly with blocking diagnostics")
    func tidewayExportAndImportRejectAetherExplicitly() throws {
        let singBoxConfig = """
        {
          "log": { "level": "info", "timestamp": true },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17890, "set_system_proxy": false }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            {
              "type": "aether",
              "tag": "Aether-Single",
              "server": "127.0.0.1",
              "server_port": 18443,
              "password": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE="
            }
          ],
          "dns": { "servers": [ { "type": "local", "tag": "system" } ], "final": "system" },
          "route": { "final": "Aether-Single" }
        }
        """
        let tidewayExport = try ConfigurationExport.tideway(Data(singBoxConfig.utf8), vault: MemoryVault(), name: "tideway-export")
        #expect(!tidewayExport.report.canApply)
        #expect(tidewayExport.bytes == nil)
        #expect(tidewayExport.report.issues.contains {
            $0.severity == .blocking && $0.key.contains("Aether-Single") && $0.reason.contains("Aether")
        }, "issues=\(tidewayExport.report.issues)")

        let tidewayConf = """
        [General]
        loglevel = notify

        [Proxy]
        AetherNode = aether, 127.0.0.1, 18443, password=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE=

        [Rule]
        FINAL,DIRECT
        """
        let doc = try TidewayDocument(tidewayConf, source: "aether-tideway.conf")
        let tidewayImport = try TidewayImport.convert(doc, vault: MemoryVault())
        #expect(!tidewayImport.report.canApply)
        #expect(tidewayImport.report.issues.contains {
            $0.severity == .blocking && $0.key == "Proxy" && $0.reason.contains("Aether")
        }, "issues=\(tidewayImport.report.issues)")
    }
}
