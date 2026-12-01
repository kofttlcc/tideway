import Foundation

// Private product transport. This is a closed list of native CLI operations,
// never an executable path, shell fragment or arbitrary argument interface.
package enum NativeToolKind: String, CaseIterable, Codable, Sendable {
    case check, format, merge, schema
    case ruleCompile = "rule-set compile", ruleConvert = "rule-set convert"
    case ruleDecompile = "rule-set decompile", ruleFormat = "rule-set format"
    case ruleMatch = "rule-set match", ruleMerge = "rule-set merge", ruleUpgrade = "rule-set upgrade"
    case rand = "generate rand", uuid = "generate uuid"
    case tls = "generate tls-keypair", ech = "generate ech-keypair"
    case vapid = "generate vapid-keypair", wg = "generate wg-keypair", reality = "generate reality-keypair"
    package var sensitive: Bool { [.tls, .ech, .vapid, .wg, .reality].contains(self) }
    package var configuration: Bool { [.check, .format, .merge].contains(self) }
    package var multipleInputs: Bool { [.check, .format, .merge, .ruleMerge].contains(self) }
    package var needsInput: Bool { configuration || rawValue.hasPrefix("rule-set ") }
    package var supportsWriteCopy: Bool { [.format, .ruleFormat, .ruleUpgrade].contains(self) }
    package var canAdoptConfiguration: Bool { [.format, .merge].contains(self) }
    package var notice: String {
        switch self {
        case .check: "建立並關閉核心設定以檢查；不啟動服務。需先核對材料，這次結果不替代套用所需的草稿檢查。"
        case .format: "核心會正規化設定，省略或改變部分表達；請查看實際差異。原來源保留，採用將建立新草稿。"
        case .merge: "來源 path 按字典排序；scalar 保留先值，array 追加。核心可能內嵌材料，僅使用明確選取的公開副本。"
        case .schema: "固定核心生成完整 JSON schema；不代表已驗證每個欄位的執行行為。"
        case .ruleCompile: "編譯為 SRS；核心會依使用的欄位降低輸出版本。"
        case .ruleConvert: "原生支援 adguard 輸入轉為 SRS；部分結果無法 decompile。"
        case .ruleDecompile: "將 SRS 轉為原生 JSON；AdGuardDomain 等不支援內容會按核心回錯。"
        case .ruleFormat: "核心正規化規則集；原來源保留。寫入選項只修改本次工作副本。"
        case .ruleMatch: "本機匹配 IP／domain；匹配列在 stderr。執行成功仍可能是 0 匹配。"
        case .ruleMerge: "來源 path 按字典排序，規則陣列追加並採最高原生版本。"
        case .ruleUpgrade: "僅依核心支援轉換 v1；其他版本可回覆 already up-to-date，並非任意版本升級。"
        case .rand: "原始格式保留 bytes；hex／base64 是含換行文字。另存與 SHA 都依完整 bytes。"
        case .uuid: "核心產生 UUID v4；每次結果獨立。"
        default: "此工具會產生私密材料，需由使用者在 App 內明確確認。預設遮罩，只能由使用者顯示或另存；不寫入一般記錄。"
        }
    }
}

package struct NativeToolInput: Codable, Sendable, Equatable {
    package let path: String, origin: String, role: String
    package let byteCount: Int, sha256: String
    package let originByteCount: Int?, originSHA256: String?
    package init(path: String, origin: String, role: String, bytes: Data, originalBytes: Data? = nil) {
        self.path = path; self.origin = origin; self.role = role
        byteCount = bytes.count; sha256 = NativeWire.digest(bytes)
        originByteCount = originalBytes?.count; originSHA256 = originalBytes.map(NativeWire.digest)
    }
}
package struct NativeToolInvocation: Codable, Sendable, Equatable {
    package var jobID: UUID = UUID()
    package let kind: NativeToolKind, directory: NativeDirectoryPin
    package var revision: NativeRuntimeRevision?
    package var sourceBase: String = "明確選取的副本"
    package var inputs: [NativeToolInput] = []
    package var ownedLocations:[String] = []
    package var configFiles: [String] = [], configDirectories: [String] = []
    package var writeCopy = false, schemaFile = false
    package var matchValue = "", matchFormat = "source", convertType = "adguard"
    package var randomLength = 32, randomEncoding = "raw"
    package var serverName = "", months = 1, userConfirmedSensitive = false
    package var userConfirmedMaterials = false
    package var fingerprint: String { NativeWire.digest((try? NativeWire.canonical(self)) ?? Data()) }
    package init(kind: NativeToolKind, directory: NativeDirectoryPin) { self.kind = kind; self.directory = directory }
}
package struct NativeToolRequest: Codable, Sendable {
    package let sessionID: UUID
    package var id: UUID = UUID(), command: String, jobID: UUID?
    package var invocation: NativeToolInvocation?, invocationDigest: String?, metadataDigest: String?
    package var invocationBytes:Int?
    package var generation: UUID?
    package var closeOperationID:UUID?, closeDigest:String?
    package var path: String?, offset = 0, data: Data?
    package init(_ command: String, sessionID: UUID) { self.command = command; self.sessionID = sessionID }
}
package struct NativeToolOutput: Codable, Sendable, Equatable, Identifiable {
    package let id: String, role: String, byteCount: Int, sha256: String?
    package let binary: Bool
    package var complete = true
}
package struct NativeToolProcessReceipt: Codable, Sendable {
    package var pid: Int32?, exit: Int32?, signal: Bool = false, reaped = false
    package var coreSHA256: String, coreCDHash: String, coreVersion: String, coreBuild: String
    package var argv: [String] = [], cwd = "", started: Double?, finished: Double?
    package var stdoutBytes = 0, stderrBytes = 0, cancelled = false
}
package struct NativeToolResult: Codable, Sendable {
    package let jobID: UUID, invocationDigest: String, kind: NativeToolKind
    package var stage = "receiving", code: String?, message: String?
    package var inputs: [NativeToolInput] = [], revision: NativeRuntimeRevision?, sourceBase = ""
    package var outputs: [NativeToolOutput] = [], process: NativeToolProcessReceipt?
    package var directory: NativeDirectoryPin
    package var mock = false, sensitive = false, childrenJoined = false
    package var matches: Int?
    package var completed: Bool { ["completed", "failed", "cancelled", "rejected"].contains(stage) }
}
package struct NativeToolReply: Codable, Sendable {
    package let sessionID: UUID, id: UUID
    package var jobID: UUID?, result: NativeToolResult?, code: String?, message: String?
    package var generation: UUID?
    package var offset = 0, nextOffset = 0, data: Data?, complete = false, childrenJoined = false
    package var metadataBytes: Int?, metadataSHA256: String?
    package var successful: Bool { code == nil }
    package func withID(_ value:UUID) -> Self {
        var result=Self(sessionID:sessionID,id:value);result.jobID=jobID;result.code=code;result.message=message;result.complete=complete;result.childrenJoined=childrenJoined
        return result
    }
}
package enum NativeToolLimits {
    package static let page = 32 * 1024, input = 32 * 1024 * 1024
    package static let totalInput = 64 * 1024 * 1024, output = 32 * 1024 * 1024
    package static let metadata = 2 * 1024 * 1024, reservedInputs = 256 * 1024 * 1024
    package static let concurrentProcesses = 2
    package static func relative(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 2048 && !value.hasPrefix("/") && !value.contains("\\")
            && !value.contains("\0") && value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
