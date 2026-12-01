import Foundation
import CoreFoundation

/// Preserve property-list types and missing fields. JSON null is never used as
/// a substitute for an absent SCPreferences key.
public indirect enum PreferenceValue: Codable, Equatable, Sendable {
    case string(String), integer(Int64), real(Double), boolean(Bool)
    case data(Data), date(Date), array([PreferenceValue]), dictionary([String:PreferenceValue])

    public init(_ value: Any) throws {
        switch value {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .boolean(n.boolValue) }
            else if CFNumberIsFloatType(unsafeBitCast(n, to: CFNumber.self)) {
                guard n.doubleValue.isFinite else { throw XiliuError.invalid("nonfinite preference") }
                self = .real(n.doubleValue)
            } else {
                guard n.decimalValue <= Decimal(Int64.max), n.decimalValue >= Decimal(Int64.min) else { throw XiliuError.invalid("preference integer range") }
                self = .integer(n.int64Value)
            }
        case let s as String: self = .string(s)
        case let d as Data: self = .data(d)
        case let d as Date: self = .date(d)
        case let a as [Any]: self = .array(try a.map(Self.init))
        case let d as [String:Any]: self = .dictionary(try d.mapValues(Self.init))
        default: throw XiliuError.invalid("unsupported preference type")
        }
    }
    public var propertyList: Any {
        switch self {
        case .string(let v): v
        case .integer(let v): NSNumber(value:v)
        case .real(let v): NSNumber(value:v)
        case .boolean(let v): NSNumber(value:v)
        case .data(let v): v
        case .date(let v): v
        case .array(let v): v.map(\.propertyList)
        case .dictionary(let v): v.mapValues(\.propertyList)
        }
    }
}
public enum PreferenceField: Codable, Equatable, Sendable {
    case absent, value(PreferenceValue)
}
public enum PreferenceEntity: Codable, Equatable, Sendable {
    case absent, present([String:PreferenceValue])
    public var values: [String:PreferenceValue] { if case .present(let values) = self { values } else { [:] } }
    public var exists: Bool { if case .present = self { true } else { false } }
    public func field(_ key: String) -> PreferenceField { values[key].map(PreferenceField.value) ?? .absent }
}
public enum NetworkPreferenceEntity: String, Codable, Sendable, CaseIterable { case proxies = "Proxies", dns = "DNS" }
public struct NetworkPreferenceScope: Codable, Equatable, Sendable {
    public let serviceID: String
    public let locationID: String
    public let interfaceFingerprint: String
    public init(serviceID:String, locationID:String, interfaceFingerprint:String) {
        self.serviceID=serviceID;self.locationID=locationID;self.interfaceFingerprint=interfaceFingerprint
    }
}

/// A typed intent; no preference path, arbitrary key, executable, or resolver
/// port can be supplied by a client. Listener readiness is a helper session gate.
public struct NetworkPreferenceIntent: Codable, Equatable, Sendable {
    public let proxyPort: Int?
    public let socks: Bool
    public let exceptions: [String]
    public let excludeSimple: Bool
    public let localDNS: Bool
    public init(proxyPort:Int?=nil, socks:Bool=false, exceptions:[String]=[], excludeSimple:Bool=true, localDNS:Bool=false) {
        self.proxyPort=proxyPort;self.socks=socks;self.exceptions=exceptions;self.excludeSimple=excludeSimple;self.localDNS=localDNS
    }
    func groups() throws -> [NetworkPreferenceEntity:[[String:PreferenceField]]] {
        guard proxyPort.map({(1024...65535).contains($0)}) ?? true,
              exceptions.count<=1024, exceptions.allSatisfy({ !$0.isEmpty && $0.utf8.count<=1024 && !$0.contains(where:{$0.isNewline}) && !$0.utf8.contains(0) }),
              proxyPort != nil || localDNS else { throw XiliuError.invalid("network preference intent") }
        var result:[NetworkPreferenceEntity:[[String:PreferenceField]]]=[:]
        if let port=proxyPort {
            var groups:[[String:PreferenceField]]=[]
            for prefix in ["HTTP","HTTPS"] {
                groups.append([prefix+"Enable":.value(.integer(1)),prefix+"Proxy":.value(.string("127.0.0.1")),prefix+"Port":.value(.integer(Int64(port)))])
            }
            groups.append(socks ? ["SOCKSEnable":.value(.integer(1)),"SOCKSProxy":.value(.string("127.0.0.1")),"SOCKSPort":.value(.integer(Int64(port)))] : ["SOCKSEnable":.value(.integer(0)),"SOCKSProxy":.absent,"SOCKSPort":.absent])
            groups.append(["ExceptionsList":.value(.array(exceptions.map(PreferenceValue.string)))])
            groups.append(["ExcludeSimpleHostnames":.value(.integer(excludeSimple ? 1:0))])
            result[.proxies]=groups
        }
        // A separate root-owned UDP+TCP listener on 53 must already be ready.
        // The unprivileged dynamic-port TCP broker is not this resolver.
        if localDNS { result[.dns]=[["ServerAddresses":.value(.array([.string("127.0.0.1")])),"ServerPort":.value(.integer(53))]] }
        return result
    }
}
public struct PreferenceGroupChange: Codable, Equatable, Sendable {
    public let before:[String:PreferenceField]
    public let written:[String:PreferenceField]
}
public struct PreferenceEntityChange: Codable, Equatable, Sendable {
    public let entity:NetworkPreferenceEntity
    public let existed:Bool
    public let groups:[PreferenceGroupChange]
}
public struct NetworkPreferenceJournal: Codable, Sendable {
    public enum Phase:String,Codable,Sendable {
        case prepared, preferencesCommitted, applyRequested, verified
        case restoring, restoreCommitted, restoreApplyRequested, restored, releasedWithConflicts
    }
    public let version:Int
    public let operation:Operation
    public let sessionID:UUID
    public let scope:NetworkPreferenceScope
    public let owner:HelperNetworkOwner?
    public let changes:[PreferenceEntityChange]
    public let verification:[PreferenceEntityChange]
    public var phase:Phase
    public var preservedGroups:[String]
    public var resolvedGroups:[String]
    public init(operation:Operation,sessionID:UUID,scope:NetworkPreferenceScope,changes:[PreferenceEntityChange],verification:[PreferenceEntityChange],owner:HelperNetworkOwner?=nil) {
        version=owner == nil ? 1:2;self.operation=operation;self.sessionID=sessionID;self.scope=scope;self.changes=changes;self.verification=verification
        phase = .prepared;preservedGroups=[];resolvedGroups=[]
        self.owner=owner
    }
    public func validate() throws {
        try owner?.validate()
        guard (version==1 && owner==nil || version==2 && owner != nil),operation.interfaceVersion==1,operation.expectedRevision>0,changes.count<=2,
              Set(changes.map(\.entity)).count==changes.count,!verification.isEmpty,verification.count<=2,Set(verification.map(\.entity)).count==verification.count,
              scope.interfaceFingerprint.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
              [scope.serviceID,scope.locationID].allSatisfy({$0.utf8.count<=128 && $0.range(of:"^[A-Za-z0-9._-]+$",options:.regularExpression) != nil}) else {throw XiliuError.invalid("network journal structure")}
        let identities=Set(changes.flatMap {change in change.groups.indices.map {change.entity.rawValue+":"+String($0)}+[change.entity.rawValue+":entity"]})
        let expected=verification.compactMap {target -> PreferenceEntityChange? in
            let groups=target.groups.filter {$0.before != $0.written}
            return groups.isEmpty ? nil:.init(entity:target.entity,existed:target.existed,groups:groups)
        }
        guard changes==expected else {throw XiliuError.invalid("network journal ownership differs from complete intent changes")}
        for target in verification {
            let expected:Set<String> = target.entity == .dns ? ["ServerAddresses","ServerPort"] : ["HTTPEnable","HTTPProxy","HTTPPort","HTTPSEnable","HTTPSProxy","HTTPSPort","SOCKSEnable","SOCKSProxy","SOCKSPort","ExceptionsList","ExcludeSimpleHostnames"]
            guard Set(target.groups.flatMap {Array($0.written.keys)})==expected else {throw XiliuError.invalid("network journal incomplete verification")}
        }
        for change in changes+verification {
            guard !change.groups.isEmpty else {throw XiliuError.invalid("network journal empty group collection")}
            var used=Set<String>()
            for group in change.groups {
                let keys=Set(group.written.keys)
                guard !keys.isEmpty,keys==Set(group.before.keys),keys.isDisjoint(with:used),change.existed || group.before.values.allSatisfy({$0 == .absent}) else {throw XiliuError.invalid("network journal group")}
                used.formUnion(keys)
                if change.entity == .dns {
                    guard group.written==["ServerAddresses":.value(.array([.string("127.0.0.1")])),"ServerPort":.value(.integer(53))] else {throw XiliuError.invalid("network journal DNS intent")}
                } else if keys==["ExceptionsList"] {
                    guard case .value(.array(let values))=group.written["ExceptionsList"],values.count<=1024,values.allSatisfy({if case .string(let value)=$0 {return !value.isEmpty && value.utf8.count<=1024 && !value.utf8.contains(0) && !value.contains(where:{$0.isNewline})};return false}) else {throw XiliuError.invalid("network journal exceptions")}
                } else if keys==["ExcludeSimpleHostnames"] {
                    guard [.value(.integer(0)),.value(.integer(1))].contains(group.written["ExcludeSimpleHostnames"]) else {throw XiliuError.invalid("network journal simple hosts")}
                } else {
                    guard let prefix=["HTTP","HTTPS","SOCKS"].first(where:{keys==Set([$0+"Enable",$0+"Proxy",$0+"Port"])}) else {throw XiliuError.invalid("network journal proxy keys")}
                    if prefix=="SOCKS",group.written["SOCKSEnable"] == .value(.integer(0)) {
                        guard group.written["SOCKSProxy"] == .absent,group.written["SOCKSPort"] == .absent else {throw XiliuError.invalid("network journal disabled SOCKS")}
                    } else {
                        guard group.written[prefix+"Enable"] == .value(.integer(1)),group.written[prefix+"Proxy"] == .value(.string("127.0.0.1")),case .value(.integer(let port))=group.written[prefix+"Port"],(1024...65535).contains(port) else {throw XiliuError.invalid("network journal proxy intent")}
                    }
                }
            }
        }
        guard Set(preservedGroups).count==preservedGroups.count,Set(resolvedGroups).count==resolvedGroups.count,
              Set(preservedGroups).isSubset(of:identities),Set(resolvedGroups).isSubset(of:identities),!resolvedGroups.contains(where:{$0.hasSuffix(":entity")}) else {throw XiliuError.invalid("network journal recovery groups")}
    }
}

/// begin/end enclose one short synchronous preferences lock. Implementations
/// must throw on a stale, shared, linked, or replaced target; restoration may
/// address the original inactive location, but never a different service.
public protocol NetworkPreferenceBackend: AnyObject {
    func begin() throws
    func end()
    func validate(_ scope:NetworkPreferenceScope, activation:Bool) throws
    func read(_ entity:NetworkPreferenceEntity, scope:NetworkPreferenceScope) throws -> PreferenceEntity
    func write(_ value:PreferenceEntity, entity:NetworkPreferenceEntity, scope:NetworkPreferenceScope) throws
    func commit() throws
    func requestApply() throws
}
public protocol NetworkPreferenceJournalStore: AnyObject {
    func load() throws -> NetworkPreferenceJournal?
    func save(_ value:NetworkPreferenceJournal) throws
}

/// Used on the helper's serial executor. This component never starts a core,
/// grants authorization, or treats ApplyChanges as a live verification receipt.
public final class NetworkPreferenceCoordinator {
    private let backend:any NetworkPreferenceBackend
    private let journal:any NetworkPreferenceJournalStore
    var journalStore:any NetworkPreferenceJournalStore {journal}
    public init(backend:any NetworkPreferenceBackend,journal:any NetworkPreferenceJournalStore) {
        self.backend=backend;self.journal=journal
    }
    @discardableResult
    public func apply(_ intent:NetworkPreferenceIntent,scope:NetworkPreferenceScope,operation:Operation,sessionID:UUID,owner:HelperNetworkOwner?=nil) throws -> NetworkPreferenceJournal {
        if let previous=try journal.load(),previous.phase != .restored { throw XiliuError.conflict("network recovery required before another takeover") }
        try operation.validate(currentRevision:operation.expectedRevision)
        let desired=try intent.groups()
        do { return try applyLocked(desired,scope:scope,operation:operation,sessionID:sessionID,owner:owner) }
        catch {
            // Prepared is already enough to reconcile a crash between commit
            // and its receipt. Never assume a thrown commit means no write.
            if let pending=try? journal.load(),pending.operation.id==operation.id { _ = try? restore() }
            throw error
        }
    }
    private func applyLocked(_ desired:[NetworkPreferenceEntity:[[String:PreferenceField]]],scope:NetworkPreferenceScope,operation:Operation,sessionID:UUID,owner:HelperNetworkOwner?) throws -> NetworkPreferenceJournal {
        try backend.begin();defer { backend.end() }
        try backend.validate(scope,activation:true)
        var changes:[PreferenceEntityChange]=[],verification:[PreferenceEntityChange]=[],outputs:[NetworkPreferenceEntity:PreferenceEntity]=[:]
        for entity in NetworkPreferenceEntity.allCases {
            guard let groups=desired[entity] else { continue }
            let current=try backend.read(entity,scope:scope)
            try Self.validatePrerequisites(current,entity:entity)
            var fields=current.values,changed:[PreferenceGroupChange]=[],verified:[PreferenceGroupChange]=[]
            for target in groups {
                let before=Dictionary(uniqueKeysWithValues:target.keys.map {($0,current.field($0))})
                verified.append(.init(before:before,written:target))
                guard before != target else { continue }
                changed.append(.init(before:before,written:target));Self.patch(&fields,target)
            }
            verification.append(.init(entity:entity,existed:current.exists,groups:verified))
            if !changed.isEmpty {
                changes.append(.init(entity:entity,existed:current.exists,groups:changed))
                outputs[entity] = .present(fields)
            }
        }
        var record=NetworkPreferenceJournal(operation:operation,sessionID:sessionID,scope:scope,changes:changes,verification:verification,owner:owner)
        try record.validate();try journal.save(record)
        for entity in NetworkPreferenceEntity.allCases { if let value=outputs[entity] { try backend.write(value,entity:entity,scope:scope) } }
        if !outputs.isEmpty { try backend.commit() }
        record.phase = .preferencesCommitted;try journal.save(record)
        try backend.requestApply()
        record.phase = .applyRequested;try journal.save(record)
        return record
    }
    /// The caller must first complete bounded live proxy/resolver checks. This
    /// additional locked read ensures no preference changed during those checks.
    public func confirmLive(operationID:UUID,sessionID:UUID,validateDeadline:(()throws->Void)?=nil) throws {
        guard var record=try journal.load(),record.operation.id==operationID,record.sessionID==sessionID,record.phase == .applyRequested else { throw XiliuError.conflict("network verification receipt") }
        try backend.begin();defer {backend.end()}
        try backend.validate(record.scope,activation:true)
        for change in record.verification {
            let current=try backend.read(change.entity,scope:record.scope)
            try Self.validatePrerequisites(current,entity:change.entity)
            for group in change.groups where !Self.matches(current,group.written) { throw XiliuError.conflict("network preferences changed before verification") }
        }
        try validateDeadline?()
        record.phase = .verified;try journal.save(record)
    }
    @discardableResult
    public func restore() throws -> NetworkPreferenceJournal? {
        guard var record=try journal.load() else { return nil }
        try record.validate()
        if [.restored,.releasedWithConflicts].contains(record.phase) { return record }
        try backend.begin();defer {backend.end()}
        try backend.validate(record.scope,activation:false)
        // Existing durable before/written values already describe the inverse.
        // Even if a new stage cannot be persisted, attempt that same inverse;
        // leave the original durable journal available for the next recovery.
        record.phase = .restoring
        var persistenceFailed=false
        do {try journal.save(record)} catch {persistenceFailed=true}
        var outputs:[NetworkPreferenceEntity:PreferenceEntity]=[:],pendingResolved:[String]=[]
        for change in record.changes {
            let current=try backend.read(change.entity,scope:record.scope)
            var fields=current.values,restoredAny=false
            for (index,group) in change.groups.enumerated() {
                let identity=change.entity.rawValue+":"+String(index)
                if record.preservedGroups.contains(identity) { continue }
                if record.resolvedGroups.contains(identity) {
                    if !Self.matches(current,group.before) {record.preservedGroups.append(identity)}
                    continue
                }
                if Self.matches(current,group.before) {record.resolvedGroups.append(identity);continue}
                if Self.matches(current,group.written) {
                    Self.patch(&fields,group.before);restoredAny=true;pendingResolved.append(identity)
                } else {record.preservedGroups.append(identity)}
            }
            let result:PreferenceEntity = !change.existed && restoredAny && fields.isEmpty ? .absent : current.exists || restoredAny ? .present(fields) : .absent
            if result.exists != change.existed {
                let identity=change.entity.rawValue+":entity"
                if !record.preservedGroups.contains(identity) {record.preservedGroups.append(identity)}
            }
            if result != current { outputs[change.entity]=result }
        }
        // Persist relinquished groups before any recovery write; otherwise a
        // later restart could reclaim an external value that changed back.
        if !record.preservedGroups.isEmpty || !record.resolvedGroups.isEmpty {try journal.save(record)}
        for entity in NetworkPreferenceEntity.allCases {if let value=outputs[entity] {try backend.write(value,entity:entity,scope:record.scope)}}
        if !outputs.isEmpty {try backend.commit()}
        record.resolvedGroups += pendingResolved
        record.phase = .restoreCommitted
        do {try journal.save(record)} catch {persistenceFailed=true}
        try backend.requestApply()
        record.phase = .restoreApplyRequested
        do {try journal.save(record)} catch {persistenceFailed=true}
        if persistenceFailed {throw XiliuError.unavailable("network preference recovery journal incomplete")}
        return record
    }
    /// Live restoration confirmation is separate from commit/notification.
    public func confirmRestored(operationID:UUID,validateDeadline:(()throws->Void)?=nil) throws {
        guard var record=try journal.load(),record.operation.id==operationID,record.phase == .restoreApplyRequested else {throw XiliuError.conflict("network restoration receipt")}
        try backend.begin();defer {backend.end()}
        try backend.validate(record.scope,activation:false)
        for change in record.changes {
            let current=try backend.read(change.entity,scope:record.scope)
            if current.exists != change.existed,!record.preservedGroups.contains(change.entity.rawValue+":entity") {record.preservedGroups.append(change.entity.rawValue+":entity")}
            for (i,group) in change.groups.enumerated() where !record.preservedGroups.contains(change.entity.rawValue+":"+String(i)) {
                guard Self.matches(current,group.before) else {throw XiliuError.conflict("network preferences changed during restoration")}
            }
        }
        try validateDeadline?()
        record.phase = record.preservedGroups.isEmpty ? .restored : .releasedWithConflicts
        try journal.save(record)
    }
    private static func validatePrerequisites(_ current:PreferenceEntity,entity:NetworkPreferenceEntity) throws {
        if current.values["__INACTIVE__"] != nil {throw XiliuError.conflict("disabled network protocol")}
        if entity == .proxies {
            for key in ["ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"] {
                if let value=current.values[key],value != .integer(0),value != .boolean(false) {throw XiliuError.conflict("automatic proxy already configured")}
            }
        }
    }
    private static func matches(_ entity:PreferenceEntity,_ fields:[String:PreferenceField]) -> Bool {fields.allSatisfy {entity.field($0.key)==$0.value}}
    private static func patch(_ values:inout [String:PreferenceValue],_ fields:[String:PreferenceField]) {
        for (key,field) in fields {switch field {case .absent:values.removeValue(forKey:key);case .value(let value):values[key]=value}}
    }
}
