import Foundation
import TidewayCore
import TidewayNativeTransport
import TidewayNativeUI

struct TidewayConnectionRuleMetadata: Equatable, Sendable {
    let domain: String
    let destination: String
    let processPath: String?
    let executableName: String?
    let appBundlePath: String?

    init(
        domain: String,
        destination: String,
        processPath: String? = nil,
        executableName: String? = nil,
        appBundlePath: String? = nil
    ) {
        self.domain = domain
        self.destination = destination
        self.processPath = processPath
        self.executableName = executableName
        self.appBundlePath = appBundlePath
    }

    @MainActor
    init(connection: NativeAPIConnection, identity: NativeProcessIdentity) {
        self.domain = connection.domain
        self.destination = connection.destination
        self.processPath = connection.processPath
        self.executableName = identity.executableName
        self.appBundlePath = identity.appBundlePath
    }
}

struct TidewayQuickRuleCandidate: Identifiable, Equatable, Sendable {
    var id: String { "\(kind.rawValue):\(matchValue)" }
    let kind: TidewayRuleKind
    let matchValue: String
    let menuTitle: String
    let buttonLabel: String
}

enum TidewayQuickRuleOutcome: Equatable, Sendable {
    case applied(hotReloaded: Bool)
    case duplicate(existingIndex: Int)
    case failed(String)
}

enum TidewayConnectionQuickRuleBuilder {
    private static let multiLabelPublicSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "net.uk",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn",
        "com.tw", "org.tw", "net.tw", "edu.tw", "gov.tw",
        "com.hk", "org.hk", "net.hk", "edu.hk", "gov.hk",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp",
        "co.kr", "ne.kr", "or.kr", "go.kr",
        "com.au", "net.au", "org.au", "edu.au", "gov.au",
        "com.br", "net.br", "org.br",
        "com.sg", "org.sg", "net.sg",
        "com.my", "org.my", "net.my"
    ]

    static func extractDestinationIP(from destination: String) -> String? {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var hostCandidate = trimmed
        if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
            hostCandidate = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
        } else {
            let colonCount = trimmed.filter { $0 == ":" }.count
            if colonCount == 1, let colonIdx = trimmed.lastIndex(of: ":") {
                let before = String(trimmed[..<colonIdx])
                let after = String(trimmed[trimmed.index(after: colonIdx)...])
                if UInt16(after) != nil {
                    hostCandidate = before
                }
            }
        }

        if let zoneIdx = hostCandidate.firstIndex(of: "%") {
            hostCandidate = String(hostCandidate[..<zoneIdx])
        }
        hostCandidate = hostCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostCandidate.isEmpty, (try? IPNetwork.addressBytes(hostCandidate)) != nil else {
            return nil
        }
        return hostCandidate
    }

    static func buildIPCIDR(from destination: String) -> String? {
        guard let ip = extractDestinationIP(from: destination),
              let bytes = try? IPNetwork.addressBytes(ip) else {
            return nil
        }
        if bytes.count == 4 {
            return "\(ip)/32"
        }
        if bytes.count == 16 {
            return "\(ip)/128"
        }
        return nil
    }

    static func extractExactDomain(from rawDomain: String) -> String? {
        var trimmed = rawDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while trimmed.hasSuffix(".") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0 == "/" || $0 == ":" }),
              (try? IPNetwork.addressBytes(trimmed)) == nil else {
            return nil
        }
        return trimmed
    }

    static func extractDomainSuffix(from rawDomain: String) -> String? {
        guard let domain = extractExactDomain(from: rawDomain) else { return nil }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: true).map(String.init)
        guard labels.count >= 2 else { return domain }
        if labels.count >= 3 {
            let lastTwo = "\(labels[labels.count - 2]).\(labels[labels.count - 1])"
            if multiLabelPublicSuffixes.contains(lastTwo) {
                return "\(labels[labels.count - 3]).\(lastTwo)"
            }
        }
        return "\(labels[labels.count - 2]).\(labels[labels.count - 1])"
    }

    static func extractProcessNameMatch(
        executableName: String?,
        appBundlePath: String?,
        processPath: String?
    ) -> String? {
        if let bundle = appBundlePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundle.isEmpty,
           bundle.hasPrefix("/"),
           bundle.contains(where: { $0 != "/" }) {
            return bundle.hasSuffix("/") ? bundle : bundle + "/"
        }
        if let exe = executableName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exe.isEmpty,
           !exe.contains("/") {
            return exe
        }
        if let path = extractProcessPathMatch(processPath: processPath) {
            let last = URL(fileURLWithPath: path).lastPathComponent
            return last.isEmpty ? nil : last
        }
        return nil
    }

    static func extractProcessPathMatch(processPath: String?) -> String? {
        guard let raw = processPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.hasPrefix("/"),
              raw.contains(where: { $0 != "/" }),
              !raw.contains(where: { $0.isNewline }),
              !raw.utf8.contains(0) else {
            return nil
        }
        return raw
    }

    static func availableQuickActions(for metadata: TidewayConnectionRuleMetadata) -> [TidewayQuickRuleCandidate] {
        var candidates: [TidewayQuickRuleCandidate] = []
        if let suffix = extractDomainSuffix(from: metadata.domain) {
            candidates.append(
                TidewayQuickRuleCandidate(
                    kind: .domainSuffix,
                    matchValue: suffix,
                    menuTitle: "網域後綴 (DOMAIN-SUFFIX: \(suffix))",
                    buttonLabel: "DOMAIN-SUFFIX: \(suffix)"
                )
            )
        }
        if let exact = extractExactDomain(from: metadata.domain) {
            candidates.append(
                TidewayQuickRuleCandidate(
                    kind: .domain,
                    matchValue: exact,
                    menuTitle: "完整網域 (DOMAIN: \(exact))",
                    buttonLabel: "DOMAIN: \(exact)"
                )
            )
        }
        if let cidr = buildIPCIDR(from: metadata.destination) {
            candidates.append(
                TidewayQuickRuleCandidate(
                    kind: .ipCIDR,
                    matchValue: cidr,
                    menuTitle: "IP 網段 (IP-CIDR: \(cidr))",
                    buttonLabel: "IP-CIDR: \(cidr)"
                )
            )
        }
        if let procName = extractProcessNameMatch(
            executableName: metadata.executableName,
            appBundlePath: metadata.appBundlePath,
            processPath: metadata.processPath
        ) {
            candidates.append(
                TidewayQuickRuleCandidate(
                    kind: .processName,
                    matchValue: procName,
                    menuTitle: "程式名稱 (PROCESS-NAME: \(procName))",
                    buttonLabel: "PROCESS-NAME: \(procName)"
                )
            )
        }
        if let procPath = extractProcessPathMatch(processPath: metadata.processPath) {
            candidates.append(
                TidewayQuickRuleCandidate(
                    kind: .processPath,
                    matchValue: procPath,
                    menuTitle: "程式路徑 (PROCESS-PATH: \(procPath))",
                    buttonLabel: "PROCESS-PATH: \(procPath)"
                )
            )
        }
        return candidates
    }

    static func makeRuleDraft(
        kind: TidewayRuleKind,
        matchValue: String,
        targetPolicy: String
    ) -> TidewayRuleDraft {
        let trimmedTarget = targetPolicy.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTarget = trimmedTarget.isEmpty ? "Proxy" : trimmedTarget
        let trimmedMatch = matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var draft = TidewayRuleDraft()
        draft.kind = kind
        draft.matchValue = trimmedMatch
        if !trimmedMatch.isEmpty, (kind == .processName || kind == .processPath) {
            draft.explicitMatchItems = [trimmedMatch]
        }
        draft.targetPolicy = effectiveTarget
        draft.actionKind = effectiveTarget.uppercased() == "REJECT" ? "reject" : "route"
        return draft
    }

    @MainActor
    static func makeSingBoxRuleDictionary(
        kind: TidewayRuleKind,
        matchValue: String,
        targetPolicy: String
    ) throws -> [String: Any] {
        let draft = makeRuleDraft(kind: kind, matchValue: matchValue, targetPolicy: targetPolicy)
        return try TidewayCSTModel.compileRuleDictionary(from: draft)
    }
}
