import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

private final class M22LoopbackSubscriptionServer: @unchecked Sendable {
    struct RouteResponse: Sendable {
        let status: Int
        let headers: [String: String]
        let body: Data
    }

    private final class RouteTable: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: RouteResponse] = [:]
        private var requestCounts: [String: Int] = [:]

        func set(_ path: String, response: RouteResponse) {
            lock.lock()
            storage[path] = response
            lock.unlock()
        }

        func handleRequest(for path: String) -> RouteResponse? {
            lock.lock()
            defer { lock.unlock() }
            requestCounts[path, default: 0] += 1
            return storage[path]
        }

        func count(for path: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            return requestCounts[path] ?? 0
        }
    }

    private let listenFD: Int32
    private let queue = DispatchQueue(label: "tideway-m22-subscription-loopback")
    private let routeTable = RouteTable()
    let port: UInt16

    func setRoute(_ path: String, status: Int = 200, headers: [String: String] = [:], body: Data) {
        routeTable.set(path, response: RouteResponse(status: status, headers: headers, body: body))
    }

    func requestCount(for path: String) -> Int {
        routeTable.count(for: path)
    }

    init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindOK = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOK == 0, Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        var assigned = sockaddr_in()
        var assignedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &assignedLen)
            }
        }

        self.listenFD = fd
        self.port = UInt16(bigEndian: assigned.sin_port)

        let table = routeTable
        queue.async {
            while true {
                let clientFD = Darwin.accept(fd, nil, nil)
                if clientFD < 0 { break }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.read(clientFD, &buffer, buffer.count)
                let req = n > 0 ? String(decoding: buffer.prefix(n), as: UTF8.self) : ""
                let firstLine = req.components(separatedBy: "\r\n").first ?? ""
                let parts = firstLine.split(separator: " ")
                let path = parts.count >= 2 ? String(parts[1]) : "/"
                let response = table.handleRequest(for: path) ?? RouteResponse(
                    status: 404,
                    headers: ["Content-Type": "text/html"],
                    body: Data("<html><body>Not Found</body></html>".utf8)
                )
                var header = "HTTP/1.1 \(response.status) OK\r\n"
                if response.headers["Content-Type"] == nil {
                    header += "Content-Type: text/plain; charset=utf-8\r\n"
                }
                for (k, v) in response.headers {
                    header += "\(k): \(v)\r\n"
                }
                header += "Content-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(response.body)
                payload.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    var sent = 0
                    while sent < payload.count {
                        let w = Darwin.write(clientFD, base.advanced(by: sent), payload.count - sent)
                        if w <= 0 { break }
                        sent += w
                    }
                }
                Darwin.close(clientFD)
            }
        }
    }

    func stop() {
        Darwin.shutdown(listenFD, SHUT_RDWR)
        Darwin.close(listenFD)
    }

    deinit {
        stop()
    }
}

@Suite("M2.2 Subscription Dashboard, Auto-Update, Clipboard Import & Dynamic Grouping Tests")
struct TidewayM22SubscriptionAndGroupingTests {
    private static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "m22", label: label)
    }

    @MainActor
    private static func makeWorkspace(dataRoot: URL, initialJSONC: String? = nil) async throws -> NativeAppWorkspace {
        let defaultJSONC = """
        // 保留頂部註解
        {
          "x_keep_custom": "v20.13", // 保留未知欄位與行尾註解
          "log": { "level": "info" },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 17931 }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": {
            "servers": [{ "type": "local", "tag": "system" }],
            "final": "system"
          },
          "route": {
            "find_process": true,
            "final": "Proxy",
            "rules": [{ "action": "sniff" }]
          }
        }
        """
        let cfgBytes = Data((initialJSONC ?? defaultJSONC).utf8)
        let cfgURL = dataRoot.appendingPathComponent("initial.jsonc")
        try cfgBytes.write(to: cfgURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        let workDir = dataRoot.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        await ws.start()
        try await ws.createAndActivateDocument(
            bytes: cfgBytes,
            name: "m22-doc",
            origin: cfgURL.path,
            workDirectory: workDir,
            autoSaveScaffolding: false
        )
        try await ws.save()
        return ws
    }

    @Test("Captures Subscription-Userinfo over loopback HTTP, filters exclusion keywords, disambiguates colliding tags, and persists across reopen")
    @MainActor
    func loopbackSubscriptionUserinfoExclusionAndPersistence() async throws {
        let dir = try Self.makeTempDir("userinfo-persist")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M22LoopbackSubscriptionServer()
        defer { server.stop() }

        let subAText = """
        trojan://pass1@hk-01.example.net:443?sni=hk-01.example.net#香港 01
        vless://11111111-2222-4333-8444-555555555555@jp-01.example.net:443?security=tls&sni=jp-01.example.net#日本 01
        trojan://info@info.example.net:443#剩餘流量：100GB
        trojan://info@info.example.net:443#官網地址：example.net
        """
        let subABase64 = Data(subAText.utf8).base64EncodedString()
        server.setRoute(
            "/sub-a",
            headers: [
                "subscription-userinfo": "upload=1073741824; download=21474836480; total=107374182400; expire=1893456000"
            ],
            body: Data(subABase64.utf8)
        )

        let subBYAML = """
        proxies:
          - name: "香港 01"
            type: ss
            server: hk-ss.example.net
            port: 8388
            cipher: aes-256-gcm
            password: "subb-password"
        """
        server.setRoute("/sub-b.yaml", body: Data(subBYAML.utf8))

        let ws = try await Self.makeWorkspace(dataRoot: dir)
        await ws.tideway.addOrUpdateSubscription(
            name: "機場 A",
            urlOrPath: "http://127.0.0.1:\(server.port)/sub-a",
            excludeKeywords: "剩餘流量, 官網",
            updateInterval: .twelveHours
        )
        #expect(ws.tideway.bannerMessage == nil)
        #expect(ws.tideway.managedSubscriptions.count == 1)

        let subA = try #require(ws.tideway.managedSubscriptions.first)
        #expect(subA.nodeTags == ["香港 01", "日本 01"])
        #expect(subA.detectedFormat == .base64URIList)
        #expect(subA.updateInterval == .twelveHours)
        #expect(subA.userinfo?.upload == 1073741824)
        #expect(subA.userinfo?.download == 21474836480)
        #expect(subA.userinfo?.total == 107374182400)
        #expect(subA.userinfo?.expire == 1893456000)

        // Add second subscription with colliding tag "香港 01" — must disambiguate instead of overwriting Sub A's node
        await ws.tideway.addOrUpdateSubscription(
            name: "機場 B",
            urlOrPath: "http://127.0.0.1:\(server.port)/sub-b.yaml"
        )
        #expect(ws.tideway.managedSubscriptions.count == 2)
        let subB = try #require(ws.tideway.managedSubscriptions.last)
        #expect(subB.nodeTags == ["香港 01 (2)"])
        #expect(subB.detectedFormat == .clashYAML)
        let allNodeTags = ws.tideway.projection.nodes.map(\.tag)
        #expect(allNodeTags.contains("香港 01"))
        #expect(allNodeTags.contains("日本 01"))
        #expect(allNodeTags.contains("香港 01 (2)"))

        // If exclusion keywords exclude ALL nodes, reject cleanly without wiping existing nodes
        await ws.tideway.updateSubscriptionSettings(
            id: subA.id,
            updateInterval: .twelveHours,
            excludeKeywords: "香港, 日本, 剩餘, 官網",
            reapplyFilterNow: true
        )
        #expect(ws.tideway.bannerMessage != nil)
        #expect(ws.tideway.projection.nodes.map(\.tag).contains("香港 01"))

        await ws.cancelActiveWorkForClose()

        // Reopen workspace from disk and verify persisted userinfo/settings survived
        let ws2 = NativeAppWorkspace(dataRoot: dir)
        await ws2.start()
        defer { Task { @MainActor in await ws2.cancelActiveWorkForClose() } }
        let reloadedA = try #require(ws2.tideway.managedSubscriptions.first { $0.name == "機場 A" })
        #expect(reloadedA.userinfo?.total == 107374182400)
        #expect(reloadedA.updateInterval == .twelveHours)
        #expect(reloadedA.detectedFormat == .base64URIList)
        #expect(ws2.tideway.isSubscriptionAutoRefreshScheduled)
        await ws2.cancelActiveWorkForClose()
        #expect(!ws2.tideway.isSubscriptionAutoRefreshScheduled)
    }

    @Test("Decodes legacy tideway-subscriptions-<docID>.json without M2.2 fields")
    @MainActor
    func decodesLegacyManagedSubscriptionJSON() async throws {
        let dir = try Self.makeTempDir("legacy-sub")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = try await Self.makeWorkspace(dataRoot: dir)
        let docID = try #require(ws.activeDocument?.id)
        await ws.cancelActiveWorkForClose()

        let legacyJSON = """
        [
          {
            "id": "11111111-1111-4111-8111-111111111111",
            "lastUpdatedAt": "2026-10-01T00:00:00Z",
            "name": "Legacy Sub",
            "nodeTags": ["HK-Legacy"],
            "source": "https://example.com/sub"
          }
        ]
        """
        let subFile = dir.appendingPathComponent("tideway-subscriptions-\(docID.uuidString).json")
        try Data(legacyJSON.utf8).write(to: subFile, options: .atomic)

        let ws2 = NativeAppWorkspace(dataRoot: dir)
        await ws2.start()
        let loaded = try #require(ws2.tideway.managedSubscriptions.first)
        #expect(loaded.name == "Legacy Sub")
        #expect(loaded.updateInterval == .manual)
        #expect(loaded.excludeKeywords == "")
        #expect(loaded.userinfo == nil)
        #expect(loaded.detectedFormat == nil)
        #expect(!ws2.tideway.isSubscriptionAutoRefreshScheduled)
        await ws2.cancelActiveWorkForClose()
    }

    @Test("Auto-update scheduler triggers only due subscriptions and skips manual or fresh ones")
    @MainActor
    func autoUpdateSchedulerDueCheck() async throws {
        let dir = try Self.makeTempDir("scheduler")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M22LoopbackSubscriptionServer()
        defer { server.stop() }
        server.setRoute("/auto-sub", body: Data("trojan://p1@a.example.net:443#AutoNode".utf8))
        server.setRoute("/manual-sub", body: Data("trojan://p2@m.example.net:443#ManualNode".utf8))

        let ws = try await Self.makeWorkspace(dataRoot: dir)
        await ws.tideway.addOrUpdateSubscription(
            name: "Auto",
            urlOrPath: "http://127.0.0.1:\(server.port)/auto-sub",
            updateInterval: .sixHours
        )
        await ws.tideway.addOrUpdateSubscription(
            name: "Manual",
            urlOrPath: "http://127.0.0.1:\(server.port)/manual-sub",
            updateInterval: .manual
        )
        #expect(ws.tideway.isSubscriptionAutoRefreshScheduled)
        #expect(server.requestCount(for: "/auto-sub") == 1)
        #expect(server.requestCount(for: "/manual-sub") == 1)

        // Not due yet (+1h)
        await ws.tideway.runDueSubscriptionUpdatesIfNeeded(now: Date().addingTimeInterval(3600))
        #expect(server.requestCount(for: "/auto-sub") == 1)
        #expect(server.requestCount(for: "/manual-sub") == 1)

        // Due (+7h) -> refreshes Auto only, skips Manual
        await ws.tideway.runDueSubscriptionUpdatesIfNeeded(now: Date().addingTimeInterval(7 * 3600))
        #expect(server.requestCount(for: "/auto-sub") == 2)
        #expect(server.requestCount(for: "/manual-sub") == 1)

        await ws.cancelActiveWorkForClose()
        #expect(!ws.tideway.isSubscriptionAutoRefreshScheduled)
    }

    @Test("Clipboard import appends nodes without clobbering existing nodes and reconciles dynamic keyword/regex policy groups while preserving CST comments and schema validity")
    @MainActor
    func clipboardImportAndDynamicPolicyGrouping() async throws {
        let dir = try Self.makeTempDir("clipboard-grouping")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = try await Self.makeWorkspace(dataRoot: dir)

        // 1. Create dynamic keyword group (selector) and dynamic regex group (urltest)
        var hkDraft = TidewayPolicyGroupDraft()
        hkDraft.tag = "香港節點"
        hkDraft.kind = .selector
        let hkRule = TidewayPolicyGroupFilterRule(
            groupTag: "香港節點",
            mode: .keyword,
            includePattern: "香港, HK",
            excludePattern: "倍率"
        )
        await ws.tideway.savePolicyGroup(hkDraft, filterRule: hkRule)
        #expect(ws.tideway.bannerMessage == nil)

        var jpAutoDraft = TidewayPolicyGroupDraft()
        jpAutoDraft.tag = "日本自動"
        jpAutoDraft.kind = .urltest
        let jpRule = TidewayPolicyGroupFilterRule(
            groupTag: "日本自動",
            mode: .regex,
            includePattern: "(?i)(日本|JP|Tokyo)",
            excludePattern: "維護"
        )
        await ws.tideway.savePolicyGroup(jpAutoDraft, filterRule: jpRule)
        #expect(ws.tideway.bannerMessage == nil)

        // Invalid regex must fail validation without corrupting rules
        var badDraft = TidewayPolicyGroupDraft()
        badDraft.tag = "BadRegex"
        let badRule = TidewayPolicyGroupFilterRule(groupTag: "BadRegex", mode: .regex, includePattern: "[unclosed", excludePattern: "")
        await ws.tideway.savePolicyGroup(badDraft, filterRule: badRule)
        #expect(ws.tideway.bannerMessage != nil)
        #expect(ws.tideway.filterRule(for: "BadRegex") == nil)
        ws.tideway.bannerMessage = nil

        // 2. Import initial nodes via clipboard
        let clipBatch1 = """
        trojan://p1@hk1.example.net:443?sni=hk1.example.net#香港 BGP 01
        trojan://p2@hk2.example.net:443?sni=hk2.example.net#HK 高倍率 02
        vless://11111111-2222-4333-8444-555555555555@jp1.example.net:443?security=tls&sni=jp1.example.net#日本 Tokyo 01
        """
        let imported1 = await ws.tideway.importNodesFromClipboard(rawTextOverride: clipBatch1)
        #expect(imported1)

        // 3. Import a second clipboard batch (with a colliding tag + new WireGuard endpoint) -> must NOT clobber first batch!
        let wgPriv = Data(repeating: 0x41, count: 32).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
        let wgPub = Data(repeating: 0x42, count: 32).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
        let clipBatch2 = """
        trojan://p3@hk3.example.net:443?sni=hk3.example.net#香港 BGP 01
        wireguard://\(wgPriv)@wg-jp.example.net:51820?publickey=\(wgPub)&address=10.66.66.2/32#JP WireGuard
        trojan://p4@jp-maint.example.net:443?sni=jp-maint.example.net#日本 維護中
        """
        let imported2 = await ws.tideway.importNodesFromClipboard(rawTextOverride: clipBatch2)
        #expect(imported2)

        let hkGroup = try #require(ws.tideway.projection.policyGroups.first { $0.tag == "香港節點" })
        #expect(hkGroup.members == ["香港 BGP 01", "香港 BGP 01 (2)"])
        let jpGroup = try #require(ws.tideway.projection.policyGroups.first { $0.tag == "日本自動" })
        #expect(jpGroup.members == ["日本 Tokyo 01", "JP WireGuard"])

        // 4. Delete a node and verify dynamic policy group updates automatically
        await ws.tideway.deleteProxyNode(tag: "香港 BGP 01")
        let hkGroupAfterDelete = try #require(ws.tideway.projection.policyGroups.first { $0.tag == "香港節點" })
        #expect(hkGroupAfterDelete.members == ["香港 BGP 01 (2)"])

        // 5. Verify CST comments, unknown fields, and strict sing-box schema (no custom keys in /outbounds/i)
        let savedBytes = try #require(ws.editor.snapshot?.source.bytes)
        let savedText = String(decoding: savedBytes, as: UTF8.self)
        #expect(savedText.contains("// 保留頂部註解"))
        #expect(savedText.contains("\"x_keep_custom\": \"v20.13\""))

        let jsonBytes = try JSONCDocument(savedBytes).jsonData()
        let root = try #require(try JSONSerialization.jsonObject(with: jsonBytes) as? [String: Any])
        let outbounds = try #require(root["outbounds"] as? [[String: Any]])
        for outbound in outbounds {
            let type = outbound["type"] as? String
            if type == "selector" || type == "urltest" {
                #expect(outbound["filter"] == nil)
                #expect(outbound["x_filter"] == nil)
            }
        }

        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Catalog/sing-box.schema.json")
        if FileManager.default.fileExists(atPath: schemaURL.path) {
            let schemaBytes = try Data(contentsOf: schemaURL)
            var cleanRoot = root
            cleanRoot.removeValue(forKey: "x_keep_custom")
            let cleanBytes = try JSONSerialization.data(withJSONObject: cleanRoot, options: [.prettyPrinted, .sortedKeys])
            let schemaDiags = await ws.editor.evaluateEphemeralSchema(bytes: cleanBytes, schemaBytes: schemaBytes)
            let schemaErrors = schemaDiags.filter(\.isError)
            #expect(schemaErrors.isEmpty, "Unexpected schema errors: \(schemaErrors.map(\.message))")
        }

        let singBoxBin = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        if FileManager.default.isExecutableFile(atPath: singBoxBin.path) {
            var checkRoot = root
            checkRoot.removeValue(forKey: "x_keep_custom")
            let checkBytes = try JSONSerialization.data(withJSONObject: checkRoot, options: [.prettyPrinted, .sortedKeys])
            let checkCfg = dir.appendingPathComponent("final-check.json")
            try checkBytes.write(to: checkCfg, options: .atomic)
            let proc = Process()
            proc.executableURL = singBoxBin
            proc.arguments = ["check", "-c", checkCfg.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(proc.terminationStatus == 0, "sing-box check failed: \(stderr)")
        }

        await ws.cancelActiveWorkForClose()
    }

    @Test("addOrUpdateSubscription rolls back both CST and managedSubscriptions when syncAndReload fails")
    @MainActor
    func addOrUpdateSubscriptionRollsBackOnSyncFailure() async throws {
        let dir = try Self.makeTempDir("sub-rollback")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M22LoopbackSubscriptionServer()
        defer { server.stop() }
        server.setRoute("/sub-valid", body: Data("trojan://p1@ok.example.net:443?sni=ok.example.net#Initial-Node".utf8))
        server.setRoute("/sub-replacement", body: Data("trojan://p2@new.example.net:443?sni=new.example.net#Replacement-Node".utf8))

        let ws = try await Self.makeWorkspace(dataRoot: dir)

        // Install an unresolvable overlay patch to make syncAndReload(applyToRunningCore: false) fail on preview blockers
        try ws.overlays.createLayer()
        let layerID = try #require(ws.overlays.selectedID)
        var brokenState = ws.overlays.state
        let layerIdx = try #require(brokenState.layers.firstIndex(where: { $0.id == layerID }))
        brokenState.layers[layerIdx].enabled = true
        brokenState.layers[layerIdx].patches.append(
            NativeEditableOverlayPatch(
                id: UUID(),
                action: .replaceValue,
                pointer: "/nonexistent/rollback_blocker",
                keyToken: nil,
                payload: Data("\"broken\"".utf8)
            )
        )
        try ws.editor.installOverlayState(brokenState)
        try await ws.save()

        // 1. New subscription add fails syncAndReload -> both CST and managedSubscriptions roll back cleanly
        await ws.tideway.addOrUpdateSubscription(
            name: "FailingSub",
            urlOrPath: "http://127.0.0.1:\(server.port)/sub-valid"
        )
        #expect(ws.tideway.bannerMessage != nil)
        #expect(ws.tideway.managedSubscriptions.isEmpty)
        #expect(ws.tideway.projection.nodes.isEmpty)
        #expect(ws.tideway.projection.policyGroups.first { $0.tag == "Proxy" }?.members == ["DIRECT"])
        #expect(!ws.hasUnsavedState)

        // 2. Disable broken overlay layer and add Initial-Node subscription
        var cleanState = ws.overlays.state
        cleanState.layers[layerIdx].enabled = false
        try ws.editor.installOverlayState(cleanState)
        try await ws.save()

        await ws.tideway.addOrUpdateSubscription(
            name: "StableSub",
            urlOrPath: "http://127.0.0.1:\(server.port)/sub-valid"
        )
        #expect(ws.tideway.bannerMessage == nil)
        #expect(ws.tideway.managedSubscriptions.count == 1)
        let subID = try #require(ws.tideway.managedSubscriptions.first?.id)
        #expect(ws.tideway.managedSubscriptions.first?.nodeTags == ["Initial-Node"])
        #expect(ws.tideway.projection.nodes.map(\.tag) == ["Initial-Node"])

        // 3. Re-enable broken overlay layer and refresh existing subscription -> CST & nodeTags roll back to Initial-Node, lastError recorded
        brokenState = ws.overlays.state
        brokenState.layers[layerIdx].enabled = true
        try ws.editor.installOverlayState(brokenState)
        try await ws.save()

        await ws.tideway.addOrUpdateSubscription(
            name: "StableSub",
            urlOrPath: "http://127.0.0.1:\(server.port)/sub-replacement",
            existingID: subID
        )
        #expect(ws.tideway.bannerMessage != nil)
        #expect(ws.tideway.managedSubscriptions.count == 1)
        #expect(ws.tideway.managedSubscriptions.first?.nodeTags == ["Initial-Node"])
        #expect(ws.tideway.managedSubscriptions.first?.lastError != nil)
        #expect(ws.tideway.projection.nodes.map(\.tag) == ["Initial-Node"])
        #expect(ws.tideway.projection.policyGroups.first { $0.tag == "Proxy" }?.members == ["Initial-Node"])
        #expect(!ws.hasUnsavedState)

        // 4. Disable overlay again and verify R2 normalized nodes pass NativeValidation (sing-box.schema.json)
        cleanState = ws.overlays.state
        cleanState.layers[layerIdx].enabled = false
        try ws.editor.installOverlayState(cleanState)
        try await ws.save()

        let r2URIs = """
        hy2://hy2pass@hy2hop.example.net:443?mport=20000-20099&hop_interval=30#Hy2-R2
        tuic://33333333-4444-4555-8666-777777777777:pw@tuic.example.net:443?heartbeat=10#TUIC-R2
        anytls://pw@any.example.net:443?idle_session_check_interval=30&idle_session_timeout=45#AnyTLS-R2
        vless://11111111-2222-4333-8444-555555555555@vless.example.net:443?security=reality&pbk=dGVzdC1yZWFsaXR5LXB1YmxpYy1rZXktMDAwMDAwMDE&sid=abc&flow=xtls-rprx-vision-udp443#VLESS-R2
        """
        let r2Imported = await ws.tideway.importNodesFromClipboard(rawTextOverride: r2URIs)
        #expect(r2Imported)
        let savedBytes = try #require(ws.editor.snapshot?.source.bytes)
        let jsonBytes = try JSONCDocument(savedBytes).jsonData()
        let root = try #require(try JSONSerialization.jsonObject(with: jsonBytes) as? [String: Any])
        var cleanRoot = root
        cleanRoot.removeValue(forKey: "x_keep_custom")
        let cleanBytes = try JSONSerialization.data(withJSONObject: cleanRoot, options: [.prettyPrinted, .sortedKeys])
        let schemaURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Catalog/sing-box.schema.json")
        if FileManager.default.fileExists(atPath: schemaURL.path) {
            let schemaBytes = try Data(contentsOf: schemaURL)
            let schemaDiags = await ws.editor.evaluateEphemeralSchema(bytes: cleanBytes, schemaBytes: schemaBytes)
            let schemaErrors = schemaDiags.filter(\.isError)
            #expect(schemaErrors.isEmpty, "Unexpected R2 schema errors: \(schemaErrors.map(\.message))")
        }

        await ws.cancelActiveWorkForClose()
    }
}
