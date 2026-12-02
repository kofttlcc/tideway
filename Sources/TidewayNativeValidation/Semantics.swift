import Foundation
import TidewayNativeDocument

struct ValidationNamespace {let kind:String;let paths:[[String]];let implicitIndex:Bool;let evidence:String}
final class ValidationSemantics {
    let context:NativeValidationContext;let values:ValidationValues;let diagnostics:ValidationDiagnostics;let control:ValidationControl;let policy:NativeValidationPolicy
    var targets:[NativeKeyIdentity:[NativeKeyIdentity:[Int]]]=[:]
    var declarationKind:[Int:NativeKeyIdentity]=[:]
    var trails:[Int:[ValidationPathStep]]=[:]
    init(context:NativeValidationContext,values:ValidationValues,diagnostics:ValidationDiagnostics,control:ValidationControl,policy:NativeValidationPolicy){self.context=context;self.values=values;self.diagnostics=diagnostics;self.control=control;self.policy=policy}
    static let namespaces:[ValidationNamespace]=[
        .init(kind:"outbound",paths:[["outbounds"],["endpoints"]],implicitIndex:true,evidence:"option/options.go#L142-L166; box.go#L287-L305,L350-L365"),
        .init(kind:"inbound",paths:[["inbounds"]],implicitIndex:true,evidence:"option/options.go#L128-L141"),
        .init(kind:"dns_server",paths:[["dns","servers"]],implicitIndex:true,evidence:"box.go#L265-L280"),
        .init(kind:"rule_set",paths:[["route","rule_set"]],implicitIndex:false,evidence:"route/router.go#L78-L94"),
        .init(kind:"http_client",paths:[["http_clients"]],implicitIndex:false,evidence:"option/options.go#L114-L126"),
        .init(kind:"certificate_provider",paths:[["certificate_providers"]],implicitIndex:true,evidence:"option/options.go#L98-L112"),
        .init(kind:"network_namespace",paths:[["network_namespaces"]],implicitIndex:false,evidence:"option/netns.go#L13-L65")]
    var tree:ValidationTree{values.instance}
    func rootPath(_ path:[String])->Int?{var i=tree.document.rootIndex;for key in path{guard let c=tree.child(i,key)else{return nil};i=c};return i}
    func source(_ location:String)->[NativeValidationEvidence]{[.init(source:"sing-box",pointerOrLines:location,commit:context.pin.coreCommit)]}
    func evaluate(_ uses:[ValidationUse])throws{
        try guardedBoundaries()
        if !context.pin.fixedCoreSchema {
            let known=Set(Self.namespaces.map{NativeKeyIdentity($0.kind)})
            for use in uses where !known.contains(use.kind){try diagnostics.add(code:"reference.unknownKind",kind:.sourceGap,severity:.warning,slot:use.slot,schema:use.schemaPointer)}
            return
        }
        for ns in Self.namespaces {
            let kind=NativeKeyIdentity(ns.kind);targets[kind]=[:]
            for path in ns.paths {
                guard let list=rootPath(path)else{continue}
                for (offset,i)in tree.array(list).enumerated(){try control.tick();guard tree.document.nodes[i].kind == .object else{continue}
                    let tagIndex=tree.child(i,"tag"),rawTag=tagIndex.flatMap{tree.strings[$0]}
                    if tree.fields[i]?[.init("tag")]?.count ?? 0 > 1 {continue}
                    let tag:NativeKeyIdentity?
                    if let rawTag,!rawTag.codePoints.isEmpty{tag=rawTag}
                    else{tag=ns.implicitIndex ? .init(String(offset)):nil}
                    if ns.kind=="http_client" && tag==nil{try diagnostics.add(code:"core.httpClientTagRequired",kind:.coreSourceConstraint,slot:.init(tagIndex ?? i),evidence:source(ns.evidence))}
                    if let tag{targets[kind,default:[:]][tag,default:[]].append(tagIndex ?? i);declarationKind[i]=kind}
                }
            }
            for nodes in targets[kind]?.values ?? Dictionary<NativeKeyIdentity,[Int]>().values where nodes.count>1 {
                for i in nodes{try control.tick();try diagnostics.add(code:"reference.duplicateTag",kind:["dns_server","network_namespace"].contains(ns.kind) ? .referenceLookup:.coreSourceConstraint,slot:.init(i),evidence:source(ns.evidence))}
            }
        }
        var seen:Set<String>=[]
        for use in uses{try control.tick();let id="\(use.slot.index):\(use.slot.memberKey):"+String(use.kind.codePoints.map(String.init).joined(separator:","));if !seen.insert(id).inserted{continue}
            guard let tag=values.string(use.slot)else{continue}
            guard let namespace=targets[use.kind]else{try diagnostics.add(code:"reference.unknownKind",kind:.sourceGap,severity:.warning,slot:use.slot,schema:use.schemaPointer);continue}
            if tag.codePoints.isEmpty{try diagnostics.add(code:"reference.empty",kind:.needsUser,severity:.information,slot:use.slot,schema:use.schemaPointer);continue}
            let count=namespace[tag]?.count ?? 0
            if count>1{try diagnostics.add(code:"reference.targetAmbiguous",kind:.referenceLookup,slot:use.slot,schema:use.schemaPointer)}
            else if count==0{let other=targets.contains{entry in entry.key != use.kind && entry.value[tag] != nil};try diagnostics.add(code:other ? "reference.wrongNamespace":"reference.targetMissing",kind:.referenceLookup,slot:use.slot,schema:use.schemaPointer)}
        }
        try dependencyCycles()
        if let list=rootPath(["route","rule_set"]){for i in tree.array(list){try control.tick();if tree.child(i,"type").flatMap({tree.scalar($0)})=="remote",let http=tree.child(i,"http_client"),let detour=tree.child(i,"download_detour"),tree.strings[http]?.codePoints.isEmpty==false,tree.strings[detour]?.codePoints.isEmpty==false {try diagnostics.add(code:"core.remoteRuleSetConflict",kind:.coreSourceConstraint,slot:.init(i),evidence:source("route/rule/rule_set_remote.go#L304-L307"))}}}
        if policy.targetOS != "linux",let n=rootPath(["network_namespaces"]),!tree.array(n).isEmpty {try diagnostics.add(code:"platform.networkNamespace",kind:.osNotApplicable,severity:.warning,slot:.init(n),evidence:source("option/netns.go; docs/configuration/network-namespace/"))}
        try catalogFacts()
    }
    /// Only dependency edges proven by selector/urltest/fallback constructors and direct dialer adapter.
    /// Other tag graphs are not classified as invalid merely because they contain a cycle.
    func dependencyCycles()throws{
        guard let root=rootPath(["outbounds"])else{return}
        var tags:[NativeKeyIdentity:Int]=[:],edges:[Int:[NativeKeyIdentity]]=[:]
        for (offset,i)in tree.array(root).enumerated(){try control.tick();guard let type=tree.child(i,"type").flatMap({tree.scalar($0)}),["selector","urltest","fallback","direct"].contains(type)else{continue}
            let tag=tree.child(i,"tag").flatMap{tree.strings[$0]};let name=(tag?.codePoints.isEmpty==false ? tag:nil) ?? .init(String(offset))
            guard targets[.init("outbound")]?[name]?.count==1 else{continue};tags[name]=i
            if type=="direct"{edges[i]=tree.child(i,"detour").flatMap{tree.strings[$0]}.map{[$0]} ?? []}
            else{edges[i]=tree.child(i,"outbounds").map{tree.array($0).compactMap{tree.strings[$0]}} ?? []}
        }
        var color:[Int:Int]=[:]
        for start in edges.keys.sorted() where color[start]==nil {
            var stack:[(Int,Int)]=[(start,0)];color[start]=1
            while let (i,cursor)=stack.last{try control.tick()
                let dependencies=edges[i] ?? []
                if cursor>=dependencies.count{color[i]=2;stack.removeLast();continue}
                stack[stack.count-1].1+=1
                guard let next=tags[dependencies[cursor]]else{continue}
                if color[next]==1{try diagnostics.add(code:"core.outboundDependencyCycle",kind:.coreSourceConstraint,slot:.init(i),evidence:source("adapter/outbound/manager.go#L96-L168; protocol/group/selector.go#L49; protocol/group/urltest.go#L55; protocol/group/fallback.go#L76; protocol/direct/outbound.go#L67"))}
                else if color[next]==nil{try control.account(24);color[next]=1;stack.append((next,0))}
            }
        }
    }
    func catalogFacts()throws{
        guard let catalog=context.catalog else{try diagnostics.add(code:"catalog.notProvided",kind:.sourceGap,severity:.information,slot:.init(tree.document.rootIndex));return}
        var byLeaf:[NativeKeyIdentity:[NativeValidationCatalogFact]]=[:]
        for fact in catalog.facts{try control.tick();let segments=Self.segments(fact.pattern);if let key=segments.last{byLeaf[key,default:[]].append(fact)}}
        for m in tree.document.members.indices{try control.tick();let member=tree.document.members[m],i=member.valueNodeIndex
            let candidates=(byLeaf[member.key] ?? [])+(byLeaf[.init("*")] ?? [])+(byLeaf[.init("{key}")] ?? [])
            guard !candidates.isEmpty else{continue};let path=try trail(i)
            for fact in candidates{try control.tick();guard Self.matches(Self.segments(fact.pattern),path),try branchMatches(fact.branches,at:i)else{continue}
                let evidence=fact.evidenceRefs.map{NativeValidationEvidence(source:"CatalogV2 evidence",pointerOrLines:$0,commit:context.pin.coreCommit)}
                if !fact.schemaCovered{try diagnostics.add(code:"source.schemaGap",kind:.sourceGap,severity:.warning,slot:.init(i),evidence:evidence)}
                if ["partial","unknown","unreviewed"].contains(fact.sourceStatus){try diagnostics.add(code:fact.sourceStatus=="partial" ? "source.partial":"source.unknown",kind:.sourceGap,severity:.warning,slot:.init(i),evidence:evidence)}
                if fact.needsUser{try diagnostics.add(code:"material.needsUser",kind:.needsUser,severity:.information,slot:.init(i),evidence:evidence)}
                if !fact.operatingSystems.isEmpty && !fact.operatingSystems.contains(policy.targetOS){try diagnostics.add(code:"platform.networkNamespace",kind:.osNotApplicable,severity:.warning,slot:.init(i),evidence:evidence)}
                if !fact.buildTags.isEmpty && (policy.availableBuildTags==nil || !Set(fact.buildTags).isSubset(of:policy.availableBuildTags ?? [])){try diagnostics.add(code:"build.unverified",kind:.buildUnverified,severity:.warning,slot:.init(i),evidence:evidence)}
                if let implemented=policy.implementedAppIDs,!implemented.contains(fact.id){try diagnostics.add(code:"app.unimplemented",kind:.appUnimplemented,severity:.information,slot:.init(i),evidence:evidence)}
            }
        }
        let categories=Set(catalog.factories.map(\.category))
        for category in categories.sorted() {
            let factories=catalog.factories.filter{$0.category==category}
            guard let f=factories.first else{continue}
            let path=Self.segments(f.root).dropLast().compactMap{ $0.scalarProjection }
            guard let list=rootPath(Array(path))else{continue}
            for i in tree.array(list){try control.tick();guard let typeIndex=tree.child(i,"type"),let type=tree.strings[typeIndex]else{continue}
                let found=factories.filter{NativeKeyIdentity($0.type)==type}
                if found.isEmpty{try diagnostics.add(code:"catalog.factoryUnknown",kind:.sourceGap,severity:.warning,slot:.init(typeIndex))}
                else if found.first?.status=="removed_stub"{try diagnostics.add(code:"catalog.removedFactory",kind:.coreSourceConstraint,slot:.init(typeIndex))}
            }
        }
    }

    func branchMatches(_ branches:[NativeValidationCatalogFact.Branch],at node:Int)throws->Bool{
        for branch in branches where !branch.type.isEmpty {
            let pattern=Self.segments(branch.at);var current:Int?=node;var found=false
            while let i=current {
                try control.tick()
                if tree.document.nodes[i].kind == .object,
                   Self.matches(pattern,try trail(i)),
                   let t=tree.child(i,"type"),let type=tree.strings[t],type==NativeKeyIdentity(branch.type){found=true;break}
                current=tree.document.nodes[i].parentIndex
            }
            if !found{return false}
        };return true
    }
    static func segments(_ pointer:String)->[NativeKeyIdentity]{pointer.split(separator:"/",omittingEmptySubsequences:false).dropFirst().map{.init(String($0).replacingOccurrences(of:"~1",with:"/").replacingOccurrences(of:"~0",with:"~"))}}
    func trail(_ index:Int)throws->[ValidationPathStep]{if let cached=trails[index]{return cached};let path=try tree.trail(index,control:control);trails[index]=path;return path}
    static func matches(_ pattern:[NativeKeyIdentity],_ path:[ValidationPathStep])->Bool{
        guard pattern.count==path.count else{return false}
        for (p,s)in zip(pattern,path){
            if p == .init("*"){if s.edge != .arrayElement{return false}}
            else if p == .init("{key}"){if s.edge != .objectMember{return false}}
            else if p != s.key{return false}
        };return true
    }

    func guardedBoundaries() throws {
        var endpoints: [Int] = []
        for path in [["endpoints"], ["outbounds"], ["inbounds"]] {
            if let list = rootPath(path) {
                endpoints.append(contentsOf: tree.array(list))
            }
        }
        for i in endpoints {
            try control.tick()
            guard tree.document.nodes[i].kind == .object else { continue }
            let type = tree.child(i, "type").flatMap { tree.scalar($0) }?.lowercased()

            // 1. Tailscale endpoint with producer/auth/host-key
            if type == "tailscale" {
                let hasProducerOrAuth = tree.child(i, "producer") != nil
                    || tree.child(i, "auth_key") != nil
                    || tree.child(i, "authKey") != nil
                    || tree.child(i, "auth") != nil
                    || tree.child(i, "host_key") != nil
                    || tree.child(i, "hostKey") != nil
                    || tree.child(i, "private_key") != nil
                    || tree.child(i, "privateKey") != nil
                if hasProducerOrAuth {
                    let slotNode = tree.child(i, "producer")
                        ?? tree.child(i, "auth_key")
                        ?? tree.child(i, "host_key")
                        ?? tree.child(i, "auth")
                        ?? tree.child(i, "private_key")
                        ?? i
                    try diagnostics.add(
                        code: "guardedBoundaryRejection:tailscale:endpointProducerAuthorizationRequired",
                        kind: .coreSourceConstraint,
                        severity: .warning,
                        slot: .init(slotNode),
                        evidence: source("guardedBoundary:tailscale")
                    )
                }
            }

            // 2. WireGuard with unmanaged private key / private_key_path
            if type == "wireguard" {
                let pk = tree.child(i, "private_key")
                    ?? tree.child(i, "private_key_path")
                    ?? tree.child(i, "privateKey")
                    ?? tree.child(i, "privateKeyPath")
                if let pk {
                    try diagnostics.add(
                        code: "guardedBoundaryRejection:wireguard:unmanagedPrivateKey",
                        kind: .coreSourceConstraint,
                        severity: .warning,
                        slot: .init(pk),
                        evidence: source("guardedBoundary:wireguard")
                    )
                }
            }

            // 3. OpenVPN: serverSystem and unmanagedPrivateKey
            if type == "openvpn" || type == "openvpn-client" || type == "openvpn-server" {
                let isServerSystem = tree.child(i, "server_system") != nil
                    || tree.child(i, "serverSystem") != nil
                    || type == "openvpn-server"
                    || (tree.child(i, "system") != nil)
                if isServerSystem {
                    let slotNode = tree.child(i, "server_system")
                        ?? tree.child(i, "serverSystem")
                        ?? tree.child(i, "system")
                        ?? i
                    try diagnostics.add(
                        code: "guardedBoundaryRejection:openvpn:serverSystem",
                        kind: .coreSourceConstraint,
                        severity: .warning,
                        slot: .init(slotNode),
                        evidence: source("guardedBoundary:openvpn:serverSystem")
                    )
                }

                var openvpnKeySlot: Int? = nil
                for k in ["static_key", "static_key_path", "staticKey", "staticKeyPath", "private_key", "private_key_path", "privateKey", "privateKeyPath", "key", "key_path", "keyPath", "certificate", "certificate_path", "certificatePath", "cert", "cert_path"] {
                    if let c = tree.child(i, k) {
                        openvpnKeySlot = c
                        break
                    }
                }
                if openvpnKeySlot == nil, let tlsNode = tree.child(i, "tls"), tree.document.nodes[tlsNode].kind == .object {
                    for k in ["key", "key_path", "keyPath", "private_key", "private_key_path", "privateKey", "privateKeyPath", "certificate", "certificate_path", "certificatePath", "cert", "cert_path"] {
                        if let c = tree.child(tlsNode, k) {
                            openvpnKeySlot = c
                            break
                        }
                    }
                }
                if let keySlot = openvpnKeySlot {
                    try diagnostics.add(
                        code: "guardedBoundaryRejection:openvpn:unmanagedPrivateKey",
                        kind: .coreSourceConstraint,
                        severity: .warning,
                        slot: .init(keySlot),
                        evidence: source("guardedBoundary:openvpn:unmanagedPrivateKey")
                    )
                }
            }

            // 4. OpenConnect: anyconnect default scan
            if type == "openconnect" {
                let flavor = tree.child(i, "flavor").flatMap { tree.scalar($0) }?.lowercased()
                let hasScan = tree.child(i, "scan") != nil
                    || tree.child(i, "anyconnect_scan") != nil
                    || tree.child(i, "anyconnectDefaultScan") != nil
                    || tree.child(i, "csd") != nil
                let isAnyConnect = (flavor == nil || flavor == "anyconnect")
                if isAnyConnect || hasScan {
                    let slotNode = tree.child(i, "scan")
                        ?? tree.child(i, "anyconnect_scan")
                        ?? tree.child(i, "flavor")
                        ?? i
                    try diagnostics.add(
                        code: "guardedBoundaryRejection:openconnect:anyconnectDefaultScan",
                        kind: .coreSourceConstraint,
                        severity: .warning,
                        slot: .init(slotNode),
                        evidence: source("guardedBoundary:openconnect")
                    )
                }
            }
        }

        // 5. certificate_providers is non-empty
        if let list = rootPath(["certificate_providers"]) {
            let items = tree.array(list)
            if !items.isEmpty {
                for i in items {
                    try control.tick()
                    guard tree.document.nodes[i].kind == .object else { continue }
                    let type = tree.child(i, "type").flatMap { tree.scalar($0) }?.lowercased()
                    let hasKeyProducer = tree.child(i, "producer") != nil
                        || tree.child(i, "account_key") != nil
                        || tree.child(i, "accountKey") != nil
                        || tree.child(i, "key_type") != nil
                        || tree.child(i, "keyType") != nil
                        || tree.child(i, "origin_ca_key") != nil
                        || tree.child(i, "originCaKey") != nil
                        || tree.child(i, "certificate_key_producer") != nil

                    if hasKeyProducer {
                        let slotNode = tree.child(i, "producer")
                            ?? tree.child(i, "account_key")
                            ?? tree.child(i, "key_type")
                            ?? tree.child(i, "origin_ca_key")
                            ?? i
                        try diagnostics.add(
                            code: "guardedBoundaryRejection:certificate_providers:certificateKeyProducerAuthorizationRequired",
                            kind: .coreSourceConstraint,
                            severity: .warning,
                            slot: .init(slotNode),
                            evidence: source("guardedBoundary:certificate_providers:producer")
                        )
                    }

                    let isACMEOrCloudflare = type == "acme" || type == "cloudflare-origin-ca" || type == "cloudflare"
                    if isACMEOrCloudflare || !hasKeyProducer {
                        try diagnostics.add(
                            code: "guardedBoundaryRejection:certificate_providers:unauthorizedProvider",
                            kind: .coreSourceConstraint,
                            severity: .warning,
                            slot: .init(i),
                            evidence: source("guardedBoundary:certificate_providers:unauthorizedProvider")
                        )
                    }
                }
            }
        }
    }
}

