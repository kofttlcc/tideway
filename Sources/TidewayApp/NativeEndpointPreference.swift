import Foundation
import Darwin
import Security
import TidewayNativeTransport
import TidewayNativeDocument

enum NativeEndpointPreference {
    private struct Record:Codable {
        let recordedAt:Date,binding:NativeAPIBinding,serviceID:String
        let observedListener:NativeAPIListenerChoice?
        let options:NativeAPIConnectionOptions
        let purpose:String
    }
    private struct RestoredRecord:Codable {let format:Int,recordedAt:Date,value:NativePortableAPIPreference}
    private struct Entry {let at:Date,value:NativePortableAPIPreference,options:NativeAPIConnectionOptions}
    private static func readPrivateRecord(_ url:URL) throws ->(Data,Date) {
        let fd=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else{throw NativeProductFailure.message("API 連線記錄含連結或不可讀。")}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer{try? file.close()}
        var before=stat(),after=stat()
        guard fstat(fd,&before)==0,before.st_mode&S_IFMT==S_IFREG,before.st_uid==geteuid(),before.st_mode&0o077==0,
              before.st_nlink==1,before.st_size>0,before.st_size<=64*1024 else{throw NativeProductFailure.message("API 連線記錄型態、owner、權限或大小不符。")}
        let bytes=try file.read(upToCount:64*1024+1) ?? Data()
        guard bytes.count==before.st_size,fstat(fd,&after)==0,after.st_dev==before.st_dev,after.st_ino==before.st_ino,
              after.st_mode==before.st_mode,after.st_uid==before.st_uid,after.st_nlink==before.st_nlink,after.st_size==before.st_size,
              after.st_mtimespec.tv_sec==before.st_mtimespec.tv_sec,after.st_mtimespec.tv_nsec==before.st_mtimespec.tv_nsec,
              after.st_ctimespec.tv_sec==before.st_ctimespec.tv_sec,after.st_ctimespec.tv_nsec==before.st_ctimespec.tv_nsec else{throw NativeProductFailure.message("API 連線記錄在讀取時改變；未採用。")}
        return (bytes,Date(timeIntervalSince1970:Double(before.st_mtimespec.tv_sec)+Double(before.st_mtimespec.tv_nsec)/1_000_000_000))
    }
    private static func latest(_ root:URL,_ document:UUID) throws ->[Entry] {
        let folder=try directory(root,document,create:false)
        guard FileManager.default.fileExists(atPath:folder.path) else{return []}
        let files=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}
        guard files.count<=4096 else{throw NativeProductFailure.message("API 連線設定超過有界記錄數；未截斷。")}
        let entries=try files.map{url ->Entry in
            let (bytes,date)=try readPrivateRecord(url)
            if url.lastPathComponent.hasPrefix("restored-api-preference-v1-") {
                if let local=try? JSONDecoder().decode(RestoredRecord.self,from:bytes){
                    guard local.format==2 else{throw NativeProductFailure.message("本機還原偏好版本不符。")}
                    try local.value.validate();return .init(at:local.recordedAt,value:local.value,options:local.value.options)
                }
                // Earlier bare restored records remain readable. Their actual
                // write time orders them; random UUIDs never select a winner.
                let value=try JSONDecoder().decode(NativePortableAPIPreference.self,from:bytes);try value.validate()
                return .init(at:date,value:value,options:value.options)
            }
            let old=try JSONDecoder().decode(Record.self,from:bytes);try NativeAPITLS.validate(old.options)
            let value=NativePortableAPIPreference(sourceDigest:old.binding.sourceDigest,serviceID:old.serviceID,options:old.options);try value.validate()
            return .init(at:old.recordedAt,value:value,options:old.options)
        }.sorted{$0.at>$1.at}
        var selected:[Entry]=[],seen:[String:Entry]=[:]
        for entry in entries {
            let key=entry.value.sourceDigest+":"+entry.value.serviceID
            if let old=seen[key] {
                if entry.at==old.at {
                    let same=try NativeWire.canonical(entry.value)==NativeWire.canonical(old.value)
                    guard entry.options==old.options,same else{throw NativeProductFailure.message("同時間的 API 偏好互相衝突；請重新保存，未依 UUID 猜測。")}
                }
            }else{seen[key]=entry;selected.append(entry)}
        }
        return selected
    }
    private static func directory(_ root:URL,_ document:UUID,create:Bool) throws ->URL {
        let directory=root.appendingPathComponent("api-connections",isDirectory:true).appendingPathComponent(document.uuidString,isDirectory:true)
        for path in [root,root.appendingPathComponent("api-connections",isDirectory:true),directory] {
            var info=stat()
            if lstat(path.path,&info) != 0 {
                guard create else{return directory}
                guard mkdir(path.path,0o700)==0 else{throw NativeProductFailure.message("App 連線設定目錄無法建立")}
                guard lstat(path.path,&info)==0 else{throw NativeProductFailure.message("App 連線設定目錄未知")}
            }
            guard info.st_mode&S_IFMT==S_IFDIR,info.st_uid==geteuid(),info.st_mode&0o077==0 else{throw NativeProductFailure.message("App 連線設定目錄包含連結／權限不符")}
        }
        return directory
    }
    static func save(root:URL,binding:NativeAPIBinding,service:String,listener:NativeAPIListenerChoice?,options:NativeAPIConnectionOptions) throws ->URL {
        let folder=try directory(root,binding.revision.documentID,create:true)
        let record=Record(recordedAt:Date(),binding:binding,serviceID:service,observedListener:listener,options:options,purpose:"App API connection sidecar; immutable native source unchanged; no secret or key bytes")
        let data=try JSONEncoder().encode(record)
        let url=folder.appendingPathComponent(String(format:"%.6f",Date().timeIntervalSince1970)+"-"+UUID().uuidString+".json")
        let fd=Darwin.open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw NativeProductFailure.message("App 連線設定記錄无法建立")}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true);try file.write(contentsOf:data);try file.synchronize();try file.close()
        return url
    }
    static func load(root:URL,binding:NativeAPIBinding,service:String) throws ->NativeAPIConnectionOptions? {
        try latest(root,binding.revision.documentID).first{$0.value.sourceDigest==binding.sourceDigest && $0.value.serviceID==service}?.options
    }
    static func portable(root:URL,document:UUID) throws ->[NativePortableAPIPreference] {
        try latest(root,document).map(\.value)
    }
    static func restorePortable(_ values:[NativePortableAPIPreference],root:URL,document:UUID,sameLocalScope:Bool) throws {
        guard !values.isEmpty else{return}
        let folder=try directory(root,document,create:true)
        for original in values {
            let value=original.restored(sameLocalScope:sameLocalScope);try value.validate()
            try NativeDataFileIO.writeNew(try NativeWire.canonical(RestoredRecord(format:2,recordedAt:Date(),value:value)),to:folder.appendingPathComponent("restored-api-preference-v1-"+UUID().uuidString+".json"))
        }
    }
    static func publicDER(_ bytes:Data) throws ->[Data] {
        if SecCertificateCreateWithData(nil,bytes as CFData) != nil{return [bytes]}
        guard let text=String(data:bytes,encoding:.utf8),!text.contains("PRIVATE KEY"),!text.contains("PUBLIC KEY") else{throw NativeProductFailure.message("只接受公開 X.509 憑證；不接受金鑰")}
        let begin="-----BEGIN CERTIFICATE-----",end="-----END CERTIFICATE-----"
        var remainder=text[...],result:[Data]=[]
        while let start=remainder.range(of:begin),let finish=remainder[start.upperBound...].range(of:end) {
            let base64=remainder[start.upperBound..<finish.lowerBound].filter{!$0.isWhitespace}
            guard let der=Data(base64Encoded:String(base64)),SecCertificateCreateWithData(nil,der as CFData) != nil else{throw NativeProductFailure.message("公開憑證 PEM 內容不符")}
            result.append(der);remainder=remainder[finish.upperBound...]
        }
        guard !result.isEmpty else{throw NativeProductFailure.message("沒有有效公開 X.509 憑證")}
        return result
    }
}

struct NativePortableAPIPreference:Codable,Sendable {
    let format:Int
    let sourceDigest:String
    let serviceID:String
    let options:NativeAPIConnectionOptions
    let localIdentityReference:Data?
    let requiresHumanIdentityConfirmation:Bool
    init(sourceDigest:String,serviceID:String,options:NativeAPIConnectionOptions) {
        format=1;self.sourceDigest=sourceDigest;self.serviceID=serviceID
        localIdentityReference=options.clientIdentityReference;requiresHumanIdentityConfirmation=options.clientIdentityReference != nil
        var safe=options;safe.clientIdentityReference=nil;safe.confirmUncertainMapping=false;self.options=safe
    }
    private init(sourceDigest:String,serviceID:String,options:NativeAPIConnectionOptions,localReference:Data?,requiresConfirmation:Bool) {
        format=1;self.sourceDigest=sourceDigest;self.serviceID=serviceID;self.options=options
        localIdentityReference=localReference;requiresHumanIdentityConfirmation=requiresConfirmation
    }
    func validate() throws {
        guard format==1,sourceDigest.utf8.count==64,sourceDigest.allSatisfy({$0.isHexDigit}),!serviceID.isEmpty,options.clientIdentityReference==nil,
              localIdentityReference==nil || requiresHumanIdentityConfirmation,
              !options.confirmUncertainMapping,localIdentityReference.map({!$0.isEmpty && $0.count<=4096}) ?? true else{throw NativeProductFailure.message("可攜 API 設定包含過期授權或格式不符。")}
        try NativeAPITLS.validate(options)
    }
    func restored(sameLocalScope:Bool)->Self {
        .init(sourceDigest:sourceDigest,serviceID:serviceID,options:options,localReference:sameLocalScope ? localIdentityReference:nil,
            requiresConfirmation:requiresHumanIdentityConfirmation)
    }
}
