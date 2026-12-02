import Foundation
import Darwin

/// Stored only in the original application directory; never included in a portable backup.
public struct DataRootSelection:Codable,Sendable {
    public var active:String
    public var previous:String?
    public var pending:String?
    public var pendingManifest:[String:String]?
    public static func load(anchor:URL) throws ->Self {
        let marker=anchor.appendingPathComponent("data-root-selection.json")
        guard let bytes=try optionalData(marker) else {return Self(active:anchor.path)}
        let result=try JSONDecoder().decode(Self.self,from:bytes)
        _ = try directory(result.active)
        return result
    }
    private static func isVerifiedCanonicalPath(_ path: String, standardizedURL url: URL) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.hasPrefix("/"),
              !path.contains("//"),
              path == "/" || !path.hasSuffix("/"),
              !components.contains("."),
              !components.contains(".."),
              let raw = realpath(path, nil) else { return false }
        defer { free(raw) }
        let resolvedPOSIX = String(decoding: UnsafeBufferPointer(start: UnsafeRawPointer(raw).assumingMemoryBound(to: UInt8.self), count: strlen(raw)), as: UTF8.self)
        if resolvedPOSIX == path, url.path == path || "/private" + url.path == path {
            return true
        }
        return (path.hasPrefix("/var/") || path.hasPrefix("/tmp/") || path.hasPrefix("/etc/"))
            && url.path == path
            && url.resolvingSymlinksInPath().path == path
            && resolvedPOSIX == "/private" + path
    }
    public static func directory(_ path:String) throws ->URL {
        let url=URL(fileURLWithPath:path).standardizedFileURL
        guard isVerifiedCanonicalPath(path, standardizedURL: url) else {throw TidewayError.invalid("資料目錄路徑無效或包含符號連結")}
        var info=stat()
        guard lstat(path,&info)==0,(info.st_mode&S_IFMT)==S_IFDIR,info.st_uid==geteuid(),(info.st_mode&0o022)==0 else {throw TidewayError.invalid("資料目錄必須存在、屬於目前使用者且不可由群組或其他人寫入")}
        return url
    }
    static func optionalData(_ file:URL) throws ->Data? {
        var info=stat()
        if lstat(file.path,&info) != 0 {
            guard errno==ENOENT else {throw TidewayError.unavailable("持久資料無法讀取")}
            return nil
        }
        try validateFile(file)
        return try Data(contentsOf:file)
    }
    private static func validateFile(_ file:URL) throws {
        var info=stat()
        guard isVerifiedCanonicalPath(file.path, standardizedURL: file.standardizedFileURL),lstat(file.path,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==geteuid(),info.st_size>=0,info.st_size<=64*1024*1024 else {throw TidewayError.invalid("資料選擇記錄或還原檔案無效")}
    }
    public func save(anchor:URL) throws {
        let file=anchor.appendingPathComponent("data-root-selection.json"),bytes=try JSONEncoder().encode(self)
        do {try DurableFile.write(bytes,to:file)} catch {
            // Rename can have succeeded before directory fsync failed. Follow the committed value
            // so this process and its next launch agree; the caller still retains both directories.
            guard (try? Data(contentsOf:file))==bytes else {throw error}
        }
    }
    public func pendingDirectory() throws ->URL {
        guard let pending,let manifest=pendingManifest else {throw TidewayError.invalid("沒有待切換的還原資料")}
        let root=try Self.directory(pending)
        for (path,digest) in manifest {
            let file=root.appendingPathComponent(path).standardizedFileURL
            guard file.path.hasPrefix(root.path+"/") else {throw TidewayError.invalid("還原清單路徑無效")}
            try Self.validateFile(file)
            guard sha256(try Data(contentsOf:file))==digest else {throw TidewayError.conflict("還原資料已變更，請重新還原備份後切換")}
        }
        let folders:Set<String>=["Profiles","Sources","History","Conflicts"]
        let files:Set<String>=["controls.json","cron-state.json","external-operations.json","script-values.encrypted.json","script-history.encrypted.json","events.json"]
        let paths=try FileManager.default.subpathsOfDirectory(atPath:root.path).filter {path in
            guard let first=path.split(separator:"/").first,folders.contains(String(first)) || files.contains(path) else {return false}
            var info=stat();let file=root.appendingPathComponent(path)
            guard lstat(file.path,&info)==0 else {throw TidewayError.invalid("還原資料讀取失敗")}
            if (info.st_mode&S_IFMT)==S_IFDIR {return false}
            return true
        }
        guard Set(paths)==Set(manifest.keys) else {throw TidewayError.conflict("還原檔案清單已變更，請重新還原")}
        return root
    }
}
