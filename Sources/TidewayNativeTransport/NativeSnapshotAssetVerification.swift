import Foundation
import Darwin
import TidewayTUNCore
import TidewayNativeDocument

extension NativeFiles {
    package static func verifyAssets(_ descriptor: NativeSnapshotDescriptor, requireResourceVector: Bool = false, outputObservations: [NativeCoreOutputObservation] = []) throws {
        try verify(descriptor.directory)
        if requireResourceVector, descriptor.resources == nil { throw NativeRuntimeFailure("resourceVectorRequired", "normal owner 要求完整原生 resource vector") }
        if descriptor.resources != nil {
            guard descriptor.assets.isEmpty && (descriptor.coreOutputs ?? []).isEmpty || descriptor.workDirectorySelection != nil else { throw NativeRuntimeFailure("assetAuthorizationRequired", "請明確選取工作目錄與資產") }
            if let base = descriptor.workDirectorySelection {
                guard base.path == descriptor.directory.path, base.identity.device == descriptor.directory.device,
                      base.identity.inode == descriptor.directory.inode else { throw NativeRuntimeFailure("assetChanged", "明確資產基準與工作目錄不同") }
                _ = try NativeWorkDirectorySelection.retainedSelection(base)
                for asset in descriptor.assets {
                    guard let confirmed = asset.confirmation else { throw NativeRuntimeFailure("assetAuthorizationRequired", "缺少明確素材確認") }
                    do { try NativeAssetResolver.verifyConfirmed(confirmed, nativePath: asset.relativePath, workDirectory: base) }
                    catch { throw NativeRuntimeFailure("assetChanged", "已保存快照與外部材料的身分／bytes 不同：" + (asset.pointer ?? "") + "；原快照保留，請至資料頁重新預覽、確認並保存材料，再 check") }
                }
                for output in descriptor.coreOutputs ?? [] {
                    let path = try JSONDecoder().decode(String.self, from: output.originalLexeme)
                    do { try output.verify(nativePath: path, workDirectory: base, observed: outputObservations.first { $0.authorizationDigest == output.fingerprint }) }
                    catch { throw NativeRuntimeFailure("outputChanged", "輸出目的地／目錄已改變，請重新明確確認：" + output.pointer) }
                }
            }
            return
        }
        for asset in descriptor.assets {
            let parts = asset.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard !asset.relativePath.hasPrefix("/"), !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  ["rule-set", "hosts", "nonsecret-fixture"].contains(asset.role) else { throw NativeRuntimeFailure("assetAuthorizationRequired", "資產需要明確的非秘密讀取責任") }
            var url = URL(fileURLWithPath: descriptor.directory.path)
            for (index, part) in parts.enumerated() {
                url.appendPathComponent(String(part)); var value = stat()
                guard lstat(url.path, &value) == 0, value.st_mode & S_IFMT == (index == parts.count - 1 ? S_IFREG : S_IFDIR) else { throw NativeRuntimeFailure("assetUnavailable", "相對資產不存在或包含連結") }
            }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard size.map(UInt64.init) == asset.byteCount, try digest(url) == asset.sha256 else { throw NativeRuntimeFailure("assetChanged", "相對資產與 check 快照不符") }
        }
    }
}
