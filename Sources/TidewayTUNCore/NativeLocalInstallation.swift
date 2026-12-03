import Foundation
import Darwin
import Security
import CryptoKit
import TidewayDaemonCore

// Installer-owned policy. No request, environment variable, or command argument
// can select the installation root, trust file, executable, or signing policy.
package enum NativeLocalInstallation {
    package static let release = "current"
    package static let previousRelease = "previous"
    package static let root = URL(fileURLWithPath: "/Library/Application Support/TidewayLocal")
    package static var version: URL { root.appendingPathComponent("versions/" + release) }
    package static var contents: URL { version.appendingPathComponent("Tideway.app/Contents") }
    package static var manifest: URL { version.appendingPathComponent("Installation.json") }
    package static var state: URL { root.appendingPathComponent("State") }
    package static var previousVersion: URL { root.appendingPathComponent("versions/" + previousRelease) }
    package static var previousContents: URL { previousVersion.appendingPathComponent("Tideway.app/Contents") }
    package static var updates: URL { root.appendingPathComponent("Updates") }
    package static let transactionName = "local-service-update.json"
    package static let helperReadyName = "local-helper-ready.json"
    package static let daemon = URL(fileURLWithPath: "/Library/LaunchDaemons/local.tideway.native.tunhelper.plist")

    package static var isLocalContents: (URL) -> Bool {
        { url in
            guard let info = try? Data(contentsOf: url.appendingPathComponent("Info.plist")),
                  let dictionary = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any] else { return false }
            return dictionary["TidewayTUNInstallationMode"] as? String == "local"
        }
    }

    package struct FileRecord: Codable, Sendable {
        let bytes: Int, sha256: String, mode: UInt16
    }

    package struct Component: Codable, Sendable {
        package let path: String, identifier: String, sha256: String, cdhash: String
    }

    package struct Manifest: Codable, Sendable {
        package let format: Int, release: String, service: String
        package let files: [String: FileRecord], directories: [String: UInt16], components: [String: Component]
        package let daemonSHA256: String
        package let signing: NativeSigningPolicy.Installation?
    }

    package struct UpdateRecord: Codable, Sendable {
        let format: Int, from: String, to: String
        let previousManifest: String, currentManifest: String
        let previousDaemon: String, currentDaemon: String
        let previousDaemonDevice: Int32, previousDaemonInode: UInt64
        let stateDevice: Int32, stateInode: UInt64, stateOwner: UInt32, stateGroup: UInt32, stateMode: UInt16
        let previousEnabled: Bool, exchangeName: String
        var currentDaemonDevice: Int32?, currentDaemonInode: UInt64?
        var phase: String, rollbackEnabled: Bool?
    }

    package struct HelperReady: Codable, Sendable {
        let format: Int, manifestDigest: String, daemonDigest: String
        let instance: UUID, execution: WorkerIdentity
    }

    private struct SealedSigningPolicyHeader: Decodable {
        let format: Int
        let mode: String
        let team: String?
    }

    private final class IdentityStore: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: Identity]

        init(_ entries: [String: Identity]) {
            self.entries = entries
        }

        func snapshot() -> [String: Identity] {
            lock.withLock { entries }
        }

        func applyUpdates(_ updates: [String: Identity]) {
            guard !updates.isEmpty else { return }
            lock.withLock {
                for (path, identity) in updates {
                    entries[path] = identity
                }
            }
        }
    }

    package struct Trust: Sendable {
        let manifestDigest: String
        let definition: Manifest
        let signing: NativeSigningPolicy.Installation?
        let versionRoot: URL
        let manifestURL: URL
        let installedDaemon: Bool
        private let identityStore: IdentityStore

        var identities: [String: Identity] {
            identityStore.snapshot()
        }

        init(
            manifestDigest: String,
            definition: Manifest,
            signing: NativeSigningPolicy.Installation?,
            versionRoot: URL,
            manifestURL: URL,
            installedDaemon: Bool,
            identities: [String: Identity]
        ) {
            self.manifestDigest = manifestDigest
            self.definition = definition
            self.signing = signing
            self.versionRoot = versionRoot
            self.manifestURL = manifestURL
            self.installedDaemon = installedDaemon
            self.identityStore = IdentityStore(identities)
        }

        package func requirement(_ member: String) throws -> String {
            guard let component = definition.components[member] else {
                throw NativeRuntimeFailure("localComponentMissing", "安裝清單缺少固定元件：" + member)
            }
            return try NativeSigningPolicy.requirement(identifier: component.identifier, cdhash: component.cdhash, policy: signing)
        }

        private func relativePath(for absolutePath: String) -> String? {
            let rootPath = versionRoot.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : (rootPath + "/")
            guard absolutePath.hasPrefix(prefix) else { return nil }
            let rel = String(absolutePath.dropFirst(prefix.count))
            return rel.isEmpty ? nil : rel
        }

        private func component(forRelativePath rel: String) -> Component? {
            definition.components.values.first { $0.path == rel }
        }

        private func verifyDirectoryTimestampDrift(
            path: String,
            url: URL,
            current: Identity,
            expected: Identity
        ) throws {
            guard current.matchesImmutableDirectoryMetadata(as: expected),
                  let rel = relativePath(for: path),
                  let expectedMode = definition.directories[rel],
                  current.mode & 0o777 == expectedMode else {
                throw NativeRuntimeFailure(
                    "localInstallationChanged",
                    "本機安裝檔身分或內容 metadata 已改變（\(path): \(current.diffSummary(against: expected))）；保留接管責任，禁止替代核心"
                )
            }
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            } catch {
                throw NativeRuntimeFailure("localInventoryUnknown", "安裝內容未能列出：" + rel)
            }
            let prefix = rel + "/"
            var expectedChildren = Set<String>()
            for key in definition.files.keys where key.hasPrefix(prefix) {
                let rest = key.dropFirst(prefix.count)
                if !rest.isEmpty && !rest.contains("/") {
                    expectedChildren.insert(String(rest))
                }
            }
            for key in definition.directories.keys where key.hasPrefix(prefix) {
                let rest = key.dropFirst(prefix.count)
                if !rest.isEmpty && !rest.contains("/") {
                    expectedChildren.insert(String(rest))
                }
            }
            var actualChildren = Set<String>()
            for child in children {
                let name = child.lastPathComponent
                let childRel = prefix + name
                guard expectedChildren.contains(name) else {
                    throw NativeRuntimeFailure("localUnlistedFile", "已安裝 App 出現未核定項目：" + childRel)
                }
                actualChildren.insert(name)
            }
            guard actualChildren == expectedChildren else {
                let missing = expectedChildren.subtracting(actualChildren).sorted().joined(separator: ",")
                throw NativeRuntimeFailure("localInstallationChanged", "已安裝目錄缺少固定項目（\(rel): missing=\(missing)）；保留接管責任，禁止替代核心")
            }
        }

        private func verifyCtimeOnlyFileDrift(
            fd: Int32,
            path: String,
            url: URL,
            current: Identity,
            expected: Identity
        ) throws -> Identity {
            guard current.matchesImmutableContent(as: expected) else {
                throw NativeRuntimeFailure(
                    "localInstallationChanged",
                    "本機安裝檔身分或內容 metadata 已改變（\(path): \(current.diffSummary(against: expected))）；保留接管責任，禁止替代核心"
                )
            }
            let expectedBytes: Int
            let expectedMode: UInt16
            let expectedSHA256: String
            let matchedComponent: Component?

            if let rel = relativePath(for: path), let record = definition.files[rel] {
                expectedBytes = record.bytes
                expectedMode = record.mode
                expectedSHA256 = record.sha256
                matchedComponent = component(forRelativePath: rel)
            } else if path == manifestURL.path {
                expectedBytes = Int(expected.bytes)
                expectedMode = expected.mode & 0o777
                expectedSHA256 = manifestDigest
                matchedComponent = nil
            } else if installedDaemon, path == NativeLocalInstallation.daemon.path {
                expectedBytes = Int(expected.bytes)
                expectedMode = expected.mode & 0o777
                expectedSHA256 = definition.daemonSHA256
                matchedComponent = nil
            } else {
                throw NativeRuntimeFailure(
                    "localInstallationChanged",
                    "本機安裝檔身分或內容 metadata 已改變（\(path): \(current.diffSummary(against: expected))）；保留接管責任，禁止替代核心"
                )
            }

            let (digest, reverifiedIdentity) = try NativeLocalInstallation.digestAndIdentityFromProtectedFD(
                fd,
                url: url,
                expectedBytes: expectedBytes,
                expectedMode: expectedMode
            )
            guard digest == expectedSHA256,
                  reverifiedIdentity.matchesImmutableContent(as: expected) else {
                throw NativeRuntimeFailure("localFileChanged", "已安裝檔案、權限或 SHA-256 不符：" + url.lastPathComponent)
            }
            try NativeLocalInstallation.validate(fd, directory: false)
            let postValidate = try Identity(fd, directory: false)
            guard postValidate.matchesImmutableContent(as: expected) else {
                throw NativeRuntimeFailure("localFileChanged", "已安裝檔案在驗證期間改變：" + url.lastPathComponent)
            }
            if let matchedComponent {
                _ = try NativeLocalInstallation.inspectComponentPolicy(
                    url,
                    identifier: matchedComponent.identifier,
                    sha256: matchedComponent.sha256,
                    cdhash: matchedComponent.cdhash,
                    signing: signing,
                    preverifiedSHA256: digest
                )
            }
            return postValidate
        }

        package func revalidate() throws {
            var dirFDs: [String: Int32] = [:]
            defer {
                for fd in dirFDs.values {
                    close(fd)
                }
            }

            let rootFD = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard rootFD >= 0 else {
                throw NativeRuntimeFailure("localPathUnavailable", "無法核對安裝祖先")
            }
            dirFDs["/"] = rootFD
            try NativeLocalInstallation.validate(rootFD, directory: true)

            func ensureValidatedDirectory(_ directoryPath: String) throws -> Int32 {
                if let existing = dirFDs[directoryPath] {
                    return existing
                }
                let url = URL(fileURLWithPath: directoryPath)
                guard url.isFileURL,
                      url.path == url.standardizedFileURL.path,
                      !url.path.utf8.contains(0),
                      url.path.utf8.count < Int(PATH_MAX) else {
                    throw NativeRuntimeFailure("localPathInvalid", "本機安裝路徑不合法")
                }
                let parts = directoryPath.split(separator: "/")
                var currentPath = ""
                var parentFD = rootFD
                for part in parts {
                    let component = String(part)
                    currentPath += "/" + component
                    if let cached = dirFDs[currentPath] {
                        parentFD = cached
                        continue
                    }
                    let nextFD = openat(parentFD, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard nextFD >= 0 else {
                        throw NativeRuntimeFailure("localNotInstalled", "本機服務尚未安裝，或安裝路徑含連結／無法讀取")
                    }
                    dirFDs[currentPath] = nextFD
                    try NativeLocalInstallation.validate(nextFD, directory: true)
                    parentFD = nextFD
                }
                return parentFD
            }

            let snapshot = identityStore.snapshot()
            let sortedEntries = snapshot.sorted { lhs, rhs in
                if lhs.value.directory != rhs.value.directory {
                    return lhs.value.directory && !rhs.value.directory
                }
                return lhs.key.count < rhs.key.count
            }

            var refreshedIdentities: [String: Identity] = [:]
            for (path, identity) in sortedEntries {
                let url = URL(fileURLWithPath: path)
                guard url.isFileURL,
                      url.path == url.standardizedFileURL.path,
                      !url.path.utf8.contains(0),
                      url.path.utf8.count < Int(PATH_MAX) else {
                    throw NativeRuntimeFailure("localPathInvalid", "本機安裝路徑不合法")
                }
                if identity.directory {
                    let fd = try ensureValidatedDirectory(path)
                    let current = try Identity(fd, directory: true)
                    if current != identity {
                        try verifyDirectoryTimestampDrift(path: path, url: url, current: current, expected: identity)
                        refreshedIdentities[path] = current
                    }
                } else {
                    let parentPath = url.deletingLastPathComponent().path
                    let leafName = url.lastPathComponent
                    let parentFD = try ensureValidatedDirectory(parentPath)
                    let fd = openat(parentFD, leafName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                    guard fd >= 0 else {
                        throw NativeRuntimeFailure("localNotInstalled", "本機服務尚未安裝，或安裝路徑含連結／無法讀取")
                    }
                    defer { close(fd) }
                    try NativeLocalInstallation.validate(fd, directory: false)
                    let current = try Identity(fd, directory: false)
                    if current != identity {
                        let reverified = try verifyCtimeOnlyFileDrift(
                            fd: fd,
                            path: path,
                            url: url,
                            current: current,
                            expected: identity
                        )
                        refreshedIdentities[path] = reverified
                    }
                }
            }
            identityStore.applyUpdates(refreshedIdentities)
        }
    }

    package struct Identity: Equatable, Sendable {
        let directory: Bool, device: Int32, inode: UInt64, owner: UInt32, group: UInt32, mode: UInt16, links: UInt64, bytes: Int64
        let mtime: Int, mtimeNS: Int, ctime: Int, ctimeNS: Int

        package init(
            directory: Bool,
            device: Int32,
            inode: UInt64,
            owner: UInt32,
            group: UInt32,
            mode: UInt16,
            links: UInt64,
            bytes: Int64,
            mtime: Int,
            mtimeNS: Int,
            ctime: Int,
            ctimeNS: Int
        ) {
            self.directory = directory
            self.device = device
            self.inode = inode
            self.owner = owner
            self.group = group
            self.mode = mode
            self.links = links
            self.bytes = bytes
            self.mtime = mtime
            self.mtimeNS = mtimeNS
            self.ctime = ctime
            self.ctimeNS = ctimeNS
        }

        package init(_ fd: Int32, directory: Bool) throws {
            var value = stat()
            guard fstat(fd, &value) == 0 else {
                throw NativeRuntimeFailure("localIdentityUnknown", "安裝檔身分未確認")
            }
            self.directory = directory
            device = value.st_dev
            inode = value.st_ino
            owner = value.st_uid
            group = value.st_gid
            mode = value.st_mode
            links = UInt64(value.st_nlink)
            bytes = value.st_size
            mtime = value.st_mtimespec.tv_sec
            mtimeNS = value.st_mtimespec.tv_nsec
            ctime = value.st_ctimespec.tv_sec
            ctimeNS = value.st_ctimespec.tv_nsec
        }

        /// Returns true iff every structural and content stat field matches (everything except
        /// APFS `ctime`, which macOS updates on benign extended-attribute changes such as
        /// `com.apple.provenance`, `com.apple.lastuseddate#PS`, or LaunchServices/syspolicyd scans).
        package func matchesImmutableContent(as other: Identity) -> Bool {
            directory == other.directory
                && device == other.device
                && inode == other.inode
                && owner == other.owner
                && group == other.group
                && mode == other.mode
                && links == other.links
                && bytes == other.bytes
                && mtime == other.mtime
                && mtimeNS == other.mtimeNS
        }

        /// Returns true iff a directory's structural stat fields match (`device`, `inode`, `owner`,
        /// `group`, `mode`, `links`, `bytes`), isolating pure timestamp updates such as macOS
        /// `installd` `PKTouchBundleStep` (`utimes` on `.app` bundles after `postinstall`).
        /// Always gated by `validate(fd)`/`validateACL` and full bidirectional child-inventory checks.
        package func matchesImmutableDirectoryMetadata(as other: Identity) -> Bool {
            directory
                && other.directory
                && device == other.device
                && inode == other.inode
                && owner == other.owner
                && group == other.group
                && mode == other.mode
                && links == other.links
                && bytes == other.bytes
        }

        package func diffSummary(against expected: Identity) -> String {
            var diffs: [String] = []
            if directory != expected.directory { diffs.append("dir:\(expected.directory)->\(directory)") }
            if device != expected.device { diffs.append("dev:\(expected.device)->\(device)") }
            if inode != expected.inode { diffs.append("ino:\(expected.inode)->\(inode)") }
            if owner != expected.owner { diffs.append("uid:\(expected.owner)->\(owner)") }
            if group != expected.group { diffs.append("gid:\(expected.group)->\(group)") }
            if mode != expected.mode { diffs.append("mode:\(String(expected.mode, radix: 8))->\(String(mode, radix: 8))") }
            if links != expected.links { diffs.append("nlink:\(expected.links)->\(links)") }
            if bytes != expected.bytes { diffs.append("bytes:\(expected.bytes)->\(bytes)") }
            if mtime != expected.mtime || mtimeNS != expected.mtimeNS {
                diffs.append("mtime:\(expected.mtime).\(expected.mtimeNS)->\(mtime).\(mtimeNS)")
            }
            if ctime != expected.ctime || ctimeNS != expected.ctimeNS {
                diffs.append("ctime:\(expected.ctime).\(expected.ctimeNS)->\(ctime).\(ctimeNS)")
            }
            return diffs.isEmpty ? "none" : diffs.joined(separator: ",")
        }
    }

    package static func requirement(identifier: String, cdhash: String) throws -> String {
        guard identifier.range(of: "^[A-Za-z0-9.-]{1,200}$", options: .regularExpression) != nil,
              cdhash.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
            throw NativeRuntimeFailure("localIdentityInvalid", "固定元件識別不合法")
        }
        let text = "identifier \"" + identifier + "\" and cdhash H\"" + cdhash + "\""
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &compiled) == errSecSuccess, compiled != nil else {
            throw NativeRuntimeFailure("localIdentityInvalid", "系統拒絕固定元件需求")
        }
        return text
    }

    // Shared pure policy permits targeted synthetic positive/negative tests;
    // production descriptors always come from openat/fstat and require UID 0.
    package static func protectedShape(uid: UInt32, mode: UInt16, links: UInt64, directory: Bool, hasACL: Bool) -> Bool {
        uid == 0 && mode & 0o022 == 0 && mode & 0o6000 == 0 && !hasACL && (directory || links == 1)
    }

    package static func protectedFD(_ url: URL, directory: Bool) throws -> Int32 {
        guard url.isFileURL,
              url.path == url.standardizedFileURL.path,
              !url.path.utf8.contains(0),
              url.path.utf8.count < Int(PATH_MAX) else {
            throw NativeRuntimeFailure("localPathInvalid", "本機安裝路徑不合法")
        }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw NativeRuntimeFailure("localPathUnavailable", "無法核對安裝祖先")
        }
        do {
            try validate(fd, directory: true)
            let parts = url.path.split(separator: "/")
            for (index, part) in parts.enumerated() {
                let isDirectory = index < parts.count - 1 || directory
                let next = openat(fd, String(part), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (isDirectory ? O_DIRECTORY : O_NONBLOCK))
                guard next >= 0 else {
                    throw NativeRuntimeFailure("localNotInstalled", "本機服務尚未安裝，或安裝路徑含連結／無法讀取")
                }
                close(fd)
                fd = next
                try validate(fd, directory: isDirectory)
            }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    fileprivate static func validate(_ fd: Int32, directory: Bool) throws {
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
            throw NativeRuntimeFailure("localPathUnsafe", "安裝項目型態不符")
        }
        guard protectedShape(uid: value.st_uid, mode: value.st_mode, links: UInt64(value.st_nlink), directory: directory, hasACL: false) else {
            throw NativeRuntimeFailure("localPathUnsafe", "安裝祖先或檔案不是 root 保護、含可寫權限／連結；拒絕特權信任")
        }
        try validateACL(fd, info: value)
    }

    package static func validateACL(_ fd: Int32, info: stat) throws {
        guard let security = filesec_init() else {
            throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 配置失敗")
        }
        defer { filesec_free(security) }
        var snapshot = stat()
        var present: Int32 = 0
        guard fstatx_np(fd, &snapshot, security) == 0,
              snapshot.st_dev == info.st_dev,
              snapshot.st_ino == info.st_ino,
              snapshot.st_uid == info.st_uid,
              snapshot.st_gid == info.st_gid,
              snapshot.st_mode == info.st_mode,
              snapshot.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              snapshot.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec,
              filesec_query_property(security, FILESEC_ACL, &present) == 0 else {
            throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 未能核對或檔案已改變")
        }
        if present == 0 { return } // Darwin ENOENT means absent ACL, not a read failure.
        var value: acl_t?
        guard filesec_get_property(security, FILESEC_ACL, &value) == 0,
              let acl = value,
              UInt(bitPattern: acl) > 1,
              acl_valid(acl) == 0 else {
            throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 讀取不完整")
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let forbidden = [ACL_WRITE_DATA, ACL_APPEND_DATA, ACL_DELETE, ACL_DELETE_CHILD, ACL_WRITE_ATTRIBUTES, ACL_WRITE_EXTATTRIBUTES, ACL_WRITE_SECURITY, ACL_CHANGE_OWNER].reduce(UInt64(0)) { $0 | UInt64($1.rawValue) }
        for index in 0...128 {
            var entry: acl_entry_t?
            errno = 0
            let result = acl_get_entry(acl, Int32(index), &entry)
            if result != 0 {
                guard errno == EINVAL else {
                    throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 枚舉失敗")
                }
                return
            }
            guard index < 128, let entry else {
                throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 超過限制")
            }
            var tag = ACL_UNDEFINED_TAG
            var mask: acl_permset_mask_t = 0
            guard acl_get_tag_type(entry, &tag) == 0,
                  acl_get_permset_mask_np(entry, &mask) == 0,
                  tag == ACL_EXTENDED_ALLOW || tag == ACL_EXTENDED_DENY else {
                throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL entry 不合法")
            }
            guard tag != ACL_EXTENDED_ALLOW || mask & forbidden == 0 else {
                throw NativeRuntimeFailure("localACLWritable", "安裝祖先或檔案的 ACL 允許修改；拒絕特權信任")
            }
        }
        throw NativeRuntimeFailure("localACLUnknown", "安裝 ACL 超過限制")
    }

    package static func protectedBytes(_ url: URL, limit: Int = 4 * 1024 * 1024) throws -> Data {
        let fd = try protectedFD(url, directory: false)
        defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_size >= 0, value.st_size <= limit else {
            throw NativeRuntimeFailure("localFileShape", "安裝清單或狀態檔大小不合法")
        }
        let data = FileHandle(fileDescriptor: fd, closeOnDealloc: false).readDataToEndOfFile()
        guard data.count == value.st_size else {
            throw NativeRuntimeFailure("localFileChanged", "安裝檔讀取不完整")
        }
        return data
    }

    package static func inspectComponent(_ url: URL, identifier: String, sha256: String, cdhash: String) throws -> NativeCodePin {
        try inspectComponentPolicy(url, identifier: identifier, sha256: sha256, cdhash: cdhash, signing: nil)
    }

    private final class ConcurrentVerifyAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var firstError: Error?
        private var identities: [String: Identity] = [:]

        func hasError() -> Bool {
            lock.withLock { firstError != nil }
        }

        func recordError(_ error: Error) {
            lock.withLock {
                if firstError == nil { firstError = error }
            }
        }

        func recordIdentity(_ path: String, _ identity: Identity) {
            lock.withLock {
                identities[path] = identity
            }
        }

        func finish() throws -> [String: Identity] {
            try lock.withLock {
                if let firstError { throw firstError }
                return identities
            }
        }
    }

    private static func digestAndIdentityFromProtectedFD(
        _ fd: Int32,
        url: URL,
        expectedBytes: Int,
        expectedMode: UInt16
    ) throws -> (sha256: String, identity: Identity) {
        var before = stat()
        guard fstat(fd, &before) == 0,
              before.st_size == expectedBytes,
              before.st_mode & 0o777 == expectedMode else {
            throw NativeRuntimeFailure("localFileChanged", "已安裝檔案大小或權限不符：" + url.lastPathComponent)
        }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var total: Int64 = 0
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else {
                throw NativeRuntimeFailure("assetUnavailable", "核對安裝檔案讀取失敗：" + url.lastPathComponent)
            }
            if n == 0 { break }
            total += Int64(n)
            guard total <= before.st_size else {
                throw NativeRuntimeFailure("localFileChanged", "已安裝檔案在讀取期間增長：" + url.lastPathComponent)
            }
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: n))
            }
        }
        var after = stat(), named = stat()
        guard total == before.st_size,
              fstat(fd, &after) == 0,
              lstat(url.path, &named) == 0,
              named.st_mode & S_IFMT == S_IFREG,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec,
              named.st_dev == before.st_dev, named.st_ino == before.st_ino else {
            throw NativeRuntimeFailure("localFileChanged", "已安裝檔案在驗證期間改變：" + url.lastPathComponent)
        }
        let identity = try Identity(fd, directory: false)
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, identity)
    }

    private static func inspectComponentPolicy(
        _ url: URL,
        identifier: String,
        sha256: String,
        cdhash: String,
        signing: NativeSigningPolicy.Installation?,
        preverifiedSHA256: String? = nil
    ) throws -> NativeCodePin {
        var code: SecStaticCode?
        var information: CFDictionary?
        var compiled: SecRequirement?
        let policy = signing ?? (NativeDevelopmentTeam.expected.map { NativeSigningPolicy.Installation(mode: "development", team: $0) })
        let requirement = try NativeSigningPolicy.requirement(identifier: identifier, cdhash: cdhash, policy: policy)
        let checkFlags = SecCSFlags(rawValue: kSecCSStrictValidate | (NativeDevelopmentTeam.expected != nil ? (UInt32(1) << 31) : 0))
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code,
              SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess,
              let compiled,
              SecStaticCodeCheckValidity(code, checkFlags, compiled) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let unique = dictionary[kSecCodeInfoUnique as String] as? Data,
              unique.count == 20,
              unique.map({ String(format: "%02x", $0) }).joined() == cdhash,
              let flags = dictionary[kSecCodeInfoFlags as String] as? NSNumber,
              flags.uint32Value & 0x10000 != 0,
              dictionary[kSecCodeInfoIdentifier as String] as? String == identifier else {
            throw NativeRuntimeFailure("localCodePolicy", "本機元件必須具備 hardened runtime、固定 identifier／CDHash，且無 debug／DYLD／library-validation 豁免權限")
        }
        try NativeSigningPolicy.minimalEntitlements(
            dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:],
            identifier: identifier,
            team: policy?.team,
            worker: false
        )
        let statFingerprint: NativeFileStatFingerprint?
        if let preverifiedSHA256 {
            guard preverifiedSHA256 == sha256 else {
                throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符")
            }
            guard let fp = NativeFileStatFingerprint.capture(url) else {
                throw NativeRuntimeFailure("assetChanged", "元件檔案狀態指紋無法確認")
            }
            statFingerprint = fp
        } else {
            let (digest, fp) = try NativeFiles.digestAndFingerprint(url)
            guard digest == sha256 else {
                throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符")
            }
            guard NativeFileStatFingerprint.capture(url) == fp else {
                throw NativeRuntimeFailure("assetChanged", "元件檔案在驗證期間改變")
            }
            statFingerprint = fp
        }
        return .init(binary: url, sha256: sha256, cdhash: cdhash, requirement: requirement, statFingerprint: statFingerprint)
    }

    package static func verify(contents candidate: URL) throws -> Trust {
        try verifyPayload(contents: candidate, installedDaemon: true)
    }

    package static func verifyInstallerPayload(contents candidate: URL) throws -> Trust {
        try verifyPayload(contents: candidate, installedDaemon: false)
    }

    package static func verifyPreviousPayload(installedDaemon: Bool) throws -> Trust {
        try verifyPayload(contents: previousContents, installedDaemon: installedDaemon, previous: true)
    }

    private static func verifyPayload(contents candidate: URL, installedDaemon: Bool, previous: Bool = false) throws -> Trust {
        let expectedRelease = previous ? previousRelease : Self.release
        let targetVersion = previous ? previousVersion : Self.version
        let targetContents = previous ? previousContents : Self.contents
        let targetManifest = targetVersion.appendingPathComponent("Installation.json")
        guard candidate.path == targetContents.path else {
            throw NativeRuntimeFailure("localNotInstalled", "此 App 為準備候選；TUN 只允許管理員安裝的固定 root 保護版本")
        }
        let bytes = try protectedBytes(targetManifest)
        let definition = try JSONDecoder().decode(Manifest.self, from: bytes)
        let effectiveSigning: NativeSigningPolicy.Installation?
        if let explicit = definition.signing {
            effectiveSigning = explicit
        } else {
            let policyURL = targetContents.appendingPathComponent("Resources/NativeSigningPolicy.json")
            if FileManager.default.fileExists(atPath: policyURL.path) {
                let policyBytes = try protectedBytes(policyURL, limit: 262_144)
                let header = try JSONDecoder().decode(SealedSigningPolicyHeader.self, from: policyBytes)
                guard header.format == 1 else {
                    throw NativeRuntimeFailure("signingPinsInvalid", "開發簽署清單格式不符")
                }
                effectiveSigning = .init(mode: header.mode, team: header.team)
            } else {
                effectiveSigning = nil
            }
        }
        try NativeSigningPolicy.validate(effectiveSigning, previous: previous)
        guard definition.format == 1,
              definition.release == expectedRelease || !definition.release.isEmpty,
              definition.service == NativeTUNPackage.service,
              definition.files.count > 10,
              definition.files.count < 2000 else {
            throw NativeRuntimeFailure("localManifestInvalid", "本機安裝清單不符固定版本")
        }
        let runtimeFD = try protectedFD(targetContents.appendingPathComponent("Resources/NativeRuntime.json"), directory: false)
        close(runtimeFD)

        let expected = [
            "app": ("Tideway.app/Contents/MacOS/TidewayApp", NativeTUNPackage.appID),
            "coreworker": ("Tideway.app/Contents/Helpers/NativeCoreWorker", "local.tideway.native.coreworker"),
            "agent": ("Tideway.app/Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", try NativeRuntimeManifest.load(contents: targetContents).serviceName),
            "helper": ("Tideway.app/Contents/Library/LaunchServices/NativeTUNHelper", NativeTUNPackage.service),
        ]
        guard Set(definition.components.keys) == Set(expected.keys) else {
            throw NativeRuntimeFailure("localManifestInvalid", "安裝清單含未核定或缺少必要元件角色")
        }

        func relative(_ path: String) -> Bool {
            !path.hasPrefix("/") && !path.isEmpty && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }
        var identities = [String: Identity]()
        identities.reserveCapacity(definition.files.count + definition.directories.count + 2)

        for (path, mode) in definition.directories {
            guard relative(path) else {
                throw NativeRuntimeFailure("localManifestInvalid", "安裝清單目錄越界")
            }
            let dirURL = targetVersion.appendingPathComponent(path)
            let fd = try protectedFD(dirURL, directory: true)
            defer { close(fd) }
            var value = stat()
            guard fstat(fd, &value) == 0, value.st_mode & 0o777 == mode else {
                throw NativeRuntimeFailure("localModeChanged", "安裝目錄權限不符")
            }
            identities[dirURL.path] = try Identity(fd, directory: true)
        }

        let fileEntries = Array(definition.files)
        for (path, record) in fileEntries {
            guard relative(path), record.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                throw NativeRuntimeFailure("localManifestInvalid", "安裝清單檔案越界")
            }
        }
        let fileAccumulator = ConcurrentVerifyAccumulator()
        DispatchQueue.concurrentPerform(iterations: fileEntries.count) { index in
            if fileAccumulator.hasError() { return }
            let (path, record) = fileEntries[index]
            let url = targetVersion.appendingPathComponent(path)
            do {
                let fd = try protectedFD(url, directory: false)
                defer { close(fd) }
                let (digest, identity) = try digestAndIdentityFromProtectedFD(
                    fd,
                    url: url,
                    expectedBytes: record.bytes,
                    expectedMode: record.mode
                )
                guard digest == record.sha256 else {
                    throw NativeRuntimeFailure("localFileChanged", "已安裝檔案、權限或 SHA-256 不符：" + path)
                }
                fileAccumulator.recordIdentity(url.path, identity)
            } catch {
                fileAccumulator.recordError(error)
            }
        }
        for (k, v) in try fileAccumulator.finish() {
            identities[k] = v
        }

        let componentSpecs: [(name: String, item: Component)] = try expected.map { (name, layout) in
            guard let item = definition.components[name],
                  item.path == layout.0,
                  item.identifier == layout.1,
                  definition.files[item.path]?.sha256 == item.sha256 else {
                throw NativeRuntimeFailure("localCompositionMismatch", "本機信任清單的固定元件組合不符")
            }
            return (name, item)
        }
        let componentAccumulator = ConcurrentVerifyAccumulator()
        DispatchQueue.concurrentPerform(iterations: componentSpecs.count) { index in
            if componentAccumulator.hasError() { return }
            let spec = componentSpecs[index]
            do {
                _ = try inspectComponentPolicy(
                    targetVersion.appendingPathComponent(spec.item.path),
                    identifier: spec.item.identifier,
                    sha256: spec.item.sha256,
                    cdhash: spec.item.cdhash,
                    signing: effectiveSigning,
                    preverifiedSHA256: spec.item.sha256
                )
            } catch {
                componentAccumulator.recordError(error)
            }
        }
        _ = try componentAccumulator.finish()

        if effectiveSigning?.mode == "development" {
            _ = try NativeCompatibleRegistry.load(contents: targetContents, skipCoreBinaryInspect: true)
        }
        let tun = try NativeTUNPackage.load(targetContents)
        guard let coreWorkerComponent = definition.components["coreworker"],
              let agentComponent = definition.components["agent"],
              let helperComponent = definition.components["helper"],
              tun.coreSHA256 == coreWorkerComponent.sha256,
              tun.coreCDHash == coreWorkerComponent.cdhash,
              tun.agentSHA256 == agentComponent.sha256,
              tun.agentCDHash == agentComponent.cdhash,
              tun.helperSHA256 == helperComponent.sha256,
              tun.helperCDHash == helperComponent.cdhash,
              definition.files["Service/" + NativeTUNPackage.plist]?.sha256 == definition.daemonSHA256 else {
            throw NativeRuntimeFailure("localCompositionMismatch", "本機服務／固定核心與安裝清單不符")
        }
        if installedDaemon {
            guard try NativeWire.digest(protectedBytes(daemon)) == definition.daemonSHA256 else {
                throw NativeRuntimeFailure("localDaemonChanged", "已安裝服務 plist 不符固定清單")
            }
        }
        // Reject injected or unlisted app resources, including validly signed additions.
        let enumerator = FileManager.default.enumerator(at: targetVersion.appendingPathComponent("Tideway.app"), includingPropertiesForKeys: nil)
        guard let enumerator else {
            throw NativeRuntimeFailure("localInventoryUnknown", "安裝內容未能列出")
        }
        for case let url as URL in enumerator {
            let name = String(url.path.dropFirst(targetVersion.path.count + 1))
            guard definition.files[name] != nil || definition.directories[name] != nil else {
                throw NativeRuntimeFailure("localUnlistedFile", "已安裝 App 出現未核定項目")
            }
        }
        let extraPaths: [(URL, Bool)] = [(targetManifest, false)] + (installedDaemon ? [(daemon, false)] : [])
        for (path, directory) in extraPaths {
            let fd = try protectedFD(path, directory: directory)
            defer { close(fd) }
            identities[path.path] = try Identity(fd, directory: directory)
        }
        return .init(
            manifestDigest: NativeWire.digest(bytes),
            definition: definition,
            signing: effectiveSigning,
            versionRoot: targetVersion,
            manifestURL: targetManifest,
            installedDaemon: installedDaemon,
            identities: identities
        )
    }

    package static func serviceEnabled() throws -> Bool {
        let bytes = try protectedBytes(state.appendingPathComponent("service-state"), limit: 64)
        guard bytes == Data("enabled\n".utf8) || bytes == Data("disabled\n".utf8) else {
            throw NativeRuntimeFailure("localServiceStateUnknown", "本機服務狀態未知；不啟動或替代核心")
        }
        return bytes == Data("enabled\n".utf8)
    }

    package static func validateUpdateRecord(_ record: UpdateRecord, current: Trust, previous: Trust? = nil) throws {
        let phases = NativeLocalUpdateTransitionPolicy.phases
        guard record.format == 1,
              record.from == previousRelease,
              record.to == release,
              record.currentManifest == current.manifestDigest,
              record.currentDaemon == current.definition.daemonSHA256,
              record.previousManifest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              record.previousDaemon.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              phases.contains(record.phase),
              record.exchangeName.range(of: "^\\.tideway-daemon-exchange-[0-9A-Fa-f-]{36}$", options: .regularExpression) != nil,
              ((!record.phase.hasPrefix("rollback") && !["currentStopped", "rolledBack"].contains(record.phase)) || record.rollbackEnabled != nil),
              record.previousDaemonInode > 0,
              record.stateInode > 0,
              record.stateOwner == 0,
              record.stateMode & 0o777 == 0o700,
              ["prepared", "previousStopped", "rollbackPrepared", "currentStopped", "rollbackPublished", "rollbackActivating", "rollbackUnknown", "rolledBack"].contains(record.phase) || (record.currentDaemonDevice != nil && (record.currentDaemonInode ?? 0) > 0),
              previous == nil || (previous!.manifestDigest == record.previousManifest && previous!.definition.daemonSHA256 == record.previousDaemon) else {
            throw NativeRuntimeFailure("localUpdateRecordInvalid", "更新交易不符目前安裝版本清單；保留服務、資料及回復材料")
        }
    }

    package static func requireCommittedUpdate(_ trust: Trust) throws {
        var updatesStat = stat(), previousStat = stat()
        errno = 0
        let hasUpdates = lstat(updates.path, &updatesStat) == 0
        let updatesMissing = !hasUpdates && errno == ENOENT
        errno = 0
        let hasPrevious = lstat(previousVersion.path, &previousStat) == 0
        let previousMissing = !hasPrevious && errno == ENOENT
        if updatesMissing && previousMissing {
            return
        }
        let bytes = try protectedBytes(updates.appendingPathComponent(transactionName), limit: 16 * 1024)
        let record = try JSONDecoder().decode(UpdateRecord.self, from: bytes)
        try validateUpdateRecord(record, current: trust)
        guard record.phase == "committed" else {
            throw NativeRuntimeFailure("localUpdatePending", "更新或回復尚未提交；禁止新的 TUN 接管，既有恢復責任保留")
        }
        try validateUpdateState(record)
        let fd = try protectedFD(daemon, directory: false)
        defer { close(fd) }
        let identity = try Identity(fd, directory: false)
        guard identity.device == record.currentDaemonDevice, identity.inode == record.currentDaemonInode else {
            throw NativeRuntimeFailure("localDaemonChanged", "新 daemon inode 不符已提交交易；禁止新的接管")
        }
    }

    package static func validateUpdateState(_ record: UpdateRecord) throws {
        let fd = try protectedFD(state, directory: true)
        defer { close(fd) }
        let identity = try Identity(fd, directory: true)
        guard identity.device == record.stateDevice,
              identity.inode == record.stateInode,
              identity.owner == record.stateOwner,
              identity.group == record.stateGroup,
              identity.mode == record.stateMode else {
            throw NativeRuntimeFailure("localStateIdentityChanged", "State 目錄身分不符更新交易；保留服務與回復責任")
        }
    }

    package static func announceRecoveryReady(_ trust: Trust, instance: UUID) throws {
        guard geteuid() == 0 else {
            throw NativeRuntimeFailure("localAdminDenied", "恢復回讀僅由固定 root helper 寫入")
        }
        let record = try JSONDecoder().decode(UpdateRecord.self, from: protectedBytes(updates.appendingPathComponent(transactionName), limit: 16 * 1024))
        try validateUpdateRecord(record, current: trust)
        try validateUpdateState(record)
        guard ["published", "activating", "activationUnknown", "committed"].contains(record.phase) else {
            throw NativeRuntimeFailure("localUpdatePending", "helper 不在新版本啟用階段")
        }
        try trust.revalidate()
        let helper = trust.definition.components["helper"]!
        let execution = try ProcessExecutionObservation.observe(
            pid: getpid(),
            expectedUID: 0,
            expectedExecutable: version.appendingPathComponent(helper.path),
            expectedSHA256: helper.sha256,
            expectedCDHash: helper.cdhash,
            expectedRequirement: trust.requirement("helper")
        )
        try execution.revalidate()
        let value = HelperReady(format: 1, manifestDigest: trust.manifestDigest, daemonDigest: trust.definition.daemonSHA256, instance: instance, execution: execution.identity)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let url = updates.appendingPathComponent(helperReadyName)
        var existing = stat()
        if lstat(url.path, &existing) == 0 {
            let previous = try JSONDecoder().decode(HelperReady.self, from: protectedBytes(url, limit: 16 * 1024))
            guard previous.format == 1, previous.manifestDigest == trust.manifestDigest, previous.daemonDigest == trust.definition.daemonSHA256 else {
                throw NativeRuntimeFailure("localUpdateReadyUnknown", "恢復回讀檔不屬於此固定交易；保留原件")
            }
            try DurableFile.write(encoder.encode(value), to: url)
        } else {
            guard errno == ENOENT else {
                throw NativeRuntimeFailure("localUpdateReadyUnknown", "恢復回讀檔身分未知")
            }
            try createUpdateMetadata(helperReadyName, bytes: encoder.encode(value))
        }
    }

    package static func createUpdateMetadata(_ name: String, bytes: Data) throws {
        guard geteuid() == 0, [transactionName, helperReadyName].contains(name), bytes.count <= 16 * 1024 else {
            throw NativeRuntimeFailure("localAdminDenied", "更新 metadata 只接受兩個固定名稱")
        }
        let directory = try protectedFD(updates, directory: true)
        defer { close(directory) }
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NativeRuntimeFailure("localUpdateMetadataConflict", "更新 metadata 已存在；不覆寫未知原件")
        }
        defer { close(fd) }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else {
                    throw NativeRuntimeFailure("localUpdateWrite", "更新 metadata 寫入未完整確認；保留原件")
                }
                offset += count
            }
        }
        guard fsync(fd) == 0, fsync(directory) == 0 else {
            throw NativeRuntimeFailure("localUpdateWrite", "更新 metadata 未確認保存")
        }
    }

    package static func managementPackage(_ name: String, trust: Trust) throws -> URL {
        guard ["disable", "enable", "update", "rollback"].contains(name) else {
            throw NativeRuntimeFailure("localOperationInvalid", "本機服務操作不合法")
        }
        let relative = "Management/" + name + ".pkg"
        let path = version.appendingPathComponent(relative)
        guard let expected = trust.definition.files[relative],
              try NativeWire.digest(protectedBytes(path, limit: 4 * 1024 * 1024)) == expected.sha256 else {
            throw NativeRuntimeFailure("localManagementChanged", "服務管理安裝包已改變")
        }
        return path
    }
}

package struct NativeTUNAuthorization: Sendable {
    let local: NativeLocalInstallation.Trust?
    let team: String?
    let memberPins: [NativeCodePin]

    package init(local: NativeLocalInstallation.Trust?, team: String?, memberPins: [NativeCodePin] = []) {
        self.local = local
        self.team = team
        self.memberPins = memberPins
    }

    package func requirement(_ member: String, info: NativeTUNPackage) throws -> String {
        if let local { return try local.requirement(member) }
        guard let team else {
            throw NativeRuntimeFailure("tunTrustUnavailable", "接管信任未建立")
        }
        let identifier = member == "helper" ? NativeTUNPackage.service : info.agentIdentifier
        return try PeerRequirement.binding(PeerRequirement.signed(teamID: team, identifier: identifier), toCDHash: member == "helper" ? info.helperCDHash : info.agentCDHash)
    }

    package func revalidate() throws {
        try local?.revalidate()
        for pin in memberPins {
            try pin.revalidate()
        }
    }
}
