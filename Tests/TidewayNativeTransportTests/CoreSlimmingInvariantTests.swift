import CryptoKit
import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayCore
@testable import TidewayNativeTransport

private enum CoreSlimmingTestSupport {
    static let expectedDistribution = "sing-box-1.14.2+tideway.local.1"
    static let expectedBaseVersion = "1.14.2"
    static let expectedBaseCommit = "af6e64c3b69e6132ebaee0e1a3d24e93903f6709"
    static let preSlimSingBoxBytes = 85_108_930
    static let preSlimWorkerBytes = 83_974_066

    static let retainedTags: [String] = [
        "with_gvisor",
        "with_quic",
        "with_dhcp",
        "with_wireguard",
        "with_utls",
        "with_acme",
        "with_clash_api",
        "with_tailscale",
        "with_naive_outbound",
        "badlinkname",
        "tfogo_checklinkname0",
    ]

    static let prunedTags: [String] = [
        "with_ccm",
        "with_ocm",
        "with_usbip",
        "with_openvpn",
        "with_openconnect",
        "with_cloudflared",
    ]

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func assertRegularNonSymlink(_ url: URL) throws {
        var st = stat()
        let rc = lstat(url.path, &st)
        #expect(rc == 0, "lstat failed for \(url.path)")
        #expect((st.st_mode & S_IFMT) == S_IFREG, "Expected regular non-symlink file at \(url.path)")
    }

    static func assertMachOHeader(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magicBytes = try handle.read(upToCount: 4) ?? Data()
        #expect(magicBytes.count == 4, "Expected at least 4 bytes at \(url.path)")
        let magic = magicBytes.withUnsafeBytes { raw -> UInt32 in
            raw.load(as: UInt32.self)
        }
        let validMagics: Set<UInt32> = [0xFEEDFACE, 0xCEFAEDFE, 0xFEEDFACF, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA]
        #expect(validMagics.contains(magic), "Unexpected binary magic 0x\(String(magic, radix: 16)) at \(url.path)")
    }

    static func runProcess(executable: URL, arguments: [String], cwd: URL? = nil) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = arguments
        if let cwd {
            proc.currentDirectoryURL = cwd
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, stdout, stderr)
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "slimming", label: label)
    }
}

private struct ProductCoreManifest: Decodable {
    struct AssetEntry: Decodable {
        let path: String
        let sha256: String
    }

    let schema: Int
    let distribution: String
    let baseVersion: String
    let baseCoreCommit: String
    let corePath: String
    let coreSHA256: String
    let workerPath: String
    let workerSHA256: String
    let buildReceiptPath: String
    let buildReceiptSHA256: String
    let assets: [String: AssetEntry]
}

private struct BuildReceiptManifest: Decodable {
    struct SingBoxInfo: Decodable {
        let path: String
        let sha256: String
        let bytes: Int
        let buildCommand: [String]
        let versionOutput: String
    }

    struct WorkerInfo: Decodable {
        let path: String
        let sha256: String
        let bytes: Int
        let buildCommand: [String]
    }

    struct AssetInfo: Decodable {
        let path: String
        let sha256: String
        let bytes: Int
    }

    let schema: Int
    let distribution: String
    let baseVersion: String
    let baseCoreCommit: String
    let offline: Bool
    let tags: String
    let singBox: SingBoxInfo
    let nativeCoreWorker: WorkerInfo
    let assets: [String: AssetInfo]
}

@Suite("M3.2 Go Core Slimming & Product-Core Invariant Tests")
struct CoreSlimmingInvariantTests {
    @Test("Vendor/product-core.json matches build-receipt.json, on-disk Mach-O binaries, reduced sizes, and 5 license assets")
    func productCoreManifestMatchesBuildReceiptAndVendoredBinariesAndAssets() throws {
        let root = CoreSlimmingTestSupport.repoRoot
        let productCoreURL = root.appendingPathComponent("Vendor/product-core.json")
        let productCoreData = try Data(contentsOf: productCoreURL)
        let productCore = try JSONDecoder().decode(ProductCoreManifest.self, from: productCoreData)

        #expect(productCore.schema == 1)
        #expect(productCore.distribution == CoreSlimmingTestSupport.expectedDistribution)
        #expect(productCore.baseVersion == CoreSlimmingTestSupport.expectedBaseVersion)
        #expect(productCore.baseCoreCommit == CoreSlimmingTestSupport.expectedBaseCommit)

        let receiptURL = root.appendingPathComponent(productCore.buildReceiptPath)
        try CoreSlimmingTestSupport.assertRegularNonSymlink(receiptURL)
        #expect(try CoreSlimmingTestSupport.sha256Hex(of: receiptURL) == productCore.buildReceiptSHA256)

        let receipt = try JSONDecoder().decode(BuildReceiptManifest.self, from: Data(contentsOf: receiptURL))
        #expect(receipt.schema == 2)
        #expect(receipt.offline)
        #expect(receipt.distribution == productCore.distribution)
        #expect(receipt.baseVersion == productCore.baseVersion)
        #expect(receipt.baseCoreCommit == productCore.baseCoreCommit)

        let coreURL = root.appendingPathComponent(productCore.corePath)
        let workerURL = root.appendingPathComponent(productCore.workerPath)
        try CoreSlimmingTestSupport.assertRegularNonSymlink(coreURL)
        try CoreSlimmingTestSupport.assertRegularNonSymlink(workerURL)
        try CoreSlimmingTestSupport.assertMachOHeader(coreURL)
        try CoreSlimmingTestSupport.assertMachOHeader(workerURL)

        let actualCoreSHA = try CoreSlimmingTestSupport.sha256Hex(of: coreURL)
        let actualWorkerSHA = try CoreSlimmingTestSupport.sha256Hex(of: workerURL)
        #expect(actualCoreSHA == productCore.coreSHA256)
        #expect(actualCoreSHA == receipt.singBox.sha256)
        #expect(actualWorkerSHA == productCore.workerSHA256)
        #expect(actualWorkerSHA == receipt.nativeCoreWorker.sha256)

        let coreAttrs = try FileManager.default.attributesOfItem(atPath: coreURL.path)
        let workerAttrs = try FileManager.default.attributesOfItem(atPath: workerURL.path)
        let coreBytes = try #require((coreAttrs[.size] as? NSNumber)?.intValue)
        let workerBytes = try #require((workerAttrs[.size] as? NSNumber)?.intValue)
        #expect(coreBytes == receipt.singBox.bytes)
        #expect(workerBytes == receipt.nativeCoreWorker.bytes)
        #expect(coreBytes > 10_000_000)
        #expect(workerBytes > 10_000_000)
        #expect(
            coreBytes < CoreSlimmingTestSupport.preSlimSingBoxBytes,
            "Expected slimmed sing-box (\(coreBytes) B) to be smaller than pre-slim \(CoreSlimmingTestSupport.preSlimSingBoxBytes) B"
        )
        #expect(
            workerBytes < CoreSlimmingTestSupport.preSlimWorkerBytes,
            "Expected slimmed NativeCoreWorker (\(workerBytes) B) to be smaller than pre-slim \(CoreSlimmingTestSupport.preSlimWorkerBytes) B"
        )

        let expectedAssetNames: Set<String> = [
            "sing-box-LICENSE",
            "sing-LICENSE",
            "bine-LICENSE",
            "bbolt-LICENSE",
            "NOTICE.txt",
        ]
        #expect(Set(productCore.assets.keys) == expectedAssetNames)
        #expect(Set(receipt.assets.keys) == expectedAssetNames)

        for name in expectedAssetNames {
            let pEntry = try #require(productCore.assets[name])
            let rEntry = try #require(receipt.assets[name])
            #expect(pEntry.path == rEntry.path)
            #expect(pEntry.sha256 == rEntry.sha256)
            let assetURL = root.appendingPathComponent(pEntry.path)
            try CoreSlimmingTestSupport.assertRegularNonSymlink(assetURL)
            #expect(try CoreSlimmingTestSupport.sha256Hex(of: assetURL) == pEntry.sha256)
        }
    }

    @Test("Slimmed core binaries, build-receipt.json, and build_patched_core.py retain required tags and omit all 6 pruned tags")
    func slimmedCoreAndBuildScriptContainOnlyRetainedBuildTags() throws {
        let root = CoreSlimmingTestSupport.repoRoot
        let expectedTagString = CoreSlimmingTestSupport.retainedTags.joined(separator: ",")

        let buildScriptText = try String(
            contentsOf: root.appendingPathComponent("scripts/build_patched_core.py"),
            encoding: .utf8
        )
        for tag in CoreSlimmingTestSupport.retainedTags {
            #expect(buildScriptText.contains(tag), "scripts/build_patched_core.py missing retained tag \(tag)")
        }
        for pruned in CoreSlimmingTestSupport.prunedTags {
            #expect(!buildScriptText.contains(pruned), "scripts/build_patched_core.py still contains pruned tag \(pruned)")
        }

        let receiptURL = root.appendingPathComponent("Vendor/tideway-core-1.14.2/build-receipt.json")
        let receipt = try JSONDecoder().decode(BuildReceiptManifest.self, from: Data(contentsOf: receiptURL))
        #expect(receipt.tags == expectedTagString)
        #expect(receipt.singBox.buildCommand.contains(expectedTagString))
        #expect(receipt.nativeCoreWorker.buildCommand.contains(expectedTagString))

        let singBoxURL = root.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let singBoxVersion = try CoreSlimmingTestSupport.runProcess(executable: singBoxURL, arguments: ["version"])
        #expect(singBoxVersion.exitCode == 0, "sing-box version failed: \(singBoxVersion.stderr)")
        #expect(singBoxVersion.stdout.contains("sing-box version 1.14.2"))
        let tagsLine = try #require(
            singBoxVersion.stdout
                .components(separatedBy: .newlines)
                .first { $0.hasPrefix("Tags:") }
        )
        let parsedTags = Set(
            tagsLine
                .replacingOccurrences(of: "Tags:", with: "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        #expect(parsedTags == Set(CoreSlimmingTestSupport.retainedTags))
        for pruned in CoreSlimmingTestSupport.prunedTags {
            #expect(!parsedTags.contains(pruned), "sing-box version still exposes pruned tag \(pruned)")
        }

        let workerURL = root.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let workerVersion = try CoreSlimmingTestSupport.runProcess(executable: workerURL, arguments: ["--version"])
        #expect(workerVersion.exitCode == 0, "NativeCoreWorker --version failed: \(workerVersion.stderr)")
        let workerJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(workerVersion.stdout.utf8)) as? [String: Any]
        )
        #expect(workerJSON["worker"] as? String == "NativeCoreWorker")
        #expect(workerJSON["coreVersion"] as? String == CoreSlimmingTestSupport.expectedBaseVersion)
        #expect(workerJSON["coreCommit"] as? String == CoreSlimmingTestSupport.expectedBaseCommit)
        let digest = try #require(workerJSON["sourceMetadataDigest"] as? String)
        #expect(digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil)
    }

    @Test("Slimmed binaries validate retained-tag config and preserve 5-component NativeTUN.json packaging contract")
    func slimmedBinariesValidateRetainedFeatureConfigAndPreserveNativeTUNFiveComponentContract() throws {
        let root = CoreSlimmingTestSupport.repoRoot
        let dir = try CoreSlimmingTestSupport.makeIsolatedTempDir("retained-check")
        defer { try? FileManager.default.removeItem(at: dir) }

        let wgPriv = Data(repeating: 0x21, count: 32).base64EncodedString()
        let wgPub = Data(repeating: 0x22, count: 32).base64EncodedString()
        let retainedConfig: [String: Any] = [
            "log": ["level": "info"],
            "dns": [
                "servers": [
                    ["tag": "dns-local", "type": "local"],
                ],
                "final": "dns-local",
            ],
            "inbounds": [
                [
                    "type": "tun",
                    "tag": "tun-in",
                    "interface_name": "utun299",
                    "address": ["172.19.0.1/30"],
                    "stack": "gvisor",
                    "strict_route": true,
                    "auto_route": true,
                ],
            ],
            "endpoints": [
                [
                    "type": "wireguard",
                    "tag": "wg-ep",
                    "address": ["10.66.66.2/32"],
                    "private_key": wgPriv,
                    "peers": [
                        [
                            "address": "wg.example.net",
                            "port": 51820,
                            "public_key": wgPub,
                            "allowed_ips": ["0.0.0.0/0"],
                        ],
                    ],
                ],
            ],
            "outbounds": [
                ["type": "direct", "tag": "direct"],
                [
                    "type": "vless",
                    "tag": "vless-utls",
                    "server": "vless.example.net",
                    "server_port": 443,
                    "uuid": "11111111-2222-4333-8444-555555555555",
                    "tls": [
                        "enabled": true,
                        "server_name": "vless.example.net",
                        "utls": ["enabled": true, "fingerprint": "chrome"],
                    ],
                ],
                [
                    "type": "hysteria2",
                    "tag": "hy2-quic",
                    "server": "hy2.example.net",
                    "server_port": 443,
                    "password": "hy2-password",
                    "tls": ["enabled": true, "server_name": "hy2.example.net"],
                ],
            ],
            "route": [
                "final": "direct",
            ],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:9090",
                ],
            ],
        ]

        let cfgURL = dir.appendingPathComponent("retained-tags.json")
        let cfgData = try JSONSerialization.data(withJSONObject: retainedConfig, options: [.prettyPrinted, .sortedKeys])
        try cfgData.write(to: cfgURL, options: .atomic)

        let singBoxURL = root.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let coreCheck = try CoreSlimmingTestSupport.runProcess(
            executable: singBoxURL,
            arguments: ["check", "-c", cfgURL.path],
            cwd: dir
        )
        #expect(coreCheck.exitCode == 0, "sing-box check failed on retained-tags config: \(coreCheck.stderr)")

        let workerURL = root.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")
        let workerCheck = try CoreSlimmingTestSupport.runProcess(
            executable: workerURL,
            arguments: ["--mode", "check", "--config", cfgURL.path],
            cwd: dir
        )
        #expect(workerCheck.exitCode == 0, "NativeCoreWorker --mode check failed: \(workerCheck.stderr)")
        let workerJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(workerCheck.stdout.utf8)) as? [String: Any]
        )
        #expect(workerJSON["ok"] as? Bool == true)

        // Verify 5-component NativeTUNPackage contract and packaging/validation scripts
        let hex64 = String(repeating: "a", count: 64)
        let hex40 = String(repeating: "b", count: 40)
        let tunPackage = NativeTUNPackage(
            coreSHA256: hex64,
            coreCDHash: hex40,
            agentSHA256: hex64,
            agentCDHash: hex40,
            agentIdentifier: "local.tideway.native.runtime.development",
            helperSHA256: hex64,
            helperCDHash: hex40
        )
        let encodedTUN = try JSONEncoder().encode(tunPackage)
        let tunDict = try #require(
            try JSONSerialization.jsonObject(with: encodedTUN) as? [String: Any]
        )
        let expectedTUNKeys: Set<String> = [
            "format",
            "coreSHA256",
            "coreCDHash",
            "agentSHA256",
            "agentCDHash",
            "agentIdentifier",
            "helperSHA256",
            "helperCDHash",
        ]
        #expect(Set(tunDict.keys) == expectedTUNKeys)
        #expect(tunDict["format"] as? Int == 1)

        let decodedTUN = try JSONDecoder().decode(NativeTUNPackage.self, from: encodedTUN)
        #expect(decodedTUN.coreSHA256 == hex64)
        #expect(decodedTUN.agentIdentifier == "local.tideway.native.runtime.development")

        let packageScript = try String(
            contentsOf: root.appendingPathComponent("scripts/package_release_candidate.py"),
            encoding: .utf8
        )
        let validateScript = try String(
            contentsOf: root.appendingPathComponent("scripts/validate_signed_app.py"),
            encoding: .utf8
        )
        for key in expectedTUNKeys {
            #expect(packageScript.contains("\"\(key)\""), "package_release_candidate.py missing NativeTUN.json key \(key)")
            #expect(validateScript.contains(key), "validate_signed_app.py missing NativeTUN.json key \(key)")
        }
        #expect(packageScript.contains("NativeCoreWorker"))
        #expect(packageScript.contains("ScriptWorker"))
        #expect(validateScript.contains("NativeCoreWorker"))
        #expect(validateScript.contains("ScriptWorker"))
    }
}
