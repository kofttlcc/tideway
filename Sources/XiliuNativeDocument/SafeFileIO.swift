import Foundation
import Darwin

package struct NativeFileIdentity: Codable, Equatable, Sendable {
    package let device: UInt64
    package let inode: UInt64
    package let size: Int64
    package let modifiedSeconds: Int64
    package let modifiedNanoseconds: Int64
    package let changedSeconds: Int64
    package let changedNanoseconds: Int64
    init(_ s: stat) {
        device = UInt64(UInt32(bitPattern: s.st_dev)); inode = UInt64(s.st_ino); size = s.st_size
        modifiedSeconds = Int64(s.st_mtimespec.tv_sec); modifiedNanoseconds = Int64(s.st_mtimespec.tv_nsec)
        changedSeconds = Int64(s.st_ctimespec.tv_sec); changedNanoseconds = Int64(s.st_ctimespec.tv_nsec)
    }
    func sameObject(_ other: Self) -> Bool { device == other.device && inode == other.inode }
    /// Across macOS reboots, APFS can reassign `st_dev` while inode, size, and nanosecond timestamps stay invariant.
    func samePersistedObject(_ other: Self) -> Bool {
        if sameObject(other) { return true }
        return inode == other.inode
            && size == other.size
            && modifiedSeconds == other.modifiedSeconds
            && modifiedNanoseconds == other.modifiedNanoseconds
    }
}
package struct NativeFileGuard: Codable, Equatable, Sendable {
    package let identity: NativeFileIdentity
    package let digest: String
    func matchesPersisted(_ other: Self) -> Bool {
        digest == other.digest
            && identity.samePersistedObject(other.identity)
            && identity.changedSeconds == other.identity.changedSeconds
            && identity.changedNanoseconds == other.identity.changedNanoseconds
    }
}
struct StoreFile: Sendable {
    let data: Data
    let guardValue: NativeFileGuard
}
final class StoreDirectory: @unchecked Sendable {
    let fd: Int32
    let path: String
    let identity: NativeFileIdentity
    init(fd: Int32, path: String) throws {
        var s = stat()
        guard fstat(fd, &s) == 0 else { let error = errno; close(fd); throw NativeStoreFailure.io("fstat directory", error) }
        self.fd = fd; self.path = path; identity = .init(s)
    }
    deinit { close(fd) }
    static func absolute(_ path: String) throws -> StoreDirectory {
        guard path.hasPrefix("/"), !path.contains("\0") else { throw NativeStoreFailure.unsafePath(path) }
        var descriptor = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw NativeStoreFailure.io("open root", errno) }
        for part in path.split(separator: "/") {
            let name = String(part)
            guard name != ".", name != ".." else { close(descriptor); throw NativeStoreFailure.unsafePath(path) }
            let next = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let error = errno; close(descriptor)
            guard next >= 0 else { throw NativeStoreFailure.io("open directory \(name)", error) }
            descriptor = next
        }
        return try .init(fd: descriptor, path: path)
    }
    func checkAttached() throws {
        let observed = try Self.absolute(path)
        guard identity.sameObject(observed.identity) else { throw NativeStoreFailure.changedFile(path) }
    }
    func directory(_ name: String, create: Bool = false) throws -> StoreDirectory {
        try component(name); try checkAttached()
        if create, mkdirat(fd, name, 0o700) != 0, errno != EEXIST { throw NativeStoreFailure.io("mkdir \(name)", errno) }
        let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard child >= 0 else { throw NativeStoreFailure.io("open directory \(name)", errno) }
        return try .init(fd: child, path: path + "/" + name)
    }
    func read(_ name: String, budget: Int? = nil, cancellation: NativeCancellation? = nil) throws -> StoreFile? {
        try component(name); try checkAttached(); try storeCheckpoint(cancellation)
        let d = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard d >= 0 else {
            if errno == ENOENT { return nil }
            throw NativeStoreFailure.io("open \(name)", errno)
        }
        defer { close(d) }
        var before = stat(); guard fstat(d, &before) == 0 else { throw NativeStoreFailure.io("fstat \(name)", errno) }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1, before.st_size >= 0,
              before.st_size <= Int64(Int.max) else { throw NativeStoreFailure.unsafePath(name) }
        if let budget, before.st_size > budget { throw NativeStoreFailure.resourceUnavailable(required: Int(before.st_size), budget: budget) }
        var bytes = Data(); bytes.reserveCapacity(Int(before.st_size))
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            try storeCheckpoint(cancellation)
            let n = Darwin.read(d, &buffer, buffer.count)
            if n < 0 { if errno == EINTR { continue }; throw NativeStoreFailure.io("read \(name)", errno) }
            if n == 0 { break }
            if let budget, n > budget - bytes.count { throw NativeStoreFailure.resourceUnavailable(required: bytes.count + n, budget: budget) }
            bytes.append(buffer, count: n)
        }
        var after = stat(), named = stat()
        guard fstat(d, &after) == 0, fstatat(fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              NativeFileIdentity(before) == NativeFileIdentity(after),
              NativeFileIdentity(after) == NativeFileIdentity(named), bytes.count == before.st_size,
              after.st_nlink == 1, named.st_mode & S_IFMT == S_IFREG else { throw NativeStoreFailure.changedFile(name) }
        return .init(data: bytes, guardValue: .init(identity: .init(after), digest: NativeDigest.hash(bytes).hex))
    }
    @discardableResult
    func writeNew(
        _ name: String,
        data: Data,
        immutable: Bool = true,
        syncFile: Bool = true,
        syncDirectory: Bool = true,
        verifyReadback: Bool = true,
        skipAttachCheck: Bool = false,
        cancellation: NativeCancellation? = nil
    ) throws -> NativeFileGuard {
        try component(name)
        if !skipAttachCheck { try checkAttached() }
        try storeCheckpoint(cancellation)
        let d = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard d >= 0 else { throw NativeStoreFailure.io("create \(name)", errno) }
        defer { close(d) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try storeCheckpoint(cancellation)
                let n = Darwin.write(d, bytes.baseAddress!.advanced(by: offset), min(65536, bytes.count - offset))
                if n < 0 { if errno == EINTR { continue }; throw NativeStoreFailure.io("write \(name)", errno) }
                guard n > 0 else { throw NativeStoreFailure.io("zero write", EIO) }
                offset += n
            }
        }
        if immutable, fchmod(d, 0o400) != 0 { throw NativeStoreFailure.io("chmod \(name)", errno) }
        if syncFile {
            guard fsync(d) == 0 else { throw NativeStoreFailure.io("fsync \(name)", errno) }
        }
        if syncDirectory {
            try sync()
        }
        if verifyReadback {
            guard let captured = try read(name), captured.data == data else { throw NativeStoreFailure.changedFile(name) }
            return captured.guardValue
        }
        var st = stat()
        guard fstat(d, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size == Int64(data.count) else {
            throw NativeStoreFailure.io("fstat \(name)", errno)
        }
        return NativeFileGuard(identity: .init(st), digest: NativeDigest.hash(data).hex)
    }
    func sync() throws { guard fsync(fd) == 0 else { throw NativeStoreFailure.io("fsync directory", errno) } }
    func removeIfPresent(_ name: String) throws {
        try component(name); try checkAttached()
        var st = stat()
        if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw NativeStoreFailure.io("stat \(name)", errno)
        }
        guard st.st_mode & S_IFMT == S_IFREG else { return }
        _ = fchmodat(fd, name, 0o600, AT_SYMLINK_NOFOLLOW)
        if unlinkat(fd, name, 0) != 0, errno != ENOENT {
            throw NativeStoreFailure.io("unlink \(name)", errno)
        }
    }
    func removeSubdirectoryRecursive(_ name: String) throws {
        try component(name); try checkAttached()
        let childFD = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard childFD >= 0 else {
            if errno == ENOENT { return }
            throw NativeStoreFailure.io("open prune dir \(name)", errno)
        }
        let child = try StoreDirectory(fd: childFD, path: path + "/" + name)
        for entry in try child.names() {
            var st = stat()
            if fstatat(child.fd, entry, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno == ENOENT { continue }
                throw NativeStoreFailure.io("stat \(entry)", errno)
            }
            if st.st_mode & S_IFMT == S_IFDIR {
                try child.removeSubdirectoryRecursive(entry)
            } else {
                _ = fchmodat(child.fd, entry, 0o600, AT_SYMLINK_NOFOLLOW)
                if unlinkat(child.fd, entry, 0) != 0, errno != ENOENT {
                    throw NativeStoreFailure.io("unlink \(entry)", errno)
                }
            }
        }
        if unlinkat(fd, name, AT_REMOVEDIR) != 0, errno != ENOENT {
            throw NativeStoreFailure.io("rmdir \(name)", errno)
        }
    }
    func names() throws -> [String] {
        try checkAttached()
        let names = try FileManager.default.contentsOfDirectory(atPath: path)
        try checkAttached(); return names.sorted()
    }
    // Atomic name exchange preserves the displaced version. It is not an atomic digest CAS against arbitrary editors.
    func exchange(_ staged: String, _ destination: String, expected: NativeFileGuard?, afterRename: () throws -> Void = {}) throws -> (matches: Bool, displaced: NativeFileGuard?) {
        try component(staged); try component(destination); try checkAttached()
        let before = try read(destination)
        guard before?.guardValue == expected else { return (false, before?.guardValue) }
        let flags: UInt32 = expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
        guard renameatx_np(fd, staged, fd, destination, flags) == 0 else { throw NativeStoreFailure.io("rename exchange \(destination)", errno) }
        try afterRename()
        try sync()
        if expected == nil { return (true, nil) }
        let displaced = try read(staged)
        // ctime can change on rename; inode, data and size are the relevant post-swap expected facts.
        let matches = displaced.map { $0.guardValue.identity.sameObject(expected!.identity) &&
            $0.guardValue.digest == expected!.digest && $0.guardValue.identity.size == expected!.identity.size } ?? false
        return (matches, displaced?.guardValue)
    }
    func component(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw NativeStoreFailure.unsafePath(name) }
    }
}
final class StoreLock {
    let fd: Int32
    init(root: StoreDirectory, cancellation: NativeCancellation?) throws {
        try root.checkAttached()
        var d = openat(root.fd, "writer.lock", O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if d < 0, errno == EEXIST { d = openat(root.fd, "writer.lock", O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
        guard d >= 0 else { throw NativeStoreFailure.io("open lock", errno) }
        var transferred = false
        defer { if !transferred { close(d) } }
        var s = stat(); guard fstat(d, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else {
            throw NativeStoreFailure.unsafePath("writer.lock")
        }
        let started = ContinuousClock.now
        while flock(d, LOCK_EX | LOCK_NB) != 0 {
            if errno != EWOULDBLOCK { throw NativeStoreFailure.io("flock", errno) }
            try storeCheckpoint(cancellation)
            if started.duration(to: .now) > .seconds(5) { throw NativeStoreFailure.lockTimeout }
            usleep(5000)
        }
        var named = stat()
        guard fstatat(root.fd, "writer.lock", &named, AT_SYMLINK_NOFOLLOW) == 0,
              NativeFileIdentity(s).sameObject(.init(named)), named.st_nlink == 1 else {
            throw NativeStoreFailure.changedFile("writer.lock")
        }
        fd = d; transferred = true
    }
    deinit { flock(fd, LOCK_UN); close(fd) }
}
func storeCheckpoint(_ cancellation: NativeCancellation?) throws {
    if cancellation?.isCancelled == true || Task.isCancelled { throw NativeStoreFailure.cancelled }
}
