import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum V2016FallbackCSTHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2016-fallback-cst", label: label)
    }

    @MainActor
    static func makeEditor(initialJSONC: String, label: String) async throws -> (controller: NativeEditorController, tempDir: URL) {
        let dir = try makeIsolatedTempDir(label)
        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let controller = NativeEditorController()
        try await controller.load(
            bytes: Data(initialJSONC.utf8),
            name: "\(label).jsonc",
            sourceOrigin: "headless-test:\(label)",
            workspace: workspace,
            workDirectory: workDir
        )
        return (controller, dir)
    }

    @MainActor
    static func rootJSONObject(_ controller: NativeEditorController) throws -> [String: Any] {
        let rootRef = try controller.rootReference()
        let jsonBytes = try controller.serializedNative(rootRef)
        return try #require(try JSONSerialization.jsonObject(with: jsonBytes) as? [String: Any])
    }

    static func runSingBoxCheck(jsonData: Data) throws -> (exitCode: Int32, stderr: String) {
        let bin = repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
        let dir = try makeIsolatedTempDir("singbox-check")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }
        let configURL = dir.appendingPathComponent("config.json")
        try jsonData.write(to: configURL, options: .atomic)

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = ["check", "-c", configURL.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (proc.terminationStatus, errText)
    }
}

@Suite("v20.16 Fallback Policy Group CST & Schema Tests")
struct V2016FallbackCSTTests {
    @Test("CST inspect distinguishes fallback vs urltest defaults and classifies fallback as policy group")
    @MainActor
    func inspectDefaultsAndClassification() async throws {
        let jsonc = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "socks", "tag": "Node-A", "server": "198.51.100.1", "server_port": 1080 },
            { "type": "socks", "tag": "Node-B", "server": "198.51.100.2", "server_port": 1080 },
            {
              "type": "fallback",
              "tag": "Failover-Default",
              "outbounds": ["Node-A", "Node-B"]
            },
            {
              "type": "urltest",
              "tag": "Auto-Default",
              "outbounds": ["Node-A", "Node-B"]
            }
          ]
        }
        """
        let (editor, tempDir) = try await V2016FallbackCSTHarness.makeEditor(initialJSONC: jsonc, label: "inspect-defaults")
        defer { APFSCoWTestSupport.removeTreeForce(tempDir) }

        let proj = TidewayCSTModel.inspect(editor)
        #expect(proj.nodes.map(\.tag) == ["Node-A", "Node-B"])
        #expect(proj.policyGroups.count == 2)
        #expect(proj.availablePolicyTargets.contains("Failover-Default"))

        let fb = try #require(proj.policyGroups.first(where: { $0.tag == "Failover-Default" }))
        #expect(fb.kind == .fallback)
        #expect(fb.kind.displayName == "主備容災")
        #expect(fb.members == ["Node-A", "Node-B"])
        #expect(fb.draft.interval == "180s")
        #expect(fb.draft.maxDelay == 0)
        #expect(fb.draft.failTimes == 2)
        #expect(fb.draft.recoverTimes == 2)
        #expect(fb.draft.interruptExistConnections == true)

        let ut = try #require(proj.policyGroups.first(where: { $0.tag == "Auto-Default" }))
        #expect(ut.kind == .urltest)
        #expect(ut.draft.interval == "300s")
        #expect(ut.draft.interruptExistConnections == false)
    }

    @Test("CST upsertPolicyGroup round-trips fallback, validates ranges, converts cleanly between selector/urltest/fallback, and passes sing-box check")
    @MainActor
    func upsertValidationModeConversionAndSingBoxCheck() async throws {
        let initialJSONC = """
        // 保留頂層註解
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "socks", "tag": "US-Primary", "server": "198.51.100.1", "server_port": 1080 },
            { "type": "socks", "tag": "HK-Backup-1", "server": "198.51.100.2", "server_port": 1080 },
            { "type": "socks", "tag": "JP-Backup-2", "server": "198.51.100.3", "server_port": 1080 },
            { "type": "selector", "tag": "Proxy", "outbounds": ["US-Primary", "HK-Backup-1"], "default": "US-Primary" }
          ]
        }
        """
        let (editor, tempDir) = try await V2016FallbackCSTHarness.makeEditor(initialJSONC: initialJSONC, label: "upsert-convert")
        defer { APFSCoWTestSupport.removeTreeForce(tempDir) }

        // Range validation failures
        var invalidMaxDelay = TidewayPolicyGroupDraft()
        invalidMaxDelay.tag = "BadDelay"
        invalidMaxDelay.kind = .fallback
        invalidMaxDelay.members = ["US-Primary", "HK-Backup-1"]
        invalidMaxDelay.maxDelay = 70000
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: invalidMaxDelay)
        }

        var invalidFailTimes = invalidMaxDelay
        invalidFailTimes.maxDelay = 800
        invalidFailTimes.failTimes = 0
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: invalidFailTimes)
        }

        var invalidRecoverTimes = invalidMaxDelay
        invalidRecoverTimes.maxDelay = 800
        invalidRecoverTimes.recoverTimes = 11
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: invalidRecoverTimes)
        }

        // Valid create
        var fbDraft = TidewayPolicyGroupDraft()
        fbDraft.tag = "Dedicated-Failover"
        fbDraft.kind = .fallback
        fbDraft.members = ["US-Primary", "HK-Backup-1", "JP-Backup-2"]
        fbDraft.testURL = "https://www.gstatic.com/generate_204"
        fbDraft.interval = "180s"
        fbDraft.idleTimeout = "30m"
        fbDraft.maxDelay = 800
        fbDraft.failTimes = 3
        fbDraft.recoverTimes = 2
        fbDraft.interruptExistConnections = true
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: fbDraft)

        // Check real sing-box validation on CST output
        let rootRef = try editor.rootReference()
        let jsonBytes = try editor.serializedNative(rootRef)
        let checkRes = try V2016FallbackCSTHarness.runSingBoxCheck(jsonData: jsonBytes)
        #expect(checkRes.exitCode == 0, "sing-box check failed: \(checkRes.stderr)")

        // Check comment preservation
        let rawText = String(decoding: try #require(editor.snapshot?.source.bytes), as: UTF8.self)
        #expect(rawText.contains("// 保留頂層註解"))

        // Reorder helpers: move HK-Backup-1 down, then promote JP-Backup-2 to #1
        try await TidewayCSTModel.movePolicyGroupMember(editor, groupTag: "Dedicated-Failover", memberTag: "HK-Backup-1", by: 1)
        var proj = TidewayCSTModel.inspect(editor)
        var group = try #require(proj.policyGroups.first(where: { $0.tag == "Dedicated-Failover" }))
        #expect(group.members == ["US-Primary", "JP-Backup-2", "HK-Backup-1"])

        try await TidewayCSTModel.promotePolicyGroupMemberToPrimary(editor, groupTag: "Dedicated-Failover", memberTag: "HK-Backup-1")
        proj = TidewayCSTModel.inspect(editor)
        group = try #require(proj.policyGroups.first(where: { $0.tag == "Dedicated-Failover" }))
        #expect(group.members == ["HK-Backup-1", "US-Primary", "JP-Backup-2"])

        // Mode conversion: fallback -> urltest strips max_delay / fail_times / recover_times
        var toURLTest = group.draft
        toURLTest.kind = .urltest
        toURLTest.interval = "300s"
        toURLTest.tolerance = 50
        toURLTest.interruptExistConnections = false
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: toURLTest)

        var rootObj = try V2016FallbackCSTHarness.rootJSONObject(editor)
        var outbounds = try #require(rootObj["outbounds"] as? [[String: Any]])
        let asURLTest = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Dedicated-Failover" }))
        #expect(asURLTest["type"] as? String == "urltest")
        #expect(asURLTest["tolerance"] as? Int == 50)
        #expect(asURLTest["max_delay"] == nil)
        #expect(asURLTest["fail_times"] == nil)
        #expect(asURLTest["recover_times"] == nil)
        #expect(asURLTest["default"] == nil)

        // Mode conversion: urltest -> selector strips url / interval / tolerance / idle_timeout / interrupt_exist_connections
        var toSelector = try #require(TidewayCSTModel.inspect(editor).policyGroups.first(where: { $0.tag == "Dedicated-Failover" })).draft
        toSelector.kind = .selector
        toSelector.defaultMember = "US-Primary"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: toSelector)

        rootObj = try V2016FallbackCSTHarness.rootJSONObject(editor)
        outbounds = try #require(rootObj["outbounds"] as? [[String: Any]])
        let asSelector = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Dedicated-Failover" }))
        #expect(asSelector["type"] as? String == "selector")
        #expect(asSelector["default"] as? String == "US-Primary")
        #expect(asSelector["url"] == nil)
        #expect(asSelector["interval"] == nil)
        #expect(asSelector["tolerance"] == nil)
        #expect(asSelector["idle_timeout"] == nil)
        #expect(asSelector["max_delay"] == nil)
        #expect(asSelector["fail_times"] == nil)
        #expect(asSelector["recover_times"] == nil)

        // Mode conversion: selector -> fallback strips default
        var backToFallback = try #require(TidewayCSTModel.inspect(editor).policyGroups.first(where: { $0.tag == "Dedicated-Failover" })).draft
        backToFallback.kind = .fallback
        backToFallback.interval = "180s"
        backToFallback.maxDelay = 0
        backToFallback.failTimes = 2
        backToFallback.recoverTimes = 2
        backToFallback.interruptExistConnections = true
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: backToFallback)

        rootObj = try V2016FallbackCSTHarness.rootJSONObject(editor)
        outbounds = try #require(rootObj["outbounds"] as? [[String: Any]])
        let backObj = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Dedicated-Failover" }))
        #expect(backObj["type"] as? String == "fallback")
        #expect(backObj["default"] == nil)
        #expect(backObj["tolerance"] == nil)
        #expect(backObj["max_delay"] == nil)
        #expect(backObj["fail_times"] as? Int == 2)
        #expect(backObj["recover_times"] as? Int == 2)
        #expect(backObj["interrupt_exist_connections"] as? Bool == true)
    }
}
