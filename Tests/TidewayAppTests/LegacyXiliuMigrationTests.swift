import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Testing
import TidewayNativeDocument
import TidewayTestSupport
import TidewayTUNCore
@testable import TidewayApp

@Suite("Legacy Xiliu -> Tideway Non-Destructive User Migration Tests")
struct LegacyXiliuMigrationTests {
    @Test("Atomically renames XiliuNativeEditor to TidewayNativeEditor when target is absent")
    func migratesLegacyDataRootWhenTargetAbsent() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "rename")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let appSupport = dir.appendingPathComponent("Application Support", isDirectory: true)
        let launchAgents = dir.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        let legacyRoot = appSupport.appendingPathComponent("XiliuNativeEditor", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
        let markerFile = legacyRoot.appendingPathComponent("workspace-marker.json")
        let expectedBytes = Data("{\"preserved\":true}\n".utf8)
        try expectedBytes.write(to: markerFile)

        let suiteName = "local.tideway.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: appSupport,
            launchAgentsDirectory: launchAgents,
            defaults: defaults,
            runLaunchctl: false
        )
        #expect(res.migratedDataRoot == true)
        #expect(!FileManager.default.fileExists(atPath: legacyRoot.path))

        let migratedMarker = appSupport
            .appendingPathComponent("TidewayNativeEditor", isDirectory: true)
            .appendingPathComponent("workspace-marker.json")
        let actualBytes = try Data(contentsOf: migratedMarker)
        #expect(actualBytes == expectedBytes)
    }

    @Test("Never overwrites or deletes existing TidewayNativeEditor or legacy folder when target already exists")
    func preservesBothDirectoriesWhenTargetExists() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "existing")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let appSupport = dir.appendingPathComponent("Application Support", isDirectory: true)
        let launchAgents = dir.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        let legacyRoot = appSupport.appendingPathComponent("XiliuNativeEditor", isDirectory: true)
        let targetRoot = appSupport.appendingPathComponent("TidewayNativeEditor", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetRoot, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: legacyRoot.appendingPathComponent("a.txt"))
        try Data("current".utf8).write(to: targetRoot.appendingPathComponent("b.txt"))

        let suiteName = "local.tideway.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: appSupport,
            launchAgentsDirectory: launchAgents,
            defaults: defaults,
            runLaunchctl: false
        )
        #expect(res.migratedDataRoot == false)
        #expect(FileManager.default.fileExists(atPath: legacyRoot.appendingPathComponent("a.txt").path))
        #expect(FileManager.default.fileExists(atPath: targetRoot.appendingPathComponent("b.txt").path))
    }

    @Test("Refuses to follow symlink legacy XiliuNativeEditor directory")
    func refusesSymlinkLegacyDataRoot() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "symlink")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let appSupport = dir.appendingPathComponent("Application Support", isDirectory: true)
        let launchAgents = dir.appendingPathComponent("LaunchAgents", isDirectory: true)
        let external = dir.appendingPathComponent("external-target", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)

        let legacySymlink = appSupport.appendingPathComponent("XiliuNativeEditor")
        try FileManager.default.createSymbolicLink(at: legacySymlink, withDestinationURL: external)

        let suiteName = "local.tideway.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: appSupport,
            launchAgentsDirectory: launchAgents,
            defaults: defaults,
            runLaunchctl: false
        )
        #expect(res.migratedDataRoot == false)
        #expect(!FileManager.default.fileExists(atPath: appSupport.appendingPathComponent("TidewayNativeEditor").path))
    }

    @Test("Migrates unset legacy UserDefaults keys without overwriting existing Tideway values")
    func migratesUserDefaultsNonDestructively() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "defaults")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let suiteName = "local.tideway.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(12, forKey: "xiliu.tideway.nodeConnectivity.timeoutSeconds")
        defaults.set(true, forKey: "xiliu.tideway.nodeConnectivity.sortNodesByLatency")
        // Pre-populate new key to verify it is NOT overwritten
        defaults.set(false, forKey: "tideway.nodeConnectivity.sortNodesByLatency")

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: dir,
            launchAgentsDirectory: dir,
            defaults: defaults,
            legacyDefaults: nil,
            runLaunchctl: false
        )
        #expect(res.migratedUserDefaultsCount == 1)
        #expect(defaults.integer(forKey: "tideway.nodeConnectivity.timeoutSeconds") == 12)
        #expect(defaults.bool(forKey: "tideway.nodeConnectivity.sortNodesByLatency") == false)
    }

    @Test("Migrates cross-domain legacy Xiliu UserDefaults including showSpeedInMenuBar without overwriting existing Tideway keys")
    func migratesCrossDomainLegacyUserDefaultsIncludingMenuBarSpeed() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "cross-domain-defaults")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let legacySuiteName = "local.tideway.test.legacy-domain.\(UUID().uuidString)"
        let targetSuiteName = "local.tideway.test.target-domain.\(UUID().uuidString)"
        let legacyDefaults = try #require(UserDefaults(suiteName: legacySuiteName))
        let targetDefaults = try #require(UserDefaults(suiteName: targetSuiteName))
        defer {
            legacyDefaults.removePersistentDomain(forName: legacySuiteName)
            targetDefaults.removePersistentDomain(forName: targetSuiteName)
        }

        legacyDefaults.set("https://cp.cloudflare.com/generate_204", forKey: "xiliu.tideway.nodeConnectivity.testURL")
        legacyDefaults.set(9, forKey: "xiliu.tideway.nodeConnectivity.timeoutSeconds")
        legacyDefaults.set(true, forKey: "xiliu.tideway.nodeConnectivity.sortNodesByLatency")
        legacyDefaults.set(false, forKey: "tideway.showSpeedInMenuBar")

        // Pre-populate one target key to verify existing Tideway values are preserved
        targetDefaults.set(false, forKey: "tideway.nodeConnectivity.sortNodesByLatency")

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: dir,
            launchAgentsDirectory: dir,
            defaults: targetDefaults,
            legacyDefaults: legacyDefaults,
            runLaunchctl: false
        )
        #expect(res.migratedUserDefaultsCount == 3)
        #expect(targetDefaults.string(forKey: "tideway.nodeConnectivity.testURL") == "https://cp.cloudflare.com/generate_204")
        #expect(targetDefaults.integer(forKey: "tideway.nodeConnectivity.timeoutSeconds") == 9)
        #expect(targetDefaults.bool(forKey: "tideway.nodeConnectivity.sortNodesByLatency") == false)
        #expect(targetDefaults.object(forKey: "tideway.showSpeedInMenuBar") as? Bool == false)
    }

    @Test("Removes legacy per-user autostart LaunchAgent plist cleanly in isolated mode")
    func cleansLegacyAutostartLaunchAgentPlist() throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "agent")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let launchAgents = dir.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)
        let legacyPlist = launchAgents.appendingPathComponent("local.xiliu.app.autostart.plist")
        try Data("<plist/>".utf8).write(to: legacyPlist)

        let suiteName = "local.tideway.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let res = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: dir,
            launchAgentsDirectory: launchAgents,
            defaults: defaults,
            runLaunchctl: false
        )
        #expect(res.cleanedLegacyLaunchAgent == true)
        #expect(!FileManager.default.fileExists(atPath: legacyPlist.path))
    }

    @Test("NativeDataBackup.decryptBytes reads both new Tideway and legacy Xiliu AAD envelopes")
    func decryptsLegacyBackupEnvelope() throws {
        let password = "migration-test-password-123"
        let plaintext = Data("{\"hello\":\"tideway\"}".utf8)

        // 1. New Tideway AAD roundtrip
        let modernArchive = try NativeDataBackup.encryptBytes(plaintext, password: password, purpose: .document)
        let modernPlain = try NativeDataBackup.decryptBytes(modernArchive, password: password, purpose: .document)
        #expect(modernPlain == plaintext)

        // 2. Legacy Xiliu AAD envelope constructed manually with identical PBKDF2 + AES-GCM parameters
        let salt = Data((0..<32).map { UInt8($0 + 1) })
        let pwData = Data(password.utf8)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { out in
            pwData.withUnsafeBytes { raw in
                salt.withUnsafeBytes { saltRaw in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        raw.baseAddress!.assumingMemoryBound(to: Int8.self),
                        raw.count,
                        saltRaw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        saltRaw.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        600_000,
                        out.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        out.count
                    )
                }
            }
        }
        #expect(status == kCCSuccess)
        let sealed = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: derived),
            authenticating: LegacyXiliuMigration.legacyDocumentBackupDomain
        )
        let combined = try #require(sealed.combined)
        struct TestEnvelope: Encodable {
            let format: Int
            let kdf: String
            let rounds: Int
            let salt: Data
            let ciphertext: Data
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let legacyArchive = try encoder.encode(
            TestEnvelope(format: 1, kdf: "PBKDF2-HMAC-SHA256", rounds: 600_000, salt: salt, ciphertext: combined)
        )
        let decryptedLegacy = try NativeDataBackup.decryptBytes(legacyArchive, password: password, purpose: .document)
        #expect(decryptedLegacy == plaintext)
    }

    @Test("Reopening migrated XiliuNativeEditor profile under TidewayNativeEditor auto-relocates workDirectory without ENOENT")
    @MainActor
    func relocatesDocumentWorkDirectoryAfterLegacyFolderRenameWithoutENOENT() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "migration", label: "work-relocate")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let appSupport = dir.appendingPathComponent("Application Support", isDirectory: true)
        let launchAgents = dir.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        let legacyRoot = appSupport.appendingPathComponent("XiliuNativeEditor", isDirectory: true)
        let targetRoot = appSupport.appendingPathComponent("TidewayNativeEditor", isDirectory: true)

        // 1. Create and commit a document under the legacy XiliuNativeEditor data root so metadata.workDirectory
        //    records .../XiliuNativeEditor/documents/<UUID>/work.
        let legacyWorkspace = NativeAppWorkspace(dataRoot: legacyRoot)
        await legacyWorkspace.start()
        try await legacyWorkspace.save()
        let originalWorkDir = try #require(legacyWorkspace.editor.metadata?.workDirectory)
        #expect(originalWorkDir.contains("/XiliuNativeEditor/documents/"))
        legacyWorkspace.tideway.watchdog.stopForTermination()
        await legacyWorkspace.cancelActiveWorkForClose()

        // 2. Run atomic brand migration (XiliuNativeEditor -> TidewayNativeEditor).
        let suiteName = "local.tideway.test.migration.relocate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let migrationResult = LegacyXiliuMigration.migrateIfNeeded(
            appSupportDirectory: appSupport,
            launchAgentsDirectory: launchAgents,
            defaults: defaults,
            legacyDefaults: nil,
            runLaunchctl: false
        )
        #expect(migrationResult.migratedDataRoot == true)
        #expect(!FileManager.default.fileExists(atPath: originalWorkDir))

        // 3. Reopen under TidewayNativeEditor; workDirectory must auto-relocate and auto-save cleanly.
        let migratedWorkspace = NativeAppWorkspace(dataRoot: targetRoot)
        defer { migratedWorkspace.tideway.watchdog.stopForTermination() }
        await migratedWorkspace.start()

        #expect(migratedWorkspace.failure == nil)
        #expect(migratedWorkspace.hasUnsavedState == false)
        let relocatedWorkDir = try #require(migratedWorkspace.editor.metadata?.workDirectory)
        #expect(relocatedWorkDir.contains("/TidewayNativeEditor/documents/"))
        #expect(!relocatedWorkDir.contains("/XiliuNativeEditor/"))
        #expect(FileManager.default.fileExists(atPath: relocatedWorkDir))

        // 4. Both overlay workDirectory traversal and runtime NativeFiles.directory must succeed with zero ENOENT.
        let selection = try NativeWorkDirectorySelection(explicitURL: URL(fileURLWithPath: relocatedWorkDir))
        #expect(selection.record.path == relocatedWorkDir)
        let pin = try NativeFiles.directory(URL(fileURLWithPath: relocatedWorkDir))
        #expect(pin.path == relocatedWorkDir)

        // 5. Pure TUN preparation path must not fail with config read/write errno=2 (ENOENT).
        _ = await migratedWorkspace.tideway.ensurePureTUNConfigurationAndStart()
        let banner = migratedWorkspace.tideway.bannerMessage ?? ""
        #expect(!banner.contains("設定檔讀寫失敗"))
        #expect(!banner.contains("errno=2"))

        await migratedWorkspace.cancelActiveWorkForClose()
    }
}
