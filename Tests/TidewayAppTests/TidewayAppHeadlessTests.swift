import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

private enum TidewayAppTestHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makePrivateTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-app-headless-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return dir
    }

    static func realpathURL(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else {
            return url.resolvingSymlinksInPath()
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    static func makeConnection(id: String, uplink: UInt64, downlink: UInt64, domain: String = "app-test.example") -> NativeAPIConnection {
        let raw = ProtoMessage.field(1, id)
            + ProtoMessage.field(5, "tcp")
            + ProtoMessage.field(8, domain)
            + ProtoMessage.field(16, uplink)
            + ProtoMessage.field(17, downlink)
            + ProtoMessage.field(18, "FINAL")
            + ProtoMessage.field(19, "DIRECT")
        return try! NativeAPIConnection.read(raw)
    }
}

@Suite("TidewayApp Headless Coordinator, Connections & Draft Helper Tests")
struct TidewayAppHeadlessTests {
    @Test("TidewayNodeEditorSheet resets sticky tlsEnabled across isNew protocol switches and clears stale aetherKey")
    @MainActor
    func nodeEditorProtocolDefaultsAndAetherKeySanitization() {
        var draft = TidewayProxyNodeDraft()
        draft.proto = .trojan
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .trojan, isNew: true)
        #expect(draft.tlsEnabled == true)

        draft.proto = .http
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .http, isNew: true)
        #expect(draft.tlsEnabled == false)

        draft.proto = .hysteria2
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .hysteria2, isNew: true)
        #expect(draft.tlsEnabled == true)

        draft.proto = .vmess
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .vmess, isNew: true)
        #expect(draft.tlsEnabled == false)

        // Existing node (isNew == false) preserves explicit tlsEnabled
        var existingDraft = TidewayProxyNodeDraft()
        existingDraft.proto = .http
        existingDraft.tlsEnabled = true
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &existingDraft, for: .vmess, isNew: false)
        #expect(existingDraft.tlsEnabled == true)

        // Clearing password on Aether clears hidden stale aetherKey when !preferAetherKeyField
        var aetherDraft = TidewayProxyNodeDraft()
        aetherDraft.proto = .aether
        aetherDraft.password = "old-secret-12345678"
        aetherDraft.aetherKey = "old-secret-12345678"
        aetherDraft.password = ""
        TidewayNodeEditorSheet.sanitizeAetherPasswordChange(in: &aetherDraft, newPassword: "", preferAetherKeyField: false)
        #expect(aetherDraft.aetherKey == "")

        // Switching away from .vless clears realityEnabled, realityPublicKey, and realityShortID
        var vlessDraft = TidewayProxyNodeDraft()
        vlessDraft.proto = .vless
        vlessDraft.realityEnabled = true
        vlessDraft.realityPublicKey = "leaked-reality-pub"
        vlessDraft.realityShortID = "a1b2c3d4"
        vlessDraft.proto = .trojan
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vlessDraft, for: .trojan, isNew: true)
        #expect(vlessDraft.tlsEnabled == true)
        #expect(vlessDraft.realityEnabled == false)
        #expect(vlessDraft.realityPublicKey == "")
        #expect(vlessDraft.realityShortID == "")

        // Switching existing node (isNew == false) to .aether also clears Reality & TLS fields
        var existingVless = TidewayProxyNodeDraft()
        existingVless.proto = .vless
        existingVless.tlsEnabled = true
        existingVless.realityEnabled = true
        existingVless.realityPublicKey = "leaked-reality-pub"
        existingVless.realityShortID = "01ab"
        existingVless.proto = .aether
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &existingVless, for: .aether, isNew: false)
        #expect(existingVless.tlsEnabled == false)
        #expect(existingVless.realityEnabled == false)
        #expect(existingVless.realityPublicKey == "")
        #expect(existingVless.realityShortID == "")
    }

    @Test("TidewayNodeEditorSheet edit-mode .vless Reality switch to .http/.vmess/.trojan clears Reality and omits tls when TLS is disabled")
    @MainActor
    func nodeEditorEditModeVlessRealitySwitchAndSaveOmission() async throws {
        // 1. Direct helper checks for .http, .vmess, .trojan under isNew == false
        for targetProto in [TidewayNodeProtocol.http, .vmess, .trojan] {
            var draft = TidewayProxyNodeDraft()
            draft.originalTag = "RealityNode"
            draft.tag = "RealityNode"
            draft.server = "edge.example.com"
            draft.serverPort = 443
            draft.proto = .vless
            draft.uuid = "11111111-2222-3333-4444-555555555555"
            draft.tlsEnabled = true
            draft.tlsServerName = "sni.example.com"
            draft.realityEnabled = true
            draft.realityPublicKey = "reality-pub-key"
            draft.realityShortID = "01ab"

            draft.proto = targetProto
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: targetProto, isNew: false)
            #expect(draft.realityEnabled == false)
            #expect(draft.realityPublicKey == "")
            #expect(draft.realityShortID == "")

            draft.tlsEnabled = false
            TidewayNodeEditorSheet.normalizeDraftForSave(&draft)
            #expect(draft.tlsEnabled == false)
            #expect(draft.realityEnabled == false)
            #expect(draft.realityPublicKey == "")
            #expect(draft.realityShortID == "")

            // Defense-in-depth: even if stale Reality flags persisted without applyProtocolDefaults,
            // normalizeDraftForSave clears them and does NOT re-enable tlsEnabled.
            var staleDraft = draft
            staleDraft.realityEnabled = true
            staleDraft.realityPublicKey = "stale-pub"
            staleDraft.realityShortID = "deadbeef"
            staleDraft.tlsEnabled = false
            TidewayNodeEditorSheet.normalizeDraftForSave(&staleDraft)
            #expect(staleDraft.tlsEnabled == false)
            #expect(staleDraft.realityEnabled == false)
            #expect(staleDraft.realityPublicKey == "")
            #expect(staleDraft.realityShortID == "")
        }

        // 2. End-to-end save flow through TidewayCSTModel.upsertProxyNode + serialized JSON verification
        let dir = try TidewayAppTestHarness.makePrivateTempDir("vless-edit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = NativeAppWorkspace(dataRoot: dir)
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let initialConfig = #"""
        {
          "outbounds": [
            {
              "type": "vless",
              "tag": "Node-1",
              "server": "edge.example.com",
              "server_port": 443,
              "uuid": "11111111-2222-3333-4444-555555555555",
              "tls": {
                "enabled": true,
                "server_name": "sni.example.com",
                "reality": {
                  "enabled": true,
                  "public_key": "reality-pub-key",
                  "short_id": "01ab"
                }
              }
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        for targetProto in [TidewayNodeProtocol.http, .vmess, .trojan] {
            try await workspace.editor.load(
                bytes: Data(initialConfig.utf8),
                name: "vless-edit.jsonc",
                sourceOrigin: "headless-test",
                workspace: realDir,
                workDirectory: workDir
            )
            let projection = TidewayCSTModel.inspect(workspace.editor)
            var loadedDraft = try #require(projection.nodes.first(where: { $0.tag == "Node-1" })?.draft)
            #expect(loadedDraft.proto == TidewayNodeProtocol.vless)
            #expect(loadedDraft.realityEnabled == true)
            #expect(loadedDraft.tlsEnabled == true)

            loadedDraft.proto = targetProto
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &loadedDraft, for: targetProto, isNew: false)
            #expect(loadedDraft.realityEnabled == false)
            #expect(loadedDraft.realityPublicKey == "")
            #expect(loadedDraft.realityShortID == "")

            loadedDraft.tlsEnabled = false
            if targetProto == .trojan {
                loadedDraft.password = "trojan-secret"
            }
            TidewayNodeEditorSheet.normalizeDraftForSave(&loadedDraft)
            #expect(loadedDraft.tlsEnabled == false)

            try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: loadedDraft, addToDefaultGroup: false)

            let reloadedProjection = TidewayCSTModel.inspect(workspace.editor)
            let reloadedSummary = try #require(reloadedProjection.nodes.first(where: { $0.tag == "Node-1" }))
            #expect(reloadedSummary.tlsBadge == nil)
            #expect(reloadedSummary.draft?.tlsEnabled == false)

            let rootRef = try workspace.editor.rootReference()
            let savedBytes = try workspace.editor.serializedNative(rootRef)
            let json = try #require(try JSONSerialization.jsonObject(with: savedBytes) as? [String: Any])
            let outbounds = try #require(json["outbounds"] as? [[String: Any]])
            let nodeObj = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Node-1" }))
            #expect(nodeObj["type"] as? String == targetProto.rawValue)
            #expect(nodeObj["tls"] == nil)
        }

        // 3. Verify edit-mode cross-protocol method and obfsMode sanitization
        var vmessToSS = TidewayProxyNodeDraft()
        vmessToSS.proto = .vmess
        vmessToSS.method = "auto"
        vmessToSS.proto = .shadowsocks
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vmessToSS, for: .shadowsocks, isNew: false)
        #expect(vmessToSS.method == "2022-blake3-aes-128-gcm")

        vmessToSS.proto = .vmess
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vmessToSS, for: .vmess, isNew: false)
        #expect(vmessToSS.method == "auto")

        var snellToHy2 = TidewayProxyNodeDraft()
        snellToHy2.proto = .snell
        snellToHy2.snellVersion = 4
        snellToHy2.obfsMode = "http"
        snellToHy2.proto = .hysteria2
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &snellToHy2, for: .hysteria2, isNew: false)
        #expect(snellToHy2.obfsMode == "")

        snellToHy2.obfsMode = "salamander"
        snellToHy2.proto = .snell
        snellToHy2.snellVersion = 6
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &snellToHy2, for: .snell, isNew: false)
        #expect(snellToHy2.obfsMode == "")
    }

    @Test("TidewayNodeEditorSheet allowlist cipher sanitization, Hysteria2 obfsPassword cleanup, and multi-hop Aether key preference")
    @MainActor
    func nodeEditorCrossProtocolSanitizationAndObfsCleanup() async throws {
        // 1. VMess -> Shadowsocks allowlist reset ("chacha20-poly1305", "auto", "zero", "aes-128-cfb", "none" must reset; "aes-128-gcm" preserved)
        for vmessOnlyCipher in ["chacha20-poly1305", "auto", "zero", "aes-128-cfb", "none"] {
            var draft = TidewayProxyNodeDraft()
            draft.proto = .vmess
            draft.method = vmessOnlyCipher
            draft.proto = .shadowsocks
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .shadowsocks, isNew: false)
            #expect(draft.method == "2022-blake3-aes-128-gcm", "Expected reset for \(vmessOnlyCipher)")
        }
        var sharedAesDraft = TidewayProxyNodeDraft()
        sharedAesDraft.proto = .vmess
        sharedAesDraft.method = "aes-128-gcm"
        sharedAesDraft.proto = .shadowsocks
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &sharedAesDraft, for: .shadowsocks, isNew: false)
        #expect(sharedAesDraft.method == "aes-128-gcm")

        // 2. Shadowsocks -> VMess allowlist reset ("aes-256-gcm", "2022-*", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305" must reset)
        for ssOnlyCipher in ["aes-256-gcm", "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305"] {
            var draft = TidewayProxyNodeDraft()
            draft.proto = .shadowsocks
            draft.method = ssOnlyCipher
            draft.proto = .vmess
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .vmess, isNew: false)
            #expect(draft.method == "auto", "Expected reset for \(ssOnlyCipher)")
        }
        sharedAesDraft.proto = .vmess
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &sharedAesDraft, for: .vmess, isNew: false)
        #expect(sharedAesDraft.method == "aes-128-gcm")

        // 3. Other protocol Pickers (.tuic, .vless, .snell, .aether) sanitize invalid/stale tags
        var otherDraft = TidewayProxyNodeDraft()
        otherDraft.proto = .tuic
        otherDraft.congestionControl = "invalid-cc"
        otherDraft.udpRelayMode = "invalid-relay"
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &otherDraft, for: .tuic)
        #expect(otherDraft.congestionControl == "bbr")
        #expect(otherDraft.udpRelayMode == "native")

        otherDraft.proto = .vless
        otherDraft.flow = "unsupported-flow"
        otherDraft.packetEncoding = "unsupported-pe"
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &otherDraft, for: .vless)
        #expect(otherDraft.flow == "")
        #expect(otherDraft.packetEncoding == "xudp")

        otherDraft.proto = .aether
        otherDraft.aetherCipher = "rc4"
        otherDraft.aetherMultiplexProtocol = "unknown-mux"
        otherDraft.aetherUDPOverTCPVersion = 99
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &otherDraft, for: .aether)
        #expect(otherDraft.aetherCipher == "auto")
        #expect(otherDraft.aetherMultiplexProtocol == "h2mux")
        #expect(otherDraft.aetherUDPOverTCPVersion == nil)

        // 4. Hysteria2 obfsPassword cleanup on obfsMode == "" and on .hysteria2 -> .snell -> .hysteria2
        var hy2DisableDraft = TidewayProxyNodeDraft()
        hy2DisableDraft.proto = .hysteria2
        hy2DisableDraft.obfsMode = "salamander"
        hy2DisableDraft.obfsPassword = "secret"
        hy2DisableDraft.obfsMode = ""
        TidewayNodeEditorSheet.normalizeDraftForSave(&hy2DisableDraft)
        #expect(hy2DisableDraft.obfsPassword == "")

        var hy2HopDraft = TidewayProxyNodeDraft()
        hy2HopDraft.proto = .hysteria2
        hy2HopDraft.obfsMode = "salamander"
        hy2HopDraft.obfsPassword = "secret"
        hy2HopDraft.proto = .snell
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &hy2HopDraft, for: .snell, isNew: false)
        #expect(hy2HopDraft.obfsMode == "")
        #expect(hy2HopDraft.obfsPassword == "")
        hy2HopDraft.proto = .hysteria2
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &hy2HopDraft, for: .hysteria2, isNew: false)
        #expect(hy2HopDraft.obfsMode == "")
        #expect(hy2HopDraft.obfsPassword == "")

        // 5. Multi-hop preferAetherKeyField helper
        var aetherHopDraft = TidewayProxyNodeDraft()
        aetherHopDraft.proto = .aether
        aetherHopDraft.aetherKey = "k1"
        aetherHopDraft.password = ""
        #expect(TidewayNodeEditorSheet.shouldPreferAetherKeyField(for: aetherHopDraft) == true)

        // Hop to .trojan without entering a password -> returning to .aether keeps key preference
        aetherHopDraft.proto = .trojan
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &aetherHopDraft, for: .trojan, isNew: false)
        aetherHopDraft.proto = .aether
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &aetherHopDraft, for: .aether, isNew: false)
        #expect(TidewayNodeEditorSheet.shouldPreferAetherKeyField(for: aetherHopDraft) == true)

        // Hop to .trojan and enter a password -> returning to .aether switches to password mode so password is never hidden
        aetherHopDraft.proto = .trojan
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &aetherHopDraft, for: .trojan, isNew: false)
        aetherHopDraft.password = "trojan-secret-pass"
        aetherHopDraft.proto = .aether
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &aetherHopDraft, for: .aether, isNew: false)
        #expect(TidewayNodeEditorSheet.shouldPreferAetherKeyField(for: aetherHopDraft) == false)

        // 6. End-to-end TidewayCSTModel.upsertProxyNode + NativeCoreWorker --mode check verification
        let dir = try TidewayAppTestHarness.makePrivateTempDir("cross-proto-e2e")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = NativeAppWorkspace(dataRoot: dir)
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let workerPath = TidewayAppTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")

        func runCoreCheck(tag: String, configData: Data) throws {
            let cfgURL = realDir.appendingPathComponent("\(tag).json")
            try configData.write(to: cfgURL)
            let proc = Process()
            proc.executableURL = workerPath
            proc.arguments = ["--mode", "check", "--config", cfgURL.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "NativeCoreWorker --mode check failed for \(tag): \(errText)")
        }

        // 6a. VMess ("chacha20-poly1305") -> Shadowsocks save & NativeCoreWorker check
        let vmessConfig = #"""
        {
          "outbounds": [
            {
              "type": "vmess",
              "tag": "Node-1",
              "server": "edge.example.com",
              "server_port": 443,
              "uuid": "11111111-2222-3333-4444-555555555555",
              "security": "chacha20-poly1305"
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(vmessConfig.utf8),
            name: "vmess-to-ss.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        var ssLoaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "Node-1" })?.draft)
        ssLoaded.proto = .shadowsocks
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &ssLoaded, for: .shadowsocks, isNew: false)
        ssLoaded.password = Data(repeating: 0x11, count: 16).base64EncodedString()
        TidewayNodeEditorSheet.normalizeDraftForSave(&ssLoaded)
        #expect(ssLoaded.method == "2022-blake3-aes-128-gcm")

        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: ssLoaded, addToDefaultGroup: false)
        let ssSavedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let ssJSON = try #require(try JSONSerialization.jsonObject(with: ssSavedBytes) as? [String: Any])
        let ssOutbounds = try #require(ssJSON["outbounds"] as? [[String: Any]])
        let ssNode = try #require(ssOutbounds.first(where: { ($0["tag"] as? String) == "Node-1" }))
        #expect(ssNode["type"] as? String == "shadowsocks")
        #expect(ssNode["method"] as? String == "2022-blake3-aes-128-gcm")
        try runCoreCheck(tag: "vmess-to-ss", configData: ssSavedBytes)

        // 6b. Shadowsocks ("aes-256-gcm") -> VMess save & NativeCoreWorker check
        let ssConfig = #"""
        {
          "outbounds": [
            {
              "type": "shadowsocks",
              "tag": "Node-1",
              "server": "edge.example.com",
              "server_port": 8388,
              "method": "aes-256-gcm",
              "password": "ss-password"
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(ssConfig.utf8),
            name: "ss-to-vmess.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        var vmessLoaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "Node-1" })?.draft)
        vmessLoaded.proto = .vmess
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vmessLoaded, for: .vmess, isNew: false)
        vmessLoaded.uuid = "11111111-2222-3333-4444-555555555555"
        TidewayNodeEditorSheet.normalizeDraftForSave(&vmessLoaded)
        #expect(vmessLoaded.method == "auto")

        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: vmessLoaded, addToDefaultGroup: false)
        let vmessSavedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let vmessJSON = try #require(try JSONSerialization.jsonObject(with: vmessSavedBytes) as? [String: Any])
        let vmessOutbounds = try #require(vmessJSON["outbounds"] as? [[String: Any]])
        let vmessNode = try #require(vmessOutbounds.first(where: { ($0["tag"] as? String) == "Node-1" }))
        #expect(vmessNode["type"] as? String == "vmess")
        #expect(vmessNode["security"] as? String == "auto")
        try runCoreCheck(tag: "ss-to-vmess", configData: vmessSavedBytes)

        // 6c. Hysteria2 obfsMode disabled ("") omits "obfs" via both editor normalization and TidewayCSTModel direct guard
        let hy2Config = #"""
        {
          "outbounds": [
            {
              "type": "hysteria2",
              "tag": "Node-HY2",
              "server": "hy2.example.com",
              "server_port": 443,
              "password": "hy2-password",
              "obfs": {
                "type": "salamander",
                "password": "secret"
              },
              "tls": { "enabled": true }
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(hy2Config.utf8),
            name: "hy2-obfs.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        var hy2Loaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "Node-HY2" })?.draft)
        #expect(hy2Loaded.obfsMode == "salamander")
        #expect(hy2Loaded.obfsPassword == "secret")
        hy2Loaded.obfsMode = ""
        // Even before normalizeDraftForSave clears obfsPassword, TidewayCSTModel must omit "obfs" when obfsMode is empty
        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: hy2Loaded, addToDefaultGroup: false)
        let hy2DirectBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let hy2DirectJSON = try #require(try JSONSerialization.jsonObject(with: hy2DirectBytes) as? [String: Any])
        let hy2DirectOutbounds = try #require(hy2DirectJSON["outbounds"] as? [[String: Any]])
        let hy2DirectNode = try #require(hy2DirectOutbounds.first(where: { ($0["tag"] as? String) == "Node-HY2" }))
        #expect(hy2DirectNode["obfs"] == nil)
        try runCoreCheck(tag: "hy2-no-obfs-direct", configData: hy2DirectBytes)

        TidewayNodeEditorSheet.normalizeDraftForSave(&hy2Loaded)
        #expect(hy2Loaded.obfsPassword == "")
        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: hy2Loaded, addToDefaultGroup: false)
        let hy2SavedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let hy2JSON = try #require(try JSONSerialization.jsonObject(with: hy2SavedBytes) as? [String: Any])
        let hy2Outbounds = try #require(hy2JSON["outbounds"] as? [[String: Any]])
        let hy2Node = try #require(hy2Outbounds.first(where: { ($0["tag"] as? String) == "Node-HY2" }))
        #expect(hy2Node["obfs"] == nil)
        try runCoreCheck(tag: "hy2-no-obfs", configData: hy2SavedBytes)
    }

    @Test("TidewayNodeEditorSheet edit-mode save preserves all valid Shadowsocks ciphers, Hysteria2 gecko obfs, and Snell v4 none while cross-protocol switch still resets")
    @MainActor
    func nodeEditorEditModePreservationVsProtocolSwitchSanitization() async throws {
        // 1. Same-protocol edit / normalizeDraftForSave preserves all 18 Shadowsocks ciphers (including "aes-128-cfb" and "none")
        for ssCipher in ["aes-128-cfb", "none", "aes-192-gcm", "xchacha20-ietf-poly1305", "rc4-md5"] {
            var draft = TidewayProxyNodeDraft()
            draft.proto = .shadowsocks
            draft.method = ssCipher
            draft.password = "plain-password"
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: .shadowsocks, from: .shadowsocks, isNew: false)
            TidewayNodeEditorSheet.normalizeDraftForSave(&draft)
            #expect(draft.method == ssCipher, "Expected edit-mode preservation for \(ssCipher)")
        }

        // 2. Explicit cross-protocol switch .vmess -> .shadowsocks still resets VMess-crossover ciphers
        for crossoverCipher in ["chacha20-poly1305", "auto", "zero", "aes-128-cfb", "none"] {
            var switchDraft = TidewayProxyNodeDraft()
            switchDraft.proto = .vmess
            switchDraft.method = crossoverCipher
            switchDraft.proto = .shadowsocks
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &switchDraft, for: .shadowsocks, from: .vmess, isNew: false)
            #expect(switchDraft.method == "2022-blake3-aes-128-gcm", "Expected reset on .vmess -> .shadowsocks for \(crossoverCipher)")
        }

        // 3. Hysteria2 "gecko" preserved on edit-mode save, cleared when switching away or disabling obfs
        var geckoSwitchDraft = TidewayProxyNodeDraft()
        geckoSwitchDraft.proto = .hysteria2
        geckoSwitchDraft.obfsMode = "gecko"
        geckoSwitchDraft.obfsPassword = "obfs-pw"
        TidewayNodeEditorSheet.normalizeDraftForSave(&geckoSwitchDraft)
        #expect(geckoSwitchDraft.obfsMode == "gecko")
        #expect(geckoSwitchDraft.obfsPassword == "obfs-pw")

        geckoSwitchDraft.proto = .snell
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &geckoSwitchDraft, for: .snell, from: .hysteria2, isNew: false)
        #expect(geckoSwitchDraft.obfsMode == "")
        #expect(geckoSwitchDraft.obfsPassword == "")
        geckoSwitchDraft.proto = .hysteria2
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &geckoSwitchDraft, for: .hysteria2, from: .snell, isNew: false)
        #expect(geckoSwitchDraft.obfsMode == "")
        #expect(geckoSwitchDraft.obfsPassword == "")

        // 4. End-to-end TidewayCSTModel.upsertProxyNode + NativeCoreWorker --mode check
        let dir = try TidewayAppTestHarness.makePrivateTempDir("edit-preserve-e2e")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = NativeAppWorkspace(dataRoot: dir)
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let workerPath = TidewayAppTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker")

        func runCoreCheck(tag: String, configData: Data) throws {
            let cfgURL = realDir.appendingPathComponent("\(tag).json")
            try configData.write(to: cfgURL)
            let proc = Process()
            proc.executableURL = workerPath
            proc.arguments = ["--mode", "check", "--config", cfgURL.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "NativeCoreWorker --mode check failed for \(tag): \(errText)")
        }

        // 4a. Existing .shadowsocks ("aes-128-cfb" and "none") + plaintext password edit-mode save
        for cipher in ["aes-128-cfb", "none"] {
            let ssInitial = #"""
            {
              "outbounds": [
                {
                  "type": "shadowsocks",
                  "tag": "SS-Existing",
                  "server": "ss.example.com",
                  "server_port": 8388,
                  "method": "\#(cipher)",
                  "password": "plain-password"
                },
                { "type": "direct", "tag": "DIRECT" }
              ],
              "route": { "final": "DIRECT", "rules": [] }
            }
            """#
            try await workspace.editor.load(
                bytes: Data(ssInitial.utf8),
                name: "ss-edit-\(cipher).jsonc",
                sourceOrigin: "headless-test",
                workspace: realDir,
                workDirectory: workDir
            )
            var loaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "SS-Existing" })?.draft)
            #expect(loaded.proto == .shadowsocks)
            #expect(loaded.method == cipher)
            loaded.tag = "SS-Renamed"
            TidewayNodeEditorSheet.normalizeDraftForSave(&loaded)
            #expect(loaded.method == cipher)

            try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: loaded, addToDefaultGroup: false)
            let savedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
            let json = try #require(try JSONSerialization.jsonObject(with: savedBytes) as? [String: Any])
            let outbounds = try #require(json["outbounds"] as? [[String: Any]])
            let node = try #require(outbounds.first(where: { ($0["tag"] as? String) == "SS-Renamed" }))
            #expect(node["method"] as? String == cipher)
            #expect(node["password"] as? String == "plain-password")
            try runCoreCheck(tag: "ss-edit-\(cipher)", configData: savedBytes)
        }

        // 4b. Existing .hysteria2 ("obfs": {"type": "gecko", "password": "obfs-pw"}) edit-mode save
        let hy2GeckoInitial = #"""
        {
          "outbounds": [
            {
              "type": "hysteria2",
              "tag": "HY2-Gecko",
              "server": "hy2.example.com",
              "server_port": 443,
              "password": "hy2-password",
              "obfs": {
                "type": "gecko",
                "password": "obfs-pw"
              },
              "tls": { "enabled": true }
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(hy2GeckoInitial.utf8),
            name: "hy2-gecko-edit.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        var hy2Loaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "HY2-Gecko" })?.draft)
        #expect(hy2Loaded.obfsMode == "gecko")
        #expect(hy2Loaded.obfsPassword == "obfs-pw")
        hy2Loaded.tag = "HY2-Gecko-Renamed"
        TidewayNodeEditorSheet.normalizeDraftForSave(&hy2Loaded)
        #expect(hy2Loaded.obfsMode == "gecko")
        #expect(hy2Loaded.obfsPassword == "obfs-pw")

        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: hy2Loaded, addToDefaultGroup: false)
        let hy2SavedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let hy2JSON = try #require(try JSONSerialization.jsonObject(with: hy2SavedBytes) as? [String: Any])
        let hy2Outbounds = try #require(hy2JSON["outbounds"] as? [[String: Any]])
        let hy2Node = try #require(hy2Outbounds.first(where: { ($0["tag"] as? String) == "HY2-Gecko-Renamed" }))
        let obfsObj = try #require(hy2Node["obfs"] as? [String: Any])
        #expect(obfsObj["type"] as? String == "gecko")
        #expect(obfsObj["password"] as? String == "obfs-pw")
        try runCoreCheck(tag: "hy2-gecko-edit", configData: hy2SavedBytes)

        // 4c. Existing .snell v4 ("obfs_mode": "none") edit-mode save & v4 -> v6 version switch reset
        let snellInitial = #"""
        {
          "outbounds": [
            {
              "type": "snell",
              "tag": "Snell-V4",
              "version": 4,
              "server": "snell.example.com",
              "server_port": 6160,
              "psk": "snell-psk-secret",
              "obfs_mode": "none"
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(snellInitial.utf8),
            name: "snell-v4-edit.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        var snellLoaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "Snell-V4" })?.draft)
        #expect(snellLoaded.snellVersion == 4)
        #expect(snellLoaded.obfsMode == "none")
        snellLoaded.tag = "Snell-V4-Renamed"
        TidewayNodeEditorSheet.normalizeDraftForSave(&snellLoaded)
        #expect(snellLoaded.obfsMode == "none")

        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: snellLoaded, addToDefaultGroup: false)
        let snellSavedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let snellJSON = try #require(try JSONSerialization.jsonObject(with: snellSavedBytes) as? [String: Any])
        let snellOutbounds = try #require(snellJSON["outbounds"] as? [[String: Any]])
        let snellNode = try #require(snellOutbounds.first(where: { ($0["tag"] as? String) == "Snell-V4-Renamed" }))
        #expect(snellNode["obfs_mode"] as? String == "none")
        try runCoreCheck(tag: "snell-v4-edit", configData: snellSavedBytes)

        snellLoaded.snellVersion = 6
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &snellLoaded, for: .snell)
        #expect(snellLoaded.obfsMode == "")
    }

    @Test("TidewayNodeEditorSheet clears tcpFastOpen for .anytls on switch/sanitize/save while preserving it on other protocols")
    @MainActor
    func nodeEditorClearsTCPFastOpenForAnyTLS() async throws {
        // 1. Protocol switch .http (tcpFastOpen = true) -> .trojan preserves tcpFastOpen; -> .anytls clears it
        var trojanDraft = TidewayProxyNodeDraft()
        trojanDraft.proto = .http
        trojanDraft.tcpFastOpen = true
        trojanDraft.proto = .trojan
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &trojanDraft, for: .trojan, from: .http, isNew: false)
        TidewayNodeEditorSheet.normalizeDraftForSave(&trojanDraft)
        #expect(trojanDraft.tcpFastOpen == true)

        var anytlsDraft = TidewayProxyNodeDraft()
        anytlsDraft.proto = .http
        anytlsDraft.tcpFastOpen = true
        anytlsDraft.proto = .anytls
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &anytlsDraft, for: .anytls, from: .http, isNew: false)
        #expect(anytlsDraft.tcpFastOpen == false)

        // 2. Direct sanitizeIncompatibleProtocolFields & normalizeDraftForSave clear tcpFastOpen for .anytls
        anytlsDraft.tcpFastOpen = true
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &anytlsDraft, for: .anytls)
        #expect(anytlsDraft.tcpFastOpen == false)

        anytlsDraft.tcpFastOpen = true
        TidewayNodeEditorSheet.normalizeDraftForSave(&anytlsDraft)
        #expect(anytlsDraft.tcpFastOpen == false)

        // 3. End-to-end load .http (tcp_fast_open: true) -> switch to .anytls -> upsertProxyNode -> sing-box check & NativeCoreWorker check
        let dir = try TidewayAppTestHarness.makePrivateTempDir("anytls-tfo-e2e")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = NativeAppWorkspace(dataRoot: dir)
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let httpInitial = #"""
        {
          "outbounds": [
            {
              "type": "http",
              "tag": "Node-TFO",
              "server": "http.example.com",
              "server_port": 443,
              "tcp_fast_open": true,
              "udp_fragment": true
            },
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT", "rules": [] }
        }
        """#
        try await workspace.editor.load(
            bytes: Data(httpInitial.utf8),
            name: "http-to-anytls-tfo.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )

        var loaded = try #require(TidewayCSTModel.inspect(workspace.editor).nodes.first(where: { $0.tag == "Node-TFO" })?.draft)
        #expect(loaded.proto == .http)
        #expect(loaded.tcpFastOpen == true)

        loaded.proto = .anytls
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &loaded, for: .anytls, from: .http, isNew: false)
        loaded.password = "anytls-secret-password"
        TidewayNodeEditorSheet.normalizeDraftForSave(&loaded)
        #expect(loaded.tcpFastOpen == false)
        #expect(loaded.tlsEnabled == true)

        try await TidewayCSTModel.upsertProxyNode(workspace.editor, draft: loaded, addToDefaultGroup: false)
        let savedBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let json = try #require(try JSONSerialization.jsonObject(with: savedBytes) as? [String: Any])
        let outbounds = try #require(json["outbounds"] as? [[String: Any]])
        let savedNode = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Node-TFO" }))
        #expect(savedNode["type"] as? String == "anytls")
        #expect(savedNode["tcp_fast_open"] == nil)
        #expect(savedNode["udp_fragment"] as? Bool == true)

        let cfgURL = realDir.appendingPathComponent("http-to-anytls.json")
        try savedBytes.write(to: cfgURL)

        for (name, binary, args) in [
            ("NativeCoreWorker", TidewayAppTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"), ["--mode", "check", "--config", cfgURL.path]),
            ("sing-box", TidewayAppTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box"), ["check", "-c", cfgURL.path])
        ] {
            let proc = Process()
            proc.executableURL = binary
            proc.arguments = args
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "\(name) check failed for HTTP(TFO)->AnyTLS: \(errText)")
        }
    }

    @Test("NativeModuleParser.analyze blocks unquoted rule/script injection, recursive placeholders, and NUL while preserving JSON and valid URLs")
    func nativeModuleParserContextAwareParameterGuards() throws {
        // 1. Unquoted [Rule] policy hijack must throw
        let ruleHijackModule = #"""
        #!name=Rule Hijack Guard
        #!arguments=cidr:10.0.0.0/8
        [Rule]
        IP-CIDR,{{{cidr}}},Proxy,no-resolve
        """#
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(
                Data(ruleHijackModule.utf8),
                arguments: ["cidr": "10.0.0.0/8,DIRECT,no-resolve //"]
            )
        }

        // 2. Unquoted [Script] option injection must throw
        let scriptInjectModule = #"""
        #!name=Script Option Guard
        #!arguments=url:https://example.com/a.js
        [Script]
        s = type=generic,script-path={{{url}}}
        """#
        for badUnquoted in [
            "https://example.com/a.js,engine=webview",
            "https://example.com/a.js=bad",
            "https://example.com/a.js b",
            #"https://example.com/"a".js"#,
            "https://example.com/'a'.js",
            #"https://example.com/a\b.js"#,
            "https://example.com/a#frag",
            "https://example.com/a;semi",
            "//evil.example.com/a.js",
            "https://example.com/(a",
            "https://example.com/a)(b"
        ] {
            #expect(throws: NativeProductFailure.self, "Expected rejection for unquoted value: \(badUnquoted)") {
                _ = try NativeModuleParser.analyze(
                    Data(scriptInjectModule.utf8),
                    arguments: ["url": badUnquoted]
                )
            }
        }

        // 3. Split slash comment across literal "/" or adjacent placeholder must throw
        let splitSlashModule = #"""
        #!name=Split Slash Guard
        #!arguments=path:a
        [Script]
        s = type=generic,script-path= /{{{path}}}
        """#
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(Data(splitSlashModule.utf8), arguments: ["path": "/comment"])
        }
        let adjacentSlashModule = #"""
        #!name=Adjacent Slash Guard
        #!arguments=a:x,b:y
        [Script]
        s = type=generic,script-path= {{{a}}}{{{b}}}
        """#
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(Data(adjacentSlashModule.utf8), arguments: ["a": "/", "b": "/comment"])
        }

        // 4. Recursive {{{...}}}, NUL byte, and newlines unconditionally throw (both supplied and default)
        let quotedScriptModule = #"""
        #!name=Quoted Guard
        #!arguments=tokens:""
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument="{{{tokens}}}"
        """#
        for forbidden in ["{{{other}}}", "a\0b", "a\nb", "a\r\nb"] {
            #expect(throws: NativeProductFailure.self, "Expected rejection for forbidden argument: \(forbidden)") {
                _ = try NativeModuleParser.analyze(Data(quotedScriptModule.utf8), arguments: ["tokens": forbidden])
            }
        }
        let recursiveDefaultModule = #"""
        #!name=Recursive Default
        #!arguments=a:"{{{b}}}",b:ok
        [Rule]
        DOMAIN,{{{a}}},DIRECT
        """#
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(Data(recursiveDefaultModule.utf8), arguments: [:])
        }

        // 5. Valid JSON defaults, runtime JSON, and quoted breakout escape round-trip cleanly
        let jsonDefaultModule = #"""
        #!name=JSON Default
        #!arguments=cfg:"{\"a\":1}"
        [Script]
        s = type=generic,script-path=https://example.com/a.js,argument="{{{cfg}}}"
        """#
        let jsonDefaultAnalysis = try NativeModuleParser.analyze(Data(jsonDefaultModule.utf8), arguments: [:])
        #expect(jsonDefaultAnalysis.parameters["cfg"] == #"{"a":1}"#)
        #expect(jsonDefaultAnalysis.scripts.first?.options["argument"] == #"{"a":1}"#)

        let runtimeJSONAnalysis = try NativeModuleParser.analyze(
            Data(quotedScriptModule.utf8),
            arguments: ["tokens": #"{"k":"v"}"#]
        )
        #expect(runtimeJSONAnalysis.scripts.first?.options["argument"] == #"{"k":"v"}"#)

        let quotedBreakoutAnalysis = try NativeModuleParser.analyze(
            Data(quotedScriptModule.utf8),
            arguments: ["tokens": #"a",engine="webview"#]
        )
        #expect(quotedBreakoutAnalysis.scripts.first?.options["engine"] == nil)
        #expect(quotedBreakoutAnalysis.scripts.first?.options["argument"] == #"a",engine="webview"#)
        #expect(quotedBreakoutAnalysis.canEnable)

        // 6. Valid unquoted https:// URL default & po0fw-style module succeed cleanly
        let validURLAnalysis = try NativeModuleParser.analyze(Data(scriptInjectModule.utf8), arguments: [:])
        #expect(validURLAnalysis.parameters["url"] == "https://example.com/a.js")
        #expect(validURLAnalysis.scripts.first?.options["script-path"] == "https://example.com/a.js")
        #expect(validURLAnalysis.canEnable)

        let po0fwModule = #"""
        #!name=po0 防火墙自动加白
        #!arguments=tokens:""
        [Rule]
        IP-CIDR,124.221.69.228/32,DIRECT,no-resolve
        [Script]
        po0-fw-panel = type=generic,script-path=https://raw.githubusercontent.com/reallinzc/po0fw/main/scripts/po0-firewall-whitelist.js,timeout=60,argument="tokens={{{tokens}}}"
        """#
        let po0Analysis = try NativeModuleParser.analyze(
            Data(po0fwModule.utf8),
            arguments: ["tokens": "pgnfw_1@0,pgnfw_2@1"]
        )
        #expect(po0Analysis.canEnable)
        #expect(po0Analysis.scripts.first?.options["argument"] == "tokens=pgnfw_1@0,pgnfw_2@1")
    }

    @Test("TidewayConnectionsPage.saturatingAdd never traps and TidewayProcessIconResolver caps cache entries")
    @MainActor
    func connectionsSaturatingAddAndIconCacheCap() {
        #expect(TidewayConnectionsPage.saturatingAdd(UInt64.max, 1) == UInt64.max)
        #expect(TidewayConnectionsPage.saturatingAdd(UInt64.max / 2 + 10, UInt64.max / 2 + 10) == UInt64.max)
        #expect(TidewayConnectionsPage.saturatingAdd(120, 380) == 500)

        let resolver = TidewayProcessIconResolver(maxCacheEntries: 4)
        for idx in 0..<6 {
            _ = resolver.resolve(
                processPath: "/usr/local/bin/headless-tool-\(idx)",
                userID: 501,
                userName: "mac",
                packages: []
            )
        }
        #expect(resolver.cachedEntryCount <= 4)
    }

    @Test("TidewayConfigCoordinator syncRuntimeMetrics flushes on engine stop, resetTrafficStats persists rebase, and saveRule surfaces errors")
    @MainActor
    func coordinatorStopFlushResetRebaseAndSaveRuleErrorPropagation() async throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("coord")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = NativeAppWorkspace(dataRoot: dir)
        let coordinator = workspace.tideway
        let store = try #require(coordinator.trafficStatsStore)

        // 1. Prime initial persisted flush so subsequent ingest within debounce stays dirty in memory,
        // then simulate engine stopping -> syncRuntimeMetrics() must flush debounced bytes!
        let conn0 = TidewayAppTestHarness.makeConnection(id: "c-stop-0", uplink: 40, downlink: 60)
        coordinator.ingestConnectionsSynchronously([conn0])
        for _ in 0..<40 {
            if let probe = try? TidewayTrafficStatsStore(dataRoot: dir),
               probe.snapshot(window: .cumulative).totalBytes == 100 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let conn1 = TidewayAppTestHarness.makeConnection(id: "c-stop-1", uplink: 400, downlink: 800)
        coordinator.ingestConnectionsSynchronously([conn1])
        let beforeStopFlush = try TidewayTrafficStatsStore(dataRoot: dir)
        #expect(beforeStopFlush.snapshot(window: .cumulative).totalBytes == 100)

        coordinator.wasEngineRunningForStats = true
        #expect(!coordinator.isEngineRunning)
        coordinator.syncRuntimeMetrics()
        #expect(!coordinator.wasEngineRunningForStats)

        let reloadedAfterStop = try TidewayTrafficStatsStore(dataRoot: dir)
        #expect(reloadedAfterStop.snapshot(window: .cumulative).totalBytes == 1300)

        // 2. resetTrafficStats persists reset and clears coordinator snapshot
        coordinator.resetTrafficStats()
        #expect(coordinator.statsSnapshot.totalBytes == 0)
        let reloadedAfterReset = try TidewayTrafficStatsStore(dataRoot: dir)
        #expect(reloadedAfterReset.snapshot(window: .cumulative).totalBytes == 0)
        #expect(store.snapshot(window: .cumulative).totalBytes == 0)

        // With active connection rebased at reset, reload on same sessionID does not resurrect bytes
        let sample1 = TidewayConfigCoordinator.trafficSample(from: conn1)
        try store.ingest(sessionID: coordinator.activeStatsSessionID, connections: [sample1], flushImmediately: true)
        try store.reset(activeConnections: [sample1], activeSessionID: coordinator.activeStatsSessionID)
        let reloadedRebased = try TidewayTrafficStatsStore(dataRoot: dir)
        #expect(try !reloadedRebased.ingest(sessionID: coordinator.activeStatsSessionID, connections: [sample1], flushImmediately: true))
        #expect(reloadedRebased.snapshot(window: .cumulative).totalBytes == 0)

        // 3. saveRule returns error message instead of swallowing failure when mixed PROCESS-NAME is invalid
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await workspace.editor.load(
            bytes: Data(#"{"outbounds":[{"type":"direct","tag":"DIRECT"}],"route":{"final":"DIRECT","rules":[]}}"#.utf8),
            name: "headless.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )

        var badRule = TidewayRuleDraft()
        badRule.kind = .processName
        badRule.matchValue = "curl, /Applications/Safari.app/"
        badRule.targetPolicy = "DIRECT"
        let err = await coordinator.saveRule(badRule)
        #expect(err != nil)
        #expect(coordinator.bannerMessage != nil)
    }

    @Test("R7-Bug2: TidewayImport VMess switched to Aether and HTTP strips alter_id/network and passes sing-box check")
    @MainActor
    func r7TidewayImportVMessProtocolSwitch() async throws {
        let tidewayText = """
        [General]
        loglevel = notify
        dns-server = system

        [Proxy]
        MyVMess = vmess, example.com, 443, username=11111111-2222-3333-4444-555555555555, vmess-aead=true, tls=true

        [Proxy Group]
        Proxy = select, MyVMess, DIRECT

        [Rule]
        FINAL,Proxy
        """
        let vault = MemoryVault()
        let tidewayDoc = try TidewayDocument(tidewayText, source: "vmess-import.conf")
        let importedTideway = try TidewayImport.convert(tidewayDoc, vault: vault)
        #expect(importedTideway.report.canApply)

        let dir = try TidewayAppTestHarness.makePrivateTempDir("r7-vmess-switch")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let singBoxBin = TidewayAppTestHarness.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        func runSingBoxCheck(_ name: String, data: Data) throws {
            let cfgURL = realDir.appendingPathComponent("\(name).json")
            try data.write(to: cfgURL)
            let proc = Process()
            proc.executableURL = singBoxBin
            proc.arguments = ["check", "-c", cfgURL.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "sing-box check failed for \(name): \(errText)")
        }

        for (targetProto, label) in [(TidewayNodeProtocol.aether, "aether"), (.http, "http")] {
            let ws = NativeAppWorkspace(dataRoot: realDir.appendingPathComponent(label, isDirectory: true))
            try await ws.editor.load(
                bytes: importedTideway.bytes,
                name: "\(label).jsonc",
                sourceOrigin: "headless-test",
                workspace: realDir,
                workDirectory: workDir
            )
            var draft = try #require(TidewayCSTModel.inspect(ws.editor).nodes.first { $0.tag == "MyVMess" }?.draft)
            draft.proto = targetProto
            TidewayNodeEditorSheet.applyProtocolDefaults(to: &draft, for: targetProto, isNew: false)
            if targetProto == .aether {
                draft.password = Data(repeating: 0x22, count: 32).base64EncodedString()
                draft.aetherCipher = "auto"
            }
            TidewayNodeEditorSheet.normalizeDraftForSave(&draft)
            try await TidewayCSTModel.upsertProxyNode(ws.editor, draft: draft, addToDefaultGroup: false)
            let outBytes = try ws.editor.serializedNative(try ws.editor.rootReference())
            try runSingBoxCheck("imported-vmess-\(label)", data: outBytes)
        }
    }

    @Test("R7-Bug6: NativeModuleParser rejects parameter interpolation inside prefix, inline, and directive #!REQUIREMENT / //!REQUIREMENT")
    func r7RequirementInjectionGuard() throws {
        let prefixInjectMod = """
        #!name=Bypass1
        #!arguments=dev:"safe"
        [Rule]
        #!REQUIREMENT "DEVICE_NAME = '{{{dev}}}'" DOMAIN,evil1.example,DIRECT
        """
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(
                Data(prefixInjectMod.utf8),
                arguments: ["dev": "x' || '1'='1"]
            )
        }

        let inlineInjectMod = """
        #!name=Bypass2
        #!arguments=sys:"macOS"
        [Rule]
        DOMAIN,evil2.example,DIRECT #!REQUIREMENT SYSTEM = '{{{sys}}}'
        """
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(
                Data(inlineInjectMod.utf8),
                arguments: ["sys": "iOS' || '1'='1"]
            )
        }

        let inlineSlashInjectMod = """
        #!name=Bypass3
        #!arguments=sys:"macOS"
        [Rule]
        DOMAIN,evil3.example,DIRECT //!REQUIREMENT SYSTEM = '{{{sys}}}'
        """
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(
                Data(inlineSlashInjectMod.utf8),
                arguments: ["sys": "iOS' || '1'='1"]
            )
        }

        let directiveInjectMod = """
        #!name=Bypass4
        #!arguments=sys:"macOS"
        #!REQUIREMENT = SYSTEM = '{{{sys}}}'
        [Rule]
        DOMAIN,evil4.example,DIRECT
        """
        #expect(throws: NativeProductFailure.self) {
            _ = try NativeModuleParser.analyze(
                Data(directiveInjectMod.utf8),
                arguments: ["sys": "iOS' || '1'='1"]
            )
        }

        let legitimateReqMod = """
        #!name=LegitReq
        #!arguments=host:ok.example
        [Rule]
        #!REQUIREMENT "SYSTEM = 'macOS'" DOMAIN,{{{host}}},DIRECT
        """
        let legitAnalysis = try NativeModuleParser.analyze(Data(legitimateReqMod.utf8), arguments: [:])
        #expect(legitAnalysis.canEnable)
        #expect(legitAnalysis.entries.map(\.text) == ["DOMAIN,ok.example,DIRECT"])
    }

    @Test("R7-Bug7: TidewayNodeEditorSheet.parseOptionalPositiveInt validates Hysteria2 up_mbps and down_mbps strictly")
    @MainActor
    func r7Hysteria2MbpsValidation() {
        #expect(TidewayNodeEditorSheet.parseOptionalPositiveInt("100m", label: "up_mbps").error != nil)
        #expect(TidewayNodeEditorSheet.parseOptionalPositiveInt("-5", label: "down_mbps").error != nil)
        #expect(TidewayNodeEditorSheet.parseOptionalPositiveInt("0", label: "up_mbps").error != nil)
        #expect(TidewayNodeEditorSheet.parseOptionalPositiveInt("99999999999999999999999", label: "up_mbps").error != nil)
        let emptyMbps = TidewayNodeEditorSheet.parseOptionalPositiveInt("  ", label: "up_mbps")
        #expect(emptyMbps.error == nil && emptyMbps.value == nil)
        let validMbps = TidewayNodeEditorSheet.parseOptionalPositiveInt(" 100 ", label: "up_mbps")
        #expect(validMbps.error == nil && validMbps.value == 100)
    }

    @Test("R7-Bug8: TidewayConnectionsPage.groupConnections saturates UInt64.max + 1 without wrapping to 0")
    @MainActor
    func r7GroupedConnectionsUInt64Saturation() throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("r7-conn-group")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)

        let connWorkspace = NativeAppWorkspace(dataRoot: realDir)
        let coordinator = connWorkspace.tideway
        coordinator.connectionsFilter.sortOrder = .uploadBytesDesc
        var maxConn1 = TidewayAppTestHarness.makeConnection(
            id: "c-max-1",
            uplink: UInt64.max,
            downlink: UInt64.max,
            domain: "alpha.example"
        )
        maxConn1.processPath = "/Applications/Alpha.app/Contents/MacOS/Alpha"
        maxConn1.userID = 501
        var maxConn2 = TidewayAppTestHarness.makeConnection(
            id: "c-max-2",
            uplink: 1,
            downlink: 1,
            domain: "alpha.example"
        )
        maxConn2.processPath = "/Applications/Alpha.app/Contents/MacOS/Alpha"
        maxConn2.userID = 501
        var smallConn = TidewayAppTestHarness.makeConnection(
            id: "c-small",
            uplink: 500,
            downlink: 500,
            domain: "beta.example"
        )
        smallConn.processPath = "/Applications/Beta.app/Contents/MacOS/Beta"
        smallConn.userID = 501
        let sections = TidewayConnectionsPage.groupConnections(
            [smallConn, maxConn1, maxConn2],
            dimension: .process,
            isActive: true,
            tideway: coordinator
        )
        #expect(sections.count == 2)
        #expect(sections[0].title == "Alpha")
        #expect(sections[0].uploadBytes == UInt64.max)
        #expect(sections[0].downloadBytes == UInt64.max)
        #expect(sections[0].totalBytes == UInt64.max)
        #expect(sections[1].title == "Beta")
        #expect(sections[1].uploadBytes == 500)
    }

    @Test("R10: TidewayNodeEditorSheet & TidewayPolicyGroupEditorSheet enforce Reality uTLS/PK, SS2022 PSK, TUIC UUID, Snell v6 mode, and urltest interval")
    @MainActor
    func r10NodeAndGroupEditorValidationHardening() {
        let validRealityPK = Data(repeating: 0x5B, count: 32)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let validSS16 = Data(repeating: 0x11, count: 16).base64EncodedString()
        let validSS32 = Data(repeating: 0x22, count: 32).base64EncodedString()

        // 1. VLESS + Reality auto-defaults uTLS when switching to .vless with Reality ON, and validates both uTLS & 32B raw URL-safe PK
        var vlessDraft = TidewayProxyNodeDraft()
        vlessDraft.proto = .vless
        vlessDraft.tag = "VLESS-R"
        vlessDraft.server = "edge.example.com"
        vlessDraft.serverPort = 443
        vlessDraft.uuid = "11111111-2222-3333-4444-555555555555"
        vlessDraft.realityEnabled = true
        vlessDraft.realityPublicKey = validRealityPK
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) != nil) // empty utlsFingerprint rejected
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vlessDraft, for: .vless, from: .http, isNew: false)
        #expect(vlessDraft.utlsFingerprint == "chrome")
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) == nil)

        vlessDraft.realityPublicKey = ""
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) != nil)
        vlessDraft.realityPublicKey = Data(repeating: 0x5B, count: 32).base64EncodedString() // padded standard base64 rejected
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) != nil)

        // 2. Shadowsocks 2022 PSK validation
        var ssDraft = TidewayProxyNodeDraft()
        ssDraft.proto = .shadowsocks
        ssDraft.tag = "SS2022"
        ssDraft.server = "ss.example.com"
        ssDraft.serverPort = 8388
        ssDraft.method = "2022-blake3-aes-128-gcm"
        ssDraft.password = "plain-password"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(ssDraft) != nil)
        ssDraft.password = validSS16
        #expect(TidewayNodeEditorSheet.validateDraftForSave(ssDraft) == nil)
        ssDraft.method = "2022-blake3-chacha20-poly1305"
        ssDraft.password = "\(validSS32):\(validSS32)"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(ssDraft) != nil)
        ssDraft.password = validSS32
        #expect(TidewayNodeEditorSheet.validateDraftForSave(ssDraft) == nil)

        // 3. TUIC UUID validation
        var tuicDraft = TidewayProxyNodeDraft()
        tuicDraft.proto = .tuic
        tuicDraft.tag = "TUIC"
        tuicDraft.server = "tuic.example.com"
        tuicDraft.serverPort = 443
        tuicDraft.uuid = "not-a-uuid"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(tuicDraft) != nil)
        tuicDraft.uuid = "11111111-2222-3333-4444-555555555555"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(tuicDraft) == nil)

        // 4. Snell v6 strips whitespace-padded v4 modes and keeps v6 modes
        var snellDraft = TidewayProxyNodeDraft()
        snellDraft.proto = .snell
        snellDraft.snellVersion = 6
        snellDraft.obfsMode = " http "
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &snellDraft, for: .snell)
        #expect(snellDraft.obfsMode == "")
        snellDraft.obfsMode = " unsafe-raw "
        TidewayNodeEditorSheet.sanitizeIncompatibleProtocolFields(in: &snellDraft, for: .snell)
        #expect(snellDraft.obfsMode == "unsafe-raw")

        // 5. TidewayPolicyGroupEditorSheet urltest interval validation
        var groupDraft = TidewayPolicyGroupDraft()
        groupDraft.tag = "Auto"
        groupDraft.kind = .urltest
        groupDraft.members = ["DIRECT"]
        groupDraft.interval = "bad-duration"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.interval = "-5s"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.interval = "0s"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.interval = ""
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) == nil)
        groupDraft.interval = "300s"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) == nil)
    }

    @Test("R11: TidewayPolicyGroupEditorSheet, TidewayNodeEditorSheet & TidewayConfigCoordinator enforce idle_timeout, tolerance, node fields & clean rollback")
    @MainActor
    func r11EditorAndCoordinatorValidationHardening() async throws {
        let validWGPriv = Data(repeating: 0x41, count: 32).base64EncodedString()
        let validWGPub = Data(repeating: 0x42, count: 32).base64EncodedString()
        let validRealityPK = Data(repeating: 0x5C, count: 32)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        // 1. TidewayPolicyGroupEditorSheet validates urltest interval <= idle_timeout and tolerance 0...65535
        var groupDraft = TidewayPolicyGroupDraft()
        groupDraft.tag = "Auto"
        groupDraft.kind = .urltest
        groupDraft.members = ["DIRECT"]
        groupDraft.interval = "31m"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.interval = "10m"
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft, existingIdleTimeout: "5m") != nil)
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft, existingIdleTimeout: "30m") == nil)

        groupDraft.interval = "5m"
        groupDraft.tolerance = -1
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.tolerance = 70000
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) != nil)
        groupDraft.tolerance = 65535
        #expect(TidewayPolicyGroupEditorSheet.validateDraftForSave(groupDraft) == nil)

        // 2. TidewayNodeEditorSheet validates WireGuard keys/CIDR, SS cipher, HY2 obfs, Reality uTLS, Snell psk, VMess/VLESS uuid
        var wgDraft = TidewayProxyNodeDraft()
        wgDraft.proto = .wireguard
        wgDraft.tag = "WG"
        wgDraft.server = "wg.example.com"
        wgDraft.serverPort = 51820
        wgDraft.wgLocalAddress = "not-a-cidr"
        wgDraft.wgPrivateKey = validWGPriv
        wgDraft.wgPeerPublicKey = validWGPub
        #expect(TidewayNodeEditorSheet.validateDraftForSave(wgDraft) != nil)
        wgDraft.wgLocalAddress = "10.0.0.2/32"
        wgDraft.wgPrivateKey = "bad-key"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(wgDraft) != nil)
        wgDraft.wgPrivateKey = validWGPriv
        #expect(TidewayNodeEditorSheet.validateDraftForSave(wgDraft) == nil)

        var ssDraft = TidewayProxyNodeDraft()
        ssDraft.proto = .shadowsocks
        ssDraft.tag = "SS"
        ssDraft.server = "ss.example.com"
        ssDraft.serverPort = 8388
        ssDraft.method = "chacha20-poly1305"
        ssDraft.password = "pw"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(ssDraft) != nil)

        var hy2Draft = TidewayProxyNodeDraft()
        hy2Draft.proto = .hysteria2
        hy2Draft.tag = "HY2"
        hy2Draft.server = "hy2.example.com"
        hy2Draft.serverPort = 443
        hy2Draft.password = "pw"
        hy2Draft.obfsMode = "bogus"
        hy2Draft.obfsPassword = "obfs"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(hy2Draft) != nil)
        hy2Draft.obfsMode = "salamander"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(hy2Draft) == nil)

        var vlessDraft = TidewayProxyNodeDraft()
        vlessDraft.proto = .vless
        vlessDraft.tag = "VLESS"
        vlessDraft.server = "vless.example.com"
        vlessDraft.serverPort = 443
        vlessDraft.uuid = ""
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) != nil)
        vlessDraft.uuid = "11111111-2222-3333-4444-555555555555"
        vlessDraft.realityEnabled = true
        vlessDraft.realityPublicKey = validRealityPK
        vlessDraft.utlsFingerprint = "bogus-fp"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) != nil)
        vlessDraft.utlsFingerprint = "chrome"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vlessDraft) == nil)

        var vmessDraft = TidewayProxyNodeDraft()
        vmessDraft.proto = .vmess
        vmessDraft.tag = "VMess"
        vmessDraft.server = "vmess.example.com"
        vmessDraft.serverPort = 443
        vmessDraft.uuid = ""
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vmessDraft) != nil)
        vmessDraft.uuid = "11111111-2222-3333-4444-555555555555"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vmessDraft) == nil)

        var snellDraft = TidewayProxyNodeDraft()
        snellDraft.proto = .snell
        snellDraft.tag = "Snell"
        snellDraft.server = "snell.example.com"
        snellDraft.serverPort = 6160
        snellDraft.psk = ""
        #expect(TidewayNodeEditorSheet.validateDraftForSave(snellDraft) != nil)
        snellDraft.psk = "snell-psk"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(snellDraft) == nil)

        // 3. TidewayConfigCoordinator rejects invalid edits without mutating committed document or leaving dirty draft
        let dir = try TidewayAppTestHarness.makePrivateTempDir("r11-coord-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }
        let workspace = NativeAppWorkspace(dataRoot: dir)
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await workspace.editor.load(
            bytes: Data(#"{"outbounds":[{"type":"direct","tag":"DIRECT"}],"route":{"final":"DIRECT","rules":[]}}"#.utf8),
            name: "r11-coord.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        try await workspace.editor.save()
        let savedIDBefore = try #require(workspace.editor.dataSavedVersionID)
        let savedBytesBefore = try workspace.editor.serializedNative(try workspace.editor.rootReference())

        let coordinator = workspace.tideway
        await coordinator.saveProxyNode(snellDraft.withEmptyPSK())
        #expect(coordinator.bannerMessage != nil)
        let snellUnsaved = workspace.editor.hasUnsavedWorkspaceState
        let snellSavedID = workspace.editor.dataSavedVersionID
        let snellBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        #expect(!snellUnsaved)
        #expect(snellSavedID == savedIDBefore)
        #expect(snellBytes == savedBytesBefore)

        var badGroup = TidewayPolicyGroupDraft()
        badGroup.tag = "Bad31m"
        badGroup.kind = .urltest
        badGroup.members = ["DIRECT"]
        badGroup.interval = "31m"
        await coordinator.savePolicyGroup(badGroup)
        #expect(coordinator.bannerMessage != nil)
        let groupUnsaved = workspace.editor.hasUnsavedWorkspaceState
        let groupSavedID = workspace.editor.dataSavedVersionID
        let groupBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        #expect(!groupUnsaved)
        #expect(groupSavedID == savedIDBefore)
        #expect(groupBytes == savedBytesBefore)
    }

    @Test("R12: TidewayConfigCoordinator.setOutboundMode, selectNodeInGroup & deleteProxyNode leave zero dirty draft and keep subscriptions in sync on failure")
    @MainActor
    func r12CoordinatorModeSelectAndDeleteRollback() async throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("r12-coord-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)
        let workDir = realDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let workspace = NativeAppWorkspace(dataRoot: realDir)
        try await workspace.editor.load(
            bytes: Data(#"{"outbounds":[{"type":"direct","tag":"DIRECT"},{"type":"selector","tag":"Proxy","outbounds":["DIRECT"],"default":"DIRECT"}],"route":{"final":"Proxy","rules":[]}}"#.utf8),
            name: "r12-coord.jsonc",
            sourceOrigin: "headless-test",
            workspace: realDir,
            workDirectory: workDir
        )
        try await workspace.editor.save()

        let coordinator = workspace.tideway

        // 1. setOutboundMode("") on minimal config without /experimental/clash_api rejects without dirty draft or CST mutation
        let bytesBeforeMode = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        let idBeforeMode = try #require(workspace.editor.dataSavedVersionID)
        await coordinator.setOutboundMode("")
        #expect(coordinator.bannerMessage != nil)
        let modeUnsaved = workspace.editor.hasUnsavedWorkspaceState
        let modeSavedID = workspace.editor.dataSavedVersionID
        let modeBytes = try workspace.editor.serializedNative(try workspace.editor.rootReference())
        #expect(!modeUnsaved)
        #expect(modeSavedID == idBeforeMode)
        #expect(modeBytes == bytesBeforeMode)

        // 2. Start a full workspace (with activeDocument) and add a managed subscription node to test selectNodeInGroup & deleteProxyNode rollback
        let fullDir = realDir.appendingPathComponent("full-ws", isDirectory: true)
        try FileManager.default.createDirectory(at: fullDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fullWorkspace = NativeAppWorkspace(dataRoot: fullDir)
        await fullWorkspace.start()
        try await fullWorkspace.save()
        let fullCoordinator = fullWorkspace.tideway

        let subFile = realDir.appendingPathComponent("sub.json")
        try Data(#"{"outbounds":[{"type":"socks","tag":"SubNode","server":"127.0.0.1","server_port":1080}]}"#.utf8).write(to: subFile)
        await fullCoordinator.addOrUpdateSubscription(name: "LocalSub", urlOrPath: subFile.path)
        #expect(fullCoordinator.projection.nodes.contains { $0.tag == "SubNode" })
        #expect(fullCoordinator.managedSubscriptions.first?.nodeTags.contains("SubNode") == true)
        let afterSubUnsaved = fullWorkspace.editor.hasUnsavedWorkspaceState
        #expect(!afterSubUnsaved)

        let resolvedDocID = fullWorkspace.activeDocument?.id ?? fullWorkspace.editor.snapshot?.revision.documentID
        let docID = try #require(resolvedDocID)
        let subStoreURL = fullDir.appendingPathComponent("tideway-subscriptions-\(docID.uuidString).json")
        let subJSONBefore = try Data(contentsOf: subStoreURL)

        // 3. Force syncAndReload failure via enabled overlay layer with an invalid patch pointer (saved cleanly as baseline)
        try fullWorkspace.overlays.createLayer()
        let overlayLayerID = try #require(fullWorkspace.overlays.selectedID)
        var overlayWithBlocker = fullWorkspace.editor.editableOverlayState
        if let idx = overlayWithBlocker.layers.firstIndex(where: { $0.id == overlayLayerID }) {
            overlayWithBlocker.layers[idx].enabled = true
            overlayWithBlocker.layers[idx].patches.append(
                NativeEditableOverlayPatch(
                    id: UUID(),
                    action: .replaceValue,
                    pointer: "/nonexistent/blocker_path",
                    keyToken: nil,
                    payload: Data("123".utf8)
                )
            )
            try fullWorkspace.editor.installOverlayState(overlayWithBlocker)
        }
        try await fullWorkspace.save()
        let committedBytesBeforeFailure = try fullWorkspace.editor.serializedNative(try fullWorkspace.editor.rootReference())
        let defaultBeforeFailure = fullCoordinator.projection.policyGroups.first { $0.tag == "Proxy" }?.defaultMember ?? "DIRECT"

        // 3a. selectNodeInGroup rollback leaves zero dirty draft and keeps defaultMember unchanged
        fullCoordinator.bannerMessage = nil
        await fullCoordinator.selectNodeInGroup(groupTag: "Proxy", memberTag: "SubNode")
        #expect(fullCoordinator.bannerMessage != nil)
        let selectFailUnsaved = fullWorkspace.editor.hasUnsavedWorkspaceState
        let selectFailBytes = try fullWorkspace.editor.serializedNative(try fullWorkspace.editor.rootReference())
        #expect(!selectFailUnsaved)
        #expect(fullCoordinator.projection.policyGroups.first { $0.tag == "Proxy" }?.defaultMember == defaultBeforeFailure)
        #expect(selectFailBytes == committedBytesBeforeFailure)

        // 3b. deleteProxyNode rollback leaves zero dirty draft, keeps SubNode in CST, and keeps managedSubscriptions untouched
        fullCoordinator.bannerMessage = nil
        await fullCoordinator.deleteProxyNode(tag: "SubNode")
        #expect(fullCoordinator.bannerMessage != nil)
        let deleteFailUnsaved = fullWorkspace.editor.hasUnsavedWorkspaceState
        let deleteFailBytes = try fullWorkspace.editor.serializedNative(try fullWorkspace.editor.rootReference())
        #expect(!deleteFailUnsaved)
        #expect(fullCoordinator.projection.nodes.contains { $0.tag == "SubNode" })
        #expect(fullCoordinator.managedSubscriptions.first?.nodeTags.contains("SubNode") == true)
        #expect(try Data(contentsOf: subStoreURL) == subJSONBefore)
        #expect(deleteFailBytes == committedBytesBeforeFailure)

        // 4. Re-disable overlays: valid selectNodeInGroup & deleteProxyNode succeed and persist
        try fullWorkspace.overlays.editLayer(overlayLayerID, enabled: false)
        try await fullWorkspace.save()
        fullCoordinator.bannerMessage = nil
        await fullCoordinator.selectNodeInGroup(groupTag: "Proxy", memberTag: "SubNode")
        #expect(fullCoordinator.bannerMessage == nil)
        let selectOkUnsaved = fullWorkspace.editor.hasUnsavedWorkspaceState
        #expect(!selectOkUnsaved)
        #expect(fullCoordinator.projection.policyGroups.first { $0.tag == "Proxy" }?.defaultMember == "SubNode")

        await fullCoordinator.deleteProxyNode(tag: "SubNode")
        #expect(fullCoordinator.bannerMessage == nil)
        let deleteOkUnsaved = fullWorkspace.editor.hasUnsavedWorkspaceState
        #expect(!deleteOkUnsaved)
        #expect(!fullCoordinator.projection.nodes.contains { $0.tag == "SubNode" })
        #expect(fullCoordinator.managedSubscriptions.first?.nodeTags.contains("SubNode") == false)

        await fullWorkspace.cancelActiveWorkForClose()
    }

    @Test("Workspace start() reopens saved document across APFS device shift and displayError formats NativeStoreFailure")
    @MainActor
    func r12AppReopensWorkspaceAcrossAPFSDeviceShift() async throws {
        let storeErrText = NativeProductEnvironment.displayError(
            NativeStoreFailure.integrityFailure("current identity/marker changed")
        )
        #expect(storeErrText.contains("current identity/marker changed"))
        #expect(!storeErrText.contains("NativeStoreFailure錯誤"))

        let dir = try TidewayAppTestHarness.makePrivateTempDir("r12-device-shift-app")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)

        let ws1 = NativeAppWorkspace(dataRoot: realDir)
        await ws1.start()
        #expect(ws1.failure == nil)
        try await ws1.save()
        let savedDocID = try #require(ws1.activeDocument?.id)
        let savedWorkSyncKnown = ws1.editor.workspaceWorkSyncKnown
        #expect(savedWorkSyncKnown)
        await ws1.cancelActiveWorkForClose()

        let docFolder = realDir.appendingPathComponent("documents/\(savedDocID.uuidString)", isDirectory: true)
        let fm = FileManager.default

        func shiftDeviceRecursive(_ value: Any) -> Any {
            if var dict = value as? [String: Any] {
                if let dev = dict["device"] as? UInt64 {
                    dict["device"] = dev ^ 4
                }
                for (k, v) in dict where k != "device" {
                    dict[k] = shiftDeviceRecursive(v)
                }
                return dict
            }
            if let array = value as? [Any] {
                return array.map { shiftDeviceRecursive($0) }
            }
            return value
        }

        if let enumerator = fm.enumerator(at: docFolder, includingPropertiesForKeys: [.isRegularFileKey]) {
            while let fileURL = enumerator.nextObject() as? URL {
                guard ["current-ready.json", "work-confirmed.json"].contains(fileURL.lastPathComponent)
                    || fileURL.path.contains("/sync-proofs/") && fileURL.pathExtension == "json" else { continue }
                let data = try Data(contentsOf: fileURL)
                let parsed = try JSONSerialization.jsonObject(with: data)
                let mutated = shiftDeviceRecursive(parsed)
                let encoded = try JSONSerialization.data(withJSONObject: mutated, options: [.sortedKeys, .withoutEscapingSlashes])
                #expect(chmod(fileURL.path, 0o600) == 0)
                try encoded.write(to: fileURL, options: .atomic)
                #expect(chmod(fileURL.path, 0o400) == 0)
            }
        }

        let ws2 = NativeAppWorkspace(dataRoot: realDir)
        await ws2.start()
        let reopenedFailure = ws2.failure
        let reopenedDocID = ws2.activeDocument?.id
        let reopenedWorkSyncKnown = ws2.editor.workspaceWorkSyncKnown
        #expect(reopenedFailure == nil)
        #expect(reopenedDocID == savedDocID)
        #expect(reopenedWorkSyncKnown)

        await ws2.cancelActiveWorkForClose()
    }

    @Test("Reopening or importing legacy profile without route.find_process auto-enables find_process while preserving explicit false")
    @MainActor
    func reopenAndSetFindProcessBackfillAndOptOutPreservation() async throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("legacy-fp-reopen")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)

        let legacyConfig = #"""
        // Legacy TUN-like profile missing find_process
        {
          "log": { "level": "info", "timestamp": true },
          "experimental": { "clash_api": { "default_mode": "Rule" } },
          "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false }],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": { "servers": [{ "type": "local", "tag": "system" }], "final": "system", "strategy": "prefer_ipv4" },
          "route": {
            "auto_detect_interface": true,
            "default_domain_resolver": "system",
            "final": "Proxy",
            "rules": []
          }
        }
        """#

        // Seed a saved document directly without find_process (simulating pre-v13 real-tun-e2e)
        let wsSeed = NativeAppWorkspace(dataRoot: realDir)
        await wsSeed.start()
        #expect(wsSeed.failure == nil)
        let docFile = realDir.appendingPathComponent("seed-legacy.jsonc")
        try Data(legacyConfig.utf8).write(to: docFile, options: .atomic)
        try await wsSeed.createAndActivateDocument(
            bytes: Data(legacyConfig.utf8),
            name: "real-tun-e2e-legacy",
            origin: docFile.path,
            workDirectory: realDir,
            autoSaveScaffolding: false
        )
        try await wsSeed.save()
        let savedID = try #require(wsSeed.activeDocument?.id)
        await wsSeed.cancelActiveWorkForClose()

        // Reopening via start() must backfill find_process: true cleanly with no unsaved draft
        let wsReopened = NativeAppWorkspace(dataRoot: realDir)
        await wsReopened.start()
        #expect(wsReopened.failure == nil)
        #expect(wsReopened.activeDocument?.id == savedID)
        #expect(!wsReopened.hasUnsavedState)
        #expect(wsReopened.tideway.projection.networkDNS.findProcess == true)

        let reopenedBytes = try #require(wsReopened.editor.snapshot?.source.bytes)
        let reopenedRoot = try #require(try JSONSerialization.jsonObject(with: JSONCDocument(reopenedBytes).jsonData()) as? [String: Any])
        #expect((reopenedRoot["route"] as? [String: Any])?["find_process"] as? Bool == true)
        #expect(String(decoding: reopenedBytes, as: UTF8.self).contains("Legacy TUN-like profile"))

        // Explicit opt-out via coordinator persists false and stays false on subsequent reopen
        await wsReopened.tideway.setFindProcess(false)
        #expect(wsReopened.tideway.projection.networkDNS.findProcess == false)
        await wsReopened.cancelActiveWorkForClose()

        let wsAfterOptOut = NativeAppWorkspace(dataRoot: realDir)
        await wsAfterOptOut.start()
        #expect(wsAfterOptOut.failure == nil)
        #expect(wsAfterOptOut.tideway.projection.networkDNS.findProcess == false)

        // importCopy(from:) on a profile omitting find_process also defaults it to true
        let importURL = realDir.appendingPathComponent("import-missing-fp.jsonc")
        try Data(legacyConfig.utf8).write(to: importURL, options: .atomic)
        wsAfterOptOut.importCopy(from: importURL)
        for _ in 0..<100 where wsAfterOptOut.busy || wsAfterOptOut.activeDocument?.name != "import-missing-fp" {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(!wsAfterOptOut.busy)
        #expect(wsAfterOptOut.activeDocument?.name == "import-missing-fp")
        #expect(wsAfterOptOut.tideway.projection.networkDNS.findProcess == true)

        await wsAfterOptOut.cancelActiveWorkForClose()
    }

    @Test("Restoring legacy history revision and Global-mode TUN profile backfills find_process without clobbering explicit false")
    @MainActor
    func historyRestoreAndGlobalModeTUNProfileBackfill() async throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("legacy-fp-history")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)

        let legacyGlobalProfile = #"""
        // Legacy real-tun-e2e profile with Global mode & mixed+tun, omitting find_process
        {
          "log": { "level": "info", "timestamp": true },
          "experimental": {
            "clash_api": { "default_mode": "Global" }
          },
          "dns": {
            "servers": [
              { "type": "local", "tag": "local-dns" },
              { "type": "fakeip", "tag": "fakeip-dns", "inet4_range": "198.18.0.0/15" }
            ],
            "final": "local-dns",
            "strategy": "prefer_ipv4"
          },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false },
            { "type": "tun", "tag": "tun-in", "address": ["198.18.0.1/24"], "mtu": 1500, "auto_route": true, "strict_route": true, "stack": "mixed" }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "local-dns" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "route": {
            "rules": [
              { "clash_mode": "Direct", "action": "route", "outbound": "DIRECT" },
              { "clash_mode": "Global", "action": "route", "outbound": "Proxy" }
            ],
            "final": "Proxy",
            "auto_detect_interface": true,
            "default_domain_resolver": "local-dns"
          }
        }
        """#

        let ws = NativeAppWorkspace(dataRoot: realDir)
        await ws.start()
        #expect(ws.failure == nil)

        let docFile = realDir.appendingPathComponent("real-tun-e2e-copy.jsonc")
        try Data(legacyGlobalProfile.utf8).write(to: docFile, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: Data(legacyGlobalProfile.utf8),
            name: "real-tun-e2e-copy",
            origin: docFile.path,
            workDirectory: realDir,
            autoSaveScaffolding: false
        )
        try await ws.save()
        let firstRevID = try #require(ws.editor.dataSavedVersionID)

        // Make a second revision that explicitly disables find_process
        await ws.tideway.setFindProcess(false)
        #expect(ws.tideway.projection.networkDNS.findProcess == false)

        // Refresh history, select the original legacy revision lacking find_process, preview & restore it
        try await ws.editor.refreshDataHistory(all: true)
        try await ws.editor.previewDataHistory(firstRevID)
        try await ws.editor.restoreDataHistory()
        _ = try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(ws.editor)
        try await ws.save()

        #expect(!ws.hasUnsavedState)
        #expect(ws.tideway.projection.networkDNS.findProcess == true)
        let restoredBytes = try #require(ws.editor.snapshot?.source.bytes)
        let restoredRoot = try #require(try JSONSerialization.jsonObject(with: JSONCDocument(restoredBytes).jsonData()) as? [String: Any])
        #expect((restoredRoot["route"] as? [String: Any])?["find_process"] as? Bool == true)
        #expect((restoredRoot["experimental"] as? [String: Any]).flatMap { $0["clash_api"] as? [String: Any] }?["default_mode"] as? String == "Global")

        await ws.cancelActiveWorkForClose()
    }

    @Test("Exact live 2B5CF051 migration handles clean, workSyncKnown=false, workIssue!=nil, explicit false, comments, and avoids duplicate unchanged saves")
    @MainActor
    func reopenAndMigrateExactLive2B5CF051AndWorkSyncUnknown() async throws {
        let exact2B5CF051 = #"""
        // Exact live real-tun-e2e config (2B5CF051) omitting find_process
        {
          "log": {
            "level": "info",
            "timestamp": true
          },
          "services": [
            {
              "type": "api",
              "tag": "tideway-api",
              "listen": "127.0.0.1",
              "listen_port": 19090
            }
          ],
          "experimental": {
            "clash_api": {
              "default_mode": "Global"
            }
          },
          "dns": {
            "servers": [
              {
                "type": "local",
                "tag": "system"
              },
              {
                "type": "https",
                "tag": "remote-dns",
                "server": "1.1.1.1",
                "server_port": 443
              },
              {
                "type": "fakeip",
                "tag": "fakeip-dns",
                "inet4_range": "198.18.0.0/15",
                "inet6_range": "fc00::/18"
              }
            ],
            "rules": [
              {
                "query_type": [
                  "A",
                  "AAAA"
                ],
                "server": "fakeip-dns"
              }
            ],
            "final": "remote-dns"
          },
          "inbounds": [
            {
              "type": "mixed",
              "tag": "mixed-in",
              "listen": "127.0.0.1",
              "listen_port": 7890,
              "set_system_proxy": true
            },
            {
              "type": "tun",
              "tag": "tun-in",
              "address": [
                "198.18.0.1/24"
              ],
              "mtu": 9000,
              "auto_route": true
            }
          ],
          "outbounds": [
            {
              "type": "direct",
              "tag": "DIRECT"
            },
            {
              "type": "selector",
              "tag": "Proxy",
              "outbounds": [
                "1"
              ],
              "default": "1"
            },
            {
              "type": "snell",
              "tag": "1",
              "server": "1.14.151.234",
              "server_port": 50666,
              "psk": "dummy-psk-redacted-for-test",
              "version": 6
            }
          ],
          "route": {
            "rules": [
              {
                "action": "sniff"
              },
              {
                "protocol": "dns",
                "action": "hijack-dns"
              },
              {
                "clash_mode": "Direct",
                "outbound": "DIRECT"
              },
              {
                "clash_mode": "Global",
                "outbound": "Proxy"
              }
            ],
            "final": "Proxy",
            "auto_detect_interface": true,
            "default_domain_resolver": "remote-dns"
          }
        }
        """#

        func operationCount(dataRoot: URL, docID: UUID) -> Int {
            let opsDir = dataRoot.appendingPathComponent("documents/\(docID.uuidString)/operations", isDirectory: true)
            return (try? FileManager.default.contentsOfDirectory(atPath: opsDir.path).count) ?? 0
        }

        // Case A: clean reopen (workSyncKnown == true) + zero duplicate unchanged saves in syncAndReload / startEngine
        let dirA = try TidewayAppTestHarness.makePrivateTempDir("2b5cf051-clean")
        defer { try? FileManager.default.removeItem(at: dirA) }
        let realDirA = TidewayAppTestHarness.realpathURL(dirA)

        let wsA1 = NativeAppWorkspace(dataRoot: realDirA)
        await wsA1.start()
        #expect(wsA1.failure == nil)
        let docFileA = realDirA.appendingPathComponent("real-tun-e2e.jsonc")
        try Data(exact2B5CF051.utf8).write(to: docFileA, options: .atomic)
        try await wsA1.createAndActivateDocument(
            bytes: Data(exact2B5CF051.utf8),
            name: "real-tun-e2e",
            origin: docFileA.path,
            workDirectory: realDirA,
            autoSaveScaffolding: false
        )
        try await wsA1.save()
        let docIDA = try #require(wsA1.activeDocument?.id)
        await wsA1.cancelActiveWorkForClose()

        let wsA2 = NativeAppWorkspace(dataRoot: realDirA)
        await wsA2.start()
        #expect(wsA2.failure == nil)
        #expect(wsA2.activeDocument?.id == docIDA)
        #expect(!wsA2.hasUnsavedState)
        #expect(wsA2.tideway.projection.networkDNS.findProcess == true)
        let migratedTextA = String(decoding: try #require(wsA2.editor.snapshot?.source.bytes), as: UTF8.self)
        #expect(migratedTextA.contains("// Exact live real-tun-e2e config (2B5CF051) omitting find_process"))
        let migratedObjA = try #require(try JSONSerialization.jsonObject(with: JSONCDocument(Data(migratedTextA.utf8)).jsonData()) as? [String: Any])
        #expect((migratedObjA["route"] as? [String: Any])?["find_process"] as? Bool == true)

        let opsBeforeCleanSync = operationCount(dataRoot: realDirA, docID: docIDA)
        let cleanSynced = await wsA2.tideway.syncAndReload()
        #expect(cleanSynced)
        await wsA2.tideway.startEngine()
        let opsAfterCleanSync = operationCount(dataRoot: realDirA, docID: docIDA)
        #expect(opsAfterCleanSync == opsBeforeCleanSync)

        // Case D: explicit find_process=false must stay false across reopen, setEnhancedTUN, syncAndReload, startEngine
        await wsA2.tideway.setFindProcess(false)
        #expect(wsA2.tideway.projection.networkDNS.findProcess == false)
        await wsA2.cancelActiveWorkForClose()

        let wsA3 = NativeAppWorkspace(dataRoot: realDirA)
        await wsA3.start()
        #expect(wsA3.failure == nil)
        #expect(wsA3.tideway.projection.networkDNS.findProcess == false)
        await wsA3.tideway.setEnhancedTUN(false)
        await wsA3.tideway.setEnhancedTUN(true, address: "198.18.0.1/24", mtu: 9000)
        await wsA3.tideway.startEngine()
        #expect(wsA3.tideway.projection.networkDNS.findProcess == false)
        let preservedCommentText = String(decoding: try #require(wsA3.editor.snapshot?.source.bytes), as: UTF8.self)
        #expect(preservedCommentText.contains("// Exact live real-tun-e2e config (2B5CF051) omitting find_process"))
        await wsA3.cancelActiveWorkForClose()

        // Case B: workSyncKnown == false with clean matching work copy (missing work-confirmed.json) still backfills & saves
        let dirB = try TidewayAppTestHarness.makePrivateTempDir("2b5cf051-worksync-unknown")
        defer { try? FileManager.default.removeItem(at: dirB) }
        let realDirB = TidewayAppTestHarness.realpathURL(dirB)

        let wsB1 = NativeAppWorkspace(dataRoot: realDirB)
        await wsB1.start()
        #expect(wsB1.failure == nil)
        let docFileB = realDirB.appendingPathComponent("real-tun-e2e.jsonc")
        try Data(exact2B5CF051.utf8).write(to: docFileB, options: .atomic)
        try await wsB1.createAndActivateDocument(
            bytes: Data(exact2B5CF051.utf8),
            name: "real-tun-e2e",
            origin: docFileB.path,
            workDirectory: realDirB,
            autoSaveScaffolding: false
        )
        try await wsB1.save()
        let docIDB = try #require(wsB1.activeDocument?.id)
        await wsB1.cancelActiveWorkForClose()

        func stripWorkSyncProofs(in dataRoot: URL, docID: UUID) throws -> Int {
            let docFolder = dataRoot.appendingPathComponent("documents/\(docID.uuidString)", isDirectory: true)
            let fm = FileManager.default
            var removed = 0
            if let enumerator = fm.enumerator(at: docFolder, includingPropertiesForKeys: [.isRegularFileKey]) {
                while let fileURL = enumerator.nextObject() as? URL {
                    if fileURL.lastPathComponent == "work-confirmed.json"
                        || (fileURL.path.contains("/sync-proofs/") && fileURL.pathExtension == "json") {
                        _ = chmod(fileURL.path, 0o600)
                        try fm.removeItem(at: fileURL)
                        removed += 1
                    }
                }
            }
            return removed
        }

        let strippedB = try stripWorkSyncProofs(in: realDirB, docID: docIDB)
        #expect(strippedB > 0)
        let preReopenStoreB = try NativeWorkspaceStore(root: realDirB.appendingPathComponent("documents/\(docIDB.uuidString)"))
        let preReopenViewB = try await preReopenStoreB.open()
        #expect(!preReopenViewB.workSyncKnown)
        #expect(preReopenViewB.workIssue == nil)

        let wsB2 = NativeAppWorkspace(dataRoot: realDirB)
        await wsB2.start()
        #expect(wsB2.failure == nil)
        #expect(wsB2.tideway.projection.networkDNS.findProcess == true)
        #expect(wsB2.editor.workspaceWorkSyncKnown)
        #expect(!wsB2.hasUnsavedState)
        await wsB2.cancelActiveWorkForClose()

        // Case C: workSyncKnown == false with workIssue != nil still backfills editor draft & projection,
        // preserves unsaved state until work issue is cleared and syncAndReload / setEnhancedTUN commits it
        let dirC = try TidewayAppTestHarness.makePrivateTempDir("2b5cf051-workissue")
        defer { try? FileManager.default.removeItem(at: dirC) }
        let realDirC = TidewayAppTestHarness.realpathURL(dirC)

        let wsC1 = NativeAppWorkspace(dataRoot: realDirC)
        await wsC1.start()
        #expect(wsC1.failure == nil)
        let docFileC = realDirC.appendingPathComponent("real-tun-e2e.jsonc")
        try Data(exact2B5CF051.utf8).write(to: docFileC, options: .atomic)
        try await wsC1.createAndActivateDocument(
            bytes: Data(exact2B5CF051.utf8),
            name: "real-tun-e2e",
            origin: docFileC.path,
            workDirectory: realDirC,
            autoSaveScaffolding: false
        )
        try await wsC1.save()
        let docIDC = try #require(wsC1.activeDocument?.id)
        await wsC1.cancelActiveWorkForClose()

        let strippedC = try stripWorkSyncProofs(in: realDirC, docID: docIDC)
        #expect(strippedC > 0)
        let workConfigC = realDirC.appendingPathComponent("documents/\(docIDC.uuidString)/work/config.jsonc")
        #expect(FileManager.default.fileExists(atPath: workConfigC.path))
        #expect(chmod(workConfigC.path, 0o000) == 0)
        defer { _ = chmod(workConfigC.path, 0o600) }

        let wsC2 = NativeAppWorkspace(dataRoot: realDirC)
        await wsC2.start()
        #expect(wsC2.failure == nil)
        #expect(wsC2.tideway.projection.networkDNS.findProcess == true)
        #expect(wsC2.editor.hasUnsavedWorkspaceState)
        #expect(!wsC2.editor.workspaceWorkSyncKnown)

        #expect(chmod(workConfigC.path, 0o600) == 0)
        await wsC2.tideway.setEnhancedTUN(true, address: "198.18.0.1/24", mtu: 9000)
        #expect(wsC2.tideway.projection.networkDNS.findProcess == true)
        #expect(!wsC2.hasUnsavedState)
        await wsC2.cancelActiveWorkForClose()
    }

    @Test("Pre-populated tideway-traffic-stats-v1.json with 200 unattributed connections transitions immediately to attributed Chrome & curl in Connections and TrafficStats")
    @MainActor
    func liveTrafficStatsUnattributedFixtureTransitionToAttributedSession() async throws {
        let dir = try TidewayAppTestHarness.makePrivateTempDir("stats-unattributed-transition")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = TidewayAppTestHarness.realpathURL(dir)

        // 1. Seed a realistic tideway-traffic-stats-v1.json fixture matching live schema:
        //    200 unattributed connections from a prior worker session "worker-73A9BB40-41F5-4D1B-A2E1-C0DE00000001".
        let priorSessionID = "worker-73A9BB40-41F5-4D1B-A2E1-C0DE00000001"
        do {
            let seedStore = try TidewayTrafficStatsStore(dataRoot: realDir, flushDebounceInterval: 0)
            var oldSamples: [TidewayTrafficConnectionSample] = []
            oldSamples.reserveCapacity(200)
            for i in 0..<200 {
                oldSamples.append(TidewayTrafficConnectionSample(
                    id: "old-conn-\(i)",
                    uploadBytes: 1_000,
                    downloadBytes: 2_500,
                    processPath: nil,
                    processDisplayName: nil,
                    executableName: nil,
                    bundleID: nil,
                    appBundlePath: nil,
                    userID: nil,
                    userName: nil,
                    isSystemBoundary: false,
                    packageNames: [],
                    domain: "legacy-\(i % 10).example.com",
                    destination: "93.184.216.34:443",
                    rule: "clash_mode=Global => Proxy",
                    rulePayload: nil,
                    outbound: "1",
                    outboundType: "snell",
                    chain: ["1", "Proxy"],
                    network: "tcp",
                    protocolName: "tls",
                    inboundType: "tun",
                    createdAt: Date(),
                    closedAt: Date()
                ))
            }
            let ingested = try seedStore.ingest(sessionID: priorSessionID, connections: oldSamples)
            #expect(ingested)
            try seedStore.flush()

            #expect(FileManager.default.fileExists(atPath: seedStore.sqliteURL.path))
            let verifiedSeed = try TidewayTrafficStatsStore(dataRoot: realDir)
            let seedSnap = verifiedSeed.snapshot(window: .cumulative)
            #expect(seedSnap.byProcess.first?.key == "unattributed")
            #expect(seedSnap.byProcess.first?.connectionCount == 200)
            let wmKeys = try verifiedSeed.persistedWatermarkKeys()
            #expect(wmKeys.contains { $0.hasPrefix("\(priorSessionID):") })
        }

        // 2. Open workspace + TidewayConfigCoordinator on the seeded directory
        let ws = NativeAppWorkspace(dataRoot: realDir)
        await ws.start()
        #expect(ws.failure == nil)
        let coordinator = ws.tideway

        let initialCum = coordinator.statsSnapshot(for: .cumulative)
        #expect(initialCum.byProcess.count == 1)
        #expect(initialCum.byProcess.first?.key == "unattributed")
        #expect(initialCum.byProcess.first?.connectionCount == 200)
        #expect(coordinator.statsSnapshot(for: .session).byProcess.isEmpty)

        // 3. Transition to new attributed session and ingest real process-attributed NativeAPIConnection values
        coordinator.trafficStatsStore?.startNewSession()
        var chromeConn = NativeAPIConnection(
            id: "new-chrome-1",
            inbound: "tun-in",
            network: "tcp",
            source: "198.18.0.1:52100",
            destination: "142.250.190.78:443",
            domain: "example.com",
            createdAt: 1_700_000_100_000,
            closedAt: 0,
            uplink: 12_345,
            downlink: 67_890,
            rule: "clash_mode=Global => Proxy",
            outbound: "1",
            chain: ["1", "Proxy"]
        )
        chromeConn.inboundType = "tun"
        chromeConn.outboundType = "snell"
        chromeConn.processID = 28620
        chromeConn.userID = 501
        chromeConn.userName = "mac"
        chromeConn.processPath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

        var curlConn = NativeAPIConnection(
            id: "new-curl-1",
            inbound: "tun-in",
            network: "tcp",
            source: "198.18.0.1:52101",
            destination: "1.1.1.1:443",
            domain: "api.example.com",
            createdAt: 1_700_000_100_500,
            closedAt: 0,
            uplink: 4_096,
            downlink: 8_192,
            rule: "final => Proxy",
            outbound: "1",
            chain: ["1", "Proxy"]
        )
        curlConn.inboundType = "tun"
        curlConn.outboundType = "snell"
        curlConn.processID = 31001
        curlConn.userID = 501
        curlConn.userName = "mac"
        curlConn.processPath = "/usr/bin/curl"

        let activeAttributed = [chromeConn, curlConn]
        coordinator.ingestConnectionsSynchronously(activeAttributed)

        // 4. Verify TidewayConnectionsPage process grouping renders Chrome & curl immediately (zero unattributed)
        let grouped = TidewayConnectionsPage.groupConnections(
            activeAttributed,
            dimension: .process,
            isActive: true,
            tideway: coordinator
        )
        #expect(grouped.count == 2)
        let hasUnattributedGroup = grouped.contains { $0.id == "unattributed" }
        #expect(!hasUnattributedGroup)
        let chromeGroup = try #require(grouped.first { $0.title.contains("Chrome") })
        #expect(chromeGroup.uploadBytes == 12_345)
        #expect(chromeGroup.downloadBytes == 67_890)
        let curlGroup = try #require(grouped.first { $0.title == "curl" })
        #expect(curlGroup.uploadBytes == 4_096)
        #expect(curlGroup.downloadBytes == 8_192)

        // 5. Verify TrafficStats session & cumulative updated synchronously with Chrome & curl (not stuck in unattributed)
        #expect(coordinator.sessionTotalUpBytes == 16_441)
        #expect(coordinator.sessionTotalDownBytes == 76_082)

        let sessionStats = coordinator.statsSnapshot(for: .session)
        let sessionHasUnattributed = sessionStats.byProcess.contains { $0.key == "unattributed" }
        #expect(!sessionHasUnattributed)
        #expect(sessionStats.byProcess.count == 2)
        let sessionChrome = try #require(sessionStats.byProcess.first { $0.displayName.contains("Chrome") })
        #expect(sessionChrome.uploadBytes == 12_345)
        #expect(sessionChrome.downloadBytes == 67_890)
        let sessionCurl = try #require(sessionStats.byProcess.first { $0.displayName == "curl" })
        #expect(sessionCurl.uploadBytes == 4_096)
        #expect(sessionCurl.downloadBytes == 8_192)

        let cumulativeStats = coordinator.statsSnapshot(for: .cumulative)
        let cumUnattributed = try #require(cumulativeStats.byProcess.first { $0.key == "unattributed" })
        #expect(cumUnattributed.connectionCount == 200)
        let cumChrome = try #require(cumulativeStats.byProcess.first { $0.displayName.contains("Chrome") })
        #expect(cumChrome.connectionCount == 1)
        #expect(cumChrome.uploadBytes == 12_345)
        let cumCurl = try #require(cumulativeStats.byProcess.first { $0.displayName == "curl" })
        #expect(cumCurl.connectionCount == 1)
        #expect(cumCurl.uploadBytes == 4_096)
        #expect(cumulativeStats.totalUploadBytes == 200_000 + 16_441)
        #expect(cumulativeStats.totalDownloadBytes == 500_000 + 76_082)
        // Switching to the Traffic Stats subtab forces immediate breakdown refresh past the 1s throttle
        coordinator.selectedTab = .connections
        coordinator.connectionsSubTab = .stats
        #expect(coordinator.statsSnapshot.totalUploadBytes == 200_000 + 16_441)
        #expect(coordinator.statsSnapshot.totalDownloadBytes == 500_000 + 76_082)

        await ws.cancelActiveWorkForClose()
    }
}

private extension TidewayProxyNodeDraft {
    func withEmptyPSK() -> TidewayProxyNodeDraft {
        var copy = self
        copy.psk = ""
        return copy
    }
}
