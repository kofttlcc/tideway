import Foundation
import Darwin

struct NativeLogbookFileIdentity: Equatable {
    let device: Int32, inode: UInt64, size: Int64, modifiedSeconds: Int64, modifiedNanos: Int64, changedSeconds: Int64, changedNanos: Int64
    init(_ value: stat) {
        device = value.st_dev; inode = value.st_ino; size = value.st_size
        modifiedSeconds = Int64(value.st_mtimespec.tv_sec); modifiedNanos = Int64(value.st_mtimespec.tv_nsec)
        changedSeconds = Int64(value.st_ctimespec.tv_sec); changedNanos = Int64(value.st_ctimespec.tv_nsec)
    }
    func sameObject(_ other: Self) -> Bool { device == other.device && inode == other.inode }
}

final class NativeLogbookDirectory {
    let fd: Int32
    let path: String
    let identity: NativeLogbookFileIdentity
    init(fd: Int32, path: String) throws {
        var value = stat()
        guard fstat(fd, &value) == 0 else { let code = errno; Darwin.close(fd); throw NativeLogbookFailure(.io, "stat directory", code) }
        self.fd = fd; self.path = path; identity = .init(value)
    }
    deinit { Darwin.close(fd) }
    static func component(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0"), name.utf8.count <= 255
        else { throw NativeLogbookFailure(.unsafePath, "path component") }
    }
    static func openAbsolute(_ path: String) throws -> NativeLogbookDirectory {
        guard path.hasPrefix("/"), !path.contains("\0") else { throw NativeLogbookFailure(.unsafePath, "absolute path") }
        var descriptor = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw NativeLogbookFailure(.io, "open filesystem root", errno) }
        for part in path.split(separator: "/") {
            let name = String(part)
            do { try component(name) } catch { Darwin.close(descriptor); throw error }
            let next = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno; Darwin.close(descriptor)
            guard next >= 0 else { throw NativeLogbookFailure(.unsafePath, "open directory component", code) }
            descriptor = next
        }
        return try .init(fd: descriptor, path: path)
    }
    func checkAttached(owned: Bool = true) throws {
        let other = try Self.openAbsolute(path)
        guard identity.sameObject(other.identity) else { throw NativeLogbookFailure(.changedFile, "directory attachment") }
        if owned { try checkOwned() }
    }
    func checkOwned() throws {
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw NativeLogbookFailure(.io, "stat owned directory", errno) }
        guard value.st_uid == getuid(), value.st_mode & 0o7777 == 0o700, value.st_mode & S_IFMT == S_IFDIR
        else { throw NativeLogbookFailure(.unsafePermissions, "owned directory") }
    }
    func createDirectory(_ name: String) throws -> NativeLogbookDirectory {
        try Self.component(name); try checkAttached(owned: false)
        guard mkdirat(fd, name, 0o700) == 0 else { throw NativeLogbookFailure(.externalConflict, "exclusive directory creation", errno) }
        try checkAttached(owned: false)
        let descriptor = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw NativeLogbookFailure(.io, "open new directory", errno) }
        let child = try NativeLogbookDirectory(fd: descriptor, path: (path == "/" ? "" : path) + "/" + name)
        try child.checkOwned(); try sync(); return child
    }
    func names(maximum: Int) throws -> [String] {
        try checkAttached()
        // A separate descriptor avoids sharing/reusing the directory enumeration offset.
        let duplicate = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard duplicate >= 0 else { throw NativeLogbookFailure(.io, "enumeration descriptor", errno) }
        guard let stream = fdopendir(duplicate) else { let code = errno; Darwin.close(duplicate); throw NativeLogbookFailure(.io, "enumerate directory", code) }
        defer { closedir(stream) }
        var result: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            guard result.count < maximum else { throw NativeLogbookFailure(.resourceLimit, "directory entry count") }
            try Self.component(name); result.append(name); errno = 0
        }
        guard errno == 0 else { throw NativeLogbookFailure(.io, "directory enumeration", errno) }
        try checkAttached(); return result.sorted()
    }
    static func checkFile(_ value: stat) throws {
        guard value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1, value.st_uid == getuid(),
              value.st_mode & 0o7777 == 0o600, value.st_size >= 0
        else { throw NativeLogbookFailure(.unsafePermissions, "regular owned single-link file") }
    }
    func fileStat(_ name: String) throws -> stat {
        try Self.component(name); try checkAttached()
        var value = stat()
        guard fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 else { throw NativeLogbookFailure(.io, "stat named file", errno) }
        try Self.checkFile(value); return value
    }
    func read(_ name: String, maximumBytes: Int) throws -> Data {
        try Self.component(name); try checkAttached()
        let descriptor = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw NativeLogbookFailure(.unsafePath, "open regular file", errno) }
        defer { Darwin.close(descriptor) }
        var before = stat()
        guard fstat(descriptor, &before) == 0 else { throw NativeLogbookFailure(.io, "stat read file", errno) }
        try Self.checkFile(before)
        guard before.st_size <= maximumBytes else { throw NativeLogbookFailure(.resourceLimit, "read file byte limit") }
        var result = Data(); result.reserveCapacity(Int(before.st_size))
        var buffer = [UInt8](repeating: 0, count: min(65_536, maximumBytes + 1))
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; throw NativeLogbookFailure(.io, "read file", errno) }
            if count == 0 { break }
            guard count <= maximumBytes - result.count else { throw NativeLogbookFailure(.resourceLimit, "read growth limit") }
            result.append(buffer, count: count)
        }
        var after = stat(), named = stat()
        guard fstat(descriptor, &after) == 0, fstatat(fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              NativeLogbookFileIdentity(before) == NativeLogbookFileIdentity(after),
              NativeLogbookFileIdentity(after) == NativeLogbookFileIdentity(named), result.count == Int(before.st_size)
        else { throw NativeLogbookFailure(.changedFile, "read identity changed") }
        try Self.checkFile(after); try checkAttached(); return result
    }
    func createFile(_ name: String) throws -> Int32 {
        try Self.component(name); try checkAttached()
        let descriptor = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw NativeLogbookFailure(.externalConflict, "exclusive file creation", errno) }
        do { try checkDescriptor(descriptor, name: name, expectedSize: 0) }
        catch { Darwin.close(descriptor); throw error }
        return descriptor
    }
    func checkDescriptor(_ descriptor: Int32, name: String, expectedSize: Int) throws {
        try checkAttached()
        var current = stat(), named = stat()
        guard fstat(descriptor, &current) == 0, fstatat(fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0
        else { throw NativeLogbookFailure(.io, "stat append identity", errno) }
        try Self.checkFile(current); try Self.checkFile(named)
        guard NativeLogbookFileIdentity(current) == NativeLogbookFileIdentity(named), current.st_size == expectedSize
        else { throw NativeLogbookFailure(.changedFile, "append identity changed") }
    }
    static func writeAll(_ descriptor: Int32, _ data: Data, byteBudget: Int? = nil) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                if let byteBudget, offset >= byteBudget { throw NativeLogbookFailure(.io, "fixture write budget", ENOSPC) }
                let permitted = byteBudget.map { min(bytes.count - offset, $0 - offset) } ?? bytes.count - offset
                let count = Darwin.write(descriptor, bytes.baseAddress!.advanced(by: offset), permitted)
                if count < 0 { if errno == EINTR { continue }; throw NativeLogbookFailure(.io, "write file", errno) }
                guard count > 0 else { throw NativeLogbookFailure(.io, "zero write", EIO) }
                offset += count
            }
        }
    }
    func writeNew(_ name: String, data: Data, byteBudget: Int? = nil) throws {
        let descriptor = try createFile(name); defer { Darwin.close(descriptor) }
        try Self.writeAll(descriptor, data, byteBudget: byteBudget)
        guard fsync(descriptor) == 0 else { throw NativeLogbookFailure(.io, "sync new file", errno) }
        try checkDescriptor(descriptor, name: name, expectedSize: data.count); try sync()
    }
    func unlinkFile(_ name: String) throws {
        try Self.component(name); try checkAttached()
        _ = try fileStat(name)
        guard unlinkat(fd, name, 0) == 0 else { throw NativeLogbookFailure(.io, "unlink file", errno) }
        try sync()
    }
    func renameFile(from oldName: String, to newName: String) throws {
        try Self.component(oldName); try Self.component(newName); try checkAttached()
        _ = try fileStat(oldName)
        guard renameat(fd, oldName, fd, newName) == 0 else { throw NativeLogbookFailure(.io, "rename file", errno) }
        try sync()
    }
    func sync() throws { guard fsync(fd) == 0 else { throw NativeLogbookFailure(.io, "sync directory", errno) } }
}
