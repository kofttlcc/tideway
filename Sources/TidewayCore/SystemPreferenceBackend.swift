import Foundation
import SystemConfiguration
import Darwin

/// Production mutation adapter. It can only be constructed inside a root
/// process; it is not exposed by the inspect-only PoC XPC service.
public final class SystemPreferenceBackend: NetworkPreferenceBackend {
    private var preferences:SCPreferences?
    private var checkedEndAttempted=false,checkedEndError:Int32?

    public init() throws {
        guard geteuid()==0 else {throw TidewayError.unavailable("root network helper required")}
    }
    public func begin() throws {
        guard preferences==nil else {throw TidewayError.conflict("preferences transaction already open")}
        guard let value=SCPreferencesCreate(nil,"Tideway Network Helper" as CFString,nil) else {throw TidewayError.unavailable("preferences session")}
        guard SCPreferencesLock(value,false) else {throw TidewayError.conflict("preferences busy or stale")}
        preferences=value;checkedEndAttempted=false;checkedEndError=nil
    }
    public func end() {
        // A checked transaction owns its exact first Unlock attempt. Neither
        // public cleanup nor deinit may retry an uncertain original Unlock.
        guard !checkedEndAttempted else{return}
        if let preferences {_ = SCPreferencesUnlock(preferences)}
        preferences=nil
    }
    // Synchronize has no result. Only subsequent reads and exact comparisons
    // establish the observed state of this same original transaction.
    package func synchronizeForReadback() throws {
        SCPreferencesSynchronize(try session())
    }
    package func endChecked() throws {
        guard !checkedEndAttempted else{throw TidewayError.unavailable("original preferences unlock already attempted: \(checkedEndError.map(String.init) ?? "confirmed")")}
        guard let original=preferences else{throw TidewayError.unavailable("no original preferences transaction to unlock")}
        checkedEndAttempted=true
        guard SCPreferencesUnlock(original) else {
            let error=SCError();checkedEndError=error
            throw TidewayError.unavailable("original preferences unlock unconfirmed: \(error)")
        }
        preferences=nil
    }
    deinit {end()}
    public func validate(_ scope:NetworkPreferenceScope,activation:Bool) throws {
        let prefs=try session()
        let sets=try Self.sets(prefs)
        let owners=try sets.filter {set in try Self.services(set).contains {SCNetworkServiceGetServiceID($0) as String? == scope.serviceID}}
        guard owners.count==1,SCNetworkSetGetSetID(owners[0]) as String? == scope.locationID,
              let service=SCNetworkServiceCopy(prefs,scope.serviceID as CFString),
              try Self.fingerprint(service)==scope.interfaceFingerprint else {throw TidewayError.conflict("network service ownership or interface changed")}
        if activation {
            guard let current=SCNetworkSetCopyCurrent(prefs),SCNetworkSetGetSetID(current) as String? == scope.locationID,
                  SCNetworkServiceGetEnabled(service) else {throw TidewayError.conflict("network location changed or service disabled")}
        }
    }
    public func read(_ entity:NetworkPreferenceEntity,scope:NetworkPreferenceScope) throws -> PreferenceEntity {
        let prefs=try session(),service=try rawService(scope,prefs:prefs)
        if let raw=service[entity.rawValue] {
            guard let fields=raw as? [String:Any],fields["__LINK__"]==nil else {throw TidewayError.conflict("linked or invalid preference entity")}
            return .present(try fields.mapValues(PreferenceValue.init))
        }
        return .absent
    }
    public func write(_ value:PreferenceEntity,entity:NetworkPreferenceEntity,scope:NetworkPreferenceScope) throws {
        let prefs=try session()
        // Revalidate every level used by the path API; it follows __LINK__.
        _ = try read(entity,scope:scope)
        let path="/NetworkServices/"+scope.serviceID+"/"+entity.rawValue
        let success:Bool
        switch value {
        case .absent:
            if try read(entity,scope:scope) == .absent {return}
            success=SCPreferencesPathRemoveValue(prefs,path as CFString)
        case .present(let fields):
            guard fields["__LINK__"]==nil else {throw TidewayError.invalid("preference link forbidden")}
            success=SCPreferencesPathSetValue(prefs,path as CFString,fields.mapValues(\.propertyList) as CFDictionary)
        }
        guard success else {throw TidewayError.unavailable("preferences staged write")}
    }
    public func commit() throws {
        guard SCPreferencesCommitChanges(try session()) else {throw TidewayError.unavailable("preferences commit unconfirmed")}
    }
    public func requestApply() throws {
        guard SCPreferencesApplyChanges(try session()) else {throw TidewayError.unavailable("preferences apply notification unconfirmed")}
    }
    private func session() throws -> SCPreferences {
        guard !checkedEndAttempted,let preferences,geteuid()==0 else {throw TidewayError.unavailable("no root preferences transaction")}
        return preferences
    }
    private func rawService(_ scope:NetworkPreferenceScope,prefs:SCPreferences) throws -> [String:Any] {
        guard !scope.serviceID.isEmpty,scope.serviceID.utf8.count<=128,
              scope.serviceID.range(of:"^[A-Za-z0-9._-]+$",options:.regularExpression) != nil,
              SCPreferencesGetValue(prefs,"__LINK__" as CFString)==nil,
              let services=SCPreferencesGetValue(prefs,kSCPrefNetworkServices) as? [String:Any],services["__LINK__"]==nil,
              let service=services[scope.serviceID] as? [String:Any],service["__LINK__"]==nil else {throw TidewayError.conflict("invalid or linked network service")}
        return service
    }
    private static func sets(_ prefs:SCPreferences) throws -> [SCNetworkSet] {
        guard let values=SCNetworkSetCopyAll(prefs) as? [SCNetworkSet] else {throw TidewayError.unavailable("cannot enumerate network locations")}
        return values
    }
    private static func services(_ set:SCNetworkSet) throws -> [SCNetworkService] {
        guard let values=SCNetworkSetCopyServices(set) as? [SCNetworkService] else {throw TidewayError.unavailable("cannot enumerate network services")}
        return values
    }
    private static func fingerprint(_ service:SCNetworkService) throws -> String {
        guard var item=SCNetworkServiceGetInterface(service) else {throw TidewayError.invalid("network service has no interface")}
        var chain:[[String:String]]=[]
        for _ in 0..<16 {
            chain.append(["type":SCNetworkInterfaceGetInterfaceType(item) as String? ?? "",
                          "bsd":SCNetworkInterfaceGetBSDName(item) as String? ?? "",
                          "hardware":SCNetworkInterfaceGetHardwareAddressString(item) as String? ?? ""])
            guard let child=SCNetworkInterfaceGetInterface(item) else {
                return sha256(try JSONSerialization.data(withJSONObject:chain,options:.sortedKeys))
            }
            item=child
        }
        throw TidewayError.invalid("network interface nesting")
    }
    /// Read-only preparation, usable without root. Shared services are excluded;
    /// selection and listener readiness still belong to the authorized session.
    package static func inspectLocationID() throws -> String {
        guard let prefs=SCPreferencesCreate(nil,"Tideway Network Location Inspection" as CFString,nil),
              let current=SCNetworkSetCopyCurrent(prefs),let location=SCNetworkSetGetSetID(current) as String?,!location.isEmpty else {
            throw TidewayError.unavailable("current network location unavailable")
        }
        return location
    }
    public static func inspectScopes() throws -> [NetworkPreferenceScope] {
        guard let prefs=SCPreferencesCreate(nil,"Tideway Network Inspection" as CFString,nil),
              let current=SCNetworkSetCopyCurrent(prefs),let location=SCNetworkSetGetSetID(current) as String? else {throw TidewayError.unavailable("current network preferences")}
        let sets=try Self.sets(prefs)
        return try Self.services(current).compactMap {service in
            guard SCNetworkServiceGetEnabled(service),let id=SCNetworkServiceGetServiceID(service) as String? else {return nil}
            let owners=try sets.filter {set in try Self.services(set).contains {SCNetworkServiceGetServiceID($0) as String? == id}}
            guard owners.count==1 else {return nil}
            return .init(serviceID:id,locationID:location,interfaceFingerprint:try fingerprint(service))
        }
    }
}

/// The helper supplies a fixed, verified root-owned directory. No IPC request
/// may choose this URL. The same store supports isolated unprivileged fixtures.
public final class FileNetworkPreferenceJournal:NetworkPreferenceJournalStore {
    private struct Envelope:Codable {let format:Int;let payload:Data;let digest:String}
    private let file:URL
    public init(file:URL) {self.file=file}
    public func load() throws -> NetworkPreferenceJournal? {
        let parent=open(file.deletingLastPathComponent().path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
        guard parent>=0 else {throw TidewayError.unavailable("network journal parent")}
        defer {close(parent)}
        var info=stat()
        guard fstat(parent,&info)==0,info.st_uid==geteuid(),(info.st_mode&0o022)==0 else {throw TidewayError.invalid("network journal parent ownership")}
        let name=file.lastPathComponent
        guard !name.isEmpty,name != ".",name != "..",!name.utf8.contains(0),!name.contains("/") else {throw TidewayError.invalid("network journal name")}
        let fd=openat(parent,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
        if fd<0,errno==ENOENT {return nil}
        guard fd>=0 else {throw TidewayError.invalid("network journal open")}
        defer {close(fd)}
        guard fstat(fd,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==geteuid(),info.st_nlink==1,
              (info.st_mode&0o077)==0,info.st_size>=0,info.st_size<=8*1024*1024 else {throw TidewayError.invalid("unsafe network journal")}
        var data=Data(),buffer=[UInt8](repeating:0,count:65536)
        while true {
            let count=Darwin.read(fd,&buffer,buffer.count)
            if count<0,errno==EINTR {continue}
            guard count>=0 else {throw TidewayError.unavailable("network journal read")}
            if count==0 {break}
            guard data.count+count<=8*1024*1024 else {throw TidewayError.invalid("network journal size")}
            data.append(contentsOf:buffer.prefix(count))
        }
        let envelope=try JSONDecoder().decode(Envelope.self,from:data)
        guard envelope.format==1,envelope.digest==sha256(envelope.payload) else {throw TidewayError.invalid("network journal integrity")}
        let value=try JSONDecoder().decode(NetworkPreferenceJournal.self,from:envelope.payload)
        try value.validate()
        return value
    }
    public func save(_ value:NetworkPreferenceJournal) throws {
        try value.validate()
        let payload=try JSONEncoder().encode(value)
        let data=try JSONEncoder().encode(Envelope(format:1,payload:payload,digest:sha256(payload)))
        guard data.count<=8*1024*1024 else {throw TidewayError.invalid("network journal size")}
        try DurableFile.write(data,to:file)
    }
}
