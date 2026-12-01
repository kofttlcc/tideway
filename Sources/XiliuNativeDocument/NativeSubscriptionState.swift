import Foundation

/// Full source bytes remain in supplied assets; item spans reference those
/// bytes instead of copying or normalizing node objects into a finite model.
package struct NativeSubscriptionSource:Codable,Equatable,Sendable {
    package let id:UUID,origin:String,digest:String,byteCount:Int
    package init(id:UUID=UUID(),origin:String,bytes:Data){self.id=id;self.origin=origin;digest=NativeDigest.hash(bytes).hex;byteCount=bytes.count}
}
package struct NativeSubscriptionItem:Codable,Equatable,Sendable {
    package var id:UUID
    package let collection:String,index:Int,lower:Int,upper:Int,tag:[UInt32],implicit:Bool
    package var identity:NativeKeyIdentity{.init(codePoints:tag)}
    package var display:String{identity.scalarProjection ?? "不可投影的原生 tag；完整 token 保留"}
    package init(id:UUID=UUID(),collection:String,index:Int,lower:Int,upper:Int,tag:[UInt32],implicit:Bool){self.id=id;self.collection=collection;self.index=index;self.lower=lower;self.upper=upper;self.tag=tag;self.implicit=implicit}
}
package struct NativeSubscriptionVersion:Codable,Equatable,Sendable {
    package let id:UUID,source:NativeSubscriptionSource,format:String,items:[NativeSubscriptionItem]
    package let pinImplicit:Bool,allowEmpty:Bool
    package var sourceBase:String?
    package var publicAssets:[NativeSubscriptionPublicAsset]?=nil
    package init(id:UUID=UUID(),source:NativeSubscriptionSource,format:String,items:[NativeSubscriptionItem],pinImplicit:Bool=false,allowEmpty:Bool=false,sourceBase:String?=nil){self.id=id;self.source=source;self.format=format;self.items=items;self.pinImplicit=pinImplicit;self.allowEmpty=allowEmpty;self.sourceBase=sourceBase}
}
package struct NativeSubscriptionRecord:Codable,Equatable,Sendable {
    package var id:UUID,name:String,origin:String,enabled:Bool,tracking:Bool,autoAdoptValidated:Bool
    package var versions:[NativeSubscriptionVersion],currentID:UUID
    /// An explicit GUI routing choice, separate from extracting a feed's route.
    package var routeFinalTag:[UInt32]? = nil
    package init(id:UUID=UUID(),name:String,origin:String,version:NativeSubscriptionVersion){self.id=id;self.name=name;self.origin=origin;enabled=false;tracking=true;autoAdoptValidated=false;versions=[version];currentID=version.id}
    package var current:NativeSubscriptionVersion?{versions.first{$0.id==currentID}}
}
package struct NativeSubscriptionState:Codable,Equatable,Sendable {
    package let format:Int
    package var sources:[NativeSubscriptionRecord]
    package var compositionBasis:String?
    package init(){format=1;sources=[];compositionBasis=nil}
    package var digest:String{get throws{NativeDigest.hash(try storeEncode(self)).hex}}
    package func verify(assets:[NativeAssetBasis]) throws {
        guard format==1,Set(sources.map(\.id)).count==sources.count,
              compositionBasis.map({nativeValidHex($0,count:64)}) ?? true else{throw NativeStoreFailure.invalidMetadata}
        let all=sources.flatMap(\.versions)
        guard Set(all.map(\.id)).count==all.count else{throw NativeStoreFailure.invalidMetadata}
        for record in sources {
            guard !record.name.isEmpty,!record.origin.isEmpty,record.current != nil else{throw NativeStoreFailure.invalidMetadata}
            for version in record.versions {
                let ref=version.source
                guard !ref.origin.isEmpty,ref.byteCount>0,ref.byteCount<=16*1024*1024,
                      nativeValidHex(ref.digest,count:64),["configuration","outboundsArray","endpointsArray"].contains(version.format),
                      version.sourceBase.map({$0.hasPrefix("/")}) ?? true,
                      assets.contains(where:{$0.id==ref.id && $0.digest==ref.digest && $0.byteCount==ref.byteCount && $0.verification=="verifiedSuppliedSnapshot"}),
                      Set(version.items.map(\.id)).count==version.items.count,
                      Set(version.items.map(\.identity)).count==version.items.count else{throw NativeStoreFailure.assetBasisMismatch}
                for collection in ["outbounds","endpoints"] {
                    let items=version.items.filter{$0.collection==collection}
                    guard items.enumerated().allSatisfy({$0.offset==$0.element.index}) else{throw NativeStoreFailure.invalidMetadata}
                }
                guard version.items.allSatisfy({["outbounds","endpoints"].contains($0.collection) && $0.lower>=0 && $0.upper>$0.lower && $0.upper<=ref.byteCount && !$0.tag.isEmpty}) else{throw NativeStoreFailure.invalidMetadata}
                guard !version.items.isEmpty || version.allowEmpty else{throw NativeStoreFailure.invalidMetadata}
                for material in version.publicAssets ?? [] {
                    guard version.items.contains(where:{$0.id==material.itemID}),material.suffix.hasPrefix("/"),
                          material.grant.state == .snapshotReady,material.grant.sensitivity == .callerVerifiedNonSecret,
                          ![.privateKey,.authenticationCredential,.oauthCredential].contains(material.grant.role),
                          assets.contains(where:{$0.id==material.grant.id && $0.digest==material.grant.snapshotDigest && $0.verification=="verifiedSuppliedSnapshot"}) else{throw NativeStoreFailure.assetBasisMismatch}
                }
            }
        }
    }
}
package struct NativeSubscriptionPublicAsset:Codable,Equatable,Sendable {
    package let itemID:UUID,suffix:String,grant:NativeAssetReferenceRecord
    package let sourceLexeme:Data?
    package init(itemID:UUID,suffix:String,grant:NativeAssetReferenceRecord,sourceLexeme:Data?=nil){self.itemID=itemID;self.suffix=suffix;self.grant=grant;self.sourceLexeme=sourceLexeme}
}
