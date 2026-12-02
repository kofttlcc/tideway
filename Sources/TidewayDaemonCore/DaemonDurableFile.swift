import Foundation
import Darwin

public struct WorkerIdentity: Codable, Equatable, Sendable {
    public let pid: Int32
    public let startedAt: UInt64
    public let executableDigest: String
    public let bootID: String
    public func matches(_ other: Self) -> Bool { self == other }
    public init(pid: Int32, startedAt: UInt64, executableDigest: String, bootID: String) {
        self.pid = pid; self.startedAt = startedAt; self.executableDigest = executableDigest; self.bootID = bootID
    }
}

/// Durable file operations used only in an App-owned directory. Helper deployment must make its parent root-owned.
public enum DurableFile {
    public static func write(_ data: Data, to destination: URL) throws {
        let dir = destination.deletingLastPathComponent()
        let name = destination.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.utf8.contains(0), !name.contains("/") else {
            throw TidewayError.invalid("journal filename")
        }
        // Every subsequent operation is relative to this one verified inode, even if its path is renamed.
        let parent = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw TidewayError.unavailable("journal parent open") }
        defer { close(parent) }
        var st = stat()
        guard fstat(parent, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == geteuid(), (st.st_mode & 0o022) == 0 else {
            throw TidewayError.invalid("journal parent must be owned, private and not a symlink")
        }
        if fstatat(parent, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid(), st.st_nlink == 1 else {
                throw TidewayError.invalid("unsafe existing journal")
            }
        } else if errno != ENOENT { throw TidewayError.unavailable("journal stat") }
        let temporary = ".write-" + UUID().uuidString
        let fd = openat(parent, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw TidewayError.unavailable("journal create") }
        defer { close(fd); unlinkat(parent, temporary, 0) }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TidewayError.unavailable("journal write") }
                offset += n
            }
        }
        guard fsync(fd) == 0 else { throw TidewayError.unavailable("journal fsync") }
        guard renameat(parent, temporary, parent, name) == 0 else { throw TidewayError.unavailable("journal rename") }
        guard fsync(parent) == 0 else { throw TidewayError.unavailable("journal parent fsync") }
    }
}
