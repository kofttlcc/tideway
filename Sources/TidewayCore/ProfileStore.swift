import Foundation
import Security
import CryptoKit
import Darwin

public protocol SecretVault: Sendable {
    func read(_ reference: String) throws -> Data
    func insert(_ value: Data) throws -> String
    @discardableResult func restore(_ reference: String, value: Data) throws -> Bool
    func removeRestored(_ reference: String, value: Data) throws
}

public final class KeychainVault: SecretVault, @unchecked Sendable {
    private let service: String
    public init(service: String = "local.tideway.private-assets") { self.service = service }

    public func insert(_ value: Data) throws -> String {
        let reference = UUID().uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: reference,
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw TidewayError.unavailable("Keychain 儲存失敗（\(status)）") }
        return reference
    }

    public func read(_ reference: String) throws -> Data {
        guard UUID(uuidString: reference) != nil else { throw TidewayError.invalid("Keychain reference") }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: reference,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            throw TidewayError.unavailable("Keychain 讀取失敗（\(status)）")
        }
        return data
    }

    @discardableResult public func restore(_ reference: String, value: Data) throws -> Bool {
        guard UUID(uuidString: reference) != nil else { throw TidewayError.invalid("Keychain reference") }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: reference,
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try read(reference) == value else { throw TidewayError.conflict("Keychain 引用已有不同內容，拒絕覆寫") }
        } else if status != errSecSuccess {
            throw TidewayError.unavailable("Keychain 還原失敗（\(status)）")
        }
        return status == errSecSuccess
    }

    public func removeRestored(_ reference: String, value: Data) throws {
        guard try read(reference) == value else { throw TidewayError.conflict("還原秘密已被修改，保留目前內容") }
        try removeOwnedReference(reference)
    }

    public func removeOwnedReference(_ reference: String) throws {
        guard UUID(uuidString: reference) != nil else { throw TidewayError.invalid("Keychain reference") }
        let status = SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: reference
        ] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TidewayError.unavailable("Keychain 移除失敗（\(status)）")
        }
    }
}

/// Private 0o600 local key vault stored inside an already-verified 0o700 app/agent root.
/// Used by background XPC services where login Keychain access fails with errSecInteractionNotAllowed (-25308).
///
/// Threat model:
/// - File mode 0o600 inside a 0o700 root prevents cross-user/world accidental reads and separates key
///   storage from the encrypted value files (`script-values.encrypted.json`, `native-script-results.encrypted.json`),
///   including avoiding Keychain backup/sync coupling.
/// - Does NOT protect secrets against other processes running under the same macOS user UID.
/// - Concurrency is serialized only in-process via `NSLock` (single-instance / single-writer ownership per
///   vault file is assumed; no cross-process `flock` arbitration is performed).
public final class PrivateFileVault: SecretVault, @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL

    public init(file: URL) {
        self.file = file
    }

    private func loadUnlocked() throws -> [String: Data] {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let err = errno
            guard err == ENOENT else {
                throw TidewayError.unavailable("本機私密金鑰庫開啟失敗（\(err)）")
            }
            return [:]
        }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == geteuid(),
              st.st_nlink == 1,
              (st.st_mode & 0o077) == 0,
              st.st_size >= 0,
              st.st_size <= 4 * 1024 * 1024 else {
            throw TidewayError.invalid("本機私密金鑰庫權限或檔案類型無效")
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress!, ptr.count)
            }
            if n < 0 {
                let err = errno
                if err == EINTR { continue }
                throw TidewayError.unavailable("本機私密金鑰庫讀取失敗（\(err)）")
            }
            if n == 0 { break }
            guard data.count + n <= 4 * 1024 * 1024 else {
                throw TidewayError.invalid("本機私密金鑰庫檔案過大")
            }
            data.append(buffer, count: n)
        }
        if data.isEmpty { return [:] }
        return try JSONDecoder().decode([String: Data].self, from: data)
    }

    private func saveUnlocked(_ entries: [String: Data]) throws {
        guard entries.count <= 4096 else {
            throw TidewayError.invalid("本機私密金鑰庫項目超過上限")
        }
        let encoded = try JSONEncoder().encode(entries)
        try DurableFile.write(encoded, to: file)
    }

    public func insert(_ value: Data) throws -> String {
        try lock.withLock {
            var entries = try loadUnlocked()
            let reference = UUID().uuidString
            entries[reference] = value
            try saveUnlocked(entries)
            return reference
        }
    }

    public func read(_ reference: String) throws -> Data {
        guard UUID(uuidString: reference) != nil else {
            throw TidewayError.invalid("PrivateFileVault reference")
        }
        return try lock.withLock {
            let entries = try loadUnlocked()
            guard let value = entries[reference] else {
                throw TidewayError.unavailable("本機私密金鑰不存在（\(reference)）")
            }
            return value
        }
    }

    @discardableResult
    public func restore(_ reference: String, value: Data) throws -> Bool {
        guard UUID(uuidString: reference) != nil else {
            throw TidewayError.invalid("PrivateFileVault reference")
        }
        return try lock.withLock {
            var entries = try loadUnlocked()
            if let existing = entries[reference] {
                guard existing == value else {
                    throw TidewayError.conflict("本機金鑰引用已有不同內容，拒絕覆寫")
                }
                return false
            }
            entries[reference] = value
            try saveUnlocked(entries)
            return true
        }
    }

    public func removeRestored(_ reference: String, value: Data) throws {
        guard UUID(uuidString: reference) != nil else {
            throw TidewayError.invalid("PrivateFileVault reference")
        }
        try lock.withLock {
            var entries = try loadUnlocked()
            guard entries[reference] == value else {
                throw TidewayError.conflict("還原秘密已被修改，保留目前內容")
            }
            entries.removeValue(forKey: reference)
            try saveUnlocked(entries)
        }
    }

    public func removeOwnedReference(_ reference: String) throws {
        guard UUID(uuidString: reference) != nil else {
            throw TidewayError.invalid("PrivateFileVault reference")
        }
        try lock.withLock {
            var entries = try loadUnlocked()
            if entries.removeValue(forKey: reference) != nil {
                try saveUnlocked(entries)
            }
        }
    }
}

public final class MemoryVault: SecretVault, @unchecked Sendable {
    private let lock = NSLock()
    private var values = [String: Data]()
    public init() {}

    public func read(_ reference: String) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard let value = values[reference] else { throw TidewayError.unavailable("fixture secret") }
        return value
    }

    public func insert(_ value: Data) throws -> String {
        lock.lock(); defer { lock.unlock() }
        let id = UUID().uuidString
        values[id] = value
        return id
    }

    @discardableResult public func restore(_ reference: String, value: Data) throws -> Bool {
        try lock.withLock {
            if let existing = values[reference] {
                guard existing == value else { throw TidewayError.conflict("fixture vault reference conflict") }
                return false
            }
            values[reference] = value
            return true
        }
    }

    public func removeRestored(_ reference: String, value: Data) throws {
        try lock.withLock {
            guard values[reference] == value else { throw TidewayError.conflict("changed restored value") }
            values.removeValue(forKey: reference)
        }
    }
}

public struct StoredProfile: Sendable {
    public let id: UUID
    public let name: String
    public let revision: UInt64
    public let source: Data
    public let digest: String

    public init(id: UUID, source: Data, defaultRevision: UInt64 = 1) throws {
        let jsonData = try JSONCDocument(source).jsonData()
        guard let object = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw TidewayError.invalid("設定檔根節點須為 JSON object")
        }
        if let rawID = object["id"] as? String {
            guard let parsedID = UUID(uuidString: rawID), parsedID == id else {
                throw TidewayError.invalid("設定檔識別字不一致")
            }
        }
        self.id = id
        self.name = (object["name"] as? String) ?? id.uuidString
        if let rawRevision = object["revision"] as? NSNumber {
            self.revision = rawRevision.uint64Value
        } else {
            self.revision = defaultRevision
        }
        self.source = source
        self.digest = sha256(source)
    }
}

public struct ProductEvent: Codable, Identifiable, Sendable {
    public let id: UUID
    public let time: Date
    public let category: String
    public let message: String
    public let operationID: UUID?

    public init(category: String, message: String, operationID: UUID? = nil) {
        id = UUID(); time = Date(); self.category = category; self.message = message; self.operationID = operationID
    }
}
