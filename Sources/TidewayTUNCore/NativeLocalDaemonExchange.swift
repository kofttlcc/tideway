import Foundation
import Darwin
import CryptoKit

// Internal descriptor primitive, not a trust/installation entrypoint. The sole
// production caller obtains all descriptors through protectedFD at the fixed
// /Library paths, after the UID-0, ACL, payload, transaction and restore gates.
package enum NativeLocalDaemonExchange {
    package struct Failure: Error, CustomStringConvertible {
        package let description: String
    }
    package struct Anchor: Equatable, Sendable {
        let device: Int32, inode: UInt64, owner: UInt32, mode: UInt16, sha256: String
    }
    package enum Action: Equatable { case exchange, alreadyPublished, cancelledBeforePublication }
    package static func anchor(_ fd: Int32) throws -> Anchor {
        var before = stat(), after = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1,
              before.st_mode & 0o6022 == 0, before.st_size >= 0, before.st_size <= 4 * 1024 * 1024 else { throw Failure(description: "unsafe daemon descriptor") }
        var bytes = Data(), offset: off_t = 0
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while offset < before.st_size {
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, min($0.count, Int(before.st_size - offset)), offset) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Failure(description: "daemon descriptor read incomplete") }
            bytes.append(contentsOf: buffer.prefix(count)); offset += off_t(count)
        }
        guard fstat(fd, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_uid == after.st_uid, before.st_mode == after.st_mode, after.st_nlink == 1, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw Failure(description: "daemon descriptor changed during read")
        }
        return Anchor(device: after.st_dev, inode: after.st_ino, owner: after.st_uid, mode: after.st_mode & 0o777,
                      sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    package static func action(active: Anchor, retained: Anchor?, previous: Anchor, current: Anchor?, forward: Bool) throws -> Action {
        if forward {
            guard let current else { throw Failure(description: "current daemon anchor missing") }
            if active == current, retained == previous { return .alreadyPublished }
            guard active == previous, retained == current else { throw Failure(description: "unknown forward daemon roles") }
        } else {
            if active == previous, retained == nil { return .cancelledBeforePublication }
            if active == previous, retained == current { return .alreadyPublished }
            guard let current, active == current, retained == previous else { throw Failure(description: "unknown rollback daemon roles") }
        }
        return .exchange
    }
    package static func exchange(directory: Int32, stagedName: String, stagedFD: Int32, activeName: String, activeFD: Int32, expectedStaged: Anchor, expectedActive: Anchor) throws {
        // No absolute paths, .., slash, caller uid, or installation-root option.
        guard activeName == "local.tideway.native.tunhelper.plist",
              stagedName.range(of: "^\\.tideway-daemon-exchange-[0-9A-Fa-f-]{36}$", options: .regularExpression) != nil else { throw Failure(description: "fixed daemon names required") }
        var dir = stat()
        guard fstat(directory, &dir) == 0, dir.st_mode & S_IFMT == S_IFDIR, dir.st_mode & 0o6022 == 0,
              dir.st_uid == expectedStaged.owner, dir.st_uid == expectedActive.owner,
              try anchor(stagedFD) == expectedStaged, try anchor(activeFD) == expectedActive else { throw Failure(description: "daemon descriptors do not match pinned anchors") }
        try named(directory, name: stagedName, matches: expectedStaged)
        try named(directory, name: activeName, matches: expectedActive)
        guard renameatx_np(directory, stagedName, directory, activeName, UInt32(RENAME_SWAP)) == 0 else { throw Failure(description: "atomic daemon exchange failed; originals retained") }
        guard fsync(directory) == 0 else { throw Failure(description: "daemon exchange durability unknown; read back retained originals") }
        try named(directory, name: stagedName, matches: expectedActive)
        try named(directory, name: activeName, matches: expectedStaged)
        guard try anchor(stagedFD) == expectedStaged, try anchor(activeFD) == expectedActive else { throw Failure(description: "captured daemon bytes changed; do not activate") }
    }
    private static func named(_ directory: Int32, name: String, matches anchor: Anchor) throws {
        var value = stat()
        guard fstatat(directory, name, &value, AT_SYMLINK_NOFOLLOW) == 0,
              value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1, value.st_dev == anchor.device, value.st_ino == anchor.inode,
              value.st_uid == anchor.owner, value.st_mode & 0o777 == anchor.mode else { throw Failure(description: "daemon namespace does not retain pinned inode") }
    }
}

package enum NativeLocalUpdateTransitionPolicy {
    package static let phases = ["prepared", "previousStopped", "published", "activating", "activationUnknown", "committed", "rollbackPrepared", "currentStopped", "rollbackPublished", "rollbackActivating", "rollbackUnknown", "rolledBack"]
    package static func admit(operation: String, phase: String) throws {
        guard phases.contains(phase), operation == "rollback" || (operation == "update" && ["prepared", "previousStopped", "published", "activating", "activationUnknown", "committed"].contains(phase)) else {
            throw NativeLocalDaemonExchange.Failure(description: "fixed update/rollback phase rejected")
        }
    }
    package static func restored(journalPhase: String?, workerStopped: Bool) -> Bool {
        workerStopped && (journalPhase == nil || ["restored", "restoredPreservingExternal"].contains(journalPhase!))
    }
}
