import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum UITestFixtures {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func fixtureBytes(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/\(name)"))
    }

    static func makeIsolatedTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "ui", label: label)
    }
}

@Suite("TidewayNativeUI Headless Schema Validation, Lossless CST Edits & NativeFormatHint Checks")
struct NativeUITests {
    @Test("NativeEditorController prepares sing-box.schema.json, evaluates current snapshot, and preserves JSONC comments during CST edits")
    @MainActor
    func controllerSchemaValidationAndLosslessCSTEdit() async throws {
        let dir = try UITestFixtures.makeIsolatedTempDir("editing")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("workdir", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let controller = NativeEditorController()
        let sampleBytes = try UITestFixtures.fixtureBytes("sample-singbox.jsonc")
        try await controller.load(
            bytes: sampleBytes,
            name: "headless-test.jsonc",
            sourceOrigin: "fixture:sample-singbox.jsonc",
            workspace: workspace,
            workDirectory: workDir
        )

        let schemaBytes = try Data(contentsOf: UITestFixtures.repoRoot.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
        try await controller.prepareSchemaValidation(schemaBytes: schemaBytes)
        #expect(controller.preparedValidationSchemaSHA256 == NativeEditorController.fixedSchemaSHA256)
        try await controller.validateCurrent()
        let report = try #require(controller.currentValidationReport)
        #expect(report.state == .doesNotConform)
        #expect(report.diagnostics.contains { $0.instancePointer == "/x-custom-preserve" })

        let logLevelRef = try controller.unique("/log/level")
        try await controller.setStringToken(logLevelRef, token: "\"debug\"")
        try await controller.confirm(acknowledgements: [])

        let updatedBytes = try #require(controller.snapshot?.source.bytes)
        let updatedText = String(decoding: updatedBytes, as: UTF8.self)
        #expect(updatedText.contains("// 頂層 JSONC 註解"))
        #expect(updatedText.contains("// 行尾註解：預設日誌層級"))
        #expect(updatedText.contains("\"x-custom-preserve\""))
        let resolvedLevel: String? = switch controller.snapshot?.resolve("/log/level") {
        case .unique(let r):
            if case .string(let s) = try? controller.snapshot?.value(r) { s.scalarValue } else { nil }
        default:
            nil
        }
        #expect(resolvedLevel == "debug")
    }

    @Test("NativeFormatHint validates sing-box duration pattern and returns nil for unknown patterns")
    @MainActor
    func nativeFormatHintDurationRegex() {
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "5s") == true)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "1m30s") == true)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "250ms") == true)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "-1.5h") == true)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "0") == true)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "5sec") == false)
        #expect(NativeFormatHint.matches(NativeFormatHint.durationPattern, text: "") == false)
        #expect(NativeFormatHint.matches("^[a-z]+$", text: "abc") == nil)
    }
}
