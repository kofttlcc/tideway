import Foundation
import Darwin
import Security
import CryptoKit
import ProcessIdentityBridge

/// A read-only kernel/code observation, not authorization to change networking.
/// Retains a task-name right (not a task-control/debugging right); revalidation
/// binds the audit token including execution generation, not merely the PID.
public final class ProcessExecutionObservation:@unchecked Sendable {
    public struct LoopbackListener:Hashable,Sendable {
        public enum Transport:Sendable {case tcp,udp}
        public let port:UInt16,ipv6:Bool,transport:Transport
        public init(port:UInt16,ipv6:Bool=false,transport:Transport = .tcp) {self.port=port;self.ipv6=ipv6;self.transport=transport}
    }
    public let identity:WorkerIdentity
    public let uid:UInt32,euid:UInt32,gid:UInt32,egid:UInt32,executionVersion:UInt32
    public let executableURL:URL,cdhash:String
    private struct CodeCheckKey:Equatable {let pid:Int32,startedAt:UInt64,execVersion:UInt32,bootID:String}
    private let handle:OpaquePointer,code:SecCode,requirement:SecRequirement
    private let lock=NSLock()
    private var lastCodeCheckNsec:UInt64=0,lastCodeCheckKey:CodeCheckKey?
    private init(handle:OpaquePointer,snapshot:XPProcessSnapshot,bootID:String,executable:URL,digest:String,cdhash:String,code:SecCode,requirement:SecRequirement,startedAt:UInt64,initialCodeCheckNsec:UInt64=0) {
        self.handle=handle;self.code=code;self.requirement=requirement
        uid=snapshot.uid;euid=snapshot.euid;gid=snapshot.gid;egid=snapshot.egid;executionVersion=snapshot.execution_version
        executableURL=executable;self.cdhash=cdhash
        identity=WorkerIdentity(pid:snapshot.pid,startedAt:startedAt,executableDigest:digest,bootID:bootID)
        if initialCodeCheckNsec>0 {
            lastCodeCheckNsec=initialCodeCheckNsec
            lastCodeCheckKey=CodeCheckKey(pid:snapshot.pid,startedAt:startedAt,execVersion:snapshot.execution_version,bootID:bootID)
        }
    }
    deinit {xp_process_close(handle)}
    public static func bootID() throws ->String {
        var bytes=[CChar](repeating:0,count:128),size=bytes.count
        guard sysctlbyname("kern.bootsessionuuid",&bytes,&size,nil,0)==0,size>1,size<=bytes.count,bytes[size-1]==0 else {throw TidewayError.unavailable("kernel boot identity")}
        let value=String(decoding:bytes.prefix(size-1).map {UInt8(bitPattern:$0)},as:UTF8.self)
        guard let uuid=UUID(uuidString:value) else {throw TidewayError.invalid("kernel boot identity format")}
        return uuid.uuidString.lowercased()
    }
    /// All expectations are service-owned policy, never request fields. SHA256
    /// and CDHash must be a trusted pair from the same packaged executable, not
    /// freshly collected through a mutable path in two separate operations.
    /// Diagnostics may use ad-hoc pins; production additionally requires Apple
    /// Team/identifier, a trusted manifest and protected executable paths.
    public static func observe(pid:Int32,expectedUID:UInt32,expectedExecutable:URL,expectedSHA256:String,expectedCDHash:String,expectedRequirement:String) throws ->ProcessExecutionObservation {
        guard pid>0,expectedUID != UInt32.max,expectedExecutable.isFileURL,expectedExecutable.path.hasPrefix("/"),
              expectedSHA256.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
              expectedCDHash.range(of:"^[0-9a-f]{40}$",options:.regularExpression) != nil else {throw TidewayError.invalid("process observation expectation")}
        let pinnedRequirement=try PeerRequirement.binding(expectedRequirement,toCDHash:expectedCDHash)
        var compiled:SecRequirement?
        guard SecRequirementCreateWithString(pinnedRequirement as CFString,[],&compiled)==errSecSuccess,let compiled else {throw TidewayError.invalid("process requirement")}
        let boot=try bootID()
        var snapshot=XPProcessSnapshot(),posix:Int32=0,mach:Int32=0
        guard let handle=xp_process_open(pid,&snapshot,&posix,&mach) else {throw TidewayError.unavailable("process kernel observation (POSIX \(posix), Mach \(mach))")}
        var transferred=false;defer {if !transferred {xp_process_close(handle)}}
        guard snapshot.uid==expectedUID,snapshot.euid==expectedUID else {throw TidewayError.invalid("process UID mismatch")}
        let path=withUnsafeBytes(of:snapshot.executable_path) {String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}
        let executable=URL(fileURLWithPath:path)
        guard executable.standardizedFileURL==expectedExecutable.standardizedFileURL else {throw TidewayError.invalid("process executable path mismatch")}
        let token=withUnsafeBytes(of:snapshot.audit_token) {Data($0)}
        var code:SecCode?
        guard SecCodeCopyGuestWithAttributes(nil,[kSecGuestAttributeAudit as String:token] as CFDictionary,[],&code)==errSecSuccess,let code,
              SecCodeCheckValidity(code,[],compiled)==errSecSuccess else {throw TidewayError.invalid("audit-bound running code signature")}
        var information:CFDictionary?,staticCode:SecStaticCode?
        guard SecCodeCopyStaticCode(code,[],&staticCode)==errSecSuccess,let staticCode,
              SecCodeCopySigningInformation(staticCode,SecCSFlags(rawValue:kSecCSSigningInformation),&information)==errSecSuccess,
              let values=information as? [String:Any],let unique=values[kSecCodeInfoUnique as String] as? Data,unique.count==20,
              let signedPath=values[kSecCodeInfoMainExecutable as String] as? URL,signedPath.standardizedFileURL==executable.standardizedFileURL else {throw TidewayError.invalid("running code origin")}
        let cdhash=unique.map {String(format:"%02x",$0)}.joined()
        guard cdhash==expectedCDHash else {throw TidewayError.invalid("process loaded code pin mismatch")}
        // Bind on-disk validation to the exact *loaded* code directory even if
        // the caller's policy also accepts other versions from the same team.
        let bound=try PeerRequirement.binding(expectedRequirement,toCDHash:cdhash)
        var diskRequirement:SecRequirement?
        guard SecRequirementCreateWithString(bound as CFString,[],&diskRequirement)==errSecSuccess,let diskRequirement,
              SecCodeCheckValidity(code,[],diskRequirement)==errSecSuccess,
              SecStaticCodeCheckValidity(staticCode,SecCSFlags(rawValue:kSecCSStrictValidate),diskRequirement)==errSecSuccess else {throw TidewayError.invalid("running code differs from disk signature")}
        let digest=try fileDigest(executable)
        guard digest==expectedSHA256 else {throw TidewayError.invalid("process executable digest mismatch")}
        let (seconds,overflow)=snapshot.start_seconds.multipliedReportingOverflow(by:1_000_000)
        let (startedAt,microOverflow)=seconds.addingReportingOverflow(snapshot.start_microseconds)
        guard !overflow,!microOverflow,startedAt>0,xp_process_recheck(handle,&posix,&mach)==0,try bootID()==boot,
              SecCodeCheckValidity(code,[],compiled)==errSecSuccess else {throw TidewayError.conflict("process changed during observation")}
        let result=ProcessExecutionObservation(handle:handle,snapshot:snapshot,bootID:boot,executable:executable,digest:digest,cdhash:cdhash,code:code,requirement:compiled,startedAt:startedAt,initialCodeCheckNsec:clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW))
        transferred=true;return result
    }
    public static func preflightPeer(pid:Int32,expectedUID:UInt32,expectedExecutable:URL) throws {
        guard pid>0,expectedUID != UInt32.max,expectedExecutable.isFileURL,expectedExecutable.path.hasPrefix("/") else {
            throw TidewayError.invalid("process observation expectation")
        }
        var snapshot=XPProcessSnapshot(),posix:Int32=0,mach:Int32=0
        guard let handle=xp_process_open(pid,&snapshot,&posix,&mach) else {
            throw TidewayError.unavailable("process kernel observation (POSIX \(posix), Mach \(mach))")
        }
        defer {xp_process_close(handle)}
        guard snapshot.uid==expectedUID,snapshot.euid==expectedUID else {
            throw TidewayError.invalid("process UID mismatch")
        }
        let path=withUnsafeBytes(of:snapshot.executable_path) {String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}
        let executable=URL(fileURLWithPath:path)
        guard executable.standardizedFileURL==expectedExecutable.standardizedFileURL else {
            throw TidewayError.invalid("process executable path mismatch")
        }
    }
    public func revalidate() throws {
        try revalidate(maxCodeCheckAgeSeconds:0)
    }
    public func revalidate(maxCodeCheckAgeSeconds:TimeInterval) throws {
        try lock.withLock {
            var posix:Int32=0,mach:Int32=0
            guard xp_process_recheck(handle,&posix,&mach)==0,try Self.bootID()==identity.bootID else {
                lastCodeCheckNsec=0;lastCodeCheckKey=nil
                throw TidewayError.conflict("process execution no longer matches")
            }
            let currentKey=CodeCheckKey(pid:identity.pid,startedAt:identity.startedAt,execVersion:executionVersion,bootID:identity.bootID)
            if maxCodeCheckAgeSeconds>0,lastCodeCheckKey==currentKey,lastCodeCheckNsec>0 {
                let now=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
                let maxAgeNsec=UInt64(max(0,maxCodeCheckAgeSeconds)*1_000_000_000.0)
                if now>=lastCodeCheckNsec,(now &- lastCodeCheckNsec)<maxAgeNsec {
                    return
                }
            }
            guard SecCodeCheckValidity(code,[],requirement)==errSecSuccess else {
                lastCodeCheckNsec=0;lastCodeCheckKey=nil
                throw TidewayError.conflict("process execution no longer matches")
            }
            lastCodeCheckKey=currentKey
            lastCodeCheckNsec=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        }
    }
    /// Lightweight per-message check for an already-accepted bound XPC connection.
    /// Confirms kernel PID, execution_version, audit token, executable path, and bootID
    /// without re-running expensive SecCodeCheckValidity on every message.
    public func revalidateForBoundConnection() throws {
        try lock.withLock {
            var posix:Int32=0,mach:Int32=0
            guard xp_process_recheck(handle,&posix,&mach)==0,
                  try Self.bootID()==identity.bootID else {throw TidewayError.conflict("process execution no longer matches")}
        }
    }
    /// Confirms the observed execution has matching listening/bound sockets.
    /// Does not establish exclusive ownership, loaded config or protocol health.
    public func verifyLoopbackListeners(_ listeners:[LoopbackListener],deadline:UInt64?=nil)throws {
        guard !listeners.isEmpty,listeners.count<=16,Set(listeners).count==listeners.count,listeners.allSatisfy({$0.port>0}) else {throw TidewayError.invalid("process listener expectations")}
        try lock.withLock {
            var posix:Int32=0,mach:Int32=0
            let now=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW),end=deadline ?? now.addingReportingOverflow(5_000_000_000).partialValue
            guard now>0,now<end else {throw TidewayError.timeout}
            let expected=listeners.map {XPLoopbackListener(port:$0.port,ipv6:$0.ipv6 ? 1:0,udp:$0.transport == .udp ? 1:0)}
            guard SecCodeCheckValidity(code,[],requirement)==errSecSuccess,
                  xp_process_check_listeners(handle,expected,UInt32(expected.count),end,&posix,&mach)==0,
                  try Self.bootID()==identity.bootID,SecCodeCheckValidity(code,[],requirement)==errSecSuccess else {throw TidewayError.unavailable("observed process listener mismatch (POSIX \(posix), Mach \(mach))")}
            guard clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)<end else {throw TidewayError.timeout}
        }
    }
    private static func fileDigest(_ url:URL) throws ->String {
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else {throw TidewayError.unavailable("process executable open")};defer {close(fd)}
        var before=stat(),after=stat(),named=stat()
        guard fstat(fd,&before)==0,before.st_mode&S_IFMT==S_IFREG,before.st_nlink==1,before.st_size>0,before.st_size<=256*1024*1024 else {throw TidewayError.invalid("process executable file shape")}
        var hasher=SHA256(),buffer=[UInt8](repeating:0,count:65536),total:Int64=0
        while true {
            let count=read(fd,&buffer,buffer.count)
            if count<0 && errno==EINTR {continue}
            guard count>=0 else {throw TidewayError.unavailable("process executable read")}
            if count==0 {break}
            total+=Int64(count);guard total<=before.st_size else {throw TidewayError.conflict("process executable grew")}
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: count))
            }
        }
        guard total==before.st_size,fstat(fd,&after)==0,lstat(url.path,&named)==0,
              before.st_dev==after.st_dev,before.st_ino==after.st_ino,before.st_size==after.st_size,
              before.st_mtimespec.tv_sec==after.st_mtimespec.tv_sec,before.st_mtimespec.tv_nsec==after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec==after.st_ctimespec.tv_sec,before.st_ctimespec.tv_nsec==after.st_ctimespec.tv_nsec,
              named.st_dev==before.st_dev,named.st_ino==before.st_ino,named.st_mode&S_IFMT==S_IFREG else {throw TidewayError.conflict("process executable changed during read")}
        return hasher.finalize().map {String(format:"%02x",$0)}.joined()
    }
}
