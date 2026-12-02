import Foundation
import Security
import Darwin
import TidewayDaemonCore

package struct NativeTUNPackage:Codable,Sendable {
    package static let service="local.tideway.native.tunhelper"
    package static let plist=service+".plist"
    package static let appID="local.tideway.app.native.development"
    package var format=1
    package let coreSHA256:String,coreCDHash:String,agentSHA256:String,agentCDHash:String,agentIdentifier:String,helperSHA256:String,helperCDHash:String
    package init(
        format: Int = 1,
        coreSHA256: String,
        coreCDHash: String,
        agentSHA256: String,
        agentCDHash: String,
        agentIdentifier: String,
        helperSHA256: String,
        helperCDHash: String
    ) {
        self.format = format
        self.coreSHA256 = coreSHA256
        self.coreCDHash = coreCDHash
        self.agentSHA256 = agentSHA256
        self.agentCDHash = agentCDHash
        self.agentIdentifier = agentIdentifier
        self.helperSHA256 = helperSHA256
        self.helperCDHash = helperCDHash
    }
    package static func team(_ path:URL,identifier:String,expectedTeam:String?=nil)throws->String {
        var code:SecStaticCode?,info:CFDictionary?
        guard SecStaticCodeCreateWithPath(path as CFURL,[],&code)==errSecSuccess,let code,
              SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSStrictValidate),nil)==errSecSuccess,
              SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info)==errSecSuccess,
              let d=info as? [String:Any],d[kSecCodeInfoIdentifier as String] as? String==identifier,
              let team=d[kSecCodeInfoTeamIdentifier as String] as? String,!team.isEmpty,expectedTeam==nil || expectedTeam==team else{throw NativeRuntimeFailure("appleTeamRequired","TUN helper 需要相同 Apple Team 的正式簽署；ad-hoc 候選只供非特權覆核")}
        let requirement=try PeerRequirement.signed(teamID:team,identifier:identifier);var r:SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString,[],&r)==errSecSuccess,let r,SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSStrictValidate),r)==errSecSuccess else{throw NativeRuntimeFailure("appleSignatureRejected","Apple 簽署驗證失敗")}
        return team
    }
    package static func load(_ contents:URL)throws->Self {
        let result=try JSONDecoder().decode(Self.self,from:Data(contentsOf:contents.appendingPathComponent("Resources/NativeTUN.json")))
        let runtime=try NativeRuntimeManifest.load(contents:contents)
        guard result.format==1,result.coreSHA256==runtime.coreSHA256,result.agentIdentifier==runtime.serviceName else{throw NativeRuntimeFailure("tunCompositionMismatch","helper 組合與固定核心不同")}
        return result
    }
    package func authenticate(_ contents:URL)throws->String {
        try authenticateWithPins(contents).team
    }
    private func authenticateWithPins(_ contents:URL)throws->(team:String,pins:[NativeCodePin]) {
        let team=try Self.team(contents.deletingLastPathComponent(),identifier:Self.appID)
        let members=[("Helpers/NativeCoreWorker","local.tideway.native.coreworker",coreSHA256,coreCDHash),("XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",agentIdentifier,agentSHA256,agentCDHash),("Library/LaunchServices/NativeTUNHelper",Self.service,helperSHA256,helperCDHash)]
        var pins:[NativeCodePin]=[]
        for (name,id,sha,cd) in members {let path=contents.appendingPathComponent(name);_ = try Self.team(path,identifier:id,expectedTeam:team);let pin=try NativeCodePin.inspect(path,expectedSHA256:sha);guard pin.cdhash==cd else{throw NativeRuntimeFailure("tunComponentChanged","TUN 元件 CDHash 不符")};pins.append(pin)}
        return (team,pins)
    }
    package func authorization(_ contents:URL)throws->NativeTUNAuthorization {
        if NativeLocalInstallation.isLocalContents(contents) {
            return .init(local:try NativeLocalInstallation.verify(contents:contents),team:nil)
        }
        let (team,pins)=try authenticateWithPins(contents)
        return .init(local:nil,team:team,memberPins:pins)
    }
    package static func rootDirectory()throws->URL {
        guard geteuid()==0 else{throw NativeRuntimeFailure("rootRequired","特權 helper 必須由正式 SMAppService daemon 啟動")}
        let base=URL(fileURLWithPath:"/Library/Application Support")
        _ = try NativeFiles.directory(base)
        var result=base
        for part in ["Tideway","NativeTUN"] {
            result.appendPathComponent(part)
            if mkdir(result.path,0o700) != 0 && errno != EEXIST{throw NativeRuntimeFailure("rootStateUnavailable","root 狀態目錄建立失敗")}
            var value=stat();guard lstat(result.path,&value)==0,value.st_mode&S_IFMT==S_IFDIR,value.st_uid==0,value.st_mode&0o077==0 else{throw NativeRuntimeFailure("rootStateUnsafe","root 狀態目錄存在但身分／權限不符；不覆寫")}
        }
        return result
    }
    package func protectedCore(
        contents: URL,
        root: URL,
        verifiedLocalTrust: NativeLocalInstallation.Trust? = nil
    ) throws -> NativeCodePin {
        if NativeLocalInstallation.isLocalContents(contents) {
            let localTrust: NativeLocalInstallation.Trust?
            if let verifiedLocalTrust {
                localTrust = verifiedLocalTrust
            } else {
                localTrust = try authorization(contents).local
            }
            guard localTrust != nil, root.path == NativeLocalInstallation.state.path else {
                throw NativeRuntimeFailure("localStateMismatch", "本機 root 狀態位置不符")
            }
            let fd = try NativeLocalInstallation.protectedFD(root, directory: true); defer { close(fd) }
            var value = stat()
            guard fstat(fd, &value) == 0, value.st_mode & 0o077 == 0 else {
                throw NativeRuntimeFailure("localStateUnsafe", "本機狀態葉須為 root-only 0700")
            }
            return try NativeLocalInstallation.inspectComponent(
                contents.appendingPathComponent("Helpers/NativeCoreWorker"),
                identifier: "local.tideway.native.coreworker",
                sha256: coreSHA256,
                cdhash: coreCDHash
            )
        }
        _ = try authenticate(contents)
        let source=contents.appendingPathComponent("Helpers/NativeCoreWorker"),destination=root.appendingPathComponent("core-"+coreSHA256)
        if !FileManager.default.fileExists(atPath:destination.path) {
            let input=open(source.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);guard input>=0 else{throw NativeRuntimeFailure("coreUnavailable","固定核心無法開啟")};defer{close(input)}
            var value=stat();guard fstat(input,&value)==0,value.st_mode&S_IFMT==S_IFREG,value.st_size>0,value.st_size<256*1024*1024 else{throw NativeRuntimeFailure("coreShape","固定核心檔案型態不符")}
            let bytes=FileHandle(fileDescriptor:input,closeOnDealloc:false).readDataToEndOfFile()
            guard NativeWire.digest(bytes)==coreSHA256 else{throw NativeRuntimeFailure("coreChanged","固定核心在複製前改變")}
            let fd=open(destination.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o500);guard fd>=0 else{throw NativeRuntimeFailure("rootCoreConflict","root 固定核心目的地衝突；保留原檔")};defer{close(fd)}
            try bytes.withUnsafeBytes{buffer in var offset=0;while offset<buffer.count{let n=Darwin.write(fd,buffer.baseAddress!.advanced(by:offset),buffer.count-offset);if n<0 && errno==EINTR{continue};guard n>0 else{throw NativeRuntimeFailure("coreCopy","固定核心複製失敗")};offset+=n}}
            guard fsync(fd)==0 else{throw NativeRuntimeFailure("coreCopy","固定核心 durable write 失敗")}
        }
        var value=stat();guard lstat(destination.path,&value)==0,value.st_mode&S_IFMT==S_IFREG,value.st_uid==0,value.st_nlink==1,value.st_mode&0o077==0 else{throw NativeRuntimeFailure("rootCoreUnsafe","root 核心身分／權限不符")}
        _ = try authenticate(contents)
        let pin=try NativeCodePin.inspect(destination,expectedSHA256:coreSHA256);guard pin.cdhash==coreCDHash else{throw NativeRuntimeFailure("rootCoreChanged","root 核心 CDHash 不符")};return pin
    }
}
