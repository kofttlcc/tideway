import Darwin
import Foundation

public enum TidewaySubscriptionFormatKind: String, Codable, Equatable, Sendable {
    case singBoxJSON = "sing-box-json"
    case tidewayConf = "tideway-conf"
    case clashYAML = "clash-yaml"
    case uriList = "uri-list"
    case base64URIList = "base64-uri-list"

    public var displayName: String {
        switch self {
        case .singBoxJSON: return "sing-box JSON"
        case .tidewayConf: return "Tideway .conf"
        case .clashYAML: return "Clash YAML"
        case .uriList: return "分享連結清單"
        case .base64URIList: return "Base64 訂閱"
        }
    }
}

public struct TidewaySubscriptionUserinfo: Codable, Equatable, Sendable {
    public var upload: UInt64
    public var download: UInt64
    public var total: UInt64
    public var expire: Int64?

    public init(upload: UInt64 = 0, download: UInt64 = 0, total: UInt64 = 0, expire: Int64? = nil) {
        self.upload = upload
        self.download = download
        self.total = total
        self.expire = expire
    }

    public var usedBytes: UInt64 {
        upload > UInt64.max - download ? UInt64.max : upload + download
    }

    public var isUnlimitedTraffic: Bool {
        total == 0
    }

    public var usedFraction: Double? {
        guard total > 0 else { return nil }
        return min(1.0, max(0.0, Double(usedBytes) / Double(total)))
    }

    public var expireDate: Date? {
        guard let expire, expire > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(expire))
    }

    public func isExpired(relativeTo now: Date = Date()) -> Bool {
        guard let expireDate else { return false }
        return expireDate <= now
    }

    public func remainingDays(relativeTo now: Date = Date()) -> Int? {
        guard let expireDate else { return nil }
        let seconds = expireDate.timeIntervalSince(now)
        if seconds <= 0 {
            return 0
        }
        return Int(floor(seconds / 86_400.0))
    }
}

public struct TidewayParsedNodeToken: Equatable, Sendable {
    public let tag: String
    public let type: String
    public let isEndpoint: Bool
    public let jsonToken: Data

    public init(tag: String, type: String, isEndpoint: Bool, jsonToken: Data) {
        self.tag = tag
        self.type = type
        self.isEndpoint = isEndpoint
        self.jsonToken = jsonToken
    }
}

public struct TidewaySubscriptionParseResult: Equatable, Sendable {
    public let format: TidewaySubscriptionFormatKind
    public let encodedNodesJSON: Data
    public let nodeTokens: [TidewayParsedNodeToken]
    public let nodeCount: Int
    public let excludedCount: Int
    public let warnings: [String]

    public init(
        format: TidewaySubscriptionFormatKind,
        encodedNodesJSON: Data,
        nodeCount: Int,
        excludedCount: Int = 0,
        warnings: [String] = [],
        nodeTokens: [TidewayParsedNodeToken] = []
    ) {
        self.format = format
        self.encodedNodesJSON = encodedNodesJSON
        self.nodeTokens = nodeTokens
        self.nodeCount = nodeCount
        self.excludedCount = excludedCount
        self.warnings = warnings
    }

    public func decodedNodeObjects() throws -> [[String: Any]] {
        guard let parsed = try JSONSerialization.jsonObject(with: encodedNodesJSON) as? [[String: Any]] else {
            throw TidewayError.invalid("訂閱解析結果格式錯誤")
        }
        return parsed
    }
}

public enum TidewaySubscriptionImporter {
    public static let maxPayloadBytes = 16 * 1024 * 1024

    private static let ignoredOutboundTypes: Set<String> = [
        "direct", "block", "dns", "selector", "urltest", "fallback"
    ]

    private static let supportedSchemePrefixes: [String] = [
        "vless://", "vmess://", "trojan://", "ss://",
        "hy2://", "hysteria2://", "tuic://", "anytls://",
        "wireguard://", "socks://", "socks5://", "socks4://", "socks4a://"
    ]

    private static let supportedUTLSFingerprints: Set<String> = [
        "chrome", "chrome_psk", "chrome_psk_shuffle", "chrome_padding_psk_shuffle",
        "chrome_pq", "chrome_pq_psk", "firefox", "edge", "safari",
        "360", "qq", "ios", "android", "random", "randomized"
    ]

    private static let validVMessCiphers: Set<String> = [
        "auto", "none", "zero", "aes-128-cfb", "aes-128-gcm", "chacha20-poly1305"
    ]

    // MARK: - Subscription-Userinfo & Filtering Helpers

    public static func extractUserinfo(fromHeaders headers: [String: String]) -> TidewaySubscriptionUserinfo? {
        guard let raw = headers.first(where: { $0.key.lowercased() == "subscription-userinfo" })?.value else {
            return nil
        }
        return parseUserinfoHeader(raw)
    }

    public static func parseUserinfoHeader(_ rawHeader: String?) -> TidewaySubscriptionUserinfo? {
        guard let rawHeader else { return nil }
        let trimmed = rawHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var upload: UInt64 = 0
        var download: UInt64 = 0
        var total: UInt64 = 0
        var expire: Int64? = nil
        var foundAny = false

        let segments = trimmed.split(whereSeparator: { $0 == ";" || $0 == "," })
        for rawSeg in segments {
            let seg = rawSeg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eqIdx = seg.firstIndex(of: "=") else { continue }
            let key = seg[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let valStr = seg[seg.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !valStr.isEmpty else { continue }

            switch key {
            case "upload":
                if let v = UInt64(valStr) {
                    upload = v
                    foundAny = true
                }
            case "download":
                if let v = UInt64(valStr) {
                    download = v
                    foundAny = true
                }
            case "total":
                if let v = UInt64(valStr) {
                    total = v
                    foundAny = true
                }
            case "expire":
                if let v = Int64(valStr), v >= 0 {
                    expire = v
                    foundAny = true
                }
            default:
                continue
            }
        }

        return foundAny ? TidewaySubscriptionUserinfo(upload: upload, download: download, total: total, expire: expire) : nil
    }

    public static func parseExclusionKeywords(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",，;\r\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func filterNodeObjects(
        _ objects: [[String: Any]],
        excludingKeywords rawKeywords: String
    ) -> (kept: [[String: Any]], excludedCount: Int) {
        let keywords = parseExclusionKeywords(rawKeywords)
        guard !keywords.isEmpty else {
            return (objects, 0)
        }
        var kept: [[String: Any]] = []
        var excluded = 0
        for obj in objects {
            let tag = (obj["tag"] as? String) ?? ""
            if keywords.contains(where: { tag.localizedCaseInsensitiveContains($0) }) {
                excluded += 1
            } else {
                kept.append(obj)
            }
        }
        return (kept, excluded)
    }

    public static func deduplicateTags(
        in objects: [[String: Any]],
        reservedTags: Set<String> = []
    ) -> [[String: Any]] {
        var used = reservedTags
        var result: [[String: Any]] = []
        result.reserveCapacity(objects.count)

        for var obj in objects {
            let baseRaw = ((obj["tag"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let base = baseRaw.isEmpty ? "Node" : baseRaw
            var candidate = base
            if used.contains(candidate) {
                var suffix = 2
                while used.contains("\(base) (\(suffix))") {
                    suffix += 1
                }
                candidate = "\(base) (\(suffix))"
            }
            used.insert(candidate)
            obj["tag"] = candidate
            result.append(obj)
        }
        return result
    }

    // MARK: - Main Sniff & Parse Entrypoint

    public static func parse(
        data: Data,
        sourceName: String? = nil,
        excludeKeywords: String = "",
        reservedTags: Set<String> = []
    ) throws -> TidewaySubscriptionParseResult {
        guard !data.isEmpty else {
            throw TidewayError.invalid("訂閱內容為空")
        }
        guard data.count <= maxPayloadBytes else {
            throw TidewayError.invalid("訂閱內容大小超過 16 MiB 上限")
        }

        var textBytes = data
        if textBytes.count >= 3 && textBytes[0] == 0xEF && textBytes[1] == 0xBB && textBytes[2] == 0xBF {
            textBytes = Data(textBytes.dropFirst(3))
        }
        guard !textBytes.isEmpty else {
            throw TidewayError.invalid("訂閱內容為空")
        }
        guard !textBytes.contains(0), let text = String(data: textBytes, encoding: .utf8) else {
            throw TidewayError.invalid("訂閱內容不是有效的 UTF-8 文字")
        }
        if looksLikeHTMLOrXML(text) {
            throw TidewayError.invalid("偵測到 HTML 或 XML 網頁內容（可能是伺服器錯誤頁或驗證頁），已拒絕匯入")
        }

        return try parseDecodedText(
            text,
            rawBytes: textBytes,
            sourceName: sourceName,
            excludeKeywords: excludeKeywords,
            reservedTags: reservedTags,
            allowBase64Decode: true
        )
    }

    private static func finalizeParsedNodes(
        _ rawNodes: [[String: Any]],
        format: TidewaySubscriptionFormatKind,
        warnings: [String],
        excludeKeywords: String,
        reservedTags: Set<String>
    ) throws -> TidewaySubscriptionParseResult {
        let filtered = filterNodeObjects(rawNodes, excludingKeywords: excludeKeywords)
        guard !filtered.kept.isEmpty else {
            if filtered.excludedCount > 0 {
                throw TidewayError.invalid("過濾後沒有符合的節點（原本 \(rawNodes.count) 個節點已被排除關鍵字過濾）")
            }
            throw TidewayError.invalid("未從訂閱來源解析出支援的代理節點")
        }
        let deduped = deduplicateTags(in: filtered.kept, reservedTags: reservedTags)
        var nodeTokens: [TidewayParsedNodeToken] = []
        nodeTokens.reserveCapacity(deduped.count)
        var encodedArray = Data([91]) // '['
        for (idx, node) in deduped.enumerated() {
            let tokenData = try JSONSerialization.data(
                withJSONObject: node,
                options: [.sortedKeys, .withoutEscapingSlashes]
            )
            if idx > 0 { encodedArray.append(44) }
            encodedArray.append(tokenData)
            let tag = (node["tag"] as? String) ?? ""
            let type = (node["type"] as? String) ?? ""
            nodeTokens.append(TidewayParsedNodeToken(
                tag: tag,
                type: type,
                isEndpoint: type == "wireguard",
                jsonToken: tokenData
            ))
        }
        encodedArray.append(93) // ']'
        return TidewaySubscriptionParseResult(
            format: format,
            encodedNodesJSON: encodedArray,
            nodeCount: deduped.count,
            excludedCount: filtered.excludedCount,
            warnings: warnings,
            nodeTokens: nodeTokens
        )
    }

    private static func parseDecodedText(
        _ text: String,
        rawBytes: Data,
        sourceName: String?,
        excludeKeywords: String,
        reservedTags: Set<String>,
        allowBase64Decode: Bool
    ) throws -> TidewaySubscriptionParseResult {
        let normalizedText: String
        let normalizedBytes: Data
        if text.hasPrefix("\u{FEFF}") {
            normalizedText = String(text.dropFirst())
            let bom = Data([0xEF, 0xBB, 0xBF])
            normalizedBytes = rawBytes.starts(with: bom) ? Data(rawBytes.dropFirst(3)) : Data(normalizedText.utf8)
        } else {
            normalizedText = text
            normalizedBytes = rawBytes
        }

        // 1. Try sing-box JSON / JSONC (excluding Tideway .conf [Section] headers)
        let jsonPeek = stripLeadingJSONCCommentsAndWhitespace(normalizedText)
        let looksLikeJSON = jsonPeek.hasPrefix("{")
            || (jsonPeek.hasPrefix("[") && !startsWithTidewaySectionHeader(jsonPeek))
        if looksLikeJSON {
            if let jsonData = try? JSONCDocument(normalizedBytes).jsonData(),
               let parsed = try? JSONSerialization.jsonObject(with: jsonData) {
                let extracted = extractSingBoxNodes(from: parsed)
                guard !extracted.isEmpty else {
                    throw TidewayError.invalid("sing-box JSON 設定中未包含任何代理節點或 WireGuard 端點")
                }
                return try finalizeParsedNodes(
                    extracted,
                    format: .singBoxJSON,
                    warnings: [],
                    excludeKeywords: excludeKeywords,
                    reservedTags: reservedTags
                )
            }
            throw TidewayError.invalid("sing-box JSON/JSONC 語法無效，無法解析訂閱")
        }

        let lines = normalizedText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 2. Check if text contains direct share-link URI lines
        let uriCandidates = extractURILines(from: lines)
        if !uriCandidates.isEmpty {
            let parsed = try parseURILines(uriCandidates)
            return try finalizeParsedNodes(
                parsed.nodes,
                format: .uriList,
                warnings: parsed.warnings,
                excludeKeywords: excludeKeywords,
                reservedTags: reservedTags
            )
        }

        // 3. Check if text is Clash / Mihomo YAML containing `proxies:`
        let rawLines = normalizedText.components(separatedBy: .newlines)
        if containsClashProxiesKey(rawLines) {
            let parsed = try parseClashYAMLProxies(lines: rawLines)
            return try finalizeParsedNodes(
                parsed.nodes,
                format: .clashYAML,
                warnings: parsed.warnings,
                excludeKeywords: excludeKeywords,
                reservedTags: reservedTags
            )
        }

        // 4. Try Base64 subscription decoding
        if allowBase64Decode, let decodedData = decodeTolerantBase64Subscription(normalizedText) {
            guard !decodedData.contains(0), let decodedText = String(data: decodedData, encoding: .utf8) else {
                throw TidewayError.invalid("Base64 訂閱解碼後不是有效的 UTF-8 文字")
            }
            if looksLikeHTMLOrXML(decodedText) {
                throw TidewayError.invalid("Base64 解碼後為 HTML 或 XML 網頁內容，已拒絕匯入")
            }
            let inner = try parseDecodedText(
                decodedText,
                rawBytes: decodedData,
                sourceName: sourceName,
                excludeKeywords: excludeKeywords,
                reservedTags: reservedTags,
                allowBase64Decode: false
            )
            let finalFormat: TidewaySubscriptionFormatKind = inner.format == .uriList ? .base64URIList : inner.format
            return TidewaySubscriptionParseResult(
                format: finalFormat,
                encodedNodesJSON: inner.encodedNodesJSON,
                nodeCount: inner.nodeCount,
                excludedCount: inner.excludedCount,
                warnings: inner.warnings,
                nodeTokens: inner.nodeTokens
            )
        }

        // 5. Fallback to Tideway .conf / [Proxy] INI format
        if looksLikeTidewayConf(lines) {
            let hasSection = lines.contains { isTidewaySectionHeaderLine($0) }
            let preparedTidewayText = hasSection ? normalizedText : "[Proxy]\n" + normalizedText
            let tidewayDoc = try TidewayDocument(preparedTidewayText, source: sourceName ?? "subscription")
            let converted = try TidewayImport.convert(tidewayDoc)
            let root = try converted.jsonObject()
            let extracted = extractSingBoxNodes(from: root)
            guard !extracted.isEmpty else {
                throw TidewayError.invalid("Tideway 設定檔中未包含支援的代理節點")
            }
            return try finalizeParsedNodes(
                extracted,
                format: .tidewayConf,
                warnings: [],
                excludeKeywords: excludeKeywords,
                reservedTags: reservedTags
            )
        }

        throw TidewayError.invalid("無法辨識訂閱內容格式，或內容中未包含支援的代理節點（支援分享連結、Base64、Clash YAML proxies:、sing-box JSON 與 Tideway .conf）")
    }

    private static func extractSingBoxNodes(from parsed: Any) -> [[String: Any]] {
        var results: [[String: Any]] = []
        if let root = parsed as? [String: Any] {
            for item in (root["outbounds"] as? [[String: Any]] ?? []) {
                let type = (item["type"] as? String) ?? ""
                let tag = (item["tag"] as? String) ?? ""
                if !type.isEmpty && !tag.isEmpty && !ignoredOutboundTypes.contains(type) {
                    results.append(item)
                }
            }
            for item in (root["endpoints"] as? [[String: Any]] ?? []) {
                let type = (item["type"] as? String) ?? ""
                let tag = (item["tag"] as? String) ?? ""
                if type == "wireguard" && !tag.isEmpty {
                    results.append(item)
                }
            }
        } else if let array = parsed as? [[String: Any]] {
            for item in array {
                let type = (item["type"] as? String) ?? ""
                let tag = (item["tag"] as? String) ?? ""
                if !type.isEmpty && !tag.isEmpty && !ignoredOutboundTypes.contains(type) {
                    results.append(item)
                }
            }
        }
        return results
    }

    private static func looksLikeTidewayConf(_ lines: [String]) -> Bool {
        let nonComment = lines.filter { !$0.hasPrefix("#") && !$0.hasPrefix("//") && !$0.hasPrefix(";") }
        if nonComment.contains(where: { isTidewaySectionHeaderLine($0) }) {
            return true
        }
        return nonComment.contains { line in
            guard let eq = line.firstIndex(of: "=") else { return false }
            let lhs = line[..<eq].trimmingCharacters(in: .whitespaces)
            let rhs = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            return !lhs.isEmpty && rhs.contains(",")
        }
    }

    private static func startsWithTidewaySectionHeader(_ textAfterJSONCTrivia: String) -> Bool {
        let firstLine: Substring
        if let nl = textAfterJSONCTrivia.firstIndex(where: \.isNewline) {
            firstLine = textAfterJSONCTrivia[..<nl]
        } else {
            firstLine = textAfterJSONCTrivia[...]
        }
        return isTidewaySectionHeaderLine(String(firstLine))
    }

    private static func isTidewaySectionHeaderLine(_ rawLine: String) -> Bool {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[") else { return false }
        guard let stripped = try? TidewayLexer.withoutComment(trimmed),
              stripped.count >= 3,
              stripped.hasPrefix("["),
              stripped.hasSuffix("]") else {
            return false
        }
        let inner = stripped.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return false }
        if inner == "true" || inner == "false" || inner == "null" {
            return false
        }
        if inner.contains(where: { "{}[]\"':,".contains($0) }) {
            return false
        }
        let isNumericOnly = inner.allSatisfy { ch in
            ch.isASCII && (ch.isNumber || ch == "-" || ch == "+" || ch == "." || ch == "e" || ch == "E")
        }
        return !isNumericOnly
    }

    // MARK: - Tolerant Base64 Decoding

    static func decodeTolerantBase64Subscription(_ raw: String) -> Data? {
        let compact = String(raw.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        guard !compact.isEmpty else { return nil }
        let normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        // Validate Base64 characters and padding placement
        var seenPad = false
        var padCount = 0
        for scalar in normalized.unicodeScalars {
            let v = scalar.value
            let isBase64Char = (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || v == 43 || v == 47
            if isBase64Char {
                if seenPad { return nil }
            } else if v == 61 {
                seenPad = true
                padCount += 1
                if padCount > 2 { return nil }
            } else {
                return nil
            }
        }
        return decodeBase64Tolerant(normalized)
    }

    private static func decodeBase64Tolerant(_ raw: String) -> Data? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem == 1 { return nil }
        if rem > 0 {
            s += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: s)
    }

    // MARK: - URI List & Individual Scheme Parsers

    private static func extractURILines(from lines: [String]) -> [String] {
        var result: [String] = []
        for line in lines {
            if line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let lower = line.lowercased()
            if supportedSchemePrefixes.contains(where: { lower.hasPrefix($0) }) || lower.hasPrefix("ssr://") {
                result.append(line)
            }
        }
        return result
    }

    private static func parseURILines(_ lines: [String]) throws -> (nodes: [[String: Any]], warnings: [String]) {
        var nodes: [[String: Any]] = []
        var warnings: [String] = []
        var firstError: Error?

        for (index, line) in lines.enumerated() {
            do {
                let node = try parseSingleURI(line)
                nodes.append(node)
            } catch {
                if firstError == nil { firstError = error }
                warnings.append("第 \(index + 1) 條連結略過：\(error.localizedDescription)")
            }
        }

        if nodes.isEmpty {
            throw firstError ?? TidewayError.invalid("未解析出任何有效的分享連結節點")
        }
        return (nodes, warnings)
    }

    private struct ParsedURI {
        let scheme: String
        let userinfoRaw: String?
        let host: String
        let port: Int?
        let path: String
        let queryItems: [(key: String, value: String)]
        let fragment: String

        func queryValue(_ names: String...) -> String? {
            for name in names {
                if let match = queryItems.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame }) {
                    return match.value
                }
            }
            return nil
        }
    }

    private static func splitRawURI(_ rawURI: String) throws -> ParsedURI {
        let trimmed = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let schemeSep = trimmed.range(of: "://") else {
            throw TidewayError.invalid("無效的節點 URI 格式")
        }
        let scheme = String(trimmed[..<schemeSep.lowerBound]).lowercased()
        let afterScheme = String(trimmed[schemeSep.upperBound...])

        let beforeFragment: String
        let fragment: String
        if let hashIdx = afterScheme.firstIndex(of: "#") {
            beforeFragment = String(afterScheme[..<hashIdx])
            let rawFrag = String(afterScheme[afterScheme.index(after: hashIdx)...])
            fragment = (rawFrag.removingPercentEncoding ?? rawFrag).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            beforeFragment = afterScheme
            fragment = ""
        }

        let authorityAndPath: String
        let rawQuery: String
        if let qIdx = beforeFragment.firstIndex(of: "?") {
            authorityAndPath = String(beforeFragment[..<qIdx])
            rawQuery = String(beforeFragment[beforeFragment.index(after: qIdx)...])
        } else {
            authorityAndPath = beforeFragment
            rawQuery = ""
        }

        let userinfoRaw: String?
        let hostPortAndPath: String
        if let atIdx = authorityAndPath.lastIndex(of: "@") {
            userinfoRaw = String(authorityAndPath[..<atIdx])
            hostPortAndPath = String(authorityAndPath[authorityAndPath.index(after: atIdx)...])
        } else {
            userinfoRaw = nil
            hostPortAndPath = authorityAndPath
        }

        let hostPortPart: String
        let pathPart: String
        if let slashIdx = hostPortAndPath.firstIndex(of: "/") {
            hostPortPart = String(hostPortAndPath[..<slashIdx])
            pathPart = String(hostPortAndPath[slashIdx...])
        } else {
            hostPortPart = hostPortAndPath
            pathPart = ""
        }

        let (host, port) = try parseHostAndOptionalPort(hostPortPart)

        let queryItems = parseQueryItems(rawQuery)

        return ParsedURI(
            scheme: scheme,
            userinfoRaw: userinfoRaw,
            host: host,
            port: port,
            path: pathPart,
            queryItems: queryItems,
            fragment: fragment
        )
    }

    private static func parseQueryItems(_ rawQuery: String) -> [(key: String, value: String)] {
        var queryItems: [(key: String, value: String)] = []
        guard !rawQuery.isEmpty else { return queryItems }
        for pair in rawQuery.split(separator: "&", omittingEmptySubsequences: true) {
            if let eqIdx = pair.firstIndex(of: "=") {
                let rawK = String(pair[..<eqIdx])
                let rawV = String(pair[pair.index(after: eqIdx)...])
                let k = rawK.removingPercentEncoding ?? rawK
                let v = rawV.removingPercentEncoding ?? rawV
                queryItems.append((k, v))
            } else {
                let k = String(pair).removingPercentEncoding ?? String(pair)
                queryItems.append((k, ""))
            }
        }
        return queryItems
    }

    private static func parseHostAndOptionalPort(_ raw: String) throws -> (String, Int?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TidewayError.invalid("缺少伺服器主機位址")
        }
        if trimmed.hasPrefix("[") {
            guard let closeBracket = trimmed.firstIndex(of: "]") else {
                throw TidewayError.invalid("無效的 IPv6 位址格式：\(trimmed)")
            }
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
            let remainder = String(trimmed[trimmed.index(after: closeBracket)...])
            if remainder.isEmpty {
                return (host, nil)
            }
            guard remainder.hasPrefix(":"),
                  let port = Int(remainder.dropFirst()),
                  (1...65535).contains(port) else {
                throw TidewayError.invalid("無效的伺服器埠號：\(remainder)")
            }
            return (host, port)
        }

        if let colon = trimmed.lastIndex(of: ":") {
            let host = String(trimmed[..<colon])
            let portStr = String(trimmed[trimmed.index(after: colon)...])
            guard !host.isEmpty else {
                throw TidewayError.invalid("缺少伺服器主機位址")
            }
            guard !portStr.isEmpty, let port = Int(portStr), (1...65535).contains(port) else {
                throw TidewayError.invalid("無效的伺服器埠號：\(portStr)")
            }
            return (host, port)
        }
        return (trimmed, nil)
    }

    public static func parseSingleURI(_ rawURI: String) throws -> [String: Any] {
        let trimmed = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.hasPrefix("vmess://") {
            return try parseVMessURI(trimmed)
        }
        if lower.hasPrefix("ss://") {
            return try parseShadowsocksURI(trimmed)
        }
        if lower.hasPrefix("ssr://") {
            throw TidewayError.unsupported("sing-box 1.14 不支援 ShadowsocksR (ssr://) 協定")
        }

        let parsed = try splitRawURI(trimmed)
        switch parsed.scheme {
        case "vless":
            return try buildVLESSFromURI(parsed)
        case "trojan":
            return try buildTrojanFromURI(parsed)
        case "hy2", "hysteria2":
            return try buildHysteria2FromURI(parsed)
        case "tuic":
            return try buildTUICFromURI(parsed)
        case "anytls":
            return try buildAnyTLSFromURI(parsed)
        case "wireguard":
            return try buildWireGuardFromURI(parsed)
        case "socks", "socks5", "socks4", "socks4a":
            return try buildSOCKSFromURI(parsed)
        default:
            throw TidewayError.unsupported("不支援的分享連結協定：\(parsed.scheme)://")
        }
    }

    // MARK: - VLESS URI

    private static func buildVLESSFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("VLESS 連結缺少埠號")
        }
        let rawUUID = (parsed.userinfoRaw ?? "").removingPercentEncoding ?? (parsed.userinfoRaw ?? "")
        let uuid = rawUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: uuid) != nil else {
            throw TidewayError.invalid("VLESS 缺少有效的 UUID")
        }
        if let enc = parsed.queryValue("encryption")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !enc.isEmpty, enc != "none" {
            throw TidewayError.unsupported("VLESS 不支援的加密參數：\(enc)")
        }

        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "vless",
            "tag": tag,
            "server": parsed.host,
            "server_port": port,
            "uuid": uuid
        ]

        if let flow = normalizedVLESSFlow(parsed.queryValue("flow")) {
            obj["flow"] = flow
        }
        if let pe = parsed.queryValue("packetEncoding", "packet_encoding", "packet-encoding")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pe.isEmpty {
            obj["packet_encoding"] = pe
        }

        let security = (parsed.queryValue("security") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pbk = parsed.queryValue("pbk")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sid = try normalizedRealityShortID(parsed.queryValue("sid"))
        let sni = parsed.queryValue("sni", "peer")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fp = parsed.queryValue("fp")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let alpn = parseALPNList(parsed.queryValue("alpn"))
        let insecure = parseBoolToken(parsed.queryValue("allowInsecure", "insecure")) ?? false

        if security == "reality" || !pbk.isEmpty {
            guard !pbk.isEmpty else {
                throw TidewayError.invalid("VLESS Reality 連結缺少 pbk 公鑰")
            }
            var tls: [String: Any] = [
                "enabled": true,
                "server_name": sni.isEmpty ? parsed.host : sni,
                "utls": [
                    "enabled": true,
                    "fingerprint": normalizedUTLSFingerprint(fp) ?? "chrome"
                ],
                "reality": {
                    var r: [String: Any] = ["enabled": true, "public_key": pbk]
                    if let sid { r["short_id"] = sid }
                    return r
                }()
            ]
            if !alpn.isEmpty { tls["alpn"] = alpn }
            if insecure { tls["insecure"] = true }
            obj["tls"] = tls
        } else if security == "tls" || (security != "none" && (!sni.isEmpty || !alpn.isEmpty || !fp.isEmpty || insecure)) {
            if let tls = buildStandardTLS(serverName: sni, insecure: insecure, disableSNI: false, alpn: alpn, fingerprint: fp, pinSHA256: nil, forceEnable: true) {
                obj["tls"] = tls
            }
        }

        if let transport = buildTransportFromParams(
            network: parsed.queryValue("type"),
            headerType: parsed.queryValue("headerType"),
            host: parsed.queryValue("host"),
            path: parsed.queryValue("path"),
            serviceName: parsed.queryValue("serviceName")
        ) {
            obj["transport"] = transport
        }

        return obj
    }

    // MARK: - VMess URI (v2rayN Base64 JSON + AEAD URI)

    private static func parseVMessURI(_ rawURI: String) throws -> [String: Any] {
        let payload = String(rawURI.dropFirst("vmess://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.contains("@") {
            let parsed = try splitRawURI(rawURI)
            guard let port = parsed.port else {
                throw TidewayError.invalid("VMess 連結缺少埠號")
            }
            let uuid = ((parsed.userinfoRaw ?? "").removingPercentEncoding ?? (parsed.userinfoRaw ?? ""))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard UUID(uuidString: uuid) != nil else {
                throw TidewayError.invalid("VMess 缺少有效的 UUID")
            }
            let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
            var obj: [String: Any] = [
                "type": "vmess",
                "tag": tag,
                "server": parsed.host,
                "server_port": port,
                "uuid": uuid,
                "security": normalizedVMessSecurity(parsed.queryValue("encryption", "scy", "cipher"))
            ]
            if let aidStr = parsed.queryValue("aid", "alterId"), let aid = Int(aidStr), aid > 0 {
                obj["alter_id"] = aid
            } else {
                obj["alter_id"] = 0
            }
            let security = (parsed.queryValue("security") ?? "").lowercased()
            let tlsFlag = parseBoolToken(parsed.queryValue("tls")) ?? (security == "tls")
            if tlsFlag {
                if let tls = buildStandardTLS(
                    serverName: parsed.queryValue("sni", "peer"),
                    insecure: parseBoolToken(parsed.queryValue("allowInsecure", "insecure")) ?? false,
                    disableSNI: false,
                    alpn: parseALPNList(parsed.queryValue("alpn")),
                    fingerprint: parsed.queryValue("fp"),
                    pinSHA256: nil,
                    forceEnable: true
                ) {
                    obj["tls"] = tls
                }
            }
            if let transport = buildTransportFromParams(
                network: parsed.queryValue("type", "net"),
                headerType: parsed.queryValue("headerType"),
                host: parsed.queryValue("host"),
                path: parsed.queryValue("path"),
                serviceName: parsed.queryValue("serviceName")
            ) {
                obj["transport"] = transport
            }
            return obj
        }

        let base64Body: String
        let fragmentOverride: String?
        if let hashIdx = payload.firstIndex(of: "#") {
            base64Body = String(payload[..<hashIdx])
            let rawFrag = String(payload[payload.index(after: hashIdx)...])
            let decodedFrag = (rawFrag.removingPercentEncoding ?? rawFrag).trimmingCharacters(in: .whitespacesAndNewlines)
            fragmentOverride = decodedFrag.isEmpty ? nil : decodedFrag
        } else {
            base64Body = payload
            fragmentOverride = nil
        }

        guard let jsonBytes = decodeBase64Tolerant(base64Body),
              let dict = try? JSONSerialization.jsonObject(with: jsonBytes) as? [String: Any] else {
            throw TidewayError.invalid("VMess Base64 JSON 內容無效")
        }

        let server = stringValue(dict["add"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !server.isEmpty else {
            throw TidewayError.invalid("VMess 缺少伺服器位址 (add)")
        }
        guard let port = intValue(dict["port"]), (1...65535).contains(port) else {
            throw TidewayError.invalid("VMess 缺少有效埠號 (port)")
        }
        let uuid = (stringValue(dict["id"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: uuid) != nil else {
            throw TidewayError.invalid("VMess 缺少有效的 UUID (id)")
        }

        let ps = (stringValue(dict["ps"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = fragmentOverride ?? (ps.isEmpty ? "\(server):\(port)" : ps)
        let aid = intValue(dict["aid"]) ?? 0
        let scy = normalizedVMessSecurity(stringValue(dict["scy"]) ?? stringValue(dict["cipher"]))

        var obj: [String: Any] = [
            "type": "vmess",
            "tag": tag,
            "server": server,
            "server_port": port,
            "uuid": uuid,
            "security": scy,
            "alter_id": max(0, aid)
        ]

        let rawHost = stringValue(dict["host"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawPath = stringValue(dict["path"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawNet = stringValue(dict["net"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawType = stringValue(dict["type"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let tlsVal = stringValue(dict["tls"])?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let tlsEnabled = (dict["tls"] as? Bool) == true || tlsVal == "tls" || tlsVal == "1" || tlsVal == "true"
        if tlsEnabled {
            let sniRaw = stringValue(dict["sni"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effectiveSNI: String? = !sniRaw.isEmpty ? sniRaw : (!rawHost.isEmpty && !rawHost.contains(",") ? rawHost : nil)
            let insecure = (dict["allowInsecure"] as? Bool) == true
                || (dict["skip-cert-verify"] as? Bool) == true
                || parseBoolToken(stringValue(dict["allowInsecure"]) ?? stringValue(dict["skip-cert-verify"])) == true
            let alpn = (dict["alpn"] as? [String]) ?? parseALPNList(stringValue(dict["alpn"]))
            let fp = stringValue(dict["fp"])
            if let tls = buildStandardTLS(
                serverName: effectiveSNI,
                insecure: insecure,
                disableSNI: false,
                alpn: alpn,
                fingerprint: fp,
                pinSHA256: nil,
                forceEnable: true
            ) {
                obj["tls"] = tls
            }
        }

        if let transport = buildTransportFromParams(
            network: rawNet,
            headerType: rawType,
            host: rawHost,
            path: rawPath,
            serviceName: rawNet.lowercased() == "grpc" ? rawPath : nil
        ) {
            obj["transport"] = transport
        }

        return obj
    }

    // MARK: - Trojan URI

    private static func buildTrojanFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("Trojan 連結缺少埠號")
        }
        let rawPassword = (parsed.userinfoRaw ?? "").removingPercentEncoding ?? (parsed.userinfoRaw ?? "")
        guard !rawPassword.isEmpty else {
            throw TidewayError.invalid("Trojan 連結缺少密碼")
        }
        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "trojan",
            "tag": tag,
            "server": parsed.host,
            "server_port": port,
            "password": rawPassword
        ]

        let security = (parsed.queryValue("security") ?? "tls").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pbk = parsed.queryValue("pbk")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sid = try normalizedRealityShortID(parsed.queryValue("sid"))
        let sni = parsed.queryValue("sni", "peer")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fp = parsed.queryValue("fp")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let alpn = parseALPNList(parsed.queryValue("alpn"))
        let insecure = parseBoolToken(parsed.queryValue("allowInsecure", "insecure")) ?? false

        if security == "reality" || !pbk.isEmpty {
            guard !pbk.isEmpty else {
                throw TidewayError.invalid("Trojan Reality 連結缺少 pbk 公鑰")
            }
            var tls: [String: Any] = [
                "enabled": true,
                "server_name": sni.isEmpty ? parsed.host : sni,
                "utls": [
                    "enabled": true,
                    "fingerprint": normalizedUTLSFingerprint(fp) ?? "chrome"
                ],
                "reality": {
                    var r: [String: Any] = ["enabled": true, "public_key": pbk]
                    if let sid { r["short_id"] = sid }
                    return r
                }()
            ]
            if !alpn.isEmpty { tls["alpn"] = alpn }
            if insecure { tls["insecure"] = true }
            obj["tls"] = tls
        } else if security != "none" {
            if let tls = buildStandardTLS(
                serverName: sni.isEmpty ? parsed.host : sni,
                insecure: insecure,
                disableSNI: false,
                alpn: alpn,
                fingerprint: fp,
                pinSHA256: nil,
                forceEnable: true
            ) {
                obj["tls"] = tls
            }
        }

        if let transport = buildTransportFromParams(
            network: parsed.queryValue("type"),
            headerType: parsed.queryValue("headerType"),
            host: parsed.queryValue("host"),
            path: parsed.queryValue("path"),
            serviceName: parsed.queryValue("serviceName")
        ) {
            obj["transport"] = transport
        }

        return obj
    }

    // MARK: - Shadowsocks URI

    private static func parseShadowsocksURI(_ rawURI: String) throws -> [String: Any] {
        let afterScheme = String(rawURI.dropFirst("ss://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        let beforeFrag: String
        let fragment: String
        if let hashIdx = afterScheme.firstIndex(of: "#") {
            beforeFrag = String(afterScheme[..<hashIdx])
            let rawFrag = String(afterScheme[afterScheme.index(after: hashIdx)...])
            fragment = (rawFrag.removingPercentEncoding ?? rawFrag).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            beforeFrag = afterScheme
            fragment = ""
        }

        let method: String
        let password: String
        let host: String
        let port: Int
        var queryItems: [(key: String, value: String)] = []

        if beforeFrag.contains("@") {
            let parsed = try splitRawURI(rawURI)
            guard let parsedPort = parsed.port else {
                throw TidewayError.invalid("Shadowsocks 連結缺少埠號")
            }
            host = parsed.host
            port = parsedPort
            queryItems = parsed.queryItems

            let rawUser = parsed.userinfoRaw ?? ""
            let decodedUser: String
            if rawUser.contains(":") {
                decodedUser = rawUser.removingPercentEncoding ?? rawUser
            } else if let data = decodeBase64Tolerant(rawUser.removingPercentEncoding ?? rawUser),
                      let text = String(data: data, encoding: .utf8) {
                decodedUser = text
            } else {
                throw TidewayError.invalid("Shadowsocks 使用者驗證欄位格式無效")
            }

            guard let colonIdx = decodedUser.firstIndex(of: ":") else {
                throw TidewayError.invalid("Shadowsocks 缺少 method:password 格式")
            }
            method = String(decodedUser[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            password = String(decodedUser[decodedUser.index(after: colonIdx)...])
        } else {
            // Legacy full-Base64 format: ss://base64(method:password@host:port)[?plugin=...&uot=...]#tag
            let base64Part: String
            let rawQuery: String
            if let qIdx = beforeFrag.firstIndex(of: "?") {
                base64Part = String(beforeFrag[..<qIdx])
                rawQuery = String(beforeFrag[beforeFrag.index(after: qIdx)...])
            } else {
                base64Part = beforeFrag
                rawQuery = ""
            }
            if !rawQuery.isEmpty {
                queryItems = parseQueryItems(rawQuery)
            }
            let decodedData = decodeBase64Tolerant(base64Part)
                ?? (base64Part.hasSuffix("/") ? decodeBase64Tolerant(String(base64Part.dropLast())) : nil)
            guard let decodedData,
                  let decoded = String(data: decodedData, encoding: .utf8),
                  let atIdx = decoded.lastIndex(of: "@") else {
                throw TidewayError.invalid("Shadowsocks Base64 連結無效")
            }
            let cred = String(decoded[..<atIdx])
            let hostPort = String(decoded[decoded.index(after: atIdx)...])
            guard let colonIdx = cred.firstIndex(of: ":") else {
                throw TidewayError.invalid("Shadowsocks 缺少加密演算法與密碼")
            }
            method = String(cred[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            password = String(cred[cred.index(after: colonIdx)...])
            let parsedHostPort = try parseHostAndOptionalPort(hostPort)
            guard let parsedPort = parsedHostPort.1 else {
                throw TidewayError.invalid("Shadowsocks 連結缺少埠號")
            }
            host = parsedHostPort.0
            port = parsedPort
        }

        return try buildShadowsocksObject(
            tag: fragment.isEmpty ? "\(host):\(port)" : fragment,
            server: host,
            port: port,
            method: method,
            password: password,
            pluginRaw: queryItems.first(where: { $0.key.caseInsensitiveCompare("plugin") == .orderedSame })?.value,
            udpOverTCP: parseBoolToken(queryItems.first(where: { $0.key.caseInsensitiveCompare("uot") == .orderedSame })?.value) ?? false,
            network: nil
        )
    }

    private static func buildShadowsocksObject(
        tag: String,
        server: String,
        port: Int,
        method: String,
        password: String,
        pluginRaw: String?,
        udpOverTCP: Bool,
        network: String?
    ) throws -> [String: Any] {
        let normalizedMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard CoreNetworkHelpers.supportedShadowsocksCiphers.contains(normalizedMethod) else {
            throw TidewayError.unsupported("不支援的 Shadowsocks 加密方法：\(normalizedMethod)")
        }
        if normalizedMethod.hasPrefix("2022-blake3-") {
            try CoreNetworkHelpers.validateShadowsocks2022Password(password, method: normalizedMethod)
        } else if normalizedMethod != "none" && password.isEmpty {
            throw TidewayError.invalid("Shadowsocks 密碼不可為空")
        }

        var obj: [String: Any] = [
            "type": "shadowsocks",
            "tag": tag,
            "server": server,
            "server_port": port,
            "method": normalizedMethod,
            "password": password
        ]

        if let pluginRaw, !pluginRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmedPlugin = pluginRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let (rawName, rawOpts) = splitFirstUnescapedSemicolon(trimmedPlugin)
            let normalizedPlugin: String?
            switch rawName.lowercased() {
            case "obfs", "obfs-local", "simple-obfs":
                normalizedPlugin = "obfs-local"
            case "v2ray-plugin":
                normalizedPlugin = "v2ray-plugin"
            default:
                normalizedPlugin = nil
            }
            if let normalizedPlugin {
                obj["plugin"] = normalizedPlugin
                if let rawOpts, !rawOpts.isEmpty {
                    obj["plugin_opts"] = rawOpts
                }
            }
        }

        if udpOverTCP {
            obj["udp_over_tcp"] = true
        }
        if let network, !network.isEmpty {
            obj["network"] = network
        }
        return obj
    }

    // MARK: - Hysteria 2 URI

    private static func buildHysteria2FromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        let rawUser = parsed.userinfoRaw ?? ""
        let password = (rawUser.removingPercentEncoding ?? rawUser).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else {
            throw TidewayError.invalid("Hysteria 2 連結缺少認證密碼")
        }

        let rawMPort = parsed.queryValue("mport", "ports")
        let normalizedPorts = try normalizeHysteria2Ports(rawMPort)
        let resolvedPort: Int
        if let explicitPort = parsed.port {
            resolvedPort = explicitPort
        } else if let firstRange = normalizedPorts.first,
                  let firstPortPart = firstRange.split(separator: ":").first,
                  let firstPort = Int(firstPortPart), (1...65535).contains(firstPort) {
            resolvedPort = firstPort
        } else {
            throw TidewayError.invalid("Hysteria 2 連結缺少埠號")
        }

        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(resolvedPort)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "hysteria2",
            "tag": tag,
            "server": parsed.host,
            "server_port": resolvedPort,
            "password": password
        ]

        if !normalizedPorts.isEmpty {
            obj["server_ports"] = normalizedPorts
        }
        if let hopInterval = normalizedDurationString(parsed.queryValue("hop_interval", "hop-interval")) {
            obj["hop_interval"] = hopInterval
        }
        if let up = parseBandwidthMbps(parsed.queryValue("upmbps", "up")), up > 0 {
            obj["up_mbps"] = up
        }
        if let down = parseBandwidthMbps(parsed.queryValue("downmbps", "down")), down > 0 {
            obj["down_mbps"] = down
        }

        if let obfsType = parsed.queryValue("obfs")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !obfsType.isEmpty, obfsType != "none" {
            guard ["salamander", "gecko"].contains(obfsType) else {
                throw TidewayError.unsupported("不支援的 Hysteria 2 混淆類型：\(obfsType)")
            }
            guard let obfsPass = parsed.queryValue("obfs-password", "obfs_password"), !obfsPass.isEmpty else {
                throw TidewayError.invalid("Hysteria 2 啟用 \(obfsType) 混淆時缺少 obfs-password")
            }
            obj["obfs"] = [
                "type": obfsType,
                "password": obfsPass
            ]
        }

        let sni = parsed.queryValue("sni")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let insecure = parseBoolToken(parsed.queryValue("insecure", "allowInsecure")) ?? false
        let alpn = parseALPNList(parsed.queryValue("alpn"))
        let pin = parsed.queryValue("pinSHA256", "pinsha256")
        if let tls = try buildHysteria2TLS(
            serverName: (sni?.isEmpty == false) ? sni : parsed.host,
            insecure: insecure,
            alpn: alpn,
            pinSHA256: pin
        ) {
            obj["tls"] = tls
        }

        return obj
    }

    // MARK: - TUIC URI

    private static func buildTUICFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("TUIC 連結缺少埠號")
        }
        let rawUser = parsed.userinfoRaw ?? ""
        let decodedUser = rawUser.removingPercentEncoding ?? rawUser
        let uuid: String
        let password: String
        if let colon = decodedUser.firstIndex(of: ":") {
            uuid = String(decodedUser[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            password = String(decodedUser[decodedUser.index(after: colon)...])
        } else {
            uuid = decodedUser.trimmingCharacters(in: .whitespacesAndNewlines)
            password = ""
        }
        try CoreNetworkHelpers.validateTUICUUID(uuid)

        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "tuic",
            "tag": tag,
            "server": parsed.host,
            "server_port": port,
            "uuid": uuid
        ]
        if !password.isEmpty {
            obj["password"] = password
        }

        let cc = (parsed.queryValue("congestion_control", "congestion-control") ?? "bbr")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["cubic", "new_reno", "bbr"].contains(cc) {
            obj["congestion_control"] = cc
        }

        let udpOverStream = parseBoolToken(parsed.queryValue("udp_over_stream", "udp-over-stream")) ?? false
        if udpOverStream {
            obj["udp_over_stream"] = true
        } else {
            let relayMode = (parsed.queryValue("udp_relay_mode", "udp-relay-mode") ?? "native")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["native", "quic"].contains(relayMode) {
                obj["udp_relay_mode"] = relayMode
            }
        }

        if parseBoolToken(parsed.queryValue("zero_rtt_handshake", "zero-rtt-handshake", "reduce_rtt", "reduce-rtt")) == true {
            obj["zero_rtt_handshake"] = true
        }
        if let hb = normalizedDurationString(parsed.queryValue("heartbeat")) {
            obj["heartbeat"] = hb
        }

        let sni = parsed.queryValue("sni")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let insecure = parseBoolToken(parsed.queryValue("allow_insecure", "allow-insecure", "insecure")) ?? false
        let disableSNI = parseBoolToken(parsed.queryValue("disable_sni", "disable-sni")) ?? false
        let alpn = parseALPNList(parsed.queryValue("alpn"))
        if let tls = buildStandardTLS(
            serverName: (sni?.isEmpty == false) ? sni : parsed.host,
            insecure: insecure,
            disableSNI: disableSNI,
            alpn: alpn,
            fingerprint: nil,
            pinSHA256: nil,
            forceEnable: true
        ) {
            obj["tls"] = tls
        }

        return obj
    }

    // MARK: - AnyTLS URI

    private static func buildAnyTLSFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("AnyTLS 連結缺少埠號")
        }
        let password = ((parsed.userinfoRaw ?? "").removingPercentEncoding ?? (parsed.userinfoRaw ?? ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else {
            throw TidewayError.invalid("AnyTLS 連結缺少密碼")
        }
        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "anytls",
            "tag": tag,
            "server": parsed.host,
            "server_port": port,
            "password": password
        ]

        let sni = parsed.queryValue("sni")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let insecure = parseBoolToken(parsed.queryValue("insecure", "allowInsecure")) ?? false
        let alpn = parseALPNList(parsed.queryValue("alpn"))
        let fp = parsed.queryValue("fp")
        if let tls = buildStandardTLS(
            serverName: (sni?.isEmpty == false) ? sni : parsed.host,
            insecure: insecure,
            disableSNI: false,
            alpn: alpn,
            fingerprint: fp,
            pinSHA256: nil,
            forceEnable: true
        ) {
            obj["tls"] = tls
        }

        if let checkInterval = normalizedDurationString(parsed.queryValue("idle_session_check_interval", "idle-session-check-interval")) {
            obj["idle_session_check_interval"] = checkInterval
        }
        if let timeout = normalizedDurationString(parsed.queryValue("idle_session_timeout", "idle-session-timeout")) {
            obj["idle_session_timeout"] = timeout
        }
        if let minSessionStr = parsed.queryValue("min_idle_session", "min-idle-session"),
           let minSession = Int(minSessionStr), minSession >= 0 {
            obj["min_idle_session"] = minSession
        }

        // Note: AnyTLS rejects tcp_fast_open in sing-box; never emit tcp_fast_open or transport.
        return obj
    }

    // MARK: - WireGuard URI -> sing-box Endpoint

    private static func buildWireGuardFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("WireGuard 連結缺少埠號")
        }
        let rawPrivateKey = ((parsed.userinfoRaw ?? "").removingPercentEncoding ?? (parsed.userinfoRaw ?? ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPrivateKey.isEmpty,
              let privateKeyData = decodeBase64Tolerant(rawPrivateKey),
              !privateKeyData.isEmpty else {
            throw TidewayError.invalid("WireGuard 連結缺少有效的 Base64 私鑰")
        }
        let privateKey = privateKeyData.base64EncodedString()

        let rawPublicKey = (parsed.queryValue("publickey", "public_key", "public-key") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPublicKey.isEmpty,
              let publicKeyData = decodeBase64Tolerant(rawPublicKey),
              !publicKeyData.isEmpty else {
            throw TidewayError.invalid("WireGuard 連結缺少有效的 Base64 公鑰")
        }
        let publicKey = publicKeyData.base64EncodedString()

        let rawAddresses = parsed.queryValue("address", "local_address") ?? "10.0.0.2/32"
        let normalizedAddresses = try rawAddresses
            .split(separator: ",")
            .map { try normalizeCIDR(String($0)) }
        guard !normalizedAddresses.isEmpty else {
            throw TidewayError.invalid("WireGuard 連結缺少有效的本地端位址")
        }

        var peer: [String: Any] = [
            "address": parsed.host,
            "port": port,
            "public_key": publicKey
        ]

        let allowedIPsRaw = parsed.queryValue("allowed_ips", "allowed-ips") ?? ""
        let allowedIPs = allowedIPsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        peer["allowed_ips"] = allowedIPs.isEmpty ? ["0.0.0.0/0", "::/0"] : allowedIPs

        if let rawPSK = parsed.queryValue("presharedkey", "pre_shared_key", "psk")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPSK.isEmpty {
            guard let pskData = decodeBase64Tolerant(rawPSK), !pskData.isEmpty else {
                throw TidewayError.invalid("WireGuard 連結包含無效的 Base64 pre-shared key")
            }
            peer["pre_shared_key"] = pskData.base64EncodedString()
        }
        if let keepaliveStr = parsed.queryValue("keepalive", "persistent_keepalive_interval"),
           let keepalive = Int(keepaliveStr), keepalive > 0 {
            peer["persistent_keepalive_interval"] = keepalive
        }
        if let reservedRaw = parsed.queryValue("reserved"), !reservedRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            peer["reserved"] = try parseWireGuardReserved(reservedRaw)
        }

        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        var obj: [String: Any] = [
            "type": "wireguard",
            "tag": tag,
            "address": normalizedAddresses,
            "private_key": privateKey,
            "peers": [peer]
        ]

        if let mtuStr = parsed.queryValue("mtu"), let mtu = Int(mtuStr), mtu >= 576 {
            obj["mtu"] = mtu
        }

        return obj
    }

    // MARK: - SOCKS URI

    private static func buildSOCKSFromURI(_ parsed: ParsedURI) throws -> [String: Any] {
        guard let port = parsed.port else {
            throw TidewayError.invalid("SOCKS 連結缺少埠號")
        }
        let tag = parsed.fragment.isEmpty ? "\(parsed.host):\(port)" : parsed.fragment
        let explicitVersion = parsed.queryValue("version")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let version: String
        if let explicitVersion, ["4", "4a", "5"].contains(explicitVersion) {
            version = explicitVersion
        } else if parsed.scheme == "socks4" {
            version = "4"
        } else if parsed.scheme == "socks4a" {
            version = "4a"
        } else {
            version = "5"
        }

        var obj: [String: Any] = [
            "type": "socks",
            "tag": tag,
            "server": parsed.host,
            "server_port": port,
            "version": version
        ]

        if let rawUser = parsed.userinfoRaw, !rawUser.isEmpty {
            let decodedUser = rawUser.removingPercentEncoding ?? rawUser
            if let colon = decodedUser.firstIndex(of: ":") {
                let user = String(decodedUser[..<colon])
                let pass = String(decodedUser[decodedUser.index(after: colon)...])
                if !user.isEmpty { obj["username"] = user }
                if !pass.isEmpty { obj["password"] = pass }
            } else if let b64Data = decodeBase64Tolerant(decodedUser),
                      let b64Text = String(data: b64Data, encoding: .utf8),
                      let colon = b64Text.firstIndex(of: ":") {
                let user = String(b64Text[..<colon])
                let pass = String(b64Text[b64Text.index(after: colon)...])
                if !user.isEmpty { obj["username"] = user }
                if !pass.isEmpty { obj["password"] = pass }
            } else {
                obj["username"] = decodedUser
            }
        }

        if parseBoolToken(parsed.queryValue("uot")) == true {
            obj["udp_over_tcp"] = true
        }
        // Note: sing-box SOCKS outbound does NOT allow `tls`.
        return obj
    }

    // MARK: - Clash / Mihomo YAML `proxies:` Parser

    private enum YAMLValue: Equatable {
        case string(String)
        case int(Int)
        case bool(Bool)
        case null
        case array([YAMLValue])
        case dict([String: YAMLValue])

        var stringValue: String? {
            switch self {
            case .string(let s): return s
            case .int(let i): return String(i)
            case .bool(let b): return b ? "true" : "false"
            default: return nil
            }
        }

        var intValue: Int? {
            switch self {
            case .int(let i): return i
            case .string(let s): return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
            default: return nil
            }
        }

        var boolValue: Bool? {
            switch self {
            case .bool(let b): return b
            case .int(let i): return i != 0
            case .string(let s): return parseBoolToken(s)
            default: return nil
            }
        }

        var arrayValue: [YAMLValue]? {
            if case .array(let arr) = self { return arr }
            return nil
        }

        var dictValue: [String: YAMLValue]? {
            if case .dict(let d) = self { return d }
            return nil
        }
    }

    private static func containsClashProxiesKey(_ lines: [String]) -> Bool {
        for raw in lines {
            guard let first = raw.first, !first.isWhitespace, first != "-", first != "#" else { continue }
            let stripped = stripYAMLComment(raw).trimmingCharacters(in: .whitespaces)
            if stripped == "proxies:" || stripped.hasPrefix("proxies: ") || stripped.hasPrefix("proxies:[") {
                return true
            }
        }
        return false
    }

    private static func parseClashYAMLProxies(lines: [String]) throws -> (nodes: [[String: Any]], warnings: [String]) {
        // Locate `proxies:` root line
        var startIndex: Int? = nil
        var inlineRest: String = ""
        for (idx, raw) in lines.enumerated() {
            guard let first = raw.first, !first.isWhitespace, first != "-", first != "#" else { continue }
            let stripped = stripYAMLComment(raw).trimmingCharacters(in: .whitespaces)
            if stripped == "proxies:" {
                startIndex = idx + 1
                break
            } else if stripped.hasPrefix("proxies:") {
                inlineRest = String(stripped.dropFirst("proxies:".count)).trimmingCharacters(in: .whitespaces)
                startIndex = idx + 1
                break
            }
        }

        guard let startIdx = startIndex else {
            throw TidewayError.invalid("Clash YAML 中找不到 proxies: 區段")
        }

        var proxyDicts: [[String: YAMLValue]] = []
        if !inlineRest.isEmpty, inlineRest != "null", inlineRest != "~" {
            if inlineRest.hasPrefix("[") {
                if case .array(let arr) = parseYAMLFlowValue(inlineRest) {
                    for item in arr {
                        if case .dict(let d) = item { proxyDicts.append(d) }
                    }
                }
            }
        }

        // Extract lines belonging to `proxies:` until the next root key
        var sectionLines: [(indent: Int, content: String, lineNumber: Int)] = []
        for idx in startIdx..<lines.count {
            let raw = lines[idx]
            if isYAMLRootKeyLine(raw) { break }
            let withoutComment = stripYAMLComment(raw)
            let trimmed = withoutComment.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let indent = withoutComment.prefix(while: { $0 == " " }).count
            sectionLines.append((indent: indent, content: trimmed, lineNumber: idx + 1))
        }

        if !sectionLines.isEmpty {
            let baseIndent = sectionLines[0].indent
            var pos = 0
            while pos < sectionLines.count {
                let entry = sectionLines[pos]
                guard entry.indent == baseIndent, entry.content.hasPrefix("-") else {
                    pos += 1
                    continue
                }
                let afterDash = String(entry.content.dropFirst()).trimmingCharacters(in: .whitespaces)
                if afterDash.hasPrefix("{") {
                    if case .dict(let flowDict) = parseYAMLFlowValue(afterDash) {
                        proxyDicts.append(flowDict)
                    }
                    pos += 1
                } else {
                    // Collect lines belonging to this block sequence element
                    var itemSubLines: [(indent: Int, content: String)] = []
                    pos += 1
                    var itemEnd = pos
                    while itemEnd < sectionLines.count {
                        let next = sectionLines[itemEnd]
                        if next.indent <= baseIndent && next.content.hasPrefix("-") {
                            break
                        }
                        if next.indent < baseIndent {
                            break
                        }
                        itemEnd += 1
                    }
                    if !afterDash.isEmpty {
                        let firstKeyIndent: Int
                        if hasNonEmptyYAMLKeyValue(afterDash) {
                            firstKeyIndent = (pos < itemEnd && sectionLines[pos].indent > entry.indent)
                                ? sectionLines[pos].indent
                                : (entry.indent + 2)
                        } else if pos < itemEnd,
                                  let minItemIndent = sectionLines[pos..<itemEnd].map(\.indent).min(),
                                  minItemIndent > entry.indent,
                                  minItemIndent < sectionLines[pos].indent {
                            firstKeyIndent = minItemIndent
                        } else {
                            firstKeyIndent = entry.indent + 2
                        }
                        itemSubLines.append((indent: firstKeyIndent, content: afterDash))
                    }
                    while pos < itemEnd {
                        let next = sectionLines[pos]
                        itemSubLines.append((indent: next.indent, content: next.content))
                        pos += 1
                    }
                    let parsedDict = parseYAMLBlockMapping(itemSubLines)
                    if !parsedDict.isEmpty {
                        proxyDicts.append(parsedDict)
                    }
                }
            }
        }

        var nodes: [[String: Any]] = []
        var warnings: [String] = []
        var firstError: Error?

        for (idx, dict) in proxyDicts.enumerated() {
            do {
                let node = try convertClashProxyDict(dict)
                nodes.append(node)
            } catch {
                if firstError == nil { firstError = error }
                let label = dict["name"]?.stringValue ?? "#\(idx + 1)"
                warnings.append("Clash 節點「\(label)」略過：\(error.localizedDescription)")
            }
        }

        if nodes.isEmpty {
            throw firstError ?? TidewayError.invalid("Clash YAML proxies: 中未解析出任何支援的代理節點")
        }
        return (nodes, warnings)
    }

    private static func parseYAMLBlockMapping(_ lines: [(indent: Int, content: String)]) -> [String: YAMLValue] {
        var result: [String: YAMLValue] = [:]
        guard !lines.isEmpty else { return result }
        let minIndent = lines.map(\.indent).min() ?? 0
        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard line.indent == minIndent, !line.content.hasPrefix("-") else {
                i += 1
                continue
            }
            guard let colonIdx = findYAMLKeyColon(in: line.content) else {
                i += 1
                continue
            }
            let rawKey = String(line.content[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let key = unquoteYAMLScalar(rawKey)
            let valPart = String(line.content[line.content.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

            if !valPart.isEmpty {
                result[key] = parseYAMLFlowValue(valPart)
                i += 1
            } else {
                var childLines: [(indent: Int, content: String)] = []
                var j = i + 1
                while j < lines.count && lines[j].indent > minIndent {
                    childLines.append(lines[j])
                    j += 1
                }
                if childLines.isEmpty {
                    result[key] = .null
                } else if childLines[0].content.hasPrefix("-") {
                    result[key] = .array(parseYAMLBlockSequence(childLines))
                } else {
                    result[key] = .dict(parseYAMLBlockMapping(childLines))
                }
                i = j
            }
        }
        return result
    }

    private static func parseYAMLBlockSequence(_ lines: [(indent: Int, content: String)]) -> [YAMLValue] {
        var items: [YAMLValue] = []
        guard !lines.isEmpty else { return items }
        let seqIndent = lines[0].indent
        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard line.indent == seqIndent, line.content.hasPrefix("-") else {
                i += 1
                continue
            }
            let afterDash = String(line.content.dropFirst()).trimmingCharacters(in: .whitespaces)
            if afterDash.hasPrefix("{") || (afterDash.isEmpty == false && findYAMLKeyColon(in: afterDash) == nil) {
                items.append(parseYAMLFlowValue(afterDash))
                i += 1
            } else {
                var subLines: [(indent: Int, content: String)] = []
                var j = i + 1
                var itemEnd = j
                while itemEnd < lines.count {
                    if lines[itemEnd].indent <= seqIndent && lines[itemEnd].content.hasPrefix("-") { break }
                    if lines[itemEnd].indent < seqIndent { break }
                    itemEnd += 1
                }
                if !afterDash.isEmpty {
                    let firstKeyIndent: Int
                    if hasNonEmptyYAMLKeyValue(afterDash) {
                        firstKeyIndent = (j < itemEnd && lines[j].indent > seqIndent)
                            ? lines[j].indent
                            : (seqIndent + 2)
                    } else if j < itemEnd,
                              let minItemIndent = lines[j..<itemEnd].map(\.indent).min(),
                              minItemIndent > seqIndent,
                              minItemIndent < lines[j].indent {
                        firstKeyIndent = minItemIndent
                    } else {
                        firstKeyIndent = seqIndent + 2
                    }
                    subLines.append((indent: firstKeyIndent, content: afterDash))
                }
                while j < itemEnd {
                    subLines.append(lines[j])
                    j += 1
                }
                if subLines.isEmpty {
                    items.append(.null)
                } else {
                    items.append(.dict(parseYAMLBlockMapping(subLines)))
                }
                i = j
            }
        }
        return items
    }

    private static func findYAMLKeyColon(in text: String) -> String.Index? {
        var quote: Character? = nil
        var escaped = false
        for idx in text.indices {
            let ch = text[idx]
            if escaped { escaped = false; continue }
            if quote != nil && ch == "\\" { escaped = true; continue }
            if ch == quote { quote = nil; continue }
            if quote == nil && (ch == "\"" || ch == "'") { quote = ch; continue }
            if quote == nil && ch == ":" {
                let next = text.index(after: idx)
                if next == text.endIndex || text[next].isWhitespace {
                    return idx
                }
            }
        }
        return nil
    }

    private static func parseYAMLFlowValue(_ raw: String) -> YAMLValue {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "~" {
            return .null
        }
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
            let inner = String(trimmed.dropFirst().dropLast())
            var dict: [String: YAMLValue] = [:]
            for part in splitYAMLFlowTopLevel(inner) {
                guard let colonIdx = findYAMLKeyColon(in: part) ?? part.firstIndex(of: ":") else { continue }
                let rawKey = String(part[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let key = unquoteYAMLScalar(rawKey)
                let valStr = String(part[part.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                dict[key] = parseYAMLFlowValue(valStr)
            }
            return .dict(dict)
        }
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            let inner = String(trimmed.dropFirst().dropLast())
            let items = splitYAMLFlowTopLevel(inner).map { parseYAMLFlowValue($0) }
            return .array(items)
        }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2)
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2) {
            return .string(unquoteYAMLScalar(trimmed))
        }
        let lower = trimmed.lowercased()
        if ["true", "yes", "on"].contains(lower) {
            return .bool(true)
        }
        if ["false", "no", "off"].contains(lower) {
            return .bool(false)
        }
        if let intVal = Int(trimmed) {
            return .int(intVal)
        }
        return .string(trimmed)
    }

    private static func splitYAMLFlowTopLevel(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character? = nil
        var escaped = false
        var braceDepth = 0
        var bracketDepth = 0

        for ch in input {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if quote == "\"" && ch == "\\" {
                current.append(ch)
                escaped = true
                continue
            }
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
                continue
            }
            switch ch {
            case "{": braceDepth += 1; current.append(ch)
            case "}": braceDepth = max(0, braceDepth - 1); current.append(ch)
            case "[": bracketDepth += 1; current.append(ch)
            case "]": bracketDepth = max(0, bracketDepth - 1); current.append(ch)
            case "," where braceDepth == 0 && bracketDepth == 0:
                let item = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !item.isEmpty { parts.append(item) }
                current = ""
            default:
                current.append(ch)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    private static func unquoteYAMLScalar(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 {
            let inner = String(trimmed.dropFirst().dropLast())
            var out = ""
            var i = inner.startIndex
            while i < inner.endIndex {
                if inner[i] == "\\", inner.index(after: i) < inner.endIndex {
                    let next = inner[inner.index(after: i)]
                    switch next {
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    default: out.append(next)
                    }
                    i = inner.index(i, offsetBy: 2)
                } else {
                    out.append(inner[i])
                    i = inner.index(after: i)
                }
            }
            return out
        }
        if trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2 {
            let inner = String(trimmed.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return trimmed
    }

    private static func convertClashProxyDict(_ dict: [String: YAMLValue]) throws -> [String: Any] {
        guard let rawType = dict["type"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawType.isEmpty else {
            throw TidewayError.invalid("Clash 節點缺少 type 欄位")
        }
        let name = (dict["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let server = (dict["server"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if rawType != "wireguard" {
            guard !server.isEmpty else {
                throw TidewayError.invalid("Clash 節點缺少 server 欄位")
            }
        }
        let port = dict["port"]?.intValue
        let tag = name.isEmpty ? (server.isEmpty ? "Node" : "\(server):\(port ?? 0)") : name

        let udpDisabled = dict["udp"]?.boolValue == false
        let networkOnly: String? = udpDisabled ? "tcp" : nil

        switch rawType {
        case "ss":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash SS 節點缺少有效 port")
            }
            let cipher = dict["cipher"]?.stringValue ?? ""
            let password = dict["password"]?.stringValue ?? ""
            let pluginRaw = clashPluginSpec(plugin: dict["plugin"]?.stringValue, opts: dict["plugin-opts"]?.dictValue)
            var obj = try buildShadowsocksObject(
                tag: tag,
                server: server,
                port: port,
                method: cipher,
                password: password,
                pluginRaw: pluginRaw,
                udpOverTCP: dict["udp-over-tcp"]?.boolValue ?? false,
                network: networkOnly
            )
            if let mux = buildClashMultiplex(dict["smux"]?.dictValue) {
                obj["multiplex"] = mux
            }
            return obj

        case "vmess":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash VMess 節點缺少有效 port")
            }
            let uuid = (dict["uuid"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard UUID(uuidString: uuid) != nil else {
                throw TidewayError.invalid("Clash VMess 節點缺少有效 uuid")
            }
            var obj: [String: Any] = [
                "type": "vmess",
                "tag": tag,
                "server": server,
                "server_port": port,
                "uuid": uuid,
                "security": normalizedVMessSecurity(dict["cipher"]?.stringValue),
                "alter_id": max(0, dict["alterId"]?.intValue ?? 0)
            ]
            if let pe = dict["packet-encoding"]?.stringValue, !pe.isEmpty {
                obj["packet_encoding"] = pe
            }
            if dict["global-padding"]?.boolValue == true { obj["global_padding"] = true }
            if dict["authenticated-length"]?.boolValue == true { obj["authenticated_length"] = true }
            if let networkOnly { obj["network"] = networkOnly }
            if dict["tls"]?.boolValue == true {
                if let tls = try buildClashTLS(dict, defaultServerName: server, forceEnable: true) {
                    obj["tls"] = tls
                }
            }
            if let transport = buildClashTransport(dict) {
                obj["transport"] = transport
            }
            if let mux = buildClashMultiplex(dict["smux"]?.dictValue) {
                obj["multiplex"] = mux
            }
            return obj

        case "vless":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash VLESS 節點缺少有效 port")
            }
            let uuid = (dict["uuid"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard UUID(uuidString: uuid) != nil else {
                throw TidewayError.invalid("Clash VLESS 節點缺少有效 uuid")
            }
            var obj: [String: Any] = [
                "type": "vless",
                "tag": tag,
                "server": server,
                "server_port": port,
                "uuid": uuid
            ]
            if let flow = normalizedVLESSFlow(dict["flow"]?.stringValue) {
                obj["flow"] = flow
            }
            if let pe = dict["packet-encoding"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !pe.isEmpty {
                obj["packet_encoding"] = pe
            }
            if let networkOnly { obj["network"] = networkOnly }
            if let tls = try buildClashTLS(dict, defaultServerName: server, forceEnable: dict["tls"]?.boolValue == true) {
                obj["tls"] = tls
            }
            if let transport = buildClashTransport(dict) {
                obj["transport"] = transport
            }
            if let mux = buildClashMultiplex(dict["smux"]?.dictValue) {
                obj["multiplex"] = mux
            }
            return obj

        case "trojan":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash Trojan 節點缺少有效 port")
            }
            let password = dict["password"]?.stringValue ?? ""
            guard !password.isEmpty else {
                throw TidewayError.invalid("Clash Trojan 節點缺少 password")
            }
            var obj: [String: Any] = [
                "type": "trojan",
                "tag": tag,
                "server": server,
                "server_port": port,
                "password": password
            ]
            if let networkOnly { obj["network"] = networkOnly }
            if let tls = try buildClashTLS(dict, defaultServerName: server, forceEnable: true) {
                obj["tls"] = tls
            }
            if let transport = buildClashTransport(dict) {
                obj["transport"] = transport
            }
            if let mux = buildClashMultiplex(dict["smux"]?.dictValue) {
                obj["multiplex"] = mux
            }
            return obj

        case "hysteria2":
            let password = dict["password"]?.stringValue ?? ""
            guard !password.isEmpty else {
                throw TidewayError.invalid("Clash Hysteria2 節點缺少 password")
            }
            let normalizedPorts = try normalizeHysteria2Ports(dict["ports"]?.stringValue)
            let resolvedPort: Int
            if let port, (1...65535).contains(port) {
                resolvedPort = port
            } else if let firstRange = normalizedPorts.first,
                      let firstPart = firstRange.split(separator: ":").first,
                      let p = Int(firstPart), (1...65535).contains(p) {
                resolvedPort = p
            } else {
                throw TidewayError.invalid("Clash Hysteria2 節點缺少有效 port")
            }
            var obj: [String: Any] = [
                "type": "hysteria2",
                "tag": tag,
                "server": server,
                "server_port": resolvedPort,
                "password": password
            ]
            if !normalizedPorts.isEmpty { obj["server_ports"] = normalizedPorts }
            if let hop = normalizedDurationString(dict["hop-interval"]?.stringValue) { obj["hop_interval"] = hop }
            if let up = parseBandwidthMbps(dict["up"]?.stringValue), up > 0 { obj["up_mbps"] = up }
            if let down = parseBandwidthMbps(dict["down"]?.stringValue), down > 0 { obj["down_mbps"] = down }
            if let obfsType = dict["obfs"]?.stringValue?.lowercased(), !obfsType.isEmpty, obfsType != "none" {
                guard ["salamander", "gecko"].contains(obfsType),
                      let obfsPass = dict["obfs-password"]?.stringValue, !obfsPass.isEmpty else {
                    throw TidewayError.invalid("Clash Hysteria2 混淆參數無效")
                }
                obj["obfs"] = ["type": obfsType, "password": obfsPass]
            }
            let sni = dict["sni"]?.stringValue ?? dict["servername"]?.stringValue
            let insecure = dict["skip-cert-verify"]?.boolValue ?? false
            let alpn = clashALPNList(dict["alpn"])
            let pin = dict["fingerprint"]?.stringValue
            if let tls = try buildHysteria2TLS(
                serverName: (sni?.isEmpty == false) ? sni : server,
                insecure: insecure,
                alpn: alpn,
                pinSHA256: pin
            ) {
                obj["tls"] = tls
            }
            return obj

        case "tuic":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash TUIC 節點缺少有效 port")
            }
            let uuid = (dict["uuid"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            try CoreNetworkHelpers.validateTUICUUID(uuid)
            var obj: [String: Any] = [
                "type": "tuic",
                "tag": tag,
                "server": server,
                "server_port": port,
                "uuid": uuid
            ]
            if let password = dict["password"]?.stringValue, !password.isEmpty {
                obj["password"] = password
            }
            if let cc = dict["congestion-controller"]?.stringValue?.lowercased(), ["cubic", "new_reno", "bbr"].contains(cc) {
                obj["congestion_control"] = cc
            }
            if dict["udp-over-stream"]?.boolValue == true {
                obj["udp_over_stream"] = true
            } else if let mode = dict["udp-relay-mode"]?.stringValue?.lowercased(), ["native", "quic"].contains(mode) {
                obj["udp_relay_mode"] = mode
            }
            if dict["reduce-rtt"]?.boolValue == true {
                obj["zero_rtt_handshake"] = true
            }
            if let hbInterval = normalizedDurationString(dict["heartbeat-interval"]?.stringValue, defaultUnit: "ms") {
                obj["heartbeat"] = hbInterval
            } else if let hb = normalizedDurationString(dict["heartbeat"]?.stringValue) {
                obj["heartbeat"] = hb
            }
            let sni = dict["sni"]?.stringValue ?? dict["servername"]?.stringValue
            let insecure = dict["skip-cert-verify"]?.boolValue ?? false
            let disableSNI = dict["disable-sni"]?.boolValue ?? false
            let alpn = clashALPNList(dict["alpn"])
            if let tls = buildStandardTLS(
                serverName: (sni?.isEmpty == false) ? sni : server,
                insecure: insecure,
                disableSNI: disableSNI,
                alpn: alpn,
                fingerprint: nil,
                pinSHA256: nil,
                forceEnable: true
            ) {
                obj["tls"] = tls
            }
            return obj

        case "anytls":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash AnyTLS 節點缺少有效 port")
            }
            let password = dict["password"]?.stringValue ?? ""
            guard !password.isEmpty else {
                throw TidewayError.invalid("Clash AnyTLS 節點缺少 password")
            }
            var obj: [String: Any] = [
                "type": "anytls",
                "tag": tag,
                "server": server,
                "server_port": port,
                "password": password
            ]
            if let tls = try buildClashTLS(dict, defaultServerName: server, forceEnable: true) {
                obj["tls"] = tls
            }
            if let checkInterval = normalizedDurationString(dict["idle-session-check-interval"]?.stringValue) {
                obj["idle_session_check_interval"] = checkInterval
            }
            if let timeout = normalizedDurationString(dict["idle-session-timeout"]?.stringValue) {
                obj["idle_session_timeout"] = timeout
            }
            if let minSession = dict["min-idle-session"]?.intValue, minSession >= 0 {
                obj["min_idle_session"] = minSession
            }
            return obj

        case "wireguard":
            let rawPrivKey = (dict["private-key"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawPrivKey.isEmpty,
                  let privKeyData = decodeBase64Tolerant(rawPrivKey),
                  !privKeyData.isEmpty else {
                throw TidewayError.invalid("Clash WireGuard 節點缺少有效 private-key")
            }
            let privKey = privKeyData.base64EncodedString()
            var rawAddrs: [String] = []
            if let ip = dict["ip"]?.stringValue, !ip.isEmpty { rawAddrs.append(ip) }
            if let ipv6 = dict["ipv6"]?.stringValue, !ipv6.isEmpty { rawAddrs.append(ipv6) }
            if rawAddrs.isEmpty { rawAddrs.append("10.0.0.2/32") }
            let addresses = try rawAddrs.map { try normalizeCIDR($0) }

            var peers: [[String: Any]] = []
            if let rawPeers = dict["peers"]?.arrayValue {
                for pVal in rawPeers {
                    guard let pDict = pVal.dictValue else { continue }
                    let pServer = (pDict["server"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let pPort = pDict["port"]?.intValue ?? 51820
                    let rawPKey = (pDict["public-key"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !pServer.isEmpty,
                          (1...65535).contains(pPort),
                          !rawPKey.isEmpty,
                          let pKeyData = decodeBase64Tolerant(rawPKey),
                          !pKeyData.isEmpty else { continue }
                    let pKey = pKeyData.base64EncodedString()
                    var peerObj: [String: Any] = [
                        "address": pServer,
                        "port": pPort,
                        "public_key": pKey
                    ]
                    let allowed = pDict["allowed-ips"]?.arrayValue?.compactMap(\.stringValue) ?? []
                    peerObj["allowed_ips"] = allowed.isEmpty ? ["0.0.0.0/0", "::/0"] : allowed
                    if let rawPSK = pDict["pre-shared-key"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !rawPSK.isEmpty {
                        guard let pskData = decodeBase64Tolerant(rawPSK), !pskData.isEmpty else {
                            throw TidewayError.invalid("Clash WireGuard peer 包含無效的 pre-shared-key")
                        }
                        peerObj["pre_shared_key"] = pskData.base64EncodedString()
                    }
                    if let reserved = parseClashWireGuardReserved(pDict["reserved"]) {
                        peerObj["reserved"] = reserved
                    }
                    peers.append(peerObj)
                }
            }
            if peers.isEmpty {
                guard !server.isEmpty else {
                    throw TidewayError.invalid("Clash WireGuard 節點缺少 server 欄位")
                }
                guard let port, (1...65535).contains(port) else {
                    throw TidewayError.invalid("Clash WireGuard 節點缺少有效 port")
                }
                let rawPubKey = (dict["public-key"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawPubKey.isEmpty,
                      let pubKeyData = decodeBase64Tolerant(rawPubKey),
                      !pubKeyData.isEmpty else {
                    throw TidewayError.invalid("Clash WireGuard 節點缺少有效 public-key")
                }
                let pubKey = pubKeyData.base64EncodedString()
                var peerObj: [String: Any] = [
                    "address": server,
                    "port": port,
                    "public_key": pubKey
                ]
                let allowed = dict["allowed-ips"]?.arrayValue?.compactMap(\.stringValue) ?? []
                peerObj["allowed_ips"] = allowed.isEmpty ? ["0.0.0.0/0", "::/0"] : allowed
                if let rawPSK = dict["pre-shared-key"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawPSK.isEmpty {
                    guard let pskData = decodeBase64Tolerant(rawPSK), !pskData.isEmpty else {
                        throw TidewayError.invalid("Clash WireGuard 節點包含無效的 pre-shared-key")
                    }
                    peerObj["pre_shared_key"] = pskData.base64EncodedString()
                }
                if let ka = dict["persistent-keepalive"]?.intValue, ka > 0 {
                    peerObj["persistent_keepalive_interval"] = ka
                }
                if let reserved = parseClashWireGuardReserved(dict["reserved"]) {
                    peerObj["reserved"] = reserved
                }
                peers.append(peerObj)
            }

            var obj: [String: Any] = [
                "type": "wireguard",
                "tag": tag,
                "address": addresses,
                "private_key": privKey,
                "peers": peers
            ]
            if let mtu = dict["mtu"]?.intValue, mtu >= 576 {
                obj["mtu"] = mtu
            }
            return obj

        case "socks5", "socks":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash SOCKS5 節點缺少有效 port")
            }
            var obj: [String: Any] = [
                "type": "socks",
                "tag": tag,
                "server": server,
                "server_port": port,
                "version": "5"
            ]
            if let user = dict["username"]?.stringValue, !user.isEmpty { obj["username"] = user }
            if let pass = dict["password"]?.stringValue, !pass.isEmpty { obj["password"] = pass }
            if let networkOnly { obj["network"] = networkOnly }
            return obj

        case "http", "https":
            guard let port, (1...65535).contains(port) else {
                throw TidewayError.invalid("Clash HTTP 節點缺少有效 port")
            }
            var obj: [String: Any] = [
                "type": "http",
                "tag": tag,
                "server": server,
                "server_port": port
            ]
            if let user = dict["username"]?.stringValue, !user.isEmpty { obj["username"] = user }
            if let pass = dict["password"]?.stringValue, !pass.isEmpty { obj["password"] = pass }
            if rawType == "https" || dict["tls"]?.boolValue == true {
                if let tls = try buildClashTLS(dict, defaultServerName: server, forceEnable: true) {
                    obj["tls"] = tls
                }
            }
            return obj

        default:
            throw TidewayError.unsupported("不支援的 Clash 節點類型：\(rawType)")
        }
    }

    // MARK: - Clash Nested Option Builders

    private static func clashPluginSpec(plugin: String?, opts: [String: YAMLValue]?) -> String? {
        guard let plugin = plugin?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !plugin.isEmpty else {
            return nil
        }
        if plugin == "obfs" || plugin == "simple-obfs" || plugin == "obfs-local" {
            var pieces: [String] = []
            if let mode = opts?["mode"]?.stringValue, !mode.isEmpty {
                pieces.append("obfs=\(escapeSIP003Opt(mode))")
            }
            if let host = opts?["host"]?.stringValue, !host.isEmpty {
                pieces.append("obfs-host=\(escapeSIP003Opt(host))")
            }
            return pieces.isEmpty ? "obfs-local" : "obfs-local;\(pieces.joined(separator: ";"))"
        }
        if plugin == "v2ray-plugin" {
            var pieces: [String] = []
            if let mode = opts?["mode"]?.stringValue, !mode.isEmpty {
                pieces.append("mode=\(escapeSIP003Opt(mode))")
            }
            if opts?["tls"]?.boolValue == true {
                pieces.append("tls")
            }
            if let host = opts?["host"]?.stringValue, !host.isEmpty {
                pieces.append("host=\(escapeSIP003Opt(host))")
            }
            if let path = opts?["path"]?.stringValue, !path.isEmpty {
                pieces.append("path=\(escapeSIP003Opt(path))")
            }
            if opts?["mux"]?.boolValue == false {
                pieces.append("mux=0")
            }
            return pieces.isEmpty ? "v2ray-plugin" : "v2ray-plugin;\(pieces.joined(separator: ";"))"
        }
        return nil
    }

    private static func escapeSIP003Opt(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "=", with: "\\=")
    }

    private static func buildClashTLS(
        _ dict: [String: YAMLValue],
        defaultServerName: String,
        forceEnable: Bool
    ) throws -> [String: Any]? {
        let realityOpts = dict["reality-opts"]?.dictValue
        let sni = dict["servername"]?.stringValue ?? dict["sni"]?.stringValue
        let insecure = dict["skip-cert-verify"]?.boolValue ?? false
        let alpn = clashALPNList(dict["alpn"])
        let fp = dict["client-fingerprint"]?.stringValue ?? dict["fingerprint"]?.stringValue

        if let realityOpts,
           let pubKey = realityOpts["public-key"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pubKey.isEmpty {
            let sid = try normalizedRealityShortID(realityOpts["short-id"]?.stringValue)
            var tls: [String: Any] = [
                "enabled": true,
                "server_name": (sni?.isEmpty == false) ? sni! : defaultServerName,
                "utls": [
                    "enabled": true,
                    "fingerprint": normalizedUTLSFingerprint(fp) ?? "chrome"
                ],
                "reality": {
                    var r: [String: Any] = ["enabled": true, "public_key": pubKey]
                    if let sid {
                        r["short_id"] = sid
                    }
                    return r
                }()
            ]
            if !alpn.isEmpty { tls["alpn"] = alpn }
            if insecure { tls["insecure"] = true }
            return tls
        }

        return buildStandardTLS(
            serverName: (sni?.isEmpty == false) ? sni : (forceEnable ? defaultServerName : nil),
            insecure: insecure,
            disableSNI: dict["disable-sni"]?.boolValue ?? false,
            alpn: alpn,
            fingerprint: fp,
            pinSHA256: nil,
            forceEnable: forceEnable
        )
    }

    private static func buildClashTransport(_ dict: [String: YAMLValue]) -> [String: Any]? {
        guard let network = dict["network"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !network.isEmpty, network != "tcp" else {
            return nil
        }
        switch network {
        case "ws":
            let wsOpts = dict["ws-opts"]?.dictValue
            let path = wsOpts?["path"]?.stringValue
            var headers: [String: String] = [:]
            if let rawHeaders = wsOpts?["headers"]?.dictValue {
                for (k, v) in rawHeaders {
                    if let sv = v.stringValue, !sv.isEmpty { headers[k] = sv }
                }
            }
            var t: [String: Any] = ["type": "ws"]
            if let path, !path.isEmpty {
                let (cleanPath, ed) = extractWSEarlyData(from: path)
                t["path"] = cleanPath
                if let ed {
                    t["max_early_data"] = ed
                    t["early_data_header_name"] = wsOpts?["early-data-header-name"]?.stringValue ?? "Sec-WebSocket-Protocol"
                }
            }
            if let maxED = wsOpts?["max-early-data"]?.intValue, maxED > 0 {
                t["max_early_data"] = maxED
                t["early_data_header_name"] = wsOpts?["early-data-header-name"]?.stringValue ?? "Sec-WebSocket-Protocol"
            }
            if !headers.isEmpty { t["headers"] = headers }
            return t

        case "grpc":
            let grpcOpts = dict["grpc-opts"]?.dictValue
            var t: [String: Any] = ["type": "grpc"]
            if let svc = grpcOpts?["grpc-service-name"]?.stringValue, !svc.isEmpty {
                t["service_name"] = svc
            }
            return t

        case "h2", "http":
            let h2Opts = dict["h2-opts"]?.dictValue ?? dict["http-opts"]?.dictValue
            var t: [String: Any] = ["type": "http"]
            if let hosts = h2Opts?["host"]?.arrayValue?.compactMap(\.stringValue).filter({ !$0.isEmpty }), !hosts.isEmpty {
                t["host"] = hosts
            } else if let hostStr = h2Opts?["host"]?.stringValue, !hostStr.isEmpty {
                t["host"] = [hostStr]
            }
            if let pathArr = h2Opts?["path"]?.arrayValue?.compactMap(\.stringValue), let firstPath = pathArr.first, !firstPath.isEmpty {
                t["path"] = firstPath
            } else if let pathStr = h2Opts?["path"]?.stringValue, !pathStr.isEmpty {
                t["path"] = pathStr
            }
            if let method = h2Opts?["method"]?.stringValue, !method.isEmpty {
                t["method"] = method
            }
            return t

        case "httpupgrade":
            let wsOpts = dict["ws-opts"]?.dictValue
            let huOpts = dict["httpupgrade-opts"]?.dictValue
            var t: [String: Any] = ["type": "httpupgrade"]
            if let path = [wsOpts?["path"]?.stringValue, huOpts?["path"]?.stringValue]
                .compactMap({ $0 })
                .first(where: { !$0.isEmpty }) {
                t["path"] = path
            }
            let wsHostHeader = wsOpts?["headers"]?.dictValue?
                .first(where: { $0.key.caseInsensitiveCompare("host") == .orderedSame && ($0.value.stringValue?.isEmpty == false) })?
                .value.stringValue
            let huHostHeader = huOpts?["headers"]?.dictValue?
                .first(where: { $0.key.caseInsensitiveCompare("host") == .orderedSame && ($0.value.stringValue?.isEmpty == false) })?
                .value.stringValue
            if let host = [wsHostHeader, huHostHeader, huOpts?["host"]?.stringValue, wsOpts?["host"]?.stringValue]
                .compactMap({ $0 })
                .first(where: { !$0.isEmpty }) {
                t["host"] = host
            }
            return t

        case "quic":
            return ["type": "quic"]

        default:
            return nil
        }
    }

    private static func buildClashMultiplex(_ smux: [String: YAMLValue]?) -> [String: Any]? {
        guard let smux, smux["enabled"]?.boolValue == true else { return nil }
        var mux: [String: Any] = ["enabled": true]
        if let proto = smux["protocol"]?.stringValue, ["h2mux", "smux", "yamux"].contains(proto) {
            mux["protocol"] = proto
        }
        if let maxC = smux["max-connections"]?.intValue, maxC > 0 { mux["max_connections"] = maxC }
        if let minS = smux["min-streams"]?.intValue, minS > 0 { mux["min_streams"] = minS }
        if let maxS = smux["max-streams"]?.intValue, maxS > 0 { mux["max_streams"] = maxS }
        if smux["padding"]?.boolValue == true { mux["padding"] = true }
        if let brutal = smux["brutal-opts"]?.dictValue, brutal["enabled"]?.boolValue == true {
            var b: [String: Any] = ["enabled": true]
            if let up = brutal["up"]?.intValue, up > 0 { b["up_mbps"] = up }
            if let down = brutal["down"]?.intValue, down > 0 { b["down_mbps"] = down }
            mux["brutal"] = b
        }
        return mux
    }

    private static func clashALPNList(_ value: YAMLValue?) -> [String] {
        guard let value else { return [] }
        if let arr = value.arrayValue {
            return arr.compactMap(\.stringValue).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let str = value.stringValue {
            return parseALPNList(str)
        }
        return []
    }

    private static func parseClashWireGuardReserved(_ value: YAMLValue?) -> [Int]? {
        guard let value else { return nil }
        if let arr = value.arrayValue {
            let nums = arr.compactMap(\.intValue).filter { (0...255).contains($0) }
            return nums.count == 3 ? nums : nil
        }
        if let str = value.stringValue {
            return try? parseWireGuardReserved(str) as? [Int]
        }
        return nil
    }

    // MARK: - Shared TLS / Transport / Protocol Normalizers

    private static func buildStandardTLS(
        serverName: String?,
        insecure: Bool,
        disableSNI: Bool,
        alpn: [String],
        fingerprint: String?,
        pinSHA256: String?,
        forceEnable: Bool
    ) -> [String: Any]? {
        let cleanSNI = serverName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanFP = normalizedUTLSFingerprint(fingerprint)
        let hasPin = !(pinSHA256?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        guard forceEnable || !cleanSNI.isEmpty || insecure || disableSNI || !alpn.isEmpty || cleanFP != nil || hasPin else {
            return nil
        }
        var tls: [String: Any] = ["enabled": true]
        if !cleanSNI.isEmpty { tls["server_name"] = cleanSNI }
        if insecure { tls["insecure"] = true }
        if disableSNI { tls["disable_sni"] = true }
        if !alpn.isEmpty { tls["alpn"] = alpn }
        if let cleanFP {
            tls["utls"] = [
                "enabled": true,
                "fingerprint": cleanFP
            ]
        }
        return tls
    }

    private static func buildHysteria2TLS(
        serverName: String?,
        insecure: Bool,
        alpn: [String],
        pinSHA256: String?
    ) throws -> [String: Any]? {
        var tls = buildStandardTLS(
            serverName: serverName,
            insecure: insecure,
            disableSNI: false,
            alpn: alpn,
            fingerprint: nil,
            pinSHA256: pinSHA256,
            forceEnable: true
        ) ?? ["enabled": true]
        if let pinRaw = pinSHA256?.trimmingCharacters(in: .whitespacesAndNewlines), !pinRaw.isEmpty {
            let b64Pin = try normalizePinSHA256ToBase64(pinRaw)
            tls["certificate_public_key_sha256"] = [b64Pin]
        }
        return tls
    }

    private static func normalizePinSHA256ToBase64(_ raw: String) throws -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("sha256/") {
            s = String(s.dropFirst("sha256/".count))
        }
        let hexClean = s.replacingOccurrences(of: ":", with: "")
        if hexClean.count == 64, hexClean.allSatisfy({ $0.isHexDigit }) {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(32)
            var idx = hexClean.startIndex
            while idx < hexClean.endIndex {
                let next = hexClean.index(idx, offsetBy: 2)
                if let byte = UInt8(hexClean[idx..<next], radix: 16) {
                    bytes.append(byte)
                }
                idx = next
            }
            if bytes.count == 32 {
                return Data(bytes).base64EncodedString()
            }
        }
        if let decoded = decodeBase64Tolerant(s), decoded.count == 32 {
            return decoded.base64EncodedString()
        }
        throw TidewayError.invalid("無效的 pinSHA256 憑證指紋：\(raw)")
    }

    private static func buildTransportFromParams(
        network: String?,
        headerType: String?,
        host: String?,
        path: String?,
        serviceName: String?
    ) -> [String: Any]? {
        let net = (network ?? "tcp").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hdr = (headerType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanHost = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPath = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanService = serviceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let effectiveType: String
        if net == "tcp" || net.isEmpty {
            if hdr == "http" {
                effectiveType = "http"
            } else {
                return nil
            }
        } else if net == "h2" {
            effectiveType = "http"
        } else {
            effectiveType = net
        }

        switch effectiveType {
        case "ws":
            var t: [String: Any] = ["type": "ws"]
            if !cleanPath.isEmpty {
                let (strippedPath, ed) = extractWSEarlyData(from: cleanPath)
                t["path"] = strippedPath
                if let ed {
                    t["max_early_data"] = ed
                    t["early_data_header_name"] = "Sec-WebSocket-Protocol"
                }
            }
            if !cleanHost.isEmpty {
                t["headers"] = ["Host": cleanHost]
            }
            return t

        case "grpc":
            var t: [String: Any] = ["type": "grpc"]
            let svc = !cleanService.isEmpty ? cleanService : cleanPath
            if !svc.isEmpty {
                t["service_name"] = svc
            }
            return t

        case "http":
            var t: [String: Any] = ["type": "http"]
            let hosts = cleanHost.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !hosts.isEmpty { t["host"] = hosts }
            if !cleanPath.isEmpty { t["path"] = cleanPath }
            return t

        case "httpupgrade":
            var t: [String: Any] = ["type": "httpupgrade"]
            if !cleanPath.isEmpty { t["path"] = cleanPath }
            if !cleanHost.isEmpty { t["host"] = cleanHost }
            return t

        case "quic":
            return ["type": "quic"]

        default:
            return nil
        }
    }

    private static func extractWSEarlyData(from path: String) -> (path: String, maxEarlyData: Int?) {
        guard let qIdx = path.firstIndex(of: "?") else {
            return (path, nil)
        }
        let basePath = String(path[..<qIdx])
        let query = String(path[path.index(after: qIdx)...])
        var remaining: [String] = []
        var edVal: Int? = nil
        for part in query.split(separator: "&") {
            let comps = part.split(separator: "=", maxSplits: 1)
            if comps.count == 2 && comps[0] == "ed", let n = Int(comps[1]), n > 0 {
                edVal = n
            } else {
                remaining.append(String(part))
            }
        }
        if edVal == nil {
            return (path, nil)
        }
        let rebuilt = remaining.isEmpty ? basePath : "\(basePath)?\(remaining.joined(separator: "&"))"
        return (rebuilt, edVal)
    }

    private static func normalizeHysteria2Ports(_ raw: String?) throws -> [String] {
        guard let raw else { return [] }
        let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var normalized: [String] = []
        for item in items {
            if item.contains(":") || item.contains("-") {
                guard !(item.contains(":") && item.contains("-")) else {
                    throw TidewayError.invalid("無效的 Hysteria 2 埠號範圍：\(item)")
                }
                let sep: Character = item.contains(":") ? ":" : "-"
                let parts = item.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 2,
                      let start = Int(parts[0]), let end = Int(parts[1]),
                      (1...65535).contains(start), (1...65535).contains(end),
                      start <= end else {
                    throw TidewayError.invalid("無效的 Hysteria 2 埠號範圍：\(item)")
                }
                normalized.append("\(start):\(end)")
            } else {
                guard let single = Int(item), (1...65535).contains(single) else {
                    throw TidewayError.invalid("無效的 Hysteria 2 埠號：\(item)")
                }
                normalized.append("\(single):\(single)")
            }
        }
        return normalized
    }

    private static func parseBandwidthMbps(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let digits = trimmed.prefix(while: { $0.isNumber || $0 == "." })
        if let val = Double(digits), val > 0 {
            if trimmed.contains("gbps") {
                return Int(round(val * 1000.0))
            }
            if trimmed.contains("kbps") {
                return max(1, Int(round(val / 1000.0)))
            }
            return Int(round(val))
        }
        return nil
    }

    private static func normalizeCIDR(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("/") {
            _ = try IPNetwork(trimmed)
            return trimmed
        }
        var addr4 = in_addr()
        if trimmed.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
            return "\(trimmed)/32"
        }
        var addr6 = in6_addr()
        if trimmed.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            return "\(trimmed)/128"
        }
        throw TidewayError.invalid("無效的 WireGuard IP 或 CIDR：\(raw)")
    }

    private static func parseWireGuardReserved(_ raw: String) throws -> Any {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(",") {
            let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let ints = parts.compactMap { Int($0) }.filter { (0...255).contains($0) }
            guard ints.count == 3, parts.count == 3 else {
                throw TidewayError.invalid("WireGuard reserved 須為 3 個 0–255 整數或 3-byte Base64")
            }
            return ints
        }
        if let data = decodeBase64Tolerant(trimmed), data.count == 3 {
            return data.map { Int($0) }
        }
        throw TidewayError.invalid("WireGuard reserved 須為 3 個 0–255 整數或 3-byte Base64")
    }

    private static func hasNonEmptyYAMLKeyValue(_ content: String) -> Bool {
        guard let colonIdx = findYAMLKeyColon(in: content) else { return false }
        let valPart = content[content.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
        return !valPart.isEmpty
    }

    private static func normalizedDurationString(_ raw: String?, defaultUnit: String = "s") -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("-") {
            return nil
        }
        let body = trimmed.hasPrefix("+") ? String(trimmed.dropFirst()) : trimmed
        guard !body.isEmpty else {
            return nil
        }
        if let intValue = Int(body) {
            guard intValue > 0 else { return nil }
            return "\(intValue)\(defaultUnit)"
        }
        let isPlainDecimal: Bool = {
            var seenDot = false
            var hasDigit = false
            for ch in body {
                if ch.isASCII && ch.isNumber {
                    hasDigit = true
                } else if ch == "." && !seenDot {
                    seenDot = true
                } else {
                    return false
                }
            }
            return hasDigit && !body.hasSuffix(".")
        }()
        if isPlainDecimal, let doubleValue = Double(body) {
            guard doubleValue.isFinite, doubleValue > 0 else { return nil }
            let normalizedBody = body.hasPrefix(".") ? "0\(body)" : body
            return "\(normalizedBody)\(defaultUnit)"
        }
        // Validate explicit-unit Go time.ParseDuration syntax: ^([0-9]+(\.[0-9]+)?(ns|us|µs|μs|ms|s|m|h))+$
        var idx = body.startIndex
        var totalNumericValue = 0.0
        let units = ["ns", "us", "µs", "μs", "ms", "s", "m", "h"]
        while idx < body.endIndex {
            let numStart = idx
            var intDigits = 0
            while idx < body.endIndex, body[idx].isASCII, body[idx].isNumber {
                intDigits += 1
                idx = body.index(after: idx)
            }
            guard intDigits > 0 else { return nil }
            if idx < body.endIndex, body[idx] == "." {
                idx = body.index(after: idx)
                var fracDigits = 0
                while idx < body.endIndex, body[idx].isASCII, body[idx].isNumber {
                    fracDigits += 1
                    idx = body.index(after: idx)
                }
                guard fracDigits > 0 else { return nil }
            }
            let numStr = String(body[numStart..<idx])
            guard let segmentVal = Double(numStr), segmentVal.isFinite else { return nil }
            totalNumericValue += segmentVal
            guard let matchedUnit = units.first(where: { body[idx...].hasPrefix($0) }) else {
                return nil
            }
            idx = body.index(idx, offsetBy: matchedUnit.count)
        }
        guard totalNumericValue > 0 else { return nil }
        return body
    }

    private static func normalizedVLESSFlow(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let lower = trimmed.lowercased()
        if lower == "xtls-rprx-vision" || lower == "xtls-rprx-vision-udp443" {
            return "xtls-rprx-vision"
        }
        return nil
    }

    private static func normalizedRealityShortID(_ raw: String?) throws -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let isASCIIHex = trimmed.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
        }
        guard isASCIIHex, trimmed.count <= 16 else {
            throw TidewayError.invalid("Reality short_id 須為最多 16 位十六進位字元：\(trimmed)")
        }
        let lowered = trimmed.lowercased()
        return lowered.count % 2 == 1 ? "0\(lowered)" : lowered
    }

    private static func normalizedUTLSFingerprint(_ raw: String?) -> String? {
        guard let fp = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !fp.isEmpty else {
            return nil
        }
        return supportedUTLSFingerprints.contains(fp) ? fp : nil
    }

    private static func normalizedVMessSecurity(_ raw: String?) -> String {
        let clean = (raw ?? "auto").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if clean == "chacha20-ietf-poly1305" {
            return "chacha20-poly1305"
        }
        return validVMessCiphers.contains(clean) ? clean : "auto"
    }

    private static func parseALPNList(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func parseBoolToken(_ raw: String?) -> Bool? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else {
            return nil
        }
        if ["1", "true", "yes", "on"].contains(s) { return true }
        if ["0", "false", "no", "off"].contains(s) { return false }
        return nil
    }

    private static func splitFirstUnescapedSemicolon(_ text: String) -> (String, String?) {
        var escaped = false
        for idx in text.indices {
            let ch = text[idx]
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == ";" {
                let head = String(text[..<idx])
                let tail = String(text[text.index(after: idx)...])
                return (head, tail)
            }
        }
        return (text, nil)
    }

    // MARK: - Low-level Text & JSON Helpers

    private static func stripLeadingJSONCCommentsAndWhitespace(_ text: String) -> String {
        var idx = text.startIndex
        while idx < text.endIndex {
            while idx < text.endIndex && text[idx].isWhitespace {
                idx = text.index(after: idx)
            }
            guard idx < text.endIndex else { break }
            let rest = text[idx...]
            if rest.hasPrefix("//") {
                if let nl = rest.firstIndex(where: \.isNewline) {
                    idx = rest.index(after: nl)
                } else {
                    idx = text.endIndex
                }
            } else if rest.hasPrefix("/*") {
                let afterOpen = rest.index(rest.startIndex, offsetBy: 2)
                if let closeRange = text[afterOpen...].range(of: "*/") {
                    idx = closeRange.upperBound
                } else {
                    break
                }
            } else {
                break
            }
        }
        return String(text[idx...])
    }

    private static func looksLikeHTMLOrXML(_ text: String) -> Bool {
        let lowerPrefix = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1024)).lowercased()
        let markers = ["<!doctype", "<html", "<head", "<body", "<?xml", "<title", "<script", "<svg"]
        if markers.contains(where: { lowerPrefix.hasPrefix($0) }) {
            return true
        }
        for line in text.components(separatedBy: .newlines).prefix(20) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if markers.contains(where: { trimmed.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    private static func isYAMLRootKeyLine(_ line: String) -> Bool {
        guard let first = line.first, !first.isWhitespace, first != "-", first != "#" else { return false }
        let stripped = stripYAMLComment(line).trimmingCharacters(in: .whitespaces)
        guard let colonIdx = stripped.firstIndex(of: ":") else { return false }
        let key = String(stripped[..<colonIdx])
        return !key.isEmpty && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func stripYAMLComment(_ line: String) -> String {
        var quote: Character? = nil
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if escaped { escaped = false; continue }
            if quote == "\"" && ch == "\\" { escaped = true; continue }
            if ch == quote { quote = nil; continue }
            if quote == nil && (ch == "\"" || ch == "'") { quote = ch; continue }
            if quote == nil && ch == "#" {
                let prev = idx > line.startIndex ? line[line.index(before: idx)] : " "
                if idx == line.startIndex || prev.isWhitespace {
                    return String(line[..<idx])
                }
            }
        }
        return line
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            return n.stringValue
        }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            return n.intValue
        }
        if let s = raw as? String {
            return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
