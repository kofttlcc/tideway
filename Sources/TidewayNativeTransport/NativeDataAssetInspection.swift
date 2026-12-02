import Foundation
import TidewayNativeDocument

package struct NativeDataAssetLocation: Sendable, Equatable {
    package let pointer: String
    package let value: String
    package let policyID: String
    package let locationRole: String
    package init(pointer: String, value: String, policyID: String, locationRole: String) {
        self.pointer = pointer; self.value = value; self.policyID = policyID; self.locationRole = locationRole
    }
}

package enum NativeDataAssetInspection {
    private struct Entry { let path: [String]; let index: Int }

    private static let fileKeys: Set<String> = [
        "path", "ca_path", "certificate_path", "key_path", "client_certificate_path", "client_key_path",
        "root_path", "database_path", "geoip_path", "geosite_path", "binary_path", "executable_path",
        "wrapper_path", "output", "cache_path", "private_key_path", "public_key_path"
    ]
    private static let directoryKeys: Set<String> = [
        "directory", "data_directory", "state_directory", "store_directory", "cache_directory",
        "root_directory", "taildrop_directory", "working_directory"
    ]
    private static let sensitiveKeys: Set<String> = [
        "password", "passwords", "secret", "shared_secret", "token", "auth_token", "access_token",
        "bearer", "client_secret", "private_key", "private_key_path", "pre_shared_key", "uuid",
        "key_pem", "certificate_pem", "key", "public_key", "short_id", "alter_id"
    ]

    package static func locations(_ bytes: Data) throws -> [NativeDataAssetLocation] {
        guard let document = NativeDocumentParser.parse(.init(bytes)).document else {
            throw NativeRuntimeFailure("assetDiscoveryUnavailable", "原生來源尚不能結構化判讀；內容仍保留")
        }
        var entries: [Entry] = []
        func walk(_ index: Int, _ path: [String]) {
            entries.append(.init(path: path, index: index))
            let node = document.nodes[index]
            if node.kind == .object {
                for id in node.memberIndices {
                    let member = document.members[id]
                    if let key = member.key.scalarProjection {
                        walk(member.valueNodeIndex, path + [key])
                    }
                }
            } else if node.kind == .array {
                for (offset, child) in node.childIndices.enumerated() {
                    walk(child, path + [String(offset)])
                }
            }
        }
        walk(document.rootIndex, [])

        func siblingType(for path: [String]) -> String? {
            guard path.count >= 2 else { return nil }
            let target = Array(path.dropLast()) + ["type"]
            guard let found = entries.first(where: { $0.path == target }),
                  document.nodes[found.index].kind == .string else { return nil }
            return try? JSONDecoder().decode(String.self, from: document.source.data(in: document.nodes[found.index].span))
        }

        var result: [NativeDataAssetLocation] = []
        func appendString(_ entry: Entry, policyID: String, role: String) throws {
            let node = document.nodes[entry.index]
            if node.kind == .array {
                for (offset, child) in node.childIndices.enumerated() {
                    try appendString(.init(path: entry.path + [String(offset)], index: child), policyID: policyID, role: role)
                }
                return
            }
            guard node.kind == .string else { return }
            let value = try JSONDecoder().decode(String.self, from: document.source.data(in: node.span))
            guard !value.isEmpty, value != "stdin" else { return }
            let pointer = "/" + entry.path.map {
                $0.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
            }.joined(separator: "/")
            result.append(.init(pointer: pointer, value: value, policyID: policyID, locationRole: role))
        }

        for entry in entries {
            guard let last = entry.path.last else { continue }
            if entry.path == ["log", "output"] {
                try appendString(entry, policyID: "log-output", role: "file")
                continue
            }
            if entry.path == ["experimental", "cache_file", "path"] {
                try appendString(entry, policyID: "cache-file", role: "file")
                continue
            }
            if last == "ssm_cache" || last == "cache_path" {
                try appendString(entry, policyID: "service-ssm-cache", role: "file")
                continue
            }
            if entry.path.count == 4, entry.path[0] == "route", entry.path[1] == "rule_set",
               last == "url", siblingType(for: entry.path) == "remote" {
                try appendString(entry, policyID: "native-remote-rule-set-url", role: "remoteURL")
                continue
            }
            if last == "netns" || last == "network_namespace" || last == "pid_file" {
                try appendString(entry, policyID: "network-namespace-pid-file", role: "namespaceLocation")
                continue
            }
            if last.contains("socket") {
                try appendString(entry, policyID: "native-socket-\(last)", role: "socketPath")
                continue
            }
            let typeName = siblingType(for: entry.path)
            if typeName == "tailscale" && last == "state_directory" {
                try appendString(entry, policyID: "tailscale-state", role: "directory")
                continue
            }
            if typeName == "tailscale" && last == "taildrop_directory" {
                try appendString(entry, policyID: "tailscale-taildrop", role: "directory")
                continue
            }
            if typeName == "tor" && last == "executable_path" {
                try appendString(entry, policyID: "tor-executable", role: "file")
                continue
            }
            if typeName == "tor" && last == "data_directory" {
                try appendString(entry, policyID: "tor-directory", role: "directory")
                continue
            }
            if (last == "wrapper_path" || last == "wrapper_files") && entry.path.contains("openconnect") {
                try appendString(entry, policyID: "openconnect-wrapper-files", role: "file")
                continue
            }
            if entry.path.first == "certificate" && (last == "data_directory" || last == "store_directory") {
                try appendString(entry, policyID: "certificate-data-directory", role: "directory")
                continue
            }
            if directoryKeys.contains(last) || last.hasSuffix("_directory") {
                try appendString(entry, policyID: "native-asset-\(last)", role: "directory")
                continue
            }
            if last == "path",
               (entry.path.count == 4 && entry.path[0] == "dns" && entry.path[1] == "servers" && ["https", "h3"].contains(typeName ?? ""))
                || entry.path.dropLast().last == "transport" {
                continue
            }
            if fileKeys.contains(last) || last.hasSuffix("_path") {
                try appendString(entry, policyID: "native-asset-\(last)", role: "file")
            }
        }
        return result
    }

    package static func sensitivePointers(_ bytes: Data) -> [String] {
        guard let document = NativeDocumentParser.parse(.init(bytes)).document else { return [] }
        var pointers: [String] = []
        func walk(_ index: Int, _ path: [String]) {
            let node = document.nodes[index]
            if node.kind == .object {
                for id in node.memberIndices {
                    let member = document.members[id]
                    guard let key = member.key.scalarProjection else { continue }
                    let childPath = path + [key]
                    let child = document.nodes[member.valueNodeIndex]
                    if sensitiveKeys.contains(key.lowercased()) {
                        let nonEmpty: Bool
                        switch child.kind {
                        case .string:
                            nonEmpty = ((try? JSONDecoder().decode(String.self, from: document.source.data(in: child.span)))?.isEmpty == false)
                        case .array:
                            nonEmpty = !child.childIndices.isEmpty
                        case .object:
                            nonEmpty = !child.memberIndices.isEmpty
                        default:
                            nonEmpty = false
                        }
                        if nonEmpty {
                            let pointer = "/" + childPath.map {
                                $0.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
                            }.joined(separator: "/")
                            pointers.append(pointer)
                        }
                    }
                    walk(member.valueNodeIndex, childPath)
                }
            } else if node.kind == .array {
                for (offset, child) in node.childIndices.enumerated() {
                    walk(child, path + [String(offset)])
                }
            }
        }
        walk(document.rootIndex, [])
        return pointers
    }
}

package enum NativeToolPreflight {
    package struct Result: Sendable {
        package let sensitive: Bool
        package let references: [NativeDataAssetLocation]
        package let sensitivePointers: [String]
    }

    package static func inspect(_ bytes: Data, kind: NativeToolKind) throws -> Result {
        if !kind.needsInput {
            return Result(sensitive: kind.sensitive, references: [], sensitivePointers: [])
        }
        if let doc = NativeDocumentParser.parse(.init(bytes)).document, doc.nodes[doc.rootIndex].kind == .object {
            let locations = try NativeDataAssetInspection.locations(bytes)
            let sensitivePointers = NativeDataAssetInspection.sensitivePointers(bytes)
            return Result(sensitive: kind.sensitive || !sensitivePointers.isEmpty,
                          references: locations,
                          sensitivePointers: sensitivePointers)
        }
        // Non-JSON inputs (e.g. SRS binary or AdGuard text) carry no JSON AST asset pointers.
        return Result(sensitive: kind.sensitive, references: [], sensitivePointers: [])
    }

    package static func admit(_ inspection: Result, inputs: [NativeToolInput], userConfirmed: Bool, ownedLocations: [String] = []) throws {
        let localRefs = inspection.references.filter { $0.locationRole != "remoteURL" }
        guard !(!localRefs.isEmpty && !userConfirmed && inputs.filter({ $0.role != "configuration" && $0.role != "source" }).isEmpty && ownedLocations.isEmpty) else {
            throw NativeRuntimeFailure("humanConfirmationRequired", "配置參照本地檔案／目錄；需使用者在 App 明確確認材料位置，工具尚未啟動。")
        }
        for ref in localRefs {
            if NativeProductAssetSecurity.protectedRole(ref.pointer) != nil {
                guard userConfirmed else {
                    throw NativeRuntimeFailure("humanConfirmationRequired", "配置包含受保護敏感材料引用：" + ref.pointer)
                }
            }
        }
    }
}
