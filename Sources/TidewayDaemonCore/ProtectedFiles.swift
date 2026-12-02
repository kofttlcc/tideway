import Foundation
import Darwin
import CryptoKit

/// Internal building block. Production callers choose owner 0 and fixed paths;
/// isolated checks may use their own UID. No IPC or environment selects policy.
package final class ProtectedDirectory {
    private struct Part {let fd:Int32,name:String,device:dev_t,inode:ino_t}
    private let parts:[Part]
    package let url:URL,owner:UInt32
    package var fd:Int32 {parts.last!.fd}
    package init(url:URL,owner:UInt32)throws {
        guard url.isFileURL,url.host==nil || url.host=="",url.query==nil,url.fragment==nil,
              url.path.hasPrefix("/"),!url.path.contains("//"),url.path.utf8.count<=4096,owner != UInt32.max else {throw TidewayError.invalid("protected directory path")}
        let names=url.path.split(separator:"/",omittingEmptySubsequences:true).map(String.init)
        guard names.count<=32,names.allSatisfy({$0 != "." && $0 != ".." && !$0.utf8.contains(0)}) else {throw TidewayError.invalid("protected directory components")}
        var opened:[Part]=[],adopted=false
        defer {if !adopted {for part in opened {close(part.fd)}}}
        let root=open("/",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard root>=0 else {throw TidewayError.unavailable("protected root open")}
        var info=stat()
        guard fstat(root,&info)==0 else {close(root);throw TidewayError.unavailable("protected root stat")}
        opened.append(Part(fd:root,name:"/",device:info.st_dev,inode:info.st_ino))
        try Self.validate(root,info:info,owner:owner,directory:true)
        for name in names {
            let child=openat(opened.last!.fd,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
            guard child>=0 else {throw TidewayError.unavailable("protected directory open: \(name) errno \(errno)")}
            guard fstat(child,&info)==0 else {close(child);throw TidewayError.unavailable("protected directory stat")}
            opened.append(Part(fd:child,name:name,device:info.st_dev,inode:info.st_ino))
            try Self.validate(child,info:info,owner:owner,directory:true)
        }
        guard info.st_uid==owner else {throw TidewayError.invalid("protected leaf directory owner")}
        try Self.revalidate(parts:opened,owner:owner)
        self.parts=opened;self.url=url;self.owner=owner;adopted=true
    }
    deinit {for part in parts {close(part.fd)}}
    package func revalidate()throws {try Self.revalidate(parts:parts,owner:owner)}
    private static func revalidate(parts:[Part],owner:UInt32)throws {
        for (index,part) in parts.enumerated() {
            var info=stat(),named=stat()
            guard fstat(part.fd,&info)==0,info.st_dev==part.device,info.st_ino==part.inode else {throw TidewayError.conflict("protected directory identity changed")}
            try Self.validate(part.fd,info:info,owner:owner,directory:true)
            let result=index==0 ? lstat("/",&named):fstatat(parts[index-1].fd,part.name,&named,AT_SYMLINK_NOFOLLOW)
            guard result==0,named.st_dev==part.device,named.st_ino==part.inode,named.st_mode&S_IFMT==S_IFDIR else {throw TidewayError.conflict("protected directory namespace changed")}
        }
    }
    package static func validate(_ fd:Int32,info:stat,owner:UInt32,directory:Bool)throws {
        guard info.st_mode&S_IFMT==(directory ? S_IFDIR:S_IFREG),
              info.st_uid==owner || directory && info.st_uid==0,
              info.st_mode&0o022==0,info.st_mode&0o6000==0 else {throw TidewayError.invalid("protected file type owner or mode")}
        guard let security=filesec_init() else {throw TidewayError.unavailable("protected file security allocation")}
        defer {filesec_free(security)}
        var snapshot=stat(),present:Int32=0
        guard fstatx_np(fd,&snapshot,security)==0,
              snapshot.st_dev==info.st_dev,snapshot.st_ino==info.st_ino,
              snapshot.st_uid==info.st_uid,snapshot.st_gid==info.st_gid,snapshot.st_mode==info.st_mode,
              snapshot.st_ctimespec.tv_sec==info.st_ctimespec.tv_sec,snapshot.st_ctimespec.tv_nsec==info.st_ctimespec.tv_nsec,
              filesec_query_property(security,FILESEC_ACL,&present)==0 else {throw TidewayError.unavailable("protected file security read or change")}
        // Successful fstatx plus an absent property proves no extended ACL.
        // acl_get_fd_np alone returns ENOENT for that ordinary state.
        if present==0 {return}
        var value:acl_t?
        guard filesec_get_property(security,FILESEC_ACL,&value)==0,let acl=value,
              UInt(bitPattern:acl)>1 else {throw TidewayError.unavailable("protected file ACL read")}
        defer {acl_free(UnsafeMutableRawPointer(acl))}
        // Darwin acl_valid_fd_np is an ENOTSUP stub, not a validator.
        guard acl_valid(acl)==0 else {throw TidewayError.invalid("protected file ACL invalid")}
        let forbidden=[ACL_WRITE_DATA,ACL_APPEND_DATA,ACL_DELETE,ACL_DELETE_CHILD,ACL_WRITE_ATTRIBUTES,ACL_WRITE_EXTATTRIBUTES,ACL_WRITE_SECURITY,ACL_CHANGE_OWNER].reduce(UInt64(0)) {$0 | UInt64($1.rawValue)}
        for index in 0...128 {
            var entry:acl_entry_t?
            errno=0
            let result=acl_get_entry(acl,Int32(index),&entry)
            // Darwin returns zero for success; EINVAL ends a valid ACL's list.
            if result != 0 {guard errno==EINVAL else {throw TidewayError.unavailable("protected ACL enumeration")};return}
            guard index<128,let entry else {throw TidewayError.invalid("protected ACL limit")}
            var tag=ACL_UNDEFINED_TAG,mask:acl_permset_mask_t=0
            guard acl_get_tag_type(entry,&tag)==0,acl_get_permset_mask_np(entry,&mask)==0,
                  tag==ACL_EXTENDED_ALLOW || tag==ACL_EXTENDED_DENY else {throw TidewayError.invalid("protected ACL entry")}
            if tag==ACL_EXTENDED_ALLOW,mask&forbidden != 0 {throw TidewayError.invalid("protected ACL grants mutation")}
        }
        throw TidewayError.invalid("protected ACL enumeration limit")
    }
}

package final class ProtectedRegularFile {
    private let directory:ProtectedDirectory,fd:Int32,initial:stat
    package let url:URL
    package init(directory:ProtectedDirectory,name:String,maximumBytes:Int64,executable:Bool=false)throws {
        guard !name.isEmpty,name != ".",name != "..",!name.contains("/"),!name.utf8.contains(0),maximumBytes>0 else {throw TidewayError.invalid("protected file name")}
        try directory.revalidate()
        let descriptor=openat(directory.fd,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard descriptor>=0 else {throw TidewayError.unavailable("protected file open")}
        var adopted=false;defer {if !adopted {close(descriptor)}}
        var info=stat()
        guard fstat(descriptor,&info)==0,info.st_size>0,info.st_size<=maximumBytes,info.st_nlink==1,
              !executable || info.st_mode&S_IXUSR != 0 else {throw TidewayError.invalid("protected file size links or execution mode")}
        try ProtectedDirectory.validate(descriptor,info:info,owner:directory.owner,directory:false)
        try Self.revalidate(directory:directory,fd:descriptor,initial:info,name:name)
        self.directory=directory;self.fd=descriptor;self.initial=info;self.url=directory.url.appendingPathComponent(name);adopted=true
    }
    deinit {close(fd)}
    package func revalidate()throws {try Self.revalidate(directory:directory,fd:fd,initial:initial,name:url.lastPathComponent)}
    private static func revalidate(directory:ProtectedDirectory,fd:Int32,initial:stat,name:String)throws {
        try directory.revalidate()
        var info=stat(),named=stat()
        guard fstat(fd,&info)==0,fstatat(directory.fd,name,&named,AT_SYMLINK_NOFOLLOW)==0,
              named.st_dev==initial.st_dev,named.st_ino==initial.st_ino,named.st_mode&S_IFMT==S_IFREG,
              info.st_dev==initial.st_dev,info.st_ino==initial.st_ino,info.st_nlink==1,info.st_size==initial.st_size,
              info.st_mtimespec.tv_sec==initial.st_mtimespec.tv_sec,info.st_mtimespec.tv_nsec==initial.st_mtimespec.tv_nsec,
              info.st_ctimespec.tv_sec==initial.st_ctimespec.tv_sec,info.st_ctimespec.tv_nsec==initial.st_ctimespec.tv_nsec else {throw TidewayError.conflict("protected file changed")}
        try ProtectedDirectory.validate(fd,info:info,owner:directory.owner,directory:false)
    }
    package func data()throws->Data {
        var result=Data()
        try readChunks {result.append($0)}
        return result
    }
    package func digest()throws->String {
        var hasher=SHA256();try readChunks {hasher.update(data:$0)}
        return hasher.finalize().map {String(format:"%02x",$0)}.joined()
    }
    private func readChunks(_ receive:(Data)->Void)throws {
        try revalidate()
        var offset:Int64=0,buffer=[UInt8](repeating:0,count:65536)
        while offset<initial.st_size {
            let count=pread(fd,&buffer,min(buffer.count,Int(initial.st_size-offset)),off_t(offset))
            if count<0 && errno==EINTR {continue}
            guard count>0 else {throw TidewayError.unavailable("protected file short read")}
            offset+=Int64(count);receive(Data(buffer.prefix(count)))
        }
        try revalidate()
    }
}
