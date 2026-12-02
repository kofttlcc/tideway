import Foundation
import Darwin

package struct NativePortableBlob: Codable, Sendable {
    package let id: UUID
    package let bytes: Data
    package init(id: UUID, bytes: Data){self.id=id;self.bytes=bytes}
}
package struct NativePortableRevision: Codable, Sendable {
    package let id: UUID
    package let source: Data
    package let metadata: Data
    package let commit: Data
    package let blobs: [NativePortableBlob]
    package init(id:UUID,source:Data,metadata:Data,commit:Data,blobs:[NativePortableBlob]) {
        self.id=id;self.source=source;self.metadata=metadata;self.commit=commit;self.blobs=blobs
    }
}
package struct NativePortableDocument: Codable, Sendable {
    package let format: Int
    package let documentID: UUID
    /// Complete successful ancestry, oldest first. No local inode markers.
    package let versions: [NativePortableRevision]
    package init(documentID:UUID,versions:[NativePortableRevision]){format=1;self.documentID=documentID;self.versions=versions}
}
package struct NativePortableRevisionMapping: Codable, Sendable {
    package let originalID: UUID
    package let localID: UUID
    package let revision: UInt64
    package let sourceDigest: String
}
package struct NativePortableReconstruction: Sendable {
    package let documentID: UUID
    package let mappings: [NativePortableRevisionMapping]
}
package struct NativePortableRestoreHooks: Sendable {
    package let beforeRevision: @Sendable (Int) throws -> Void
    package init(beforeRevision:@escaping @Sendable (Int) throws -> Void = {_ in}){self.beforeRevision=beforeRevision}
}

// A restored relative basis is deliberately selected for the new copy. Native
// lexemes remain exact. Allocate enough depth for explicitly consented ../
// references, while every materialized path stays inside this new version.
func portableBasisDepth(_ paths:[String]) throws -> Int {
    var needed=0
    for path in paths {
        var depth=0
        for part in path.split(separator:"/") {
            if part=="."{continue};depth += part==".." ? -1:1;needed=max(needed,-depth)
        }
    }
    guard needed<=64 else{throw NativeStoreFailure.unsafePath("portable relative basis depth")}
    return needed+1
}
func portableDirectory(_ root:StoreDirectory,_ parts:[String]) throws -> StoreDirectory {
    var directory=root
    for part in parts {directory=try directory.directory(part,create:true)}
    return directory
}

package enum NativeDataFileIO {
    package static func read(_ url:URL,maximumBytes:Int? = nil) throws -> Data {
        guard url.isFileURL else{throw NativeStoreFailure.unsafePath("file URL required")}
        let parent=try StoreDirectory.absolute(url.deletingLastPathComponent().path)
        guard let file=try parent.read(url.lastPathComponent,budget:maximumBytes) else{throw NativeStoreFailure.io("missing native data file",ENOENT)}
        return file.data
    }
    package static func writeNew(_ bytes:Data,to url:URL) throws {
        let parent=try StoreDirectory.absolute(url.deletingLastPathComponent().path)
        _=try parent.writeNew(url.lastPathComponent,data:bytes,immutable:false)
    }
    package static func createStage(for destination:URL) throws -> URL {
        let parent=try StoreDirectory.absolute(destination.deletingLastPathComponent().path)
        try parent.component(destination.lastPathComponent)
        var info=stat()
        guard fstatat(parent.fd,destination.lastPathComponent,&info,AT_SYMLINK_NOFOLLOW) != 0,errno==ENOENT else{throw NativeStoreFailure.unsafePath("restore destination already exists")}
        let name=".native-restore-"+UUID().uuidString
        guard mkdirat(parent.fd,name,0o700)==0 else{throw NativeStoreFailure.io("native restore stage",errno)}
        try parent.sync();return destination.deletingLastPathComponent().appendingPathComponent(name,isDirectory:true)
    }
    package static func publishStage(_ stage:URL,to destination:URL) throws {
        guard stage.deletingLastPathComponent()==destination.deletingLastPathComponent(),stage.lastPathComponent.hasPrefix(".native-restore-") else{throw NativeStoreFailure.unsafePath("native restore publication")}
        let parent=try StoreDirectory.absolute(destination.deletingLastPathComponent().path)
        let directory=try parent.directory(stage.lastPathComponent)
        try directory.sync()
        guard renameatx_np(parent.fd,stage.lastPathComponent,parent.fd,destination.lastPathComponent,UInt32(RENAME_EXCL))==0 else{throw NativeStoreFailure.io("native restore destination publication",errno)}
        try parent.sync()
    }
}
