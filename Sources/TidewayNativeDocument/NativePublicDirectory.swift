import Foundation
import Darwin

package struct NativePublicDirectoryRecord: Codable, Equatable, Sendable {
    package struct Entry: Codable, Equatable, Sendable { package let path: String, identity: NativeFileIdentity, isDirectory: Bool }
    package let identity: NativeFileIdentity
    package let entries: [Entry]
}
// Directory payloads are canonical archives of explicitly attested public content, never arbitrary folder imports.
enum NativePublicDirectory {
    struct File: Codable { let path: String, bytes: Data }
    struct Payload: Codable { let format: Int, directories: [String], files: [File] }
    static func capture(_ path: String) throws -> NativePublicDirectoryRecord {
        let root = try StoreDirectory.absolute(path)
        var entries: [NativePublicDirectoryRecord.Entry] = []
        func walk(_ directory: StoreDirectory, prefix: String, depth: Int) throws {
            guard depth < 64 else { throw NativeStoreFailure.resourceUnavailable(required: depth + 1, budget: 64) }
            for name in try directory.names() {
                guard entries.count < 4096 else { throw NativeStoreFailure.resourceUnavailable(required: entries.count + 1, budget: 4096) }
                try directory.component(name)
                var value = stat()
                guard fstatat(directory.fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 else { throw NativeStoreFailure.io("public directory metadata", errno) }
                let relative = prefix + name, kind = value.st_mode & S_IFMT
                guard kind == S_IFDIR || (kind == S_IFREG && value.st_nlink == 1) else { throw NativeStoreFailure.unsafePath("public directory link/type") }
                entries.append(.init(path: relative, identity: .init(value), isDirectory: kind == S_IFDIR))
                if kind == S_IFDIR { try walk(directory.directory(name), prefix: relative + "/", depth: depth + 1) }
            }
            try directory.checkAttached()
        }
        try walk(root, prefix: "", depth: 0)
        guard try StoreDirectory.absolute(path).identity == root.identity else { throw NativeStoreFailure.changedFile("public directory inventory") }
        return .init(identity: root.identity, entries: entries.sorted { $0.path < $1.path })
    }
    static func read(_ path: String, expected: NativePublicDirectoryRecord, maximumBytes: Int, hooks: NativeAssetReadHooks = .init()) throws -> Data {
        guard try capture(path) == expected else { throw NativeStoreFailure.changedFile("public directory before payload") }
        var files: [File] = [], total = 0
        for entry in expected.entries where !entry.isDirectory {
            try hooks.beforeReadOpen()
            let material = try NativeAssetResolver.readExpected(path + "/" + entry.path, expected: entry.identity,
                maximumBytes: maximumBytes - total, cancellation: nil, hooks: hooks)
            total += material.data.count; files.append(.init(path: entry.path, bytes: material.data))
        }
        guard try capture(path) == expected else { throw NativeStoreFailure.changedFile("public directory after payload") }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Payload(format: 1, directories: expected.entries.filter(\.isDirectory).map(\.path), files: files))
    }
    static func materialize(_ bytes: Data, into root: StoreDirectory) throws -> NativePublicDirectoryRecord {
        let payload = try JSONDecoder().decode(Payload.self, from: bytes)
        guard payload.format == 1, payload.files.count + payload.directories.count <= 4096,
              Set(payload.files.map(\.path) + payload.directories).count == payload.files.count + payload.directories.count else { throw NativeStoreFailure.invalidMetadata }
        func parent(_ path: String, directory: Bool) throws -> (StoreDirectory, String?) {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else { throw NativeStoreFailure.unsafePath("public directory archive path") }
            var current = root
            for part in directory ? parts : Array(parts.dropLast()) { current = try current.directory(part, create: true) }
            return (current, directory ? nil : parts.last)
        }
        for name in payload.directories.sorted() { _ = try parent(name, directory: true) }
        for file in payload.files {
            let (directory, name) = try parent(file.path, directory: false)
            if let old = try directory.read(name!) { guard old.data == file.bytes else { throw NativeStoreFailure.integrityFailure("public directory path collision") } }
            else { try directory.writeNew(name!, data: file.bytes) }
        }
        return try capture(root.path)
    }
}
