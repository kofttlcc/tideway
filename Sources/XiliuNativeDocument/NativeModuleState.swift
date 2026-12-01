import Foundation

/// Private native source/version state; raw bytes use the existing supplied
/// asset store. Every source remains credentialsPossible.
package struct NativeModuleSourceRef: Codable, Equatable, Sendable {
    package let id:UUID,origin:String,role:String,digest:String,byteCount:Int
    package init(id:UUID=UUID(),origin:String,role:String,bytes:Data){self.id=id;self.origin=origin;self.role=role;digest=NativeDigest.hash(bytes).hex;byteCount=bytes.count}
}
package struct NativeModuleVersion: Codable, Equatable, Sendable {
    package let id:UUID,groupID:UUID
    package let source:NativeModuleSourceRef
    package let children:[String:NativeModuleSourceRef]
    package let excludedFrom:UUID?
    package let excludedLines:[Int]
    package let parameters:[String:String]
    package let blockedDependencies:[Int:String]
    package init(id:UUID=UUID(),groupID:UUID,source:NativeModuleSourceRef,children:[String:NativeModuleSourceRef]=[:],excludedFrom:UUID?=nil,excludedLines:[Int]=[],parameters:[String:String]=[:],blockedDependencies:[Int:String]=[:]){self.id=id;self.blockedDependencies=blockedDependencies;self.parameters=parameters;self.groupID=groupID;self.source=source;self.children=children;self.excludedFrom=excludedFrom;self.excludedLines=excludedLines}
}
package struct NativeModuleRecord: Codable, Equatable, Sendable {
    package var id:UUID,name:String,origin:String,parameters:[String:String],enabled:Bool
    package var versions:[NativeModuleVersion],currentID:UUID
    /// Explicit native effects, never an implied Tideway-equivalence claim.
    package var nativeDifferencesAccepted:Bool=false
    package init(id:UUID=UUID(),name:String,origin:String,version:NativeModuleVersion,parameters:[String:String]=[:]){self.id=id;self.name=name;self.origin=origin;self.versions=[version];self.currentID=version.id;self.parameters=parameters;enabled=false}
    package var current:NativeModuleVersion?{versions.first{$0.id==currentID}}
}
package struct NativeModuleGroupRevision:Codable,Equatable,Sendable {
    package let id:UUID,members:[String:UUID]
    package init(id:UUID,members:[String:UUID]){self.id=id;self.members=members}
}
package struct NativeModuleState: Codable, Equatable, Sendable {
    package let format:Int
    package var modules:[NativeModuleRecord]
    package var groups:[NativeModuleGroupRevision]
    package var nativeOrderingAccepted:Bool
    package var appGeneral:[String:[String]]
    package var compositionBasis:String? = nil
    package init(){format=1;modules=[];groups=[];nativeOrderingAccepted=false;appGeneral=[:]}
    package var digest:String{get throws{NativeDigest.hash(try storeEncode(self)).hex}}
    package func verify(assets:[NativeAssetBasis]) throws {
        guard format==1,modules.count<=128,Set(modules.map(\.id)).count==modules.count,Set(groups.map(\.id)).count==groups.count else{throw NativeStoreFailure.invalidMetadata}
        guard compositionBasis.map({nativeValidHex($0,count:64)}) ?? true else{throw NativeStoreFailure.invalidMetadata}
        let allVersions=modules.flatMap(\.versions)
        guard Set(allVersions.map(\.id)).count==allVersions.count,groups.allSatisfy({group in group.members.allSatisfy({key,value in modules.contains(where:{$0.id.uuidString==key && $0.versions.contains(where:{$0.id==value && $0.groupID==group.id})})})}) else{throw NativeStoreFailure.invalidMetadata}
        var currentChildren:[String:String]=[:]
        for ref in modules.compactMap(\.current).flatMap({Array($0.children)}) {
            if let previous=currentChildren[ref.key],previous != ref.value.id.uuidString+":"+ref.value.digest{throw NativeStoreFailure.invalidMetadata}
            currentChildren[ref.key]=ref.value.id.uuidString+":"+ref.value.digest
        }
        for module in modules {
            guard !module.name.isEmpty,!module.origin.isEmpty,module.current != nil,module.current?.parameters==module.parameters,
                  Set(module.versions.map(\.id)).count==module.versions.count,
                  module.parameters.allSatisfy({$0.key.range(of:"^[A-Za-z0-9_]+$",options:.regularExpression) != nil && $0.value.utf8.count<=4096 && !$0.value.contains(where:{$0.isNewline})}) else{throw NativeStoreFailure.invalidMetadata}
            for version in module.versions {
                guard groups.contains(where:{$0.id==version.groupID && $0.members[module.id.uuidString]==version.id}) else{throw NativeStoreFailure.invalidMetadata}
                for ref in [version.source]+Array(version.children.values) {
                    guard !ref.origin.isEmpty,["moduleSource","moduleScriptSource"].contains(ref.role),ref.byteCount<=16*1024*1024,
                          nativeValidHex(ref.digest,count:64),assets.contains(where:{$0.id==ref.id && $0.digest==ref.digest && $0.byteCount==ref.byteCount && $0.verification=="verifiedSuppliedSnapshot"}) else{throw NativeStoreFailure.assetBasisMismatch}
                }
            }
        }
    }
}
