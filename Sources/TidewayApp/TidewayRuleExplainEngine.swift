import Darwin
import Foundation
import TidewayCore
import TidewayNativeDocument
import TidewayNativeTransport
import TidewayNativeUI

struct TidewayRuleTestQuery: Equatable, Sendable {
    var target: String
    var resolvedIP: String?
    var port: UInt16?
    var network: String
    var l7Protocol: String?
    var processName: String?
    var processPath: String?
    var clashMode: String
    var dnsQueryType: String

    init(
        target: String = "",
        resolvedIP: String? = nil,
        port: UInt16? = 443,
        network: String = "tcp",
        l7Protocol: String? = nil,
        processName: String? = nil,
        processPath: String? = nil,
        clashMode: String = "Rule",
        dnsQueryType: String = "A"
    ) {
        self.target = target
        self.resolvedIP = resolvedIP
        self.port = port
        self.network = network
        self.l7Protocol = l7Protocol
        self.processName = processName
        self.processPath = processPath
        self.clashMode = clashMode
        self.dnsQueryType = dnsQueryType
    }
}

struct TidewayParsedTestTarget: Equatable, Sendable {
    let host: String
    let port: UInt16?
    let isIPLiteral: Bool
}

struct TidewayDNSProbeRequest: Equatable, Sendable {
    let domain: String
    let queryType: String
    let serverTag: String
    let serverType: String
    let serverAddress: String?
    let dohURL: String?
    let clashAPIController: String?
    let clashAPISecret: String?
}

struct TidewayDNSProbeResponse: Equatable, Sendable {
    let sourceLabel: String
    let answers: [String]
    let statusCode: Int?
    let errorDetail: String?

    init(
        sourceLabel: String,
        answers: [String],
        statusCode: Int? = nil,
        errorDetail: String? = nil
    ) {
        self.sourceLabel = sourceLabel
        self.answers = answers
        self.statusCode = statusCode
        self.errorDetail = errorDetail
    }
}

typealias TidewayDNSProbeTransport = @Sendable (TidewayDNSProbeRequest) async throws -> TidewayDNSProbeResponse?

struct TidewayDNSEvaluationResult: Equatable, Sendable {
    let domain: String
    let queryType: String
    let matchedDNSRuleIndex: Int?
    let matchedDNSRuleSummary: String?
    let selectedServerTag: String
    let selectedServerType: String
    let selectedServerDetail: String
    let resolvedIPs: [String]
    let isFakeIP: Bool
    let sourceLabel: String
    let notes: [String]
}

enum TidewayRuleSetResolutionStatus: Equatable, Sendable {
    case inline(tag: String, count: Int)
    case localJSON(tag: String, path: String, count: Int)
    case convertedJSON(tag: String, path: String, count: Int)
    case inMemoryOverride(tag: String, count: Int)
    case binarySRSUnavailable(tag: String, path: String)
    case remoteNotCachedLocally(tag: String, url: String)
    case missing(tag: String)
    case invalid(tag: String, reason: String)

    var tag: String {
        switch self {
        case .inline(let tag, _),
             .localJSON(let tag, _, _),
             .convertedJSON(let tag, _, _),
             .inMemoryOverride(let tag, _),
             .binarySRSUnavailable(let tag, _),
             .remoteNotCachedLocally(let tag, _),
             .missing(let tag),
             .invalid(let tag, _):
            return tag
        }
    }

    var isUnavailableOffline: Bool {
        switch self {
        case .binarySRSUnavailable, .remoteNotCachedLocally, .missing, .invalid:
            return true
        case .inline, .localJSON, .convertedJSON, .inMemoryOverride:
            return false
        }
    }

    var displayNote: String {
        switch self {
        case .inline(let tag, let count):
            return "規則集「\(tag)」(inline，\(count) 條規則)"
        case .localJSON(let tag, let path, let count):
            return "規則集「\(tag)」(本地 JSON：\(path)，\(count) 條規則)"
        case .convertedJSON(let tag, let path, let count):
            return "規則集「\(tag)」(已轉譯本地 JSON：\(path)，\(count) 條規則)"
        case .inMemoryOverride(let tag, let count):
            return "規則集「\(tag)」(測試注入，\(count) 條規則)"
        case .binarySRSUnavailable(let tag, _):
            return "規則集「\(tag)」為二進位 .srs 格式，離線評估已略過展開"
        case .remoteNotCachedLocally(let tag, _):
            return "遠端規則集「\(tag)」尚未於本地快取 JSON，離線評估已略過展開"
        case .missing(let tag):
            return "找不到規則集定義「\(tag)」"
        case .invalid(let tag, let reason):
            return "規則集「\(tag)」讀取失敗：\(reason)"
        }
    }
}

enum TidewayRuleEvalStepOutcome: String, Equatable, Sendable {
    case matchedTerminal
    case matchedNonTerminal
    case skipped
    case indeterminate
}

struct TidewayRuleEvalStep: Identifiable, Equatable, Sendable {
    let id: String
    let ruleIndex: Int?
    let summary: String
    let actionDescription: String
    let outcome: TidewayRuleEvalStepOutcome
    let detail: String
    let ruleSetStatuses: [TidewayRuleSetResolutionStatus]
}

struct TidewayRuleExplainReport: Equatable, Sendable {
    let query: TidewayRuleTestQuery
    let parsedHost: String
    let effectivePort: UInt16?
    let effectiveIP: String?
    let dnsResult: TidewayDNSEvaluationResult?
    let steps: [TidewayRuleEvalStep]
    let matchedRuleIndex: Int?
    let matchedRuleSummary: String
    let usedFinalFallback: Bool
    let terminalAction: String
    let initialTargetTag: String
    let outboundChain: [String]
    let resolvedLeafOutbound: String
    let leafType: String
    let leafEndpoint: String?
    let warnings: [String]
}

enum TidewayRuleExplainEngine {
    private enum LoadedRuleSet {
        case available(status: TidewayRuleSetResolutionStatus, rules: [[String: Any]])
        case unavailable(status: TidewayRuleSetResolutionStatus)

        var status: TidewayRuleSetResolutionStatus {
            switch self {
            case .available(let status, _), .unavailable(let status):
                return status
            }
        }
    }

    private enum MatchOutcome {
        case matched(detail: String, ruleSetStatuses: [TidewayRuleSetResolutionStatus])
        case notMatched(detail: String, ruleSetStatuses: [TidewayRuleSetResolutionStatus])
        case indeterminate(reason: String, ruleSetStatuses: [TidewayRuleSetResolutionStatus])
    }

    private static let nonMatchRuleKeys: Set<String> = [
        "type", "action", "outbound", "invert", "override_address", "override_port",
        "sniffer", "timeout", "strategy", "disable_cache", "rewrite_ttl", "client_subnet",
        "server", "method", "no_drop", "mode", "rules"
    ]

    static func parseTarget(_ raw: String) -> TidewayParsedTestTarget {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TidewayParsedTestTarget(host: "", port: nil, isIPLiteral: false)
        }

        // [ipv6]:port or [ipv6]
        if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
            let inside = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let after = trimmed[trimmed.index(after: closeIdx)...]
            var parsedPort: UInt16? = nil
            if after.hasPrefix(":"), let p = UInt16(after.dropFirst()) {
                parsedPort = p
            }
            let cleanHost = stripZoneID(inside)
            let isIP = (try? IPNetwork.addressBytes(cleanHost)) != nil
            return TidewayParsedTestTarget(host: cleanHost, port: parsedPort, isIPLiteral: isIP)
        }

        // Bare IPv6 literal (contains multiple colons)
        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount >= 2 {
            let cleanHost = stripZoneID(trimmed)
            let isIP = (try? IPNetwork.addressBytes(cleanHost)) != nil
            return TidewayParsedTestTarget(host: cleanHost, port: nil, isIPLiteral: isIP)
        }

        // host:port (single colon)
        if colonCount == 1, let colonIdx = trimmed.lastIndex(of: ":") {
            let hostPart = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let portPart = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let port = UInt16(portPart)
            let cleanHost = normalizeHost(hostPart)
            let isIP = (try? IPNetwork.addressBytes(cleanHost)) != nil
            return TidewayParsedTestTarget(host: cleanHost, port: port, isIPLiteral: isIP)
        }

        let cleanHost = normalizeHost(trimmed)
        let isIP = (try? IPNetwork.addressBytes(cleanHost)) != nil
        return TidewayParsedTestTarget(host: cleanHost, port: nil, isIPLiteral: isIP)
    }

    static func evaluate(
        query: TidewayRuleTestQuery,
        configData: Data,
        workDirectory: URL? = nil,
        convertedRuleSets: [String: TidewayConvertedRuleSetRecord] = [:],
        liveGroupSelected: [String: String] = [:],
        isEngineRunning: Bool = false,
        allowLiveDNSProbe: Bool = true,
        inMemoryRuleSets: [String: [[String: Any]]] = [:],
        dnsProbeTransport: TidewayDNSProbeTransport? = nil
    ) async throws -> TidewayRuleExplainReport {
        let jsonData = try JSONCDocument(configData).jsonData()
        guard let root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw NativeUIFailure.catalog("設定檔根節點不是有效的 JSON 物件")
        }

        let parsed = parseTarget(query.target)
        let effectivePort = parsed.port ?? query.port
        var warnings: [String] = []

        let ruleSetMap = loadRuleSets(
            from: root,
            workDirectory: workDirectory,
            convertedRuleSets: convertedRuleSets,
            inMemoryRuleSets: inMemoryRuleSets
        )

        var effectiveIP = query.resolvedIP?.trimmingCharacters(in: .whitespacesAndNewlines)
        if effectiveIP?.isEmpty == true { effectiveIP = nil }
        if parsed.isIPLiteral && effectiveIP == nil {
            effectiveIP = parsed.host
        }

        var dnsResult: TidewayDNSEvaluationResult? = nil
        if !parsed.host.isEmpty {
            if parsed.isIPLiteral {
                dnsResult = TidewayDNSEvaluationResult(
                    domain: parsed.host,
                    queryType: query.dnsQueryType,
                    matchedDNSRuleIndex: nil,
                    matchedDNSRuleSummary: nil,
                    selectedServerTag: "direct-ip",
                    selectedServerType: "literal",
                    selectedServerDetail: "目標已是 IP 位址，略過 DNS 解析",
                    resolvedIPs: [parsed.host],
                    isFakeIP: false,
                    sourceLabel: "直接 IP",
                    notes: []
                )
            } else {
                let evaluatedDNS = await evaluateDNS(
                    domain: parsed.host,
                    queryType: query.dnsQueryType,
                    clashMode: query.clashMode,
                    root: root,
                    ruleSetMap: ruleSetMap,
                    isEngineRunning: isEngineRunning,
                    allowLiveProbe: allowLiveDNSProbe,
                    probeTransport: dnsProbeTransport ?? defaultLiveDNSProbeTransport
                )
                dnsResult = evaluatedDNS
                if effectiveIP == nil, let firstResolved = evaluatedDNS.resolvedIPs.first {
                    effectiveIP = firstResolved
                }
            }
        }

        let context = EvalContext(
            host: parsed.host,
            isIPLiteral: parsed.isIPLiteral,
            effectiveIP: effectiveIP,
            effectivePort: effectivePort,
            network: query.network.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            l7Protocol: query.l7Protocol?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            processName: normalizedProcessName(query.processName, processPath: query.processPath),
            processPath: query.processPath?.trimmingCharacters(in: .whitespacesAndNewlines),
            clashMode: query.clashMode.trimmingCharacters(in: .whitespacesAndNewlines),
            dnsQueryType: query.dnsQueryType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        )

        let route = root["route"] as? [String: Any] ?? [:]
        let rules = route["rules"] as? [[String: Any]] ?? []

        var steps: [TidewayRuleEvalStep] = []
        var matchedRuleIndex: Int? = nil
        var matchedRuleSummary: String? = nil
        var terminalAction = "route"
        var initialTargetTag: String? = nil

        for (index, rule) in rules.enumerated() {
            let action = ((rule["action"] as? String) ?? "route").lowercased()
            let outbound = rule["outbound"] as? String
            let summary = summarizeRule(rule)
            let isNonTerminalAction = ["sniff", "resolve", "route-options"].contains(action)

            let matchOutcome: MatchOutcome
            if !hasAnyMatchCondition(rule) {
                if isNonTerminalAction {
                    matchOutcome = .matched(detail: "前置動作（無額外條件）", ruleSetStatuses: [])
                } else if action == "hijack-dns" {
                    if context.l7Protocol == "dns" || context.effectivePort == 53 {
                        matchOutcome = .matched(detail: "無條件 hijack-dns（DNS 流量）", ruleSetStatuses: [])
                    } else {
                        matchOutcome = .notMatched(detail: "無條件 hijack-dns：僅適用 DNS 協定或 53 埠", ruleSetStatuses: [])
                    }
                } else if action == "reject" || action == "block" {
                    matchOutcome = .matched(detail: "無條件攔截規則", ruleSetStatuses: [])
                } else if action == "route",
                          let out = outbound?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !out.isEmpty {
                    matchOutcome = .matched(detail: "無條件路由規則（→ \(out)）", ruleSetStatuses: [])
                } else {
                    matchOutcome = evaluateRuleConditions(rule, context: context, ruleSetMap: ruleSetMap)
                }
            } else {
                matchOutcome = evaluateRuleConditions(rule, context: context, ruleSetMap: ruleSetMap)
            }

            for status in extractStatuses(from: matchOutcome) where status.isUnavailableOffline {
                let note = status.displayNote
                if !warnings.contains(note) {
                    warnings.append(note)
                }
            }

            switch matchOutcome {
            case .indeterminate(let reason, let statuses):
                steps.append(
                    TidewayRuleEvalStep(
                        id: "rule-\(index)",
                        ruleIndex: index,
                        summary: summary,
                        actionDescription: formatActionDescription(action: action, outbound: outbound),
                        outcome: .indeterminate,
                        detail: reason,
                        ruleSetStatuses: statuses
                    )
                )
            case .notMatched(let detail, let statuses):
                steps.append(
                    TidewayRuleEvalStep(
                        id: "rule-\(index)",
                        ruleIndex: index,
                        summary: summary,
                        actionDescription: formatActionDescription(action: action, outbound: outbound),
                        outcome: .skipped,
                        detail: detail,
                        ruleSetStatuses: statuses
                    )
                )
            case .matched(let detail, let statuses):
                if isNonTerminalAction {
                    steps.append(
                        TidewayRuleEvalStep(
                            id: "rule-\(index)",
                            ruleIndex: index,
                            summary: summary,
                            actionDescription: formatActionDescription(action: action, outbound: outbound),
                            outcome: .matchedNonTerminal,
                            detail: "\(detail)（非終止動作，繼續向下比對）",
                            ruleSetStatuses: statuses
                        )
                    )
                    continue
                }

                steps.append(
                    TidewayRuleEvalStep(
                        id: "rule-\(index)",
                        ruleIndex: index,
                        summary: summary,
                        actionDescription: formatActionDescription(action: action, outbound: outbound),
                        outcome: .matchedTerminal,
                        detail: detail,
                        ruleSetStatuses: statuses
                    )
                )
                matchedRuleIndex = index
                matchedRuleSummary = "#\(index + 1) \(summary)"
                terminalAction = (action == "block") ? "reject" : action
                if terminalAction == "reject" {
                    initialTargetTag = "REJECT"
                } else if terminalAction == "hijack-dns" {
                    initialTargetTag = "hijack-dns"
                } else {
                    initialTargetTag = outbound ?? ((route["final"] as? String) ?? "Proxy")
                }
            }

            if matchedRuleIndex != nil {
                break
            }
        }

        let usedFinalFallback = matchedRuleIndex == nil
        if usedFinalFallback {
            let fallbackTag = (route["final"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? defaultFinalTag(from: root)
            initialTargetTag = fallbackTag
            terminalAction = fallbackTag.uppercased() == "REJECT" ? "reject" : "route"
            steps.append(
                TidewayRuleEvalStep(
                    id: "final",
                    ruleIndex: nil,
                    summary: "FINAL 預設規則",
                    actionDescription: "route → \(fallbackTag)",
                    outcome: .matchedTerminal,
                    detail: "未命中前述規則，套用 route.final",
                    ruleSetStatuses: []
                )
            )
        }

        let targetTag = initialTargetTag ?? "Proxy"
        let resolvedChain = resolveOutboundChain(
            initialTag: targetTag,
            terminalAction: terminalAction,
            root: root,
            liveGroupSelected: liveGroupSelected
        )
        warnings.append(contentsOf: resolvedChain.warnings.filter { !warnings.contains($0) })

        return TidewayRuleExplainReport(
            query: query,
            parsedHost: parsed.host,
            effectivePort: effectivePort,
            effectiveIP: effectiveIP,
            dnsResult: dnsResult,
            steps: steps,
            matchedRuleIndex: matchedRuleIndex,
            matchedRuleSummary: matchedRuleSummary ?? "FINAL (\(targetTag))",
            usedFinalFallback: usedFinalFallback,
            terminalAction: terminalAction,
            initialTargetTag: targetTag,
            outboundChain: resolvedChain.chain,
            resolvedLeafOutbound: resolvedChain.leafTag,
            leafType: resolvedChain.leafType,
            leafEndpoint: resolvedChain.leafEndpoint,
            warnings: warnings
        )
    }

    // MARK: - 3-Tier DNS Evaluation

    private static func evaluateDNS(
        domain: String,
        queryType: String,
        clashMode: String,
        root: [String: Any],
        ruleSetMap: [String: LoadedRuleSet],
        isEngineRunning: Bool,
        allowLiveProbe: Bool,
        probeTransport: TidewayDNSProbeTransport
    ) async -> TidewayDNSEvaluationResult {
        let dns = root["dns"] as? [String: Any] ?? [:]
        let servers = dns["servers"] as? [[String: Any]] ?? []
        let dnsRules = dns["rules"] as? [[String: Any]] ?? []
        let qTypeNormalized = queryType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let effectiveQType = ["A", "AAAA", "HTTPS"].contains(qTypeNormalized) ? qTypeNormalized : "A"

        var matchedRuleIndex: Int? = nil
        var matchedRuleSummary: String? = nil
        var selectedTag: String? = nil
        var notes: [String] = []

        let dnsCtx = EvalContext(
            host: domain,
            isIPLiteral: false,
            effectiveIP: nil,
            effectivePort: 53,
            network: "udp",
            l7Protocol: "dns",
            processName: nil,
            processPath: nil,
            clashMode: clashMode,
            dnsQueryType: effectiveQType
        )

        for (idx, rule) in dnsRules.enumerated() {
            let outcome = evaluateRuleConditions(rule, context: dnsCtx, ruleSetMap: ruleSetMap)
            if case .matched = outcome {
                let action = ((rule["action"] as? String) ?? "route").lowercased()
                if action == "reject" {
                    matchedRuleIndex = idx
                    matchedRuleSummary = "#\(idx + 1) \(summarizeRule(rule))"
                    return TidewayDNSEvaluationResult(
                        domain: domain,
                        queryType: effectiveQType,
                        matchedDNSRuleIndex: idx,
                        matchedDNSRuleSummary: matchedRuleSummary,
                        selectedServerTag: "reject",
                        selectedServerType: "reject",
                        selectedServerDetail: "DNS 規則拒絕解析此網域",
                        resolvedIPs: [],
                        isFakeIP: false,
                        sourceLabel: "DNS 規則攔截",
                        notes: notes
                    )
                }
                if let serverTag = rule["server"] as? String, !serverTag.isEmpty {
                    matchedRuleIndex = idx
                    matchedRuleSummary = "#\(idx + 1) \(summarizeRule(rule))"
                    selectedTag = serverTag
                    break
                }
            }
        }

        if selectedTag == nil {
            selectedTag = (dns["final"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (servers.first?["tag"] as? String)
                ?? "system"
        }

        let finalTag = selectedTag ?? "system"
        let serverObj = servers.first { ($0["tag"] as? String) == finalTag }
        let serverType = (serverObj?["type"] as? String) ?? (finalTag == "system" ? "local" : "unknown")
        let serverDetail = describeDNSServer(serverObj, tag: finalTag, type: serverType)

        // Check Clash REST API `/dns/query` (Tier 1)
        let clashAPI = (root["experimental"] as? [String: Any])?["clash_api"] as? [String: Any]
        let rawController = (clashAPI?["external_controller"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedController = normalizeExternalController(rawController)
        let secret = (clashAPI?["secret"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if isEngineRunning, let controller = normalizedController {
            let req = TidewayDNSProbeRequest(
                domain: domain,
                queryType: effectiveQType,
                serverTag: finalTag,
                serverType: serverType,
                serverAddress: serverObj?["server"] as? String,
                dohURL: buildDoHURL(from: serverObj),
                clashAPIController: controller,
                clashAPISecret: secret
            )
            if let liveResp = try? await probeTransport(req), !liveResp.answers.isEmpty {
                return TidewayDNSEvaluationResult(
                    domain: domain,
                    queryType: effectiveQType,
                    matchedDNSRuleIndex: matchedRuleIndex,
                    matchedDNSRuleSummary: matchedRuleSummary,
                    selectedServerTag: finalTag,
                    selectedServerType: serverType,
                    selectedServerDetail: serverDetail,
                    resolvedIPs: liveResp.answers,
                    isFakeIP: isFakeIPRange(answers: liveResp.answers, dns: dns, serverObj: serverObj),
                    sourceLabel: liveResp.sourceLabel,
                    notes: notes
                )
            }
        }

        // Tier 2a: Hosts server
        if serverType == "hosts", let predefined = serverObj?["predefined"] as? [String: Any] {
            if let ips = lookupPredefinedHost(domain: domain, predefined: predefined), !ips.isEmpty {
                return TidewayDNSEvaluationResult(
                    domain: domain,
                    queryType: effectiveQType,
                    matchedDNSRuleIndex: matchedRuleIndex,
                    matchedDNSRuleSummary: matchedRuleSummary,
                    selectedServerTag: finalTag,
                    selectedServerType: serverType,
                    selectedServerDetail: serverDetail,
                    resolvedIPs: ips,
                    isFakeIP: false,
                    sourceLabel: "設定 Hosts",
                    notes: notes
                )
            }
        }

        // Tier 2b: FakeIP server
        if serverType == "fakeip" {
            let fakeIPRange = (effectiveQType == "AAAA")
                ? ((serverObj?["inet6_range"] as? String) ?? ((dns["fakeip"] as? [String: Any])?["inet6_range"] as? String) ?? "fc00::/18")
                : ((serverObj?["inet4_range"] as? String) ?? ((dns["fakeip"] as? [String: Any])?["inet4_range"] as? String) ?? "198.18.0.0/15")
            let sampleFakeIP = syntheticFakeIP(for: fakeIPRange, queryType: effectiveQType)
            notes.append("命中 FakeIP 範圍（\(fakeIPRange)），以模擬虛擬位址 \(sampleFakeIP) 繼續評估下游 IP 規則。")
            return TidewayDNSEvaluationResult(
                domain: domain,
                queryType: effectiveQType,
                matchedDNSRuleIndex: matchedRuleIndex,
                matchedDNSRuleSummary: matchedRuleSummary,
                selectedServerTag: finalTag,
                selectedServerType: serverType,
                selectedServerDetail: serverDetail,
                resolvedIPs: [sampleFakeIP],
                isFakeIP: true,
                sourceLabel: "FakeIP 模擬",
                notes: notes
            )
        }

        // Tier 3: Optional live DoH / system resolution probe
        if allowLiveProbe {
            let req = TidewayDNSProbeRequest(
                domain: domain,
                queryType: effectiveQType,
                serverTag: finalTag,
                serverType: serverType,
                serverAddress: serverObj?["server"] as? String,
                dohURL: buildDoHURL(from: serverObj),
                clashAPIController: nil,
                clashAPISecret: nil
            )
            do {
                if let resp = try await probeTransport(req) {
                    if !resp.answers.isEmpty {
                        return TidewayDNSEvaluationResult(
                            domain: domain,
                            queryType: effectiveQType,
                            matchedDNSRuleIndex: matchedRuleIndex,
                            matchedDNSRuleSummary: matchedRuleSummary,
                            selectedServerTag: finalTag,
                            selectedServerType: serverType,
                            selectedServerDetail: serverDetail,
                            resolvedIPs: resp.answers,
                            isFakeIP: false,
                            sourceLabel: resp.sourceLabel,
                            notes: notes
                        )
                    } else if let err = resp.errorDetail, !err.isEmpty {
                        notes.append(err)
                    }
                }
            } catch {
                notes.append("即時 DNS 查詢失敗：\(error.localizedDescription)")
            }
        }

        return TidewayDNSEvaluationResult(
            domain: domain,
            queryType: effectiveQType,
            matchedDNSRuleIndex: matchedRuleIndex,
            matchedDNSRuleSummary: matchedRuleSummary,
            selectedServerTag: finalTag,
            selectedServerType: serverType,
            selectedServerDetail: serverDetail,
            resolvedIPs: [],
            isFakeIP: false,
            sourceLabel: "CST 離線模擬",
            notes: notes
        )
    }

    static func parseControllerHostAndPort(_ raw: String) -> (host: String, port: Int?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { return nil }
            let after = trimmed[trimmed.index(after: closeIdx)...]
            if after.isEmpty {
                return (host, nil)
            }
            guard after.hasPrefix(":") else { return nil }
            let portText = String(after.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if portText.isEmpty {
                return (host, nil)
            }
            guard let port = Int(portText), (1...65535).contains(port) else { return nil }
            return (host, port)
        }

        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount >= 2 {
            return (trimmed, nil)
        }
        if colonCount == 1, let colonIdx = trimmed.lastIndex(of: ":") {
            let hostPart = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let portPart = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hostPart.isEmpty else { return nil }
            if portPart.isEmpty {
                return (hostPart, nil)
            }
            guard let port = Int(portPart), (1...65535).contains(port) else { return nil }
            return (hostPart, port)
        }
        return (trimmed, nil)
    }

    static let defaultLiveDNSProbeTransport: TidewayDNSProbeTransport = { request in
        // 1. Clash API /dns/query when controller is provided
        if let controller = request.clashAPIController,
           let parsedController = parseControllerHostAndPort(controller) {
            var comps = URLComponents()
            comps.scheme = "http"
            let urlHost = (parsedController.host.contains(":") && !parsedController.host.hasPrefix("["))
                ? "[\(parsedController.host)]"
                : parsedController.host
            comps.host = urlHost
            comps.port = parsedController.port
            comps.path = "/dns/query"
            comps.queryItems = [
                URLQueryItem(name: "name", value: request.domain),
                URLQueryItem(name: "type", value: request.queryType)
            ]
            if let url = comps.url {
                var headers: [String: String] = ["Accept": "application/json"]
                if let secret = request.clashAPISecret, !secret.isEmpty {
                    headers["Authorization"] = "Bearer \(secret)"
                }
                let session = try HTTPTransport.session(endpoint: nil, redirects: false, cookies: false, timeout: 4)
                defer { session.invalidateAndCancel() }
                let res = try await HTTPTransport.request(session: session, url: url, method: "GET", headers: headers, limit: 1024 * 1024)
                if (200...299).contains(res.status),
                   let obj = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any] {
                    let answers = parseDNSJSONAnswers(obj, queryType: request.queryType)
                    return TidewayDNSProbeResponse(
                        sourceLabel: "clash_api /dns/query",
                        answers: answers,
                        statusCode: obj["Status"] as? Int
                    )
                }
            }
        }

        // 2. Direct DoH JSON probe when upstream is HTTPS (Cloudflare/Google/AliDNS style)
        if let dohURL = request.dohURL,
           var comps = URLComponents(string: dohURL) {
            var items = comps.queryItems ?? []
            items.append(URLQueryItem(name: "name", value: request.domain))
            items.append(URLQueryItem(name: "type", value: request.queryType))
            comps.queryItems = items
            if let url = comps.url {
                let session = try HTTPTransport.session(endpoint: nil, redirects: true, cookies: false, timeout: 4)
                defer { session.invalidateAndCancel() }
                if let res = try? await HTTPTransport.request(
                    session: session,
                    url: url,
                    method: "GET",
                    headers: ["Accept": "application/dns-json"],
                    limit: 512 * 1024
                ),
                   (200...299).contains(res.status),
                   let obj = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any] {
                    let answers = parseDNSJSONAnswers(obj, queryType: request.queryType)
                    if !answers.isEmpty {
                        return TidewayDNSProbeResponse(
                            sourceLabel: "DoH 即時查詢 (\(request.serverTag))",
                            answers: answers,
                            statusCode: obj["Status"] as? Int
                        )
                    }
                }
            }
        }

        // 3. System getaddrinfo fallback
        let domain = request.domain
        let qType = request.queryType
        let systemIPs: [String] = await Task.detached(priority: .utility) {
            Self.resolveViaGetAddrInfo(domain: domain, queryType: qType)
        }.value
        if !systemIPs.isEmpty {
            return TidewayDNSProbeResponse(sourceLabel: "系統解析 (getaddrinfo)", answers: systemIPs)
        }
        return nil
    }

    private static func parseDNSJSONAnswers(_ obj: [String: Any], queryType: String) -> [String] {
        guard let answers = obj["Answer"] as? [[String: Any]] else { return [] }
        let targetType: Int = queryType == "AAAA" ? 28 : 1
        var results: [String] = []
        for entry in answers {
            guard let data = entry["data"] as? String, !data.isEmpty else { continue }
            if let typeNum = entry["type"] as? Int, typeNum != targetType {
                continue
            }
            let cleaned = data.trimmingCharacters(in: .whitespacesAndNewlines)
            if (try? IPNetwork.addressBytes(cleaned)) != nil, !results.contains(cleaned) {
                results.append(cleaned)
            }
        }
        return results
    }

    nonisolated private static func resolveViaGetAddrInfo(domain: String, queryType: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = queryType == "AAAA" ? AF_INET6 : AF_INET
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(domain, nil, &hints, &res)
        guard status == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }

        var ips: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if let addr = info.pointee.ai_addr {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, info.pointee.ai_addrlen, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let rawIP = String(decoding: hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    let ip = stripZoneID(rawIP)
                    if !ip.isEmpty && !ips.contains(ip) {
                        ips.append(ip)
                    }
                }
            }
            cursor = info.pointee.ai_next
        }
        return ips
    }

    // MARK: - Rule Evaluation Internals

    private struct EvalContext {
        let host: String
        let isIPLiteral: Bool
        let effectiveIP: String?
        let effectivePort: UInt16?
        let network: String
        let l7Protocol: String?
        let processName: String?
        let processPath: String?
        let clashMode: String
        let dnsQueryType: String
    }

    private static func hasAnyMatchCondition(_ rule: [String: Any]) -> Bool {
        if (rule["type"] as? String)?.lowercased() == "logical" { return true }
        return rule.keys.contains { !nonMatchRuleKeys.contains($0) && !$0.hasPrefix("x_") && !$0.hasPrefix("x-") }
    }

    private static func evaluateRuleConditions(
        _ rule: [String: Any],
        context: EvalContext,
        ruleSetMap: [String: LoadedRuleSet]
    ) -> MatchOutcome {
        let invert = (rule["invert"] as? Bool) ?? false

        if (rule["type"] as? String)?.lowercased() == "logical" {
            let mode = ((rule["mode"] as? String) ?? "and").lowercased()
            let subRules = rule["rules"] as? [[String: Any]] ?? []
            guard !subRules.isEmpty else {
                return applyInvert(.notMatched(detail: "複合規則無子條件", ruleSetStatuses: []), invert: invert)
            }
            var allStatuses: [TidewayRuleSetResolutionStatus] = []
            var subDetails: [String] = []
            var anyMatched = false
            var allMatched = true
            var anyIndeterminate = false

            for sub in subRules {
                let subOutcome = evaluateRuleConditions(sub, context: context, ruleSetMap: ruleSetMap)
                allStatuses.append(contentsOf: extractStatuses(from: subOutcome))
                switch subOutcome {
                case .matched(let detail, _):
                    anyMatched = true
                    subDetails.append("✓ \(detail)")
                case .notMatched(let detail, _):
                    allMatched = false
                    subDetails.append("✗ \(detail)")
                case .indeterminate(let reason, _):
                    allMatched = false
                    anyIndeterminate = true
                    subDetails.append("? \(reason)")
                }
            }

            if mode == "or" {
                if anyMatched {
                    return applyInvert(.matched(detail: "OR 命中（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses), invert: invert)
                }
                if anyIndeterminate {
                    return .indeterminate(reason: "OR 條件含未展開項目（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses)
                }
                return applyInvert(.notMatched(detail: "OR 未命中（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses), invert: invert)
            } else {
                if allMatched {
                    return applyInvert(.matched(detail: "AND 全部命中（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses), invert: invert)
                }
                if anyIndeterminate && !subDetails.contains(where: { $0.hasPrefix("✗ ") }) {
                    return .indeterminate(reason: "AND 條件含未展開項目（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses)
                }
                return applyInvert(.notMatched(detail: "AND 未全部命中（\(subDetails.joined(separator: "；"))）", ruleSetStatuses: allStatuses), invert: invert)
            }
        }

        let matchKeys = rule.keys.filter { !nonMatchRuleKeys.contains($0) && !$0.hasPrefix("x_") && !$0.hasPrefix("x-") }.sorted()
        guard !matchKeys.isEmpty else {
            return .notMatched(detail: "無匹配欄位", ruleSetStatuses: [])
        }

        var matchedParts: [String] = []
        var indeterminateReasons: [String] = []
        var statuses: [TidewayRuleSetResolutionStatus] = []

        for key in matchKeys {
            guard let rawValue = rule[key] else { continue }
            switch evaluateSingleKey(key: key, rawValue: rawValue, context: context, ruleSetMap: ruleSetMap) {
            case .matched(let detail, let keyStatuses):
                matchedParts.append(detail)
                statuses.append(contentsOf: keyStatuses)
            case .notMatched(let detail, let keyStatuses):
                statuses.append(contentsOf: keyStatuses)
                return applyInvert(.notMatched(detail: detail, ruleSetStatuses: statuses), invert: invert)
            case .indeterminate(let reason, let keyStatuses):
                indeterminateReasons.append(reason)
                statuses.append(contentsOf: keyStatuses)
            }
        }

        if !indeterminateReasons.isEmpty {
            return .indeterminate(reason: indeterminateReasons.joined(separator: "；"), ruleSetStatuses: statuses)
        }

        return applyInvert(.matched(detail: matchedParts.joined(separator: " & "), ruleSetStatuses: statuses), invert: invert)
    }

    private static func applyInvert(_ outcome: MatchOutcome, invert: Bool) -> MatchOutcome {
        guard invert else { return outcome }
        switch outcome {
        case .matched(let detail, let statuses):
            return .notMatched(detail: "反轉條件後未命中（原命中：\(detail)）", ruleSetStatuses: statuses)
        case .notMatched(let detail, let statuses):
            return .matched(detail: "反轉條件命中（原未命中：\(detail)）", ruleSetStatuses: statuses)
        case .indeterminate:
            return outcome
        }
    }

    private static func evaluateSingleKey(
        key: String,
        rawValue: Any,
        context: EvalContext,
        ruleSetMap: [String: LoadedRuleSet]
    ) -> MatchOutcome {
        switch key {
        case "clash_mode":
            let modes = stringValues(rawValue)
            if modes.contains(where: { $0.caseInsensitiveCompare(context.clashMode) == .orderedSame }) {
                return .matched(detail: "clash_mode == \(context.clashMode)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "clash_mode (\(context.clashMode)) 不符 \(modes.joined(separator: ","))", ruleSetStatuses: [])

        case "domain":
            guard !context.host.isEmpty && !context.isIPLiteral else {
                return .notMatched(detail: "目標非網域，略過 domain", ruleSetStatuses: [])
            }
            let targets = stringValues(rawValue).map(normalizeHost)
            if let hit = targets.first(where: { $0 == context.host }) {
                return .matched(detail: "domain == \(hit)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "domain 未命中", ruleSetStatuses: [])

        case "domain_suffix":
            guard !context.host.isEmpty && !context.isIPLiteral else {
                return .notMatched(detail: "目標非網域，略過 domain_suffix", ruleSetStatuses: [])
            }
            let suffixes = stringValues(rawValue)
            for rawSuffix in suffixes {
                let s = rawSuffix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let normalizedSuffix = s.hasSuffix(".") ? String(s.dropLast()) : s
                guard !normalizedSuffix.isEmpty else { continue }
                if normalizedSuffix.hasPrefix(".") {
                    if context.host.hasSuffix(normalizedSuffix) {
                        return .matched(detail: "domain_suffix 命中 \(rawSuffix)", ruleSetStatuses: [])
                    }
                } else if context.host == normalizedSuffix || context.host.hasSuffix("." + normalizedSuffix) {
                    return .matched(detail: "domain_suffix 命中 \(rawSuffix)", ruleSetStatuses: [])
                }
            }
            return .notMatched(detail: "domain_suffix 未命中", ruleSetStatuses: [])

        case "domain_keyword":
            guard !context.host.isEmpty && !context.isIPLiteral else {
                return .notMatched(detail: "目標非網域，略過 domain_keyword", ruleSetStatuses: [])
            }
            let keywords = stringValues(rawValue).map { $0.lowercased() }.filter { !$0.isEmpty }
            if let hit = keywords.first(where: { context.host.contains($0) }) {
                return .matched(detail: "domain_keyword 命中 \(hit)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "domain_keyword 未命中", ruleSetStatuses: [])

        case "domain_regex":
            guard !context.host.isEmpty && !context.isIPLiteral else {
                return .notMatched(detail: "目標非網域，略過 domain_regex", ruleSetStatuses: [])
            }
            let patterns = stringValues(rawValue)
            for pattern in patterns {
                if regexMatches(pattern: pattern, candidate: context.host) {
                    return .matched(detail: "domain_regex 命中 /\(pattern)/", ruleSetStatuses: [])
                }
            }
            return .notMatched(detail: "domain_regex 未命中", ruleSetStatuses: [])

        case "ip_cidr":
            guard let ip = context.effectiveIP else {
                return .indeterminate(reason: "尚無目標 IP，無法評估 ip_cidr", ruleSetStatuses: [])
            }
            let cidrs = stringValues(rawValue)
            for cidr in cidrs {
                if let net = try? IPNetwork(cidr), net.contains(ip) {
                    return .matched(detail: "ip_cidr \(ip) ∈ \(cidr)", ruleSetStatuses: [])
                }
            }
            return .notMatched(detail: "ip_cidr (\(ip)) 未命中", ruleSetStatuses: [])

        case "ip_is_private":
            let wantPrivate = (rawValue as? Bool) ?? true
            guard let ip = context.effectiveIP else {
                return .indeterminate(reason: "尚無目標 IP，無法評估 ip_is_private", ruleSetStatuses: [])
            }
            let actualPrivate = isPrivateIPAddress(ip)
            if actualPrivate == wantPrivate {
                return .matched(detail: "ip_is_private (\(ip)) == \(wantPrivate)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "ip_is_private (\(ip)) 不符", ruleSetStatuses: [])

        case "process_name":
            guard let pName = context.processName, !pName.isEmpty else {
                return .notMatched(detail: "未指定程序名稱，略過 process_name", ruleSetStatuses: [])
            }
            let candidates = stringValues(rawValue)
            if candidates.contains(pName) {
                return .matched(detail: "process_name == \(pName)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "process_name (\(pName)) 未命中", ruleSetStatuses: [])

        case "process_path":
            guard let pPath = context.processPath, !pPath.isEmpty else {
                return .notMatched(detail: "未指定程序路徑，略過 process_path", ruleSetStatuses: [])
            }
            let candidates = stringValues(rawValue)
            if candidates.contains(pPath) {
                return .matched(detail: "process_path == \(pPath)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "process_path 未命中", ruleSetStatuses: [])

        case "process_path_regex":
            guard let pPath = context.processPath, !pPath.isEmpty else {
                return .notMatched(detail: "未指定程序路徑，略過 process_path_regex", ruleSetStatuses: [])
            }
            let patterns = stringValues(rawValue)
            for pattern in patterns {
                if regexMatches(pattern: pattern, candidate: pPath) {
                    return .matched(detail: "process_path_regex 命中 /\(pattern)/", ruleSetStatuses: [])
                }
            }
            return .notMatched(detail: "process_path_regex 未命中", ruleSetStatuses: [])

        case "port":
            guard let port = context.effectivePort else {
                return .notMatched(detail: "未指定目標埠號，略過 port", ruleSetStatuses: [])
            }
            let ports = intValues(rawValue)
            if ports.contains(Int(port)) {
                return .matched(detail: "port == \(port)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "port (\(port)) 未命中", ruleSetStatuses: [])

        case "port_range":
            guard let port = context.effectivePort else {
                return .notMatched(detail: "未指定目標埠號，略過 port_range", ruleSetStatuses: [])
            }
            let ranges = stringValues(rawValue)
            for range in ranges {
                if portRangeContains(range, port: port) {
                    return .matched(detail: "port_range \(port) ∈ \(range)", ruleSetStatuses: [])
                }
            }
            return .notMatched(detail: "port_range (\(port)) 未命中", ruleSetStatuses: [])

        case "network":
            let networks = stringValues(rawValue).map { $0.lowercased() }
            if networks.contains(context.network) {
                return .matched(detail: "network == \(context.network)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "network (\(context.network)) 未命中", ruleSetStatuses: [])

        case "protocol":
            guard let proto = context.l7Protocol, !proto.isEmpty else {
                return .notMatched(detail: "未指定應用協定，略過 protocol", ruleSetStatuses: [])
            }
            let protos = stringValues(rawValue).map { $0.lowercased() }
            if protos.contains(proto) {
                return .matched(detail: "protocol == \(proto)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "protocol (\(proto)) 未命中", ruleSetStatuses: [])

        case "query_type":
            let qTypes = stringOrIntValues(rawValue).map { $0.uppercased() }
            let mapped = context.dnsQueryType == "AAAA" ? ["AAAA", "28"] : (context.dnsQueryType == "A" ? ["A", "1"] : [context.dnsQueryType])
            if qTypes.contains(where: { mapped.contains($0) }) {
                return .matched(detail: "query_type == \(context.dnsQueryType)", ruleSetStatuses: [])
            }
            return .notMatched(detail: "query_type (\(context.dnsQueryType)) 未命中", ruleSetStatuses: [])

        case "rule_set":
            let tags = stringValues(rawValue)
            var statuses: [TidewayRuleSetResolutionStatus] = []
            var unavailableReasons: [String] = []
            for tag in tags {
                guard let loaded = ruleSetMap[tag] else {
                    let missing = TidewayRuleSetResolutionStatus.missing(tag: tag)
                    statuses.append(missing)
                    unavailableReasons.append(missing.displayNote)
                    continue
                }
                statuses.append(loaded.status)
                switch loaded {
                case .unavailable(let status):
                    unavailableReasons.append(status.displayNote)
                case .available(_, let headlessRules):
                    for subRule in headlessRules {
                        if case .matched(let detail, _) = evaluateRuleConditions(subRule, context: context, ruleSetMap: ruleSetMap) {
                            return .matched(detail: "rule_set[\(tag)] 命中（\(detail)）", ruleSetStatuses: statuses)
                        }
                    }
                }
            }
            if !unavailableReasons.isEmpty {
                return .indeterminate(reason: unavailableReasons.joined(separator: "；"), ruleSetStatuses: statuses)
            }
            return .notMatched(detail: "rule_set [\(tags.joined(separator: ", "))] 未命中", ruleSetStatuses: statuses)

        default:
            return .indeterminate(reason: "不支援於離線測試器模擬欄位：\(key)", ruleSetStatuses: [])
        }
    }

    // MARK: - Rule-Set Loading

    private static func loadRuleSets(
        from root: [String: Any],
        workDirectory: URL?,
        convertedRuleSets: [String: TidewayConvertedRuleSetRecord],
        inMemoryRuleSets: [String: [[String: Any]]]
    ) -> [String: LoadedRuleSet] {
        var result: [String: LoadedRuleSet] = [:]
        let defs = ((root["route"] as? [String: Any])?["rule_set"] as? [[String: Any]]) ?? []

        for def in defs {
            guard let tag = def["tag"] as? String, !tag.isEmpty else { continue }
            if let overrideRules = inMemoryRuleSets[tag] {
                result[tag] = .available(status: .inMemoryOverride(tag: tag, count: overrideRules.count), rules: overrideRules)
                continue
            }
            let type = ((def["type"] as? String) ?? "").lowercased()
            let format = ((def["format"] as? String) ?? "").lowercased()

            if type == "inline" {
                let rules = def["rules"] as? [[String: Any]] ?? []
                result[tag] = .available(status: .inline(tag: tag, count: rules.count), rules: rules)
            } else if type == "local" {
                let rawPath = (def["path"] as? String) ?? ""
                if format == "binary" || rawPath.lowercased().hasSuffix(".srs") {
                    result[tag] = .unavailable(status: .binarySRSUnavailable(tag: tag, path: rawPath))
                } else {
                    result[tag] = loadJSONRuleSetFile(tag: tag, rawPath: rawPath, workDirectory: workDirectory, isConverted: false)
                }
            } else if type == "remote" {
                if let converted = convertedRuleSets[tag] {
                    result[tag] = loadJSONRuleSetFile(tag: tag, rawPath: converted.localRelativePath, workDirectory: workDirectory, isConverted: true)
                } else {
                    let url = (def["url"] as? String) ?? ""
                    result[tag] = .unavailable(status: .remoteNotCachedLocally(tag: tag, url: url))
                }
            } else {
                result[tag] = .unavailable(status: .invalid(tag: tag, reason: "未知規則集類型 \(type)"))
            }
        }

        for (tag, overrideRules) in inMemoryRuleSets where result[tag] == nil {
            result[tag] = .available(status: .inMemoryOverride(tag: tag, count: overrideRules.count), rules: overrideRules)
        }
        return result
    }

    private static func loadJSONRuleSetFile(
        tag: String,
        rawPath: String,
        workDirectory: URL?,
        isConverted: Bool
    ) -> LoadedRuleSet {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .unavailable(status: .invalid(tag: tag, reason: "缺少本地路徑"))
        }
        let fileURL: URL
        if trimmed.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: trimmed)
        } else if let workDirectory {
            fileURL = workDirectory.appendingPathComponent(trimmed)
        } else {
            return .unavailable(status: .invalid(tag: tag, reason: "缺少工作目錄以解析相對路徑 \(trimmed)"))
        }
        do {
            let data = try NativeDataFileIO.read(fileURL, maximumBytes: TidewayRuleSetConverter.maxPayloadBytes)
            let jsonData = try JSONCDocument(data).jsonData()
            guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                  let rules = obj["rules"] as? [[String: Any]] else {
                return .unavailable(status: .invalid(tag: tag, reason: "JSON 規則集缺少 rules 陣列"))
            }
            let status: TidewayRuleSetResolutionStatus = isConverted
                ? .convertedJSON(tag: tag, path: trimmed, count: rules.count)
                : .localJSON(tag: tag, path: trimmed, count: rules.count)
            return .available(status: status, rules: rules)
        } catch {
            return .unavailable(status: .invalid(tag: tag, reason: error.localizedDescription))
        }
    }

    // MARK: - Policy Group Chain Resolution

    private static func resolveOutboundChain(
        initialTag: String,
        terminalAction: String,
        root: [String: Any],
        liveGroupSelected: [String: String]
    ) -> (chain: [String], leafTag: String, leafType: String, leafEndpoint: String?, warnings: [String]) {
        if terminalAction == "reject" {
            return (["REJECT"], "REJECT", "block", nil, [])
        }
        if terminalAction == "hijack-dns" {
            return (["hijack-dns"], "hijack-dns", "dns", nil, [])
        }

        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        var byTag: [String: [String: Any]] = [:]
        for entry in outbounds {
            if let tag = entry["tag"] as? String, !tag.isEmpty {
                byTag[tag] = entry
            }
        }
        for entry in endpoints {
            if let tag = entry["tag"] as? String, !tag.isEmpty {
                byTag[tag] = entry
            }
        }

        var chain: [String] = [initialTag]
        var visited: Set<String> = [initialTag]
        var currentTag = initialTag
        var warnings: [String] = []

        while let current = byTag[currentTag] {
            let type = ((current["type"] as? String) ?? "").lowercased()
            if type == "selector" || type == "urltest" || type == "fallback" {
                let members = stringValues(current["outbounds"])
                let liveSel = liveGroupSelected[currentTag].flatMap { $0.isEmpty ? nil : $0 }
                let defaultSel = (current["default"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let nextTag: String?
                if type == "selector" {
                    nextTag = liveSel ?? defaultSel ?? members.first
                } else {
                    nextTag = liveSel ?? members.first
                }
                guard let chosen = nextTag, !chosen.isEmpty else {
                    warnings.append("策略組「\(currentTag)」沒有可用成員")
                    return (chain, currentTag, type, nil, warnings)
                }
                if !visited.insert(chosen).inserted {
                    warnings.append("策略組參照發生循環：\(currentTag) → \(chosen)")
                    chain.append(chosen)
                    return (chain, chosen, "cycle", nil, warnings)
                }
                chain.append(chosen)
                currentTag = chosen
            } else {
                let endpoint = describeOutboundEndpoint(current, type: type)
                return (chain, currentTag, type.isEmpty ? "unknown" : type, endpoint, warnings)
            }
        }

        if currentTag.uppercased() == "DIRECT" {
            return (chain, currentTag, "direct", nil, warnings)
        }
        if currentTag.uppercased() == "REJECT" {
            return (chain, currentTag, "block", nil, warnings)
        }
        warnings.append("找不到出站節點或策略組定義「\(currentTag)」")
        return (chain, currentTag, "missing", nil, warnings)
    }

    // MARK: - Formatting & Small Helpers

    private static func extractStatuses(from outcome: MatchOutcome) -> [TidewayRuleSetResolutionStatus] {
        switch outcome {
        case .matched(_, let s), .notMatched(_, let s), .indeterminate(_, let s):
            return s
        }
    }

    private static func formatActionDescription(action: String, outbound: String?) -> String {
        switch action {
        case "route":
            return "route → \(outbound ?? "Proxy")"
        case "reject", "block":
            return "reject"
        default:
            return action
        }
    }

    private static func summarizeRule(_ rule: [String: Any]) -> String {
        if (rule["type"] as? String)?.lowercased() == "logical" {
            let mode = ((rule["mode"] as? String) ?? "and").uppercased()
            let count = (rule["rules"] as? [[String: Any]])?.count ?? 0
            return "COMPOUND (\(mode) · \(count) 項)"
        }
        let keys = rule.keys.filter { !nonMatchRuleKeys.contains($0) && !$0.hasPrefix("x_") && !$0.hasPrefix("x-") }.sorted()
        if keys.isEmpty {
            let action = (rule["action"] as? String) ?? "route"
            return "action: \(action)"
        }
        let parts = keys.prefix(3).map { key -> String in
            let vals = stringOrIntValues(rule[key])
            let preview = vals.prefix(2).joined(separator: ", ") + (vals.count > 2 ? "…" : "")
            return "\(key): \(preview)"
        }
        let prefix = ((rule["invert"] as? Bool) == true) ? "NOT " : ""
        return prefix + parts.joined(separator: " · ")
    }

    private static func defaultFinalTag(from root: [String: Any]) -> String {
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        if outbounds.contains(where: { ($0["tag"] as? String) == "Proxy" }) {
            return "Proxy"
        }
        return (outbounds.first?["tag"] as? String) ?? "DIRECT"
    }

    private static func describeOutboundEndpoint(_ obj: [String: Any], type: String) -> String? {
        if type == "direct" || type == "block" { return nil }
        if let server = obj["server"] as? String, !server.isEmpty {
            if let port = obj["server_port"] as? Int {
                return "\(server):\(port)"
            }
            return server
        }
        if type == "wireguard",
           let peers = obj["peers"] as? [[String: Any]],
           let first = peers.first,
           let address = first["address"] as? String {
            if let port = first["port"] as? Int {
                return "\(address):\(port)"
            }
            return address
        }
        return nil
    }

    private static func describeDNSServer(_ obj: [String: Any]?, tag: String, type: String) -> String {
        guard let obj else { return tag == "system" ? "系統原生 DNS" : tag }
        if let server = obj["server"] as? String, !server.isEmpty {
            let path = (obj["path"] as? String) ?? ""
            if type == "https" {
                return "https://\(server)\(path.isEmpty ? "/dns-query" : path)"
            }
            if let port = obj["server_port"] as? Int {
                return "\(type)://\(server):\(port)"
            }
            return "\(type)://\(server)"
        }
        if type == "fakeip" {
            let v4 = (obj["inet4_range"] as? String) ?? "198.18.0.0/15"
            return "FakeIP (\(v4))"
        }
        if type == "hosts" {
            let count = (obj["predefined"] as? [String: Any])?.count ?? 0
            return "本機 Hosts（\(count) 筆）"
        }
        if type == "local" {
            return "系統原生 DNS"
        }
        return type
    }

    private static func buildDoHURL(from serverObj: [String: Any]?) -> String? {
        guard let serverObj,
              ((serverObj["type"] as? String)?.lowercased() == "https"),
              let server = serverObj["server"] as? String,
              !server.isEmpty else {
            return nil
        }
        let path = (serverObj["path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "/dns-query"
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        if let port = serverObj["server_port"] as? Int, port != 443 {
            return "https://\(server):\(port)\(normalizedPath)"
        }
        return "https://\(server)\(normalizedPath)"
    }

    private static func normalizeExternalController(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix(":") {
            return "127.0.0.1" + raw
        }
        if raw.hasPrefix("0.0.0.0:") {
            return "127.0.0.1:" + raw.dropFirst("0.0.0.0:".count)
        }
        if raw.hasPrefix("[::]:") {
            return "127.0.0.1:" + raw.dropFirst("[::]:".count)
        }
        if raw.hasPrefix(":::") {
            return "127.0.0.1:" + raw.dropFirst(":::".count)
        }
        return raw
    }

    private static func lookupPredefinedHost(domain: String, predefined: [String: Any]) -> [String]? {
        for (key, value) in predefined where key.caseInsensitiveCompare(domain) == .orderedSame {
            let ips = stringValues(value).filter { (try? IPNetwork.addressBytes($0)) != nil }
            if !ips.isEmpty { return ips }
        }
        return nil
    }

    private static func isFakeIPRange(answers: [String], dns: [String: Any], serverObj: [String: Any]?) -> Bool {
        let range4 = (serverObj?["inet4_range"] as? String)
            ?? ((dns["fakeip"] as? [String: Any])?["inet4_range"] as? String)
            ?? "198.18.0.0/15"
        let range6 = (serverObj?["inet6_range"] as? String)
            ?? ((dns["fakeip"] as? [String: Any])?["inet6_range"] as? String)
            ?? "fc00::/18"
        let net4 = try? IPNetwork(range4)
        let net6 = try? IPNetwork(range6)
        return answers.contains { ans in
            (net4?.contains(ans) == true) || (net6?.contains(ans) == true)
        }
    }

    private static func syntheticFakeIP(for range: String, queryType: String) -> String {
        if queryType == "AAAA" {
            if let net = try? IPNetwork(range), net.bytes.count == 16 {
                var bytes = net.bytes
                bytes[15] = bytes[15] | 0x02
                var addr = in6_addr()
                withUnsafeMutableBytes(of: &addr) { dst in
                    for i in 0..<16 { dst[i] = bytes[i] }
                }
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if inet_ntop(AF_INET6, &addr, &buf, socklen_t(buf.count)) != nil {
                    return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            }
            return "fc00::2"
        } else {
            if let net = try? IPNetwork(range), net.bytes.count == 4 {
                var bytes = net.bytes
                bytes[3] = bytes[3] | 0x02
                return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
            }
            return "198.18.0.2"
        }
    }

    private static func isPrivateIPAddress(_ ip: String) -> Bool {
        let privateCIDRs = [
            "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
            "127.0.0.0/8", "169.254.0.0/16", "100.64.0.0/10",
            "0.0.0.0/8", "224.0.0.0/4",
            "::1/128", "::/128", "fc00::/7", "fe80::/10", "ff00::/8"
        ]
        for cidr in privateCIDRs {
            if let net = try? IPNetwork(cidr), net.contains(ip) {
                return true
            }
        }
        return false
    }

    private static func portRangeContains(_ rawRange: String, port: UInt16) -> Bool {
        let trimmed = rawRange.trimmingCharacters(in: .whitespacesAndNewlines)
        let sep: Character = trimmed.contains(":") ? ":" : "-"
        let parts = trimmed.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return false }
        let start = parts[0].isEmpty ? 0 : Int(parts[0])
        let end = parts[1].isEmpty ? 65535 : Int(parts[1])
        guard let s = start, let e = end, s <= e else { return false }
        return Int(port) >= s && Int(port) <= e
    }

    private static func regexMatches(pattern: String, candidate: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return false
        }
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        return regex.firstMatch(in: candidate, options: [], range: range) != nil
    }

    private static func normalizedProcessName(_ name: String?, processPath: String?) -> String? {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let path = processPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            let last = URL(fileURLWithPath: path).lastPathComponent
            return last.isEmpty ? nil : last
        }
        return nil
    }

    private static func normalizeHost(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasSuffix(".") {
            s.removeLast()
        }
        return s
    }

    nonisolated private static func stripZoneID(_ raw: String) -> String {
        if let pct = raw.firstIndex(of: "%") {
            return String(raw[..<pct])
        }
        return raw
    }

    private static func stringValues(_ value: Any?) -> [String] {
        if let arr = value as? [String] { return arr }
        if let arr = value as? [Any] { return arr.compactMap { $0 as? String } }
        if let s = value as? String { return [s] }
        return []
    }

    private static func intValues(_ value: Any?) -> [Int] {
        if let arr = value as? [Int] { return arr }
        if let arr = value as? [Any] { return arr.compactMap { $0 as? Int ?? ($0 as? NSNumber)?.intValue } }
        if let i = value as? Int { return [i] }
        if let n = value as? NSNumber { return [n.intValue] }
        return []
    }

    private static func stringOrIntValues(_ value: Any?) -> [String] {
        if let arr = value as? [Any] {
            return arr.compactMap { item in
                if let s = item as? String { return s }
                if let n = item as? NSNumber { return n.stringValue }
                return nil
            }
        }
        if let s = value as? String { return [s] }
        if let n = value as? NSNumber { return [n.stringValue] }
        return []
    }
}
