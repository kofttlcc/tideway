import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeDocument

@Suite("V21 WorkspaceStore Batched Save & History Retention")
struct V21WorkspaceStoreBatchSaveTests {
    @Test("Batched mutateElements save preserves JSONC comments and produces a single atomic revision")
    func batchedCSTSavePreservesCommentsAndProducesSingleCommit() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "doc", label: "v21-batch")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let workspaceDir = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let initialText = """
        // Top-level JSONC comment preserved across batched save
        {
          "log": { "level": "info" },
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "final": "DIRECT" }
        }
        """
        let docID = UUID()
        let session = NativeDocumentSession(source: NativeByteSource(Data(initialText.utf8)), documentID: docID)
        let snap = await session.snapshot()
        guard case .unique(let outboundsRef) = snap.resolve("/outbounds") else {
            Issue.record("Expected /outbounds reference")
            return
        }

        let appendedTokens: [Data] = (0..<25).map { idx in
            Data("{\"type\":\"direct\",\"tag\":\"batch-node-\(idx)\"}".utf8)
        }
        let preview = try await session.preview(
            edits: [.mutateElements(parent: outboundsRef, removedElementIDs: [], appendedTokens: appendedTokens)],
            expected: snap.revision
        )
        let commitResult = try await session.commit(preview, acknowledgedEffects: [])
        let updatedBytes = commitResult.snapshot.source.bytes
        let updatedText = String(decoding: updatedBytes, as: UTF8.self)
        #expect(updatedText.contains("// Top-level JSONC comment preserved across batched save"))
        #expect(updatedText.contains("\"batch-node-0\""))
        #expect(updatedText.contains("\"batch-node-24\""))

        let store = try NativeWorkspaceStore(root: workspaceDir)
        let initialView = try await store.open()
        let draft = NativeMetadataDraft(documentID: docID, displayName: "v21-batch", workDirectory: workDir.path)
        let saved = try await store.save(
            NativeStoreSaveRequest(
                basis: initialView.basis,
                source: NativeByteSource(updatedBytes),
                metadata: draft
            )
        )
        let savedRev = saved.receipt.internalCommit.revision
        #expect(savedRev == 1)

        let reopened = try await store.open()
        let reopenedBytes = try #require(reopened.committed?.source.bytes)
        #expect(reopenedBytes == updatedBytes)
    }

    @Test("History retention prunes old revisions/operations and preserves integrity across retained window")
    func historyRetentionPruningAndWindowRestore() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "doc", label: "v21-retention")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let workspaceDir = dir.appendingPathComponent("workspace", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let policy = NativeStorePolicy(maxRetainedOperations: 4, maxRetainedRevisions: 6)
        let store = try NativeWorkspaceStore(root: workspaceDir, policy: policy)
        let docID = UUID()

        var view = try await store.open()
        for rev in 1...10 {
            let payload = Data("{\"log\":{\"level\":\"info\"},\"x_rev\":\(rev)}\n".utf8)
            let draft = NativeMetadataDraft(documentID: docID, displayName: "rev-\(rev)", workDirectory: workDir.path)
            let result = try await store.save(
                NativeStoreSaveRequest(
                    basis: view.basis,
                    source: NativeByteSource(payload),
                    metadata: draft
                )
            )
            view = result.currentView
        }

        let window = try await store.history(limit: nil)
        let retainedCount = window.versions.count
        #expect(retainedCount <= 6)
        #expect(retainedCount >= 5)

        let revisionsDir = workspaceDir.appendingPathComponent("revisions", isDirectory: true)
        let diskRevisionEntries = try FileManager.default.contentsOfDirectory(atPath: revisionsDir.path)
            .filter { !$0.hasPrefix(".") }
        // Kept window (<=6) plus at most 1 transitive commonBaseID preserved for merge integrity, strictly pruned below 10.
        #expect(diskRevisionEntries.count <= 7)
        #expect(diskRevisionEntries.count < 10)

        for stored in window.versions {
            let restored = try await store.historicalVersion(stored.revision.id, expectedBasis: window.basis)
            let restoredDigest = restored.revision.source.digest.hex
            let expectedDigest = stored.revision.source.digest.hex
            #expect(restoredDigest == expectedDigest)
        }
    }
}
