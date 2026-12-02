import Foundation

package enum NativeCompositionSigningLayout {
    package struct Layout: Sendable {
        package let id: String, path: String, identifier: String, sha256: String
        package init(id: String, path: String, identifier: String, sha256: String) {
            self.id = id; self.path = path; self.identifier = identifier; self.sha256 = sha256
        }
    }
    package static func map(_ registry: NativeCompatibleRegistry) throws -> [String: Layout] {
        guard registry.formatVersion == 1, !registry.entries.isEmpty else {
            throw NativeRuntimeFailure("signingRegistry", "組合簽署索引版本／大小不符")
        }
        var result = [String: Layout](), identifiers = Set<String>(), paths = Set<String>(), primary: String?
        for entry in registry.entries {
            let version = entry.manifest.coreVersion
            guard version.hasPrefix("1.14."), identifiers.insert(entry.id).inserted else {
                throw NativeRuntimeFailure("signingRegistry", "未核定核心版本或重複組合")
            }
            let hex = "^[0-9a-f]{64}$"
            guard entry.manifest.coreOriginalSHA256.range(of: hex, options: .regularExpression) != nil,
                  entry.manifest.coreSHA256.range(of: hex, options: .regularExpression) != nil,
                  paths.insert(entry.corePath).inserted else {
                throw NativeRuntimeFailure("signingRegistry", "組合精確 SHA 或路徑不符")
            }
            let role: String
            if entry.corePath == "Helpers/NativeCoreWorker" || entry.id == registry.defaultID {
                guard primary == nil, entry.id == registry.defaultID else {
                    throw NativeRuntimeFailure("signingRegistry", "只接受一個預設核心組合")
                }
                primary = entry.id; role = "coreworker"
            } else {
                role = "composition:" + entry.id
            }
            result[role] = .init(id: entry.id, path: "Contents/" + entry.corePath, identifier: "local.tideway.native.coreworker", sha256: entry.manifest.coreSHA256)
        }
        guard primary != nil else { throw NativeRuntimeFailure("signingRegistry", "組合缺少預設核心") }
        return result
    }
}
