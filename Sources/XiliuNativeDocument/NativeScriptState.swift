import Foundation

package struct NativeScriptNetworkCondition:Codable,Equatable,Sendable {
    package var field:String,value:String,inverted:Bool
    package init(field:String,value:String,inverted:Bool=false){self.field=field;self.value=value;self.inverted=inverted}
}
package struct NativeScriptReadiness:Codable,Equatable,Sendable {
    package var id:UUID,kind:String,target:String?,policy:String?,timeout:Double
    package init(id:UUID=UUID(),kind:String="listener",target:String?=nil,policy:String?=nil,timeout:Double=30){self.id=id;self.kind=kind;self.target=target;self.policy=policy;self.timeout=timeout}
}
package struct NativeScriptPanelPresentation:Codable,Equatable,Sendable {
    package var name:String,title:String?,content:String?,style:String?,icon:String?,iconColor:String?
    package init(name:String,title:String?=nil,content:String?=nil,style:String?=nil,icon:String?=nil,iconColor:String?=nil){self.name=name;self.title=title;self.content=content;self.style=style;self.icon=icon;self.iconColor=iconColor}
    package func verify()throws {
        guard !name.isEmpty,name.utf8.count<=4096,!name.utf8.contains(0),
              style.map({["good","info","alert","error"].contains($0)}) ?? true,
              icon.map({!$0.isEmpty && $0.utf8.count<=256 && $0.utf8.allSatisfy({(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==46 || $0==45 || $0==95})}) ?? true,
              iconColor.map(Self.isRGBHex) ?? true,
              title.map({!$0.utf8.contains(0)}) ?? true,content.map({!$0.utf8.contains(0)}) ?? true,
              try storeEncode(self).count<=16384 else{throw NativeStoreFailure.invalidMetadata}
    }
    // Literal RGB is retained. Other HEX widths and semantic SF Symbol availability
    // are not inferred from the Tideway documentation or this data-only validator.
    package static func isRGBHex(_ value:String)->Bool {
        let digits=value.hasPrefix("#") ? value.dropFirst():value[...]
        return digits.utf8.count==6 && digits.utf8.allSatisfy({(48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)})
    }
}
package struct NativeScriptAutomationOptions:Codable,Equatable,Sendable {
    package var timeZoneID:String?,wakePolicy:String?,conditions:[NativeScriptNetworkCondition]?,readiness:NativeScriptReadiness?
    package var panel:Bool?,panelInterval:Double?
    // Synthesized Codable uses decodeIfPresent/encodeIfPresent: nil adds no key.
    package var presentation:NativeScriptPanelPresentation? = nil
    package init() {}
    package func verify(type:String)throws {
        guard timeZoneID.map({$0.utf8.count<=128 && TimeZone(identifier:$0) != nil}) ?? true,
              wakePolicy==nil || ["skipMissed","catchUpOnce"].contains(wakePolicy!),
              (conditions?.count ?? 0)<=16,conditions?.allSatisfy({["interfaceType","interfaceName","router","ssid","bssid","address","subnet"].contains($0.field) && $0.value.utf8.count<=512}) != false,
              panelInterval.map({$0.isFinite && (0...86400).contains($0)}) ?? true,
              panel != true || type=="generic" else{throw NativeStoreFailure.invalidMetadata}
        if let presentation {
            guard panel==true,type=="generic" else{throw NativeStoreFailure.invalidMetadata}
            try presentation.verify()
        }
        if let readiness {
            guard type=="event",["listener","dns","http"].contains(readiness.kind),readiness.timeout.isFinite,(1...300).contains(readiness.timeout),
                  readiness.target.map({$0.utf8.count<=2048}) ?? true,readiness.policy.map({$0.utf8.count<=512}) ?? true else{throw NativeStoreFailure.invalidMetadata}
        }
    }
}
package struct NativeScriptOptions:Codable,Equatable,Sendable {
    package var type="generic",engine="jsc",timeout:Double=5
    package var argument:String?,cronexp:String?,eventName:String?
    package var automation:NativeScriptAutomationOptions? = nil
    package init() {}
    package func verify() throws {
        guard ["generic","cron","event"].contains(type),["jsc","auto"].contains(engine),timeout.isFinite,timeout>0,timeout<=300,
              argument.map({$0.utf8.count<=16384}) ?? true else{throw NativeStoreFailure.invalidMetadata}
        if type=="cron",cronexp?.isEmpty != false{throw NativeStoreFailure.invalidMetadata}
        if type=="event",!["network-changed","engine-started","profile-reloaded","notification"].contains(eventName ?? ""){throw NativeStoreFailure.invalidMetadata}
        try automation?.verify(type:type)
        if automation?.readiness != nil,eventName != "network-changed"{throw NativeStoreFailure.invalidMetadata}
    }
}
package struct NativeScriptVersion:Codable,Equatable,Sendable {
    package let id:UUID,source:NativeModuleSourceRef,options:NativeScriptOptions
    package let dependencyDigest:String
    package init(id:UUID=UUID(),source:NativeModuleSourceRef,options:NativeScriptOptions,dependencyDigest:String){self.id=id;self.source=source;self.options=options;self.dependencyDigest=dependencyDigest}
    package var definitionDigest:String{get throws{NativeDigest.hash(try storeEncode(self)).hex}}
}
package struct NativeScriptActivation:Codable,Equatable,Sendable {
    package let versionID:UUID,definitionDigest:String
    package init(versionID:UUID,definitionDigest:String){self.versionID=versionID;self.definitionDigest=definitionDigest}
}
package struct NativeScriptRecord:Codable,Equatable,Sendable {
    package let id:UUID,namespace:String
    package var name:String,origin:String,versions:[NativeScriptVersion],currentID:UUID
    package var activation:NativeScriptActivation? = nil
    package var moduleID:UUID?,moduleScriptName:String?
    package init(id:UUID=UUID(),name:String,origin:String,version:NativeScriptVersion,moduleID:UUID?=nil,moduleScriptName:String?=nil){self.id=id;namespace="native-script-"+NativeDigest.hash(Data(origin.utf8)).hex;self.name=name;self.origin=origin;versions=[version];currentID=version.id;self.moduleID=moduleID;self.moduleScriptName=moduleScriptName}
    package var current:NativeScriptVersion?{versions.first{$0.id==currentID}}
    package var active:NativeScriptVersion?{activation.flatMap{a in versions.first{$0.id==a.versionID && (try? $0.definitionDigest)==a.definitionDigest}}}
}
package struct NativeScriptState:Codable,Equatable,Sendable {
    package var format=1,records:[NativeScriptRecord]=[]
    package init() {}
    package var digest:String{get throws{NativeDigest.hash(try storeEncode(self)).hex}}
    package func verify(assets:[NativeAssetBasis]) throws {
        guard format==1,records.count<=128,Set(records.map(\.id)).count==records.count else{throw NativeStoreFailure.invalidMetadata}
        for record in records {
            guard !record.name.isEmpty,!record.origin.isEmpty,!record.namespace.contains("/"),record.current != nil,
                  Set(record.versions.map(\.id)).count==record.versions.count,
                  record.activation==nil || record.active != nil else{throw NativeStoreFailure.invalidMetadata}
            for version in record.versions {
                try version.options.verify();let source=version.source
                guard ["nativeScriptSource","moduleScriptSource"].contains(source.role),source.byteCount<=4*1024*1024,
                      nativeValidHex(source.digest,count:64),nativeValidHex(version.dependencyDigest,count:64),
                      assets.contains(where:{$0.id==source.id && $0.digest==source.digest && $0.byteCount==source.byteCount && $0.verification=="verifiedSuppliedSnapshot"}) else{throw NativeStoreFailure.assetBasisMismatch}
            }
        }
    }
}
