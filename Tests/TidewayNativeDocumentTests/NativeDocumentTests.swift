import Darwin
import Foundation
import Testing
@testable import TidewayNativeDocument

private enum DocumentFixturePaths {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static func fixtureBytes(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/\(name)"))
    }
}

@Suite("TidewayNativeDocument JSONC CST & Lossless Edits")
struct NativeDocumentTests {
    @Test("Parses JSONC with single-line and block comments plus unknown keys")
    func parsesJSONCWithComments() throws {
        let bytes = try DocumentFixturePaths.fixtureBytes("sample-singbox.jsonc")
        let result = NativeDocumentParser.parse(NativeByteSource(bytes))
        #expect(result.failure == nil)
        #expect(result.diagnostics.isEmpty)
        let doc = try #require(result.document)
        guard case let .unique(levelRef) = doc.resolve("/log/level", documentID: UUID(), generation: 0) else {
            Issue.record("Expected /log/level pointer to resolve uniquely")
            return
        }
        guard case let .string(projection) = try doc.value(levelRef, documentID: levelRef.documentID, generation: 0) else {
            Issue.record("Expected /log/level to be string")
            return
        }
        #expect(projection.scalarValue == "info")
    }

    @Test("Lossless roundtrip edit via JSON Pointer preserves comments, formatting, and unknown fields")
    func losslessRoundtripViaPointer() async throws {
        let original = try DocumentFixturePaths.fixtureBytes("sample-singbox.jsonc")
        let session = NativeDocumentSession(source: NativeByteSource(original))
        let initial = await session.snapshot()
        #expect(initial.state == .syntaxValid)

        guard case let .unique(levelRef) = try await session.resolve("/log/level", expected: initial.revision) else {
            Issue.record("Missing /log/level")
            return
        }
        let preview = try await session.preview(
            edits: [.replaceValue(levelRef, token: Data("\"debug\"".utf8))],
            expected: initial.revision
        )
        let commit = try await session.commit(preview, acknowledgedEffects: preview.requiredAcknowledgements)
        let updatedText = String(decoding: commit.snapshot.source.bytes, as: UTF8.self)

        #expect(updatedText.contains("// 頂層 JSONC 註解：保留格式、縮排與自訂擴充欄位"))
        #expect(updatedText.contains("/* 區塊註解：日誌設定 */"))
        #expect(updatedText.contains("// 行尾註解：預設日誌層級"))
        #expect(updatedText.contains("// 未知欄位應在編修後完整保留"))
        #expect(updatedText.contains("\"x-custom-preserve\""))
        #expect(updatedText.contains("\"alpha\", \"beta\""))
        #expect(updatedText.contains("\"level\": \"debug\""))

        guard case let .unique(updatedLevelRef) = commit.snapshot.resolve("/log/level") else {
            Issue.record("Updated snapshot should still resolve /log/level")
            return
        }
        guard case let .string(str) = try commit.snapshot.value(updatedLevelRef) else {
            Issue.record("Expected string value at /log/level after commit")
            return
        }
        #expect(str.scalarValue == "debug")
    }

    @Test("Member insertion, renaming, and removal keep sibling trivia and unknown fields intact")
    func insertRenameRemovePreservingTrivia() async throws {
        let original = try DocumentFixturePaths.fixtureBytes("sample-singbox.jsonc")
        let session = NativeDocumentSession(source: NativeByteSource(original))
        let snap0 = await session.snapshot()

        guard case let .unique(customRef) = try await session.resolve("/x-custom-preserve", expected: snap0.revision) else {
            Issue.record("Expected /x-custom-preserve object")
            return
        }
        let insertPreview = try await session.preview(
            edits: [
                .insertMember(
                    parent: customRef,
                    member: NativeNewMember(keyToken: Data("\"note\"".utf8), valueToken: Data("\"kept\"".utf8)),
                    beforeMemberID: nil
                )
            ],
            expected: snap0.revision
        )
        let snap1 = try await session.commit(insertPreview, acknowledgedEffects: insertPreview.requiredAcknowledgements).snapshot

        guard case let .unique(noteRef) = snap1.resolve("/x-custom-preserve/note") else {
            Issue.record("Inserted /x-custom-preserve/note should resolve")
            return
        }
        guard case let .string(noteValue) = try snap1.value(noteRef) else {
            Issue.record("Inserted /x-custom-preserve/note should be string")
            return
        }
        #expect(noteValue.scalarValue == "kept")

        let removePreview = try await session.preview(
            edits: [.removeMember(noteRef)],
            expected: snap1.revision
        )
        let snap2 = try await session.commit(removePreview, acknowledgedEffects: removePreview.requiredAcknowledgements).snapshot
        if case .missing = snap2.resolve("/x-custom-preserve/note") {
            // expected
        } else {
            Issue.record("Removed /x-custom-preserve/note should be missing")
        }
        let finalText = String(decoding: snap2.source.bytes, as: UTF8.self)
        #expect(finalText.contains("// 未知欄位應在編修後完整保留"))
        #expect(finalText.contains("\"owner\": \"fixture\""))
        #expect(finalText.contains("/* 區塊註解：日誌設定 */"))
    }

    @Test("Three-way merge preserves JSONC comments for independent paths and rejects unpermitted merges")
    func threeWayMergeAndConflict() throws {
        let baseText = """
        // merge header comment
        {
          "log": {
            /* keep inner comment */
            "level": "info"
          },
          "route": {
            "final": "direct"
          }
        }
        """
        let localText = baseText.replacingOccurrences(of: "\"level\": \"info\"", with: "\"level\": \"warn\"")
        let externalText = baseText.replacingOccurrences(of: "\"final\": \"direct\"", with: "\"final\": \"proxy\"")

        let safety = NativeMergeSafety(
            classificationID: "fixture-independent",
            independentPaths: [
                NativeMergePath(["log", "level"]),
                NativeMergePath(["route", "final"]),
            ]
        )
        let outcome = try NativeThreeWayMerge.merge(
            base: Data(baseText.utf8),
            local: Data(localText.utf8),
            external: Data(externalText.utf8),
            safety: safety
        )
        switch outcome {
        case let .candidate(mergedBytes, patches):
            #expect(!patches.isEmpty)
            let mergedText = String(decoding: mergedBytes, as: UTF8.self)
            #expect(mergedText.contains("// merge header comment"))
            #expect(mergedText.contains("/* keep inner comment */"))
            #expect(mergedText.contains("\"level\": \"warn\""))
            #expect(mergedText.contains("\"final\": \"proxy\""))
        case let .conflict(conflict):
            Issue.record("Unexpected merge conflict: \(conflict.reason)")
        }

        let blocked = try NativeThreeWayMerge.merge(
            base: Data(baseText.utf8),
            local: Data(localText.utf8),
            external: Data(externalText.utf8),
            safety: nil
        )
        if case .conflict = blocked {
            // expected when safety classification is absent
        } else {
            Issue.record("Expected conflict when safety policy is nil")
        }
    }

    @Test("Reopens persisted workspace across APFS st_dev change after reboot while rejecting inode/mtime tampering")
    func reopensAcrossAPFSDeviceShiftAndRejectsTamper() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-doc-device-shift-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tempDir) }

        guard let realCString = realpath(tempDir.path, nil) else {
            Issue.record("Failed to resolve temp dir realpath")
            return
        }
        let docRoot = URL(fileURLWithPath: String(cString: realCString), isDirectory: true)
        free(realCString)
        let workDir = docRoot.appendingPathComponent("work", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let store = try NativeWorkspaceStore(root: docRoot)
        let docID = UUID()
        let op1 = UUID()
        let initialView = try await store.open()
        let v1Bytes = Data("{\"log\":{\"level\":\"info\"}}\n".utf8)
        let draft1 = NativeMetadataDraft(
            documentID: docID,
            displayName: "device-shift-test",
            workDirectory: workDir.path
        )
        let save1 = try await store.save(
            NativeStoreSaveRequest(
                operationID: op1,
                basis: initialView.basis,
                source: NativeByteSource(v1Bytes),
                metadata: draft1
            )
        )
        #expect(save1.currentlyComplete)
        let rev1ID = try #require(save1.receipt.internalCommit.revisionID)

        func rewriteImmutableJSON(at url: URL, mutate: ([String: Any]) -> [String: Any]) throws {
            let raw = try Data(contentsOf: url)
            let obj = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
            let updated = mutate(obj)
            let encoded = try JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys, .withoutEscapingSlashes])
            #expect(chmod(url.path, 0o600) == 0)
            defer { _ = chmod(url.path, 0o400) }
            try encoded.write(to: url, options: .atomic)
        }

        func shiftDevice(inFileGuard dict: Any?, delta: UInt64 = 4) -> [String: Any]? {
            guard var guardDict = dict as? [String: Any],
                  var identity = guardDict["identity"] as? [String: Any],
                  let dev = identity["device"] as? UInt64 else { return nil }
            identity["device"] = dev ^ delta
            guardDict["identity"] = identity
            return guardDict
        }

        let currentReadyURL = docRoot
            .appendingPathComponent("operations/\(op1.uuidString)/current-ready.json")
        let workConfirmedURL = docRoot
            .appendingPathComponent("operations/\(op1.uuidString)/work-confirmed.json")
        let syncProofURL = docRoot
            .appendingPathComponent("sync-proofs/\(rev1ID.uuidString)/\(op1.uuidString).json")

        try rewriteImmutableJSON(at: currentReadyURL) { obj in
            var copy = obj
            if let shifted = shiftDevice(inFileGuard: obj["stagedGuard"]) {
                copy["stagedGuard"] = shifted
            }
            return copy
        }
        try rewriteImmutableJSON(at: workConfirmedURL) { obj in
            var copy = obj
            if let shifted = shiftDevice(inFileGuard: obj["observed"]) {
                copy["observed"] = shifted
            }
            return copy
        }
        try rewriteImmutableJSON(at: syncProofURL) { obj in
            var copy = obj
            if let shifted = shiftDevice(inFileGuard: obj["observed"]) {
                copy["observed"] = shifted
            }
            return copy
        }

        // Verify persisted files still pass canonical storeDecode
        _ = try storeDecode(StoreSwapReady.self, try Data(contentsOf: currentReadyURL))
        _ = try storeDecode(NativeWorkSyncReceipt.self, try Data(contentsOf: workConfirmedURL))
        _ = try storeDecode(StoreSyncProof.self, try Data(contentsOf: syncProofURL))

        // 1. Store reopens cleanly across st_dev shift and keeps workSyncKnown == true
        let reopenedView = try await store.open()
        #expect(reopenedView.committed?.id == rev1ID)
        #expect(reopenedView.workSyncKnown == true)

        // 2. Subsequent save succeeds seamlessly
        let op2 = UUID()
        let v2Bytes = Data("{\"log\":{\"level\":\"warn\"}}\n".utf8)
        let save2 = try await store.save(
            NativeStoreSaveRequest(
                operationID: op2,
                basis: reopenedView.basis,
                source: NativeByteSource(v2Bytes),
                metadata: draft1
            )
        )
        #expect(save2.currentlyComplete)
        let rev2ID = try #require(save2.receipt.internalCommit.revisionID)

        // 3. Modifying work/config.jsonc invalidates workSyncKnown even when proof device matches or differs
        let op2SyncProofURL = docRoot
            .appendingPathComponent("sync-proofs/\(rev2ID.uuidString)/\(op2.uuidString).json")
        try rewriteImmutableJSON(at: op2SyncProofURL) { obj in
            var copy = obj
            if let shifted = shiftDevice(inFileGuard: obj["observed"]) {
                copy["observed"] = shifted
            }
            return copy
        }
        let workConfigURL = workDir.appendingPathComponent("config.jsonc")
        try Data("{\"log\":{\"level\":\"error\"}}\n".utf8).write(to: workConfigURL, options: .atomic)
        let editedWorkView = try await store.open()
        #expect(editedWorkView.workSyncKnown == false)

        // 4. Tampering inode or modifiedNanoseconds in current-ready.json with shifted device MUST still fail closed
        let op2ReadyURL = docRoot.appendingPathComponent("operations/\(op2.uuidString)/current-ready.json")
        let originalReadyData = try Data(contentsOf: op2ReadyURL)
        try rewriteImmutableJSON(at: op2ReadyURL) { obj in
            var copy = obj
            if var guardDict = obj["stagedGuard"] as? [String: Any],
               var identity = guardDict["identity"] as? [String: Any],
               let dev = identity["device"] as? UInt64,
               let ino = identity["inode"] as? UInt64 {
                identity["device"] = dev ^ 4
                identity["inode"] = ino + 1
                guardDict["identity"] = identity
                copy["stagedGuard"] = guardDict
            }
            return copy
        }
        await #expect(throws: NativeStoreFailure.integrityFailure("current identity/marker changed")) {
            _ = try await store.open()
        }

        // Restore original and tamper modifiedNanoseconds instead
        #expect(chmod(op2ReadyURL.path, 0o600) == 0)
        try originalReadyData.write(to: op2ReadyURL, options: .atomic)
        _ = chmod(op2ReadyURL.path, 0o400)

        try rewriteImmutableJSON(at: op2ReadyURL) { obj in
            var copy = obj
            if var guardDict = obj["stagedGuard"] as? [String: Any],
               var identity = guardDict["identity"] as? [String: Any],
               let dev = identity["device"] as? UInt64,
               let mns = identity["modifiedNanoseconds"] as? Int64 {
                identity["device"] = dev ^ 4
                identity["modifiedNanoseconds"] = mns + 1
                guardDict["identity"] = identity
                copy["stagedGuard"] = guardDict
            }
            return copy
        }
        await #expect(throws: NativeStoreFailure.integrityFailure("current identity/marker changed")) {
            _ = try await store.open()
        }
    }
}
