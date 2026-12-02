import Foundation
import Darwin
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation
@testable import TidewayNativeUI

private enum ProcessRuleUITestHarness {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "ui-proc", label: label)
    }

    @MainActor
    static func makeEditor(initialJSONC: String, label: String) async throws -> (controller: NativeEditorController, tempDir: URL) {
        let dir = try makeTempDir(label)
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
        return try JSONSerialization.jsonObject(with: jsonBytes, options: []) as? [String: Any] ?? [:]
    }

    static func loadValidationContext() throws -> NativeValidationContext {
        let catalogDir = repoRoot.appendingPathComponent("Resources/Catalog", isDirectory: true)
        let schemaBytes = try Data(contentsOf: catalogDir.appendingPathComponent("sing-box.schema.json"))
        return try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .fixed
        )
    }

    static func runSingBoxCheck(jsonData: Data, in dir: URL) throws -> (exitCode: Int32, stderr: String) {
        let cfgURL = dir.appendingPathComponent("check.json")
        try jsonData.write(to: cfgURL, options: .atomic)

        let proc = Process()
        proc.executableURL = repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box")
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

@Suite("R3 TidewayCSTModel find_process & 3-Mode PROCESS-NAME Tests", .serialized)
@MainActor
struct ProcessRuleUITests {
    @Test("ensureBaseScaffolding inserts find_process: true while preserving comments and explicit false, and setFindProcess toggles it")
    func scaffoldingAndToggleFindProcess() async throws {
        // 1. Blank JSONC gets find_process: true
        let (blankEditor, blankDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: "{}", label: "blank-fp")
        defer { try? FileManager.default.removeItem(at: blankDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(blankEditor)
        let blankProjection = TidewayCSTModel.inspect(blankEditor)
        #expect(blankProjection.networkDNS.findProcess == true)

        let blankRoot = try ProcessRuleUITestHarness.rootJSONObject(blankEditor)
        #expect((blankRoot["route"] as? [String: Any])?["find_process"] as? Bool == true)

        try await TidewayCSTModel.setFindProcess(blankEditor, enabled: false)
        #expect(TidewayCSTModel.inspect(blankEditor).networkDNS.findProcess == false)

        try await TidewayCSTModel.setFindProcess(blankEditor, enabled: true)
        #expect(TidewayCSTModel.inspect(blankEditor).networkDNS.findProcess == true)

        // 2. Existing route with explicit find_process: false and comments is NOT overwritten by ensureBaseScaffolding
        let partialJSONC = """
        // 保留頂層註解
        {
          "x_custom_keep": true,
          "route": {
            "find_process": false, // 保留使用者明確關閉
            "final": "Proxy"
          }
        }
        """
        let (partialEditor, partialDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: partialJSONC, label: "explicit-false")
        defer { try? FileManager.default.removeItem(at: partialDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(partialEditor)
        let partialProj = TidewayCSTModel.inspect(partialEditor)
        #expect(partialProj.networkDNS.findProcess == false)
        let partialRoot = try ProcessRuleUITestHarness.rootJSONObject(partialEditor)
        #expect((partialRoot["route"] as? [String: Any])?["find_process"] as? Bool == false)
        #expect(partialRoot["x_custom_keep"] as? Bool == true)

        let rawText = String(decoding: try #require(partialEditor.snapshot?.source.bytes), as: UTF8.self)
        #expect(rawText.contains("保留頂層註解"))
        #expect(rawText.contains("保留使用者明確關閉"))
    }

    @Test("upsertRule & inspect round-trip Tideway PROCESS-NAME 3 modes, switch modes cleanly, preserve non-canonical regexes, and pass sing-box check")
    func threeModeRuleCRUDAndValidation() async throws {
        let (editor, tempDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: "{}", label: "process-rules")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try await TidewayCSTModel.ensureBaseScaffolding(editor)

        // Mode 1a: exact filename
        var d1 = TidewayRuleDraft()
        d1.kind = .processName
        d1.matchValue = "Safari"
        d1.targetPolicy = "Proxy"
        try await TidewayCSTModel.upsertRule(editor, draft: d1)

        // Mode 1b: wildcard filename
        var d2 = TidewayRuleDraft()
        d2.kind = .processName
        d2.matchValue = "Google Chrome*"
        d2.targetPolicy = "Proxy"
        try await TidewayCSTModel.upsertRule(editor, draft: d2)

        // Mode 2: full path via PROCESS-NAME
        var d3 = TidewayRuleDraft()
        d3.kind = .processName
        d3.matchValue = "/usr/bin/curl"
        d3.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: d3)

        // Mode 3: .app bundle prefix
        var d4 = TidewayRuleDraft()
        d4.kind = .processName
        d4.matchValue = "/Applications/FakeApp.app/"
        d4.targetPolicy = "Proxy"
        try await TidewayCSTModel.upsertRule(editor, draft: d4)

        let proj = TidewayCSTModel.inspect(editor)
        let procRules = proj.rules.filter { $0.kind == .processName || $0.kind == .processPath }
        #expect(procRules.count == 4)
        #expect(procRules.map(\.kind) == [.processName, .processName, .processPath, .processName])
        #expect(procRules.map(\.draft.matchValue) == ["Safari", "Google Chrome*", "/usr/bin/curl", "/Applications/FakeApp.app/"])
        #expect(procRules.allSatisfy { !$0.isCompound })

        let rootObj = try ProcessRuleUITestHarness.rootJSONObject(editor)
        let rawRules = try #require((rootObj["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(rawRules.contains { ($0["process_name"] as? [String]) == ["Safari"] })
        #expect(rawRules.contains { ($0["process_path_regex"] as? [String]) == ["(^|/)Google Chrome[^/]*$"] })
        #expect(rawRules.contains { ($0["process_path"] as? [String]) == ["/usr/bin/curl"] })
        #expect(rawRules.contains { ($0["process_path_regex"] as? [String]) == ["^/Applications/FakeApp\\.app/"] })

        // Validate against NativeValidation schema + sing-box check
        let rootRef = try editor.rootReference()
        let nativeBytes = try editor.serializedNative(rootRef)
        let context = try ProcessRuleUITestHarness.loadValidationContext()
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)
        let snapshot = try #require(editor.snapshot)
        let validation = await NativeValidation.evaluate(snapshot, context: context, policy: policy)
        #expect(validation.state == .conforms, "validation diagnostics: \(validation.diagnostics)")
        #expect(validation.diagnostics.filter { $0.severity == .error }.isEmpty)

        let check = try ProcessRuleUITestHarness.runSingBoxCheck(jsonData: nativeBytes, in: tempDir)
        #expect(check.exitCode == 0, "sing-box check stderr: \(check.stderr)")

        // Mode switching on an existing rule removes stale match keys cleanly
        var switched = try #require(procRules.first).draft
        switched.matchValue = "Safari*"
        try await TidewayCSTModel.upsertRule(editor, draft: switched)

        var switchedToPath = try #require(TidewayCSTModel.inspect(editor).rules.first { $0.index == switched.index }).draft
        switchedToPath.matchValue = "/Applications/Safari.app/Contents/MacOS/Safari"
        try await TidewayCSTModel.upsertRule(editor, draft: switchedToPath)

        let afterSwitchRoot = try ProcessRuleUITestHarness.rootJSONObject(editor)
        let afterSwitchRaw = try #require((afterSwitchRoot["route"] as? [String: Any])?["rules"] as? [[String: Any]])[switched.index!]
        #expect(afterSwitchRaw["process_name"] == nil)
        #expect(afterSwitchRaw["process_path_regex"] == nil)
        #expect(afterSwitchRaw["process_path"] as? [String] == ["/Applications/Safari.app/Contents/MacOS/Safari"])

        // Mixed-mode comma-separated list throws NativeUIFailure (including Mode 1b + Mode 3)
        var mixed = TidewayRuleDraft()
        mixed.kind = .processName
        mixed.matchValue = "Safari, Safari*"
        mixed.targetPolicy = "Proxy"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRule(editor, draft: mixed)
        }

        var mixed1bAnd3 = TidewayRuleDraft()
        mixed1bAnd3.kind = .processName
        mixed1bAnd3.matchValue = "Safari*, /Applications/FakeApp.app/"
        mixed1bAnd3.targetPolicy = "Proxy"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRule(editor, draft: mixed1bAnd3)
        }

        // Whitespace-only PROCESS-NAME throws NativeUIFailure
        var whitespaceOnly = TidewayRuleDraft()
        whitespaceOnly.kind = .processName
        whitespaceOnly.matchValue = "   "
        whitespaceOnly.targetPolicy = "Proxy"
        await #expect(throws: NativeUIFailure.self) {
            try await TidewayCSTModel.upsertRule(editor, draft: whitespaceOnly)
        }
    }

    @Test("Non-canonical process_path_regex stays .compound and survives target updates losslessly, and M3 Aether remains intact")
    func nonCanonicalRegexPreservedAndAetherIntact() async throws {
        let jsonc = """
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
            "find_process": true,
            "default_domain_resolver": "system",
            "auto_detect_interface": true,
            "final": "Proxy",
            "rules": [
              { "process_path_regex": [".*Helper.*"], "action": "route", "outbound": "Proxy" }
            ]
          }
        }
        """
        let (editor, tempDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: jsonc, label: "non-canonical")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let proj = TidewayCSTModel.inspect(editor)
        #expect(proj.rules.count == 1)
        #expect(proj.rules[0].kind == .compound)
        #expect(proj.rules[0].isCompound)
        #expect(proj.rules[0].matchSummary.contains("process_path_regex"))

        try await TidewayCSTModel.updateRuleTarget(editor, index: 0, targetPolicy: "DIRECT")
        let rootObj = try ProcessRuleUITestHarness.rootJSONObject(editor)
        let rules = try #require((rootObj["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(rules[0]["process_path_regex"] as? [String] == [".*Helper.*"])
        #expect(rules[0]["outbound"] as? String == "DIRECT")

        // M3 Aether preservation smoke check
        #expect(TidewayNodeProtocol.allCases.contains(.aether))
        let generatedKey = try TidewayCSTModel.generateAetherKey()
        #expect(!generatedKey.isEmpty)
    }

    @Test("T5-04c: Mixed Mode 1b+3 process_path_regex decodes as .compound so edits remain saveable")
    @MainActor
    func mixedCanonicalProcessPathRegexModesRemainCompoundAndSaveable() async throws {
        let jsonc = """
        {
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "system" },
            { "type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT" }
          ],
          "dns": { "servers": [{ "type": "local", "tag": "system" }], "final": "system", "strategy": "prefer_ipv4" },
          "route": {
            "find_process": true,
            "default_domain_resolver": "system",
            "auto_detect_interface": true,
            "final": "Proxy",
            "rules": [
              { "process_path_regex": ["(^|/)curl[^/]*$", "^/Applications/Safari\\\\.app/"], "action": "route", "outbound": "Proxy" }
            ]
          }
        }
        """
        let (editor, tempDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: jsonc, label: "mixed-modes")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let proj = TidewayCSTModel.inspect(editor)
        #expect(proj.rules.count == 1)
        #expect(proj.rules[0].kind == .compound)
        #expect(proj.rules[0].isCompound)

        var draft = proj.rules[0].draft
        draft.targetPolicy = "DIRECT"
        try await TidewayCSTModel.upsertRule(editor, draft: draft)

        let rootObj = try ProcessRuleUITestHarness.rootJSONObject(editor)
        let rules = try #require((rootObj["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(rules[0]["process_path_regex"] as? [String] == ["(^|/)curl[^/]*$", "^/Applications/Safari\\.app/"])
        #expect(rules[0]["outbound"] as? String == "DIRECT")
    }

    @Test("ensureDefaultFindProcessIfMissing backfills omitted find_process without clobbering explicit false or comments")
    func ensureDefaultFindProcessIfMissingPreservesExplicitOptOutAndComments() async throws {
        // 1. Existing /route without find_process gets find_process: true while keeping comments & rules
        let legacyJSONC = """
        // 既有設定檔
        {
          "route": {
            "auto_detect_interface": true, // 保留註解
            "final": "Proxy",
            "rules": [{ "domain_suffix": ["apple.com"], "action": "route", "outbound": "DIRECT" }]
          }
        }
        """
        let (legacyEditor, legacyDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: legacyJSONC, label: "legacy-missing-fp")
        defer { try? FileManager.default.removeItem(at: legacyDir) }

        #expect(TidewayCSTModel.inspect(legacyEditor).networkDNS.findProcess == false)
        let changed = try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(legacyEditor)
        #expect(changed == true)
        #expect(TidewayCSTModel.inspect(legacyEditor).networkDNS.findProcess == true)

        let legacyRoot = try ProcessRuleUITestHarness.rootJSONObject(legacyEditor)
        let legacyRoute = try #require(legacyRoot["route"] as? [String: Any])
        #expect(legacyRoute["find_process"] as? Bool == true)
        #expect(legacyRoute["final"] as? String == "Proxy")
        let rawLegacy = String(decoding: try #require(legacyEditor.snapshot?.source.bytes), as: UTF8.self)
        #expect(rawLegacy.contains("既有設定檔"))
        #expect(rawLegacy.contains("保留註解"))

        // Second call is a no-op
        #expect(try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(legacyEditor) == false)

        // 2. Explicit find_process: false is NEVER overwritten
        let optOutJSONC = """
        {
          "route": {
            "find_process": false,
            "final": "DIRECT"
          }
        }
        """
        let (optOutEditor, optOutDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: optOutJSONC, label: "opt-out-fp")
        defer { try? FileManager.default.removeItem(at: optOutDir) }

        #expect(try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(optOutEditor) == false)
        #expect(TidewayCSTModel.inspect(optOutEditor).networkDNS.findProcess == false)

        // 3. Missing /route section gets route: { "find_process": true }
        let noRouteJSONC = """
        {
          "outbounds": [{ "type": "direct", "tag": "DIRECT" }]
        }
        """
        let (noRouteEditor, noRouteDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: noRouteJSONC, label: "no-route-fp")
        defer { try? FileManager.default.removeItem(at: noRouteDir) }

        #expect(try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(noRouteEditor) == true)
        #expect(TidewayCSTModel.inspect(noRouteEditor).networkDNS.findProcess == true)
        let noRouteRoot = try ProcessRuleUITestHarness.rootJSONObject(noRouteEditor)
        #expect((noRouteRoot["route"] as? [String: Any])?["find_process"] as? Bool == true)

        // 4. Null /route/find_process is treated as missing and backfilled to true
        let nullFPJSONC = """
        {
          "route": {
            "find_process": null,
            "final": "DIRECT"
          }
        }
        """
        let (nullFPEditor, nullFPDir) = try await ProcessRuleUITestHarness.makeEditor(initialJSONC: nullFPJSONC, label: "null-fp")
        defer { try? FileManager.default.removeItem(at: nullFPDir) }
        #expect(try await TidewayCSTModel.ensureDefaultFindProcessIfMissing(nullFPEditor) == true)
        #expect(TidewayCSTModel.inspect(nullFPEditor).networkDNS.findProcess == true)
    }
}
