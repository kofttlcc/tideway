import Foundation
import TidewayNativeDocument

package struct NativeRuntimeResource: Codable, Equatable, Sendable {
    package let pointer: String, nativePath: String, policyID: String, locationRole: String, disposition: String
    package init(pointer: String, nativePath: String, policyID: String, locationRole: String, disposition: String) {
        self.pointer = pointer; self.nativePath = nativePath; self.policyID = policyID
        self.locationRole = locationRole; self.disposition = disposition
    }
}

package enum NativeRuntimeResources {
    package static func locations(_ bytes: Data) throws -> [NativeRuntimeResource] {
        try NativeDataAssetInspection.locations(bytes).map { item in
            let disposition: String
            if NativeProductAssetSecurity.protectedRole(item.pointer) != nil { disposition = "protectedReference" }
            else if item.locationRole == "remoteURL" { disposition = "coreRemoteURL" }
            else if item.policyID == "log-output" { disposition = "logOutput" }
            else if ["cache-file", "service-ssm-cache"].contains(item.policyID) { disposition = "cacheOutput" }
            else if ["tor-executable", "openconnect-wrapper-files"].contains(item.policyID) { disposition = "executableResponsibility" }
            else if ["tailscale-state", "tailscale-taildrop", "tor-directory", "certificate-data-directory", "network-namespace-pid-file"].contains(item.policyID)
                || ["namespaceLocation", "socketPath"].contains(item.locationRole) { disposition = "platformResponsibility" }
            else { disposition = item.locationRole == "directory" ? "publicDirectory" : "publicFile" }
            return .init(pointer: item.pointer, nativePath: item.value, policyID: item.policyID, locationRole: item.locationRole, disposition: disposition)
        }
    }

    package static func lexeme(_ bytes: Data, pointer: String) throws -> Data {
        guard let document = NativeDocumentParser.parse(.init(bytes)).document else {
            throw NativeRuntimeFailure("assetReferenceUnavailable", "原生資產欄位尚不能解析")
        }
        var index = document.rootIndex
        for token in pointer.split(separator: "/").map({ $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~") }) {
            let node = document.nodes[index]
            if node.kind == .object {
                let candidates = node.memberIndices.filter { document.members[$0].key.scalarProjection == token }
                guard candidates.count == 1 else { throw NativeRuntimeFailure("assetReferenceAmbiguous", "原生資產引用有重複或缺少欄位：" + pointer) }
                index = document.members[candidates[0]].valueNodeIndex
            } else if node.kind == .array, let offset = Int(token), offset >= 0, offset < node.childIndices.count {
                index = node.childIndices[offset]
            } else {
                throw NativeRuntimeFailure("assetReferenceUnavailable", "原生資產引用已改變：" + pointer)
            }
        }
        return try document.source.data(in: document.nodes[index].span)
    }

    package static func verifySource(_ bytes: Data, descriptor: NativeSnapshotDescriptor) throws {
        guard let resources = descriptor.resources else {
            throw NativeRuntimeFailure("resourceVectorRequired", "完整原生 resource vector 缺少；normal owner 拒絕接入")
        }
        guard try locations(bytes) == resources, Set(resources.map(\.pointer)).count == resources.count else {
            throw NativeRuntimeFailure("assetPolicyMismatch", "資產角色與原生結構化解析不符")
        }
        let publicResources = resources.filter { ["publicFile", "publicDirectory"].contains($0.disposition) }
        guard descriptor.assets.count == publicResources.count, Set(descriptor.assets.compactMap(\.pointer)).count == publicResources.count else {
            throw NativeRuntimeFailure("assetAuthorizationRequired", "每個原生公開輸入都需要其明確快照，不能省略")
        }
        let outputs = descriptor.coreOutputs ?? []
        guard outputs.count == resources.filter({ ["logOutput", "cacheOutput"].contains($0.disposition) }).count,
              Set(outputs.map(\.pointer)).count == outputs.count else {
            throw NativeRuntimeFailure("outputAuthorizationRequired", "請在資料頁明確確認每個原生 log／cache 精確目的地")
        }
        for item in resources {
            let token = try lexeme(bytes, pointer: item.pointer)
            switch item.disposition {
            case "publicFile", "publicDirectory":
                guard let asset = descriptor.assets.first(where: { $0.pointer == item.pointer }), let confirmed = asset.confirmation,
                      confirmed.documentID == descriptor.revision.documentID, confirmed.pointer == item.pointer,
                      confirmed.originalLexeme == token, asset.policyID == item.policyID, asset.relativePath == item.nativePath,
                      asset.sha256 == confirmed.snapshotDigest,
                      (item.disposition == "publicDirectory") == (confirmed.directory != nil),
                      confirmed.directory != nil || UInt64(max(0, confirmed.fileIdentity?.size ?? -1)) == asset.byteCount else {
                    throw NativeRuntimeFailure("assetAuthorizationRequired", "引用與已確認快照不符：" + item.pointer)
                }
            case "logOutput", "cacheOutput":
                guard let output = descriptor.coreOutputs?.first(where: { $0.pointer == item.pointer }), output.originalLexeme == token,
                      output.kind == item.disposition, output.documentID == descriptor.revision.documentID else {
                    throw NativeRuntimeFailure("outputAuthorizationRequired", "請明確確認此核心輸出目的地：" + item.pointer)
                }
            case "coreRemoteURL":
                break
            default:
                throw NativeRuntimeFailure("humanResourceResponsibilityRequired", "此原生引用需由你處理其保護材料、執行程式或平台責任；本 App 尚未取得授權：" + item.pointer)
            }
        }
    }
}
