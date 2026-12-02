import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayCore

private enum SubscriptionImporterTestSupport {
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
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "sub-importer", label: label)
    }

    static func runSingBoxCheck(nodes: [[String: Any]], in dir: URL) throws -> (exitCode: Int32, stderr: String) {
        var outbounds: [[String: Any]] = [
            ["type": "direct", "tag": "DIRECT"]
        ]
        var endpoints: [[String: Any]] = []
        var memberTags: [String] = []

        for node in nodes {
            guard let type = node["type"] as? String, let tag = node["tag"] as? String else { continue }
            memberTags.append(tag)
            if type == "wireguard" {
                endpoints.append(node)
            } else {
                outbounds.append(node)
            }
        }
        outbounds.append([
            "type": "selector",
            "tag": "Proxy",
            "outbounds": memberTags.isEmpty ? ["DIRECT"] : memberTags,
            "default": memberTags.first ?? "DIRECT"
        ])

        var config: [String: Any] = [
            "log": ["level": "info"],
            "dns": [
                "servers": [
                    ["type": "local", "tag": "system"]
                ]
            ],
            "outbounds": outbounds,
            "route": ["final": "Proxy"]
        ]
        if !endpoints.isEmpty {
            config["endpoints"] = endpoints
        }

        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
        let cfgURL = dir.appendingPathComponent("config.json")
        try data.write(to: cfgURL, options: .atomic)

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

@Suite("M2.2 TidewaySubscriptionImporter Tests")
struct TidewaySubscriptionImporterTests {
    @Test("Parses all 10 URI schemes and passes real sing-box check")
    func parsesAllURISchemesAndPassesSingBoxCheck() throws {
        let dir = try SubscriptionImporterTestSupport.makeTempDir("uri-all")
        defer { try? FileManager.default.removeItem(at: dir) }

        let vmessJSON: [String: Any] = [
            "v": "2",
            "ps": "SG VMess WS",
            "add": "sg-01.example.net",
            "port": "443",
            "id": "22222222-3333-4444-8555-666666666666",
            "aid": "0",
            "scy": "chacha20-ietf-poly1305",
            "net": "ws",
            "type": "none",
            "host": "sg-01.example.net",
            "path": "/vmess?ed=2048",
            "tls": "tls",
            "sni": "sg-01.example.net",
            "alpn": "h2,http/1.1"
        ]
        let vmessB64 = try JSONSerialization.data(withJSONObject: vmessJSON).base64EncodedString()
        let ss2022Key = Data(repeating: 0x3A, count: 16).base64EncodedString()
        let ssCredB64 = Data("2022-blake3-aes-128-gcm:\(ss2022Key)".utf8).base64EncodedString()
        let wgPriv = Data(repeating: 0x41, count: 32).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
        let wgPub = Data(repeating: 0x42, count: 32).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
        let pinHex = String(repeating: "ab", count: 32)

        let uriPayload = """
        vless://11111111-2222-4333-8444-555555555555@hk-edge-01.example.net:443?encryption=none&security=reality&sni=cdn.example.net&pbk=dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE&sid=a1b2c3d4&flow=xtls-rprx-vision&type=tcp#HK%20Reality%2001
        vless://11111111-2222-4333-8444-555555555555@hk-grpc.example.net:443?security=tls&sni=hk-grpc.example.net&type=grpc&serviceName=vless-grpc&fp=chrome#HK%20gRPC
        vmess://\(vmessB64)
        vmess://22222222-3333-4444-8555-666666666666@sg-aead.example.net:443?encryption=aes-128-gcm&security=tls&sni=sg-aead.example.net&type=ws&path=/ws#SG%20AEAD
        trojan://secret-pass@jp-01.example.net:443?sni=jp-01.example.net&alpn=h2,http/1.1#JP%20Trojan
        ss://\(ssCredB64)@us-2022.example.net:8388/?plugin=obfs-local%3Bobfs%3Dtls%3Bobfs-host%3Dcdn.example.net#US%20SS2022
        ss://YWVzLTI1Ni1nY206c2VjcmV0LXBhc3NAdXMtbGVnYWN5LmV4YW1wbGUubmV0OjgzODg=#US%20Legacy
        hy2://hy2-pass@kr-01.example.net:443?sni=kr-01.example.net&mport=20000-20099&upmbps=50&downmbps=200&obfs=salamander&obfs-password=obfs-secret&pinSHA256=\(pinHex)#KR%20Hy2
        hysteria2://hy2-user:hy2-pass@tw-01.example.net:8443?sni=tw-01.example.net&mport=443#TW%20Hy2
        tuic://33333333-4444-4555-8666-777777777777:tuic-pass@uk-01.example.net:443?congestion_control=bbr&udp_relay_mode=native&alpn=h3&sni=uk-01.example.net&reduce_rtt=1#UK%20TUIC
        anytls://anytls-pass@de-01.example.net:443?sni=de-01.example.net&alpn=h2&fp=chrome#DE%20AnyTLS
        wireguard://\(wgPriv)@wg-01.example.net:51820?publickey=\(wgPub)&address=10.66.66.2,fd00::2&mtu=1420&reserved=1,2,3#JP%20WireGuard
        socks://c29ja3N1c2VyOnNvY2tzcGFzcw==@socks-01.example.net:1080#Socks5%20Relay
        socks4a://socks-4a.example.net:1081#Socks4a%20Relay
        """

        let result = try TidewaySubscriptionImporter.parse(data: Data(uriPayload.utf8), sourceName: "uris.txt")
        #expect(result.format == .uriList)
        #expect(result.nodeCount == 14)

        let nodes = try result.decodedNodeObjects()
        let vlessReality = try #require(nodes.first { ($0["tag"] as? String) == "HK Reality 01" })
        #expect(vlessReality["encryption"] == nil)
        let vlessTLS = try #require(vlessReality["tls"] as? [String: Any])
        #expect((vlessTLS["reality"] as? [String: Any])?["public_key"] as? String == "dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE")

        let vmessWS = try #require(nodes.first { ($0["tag"] as? String) == "SG VMess WS" })
        #expect(vmessWS["security"] as? String == "chacha20-poly1305")
        let vmessTransport = try #require(vmessWS["transport"] as? [String: Any])
        #expect(vmessTransport["max_early_data"] as? Int == 2048)

        let hy2 = try #require(nodes.first { ($0["tag"] as? String) == "KR Hy2" })
        #expect(hy2["server_ports"] as? [String] == ["20000:20099"])
        #expect(hy2["up_mbps"] as? Int == 50)
        #expect(hy2["down_mbps"] as? Int == 200)

        let anytls = try #require(nodes.first { ($0["tag"] as? String) == "DE AnyTLS" })
        #expect(anytls["tcp_fast_open"] == nil)
        #expect((anytls["tls"] as? [String: Any])?["enabled"] as? Bool == true)

        let wg = try #require(nodes.first { ($0["tag"] as? String) == "JP WireGuard" })
        #expect(wg["type"] as? String == "wireguard")
        #expect(wg["address"] as? [String] == ["10.66.66.2/32", "fd00::2/128"])
        let wgPeer = try #require((wg["peers"] as? [[String: Any]])?.first)
        #expect(wgPeer["allowed_ips"] as? [String] == ["0.0.0.0/0", "::/0"])
        #expect(wgPeer["reserved"] as? [Int] == [1, 2, 3])

        let socks5 = try #require(nodes.first { ($0["tag"] as? String) == "Socks5 Relay" })
        #expect(socks5["username"] as? String == "socksuser")
        #expect(socks5["password"] as? String == "sockspass")
        #expect(socks5["tls"] == nil)

        if FileManager.default.isExecutableFile(atPath: SubscriptionImporterTestSupport.singBoxBinary.path) {
            let check = try SubscriptionImporterTestSupport.runSingBoxCheck(nodes: nodes, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed: \(check.stderr)")
        }
    }

    @Test("Decodes Base64 subscriptions (URL-safe, unpadded, whitespace) and rejects corrupt Base64 or HTML")
    func decodesTolerantBase64AndRejectsCorruptOrHTML() throws {
        let rawLines = """
        trojan://pass1@t1.example.net:443?sni=t1.example.net#Node+A
        anytls://pass2@a1.example.net:443?sni=a1.example.net#Node%20B
        """
        let standard = Data(rawLines.utf8).base64EncodedString()
        let urlSafeUnpadded = standard
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let chunkedWithSpaces = "  \(urlSafeUnpadded.prefix(24))\n\t\(urlSafeUnpadded.dropFirst(24))  \r\n"

        let parsed = try TidewaySubscriptionImporter.parse(data: Data(chunkedWithSpaces.utf8))
        #expect(parsed.format == .base64URIList)
        #expect(parsed.nodeCount == 2)

        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data("<!DOCTYPE html><html><body>502 Bad Gateway</body></html>".utf8))
        }
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data("!!!not_valid_base64_payload===$$$\n@@@broken_padding_A".utf8))
        }
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parse(data: Data())
        }
    }

    @Test("Parses Clash / Mihomo YAML proxies (block + flow mappings) and passes sing-box check")
    func parsesClashYAMLAndPassesSingBoxCheck() throws {
        let dir = try SubscriptionImporterTestSupport.makeTempDir("clash-yaml")
        defer { try? FileManager.default.removeItem(at: dir) }

        let yaml = """
        mixed-port: 7890
        allow-lan: false
        proxies:
          - name: "HK SS Flow"
            type: ss
            server: hk-ss.example.net
            port: 8388
            cipher: aes-256-gcm
            password: "secret"
            plugin: obfs
            plugin-opts:
              mode: tls
              host: cdn.example.net
            udp: true
          - { name: "SG VMess Flow", type: vmess, server: sg.example.net, port: 443, uuid: 22222222-3333-4444-8555-666666666666, alterId: 0, cipher: auto, tls: yes, network: ws, ws-opts: { path: "/ws", headers: { Host: sg.example.net } } }
          - name: "JP VLESS Reality"
            type: vless
            server: jp-vless.example.net
            port: 443
            uuid: 11111111-2222-4333-8444-555555555555
            tls: true
            flow: xtls-rprx-vision
            servername: cdn.example.net
            reality-opts:
              public-key: dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE
              short-id: a1b2c3d4
            client-fingerprint: chrome
          - name: "KR Hy2"
            type: hysteria2
            server: kr-hy2.example.net
            port: 443
            ports: 20000-20099
            password: "hy2-password"
            sni: kr-hy2.example.net
            up: "50 Mbps"
            down: "200 Mbps"
            alpn:
              - h3
          - name: "DE WireGuard"
            type: wireguard
            server: de-wg.example.net
            port: 51820
            ip: 10.66.66.2
            private-key: "cHJpdmF0ZS1rZXktZm9yLWZpeHR1cmUtMDAwMDAwMDAwMDE="
            public-key: "cHVibGljLWtleS1mb3ItZml4dHVyZS0wMDAwMDAwMDAwMQ=="
            mtu: 1420
          - name: "US HTTP"
            type: http
            server: us-http.example.net
            port: 8443
            username: "u"
            password: "p"
            tls: true
            sni: us-http.example.net
        proxy-groups:
          - name: "Proxy"
            type: select
            proxies:
              - "HK SS Flow"
        """

        let result = try TidewaySubscriptionImporter.parse(data: Data(yaml.utf8), sourceName: "clash.yaml")
        #expect(result.format == .clashYAML)
        #expect(result.nodeCount == 6)

        let nodes = try result.decodedNodeObjects()
        let ssNode = try #require(nodes.first { ($0["tag"] as? String) == "HK SS Flow" })
        #expect(ssNode["plugin"] as? String == "obfs-local")

        let hy2Node = try #require(nodes.first { ($0["tag"] as? String) == "KR Hy2" })
        #expect(hy2Node["server_ports"] as? [String] == ["20000:20099"])
        #expect(hy2Node["up_mbps"] as? Int == 50)

        let wgNode = try #require(nodes.first { ($0["tag"] as? String) == "DE WireGuard" })
        #expect(wgNode["address"] as? [String] == ["10.66.66.2/32"])

        if FileManager.default.isExecutableFile(atPath: SubscriptionImporterTestSupport.singBoxBinary.path) {
            let check = try SubscriptionImporterTestSupport.runSingBoxCheck(nodes: nodes, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed on Clash YAML output: \(check.stderr)")
        }
    }

    @Test("Parses Subscription-Userinfo headers case-insensitively and handles edge cases")
    func parsesSubscriptionUserinfoHeaders() throws {
        let info1 = try #require(
            TidewaySubscriptionImporter.extractUserinfo(fromHeaders: [
                "Content-Type": "text/plain",
                "subscription-userinfo": "  Expire=1830297600 ;  Total=214748364800 ; Upload=1048576 ; Download=2097152 "
            ])
        )
        #expect(info1.upload == 1048576)
        #expect(info1.download == 2097152)
        #expect(info1.total == 214748364800)
        #expect(info1.expire == 1830297600)
        #expect(info1.usedBytes == 3145728)
        #expect(!info1.isUnlimitedTraffic)

        let unlimited = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("upload=536870912; download=1073741824; total=0; expire=0")
        )
        #expect(unlimited.isUnlimitedTraffic)
        #expect(unlimited.usedFraction == nil)
        #expect(unlimited.expireDate == nil)
        #expect(!unlimited.isExpired())

        let missingFields = try #require(
            TidewaySubscriptionImporter.parseUserinfoHeader("download=4294967296; total=53687091200; garbage=abc")
        )
        #expect(missingFields.upload == 0)
        #expect(missingFields.download == 4294967296)
        #expect(missingFields.expire == nil)

        #expect(TidewaySubscriptionImporter.parseUserinfoHeader("invalid-token-only") == nil)
    }

    @Test("Filters exclusion keywords and deduplicates tags cleanly")
    func filtersExclusionKeywordsAndDeduplicatesTags() throws {
        let rawText = """
        trojan://p1@n1.example.net:443#香港 01
        trojan://p2@n2.example.net:443#香港 01
        trojan://p3@info.example.net:443#剩餘流量：100GB
        vless://11111111-2222-4333-8444-555555555555@info.example.net:443#官網地址：example.net
        """
        let parsed = try TidewaySubscriptionImporter.parse(
            data: Data(rawText.utf8),
            excludeKeywords: "剩餘, 官網",
            reservedTags: ["香港 01"]
        )
        #expect(parsed.excludedCount == 2)
        #expect(parsed.nodeCount == 2)
        let objects = try parsed.decodedNodeObjects()
        let tags = objects.compactMap { $0["tag"] as? String }
        #expect(tags == ["香港 01 (2)", "香港 01 (3)"])
    }

    @Test("Normalizes bare-integer durations, Clash non-+2 indent, URL-safe WireGuard keys, VLESS vision-udp443/odd short_id, and legacy ss:// queries")
    func regressionFixesPassSingBoxCheck() throws {
        let dir = try SubscriptionImporterTestSupport.makeTempDir("r2-regressions")
        defer { try? FileManager.default.removeItem(at: dir) }

        let wgPrivBytes = Data(repeating: 0x3E, count: 32)
        let wgPubBytes = Data(repeating: 0x3F, count: 32)
        let wgPskBytes = Data(repeating: 0x7E, count: 32)
        func toURLSafeUnpadded(_ data: Data) -> String {
            data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        let wgPrivURLSafe = toURLSafeUnpadded(wgPrivBytes)
        let wgPubURLSafe = toURLSafeUnpadded(wgPubBytes)
        let wgPskURLSafe = toURLSafeUnpadded(wgPskBytes)
        let legacySSCred = Data("aes-256-gcm:secret@legacy-ss.example.net:8388".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")

        let uriPayload = """
        hy2://hy2pass@hy2hop.example.net:443?mport=20000-20099&hop_interval=30#Hy2HopBareInt
        tuic://33333333-4444-4555-8666-777777777777:pw@tuic.example.net:443?heartbeat=10#TUICBareHB
        anytls://pw@any.example.net:443?idle_session_check_interval=30&idle_session_timeout=45#AnyTLSBare
        wireguard://\(wgPrivURLSafe)@wg.example.net:51820?publickey=\(wgPubURLSafe)&presharedkey=\(wgPskURLSafe)&address=10.66.66.2/32#WGURLSafe
        vless://11111111-2222-4333-8444-555555555555@vless1.example.net:443?security=reality&pbk=dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE&sid=aBc&flow=xtls-rprx-vision-udp443#VLESSVisionOddSid
        vless://11111111-2222-4333-8444-555555555555@vless2.example.net:443?security=tls&flow=xtls-rprx-direct#VLESSLegacyFlow
        ss://\(legacySSCred)?plugin=obfs-local%3Bobfs%3Dtls%3Bobfs-host%3Dcdn.example.net&uot=1#LegacySSPlugin
        """

        let uriResult = try TidewaySubscriptionImporter.parse(data: Data(uriPayload.utf8), sourceName: "r2-uris.txt")
        #expect(uriResult.nodeCount == 7)
        let uriNodes = try uriResult.decodedNodeObjects()

        let hy2 = try #require(uriNodes.first { ($0["tag"] as? String) == "Hy2HopBareInt" })
        #expect(hy2["hop_interval"] as? String == "30s")

        let tuic = try #require(uriNodes.first { ($0["tag"] as? String) == "TUICBareHB" })
        #expect(tuic["heartbeat"] as? String == "10s")

        let anytls = try #require(uriNodes.first { ($0["tag"] as? String) == "AnyTLSBare" })
        #expect(anytls["idle_session_check_interval"] as? String == "30s")
        #expect(anytls["idle_session_timeout"] as? String == "45s")

        let wg = try #require(uriNodes.first { ($0["tag"] as? String) == "WGURLSafe" })
        #expect(wg["private_key"] as? String == wgPrivBytes.base64EncodedString())
        let wgPeer = try #require((wg["peers"] as? [[String: Any]])?.first)
        #expect(wgPeer["public_key"] as? String == wgPubBytes.base64EncodedString())
        #expect(wgPeer["pre_shared_key"] as? String == wgPskBytes.base64EncodedString())

        let vless1 = try #require(uriNodes.first { ($0["tag"] as? String) == "VLESSVisionOddSid" })
        #expect(vless1["flow"] as? String == "xtls-rprx-vision")
        let vless1Reality = try #require((vless1["tls"] as? [String: Any])?["reality"] as? [String: Any])
        #expect(vless1Reality["short_id"] as? String == "0abc")

        let vless2 = try #require(uriNodes.first { ($0["tag"] as? String) == "VLESSLegacyFlow" })
        #expect(vless2["flow"] == nil)

        let ss = try #require(uriNodes.first { ($0["tag"] as? String) == "LegacySSPlugin" })
        #expect(ss["plugin"] as? String == "obfs-local")
        #expect(ss["plugin_opts"] as? String == "obfs=tls;obfs-host=cdn.example.net")
        #expect(ss["udp_over_tcp"] as? Bool == true)

        let clashYAML = """
        proxies:
          - name: "Four Space Trojan"
              type: trojan
              server: four.example.net
              port: 443
              password: "pw"
          -   name: "Extra Space Hy2"
              type: hysteria2
              server: hy2.example.net
              port: 443
              ports: 20000-20099
              hop-interval: 30
              password: "pw"
          - name: "Clash TUIC"
            type: tuic
            server: tuic-c.example.net
            port: 443
            uuid: 33333333-4444-4555-8666-777777777777
            password: "pw"
            heartbeat: 15
          - name: "Clash AnyTLS Bare"
            type: anytls
            server: any-c.example.net
            port: 443
            password: "pw"
            idle-session-check-interval: "30"
            idle-session-timeout: 1m30s
          - name: "Clash VLESS OddSid"
            type: vless
            server: vless-c.example.net
            port: 443
            uuid: 11111111-2222-4333-8444-555555555555
            tls: true
            flow: XTLS-RPRX-VISION-UDP443
            servername: cdn.example.net
            reality-opts:
              public-key: dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE
              short-id: 123
          - name: "Clash WG URLSafe"
            type: wireguard
            private-key: \(wgPrivURLSafe)
            ip: 10.66.66.2/32
            peers:
              - server: wg-p.example.net
                  port: 51820
                  public-key: \(wgPubURLSafe)
                  pre-shared-key: \(wgPskURLSafe)
          - ws-opts:
                path: /empty-dash-val
            name: "Dash Empty Key Value"
            type: trojan
            server: dash-empty.example.net
            port: 443
            password: "pw"
            network: ws
        """

        let clashResult = try TidewaySubscriptionImporter.parse(data: Data(clashYAML.utf8), sourceName: "r2-clash.yaml")
        #expect(clashResult.nodeCount == 7)
        let clashNodes = try clashResult.decodedNodeObjects()

        let clashHy2 = try #require(clashNodes.first { ($0["tag"] as? String) == "Extra Space Hy2" })
        #expect(clashHy2["hop_interval"] as? String == "30s")

        let clashTuic = try #require(clashNodes.first { ($0["tag"] as? String) == "Clash TUIC" })
        #expect(clashTuic["heartbeat"] as? String == "15s")

        let clashAny = try #require(clashNodes.first { ($0["tag"] as? String) == "Clash AnyTLS Bare" })
        #expect(clashAny["idle_session_check_interval"] as? String == "30s")
        #expect(clashAny["idle_session_timeout"] as? String == "1m30s")

        let clashVLESS = try #require(clashNodes.first { ($0["tag"] as? String) == "Clash VLESS OddSid" })
        #expect(clashVLESS["flow"] as? String == "xtls-rprx-vision")
        let clashReality = try #require((clashVLESS["tls"] as? [String: Any])?["reality"] as? [String: Any])
        #expect(clashReality["short_id"] as? String == "0123")

        let clashWG = try #require(clashNodes.first { ($0["tag"] as? String) == "Clash WG URLSafe" })
        #expect(clashWG["private_key"] as? String == wgPrivBytes.base64EncodedString())
        let clashWGPeer = try #require((clashWG["peers"] as? [[String: Any]])?.first)
        #expect(clashWGPeer["public_key"] as? String == wgPubBytes.base64EncodedString())
        #expect(clashWGPeer["pre_shared_key"] as? String == wgPskBytes.base64EncodedString())

        let dashEmptyNode = try #require(clashNodes.first { ($0["tag"] as? String) == "Dash Empty Key Value" })
        #expect((dashEmptyNode["transport"] as? [String: Any])?["path"] as? String == "/empty-dash-val")

        // Invalid non-hex or >16 char Reality short_id must be rejected cleanly
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parseSingleURI(
                "vless://11111111-2222-4333-8444-555555555555@bad.example.net:443?security=reality&pbk=dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE&sid=zzzz#BadHex"
            )
        }
        #expect(throws: Error.self) {
            _ = try TidewaySubscriptionImporter.parseSingleURI(
                "vless://11111111-2222-4333-8444-555555555555@bad.example.net:443?security=reality&pbk=dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE&sid=0123456789abcdef0#TooLong"
            )
        }

        if FileManager.default.isExecutableFile(atPath: SubscriptionImporterTestSupport.singBoxBinary.path) {
            let check = try SubscriptionImporterTestSupport.runSingBoxCheck(nodes: uriNodes + clashNodes, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed on R2 regression nodes: \(check.stderr)")
        }
    }

    @Test("Sanitizes negative, float, and malformed durations and parses Clash empty-first-key items under 4-space indent")
    func sanitizesDurationsAndEmptyFirstKeyFourSpaceIndent() throws {
        let dir = try SubscriptionImporterTestSupport.makeTempDir("r3-duration-yaml")
        defer { try? FileManager.default.removeItem(at: dir) }

        let uriPayload = """
        hy2://pass@hy2-neg.example.net:443?mport=20000-20099&hop_interval=-5#Hy2NegBare
        hy2://pass@hy2-negunit.example.net:443?mport=20000-20099&hop_interval=-10s#Hy2NegUnit
        hy2://pass@hy2-float.example.net:443?mport=20000-20099&hop_interval=1.5#Hy2FloatBare
        tuic://33333333-4444-4555-8666-777777777777:pw@tuic-negfloat.example.net:443?heartbeat=-1.5#TUICNegFloat
        tuic://33333333-4444-4555-8666-777777777777:pw@tuic-bad.example.net:443?heartbeat=abc#TUICInvalidUnit
        anytls://pw@any-mix.example.net:443?idle_session_check_interval=+2.5&idle_session_timeout=0s#AnyTLSPlusFloatZero
        anytls://pw@any-bad.example.net:443?idle_session_check_interval=1e3&idle_session_timeout=100%C2%B5s#AnyTLSBadAndMicro
        """

        let uriResult = try TidewaySubscriptionImporter.parse(data: Data(uriPayload.utf8), sourceName: "r3-uris.txt")
        #expect(uriResult.nodeCount == 7)
        #expect(uriResult.warnings.isEmpty)
        let uriNodes = try uriResult.decodedNodeObjects()

        let hy2NegBare = try #require(uriNodes.first { ($0["tag"] as? String) == "Hy2NegBare" })
        #expect(hy2NegBare["hop_interval"] == nil)

        let hy2NegUnit = try #require(uriNodes.first { ($0["tag"] as? String) == "Hy2NegUnit" })
        #expect(hy2NegUnit["hop_interval"] == nil)

        let hy2FloatBare = try #require(uriNodes.first { ($0["tag"] as? String) == "Hy2FloatBare" })
        #expect(hy2FloatBare["hop_interval"] as? String == "1.5s")

        let tuicNegFloat = try #require(uriNodes.first { ($0["tag"] as? String) == "TUICNegFloat" })
        #expect(tuicNegFloat["heartbeat"] == nil)

        let tuicInvalidUnit = try #require(uriNodes.first { ($0["tag"] as? String) == "TUICInvalidUnit" })
        #expect(tuicInvalidUnit["heartbeat"] == nil)

        let anyPlusFloatZero = try #require(uriNodes.first { ($0["tag"] as? String) == "AnyTLSPlusFloatZero" })
        #expect(anyPlusFloatZero["idle_session_check_interval"] as? String == "2.5s")
        #expect(anyPlusFloatZero["idle_session_timeout"] == nil)

        let anyBadMicro = try #require(uriNodes.first { ($0["tag"] as? String) == "AnyTLSBadAndMicro" })
        #expect(anyBadMicro["idle_session_check_interval"] == nil)
        #expect(anyBadMicro["idle_session_timeout"] as? String == "100µs")

        let wgPriv = Data(repeating: 0x31, count: 32).base64EncodedString()
        let wgPub = Data(repeating: 0x32, count: 32).base64EncodedString()

        let clashYAML = """
        proxies:
          - reality-opts:
                public-key: dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE
                short-id: 0123
              name: "EmptyFirstVal4Space"
              type: vless
              server: vless4.example.net
              port: 443
              uuid: 11111111-2222-4333-8444-555555555555
              tls: true
              servername: cdn.example.net
              flow: xtls-rprx-vision
          - ws-opts:
                path: /only-ws-check
            name: "SingleNestedRegression"
            type: trojan
            server: ws2.example.net
            port: 443
            password: pw
            network: ws
          - peers:
                - allowed-ips:
                        - 0.0.0.0/0
                      server: wg-nested.example.net
                      port: 51820
                      public-key: \(wgPub)
              name: "WGEmptyPeerFirst4Space"
              type: wireguard
              ip: 10.0.0.2/32
              private-key: \(wgPriv)
          - name: "ClashDurationEdge"
            type: hysteria2
            server: hy2-clash.example.net
            port: 443
            password: pw
            hop-interval: -100
          - name: "ClashTUICFloatMs"
            type: tuic
            server: tuic-clash.example.net
            port: 443
            uuid: 33333333-4444-4555-8666-777777777777
            password: pw
            heartbeat-interval: 1.5
          - name: "ClashAnyTLSBad"
            type: anytls
            server: any-clash.example.net
            port: 443
            password: pw
            idle-session-check-interval: -5
            idle-session-timeout: invalid-unit
        """

        let clashResult = try TidewaySubscriptionImporter.parse(data: Data(clashYAML.utf8), sourceName: "r3-clash.yaml")
        #expect(clashResult.nodeCount == 6)
        #expect(clashResult.warnings.isEmpty)
        let clashNodes = try clashResult.decodedNodeObjects()

        let vless4 = try #require(clashNodes.first { ($0["tag"] as? String) == "EmptyFirstVal4Space" })
        let vless4Reality = try #require((vless4["tls"] as? [String: Any])?["reality"] as? [String: Any])
        #expect(vless4Reality["public_key"] as? String == "dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE")
        #expect(vless4Reality["short_id"] as? String == "0123")

        let ws2 = try #require(clashNodes.first { ($0["tag"] as? String) == "SingleNestedRegression" })
        #expect((ws2["transport"] as? [String: Any])?["path"] as? String == "/only-ws-check")

        let wgNested = try #require(clashNodes.first { ($0["tag"] as? String) == "WGEmptyPeerFirst4Space" })
        let wgPeer = try #require((wgNested["peers"] as? [[String: Any]])?.first)
        #expect(wgPeer["address"] as? String == "wg-nested.example.net")
        #expect(wgPeer["port"] as? Int == 51820)
        #expect(wgPeer["allowed_ips"] as? [String] == ["0.0.0.0/0"])

        let clashHy2 = try #require(clashNodes.first { ($0["tag"] as? String) == "ClashDurationEdge" })
        #expect(clashHy2["hop_interval"] == nil)

        let clashTuic = try #require(clashNodes.first { ($0["tag"] as? String) == "ClashTUICFloatMs" })
        #expect(clashTuic["heartbeat"] as? String == "1.5ms")

        let clashAny = try #require(clashNodes.first { ($0["tag"] as? String) == "ClashAnyTLSBad" })
        #expect(clashAny["idle_session_check_interval"] == nil)
        #expect(clashAny["idle_session_timeout"] == nil)

        if FileManager.default.isExecutableFile(atPath: SubscriptionImporterTestSupport.singBoxBinary.path) {
            let check = try SubscriptionImporterTestSupport.runSingBoxCheck(nodes: uriNodes + clashNodes, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed on R3 regression nodes: \(check.stderr)")
        }
    }

    @Test("H2: Classifies Tideway .conf starting directly with [Proxy] or other section headers without JSON misrouting")
    func parsesTidewayConfStartingDirectlyWithSectionHeaders() throws {
        let dir = try SubscriptionImporterTestSupport.makeTempDir("h2-conf-headers")
        defer { try? FileManager.default.removeItem(at: dir) }

        let directProxyConf = """
        [Proxy]
        HK Socks = socks5, hk-socks.example.net, 1080
        JP Trojan = trojan, jp-trojan.example.net, 443, password=secret-pw, sni=jp-trojan.example.net
        US SS = ss, us-ss.example.net, 8388, encrypt-method=aes-256-gcm, password=ss-pass
        KR Hy2 = hysteria2, kr-hy2.example.net, 443, password=hy2-pass, sni=kr-hy2.example.net
        """
        let directResult = try TidewaySubscriptionImporter.parse(
            data: Data(directProxyConf.utf8),
            sourceName: "direct-proxy.conf"
        )
        #expect(directResult.format == .tidewayConf)
        #expect(directResult.nodeCount == 4)
        let directNodes = try directResult.decodedNodeObjects()
        let directTags = Set(directNodes.compactMap { $0["tag"] as? String })
        #expect(directTags == ["HK Socks", "JP Trojan", "US SS", "KR Hy2"])

        if FileManager.default.isExecutableFile(atPath: SubscriptionImporterTestSupport.singBoxBinary.path) {
            let check = try SubscriptionImporterTestSupport.runSingBoxCheck(nodes: directNodes, in: dir)
            #expect(check.exitCode == 0, "sing-box check failed on direct [Proxy] .conf nodes: \(check.stderr)")
        }

        let leadingGeneralConf = """
        [General]
        loglevel = info

        [Proxy]
        Gen Proxy = trojan, gen.example.net, 443, password=pw, sni=gen.example.net

        [Proxy Group]
        Auto = select, Gen Proxy

        [Rule]
        FINAL, Auto
        """
        let generalResult = try TidewaySubscriptionImporter.parse(
            data: Data(leadingGeneralConf.utf8),
            sourceName: "general-first.conf"
        )
        #expect(generalResult.format == .tidewayConf)
        #expect(generalResult.nodeCount == 1)

        let leadingGroupConf = """
        [Proxy Group]
        Select = select, Group Node

        [Proxy]
        Group Node = socks5, group.example.net, 1080
        """
        let groupResult = try TidewaySubscriptionImporter.parse(
            data: Data(leadingGroupConf.utf8),
            sourceName: "group-first.conf"
        )
        #expect(groupResult.format == .tidewayConf)
        #expect(groupResult.nodeCount == 1)

        let leadingRuleConf = """
        [Rule]
        FINAL, Rule Node

        [Proxy]
        Rule Node = socks5, rule.example.net, 1080
        """
        let ruleResult = try TidewaySubscriptionImporter.parse(
            data: Data(leadingRuleConf.utf8),
            sourceName: "rule-first.conf"
        )
        #expect(ruleResult.format == .tidewayConf)
        #expect(ruleResult.nodeCount == 1)

        // Variants: leading whitespace/CRLF, UTF-8 BOM, Base64 (with and without BOM), // comment, # comment, //!MANAGED-CONFIG, inline comment
        let whitespaceConf = "  \r\n\t[Proxy]\r\nWS Node = socks5, ws.example.net, 1080\r\n"
        let wsResult = try TidewaySubscriptionImporter.parse(data: Data(whitespaceConf.utf8), sourceName: "ws.conf")
        #expect(wsResult.format == .tidewayConf)
        #expect(wsResult.nodeCount == 1)

        var bomConfBytes = Data([0xEF, 0xBB, 0xBF])
        bomConfBytes.append(Data("[Proxy]\nBOM Node = socks5, bom.example.net, 1080\n".utf8))
        let bomResult = try TidewaySubscriptionImporter.parse(data: bomConfBytes, sourceName: "bom.conf")
        #expect(bomResult.format == .tidewayConf)
        #expect(bomResult.nodeCount == 1)

        let b64Conf = Data(directProxyConf.utf8).base64EncodedString()
        let b64Result = try TidewaySubscriptionImporter.parse(data: Data(b64Conf.utf8), sourceName: "b64.conf")
        #expect(b64Result.format == .tidewayConf)
        #expect(b64Result.nodeCount == 4)

        let b64BomConf = bomConfBytes.base64EncodedString()
        let b64BomResult = try TidewaySubscriptionImporter.parse(data: Data(b64BomConf.utf8), sourceName: "b64-bom.conf")
        #expect(b64BomResult.format == .tidewayConf)
        #expect(b64BomResult.nodeCount == 1)

        let slashCommentConf = """
        // generated config
        [Proxy]
        Slash Node = socks5, slash.example.net, 1080
        """
        let slashResult = try TidewaySubscriptionImporter.parse(data: Data(slashCommentConf.utf8), sourceName: "slash.conf")
        #expect(slashResult.format == .tidewayConf)
        #expect(slashResult.nodeCount == 1)

        let hashCommentConf = """
        # generated config
        [Proxy]
        Hash Node = socks5, hash.example.net, 1080
        """
        let hashResult = try TidewaySubscriptionImporter.parse(data: Data(hashCommentConf.utf8), sourceName: "hash.conf")
        #expect(hashResult.format == .tidewayConf)
        #expect(hashResult.nodeCount == 1)

        let managedConf = """
        //!MANAGED-CONFIG https://example.com/sub.conf interval=86400
        [Proxy]
        Managed Node = socks5, managed.example.net, 1080
        """
        let managedResult = try TidewaySubscriptionImporter.parse(data: Data(managedConf.utf8), sourceName: "managed.conf")
        #expect(managedResult.format == .tidewayConf)
        #expect(managedResult.nodeCount == 1)

        let inlineCommentConf = """
        [Proxy] # inline comment
        Inline Node = socks5, inline.example.net, 1080
        """
        let inlineResult = try TidewaySubscriptionImporter.parse(data: Data(inlineCommentConf.utf8), sourceName: "inline.conf")
        #expect(inlineResult.format == .tidewayConf)
        #expect(inlineResult.nodeCount == 1)
    }

    @Test("H2: Preserves JSON array and JSONC array classification while rejecting malformed JSON")
    func preservesJSONArrayAndJSONCClassificationWhileRejectingMalformedJSON() throws {
        let singleLineArray = """
        [{"type":"trojan","tag":"Array Trojan","server":"arr.example.net","server_port":443,"password":"pw","tls":{"enabled":true,"server_name":"arr.example.net"}}]
        """
        let singleLineResult = try TidewaySubscriptionImporter.parse(
            data: Data(singleLineArray.utf8),
            sourceName: "single-array.json"
        )
        #expect(singleLineResult.format == .singBoxJSON)
        #expect(singleLineResult.nodeCount == 1)

        let jsoncArray = """
        // JSONC array subscription
        /* multi-line
           header comment */
        [
          {
            "type": "socks",
            "tag": "JSONC Socks",
            "server": "jsonc.example.net",
            "server_port": 1080,
          },
        ]
        """
        let jsoncResult = try TidewaySubscriptionImporter.parse(
            data: Data(jsoncArray.utf8),
            sourceName: "array.jsonc"
        )
        #expect(jsoncResult.format == .singBoxJSON)
        #expect(jsoncResult.nodeCount == 1)

        let inlineBracketCommentArray = """
        [ // opening bracket comment
          {"type":"socks","tag":"Inline Bracket Socks","server":"ib.example.net","server_port":1080}
        ]
        """
        let inlineBracketResult = try TidewaySubscriptionImporter.parse(
            data: Data(inlineBracketCommentArray.utf8),
            sourceName: "inline-bracket.jsonc"
        )
        #expect(inlineBracketResult.format == .singBoxJSON)
        #expect(inlineBracketResult.nodeCount == 1)

        let jsonObject = """
        /* sing-box root object */
        {
          "outbounds": [
            {"type":"socks","tag":"Obj Socks","server":"obj.example.net","server_port":1080}
          ]
        }
        """
        let objResult = try TidewaySubscriptionImporter.parse(data: Data(jsonObject.utf8), sourceName: "obj.jsonc")
        #expect(objResult.format == .singBoxJSON)
        #expect(objResult.nodeCount == 1)

        for emptyOrPrimitiveArray in ["[]", "[ ]", "[1, 2, 3]", "[true]"] {
            do {
                _ = try TidewaySubscriptionImporter.parse(
                    data: Data(emptyOrPrimitiveArray.utf8),
                    sourceName: "empty.json"
                )
                Issue.record("Expected no-nodes JSON error for \(emptyOrPrimitiveArray)")
            } catch {
                #expect(String(describing: error).contains("sing-box JSON 設定中未包含任何代理節點或 WireGuard 端點"))
            }
        }

        for malformedArray in ["[{\"invalid\"", "[1, 2, 3", "[{\"bad\": broken}]", "[foo, bar]"] {
            do {
                _ = try TidewaySubscriptionImporter.parse(
                    data: Data(malformedArray.utf8),
                    sourceName: "malformed.json"
                )
                Issue.record("Expected malformed JSON error for \(malformedArray)")
            } catch {
                #expect(String(describing: error).contains("sing-box JSON/JSONC 語法無效，無法解析訂閱"))
            }
        }
    }

    @Test("Tier-5 Bug 3 Regression: Clash YAML httpupgrade preserves lowercase host, mixed-case Host, and httpupgrade-opts")
    func clashYAMLHTTPUpgradePreservesCaseInsensitiveHostAndHTTPUpgradeOpts() throws {
        let yaml = """
        proxies:
          - name: HU-Lowercase-Host
            type: vless
            server: hu-lower.example.net
            port: 443
            uuid: 11111111-2222-4333-8444-555555555555
            tls: true
            network: httpupgrade
            ws-opts:
              path: /hu-lower
              headers:
                host: lower.example.com
          - name: HU-MixedCase-Host
            type: vless
            server: hu-upper.example.net
            port: 443
            uuid: 11111111-2222-4333-8444-555555555555
            tls: true
            network: httpupgrade
            ws-opts:
              path: /hu-upper
              headers:
                Host: upper.example.com
          - name: HU-Opts-Headers
            type: trojan
            server: hu-opts.example.net
            port: 443
            password: secret
            network: httpupgrade
            httpupgrade-opts:
              path: /hu-opts
              headers:
                host: opts-header.example.com
          - name: HU-Opts-DirectHost
            type: trojan
            server: hu-direct.example.net
            port: 443
            password: secret
            network: httpupgrade
            httpupgrade-opts:
              path: /hu-direct
              host: opts-direct.example.com
        """
        let result = try TidewaySubscriptionImporter.parse(data: Data(yaml.utf8), sourceName: "httpupgrade.yaml")
        #expect(result.format == .clashYAML)
        #expect(result.nodeCount == 4)

        let nodes = try result.decodedNodeObjects()
        let byTag = Dictionary(uniqueKeysWithValues: nodes.compactMap { ob in
            (ob["tag"] as? String).map { ($0, ob) }
        })

        let lowerT = try #require(byTag["HU-Lowercase-Host"]?["transport"] as? [String: Any])
        #expect(lowerT["type"] as? String == "httpupgrade")
        #expect(lowerT["path"] as? String == "/hu-lower")
        #expect(lowerT["host"] as? String == "lower.example.com")

        let upperT = try #require(byTag["HU-MixedCase-Host"]?["transport"] as? [String: Any])
        #expect(upperT["type"] as? String == "httpupgrade")
        #expect(upperT["path"] as? String == "/hu-upper")
        #expect(upperT["host"] as? String == "upper.example.com")

        let optsHeaderT = try #require(byTag["HU-Opts-Headers"]?["transport"] as? [String: Any])
        #expect(optsHeaderT["type"] as? String == "httpupgrade")
        #expect(optsHeaderT["path"] as? String == "/hu-opts")
        #expect(optsHeaderT["host"] as? String == "opts-header.example.com")

        let optsDirectT = try #require(byTag["HU-Opts-DirectHost"]?["transport"] as? [String: Any])
        #expect(optsDirectT["type"] as? String == "httpupgrade")
        #expect(optsDirectT["path"] as? String == "/hu-direct")
        #expect(optsDirectT["host"] as? String == "opts-direct.example.com")
    }
}
