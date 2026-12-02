import Foundation
import Darwin
import TidewayDaemonCore

package struct NativeTUNPrefix: Codable, Equatable, Sendable {
    package let bytes:[UInt8], bits:Int
    package init(_ text:String)throws {let n=try IPNetwork(text);bytes=n.bytes;bits=n.prefixLength}
    package init(bytes:[UInt8],bits:Int){self.bytes=bytes;self.bits=bits}
    package var address:String {Self.text(bytes)}
    package var mask:String {Self.text(bytes.indices.map{let n=max(0,min(8,bits-$0*8));return n==0 ? 0:UInt8(truncatingIfNeeded:0xff<<(8-n))})}
    package var key:String {address+"/"+mask}
    package var display:String {address+"/"+String(bits)}
    package static func text(_ bytes:[UInt8])->String {var out=[CChar](repeating:0,count:64);bytes.withUnsafeBytes{_ = inet_ntop(bytes.count==4 ? AF_INET:AF_INET6,$0.baseAddress,&out,64)};return String(decoding:out.prefix(while:{$0 != 0}).map{UInt8(bitPattern:$0)},as:UTF8.self)}
    package func includes(_ other:Self)->Bool {
        guard bytes.count==other.bytes.count,bits<=other.bits else{return false}
        return bytes.indices.allSatisfy{let n=max(0,min(8,bits-$0*8)),m=n==0 ? UInt8(0):UInt8(truncatingIfNeeded:0xff<<(8-n));return bytes[$0]&m==other.bytes[$0]&m}
    }
    package func subtract(_ other:Self)->[Self] {
        if other.includes(self){return []};if !includes(other){return [self]}
        var right=bytes;right[bits/8] |= 1<<(7-bits%8)
        return Self(bytes:bytes,bits:bits+1).subtract(other)+Self(bytes:right,bits:bits+1).subtract(other)
    }
}
package struct NativeTUNPlan: Codable, Equatable, Sendable {
    package let sourceDigest:String,tag:String,interfaceName:String?,addresses:[String],dnsMode:String,dnsAddresses:[String]
    package let routes:[NativeTUNPrefix],gateways:[String],autoRoute:Bool,interfaceScope:Bool
    package let mtu:Int,httpPort:Int?,socksPort:Int?
    package init(sourceDigest:String,tag:String,interfaceName:String?,addresses:[String],dnsMode:String,dnsAddresses:[String],routes:[NativeTUNPrefix],gateways:[String],autoRoute:Bool,interfaceScope:Bool,mtu:Int=9000,httpPort:Int?=nil,socksPort:Int?=nil){
        self.sourceDigest=sourceDigest;self.tag=tag;self.interfaceName=interfaceName;self.addresses=addresses;self.dnsMode=dnsMode;self.dnsAddresses=dnsAddresses;self.routes=routes;self.gateways=gateways;self.autoRoute=autoRoute;self.interfaceScope=interfaceScope;self.mtu=mtu;self.httpPort=httpPort;self.socksPort=socksPort
    }
    private enum CodingKeys:String,CodingKey {case sourceDigest,tag,interfaceName,addresses,dnsMode,dnsAddresses,routes,gateways,autoRoute,interfaceScope,mtu,httpPort,socksPort}
    package init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        sourceDigest=try c.decode(String.self,forKey:.sourceDigest);tag=try c.decode(String.self,forKey:.tag)
        interfaceName=try c.decodeIfPresent(String.self,forKey:.interfaceName);addresses=try c.decode([String].self,forKey:.addresses)
        dnsMode=try c.decode(String.self,forKey:.dnsMode);dnsAddresses=try c.decode([String].self,forKey:.dnsAddresses)
        routes=try c.decode([NativeTUNPrefix].self,forKey:.routes);gateways=try c.decode([String].self,forKey:.gateways)
        autoRoute=try c.decode(Bool.self,forKey:.autoRoute);interfaceScope=try c.decode(Bool.self,forKey:.interfaceScope)
        mtu=try c.decodeIfPresent(Int.self,forKey:.mtu) ?? 9000
        httpPort=try c.decodeIfPresent(Int.self,forKey:.httpPort)
        socksPort=try c.decodeIfPresent(Int.self,forKey:.socksPort)
    }
    package func hasSameTakeoverParameters(as other: Self) -> Bool {
        tag == other.tag &&
        interfaceName == other.interfaceName &&
        addresses == other.addresses &&
        dnsMode == other.dnsMode &&
        dnsAddresses == other.dnsAddresses &&
        routes == other.routes &&
        gateways == other.gateways &&
        autoRoute == other.autoRoute &&
        interfaceScope == other.interfaceScope &&
        mtu == other.mtu &&
        httpPort == other.httpPort &&
        socksPort == other.socksPort
    }
    package var preview:String {
        let ipv4=addresses.contains{!$0.contains(":")},ipv6=addresses.contains{$0.contains(":")}
        let coverage=ipv4 && ipv6 ? "IPv4＋IPv6":(ipv4 ? "僅 IPv4；IPv6 未接管":"僅 IPv6；IPv4 未接管")
        return "TUN「"+tag+"」· TCP／UDP · "+coverage+"\n原生核心：utun、位址、MTU、"+String(routes.count)+" 段路由（auto_route="+String(autoRoute)+"）；helper：綁定身分、DNS 平台適配與故障回復。\nDNS 模式 "+dnsMode+"；resolver："+(dnsAddresses.isEmpty ? "不變":dnsAddresses.joined(separator:", "))+"。既有其他 VPN 工具或相同路由衝突會阻擋；不停止其他工具。\ncheck 與 start 使用同一份配置；停止會中斷連線。strict_route 並非已驗證的 macOS kill switch。"
    }
    package static func inspect(_ raw:Data)throws->Self? {
        let object=try JSONSerialization.jsonObject(with:JSONCDocument(raw).jsonData()) as? [String:Any] ?? [:]
        let inbound=(object["inbounds"] as? [[String:Any]] ?? []).filter{$0["type"] as? String=="tun"}
        guard !inbound.isEmpty else{return nil}
        guard inbound.count==1 else{throw NativeRuntimeFailure("multipleTUNResponsibility","多 TUN 原生內容保留；首版 helper 未實作個別接管責任，不能直接啟動")}
        let tun=inbound[0]
        func list(_ key:String)->[String] {if let a=tun[key] as? [String]{return a};if let a=tun[key] as? String{return [a]};return []}
        let addresses=list("address")+list("inet4_address")+list("inet6_address")
        guard !addresses.isEmpty else{throw NativeRuntimeFailure("tunAddressRequired","TUN 需要原生 address")}
        if !list("route_address_set").isEmpty || !list("route_exclude_address_set").isEmpty {throw NativeRuntimeFailure("tunDynamicRoutes","原生 route-set 保留；本候選尚未實作 rule-set 展開與 root 路由 journal")}
        let networks=try addresses.map{try NativeTUNPrefix($0)}
        let auto=tun["auto_route"] as? Bool ?? false,scoped=tun["interface_scope"] as? Bool ?? false
        var ranges=[NativeTUNPrefix](),gateways=[String](),dns=[String]()
        let mode=tun["dns_mode"] as? String ?? "hijack"
        guard ["disabled","native","hijack"].contains(mode) else{throw NativeRuntimeFailure("tunDNSMode","未知原生 dns_mode")}
        let explicitDNS=list("dns_address")
        for family in [4,16] {
            let familyAddresses=networks.filter{$0.bytes.count==family};guard let first=addresses.first(where:{(try? IPNetwork.addressBytes(String($0.split(separator:"/")[0])).count)==family}) else{continue}
            let actual=try IPNetwork.addressBytes(String(first.split(separator:"/")[0]))
            gateways.append(NativeTUNPrefix.text(actual))
            var familyRanges=try (list("route_address")+list(family==4 ? "inet4_route_address":"inet6_route_address")).map{try NativeTUNPrefix($0)}.filter{$0.bytes.count==family}
            if familyRanges.isEmpty && auto {
                familyRanges=(0..<8).map{n in var b=[UInt8](repeating:0,count:family);b[0]=UInt8(1<<n);return .init(bytes:b,bits:8-n)}
            }else{familyRanges += familyAddresses.filter{$0.bits < (family==4 ? 32:32)}}
            for exclude in try (list("route_exclude_address")+list(family==4 ? "inet4_route_exclude_address":"inet6_route_exclude_address")).map({try NativeTUNPrefix($0)}) {familyRanges=familyRanges.flatMap{$0.subtract(exclude)}}
            ranges += familyRanges
            if mode != "disabled" {
                if !explicitDNS.isEmpty {dns += explicitDNS.filter{(try? IPNetwork.addressBytes($0).count)==family}}
                else {
                    var next=actual;var overflow=true
                    for i in next.indices.reversed(){if next[i]<255{next[i]+=1;overflow=false;break};next[i]=0}
                    let value=NativeTUNPrefix.text(next)
                    if !overflow,let firstNetwork=familyAddresses.first,(try IPNetwork(firstNetwork.display)).contains(value){dns.append(value)}
                }
            }
        }
        if mode != "disabled",explicitDNS.isEmpty,dns.isEmpty{throw NativeRuntimeFailure("tunDNSAddress","兩個 address family 均無可用 next DNS address")}
        let mtu=(tun["mtu"] as? NSNumber)?.intValue ?? 9000
        guard (576...65535).contains(mtu) else{throw NativeRuntimeFailure("tunMTUInvalid","TUN mtu 必須介於 576 至 65535")}
        var httpPort:Int?,socksPort:Int?
        for entry in (object["inbounds"] as? [[String:Any]] ?? []) {
            let entryType=entry["type"] as? String
            guard entryType=="mixed" || entryType=="http" || entryType=="socks" else{continue}
            let listen=(entry["listen"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines)
            let localListen=listen==nil || listen=="" || ["127.0.0.1","localhost","::1","0.0.0.0","::"].contains(listen!)
            guard localListen,(entry["users"] as? [Any])?.isEmpty != false,
                  let port=(entry["listen_port"] as? NSNumber)?.intValue,(1...65535).contains(port) else{continue}
            if entryType=="mixed"{httpPort=httpPort ?? port;socksPort=socksPort ?? port}
            else if entryType=="http"{httpPort=httpPort ?? port}
            else if entryType=="socks"{socksPort=socksPort ?? port}
        }
        let name=tun["interface_name"] as? String
        if let name, name.range(of:"^utun[0-9]{1,4}$",options:.regularExpression)==nil{throw NativeRuntimeFailure("tunInterface","原生 interface_name 必須為 utunN")}
        return .init(sourceDigest:NativeWire.digest(raw),tag:tun["tag"] as? String ?? "tun",interfaceName:name,addresses:addresses,dnsMode:mode,dnsAddresses:dns,routes:ranges,gateways:gateways,autoRoute:auto,interfaceScope:scoped,mtu:mtu,httpPort:httpPort,socksPort:socksPort)
    }
}
