import CommonCrypto
import Darwin
import Foundation

/// Shared APFS Copy-on-Write staging and auto-cleaning temp-directory helper for Tideway test suites.
///
/// Design invariants:
/// - Same-volume APFS copies use `Darwin.clonefile` (0 B physical disk write, zero `fsync`).
/// - Cross-volume copies (e.g., VirtioFS workspace -> local APFS temp dir, where `clonefile` returns `EXDEV`)
///   are staged once atomically into `/private/tmp/tideway-apfs-cow-cache/` keyed by
///   `(st_dev, st_ino, st_mtimespec, st_size)` and cloned via `Darwin.clonefile` for all subsequent test runs.
/// - Ad-hoc signed `ScriptWorker.app` bundles and signed binaries are likewise cached on local APFS and
///   cloned via `Darwin.clonefile`, eliminating redundant `codesign` disk writes across hundreds of tests.
/// - All isolated temp directories are created under the user's local APFS `temporaryDirectory` (mode `0o700`,
///   canonicalized via `realpath`, never polluting `~/Library/Caches/tideway-*`) and registered for `atexit` sweep.
public enum APFSCoWTestSupport {
    public static let cowCacheRoot = URL(fileURLWithPath: "/private/tmp/tideway-apfs-cow-cache", isDirectory: true)

    private static let cacheLock = NSRecursiveLock()
    private static let cleanupLock = NSLock()
    private nonisolated(unsafe) static var registeredTempPaths: [String] = []
    private nonisolated(unsafe) static var atExitInstalled = false

    private static func installAtExitIfNeeded() {
        guard !atExitInstalled else { return }
        atExitInstalled = true
        atexit {
            APFSCoWTestSupport.sweepRegisteredTempDirs()
        }
    }

    public static func registerForExitCleanup(_ url: URL) {
        let path = canonicalURL(url).path
        cleanupLock.withLock {
            installAtExitIfNeeded()
            registeredTempPaths.append(path)
        }
    }

    public static func sweepRegisteredTempDirs() {
        let paths = cleanupLock.withLock { () -> [String] in
            let copy = registeredTempPaths
            registeredTempPaths.removeAll()
            return copy
        }
        for path in paths {
            removeTreeForce(URL(fileURLWithPath: path))
        }
    }

    public static func canonicalURL(_ url: URL) -> URL {
        if let resolved = Darwin.realpath(url.path, nil) {
            defer { Darwin.free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: url.hasDirectoryPath)
        }
        return url.resolvingSymlinksInPath()
    }

    /// Creates an isolated `0o700` directory directly under the user's APFS `~/Library/Caches/`
    /// (canonical `/Users/.../Library/Caches/xt-...` with NO `/private/` symlink alias that
    /// `URL.standardizedFileURL` would rewrite to `/var` or `/tmp`, and NO persistent parent
    /// `tideway-*-tests` folder). Registered for `atexit` force-sweep (`removeTreeForce`) so zero
    /// `~/Library/Caches/tideway-*` or `xt-*` entries remain after the test process exits.
    public static func makeIsolatedTempDir(suite: String, label: String) throws -> URL {
        let fm = FileManager.default
        let cachesRaw = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        try fm.createDirectory(at: cachesRaw, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let base = canonicalURL(cachesRaw)
        let safeSuite = sanitizeToken(suite, maxLength: 16)
        let safeLabel = sanitizeToken(label, maxLength: 24)
        let shortID = String(UUID().uuidString.prefix(8))
        let dir = base.appendingPathComponent("tideway-tmp-\(safeSuite)-\(safeLabel)-\(shortID)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = Darwin.chmod(dir.path, 0o700)
        let canonical = canonicalURL(dir)
        registerForExitCleanup(canonical)
        return canonical
    }

    /// Removes a file or directory tree even when sealed subdirectories/files carry `0o500`/`0o400` modes.
    public static func removeTreeForce(_ url: URL) {
        let fm = FileManager.default
        let path = url.path
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return }
        if (try? fm.removeItem(atPath: path)) != nil {
            return
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            _ = Darwin.chmod(path, 0o700)
            if let enumerator = fm.enumerator(
                at: URL(fileURLWithPath: path, isDirectory: true),
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) {
                for case let item as URL in enumerator {
                    var itemStat = stat()
                    guard Darwin.lstat(item.path, &itemStat) == 0 else { continue }
                    let fmt = itemStat.st_mode & S_IFMT
                    if fmt == S_IFDIR {
                        _ = Darwin.chmod(item.path, 0o700)
                    } else if fmt == S_IFREG {
                        _ = Darwin.chmod(item.path, 0o600)
                    }
                }
            }
        } else if (st.st_mode & S_IFMT) == S_IFREG {
            _ = Darwin.chmod(path, 0o600)
        }
        try? fm.removeItem(atPath: path)
    }

    /// Clones an executable file to `dst` using 0-byte APFS CoW (`Darwin.clonefile`) and `0o755` permissions.
    /// Never calls `fsync`. Cross-volume sources (e.g., VirtioFS) are staged once into `/private/tmp/tideway-apfs-cow-cache`.
    public static func cloneExecutable(_ src: URL, to dst: URL) throws {
        try cloneFile(src, to: dst, mode: 0o755)
    }

    /// Clones a regular file to `dst` using 0-byte APFS CoW (`Darwin.clonefile`). Never calls `fsync`.
    public static func cloneFile(_ src: URL, to dst: URL, mode: mode_t? = nil) throws {
        let fm = FileManager.default
        let srcPath = src.standardizedFileURL.path
        let dstPath = dst.standardizedFileURL.path
        let dstParent = dst.deletingLastPathComponent()
        try fm.createDirectory(at: dstParent, withIntermediateDirectories: true)

        var existingStat = stat()
        if Darwin.lstat(dstPath, &existingStat) == 0 {
            removeTreeForce(dst)
        }

        // Fast path 1: direct same-volume APFS clonefile (0 B physical write)
        if Darwin.clonefile(srcPath, dstPath, 0) == 0 {
            if let mode {
                _ = Darwin.chmod(dstPath, mode)
            }
            return
        }

        let cloneErr = errno
        if cloneErr == EXDEV || cloneErr == ENOTSUP {
            // Cross-volume (e.g. VirtioFS -> APFS): stage once into APFS CoW seed cache, then clonefile
            let seed = try ensureSeedFile(for: src, defaultMode: mode ?? 0o755)
            if Darwin.clonefile(seed.path, dstPath, 0) == 0 {
                if let mode {
                    _ = Darwin.chmod(dstPath, mode)
                }
                return
            }
            // Fallback if dst itself is on a non-APFS mount: stream copy from local APFS seed (no fsync)
            try streamCopyFile(from: seed.path, to: dstPath, mode: mode)
            return
        }

        // General fallback (no fsync)
        try streamCopyFile(from: srcPath, to: dstPath, mode: mode)
    }

    /// Clones a directory tree using APFS `Darwin.clonefile` (single syscall on APFS) or recursive `cloneFile` across mounts.
    public static func cloneTree(_ src: URL, to dst: URL) throws {
        let fm = FileManager.default
        let srcPath = src.standardizedFileURL.path
        let dstPath = dst.standardizedFileURL.path
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        var existingStat = stat()
        if Darwin.lstat(dstPath, &existingStat) == 0 {
            removeTreeForce(dst)
        }

        if Darwin.clonefile(srcPath, dstPath, 0) == 0 {
            return
        }

        let err = errno
        if err == EXDEV || err == ENOTSUP {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            guard let enumerator = fm.enumerator(
                at: src,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
            }
            let srcPrefix = srcPath.hasSuffix("/") ? srcPath : (srcPath + "/")
            for case let item as URL in enumerator {
                let itemPath = item.standardizedFileURL.path
                guard itemPath.hasPrefix(srcPrefix) else { continue }
                let rel = String(itemPath.dropFirst(srcPrefix.count))
                let target = dst.appendingPathComponent(rel)
                var st = stat()
                guard Darwin.lstat(itemPath, &st) == 0 else { continue }
                let fmt = st.st_mode & S_IFMT
                if fmt == S_IFDIR {
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                    _ = Darwin.chmod(target.path, st.st_mode & 0o777)
                } else if fmt == S_IFREG {
                    try cloneFile(item, to: target, mode: st.st_mode & 0o777)
                } else if fmt == S_IFLNK {
                    let linkDest = try fm.destinationOfSymbolicLink(atPath: itemPath)
                    try fm.createSymbolicLink(atPath: target.path, withDestinationPath: linkDest)
                }
            }
            return
        }

        // Fallback to `/bin/cp -cR` then `FileManager.copyItem`
        let cp = Process()
        cp.executableURL = URL(fileURLWithPath: "/bin/cp")
        cp.arguments = ["-cR", srcPath, dstPath]
        cp.standardOutput = FileHandle.nullDevice
        cp.standardError = FileHandle.nullDevice
        try cp.run()
        cp.waitUntilExit()
        if cp.terminationStatus == 0 {
            return
        }
        try fm.copyItem(at: src, to: dst)
    }

    /// Stages a sandboxed ad-hoc signed `ScriptWorker.app` bundle in `parentDir` by caching the signed template
    /// on local APFS keyed by `(builtBinary stat, entitlements stat)` and cloning via `Darwin.clonefile`.
    public static func stageSignedScriptWorkerApp(
        from builtBinary: URL,
        entitlements: URL,
        into parentDir: URL,
        bundleName: String = "ScriptWorker.app"
    ) throws -> (appURL: URL, executableURL: URL) {
        let binStat = try statPath(builtBinary.path)
        let entStat = try statPath(entitlements.path)
        let keyInput = "swapp-v1|\(statFingerprintString(binStat))|\(statFingerprintString(entStat))|local.tideway.scriptworker"
        let key = "swapp-\(sha256HexPrefix(keyInput, hexChars: 24))"

        let cachedRoot = cowCacheRoot.appendingPathComponent(key, isDirectory: true)
        let cachedApp = cachedRoot.appendingPathComponent("ScriptWorker.app", isDirectory: true)
        let readyMarker = cachedRoot.appendingPathComponent(".ready")

        try cacheLock.withLock {
            try ensureCacheRoot()
            if !FileManager.default.fileExists(atPath: readyMarker.path) {
                let tmpRoot = cowCacheRoot.appendingPathComponent("\(key).tmp.\(getpid()).\(UUID().uuidString.prefix(8))", isDirectory: true)
                defer { removeTreeForce(tmpRoot) }

                let tmpApp = tmpRoot.appendingPathComponent("ScriptWorker.app", isDirectory: true)
                let tmpContents = tmpApp.appendingPathComponent("Contents", isDirectory: true)
                let tmpMacOS = tmpContents.appendingPathComponent("MacOS", isDirectory: true)
                try FileManager.default.createDirectory(at: tmpMacOS, withIntermediateDirectories: true)

                let infoPlist: [String: Any] = [
                    "CFBundleIdentifier": "local.tideway.scriptworker",
                    "CFBundleName": "ScriptWorker",
                    "CFBundleExecutable": "ScriptWorker",
                    "CFBundlePackageType": "APPL",
                    "CFBundleVersion": "1",
                    "LSMinimumSystemVersion": "13.0",
                ]
                let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
                try plistData.write(to: tmpContents.appendingPathComponent("Info.plist"))

                let tmpBinary = tmpMacOS.appendingPathComponent("ScriptWorker")
                try cloneExecutable(builtBinary, to: tmpBinary)

                let codesign = Process()
                codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                codesign.arguments = [
                    "--force", "--sign", "-",
                    "--identifier", "local.tideway.scriptworker",
                    "--entitlements", entitlements.path,
                    "--timestamp=none",
                    tmpApp.path,
                ]
                let stderr = Pipe()
                codesign.standardOutput = FileHandle.nullDevice
                codesign.standardError = stderr
                try codesign.run()
                codesign.waitUntilExit()
                guard codesign.terminationStatus == 0 else {
                    let errText = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    throw NSError(
                        domain: "APFSCoWTestSupport",
                        code: Int(codesign.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: "codesign ScriptWorker.app failed: \(errText)"]
                    )
                }

                try Data("ok\n".utf8).write(to: tmpRoot.appendingPathComponent(".ready"))
                if Darwin.rename(tmpRoot.path, cachedRoot.path) != 0 {
                    // Another process may have populated the identical content-addressed bundle concurrently.
                    if !FileManager.default.fileExists(atPath: readyMarker.path) {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                }
            }
        }

        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let destApp = parentDir.appendingPathComponent(bundleName, isDirectory: true)
        try cloneTree(cachedApp, to: destApp)
        let destBinary = canonicalURL(destApp.appendingPathComponent("Contents/MacOS/ScriptWorker"))
        return (canonicalURL(destApp), destBinary)
    }

    /// Stages an ad-hoc signed standalone executable to `dst` using the APFS CoW cache so repeated tests
    /// perform 0 B physical writes and zero redundant `codesign` invocations while giving each test an independent inode.
    public static func stageAdHocSignedBinary(
        from src: URL,
        identifier: String,
        options: String? = "runtime",
        to dst: URL
    ) throws {
        let srcStat = try statPath(src.path)
        let keyInput = "signedbin-v1|\(statFingerprintString(srcStat))|\(identifier)|\(options ?? "")"
        let key = sha256HexPrefix(keyInput, hexChars: 24)
        let safeName = sanitizeToken(src.lastPathComponent, maxLength: 32)
        let cachedBin = cowCacheRoot.appendingPathComponent("signed-\(key)-\(safeName)")

        try cacheLock.withLock {
            try ensureCacheRoot()
            if !FileManager.default.isExecutableFile(atPath: cachedBin.path) {
                let tmpBin = cowCacheRoot.appendingPathComponent("signed-\(key).tmp.\(getpid()).\(UUID().uuidString.prefix(8))")
                defer { _ = Darwin.unlink(tmpBin.path) }
                try cloneExecutable(src, to: tmpBin)

                var args = ["--force", "--sign", "-", "--identifier", identifier]
                if let options, !options.isEmpty {
                    args += ["--options", options]
                }
                args += ["--timestamp=none", tmpBin.path]

                let codesign = Process()
                codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                codesign.arguments = args
                let stderr = Pipe()
                codesign.standardOutput = FileHandle.nullDevice
                codesign.standardError = stderr
                try codesign.run()
                codesign.waitUntilExit()
                guard codesign.terminationStatus == 0 else {
                    let errText = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    throw NSError(
                        domain: "APFSCoWTestSupport",
                        code: Int(codesign.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: "codesign failed for \(identifier): \(errText)"]
                    )
                }
                _ = Darwin.chmod(tmpBin.path, 0o755)
                if Darwin.rename(tmpBin.path, cachedBin.path) != 0 {
                    if !FileManager.default.isExecutableFile(atPath: cachedBin.path) {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                }
            }
        }

        try cloneExecutable(cachedBin, to: dst)
    }

    // MARK: - Private helpers

    private static func ensureCacheRoot() throws {
        try FileManager.default.createDirectory(
            at: cowCacheRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private static func statPath(_ path: String) throws -> stat {
        var st = stat()
        guard stat(path, &st) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
        }
        return st
    }

    private static func statFingerprintString(_ st: stat) -> String {
        "\(st.st_dev):\(st.st_ino):\(st.st_mtimespec.tv_sec):\(st.st_mtimespec.tv_nsec):\(st.st_size)"
    }

    private static func ensureSeedFile(for src: URL, defaultMode: mode_t) throws -> URL {
        let srcStat = try statPath(src.path)
        let keyInput = "bin-v1|\(statFingerprintString(srcStat))|\(src.lastPathComponent)"
        let key = sha256HexPrefix(keyInput, hexChars: 24)
        let safeName = sanitizeToken(src.lastPathComponent, maxLength: 32)
        let seedURL = cowCacheRoot.appendingPathComponent("bin-\(key)-\(safeName)")

        var seedStat = stat()
        if stat(seedURL.path, &seedStat) == 0,
           (seedStat.st_mode & S_IFMT) == S_IFREG,
           seedStat.st_size == srcStat.st_size {
            return seedURL
        }

        try cacheLock.withLock {
            try ensureCacheRoot()
            var recheck = stat()
            if stat(seedURL.path, &recheck) == 0,
               (recheck.st_mode & S_IFMT) == S_IFREG,
               recheck.st_size == srcStat.st_size {
                return
            }
            let tmpPath = cowCacheRoot.appendingPathComponent("bin-\(key).tmp.\(getpid()).\(UUID().uuidString.prefix(8))").path
            defer { _ = Darwin.unlink(tmpPath) }
            try streamCopyFile(from: src.path, to: tmpPath, mode: defaultMode)
            if Darwin.rename(tmpPath, seedURL.path) != 0 {
                var raced = stat()
                if stat(seedURL.path, &raced) != 0 || raced.st_size != srcStat.st_size {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            }
        }
        return seedURL
    }

    private static func streamCopyFile(from srcPath: String, to dstPath: String, mode: mode_t?) throws {
        let inFD = Darwin.open(srcPath, O_RDONLY | O_CLOEXEC)
        guard inFD >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: srcPath])
        }
        defer { Darwin.close(inFD) }

        var srcStat = stat()
        let finalMode: mode_t
        if let mode {
            finalMode = mode
        } else if Darwin.fstat(inFD, &srcStat) == 0 {
            finalMode = srcStat.st_mode & 0o777
        } else {
            finalMode = 0o644
        }

        let outFD = Darwin.open(dstPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, finalMode)
        guard outFD >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: dstPath])
        }
        var succeeded = false
        defer {
            Darwin.close(outFD)
            if !succeeded {
                _ = Darwin.unlink(dstPath)
            }
        }

        let bufSize = 262_144
        var buffer = [UInt8](repeating: 0, count: bufSize)
        while true {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.read(inFD, raw.baseAddress, bufSize)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            if n == 0 { break }
            var written = 0
            while written < n {
                let w = buffer.withUnsafeBytes { raw -> Int in
                    Darwin.write(outFD, raw.baseAddress!.advanced(by: written), n - written)
                }
                if w < 0 {
                    if errno == EINTR { continue }
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                written += w
            }
        }
        _ = Darwin.fchmod(outFD, finalMode)
        succeeded = true
    }

    private static func sha256HexPrefix(_ input: String, hexChars: Int) -> String {
        let data = Data(input.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { raw in
            _ = CC_SHA256(raw.baseAddress, CC_LONG(data.count), &digest)
        }
        let full = digest.map { String(format: "%02x", $0) }.joined()
        return String(full.prefix(hexChars))
    }

    private static func sanitizeToken(_ raw: String, maxLength: Int) -> String {
        let filtered = raw.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".")) ? ch : "-"
        }
        let s = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        let trimmed = s.isEmpty ? "t" : s
        return String(trimmed.prefix(maxLength))
    }
}
