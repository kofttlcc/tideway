import Foundation
import TidewayDaemonCore

/// Pure JSONC resource boundary guard for the root `NativeTUNHelper` daemon.
/// Mirrors `NativeDataAssetInspection.locations` + `NativeRuntimeResources.locations`
/// without pulling in `TidewayNativeDocument`'s full CST editor target.
package enum NativeTUNResourceGuard {
    private static let fileKeys: Set<String> = [
        "path", "ca_path", "certificate_path", "key_path", "client_certificate_path", "client_key_path",
        "root_path", "database_path", "geoip_path", "geosite_path", "binary_path", "executable_path",
        "wrapper_path", "output", "cache_path", "private_key_path", "public_key_path"
    ]
    private static let directoryKeys: Set<String> = [
        "directory", "data_directory", "state_directory", "store_directory", "cache_directory",
        "root_directory", "taildrop_directory", "working_directory"
    ]

    package static func ensureOnlyRemoteURLs(_ bytes: Data) throws {
        let jsonData: Data
        do {
            jsonData = try JSONCDocument(bytes).jsonData()
        } catch {
            throw NativeRuntimeFailure("assetDiscoveryUnavailable", "原生來源尚不能結構化判讀；內容仍保留")
        }
        guard let root = try? JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed]) else {
            throw NativeRuntimeFailure("assetDiscoveryUnavailable", "原生來源尚不能結構化判讀；內容仍保留")
        }

        func hasNonEmptyLocalString(_ value: Any) -> Bool {
            if let s = value as? String {
                return !s.isEmpty && s != "stdin"
            }
            if let arr = value as? [Any] {
                return arr.contains(where: hasNonEmptyLocalString)
            }
            return false
        }

        func reject() throws -> Never {
            throw NativeRuntimeFailure(
                "rootMaterialBridgeRequired",
                "原生本機材料／輸出／程式引用保留；root 不讀寫非受控 caller 路徑"
            )
        }

        func walk(_ node: Any, path: [String], parentObject: [String: Any]?) throws {
            if let dict = node as? [String: Any] {
                for (key, value) in dict {
                    let childPath = path + [key]
                    let siblingType = dict["type"] as? String

                    if childPath == ["log", "output"] && hasNonEmptyLocalString(value) { try reject() }
                    if childPath == ["experimental", "cache_file", "path"] && hasNonEmptyLocalString(value) { try reject() }
                    if (key == "ssm_cache" || key == "cache_path") && hasNonEmptyLocalString(value) { try reject() }

                    // 唯一允許通過的遠端規則集 URL
                    if childPath.count == 4, childPath[0] == "route", childPath[1] == "rule_set",
                       key == "url", siblingType == "remote" {
                        continue
                    }

                    if (key == "netns" || key == "network_namespace" || key == "pid_file") && hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if key.contains("socket") && hasNonEmptyLocalString(value) { try reject() }
                    if siblingType == "tailscale", (key == "state_directory" || key == "taildrop_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if siblingType == "tor", (key == "executable_path" || key == "data_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if (key == "wrapper_path" || key == "wrapper_files"), childPath.contains("openconnect"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if childPath.first == "certificate", (key == "data_directory" || key == "store_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if (directoryKeys.contains(key) || key.hasSuffix("_directory")) && hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    let isHTTPTransportOrDoHPath = key == "path" && (
                        (childPath.count == 4 && childPath[0] == "dns" && childPath[1] == "servers" && ["https", "h3"].contains(siblingType ?? ""))
                        || childPath.dropLast().last == "transport"
                    )
                    if !isHTTPTransportOrDoHPath && (fileKeys.contains(key) || key.hasSuffix("_path")) && hasNonEmptyLocalString(value) {
                        try reject()
                    }

                    try walk(value, path: childPath, parentObject: dict)
                }
            } else if let arr = node as? [Any] {
                for (idx, item) in arr.enumerated() {
                    try walk(item, path: path + [String(idx)], parentObject: nil)
                }
            }
        }

        try walk(root, path: [], parentObject: nil)
    }
}
