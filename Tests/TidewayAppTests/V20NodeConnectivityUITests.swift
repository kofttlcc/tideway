import Darwin
import Foundation
import SwiftUI
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

private enum V20ConnectivityUITestHarness {
    static func makePrivateTempDir(_ label: String) throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("tideway-v20.1-conn-ui-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: raw,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if let resolved = Darwin.realpath(raw.path, nil) {
            defer { Darwin.free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return raw.resolvingSymlinksInPath()
    }

    static func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "local.tideway.test.connectivity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (suiteName, defaults)
    }

    static func makeNodeSummary(tag: String, type: String = "socks") -> TidewayProxyNodeSummary {
        TidewayProxyNodeSummary(
            id: "/outbounds/0",
            pointer: "/outbounds/0",
            tag: tag,
            type: type,
            protocolBadge: type.uppercased(),
            endpointSummary: "127.0.0.1:1080",
            tlsBadge: nil,
            isKnownProtocol: true,
            draft: nil
        )
    }

    static func makeConfigBytes(
        nodes: [(tag: String, server: String, port: Int)],
        groupMembers: [String]
    ) throws -> Data {
        var outbounds: [[String: Any]] = nodes.map { node in
            [
                "type": "socks",
                "tag": node.tag,
                "server": node.server,
                "server_port": node.port
            ]
        }
        outbounds.append(["type": "direct", "tag": "DIRECT"])
        outbounds.append(["type": "block", "tag": "REJECT"])
        outbounds.append([
            "type": "selector",
            "tag": "Proxy",
            "outbounds": groupMembers,
            "default": groupMembers.first ?? "DIRECT"
        ])
        let root: [String: Any] = [
            "log": ["level": "warn"],
            "experimental": [
                "clash_api": [
                    "external_controller": "127.0.0.1:9090"
                ]
            ],
            "inbounds": [
                [
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": 7890
                ]
            ],
            "outbounds": outbounds,
            "route": [
                "rules": [],
                "final": "Proxy",
                "find_process": true
            ]
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])
    }

    static func makeWorkerReceipt(instanceID: UUID = UUID(), alive: Bool) -> NativeProcessReceipt {
        let dir = NativeDirectoryPin(path: "/tmp", device: 1, inode: 1)
        let sha = String(repeating: "a", count: 64)
        return NativeProcessReceipt(
            pid: alive ? 4242 : 0,
            instanceID: instanceID,
            executableSHA256: sha,
            cdhash: String(repeating: "b", count: 40),
            startedAt: nil,
            bootID: nil,
            inputLength: 128,
            inputSHA256: sha,
            cwd: dir,
            exitStatus: alive ? nil : 0,
            reaped: !alive,
            alive: alive,
            ready: alive
        )
    }

    static func makeRunningReceipt() -> NativeRuntimeReceipt {
        let worker = makeWorkerReceipt(alive: true)
        var receipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        receipt.worker = worker
        receipt.currentWorker = worker
        receipt.coreResponsibility = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "owned"
        )
        return receipt
    }

    static func makeStoppedReceipt() -> NativeRuntimeReceipt {
        let worker = makeWorkerReceipt(alive: false)
        var receipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "stopped")
        receipt.worker = worker
        receipt.currentWorker = worker
        receipt.childrenJoined = true
        receipt.coreResponsibility = NativeRuntimeCoreResponsibility(
            claim: nil,
            retainedChildren: [],
            checkingChildren: [],
            state: "idle"
        )
        return receipt
    }
}

@Suite("V20.1 Node Connectivity Settings, Display & Coordinator UI Tests", .serialized)
struct V20NodeConnectivityUITests {
    @Test("TidewayNodeTestSettings validates URLs, clamps timeout 1..30, and persists via injected UserDefaults")
    func settingsDefaultsClampingValidationAndPersistence() throws {
        let (suiteName, defaults) = V20ConnectivityUITestHarness.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Defaults on fresh UserDefaults
        let initial = TidewayNodeTestSettings.load(from: defaults)
        #expect(initial.testURL == "http://cp.cloudflare.com/generate_204")
        #expect(initial.timeoutSeconds == 5)
        #expect(initial.timeoutMs == 5000)
        #expect(initial.sortNodesByLatency == false)
        #expect(TidewayNodeTestSettings.timeoutRange == 1...30)
        #expect(TidewayConnectivityTestPreset.allCases.contains(.cloudflare204))
        #expect(TidewayConnectivityTestPreset.allCases.contains(.githubHTTPS))

        // 2. Timeout clamping (1..30)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(-5) == 1)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(0) == 1)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(1) == 1)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(12) == 12)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(30) == 30)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(31) == 30)
        #expect(TidewayNodeTestSettings.clampTimeoutSeconds(999) == 30)

        let lowSettings = TidewayNodeTestSettings(testURL: "https://github.com", timeoutSeconds: 0, sortNodesByLatency: false)
        #expect(lowSettings.clampedTimeoutSeconds == 1)
        #expect(lowSettings.timeoutMs == 1000)

        let highSettings = TidewayNodeTestSettings(testURL: "https://github.com", timeoutSeconds: 120, sortNodesByLatency: true)
        #expect(highSettings.clampedTimeoutSeconds == 30)
        #expect(highSettings.timeoutMs == 30_000)

        // 3. URL validation rules
        #expect(TidewayNodeTestSettings.validateTestURL("  http://www.gstatic.com/generate_204  ") == "http://www.gstatic.com/generate_204")
        #expect(TidewayNodeTestSettings.isValidTestURL("https://example.com:8443/health"))
        #expect(TidewayNodeTestSettings.validationError(forTestURL: "https://github.com") == nil)

        let invalidURLs = [
            "",
            "   ",
            "ftp://example.com/204",
            "socks5://127.0.0.1:1080",
            "http://user:pass@example.com/204",
            "http://@example.com/204",
            "http:///generate_204",
            "http://example.com/has space",
            "http://example.com/\nline",
            "http://example.com/" + String(repeating: "a", count: 2048)
        ]
        for badURL in invalidURLs {
            #expect(TidewayNodeTestSettings.validateTestURL(badURL) == nil, "Expected invalid URL: \(badURL)")
            #expect(!TidewayNodeTestSettings.isValidTestURL(badURL))
            #expect(TidewayNodeTestSettings.validationError(forTestURL: badURL) != nil)
        }

        // Invalid URL passed to init falls back to defaultTestURL
        let fallbackSettings = TidewayNodeTestSettings(testURL: "http://user:pass@bad.example/204", timeoutSeconds: 8)
        #expect(fallbackSettings.testURL == TidewayNodeTestSettings.defaultTestURL)
        #expect(fallbackSettings.effectiveTestURL == TidewayNodeTestSettings.defaultTestURL)

        // Codable clamps decoded out-of-range timeout and resets invalid decoded URL
        let rawJSON = #"{"testURL":"ftp://invalid.local/test","timeoutSeconds":99,"sortNodesByLatency":true}"#
        let decoded = try JSONDecoder().decode(TidewayNodeTestSettings.self, from: Data(rawJSON.utf8))
        #expect(decoded.testURL == TidewayNodeTestSettings.defaultTestURL)
        #expect(decoded.timeoutSeconds == 30)
        #expect(decoded.sortNodesByLatency == true)

        // 4. Persistence save & reload
        let custom = TidewayNodeTestSettings(
            testURL: "https://github.com",
            timeoutSeconds: 18,
            sortNodesByLatency: true
        )
        custom.save(to: defaults)

        let reloaded = TidewayNodeTestSettings.load(from: defaults)
        #expect(reloaded == custom)
        #expect(reloaded.testURL == "https://github.com")
        #expect(reloaded.timeoutSeconds == 18)
        #expect(reloaded.sortNodesByLatency == true)

        // Corrupt persisted values are sanitized on load
        defaults.set("http://user:secret@example.com/204", forKey: "tideway.nodeConnectivity.testURL")
        defaults.set(999, forKey: "tideway.nodeConnectivity.timeoutSeconds")
        let sanitized = TidewayNodeTestSettings.load(from: defaults)
        #expect(sanitized.testURL == TidewayNodeTestSettings.defaultTestURL)
        #expect(sanitized.timeoutSeconds == 30)
    }

    @Test("TidewayConnectivityDisplay handles latency color tiers, 10 Chinese error translations, badges, tooltips, and sorting order")
    func displayTiersErrorTranslationsAndSorting() {
        // 1. Latency tiers and colors
        #expect(TidewayConnectivityDisplay.tier(for: nil as NativeNodeConnectivityResult?) == .untested)
        #expect(TidewayConnectivityDisplay.color(for: .untested) == .secondary.opacity(0.45))

        let goodRes = NativeNodeConnectivityResult(tag: "g", reachable: true, latencyMs: 149)
        let modStartRes = NativeNodeConnectivityResult(tag: "m1", reachable: true, latencyMs: 150)
        let modEndRes = NativeNodeConnectivityResult(tag: "m2", reachable: true, latencyMs: 399)
        let slowRes = NativeNodeConnectivityResult(tag: "s", reachable: true, latencyMs: 400)
        let failedRes = NativeNodeConnectivityResult(tag: "f", reachable: false, errorCode: "timeout")

        #expect(TidewayConnectivityDisplay.tier(for: goodRes) == .good)
        #expect(TidewayConnectivityDisplay.color(for: .good) == .green)
        #expect(TidewayConnectivityDisplay.tier(for: modStartRes) == .moderate)
        #expect(TidewayConnectivityDisplay.tier(for: modEndRes) == .moderate)
        #expect(TidewayConnectivityDisplay.color(for: .moderate) == .orange)
        #expect(TidewayConnectivityDisplay.tier(for: slowRes) == .slow)
        #expect(TidewayConnectivityDisplay.color(for: .slow) == .red)
        #expect(TidewayConnectivityDisplay.tier(for: failedRes) == .failed)
        #expect(TidewayConnectivityDisplay.color(for: .failed) == .red)

        // Observed fallback tiers
        #expect(TidewayConnectivityDisplay.tier(for: NativeAPIGroupItem(tag: "a", type: "socks", time: 0, delay: 50)) == .untested)
        #expect(TidewayConnectivityDisplay.tier(for: NativeAPIGroupItem(tag: "a", type: "socks", time: 100, delay: 0)) == .failed)
        #expect(TidewayConnectivityDisplay.tier(for: NativeAPIGroupItem(tag: "a", type: "socks", time: 100, delay: 85)) == .good)
        #expect(TidewayConnectivityDisplay.tier(for: NativeAPIGroupItem(tag: "a", type: "socks", time: 100, delay: 220)) == .moderate)
        #expect(TidewayConnectivityDisplay.tier(for: NativeAPIGroupItem(tag: "a", type: "socks", time: 100, delay: 450)) == .slow)

        // 2. All 10 errorCodes Chinese translations + default fallback
        let expectedErrors: [(code: String?, title: String, badge: String)] = [
            ("timeout", "連線逾時", "逾時"),
            ("dns", "DNS 解析失敗", "DNS 失敗"),
            ("tls", "TLS 握手／憑證失敗", "TLS 失敗"),
            ("refused", "伺服器拒絕連線", "連線遭拒"),
            ("eof", "連線遭對端中斷", "連線中斷"),
            ("proxy", "代理協定握手失敗", "握手失敗"),
            ("notFound", "節點尚未套用至核心", "未套用"),
            ("rejected", "拒絕策略", "拒絕策略"),
            ("cancelled", "已取消", "已取消"),
            ("http", "HTTP 請求失敗", "HTTP 錯誤"),
            ("other", "測試失敗", "失敗"),
            (nil, "測試失敗", "失敗")
        ]
        for entry in expectedErrors {
            #expect(TidewayConnectivityDisplay.failureTitle(for: entry.code) == entry.title)
            #expect(TidewayConnectivityDisplay.compactErrorBadge(for: entry.code) == entry.badge)
        }

        // 3. Menu bar suffix, badge & tooltip formatting
        let reusedRes = NativeNodeConnectivityResult(
            tag: "hk",
            reachable: true,
            latencyMs: 32,
            handshakeMs: 95,
            tcpHandshakeMs: 28,
            tlsHandshakeMs: 52,
            round1Ms: 95,
            round2Ms: 32,
            httpStatus: 204,
            connectionReused: true
        )
        let singleRoundRes = NativeNodeConnectivityResult(
            tag: "jp",
            reachable: true,
            latencyMs: 180,
            handshakeMs: 180,
            tcpHandshakeMs: 40,
            round1Ms: 180,
            round2Ms: nil,
            httpStatus: 200,
            connectionReused: false
        )
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(result: reusedRes, liveItem: nil) == "  (32 ms)")
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(result: failedRes, liveItem: nil) == "  (逾時)")
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(
            result: NativeNodeConnectivityResult(tag: "r", reachable: false, errorCode: "refused"),
            liveItem: nil
        ) == "  (失敗)")
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(
            result: nil,
            liveItem: NativeAPIGroupItem(tag: "x", type: "socks", time: 1, delay: 75)
        ) == "  (75 ms)")
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(
            result: nil,
            liveItem: NativeAPIGroupItem(tag: "x", type: "socks", time: 1, delay: 0)
        ) == "  (逾時)")
        #expect(TidewayConnectivityDisplay.menuBarDelaySuffix(result: nil, liveItem: nil) == "")

        let testingBadge = TidewayConnectivityDisplay.badge(result: reusedRes, observedItem: nil, isTesting: true)
        #expect(testingBadge.isTesting == true)
        #expect(testingBadge.text == "測試中…")

        let reusedBadge = TidewayConnectivityDisplay.badge(result: reusedRes, observedItem: nil)
        #expect(reusedBadge.tier == .good)
        #expect(reusedBadge.text == "32 ms")
        #expect(reusedBadge.tooltip.contains("第 2 輪 Keep-Alive"))
        #expect(reusedBadge.tooltip.contains("握手 95 ms"))
        #expect(reusedBadge.tooltip.contains("TCP 28 ms"))
        #expect(reusedBadge.tooltip.contains("TLS 52 ms"))
        #expect(reusedBadge.tooltip.contains("HTTP 204"))

        let singleBadge = TidewayConnectivityDisplay.badge(result: singleRoundRes, observedItem: nil)
        #expect(singleBadge.tier == .moderate)
        #expect(singleBadge.tooltip.contains("單輪耗時（未復用）"))

        // 4. Sorting order: reachable ascending -> failed/timeout (index preserved) -> untested (index preserved)
        let resultsMap: [String: NativeNodeConnectivityResult] = [
            "slow-420": NativeNodeConnectivityResult(tag: "slow-420", reachable: true, latencyMs: 420),
            "fail-timeout": NativeNodeConnectivityResult(tag: "fail-timeout", reachable: false, errorCode: "timeout"),
            "fast-25": NativeNodeConnectivityResult(tag: "fast-25", reachable: true, latencyMs: 25),
            "fail-refused": NativeNodeConnectivityResult(tag: "fail-refused", reachable: false, errorCode: "refused"),
            "mid-160": NativeNodeConnectivityResult(tag: "mid-160", reachable: true, latencyMs: 160),
            "tie-a": NativeNodeConnectivityResult(tag: "tie-a", reachable: true, latencyMs: 90),
            "tie-b": NativeNodeConnectivityResult(tag: "tie-b", reachable: true, latencyMs: 90)
        ]

        let inputTags = [
            "untested-1",
            "fail-timeout",
            "slow-420",
            "tie-b",
            "untested-2",
            "fast-25",
            "fail-refused",
            "tie-a",
            "mid-160"
        ]
        let sortedTags = TidewayConnectivityDisplay.sortTags(inputTags, results: resultsMap)
        #expect(sortedTags == [
            "fast-25",
            "tie-b",
            "tie-a",
            "mid-160",
            "slow-420",
            "fail-timeout",
            "fail-refused",
            "untested-1",
            "untested-2"
        ])

        let inputNodes = inputTags.map { V20ConnectivityUITestHarness.makeNodeSummary(tag: $0) }
        let sortedNodes = TidewayConnectivityDisplay.sortNodes(inputNodes, results: resultsMap)
        #expect(sortedNodes.map(\.tag) == sortedTags)

        // Built-in tags detection
        #expect(TidewayConnectivityDisplay.isBuiltInPolicyTag("DIRECT"))
        #expect(TidewayConnectivityDisplay.isBuiltInPolicyTag("reject"))
        #expect(TidewayConnectivityDisplay.isBuiltInPolicyTag("block"))
        #expect(TidewayConnectivityDisplay.isBuiltInPolicyTag("dns"))
        #expect(TidewayConnectivityDisplay.isBuiltInPolicyTag("reject-drop"))
        #expect(!TidewayConnectivityDisplay.isBuiltInPolicyTag("HK-Node"))
    }

    @Test("TidewayConfigCoordinator enforces running core checks, tracks single/batch state, persists settings, and resets on cancel/stop/switch")
    @MainActor
    func coordinatorStateLifecycleAndCancellation() async throws {
        let dir = try V20ConnectivityUITestHarness.makePrivateTempDir("coordinator")
        defer { try? FileManager.default.removeItem(at: dir) }

        let (suiteName, defaults) = V20ConnectivityUITestHarness.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let seedSettings = TidewayNodeTestSettings(
            testURL: "https://github.com",
            timeoutSeconds: 12,
            sortNodesByLatency: true
        )
        seedSettings.save(to: defaults)

        let configBytes = try V20ConnectivityUITestHarness.makeConfigBytes(
            nodes: [
                (tag: "HK-01", server: "198.51.100.1", port: 1080),
                (tag: "JP-01", server: "198.51.100.2", port: 1080),
                (tag: "US-01", server: "198.51.100.3", port: 1080)
            ],
            groupMembers: ["HK-01", "DIRECT", "JP-01", "REJECT", "HK-01", "US-01"]
        )
        let configFile = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configFile, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        #expect(ws.failure == nil)

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "conn-ui-test",
            origin: configFile.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let coordinator = TidewayConfigCoordinator(workspace: ws, connectivityDefaults: defaults)

        // 1. Coordinator loads injected UserDefaults and persists mutations
        #expect(coordinator.connectivitySettings == seedSettings)
        coordinator.connectivitySettings.timeoutSeconds = 20
        #expect(TidewayNodeTestSettings.load(from: defaults).timeoutSeconds == 20)

        // 2. testableMembers strips built-in policies and deduplicates while preserving order
        #expect(coordinator.testableMembers(for: "Proxy") == ["HK-01", "JP-01", "US-01"])

        // 3. Stopped core produces clear Chinese prompts without starting test state
        #expect(coordinator.isEngineRunning == false)

        await coordinator.testNodeConnectivity("HK-01")
        #expect(coordinator.bannerMessage?.contains("代理核心尚未啟動") == true)
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)

        coordinator.bannerMessage = nil
        await coordinator.testNodesConnectivity(["HK-01", "JP-01"])
        #expect(coordinator.bannerMessage?.contains("代理核心尚未啟動") == true)
        #expect(coordinator.isBatchTestingNodes == false)

        coordinator.bannerMessage = nil
        await coordinator.testAllNodesConnectivity()
        #expect(coordinator.bannerMessage?.contains("代理核心尚未啟動") == true)

        coordinator.bannerMessage = nil
        await coordinator.testPolicyGroup("Proxy")
        #expect(coordinator.bannerMessage?.contains("請先啟動代理核心") == true)

        // 4. Simulate running core via runtime receipt
        ws.runtime.receive(V20ConnectivityUITestHarness.makeRunningReceipt())
        coordinator.syncRuntimeMetrics()
        #expect(coordinator.isEngineRunning == true)

        // Single-node invocation under xctest runtime (NativeAppRuntime.available == false)
        // cleanly clears testingNodeTags in defer and surfaces unavailable message
        coordinator.bannerMessage = nil
        await coordinator.testNodeConnectivity("HK-01")
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.bannerMessage != nil)

        // Batch invocation cleans up batch state flags and progress on completion
        coordinator.bannerMessage = nil
        await coordinator.testNodesConnectivity(["HK-01", "JP-01"])
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)
        #expect(coordinator.batchTestProgress == nil)
        #expect(coordinator.bannerMessage != nil)

        // 5. Cancellation resets active testing state while preserving existing results
        let hkResult = NativeNodeConnectivityResult(
            tag: "HK-01",
            reachable: true,
            latencyMs: 44,
            handshakeMs: 88,
            round1Ms: 88,
            round2Ms: 44,
            httpStatus: 204,
            connectionReused: true
        )
        coordinator.nodeTestResults["HK-01"] = hkResult
        coordinator.testingNodeTags = ["HK-01", "JP-01"]
        coordinator.isBatchTestingNodes = true
        coordinator.batchTestProgress = (completed: 1, total: 3)

        coordinator.cancelConnectivityTests()
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)
        #expect(coordinator.batchTestProgress == nil)
        #expect(coordinator.nodeTestResults["HK-01"] == hkResult)

        // Cancelling an in-flight batch task prevents post-cancel error banners or stale flags
        coordinator.bannerMessage = nil
        let batchTask = Task { @MainActor in
            await coordinator.testNodesConnectivity(["HK-01", "JP-01", "US-01"])
        }
        coordinator.cancelConnectivityTests()
        await batchTask.value
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)
        #expect(coordinator.batchTestProgress == nil)

        // 6. Core stop transition clears both active flags and nodeTestResults
        coordinator.nodeTestResults["HK-01"] = hkResult
        coordinator.testingNodeTags = ["US-01"]
        coordinator.isBatchTestingNodes = true
        coordinator.batchTestProgress = (completed: 0, total: 1)

        ws.runtime.receive(V20ConnectivityUITestHarness.makeStoppedReceipt())
        coordinator.syncRuntimeMetrics()
        #expect(coordinator.isEngineRunning == false)
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)
        #expect(coordinator.batchTestProgress == nil)
        #expect(coordinator.nodeTestResults.isEmpty)

        // 7. Switching/changing document also clears stale connectivity state & results
        coordinator.nodeTestResults["JP-01"] = NativeNodeConnectivityResult(tag: "JP-01", reachable: true, latencyMs: 65)
        coordinator.testingNodeTags = ["JP-01"]
        coordinator.isBatchTestingNodes = true
        coordinator.batchTestProgress = (completed: 0, total: 1)

        coordinator.documentChanged()
        #expect(coordinator.testingNodeTags.isEmpty)
        #expect(coordinator.isBatchTestingNodes == false)
        #expect(coordinator.batchTestProgress == nil)
        #expect(coordinator.nodeTestResults.isEmpty)

        // 8. Deleting node removes its connectivity result; empty-nodes document prompts appropriately
        ws.runtime.receive(V20ConnectivityUITestHarness.makeRunningReceipt())
        coordinator.syncRuntimeMetrics()
        coordinator.nodeTestResults["HK-01"] = hkResult
        coordinator.nodeTestResults["JP-01"] = NativeNodeConnectivityResult(tag: "JP-01", reachable: true, latencyMs: 65)
        await coordinator.deleteProxyNode(tag: "HK-01")
        #expect(coordinator.nodeTestResults["HK-01"] == nil)
        #expect(coordinator.nodeTestResults["JP-01"] != nil)

        let emptyConfig = try V20ConnectivityUITestHarness.makeConfigBytes(nodes: [], groupMembers: ["DIRECT"])
        let emptyFile = dir.appendingPathComponent("empty.jsonc")
        try emptyConfig.write(to: emptyFile, options: .atomic)
        try await ws.createAndActivateDocument(
            bytes: emptyConfig,
            name: "empty-nodes",
            origin: emptyFile.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()
        coordinator.documentChanged()
        coordinator.bannerMessage = nil
        await coordinator.testAllNodesConnectivity()
        #expect(coordinator.bannerMessage == "目前設定檔沒有可測試的代理節點。")

        coordinator.bannerMessage = nil
        await coordinator.testPolicyGroup("Proxy")
        #expect(coordinator.bannerMessage?.contains("沒有可測試的代理節點成員") == true)

        await ws.cancelActiveWorkForClose()
    }
}
