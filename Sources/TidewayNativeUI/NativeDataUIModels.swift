import Foundation
import TidewayNativeDocument

package struct NativeDataHistoryRow: Identifiable, Sendable {
    package let id: UUID
    package let revision: UInt64
    package let sourceDigest: String
    package let bytes: Int
    package let assets: Int
    package let displayName: String
}
package struct NativeDataHistoryPreview: Sendable {
    package let id: UUID
    package let revision: UInt64
    package let sourceDigest: String
    package let bytes: Int
    package let assets: Int
    package let nativeBytesChanged: Bool
    package let sidecarChanged: Bool
}
package struct NativePortableWorkspace: Codable, Sendable {
    package let format: Int
    package let document: NativePortableDocument
    package init(document: NativePortableDocument) {
        self.format = 2
        self.document = document
    }
}
struct NativePendingHistoryRestore {
    let version: NativeStoredVersion
    let expected: NativeRevisionToken
    let metadataDigest: NativeDigest
    let basis: NativeStoreBasis
}
struct NativePendingAssetSnapshot {
    let reference: NativeAssetReference
    let selection: NativeWorkDirectorySelection?
    let capability: NativeAssetReadCapability
    let preview: NativeAssetPreview
    let expected: NativeRevisionToken
    let metadataDigest: NativeDigest
}
