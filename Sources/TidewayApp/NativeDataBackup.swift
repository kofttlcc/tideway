import AppKit
import Combine
import Foundation
import CryptoKit
import CommonCrypto
import Security
import TidewayNativeDocument
import TidewayNativeUI
import TidewayNativeTransport

@MainActor final class TidewayDataBackup: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayDataBackup(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published var backupPath = ""
    @Published var backupPassword = ""
    @Published var restoreDestination = ""
    @Published var backupStatus = "原生備份保存設定、完整成功歷史、來源與已確認材料。"
    private(set) var lastBackupDigest: String?
    private(set) var lastRestore: NativeDataRestoreMapping?

    private struct DocumentIdentity: Equatable {
        let descriptorID: UUID
        let documentID: UUID
    }

    private struct OperationBasis: Equatable {
        let document: DocumentIdentity
        let editor: ObjectIdentifier
        let sourceDigest: String
        let metadataDigest: String
        let savedVersion: UUID?
    }

    private var activeDocumentIdentity: DocumentIdentity?
    private var activeEditorIdentity: ObjectIdentifier?

    private func documentIdentity(_ workspace: NativeAppWorkspace) -> DocumentIdentity? {
        guard let descriptor = workspace.activeDocument, let metadata = workspace.editor.metadata else { return nil }
        return .init(descriptorID: descriptor.id, documentID: metadata.documentID)
    }

    func documentChanged(_ workspace: NativeAppWorkspace) {
        let model = workspace.editor
        activeDocumentIdentity = documentIdentity(workspace)
        activeEditorIdentity = ObjectIdentifier(model)
    }

    private func requireActiveDocument(_ workspace: NativeAppWorkspace) throws {
        guard let identity = documentIdentity(workspace),
              identity == activeDocumentIdentity,
              activeEditorIdentity == ObjectIdentifier(workspace.editor) else {
            throw NativeProductFailure.message("目前設定已改變；請重新啟用此文件，再確認其工作目錄與資產。原資料保留。")
        }
    }

    private func operationBasis(_ workspace: NativeAppWorkspace) throws -> OperationBasis {
        try requireActiveDocument(workspace)
        guard let document = documentIdentity(workspace),
              let snapshot = workspace.editor.snapshot,
              let metadata = workspace.editor.metadata else {
            throw NativeUIFailure.stale
        }
        return .init(
            document: document,
            editor: ObjectIdentifier(workspace.editor),
            sourceDigest: snapshot.source.digest.hex,
            metadataDigest: NativeWire.digest(try NativeWire.canonical(metadata)),
            savedVersion: workspace.editor.dataSavedVersionID
        )
    }

    private func requireBasis(_ basis: OperationBasis, _ workspace: NativeAppWorkspace) throws {
        guard try operationBasis(workspace) == basis else {
            throw NativeProductFailure.message("操作期間目前設定已改變；原資料保留，請重新選取或建立備份。")
        }
    }

    private func requireCleanBackupState(_ workspace: NativeAppWorkspace) throws {
        try requireActiveDocument(workspace)
        guard !workspace.hasUnsavedState else {
            throw NativeProductFailure.message("請先保存或明確處理目前編輯，再建立或還原備份；目前草稿與原資料保留。")
        }
    }

    func newRestoreDestination(_ workspace: NativeAppWorkspace) {
        restoreDestination = workspace.dataRoot.appendingPathComponent("documents/" + UUID().uuidString, isDirectory: true).path
    }

    func chooseBackupPath(_ workspace: NativeAppWorkspace, restoring: Bool) async {
        guard let window = workspace.window else { return }
        let model = workspace.editor, document = documentIdentity(workspace), previousPath = backupPath
        let panel: NSSavePanel
        if restoring {
            let input = NSOpenPanel()
            input.canChooseDirectories = false
            input.allowsMultipleSelection = false
            input.prompt = "選擇加密備份"
            panel = input
        } else {
            let output = NSSavePanel()
            output.nameFieldStringValue = "native-data-backup.json"
            output.prompt = "另存新備份"
            panel = output
        }
        let response = await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window) { @Sendable response in continuation.resume(returning: response) }
        }
        guard workspace.editor === model, documentIdentity(workspace) == document, backupPath == previousPath else {
            backupStatus = "選取期間目前設定或備份位置已改變；目前輸入保留，請重新選取。"
            return
        }
        if response == .OK, let url = panel.url {
            backupPath = url.path
            if restoring { backupPassword = "" }
        }
    }

    func createBackup(_ workspace: NativeAppWorkspace) async throws {
        defer { backupPassword = "" }
        try requireCleanBackupState(workspace)
        let basis = try operationBasis(workspace), path = backupPath, password = backupPassword
        guard path.hasPrefix("/") else {
            throw NativeProductFailure.message("請選擇新的加密備份檔案位置。")
        }
        guard !FileManager.default.fileExists(atPath: path) else {
            throw NativeProductFailure.message("備份檔已存在；請選擇新的另存位置。既有檔案與目前資料保留，不覆寫。")
        }
        let archive = try await workspace.editor.exportDataPortable()
        try requireBasis(basis, workspace)
        let preferences = try NativeEndpointPreference.portable(root: workspace.dataRoot, document: archive.document.documentID)
        let payload = NativeDataBackupPayload(
            workspace: archive,
            apiPreferences: preferences,
            localScope: try NativeDataBackup.localScope(workspace.dataRoot)
        )
        let encrypted = try await Task.detached(priority: .userInitiated) {
            try NativeDataBackup.encrypt(payload, password: password)
        }.value
        try requireCleanBackupState(workspace)
        try requireBasis(basis, workspace)
        guard path == backupPath, password == backupPassword else {
            throw NativeProductFailure.message("建立期間備份位置或密碼輸入已改變；未建立新備份，請重新確認。")
        }
        let url = URL(fileURLWithPath: path)
        try NativeDataFileIO.writeNew(encrypted, to: url)
        guard try NativeDataFileIO.read(url, maximumBytes: NativeDataBackup.archiveLimit) == encrypted else {
            throw NativeProductFailure.message("備份 bytes 回讀不符；原資料保留。")
        }
        lastBackupDigest = NativeWire.digest(encrypted)
        backupPassword = ""
        backupStatus = "已另存並回讀加密備份；\(archive.document.versions.count) 份成功版本。原資料與歷史保持原樣。"
    }

    func restoreBackup(_ workspace: NativeAppWorkspace) async throws {
        defer { backupPassword = "" }
        try requireCleanBackupState(workspace)
        let basis = try operationBasis(workspace), path = backupPath, destination = restoreDestination, password = backupPassword
        guard path.hasPrefix("/"), destination.hasPrefix("/") else {
            throw NativeProductFailure.message("請選擇加密備份與新的還原副本位置。")
        }
        let encrypted = try NativeDataFileIO.read(URL(fileURLWithPath: path), maximumBytes: NativeDataBackup.archiveLimit)
        let payload = try await Task.detached(priority: .userInitiated) {
            try NativeDataBackup.decrypt(encrypted, password: password)
        }.value
        try requireCleanBackupState(workspace)
        try requireBasis(basis, workspace)
        guard path == backupPath, destination == restoreDestination, password == backupPassword else {
            throw NativeProductFailure.message("還原期間備份或副本位置已改變；目的地未建立，請重新確認。")
        }
        lastRestore = try await workspace.restoreDataBackup(
            payload,
            archive: encrypted,
            to: URL(fileURLWithPath: destination, isDirectory: true),
            hooks: .init()
        )
        backupPassword = ""
        documentChanged(workspace)
        backupStatus = "已還原新副本並正常重開；來源、成功歷史與材料已核對。外部絕對引用須重新確認；listener 與 Keychain 身分需重新由你選擇。尚未套用核心。"
    }
}

struct NativeDataBackupPayload:Codable,Sendable {
    let format:Int
    let workspace:NativePortableWorkspace
    let apiPreferences:[NativePortableAPIPreference]
    let localScope:UUID
    let purpose:String
    init(workspace:NativePortableWorkspace,apiPreferences:[NativePortableAPIPreference],localScope:UUID) {
        format=1;self.workspace=workspace;self.apiPreferences=apiPreferences;self.localScope=localScope
        purpose="Native document/history/source/material/form data; excludes App/helper/core/schema and private key files"
    }
}
enum NativeDataBackup {
    enum Purpose: Equatable,Sendable { case document,selectedToolOutput }
    // These are the private format's explicit resource budgets. Public legacy
    // BackupArchive remains untouched at its original 48/128 MiB limits.
    static let plaintextLimit=128*1024*1024,archiveLimit=256*1024*1024
    private struct Envelope:Codable {let format:Int;let kdf:String;let rounds:Int;let salt:Data;let ciphertext:Data}
    private static let rounds=600_000
    private static func aad(_ purpose:Purpose)->Data {
        Data((purpose == .document ? "TidewayNativeData-v1":"TidewayNativeSelectedToolOutput-v1").utf8)
    }
    private static func encode<T:Encodable>(_ value:T) throws ->Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes];return try encoder.encode(value)
    }
    private static func key(_ password:String,_ salt:Data) throws ->SymmetricKey {
        guard !password.isEmpty,password.utf8.count<=4096,!password.contains("\0"),salt.count==32 else{throw NativeProductFailure.message("密碼或備份格式不符。")}
        let input=Data(password.utf8);var output=Data(count:32)
        let status=output.withUnsafeMutableBytes{out in input.withUnsafeBytes{raw in salt.withUnsafeBytes{saltRaw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),raw.baseAddress!.assumingMemoryBound(to:Int8.self),raw.count,
                saltRaw.baseAddress!.assumingMemoryBound(to:UInt8.self),saltRaw.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),UInt32(rounds),
                out.baseAddress!.assumingMemoryBound(to:UInt8.self),out.count)
        }}}
        guard status==kCCSuccess else{throw NativeProductFailure.message("備份密碼衍生失敗。")}
        return SymmetricKey(data:output)
    }
    static func encrypt(_ payload:NativeDataBackupPayload,password:String) throws ->Data {
        try encryptBytes(encode(payload),password:password,purpose:.document)
    }
    // The same reviewed KDF/envelope/AEAD engine and budgets are used for an
    // explicitly selected tool artifact. AAD keeps its private payload separate
    // from document backups; no document/schema/restore contract is changed.
    static func encryptBytes(_ plaintext:Data,password:String,purpose:Purpose) throws ->Data {
        guard password.count>=12 else{throw NativeProductFailure.message("新備份密碼至少需要 12 個字元。")}
        guard plaintext.count<=plaintextLimit else{throw NativeProductFailure.message("原生備份超過本格式 128 MiB 明文預算；原資料保留，未截斷。")}
        var salt=Data(count:32)
        guard salt.withUnsafeMutableBytes({SecRandomCopyBytes(kSecRandomDefault,32,$0.baseAddress!)})==errSecSuccess else{throw NativeProductFailure.message("備份隨機 salt 產生失敗。")}
        let box=try AES.GCM.seal(plaintext,using:key(password,salt),authenticating:aad(purpose))
        guard let ciphertext=box.combined else{throw NativeProductFailure.message("加密備份無法封裝。")}
        let bytes=try encode(Envelope(format:1,kdf:"PBKDF2-HMAC-SHA256",rounds:rounds,salt:salt,ciphertext:ciphertext))
        guard bytes.count<=archiveLimit else{throw NativeProductFailure.message("加密備份超過 256 MiB 封裝預算；未截斷。")}
        return bytes
    }
    static func decrypt(_ archive:Data,password:String) throws ->NativeDataBackupPayload {
        do {
            let raw=try decryptBytes(archive,password:password,purpose:.document)
            let payload=try JSONDecoder().decode(NativeDataBackupPayload.self,from:raw)
            guard payload.format==1,try encode(payload)==raw else{throw NativeProductFailure.message("原生備份資料版本不相符。")}
            for preference in payload.apiPreferences{try preference.validate()}
            return payload
        }catch{throw NativeProductFailure.message("密碼不符、備份被修改或格式無法完整驗證；目前資料未變更。")}
    }
    private static func legacyAAD(_ purpose: Purpose) -> Data {
        purpose == .document ? LegacyBrandMigration.legacyDocumentBackupDomain : LegacyBrandMigration.legacyToolOutputBackupDomain
    }
    static func decryptBytes(_ archive:Data,password:String,purpose:Purpose) throws ->Data {
        guard archive.count<=archiveLimit else{throw NativeProductFailure.message("原生備份檔超過封裝預算。")}
        do {
            let envelope=try JSONDecoder().decode(Envelope.self,from:archive)
            guard envelope.format==1,envelope.kdf=="PBKDF2-HMAC-SHA256",envelope.rounds==rounds,
                  envelope.salt.count==32,envelope.ciphertext.count>=28,try encode(envelope)==archive else{throw NativeProductFailure.message("原生備份格式不相符。")}
            let sealed = try AES.GCM.SealedBox(combined: envelope.ciphertext)
            let symKey = try key(password, envelope.salt)
            let raw: Data
            do {
                raw = try AES.GCM.open(sealed, using: symKey, authenticating: aad(purpose))
            } catch {
                raw = try AES.GCM.open(sealed, using: symKey, authenticating: legacyAAD(purpose))
            }
            guard raw.count<=plaintextLimit else{throw NativeProductFailure.message("原生備份解密內容超過預算。")}
            return raw
        }catch{throw NativeProductFailure.message("密碼不符、備份被修改或格式無法完整驗證；目前資料未變更。")}
    }
    static func localScope(_ root:URL) throws ->UUID {
        let url=root.appendingPathComponent("native-local-scope-v1.json")
        if FileManager.default.fileExists(atPath:url.path) {
            let raw=try NativeDataFileIO.read(url,maximumBytes:4096)
            return try JSONDecoder().decode(UUID.self,from:raw)
        }
        let id=UUID();try NativeDataFileIO.writeNew(try encode(id),to:url);return id
    }
}
