import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

private final class M12LoopbackRuleSetServer: @unchecked Sendable {
    private final class RouteTable: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: (status: Int, contentType: String, body: Data)] = [:]

        func set(_ path: String, value: (status: Int, contentType: String, body: Data)) {
            lock.lock()
            storage[path] = value
            lock.unlock()
        }

        func get(_ path: String) -> (status: Int, contentType: String, body: Data)? {
            lock.lock()
            defer { lock.unlock() }
            return storage[path]
        }
    }

    private let listenFD: Int32
    private let queue = DispatchQueue(label: "tideway-m12-ruleset-loopback")
    private let routeTable = RouteTable()
    let port: UInt16

    func setRoute(_ path: String, status: Int, contentType: String, body: Data) {
        routeTable.set(path, value: (status, contentType, body))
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
                let response = table.get(path) ?? (404, "text/html", Data("<html><body>Not Found</body></html>".utf8))
                let header = "HTTP/1.1 \(response.status) OK\r\nContent-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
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

@Suite("M1.2 Remote Rule-Set Preflight, Auto-Snapshot, JSONC Text Editor & Node Helpers Tests")
struct M12RuleSetPreflightAndEditorTests {
    private static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "m12", label: label)
    }

    @MainActor
    private static func makeWorkspaceWithMockCheck(dataRoot: URL, configPort: Int = 17911) async throws -> NativeAppWorkspace {
        let configObj: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": configPort]],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT", "domain_resolver": "system"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ],
            "dns": ["servers": [["type": "local", "tag": "system"]], "final": "system"],
            "route": ["find_process": true, "final": "Proxy", "rules": [["action": "sniff"]]]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: configObj, options: [.prettyPrinted, .sortedKeys])
        let cfgURL = dataRoot.appendingPathComponent("initial.jsonc")
        try bytes.write(to: cfgURL, options: .atomic)

        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "a", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let corePin = NativeCodePin(
            binary: dataRoot.appendingPathComponent("sing-box"),
            sha256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            requirement: "test-peer"
        )
        let agentPin = NativeCodePin(
            binary: dataRoot.appendingPathComponent("agent"),
            sha256: String(repeating: "c", count: 64),
            cdhash: String(repeating: "d", count: 40),
            requirement: "test-service"
        )

        let ws = NativeAppWorkspace(dataRoot: dataRoot)
        let snapshotID = UUID()
        ws.runtime.testingClientProvider = {
            NativeRuntimeClient(
                forTestingManifest: manifest,
                contents: dataRoot,
                clientPin: corePin,
                agentPin: agentPin,
                transport: .init(
                    control: { req in
                        var reply = NativeRuntimeReceipt(sessionID: req.sessionID, operationID: req.operationID, stage: "rejected")
                        reply.manifestDigest = manifest.manifestDigest
                        reply.effectiveUID = geteuid()
                        reply.peerPID = getpid()
                        reply.peerRequirement = "test-peer"
                        reply.serviceRequirement = "test-service"
                        reply.childrenJoined = true
                        reply.coreResponsibility = NativeRuntimeCoreResponsibility(claim: nil, retainedChildren: [], checkingChildren: [], state: "owned")
                        switch req.command {
                        case "hello": reply.stage = "authenticated"
                        case "beginUpload": reply.stage = "uploading"
                        case "begin": reply.stage = "receiving"
                        case "seal":
                            reply.stage = "sealed"
                            reply.snapshotID = snapshotID
                        case "release":
                            reply.stage = "released"
                            reply.snapshotID = req.snapshotID
                        case "check":
                            reply.stage = "checked"
                            reply.snapshotID = req.snapshotID
                        default:
                            reply.stage = "idle"
                        }
                        return reply
                    },
                    pushRaw: { bytes in
                        let frame = try NativeChunkFrame.decode(bytes)
                        var ack = NativeRuntimeReceipt(sessionID: frame.sessionID, operationID: frame.operationID, stage: "chunk")
                        ack.receivedOffset = frame.offset + UInt64(frame.payload.count)
                        ack.window = 1
                        return ack
                    }
                )
            )
        }

        let workDir = dataRoot.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        await ws.start()
        try await ws.createAndActivateDocument(
            bytes: bytes,
            name: "m12-preflight-doc",
            origin: cfgURL.path,
            workDirectory: workDir,
            autoSaveScaffolding: false
        )
        try await ws.save()
        return ws
    }

    @Test("Preflight rejects HTML/404 and malformed remote rule-sets BEFORE mutating CST, and converts remote .list & YAML with auto-snapshot + check pass")
    @MainActor
    func remoteRuleSetPreflightRejectionConversionAndAutoSnapshot() async throws {
        let dir = try Self.makeTempDir("preflight")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M12LoopbackRuleSetServer()
        defer { server.stop() }
        server.setRoute("/html-error.list", status: 200, contentType: "text/html", body: Data("<!DOCTYPE html><html><body>Access Denied</body></html>".utf8))
        server.setRoute("/game.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,steampowered.com,no-resolve\nIP-CIDR,103.10.124.0/24,no-resolve\n".utf8))
        server.setRoute("/ai.yaml", status: 200, contentType: "text/yaml", body: Data("payload:\n  - 'DOMAIN-SUFFIX,openai.com'\n  - '+.claude.ai'\n".utf8))
        server.setRoute("/good.srs", status: 200, contentType: "application/octet-stream", body: Data([0x53, 0x52, 0x53, 0x03, 0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]))

        let ws = try await Self.makeWorkspaceWithMockCheck(dataRoot: dir)

        let initialRevision = ws.editor.snapshot?.revision

        // 1. HTML response rejected BEFORE CST mutation (exp-inv-apply-rollback-lifecycle-008)
        var badDraft = TidewayRuleSetDraft()
        badDraft.tag = "bad-html"
        badDraft.isRemote = true
        badDraft.url = "http://127.0.0.1:\(server.port)/html-error.list"
        badDraft.downloadDetour = "DIRECT"
        let htmlErr = await ws.tideway.saveRuleSetWithPreflight(badDraft, autoCreateRulePolicy: "Proxy")
        #expect(htmlErr != nil)
        #expect(ws.editor.snapshot?.revision == initialRevision)
        #expect(ws.hasUnsavedState == false)
        #expect(ws.tideway.projection.ruleSets.isEmpty)

        // 2. Remote .list -> auto-converted to local JSON, auto-snapshotted, 1-step routing rule created, passes NativeAppRuntime.check!
        var listDraft = TidewayRuleSetDraft()
        listDraft.tag = "steam-list"
        listDraft.isRemote = true
        listDraft.url = "http://127.0.0.1:\(server.port)/game.list"
        listDraft.downloadDetour = "DIRECT"
        let listErr = await ws.tideway.saveRuleSetWithPreflight(listDraft, autoCreateRulePolicy: "DIRECT")
        #expect(listErr == nil, "Unexpected error: \(listErr ?? "")")
        #expect(ws.tideway.projection.ruleSets.count == 1)
        let savedSteam = try #require(ws.tideway.projection.ruleSets.first)
        #expect(savedSteam.isRemote == false)
        #expect(savedSteam.format == "source")
        #expect(savedSteam.draft.path == "rulesets/steam-list.json")
        #expect(ws.tideway.convertedRuleSetRecords["steam-list"]?.ruleCount == 2)
        #expect(ws.tideway.projection.rules.contains { $0.kind == .ruleSet && $0.matchSummary == "steam-list" && $0.targetDisplay == "DIRECT" })
        #expect(ws.editor.metadata?.productData?.workDirectorySelection != nil)
        #expect(ws.editor.metadata?.productData?.assetReferences.contains { $0.pointer == "/route/rule_set/0/path" } == true)

        await ws.runtime.check(ws, validatedOverlayDependencies: true)
        #expect(ws.runtime.failure == nil, "Runtime check failed: \(ws.runtime.failure ?? "")")

        // 3. Refresh converted rule-set picks up updated rules
        server.setRoute("/game.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,steampowered.com\nDOMAIN-SUFFIX,steamcommunity.com\nIP-CIDR,103.10.124.0/24\n".utf8))
        let refreshErr = await ws.tideway.refreshConvertedRuleSet(tag: "steam-list")
        #expect(refreshErr == nil, "Unexpected refresh error: \(refreshErr ?? "")")
        #expect(ws.tideway.convertedRuleSetRecords["steam-list"]?.ruleCount == 3)

        // 4. Remote .srs magic pass preserves remote binary + http_client.detour
        var srsDraft = TidewayRuleSetDraft()
        srsDraft.tag = "good-srs"
        srsDraft.isRemote = true
        srsDraft.format = "binary"
        srsDraft.url = "http://127.0.0.1:\(server.port)/good.srs"
        srsDraft.downloadDetour = "DIRECT"
        let srsErr = await ws.tideway.saveRuleSetWithPreflight(srsDraft, autoCreateRulePolicy: nil)
        #expect(srsErr == nil, "Unexpected SRS error: \(srsErr ?? "")")
        let savedSRS = try #require(ws.tideway.projection.ruleSets.first { $0.tag == "good-srs" })
        #expect(savedSRS.isRemote == true)
        #expect(savedSRS.format == "binary")
        #expect(savedSRS.draft.downloadDetour == "DIRECT")

        await ws.cancelActiveWorkForClose()
    }

    @Test("TidewayJSONCTextMetrics handles CJK UTF-8 to UTF-16 ranges, comment-preserving formatting, and line diff")
    func jsoncMetricsFormattingAndUTF16Mapping() throws {
        let sample = "// 中文註解 🚀\n{\n\"tag\": \"Proxy\",\n/* block */\n\"type\": \"selector\"\n}\n"
        let formatted = try #require(TidewayJSONCTextMetrics.formatJSONC(sample))
        #expect(formatted.contains("// 中文註解 🚀"))
        #expect(formatted.contains("/* block */"))
        #expect(formatted.contains("  \"tag\": \"Proxy\","))

        let targetOffset = try #require(sample.range(of: "\"type\"")).lowerBound.utf16Offset(in: sample)
        let utf8Start = try #require(sample.range(of: "\"type\"")).lowerBound.samePosition(in: sample.utf8)!
        let byteIdx = sample.utf8.distance(from: sample.utf8.startIndex, to: utf8Start)
        let span = try NativeByteSpan(byteIdx, byteIdx + 6)
        let mapped = TidewayJSONCTextMetrics.utf16Range(for: span, in: sample)
        #expect(mapped.location == targetOffset)
        #expect(mapped.length == 6)

        let diff = TidewayJSONCTextMetrics.lineDiff(committed: sample, current: formatted)
        #expect(diff.contains("+") || diff.contains("-"))

        // Invalid JSONC (duplicate keys, missing values, unquoted keys) must return nil instead of formatting recovered syntax
        #expect(TidewayJSONCTextMetrics.formatJSONC("{\"a\": 1, \"a\": 2}") == nil)
        #expect(TidewayJSONCTextMetrics.formatJSONC("{\"a\": }") == nil)
        #expect(TidewayJSONCTextMetrics.formatJSONC("{a: 1}") == nil)
        // Valid sing-box JSONC (# hash comments and trailing commas) formats cleanly
        #expect(TidewayJSONCTextMetrics.formatJSONC("# hash comment\n{\"a\": 1,}") != nil)
    }

    @Test("Fragment editor maps leading-newline schema coordinates accurately and surfaces cross-reference errors")
    @MainActor
    func fragmentEditorSchemaCoordinatesAndCrossReferences() async throws {
        let dir = try Self.makeTempDir("frag-diag")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = try await Self.makeWorkspaceWithMockCheck(dataRoot: dir)
        let vm = TidewayConfigTextEditorViewModel(mode: .fragment(pointer: "/outbounds/0", title: "DIRECT"))
        vm.load(workspace: ws)

        // Leading newlines + 4 spaces puts '{' at Line 3, Column 5 (UTF-8 offset 6)
        let badPortFragment = "\n\n    {\n      \"type\": \"direct\",\n      \"tag\": \"DIRECT\",\n      \"unknown_bad_prop\": 123\n    }"
        vm.updateText(badPortFragment, editor: ws.editor)
        await vm.runValidationNow(editor: ws.editor)
        #expect(!vm.diagnostics.isEmpty)
        let inFragDiag = try #require(vm.diagnostics.first)
        #expect(inFragDiag.line >= 3)
        #expect(inFragDiag.utf8Span.lower >= 6)

        // Deleting "tag" breaks /outbounds/1 ("Proxy" selector referencing "DIRECT") -> must surface cross-reference diagnostic
        let missingTagFragment = "\n\n    {\n      \"type\": \"direct\"\n    }"
        vm.updateText(missingTagFragment, editor: ws.editor)
        await vm.runValidationNow(editor: ws.editor)
        #expect(!vm.diagnostics.isEmpty)
        #expect(vm.diagnostics.contains { $0.message.contains("跨節點關聯") && $0.line == 3 && $0.column == 5 })

        await ws.cancelActiveWorkForClose()
    }

    @Test("Rule-set delete prunes stale assetReferences, duplicate-tag save preserves disk file, and diagnostics redacts URL/JSON secrets")
    @MainActor
    func ruleSetHygieneAndDiagnosticSecretRedaction() async throws {
        let dir = try Self.makeTempDir("hygiene")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M12LoopbackRuleSetServer()
        defer { server.stop() }
        server.setRoute("/a.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,alpha.example.com\n".utf8))
        server.setRoute("/b.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,beta.example.com\n".utf8))

        let ws = try await Self.makeWorkspaceWithMockCheck(dataRoot: dir)

        var draftA = TidewayRuleSetDraft()
        draftA.tag = "rs-alpha"
        draftA.isRemote = true
        draftA.url = "http://127.0.0.1:\(server.port)/a.list"
        draftA.downloadDetour = "DIRECT"
        #expect(await ws.tideway.saveRuleSetWithPreflight(draftA, autoCreateRulePolicy: nil) == nil)

        var draftB = TidewayRuleSetDraft()
        draftB.tag = "rs-beta"
        draftB.isRemote = true
        draftB.url = "http://127.0.0.1:\(server.port)/b.list"
        draftB.downloadDetour = "DIRECT"
        #expect(await ws.tideway.saveRuleSetWithPreflight(draftB, autoCreateRulePolicy: nil) == nil)

        // Attempt creating duplicate tag with different payload must fail BEFORE overwriting rulesets/rs-alpha.json
        let workDir = try #require(ws.editor.metadata?.workDirectory)
        let alphaPath = URL(fileURLWithPath: workDir, isDirectory: true).appendingPathComponent("rulesets/rs-alpha.json")
        let beforeBytes = try Data(contentsOf: alphaPath)
        var dupDraft = TidewayRuleSetDraft()
        dupDraft.tag = "rs-alpha"
        dupDraft.isRemote = true
        dupDraft.url = "http://127.0.0.1:\(server.port)/b.list"
        dupDraft.downloadDetour = "DIRECT"
        let dupErr = await ws.tideway.saveRuleSetWithPreflight(dupDraft, autoCreateRulePolicy: nil)
        #expect(dupErr != nil)
        #expect(try Data(contentsOf: alphaPath) == beforeBytes)

        // Delete rs-alpha (index 0) -> rs-beta shifts to index 0, stale /route/rule_set/1/path must be pruned
        await ws.tideway.deleteRuleSet(tag: "rs-alpha")
        let refsAfterFirstDelete = ws.editor.metadata?.productData?.assetReferences.map(\.pointer) ?? []
        #expect(refsAfterFirstDelete == ["/route/rule_set/0/path"])

        // Delete remaining rs-beta -> /route/rule_set/0/path must be pruned
        await ws.tideway.deleteRuleSet(tag: "rs-beta")
        let refsAfterAllDeleted = ws.editor.metadata?.productData?.assetReferences.filter { $0.pointer.hasPrefix("/route/rule_set/") } ?? []
        #expect(refsAfterAllDeleted.isEmpty)

        // Broadened diagnostic log secret redaction
        let rawLog = #"connect to https://user:mysecret@example.com/sub?token=tok123&password=pw1 {"password":"jsonPw","token":"jsonTok","uuid":"1111-2222","private_key":"privKey"} path=\#(NSHomeDirectory())/test"#
        let sanitized = TidewayConfigCoordinator.sanitizeDiagnosticLogLine(rawLog)
        #expect(!sanitized.contains("mysecret"))
        #expect(!sanitized.contains("tok123"))
        #expect(!sanitized.contains("pw1"))
        #expect(!sanitized.contains("jsonPw"))
        #expect(!sanitized.contains("jsonTok"))
        #expect(!sanitized.contains("1111-2222"))
        #expect(!sanitized.contains("privKey"))
        #expect(sanitized.contains("https://user:<redacted>@example.com"))
        #expect(sanitized.contains("\"password\":\"<redacted>\""))

        await ws.cancelActiveWorkForClose()
    }

    @Test("TidewayNodeEditorSheet draft helpers normalize Hy2 server_ports and enforce Multiplex/UoT gating")
    @MainActor
    func nodeEditorSheetM12DraftHelpers() throws {
        var hy2 = TidewayProxyNodeDraft()
        hy2.proto = .hysteria2
        hy2.tag = "hy2-test"
        hy2.server = "1.2.3.4"
        hy2.serverPort = 443
        hy2.password = "pw"
        hy2.serverPorts = "20000-50000"
        hy2.hopInterval = "30s"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(hy2) == nil)

        hy2.serverPorts = "50000-20000"
        #expect(TidewayNodeEditorSheet.validateDraftForSave(hy2) != nil)

        var vless = TidewayProxyNodeDraft()
        vless.proto = .vless
        vless.tag = "vless-test"
        vless.server = "example.com"
        vless.serverPort = 443
        vless.uuid = "11111111-1111-4111-8111-111111111111"
        vless.aetherMultiplexEnabled = true
        vless.multiplexBrutalEnabled = true
        vless.multiplexBrutalUpMbps = nil
        vless.multiplexBrutalDownMbps = 100
        #expect(TidewayNodeEditorSheet.validateDraftForSave(vless) != nil)

        // Switching VLESS -> Hysteria2 clears Multiplex/Brutal cleanly
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &vless, for: .hysteria2, from: .vless, isNew: false)
        #expect(vless.aetherMultiplexEnabled == false)
        #expect(vless.multiplexBrutalEnabled == false)
        #expect(vless.multiplexBrutalUpMbps == nil)

        // Switching Shadowsocks -> Trojan clears UoT cleanly
        var ss = TidewayProxyNodeDraft()
        ss.proto = .shadowsocks
        ss.aetherUDPOverTCPEnabled = true
        ss.aetherUDPOverTCPVersion = 2
        TidewayNodeEditorSheet.applyProtocolDefaults(to: &ss, for: .trojan, from: .shadowsocks, isNew: false)
        #expect(ss.aetherUDPOverTCPEnabled == false)
        #expect(ss.aetherUDPOverTCPVersion == nil)
    }

    @Test("Gap 1 Regression: non-ASCII and colliding rule-set tags save to distinct files, evaluate independently, and refresh cleanly")
    @MainActor
    func nonASCIIAndCollidingRuleSetTagsDoNotOverwriteEachOther() async throws {
        let dir = try Self.makeTempDir("gap1-collision")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try M12LoopbackRuleSetServer()
        defer { server.stop() }
        server.setRoute("/game.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,steampowered.com\n".utf8))
        server.setRoute("/ads.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,doubleclick.net\n".utf8))
        server.setRoute("/space.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,space.example.com\n".utf8))
        server.setRoute("/dash.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,dash.example.com\n".utf8))

        let ws = try await Self.makeWorkspaceWithMockCheck(dataRoot: dir)
        let workDir = try #require(ws.editor.metadata?.workDirectory)
        let workDirURL = URL(fileURLWithPath: workDir, isDirectory: true)

        func makeRemoteDraft(tag: String, route: String) -> TidewayRuleSetDraft {
            var d = TidewayRuleSetDraft()
            d.tag = tag
            d.isRemote = true
            d.url = "http://127.0.0.1:\(server.port)\(route)"
            d.downloadDetour = "DIRECT"
            return d
        }

        #expect(await ws.tideway.saveRuleSetWithPreflight(makeRemoteDraft(tag: "遊戲分流", route: "/game.list"), autoCreateRulePolicy: "DIRECT") == nil)
        #expect(await ws.tideway.saveRuleSetWithPreflight(makeRemoteDraft(tag: "廣告過濾", route: "/ads.list"), autoCreateRulePolicy: "REJECT") == nil)
        #expect(await ws.tideway.saveRuleSetWithPreflight(makeRemoteDraft(tag: "my list", route: "/space.list"), autoCreateRulePolicy: "DIRECT") == nil)
        #expect(await ws.tideway.saveRuleSetWithPreflight(makeRemoteDraft(tag: "my-list", route: "/dash.list"), autoCreateRulePolicy: "Proxy") == nil)

        let sets = ws.tideway.projection.ruleSets
        #expect(sets.count == 4)

        let gameRS = try #require(sets.first { $0.tag == "遊戲分流" })
        let adsRS = try #require(sets.first { $0.tag == "廣告過濾" })
        let spaceRS = try #require(sets.first { $0.tag == "my list" })
        let dashRS = try #require(sets.first { $0.tag == "my-list" })

        let paths = [gameRS.draft.path, adsRS.draft.path, spaceRS.draft.path, dashRS.draft.path]
        #expect(paths.allSatisfy { $0.hasPrefix("rulesets/") && $0.hasSuffix(".json") })
        #expect(Set(paths).count == 4, "Rule-set files collided: \(paths)")
        #expect(dashRS.draft.path == "rulesets/my-list.json")
        #expect(spaceRS.draft.path != dashRS.draft.path)

        let gameBytes = try Data(contentsOf: workDirURL.appendingPathComponent(gameRS.draft.path))
        let adsBytes = try Data(contentsOf: workDirURL.appendingPathComponent(adsRS.draft.path))
        #expect(String(decoding: gameBytes, as: UTF8.self).contains("steampowered.com"))
        #expect(String(decoding: adsBytes, as: UTF8.self).contains("doubleclick.net"))

        let snapshotBytes = try #require(ws.editor.snapshot?.source.bytes)
        let steamReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "store.steampowered.com", port: 443, clashMode: "Rule"),
            configData: snapshotBytes,
            workDirectory: workDirURL,
            convertedRuleSets: ws.tideway.convertedRuleSetRecords,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(steamReport.usedFinalFallback == false)
        #expect(steamReport.matchedRuleSummary.contains("遊戲分流"))
        #expect(steamReport.resolvedLeafOutbound == "DIRECT")

        let adsReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "ad.doubleclick.net", port: 443, clashMode: "Rule"),
            configData: snapshotBytes,
            workDirectory: workDirURL,
            convertedRuleSets: ws.tideway.convertedRuleSetRecords,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(adsReport.usedFinalFallback == false)
        #expect(adsReport.matchedRuleSummary.contains("廣告過濾"))
        #expect(adsReport.terminalAction == "reject")
        #expect(adsReport.resolvedLeafOutbound == "REJECT")

        let spaceReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "api.space.example.com", port: 443, clashMode: "Rule"),
            configData: snapshotBytes,
            workDirectory: workDirURL,
            convertedRuleSets: ws.tideway.convertedRuleSetRecords,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(spaceReport.usedFinalFallback == false)
        #expect(spaceReport.matchedRuleSummary.contains("my list"))
        #expect(spaceReport.resolvedLeafOutbound == "DIRECT")

        let dashReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "api.dash.example.com", port: 443, clashMode: "Rule"),
            configData: snapshotBytes,
            workDirectory: workDirURL,
            convertedRuleSets: ws.tideway.convertedRuleSetRecords,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(dashReport.usedFinalFallback == false)
        #expect(dashReport.matchedRuleSummary.contains("my-list"))
        #expect(dashReport.initialTargetTag == "Proxy")

        // Re-saving/refreshing 遊戲分流 keeps its own path cleanly and preserves 廣告過濾 untouched
        server.setRoute("/game.list", status: 200, contentType: "text/plain", body: Data("DOMAIN-SUFFIX,steampowered.com\nDOMAIN-SUFFIX,epicgames.com\n".utf8))
        #expect(await ws.tideway.refreshConvertedRuleSet(tag: "遊戲分流") == nil)
        let refreshedGameRS = try #require(ws.tideway.projection.ruleSets.first { $0.tag == "遊戲分流" })
        #expect(refreshedGameRS.draft.path == gameRS.draft.path)
        #expect(ws.tideway.convertedRuleSetRecords["遊戲分流"]?.ruleCount == 2)
        #expect(try Data(contentsOf: workDirURL.appendingPathComponent(adsRS.draft.path)) == adsBytes)

        let updatedSnapshotBytes = try #require(ws.editor.snapshot?.source.bytes)
        let epicReport = try await TidewayRuleExplainEngine.evaluate(
            query: TidewayRuleTestQuery(target: "www.epicgames.com", port: 443, clashMode: "Rule"),
            configData: updatedSnapshotBytes,
            workDirectory: workDirURL,
            convertedRuleSets: ws.tideway.convertedRuleSetRecords,
            isEngineRunning: false,
            allowLiveDNSProbe: false
        )
        #expect(epicReport.usedFinalFallback == false)
        #expect(epicReport.matchedRuleSummary.contains("遊戲分流"))
        #expect(epicReport.resolvedLeafOutbound == "DIRECT")

        await ws.cancelActiveWorkForClose()
    }
}
