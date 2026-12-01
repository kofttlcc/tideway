import Foundation
import Security
import Darwin
import CryptoKit
import XiliuCore
import XiliuNativeDocument

package struct NativeFileStatFingerprint: Sendable, Equatable {
    package let dev: dev_t
    package let ino: ino_t
    package let size: off_t
    package let mtimeSec: Int
    package let mtimeNsec: Int
    package let ctimeSec: Int
    package let ctimeNsec: Int
    package let uid: uid_t
    package let gid: gid_t
    package let mode: mode_t
    package let nlink: nlink_t
    package let aclDigest: String

    package init(_ st: stat, aclDigest: String = "none") {
        self.dev = st.st_dev
        self.ino = st.st_ino
        self.size = st.st_size
        self.mtimeSec = st.st_mtimespec.tv_sec
        self.mtimeNsec = st.st_mtimespec.tv_nsec
        self.ctimeSec = st.st_ctimespec.tv_sec
        self.ctimeNsec = st.st_ctimespec.tv_nsec
        self.uid = st.st_uid
        self.gid = st.st_gid
        self.mode = st.st_mode
        self.nlink = st.st_nlink
        self.aclDigest = aclDigest
    }

    private static func captureACLDigest(fd: Int32, expectedStat: stat) -> String? {
        guard let security = filesec_init() else { return nil }
        defer { filesec_free(security) }
        var snap = stat(), present: Int32 = 0
        guard fstatx_np(fd, &snap, security) == 0,
              snap.st_dev == expectedStat.st_dev,
              snap.st_ino == expectedStat.st_ino,
              snap.st_uid == expectedStat.st_uid,
              snap.st_gid == expectedStat.st_gid,
              snap.st_mode == expectedStat.st_mode,
              snap.st_nlink == expectedStat.st_nlink,
              snap.st_ctimespec.tv_sec == expectedStat.st_ctimespec.tv_sec,
              snap.st_ctimespec.tv_nsec == expectedStat.st_ctimespec.tv_nsec,
              filesec_query_property(security, FILESEC_ACL, &present) == 0 else {
            return nil
        }
        if present == 0 {
            return "none"
        }
        var value: acl_t?
        guard filesec_get_property(security, FILESEC_ACL, &value) == 0,
              let acl = value,
              UInt(bitPattern: acl) > 1 else {
            return nil
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let extSize = acl_size(acl)
        guard extSize > 0, extSize <= 64 * 1024 else { return nil }
        var buf = [UInt8](repeating: 0, count: Int(extSize))
        let copied = acl_copy_ext_native(&buf, acl, ssize_t(extSize))
        guard copied > 0, copied <= ssize_t(extSize) else { return nil }
        return SHA256.hash(data: buf.prefix(Int(copied))).map { String(format: "%02x", $0) }.joined()
    }

    package static func capture(fd: Int32, stat expectedStat: stat) -> Self? {
        guard expectedStat.st_mode & S_IFMT == S_IFREG,
              let aclDigest = captureACLDigest(fd: fd, expectedStat: expectedStat) else {
            return nil
        }
        return Self(expectedStat, aclDigest: aclDigest)
    }

    package static func capture(_ url: URL) -> Self? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var fstatValue = stat(), lstatValue = stat()
        guard fstat(fd, &fstatValue) == 0, lstat(url.path, &lstatValue) == 0,
              fstatValue.st_mode & S_IFMT == S_IFREG,
              lstatValue.st_mode & S_IFMT == S_IFREG,
              fstatValue.st_dev == lstatValue.st_dev,
              fstatValue.st_ino == lstatValue.st_ino,
              let first = Self.capture(fd: fd, stat: fstatValue) else {
            return nil
        }
        let second = Self(lstatValue, aclDigest: first.aclDigest)
        return first == second ? first : nil
    }
}

package struct NativeCodePin: Sendable {
    package let binary: URL, sha256: String, cdhash: String, requirement: String
    package let statFingerprint: NativeFileStatFingerprint?
    private let legacy: Bool
    package init(binary: URL, sha256: String, cdhash: String, requirement: String,
                 statFingerprint: NativeFileStatFingerprint? = nil, legacy: Bool = false) {
        self.binary = binary
        self.sha256 = sha256
        self.cdhash = cdhash
        self.requirement = requirement
        self.statFingerprint = statFingerprint
        self.legacy = legacy
    }
    package static func inspect(_ binary: URL, expectedSHA256: String? = nil) throws -> Self {
        try inspectPolicy(binary, expectedSHA256: expectedSHA256, legacy: false)
    }
    package static func inspectPreviousAdHoc(_ binary: URL, expectedSHA256: String) throws -> Self {
        try inspectPolicy(binary, expectedSHA256: expectedSHA256, legacy: true)
    }
    private static func inspectPolicy(_ binary: URL, expectedSHA256: String?, legacy: Bool) throws -> Self {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess else {
            throw NativeRuntimeFailure("identityMismatch", "元件簽署無效：" + binary.lastPathComponent)
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any], let unique = dictionary[kSecCodeInfoUnique as String] as? Data,
              unique.count == 20 else { throw NativeRuntimeFailure("identityMismatch", "元件 CDHash 無效") }
        let (digest, statFingerprint) = try NativeFiles.digestAndFingerprint(binary)
        if let expectedSHA256, digest != expectedSHA256 { throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符") }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let requirement = try NativeSigningPolicy.codeRequirement(binary, information: dictionary, cdhash: cdhash, legacy: legacy)
        // CSCommon.h kSecCSConsiderExpiration = 1U << 31; Xcode 27 Swift
        // does not import this high-bit C enumerator. Preserve its exact flag.
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | (NativeDevelopmentTeam.expected != nil && !legacy ? (UInt32(1) << 31) : 0)), compiled) == errSecSuccess else {
            throw NativeRuntimeFailure("identityMismatch", "元件不符固定 Team／identifier／CDHash 或憑證已過期")
        }
        guard NativeFileStatFingerprint.capture(binary) == statFingerprint else {
            throw NativeRuntimeFailure("assetChanged", "元件檔案在驗證期間改變")
        }
        return .init(binary: binary, sha256: digest, cdhash: cdhash, requirement: requirement, statFingerprint: statFingerprint, legacy: legacy)
    }
    package func revalidate() throws {
        if !legacy, let statFingerprint, NativeFileStatFingerprint.capture(binary) == statFingerprint {
            return
        }
        let current = try Self.inspect(binary, expectedSHA256: sha256)
        guard current.cdhash == cdhash else { throw NativeRuntimeFailure("identityMismatch", "元件版本在操作期間改變") }
    }
}

package enum NativeFiles {
    package static func directory(_ url: URL) throws -> NativeDirectoryPin {
        let path = url.standardizedFileURL.path
        guard !path.utf8.contains(0), path.utf8.count < Int(PATH_MAX) else { throw NativeRuntimeFailure("workDirectoryUnavailable", "工作目錄路徑不合法或超過平台上限") }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NativeRuntimeFailure("workDirectoryUnavailable", "工作目錄無法開啟") }
        for part in path.split(separator: "/") {
            let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(fd); fd = next
            guard fd >= 0 else { throw NativeRuntimeFailure("workDirectoryUnavailable", "工作目錄有連結或無法開啟") }
        }
        defer { close(fd) }; var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFDIR else { throw NativeRuntimeFailure("workDirectoryUnavailable", "工作目錄型態不符") }
        return .init(path: path, device: UInt64(value.st_dev), inode: UInt64(value.st_ino))
    }
    package static func verify(_ pin: NativeDirectoryPin) throws {
        guard try directory(URL(fileURLWithPath: pin.path)) == pin else { throw NativeRuntimeFailure("assetChanged", "工作目錄身分改變") }
    }
    package static func volumeUUID(for url: URL) -> String? {
        let fresh = URL(fileURLWithPath: url.standardizedFileURL.path)
        guard let raw = (try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }
    /// Cross-reboot persistent directory identity check.
    /// APFS can reassign `st_dev` across macOS reboots while preserving path, inode, and volume UUID.
    /// Single-process TOCTOU checks still use strict `NativeFiles.verify(_:)` (exact `device` + `inode`).
    package static func matchesPersistentDirectory(
        saved: NativeDirectoryPin,
        savedVolumeUUID: String?,
        current: NativeDirectoryPin,
        currentVolumeUUID: String?
    ) -> Bool {
        guard saved.path == current.path, saved.inode == current.inode else { return false }
        if let savedVolumeUUID {
            guard !savedVolumeUUID.isEmpty,
                  let currentVolumeUUID,
                  !currentVolumeUUID.isEmpty,
                  savedVolumeUUID == currentVolumeUUID else {
                return false
            }
        }
        return true
    }
    package static func digest(_ url: URL) throws -> String {
        try digestAndFingerprint(url).sha256
    }
    package static func digestAndFingerprint(_ url: URL) throws -> (sha256: String, stat: NativeFileStatFingerprint) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NativeRuntimeFailure("assetUnavailable", "核對檔案無法開啟") }
        defer { close(fd) }; var before = stat(), after = stat(), named = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw NativeRuntimeFailure("assetUnavailable", "核對檔案必須是一般檔案") }
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 65536), total: Int64 = 0
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw NativeRuntimeFailure("assetUnavailable", "核對檔案讀取失敗") }
            if n == 0 { break }
            total += Int64(n); guard total <= before.st_size else { throw NativeRuntimeFailure("assetChanged", "核對檔案增長") }
            hasher.update(data: Data(buffer.prefix(n)))
        }
        guard let fingerprint = NativeFileStatFingerprint.capture(fd: fd, stat: before),
              total == before.st_size, fstat(fd, &after) == 0, lstat(url.path, &named) == 0,
              named.st_mode & S_IFMT == S_IFREG,
              fingerprint == NativeFileStatFingerprint(after, aclDigest: fingerprint.aclDigest),
              fingerprint == NativeFileStatFingerprint(named, aclDigest: fingerprint.aclDigest) else { throw NativeRuntimeFailure("assetChanged", "核對檔案在讀取期間改變") }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), fingerprint)
    }
    package static func verifyAssets(_ descriptor: NativeSnapshotDescriptor, requireResourceVector: Bool = false, outputObservations: [NativeCoreOutputObservation] = []) throws {
        try verify(descriptor.directory)
        if requireResourceVector, descriptor.resources == nil { throw NativeRuntimeFailure("resourceVectorRequired", "normal owner 要求完整原生 resource vector") }
        if descriptor.resources != nil {
            guard descriptor.assets.isEmpty && (descriptor.coreOutputs ?? []).isEmpty || descriptor.workDirectorySelection != nil else { throw NativeRuntimeFailure("assetAuthorizationRequired", "請明確選取工作目錄與資產") }
            if let base = descriptor.workDirectorySelection {
                guard base.path == descriptor.directory.path, base.identity.device == descriptor.directory.device,
                      base.identity.inode == descriptor.directory.inode else { throw NativeRuntimeFailure("assetChanged", "明確資產基準與工作目錄不同") }
                _ = try NativeWorkDirectorySelection.retainedSelection(base)
                for asset in descriptor.assets {
                    guard let confirmed = asset.confirmation else { throw NativeRuntimeFailure("assetAuthorizationRequired", "缺少明確素材確認") }
                    do { try NativeAssetResolver.verifyConfirmed(confirmed, nativePath: asset.relativePath, workDirectory: base) }
                    catch { throw NativeRuntimeFailure("assetChanged", "已保存快照與外部材料的身分／bytes 不同：" + (asset.pointer ?? "") + "；原快照保留，請至資料頁重新預覽、確認並保存材料，再 check") }
                }
                for output in descriptor.coreOutputs ?? [] {
                    let path = try JSONDecoder().decode(String.self, from: output.originalLexeme)
                    do { try output.verify(nativePath: path, workDirectory: base, observed: outputObservations.first { $0.authorizationDigest == output.fingerprint }) }
                    catch { throw NativeRuntimeFailure("outputChanged", "輸出目的地／目錄已改變，請重新明確確認：" + output.pointer) }
                }
            }
            return
        }
        for asset in descriptor.assets {
            let parts = asset.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard !asset.relativePath.hasPrefix("/"), !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  ["rule-set", "hosts", "nonsecret-fixture"].contains(asset.role) else { throw NativeRuntimeFailure("assetAuthorizationRequired", "資產需要明確的非秘密讀取責任") }
            var url = URL(fileURLWithPath: descriptor.directory.path)
            for (index, part) in parts.enumerated() {
                url.appendPathComponent(String(part)); var value = stat()
                guard lstat(url.path, &value) == 0, value.st_mode & S_IFMT == (index == parts.count - 1 ? S_IFREG : S_IFDIR) else { throw NativeRuntimeFailure("assetUnavailable", "相對資產不存在或包含連結") }
            }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard size.map(UInt64.init) == asset.byteCount, try digest(url) == asset.sha256 else { throw NativeRuntimeFailure("assetChanged", "相對資產與 check 快照不符") }
        }
    }
}
