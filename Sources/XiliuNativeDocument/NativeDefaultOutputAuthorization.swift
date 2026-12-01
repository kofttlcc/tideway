import Foundation
import Darwin

// Private B5 ephemeral confirmation. Never persisted as a coreOutputs entry,
// and never manufactures an explicit path token in the original configuration.
package struct NativeDefaultOutputProposal: Sendable {
    package let documentID: UUID
    package let baseIdentity, side, sourceDigest, effectiveDigest, definitionsDigest: String
    package let compositionDigest, coreManifestDigest, policyDigest, profileDigest: String
    package let pathState: String, ownerLexeme: Data, pathLexeme: Data?
    package let workDirectory: NativeWorkDirectoryRecord
    package var resolvedPath: String { workDirectory.path == "/" ? "/cache.db" : workDirectory.path + "/cache.db" }
    package init(documentID: UUID, baseIdentity: String, side: String, sourceDigest: String, effectiveDigest: String,
                 definitionsDigest: String, compositionDigest: String, coreManifestDigest: String, policyDigest: String,
                 profileDigest: String, pathState: String, ownerLexeme: Data, pathLexeme: Data?, workDirectory: NativeWorkDirectoryRecord) {
        self.documentID = documentID; self.baseIdentity = baseIdentity; self.side = side
        self.sourceDigest = sourceDigest; self.effectiveDigest = effectiveDigest; self.definitionsDigest = definitionsDigest
        self.compositionDigest = compositionDigest; self.coreManifestDigest = coreManifestDigest; self.policyDigest = policyDigest
        self.profileDigest = profileDigest; self.pathState = pathState; self.ownerLexeme = ownerLexeme; self.pathLexeme = pathLexeme
        self.workDirectory = workDirectory
    }
}
package struct NativeDefaultOutputAuthorization: Codable, Equatable, Sendable {
    package let version: Int, documentID: UUID
    package let baseIdentity, side, sourceDigest, effectiveDigest, definitionsDigest: String
    package let compositionDigest, coreManifestDigest, policyDigest, profileDigest: String
    package let pointer, nativePath, pathState: String
    package let ownerLexeme: Data, pathLexeme: Data?
    package let workDirectory, parent: NativeWorkDirectoryRecord
    package let resolvedPath: String, existingFile: NativeFileIdentity?
    package let responsibility: String
    package static let responsibilityText = "explicit core write/create of this exact default cache leaf; parent must already exist; no agent payload read"
    // Called only after the caller explicitly confirms the proposal's exact leaf.
    // A selected directory alone is not an invocation of this factory.
    package static func confirm(proposal p: NativeDefaultOutputProposal, selectedURL: URL) throws -> Self {
        guard selectedURL.isFileURL, try assetNormalizedPath(selectedURL.path) == p.resolvedPath else { throw NativeImportFailure.invalidAuthorization }
        _ = try NativeWorkDirectorySelection.retainedSelection(p.workDirectory)
        try assetValidateTraversal(p.resolvedPath, includeFinalDirectory: false)
        let parent = try NativeWorkDirectorySelection(explicitURL: URL(fileURLWithPath: p.resolvedPath).deletingLastPathComponent())
        var value = stat(); let status = lstat(p.resolvedPath, &value)
        guard status == 0 || errno == ENOENT else { throw NativeStoreFailure.io("default output target metadata", errno) }
        if status == 0 {
            guard value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1, value.st_uid == geteuid() else { throw NativeStoreFailure.unsafePath("default output link/type/owner") }
        }
        let result = Self(version: 1, documentID: p.documentID, baseIdentity: p.baseIdentity, side: p.side,
            sourceDigest: p.sourceDigest, effectiveDigest: p.effectiveDigest, definitionsDigest: p.definitionsDigest,
            compositionDigest: p.compositionDigest, coreManifestDigest: p.coreManifestDigest, policyDigest: p.policyDigest,
            profileDigest: p.profileDigest, pointer: "/experimental/cache_file", nativePath: "cache.db", pathState: p.pathState,
            ownerLexeme: p.ownerLexeme, pathLexeme: p.pathLexeme, workDirectory: p.workDirectory, parent: parent.record,
            resolvedPath: p.resolvedPath, existingFile: status == 0 ? .init(value) : nil, responsibility: responsibilityText)
        try result.validateShape(); return result
    }
    package func validateShape() throws {
        func digest(_ s: String) -> Bool { s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        guard version == 1, digest(baseIdentity), ["source", "effective"].contains(side),
              [sourceDigest, effectiveDigest, definitionsDigest, compositionDigest, coreManifestDigest, policyDigest, profileDigest].allSatisfy(digest),
              pointer == "/experimental/cache_file", nativePath == "cache.db", ["absent", "null", "empty"].contains(pathState),
              !ownerLexeme.isEmpty, ownerLexeme.count <= 128 * 1024,
              (pathState == "absent") == (pathLexeme == nil), (pathLexeme?.count ?? 0) <= 4096,
              responsibility == Self.responsibilityText, workDirectory.selection == "callerExplicit", parent.selection == "callerExplicit",
              try assetNormalizedPath(workDirectory.path) == workDirectory.path,
              resolvedPath == (workDirectory.path == "/" ? "/cache.db" : workDirectory.path + "/cache.db"),
              parent.path == workDirectory.path, parent.identity.sameObject(workDirectory.identity) else { throw NativeImportFailure.invalidAuthorization }
        if pathState == "null" { guard pathLexeme == Data("null".utf8) else { throw NativeImportFailure.invalidAuthorization } }
        if pathState == "empty" {
            guard let pathLexeme, try JSONDecoder().decode(String.self, from: pathLexeme).isEmpty else { throw NativeImportFailure.invalidAuthorization }
        }
    }
    package var fingerprint: String {
        get throws { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return NativeDigest.hash(try encoder.encode(self)).hex }
    }
    package func matches(_ p: NativeDefaultOutputProposal) -> Bool {
        documentID == p.documentID && baseIdentity == p.baseIdentity && side == p.side && sourceDigest == p.sourceDigest && effectiveDigest == p.effectiveDigest
        && definitionsDigest == p.definitionsDigest && compositionDigest == p.compositionDigest && coreManifestDigest == p.coreManifestDigest
        && policyDigest == p.policyDigest && profileDigest == p.profileDigest && pathState == p.pathState && ownerLexeme == p.ownerLexeme
        && pathLexeme == p.pathLexeme && workDirectory == p.workDirectory && resolvedPath == p.resolvedPath
    }
    // Sharing one real owner is allowed only for the same original confirmed
    // leaf/metadata and pins. Side-specific provenance is still checked twice.
    package func sharesLeaf(with other: Self) -> Bool {
        documentID == other.documentID && baseIdentity == other.baseIdentity && sourceDigest == other.sourceDigest
        && effectiveDigest == other.effectiveDigest && definitionsDigest == other.definitionsDigest && compositionDigest == other.compositionDigest
        && coreManifestDigest == other.coreManifestDigest && policyDigest == other.policyDigest && profileDigest == other.profileDigest
        && workDirectory == other.workDirectory && parent == other.parent && resolvedPath == other.resolvedPath && existingFile == other.existingFile
    }
}
