import Foundation
import CryptoKit

public struct TidewayImportResult: Sendable {
    public var bytes: Data
    public var report: CompatibilityReport

    public init(bytes: Data, report: CompatibilityReport) {
        self.bytes = bytes
        self.report = report
    }

    public func jsonObject() throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw TidewayError.invalid("sing-box JSON 根節點須為 object")
        }
        return object
    }
}

/// Converts Tideway INI documents directly into validated sing-box JSON and compatibility notes.
public enum TidewayImport {
    public static func stableID(_ namespace: String, _ value: String) -> UUID {
        var b = Array(SHA256.hash(data: Data((namespace + "\n" + value).utf8)).prefix(16))
        b[6] = (b[6] & 15) | 80
        b[8] = (b[8] & 63) | 128
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    private static func parsePositiveGoDurationNanoseconds(_ raw: String) -> (normalized: String, nanoseconds: UInt64)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-"), !trimmed.hasPrefix("+") else {
            return nil
        }
        if let bareSeconds = UInt64(trimmed) {
            guard bareSeconds > 0 else { return nil }
            let (ns, overflow) = bareSeconds.multipliedReportingOverflow(by: 1_000_000_000)
            guard !overflow else { return nil }
            return ("\(bareSeconds)s", ns)
        }
        var totalNs: UInt64 = 0
        var index = trimmed.startIndex
        var consumedAny = false
        while index < trimmed.endIndex {
            let numStart = index
            while index < trimmed.endIndex, trimmed[index].isNumber {
                index = trimmed.index(after: index)
            }
            guard numStart < index, let value = UInt64(trimmed[numStart..<index]) else {
                return nil
            }
            let unitStart = index
            while index < trimmed.endIndex, !trimmed[index].isNumber {
                index = trimmed.index(after: index)
            }
            guard unitStart < index else {
                return nil
            }
            let unit = String(trimmed[unitStart..<index])
            let multiplier: UInt64
            switch unit {
            case "h":
                multiplier = 3_600_000_000_000
            case "m":
                multiplier = 60_000_000_000
            case "s":
                multiplier = 1_000_000_000
            case "ms":
                multiplier = 1_000_000
            default:
                return nil
            }
            let (partNs, mulOverflow) = value.multipliedReportingOverflow(by: multiplier)
            guard !mulOverflow else { return nil }
            let (sumNs, addOverflow) = totalNs.addingReportingOverflow(partNs)
            guard !addOverflow else { return nil }
            totalNs = sumNs
            consumedAny = true
        }
        guard consumedAny, totalNs > 0 else {
            return nil
        }
        return (trimmed, totalNs)
    }

    public static func convert(
        _ source: TidewayDocument,
        vault: (any SecretVault)? = nil,
        scriptSource: (String) throws -> (reference: String, hash: String)? = { _ in nil },
        scriptsEnabled: Bool = false
    ) throws -> TidewayImportResult {
        var report = CompatibilityReport()
        var ipv6 = false
        var logLevel = "info"
        var listenPort = 9090
        var dnsServers: [[String: Any]] = [["type": "local", "tag": "system"]]
        var dnsFinal = "system"
        var hostsPredefined = [String: [String]]()
        var proxyOutbounds = [[String: Any]]()
        var groupOutbounds = [[String: Any]]()
        var routeRules = [[String: Any]]()
        var finalPolicy = "DIRECT"
        var seen = Set<String>()

        func issue(_ entry: TidewayEntry, _ reason: String, _ level: CompatibilityIssue.Severity = .blocking) {
            report.issues.append(.init(level, source: entry.source, line: entry.line, key: entry.section, reason: reason))
        }

        func options(_ fields: [String], allowed: Set<String>) throws -> [String: String] {
            if fields.isEmpty { return [:] }
            let values = try TidewayLexer.options(fields.joined(separator: ","))
            if let key = values.keys.sorted().first(where: { !allowed.contains($0) }) {
                throw TidewayError.unsupported("不支援的參數：\(key)")
            }
            return values
        }

        func boolean(_ text: String) throws -> Bool {
            guard ["true", "false"].contains(text) else { throw TidewayError.invalid("Boolean 必須為 true / false") }
            return text == "true"
        }

        var dnsStrategy: String { ipv6 ? "prefer_ipv4" : "ipv4_only" }

        for entry in source.entries {
            do {
                let identity = entry.section == "Rule" ? nil : entry.section + ":" + (try TidewayLexer.assignment(entry.text).0)
                if let identity, !seen.insert(identity).inserted {
                    throw TidewayError.conflict("重複設定鍵 \(identity)")
                }
                switch entry.section {
                case "General":
                    let (key, value) = try TidewayLexer.assignment(entry.text)
                    switch key {
                    case "ipv6":
                        ipv6 = try boolean(value)
                    case "skip-proxy":
                        _ = try TidewayLexer.fields(value).map(TidewayLexer.unquote)
                    case "loglevel":
                        logLevel = value == "verbose" ? "debug" : value == "notify" ? "info" : value == "warning" ? "warn" : value
                    case "http-listen":
                        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
                        guard fields.count == 2, let port = Int(fields[1]), fields[0] == "127.0.0.1" else {
                            throw TidewayError.unsupported("http-listen 僅接受 127.0.0.1:port")
                        }
                        guard (1...65535).contains(port) else {
                            throw TidewayError.invalid("http-listen 連接埠必須介於 1 到 65535")
                        }
                        listenPort = port
                    case "dns-server":
                        let servers = try TidewayLexer.fields(value)
                        var converted: [[String: Any]] = [["type": "local", "tag": "system"]]
                        var final = "system"
                        for (i, server) in servers.enumerated() {
                            if server == "system" { if i == 0 { final = "system" }; continue }
                            _ = try IPNetwork.addressBytes(server)
                            let tag = "import-dns-\(i)"
                            converted.append(["type": "udp", "tag": tag, "server": server, "server_port": 53, "detour": "DIRECT"])
                            if i == 0 { final = tag }
                        }
                        dnsServers = converted
                        dnsFinal = final
                        if servers.count > 1 {
                            issue(entry, "DNS 清單保留；預設使用第一個伺服器，未宣稱 Tideway 並行解析等價", .difference)
                        }
                    default:
                        throw TidewayError.unsupported("General 尚未支援 \(key)")
                    }
                case "Proxy":
                    let (name, value) = try TidewayLexer.assignment(entry.text)
                    let fields = try TidewayLexer.fields(value)
                    guard fields.count >= 3, let port = Int(fields[2]) else {
                        throw TidewayError.invalid("節點需 type, server, port")
                    }
                    guard (1...65535).contains(port) else {
                        throw TidewayError.invalid("節點連接埠必須介於 1 到 65535")
                    }
                    let types = ["http": "http", "https": "http", "socks5": "socks", "ss": "shadowsocks", "vmess": "vmess", "trojan": "trojan", "tuic-v5": "tuic", "hysteria2": "hysteria2"]
                    if fields[0].lowercased() == "aether" {
                        throw TidewayError.unsupported("Aether 為 sing-box 原生協定，非 Tideway [Proxy] 標準格式；請改用 sing-box JSON 匯入或於介面新增")
                    }
                    guard let type = types[fields[0]] else {
                        throw TidewayError.unsupported("節點協定 \(fields[0])")
                    }
                    let allowedByType: [String: Set<String>] = [
                        "http": ["username", "password", "always-use-connect"],
                        "socks": ["username", "password", "udp-relay"],
                        "shadowsocks": ["password", "encrypt-method", "udp-relay"],
                        "vmess": ["username", "encrypt-method", "tls", "vmess-aead"],
                        "trojan": ["password"],
                        "tuic": ["uuid", "password"],
                        "hysteria2": ["password"]
                    ]
                    var allowed = allowedByType[type] ?? []
                    if fields[0] == "https" || ["vmess", "trojan", "tuic", "hysteria2"].contains(type) {
                        allowed.formUnion(["sni", "skip-cert-verify", "alpn"])
                    }
                    var rest = Array(fields.dropFirst(3))
                    var positional = [String: String]()
                    if ["http", "socks"].contains(type), let first = rest.first, (try? TidewayLexer.assignment(first)) == nil {
                        guard rest.count >= 2, (try? TidewayLexer.assignment(rest[1])) == nil else {
                            throw TidewayError.invalid("位置認證需完整 username 與 password")
                        }
                        positional = [
                            "username": try TidewayLexer.unquote(rest.removeFirst()),
                            "password": try TidewayLexer.unquote(rest.removeFirst())
                        ]
                    }
                    var opts = try options(rest, allowed: allowed)
                    for (key, value) in positional {
                        guard opts[key] == nil else { throw TidewayError.conflict("重複認證欄位") }
                        opts[key] = value
                    }
                    if type == "http", try !boolean(opts["always-use-connect"] ?? "false") {
                        issue(entry, "sing-box 對 HTTP 目的地亦使用 CONNECT；Tideway 預設可使用 forward，需伺服器接受 CONNECT 到目的埠", .difference)
                    }
                    var outbound: [String: Any] = [
                        "type": type,
                        "tag": name,
                        "server": try TidewayLexer.unquote(fields[1]),
                        "server_port": port,
                        "domain_resolver": "system"
                    ]
                    let username = type == "tuic" ? (opts["uuid"] ?? "") : type == "vmess" ? "" : (opts["username"] ?? "")
                    var tlsEnabled = ["https", "trojan", "tuic-v5", "hysteria2"].contains(fields[0])
                    if let tls = opts["tls"] { tlsEnabled = try boolean(tls) }
                    let disableSNI = opts["sni"] == "off"
                    let serverName = disableSNI ? "" : (opts["sni"] ?? "")
                    let alpn = opts["alpn"]?.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                        ?? (["tuic", "hysteria2"].contains(type) ? ["h3"] : nil)
                    let allowInsecure = try opts["skip-cert-verify"].map(boolean) ?? false
                    if tlsEnabled {
                        var tlsObject: [String: Any] = ["enabled": true, "insecure": allowInsecure, "disable_sni": disableSNI]
                        if !serverName.isEmpty { tlsObject["server_name"] = serverName }
                        if let alpn { tlsObject["alpn"] = alpn }
                        outbound["tls"] = tlsObject
                    }
                    var udpEnabled = !["http", "socks", "shadowsocks"].contains(type)
                    if let udpRelay = opts["udp-relay"] { udpEnabled = try boolean(udpRelay) }
                    if type != "http" { outbound["network"] = udpEnabled ? ["tcp", "udp"] : ["tcp"] }
                    switch type {
                    case "http", "socks":
                        if type == "socks" { outbound["version"] = "5" }
                        if !username.isEmpty { outbound["username"] = username }
                        if let password = opts["password"] { outbound["password"] = password }
                    case "shadowsocks":
                        guard let method = opts["encrypt-method"], !method.isEmpty else {
                            throw TidewayError.invalid("Shadowsocks 必須指定 encrypt-method")
                        }
                        guard CoreNetworkHelpers.supportedShadowsocksCiphers.contains(method) else {
                            throw TidewayError.unsupported("Shadowsocks 不支援加密方法 \(method)")
                        }
                        let password = opts["password"] ?? ""
                        if method.hasPrefix("2022-blake3-") {
                            try CoreNetworkHelpers.validateShadowsocks2022Password(password, method: method)
                        } else if method != "none" && password.isEmpty {
                            throw TidewayError.invalid("Shadowsocks 密碼不可為空")
                        }
                        outbound["method"] = method
                        if let password = opts["password"] { outbound["password"] = password }
                    case "vmess":
                        guard opts["vmess-aead"] == "true" else {
                            throw TidewayError.unsupported("VMess 目前僅轉換明確 vmess-aead=true；不能推定 legacy alter-id")
                        }
                        let method = opts["encrypt-method"] ?? "aes-128-gcm"
                        guard ["aes-128-gcm", "chacha20-ietf-poly1305"].contains(method) else {
                            throw TidewayError.unsupported("VMess 加密方式")
                        }
                        outbound["security"] = method == "chacha20-ietf-poly1305" ? "chacha20-poly1305" : method
                        outbound["alter_id"] = 0
                        if let uuid = opts["username"] { outbound["uuid"] = uuid }
                        issue(entry, "Tideway VMess 自動支援 UDP，但來源未指定本核心的封包編碼；原生草稿保留 UDP，套用前須明確選伺服器支援的 xudp／packetaddr，不自動改寫", .difference)
                    case "trojan", "hysteria2":
                        if let password = opts["password"] { outbound["password"] = password }
                    case "tuic":
                        try CoreNetworkHelpers.validateTUICUUID(username)
                        outbound["congestion_control"] = "bbr"
                        outbound["uuid"] = username.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let password = opts["password"] { outbound["password"] = password }
                    default:
                        break
                    }
                    if let vault, let secret = type == "vmess" ? opts["username"] : opts["password"] {
                        _ = try vault.insert(Data(secret.utf8))
                    }
                    proxyOutbounds.append(outbound)
                case "Proxy Group":
                    let (name, value) = try TidewayLexer.assignment(entry.text)
                    let fields = try TidewayLexer.fields(value)
                    guard let type = fields.first, ["select", "url-test", "fallback"].contains(type) else {
                        throw TidewayError.unsupported("策略組僅已接通 select / url-test / fallback")
                    }
                    var members = [String]()
                    var optionFields = [String]()
                    for item in fields.dropFirst() {
                        if (try? TidewayLexer.assignment(item)) != nil { optionFields.append(item) }
                        else { members.append(try TidewayLexer.unquote(item)) }
                    }
                    guard !members.isEmpty else {
                        throw TidewayError.invalid("策略組成員不可為空")
                    }
                    let allowedGroupOptions: Set<String> = type == "fallback"
                        ? [
                            "url", "interval", "timeout", "max-delay", "max_delay",
                            "fail-times", "fail_times", "recover-times", "recover_times",
                            "interrupt-exist-connections", "interrupt_exist_connections",
                            "idle-timeout", "idle_timeout"
                        ]
                        : ["url", "interval", "tolerance"]
                    let opts = optionFields.isEmpty ? [:] : try options(optionFields, allowed: allowedGroupOptions)
                    let mappedType: String
                    switch type {
                    case "select": mappedType = "selector"
                    case "url-test": mappedType = "urltest"
                    default: mappedType = "fallback"
                    }
                    var group: [String: Any] = ["type": mappedType, "tag": name, "outbounds": members]
                    if type == "url-test" {
                        let defaultIdleNs: UInt64 = 1_800 * 1_000_000_000
                        var normalizedInterval = "600s"
                        var toleranceMS = 100
                        if let interval = opts["interval"] {
                            guard let parsed = parsePositiveGoDurationNanoseconds(interval),
                                  parsed.nanoseconds <= defaultIdleNs else {
                                throw TidewayError.invalid("interval 必須介於 1 到 1800 秒（不超過預設 30m idle_timeout）")
                            }
                            normalizedInterval = parsed.normalized
                        }
                        if let tolerance = opts["tolerance"] {
                            guard let number = Int(tolerance), (0...65535).contains(number) else {
                                throw TidewayError.invalid("tolerance 必須介於 0 到 65535")
                            }
                            toleranceMS = number
                        }
                        group["url"] = "http://bing.com/"
                        group["interval"] = normalizedInterval
                        group["tolerance"] = toleranceMS
                        issue(entry, "使用 sing-box 原生探測，與 Tideway lazy／雙次 HEAD 探測不同", .difference)
                        if opts["url"] != nil {
                            issue(entry, "Tideway 現行版本不使用群組 url 參數；已保留來源且不將其當作有效測試 URL", .difference)
                        }
                    } else if type == "fallback" {
                        let rawURL = opts["url"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        group["url"] = rawURL.isEmpty ? "https://www.gstatic.com/generate_204" : rawURL

                        var effectiveIdleNs: UInt64 = 1_800 * 1_000_000_000
                        if let rawIdle = (opts["idle-timeout"] ?? opts["idle_timeout"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !rawIdle.isEmpty {
                            guard let parsedIdle = parsePositiveGoDurationNanoseconds(rawIdle) else {
                                throw TidewayError.invalid("idle-timeout 必須為大於 0 的有效時間格式（例如 30m、1h 或 1800s）")
                            }
                            effectiveIdleNs = parsedIdle.nanoseconds
                            group["idle_timeout"] = parsedIdle.normalized
                        }

                        let intervalNs: UInt64
                        if let rawInterval = opts["interval"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawInterval.isEmpty {
                            guard let parsedInterval = parsePositiveGoDurationNanoseconds(rawInterval) else {
                                throw TidewayError.invalid("interval 必須為大於 0 的有效時間格式（例如 180s、5m 或 1h）")
                            }
                            intervalNs = parsedInterval.nanoseconds
                            group["interval"] = parsedInterval.normalized
                        } else {
                            intervalNs = 180 * 1_000_000_000
                            group["interval"] = "180s"
                        }
                        guard intervalNs <= effectiveIdleNs else {
                            throw TidewayError.invalid("interval 不可大於 idle-timeout（預設 30m）")
                        }

                        if let rawMaxDelay = (opts["max-delay"] ?? opts["max_delay"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !rawMaxDelay.isEmpty {
                            guard let ms = Int(rawMaxDelay), (0...65535).contains(ms) else {
                                throw TidewayError.invalid("max-delay 必須介於 0 到 65535 毫秒")
                            }
                            if ms > 0 {
                                group["max_delay"] = ms
                            }
                        } else if let rawTimeout = opts["timeout"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !rawTimeout.isEmpty {
                            let maxDelayMS: Int
                            if rawTimeout.hasSuffix("ms"), let ms = Int(rawTimeout.dropLast(2)), (0...65535).contains(ms) {
                                maxDelayMS = ms
                            } else if rawTimeout.hasSuffix("s"), let sec = Int(rawTimeout.dropLast()), (0...65).contains(sec) {
                                maxDelayMS = min(65535, sec * 1000)
                            } else if let number = Int(rawTimeout), (0...65535).contains(number) {
                                // Traditional .conf timeout is specified in seconds (1...60); larger integers represent milliseconds.
                                maxDelayMS = (1...60).contains(number) ? number * 1000 : number
                            } else {
                                throw TidewayError.invalid("timeout 必須為有效的秒數或毫秒數（對應 max_delay 0...65535 ms）")
                            }
                            if maxDelayMS > 0 {
                                group["max_delay"] = maxDelayMS
                            }
                        }

                        if let rawFail = (opts["fail-times"] ?? opts["fail_times"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !rawFail.isEmpty {
                            guard let failTimes = Int(rawFail), (1...10).contains(failTimes) else {
                                throw TidewayError.invalid("fail-times 必須介於 1 到 10")
                            }
                            group["fail_times"] = failTimes
                        }
                        if let rawRecover = (opts["recover-times"] ?? opts["recover_times"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !rawRecover.isEmpty {
                            guard let recoverTimes = Int(rawRecover), (1...10).contains(recoverTimes) else {
                                throw TidewayError.invalid("recover-times 必須介於 1 到 10")
                            }
                            group["recover_times"] = recoverTimes
                        }
                        if let rawInterrupt = (opts["interrupt-exist-connections"] ?? opts["interrupt_exist_connections"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !rawInterrupt.isEmpty {
                            group["interrupt_exist_connections"] = try boolean(rawInterrupt)
                        }
                    } else if opts["url"] != nil {
                        issue(entry, "Tideway 現行版本不使用群組 url 參數；已保留來源且不將其當作有效測試 URL", .difference)
                    }
                    groupOutbounds.append(group)
                case "Rule":
                    let fields = try TidewayLexer.fields(entry.text)
                    guard let type = fields.first else { throw TidewayError.invalid("empty rule") }
                    let count = type == "FINAL" ? 2 : 3
                    guard fields.count >= count else { throw TidewayError.invalid("規則欄位不足") }
                    let rawValue = type == "FINAL" ? "" : try TidewayLexer.unquote(fields[1])
                    let policy = try TidewayLexer.unquote(fields[count - 1])
                    var noResolve = false
                    for flag in fields.dropFirst(count) {
                        guard flag == "no-resolve" else { throw TidewayError.unsupported("規則旗標 \(flag)") }
                        noResolve = true
                    }
                    var match = try CoreNetworkHelpers.ruleMatch(type: type, value: rawValue)
                    if type == "FINAL" {
                        finalPolicy = policy
                        continue
                    }
                    if !noResolve, let resolveRule = try CoreNetworkHelpers.resolutionRule(for: match, strategy: dnsStrategy) {
                        routeRules.append(resolveRule)
                    }
                    if policy == "REJECT" {
                        match["action"] = "reject"
                    } else {
                        match["action"] = "route"
                        match["outbound"] = policy
                    }
                    routeRules.append(match)
                case "Host":
                    let (domain, value) = try TidewayLexer.assignment(entry.text)
                    guard CoreNetworkHelpers.validDomain(domain) else { throw TidewayError.unsupported("Host 需完整網域名稱") }
                    let addresses = try TidewayLexer.fields(value)
                    for address in addresses { _ = try IPNetwork.addressBytes(address) }
                    let key = domain.lowercased()
                    guard hostsPredefined[key] == nil else { throw TidewayError.conflict("Host 與原生設定重複") }
                    hostsPredefined[key] = addresses
                case "Script":
                    let (name, value) = try TidewayLexer.assignment(entry.text)
                    let opts = try TidewayLexer.options(value)
                    let allowed: Set<String> = ["type", "script-path", "engine", "timeout", "argument", "cronexp", "event-name", "wake-system"]
                    if let unknown = opts.keys.first(where: { !allowed.contains($0) }) {
                        throw TidewayError.unsupported("腳本參數 \(unknown)")
                    }
                    guard let path = opts["script-path"], try scriptSource(path) != nil else {
                        throw TidewayError.unavailable("脚本 \(name) 尚未加入來源快照，請匯入對應 JavaScript")
                    }
                    guard ["generic", "event", "cron"].contains(opts["type"] ?? "generic"),
                          ["jsc", "auto"].contains(opts["engine"] ?? "jsc"),
                          opts["wake-system"] != "true" else {
                        throw TidewayError.unsupported("腳本類型、引擎或喚醒選項未支援")
                    }
                    if let timeout = opts["timeout"] {
                        guard let seconds = Double(timeout), seconds.isFinite, seconds > 0, seconds <= 300 else {
                            throw TidewayError.invalid("timeout")
                        }
                    }
                    if let vault, !scriptsEnabled, let argument = opts["argument"], !argument.isEmpty {
                        _ = try vault.insert(Data(argument.utf8))
                    }
                default:
                    throw TidewayError.unsupported("尚未支援 [\(entry.section)]；原文已保留")
                }
            } catch {
                issue(entry, String(describing: error))
            }
        }

        for key in source.metadata.keys where !["name", "desc", "author"].contains(key) {
            report.issues.append(.init(.blocking, source: source.source, line: 1, key: key, reason: "設定檔 directive 尚未支援"))
        }

        var dnsRules = [[String: Any]]()
        if !hostsPredefined.isEmpty {
            dnsServers.append(["type": "hosts", "tag": "TIDEWAY-HOSTS", "predefined": hostsPredefined])
            dnsRules.append(["domain": hostsPredefined.keys.sorted(), "action": "route", "server": "TIDEWAY-HOSTS"])
        }

        let outbounds: [[String: Any]] = [["type": "direct", "tag": "DIRECT", "domain_resolver": "system"]] + proxyOutbounds + groupOutbounds
        var routeObject: [String: Any] = [
            "rules": routeRules,
            "find_process": true,
            "default_domain_resolver": "system",
            "auto_detect_interface": true
        ]
        if finalPolicy != "REJECT" {
            routeObject["final"] = finalPolicy
        }

        let root: [String: Any] = [
            "log": ["level": logLevel, "timestamp": true],
            "experimental": ["clash_api": ["default_mode": "Rule"]],
            "inbounds": [["type": "mixed", "tag": "TIDEWAY-MIXED", "listen": "127.0.0.1", "listen_port": listenPort, "set_system_proxy": false]],
            "outbounds": outbounds,
            "dns": [
                "servers": dnsServers,
                "rules": dnsRules,
                "final": dnsFinal,
                "strategy": dnsStrategy
            ],
            "route": routeObject
        ]
        let bytes = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return TidewayImportResult(bytes: bytes, report: report)
    }
}

public enum EffectiveProfile {
    /// Expands RULE-SET entries inside a sing-box route array while preserving explicit DNS resolution semantics.
    public static func expandRuleSet(
        bytes: Data,
        sourceHash: String? = nil,
        policy: String,
        strategy: String = "prefer_ipv4"
    ) throws -> [[String: Any]] {
        if let hash = sourceHash, hash != sha256(bytes) {
            throw TidewayError.conflict("規則集固定來源 hash 不符")
        }
        let expression = try RuleSetSource.expression(bytes)
        var match = try CoreNetworkHelpers.ruleMatch(type: "OR", value: expression)
        var rules = [[String: Any]]()
        if CoreNetworkHelpers.containsDestinationIP(match),
           let resolveRule = try CoreNetworkHelpers.resolutionRule(for: match, strategy: strategy) {
            rules.append(resolveRule)
        }
        if policy == "REJECT" {
            match["action"] = "reject"
        } else {
            match["action"] = "route"
            match["outbound"] = policy
        }
        rules.append(match)
        return rules
    }
}

public enum RuleSetSource {
    public static func expression(_ bytes: Data) throws -> String {
        guard bytes.count <= 8 * 1024 * 1024, let text = String(data: bytes, encoding: .utf8) else {
            throw TidewayError.invalid("規則集需 UTF-8 且最多 8 MiB")
        }
        var members = [String]()
        for (index, line) in text.components(separatedBy: .newlines).enumerated() {
            let content = try TidewayLexer.withoutComment(line)
            if content.isEmpty { continue }
            let fields = try TidewayLexer.fields(content)
            guard fields.count == 2, !["FINAL", "RULE-SET"].contains(fields[0]), members.count < 20000 else {
                throw TidewayError.unsupported("規則集第 \(index + 1) 行需 TYPE,value，不含策略與旗標")
            }
            _ = try CoreNetworkHelpers.ruleMatch(type: fields[0], value: TidewayLexer.unquote(fields[1]))
            members.append("(" + content + ")")
        }
        guard !members.isEmpty else { throw TidewayError.invalid("空規則集") }
        return "(" + members.joined(separator: ",") + ")"
    }
}
