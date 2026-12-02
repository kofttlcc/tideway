import Foundation

public struct ConfigurationExportResult: Sendable {
    public let bytes: Data?
    public let report: CompatibilityReport
}

/// Standalone configuration exporters operating directly on native sing-box JSONC.
public enum ConfigurationExport {
    /// Target compatibility mode for standalone sing-box JSON export.
    public enum SingBoxCompatibility: String, Sendable, Equatable {
        /// Native format for Tideway (macOS) and Aether-sing-box (Linux), preserving `"type": "fallback"` losslessly.
        case native
        /// Compatibility format for external vanilla sing-box, downgrading `"type": "fallback"` to `"type": "urltest"`.
        case vanillaSingBox
    }

    /// The generated standalone core file keeps DNS settings, but strips App runtime API, cache paths, and broker endpoints.
    public static func singBox(
        _ data: Data,
        name: String = "匯出配置",
        compatibility: SingBoxCompatibility = .native
    ) throws -> ConfigurationExportResult {
        var report = CompatibilityReport()
        let jsonData = try JSONCDocument(data).jsonData()
        guard var root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw TidewayError.invalid("設定檔根節點須為 JSON object")
        }
        if let inbounds = root["inbounds"] as? [[String: Any]],
           inbounds.contains(where: { ($0["tag"] as? String) == "TIDEWAY-SCRIPT-BROKER" }) {
            throw TidewayError.invalid("獨立核心匯出不得帶腳本 broker")
        }
        root.removeValue(forKey: "services")
        if compatibility == .vanillaSingBox,
           var outbounds = root["outbounds"] as? [[String: Any]] {
            var downgradedTags: [String] = []
            for idx in outbounds.indices {
                guard (outbounds[idx]["type"] as? String) == "fallback" else { continue }
                let tag = (outbounds[idx]["tag"] as? String) ?? "fallback-\(idx)"
                outbounds[idx]["type"] = "urltest"
                outbounds[idx].removeValue(forKey: "max_delay")
                outbounds[idx].removeValue(forKey: "fail_times")
                outbounds[idx].removeValue(forKey: "recover_times")
                downgradedTags.append(tag)
            }
            if !downgradedTags.isEmpty {
                root["outbounds"] = outbounds
                report.issues.append(.init(
                    .difference,
                    source: name,
                    line: 1,
                    key: "export.fallbackDowngrade",
                    reason: "已為外部原版 sing-box 相容性將主備容災策略組（\(downgradedTags.joined(separator: "、"))）降級為 urltest，並移除 max_delay／fail_times／recover_times。"
                ))
            }
        }
        if var experimental = root["experimental"] as? [String: Any] {
            if var controller = experimental["clash_api"] as? [String: Any] {
                controller.removeValue(forKey: "external_controller")
                controller.removeValue(forKey: "secret")
                experimental["clash_api"] = controller
            }
            let removedCache = experimental.removeValue(forKey: "cache_file") != nil
            root["experimental"] = experimental
            if removedCache {
                report.issues.append(.init(.difference, source: name, line: 1, key: "export.cache", reason: "獨立匯出移除 App 私有快取路徑，FakeIP 映射不隨此檔保存。"))
            }
        }
        report.issues.append(.init(.difference, source: name, line: 1, key: "export", reason: "此檔為 sing-box 1.14.0 配置，包含節點認證。App 腳本、排程、訂閱更新與系統接管不隨核心檔案執行。"))
        let encoded = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return .init(bytes: encoded, report: report)
    }

    public static func tideway(_ data: Data, vault: (any SecretVault)? = nil, name sourceName: String = "匯出配置") throws -> ConfigurationExportResult {
        var report = CompatibilityReport()
        func issue(_ key: String, _ reason: String, _ level: CompatibilityIssue.Severity = .blocking) {
            report.issues.append(.init(level, source: sourceName, line: 1, key: key, reason: reason))
        }
        func quoted(_ text: String) throws -> String {
            guard !text.contains(where: { $0.isNewline }), !text.utf8.contains(0) else {
                throw TidewayError.invalid("Tideway 值不可含換行或 NUL")
            }
            return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        func identifier(_ text: String) throws -> String {
            guard !text.isEmpty, text == text.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.contains(where: { "=,\"'()#;\\".contains($0) || $0.isNewline }),
                  !text.contains("//"), !text.utf8.contains(0) else {
                throw TidewayError.unsupported("名稱含未驗證的 Tideway 分隔字元")
            }
            return text
        }

        let jsonData = try JSONCDocument(data).jsonData()
        guard let root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw TidewayError.invalid("設定檔根節點須為 JSON object")
        }

        let log = root["log"] as? [String: Any] ?? [:]
        let logLevel = (log["level"] as? String) ?? "info"
        let logLevels = ["debug": "verbose", "info": "notify", "warn": "warning"]
        guard let tidewayLog = logLevels[logLevel] else {
            issue("logLevel", "此日誌層級沒有 Tideway 子集映射")
            return .init(bytes: nil, report: report)
        }

        let dns = root["dns"] as? [String: Any] ?? [:]
        let strategy = (dns["strategy"] as? String) ?? "prefer_ipv4"
        let ipv6 = strategy != "ipv4_only"
        let inbounds = root["inbounds"] as? [[String: Any]] ?? []
        let mixed = inbounds.first(where: { ($0["type"] as? String) == "mixed" })
        let listenAddress = (mixed?["listen"] as? String) ?? "127.0.0.1"
        let listenPort = (mixed?["listen_port"] as? Int) ?? 9090
        if listenAddress != "127.0.0.1" {
            issue("listener", "Tideway 匯出目前只驗證 IPv4 loopback 入口")
        }

        let dnsServers = dns["servers"] as? [[String: Any]] ?? []
        let dnsFinal = (dns["final"] as? String) ?? "system"
        let dnsRules = dns["rules"] as? [[String: Any]] ?? []
        let nonHostSplitRules = dnsRules.filter { ($0["server"] as? String) != "TIDEWAY-HOSTS" && $0["clash_mode"] == nil && ($0["inbound"] as? String) != "TIDEWAY-DIAL-DNS-IN" }
        if !nonHostSplitRules.isEmpty { issue("dns.rules", "分域 DNS 尚未有無歧義的 Tideway 子集映射") }
        let nonLocalServers = dnsServers.filter {
            let type = $0["type"] as? String ?? ""
            return !["local", "hosts", "fakeip"].contains(type) && !($0["tag"] as? String == "TIDEWAY-DIAL-DNS")
        }
        if nonLocalServers.contains(where: { ($0["type"] as? String) != "udp" || ($0["server_port"] as? Int ?? 53) != 53 || ($0["detour"] as? String ?? "DIRECT") != "DIRECT" }) {
            issue("dns.servers", "此子集只輸出 system 與 DIRECT 的 UDP/53 上游")
        }
        let finalDNSServer = dnsServers.first(where: { ($0["tag"] as? String) == dnsFinal })
        var dnsValue = "system"
        if let finalDNSServer, (finalDNSServer["type"] as? String) != "local" {
            let host = (finalDNSServer["server"] as? String) ?? ""
            if (try? IPNetwork.addressBytes(host)) == nil || (!ipv6 && host.contains(":")) {
                issue("dns.final", "Tideway UDP 上游需要 IP literal；IPv6 關閉時不能輸出 IPv6 上游")
            } else {
                dnsValue = host
            }
        }

        let clash = (root["experimental"] as? [String: Any])?["clash_api"] as? [String: Any]
        let mode = (clash?["default_mode"] as? String) ?? "Rule"

        var lines = [
            "# 汐流 Tideway 配置子集 — 需在 Tideway Mac 驗證後使用",
            "# 不包含 App 腳本、來源歷史、訂閱排程或系統接管狀態",
            "[General]",
            "loglevel = " + tidewayLog,
            "ipv6 = \(ipv6)",
            "http-listen = 127.0.0.1:\(listenPort)",
            "dns-server = " + dnsValue
        ]
        issue("dns", "僅匯出預設上游及 Host；解析順序、FakeIP、快取與 Direct 模式由 Tideway 實作決定，不宣稱與 sing-box 等價", .difference)
        issue("mode", "匯入後請在 Tideway 選擇 \(mode) 模式，並重新確認各手選群組；模式與目前選擇不寫入配置語法", .difference)

        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        lines += ["", "[Proxy]"]
        for outbound in outbounds {
            let type = outbound["type"] as? String ?? ""
            if ["direct", "selector", "urltest", "fallback", "block", "dns"].contains(type) { continue }
            let tag = outbound["tag"] as? String ?? ""
            do {
                let nodeName = try identifier(tag)
                let tls = outbound["tls"] as? [String: Any]
                let tlsEnabled = (tls?["enabled"] as? Bool) ?? false
                let types = [
                    "http": tlsEnabled ? "https" : "http",
                    "socks": "socks5", "shadowsocks": "ss", "vmess": "vmess",
                    "trojan": "trojan", "tuic": "tuic-v5", "hysteria2": "hysteria2"
                ]
                if type == "aether" {
                    throw TidewayError.unsupported("Aether 協定無 Tideway 對應映射，請改用 sing-box 格式匯出")
                }
                guard let tidewayType = types[type] else { throw TidewayError.unsupported("協定無 Tideway 映射") }
                let server = outbound["server"] as? String ?? ""
                guard !server.isEmpty else {
                    throw TidewayError.invalid("伺服器位址不可為空")
                }
                guard let portNumber = outbound["server_port"] as? NSNumber,
                      CFGetTypeID(portNumber) != CFBooleanGetTypeID(),
                      portNumber.doubleValue.isFinite,
                      portNumber.doubleValue.rounded() == portNumber.doubleValue,
                      let port = Int(portNumber.stringValue),
                      (1...65535).contains(port) else {
                    throw TidewayError.invalid("server_port 必須介於 1 到 65535")
                }
                var fields = [tidewayType, try quoted(server), String(port)]

                let rawSecret: String
                if let ref = outbound["credentialRef"] as? String, let vault {
                    rawSecret = String(decoding: try vault.read(ref), as: UTF8.self)
                } else {
                    rawSecret = (outbound[type == "vmess" ? "uuid" : "password"] as? String) ?? ""
                }
                let network: [String]
                if let rawNetwork = outbound["network"] {
                    if let single = rawNetwork as? String {
                        network = single.isEmpty ? (type == "http" ? ["tcp"] : ["tcp", "udp"]) : [single]
                    } else if let list = rawNetwork as? [String] {
                        network = list.isEmpty ? (type == "http" ? ["tcp"] : ["tcp", "udp"]) : list
                    } else {
                        throw TidewayError.invalid("network 需要字串或陣列")
                    }
                } else {
                    network = type == "http" ? ["tcp"] : ["tcp", "udp"]
                }
                let networkSet = Set(network)
                let validNetwork = type == "http"
                    ? networkSet == Set(["tcp"])
                    : (networkSet == Set(["tcp"]) || networkSet == Set(["tcp", "udp"]))
                guard validNetwork else {
                    throw TidewayError.unsupported("僅支援 tcp 或 [tcp, udp]，不支援純 UDP 或未知 network")
                }
                let udp = networkSet.contains("udp")

                if type == "vmess" {
                    if udp { throw TidewayError.unsupported("Tideway 子集尚無 VMess xudp／packetaddr 的等價設定，不能靜默移除封包編碼") }
                    let security = (outbound["security"] as? String) ?? "auto"
                    guard ["aes-128-gcm", "chacha20-poly1305"].contains(security) else {
                        throw TidewayError.unsupported("VMess 匯出需明確 aes-128-gcm 或 chacha20-poly1305")
                    }
                    fields += [
                        "username=" + (try quoted(rawSecret)),
                        "vmess-aead=true",
                        "encrypt-method=" + (security == "chacha20-poly1305" ? "chacha20-ietf-poly1305" : security),
                        "tls=\(tlsEnabled)"
                    ]
                } else {
                    let username = (outbound[type == "tuic" ? "uuid" : "username"] as? String) ?? ""
                    if type == "tuic" { fields.append("uuid=" + (try quoted(username))) }
                    else if !username.isEmpty { fields.append("username=" + (try quoted(username))) }
                    if !rawSecret.isEmpty { fields.append("password=" + (try quoted(rawSecret))) }
                }

                if type == "shadowsocks" {
                    let methods: Set<String> = [
                        "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "aes-128-gcm", "aes-192-gcm", "aes-256-gcm",
                        "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305", "rc4", "rc4-md5",
                        "aes-128-cfb", "aes-192-cfb", "aes-256-cfb", "aes-128-ctr", "aes-192-ctr", "aes-256-ctr",
                        "salsa20", "chacha20", "chacha20-ietf", "none"
                    ]
                    let method = outbound["method"] as? String ?? ""
                    guard methods.contains(method) else { throw TidewayError.unsupported("Shadowsocks 加密方法未列於 Tideway 支援集合") }
                    fields.append("encrypt-method=" + (try quoted(method)))
                }

                if type == "http" { fields.append("always-use-connect=true") }
                else if ["socks", "shadowsocks"].contains(type) { fields.append("udp-relay=\(udp)") }
                else if !udp { throw TidewayError.unsupported("此協定的停用 UDP 無已驗證 Tideway 映射") }

                if tlsEnabled || ["trojan", "tuic", "hysteria2"].contains(type) {
                    let disableSNI = (tls?["disable_sni"] as? Bool) ?? false
                    let serverName = (tls?["server_name"] as? String) ?? ""
                    let insecure = (tls?["insecure"] as? Bool) ?? false
                    if disableSNI, !serverName.isEmpty {
                        throw TidewayError.unsupported("停用 SNI 同時自訂驗證名稱的 Tideway 映射尚未實作")
                    }
                    fields.append("skip-cert-verify=\(insecure)")
                    if disableSNI { fields.append("sni=off") }
                    else if !serverName.isEmpty { fields.append("sni=" + (try quoted(serverName))) }
                    if let rawALPN = tls?["alpn"] {
                        let alpn: [String]
                        if let single = rawALPN as? String {
                            alpn = single.isEmpty ? [] : [single]
                        } else if let list = rawALPN as? [String] {
                            alpn = list.filter { !$0.isEmpty }
                        } else {
                            throw TidewayError.invalid("tls.alpn 需要字串或陣列")
                        }
                        if !alpn.isEmpty {
                            fields.append("alpn=" + (try quoted(alpn.joined(separator: ","))))
                        } else if type == "tuic" {
                            throw TidewayError.unsupported("TUIC 匯出需明確 ALPN，避免 Tideway 預設 h3 改變握手")
                        }
                    } else if type == "tuic" {
                        throw TidewayError.unsupported("TUIC 匯出需明確 ALPN，避免 Tideway 預設 h3 改變握手")
                    }
                }
                lines.append(nodeName + " = " + fields.joined(separator: ", "))
            } catch {
                issue("node." + tag, String(describing: error))
            }
        }

        if let rawEndpoints = root["endpoints"] {
            if let endpoints = rawEndpoints as? [[String: Any]] {
                for endpoint in endpoints {
                    let epTag = (endpoint["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
                    let epType = (endpoint["type"] as? String) ?? "endpoint"
                    issue("endpoint." + epTag, "\(epType) 端點沒有 Tideway 匯出映射，請改用 sing-box 格式匯出")
                }
            } else {
                issue("endpoints", "endpoints 欄位格式無效")
            }
        }

        lines += ["", "[Proxy Group]"]
        for group in outbounds where ["selector", "urltest", "fallback"].contains(group["type"] as? String ?? "") {
            let tag = group["tag"] as? String ?? ""
            let groupType = group["type"] as? String ?? ""
            do {
                let members = group["outbounds"] as? [String] ?? []
                if groupType == "selector" {
                    lines.append((try identifier(tag)) + " = select, " + (try members.map(identifier).joined(separator: ", ")))
                } else if groupType == "fallback" {
                    var parts = ["fallback"] + (try members.map(identifier))
                    if let url = (group["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
                        parts.append("url=" + (try quoted(url)))
                    }
                    if let interval = (group["interval"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !interval.isEmpty {
                        if interval.hasSuffix("s"), let secs = Int(interval.dropLast()), secs > 0 {
                            parts.append("interval=\(secs)")
                        } else {
                            parts.append("interval=" + (try quoted(interval)))
                        }
                    }
                    if let maxDelay = (group["max_delay"] as? NSNumber)?.intValue,
                       CFGetTypeID(group["max_delay"] as AnyObject) != CFBooleanGetTypeID(),
                       maxDelay > 0 {
                        parts.append("max-delay=\(maxDelay)")
                    }
                    if let failTimes = (group["fail_times"] as? NSNumber)?.intValue,
                       CFGetTypeID(group["fail_times"] as AnyObject) != CFBooleanGetTypeID(),
                       (1...10).contains(failTimes) {
                        parts.append("fail-times=\(failTimes)")
                    }
                    if let recoverTimes = (group["recover_times"] as? NSNumber)?.intValue,
                       CFGetTypeID(group["recover_times"] as AnyObject) != CFBooleanGetTypeID(),
                       (1...10).contains(recoverTimes) {
                        parts.append("recover-times=\(recoverTimes)")
                    }
                    if let interrupt = group["interrupt_exist_connections"] as? Bool {
                        parts.append("interrupt-exist-connections=\(interrupt)")
                    }
                    if let idleTimeout = (group["idle_timeout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !idleTimeout.isEmpty {
                        parts.append("idle-timeout=" + (try quoted(idleTimeout)))
                    }
                    lines.append((try identifier(tag)) + " = " + parts.joined(separator: ", "))
                } else {
                    throw TidewayError.unsupported("url-test 探測語意不同，尚不匯出為已驗證 Tideway 群組")
                }
            } catch {
                issue("group." + tag, String(describing: error))
            }
        }

        lines += ["", "[Host]"]
        for server in dnsServers where (server["type"] as? String) == "hosts" {
            let predefined = server["predefined"] as? [String: [String]] ?? [:]
            for domain in predefined.keys.sorted() {
                lines.append(domain + " = " + (predefined[domain] ?? []).joined(separator: ", "))
            }
        }

        func singleString(_ raw: Any?) -> String? {
            if let value = raw as? String { return value }
            if let array = raw as? [String], array.count == 1 { return array[0] }
            return nil
        }
        func singleDomain(_ raw: Any?) -> String? {
            if let value = raw as? String { return value }
            if let array = raw as? [String] {
                if array.count == 1 { return array[0] }
                if array.count == 2, array[1] == array[0] + "." { return array[0] }
            }
            return nil
        }
        func singleInt(_ raw: Any?) -> Int? {
            if let value = raw as? Int { return value }
            if let array = raw as? [Int], array.count == 1 { return array[0] }
            return nil
        }

        let route = root["route"] as? [String: Any] ?? [:]
        lines += ["", "[Rule]"]
        for (index, rule) in (route["rules"] as? [[String: Any]] ?? []).enumerated() {
            if rule["clash_mode"] != nil || (rule["inbound"] as? String) == "TIDEWAY-DIAL-DNS-IN" { continue }
            do {
                let action: String
                if let rawAction = rule["action"] {
                    guard let actionString = rawAction as? String else {
                        throw TidewayError.invalid("規則 action 須為字串")
                    }
                    action = actionString
                } else {
                    action = "route"
                }
                if action == "resolve" { continue }
                let policy = action == "reject" ? "REJECT" : ((rule["outbound"] as? String) ?? "DIRECT")
                guard ["route", "reject"].contains(action) else {
                    throw TidewayError.unsupported("此規則動作不在 Tideway 匯出子集")
                }
                if let invertValue = rule["invert"] {
                    guard let invertBool = invertValue as? Bool else {
                        throw TidewayError.invalid("invert 欄位須為布林值")
                    }
                    if invertBool {
                        throw TidewayError.unsupported("反轉條件規則尚未映射到 Tideway 單行語法")
                    }
                }
                let activeMatchKeys = Set(rule.keys).subtracting(["action", "outbound", "invert"])
                guard activeMatchKeys.count == 1 else {
                    throw TidewayError.unsupported("複合條件規則尚未映射到 Tideway 單行語法")
                }
                let target = try identifier(policy)
                if let domain = singleDomain(rule["domain"]) {
                    lines.append("DOMAIN," + (try quoted(domain)) + "," + target)
                } else if let suffix = singleDomain(rule["domain_suffix"]) {
                    lines.append("DOMAIN-SUFFIX," + (try quoted(suffix)) + "," + target)
                } else if let keyword = singleString(rule["domain_keyword"]) {
                    lines.append("DOMAIN-KEYWORD," + (try quoted(keyword)) + "," + target)
                } else if let cidr = singleString(rule["ip_cidr"]) {
                    let ruleType = cidr.contains(":") ? "IP-CIDR6" : "IP-CIDR"
                    lines.append(ruleType + "," + (try quoted(cidr)) + "," + target)
                } else if let src = singleString(rule["source_ip_cidr"]) {
                    lines.append("SRC-IP," + (try quoted(src)) + "," + target)
                } else if let port = singleInt(rule["port"]) {
                    lines.append("DEST-PORT," + (try quoted(String(port))) + "," + target)
                } else if let srcPort = singleInt(rule["source_port"]) {
                    lines.append("SRC-PORT," + (try quoted(String(srcPort))) + "," + target)
                } else if let net = singleString(rule["network"]) {
                    lines.append("PROTOCOL," + (try quoted(net.uppercased())) + "," + target)
                } else if let pname = singleString(rule["process_name"]) {
                    if pname.contains("*") || pname.contains("?") || pname.contains("/") {
                        throw TidewayError.unsupported("程序萬用字元／prefix 可能改變匹配")
                    }
                    lines.append("PROCESS-NAME," + (try quoted(pname)) + "," + target)
                } else if let ppath = singleString(rule["process_path"]) {
                    lines.append("PROCESS-PATH," + (try quoted(ppath)) + "," + target)
                } else if let pregex = singleString(rule["process_path_regex"]) {
                    guard let tidewayPattern = CoreNetworkHelpers.decodeCanonicalProcessPathRegex(pregex) else {
                        throw TidewayError.unsupported("此規則不在 Tideway 匯出子集")
                    }
                    lines.append("PROCESS-NAME," + (try quoted(tidewayPattern)) + "," + target)
                } else {
                    throw TidewayError.unsupported("此規則不在 Tideway 匯出子集")
                }
            } catch {
                issue("rule.\(index)", String(describing: error))
            }
        }
        if let finalTarget = route["final"] as? String {
            do {
                lines.append("FINAL," + (try identifier(finalTarget)))
            } catch {
                issue("rule.final", String(describing: error))
            }
        }

        guard report.canApply else { return .init(bytes: nil, report: report) }
        let notes = report.issues.map { "# 差異：" + $0.reason.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") }
        let output = (notes + lines).joined(separator: "\n") + "\n"
        _ = try TidewayDocument(output, source: "export verification")
        return .init(bytes: Data(output.utf8), report: report)
    }
}
