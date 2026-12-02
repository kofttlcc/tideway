import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeUI

@Suite("v20.17 Policy Group Idle-Timeout Clearing CST Tests")
struct V2017FallbackIdleTimeoutTests {
    @Test("Clearing idle_timeout to empty removes idle_timeout key from existing fallback and urltest groups")
    @MainActor
    func clearIdleTimeoutRemovesKeyAndRevertsToDefaultValidation() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v2017-idle-clear", label: "clear")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let wsDir = dir.appendingPathComponent("ws", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let initialJSONC = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "socks", "tag": "Node-1", "server": "198.51.100.1", "server_port": 1080 },
            { "type": "socks", "tag": "Node-2", "server": "198.51.100.2", "server_port": 1080 },
            {
              "type": "fallback",
              "tag": "Failover",
              "outbounds": ["Node-1", "Node-2"],
              "url": "https://www.gstatic.com/generate_204",
              "interval": "180s",
              "idle_timeout": "2h",
              "fail_times": 2,
              "recover_times": 2,
              "interrupt_exist_connections": true
            },
            {
              "type": "urltest",
              "tag": "Auto",
              "outbounds": ["Node-1", "Node-2"],
              "url": "https://www.gstatic.com/generate_204",
              "interval": "300s",
              "tolerance": 50,
              "idle_timeout": "1h"
            }
          ]
        }
        """

        let editor = NativeEditorController()
        try await editor.load(
            bytes: Data(initialJSONC.utf8),
            name: "test.jsonc",
            sourceOrigin: "headless-test:v2017-idle",
            workspace: wsDir,
            workDirectory: workDir
        )

        var projection = TidewayCSTModel.inspect(editor)
        var fbDraft = try #require(projection.policyGroups.first(where: { $0.tag == "Failover" })) .draft
        #expect(fbDraft.idleTimeout == "2h")

        // Clearing idle_timeout while interval is 45m (> default 30m) must fail validation instead of silently keeping old 2h!
        var invalidClearDraft = fbDraft
        invalidClearDraft.idleTimeout = ""
        invalidClearDraft.interval = "45m"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertPolicyGroup(editor, draft: invalidClearDraft)
        }

        // Clearing idle_timeout with valid interval=180s must remove "idle_timeout" from JSON!
        fbDraft.idleTimeout = "   "
        fbDraft.interval = "180s"
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: fbDraft)

        projection = TidewayCSTModel.inspect(editor)
        var utDraft = try #require(projection.policyGroups.first(where: { $0.tag == "Auto" })).draft
        utDraft.idleTimeout = ""
        try await TidewayCSTModel.upsertPolicyGroup(editor, draft: utDraft)

        let rootBytes = try editor.serializedNative(try editor.rootReference())
        let rootObj = try #require(try JSONSerialization.jsonObject(with: rootBytes) as? [String: Any])
        let outbounds = try #require(rootObj["outbounds"] as? [[String: Any]])

        let updatedFB = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Failover" }))
        #expect(updatedFB["idle_timeout"] == nil)

        let updatedUT = try #require(outbounds.first(where: { ($0["tag"] as? String) == "Auto" }))
        #expect(updatedUT["idle_timeout"] == nil)
    }
}
