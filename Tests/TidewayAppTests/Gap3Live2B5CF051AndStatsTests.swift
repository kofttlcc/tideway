import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("Gap 3 — Live 2B5CF051 Post-Reboot/Inode Drift, Forms Recovery, TUN Toggle & Observation Stats Transition")
struct Gap3Live2B5CF051AndStatsTests {
    private static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-gap3-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private static func realpathURL(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else {
            return url.resolvingSymlinksInPath()
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private static func sanitizedLive2B5CF051Config() -> String {
        #"""
        // Exact live real-tun-e2e profile (sanitized PSK, omitting find_process & tun.stack)
        {
          "log": { "level": "info", "timestamp": true },
          "experimental": {
            "clash_api": {
              "default_mode": "Global"
            }
          },
          "dns": {
            "servers": [
              { "type": "local", "tag": "local-dns" },
              { "type": "fakeip", "tag": "fakeip-dns", "inet4_range": "198.18.0.0/15" }
            ],
            "final": "local-dns",
            "strategy": "prefer_ipv4"
          },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": false },
            { "type": "tun", "tag": "tun-in", "address": ["198.18.0.1/24"], "mtu": 9000, "auto_route": true, "strict_route": true }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT", "domain_resolver": "local-dns" },
            { "type": "snell", "tag": "1", "server": "example.invalid", "server_port": 6160, "psk": "sanitized-test-psk", "version": 4 },
            { "type": "selector", "tag": "Proxy", "outbounds": ["1", "DIRECT"], "default": "1" }
          ],
          "route": {
            "rules": [
              { "action": "sniff" },
              { "protocol": "dns", "action": "hijack-dns" },
              { "clash_mode": "Direct", "action": "route", "outbound": "DIRECT" },
              { "clash_mode": "Global", "action": "route", "outbound": "Proxy" }
            ],
            "final": "Proxy",
            "auto_detect_interface": true,
            "default_domain_resolver": "local-dns"
          }
        }
        """#
    }

    private static func forceWorkSyncUnknown(under dataRoot: URL, docID: UUID) throws {
        let docDir = dataRoot.appendingPathComponent("documents/\(docID.uuidString)", isDirectory: true)
        let workFile = docDir.appendingPathComponent("work/config.jsonc")
        let bytes = try Data(contentsOf: workFile)
        let holder = docDir.appendingPathComponent("work/inode-holder.tmp")
        try bytes.write(to: holder, options: [])
        try FileManager.default.removeItem(at: workFile)
        let fresh = docDir.appendingPathComponent("work/config.tmp")
        try bytes.write(to: fresh, options: [])
        try FileManager.default.moveItem(at: fresh, to: workFile)
        try? FileManager.default.removeItem(at: holder)

        let syncProofs = docDir.appendingPathComponent("sync-proofs", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(at: syncProofs, includingPropertiesForKeys: nil) {
            for entry in entries {
                try? FileManager.default.removeItem(at: entry)
            }
        }
        let opsDir = docDir.appendingPathComponent("operations", isDirectory: true)
        if let ops = try? FileManager.default.contentsOfDirectory(at: opsDir, includingPropertiesForKeys: nil) {
            for op in ops {
                try? FileManager.default.removeItem(at: op.appendingPathComponent("work-confirmed.json"))
            }
        }
    }

    @Test("workSyncKnown=false and formsJournalRecoveryRequired on live 2B5CF051 clone migrate cleanly across start, syncAndReload, and setEnhancedTUN without duplicate saves")
    @MainActor
    func workSyncUnknownAndFormsRecoveryOnLive2B5CF051Clone() async throws {
        let dir = try Self.makeTempDir("2b5cf051-worksync")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = Self.realpathURL(dir)

        let wsSeed = NativeAppWorkspace(dataRoot: realDir)
        await wsSeed.start()
        #expect(wsSeed.failure == nil)
        let srcFile = realDir.appendingPathComponent("real-tun-e2e.jsonc")
        let initialBytes = Data(Self.sanitizedLive2B5CF051Config().utf8)
        try initialBytes.write(to: srcFile, options: .atomic)
        try await wsSeed.createAndActivateDocument(
            bytes: initialBytes,
            name: "real-tun-e2e",
            origin: srcFile.path,
            workDirectory: realDir,
            autoSaveScaffolding: false
        )
        try await wsSeed.save()
        let docID = try #require(wsSeed.activeDocument?.id)
        let revID = try #require(wsSeed.editor.dataSavedVersionID)
        await wsSeed.cancelActiveWorkForClose()

        try Self.forceWorkSyncUnknown(under: realDir, docID: docID)
        let docDir = realDir.appendingPathComponent("documents/\(docID.uuidString)", isDirectory: true)
        let preOpen = try await NativeWorkspaceStore(root: docDir).open()
        #expect(preOpen.workSyncKnown == false)

        // 1. Reopen when preOpen.workSyncKnown == false (no workIssue): NativeAppWorkspace.start() cleanly resolves & migrates find_process
        let wsAfter = NativeAppWorkspace(dataRoot: realDir)
        await wsAfter.start()
        #expect(wsAfter.failure == nil)
        #expect(wsAfter.activeDocument?.id == docID)
        #expect(wsAfter.editor.workspaceWorkSyncKnown == true)
        #expect(!wsAfter.hasUnsavedState)
        #expect(wsAfter.tideway.projection.networkDNS.findProcess == true)
        let migratedRev = try #require(wsAfter.editor.dataSavedVersionID)
        #expect(migratedRev != revID)

        // 2. Subsequent syncAndReload must NOT create spurious extra revisions when already migrated
        let syncedAgain = await wsAfter.tideway.syncAndReload()
        #expect(syncedAgain)
        #expect(wsAfter.editor.dataSavedVersionID == migratedRev)

        let finalBytes = try #require(wsAfter.editor.snapshot?.source.bytes)
        #expect(String(decoding: finalBytes, as: UTF8.self).contains("// Exact live real-tun-e2e profile"))
        let obj = try #require(try JSONSerialization.jsonObject(with: JSONCDocument(finalBytes).jsonData()) as? [String: Any])
        #expect((obj["route"] as? [String: Any])?["find_process"] as? Bool == true)

        await wsAfter.cancelActiveWorkForClose()

        // 3. Corrupt ui-form-selections-v1.json is gracefully ignored on reopen (non-destructive)
        let dirCorrupt = try Self.makeTempDir("2b5cf051-forms-corrupt")
        defer { try? FileManager.default.removeItem(at: dirCorrupt) }
        let realDirCorrupt = Self.realpathURL(dirCorrupt)
        let wsSeedC = NativeAppWorkspace(dataRoot: realDirCorrupt)
        await wsSeedC.start()
        let srcFileC = realDirCorrupt.appendingPathComponent("real-tun-e2e-corrupt.jsonc")
        try initialBytes.write(to: srcFileC, options: .atomic)
        try await wsSeedC.createAndActivateDocument(
            bytes: initialBytes,
            name: "real-tun-e2e",
            origin: srcFileC.path,
            workDirectory: realDirCorrupt,
            autoSaveScaffolding: false
        )
        try await wsSeedC.save()
        let docIDC = try #require(wsSeedC.activeDocument?.id)
        await wsSeedC.cancelActiveWorkForClose()

        let corruptJournalURL = realDirCorrupt
            .appendingPathComponent("documents/\(docIDC.uuidString)/ui-form-selections-v1.json")
        try Data("{\"corrupt\":".utf8).write(to: corruptJournalURL, options: .atomic)

        let wsCorrupt = NativeAppWorkspace(dataRoot: realDirCorrupt)
        await wsCorrupt.start()
        #expect(wsCorrupt.failure == nil)
        #expect(wsCorrupt.activeDocument?.id == docIDC)
        #expect(!wsCorrupt.hasUnsavedState)
        await wsCorrupt.cancelActiveWorkForClose()

        // 4. Stale mismatched ui-form-selections-v1.json is gracefully ignored on reopen & backfills find_process cleanly via setEnhancedTUN
        let dirForms = try Self.makeTempDir("2b5cf051-forms-recovery")
        defer { try? FileManager.default.removeItem(at: dirForms) }
        let realDirForms = Self.realpathURL(dirForms)
        let wsSeedF = NativeAppWorkspace(dataRoot: realDirForms)
        await wsSeedF.start()
        let srcFileF = realDirForms.appendingPathComponent("real-tun-e2e-forms.jsonc")
        try initialBytes.write(to: srcFileF, options: .atomic)
        try await wsSeedF.createAndActivateDocument(
            bytes: initialBytes,
            name: "real-tun-e2e",
            origin: srcFileF.path,
            workDirectory: realDirForms,
            autoSaveScaffolding: false
        )
        try await wsSeedF.save()
        let docIDF = try #require(wsSeedF.activeDocument?.id)
        let revIDF = try #require(wsSeedF.editor.dataSavedVersionID)
        let docDirForms = realDirForms.appendingPathComponent("documents/\(docIDF.uuidString)", isDirectory: true)
        let journalURL = docDirForms.appendingPathComponent("ui-form-selections-v1.json")
        let mismatchedJournal: [String: Any] = [
            "format": 1,
            "records": [[
                "format": 1,
                "nativeRevisionID": revIDF.uuidString,
                "documentID": docIDF.uuidString,
                "sourceSHA": String(repeating: "0", count: 64),
                "catalogSHA": String(repeating: "a", count: 64),
                "state": ["selections": [], "contexts": [], "mounts": []]
            ]]
        ]
        try JSONSerialization.data(withJSONObject: mismatchedJournal).write(to: journalURL, options: .atomic)
        try await wsSeedF.editor.reopen(workspace: docDirForms)
        #expect(wsSeedF.editor.hasUnsavedWorkspaceState == false)
        let preRecoverBytes = try #require(wsSeedF.editor.snapshot?.source.bytes)
        #expect(!String(decoding: preRecoverBytes, as: UTF8.self).contains("\"find_process\""))
        await wsSeedF.tideway.setEnhancedTUN(false)
        #expect(wsSeedF.tideway.bannerMessage == nil, "setEnhancedTUN(false) failed with legacy ui-form-selections-v1.json present: \(wsSeedF.tideway.bannerMessage ?? "")")
        #expect(wsSeedF.tideway.projection.networkDNS.enhancedTUNEnabled == false)
        #expect(wsSeedF.tideway.projection.networkDNS.findProcess == true)

        await wsSeedF.cancelActiveWorkForClose()

        // 4b. Unsaved metadata drift on a profile missing find_process + startEngine migrates & saves without losing metadata or comments
        let dirMetaBackfill = try Self.makeTempDir("2b5cf051-meta-backfill")
        defer { try? FileManager.default.removeItem(at: dirMetaBackfill) }
        let realDirMetaBackfill = Self.realpathURL(dirMetaBackfill)
        let wsMetaBF = NativeAppWorkspace(dataRoot: realDirMetaBackfill)
        await wsMetaBF.start()
        let srcFileMB = realDirMetaBackfill.appendingPathComponent("real-tun-e2e-mb.jsonc")
        try initialBytes.write(to: srcFileMB, options: .atomic)
        try await wsMetaBF.createAndActivateDocument(
            bytes: initialBytes,
            name: "real-tun-e2e",
            origin: srcFileMB.path,
            workDirectory: realDirMetaBackfill,
            autoSaveScaffolding: false
        )
        try await wsMetaBF.save()
        wsMetaBF.editor.setWorkspaceDisplayName("drifted-migrate")
        #expect(wsMetaBF.editor.hasUnsavedWorkspaceState == true)
        await wsMetaBF.tideway.startEngine()
        #expect(wsMetaBF.tideway.projection.networkDNS.findProcess == true)
        #expect(wsMetaBF.editor.metadata?.displayName == "drifted-migrate")
        let mbText = String(decoding: try #require(wsMetaBF.editor.snapshot?.source.bytes), as: UTF8.self)
        #expect(mbText.contains("// Exact live real-tun-e2e profile"))
        await wsMetaBF.cancelActiveWorkForClose()

        // 5. Unsaved metadata drift + startEngine (syncAndReload autoStartIfNeeded: true) preserves drift and migrates cleanly
        let dirMeta = try Self.makeTempDir("2b5cf051-meta-drift")
        defer { try? FileManager.default.removeItem(at: dirMeta) }
        let realDirMeta = Self.realpathURL(dirMeta)
        let wsMeta = NativeAppWorkspace(dataRoot: realDirMeta)
        await wsMeta.start()
        let explicitDisabledBytes = Data(
            Self.sanitizedLive2B5CF051Config()
                .replacingOccurrences(of: "\"rules\": [", with: "\"find_process\": false,\n    \"rules\": [")
                .utf8
        )
        let srcFileM = realDirMeta.appendingPathComponent("real-tun-e2e-explicit-false.jsonc")
        try explicitDisabledBytes.write(to: srcFileM, options: .atomic)
        try await wsMeta.createAndActivateDocument(
            bytes: explicitDisabledBytes,
            name: "explicit-false",
            origin: srcFileM.path,
            workDirectory: realDirMeta,
            autoSaveScaffolding: false
        )
        try await wsMeta.save()
        let docIDM = try #require(wsMeta.activeDocument?.id)
        await wsMeta.cancelActiveWorkForClose()

        let wsExplicit = NativeAppWorkspace(dataRoot: realDirMeta)
        await wsExplicit.start()
        #expect(wsExplicit.failure == nil)
        #expect(wsExplicit.activeDocument?.id == docIDM)
        // Explicit find_process=false MUST never be clobbered by reopenDocument, syncAndReload, startEngine, or setEnhancedTUN!
        #expect(wsExplicit.tideway.projection.networkDNS.findProcess == false)
        wsExplicit.editor.setWorkspaceDisplayName("drifted-title")
        #expect(wsExplicit.editor.hasUnsavedWorkspaceState == true)
        await wsExplicit.tideway.startEngine()
        #expect(wsExplicit.tideway.projection.networkDNS.findProcess == false)
        await wsExplicit.tideway.setEnhancedTUN(false)
        #expect(wsExplicit.tideway.projection.networkDNS.findProcess == false)
        let explicitBytesAfter = try #require(wsExplicit.editor.snapshot?.source.bytes)
        let explicitTextAfter = String(decoding: explicitBytesAfter, as: UTF8.self)
        #expect(explicitTextAfter.contains("// Exact live real-tun-e2e profile"))
        #expect(wsExplicit.editor.metadata?.displayName == "drifted-title")

        await wsExplicit.cancelActiveWorkForClose()
    }

    @Test("Real NativeAppObservation.onConnectionsUpdated transitions 200-entry unattributed tideway-traffic-stats-v1.json into attributed session without manual store bypass")
    @MainActor
    func observationCallbackTransitionsUnattributedFixtureToAttributedSession() async throws {
        let dir = try Self.makeTempDir("stats-obs-transition")
        defer { try? FileManager.default.removeItem(at: dir) }
        let realDir = Self.realpathURL(dir)

        // 1. Seed 200 unattributed connections in tideway-traffic-stats-v1.json
        do {
            let store = try TidewayTrafficStatsStore(dataRoot: realDir, flushDebounceInterval: 0)
            store.startNewSession()
            let unattributed = (0..<200).map { idx in
                TidewayTrafficConnectionSample(
                    id: "old-unattr-\(idx)",
                    uploadBytes: 100,
                    downloadBytes: 500,
                    processPath: nil,
                    processDisplayName: TidewayTrafficNormalizer.unattributedNativeDisplayName,
                    isSystemBoundary: true,
                    domain: "old.example.com",
                    destination: "93.184.216.34:443",
                    rule: "clash_mode=Global",
                    outbound: "1",
                    chain: ["1", "Proxy"],
                    network: "tcp",
                    createdAt: Date(timeIntervalSinceNow: -600),
                    closedAt: Date(timeIntervalSinceNow: -590)
                )
            }
            try store.ingest(sessionID: "worker-OLD-UNATTR", connections: unattributed, flushImmediately: true)
        }

        let ws = NativeAppWorkspace(dataRoot: realDir)
        await ws.start()
        #expect(ws.failure == nil)

        let beforeSession = ws.tideway.statsSnapshot(for: .session)
        #expect(beforeSession.connectionCount == 0)
        let beforeCum = ws.tideway.statsSnapshot(for: .cumulative)
        #expect(beforeCum.connectionCount == 200)
        #expect(beforeCum.byProcess.first?.key == "unattributed")

        var tracker = TidewayTrafficSessionTracker()
        let w1 = UUID()
        let w2 = UUID()
        #expect(tracker.update(isEngineRunning: false, workerID: w1) == true)
        #expect(tracker.activeSessionID == "worker-\(w1.uuidString)")
        #expect(tracker.update(isEngineRunning: true, workerID: w2) == true)
        #expect(tracker.activeSessionID == "worker-\(w2.uuidString)")

        var procRaw = Data()
        procRaw += ProtoMessage.field(2, 501)
        procRaw += ProtoMessage.field(4, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

        var raw = Data()
        raw += ProtoMessage.field(1, "live-chrome-1")
        raw += ProtoMessage.field(2, "tun-in")
        raw += ProtoMessage.field(3, "tun")
        raw += ProtoMessage.field(5, "tcp")
        raw += ProtoMessage.field(6, "198.18.0.1:52000")
        raw += ProtoMessage.field(7, "198.18.0.2:443")
        raw += ProtoMessage.field(8, "example.com")
        raw += ProtoMessage.field(12, 1_700_000_000_000)
        raw += ProtoMessage.field(16, 4096)
        raw += ProtoMessage.field(17, 16384)
        raw += ProtoMessage.field(18, "clash_mode=Global")
        raw += ProtoMessage.field(19, "1")
        raw += ProtoMessage.field(21, Data("1".utf8))
        raw += ProtoMessage.field(21, Data("Proxy".utf8))
        raw += ProtoMessage.field(22, procRaw)
        let chromeConn = try NativeAPIConnection.read(raw)

        ws.runtime.observation.onConnectionsUpdated?([chromeConn])

        let sessionStats = ws.tideway.statsSnapshot(for: .session)
        let cumStats = ws.tideway.statsSnapshot(for: .cumulative)
        let chromeSession = sessionStats.byProcess.first { $0.key == "/Applications/Google Chrome.app" }
        #expect(chromeSession != nil)
        #expect(chromeSession?.displayName == "Google Chrome")
        #expect(chromeSession?.totalBytes == 20_480)
        #expect(!sessionStats.byProcess.contains { $0.key == "unattributed" })
        #expect(cumStats.byProcess.contains { $0.key == "/Applications/Google Chrome.app" && $0.totalBytes == 20_480 })

        let grouped = TidewayConnectionsPage.groupConnections(
            [chromeConn],
            dimension: .process,
            isActive: true,
            tideway: ws.tideway
        )
        #expect(grouped.count == 1)
        #expect(grouped.first?.title == "Google Chrome")
        #expect(grouped.first?.id != "unattributed")

        await ws.cancelActiveWorkForClose()
    }
}
