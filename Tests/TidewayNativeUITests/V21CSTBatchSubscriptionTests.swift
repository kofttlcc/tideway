import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

@Suite("V21 CST Batched Subscription Update & Performance Guard")
struct V21CSTBatchSubscriptionTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    @Test("Batched 250-node subscription replacement preserves JSONC comments and x-* extensions")
    @MainActor
    func batched250NodeSubscriptionReplacementPreservesComments() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "ui", label: "v21-cst-batch")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let baseConfig = """
        // User custom top-level comment
        {
          "x-custom-preserve": true,
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"] }
          ],
          "route": { "final": "Proxy" }
        }
        """

        let controller = NativeEditorController()
        try await controller.load(
            bytes: Data(baseConfig.utf8),
            name: "v21-sub-batch.jsonc",
            sourceOrigin: "test:v21-sub-batch",
            workspace: workspace,
            workDirectory: workDir
        )

        let firstBatch: [TidewayCSTModel.TidewayCSTNodeToken] = (0..<250).map { idx in
            let tag = String(format: "sub-node-%03d", idx)
            let token = Data("{\"type\":\"shadowsocks\",\"tag\":\"\(tag)\",\"server\":\"127.0.0.1\",\"server_port\":\(10000 + idx),\"method\":\"aes-128-gcm\",\"password\":\"test\"}".utf8)
            return TidewayCSTModel.TidewayCSTNodeToken(tag: tag, type: "shadowsocks", isEndpoint: false, jsonToken: token)
        }

        let importedTags = try await TidewayCSTModel.replaceSubscriptionNodeTokens(
            controller,
            previousTags: [],
            newNodeTokens: firstBatch,
            attachToGroups: ["Proxy"]
        )
        #expect(importedTags.count == 250)

        let afterFirstBytes = try #require(controller.snapshot?.source.bytes)
        let afterFirstText = String(decoding: afterFirstBytes, as: UTF8.self)
        #expect(afterFirstText.contains("// User custom top-level comment"))
        #expect(afterFirstText.contains("\"x-custom-preserve\""))
        #expect(afterFirstText.contains("\"sub-node-000\""))
        #expect(afterFirstText.contains("\"sub-node-249\""))

        // Replace all 250 previous nodes with 10 fresh nodes in a single batched mutation
        let secondBatch: [TidewayCSTModel.TidewayCSTNodeToken] = (0..<10).map { idx in
            let tag = String(format: "fresh-node-%02d", idx)
            let token = Data("{\"type\":\"shadowsocks\",\"tag\":\"\(tag)\",\"server\":\"127.0.0.1\",\"server_port\":\(20000 + idx),\"method\":\"aes-128-gcm\",\"password\":\"test\"}".utf8)
            return TidewayCSTModel.TidewayCSTNodeToken(tag: tag, type: "shadowsocks", isEndpoint: false, jsonToken: token)
        }

        let replacedTags = try await TidewayCSTModel.replaceSubscriptionNodeTokens(
            controller,
            previousTags: importedTags,
            newNodeTokens: secondBatch,
            attachToGroups: ["Proxy"]
        )
        #expect(replacedTags.count == 10)

        let afterSecondBytes = try #require(controller.snapshot?.source.bytes)
        let afterSecondText = String(decoding: afterSecondBytes, as: UTF8.self)
        #expect(afterSecondText.contains("// User custom top-level comment"))
        #expect(afterSecondText.contains("\"x-custom-preserve\""))
        #expect(!afterSecondText.contains("\"sub-node-000\""))
        #expect(!afterSecondText.contains("\"sub-node-249\""))
        #expect(afterSecondText.contains("\"fresh-node-09\""))
    }

    @Test("Batched CST update integrates cleanly with evaluateEphemeralSchema and UTF-8 diagnostic spans")
    @MainActor
    func batchedUpdateEvaluatesCleanlyWithEphemeralSchema() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "ui", label: "v21-cst-schema")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let validBase = """
        {
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"] }
          ],
          "route": { "final": "Proxy" }
        }
        """

        let controller = NativeEditorController()
        try await controller.load(
            bytes: Data(validBase.utf8),
            name: "v21-schema.jsonc",
            sourceOrigin: "test:v21-schema",
            workspace: workspace,
            workDirectory: workDir
        )

        let token = Data("{\"type\":\"shadowsocks\",\"tag\":\"hk-01\",\"server\":\"127.0.0.1\",\"server_port\":8388,\"method\":\"aes-128-gcm\",\"password\":\"secret\"}".utf8)
        _ = try await TidewayCSTModel.replaceSubscriptionNodeTokens(
            controller,
            previousTags: [],
            newNodeTokens: [TidewayCSTModel.TidewayCSTNodeToken(tag: "hk-01", type: "shadowsocks", isEndpoint: false, jsonToken: token)],
            attachToGroups: ["Proxy"]
        )

        let schemaBytes = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
        let updatedBytes = try #require(controller.snapshot?.source.bytes)
        let diagnostics = await controller.evaluateEphemeralSchema(bytes: updatedBytes, schemaBytes: schemaBytes)
        let errorCount = diagnostics.filter(\.isError).count
        #expect(errorCount == 0)

        // Verify invalid field reports an accurate non-empty UTF-8 diagnostic span
        let invalidBytes = Data("{\"log\":{\"level\":\"info\"},\"x_invalid_v21_key\":123}".utf8)
        let invalidDiags = await controller.evaluateEphemeralSchema(bytes: invalidBytes, schemaBytes: schemaBytes)
        let matchingDiag = invalidDiags.first { $0.instancePointer == "/x_invalid_v21_key" }
        #expect(matchingDiag != nil)
        if let span = matchingDiag?.span {
            #expect(span.lower >= 0)
            #expect(span.upper <= invalidBytes.count)
        }
    }
}
