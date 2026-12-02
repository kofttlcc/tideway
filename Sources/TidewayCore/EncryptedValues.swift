import Foundation
import CryptoKit
import Darwin
import os

/// The key stays in Keychain; values and script output are encrypted as one atomic snapshot.
///
/// Self-healing reads: a store whose envelope cannot be decoded, whose key is
/// missing from the vault, or whose ciphertext/inner map fails authentication
/// or decoding is quarantined to `<file>.corrupt-<yyyyMMddHHmmss>` and treated
/// as empty. Unreadable files (permissions, I/O) and vault/system failures that
/// are not a definite "missing key" remain fail-closed and are thrown.
/// `selfHeal: false` keeps the original strict behaviour for restore validation.
public final class EncryptedValues:@unchecked Sendable {
    private struct Envelope:Codable {let keyReference:String;let ciphertext:Data}
    private struct Corrupt:Error {let reason:String}
    private static let logger=Logger(subsystem:"local.tideway.core",category:"encrypted-values")
    private let lock=NSRecursiveLock(),file:URL,vault:any SecretVault,selfHeal:Bool
    public init(file:URL,vault:any SecretVault) {self.file=file;self.vault=vault;self.selfHeal=true}
    public init(file:URL,vault:any SecretVault,selfHeal:Bool) {self.file=file;self.vault=vault;self.selfHeal=selfHeal}
    private func load() throws -> (String?,SymmetricKey?,[String:Data]) {
        guard FileManager.default.fileExists(atPath:file.path) else {return(nil,nil,[:])}
        // Read failures (permission, I/O) are not corruption: stay fail-closed.
        let bytes=try Data(contentsOf:file)
        do {
            return try decode(bytes)
        } catch let corrupt as Corrupt {
            guard selfHeal else {throw TidewayError.invalid("encrypted store \(corrupt.reason)")}
            try quarantine(reason:corrupt.reason)
            return (nil,nil,[:])
        }
    }
    private func decode(_ bytes:Data) throws -> (String?,SymmetricKey?,[String:Data]) {
        guard let envelope=try? JSONDecoder().decode(Envelope.self,from:bytes) else {throw Corrupt(reason:"envelope")}
        let raw:Data
        do {raw=try vault.read(envelope.keyReference)} catch {
            guard Self.isMissingKey(error) else {throw error}
            throw Corrupt(reason:"missing key")
        }
        let key=SymmetricKey(data:raw)
        guard let box=try? AES.GCM.SealedBox(combined:envelope.ciphertext),let plain=try? AES.GCM.open(box,using:key) else {throw Corrupt(reason:"ciphertext")}
        guard let values=try? JSONDecoder().decode([String:Data].self,from:plain) else {throw Corrupt(reason:"inner map")}
        return (envelope.keyReference,key,values)
    }
    /// Only definite "this reference does not exist / is malformed" vault answers
    /// count as corruption. Locked Keychain (-25308), permission and other
    /// system failures are rethrown so data is never quarantined spuriously.
    private static func isMissingKey(_ error:Error) -> Bool {
        guard let error=error as? TidewayError else {return false}
        switch error {
        case .invalid(let detail): return detail=="Keychain reference" || detail=="PrivateFileVault reference"
        case .unavailable(let detail): return detail.contains("（-25300）") || detail.hasPrefix("本機私密金鑰不存在") || detail=="fixture secret"
        default: return false
        }
    }
    private func quarantine(reason:String) throws {
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX");formatter.timeZone=TimeZone(identifier:"UTC");formatter.dateFormat="yyyyMMddHHmmss"
        let base=file.path+".corrupt-"+formatter.string(from:Date())
        var target=base,attempt=0
        while renamex_np(file.path,target,UInt32(RENAME_EXCL)) != 0 {
            let err=errno
            guard err==EEXIST,attempt<16 else {
                Self.logger.error("encrypted store quarantine failed for \(self.file.lastPathComponent, privacy: .public) errno \(err)")
                throw TidewayError.unavailable("encrypted store quarantine (\(err))")
            }
            attempt+=1;target=base+"-\(attempt)"
        }
        Self.logger.error("encrypted store \(self.file.lastPathComponent, privacy: .public) quarantined (\(reason, privacy: .public)) as \(URL(fileURLWithPath:target).lastPathComponent, privacy: .public)")
    }
    private func persist(reference:String?,key:SymmetricKey?,values:[String:Data]) throws {
        guard values.count<=4096,values.values.reduce(0,{$0+$1.count})<=64*1024*1024 else {throw TidewayError.invalid("encrypted store limit")}
        var reference=reference,encryptionKey=key
        if encryptionKey==nil {let generated=SymmetricKey(size:.bits256);reference=try vault.insert(generated.withUnsafeBytes {Data($0)});encryptionKey=generated}
        guard let reference,let encryptionKey,let ciphertext=try AES.GCM.seal(JSONEncoder().encode(values),using:encryptionKey).combined else {throw TidewayError.unavailable("encrypted store")}
        try DurableFile.write(JSONEncoder().encode(Envelope(keyReference:reference,ciphertext:ciphertext)),to:file)
    }
    public func read(_ key:String) throws -> Data? {lock.lock();defer {lock.unlock()};return try load().2[key]}
    public func write(_ value:Data?,key:String) throws {
        lock.lock();defer {lock.unlock()}
        var (reference,encryptionKey,values)=try load();values[key]=value
        try persist(reference:reference,key:encryptionKey,values:values)
    }
    /// One lock, one decrypt, one re-encrypt. No write when none of the keys exist.
    public func remove(keys:[String]) throws {
        lock.lock();defer {lock.unlock()}
        guard !keys.isEmpty else {return}
        var (reference,encryptionKey,values)=try load(),removed=false
        for key in keys where values.removeValue(forKey:key) != nil {removed=true}
        guard removed else {return}
        try persist(reference:reference,key:encryptionKey,values:values)
    }
}
