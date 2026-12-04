import CryptoKit
import Foundation
import Security
import TidewayNativeDocument
import TidewayNativeValidation

package enum TidewayNodeProtocol: String, CaseIterable, Identifiable, Codable, Sendable {
    case shadowsocks
    case vmess
    case vless
    case trojan
    case hysteria2
    case tuic
    case snell
    case wireguard
    case socks
    case http
    case anytls
    case aether

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .shadowsocks: return "Shadowsocks"
        case .vmess: return "VMess"
        case .vless: return "VLESS"
        case .trojan: return "Trojan"
        case .hysteria2: return "Hysteria 2"
        case .tuic: return "TUIC"
        case .snell: return "Snell"
        case .wireguard: return "WireGuard"
        case .socks: return "SOCKS5"
        case .http: return "HTTP / HTTPS"
        case .anytls: return "AnyTLS"
        case .aether: return "Aether"
        }
    }

    package var isEndpoint: Bool { self == .wireguard }
}

package struct TidewayProxyNodeDraft: Equatable, Codable, Sendable {
    package var originalTag: String? = nil
    package var pointer: String? = nil
    package var proto: TidewayNodeProtocol = .shadowsocks
    package var tag: String = ""
    package var server: String = ""
    package var serverPort: Int = 443
    package var password: String = ""
    package var uuid: String = ""
    package var method: String = "2022-blake3-aes-128-gcm"
    package var username: String = ""
    package var flow: String = ""
    package var packetEncoding: String = "xudp"
    package var upMbps: Int? = nil
    package var downMbps: Int? = nil
    package var obfsPassword: String = ""
    package var obfsMode: String = ""
    package var psk: String = ""
    package var snellVersion: Int = 4
    package var congestionControl: String = "bbr"
    package var udpRelayMode: String = "native"
    package var wgLocalAddress: String = "10.0.0.2/32"
    package var wgPrivateKey: String = ""
    package var wgPeerPublicKey: String = ""
    package var wgMTU: Int = 1408
    package var tlsEnabled: Bool = false
    package var tlsServerName: String = ""
    package var tlsInsecure: Bool = false
    package var tlsALPN: String = ""
    package var utlsFingerprint: String = ""
    package var realityEnabled: Bool = false
    package var realityPublicKey: String = ""
    package var realityShortID: String = ""
    package var transportType: String = ""
    package var transportPath: String = ""
    package var transportHost: String = ""
    package var tcpFastOpen: Bool = false
    package var udpFragment: Bool = false
    package var detour: String = ""
    package var serverPorts: String = ""
    package var hopInterval: String = ""
    package var aetherKey: String = ""
    package var aetherCipher: String = "auto"
    package var aetherPublicKey: String = ""
    package var aetherNetwork: String = ""
    package var aetherHeartbeatInterval: String = ""
    package var aetherDisableShaping: Bool = false
    package var aetherMultiplexEnabled: Bool = false
    package var aetherMultiplexProtocol: String = "h2mux"
    package var aetherMultiplexMaxConnections: Int? = nil
    package var aetherMultiplexMinStreams: Int? = nil
    package var aetherMultiplexMaxStreams: Int? = nil
    package var aetherMultiplexPadding: Bool = false
    package var multiplexBrutalEnabled: Bool = false
    package var multiplexBrutalUpMbps: Int? = nil
    package var multiplexBrutalDownMbps: Int? = nil
    package var aetherUDPOverTCPEnabled: Bool = false
    package var aetherUDPOverTCPVersion: Int? = nil

    package init() {}
}

package struct TidewayProxyNodeSummary: Identifiable, Equatable, Sendable {
    package let id: String
    package let pointer: String
    package let tag: String
    package let type: String
    package let protocolBadge: String
    package let endpointSummary: String
    package let tlsBadge: String?
    package let isKnownProtocol: Bool
    package let draft: TidewayProxyNodeDraft?

    package init(
        id: String,
        pointer: String,
        tag: String,
        type: String,
        protocolBadge: String,
        endpointSummary: String,
        tlsBadge: String?,
        isKnownProtocol: Bool,
        draft: TidewayProxyNodeDraft?
    ) {
        self.id = id
        self.pointer = pointer
        self.tag = tag
        self.type = type
        self.protocolBadge = protocolBadge
        self.endpointSummary = endpointSummary
        self.tlsBadge = tlsBadge
        self.isKnownProtocol = isKnownProtocol
        self.draft = draft
    }
}

package enum TidewayPolicyGroupKind: String, CaseIterable, Identifiable, Sendable {
    case selector = "selector"
    case urltest = "urltest"
    case fallback = "fallback"

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .selector: return "手動選擇"
        case .urltest: return "自動測速"
        case .fallback: return "主備容災"
        }
    }
}

package struct TidewayPolicyGroupDraft: Equatable, Sendable {
    package var originalTag: String? = nil
    package var tag: String = ""
    package var kind: TidewayPolicyGroupKind = .selector
    package var members: [String] = []
    package var defaultMember: String = ""
    package var testURL: String = "https://www.gstatic.com/generate_204"
    package var interval: String = "300s"
    package var tolerance: Int = 50
    package var idleTimeout: String = ""
    package var maxDelay: Int = 0
    package var failTimes: Int = 2
    package var recoverTimes: Int = 2
    package var interruptExistConnections: Bool = true

    package init() {}
}

package struct TidewayPolicyGroupSummary: Identifiable, Equatable, Sendable {
    package let id: String
    package let pointer: String
    package let tag: String
    package let kind: TidewayPolicyGroupKind
    package let members: [String]
    package let defaultMember: String?
    package let draft: TidewayPolicyGroupDraft

    package init(
        id: String,
        pointer: String,
        tag: String,
        kind: TidewayPolicyGroupKind,
        members: [String],
        defaultMember: String?,
        draft: TidewayPolicyGroupDraft
    ) {
        self.id = id
        self.pointer = pointer
        self.tag = tag
        self.kind = kind
        self.members = members
        self.defaultMember = defaultMember
        self.draft = draft
    }
}

package enum TidewayRuleKind: String, CaseIterable, Identifiable, Sendable {
    case domainSuffix = "DOMAIN-SUFFIX"
    case domainKeyword = "DOMAIN-KEYWORD"
    case domain = "DOMAIN"
    case ipCIDR = "IP-CIDR"
    case ipPrivate = "IP-PRIVATE"
    case processName = "PROCESS-NAME"
    case processPath = "PROCESS-PATH"
    case dstPort = "DST-PORT"
    case protocolMatch = "PROTOCOL"
    case ruleSet = "RULE-SET"
    case compound = "COMPOUND"

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .domainSuffix: return "網域後綴 (DOMAIN-SUFFIX)"
        case .domainKeyword: return "網域關鍵字 (DOMAIN-KEYWORD)"
        case .domain: return "完整網域 (DOMAIN)"
        case .ipCIDR: return "IP 網段 (IP-CIDR)"
        case .ipPrivate: return "私有／區域網 IP (IP-PRIVATE)"
        case .processName: return "程式名稱 (PROCESS-NAME)"
        case .processPath: return "程式路徑 (PROCESS-PATH)"
        case .dstPort: return "目標埠號 (DST-PORT)"
        case .protocolMatch: return "網路協定 (PROTOCOL)"
        case .ruleSet: return "規則集 (RULE-SET)"
        case .compound: return "複合條件 (COMPOUND)"
        }
    }
}

package struct TidewayRuleDraft: Equatable, Sendable {
    package var index: Int? = nil
    package var kind: TidewayRuleKind = .domainSuffix
    package var matchValue: String = ""
    package var explicitMatchItems: [String]? = nil
    package var targetPolicy: String = "Proxy"
    package var actionKind: String = "route"
    package var invert: Bool = false
    package var logicalMode: String = "and"
    package var logicalSubRules: [TidewayRuleDraft] = []

    package init() {}

    package mutating func appendPickedProcessMatchItem(_ chosenValue: String) {
        let trimmedChoice = chosenValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedChoice.isEmpty else { return }
        var items = TidewayCSTModel.resolvedProcessMatchItems(
            matchValue: matchValue,
            explicitItems: explicitMatchItems
        )
        if !items.contains(trimmedChoice) {
            items.append(trimmedChoice)
        }
        explicitMatchItems = items
        matchValue = items.joined(separator: ", ")
    }
}

package struct TidewayRuleSummary: Identifiable, Equatable, Sendable {
    package let id: String
    package let index: Int
    package let pointer: String
    package let kind: TidewayRuleKind
    package let matchSummary: String
    package let targetDisplay: String
    package let isSystemAction: Bool
    package let isCompound: Bool
    package let draft: TidewayRuleDraft

    package init(
        id: String,
        index: Int,
        pointer: String,
        kind: TidewayRuleKind,
        matchSummary: String,
        targetDisplay: String,
        isSystemAction: Bool,
        isCompound: Bool,
        draft: TidewayRuleDraft
    ) {
        self.id = id
        self.index = index
        self.pointer = pointer
        self.kind = kind
        self.matchSummary = matchSummary
        self.targetDisplay = targetDisplay
        self.isSystemAction = isSystemAction
        self.isCompound = isCompound
        self.draft = draft
    }
}

package struct TidewayRuleSetDraft: Equatable, Sendable {
    package var originalTag: String? = nil
    package var tag: String = ""
    package var isRemote: Bool = true
    package var format: String = "binary"
    package var url: String = ""
    package var path: String = ""
    package var updateInterval: String = "1d"
    package var downloadDetour: String = ""

    package init() {}
}

package struct TidewayRuleSetSummary: Identifiable, Equatable, Sendable {
    package let id: String
    package let pointer: String
    package let tag: String
    package let isRemote: Bool
    package let format: String
    package let sourceDisplay: String
    package let draft: TidewayRuleSetDraft

    package init(
        id: String,
        pointer: String,
        tag: String,
        isRemote: Bool,
        format: String,
        sourceDisplay: String,
        draft: TidewayRuleSetDraft
    ) {
        self.id = id
        self.pointer = pointer
        self.tag = tag
        self.isRemote = isRemote
        self.format = format
        self.sourceDisplay = sourceDisplay
        self.draft = draft
    }
}

package enum TidewayDNSPreset: String, CaseIterable, Identifiable, Sendable {
    case cloudflare
    case google
    case alidns
    case dnspod
    case systemOnly = "system"
    case custom

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .cloudflare: return "Cloudflare 1.1.1.1 (DoH)"
        case .google: return "Google 8.8.8.8 (DoH)"
        case .alidns: return "阿里雲 223.5.5.5 (DoH)"
        case .dnspod: return "DNSPod 1.12.12.12 (DoH)"
        case .systemOnly: return "僅系統預設 DNS"
        case .custom: return "自訂 DoH URL"
        }
    }

    var dohURL: String? {
        switch self {
        case .cloudflare: return "https://1.1.1.1/dns-query"
        case .google: return "https://8.8.8.8/dns-query"
        case .alidns: return "https://223.5.5.5/dns-query"
        case .dnspod: return "https://1.12.12.12/dns-query"
        case .systemOnly: return nil
        case .custom: return nil
        }
    }
}

package enum TidewayDirectDNSPreset: String, CaseIterable, Identifiable, Sendable {
    case system
    case alidnsUDP = "alidns-udp"
    case dnspodUDP = "dnspod-udp"
    case alidnsDoH = "alidns-doh"
    case dnspodDoH = "dnspod-doh"
    case custom

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .system: return "系統預設 DNS (自動)"
        case .alidnsUDP: return "阿里雲 223.5.5.5 (UDP)"
        case .dnspodUDP: return "騰訊 DNSPod 119.29.29.29 (UDP)"
        case .alidnsDoH: return "阿里雲 223.5.5.5 (DoH)"
        case .dnspodDoH: return "騰訊 DNSPod 1.12.12.12 (DoH)"
        case .custom: return "自訂本地 DNS 位址"
        }
    }

    var addressSpec: String? {
        switch self {
        case .system: return nil
        case .alidnsUDP: return "223.5.5.5"
        case .dnspodUDP: return "119.29.29.29"
        case .alidnsDoH: return "https://223.5.5.5/dns-query"
        case .dnspodDoH: return "https://1.12.12.12/dns-query"
        case .custom: return nil
        }
    }
}

package struct TidewayHostMapping: Identifiable, Equatable, Sendable {
    package var id: String { domain }
    package var domain: String
    package var ips: [String]

    package init(domain: String, ips: [String]) {
        self.domain = domain
        self.ips = ips
    }
}

package struct TidewayDNSNetworkState: Equatable, Sendable {
    package var systemProxyEnabled: Bool = false
    package var enhancedTUNEnabled: Bool = false
    package var mixedPort: Int = 7890
    package var allowLAN: Bool = false
    package var tunAddress: String = "198.18.0.1/15"
    package var tunMTU: Int = 9000
    package var tunAutoRoute: Bool = true
    package var tunStack: String = "mixed"
    package var tunStrictRoute: Bool = false
    package var tunRouteExcludeAddress: [String] = []
    package var findProcess: Bool = true
    package var defaultOutboundMode: String = "Rule"
    package var dnsPreset: TidewayDNSPreset = .cloudflare
    package var customDoHURL: String = ""
    package var directDNSPreset: TidewayDirectDNSPreset = .system
    package var customDirectDNSAddress: String = ""
    package var fakeIPEnabled: Bool = false
    package var fakeIPExcludeDomains: [String] = []
    package var dnsStrategy: String = "prefer_ipv4"
    package var hosts: [TidewayHostMapping] = []

    package init() {}
}

package struct TidewayDocumentProjection: Equatable, Sendable {
    package var nodes: [TidewayProxyNodeSummary] = []
    package var policyGroups: [TidewayPolicyGroupSummary] = []
    package var rules: [TidewayRuleSummary] = []
    package var ruleSets: [TidewayRuleSetSummary] = []
    package var finalOutbound: String = "Proxy"
    package var availablePolicyTargets: [String] = ["Proxy", "DIRECT", "REJECT"]
    package var networkDNS: TidewayDNSNetworkState = .init()
    package var hasAPIService: Bool = false

    package init() {}
}

@MainActor
package enum TidewayCSTModel {
    private static let nonNodeOutboundTypes: Set<String> = ["direct", "block", "dns", "selector", "urltest", "fallback"]
    private static let policyGroupTypes: Set<String> = ["selector", "urltest", "fallback"]
    private static let nonMatchRuleKeys: Set<String> = [
        "type", "action", "outbound", "invert", "override_address", "override_port",
        "sniffer", "timeout", "strategy", "disable_cache", "rewrite_ttl", "client_subnet",
        "server", "method", "no_drop", "mode", "rules",
        "rcode", "answer", "ns", "extra", "predefined"
    ]
    private static let standardRuleMatchKeys: Set<String> = [
        "domain_suffix", "domain_keyword", "domain", "ip_cidr", "ip_is_private",
        "process_name", "process_path", "process_path_regex",
        "port", "port_range", "protocol", "network", "rule_set"
    ]
    package static let multiplexSupportedProtocols: Set<TidewayNodeProtocol> = [
        .shadowsocks, .vmess, .vless, .trojan, .aether
    ]
    package static let udpOverTCPSupportedProtocols: Set<TidewayNodeProtocol> = [
        .shadowsocks, .socks, .aether
    ]
    private static let managedOutboundNodeKeys: Set<String> = [
        "type", "tag", "server", "server_port", "password", "uuid", "method", "security",
        "username", "flow", "packet_encoding", "up_mbps", "down_mbps", "obfs",
        "server_ports", "hop_interval", "multiplex", "udp_over_tcp",
        "psk", "version", "obfs_mode", "mode", "congestion_control", "udp_relay_mode",
        "tls", "transport", "tcp_fast_open", "udp_fragment", "detour", "realm"
    ]
    private static let managedWireGuardKeys: Set<String> = [
        "type", "tag", "address", "private_key", "mtu", "peers",
        "tcp_fast_open", "udp_fragment", "detour"
    ]
    private static let managedAetherKeys: Set<String> = [
        "type", "tag", "server", "server_port", "password", "key", "cipher", "public_key",
        "network", "heartbeat_interval", "disable_shaping", "multiplex", "udp_over_tcp",
        "tcp_fast_open", "udp_fragment", "detour",
        "tls", "transport", "fallback"
    ]
    private static let protocolSpecificSwitchCleanupKeys: Set<String> = [
        "alter_id", "network", "udp_over_tcp", "multiplex",
        "global_padding", "authenticated_length", "zero_rtt_handshake",
        "heartbeat", "brutal_debug", "idle_session_check_interval",
        "idle_session_timeout", "min_idle_session", "plugin", "plugin_opts",
        "path", "headers",
        "obfs_host", "reuse", "userkey",
        "udp_over_stream", "client_metadata",
        "server_ports", "hop_interval", "hop_interval_max",
        "bbr_profile", "disable_chrome_parrot",
        "idle_timeout", "keep_alive_period", "stream_receive_window",
        "connection_receive_window", "max_concurrent_streams",
        "initial_packet_size", "disable_path_mtu_discovery"
    ]

    // MARK: - Inspection

    package static func inspect(_ editor: NativeEditorController) -> TidewayDocumentProjection {
        var projection = TidewayDocumentProjection()
        guard let root = decodeObject(editor, pointer: "") else {
            return projection
        }

        let services = root["services"] as? [[String: Any]] ?? []
        projection.hasAPIService = services.contains { ($0["type"] as? String) == "api" }

        let inbounds = root["inbounds"] as? [[String: Any]] ?? []
        let mixed = inbounds.first { ($0["type"] as? String) == "mixed" }
        let tun = inbounds.first { ($0["type"] as? String) == "tun" }

        var netDNS = TidewayDNSNetworkState()
        if let mixed {
            netDNS.systemProxyEnabled = (mixed["set_system_proxy"] as? Bool) ?? false
            netDNS.mixedPort = intValue(mixed["listen_port"]) ?? 7890
            let listen = (mixed["listen"] as? String) ?? "127.0.0.1"
            netDNS.allowLAN = listen == "0.0.0.0" || listen == "::"
        }
        if let tun {
            netDNS.enhancedTUNEnabled = true
            if let addresses = tun["address"] as? [String], let first = addresses.first, !first.isEmpty {
                netDNS.tunAddress = first
            } else if let addr = tun["address"] as? String, !addr.isEmpty {
                netDNS.tunAddress = addr
            }
            netDNS.tunMTU = intValue(tun["mtu"]) ?? 9000
            netDNS.tunAutoRoute = (tun["auto_route"] as? Bool) ?? true
            if let stack = tun["stack"] as? String, !stack.isEmpty {
                netDNS.tunStack = stack
            } else {
                netDNS.tunStack = "mixed"
            }
            netDNS.tunStrictRoute = (tun["strict_route"] as? Bool) ?? false
            netDNS.tunRouteExcludeAddress = stringArray(tun["route_exclude_address"])
        }

        if let experimental = root["experimental"] as? [String: Any],
           let clashAPI = experimental["clash_api"] as? [String: Any],
           let mode = clashAPI["default_mode"] as? String, !mode.isEmpty {
            netDNS.defaultOutboundMode = normalizeMode(mode)
        }

        if let dns = root["dns"] as? [String: Any] {
            if let strategy = dns["strategy"] as? String, !strategy.isEmpty {
                netDNS.dnsStrategy = strategy
            }
            let servers = dns["servers"] as? [[String: Any]] ?? []
            netDNS.fakeIPEnabled = servers.contains { ($0["type"] as? String) == "fakeip" }
            let dnsRules = dns["rules"] as? [[String: Any]] ?? []
            if let fakeIPRule = dnsRules.first(where: { ($0["server"] as? String) == "fakeip-dns" && ($0["type"] as? String) == "logical" }),
               let subRules = fakeIPRule["rules"] as? [[String: Any]] {
                var excluded: [String] = []
                for sub in subRules where (sub["invert"] as? Bool) == true {
                    excluded.append(contentsOf: stringArray(sub["domain_suffix"]))
                    excluded.append(contentsOf: stringArray(sub["domain"]))
                }
                netDNS.fakeIPExcludeDomains = excluded
            }

            var hostMappings: [TidewayHostMapping] = []
            if let hostsServer = servers.first(where: { ($0["type"] as? String) == "hosts" }),
               let predefined = hostsServer["predefined"] as? [String: Any] {
                for domain in predefined.keys.sorted() {
                    if let ips = predefined[domain] as? [String] {
                        hostMappings.append(TidewayHostMapping(domain: domain, ips: ips))
                    } else if let single = predefined[domain] as? String {
                        hostMappings.append(TidewayHostMapping(domain: domain, ips: [single]))
                    }
                }
            }
            netDNS.hosts = hostMappings

            let finalTag = (dns["final"] as? String) ?? "system"
            if finalTag == "system" {
                netDNS.dnsPreset = .systemOnly
            } else if let remote = servers.first(where: { ($0["tag"] as? String) == finalTag && ($0["tag"] as? String) != "direct-dns" })
                        ?? servers.first(where: { ($0["tag"] as? String) == "remote-dns" })
                        ?? servers.first(where: { ($0["type"] as? String) == "https" && ($0["tag"] as? String) != "direct-dns" }) {
                let type = remote["type"] as? String ?? ""
                if type == "https", let server = remote["server"] as? String, !server.isEmpty {
                    let port = intValue(remote["server_port"]) ?? 443
                    let rawPath = (remote["path"] as? String) ?? "/dns-query"
                    let path = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
                    let rebuilt = port == 443 ? "https://\(server)\(path)" : "https://\(server):\(port)\(path)"
                    switch (server, path) {
                    case ("1.1.1.1", "/dns-query"):
                        netDNS.dnsPreset = .cloudflare
                    case ("8.8.8.8", "/dns-query"):
                        netDNS.dnsPreset = .google
                    case ("223.5.5.5", "/dns-query"):
                        netDNS.dnsPreset = .alidns
                    case ("1.12.12.12", "/dns-query"):
                        netDNS.dnsPreset = .dnspod
                    default:
                        netDNS.dnsPreset = .custom
                        netDNS.customDoHURL = rebuilt
                    }
                } else if type == "local" {
                    netDNS.dnsPreset = .systemOnly
                }
            }

            if let directServer = servers.first(where: { ($0["tag"] as? String) == "direct-dns" }) {
                let parsedDirect = inspectDirectDNSServer(directServer)
                netDNS.directDNSPreset = parsedDirect.preset
                netDNS.customDirectDNSAddress = parsedDirect.customAddress
            } else {
                netDNS.directDNSPreset = .system
                netDNS.customDirectDNSAddress = ""
            }
        }
        if let route = root["route"] as? [String: Any] {
            netDNS.findProcess = (route["find_process"] as? Bool) ?? false
        } else {
            netDNS.findProcess = false
        }
        projection.networkDNS = netDNS

        // Outbounds & Policy Groups
        var directTargets: [String] = []
        var blockTargets: [String] = []
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        for (idx, item) in outbounds.enumerated() {
            let pointer = "/outbounds/\(idx)"
            let type = (item["type"] as? String) ?? ""
            let tag = (item["tag"] as? String) ?? ""
            guard !tag.isEmpty else { continue }

            if type == "direct" {
                directTargets.append(tag)
                continue
            }
            if type == "block" {
                blockTargets.append(tag)
                continue
            }
            if type == "dns" { continue }

            if policyGroupTypes.contains(type) {
                let kind = TidewayPolicyGroupKind(rawValue: type) ?? .selector
                let members = stringArray(item["outbounds"])
                let defMember = item["default"] as? String
                var draft = TidewayPolicyGroupDraft()
                draft.originalTag = tag
                draft.tag = tag
                draft.kind = kind
                draft.members = members
                draft.defaultMember = defMember ?? members.first ?? ""
                switch kind {
                case .selector:
                    draft.interruptExistConnections = (item["interrupt_exist_connections"] as? Bool) ?? false
                case .urltest:
                    draft.testURL = (item["url"] as? String) ?? "https://www.gstatic.com/generate_204"
                    draft.interval = (item["interval"] as? String) ?? "300s"
                    draft.tolerance = intValue(item["tolerance"]) ?? 50
                    draft.idleTimeout = (item["idle_timeout"] as? String) ?? ""
                    draft.interruptExistConnections = (item["interrupt_exist_connections"] as? Bool) ?? false
                case .fallback:
                    draft.testURL = (item["url"] as? String) ?? "https://www.gstatic.com/generate_204"
                    draft.interval = (item["interval"] as? String) ?? "180s"
                    draft.idleTimeout = (item["idle_timeout"] as? String) ?? ""
                    draft.maxDelay = intValue(item["max_delay"]) ?? 0
                    draft.failTimes = intValue(item["fail_times"]) ?? 2
                    draft.recoverTimes = intValue(item["recover_times"]) ?? 2
                    draft.interruptExistConnections = (item["interrupt_exist_connections"] as? Bool) ?? true
                }
                projection.policyGroups.append(TidewayPolicyGroupSummary(
                    id: pointer,
                    pointer: pointer,
                    tag: tag,
                    kind: kind,
                    members: members,
                    defaultMember: defMember,
                    draft: draft
                ))
                continue
            }

            projection.nodes.append(parseNodeSummary(dict: item, pointer: pointer, isEndpoint: false))
        }

        // Endpoints (WireGuard)
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        for (idx, item) in endpoints.enumerated() {
            let pointer = "/endpoints/\(idx)"
            let type = (item["type"] as? String) ?? ""
            let tag = (item["tag"] as? String) ?? ""
            guard !tag.isEmpty else { continue }
            if type == "wireguard" {
                projection.nodes.append(parseNodeSummary(dict: item, pointer: pointer, isEndpoint: true))
            }
        }

        // Route, Rules, RuleSets
        if let route = root["route"] as? [String: Any] {
            if let final = route["final"] as? String, !final.isEmpty {
                projection.finalOutbound = final
            }

            let ruleSets = route["rule_set"] as? [[String: Any]] ?? []
            for (idx, item) in ruleSets.enumerated() {
                let pointer = "/route/rule_set/\(idx)"
                let tag = (item["tag"] as? String) ?? ""
                let type = (item["type"] as? String) ?? "remote"
                let format = (item["format"] as? String) ?? "binary"
                let isRemote = type == "remote"
                let url = (item["url"] as? String) ?? ""
                let path = (item["path"] as? String) ?? ""
                let interval = (item["update_interval"] as? String) ?? "1d"
                let downloadDetour: String
                if isRemote {
                    if let httpClient = item["http_client"] as? [String: Any],
                       let detour = httpClient["detour"] as? String {
                        downloadDetour = detour
                    } else if let legacyDetour = item["download_detour"] as? String {
                        downloadDetour = legacyDetour
                    } else {
                        downloadDetour = ""
                    }
                } else {
                    downloadDetour = ""
                }

                var draft = TidewayRuleSetDraft()
                draft.originalTag = tag
                draft.tag = tag
                draft.isRemote = isRemote
                draft.format = format
                draft.url = url
                draft.path = path
                draft.updateInterval = interval
                draft.downloadDetour = downloadDetour

                projection.ruleSets.append(TidewayRuleSetSummary(
                    id: pointer,
                    pointer: pointer,
                    tag: tag,
                    isRemote: isRemote,
                    format: format,
                    sourceDisplay: isRemote ? url : path,
                    draft: draft
                ))
            }

            let rules = route["rules"] as? [[String: Any]] ?? []
            for (idx, item) in rules.enumerated() {
                let pointer = "/route/rules/\(idx)"
                projection.rules.append(parseRuleSummary(dict: item, index: idx, pointer: pointer, blockTags: Set(blockTargets)))
            }
        }

        var targets: [String] = []
        func appendUnique(_ value: String) {
            if !value.isEmpty && !targets.contains(value) {
                targets.append(value)
            }
        }
        for group in projection.policyGroups { appendUnique(group.tag) }
        if targets.isEmpty { appendUnique("Proxy") }
        for d in directTargets { appendUnique(d) }
        appendUnique("DIRECT")
        appendUnique("REJECT")
        for n in projection.nodes { appendUnique(n.tag) }
        projection.availablePolicyTargets = targets

        return projection
    }

    // MARK: - Commit Step

    package static func commitStep(_ editor: NativeEditorController, edits: [NativeEdit]) async throws {
        guard !edits.isEmpty else { return }
        try await editor.prepare(edits)
        let acknowledgements = Set(editor.pendingPreview?.effects.filter(\.requiresAcknowledgement).map(\.id) ?? [])
        do {
            try await editor.confirm(acknowledgements: acknowledgements)
        } catch {
            await editor.discardPreview()
            throw error
        }
    }

    package static func replaceObjectFragment(
        _ editor: NativeEditorController,
        pointer: String,
        fragmentBytes: Data
    ) async throws {
        let source = NativeByteSource(fragmentBytes)
        let parsed = NativeDocumentParser.parse(source)
        guard parsed.diagnostics.isEmpty, let doc = parsed.document else {
            let reason = parsed.diagnostics.first.map(\.code) ?? "syntaxError"
            throw NativeUIFailure.catalog("片段 JSONC 語法無效（\(reason)），請先修正標記的語法錯誤")
        }
        let rootNode = doc.nodes[doc.rootIndex]
        guard rootNode.kind == .object else {
            throw NativeUIFailure.catalog("片段頂層必須為 JSON 物件 { ... }")
        }
        let outsideNonWhitespace = doc.tokens.contains { token in
            let outside = token.span.upper <= rootNode.span.lower || token.span.lower >= rootNode.span.upper
            return outside && token.kind != .whitespace && token.kind != .byteOrderMark
        }
        guard !outsideNonWhitespace else {
            throw NativeUIFailure.catalog("片段大括號 { ... } 外不可包含註解或多餘字元；請將註解移至物件內部")
        }
        let trimmedToken = try source.data(in: rootNode.span)
        let ref = try editor.unique(pointer)
        try await commitStep(editor, edits: [.replaceValue(ref, token: trimmedToken)])
    }

    // MARK: - Base Scaffolding

    package static func ensureBaseScaffolding(
        _ editor: NativeEditorController,
        defaultFindProcess: Bool = true
    ) async throws {
        guard let rootDict = decodeObject(editor, pointer: "") else {
            throw NativeUIFailure.noDocument
        }

        let defaultScaffoldRouteRules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"],
            ["clash_mode": "Direct", "outbound": "DIRECT"],
            ["clash_mode": "Global", "outbound": "Proxy"]
        ]

        // Batch missing top-level sections on an empty or partial root first
        var missingRootMembers: [NativeNewMember] = []
        if rootDict["log"] == nil {
            missingRootMembers.append(try newMember("log", token: objectToken(["level": "info", "timestamp": true])))
        }
        if rootDict["services"] == nil {
            let apiService: [[String: Any]] = [[
                "type": "api",
                "tag": "tideway-api",
                "listen": "127.0.0.1",
                "listen_port": 19090
            ]]
            missingRootMembers.append(try newMember("services", token: arrayToken(apiService)))
        }
        if rootDict["experimental"] == nil {
            missingRootMembers.append(try newMember("experimental", token: objectToken(["clash_api": ["default_mode": "Rule"]])))
        }
        if rootDict["inbounds"] == nil {
            let inbounds: [[String: Any]] = [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": 7890,
                "set_system_proxy": false
            ]]
            missingRootMembers.append(try newMember("inbounds", token: arrayToken(inbounds)))
        }
        if rootDict["outbounds"] == nil {
            let outbounds: [[String: Any]] = [
                ["type": "direct", "tag": "DIRECT", "domain_resolver": "system"],
                ["type": "selector", "tag": "Proxy", "outbounds": ["DIRECT"], "default": "DIRECT"]
            ]
            missingRootMembers.append(try newMember("outbounds", token: arrayToken(outbounds)))
        }
        if rootDict["dns"] == nil {
            let dns: [String: Any] = [
                "servers": [["type": "local", "tag": "system"]],
                "final": "system",
                "strategy": "prefer_ipv4"
            ]
            missingRootMembers.append(try newMember("dns", token: objectToken(dns)))
        }
        if rootDict["route"] == nil {
            let route: [String: Any] = [
                "find_process": defaultFindProcess,
                "default_domain_resolver": "system",
                "auto_detect_interface": true,
                "final": "Proxy",
                "rules": defaultScaffoldRouteRules
            ]
            missingRootMembers.append(try newMember("route", token: objectToken(route)))
        }

        if !missingRootMembers.isEmpty {
            let rootRef = try editor.rootReference()
            try await commitStep(editor, edits: [.insertMembers(parent: rootRef, members: missingRootMembers)])
        }

        // Fill missing subfields on already-existing sections without overwriting comments or unknown fields.
        if let services = decodeArray(editor, pointer: "/services"),
           !services.contains(where: { ($0["type"] as? String) == "api" }) {
            let ref = try editor.unique("/services")
            let apiItem = try objectToken([
                "type": "api",
                "tag": "tideway-api",
                "listen": "127.0.0.1",
                "listen_port": 19090
            ])
            try await commitStep(editor, edits: [.insertElement(parent: ref, token: apiItem, beforeIndex: nil)])
        }

        if let experimental = decodeObject(editor, pointer: "/experimental") {
            if experimental["clash_api"] == nil {
                let ref = try editor.unique("/experimental")
                let member = try newMember("clash_api", token: objectToken(["default_mode": "Rule"]))
                try await commitStep(editor, edits: [.insertMember(parent: ref, member: member, beforeMemberID: nil)])
            } else if let clashAPI = decodeObject(editor, pointer: "/experimental/clash_api"), clashAPI["default_mode"] == nil {
                let ref = try editor.unique("/experimental/clash_api")
                let member = try newMember("default_mode", token: try stringToken("Rule"))
                try await commitStep(editor, edits: [.insertMember(parent: ref, member: member, beforeMemberID: nil)])
            }
        }

        if let inbounds = decodeArray(editor, pointer: "/inbounds"),
           !inbounds.contains(where: { ($0["type"] as? String) == "mixed" }) {
            let ref = try editor.unique("/inbounds")
            let mixedItem = try objectToken([
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": 7890,
                "set_system_proxy": false
            ])
            try await commitStep(editor, edits: [.insertElement(parent: ref, token: mixedItem, beforeIndex: nil)])
        }

        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            let hasDirectTag = outbounds.contains { ($0["tag"] as? String) == "DIRECT" }
            if !hasDirectTag {
                let ref = try editor.unique("/outbounds")
                let directToken = try objectToken(["type": "direct", "tag": "DIRECT", "domain_resolver": "system"])
                try await commitStep(editor, edits: [.insertElement(parent: ref, token: directToken, beforeIndex: nil)])
            }
            if let currentOutbounds = decodeArray(editor, pointer: "/outbounds"),
               !currentOutbounds.contains(where: { ($0["tag"] as? String) == "Proxy" }) {
                let existingNodeTags = currentOutbounds.compactMap { obj -> String? in
                    let t = (obj["type"] as? String) ?? ""
                    let tag = (obj["tag"] as? String) ?? ""
                    guard !tag.isEmpty, !nonNodeOutboundTypes.contains(t) else { return nil }
                    return tag
                }
                let endpointTags = (decodeArray(editor, pointer: "/endpoints") ?? []).compactMap { $0["tag"] as? String }.filter { !$0.isEmpty }
                let seedMembers = (existingNodeTags + endpointTags)
                let finalMembers = seedMembers.isEmpty ? ["DIRECT"] : seedMembers
                let ref = try editor.unique("/outbounds")
                let proxyToken = try objectToken([
                    "type": "selector",
                    "tag": "Proxy",
                    "outbounds": finalMembers,
                    "default": finalMembers.first ?? "DIRECT"
                ])
                try await commitStep(editor, edits: [.insertElement(parent: ref, token: proxyToken, beforeIndex: nil)])
            }
        }

        if let dns = decodeObject(editor, pointer: "/dns") {
            if dns["servers"] == nil {
                let ref = try editor.unique("/dns")
                let member = try newMember("servers", token: arrayToken([["type": "local", "tag": "system"]]))
                try await commitStep(editor, edits: [.insertMember(parent: ref, member: member, beforeMemberID: nil)])
            } else if let servers = decodeArray(editor, pointer: "/dns/servers"),
                      !servers.contains(where: { ($0["tag"] as? String) == "system" }) {
                let ref = try editor.unique("/dns/servers")
                let localToken = try objectToken(["type": "local", "tag": "system"])
                try await commitStep(editor, edits: [.insertElement(parent: ref, token: localToken, beforeIndex: nil)])
            }
            if let refreshedDNS = decodeObject(editor, pointer: "/dns") {
                var additions: [NativeNewMember] = []
                if refreshedDNS["final"] == nil {
                    additions.append(try newMember("final", token: try stringToken("system")))
                }
                if refreshedDNS["strategy"] == nil {
                    additions.append(try newMember("strategy", token: try stringToken("prefer_ipv4")))
                }
                if !additions.isEmpty {
                    let ref = try editor.unique("/dns")
                    try await commitStep(editor, edits: [.insertMembers(parent: ref, members: additions)])
                }
            }
        }

        if let route = decodeObject(editor, pointer: "/route") {
            var additions: [NativeNewMember] = []
            if route["find_process"] == nil {
                additions.append(try newMember("find_process", token: boolToken(defaultFindProcess)))
            }
            if route["default_domain_resolver"] == nil {
                additions.append(try newMember("default_domain_resolver", token: try stringToken("system")))
            }
            if route["auto_detect_interface"] == nil {
                additions.append(try newMember("auto_detect_interface", token: boolToken(true)))
            }
            if route["final"] == nil {
                additions.append(try newMember("final", token: try stringToken("Proxy")))
            }
            if route["rules"] == nil {
                additions.append(try newMember("rules", token: arrayToken(defaultScaffoldRouteRules)))
            }
            if !additions.isEmpty {
                let ref = try editor.unique("/route")
                try await commitStep(editor, edits: [.insertMembers(parent: ref, members: additions)])
            }
        }
    }

    // MARK: - Network / Inbound / Mode Settings

    package static func setSystemProxy(_ editor: NativeEditorController, enabled: Bool) async throws {
        try await ensureBaseScaffolding(editor)
        guard let inbounds = decodeArray(editor, pointer: "/inbounds"),
              let idx = inbounds.firstIndex(where: { ($0["type"] as? String) == "mixed" }) else {
            throw NativeUIFailure.catalog("找不到混合代理入站 (mixed-in)")
        }
        try await patchObject(editor, pointer: "/inbounds/\(idx)", updates: [("set_system_proxy", enabled)], removals: [])
    }

    package static func setFindProcess(_ editor: NativeEditorController, enabled: Bool) async throws {
        try await ensureBaseScaffolding(editor, defaultFindProcess: enabled)
        try await patchObject(editor, pointer: "/route", updates: [("find_process", enabled)], removals: [])
    }

    @discardableResult
    package static func ensureDefaultFindProcessIfMissing(
        _ editor: NativeEditorController,
        preferredDefault: Bool = true
    ) async throws -> Bool {
        guard preferredDefault else { return false }
        if let route = decodeObject(editor, pointer: "/route") {
            // 嚴格尊重使用者顯式設定的 true 或 false，絕不覆寫
            guard route["find_process"] == nil || route["find_process"] is NSNull else { return false }
            try await patchObject(editor, pointer: "/route", updates: [("find_process", true)], removals: [])
            return true
        }
        if let rootDict = decodeObject(editor, pointer: ""), rootDict["route"] == nil {
            let rootRef = try editor.rootReference()
            try await commitStep(
                editor,
                edits: [.insertMembers(parent: rootRef, members: [try newMember("route", token: objectToken(["find_process": true]))])]
            )
            return true
        }
        return false
    }

    package static func setEnhancedTUN(
        _ editor: NativeEditorController,
        enabled: Bool,
        address: String = "198.18.0.1/15",
        mtu: Int = 9000,
        stack: String? = nil,
        strictRoute: Bool? = nil,
        routeExcludeAddress: [String]? = nil
    ) async throws {
        if !enabled {
            try await ensureBaseScaffolding(editor)
            while let inbounds = decodeArray(editor, pointer: "/inbounds"),
                  let idx = inbounds.lastIndex(where: { ($0["type"] as? String) == "tun" }) {
                let ref = try editor.unique("/inbounds/\(idx)")
                try await commitStep(editor, edits: [.removeElement(ref)])
            }
            return
        }

        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else {
            throw NativeUIFailure.catalog("TUN 虛擬網卡位址不可為空")
        }
        guard isValidCIDRPrefix(trimmedAddress) else {
            throw NativeUIFailure.catalog("TUN 虛擬網卡位址必須為有效的 IPv4 或 IPv6 CIDR（例如 198.18.0.1/15）")
        }
        guard (576...65535).contains(mtu) else {
            throw NativeUIFailure.catalog("TUN MTU 必須介於 576 到 65535 之間")
        }
        let normalizedStack: String?
        if let stack {
            let trimmedStack = stack.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmedStack.isEmpty {
                normalizedStack = ""
            } else {
                guard ["system", "mixed", "gvisor"].contains(trimmedStack) else {
                    throw NativeUIFailure.catalog("不支援的 TUN 協定棧 (stack)：\(stack)")
                }
                normalizedStack = trimmedStack
            }
        } else {
            normalizedStack = nil
        }

        let normalizedExclude: [String]?
        if let routeExcludeAddress {
            let cleaned = routeExcludeAddress
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for cidr in cleaned {
                guard isValidCIDRPrefix(cidr) else {
                    throw NativeUIFailure.catalog("TUN 排除網段必須為有效的 IPv4 或 IPv6 CIDR：\(cidr)")
                }
            }
            normalizedExclude = cleaned
        } else {
            normalizedExclude = nil
        }

        try await ensureBaseScaffolding(editor)

        while let inbounds = decodeArray(editor, pointer: "/inbounds") {
            let tunIndices = inbounds.indices.filter { (inbounds[$0]["type"] as? String) == "tun" }
            if tunIndices.count <= 1 { break }
            if let last = tunIndices.last {
                let ref = try editor.unique("/inbounds/\(last)")
                try await commitStep(editor, edits: [.removeElement(ref)])
            }
        }

        if let inbounds = decodeArray(editor, pointer: "/inbounds"),
           let idx = inbounds.firstIndex(where: { ($0["type"] as? String) == "tun" }) {
            var updates: [(String, Any)] = [
                ("address", [trimmedAddress]),
                ("mtu", mtu),
                ("auto_route", true)
            ]
            var removals: [String] = ["route_address_set", "route_exclude_address_set"]
            if let normalizedStack {
                if normalizedStack.isEmpty {
                    removals.append("stack")
                } else {
                    updates.append(("stack", normalizedStack))
                }
            }
            if let strictRoute {
                if strictRoute {
                    updates.append(("strict_route", true))
                } else {
                    removals.append("strict_route")
                }
            }
            if let normalizedExclude {
                if normalizedExclude.isEmpty {
                    removals.append("route_exclude_address")
                } else {
                    updates.append(("route_exclude_address", normalizedExclude))
                }
            }
            try await patchObject(
                editor,
                pointer: "/inbounds/\(idx)",
                updates: updates,
                removals: removals
            )
        } else {
            let ref = try editor.unique("/inbounds")
            var tunObj: [String: Any] = [
                "type": "tun",
                "tag": "tun-in",
                "address": [trimmedAddress],
                "mtu": mtu,
                "auto_route": true,
                "stack": (normalizedStack?.isEmpty == false ? normalizedStack! : "mixed")
            ]
            if strictRoute == true {
                tunObj["strict_route"] = true
            }
            if let normalizedExclude, !normalizedExclude.isEmpty {
                tunObj["route_exclude_address"] = normalizedExclude
            }
            try await commitStep(editor, edits: [.insertElement(parent: ref, token: try objectToken(tunObj), beforeIndex: nil)])
        }
    }

    package static func setDefaultOutboundMode(_ editor: NativeEditorController, mode: String) async throws {
        let normalized = normalizeMode(mode)
        guard !normalized.isEmpty else {
            throw NativeUIFailure.catalog("出站模式不可為空")
        }
        try await ensureBaseScaffolding(editor)
        try await patchObject(editor, pointer: "/experimental/clash_api", updates: [("default_mode", normalized)], removals: [])
    }

    package static func setInboundSettings(_ editor: NativeEditorController, mixedPort: Int, allowLAN: Bool) async throws {
        guard (1...65535).contains(mixedPort) else {
            throw NativeUIFailure.catalog("本機代理埠號必須介於 1 到 65535 之間")
        }
        try await ensureBaseScaffolding(editor)
        guard let inbounds = decodeArray(editor, pointer: "/inbounds"),
              let idx = inbounds.firstIndex(where: { ($0["type"] as? String) == "mixed" }) else {
            throw NativeUIFailure.catalog("找不到混合代理入站 (mixed-in)")
        }
        let listen = allowLAN ? "0.0.0.0" : "127.0.0.1"
        try await patchObject(
            editor,
            pointer: "/inbounds/\(idx)",
            updates: [("listen", listen), ("listen_port", mixedPort)],
            removals: []
        )
    }

    // MARK: - DNS Settings

    private static let dnsSafeDirectRuleMatchKeys: Set<String> = [
        "clash_mode", "domain", "domain_suffix", "domain_keyword", "domain_regex", "rule_set"
    ]

    private static let directRouteIgnoredActionKeys: Set<String> = [
        "action", "outbound", "invert", "override_address", "override_port",
        "sniffer", "timeout", "strategy", "disable_cache", "rewrite_ttl",
        "client_subnet", "server", "method", "no_drop"
    ]

    private static let dnsDomainRuleKeys: Set<String> = [
        "domain", "domain_suffix", "domain_keyword", "domain_regex"
    ]

    private static func inspectDirectDNSServer(_ serverObj: [String: Any]) -> (preset: TidewayDirectDNSPreset, customAddress: String) {
        let type = ((serverObj["type"] as? String) ?? "").lowercased()
        switch type {
        case "local":
            return (.system, "")
        case "dhcp":
            let iface = ((serverObj["interface"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (.custom, iface.isEmpty ? "dhcp://auto" : "dhcp://\(iface)")
        case "udp":
            let host = (serverObj["server"] as? String) ?? ""
            guard !host.isEmpty else { return (.system, "") }
            let port = intValue(serverObj["server_port"]) ?? 53
            if port == 53 && host == "223.5.5.5" {
                return (.alidnsUDP, "")
            }
            if port == 53 && host == "119.29.29.29" {
                return (.dnspodUDP, "")
            }
            let isV6 = host.contains(":")
            if port == 53 {
                return (.custom, isPlainIPLiteral(host) ? host : "udp://\(host)")
            }
            let formatted = isV6 ? "[\(host)]:\(port)" : "\(host):\(port)"
            return (.custom, isPlainIPLiteral(host) ? formatted : "udp://\(formatted)")
        case "tcp":
            let host = (serverObj["server"] as? String) ?? ""
            guard !host.isEmpty else { return (.system, "") }
            let port = intValue(serverObj["server_port"]) ?? 53
            let hostPart = host.contains(":") ? "[\(host)]" : host
            return (.custom, port == 53 ? "tcp://\(hostPart)" : "tcp://\(hostPart):\(port)")
        case "tls", "quic":
            let host = (serverObj["server"] as? String) ?? ""
            guard !host.isEmpty else { return (.system, "") }
            let port = intValue(serverObj["server_port"]) ?? 853
            let hostPart = host.contains(":") ? "[\(host)]" : host
            return (.custom, port == 853 ? "\(type)://\(hostPart)" : "\(type)://\(hostPart):\(port)")
        case "https", "h3":
            let host = (serverObj["server"] as? String) ?? ""
            guard !host.isEmpty else { return (.system, "") }
            let port = intValue(serverObj["server_port"]) ?? 443
            let rawPath = (serverObj["path"] as? String) ?? "/dns-query"
            let path = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
            if type == "https" && port == 443 && path == "/dns-query" {
                if host == "223.5.5.5" { return (.alidnsDoH, "") }
                if host == "1.12.12.12" { return (.dnspodDoH, "") }
            }
            let hostPart = host.contains(":") ? "[\(host)]" : host
            let rebuilt = port == 443 ? "\(type)://\(hostPart)\(path)" : "\(type)://\(hostPart):\(port)\(path)"
            return (.custom, rebuilt)
        default:
            return (.system, "")
        }
    }

    private static func parseDirectDNSAddress(_ raw: String) throws -> (server: [String: Any]?, isIPLiteralHost: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace), !trimmed.utf8.contains(0) else {
            throw NativeUIFailure.catalog("直連本地 DNS 位址不可為空或包含空白／控制字元")
        }
        let lowered = trimmed.lowercased()
        if lowered == "system" || lowered == "local" {
            return (nil, false)
        }

        if trimmed.contains("://") {
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  url.user == nil,
                  url.password == nil else {
                throw NativeUIFailure.catalog("直連本地 DNS 位址「\(trimmed)」格式無效")
            }
            if scheme == "dhcp" {
                let iface = (url.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                var obj: [String: Any] = ["type": "dhcp", "tag": "direct-dns"]
                if !iface.isEmpty && iface.lowercased() != "auto" {
                    obj["interface"] = iface
                }
                return (obj, true)
            }
            guard ["udp", "tcp", "tls", "quic", "https", "h3"].contains(scheme) else {
                throw NativeUIFailure.catalog("直連本地 DNS 僅支援純 IP／IP:埠，以及 udp://、tcp://、tls://、https://、quic://、h3://、dhcp:// 格式")
            }
            guard let rawHost = url.host, !rawHost.isEmpty else {
                throw NativeUIFailure.catalog("直連本地 DNS 缺少有效主機位址：「\(trimmed)」")
            }
            let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard !host.isEmpty else {
                throw NativeUIFailure.catalog("直連本地 DNS 缺少有效主機位址：「\(trimmed)」")
            }
            let defaultPort: Int
            switch scheme {
            case "udp", "tcp": defaultPort = 53
            case "tls", "quic": defaultPort = 853
            default: defaultPort = 443
            }
            let port = url.port ?? defaultPort
            guard (1...65535).contains(port) else {
                throw NativeUIFailure.catalog("直連本地 DNS 連接埠必須介於 1 到 65535 之間")
            }
            let hostIsIP = isPlainIPLiteral(host)
            var server: [String: Any] = [
                "type": scheme,
                "tag": "direct-dns",
                "server": host,
                "server_port": port
            ]
            if scheme == "https" || scheme == "h3" {
                var path = url.path.isEmpty ? "/dns-query" : url.path
                if let query = url.query, !query.isEmpty {
                    path += "?" + query
                }
                server["path"] = path
                server["tls"] = ["enabled": true, "server_name": host]
            } else if scheme == "tls" || scheme == "quic" {
                server["tls"] = ["enabled": true, "server_name": host]
            }
            if !hostIsIP {
                server["domain_resolver"] = "system"
            }
            return (server, hostIsIP)
        }

        // Bare IP literal (IPv4 or IPv6) -> UDP/53
        if isPlainIPLiteral(trimmed) {
            return (["type": "udp", "tag": "direct-dns", "server": trimmed, "server_port": 53], true)
        }

        // Bracketed IPv6 with optional :port -> UDP
        if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
            let ip = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            guard isPlainIPLiteral(ip), ip.contains(":") else {
                throw NativeUIFailure.catalog("直連本地 DNS IPv6 位址格式無效：「\(trimmed)」")
            }
            let rest = trimmed[trimmed.index(after: closeIdx)...]
            if rest.isEmpty {
                return (["type": "udp", "tag": "direct-dns", "server": ip, "server_port": 53], true)
            }
            guard rest.hasPrefix(":") else {
                throw NativeUIFailure.catalog("直連本地 DNS 位址格式無效：「\(trimmed)」")
            }
            let portStr = String(rest.dropFirst())
            guard !portStr.isEmpty, portStr.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let port = Int(portStr), (1...65535).contains(port) else {
                throw NativeUIFailure.catalog("直連本地 DNS 連接埠必須介於 1 到 65535 之間")
            }
            return (["type": "udp", "tag": "direct-dns", "server": ip, "server_port": port], true)
        }

        // Bare IPv4:port -> UDP
        if let colonIdx = trimmed.lastIndex(of: ":") {
            let ipPart = String(trimmed[..<colonIdx])
            let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
            var addr4 = in_addr()
            if ipPart.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
                guard !portStr.isEmpty, portStr.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                      let port = Int(portStr), (1...65535).contains(port) else {
                    throw NativeUIFailure.catalog("直連本地 DNS 連接埠必須介於 1 到 65535 之間")
                }
                return (["type": "udp", "tag": "direct-dns", "server": ipPart, "server_port": port], true)
            }
        }

        throw NativeUIFailure.catalog("直連本地 DNS 位址「\(trimmed)」格式無效；請輸入有效 IP／IP:埠，或加上協定前綴（例如 udp://、tls://、https://）")
    }

    private static func buildDirectDNSServer(
        preset: TidewayDirectDNSPreset,
        customAddress: String
    ) throws -> (server: [String: Any]?, isIPLiteralHost: Bool) {
        switch preset {
        case .system:
            return (nil, false)
        case .custom:
            let trimmed = customAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw NativeUIFailure.catalog("請輸入自訂直連本地 DNS 位址")
            }
            return try parseDirectDNSAddress(trimmed)
        default:
            guard let spec = preset.addressSpec else {
                return (nil, false)
            }
            return try parseDirectDNSAddress(spec)
        }
    }

    private static func looksLikePureIPRuleSetIdentifier(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.contains("geosite") { return false }
        let markers = [
            "geoip", "ipcidr", "ip-cidr", "ip_cidr", "cnip", "chnip",
            "cn-ip", "cn_ip", "lan-ip", "lan_ip", "private-ip", "private_ip",
            "ipv4", "ipv6", "/ip/", "ip-only", "ip_only"
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return true
        }
        let stem: String
        if let last = lower.split(separator: "/").last {
            stem = String(last)
                .replacingOccurrences(of: ".srs", with: "")
                .replacingOccurrences(of: ".json", with: "")
                .replacingOccurrences(of: ".list", with: "")
                .replacingOccurrences(of: ".txt", with: "")
        } else {
            stem = lower
        }
        return stem == "ip" || stem == "asn" || stem.hasSuffix("-ip") || stem.hasSuffix("_ip")
            || stem.hasSuffix("-asn") || stem.hasSuffix("_asn")
    }

    private static func rulesContainDomainMatch(_ rules: [[String: Any]]) -> Bool {
        for rule in rules {
            for key in dnsDomainRuleKeys where rule[key] != nil {
                return true
            }
            if let nested = rule["rules"] as? [[String: Any]], rulesContainDomainMatch(nested) {
                return true
            }
        }
        return false
    }

    private static func isDNSSafeRuleSet(
        tag: String,
        ruleSetMap: [String: [String: Any]],
        workDirectory: String?
    ) -> Bool {
        guard let def = ruleSetMap[tag] else {
            return false
        }
        let type = ((def["type"] as? String) ?? "remote").lowercased()
        if type == "inline" {
            let inlineRules = def["rules"] as? [[String: Any]] ?? []
            return rulesContainDomainMatch(inlineRules)
        }
        if type == "local" {
            let format = ((def["format"] as? String) ?? "binary").lowercased()
            let rawPath = (def["path"] as? String) ?? ""
            if format == "source", !rawPath.isEmpty {
                let candidateURL: URL
                if rawPath.hasPrefix("/") {
                    candidateURL = URL(fileURLWithPath: rawPath)
                } else if let workDirectory, !workDirectory.isEmpty {
                    candidateURL = URL(fileURLWithPath: workDirectory, isDirectory: true).appendingPathComponent(rawPath)
                } else {
                    candidateURL = URL(fileURLWithPath: rawPath)
                }
                if let data = try? Data(contentsOf: candidateURL),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let sourceRules = obj["rules"] as? [[String: Any]] {
                    return rulesContainDomainMatch(sourceRules)
                }
            }
            if looksLikePureIPRuleSetIdentifier(tag) || looksLikePureIPRuleSetIdentifier(rawPath) {
                return false
            }
            return true
        }
        // Remote rule_set
        let url = (def["url"] as? String) ?? ""
        if looksLikePureIPRuleSetIdentifier(tag) || looksLikePureIPRuleSetIdentifier(url) {
            return false
        }
        return true
    }

    private static func buildDirectDNSRuleMatch(
        from routeRule: [String: Any],
        isTopLevel: Bool,
        directTag: String,
        ruleSetMap: [String: [String: Any]],
        workDirectory: String?
    ) -> [String: Any]? {
        let isInverted = (routeRule["invert"] as? Bool) == true
        if (routeRule["type"] as? String)?.lowercased() == "logical" {
            let allowedLogicalKeys: Set<String> = isTopLevel
                ? Set(["type", "mode", "rules"]).union(directRouteIgnoredActionKeys)
                : Set(["type", "mode", "rules", "invert"])
            guard Set(routeRule.keys).isSubset(of: allowedLogicalKeys),
                  let mode = (routeRule["mode"] as? String)?.lowercased(),
                  ["and", "or"].contains(mode),
                  let subRules = routeRule["rules"] as? [[String: Any]],
                  !subRules.isEmpty else {
                return nil
            }
            var convertedSubs: [[String: Any]] = []
            for sub in subRules {
                if let converted = buildDirectDNSRuleMatch(
                    from: sub,
                    isTopLevel: false,
                    directTag: directTag,
                    ruleSetMap: ruleSetMap,
                    workDirectory: workDirectory
                ) {
                    convertedSubs.append(converted)
                } else if mode == "and" || isInverted {
                    return nil
                }
            }
            guard !convertedSubs.isEmpty else { return nil }
            var result: [String: Any]
            if convertedSubs.count == 1 && !isInverted {
                result = convertedSubs[0]
            } else {
                result = [
                    "type": "logical",
                    "mode": mode,
                    "rules": convertedSubs
                ]
                if isInverted {
                    result["invert"] = true
                }
            }
            if isTopLevel {
                result["action"] = "route"
                result["server"] = directTag
            }
            return result
        }

        let allowedKeys = isTopLevel
            ? dnsSafeDirectRuleMatchKeys.union(directRouteIgnoredActionKeys)
            : dnsSafeDirectRuleMatchKeys.union(["invert"])
        guard Set(routeRule.keys).isSubset(of: allowedKeys) else {
            return nil
        }

        var result: [String: Any] = [:]
        var hasNonRuleSetMatch = false
        for key in ["clash_mode", "domain", "domain_suffix", "domain_keyword", "domain_regex"] {
            if let value = routeRule[key] {
                if let arr = value as? [Any], arr.isEmpty { continue }
                if let s = value as? String, s.isEmpty { continue }
                result[key] = value
                hasNonRuleSetMatch = true
            }
        }
        if let rawRuleSet = routeRule["rule_set"] {
            let tags = stringArray(rawRuleSet)
            guard !tags.isEmpty else { return nil }
            let safeTags = tags.filter {
                isDNSSafeRuleSet(tag: $0, ruleSetMap: ruleSetMap, workDirectory: workDirectory)
            }
            if safeTags.count != tags.count && (isInverted || hasNonRuleSetMatch) {
                return nil
            }
            guard !safeTags.isEmpty else { return nil }
            result["rule_set"] = safeTags
        }

        guard !result.isEmpty else { return nil }
        if isInverted {
            result["invert"] = true
        }
        if isTopLevel {
            result["action"] = "route"
            result["server"] = directTag
        }
        return result
    }

    private static func deriveManagedDirectDNSRules(
        root: [String: Any],
        directTag: String,
        ensureClashDirectRule: Bool,
        workDirectory: String?
    ) -> [[String: Any]] {
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        var directTags = Set<String>()
        for ob in outbounds {
            if (ob["type"] as? String)?.lowercased() == "direct",
               let tag = ob["tag"] as? String, !tag.isEmpty {
                directTags.insert(tag)
            }
        }
        if directTags.isEmpty {
            directTags.insert("DIRECT")
        }

        let route = root["route"] as? [String: Any] ?? [:]
        let ruleSets = route["rule_set"] as? [[String: Any]] ?? []
        var ruleSetMap: [String: [String: Any]] = [:]
        for item in ruleSets {
            if let tag = item["tag"] as? String, !tag.isEmpty {
                ruleSetMap[tag] = item
            }
        }

        let routeRules = route["rules"] as? [[String: Any]] ?? []
        var derived: [[String: Any]] = []
        var hasClashDirect = false

        for rule in routeRules {
            let action = ((rule["action"] as? String) ?? "route").lowercased()
            guard action == "route",
                  let outbound = rule["outbound"] as? String,
                  directTags.contains(outbound) else {
                continue
            }
            guard let candidate = buildDirectDNSRuleMatch(
                from: rule,
                isTopLevel: true,
                directTag: directTag,
                ruleSetMap: ruleSetMap,
                workDirectory: workDirectory
            ) else {
                continue
            }
            if (candidate["clash_mode"] as? String)?.lowercased() == "direct" {
                hasClashDirect = true
            }
            if !derived.contains(where: { jsonValuesEqual($0, candidate) }) {
                derived.append(candidate)
            }
        }

        if ensureClashDirectRule && !hasClashDirect {
            let clashDirect: [String: Any] = [
                "clash_mode": "Direct",
                "action": "route",
                "server": directTag
            ]
            derived.insert(clashDirect, at: 0)
        }
        return derived
    }

    private static func spliceManagedDirectDNSRules(
        existingRules: [[String: Any]],
        derivedDirectRules: [[String: Any]]
    ) -> [[String: Any]] {
        var hostsRules: [[String: Any]] = []
        var userRules: [[String: Any]] = []
        var fakeIPRules: [[String: Any]] = []

        for rule in existingRules {
            let server = (rule["server"] as? String) ?? ""
            if server == "tideway-hosts" {
                hostsRules.append(rule)
            } else if server == "fakeip-dns" {
                fakeIPRules.append(rule)
            } else if server == "direct-dns" {
                continue
            } else {
                userRules.append(rule)
            }
        }

        return hostsRules + userRules + derivedDirectRules + fakeIPRules
    }

    package static func syncDirectDNSRulesIfManaged(_ editor: NativeEditorController) async throws {
        guard let root = decodeObject(editor, pointer: ""),
              let dns = root["dns"] as? [String: Any],
              let servers = dns["servers"] as? [[String: Any]],
              let directServer = servers.first(where: { ($0["tag"] as? String) == "direct-dns" }) else {
            return
        }
        let isExplicitNonLocal = ((directServer["type"] as? String) ?? "").lowercased() != "local"
        let derived = deriveManagedDirectDNSRules(
            root: root,
            directTag: "direct-dns",
            ensureClashDirectRule: isExplicitNonLocal,
            workDirectory: editor.metadata?.workDirectory
        )
        let currentRules = decodeArray(editor, pointer: "/dns/rules") ?? []
        let nextRules = spliceManagedDirectDNSRules(existingRules: currentRules, derivedDirectRules: derived)
        guard !jsonValuesEqual(currentRules, nextRules) else {
            return
        }
        try await patchObject(editor, pointer: "/dns", updates: [("rules", nextRules)], removals: [])
    }

    package static func applyDNSSettings(
        _ editor: NativeEditorController,
        preset: TidewayDNSPreset,
        customDoHURL: String,
        directPreset: TidewayDirectDNSPreset = .system,
        customDirectDNS: String = "",
        fakeIP: Bool,
        strategy: String,
        hosts: [TidewayHostMapping],
        fakeIPExclusions: [String] = []
    ) async throws {
        let validStrategies = ["prefer_ipv4", "prefer_ipv6", "ipv4_only", "ipv6_only"]
        let finalStrategy = validStrategies.contains(strategy) ? strategy : "prefer_ipv4"

        let parsedDirect = try buildDirectDNSServer(preset: directPreset, customAddress: customDirectDNS)

        let dohURLString: String?
        switch preset {
        case .systemOnly:
            dohURLString = nil
        case .custom:
            let trimmed = customDoHURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw NativeUIFailure.catalog("請輸入自訂 DoH URL")
            }
            dohURLString = trimmed
        default:
            dohURLString = preset.dohURL
        }

        var remoteServerObject: [String: Any]? = nil
        if let dohURLString {
            guard let url = URL(string: dohURLString),
                  url.scheme?.lowercased() == "https",
                  let host = url.host, !host.isEmpty else {
                throw NativeUIFailure.catalog("DoH URL 必須是有效的 https:// 位址")
            }
            let port = url.port ?? 443
            guard (1...65535).contains(port) else {
                throw NativeUIFailure.catalog("DoH URL 連接埠必須介於 1 到 65535 之間")
            }
            var path = url.path.isEmpty ? "/dns-query" : url.path
            if let query = url.query, !query.isEmpty {
                path += "?" + query
            }
            var server: [String: Any] = [
                "type": "https",
                "tag": "remote-dns",
                "server": host,
                "server_port": port,
                "path": path,
                "tls": [
                    "enabled": true,
                    "server_name": host
                ]
            ]
            if !isIPLiteral(host) {
                server["domain_resolver"] = (parsedDirect.server != nil && parsedDirect.isIPLiteralHost) ? "direct-dns" : "system"
            }
            remoteServerObject = server
        }

        var predefinedHosts: [String: [String]] = [:]
        for entry in hosts {
            let domain = entry.domain.trimmingCharacters(in: .whitespacesAndNewlines)
            let ips = entry.ips.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !domain.isEmpty && !ips.isEmpty {
                for ip in ips {
                    guard isPlainIPLiteral(ip) else {
                        throw NativeUIFailure.catalog("Hosts 對應位址「\(ip)」必須為有效的 IPv4 或 IPv6 位址")
                    }
                }
                predefinedHosts[domain] = ips
            }
        }

        var normalizedExclusions: [String] = []
        var seenExclusionSet = Set<String>()
        for rawDomain in fakeIPExclusions {
            var d = rawDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if d.hasPrefix("*.") { d = String(d.dropFirst(2)) }
            if d.hasPrefix("+.") { d = String(d.dropFirst(2)) }
            while d.hasPrefix(".") { d.removeFirst() }
            while d.hasSuffix(".") { d.removeLast() }
            guard !d.isEmpty else { continue }
            guard !d.contains(where: \.isWhitespace), !d.contains("/") else {
                throw NativeUIFailure.catalog("Fake-IP 排除網域格式無效：「\(rawDomain)」")
            }
            if seenExclusionSet.insert(d).inserted {
                normalizedExclusions.append(d)
            }
        }

        try await ensureBaseScaffolding(editor)

        let rootSnapshot = decodeObject(editor, pointer: "") ?? [:]
        let derivedDirectRules: [[String: Any]]
        let effectiveDirectServerObject: [String: Any]?
        if let explicitDirect = parsedDirect.server {
            effectiveDirectServerObject = explicitDirect
            derivedDirectRules = deriveManagedDirectDNSRules(
                root: rootSnapshot,
                directTag: "direct-dns",
                ensureClashDirectRule: true,
                workDirectory: editor.metadata?.workDirectory
            )
        } else if remoteServerObject != nil {
            let candidateRules = deriveManagedDirectDNSRules(
                root: rootSnapshot,
                directTag: "direct-dns",
                ensureClashDirectRule: false,
                workDirectory: editor.metadata?.workDirectory
            )
            if !candidateRules.isEmpty {
                effectiveDirectServerObject = ["type": "local", "tag": "direct-dns"]
                derivedDirectRules = candidateRules
            } else {
                effectiveDirectServerObject = nil
                derivedDirectRules = []
            }
        } else {
            effectiveDirectServerObject = nil
            derivedDirectRules = []
        }

        let directResolverTag = parsedDirect.server != nil ? "direct-dns" : "system"

        // Update /dns/servers preserving unknown user servers while managing system, direct-dns, remote-dns, fakeip-dns, tideway-hosts
        var currentServers = decodeArray(editor, pointer: "/dns/servers") ?? []
        let managedTags: Set<String> = ["direct-dns", "remote-dns", "fakeip-dns", "tideway-hosts"]
        currentServers.removeAll { managedTags.contains(($0["tag"] as? String) ?? "") }
        if !currentServers.contains(where: { ($0["tag"] as? String) == "system" }) {
            currentServers.insert(["type": "local", "tag": "system"], at: 0)
        }
        if let effectiveDirectServerObject {
            currentServers.append(effectiveDirectServerObject)
        }
        if let remoteServerObject {
            currentServers.append(remoteServerObject)
        }
        if !predefinedHosts.isEmpty {
            currentServers.append([
                "type": "hosts",
                "tag": "tideway-hosts",
                "predefined": predefinedHosts
            ])
        }
        if fakeIP {
            currentServers.append([
                "type": "fakeip",
                "tag": "fakeip-dns",
                "inet4_range": "198.18.0.0/15",
                "inet6_range": "fc00::/18"
            ])
        }

        // Update /dns/rules preserving user-authored DNS rules
        var currentDNSRules = decodeArray(editor, pointer: "/dns/rules") ?? []
        currentDNSRules.removeAll { rule in
            let s = (rule["server"] as? String) ?? ""
            return s == "fakeip-dns" || s == "tideway-hosts" || s == "direct-dns"
        }
        if !predefinedHosts.isEmpty {
            let hostsRule: [String: Any] = [
                "domain": Array(predefinedHosts.keys.sorted()),
                "action": "route",
                "server": "tideway-hosts"
            ]
            currentDNSRules.insert(hostsRule, at: 0)
        }
        if !derivedDirectRules.isEmpty {
            currentDNSRules.append(contentsOf: derivedDirectRules)
        }

        if fakeIP {
            let fakeIPRule: [String: Any]
            if normalizedExclusions.isEmpty {
                fakeIPRule = [
                    "query_type": ["A", "AAAA"],
                    "action": "route",
                    "server": "fakeip-dns"
                ]
            } else {
                fakeIPRule = [
                    "type": "logical",
                    "mode": "and",
                    "rules": [
                        ["query_type": ["A", "AAAA"]],
                        ["domain_suffix": normalizedExclusions, "invert": true]
                    ],
                    "action": "route",
                    "server": "fakeip-dns"
                ]
            }
            currentDNSRules.append(fakeIPRule)
        }

        let finalServerTag = remoteServerObject != nil ? "remote-dns" : "system"
        var updates: [(String, Any)] = [
            ("servers", currentServers),
            ("final", finalServerTag),
            ("strategy", finalStrategy)
        ]
        var removals: [String] = []
        if currentDNSRules.isEmpty {
            if decodeObject(editor, pointer: "/dns")?["rules"] != nil {
                updates.append(("rules", [] as [Any]))
            }
        } else {
            updates.append(("rules", currentDNSRules))
        }
        if decodeObject(editor, pointer: "/dns")?["independent_cache"] == nil {
            // Keep existing unknown fields untouched.
            removals = []
        }

        try await patchObject(editor, pointer: "/dns", updates: updates, removals: removals)

        // Ensure direct outbounds resolve domains via the configured direct local DNS instead of remote DoH.
        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            let managedResolverTags: Set<String> = ["system", "direct-dns", "remote-dns"]
            for (idx, ob) in outbounds.enumerated() {
                guard (ob["type"] as? String)?.lowercased() == "direct" else { continue }
                let existingResolver = ob["domain_resolver"]
                if existingResolver == nil {
                    try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("domain_resolver", directResolverTag)], removals: [])
                } else if let s = existingResolver as? String, managedResolverTags.contains(s), s != directResolverTag {
                    try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("domain_resolver", directResolverTag)], removals: [])
                } else if var obj = existingResolver as? [String: Any],
                          let s = obj["server"] as? String,
                          managedResolverTags.contains(s),
                          s != directResolverTag {
                    obj["server"] = directResolverTag
                    try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("domain_resolver", obj)], removals: [])
                }
            }
        }

        // Ensure route.default_domain_resolver uses direct local DNS when unset or pointing to a managed DNS tag.
        if let route = decodeObject(editor, pointer: "/route") {
            let managedResolverTags: Set<String> = ["system", "direct-dns", "remote-dns"]
            let existingDefault = route["default_domain_resolver"]
            if existingDefault == nil {
                try await patchObject(editor, pointer: "/route", updates: [("default_domain_resolver", directResolverTag)], removals: [])
            } else if let s = existingDefault as? String, managedResolverTags.contains(s), s != directResolverTag {
                try await patchObject(editor, pointer: "/route", updates: [("default_domain_resolver", directResolverTag)], removals: [])
            } else if var obj = existingDefault as? [String: Any],
                      let s = obj["server"] as? String,
                      managedResolverTags.contains(s),
                      s != directResolverTag {
                obj["server"] = directResolverTag
                try await patchObject(editor, pointer: "/route", updates: [("default_domain_resolver", obj)], removals: [])
            }
        }
    }

    // MARK: - Proxy Nodes & Endpoints

    package static func upsertProxyNode(
        _ editor: NativeEditorController,
        draft: TidewayProxyNodeDraft,
        addToDefaultGroup: Bool = true
    ) async throws {
        let newTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTag.isEmpty else {
            throw NativeUIFailure.catalog("節點名稱 (tag) 不可為空")
        }
        let reservedTags = nonNodeOutboundTypes.union(["reject"])
        guard !reservedTags.contains(newTag.lowercased()) else {
            throw NativeUIFailure.catalog("節點名稱不可與內建保留名稱重複")
        }
        let lookupTag = (draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let builtDict = try buildNodeDictionary(draft: draft, tag: newTag)
        if draft.proto == .aether {
            try validateAetherOutboundDictionary(builtDict)
        }
        try await ensureBaseScaffolding(editor)
        let existingLocation = findNodeLocation(editor, tag: lookupTag, pointer: draft.pointer)

        if let existingLocation {
            let oldTag = existingLocation.tag
            if oldTag != newTag, hasOutboundOrEndpointTag(editor, tag: newTag, excludingPointer: existingLocation.pointer) {
                throw NativeUIFailure.catalog("已存在同名節點或策略組「\(newTag)」")
            }
            if existingLocation.isEndpoint == draft.proto.isEndpoint {
                let existingType = (decodeObject(editor, pointer: existingLocation.pointer)?["type"] as? String) ?? ""
                var managedKeys = draft.proto.isEndpoint ? managedWireGuardKeys : managedOutboundNodeKeys
                if draft.proto == .aether || existingType == "aether" {
                    managedKeys.formUnion(managedAetherKeys)
                }
                if !draft.proto.isEndpoint && existingType != draft.proto.rawValue {
                    managedKeys.formUnion(managedAetherKeys)
                    managedKeys.formUnion(protocolSpecificSwitchCleanupKeys)
                }
                if draft.proto == .snell && (builtDict["version"] as? Int ?? 4) >= 6 {
                    managedKeys.insert("obfs_host")
                }
                if draft.proto == .tuic && builtDict["udp_relay_mode"] != nil {
                    managedKeys.insert("udp_over_stream")
                }
                let removals = Array(managedKeys.subtracting(builtDict.keys)).sorted()
                let updates = builtDict.keys.sorted().map { ($0, builtDict[$0]!) }
                try await patchObject(editor, pointer: existingLocation.pointer, updates: updates, removals: removals)
            } else {
                // Moving between /outbounds and /endpoints
                let oldRef = try editor.unique(existingLocation.pointer)
                try await commitStep(editor, edits: [.removeElement(oldRef)])
                try await appendNodeObject(editor, object: builtDict, isEndpoint: draft.proto.isEndpoint)
            }

            if oldTag != newTag {
                try await renameOutboundReference(editor, from: oldTag, to: newTag)
            }
        } else {
            if hasOutboundOrEndpointTag(editor, tag: newTag) {
                throw NativeUIFailure.catalog("已存在同名節點或策略組「\(newTag)」")
            }
            try await appendNodeObject(editor, object: builtDict, isEndpoint: draft.proto.isEndpoint)
            if addToDefaultGroup {
                try await attachTagsToGroup(editor, tags: [newTag], groupTag: "Proxy", removedTags: [])
            }
        }
    }

    package static func deleteProxyNode(_ editor: NativeEditorController, tag: String) async throws {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let location = findNodeLocation(editor, tag: trimmed, pointer: nil) {
            let ref = try editor.unique(location.pointer)
            try await commitStep(editor, edits: [.removeElement(ref)])
        }

        try await cleanupRemovedTagsFromGroupsAndRoutes(editor, removedTags: [trimmed])
    }

    package struct TidewayCSTNodeToken: Equatable, Sendable {
        package let tag: String
        package let type: String
        package let isEndpoint: Bool
        package let jsonToken: Data

        package init(tag: String, type: String, isEndpoint: Bool, jsonToken: Data) {
            self.tag = tag
            self.type = type
            self.isEndpoint = isEndpoint
            self.jsonToken = jsonToken
        }
    }

    package static func replaceSubscriptionNodes(
        _ editor: NativeEditorController,
        previousTags: [String],
        newOutboundJSONObjects: [[String: Any]],
        attachToGroups: [String] = ["Proxy"]
    ) async throws -> [String] {
        var tokens: [TidewayCSTNodeToken] = []
        tokens.reserveCapacity(newOutboundJSONObjects.count)
        for rawObj in newOutboundJSONObjects {
            guard let type = rawObj["type"] as? String, !type.isEmpty,
                  !nonNodeOutboundTypes.contains(type),
                  let tag = rawObj["tag"] as? String, !tag.isEmpty else {
                continue
            }
            let data = try objectToken(rawObj)
            tokens.append(TidewayCSTNodeToken(tag: tag, type: type, isEndpoint: type == "wireguard", jsonToken: data))
        }
        return try await replaceSubscriptionNodeTokens(
            editor,
            previousTags: previousTags,
            newNodeTokens: tokens,
            attachToGroups: attachToGroups
        )
    }

    package static func replaceSubscriptionNodeTokens(
        _ editor: NativeEditorController,
        previousTags: [String],
        newNodeTokens: [TidewayCSTNodeToken],
        attachToGroups: [String] = ["Proxy"]
    ) async throws -> [String] {
        try await ensureBaseScaffolding(editor)

        var seenTags = Set<String>()
        var outboundTokens: [Data] = []
        var endpointTokens: [Data] = []
        var newTags: [String] = []
        newTags.reserveCapacity(newNodeTokens.count)

        for entry in newNodeTokens {
            guard !entry.type.isEmpty,
                  !nonNodeOutboundTypes.contains(entry.type),
                  !entry.tag.isEmpty,
                  seenTags.insert(entry.tag).inserted else {
                continue
            }
            newTags.append(entry.tag)
            if entry.isEndpoint || entry.type == "wireguard" {
                endpointTokens.append(entry.jsonToken)
            } else {
                outboundTokens.append(entry.jsonToken)
            }
        }

        let tagsToRemoveBeforeInsert = Set(previousTags).union(seenTags)

        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/outbounds",
            collectionKey: "outbounds",
            removedTags: tagsToRemoveBeforeInsert,
            isEndpoint: false,
            appendedTokens: outboundTokens
        )
        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/endpoints",
            collectionKey: "endpoints",
            removedTags: tagsToRemoveBeforeInsert,
            isEndpoint: true,
            appendedTokens: endpointTokens
        )

        // Update target groups
        let removedSet = Set(previousTags)
        for groupTag in attachToGroups {
            try await attachTagsToGroup(editor, tags: newTags, groupTag: groupTag, removedTags: removedSet)
        }

        // Clean any dropped tags from other groups & rules
        let droppedTags = removedSet.subtracting(seenTags)
        if !droppedTags.isEmpty {
            try await cleanupRemovedTagsFromGroupsAndRoutes(editor, removedTags: droppedTags)
        }

        return newTags
    }

    package static func appendImportedNodes(
        _ editor: NativeEditorController,
        newOutboundJSONObjects: [[String: Any]],
        attachToGroups: [String] = ["Proxy"]
    ) async throws -> [String] {
        var tokens: [TidewayCSTNodeToken] = []
        tokens.reserveCapacity(newOutboundJSONObjects.count)
        for rawObj in newOutboundJSONObjects {
            guard let type = rawObj["type"] as? String, !type.isEmpty,
                  !nonNodeOutboundTypes.contains(type),
                  let tag = rawObj["tag"] as? String else {
                continue
            }
            let data = try objectToken(rawObj)
            tokens.append(TidewayCSTNodeToken(tag: tag, type: type, isEndpoint: type == "wireguard", jsonToken: data))
        }
        return try await appendImportedNodeTokens(
            editor,
            newNodeTokens: tokens,
            attachToGroups: attachToGroups
        )
    }

    package static func appendImportedNodeTokens(
        _ editor: NativeEditorController,
        newNodeTokens: [TidewayCSTNodeToken],
        attachToGroups: [String] = ["Proxy"]
    ) async throws -> [String] {
        try await ensureBaseScaffolding(editor)

        var usedTags = Set<String>(["DIRECT", "REJECT"])
        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            for item in outbounds {
                if let tag = item["tag"] as? String, !tag.isEmpty {
                    usedTags.insert(tag)
                }
            }
        }
        if let endpoints = decodeArray(editor, pointer: "/endpoints") {
            for item in endpoints {
                if let tag = item["tag"] as? String, !tag.isEmpty {
                    usedTags.insert(tag)
                }
            }
        }

        var addedTags: [String] = []
        var outboundTokens: [Data] = []
        var endpointTokens: [Data] = []
        for entry in newNodeTokens {
            guard !entry.type.isEmpty,
                  !nonNodeOutboundTypes.contains(entry.type) else {
                continue
            }
            let base = entry.tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty else { continue }

            var resolvedTag = base
            if usedTags.contains(resolvedTag) {
                var suffix = 2
                while usedTags.contains("\(base) (\(suffix))") {
                    suffix += 1
                }
                resolvedTag = "\(base) (\(suffix))"
            }
            usedTags.insert(resolvedTag)

            let finalToken: Data
            if resolvedTag == entry.tag {
                finalToken = entry.jsonToken
            } else if var obj = (try? JSONSerialization.jsonObject(with: entry.jsonToken)) as? [String: Any] {
                obj["tag"] = resolvedTag
                finalToken = try objectToken(obj)
            } else {
                continue
            }

            if entry.isEndpoint || entry.type == "wireguard" {
                endpointTokens.append(finalToken)
            } else {
                outboundTokens.append(finalToken)
            }
            addedTags.append(resolvedTag)
        }

        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/outbounds",
            collectionKey: "outbounds",
            removedTags: [],
            isEndpoint: false,
            appendedTokens: outboundTokens
        )
        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/endpoints",
            collectionKey: "endpoints",
            removedTags: [],
            isEndpoint: true,
            appendedTokens: endpointTokens
        )

        if !addedTags.isEmpty {
            for groupTag in attachToGroups {
                try await attachTagsToGroup(editor, tags: addedTags, groupTag: groupTag, removedTags: [])
            }
        }

        return addedTags
    }

    // MARK: - Policy Groups

    package static func upsertPolicyGroup(_ editor: NativeEditorController, draft: TidewayPolicyGroupDraft) async throws {
        let newTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTag.isEmpty else {
            throw NativeUIFailure.catalog("策略組名稱不可為空")
        }
        let reservedTags = nonNodeOutboundTypes.union(["reject"])
        guard !reservedTags.contains(newTag.lowercased()) else {
            throw NativeUIFailure.catalog("策略組名稱不可與內建保留名稱重複")
        }

        let lookupTag = (draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let preScaffoldOutbounds = decodeArray(editor, pointer: "/outbounds") ?? []
        let preScaffoldExisting = lookupTag.flatMap { targetTag in
            preScaffoldOutbounds.first(where: { ($0["tag"] as? String) == targetTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") })
        }

        let effectiveIdleTimeout: String?
        let trimmedDraftIdle = draft.idleTimeout.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .urltest || draft.kind == .fallback {
            if !trimmedDraftIdle.isEmpty {
                if let idleErr = validateURLTestIdleTimeout(trimmedDraftIdle) {
                    throw NativeUIFailure.catalog(idleErr)
                }
                effectiveIdleTimeout = trimmedDraftIdle
            } else {
                effectiveIdleTimeout = nil
            }
        } else if !trimmedDraftIdle.isEmpty {
            effectiveIdleTimeout = trimmedDraftIdle
        } else if let rawExistingIdle = preScaffoldExisting?["idle_timeout"] {
            guard let existingIdleStr = rawExistingIdle as? String else {
                throw NativeUIFailure.catalog("既有策略組的 idle_timeout 欄位必須為字串")
            }
            effectiveIdleTimeout = existingIdleStr
        } else {
            effectiveIdleTimeout = nil
        }

        if draft.kind == .urltest {
            if let intervalErr = validateURLTestInterval(draft.interval, idleTimeout: effectiveIdleTimeout) {
                throw NativeUIFailure.catalog(intervalErr)
            }
            if let tolErr = validateURLTestTolerance(draft.tolerance) {
                throw NativeUIFailure.catalog(tolErr)
            }
        } else if draft.kind == .fallback {
            let trimmedInterval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
            let intervalForCheck = trimmedInterval.isEmpty ? "180s" : trimmedInterval
            if let intervalErr = validateURLTestInterval(intervalForCheck, idleTimeout: effectiveIdleTimeout) {
                throw NativeUIFailure.catalog(intervalErr)
            }
            if let maxDelayErr = validateFallbackMaxDelay(draft.maxDelay) {
                throw NativeUIFailure.catalog(maxDelayErr)
            }
            if let failErr = validateFallbackFailTimes(draft.failTimes) {
                throw NativeUIFailure.catalog(failErr)
            }
            if let recoverErr = validateFallbackRecoverTimes(draft.recoverTimes) {
                throw NativeUIFailure.catalog(recoverErr)
            }
        }
        try await ensureBaseScaffolding(editor)

        var members: [String] = []
        for raw in draft.members {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != newTag, !members.contains(trimmed) else { continue }
            members.append(trimmed)
        }
        if members.isEmpty {
            members = ["DIRECT"]
        }

        let outbounds = decodeArray(editor, pointer: "/outbounds") ?? []
        if let lookupTag,
           let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == lookupTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) {
            let oldTag = (outbounds[idx]["tag"] as? String) ?? lookupTag
            if oldTag != newTag, hasOutboundOrEndpointTag(editor, tag: newTag, excludingPointer: "/outbounds/\(idx)") {
                throw NativeUIFailure.catalog("已存在同名節點或策略組「\(newTag)」")
            }
            var updates: [(String, Any)] = [
                ("type", draft.kind.rawValue),
                ("tag", newTag),
                ("outbounds", members)
            ]
            var removals: [String] = []
            switch draft.kind {
            case .selector:
                let chosenDefault = members.contains(draft.defaultMember) ? draft.defaultMember : (members.first ?? "DIRECT")
                updates.append(("default", chosenDefault))
                removals = ["url", "interval", "tolerance", "idle_timeout", "max_delay", "fail_times", "recover_times", "interrupt_exist_connections"]
            case .urltest:
                let url = draft.testURL.trimmingCharacters(in: .whitespacesAndNewlines)
                updates.append(("url", url.isEmpty ? "https://www.gstatic.com/generate_204" : url))
                let interval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                updates.append(("interval", interval.isEmpty ? "300s" : interval))
                updates.append(("tolerance", draft.tolerance))
                removals = ["default", "max_delay", "fail_times", "recover_times"]
                if !trimmedDraftIdle.isEmpty {
                    updates.append(("idle_timeout", trimmedDraftIdle))
                } else {
                    removals.append("idle_timeout")
                }
                if !draft.interruptExistConnections {
                    removals.append("interrupt_exist_connections")
                } else {
                    updates.append(("interrupt_exist_connections", true))
                }
            case .fallback:
                let url = draft.testURL.trimmingCharacters(in: .whitespacesAndNewlines)
                updates.append(("url", url.isEmpty ? "https://www.gstatic.com/generate_204" : url))
                let interval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                updates.append(("interval", interval.isEmpty ? "180s" : interval))
                if !trimmedDraftIdle.isEmpty {
                    updates.append(("idle_timeout", trimmedDraftIdle))
                }
                if draft.maxDelay > 0 {
                    updates.append(("max_delay", draft.maxDelay))
                }
                updates.append(("fail_times", draft.failTimes))
                updates.append(("recover_times", draft.recoverTimes))
                updates.append(("interrupt_exist_connections", draft.interruptExistConnections))
                removals = ["default", "tolerance"]
                if trimmedDraftIdle.isEmpty {
                    removals.append("idle_timeout")
                }
                if draft.maxDelay == 0 {
                    removals.append("max_delay")
                }
            }
            try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: updates, removals: removals)
            if oldTag != newTag {
                try await renameOutboundReference(editor, from: oldTag, to: newTag)
            }
        } else {
            if hasOutboundOrEndpointTag(editor, tag: newTag) {
                throw NativeUIFailure.catalog("已存在同名節點或策略組「\(newTag)」")
            }
            var newGroup: [String: Any] = [
                "type": draft.kind.rawValue,
                "tag": newTag,
                "outbounds": members
            ]
            switch draft.kind {
            case .selector:
                newGroup["default"] = members.contains(draft.defaultMember) ? draft.defaultMember : (members.first ?? "DIRECT")
            case .urltest:
                let url = draft.testURL.trimmingCharacters(in: .whitespacesAndNewlines)
                newGroup["url"] = url.isEmpty ? "https://www.gstatic.com/generate_204" : url
                let interval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                newGroup["interval"] = interval.isEmpty ? "300s" : interval
                newGroup["tolerance"] = draft.tolerance
                if !trimmedDraftIdle.isEmpty {
                    newGroup["idle_timeout"] = trimmedDraftIdle
                }
            case .fallback:
                let url = draft.testURL.trimmingCharacters(in: .whitespacesAndNewlines)
                newGroup["url"] = url.isEmpty ? "https://www.gstatic.com/generate_204" : url
                let interval = draft.interval.trimmingCharacters(in: .whitespacesAndNewlines)
                newGroup["interval"] = interval.isEmpty ? "180s" : interval
                if !trimmedDraftIdle.isEmpty {
                    newGroup["idle_timeout"] = trimmedDraftIdle
                }
                if draft.maxDelay > 0 {
                    newGroup["max_delay"] = draft.maxDelay
                }
                newGroup["fail_times"] = draft.failTimes
                newGroup["recover_times"] = draft.recoverTimes
                newGroup["interrupt_exist_connections"] = draft.interruptExistConnections
            }
            let ref = try editor.unique("/outbounds")
            try await commitStep(editor, edits: [.insertElement(parent: ref, token: try objectToken(newGroup), beforeIndex: nil)])
        }
    }

    package static func movePolicyGroupMember(
        _ editor: NativeEditorController,
        groupTag: String,
        memberTag: String,
        by offset: Int
    ) async throws {
        guard offset != 0,
              let outbounds = decodeArray(editor, pointer: "/outbounds"),
              let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == groupTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) else {
            return
        }
        var members = stringArray(outbounds[idx]["outbounds"])
        guard let fromIdx = members.firstIndex(of: memberTag) else { return }
        let targetIdx = max(0, min(members.count - 1, fromIdx + offset))
        guard targetIdx != fromIdx else { return }
        let moved = members.remove(at: fromIdx)
        members.insert(moved, at: targetIdx)
        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("outbounds", members)], removals: [])
    }

    package static func promotePolicyGroupMemberToPrimary(
        _ editor: NativeEditorController,
        groupTag: String,
        memberTag: String
    ) async throws {
        guard let outbounds = decodeArray(editor, pointer: "/outbounds"),
              let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == groupTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) else {
            return
        }
        var members = stringArray(outbounds[idx]["outbounds"])
        guard let fromIdx = members.firstIndex(of: memberTag), fromIdx > 0 else { return }
        let moved = members.remove(at: fromIdx)
        members.insert(moved, at: 0)
        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("outbounds", members)], removals: [])
    }

    package static func setPolicyGroupDefault(_ editor: NativeEditorController, groupTag: String, selectedMember: String) async throws {
        guard let outbounds = decodeArray(editor, pointer: "/outbounds"),
              let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == groupTag && ($0["type"] as? String) == "selector" }) else {
            return
        }
        let trimmed = selectedMember.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("default", trimmed)], removals: [])
    }

    package static func setPolicyGroupMembers(
        _ editor: NativeEditorController,
        groupTag: String,
        members: [String]
    ) async throws {
        guard let outbounds = decodeArray(editor, pointer: "/outbounds"),
              let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == groupTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) else {
            return
        }
        let group = outbounds[idx]
        let type = (group["type"] as? String) ?? "selector"
        let currentMembers = stringArray(group["outbounds"])

        var normalized: [String] = []
        for raw in members {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != groupTag, !normalized.contains(trimmed) else { continue }
            normalized.append(trimmed)
        }
        if normalized.isEmpty {
            normalized = ["DIRECT"]
        }

        var updates: [(String, Any)] = []
        if normalized != currentMembers {
            updates.append(("outbounds", normalized))
        }
        if type == "selector" {
            let currentDefault = (group["default"] as? String) ?? ""
            let hadOnlyDirect = currentMembers == ["DIRECT"] && currentDefault == "DIRECT" && normalized != ["DIRECT"]
            if currentDefault.isEmpty || !normalized.contains(currentDefault) || hadOnlyDirect,
               let first = normalized.first {
                updates.append(("default", first))
            }
        }
        guard !updates.isEmpty else { return }
        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: updates, removals: [])
    }

    package static func deletePolicyGroup(_ editor: NativeEditorController, tag: String) async throws {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let outbounds = decodeArray(editor, pointer: "/outbounds"),
           let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == trimmed && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) {
            let ref = try editor.unique("/outbounds/\(idx)")
            try await commitStep(editor, edits: [.removeElement(ref)])
        }
        try await cleanupRemovedTagsFromGroupsAndRoutes(editor, removedTags: [trimmed])
    }

    // MARK: - Rules & Final

    package static func rawRouteRules(_ editor: NativeEditorController) -> [[String: Any]] {
        decodeArray(editor, pointer: "/route/rules") ?? []
    }

    package static func quickRuleInsertionIndex(in rules: [[String: Any]]) -> Int {
        var idx = 0
        while idx < rules.count {
            let rule = rules[idx]
            let action = ((rule["action"] as? String) ?? "route").lowercased()
            let hasClashMode = rule["clash_mode"] != nil
            let isPreambleAction = ["sniff", "hijack-dns", "resolve"].contains(action)
            if isPreambleAction || hasClashMode {
                idx += 1
            } else {
                break
            }
        }
        return idx
    }

    package static func compileRuleDictionary(from draft: TidewayRuleDraft) throws -> [String: Any] {
        let desiredActionUpdates = try buildRuleActionMembers(actionKind: draft.actionKind, targetPolicy: draft.targetPolicy)
        let isLogicalEdit = draft.kind == .compound && !draft.logicalSubRules.isEmpty

        if isLogicalEdit {
            let mode = draft.logicalMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard ["and", "or"].contains(mode) else {
                throw NativeUIFailure.catalog("複合規則模式只支援 AND 或 OR")
            }
            var compiledChildren: [[String: Any]] = []
            for sub in draft.logicalSubRules {
                guard sub.kind != .compound else {
                    throw NativeUIFailure.catalog("視覺化複合規則子條件不支援再巢狀複合條件；請改用 JSONC 片段編輯")
                }
                let pair = try buildRuleMatchPair(kind: sub.kind, matchValue: sub.matchValue, explicitItems: sub.explicitMatchItems)
                var child: [String: Any] = [pair.0: pair.1]
                if sub.invert {
                    child["invert"] = true
                }
                compiledChildren.append(child)
            }
            guard !compiledChildren.isEmpty else {
                throw NativeUIFailure.catalog("複合規則至少需要一項子條件")
            }
            var dict: [String: Any] = [
                "type": "logical",
                "mode": mode,
                "rules": compiledChildren
            ]
            if draft.invert {
                dict["invert"] = true
            }
            for (k, v) in desiredActionUpdates.updates {
                dict[k] = v
            }
            return dict
        }

        let matchPair = try buildRuleMatchPair(kind: draft.kind, matchValue: draft.matchValue, explicitItems: draft.explicitMatchItems)
        var dict: [String: Any] = [matchPair.0: matchPair.1]
        if draft.invert {
            dict["invert"] = true
        }
        for (k, v) in desiredActionUpdates.updates {
            dict[k] = v
        }
        return dict
    }

    package static func findEquivalentRuleIndex(in rules: [[String: Any]], draft: TidewayRuleDraft) -> Int? {
        guard let target = try? compileRuleDictionary(from: draft) else {
            return nil
        }
        for (index, existing) in rules.enumerated() {
            var normalizedExisting = existing
            if normalizedExisting["action"] == nil {
                normalizedExisting["action"] = "route"
            }
            if jsonValuesEqual(normalizedExisting, target) {
                return index
            }
        }
        return nil
    }

    package static func upsertRule(
        _ editor: NativeEditorController,
        draft: TidewayRuleDraft,
        insertBeforeIndex: Int? = nil
    ) async throws {
        let desiredActionUpdates = try buildRuleActionMembers(actionKind: draft.actionKind, targetPolicy: draft.targetPolicy)
        let isLogicalEdit = draft.kind == .compound && !draft.logicalSubRules.isEmpty

        let preparedLogical: (mode: String, subRules: [[String: Any]])?
        let preparedMatchPair: (String, Any)?
        if isLogicalEdit {
            let mode = draft.logicalMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard ["and", "or"].contains(mode) else {
                throw NativeUIFailure.catalog("複合規則模式只支援 AND 或 OR")
            }
            var compiledChildren: [[String: Any]] = []
            for sub in draft.logicalSubRules {
                guard sub.kind != .compound else {
                    throw NativeUIFailure.catalog("視覺化複合規則子條件不支援再巢狀複合條件；請改用 JSONC 片段編輯")
                }
                let pair = try buildRuleMatchPair(kind: sub.kind, matchValue: sub.matchValue, explicitItems: sub.explicitMatchItems)
                var child: [String: Any] = [pair.0: pair.1]
                if sub.invert {
                    child["invert"] = true
                }
                compiledChildren.append(child)
            }
            guard !compiledChildren.isEmpty else {
                throw NativeUIFailure.catalog("複合規則至少需要一項子條件")
            }
            preparedLogical = (mode, compiledChildren)
            preparedMatchPair = nil
        } else if let index = draft.index {
            guard let rules = decodeArray(editor, pointer: "/route/rules"), rules.indices.contains(index) else {
                throw NativeUIFailure.catalog("指定規則索引不存在")
            }
            preparedLogical = nil
            preparedMatchPair = draft.kind == .compound ? nil : try buildRuleMatchPair(kind: draft.kind, matchValue: draft.matchValue, explicitItems: draft.explicitMatchItems)
        } else {
            guard draft.kind != .compound else {
                throw NativeUIFailure.catalog("建立複合規則請先新增至少一項子條件")
            }
            preparedLogical = nil
            preparedMatchPair = try buildRuleMatchPair(kind: draft.kind, matchValue: draft.matchValue, explicitItems: draft.explicitMatchItems)
        }

        try await ensureBaseScaffolding(editor)
        if decodeObject(editor, pointer: "/route")?["rules"] == nil {
            let routeRef = try editor.unique("/route")
            try await commitStep(editor, edits: [.insertMember(parent: routeRef, member: try newMember("rules", token: arrayToken([])), beforeMemberID: nil)])
        }

        let currentRuleCount = decodeArray(editor, pointer: "/route/rules")?.count ?? 0
        let resolvedInsertBeforeIndex: Int? = insertBeforeIndex.map { min(max(0, $0), currentRuleCount) }

        if let index = draft.index {
            let pointer = "/route/rules/\(index)"
            var updates: [(String, Any)] = desiredActionUpdates.updates
            var removals: [String] = desiredActionUpdates.removals

            if draft.invert {
                updates.append(("invert", true))
            } else {
                removals.append("invert")
            }

            if let logical = preparedLogical {
                updates.append(("type", "logical"))
                updates.append(("mode", logical.mode))
                updates.append(("rules", logical.subRules))
                removals.append(contentsOf: standardRuleMatchKeys)
            } else if let matchPair = preparedMatchPair {
                updates.append(matchPair)
                for key in standardRuleMatchKeys where key != matchPair.0 {
                    removals.append(key)
                }
                removals.append(contentsOf: ["type", "mode", "rules"])
            }
            try await patchObject(editor, pointer: pointer, updates: updates, removals: removals)
        } else if let logical = preparedLogical {
            var newRule: [String: Any] = [
                "type": "logical",
                "mode": logical.mode,
                "rules": logical.subRules
            ]
            if draft.invert {
                newRule["invert"] = true
            }
            for (k, v) in desiredActionUpdates.updates {
                newRule[k] = v
            }
            let rulesRef = try editor.unique("/route/rules")
            try await commitStep(editor, edits: [.insertElement(parent: rulesRef, token: try objectToken(newRule), beforeIndex: resolvedInsertBeforeIndex)])
        } else if let matchPair = preparedMatchPair {
            var newRule: [String: Any] = [:]
            newRule[matchPair.0] = matchPair.1
            if draft.invert {
                newRule["invert"] = true
            }
            for (k, v) in desiredActionUpdates.updates {
                newRule[k] = v
            }
            let rulesRef = try editor.unique("/route/rules")
            try await commitStep(editor, edits: [.insertElement(parent: rulesRef, token: try objectToken(newRule), beforeIndex: resolvedInsertBeforeIndex)])
        }
        try await syncDirectDNSRulesIfManaged(editor)
    }

    package static func updateRuleTarget(_ editor: NativeEditorController, index: Int, targetPolicy: String) async throws {
        guard let rules = decodeArray(editor, pointer: "/route/rules"), rules.indices.contains(index) else {
            throw NativeUIFailure.catalog("指定規則索引不存在")
        }
        let target = targetPolicy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            throw NativeUIFailure.catalog("目標策略不可為空")
        }
        let isReject = target.uppercased() == "REJECT"
        let actionResult = try buildRuleActionMembers(actionKind: isReject ? "reject" : "route", targetPolicy: target)
        try await patchObject(editor, pointer: "/route/rules/\(index)", updates: actionResult.updates, removals: actionResult.removals)
        try await syncDirectDNSRulesIfManaged(editor)
    }

    package static func moveRule(_ editor: NativeEditorController, fromIndex: Int, toIndex: Int) async throws {
        guard let rules = decodeArray(editor, pointer: "/route/rules"),
              rules.indices.contains(fromIndex),
              rules.indices.contains(toIndex) else {
            throw NativeUIFailure.catalog("規則排序索引超出範圍")
        }
        guard fromIndex != toIndex else { return }
        let elementRef = try editor.unique("/route/rules/\(fromIndex)")
        try await commitStep(editor, edits: [.moveElement(elementRef, toIndexAfterRemoval: toIndex)])
        try await syncDirectDNSRulesIfManaged(editor)
    }

    package static func deleteRule(_ editor: NativeEditorController, index: Int) async throws {
        guard let rules = decodeArray(editor, pointer: "/route/rules"), rules.indices.contains(index) else {
            throw NativeUIFailure.catalog("指定規則索引不存在")
        }
        let elementRef = try editor.unique("/route/rules/\(index)")
        try await commitStep(editor, edits: [.removeElement(elementRef)])
        try await syncDirectDNSRulesIfManaged(editor)
    }

    package static func setFinalOutbound(_ editor: NativeEditorController, target: String) async throws {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NativeUIFailure.catalog("預設最終出站 (FINAL) 不可為空")
        }
        try await ensureBaseScaffolding(editor)
        try await patchObject(editor, pointer: "/route", updates: [("final", trimmed)], removals: [])
    }

    // MARK: - Rule-Sets

    package static func upsertRuleSet(_ editor: NativeEditorController, draft: TidewayRuleSetDraft) async throws {
        let newTag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTag.isEmpty else {
            throw NativeUIFailure.catalog("規則集名稱 (tag) 不可為空")
        }
        try await ensureBaseScaffolding(editor)
        if decodeObject(editor, pointer: "/route")?["rule_set"] == nil {
            let routeRef = try editor.unique("/route")
            try await commitStep(editor, edits: [.insertMember(parent: routeRef, member: try newMember("rule_set", token: arrayToken([])), beforeMemberID: nil)])
        }

        let format = (draft.format == "source" || draft.format == "binary") ? draft.format : "binary"
        var updates: [(String, Any)] = [
            ("tag", newTag),
            ("type", draft.isRemote ? "remote" : "local"),
            ("format", format)
        ]
        var removals: [String] = []
        if draft.isRemote {
            let url = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { throw NativeUIFailure.catalog("遠端規則集 URL 不可為空") }
            updates.append(("url", url))
            let interval = draft.updateInterval.trimmingCharacters(in: .whitespacesAndNewlines)
            if !interval.isEmpty {
                updates.append(("update_interval", interval))
            } else {
                removals.append("update_interval")
            }
            let detour = draft.downloadDetour.trimmingCharacters(in: .whitespacesAndNewlines)
            if !detour.isEmpty {
                updates.append(("http_client", ["detour": detour]))
            } else {
                removals.append("http_client")
            }
            removals.append(contentsOf: ["path", "download_detour"])
        } else {
            let path = draft.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { throw NativeUIFailure.catalog("本地規則集路徑不可為空") }
            updates.append(("path", path))
            removals.append(contentsOf: ["url", "update_interval", "download_detour", "http_client"])
        }

        let lookupTag = (draft.originalTag?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let sets = decodeArray(editor, pointer: "/route/rule_set") ?? []
        if let lookupTag,
           let idx = sets.firstIndex(where: { ($0["tag"] as? String) == lookupTag }) {
            let oldTag = (sets[idx]["tag"] as? String) ?? lookupTag
            if oldTag != newTag,
               sets.enumerated().contains(where: { $0.offset != idx && ($0.element["tag"] as? String) == newTag }) {
                throw NativeUIFailure.catalog("已存在同名規則集「\(newTag)」")
            }
            try await patchObject(editor, pointer: "/route/rule_set/\(idx)", updates: updates, removals: removals)
            if oldTag != newTag {
                try await renameRuleSetTagInRules(editor, from: oldTag, to: newTag)
            }
        } else {
            if sets.contains(where: { ($0["tag"] as? String) == newTag }) {
                throw NativeUIFailure.catalog("已存在同名規則集「\(newTag)」")
            }
            let obj = Dictionary(uniqueKeysWithValues: updates)
            let arrayRef = try editor.unique("/route/rule_set")
            try await commitStep(editor, edits: [.insertElement(parent: arrayRef, token: try objectToken(obj), beforeIndex: nil)])
        }
        try await syncDirectDNSRulesIfManaged(editor)
    }

    package static func deleteRuleSet(_ editor: NativeEditorController, tag: String) async throws {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let sets = decodeArray(editor, pointer: "/route/rule_set"),
           let idx = sets.firstIndex(where: { ($0["tag"] as? String) == trimmed }) {
            let ref = try editor.unique("/route/rule_set/\(idx)")
            try await commitStep(editor, edits: [.removeElement(ref)])
        }

        // Remove references in /route/rules and /dns/rules (including nested logical rules) so sing-box config remains valid
        _ = try await cleanDeletedRuleSetInRuleArray(editor, arrayPointer: "/route/rules", removedTag: trimmed)
        _ = try await cleanDeletedRuleSetInRuleArray(editor, arrayPointer: "/dns/rules", removedTag: trimmed)
        try await syncDirectDNSRulesIfManaged(editor)
    }

    private static func ruleHasRemainingMatchConditions(
        _ dict: [String: Any],
        excludingRuleSet: Bool = false
    ) -> Bool {
        if let subRules = dict["rules"] as? [[String: Any]], !subRules.isEmpty {
            return true
        }
        return dict.keys.contains { key in
            if excludingRuleSet && key == "rule_set" {
                return false
            }
            return !nonMatchRuleKeys.contains(key) && !key.hasPrefix("x_") && !key.hasPrefix("x-")
        }
    }

    @discardableResult
    private static func cleanDeletedRuleSetInRuleArray(
        _ editor: NativeEditorController,
        arrayPointer: String,
        removedTag: String
    ) async throws -> Bool {
        guard let initialRules = decodeArray(editor, pointer: arrayPointer) else { return false }
        var didMutateArray = false
        for idx in initialRules.indices.reversed() {
            let itemPointer = "\(arrayPointer)/\(idx)"
            let shouldRemove = try await cleanDeletedRuleSetInRuleObject(
                editor,
                pointer: itemPointer,
                removedTag: removedTag
            )
            if shouldRemove {
                let ref = try editor.unique(itemPointer)
                try await commitStep(editor, edits: [.removeElement(ref)])
                didMutateArray = true
            }
        }
        return didMutateArray
    }

    private static func cleanDeletedRuleSetInRuleObject(
        _ editor: NativeEditorController,
        pointer: String,
        removedTag: String
    ) async throws -> Bool {
        guard var dict = decodeObject(editor, pointer: pointer) else { return false }

        var subArrayMutated = false
        if dict["rules"] is [[String: Any]] {
            subArrayMutated = try await cleanDeletedRuleSetInRuleArray(
                editor,
                arrayPointer: "\(pointer)/rules",
                removedTag: removedTag
            )
            dict = decodeObject(editor, pointer: pointer) ?? dict
        }

        var ruleSetCleared = false
        if let single = dict["rule_set"] as? String, single == removedTag {
            if ruleHasRemainingMatchConditions(dict, excludingRuleSet: true) {
                try await patchObject(editor, pointer: pointer, updates: [], removals: ["rule_set"])
                ruleSetCleared = true
            } else {
                return true
            }
        } else if var list = dict["rule_set"] as? [String], list.contains(removedTag) {
            list.removeAll { $0 == removedTag }
            if list.isEmpty {
                if ruleHasRemainingMatchConditions(dict, excludingRuleSet: true) {
                    try await patchObject(editor, pointer: pointer, updates: [], removals: ["rule_set"])
                    ruleSetCleared = true
                } else {
                    return true
                }
            } else {
                try await patchObject(editor, pointer: pointer, updates: [("rule_set", list)], removals: [])
            }
        }

        if subArrayMutated || ruleSetCleared {
            let latest = decodeObject(editor, pointer: pointer) ?? dict
            if !ruleHasRemainingMatchConditions(latest) {
                return true
            }
        }
        return false
    }

    // MARK: - CST Diffing & Patching Helpers

    private static let nestedManagedRemovalKeys: [String: Set<String>] = [
        "tls": ["enabled", "server_name", "insecure", "alpn", "utls", "reality"],
        "utls": ["enabled", "fingerprint"],
        "reality": ["enabled", "public_key", "short_id"],
        "transport": ["type", "path", "host", "headers", "service_name"],
        "obfs": ["type", "password"],
        "multiplex": ["enabled", "protocol", "max_connections", "min_streams", "max_streams", "padding", "brutal"],
        "brutal": ["enabled", "up_mbps", "down_mbps"],
        "udp_over_tcp": ["enabled", "version"]
    ]

    private static func patchObject(
        _ editor: NativeEditorController,
        pointer: String,
        updates: [(String, Any)],
        removals: [String]
    ) async throws {
        // 1. Apply updates step-by-step (recursing when both old & new values are JSON objects)
        var missingMembers: [NativeNewMember] = []
        for (key, desiredValue) in updates {
            guard let currentObject = decodeObject(editor, pointer: pointer) else {
                throw NativeUIFailure.catalog("目標節點不是有效的 JSON 物件：\(pointer)")
            }
            if let existingValue = currentObject[key] {
                if existingValue is [String: Any],
                   let desiredDict = desiredValue as? [String: Any] {
                    let nestedPointer = joinPointer(pointer, key)
                    let nestedUpdates = desiredDict.keys.sorted().map { ($0, desiredDict[$0]!) }
                    let nestedRemovals = nestedManagedRemovalKeys[key]
                        .map { Array($0.subtracting(desiredDict.keys)).sorted() } ?? []
                    try await patchObject(editor, pointer: nestedPointer, updates: nestedUpdates, removals: nestedRemovals)
                } else if !jsonValuesEqual(existingValue, desiredValue) {
                    let memberPointer = joinPointer(pointer, key)
                    let memberRef = try editor.unique(memberPointer)
                    try await commitStep(editor, edits: [.replaceValue(memberRef, token: try anyValueToken(desiredValue))])
                }
            } else {
                missingMembers.append(try newMember(key, token: try anyValueToken(desiredValue)))
            }
        }

        // 2. Insert all newly added members in one atomic step
        if !missingMembers.isEmpty {
            let parentRef = try editor.unique(pointer)
            try await commitStep(editor, edits: [.insertMembers(parent: parentRef, members: missingMembers)])
        }

        // 3. Remove obsolete managed members one step at a time
        for key in removals {
            guard let currentObject = decodeObject(editor, pointer: pointer), currentObject[key] != nil else {
                continue
            }
            let memberRef = try editor.unique(joinPointer(pointer, key))
            try await commitStep(editor, edits: [.removeMember(memberRef)])
        }
    }

    private struct NodeLocation {
        let pointer: String
        let tag: String
        let isEndpoint: Bool
    }

    private static func findNodeLocation(_ editor: NativeEditorController, tag: String?, pointer: String?) -> NodeLocation? {
        if let pointer, !pointer.isEmpty, let dict = decodeObject(editor, pointer: pointer) {
            let type = (dict["type"] as? String) ?? ""
            let nodeTag = (dict["tag"] as? String) ?? ""
            if pointer.hasPrefix("/endpoints/") && type == "wireguard" {
                return NodeLocation(pointer: pointer, tag: nodeTag, isEndpoint: true)
            }
            if pointer.hasPrefix("/outbounds/") && !nonNodeOutboundTypes.contains(type) {
                return NodeLocation(pointer: pointer, tag: nodeTag, isEndpoint: false)
            }
        }
        guard let tag, !tag.isEmpty else { return nil }
        if let outbounds = decodeArray(editor, pointer: "/outbounds"),
           let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == tag && !nonNodeOutboundTypes.contains(($0["type"] as? String) ?? "") }) {
            return NodeLocation(pointer: "/outbounds/\(idx)", tag: tag, isEndpoint: false)
        }
        if let endpoints = decodeArray(editor, pointer: "/endpoints"),
           let idx = endpoints.firstIndex(where: { ($0["tag"] as? String) == tag && ($0["type"] as? String) == "wireguard" }) {
            return NodeLocation(pointer: "/endpoints/\(idx)", tag: tag, isEndpoint: true)
        }
        return nil
    }

    private static func hasOutboundOrEndpointTag(
        _ editor: NativeEditorController,
        tag: String,
        excludingPointer: String? = nil
    ) -> Bool {
        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            for (idx, item) in outbounds.enumerated() {
                if "/outbounds/\(idx)" == excludingPointer { continue }
                if (item["tag"] as? String) == tag { return true }
            }
        }
        if let endpoints = decodeArray(editor, pointer: "/endpoints") {
            for (idx, item) in endpoints.enumerated() {
                if "/endpoints/\(idx)" == excludingPointer { continue }
                if (item["tag"] as? String) == tag { return true }
            }
        }
        return false
    }

    private static func appendNodeObject(_ editor: NativeEditorController, object: [String: Any], isEndpoint: Bool) async throws {
        let collection = isEndpoint ? "/endpoints" : "/outbounds"
        if decodeArray(editor, pointer: collection) == nil {
            let rootRef = try editor.unique("")
            let key = isEndpoint ? "endpoints" : "outbounds"
            let member = try newMember(key, token: arrayToken([object]))
            try await commitStep(editor, edits: [.insertMember(parent: rootRef, member: member, beforeMemberID: nil)])
        } else {
            let arrayRef = try editor.unique(collection)
            try await commitStep(editor, edits: [.insertElement(parent: arrayRef, token: try objectToken(object), beforeIndex: nil)])
        }
    }

    private static func batchMutateNodeCollection(
        _ editor: NativeEditorController,
        collectionPointer: String,
        collectionKey: String,
        removedTags: Set<String>,
        isEndpoint: Bool,
        appendedTokens: [Data]
    ) async throws {
        guard !removedTags.isEmpty || !appendedTokens.isEmpty else { return }
        guard let existing = decodeArray(editor, pointer: collectionPointer) else {
            guard !appendedTokens.isEmpty else { return }
            var arrayBytes = Data([91]) // '['
            for (idx, token) in appendedTokens.enumerated() {
                if idx > 0 { arrayBytes.append(44) }
                arrayBytes.append(token)
            }
            arrayBytes.append(93) // ']'
            let rootRef = try editor.unique("")
            let member = try newMember(collectionKey, token: arrayBytes)
            try await commitStep(editor, edits: [.insertMember(parent: rootRef, member: member, beforeMemberID: nil)])
            return
        }

        var removedIDs: [UInt64] = []
        if !removedTags.isEmpty {
            for (idx, item) in existing.enumerated() {
                let tag = (item["tag"] as? String) ?? ""
                let type = (item["type"] as? String) ?? ""
                let matches = isEndpoint
                    ? (removedTags.contains(tag) && type == "wireguard")
                    : (removedTags.contains(tag) && !nonNodeOutboundTypes.contains(type))
                if matches {
                    let ref = try editor.unique("\(collectionPointer)/\(idx)")
                    removedIDs.append(ref.entryOrElementID)
                }
            }
        }
        guard !removedIDs.isEmpty || !appendedTokens.isEmpty else { return }
        let arrayRef = try editor.unique(collectionPointer)
        try await commitStep(editor, edits: [
            .mutateElements(parent: arrayRef, removedElementIDs: removedIDs, appendedTokens: appendedTokens)
        ])
    }

    private static func removeNodeTags(_ editor: NativeEditorController, tags: Set<String>) async throws {
        guard !tags.isEmpty else { return }
        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/outbounds",
            collectionKey: "outbounds",
            removedTags: tags,
            isEndpoint: false,
            appendedTokens: []
        )
        try await batchMutateNodeCollection(
            editor,
            collectionPointer: "/endpoints",
            collectionKey: "endpoints",
            removedTags: tags,
            isEndpoint: true,
            appendedTokens: []
        )
    }

    private static func attachTagsToGroup(
        _ editor: NativeEditorController,
        tags: [String],
        groupTag: String,
        removedTags: Set<String>
    ) async throws {
        guard let outbounds = decodeArray(editor, pointer: "/outbounds"),
              let idx = outbounds.firstIndex(where: { ($0["tag"] as? String) == groupTag && policyGroupTypes.contains(($0["type"] as? String) ?? "") }) else {
            return
        }
        let group = outbounds[idx]
        let type = (group["type"] as? String) ?? "selector"
        let currentMembers = stringArray(group["outbounds"])
        let hadOnlyDirectPlaceholder = currentMembers == ["DIRECT"]

        var updated = currentMembers.filter { !removedTags.contains($0) }
        if !tags.isEmpty && updated == ["DIRECT"] {
            updated.removeAll()
        }
        for tag in tags where !tag.isEmpty && !updated.contains(tag) {
            updated.append(tag)
        }
        if updated.isEmpty {
            updated = ["DIRECT"]
        }

        var updates: [(String, Any)] = [("outbounds", updated)]
        if type == "selector" {
            let currentDefault = (group["default"] as? String) ?? ""
            let needResetDefault = currentDefault.isEmpty
                || removedTags.contains(currentDefault)
                || !updated.contains(currentDefault)
                || (hadOnlyDirectPlaceholder && !tags.isEmpty && currentDefault == "DIRECT")
            if needResetDefault, let first = updated.first {
                updates.append(("default", first))
            }
        }
        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: updates, removals: [])
    }

    private static func renameOutboundReference(_ editor: NativeEditorController, from oldTag: String, to newTag: String) async throws {
        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            for idx in outbounds.indices {
                let item = outbounds[idx]
                let type = (item["type"] as? String) ?? ""
                if policyGroupTypes.contains(type) {
                    let members = stringArray(item["outbounds"])
                    var updates: [(String, Any)] = []
                    if members.contains(oldTag) {
                        var deduplicated: [String] = []
                        for m in members {
                            let mapped = m == oldTag ? newTag : m
                            if !deduplicated.contains(mapped) { deduplicated.append(mapped) }
                        }
                        updates.append(("outbounds", deduplicated))
                    }
                    if type == "selector", (item["default"] as? String) == oldTag {
                        updates.append(("default", newTag))
                    }
                    if !updates.isEmpty {
                        try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: updates, removals: [])
                    }
                } else if (item["detour"] as? String) == oldTag {
                    try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: [("detour", newTag)], removals: [])
                }
            }
        }
        if let endpoints = decodeArray(editor, pointer: "/endpoints") {
            for idx in endpoints.indices where (endpoints[idx]["detour"] as? String) == oldTag {
                try await patchObject(editor, pointer: "/endpoints/\(idx)", updates: [("detour", newTag)], removals: [])
            }
        }
        if let rules = decodeArray(editor, pointer: "/route/rules") {
            for idx in rules.indices where (rules[idx]["outbound"] as? String) == oldTag {
                try await patchObject(editor, pointer: "/route/rules/\(idx)", updates: [("outbound", newTag)], removals: [])
            }
        }
        if let route = decodeObject(editor, pointer: "/route"), (route["final"] as? String) == oldTag {
            try await patchObject(editor, pointer: "/route", updates: [("final", newTag)], removals: [])
        }
    }

    private static func cleanupRemovedTagsFromGroupsAndRoutes(_ editor: NativeEditorController, removedTags: Set<String>) async throws {
        guard !removedTags.isEmpty else { return }
        if let outbounds = decodeArray(editor, pointer: "/outbounds") {
            let fallbackDirect = outbounds.contains { ($0["tag"] as? String) == "DIRECT" } ? "DIRECT"
                : (outbounds.first { ($0["type"] as? String) == "direct" }?["tag"] as? String ?? "DIRECT")
            for idx in outbounds.indices {
                let item = outbounds[idx]
                let type = (item["type"] as? String) ?? ""
                guard policyGroupTypes.contains(type) else { continue }
                let members = stringArray(item["outbounds"])
                var nextMembers = members.filter { !removedTags.contains($0) }
                if nextMembers.isEmpty {
                    nextMembers = [fallbackDirect]
                }
                var updates: [(String, Any)] = []
                if nextMembers != members {
                    updates.append(("outbounds", nextMembers))
                }
                if type == "selector" {
                    let currentDefault = (item["default"] as? String) ?? ""
                    if removedTags.contains(currentDefault) || (!currentDefault.isEmpty && !nextMembers.contains(currentDefault)) {
                        updates.append(("default", nextMembers.first ?? fallbackDirect))
                    }
                }
                if !updates.isEmpty {
                    try await patchObject(editor, pointer: "/outbounds/\(idx)", updates: updates, removals: [])
                }
            }
        }

        while let rules = decodeArray(editor, pointer: "/route/rules"),
              let idx = rules.lastIndex(where: { removedTags.contains(($0["outbound"] as? String) ?? "") }) {
            let ref = try editor.unique("/route/rules/\(idx)")
            try await commitStep(editor, edits: [.removeElement(ref)])
        }

        if let route = decodeObject(editor, pointer: "/route"),
           let finalTag = route["final"] as? String,
           removedTags.contains(finalTag) {
            let outbounds = decodeArray(editor, pointer: "/outbounds") ?? []
            let fallback = outbounds.contains { ($0["tag"] as? String) == "Proxy" } ? "Proxy"
                : (outbounds.first { ($0["type"] as? String) == "direct" }?["tag"] as? String ?? "DIRECT")
            try await patchObject(editor, pointer: "/route", updates: [("final", fallback)], removals: [])
        }
    }

    private static func renameRuleSetTagInRules(_ editor: NativeEditorController, from oldTag: String, to newTag: String) async throws {
        try await renameRuleSetTagInRuleArray(editor, arrayPointer: "/route/rules", from: oldTag, to: newTag)
        try await renameRuleSetTagInRuleArray(editor, arrayPointer: "/dns/rules", from: oldTag, to: newTag)
    }

    private static func renameRuleSetTagInRuleArray(
        _ editor: NativeEditorController,
        arrayPointer: String,
        from oldTag: String,
        to newTag: String
    ) async throws {
        guard let rules = decodeArray(editor, pointer: arrayPointer) else { return }
        for idx in rules.indices {
            let itemPointer = "\(arrayPointer)/\(idx)"
            let rule = rules[idx]
            if let single = rule["rule_set"] as? String, single == oldTag {
                try await patchObject(editor, pointer: itemPointer, updates: [("rule_set", newTag)], removals: [])
            } else if let list = rule["rule_set"] as? [String], list.contains(oldTag) {
                var deduplicated: [String] = []
                for item in list {
                    let mapped = item == oldTag ? newTag : item
                    if !deduplicated.contains(mapped) {
                        deduplicated.append(mapped)
                    }
                }
                try await patchObject(editor, pointer: itemPointer, updates: [("rule_set", deduplicated)], removals: [])
            }
            if rule["rules"] is [[String: Any]] {
                try await renameRuleSetTagInRuleArray(
                    editor,
                    arrayPointer: "\(itemPointer)/rules",
                    from: oldTag,
                    to: newTag
                )
            }
        }
    }

    // MARK: - Aether Keygen & Validation Helpers

    nonisolated package static func generateAetherKey() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        for _ in 0..<8 {
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            guard status == errSecSuccess else {
                throw NativeUIFailure.catalog("無法產生隨機 Aether 金鑰（SecRandomCopyBytes 失敗：\(status)）")
            }
            if bytes.contains(where: { $0 != 0 }) {
                return Data(bytes).base64EncodedString()
            }
        }
        throw NativeUIFailure.catalog("無法產生非零 Aether 金鑰")
    }

    nonisolated package static func generateAetherKeyPair() -> (privateKey: String, publicKey: String) {
        let priv = Curve25519.KeyAgreement.PrivateKey()
        return (
            privateKey: priv.rawRepresentation.base64EncodedString(),
            publicKey: priv.publicKey.rawRepresentation.base64EncodedString()
        )
    }

    nonisolated private static func decodeAetherBase64Key32(_ encoded: String) -> Data? {
        guard !encoded.contains("\r"), !encoded.contains("\n") else { return nil }
        let bytes = Array(encoded.utf8)
        switch bytes.count {
        case 44:
            guard bytes[43] == 0x3D, bytes[42] != 0x3D else { return nil }
        case 43:
            break
        default:
            return nil
        }
        var isStd: Bool? = nil
        var values = [UInt8]()
        values.reserveCapacity(43)
        for idx in 0..<43 {
            let b = bytes[idx]
            let val: UInt8
            if b >= 65 && b <= 90 {
                val = b - 65
            } else if b >= 97 && b <= 122 {
                val = b - 97 + 26
            } else if b >= 48 && b <= 57 {
                val = b - 48 + 52
            } else if b == 43 {
                if isStd == false { return nil }
                isStd = true
                val = 62
            } else if b == 47 {
                if isStd == false { return nil }
                isStd = true
                val = 63
            } else if b == 45 {
                if isStd == true { return nil }
                isStd = false
                val = 62
            } else if b == 95 {
                if isStd == true { return nil }
                isStd = false
                val = 63
            } else {
                return nil
            }
            values.append(val)
        }
        guard (values[42] & 0x03) == 0 else { return nil }
        var out = Data()
        out.reserveCapacity(32)
        var i = 0
        while i + 3 < 42 {
            let v0 = UInt32(values[i])
            let v1 = UInt32(values[i + 1])
            let v2 = UInt32(values[i + 2])
            let v3 = UInt32(values[i + 3])
            out.append(UInt8((v0 << 2) | (v1 >> 4)))
            out.append(UInt8(((v1 & 0x0F) << 4) | (v2 >> 2)))
            out.append(UInt8(((v2 & 0x03) << 6) | v3))
            i += 4
        }
        let a0 = UInt32(values[40])
        let a1 = UInt32(values[41])
        let a2 = UInt32(values[42])
        out.append(UInt8((a0 << 2) | (a1 >> 4)))
        out.append(UInt8(((a1 & 0x0F) << 4) | (a2 >> 2)))
        return out.count == 32 ? out : nil
    }

    nonisolated private static func validateAetherPSKPart(_ part: String, role: String) -> String? {
        guard !part.isEmpty else {
            return "Aether \(role)不可為空"
        }
        if let decoded = decodeAetherBase64Key32(part) {
            guard decoded.contains(where: { $0 != 0 }) else {
                return "Aether \(role)不可為全零金鑰"
            }
            return nil
        }
        guard part.utf8.count >= 16 else {
            return "Aether \(role)須為至少 16 字元密碼或有效 32-byte Base64 金鑰"
        }
        return nil
    }

    nonisolated package static func validateAetherSecret(_ secret: String) -> String? {
        guard !secret.isEmpty else {
            return "Aether 密碼 (password) 或金鑰 (key) 不可為空"
        }
        let utf8 = Array(secret.utf8)
        if let firstColon = utf8.firstIndex(of: 58), let lastColon = utf8.lastIndex(of: 58) {
            if firstColon == lastColon {
                let left = String(decoding: utf8[..<firstColon], as: UTF8.self)
                let right = String(decoding: utf8[(firstColon + 1)...], as: UTF8.self)
                let leftIsB64 = decodeAetherBase64Key32(left) != nil
                let rightIsB64 = decodeAetherBase64Key32(right) != nil
                if leftIsB64 || rightIsB64 || (left.utf8.count >= 16 && right.utf8.count >= 16) {
                    return validateAetherPSKPart(left, role: "伺服器金鑰 (iPSK) ")
                        ?? validateAetherPSKPart(right, role: "使用者金鑰 (uPSK) ")
                }
            } else {
                let firstLeft = String(decoding: utf8[..<firstColon], as: UTF8.self)
                if decodeAetherBase64Key32(firstLeft) != nil {
                    let rest = String(decoding: utf8[(firstColon + 1)...], as: UTF8.self)
                    return validateAetherPSKPart(firstLeft, role: "伺服器金鑰 (iPSK) ")
                        ?? validateAetherPSKPart(rest, role: "使用者金鑰 (uPSK) ")
                }
                let lastRight = String(decoding: utf8[(lastColon + 1)...], as: UTF8.self)
                if decodeAetherBase64Key32(lastRight) != nil {
                    let prefix = String(decoding: utf8[..<lastColon], as: UTF8.self)
                    return validateAetherPSKPart(prefix, role: "伺服器金鑰 (iPSK) ")
                        ?? validateAetherPSKPart(lastRight, role: "使用者金鑰 (uPSK) ")
                }
                var validSplitIdx: Int? = nil
                var validSplitCount = 0
                for idx in utf8.indices where utf8[idx] == 58 {
                    let left = String(decoding: utf8[..<idx], as: UTF8.self)
                    let right = String(decoding: utf8[(idx + 1)...], as: UTF8.self)
                    if decodeAetherBase64Key32(left) != nil || decodeAetherBase64Key32(right) != nil {
                        return validateAetherPSKPart(left, role: "伺服器金鑰 (iPSK) ")
                            ?? validateAetherPSKPart(right, role: "使用者金鑰 (uPSK) ")
                    }
                    if left.utf8.count >= 16 && right.utf8.count >= 16 {
                        validSplitIdx = idx
                        validSplitCount += 1
                    }
                }
                if validSplitCount >= 2 {
                    return "Aether EIH 雙重金鑰格式冒號位置歧義，請確認 <iPSK>:<uPSK>"
                }
                if let split = validSplitIdx {
                    let left = String(decoding: utf8[..<split], as: UTF8.self)
                    let right = String(decoding: utf8[(split + 1)...], as: UTF8.self)
                    return validateAetherPSKPart(left, role: "伺服器金鑰 (iPSK) ")
                        ?? validateAetherPSKPart(right, role: "使用者金鑰 (uPSK) ")
                }
            }
        }
        return validateAetherPSKPart(secret, role: "密碼或金鑰 ")
    }

    nonisolated package static func validateAetherPublicKey(_ encoded: String) -> String? {
        guard let raw = decodeAetherBase64Key32(encoded) else {
            return "Aether 公鑰 (public_key) 須為有效 32-byte Base64 字串"
        }
        guard raw.contains(where: { $0 != 0 }) else {
            return "Aether 公鑰 (public_key) 不可為全零金鑰"
        }
        do {
            let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
            let probe = Curve25519.KeyAgreement.PrivateKey()
            _ = try probe.sharedSecretFromKeyAgreement(with: pub)
            return nil
        } catch {
            return "Aether 公鑰 (public_key) 為無效或低階 Curve25519 點"
        }
    }

    nonisolated private static func decodeRawURLBase64Key32(_ encoded: String) -> Data? {
        guard !encoded.contains("\r"), !encoded.contains("\n") else { return nil }
        let bytes = Array(encoded.utf8)
        guard bytes.count == 43 else { return nil }
        var values = [UInt8]()
        values.reserveCapacity(43)
        for idx in 0..<43 {
            let b = bytes[idx]
            let val: UInt8
            if b >= 65 && b <= 90 {
                val = b - 65
            } else if b >= 97 && b <= 122 {
                val = b - 97 + 26
            } else if b >= 48 && b <= 57 {
                val = b - 48 + 52
            } else if b == 45 {
                val = 62
            } else if b == 95 {
                val = 63
            } else {
                return nil
            }
            values.append(val)
        }
        guard (values[42] & 0x03) == 0 else { return nil }
        var out = Data()
        out.reserveCapacity(32)
        var i = 0
        while i + 3 < 42 {
            let v0 = UInt32(values[i])
            let v1 = UInt32(values[i + 1])
            let v2 = UInt32(values[i + 2])
            let v3 = UInt32(values[i + 3])
            out.append(UInt8((v0 << 2) | (v1 >> 4)))
            out.append(UInt8(((v1 & 0x0F) << 4) | (v2 >> 2)))
            out.append(UInt8(((v2 & 0x03) << 6) | v3))
            i += 4
        }
        let a0 = UInt32(values[40])
        let a1 = UInt32(values[41])
        let a2 = UInt32(values[42])
        out.append(UInt8((a0 << 2) | (a1 >> 4)))
        out.append(UInt8(((a1 & 0x0F) << 4) | (a2 >> 2)))
        return out.count == 32 ? out : nil
    }

    nonisolated package static func validateRealityPublicKey(_ encoded: String) -> String? {
        let trimmed = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "VLESS Reality 公鑰 (public_key) 不可為空"
        }
        guard let decoded = decodeRawURLBase64Key32(trimmed) else {
            return "VLESS Reality 公鑰 (public_key) 須為有效的 32-byte URL-safe Base64 字串（43 字元、無 = 補位）"
        }
        guard decoded.contains(where: { $0 != 0 }) else {
            return "VLESS Reality 公鑰 (public_key) 不可為全零金鑰"
        }
        return nil
    }

    nonisolated package static func validateRealityShortID(_ encoded: String) -> String? {
        let trimmed = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= 16, trimmed.count % 2 == 0,
              trimmed.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) || ($0 >= 65 && $0 <= 70) }) else {
            return "VLESS Reality Short ID 須為最多 16 字元的偶數長度十六進位字串"
        }
        return nil
    }

    nonisolated package static func validateShadowsocks2022Password(_ password: String, method: String) -> String? {
        let requiredBytes: Int
        let allowsEIH: Bool
        switch method {
        case "2022-blake3-aes-128-gcm":
            requiredBytes = 16
            allowsEIH = true
        case "2022-blake3-aes-256-gcm":
            requiredBytes = 32
            allowsEIH = true
        case "2022-blake3-chacha20-poly1305":
            requiredBytes = 32
            allowsEIH = false
        default:
            return nil
        }
        guard !password.isEmpty else {
            return "\(method) 密碼不可為空，須為 \(requiredBytes)-byte 標準 Base64 金鑰"
        }
        let parts = password.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if !allowsEIH && parts.count > 1 {
            return "\(method) 不支援多金鑰 (EIH) 冒號分隔格式"
        }
        for part in parts {
            guard !part.isEmpty,
                  part.utf8.allSatisfy({
                      ($0 >= 65 && $0 <= 90) ||
                      ($0 >= 97 && $0 <= 122) ||
                      ($0 >= 48 && $0 <= 57) ||
                      $0 == 43 || $0 == 47 || $0 == 61
                  }),
                  let decoded = Data(base64Encoded: part),
                  decoded.count == requiredBytes else {
                return "\(method) 金鑰格式無效，每段皆須為 \(requiredBytes)-byte 標準 Base64 字串"
            }
        }
        return nil
    }

    nonisolated package static let supportedShadowsocksCiphers: Set<String> = [
        "none",
        "aes-128-gcm",
        "aes-192-gcm",
        "aes-256-gcm",
        "chacha20-ietf-poly1305",
        "xchacha20-ietf-poly1305",
        "2022-blake3-aes-128-gcm",
        "2022-blake3-aes-256-gcm",
        "2022-blake3-chacha20-poly1305",
        "aes-128-ctr",
        "aes-192-ctr",
        "aes-256-ctr",
        "aes-128-cfb",
        "aes-192-cfb",
        "aes-256-cfb",
        "rc4-md5",
        "chacha20-ietf",
        "xchacha20"
    ]

    nonisolated package static let supportedUTLSFingerprints: Set<String> = [
        "chrome", "chrome_psk", "chrome_psk_shuffle", "chrome_padding_psk_shuffle",
        "chrome_pq", "chrome_pq_psk",
        "firefox", "edge", "safari", "360", "qq", "ios", "android",
        "random", "randomized"
    ]

    nonisolated package static func validateStandardUUID(_ uuid: String, protocolName: String) -> String? {
        let trimmed = uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, UUID(uuidString: trimmed) != nil else {
            return "\(protocolName) 的 UUID 格式無效，請輸入標準 UUID"
        }
        return nil
    }

    nonisolated package static func validateTUICUUID(_ uuid: String) -> String? {
        validateStandardUUID(uuid, protocolName: "TUIC")
    }

    nonisolated package static func validateWireGuardKey32(_ raw: String, role: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "WireGuard \(role)不可為空"
        }
        guard !trimmed.contains("\r"), !trimmed.contains("\n"),
              trimmed.utf8.allSatisfy({
                  ($0 >= 65 && $0 <= 90) ||
                  ($0 >= 97 && $0 <= 122) ||
                  ($0 >= 48 && $0 <= 57) ||
                  $0 == 43 || $0 == 47 || $0 == 61
              }),
              let decoded = Data(base64Encoded: trimmed),
              decoded.count == 32 else {
            return "WireGuard \(role)須為有效的 32-byte 標準 Base64 金鑰"
        }
        return nil
    }

    nonisolated package static func isPlainIPLiteral(_ host: String) -> Bool {
        guard !host.isEmpty, !host.utf8.contains(0), !host.contains(where: \.isWhitespace) else { return false }
        var addr4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 { return true }
        var addr6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 { return true }
        return false
    }

    nonisolated package static func isValidCIDRPrefix(_ cidr: String) -> Bool {
        guard !cidr.isEmpty, !cidr.utf8.contains(0), !cidr.contains(where: \.isWhitespace) else { return false }
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let ipPart = String(parts[0])
        let prefixStr = String(parts[1])
        guard !ipPart.isEmpty, !prefixStr.isEmpty,
              prefixStr.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              (prefixStr == "0" || !prefixStr.hasPrefix("0")),
              let prefixLen = Int(prefixStr) else {
            return false
        }
        var addr4 = in_addr()
        if ipPart.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
            return (0...32).contains(prefixLen)
        }
        var addr6 = in6_addr()
        if ipPart.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            return (0...128).contains(prefixLen)
        }
        return false
    }

    nonisolated package static func validateURLTestTolerance(_ tolerance: Int) -> String? {
        guard (0...65535).contains(tolerance) else {
            return "測速容差 (tolerance) 必須介於 0 到 65535 之間"
        }
        return nil
    }

    nonisolated package static func validateFallbackMaxDelay(_ maxDelay: Int) -> String? {
        guard (0...65535).contains(maxDelay) else {
            return "最高延遲上限 (max_delay) 必須介於 0 到 65535 毫秒之間"
        }
        return nil
    }

    nonisolated package static func validateFallbackFailTimes(_ failTimes: Int) -> String? {
        guard (1...10).contains(failTimes) else {
            return "連續失敗觸發次數 (fail_times) 必須介於 1 到 10 之間"
        }
        return nil
    }

    nonisolated package static func validateFallbackRecoverTimes(_ recoverTimes: Int) -> String? {
        guard (1...10).contains(recoverTimes) else {
            return "連續恢復確認次數 (recover_times) 必須介於 1 到 10 之間"
        }
        return nil
    }

    nonisolated package static func validateURLTestIdleTimeout(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = parseNonNegativeGoDurationNanoseconds(trimmed, fieldLabel: "閒置逾時 (idle_timeout)")
        if let err = parsed.error {
            return err
        }
        guard let totalNs = parsed.ns, totalNs > 0 else {
            return "閒置逾時 (idle_timeout) 須大於 0（例如 30m 或 1h）"
        }
        return nil
    }

    nonisolated private static func parseNonNegativeGoDurationNanoseconds(_ raw: String, fieldLabel: String) -> (ns: UInt64?, error: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("-") else {
            return (nil, "\(fieldLabel) 不可為負數")
        }
        let body = trimmed.hasPrefix("+") ? String(trimmed.dropFirst()) : trimmed
        guard !body.isEmpty else {
            return (nil, "\(fieldLabel) 格式無效")
        }
        if body == "0" {
            return (0, nil)
        }
        let unitMultipliers: [String: UInt64] = [
            "ns": 1,
            "us": 1_000,
            "µs": 1_000,
            "μs": 1_000,
            "ms": 1_000_000,
            "s": 1_000_000_000,
            "m": 60 * 1_000_000_000,
            "h": 3_600 * 1_000_000_000,
            "d": 24 * 3_600 * 1_000_000_000
        ]
        var idx = body.startIndex
        var totalNs: UInt64 = 0
        let maxNs = UInt64(Int64.max)
        while idx < body.endIndex {
            var intVal: UInt64 = 0
            var hasIntDigits = false
            while idx < body.endIndex, let ascii = body[idx].asciiValue, ascii >= 48 && ascii <= 57 {
                hasIntDigits = true
                let digit = UInt64(ascii - 48)
                if intVal > (maxNs - digit) / 10 {
                    return (nil, "\(fieldLabel) 數值過大")
                }
                intVal = intVal * 10 + digit
                idx = body.index(after: idx)
            }
            var fracVal: UInt64 = 0
            var fracScale: Double = 1
            var hasFracDigits = false
            var fracOverflow = false
            if idx < body.endIndex, body[idx] == "." {
                idx = body.index(after: idx)
                while idx < body.endIndex, let ascii = body[idx].asciiValue, ascii >= 48 && ascii <= 57 {
                    hasFracDigits = true
                    if !fracOverflow {
                        let digit = UInt64(ascii - 48)
                        if fracVal > (maxNs - digit) / 10 {
                            fracOverflow = true
                        } else {
                            fracVal = fracVal * 10 + digit
                            fracScale *= 10
                        }
                    }
                    idx = body.index(after: idx)
                }
            }
            guard hasIntDigits || hasFracDigits else {
                return (nil, "\(fieldLabel) 格式無效，須為例如 300s 或 5m")
            }
            let unitStart = idx
            while idx < body.endIndex, !(body[idx] == "." || (body[idx].asciiValue.map { $0 >= 48 && $0 <= 57 } ?? false)) {
                idx = body.index(after: idx)
            }
            let unit = String(body[unitStart..<idx])
            guard let multiplier = unitMultipliers[unit] else {
                return (nil, "\(fieldLabel) 格式無效，須為例如 300s 或 5m")
            }
            guard intVal <= maxNs / multiplier else {
                return (nil, "\(fieldLabel) 數值過大")
            }
            var partNs = intVal * multiplier
            if fracVal > 0 {
                let added = UInt64(Double(fracVal) * (Double(multiplier) / fracScale))
                guard added <= maxNs - partNs else {
                    return (nil, "\(fieldLabel) 數值過大")
                }
                partNs += added
            }
            guard partNs <= maxNs - totalNs else {
                return (nil, "\(fieldLabel) 數值過大")
            }
            totalNs += partNs
        }
        return (totalNs, nil)
    }

    nonisolated package static func validateURLTestInterval(_ raw: String, idleTimeout: String? = nil) -> String? {
        let defaultIdleNs: UInt64 = 30 * 60 * 1_000_000_000
        var effectiveIdleNs = defaultIdleNs
        if let idleRaw = idleTimeout?.trimmingCharacters(in: .whitespacesAndNewlines), !idleRaw.isEmpty {
            let parsedIdle = parseNonNegativeGoDurationNanoseconds(idleRaw, fieldLabel: "閒置逾時 (idle_timeout)")
            if let err = parsedIdle.error {
                return err
            }
            if let idleNs = parsedIdle.ns, idleNs > 0 {
                effectiveIdleNs = idleNs
            }
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRaw = trimmed.isEmpty ? "300s" : trimmed
        let parsedInterval = parseNonNegativeGoDurationNanoseconds(effectiveRaw, fieldLabel: "測速間隔 (interval)")
        if let err = parsedInterval.error {
            return err
        }
        guard let totalNs = parsedInterval.ns, totalNs > 0 else {
            return "測速間隔 (interval) 須大於 0（例如 300s 或 5m）"
        }
        guard totalNs <= effectiveIdleNs else {
            return "測速間隔 (interval) 不可大於閒置逾時 (idle_timeout，預設 30m)"
        }
        return nil
    }

    package static func validateAetherHeartbeatInterval(_ raw: String) -> String? {
        let hb = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hb.isEmpty else { return nil }
        guard NativeFormatHint.matches(NativeFormatHint.durationPattern, text: hb) == true else {
            return "Aether 心跳間隔 (heartbeat_interval) 格式無效，須為例如 30s 或 -1s"
        }
        return nil
    }

    package static func validateAetherOutboundDictionary(_ dict: [String: Any]) throws {
        guard (dict["type"] as? String) == "aether" else {
            throw NativeUIFailure.catalog("節點類型不是 aether")
        }
        for legacy in ["tls", "transport", "fallback"] where dict[legacy] != nil {
            throw NativeUIFailure.catalog("Aether v2 不支援舊版 \(legacy) 欄位")
        }
        let server = (dict["server"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else {
            throw NativeUIFailure.catalog("Aether 伺服器位址 (server) 不可為空")
        }
        guard let port = strictInt(dict["server_port"]), (1...65535).contains(port) else {
            throw NativeUIFailure.catalog("Aether 伺服器埠號 (server_port) 必須介於 1 到 65535")
        }
        let password: String
        if let rawPassword = dict["password"] {
            guard let s = rawPassword as? String else {
                throw NativeUIFailure.catalog("Aether 的 password 欄位必須為字串")
            }
            password = s
        } else {
            password = ""
        }
        let key: String
        if let rawKey = dict["key"] {
            guard let s = rawKey as? String else {
                throw NativeUIFailure.catalog("Aether 的 key 欄位必須為字串")
            }
            key = s
        } else {
            key = ""
        }
        if !password.isEmpty && !key.isEmpty && password != key {
            throw NativeUIFailure.catalog("Aether 的 password 與 key 欄位衝突不一致")
        }
        let secret = !password.isEmpty ? password : key
        if let err = validateAetherSecret(secret) {
            throw NativeUIFailure.catalog(err)
        }
        if let rawCipher = dict["cipher"] {
            guard let cipher = rawCipher as? String else {
                throw NativeUIFailure.catalog("Aether cipher 必須為字串")
            }
            if !cipher.isEmpty {
                guard ["auto", "aes-256-gcm", "chacha20-poly1305"].contains(cipher) else {
                    throw NativeUIFailure.catalog("不支援的 Aether 加密演算法：\(cipher)")
                }
            }
        }
        if let rawPubKey = dict["public_key"] {
            guard let pubKey = rawPubKey as? String else {
                throw NativeUIFailure.catalog("Aether public_key 必須為字串")
            }
            if !pubKey.isEmpty, let err = validateAetherPublicKey(pubKey) {
                throw NativeUIFailure.catalog(err)
            }
        }
        if let rawHB = dict["heartbeat_interval"] {
            guard let hb = rawHB as? String, !hb.isEmpty,
                  NativeFormatHint.matches(NativeFormatHint.durationPattern, text: hb) == true else {
                throw NativeUIFailure.catalog("Aether 心跳間隔 (heartbeat_interval) 格式無效")
            }
        }
        if let disableShaping = dict["disable_shaping"], !isJSONBool(disableShaping) {
            throw NativeUIFailure.catalog("Aether disable_shaping 須為 Boolean")
        }
        if let rawNet = dict["network"] {
            if let net = rawNet as? String {
                guard ["tcp", "udp"].contains(net) else {
                    throw NativeUIFailure.catalog("Aether 承載網路 (network) 只支援 tcp 或 udp")
                }
            } else if let nets = rawNet as? [String] {
                guard !nets.isEmpty, Set(nets).isSubset(of: ["tcp", "udp"]) else {
                    throw NativeUIFailure.catalog("Aether 承載網路 (network) 只支援 tcp 與 udp")
                }
            } else {
                throw NativeUIFailure.catalog("Aether 承載網路 (network) 格式無效")
            }
        }
        if let rawUOT = dict["udp_over_tcp"] {
            if let num = rawUOT as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                _ = num.boolValue
            } else if let uotObj = rawUOT as? [String: Any] {
                if let enabled = uotObj["enabled"], !isJSONBool(enabled) {
                    throw NativeUIFailure.catalog("Aether udp_over_tcp.enabled 須為 Boolean")
                }
                if let rawVersion = uotObj["version"] {
                    guard let version = strictInt(rawVersion), [1, 2].contains(version) else {
                        throw NativeUIFailure.catalog("Aether udp_over_tcp.version 只支援整數 1 或 2")
                    }
                }
            } else {
                throw NativeUIFailure.catalog("Aether udp_over_tcp 須為 Boolean 或物件")
            }
        }
        if let rawMux = dict["multiplex"] {
            guard let mux = rawMux as? [String: Any] else {
                throw NativeUIFailure.catalog("Aether multiplex 須為物件")
            }
            if let enabled = mux["enabled"], !isJSONBool(enabled) {
                throw NativeUIFailure.catalog("Aether multiplex.enabled 須為 Boolean")
            }
            if let rawProto = mux["protocol"] {
                guard let proto = rawProto as? String,
                      ["h2mux", "smux", "yamux"].contains(proto) else {
                    throw NativeUIFailure.catalog("不支援的 Multiplex 協定：\(rawProto)")
                }
            }
            for countKey in ["max_connections", "min_streams", "max_streams"] {
                if let rawCount = mux[countKey], strictNonNegativeInt(rawCount) == nil {
                    throw NativeUIFailure.catalog("Aether multiplex.\(countKey) 必須為非負整數")
                }
            }
            if let padding = mux["padding"], !isJSONBool(padding) {
                throw NativeUIFailure.catalog("Aether multiplex.padding 須為 Boolean")
            }
            if let rawBrutal = mux["brutal"] {
                guard let brutal = rawBrutal as? [String: Any] else {
                    throw NativeUIFailure.catalog("Aether multiplex.brutal 須為物件")
                }
                if let enabled = brutal["enabled"], !isJSONBool(enabled) {
                    throw NativeUIFailure.catalog("Aether multiplex.brutal.enabled 須為 Boolean")
                }
                let brutalEnabled = (brutal["enabled"] as? Bool) ?? false
                for mbpsKey in ["up_mbps", "down_mbps"] {
                    if let rawMbps = brutal[mbpsKey], strictNonNegativeInt(rawMbps) == nil {
                        throw NativeUIFailure.catalog("Aether multiplex.brutal.\(mbpsKey) 必須為非負整數")
                    }
                }
                if brutalEnabled {
                    guard let upMbps = strictNonNegativeInt(brutal["up_mbps"]), upMbps > 0,
                          let downMbps = strictNonNegativeInt(brutal["down_mbps"]), downMbps > 0 else {
                        throw NativeUIFailure.catalog("Aether multiplex.brutal 啟用時 up_mbps 與 down_mbps 必須為大於 0 的整數")
                    }
                }
            }
        }
    }

    // MARK: - Protocol Draft Builders & Parsers

    private static func buildNodeDictionary(draft: TidewayProxyNodeDraft, tag: String) throws -> [String: Any] {
        let server = draft.server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else {
            throw NativeUIFailure.catalog("伺服器位址不可為空")
        }
        guard (1...65535).contains(draft.serverPort) else {
            throw NativeUIFailure.catalog("伺服器埠號必須介於 1 到 65535 之間")
        }

        if draft.proto == .wireguard {
            let localAddresses = splitCommaList(draft.wgLocalAddress)
            guard !localAddresses.isEmpty else {
                throw NativeUIFailure.catalog("WireGuard 本地端位址不可為空")
            }
            for addr in localAddresses {
                guard isValidCIDRPrefix(addr) else {
                    throw NativeUIFailure.catalog("WireGuard 本地端位址必須為有效的 IPv4 或 IPv6 CIDR（例如 10.0.0.2/32）：\(addr)")
                }
            }
            let privKey = draft.wgPrivateKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if let keyErr = validateWireGuardKey32(privKey, role: "私鑰 (private_key)") {
                throw NativeUIFailure.catalog(keyErr)
            }
            let peerPubKey = draft.wgPeerPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if let keyErr = validateWireGuardKey32(peerPubKey, role: "對端公鑰 (public_key)") {
                throw NativeUIFailure.catalog(keyErr)
            }
            var obj: [String: Any] = [
                "type": "wireguard",
                "tag": tag,
                "address": localAddresses,
                "private_key": privKey,
                "mtu": max(576, draft.wgMTU),
                "peers": [[
                    "address": server,
                    "port": draft.serverPort,
                    "public_key": peerPubKey,
                    "allowed_ips": ["0.0.0.0/0", "::/0"]
                ]]
            ]
            applyCommonNetworkFields(draft: draft, to: &obj)
            return obj
        }

        var obj: [String: Any] = [
            "type": draft.proto.rawValue,
            "tag": tag,
            "server": server,
            "server_port": draft.serverPort
        ]

        switch draft.proto {
        case .shadowsocks:
            let method = draft.method.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedMethod = method.isEmpty ? "2022-blake3-aes-128-gcm" : method
            guard supportedShadowsocksCiphers.contains(resolvedMethod) else {
                throw NativeUIFailure.catalog("不支援的 Shadowsocks 加密方法：\(resolvedMethod)")
            }
            if resolvedMethod.hasPrefix("2022-blake3-") {
                if let pskErr = validateShadowsocks2022Password(draft.password, method: resolvedMethod) {
                    throw NativeUIFailure.catalog(pskErr)
                }
            } else if resolvedMethod != "none" && draft.password.isEmpty {
                throw NativeUIFailure.catalog("Shadowsocks 密碼不可為空")
            }
            obj["method"] = resolvedMethod
            obj["password"] = draft.password

        case .vmess:
            let uuidText = draft.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
            if let uuidErr = validateStandardUUID(uuidText, protocolName: "VMess") {
                throw NativeUIFailure.catalog(uuidErr)
            }
            obj["uuid"] = uuidText
            let methodTrimmed = draft.method.trimmingCharacters(in: .whitespacesAndNewlines)
            let vmessCiphers = ["auto", "zero", "aes-128-gcm", "chacha20-poly1305", "aes-128-cfb", "none"]
            obj["security"] = vmessCiphers.contains(methodTrimmed) ? methodTrimmed : "auto"
            if !draft.packetEncoding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                obj["packet_encoding"] = draft.packetEncoding.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try applyTLSFields(draft: draft, required: false, to: &obj)
            applyTransportFields(draft: draft, to: &obj)

        case .vless:
            let uuidText = draft.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
            if let uuidErr = validateStandardUUID(uuidText, protocolName: "VLESS") {
                throw NativeUIFailure.catalog(uuidErr)
            }
            obj["uuid"] = uuidText
            let flow = draft.flow.trimmingCharacters(in: .whitespacesAndNewlines)
            if !flow.isEmpty { obj["flow"] = flow }
            let pe = draft.packetEncoding.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pe.isEmpty { obj["packet_encoding"] = pe }
            if draft.realityEnabled {
                let fp = draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fp.isEmpty else {
                    throw NativeUIFailure.catalog("啟用 VLESS Reality 時必須指定 uTLS 指紋（例如 chrome）")
                }
                guard supportedUTLSFingerprints.contains(fp) else {
                    throw NativeUIFailure.catalog("不支援的 uTLS 指紋：\(fp)")
                }
                if let pkErr = validateRealityPublicKey(draft.realityPublicKey) {
                    throw NativeUIFailure.catalog(pkErr)
                }
                if let sidErr = validateRealityShortID(draft.realityShortID) {
                    throw NativeUIFailure.catalog(sidErr)
                }
            }
            try applyTLSFields(draft: draft, required: false, to: &obj)
            applyTransportFields(draft: draft, to: &obj)

        case .trojan:
            obj["password"] = draft.password
            try applyTLSFields(draft: draft, required: false, to: &obj)
            applyTransportFields(draft: draft, to: &obj)

        case .hysteria2:
            obj["password"] = draft.password
            if let up = draft.upMbps, up > 0 { obj["up_mbps"] = up }
            if let down = draft.downMbps, down > 0 { obj["down_mbps"] = down }
            let normalizedPorts = try normalizeHysteria2ServerPorts(draft.serverPorts)
            if !normalizedPorts.isEmpty {
                obj["server_ports"] = normalizedPorts
            }
            let hop = draft.hopInterval.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hop.isEmpty {
                if let hopErr = validatePositiveGoDuration(hop, fieldLabel: "Hysteria2 跳躍間隔 (hop_interval)") {
                    throw NativeUIFailure.catalog(hopErr)
                }
                obj["hop_interval"] = hop
            }
            let obfsMode = draft.obfsMode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard obfsMode.isEmpty || ["salamander", "gecko"].contains(obfsMode) else {
                throw NativeUIFailure.catalog("不支援的 Hysteria2 混淆模式：\(obfsMode)")
            }
            if !obfsMode.isEmpty {
                guard !draft.obfsPassword.isEmpty else {
                    throw NativeUIFailure.catalog("啟用 Hysteria2 混淆時必須填寫混淆密碼")
                }
                obj["obfs"] = [
                    "type": obfsMode,
                    "password": draft.obfsPassword
                ]
            }
            try applyTLSFields(draft: draft, required: true, to: &obj)

        case .tuic:
            let uuidText = draft.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
            if let uuidErr = validateTUICUUID(uuidText) {
                throw NativeUIFailure.catalog(uuidErr)
            }
            obj["uuid"] = uuidText
            if !draft.password.isEmpty { obj["password"] = draft.password }
            let cc = draft.congestionControl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cc.isEmpty { obj["congestion_control"] = cc }
            let relay = draft.udpRelayMode.trimmingCharacters(in: .whitespacesAndNewlines)
            if !relay.isEmpty { obj["udp_relay_mode"] = relay }
            try applyTLSFields(draft: draft, required: true, to: &obj)

        case .snell:
            let version = draft.snellVersion >= 6 ? 6 : 4
            guard !draft.psk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NativeUIFailure.catalog("Snell PSK 金鑰不可為空")
            }
            obj["version"] = version
            obj["psk"] = draft.psk
            let obfs = draft.obfsMode.trimmingCharacters(in: .whitespacesAndNewlines)
            let validModes = version >= 6 ? ["default", "unshaped", "unsafe-raw"] : ["none", "http", "tls"]
            if !obfs.isEmpty && validModes.contains(obfs) {
                obj[version >= 6 ? "mode" : "obfs_mode"] = obfs
            }

        case .socks:
            obj["version"] = "5"
            if !draft.username.isEmpty { obj["username"] = draft.username }
            if !draft.password.isEmpty { obj["password"] = draft.password }

        case .http:
            if !draft.username.isEmpty { obj["username"] = draft.username }
            if !draft.password.isEmpty { obj["password"] = draft.password }
            try applyTLSFields(draft: draft, required: false, to: &obj)

        case .anytls:
            obj["password"] = draft.password
            try applyTLSFields(draft: draft, required: true, to: &obj)

        case .aether:
            let rawPassword = draft.password
            let rawKey = draft.aetherKey
            if !rawPassword.isEmpty && !rawKey.isEmpty && rawPassword != rawKey {
                throw NativeUIFailure.catalog("Aether 的 password 與 key 欄位不可同時設定且內容不一致")
            }
            let effectiveSecret = !rawPassword.isEmpty ? rawPassword : rawKey
            if let secretErr = validateAetherSecret(effectiveSecret) {
                throw NativeUIFailure.catalog(secretErr)
            }
            if !rawPassword.isEmpty { obj["password"] = rawPassword }
            if !rawKey.isEmpty { obj["key"] = rawKey }

            let cipher = draft.aetherCipher.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCipher = cipher.isEmpty ? "auto" : cipher
            guard ["auto", "aes-256-gcm", "chacha20-poly1305"].contains(resolvedCipher) else {
                throw NativeUIFailure.catalog("不支援的 Aether 加密演算法：\(resolvedCipher)")
            }
            obj["cipher"] = resolvedCipher

            let pubKey = draft.aetherPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pubKey.isEmpty {
                if let pubErr = validateAetherPublicKey(pubKey) {
                    throw NativeUIFailure.catalog(pubErr)
                }
                obj["public_key"] = pubKey
            }

            let rawNet = draft.aetherNetwork.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !rawNet.isEmpty {
                let parts = splitCommaList(rawNet).map { $0.lowercased() }
                var ordered: [String] = []
                for p in parts {
                    guard ["tcp", "udp"].contains(p) else {
                        throw NativeUIFailure.catalog("Aether 承載網路 (network) 只支援 tcp 或 udp")
                    }
                    if !ordered.contains(p) { ordered.append(p) }
                }
                if ordered.count == 1, let single = ordered.first {
                    obj["network"] = single
                } else if !ordered.isEmpty {
                    obj["network"] = ordered
                }
            }

            let hb = draft.aetherHeartbeatInterval.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hb.isEmpty {
                guard NativeFormatHint.matches(NativeFormatHint.durationPattern, text: hb) == true else {
                    throw NativeUIFailure.catalog("Aether 心跳間隔 (heartbeat_interval) 格式無效，須為例如 30s 或 -1s")
                }
                obj["heartbeat_interval"] = hb
            }

            if draft.aetherDisableShaping {
                obj["disable_shaping"] = true
            }

        case .wireguard:
            break
        }

        try applyMultiplexAndUOTFields(draft: draft, to: &obj)
        applyCommonNetworkFields(draft: draft, to: &obj)
        return obj
    }

    private static func applyMultiplexAndUOTFields(draft: TidewayProxyNodeDraft, to obj: inout [String: Any]) throws {
        if multiplexSupportedProtocols.contains(draft.proto), draft.aetherMultiplexEnabled {
            let muxProto = draft.aetherMultiplexProtocol.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedMuxProto = muxProto.isEmpty ? "h2mux" : muxProto
            guard ["h2mux", "smux", "yamux"].contains(resolvedMuxProto) else {
                throw NativeUIFailure.catalog("不支援的 Multiplex 協定：\(resolvedMuxProto)")
            }
            var mux: [String: Any] = ["enabled": true, "protocol": resolvedMuxProto]
            if let maxConn = draft.aetherMultiplexMaxConnections {
                guard maxConn >= 0 else { throw NativeUIFailure.catalog("Multiplex max_connections 不可為負數") }
                if maxConn > 0 { mux["max_connections"] = maxConn }
            }
            if let minStreams = draft.aetherMultiplexMinStreams {
                guard minStreams >= 0 else { throw NativeUIFailure.catalog("Multiplex min_streams 不可為負數") }
                if minStreams > 0 { mux["min_streams"] = minStreams }
            }
            if let maxStreams = draft.aetherMultiplexMaxStreams {
                guard maxStreams >= 0 else { throw NativeUIFailure.catalog("Multiplex max_streams 不可為負數") }
                if maxStreams > 0 { mux["max_streams"] = maxStreams }
            }
            if draft.aetherMultiplexPadding {
                mux["padding"] = true
            }
            if draft.multiplexBrutalEnabled {
                guard let upMbps = draft.multiplexBrutalUpMbps, upMbps > 0,
                      let downMbps = draft.multiplexBrutalDownMbps, downMbps > 0 else {
                    throw NativeUIFailure.catalog("啟用 Multiplex Brutal 時，up_mbps 與 down_mbps 必須為大於 0 的整數")
                }
                mux["brutal"] = [
                    "enabled": true,
                    "up_mbps": upMbps,
                    "down_mbps": downMbps
                ]
            }
            obj["multiplex"] = mux
        }

        if udpOverTCPSupportedProtocols.contains(draft.proto), draft.aetherUDPOverTCPEnabled {
            if let version = draft.aetherUDPOverTCPVersion {
                guard [1, 2].contains(version) else {
                    throw NativeUIFailure.catalog("UDP over TCP 版本只支援 1 或 2")
                }
                obj["udp_over_tcp"] = ["enabled": true, "version": version]
            } else {
                obj["udp_over_tcp"] = true
            }
        }
    }

    nonisolated package static func normalizeHysteria2ServerPorts(_ raw: String) throws -> [String] {
        let tokens = splitCommaList(raw)
        guard !tokens.isEmpty else { return [] }
        var normalized: [String] = []
        for token in tokens {
            if token.contains(":") || token.contains("-") {
                guard !(token.contains(":") && token.contains("-")) else {
                    throw NativeUIFailure.catalog("Hysteria2 server_ports 範圍格式無效：\(token)")
                }
                let sep: Character = token.contains(":") ? ":" : "-"
                let parts = token.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 2,
                      !parts[0].isEmpty, !parts[1].isEmpty,
                      parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                      parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                      let start = Int(parts[0]), let end = Int(parts[1]),
                      (1...65535).contains(start), (1...65535).contains(end),
                      start <= end else {
                    throw NativeUIFailure.catalog("Hysteria2 server_ports 範圍須為 1-65535 且起始不大於結束（例如 20000:50000）：\(token)")
                }
                normalized.append("\(start):\(end)")
            } else {
                guard token.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let port = Int(token), (1...65535).contains(port) else {
                    throw NativeUIFailure.catalog("Hysteria2 server_ports 埠號無效（例如 20000:50000）：\(token)")
                }
                normalized.append("\(port):\(port)")
            }
        }
        return normalized
    }

    nonisolated package static func validatePositiveGoDuration(_ raw: String, fieldLabel: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = parseNonNegativeGoDurationNanoseconds(trimmed, fieldLabel: fieldLabel)
        if let err = parsed.error {
            return err
        }
        guard let ns = parsed.ns, ns > 0 else {
            return "\(fieldLabel) 須大於 0（例如 30s）"
        }
        return nil
    }

    private static func applyCommonNetworkFields(draft: TidewayProxyNodeDraft, to obj: inout [String: Any]) {
        if draft.tcpFastOpen && draft.proto != .anytls { obj["tcp_fast_open"] = true }
        if draft.udpFragment { obj["udp_fragment"] = true }
        let detour = draft.detour.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detour.isEmpty { obj["detour"] = detour }
    }

    private static func applyTLSFields(draft: TidewayProxyNodeDraft, required: Bool, to obj: inout [String: Any]) throws {
        let realityEnabled = draft.proto == .vless && draft.realityEnabled
        let shouldEnable = required || draft.tlsEnabled || realityEnabled
        guard shouldEnable else { return }

        var tls: [String: Any] = ["enabled": true]
        let sni = draft.tlsServerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sni.isEmpty { tls["server_name"] = sni }
        if draft.tlsInsecure { tls["insecure"] = true }
        let alpn = splitCommaList(draft.tlsALPN)
        if !alpn.isEmpty { tls["alpn"] = alpn }
        let fp = draft.utlsFingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveFP = (realityEnabled && fp.isEmpty) ? "chrome" : fp
        if !effectiveFP.isEmpty {
            guard supportedUTLSFingerprints.contains(effectiveFP) else {
                throw NativeUIFailure.catalog("不支援的 uTLS 指紋：\(effectiveFP)")
            }
            tls["utls"] = ["enabled": true, "fingerprint": effectiveFP]
        }
        if realityEnabled {
            var reality: [String: Any] = [
                "enabled": true,
                "public_key": draft.realityPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
            ]
            let sid = draft.realityShortID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sid.isEmpty { reality["short_id"] = sid }
            tls["reality"] = reality
        }
        obj["tls"] = tls
    }

    private static func applyTransportFields(draft: TidewayProxyNodeDraft, to obj: inout [String: Any]) {
        let tt = draft.transportType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !tt.isEmpty else { return }
        var transport: [String: Any] = ["type": tt]
        let path = draft.transportPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = draft.transportHost.trimmingCharacters(in: .whitespacesAndNewlines)

        switch tt {
        case "ws":
            if !path.isEmpty { transport["path"] = path }
            if !host.isEmpty { transport["headers"] = ["Host": host] }
        case "grpc":
            if !path.isEmpty { transport["service_name"] = path }
        case "http":
            if !path.isEmpty { transport["path"] = path }
            let hosts = splitCommaList(host)
            if !hosts.isEmpty { transport["host"] = hosts }
        case "httpupgrade":
            if !path.isEmpty { transport["path"] = path }
            if !host.isEmpty { transport["host"] = host }
        default:
            if !path.isEmpty { transport["path"] = path }
        }
        obj["transport"] = transport
    }

    private static func parseNodeSummary(dict: [String: Any], pointer: String, isEndpoint: Bool) -> TidewayProxyNodeSummary {
        let tag = (dict["tag"] as? String) ?? ""
        let type = (dict["type"] as? String) ?? ""
        let proto = TidewayNodeProtocol(rawValue: type)

        var tlsBadge: String? = nil
        if proto != .aether, let tls = dict["tls"] as? [String: Any], (tls["enabled"] as? Bool) == true {
            if let reality = tls["reality"] as? [String: Any], (reality["enabled"] as? Bool) == true {
                tlsBadge = "Reality"
            } else {
                tlsBadge = "TLS"
            }
        }

        var endpointSummary = ""
        if isEndpoint, type == "wireguard", let peers = dict["peers"] as? [[String: Any]], let firstPeer = peers.first {
            let addr = (firstPeer["address"] as? String) ?? ""
            let port = intValue(firstPeer["port"]) ?? 51820
            endpointSummary = addr.isEmpty ? "WireGuard Endpoint" : "\(addr):\(port)"
        } else {
            let server = (dict["server"] as? String) ?? ""
            let port = intValue(dict["server_port"])
            if !server.isEmpty, let port {
                endpointSummary = "\(server):\(port)"
            } else if !server.isEmpty {
                endpointSummary = server
            } else {
                endpointSummary = type
            }
        }

        var draft: TidewayProxyNodeDraft? = nil
        if let proto {
            var d = TidewayProxyNodeDraft()
            d.originalTag = tag
            d.pointer = pointer
            d.proto = proto
            d.tag = tag
            d.tcpFastOpen = (proto != .anytls) && ((dict["tcp_fast_open"] as? Bool) ?? false)
            d.udpFragment = (dict["udp_fragment"] as? Bool) ?? false
            d.detour = (dict["detour"] as? String) ?? ""

            if proto == .wireguard {
                if let addrs = dict["address"] as? [String] {
                    d.wgLocalAddress = addrs.joined(separator: ", ")
                } else if let addr = dict["address"] as? String {
                    d.wgLocalAddress = addr
                }
                d.wgPrivateKey = (dict["private_key"] as? String) ?? ""
                d.wgMTU = intValue(dict["mtu"]) ?? 1408
                if let peers = dict["peers"] as? [[String: Any]], let first = peers.first {
                    d.server = (first["address"] as? String) ?? ""
                    d.serverPort = intValue(first["port"]) ?? 51820
                    d.wgPeerPublicKey = (first["public_key"] as? String) ?? ""
                }
            } else {
                d.server = (dict["server"] as? String) ?? ""
                d.serverPort = intValue(dict["server_port"]) ?? 443
                d.password = (dict["password"] as? String) ?? ""
                d.uuid = (dict["uuid"] as? String) ?? ""
                d.method = (dict["method"] as? String) ?? (dict["security"] as? String) ?? ""
                d.username = (dict["username"] as? String) ?? ""
                d.flow = (dict["flow"] as? String) ?? ""
                d.packetEncoding = (dict["packet_encoding"] as? String) ?? "xudp"
                d.upMbps = intValue(dict["up_mbps"])
                d.downMbps = intValue(dict["down_mbps"])
                if let obfs = dict["obfs"] as? [String: Any] {
                    d.obfsMode = (obfs["type"] as? String) ?? ""
                    d.obfsPassword = (obfs["password"] as? String) ?? ""
                } else {
                    d.obfsMode = (dict["obfs_mode"] as? String) ?? (dict["mode"] as? String) ?? ""
                }
                d.psk = (dict["psk"] as? String) ?? ""
                d.snellVersion = intValue(dict["version"]) ?? 4
                d.congestionControl = (dict["congestion_control"] as? String) ?? "bbr"
                if let explicitRelay = dict["udp_relay_mode"] as? String {
                    d.udpRelayMode = explicitRelay
                } else if (dict["udp_over_stream"] as? Bool) == true {
                    d.udpRelayMode = ""
                } else {
                    d.udpRelayMode = "native"
                }
                if proto == .hysteria2 {
                    d.serverPorts = stringArray(dict["server_ports"]).joined(separator: ", ")
                    d.hopInterval = (dict["hop_interval"] as? String) ?? ""
                }
                if proto == .aether {
                    d.aetherKey = (dict["key"] as? String) ?? ""
                    d.aetherCipher = (dict["cipher"] as? String) ?? "auto"
                    d.aetherPublicKey = (dict["public_key"] as? String) ?? ""
                    if let netStr = dict["network"] as? String {
                        d.aetherNetwork = netStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    } else {
                        let nets = stringArray(dict["network"])
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                            .filter { !$0.isEmpty }
                        let netSet = Set(nets)
                        if netSet == Set(["tcp", "udp"]) {
                            d.aetherNetwork = "tcp,udp"
                        } else if netSet == Set(["tcp"]) {
                            d.aetherNetwork = "tcp"
                        } else if netSet == Set(["udp"]) {
                            d.aetherNetwork = "udp"
                        } else if !nets.isEmpty {
                            d.aetherNetwork = nets.joined(separator: ",")
                        }
                    }
                    d.aetherHeartbeatInterval = (dict["heartbeat_interval"] as? String) ?? ""
                    d.aetherDisableShaping = (dict["disable_shaping"] as? Bool) ?? false
                }
                if multiplexSupportedProtocols.contains(proto), let mux = dict["multiplex"] as? [String: Any] {
                    d.aetherMultiplexEnabled = (mux["enabled"] as? Bool) ?? false
                    d.aetherMultiplexProtocol = (mux["protocol"] as? String) ?? "h2mux"
                    d.aetherMultiplexMaxConnections = intValue(mux["max_connections"])
                    d.aetherMultiplexMinStreams = intValue(mux["min_streams"])
                    d.aetherMultiplexMaxStreams = intValue(mux["max_streams"])
                    d.aetherMultiplexPadding = (mux["padding"] as? Bool) ?? false
                    if let brutal = mux["brutal"] as? [String: Any] {
                        d.multiplexBrutalEnabled = (brutal["enabled"] as? Bool) ?? false
                        d.multiplexBrutalUpMbps = intValue(brutal["up_mbps"])
                        d.multiplexBrutalDownMbps = intValue(brutal["down_mbps"])
                    }
                }
                if udpOverTCPSupportedProtocols.contains(proto), let rawUOT = dict["udp_over_tcp"] {
                    if let num = rawUOT as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                        d.aetherUDPOverTCPEnabled = num.boolValue
                        d.aetherUDPOverTCPVersion = nil
                    } else if let uotObj = rawUOT as? [String: Any] {
                        d.aetherUDPOverTCPEnabled = (uotObj["enabled"] as? Bool) ?? false
                        d.aetherUDPOverTCPVersion = intValue(uotObj["version"])
                    }
                }

                if let tls = dict["tls"] as? [String: Any] {
                    d.tlsEnabled = (tls["enabled"] as? Bool) ?? false
                    d.tlsServerName = (tls["server_name"] as? String) ?? ""
                    d.tlsInsecure = (tls["insecure"] as? Bool) ?? false
                    d.tlsALPN = stringArray(tls["alpn"]).joined(separator: ", ")
                    if let utls = tls["utls"] as? [String: Any], (utls["enabled"] as? Bool) ?? true {
                        d.utlsFingerprint = (utls["fingerprint"] as? String) ?? ""
                    }
                    if let reality = tls["reality"] as? [String: Any] {
                        d.realityEnabled = (reality["enabled"] as? Bool) ?? false
                        d.realityPublicKey = (reality["public_key"] as? String) ?? ""
                        d.realityShortID = (reality["short_id"] as? String) ?? ""
                    }
                }
                if let transport = dict["transport"] as? [String: Any] {
                    let tt = (transport["type"] as? String) ?? ""
                    d.transportType = tt
                    if tt == "grpc" {
                        d.transportPath = (transport["service_name"] as? String) ?? ""
                    } else {
                        d.transportPath = (transport["path"] as? String) ?? ""
                    }
                    if tt == "ws", let headers = transport["headers"] as? [String: Any] {
                        d.transportHost = (headers["Host"] as? String) ?? (headers["host"] as? String) ?? ""
                    } else {
                        d.transportHost = stringArray(transport["host"]).joined(separator: ", ")
                    }
                }
            }
            draft = d
        }

        return TidewayProxyNodeSummary(
            id: pointer,
            pointer: pointer,
            tag: tag,
            type: type,
            protocolBadge: proto?.displayName ?? type.uppercased(),
            endpointSummary: endpointSummary,
            tlsBadge: tlsBadge,
            isKnownProtocol: proto != nil,
            draft: draft
        )
    }

    // MARK: - Rule Builders & Parsers

    private static func buildRuleActionMembers(
        actionKind: String,
        targetPolicy: String
    ) throws -> (updates: [(String, Any)], removals: [String]) {
        let action = actionKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let target = targetPolicy.trimmingCharacters(in: .whitespacesAndNewlines)

        if action == "reject" || (action == "route" && target.uppercased() == "REJECT") {
            return (updates: [("action", "reject")], removals: ["outbound"])
        }
        if ["sniff", "resolve", "hijack-dns", "route-options"].contains(action) {
            return (updates: [("action", action)], removals: ["outbound"])
        }
        let outbound = target.isEmpty ? "Proxy" : target
        return (updates: [("action", "route"), ("outbound", outbound)], removals: [])
    }

    private static let re2MetaCharacters: Set<Character> = Set("\\.+*?()|[]{}^$")

    private static func escapeRE2(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count * 2)
        for ch in text {
            if re2MetaCharacters.contains(ch) {
                result.append("\\")
            }
            result.append(ch)
        }
        return result
    }

    private static func wildcardToRE2(_ pattern: String) -> String {
        var result = ""
        result.reserveCapacity(pattern.count * 2)
        for ch in pattern {
            switch ch {
            case "*":
                result.append("[^/]*")
            case "?":
                result.append("[^/]")
            default:
                if re2MetaCharacters.contains(ch) {
                    result.append("\\")
                }
                result.append(ch)
            }
        }
        return result
    }

    private static func compileProcessNameItem(_ value: String) throws -> (mode: String, key: String, value: String) {
        guard !value.isEmpty,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.contains(where: { $0.isNewline }),
              !value.utf8.contains(0) else {
            throw NativeUIFailure.catalog("程序名稱不可為空或包含換行／NUL 字元")
        }
        if !value.hasPrefix("/") {
            guard !value.contains("/") else {
                throw NativeUIFailure.catalog("程序名稱不可使用相對路徑；若要指定路徑請以 / 開頭")
            }
            if value.contains("*") || value.contains("?") {
                return ("wildcard", "process_path_regex", "(^|/)" + wildcardToRE2(value) + "$")
            }
            return ("filename", "process_name", value)
        }
        guard value.contains(where: { $0 != "/" }) else {
            throw NativeUIFailure.catalog("程序路徑不可為空斜線")
        }
        if value.hasSuffix("/") {
            return ("bundlePrefix", "process_path_regex", "^" + escapeRE2(value))
        }
        return ("path", "process_path", value)
    }

    private static func decodeCanonicalProcessPathRegex(_ regex: String) -> String? {
        guard !regex.isEmpty,
              !regex.contains(where: { $0.isNewline }),
              !regex.utf8.contains(0) else {
            return nil
        }

        if regex.hasPrefix("(^|/)"), regex.hasSuffix("$") {
            let body = regex.dropFirst(5).dropLast(1)
            var decoded = ""
            var i = body.startIndex
            while i < body.endIndex {
                if body[i...].hasPrefix("[^/]*") {
                    decoded.append("*")
                    i = body.index(i, offsetBy: 5)
                } else if body[i...].hasPrefix("[^/]") {
                    decoded.append("?")
                    i = body.index(i, offsetBy: 4)
                } else if body[i] == "\\" {
                    let nextIdx = body.index(after: i)
                    guard nextIdx < body.endIndex else { return nil }
                    let ch = body[nextIdx]
                    guard re2MetaCharacters.contains(ch) || ch == "/" || ch == " " else { return nil }
                    decoded.append(ch)
                    i = body.index(after: nextIdx)
                } else {
                    let ch = body[i]
                    guard !re2MetaCharacters.contains(ch), ch != "/" else { return nil }
                    decoded.append(ch)
                    i = body.index(after: i)
                }
            }
            guard !decoded.isEmpty, !decoded.contains("/"), (decoded.contains("*") || decoded.contains("?")) else {
                return nil
            }
            return decoded
        }

        if regex.hasPrefix("^/"), regex.hasSuffix("/"), !regex.hasSuffix("$") {
            let body = regex.dropFirst(1)
            var decoded = ""
            var i = body.startIndex
            while i < body.endIndex {
                if body[i] == "\\" {
                    let nextIdx = body.index(after: i)
                    guard nextIdx < body.endIndex else { return nil }
                    let ch = body[nextIdx]
                    guard re2MetaCharacters.contains(ch) || ch == "/" || ch == " " else { return nil }
                    decoded.append(ch)
                    i = body.index(after: nextIdx)
                } else {
                    let ch = body[i]
                    guard !re2MetaCharacters.contains(ch) else { return nil }
                    decoded.append(ch)
                    i = body.index(after: i)
                }
            }
            guard decoded.hasPrefix("/"), decoded.hasSuffix("/"), decoded.contains(where: { $0 != "/" }) else {
                return nil
            }
            return decoded
        }

        return nil
    }

    nonisolated package static func splitProcessMatchList(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let parts = splitCommaList(trimmed)
        if trimmed.hasPrefix("/"), parts.count > 1, parts.contains(where: { !$0.hasPrefix("/") }) {
            return [trimmed]
        }
        return parts
    }

    nonisolated package static func resolvedProcessMatchItems(matchValue: String, explicitItems: [String]?) -> [String] {
        let trimmed = matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitItems {
            let cleaned = explicitItems
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !cleaned.isEmpty, (trimmed.isEmpty || cleaned.joined(separator: ", ") == trimmed) {
                return cleaned
            }
        }
        return splitProcessMatchList(trimmed)
    }

    private static func buildRuleMatchPair(
        kind: TidewayRuleKind,
        matchValue: String,
        explicitItems: [String]? = nil
    ) throws -> (String, Any) {
        let trimmed = matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .ipPrivate:
            return ("ip_is_private", true)
        case .domainSuffix:
            let items = splitCommaList(trimmed)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫網域後綴") }
            return ("domain_suffix", items)
        case .domainKeyword:
            let items = splitCommaList(trimmed)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫網域關鍵字") }
            return ("domain_keyword", items)
        case .domain:
            let items = splitCommaList(trimmed)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫完整網域") }
            return ("domain", items)
        case .ipCIDR:
            let items = splitCommaList(trimmed)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫 IP CIDR 網段") }
            for item in items {
                guard isValidCIDRPrefix(item) else {
                    throw NativeUIFailure.catalog("IP CIDR 格式無效，須為例如 192.168.0.0/16 或 fc00::/7：\(item)")
                }
            }
            return ("ip_cidr", items)
        case .processName:
            let items = resolvedProcessMatchItems(matchValue: trimmed, explicitItems: explicitItems)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫程式名稱") }
            let compiled = try items.map(compileProcessNameItem)
            let modes = Set(compiled.map(\.mode))
            guard modes.count == 1, let targetKey = compiled.first?.key else {
                throw NativeUIFailure.catalog("單筆規則請勿混用不同程序比對模式（檔名、萬用字元、完整路徑、App 套件前綴）；請拆分為多筆規則")
            }
            return (targetKey, compiled.map(\.value))
        case .processPath:
            let items = resolvedProcessMatchItems(matchValue: trimmed, explicitItems: explicitItems)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫程式路徑") }
            for item in items {
                guard item.hasPrefix("/"),
                      item.contains(where: { $0 != "/" }),
                      !item.contains(where: { $0.isNewline }),
                      !item.utf8.contains(0) else {
                    throw NativeUIFailure.catalog("程式完整路徑必須以 / 開頭且不可為空斜線")
                }
            }
            return ("process_path", items)
        case .dstPort:
            guard !trimmed.isEmpty else { throw NativeUIFailure.catalog("請填寫目標埠號") }
            let rawTokens = trimmed.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !rawTokens.isEmpty, !rawTokens.contains(where: \.isEmpty) else {
                throw NativeUIFailure.catalog("埠號格式無效，不可含空白逗號分隔")
            }
            var singlePorts: [Int] = []
            var portRanges: [String] = []
            for token in rawTokens {
                if token.contains(":") || token.contains("-") {
                    guard !(token.contains(":") && token.contains("-")) else {
                        throw NativeUIFailure.catalog("埠號範圍格式無效：\(token)")
                    }
                    let sep: Character = token.contains(":") ? ":" : "-"
                    let bounds = token.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
                    guard bounds.count == 2,
                          !bounds[0].isEmpty, !bounds[1].isEmpty,
                          bounds[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                          bounds[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                          let start = Int(bounds[0]), let end = Int(bounds[1]),
                          (1...65535).contains(start), (1...65535).contains(end),
                          start <= end else {
                        throw NativeUIFailure.catalog("埠號範圍格式無效，須為 1-65535 且起始不大於結束（例如 80:443）：\(token)")
                    }
                    portRanges.append("\(start):\(end)")
                } else {
                    guard token.allSatisfy({ $0.isASCII && $0.isNumber }),
                          let port = Int(token),
                          (1...65535).contains(port) else {
                        throw NativeUIFailure.catalog("埠號格式無效，須為 1-65535 數字或範圍（如 80:443）：\(token)")
                    }
                    singlePorts.append(port)
                }
            }
            if !singlePorts.isEmpty && !portRanges.isEmpty {
                throw NativeUIFailure.catalog("單筆規則不可混用單一埠號與埠號範圍；請拆分為多筆規則")
            }
            if !portRanges.isEmpty {
                return ("port_range", portRanges)
            }
            return ("port", singlePorts)
        case .protocolMatch:
            let items = splitCommaList(trimmed).map { $0.lowercased() }
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請填寫協定名稱（如 tcp、udp、quic、http）") }
            if items.allSatisfy({ ["tcp", "udp", "icmp"].contains($0) }) {
                return ("network", items)
            }
            return ("protocol", items)
        case .ruleSet:
            let items = splitCommaList(trimmed)
            guard !items.isEmpty else { throw NativeUIFailure.catalog("請選擇或填寫規則集名稱") }
            return ("rule_set", items)
        case .compound:
            throw NativeUIFailure.catalog("不支援直接建立複合規則")
        }
    }

    private static func parseRuleSummary(
        dict: [String: Any],
        index: Int,
        pointer: String,
        blockTags: Set<String>
    ) -> TidewayRuleSummary {
        let action = (dict["action"] as? String) ?? "route"
        let outbound = dict["outbound"] as? String
        let invert = (dict["invert"] as? Bool) ?? false

        let targetDisplay: String
        let isSystemAction: Bool
        let draftActionKind: String
        let draftTargetPolicy: String

        if action == "reject" || (outbound.map { blockTags.contains($0) } ?? false) {
            targetDisplay = "REJECT"
            isSystemAction = false
            draftActionKind = "reject"
            draftTargetPolicy = "REJECT"
        } else if action != "route" {
            targetDisplay = action
            isSystemAction = true
            draftActionKind = action
            draftTargetPolicy = outbound ?? "Proxy"
        } else {
            let resolved = outbound ?? "Proxy"
            targetDisplay = resolved
            isSystemAction = false
            draftActionKind = "route"
            draftTargetPolicy = resolved
        }

        let matchKeyCandidates: [(String, TidewayRuleKind)] = [
            ("domain_suffix", .domainSuffix),
            ("domain_keyword", .domainKeyword),
            ("domain", .domain),
            ("ip_cidr", .ipCIDR),
            ("ip_is_private", .ipPrivate),
            ("process_name", .processName),
            ("process_path", .processPath),
            ("process_path_regex", .processName),
            ("port", .dstPort),
            ("port_range", .dstPort),
            ("protocol", .protocolMatch),
            ("network", .protocolMatch),
            ("rule_set", .ruleSet)
        ]

        let nonRuleStructuralKeys: Set<String> = ["type", "action", "outbound", "invert", "override_address", "override_port", "sniffer", "timeout"]
        let extraMatchKeys = dict.keys.filter { key in
            !nonRuleStructuralKeys.contains(key) && !standardRuleMatchKeys.contains(key) && !key.hasPrefix("x_") && !key.hasPrefix("x-")
        }
        let presentStandardKeys = matchKeyCandidates.filter { dict[$0.0] != nil }

        let isLogical = (dict["type"] as? String) == "logical"
        var canonicalRegexValues: [String]? = nil
        var nonCanonicalRegex = false
        if !isLogical,
           presentStandardKeys.count == 1,
           presentStandardKeys[0].0 == "process_path_regex",
           extraMatchKeys.isEmpty {
            let rawAnyCount = (dict["process_path_regex"] as? [Any])?.count ?? (dict["process_path_regex"] is String ? 1 : 0)
            let rawValues = stringArray(dict["process_path_regex"])
            let decoded = rawValues.compactMap(decodeCanonicalProcessPathRegex)
            if !rawValues.isEmpty,
               rawValues.count == rawAnyCount,
               decoded.count == rawValues.count,
               let compiledModes = try? Set(decoded.map { try compileProcessNameItem($0).mode }),
               compiledModes.count == 1 {
                canonicalRegexValues = decoded
            } else {
                nonCanonicalRegex = true
            }
        }
        let isCompound = isLogical || presentStandardKeys.count > 1 || !extraMatchKeys.isEmpty || presentStandardKeys.isEmpty || nonCanonicalRegex

        let kind: TidewayRuleKind
        let matchValue: String
        let matchSummary: String

        var parsedLogicalMode = "and"
        var parsedLogicalSubRules: [TidewayRuleDraft] = []

        var parsedExplicitMatchItems: [String]? = nil
        if isCompound {
            kind = .compound
            if isLogical {
                let rawMode = ((dict["mode"] as? String) ?? "and").lowercased()
                parsedLogicalMode = rawMode == "or" ? "or" : "and"
                let mode = parsedLogicalMode.uppercased()
                let rawSubRules = dict["rules"] as? [[String: Any]] ?? []
                var childSummaries: [TidewayRuleSummary] = []
                for (subIdx, subDict) in rawSubRules.enumerated() {
                    let sub = parseRuleSummary(
                        dict: subDict,
                        index: subIdx,
                        pointer: "\(pointer)/rules/\(subIdx)",
                        blockTags: blockTags
                    )
                    childSummaries.append(sub)
                }
                if !childSummaries.isEmpty && childSummaries.allSatisfy({ !$0.isCompound }) {
                    parsedLogicalSubRules = childSummaries.map(\.draft)
                }
                let count = rawSubRules.count
                if !parsedLogicalSubRules.isEmpty {
                    let joined = childSummaries.prefix(3).map { "\($0.kind.rawValue):\($0.matchSummary)" }.joined(separator: " \(mode) ")
                    let suffix = count > 3 ? " …(共 \(count) 項)" : ""
                    matchSummary = "\(mode) · \(joined)\(suffix)"
                } else {
                    matchSummary = "複合規則 (\(mode) · \(count) 項)"
                }
            } else {
                let parts = (presentStandardKeys.map(\.0) + extraMatchKeys.sorted()).map { k -> String in
                    if let arr = dict[k] as? [Any] {
                        return "\(k): \(arr.map { String(describing: $0) }.joined(separator: ", "))"
                    }
                    return "\(k): \(dict[k].map { String(describing: $0) } ?? "")"
                }
                matchSummary = parts.isEmpty ? "複合規則" : parts.joined(separator: " · ")
            }
            matchValue = ""
        } else if let matched = presentStandardKeys.first {
            kind = matched.1
            if kind == .ipPrivate {
                matchValue = ""
                matchSummary = invert ? "非私有 IP" : "區域網 / 私有 IP"
            } else if let canonicalRegexValues {
                matchValue = canonicalRegexValues.joined(separator: ", ")
                matchSummary = invert ? "NOT (\(matchValue))" : matchValue
                if canonicalRegexValues.contains(where: { $0.contains(",") }) {
                    parsedExplicitMatchItems = canonicalRegexValues
                }
            } else {
                let values = stringOrIntArray(dict[matched.0])
                matchValue = values.joined(separator: ", ")
                matchSummary = invert ? "NOT (\(matchValue))" : matchValue
                if (kind == .processName || kind == .processPath),
                   values.contains(where: { $0.contains(",") }) {
                    parsedExplicitMatchItems = values
                }
            }
        } else {
            kind = .compound
            matchValue = ""
            matchSummary = "自訂規則"
        }

        var draft = TidewayRuleDraft()
        draft.index = index
        draft.kind = kind
        draft.matchValue = matchValue
        draft.explicitMatchItems = parsedExplicitMatchItems
        draft.targetPolicy = draftTargetPolicy
        draft.actionKind = draftActionKind
        draft.invert = invert
        draft.logicalMode = parsedLogicalMode
        draft.logicalSubRules = parsedLogicalSubRules

        return TidewayRuleSummary(
            id: "\(index):\(pointer)",
            index: index,
            pointer: pointer,
            kind: kind,
            matchSummary: matchSummary,
            targetDisplay: targetDisplay,
            isSystemAction: isSystemAction,
            isCompound: isCompound,
            draft: draft
        )
    }

    // MARK: - Low-Level Snapshot & Token Helpers

    private static func decodeObject(_ editor: NativeEditorController, pointer: String) -> [String: Any]? {
        guard let ref = try? editor.unique(pointer),
              let data = try? editor.serializedNative(ref),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private static func decodeArray(_ editor: NativeEditorController, pointer: String) -> [[String: Any]]? {
        guard let ref = try? editor.unique(pointer),
              let data = try? editor.serializedNative(ref),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        return arr
    }

    private static func joinPointer(_ base: String, _ key: String) -> String {
        let escaped = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
        if base.isEmpty || base == "/" {
            return "/" + escaped
        }
        return base + "/" + escaped
    }

    private static func newMember(_ key: String, token: Data) throws -> NativeNewMember {
        NativeNewMember(keyToken: try stringToken(key), valueToken: token)
    }

    private static func stringToken(_ value: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func intToken(_ value: Int) -> Data {
        Data(String(value).utf8)
    }

    private static func boolToken(_ value: Bool) -> Data {
        Data((value ? "true" : "false").utf8)
    }

    private static func objectToken(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func arrayToken(_ value: [Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func anyValueToken(_ value: Any) throws -> Data {
        if isJSONBool(value), let b = value as? Bool {
            return boolToken(b)
        }
        if let s = value as? String {
            return try stringToken(s)
        }
        if let i = value as? Int {
            return intToken(i)
        }
        if let d = value as? Double {
            return Data(String(d).utf8)
        }
        if let dict = value as? [String: Any] {
            return try objectToken(dict)
        }
        if let arr = value as? [Any] {
            return try arrayToken(arr)
        }
        if value is NSNull {
            return Data("null".utf8)
        }
        throw NativeUIFailure.catalog("不支援的 JSON 值型別")
    }

    private static func isJSONBool(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func jsonValuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        if lhs is NSNull && rhs is NSNull { return true }
        let lhsBool = isJSONBool(lhs)
        let rhsBool = isJSONBool(rhs)
        if lhsBool != rhsBool { return false }
        if lhsBool, let a = lhs as? Bool, let b = rhs as? Bool {
            return a == b
        }
        if let a = lhs as? String, let b = rhs as? String {
            return a == b
        }
        if let a = lhs as? NSNumber, let b = rhs as? NSNumber {
            return a == b
        }
        if let a = lhs as? [Any], let b = rhs as? [Any] {
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { jsonValuesEqual($0.0, $0.1) }
        }
        if let a = lhs as? [String: Any], let b = rhs as? [String: Any] {
            guard a.count == b.count, Set(a.keys) == Set(b.keys) else { return false }
            return a.keys.allSatisfy { jsonValuesEqual(a[$0]!, b[$0]!) }
        }
        return false
    }

    private static func intValue(_ value: Any?) -> Int? {
        guard let value, !isJSONBool(value) else { return nil }
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func strictInt(_ value: Any?) -> Int? {
        guard let value, !isJSONBool(value) else { return nil }
        if let i = value as? Int { return i }
        if let n = value as? NSNumber,
           !CFNumberIsFloatType(n),
           n.doubleValue.isFinite,
           n.doubleValue.rounded() == n.doubleValue,
           let i = Int(n.stringValue) {
            return i
        }
        return nil
    }

    private static func strictNonNegativeInt(_ value: Any?) -> Int? {
        guard let i = strictInt(value), i >= 0 else { return nil }
        return i
    }

    private static func stringArray(_ value: Any?) -> [String] {
        if let list = value as? [String] { return list }
        if let list = value as? [Any] { return list.compactMap { $0 as? String } }
        if let s = value as? String { return [s] }
        return []
    }

    private static func stringOrIntArray(_ value: Any?) -> [String] {
        if let list = value as? [Any] {
            return list.compactMap { item -> String? in
                if let s = item as? String { return s }
                if !isJSONBool(item), let n = item as? NSNumber { return n.stringValue }
                return nil
            }
        }
        if let s = value as? String { return [s] }
        if let value, !isJSONBool(value), let n = value as? NSNumber { return [n.stringValue] }
        return []
    }

    nonisolated private static func splitCommaList(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func normalizeMode(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "direct": return "Direct"
        case "global": return "Global"
        case "rule": return "Rule"
        default: return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func isIPLiteral(_ host: String) -> Bool {
        var addr4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 { return true }
        var addr6 = in6_addr()
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if stripped.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 { return true }
        return false
    }
}
