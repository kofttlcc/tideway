import Foundation
import Darwin

package struct NativeCoreOutputAuthorization: Codable, Equatable, Sendable {
    package let documentID: UUID
    package let pointer: String, originalLexeme: Data, kind: String, resolvedPath: String
    package let workDirectory: NativeWorkDirectoryRecord, parent: NativeWorkDirectoryRecord
    package let existingFile: NativeFileIdentity?
    package let allowsCrossBasis: Bool
    package let responsibility: String
    package static func confirm(documentID: UUID, pointer: String, lexeme: Data, kind: String, workDirectory: NativeWorkDirectoryRecord,
        selectedURL: URL, allowsCrossBasis: Bool) throws -> Self {
        guard ["logOutput", "cacheOutput"].contains(kind), NativeProductAssetSecurity.protectedRole(pointer) == nil else { throw NativeImportFailure.invalidAuthorization }
        let value = try JSONDecoder().decode(String.self, from: lexeme)
        let raw = value.hasPrefix("/") ? value : workDirectory.path + "/" + value
        try assetValidateTraversal(raw, includeFinalDirectory: false)
        let path = try assetNormalizedPath(raw)
        guard selectedURL.isFileURL, try assetNormalizedPath(selectedURL.path) == path,
              allowsCrossBasis || value.hasPrefix("/") || path.hasPrefix(workDirectory.path + "/") else { throw NativeImportFailure.invalidAuthorization }
        _ = try NativeWorkDirectorySelection.retainedSelection(workDirectory)
        let url = URL(fileURLWithPath: path), parent = try NativeWorkDirectorySelection(explicitURL: url.deletingLastPathComponent())
        var target = stat()
        let status = lstat(path, &target)
        guard status == 0 || errno == ENOENT else { throw NativeStoreFailure.io("output target metadata", errno) }
        if status == 0 { guard target.st_mode & S_IFMT == S_IFREG, target.st_nlink == 1, target.st_uid == geteuid() else { throw NativeStoreFailure.unsafePath("output target link/type/owner") } }
        return .init(documentID: documentID, pointer: pointer, originalLexeme: lexeme, kind: kind, resolvedPath: path, workDirectory: workDirectory,
            parent: parent.record, existingFile: status == 0 ? .init(target) : nil, allowsCrossBasis: allowsCrossBasis,
            responsibility: "explicit core write/create of this exact leaf; parent must already exist; no agent payload read")
    }
    package var fingerprint: String {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return NativeDigest.hash(try! encoder.encode(self)).hex
    }
    package func verify(nativePath: String, workDirectory current: NativeWorkDirectoryRecord, observed: NativeCoreOutputObservation? = nil) throws {
        guard !responsibility.isEmpty, current.path == workDirectory.path,
              current.identity.device == workDirectory.identity.device, current.identity.inode == workDirectory.identity.inode else { throw NativeImportFailure.staleVector }
        _ = try NativeWorkDirectorySelection.retainedSelection(current)
        _ = try NativeWorkDirectorySelection.retainedSelection(parent)
        let raw = nativePath.hasPrefix("/") ? nativePath : current.path + "/" + nativePath
        try assetValidateTraversal(raw, includeFinalDirectory: false)
        guard try assetNormalizedPath(raw) == resolvedPath else { throw NativeImportFailure.invalidAuthorization }
        var target = stat()
        let expected: NativeFileIdentity?
        if let observed {
            guard observed.authorizationDigest == fingerprint, observed.resolvedPath == resolvedPath else { throw NativeImportFailure.invalidAuthorization }
            expected = observed.fileIdentity
        } else { expected = existingFile }
        if lstat(resolvedPath, &target) != 0 {
            guard errno == ENOENT, expected == nil else { throw NativeStoreFailure.changedFile("authorized output") }; return
        }
        guard target.st_mode & S_IFMT == S_IFREG, target.st_nlink == 1, target.st_uid == geteuid(),
              let expected, expected.device == UInt64(UInt32(bitPattern: target.st_dev)), expected.inode == UInt64(target.st_ino) else { throw NativeStoreFailure.changedFile("authorized output link/type/identity") }
    }
    package func observeAfterCore(operationID: UUID, processID: Int32, processInstanceID: UUID, executableDigest: String) throws -> NativeCoreOutputObservation {
        _ = try NativeWorkDirectorySelection.retainedSelection(parent)
        var value = stat(); let status = lstat(resolvedPath, &value)
        guard status == 0 || errno == ENOENT else { throw NativeStoreFailure.io("core output observation", errno) }
        if status == 0 { guard value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1, value.st_uid == geteuid() else { throw NativeStoreFailure.unsafePath("core output observation link/type") } }
        if let existingFile { guard status == 0, existingFile.device == UInt64(UInt32(bitPattern:value.st_dev)), existingFile.inode == UInt64(value.st_ino) else { throw NativeStoreFailure.changedFile("existing output replaced during core operation") } }
        return .init(authorizationDigest: fingerprint, resolvedPath: resolvedPath, fileIdentity: status == 0 ? .init(value) : nil,
            operationID: operationID, processID: processID, processInstanceID: processInstanceID, executableDigest: executableDigest,
            basis: "metadata observed immediately after this attributed owned core operation; does not identify a concurrent external writer")
    }
}
package struct NativeCoreOutputObservation: Codable, Equatable, Sendable {
    package let authorizationDigest: String, resolvedPath: String
    package let fileIdentity: NativeFileIdentity?
    package let operationID: UUID, processID: Int32, processInstanceID: UUID, executableDigest: String, basis: String
}
