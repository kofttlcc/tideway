import Darwin
import Foundation

public enum TidewayRuleSetFormatKind: String, Codable, Sendable {
    case srsBinary = "srs-binary"
    case singBoxJSON = "sing-box-json"
    case textRuleList = "text-rule-list"
    case clashYAML = "clash-yaml"
}

public struct TidewayConvertedRuleSet: Equatable, Sendable {
    public let kind: TidewayRuleSetFormatKind
    public let ruleCount: Int
    public let singBoxFormat: String
    public let outputBytes: Data
    public let warnings: [String]

    public init(
        kind: TidewayRuleSetFormatKind,
        ruleCount: Int,
        singBoxFormat: String,
        outputBytes: Data,
        warnings: [String]
    ) {
        self.kind = kind
        self.ruleCount = ruleCount
        self.singBoxFormat = singBoxFormat
        self.outputBytes = outputBytes
        self.warnings = warnings
    }
}

public enum TidewayRuleSetConverter {
    public static let maxPayloadBytes = 32 * 1024 * 1024

    private static let allowedHeadlessRuleKeys: Set<String> = [
        "query_type", "network", "domain", "domain_suffix", "domain_keyword", "domain_regex",
        "source_ip_cidr", "ip_cidr", "source_port", "source_port_range", "port", "port_range",
        "process_name", "process_path", "process_path_regex",
        "package_name", "package_name_regex",
        "network_type", "network_is_expensive", "network_is_constrained",
        "wifi_ssid", "wifi_bssid", "network_interface_address", "default_interface_address",
        "invert"
    ]

    private static let fullConfigIndicatorKeys: Set<String> = [
        "inbounds", "outbounds", "route", "dns", "experimental", "endpoints", "services", "log"
    ]

    private static let blockedRemoteRuleSetExtensions: Set<String> = [
        "key", "pem", "p12", "pfx", "keystore",
        "html", "htm", "xhtml", "php", "asp", "aspx", "jsp",
        "exe", "dmg", "pkg", "zip", "tar", "gz", "7z", "rar",
        "png", "jpg", "jpeg", "gif", "webp", "svg", "pdf", "mp4", "mp3"
    ]

    public static func precheckRemoteRuleSetURL(_ url: URL) throws {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, blockedRemoteRuleSetExtensions.contains(ext) {
            throw TidewayError.invalid("遠端規則集網址副檔名「.\(ext)」不相容（僅支援 .srs、.json、.list、.txt、.yaml、.yml 或無副檔名端點），已拒絕保存。")
        }
    }

    public static func validateRemoteRuleSetExtensionCompatibility(
        url: URL,
        converted: TidewayConvertedRuleSet
    ) throws {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return }
        switch converted.kind {
        case .srsBinary:
            if ["json", "jsonc", "txt", "list", "yaml", "yml"].contains(ext) {
                throw TidewayError.invalid("遠端網址副檔名為「.\(ext)」，但實際內容為二進位 .srs，與副檔名不相容，已拒絕保存。")
            }
        case .singBoxJSON:
            if ext == "srs" {
                throw TidewayError.invalid("遠端網址副檔名為「.srs」，但實際內容為文字 JSON（非二進位 .srs），已拒絕保存。")
            }
        case .textRuleList, .clashYAML:
            if ext == "srs" {
                throw TidewayError.invalid("遠端網址副檔名為「.srs」，但實際內容為文字規則清單，請確認網址或改用 .list/.txt/.yaml 來源。")
            }
        }
    }

    public static func compileJSONToSRS(
        jsonBytes: Data,
        workerExecutableURL: URL?,
        timeoutSeconds: TimeInterval = 10
    ) -> Data? {
        guard !jsonBytes.isEmpty,
              let workerURL = workerExecutableURL,
              FileManager.default.isExecutableFile(atPath: workerURL.path) else {
            return nil
        }
        let process = Process()
        process.executableURL = workerURL
        process.arguments = ["--mode", "compile-ruleset", "--input", "-", "--output", "-"]
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }

        let timedOut = LockedTimeoutFlag()
        let timeoutWorkItem = DispatchWorkItem {
            timedOut.mark()
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + max(1.0, timeoutSeconds),
            execute: timeoutWorkItem
        )

        let writeHandle = stdinPipe.fileHandleForWriting
        DispatchQueue.global(qos: .utility).async {
            do {
                try writeHandle.write(contentsOf: jsonBytes)
            } catch {
                // Child may have exited early; waitUntilExit status check will catch failure.
            }
            try? writeHandle.close()
        }

        let srsData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutWorkItem.cancel()
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        guard !timedOut.isTimedOut,
              process.terminationReason == .exit,
              process.terminationStatus == 0,
              isValidSRSBinary(srsData) else {
            return nil
        }
        return srsData
    }

    private final class LockedTimeoutFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flagged = false
        func mark() { lock.withLock { flagged = true } }
        var isTimedOut: Bool { lock.withLock { flagged } }
    }

    private static func isValidSRSBinary(_ data: Data) -> Bool {
        guard data.count >= 6,
              data[0] == 0x53, data[1] == 0x52, data[2] == 0x53,
              (1...5).contains(data[3]) else {
            return false
        }
        let cmf = data[4]
        let flg = data[5]
        let isDeflate = (cmf & 0x0F) == 8
        let validWindow = (cmf >> 4) <= 7
        let checksumValid = ((UInt16(cmf) << 8) | UInt16(flg)) % 31 == 0
        return isDeflate && validWindow && checksumValid
    }

    public static func sniffAndCompile(data: Data, sourceName: String? = nil) throws -> TidewayConvertedRuleSet {
        guard !data.isEmpty else {
            throw TidewayError.invalid("規則集內容為空")
        }
        guard data.count <= maxPayloadBytes else {
            throw TidewayError.invalid("規則集檔案大小超過 32 MiB 上限")
        }

        // 1. Check .srs binary magic header ("SRS" + version 1...5 + valid RFC 1950 zlib header)
        if data.count >= 3 && data[0] == 0x53 && data[1] == 0x52 && data[2] == 0x53 {
            guard data.count >= 6 else {
                throw TidewayError.invalid("無效的 .srs 二進位規則集：檔頭長度不足")
            }
            let version = data[3]
            guard (1...5).contains(version) else {
                throw TidewayError.invalid("不支援的 .srs 版本號：\(version)")
            }
            let cmf = data[4]
            let flg = data[5]
            let isDeflate = (cmf & 0x0F) == 8
            let validWindow = (cmf >> 4) <= 7
            let checksumValid = ((UInt16(cmf) << 8) | UInt16(flg)) % 31 == 0
            guard isDeflate && validWindow && checksumValid else {
                throw TidewayError.invalid("無效或損壞的 .srs 二進位規則集壓縮檔頭")
            }
            return TidewayConvertedRuleSet(
                kind: .srsBinary,
                ruleCount: 0,
                singBoxFormat: "binary",
                outputBytes: data,
                warnings: []
            )
        }

        // 2. Strip optional UTF-8 BOM and ensure valid UTF-8 text without NUL bytes
        var textBytes = data
        if textBytes.count >= 3 && textBytes[0] == 0xEF && textBytes[1] == 0xBB && textBytes[2] == 0xBF {
            textBytes = Data(textBytes.dropFirst(3))
        }
        guard !textBytes.isEmpty else {
            throw TidewayError.invalid("規則集內容為空")
        }
        guard !textBytes.contains(0), let text = String(data: textBytes, encoding: .utf8) else {
            throw TidewayError.invalid("規則集不是有效的 .srs 二進位檔或 UTF-8 文字檔")
        }

        // 3. Reject HTML / XML error responses immediately
        if looksLikeHTMLOrXML(text) {
            throw TidewayError.invalid("偵測到 HTML 或 XML 網頁內容（可能是伺服器錯誤頁或驗證頁），已拒絕保存")
        }

        // 4. Try native sing-box JSON / JSONC rule-set
        let jsonPeek = stripLeadingJSONCCommentsAndWhitespace(text)
        let looksLikeJSON = jsonPeek.hasPrefix("{") || jsonPeek.hasPrefix("[")
        if looksLikeJSON || (sourceName?.lowercased().hasSuffix(".json") == true) {
            if let jsonData = try? JSONCDocument(textBytes).jsonData(),
               let parsed = try? JSONSerialization.jsonObject(with: jsonData) {
                if let root = parsed as? [String: Any] {
                    if !fullConfigIndicatorKeys.isDisjoint(with: root.keys) {
                        throw TidewayError.invalid("偵測到完整 sing-box 設定檔而非規則集 (Rule-Set)")
                    }
                    guard let versionNum = root["version"] as? NSNumber,
                          CFGetTypeID(versionNum) != CFBooleanGetTypeID(),
                          !CFNumberIsFloatType(versionNum as CFNumber),
                          (1...5).contains(versionNum.int64Value) else {
                        throw TidewayError.invalid("sing-box JSON 規則集缺少有效的 version（須為 1–5 整數）")
                    }
                    guard let rules = root["rules"] as? [[String: Any]], !rules.isEmpty else {
                        throw TidewayError.invalid("sing-box JSON 規則集缺少非空的 rules 陣列")
                    }
                    for (idx, rule) in rules.enumerated() {
                        try validateHeadlessRule(rule, path: "rules[\(idx)]")
                    }
                    return TidewayConvertedRuleSet(
                        kind: .singBoxJSON,
                        ruleCount: rules.count,
                        singBoxFormat: "source",
                        outputBytes: jsonData,
                        warnings: []
                    )
                }
                throw TidewayError.invalid("無效的 JSON 規則集結構（頂層必須為物件）")
            }
            if looksLikeJSON {
                throw TidewayError.invalid("JSON 規則集語法無效，無法解析")
            }
        }

        // 5. Detect Clash YAML vs .txt / .list
        let ext = (sourceName.map { URL(fileURLWithPath: $0).pathExtension.lowercased() }) ?? ""
        let lines = text.components(separatedBy: .newlines)
        let isYAMLByContent = containsYAMLRootKey(lines)
        let isYAML = ["yaml", "yml"].contains(ext) || isYAMLByContent

        if isYAML {
            let compiled = try compileClashYAML(lines: lines)
            return compiled
        }

        return try compileTextRuleList(lines: lines)
    }

    // MARK: - HTML / YAML Detection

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
        let headLines = text.components(separatedBy: .newlines).prefix(20)
        for line in headLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if markers.contains(where: { trimmed.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    private static func containsYAMLRootKey(_ lines: [String]) -> Bool {
        for raw in lines {
            let trimmed = stripYAMLComment(raw).trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed == "payload:" || trimmed.hasPrefix("payload:") {
                return true
            }
            if ["proxies:", "proxy-groups:", "rules:", "mixed-port:", "port:"].contains(where: { trimmed == $0 || trimmed.hasPrefix($0 + " ") }) {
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
        var quote: Character?
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if escaped { escaped = false; continue }
            if quote != nil && ch == "\\" { escaped = true; continue }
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

    // MARK: - Clash YAML Compilation

    private static func compileClashYAML(lines: [String]) throws -> TidewayConvertedRuleSet {
        var collector = RuleCollector()
        var inPayload = false
        var foundPayload = false

        for (index, rawLine) in lines.enumerated() {
            let lineNumber = index + 1
            let cleaned = stripYAMLComment(rawLine).trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty { continue }

            if !inPayload {
                if cleaned == "payload:" || cleaned.hasPrefix("payload:") {
                    foundPayload = true
                    inPayload = true
                    let after = String(cleaned.dropFirst("payload:".count)).trimmingCharacters(in: .whitespaces)
                    if after == "[]" {
                        throw TidewayError.invalid("Clash YAML 規則集 payload 為空")
                    }
                    if !after.isEmpty && !after.hasPrefix("#") {
                        throw TidewayError.invalid("第 \(lineNumber) 行：不支援的 Clash YAML payload 行內格式")
                    }
                    continue
                }
                if isYAMLRootKeyLine(rawLine) {
                    let keyName = cleaned.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
                    if ["proxies", "proxy-groups", "rules", "port", "mixed-port", "socks-port"].contains(keyName) {
                        throw TidewayError.invalid("偵測到 Clash 主設定檔（\(keyName):）而非含 payload: 區段的規則集")
                    }
                }
                continue
            }

            if isYAMLRootKeyLine(rawLine) {
                inPayload = false
                continue
            }

            guard cleaned.hasPrefix("-") else {
                throw TidewayError.invalid("第 \(lineNumber) 行：Clash YAML payload 項目須以 '-' 開頭")
            }
            var item = String(cleaned.dropFirst()).trimmingCharacters(in: .whitespaces)
            if (item.hasPrefix("'") && item.hasSuffix("'") && item.count >= 2) ||
               (item.hasPrefix("\"") && item.hasSuffix("\"") && item.count >= 2) {
                item = String(item.dropFirst().dropLast())
            }
            item = item.trimmingCharacters(in: .whitespaces)
            if item.isEmpty { continue }

            try parseRuleOrLiteral(item, lineNumber: lineNumber, bareDomainIsExact: true, into: &collector)
        }

        guard foundPayload else {
            throw TidewayError.invalid("YAML 規則集缺少 payload: 區段")
        }
        let (rules, warnings) = try collector.buildHeadlessRules()
        let outputBytes = try encodePlainRuleSet(rules: rules)
        return TidewayConvertedRuleSet(
            kind: .clashYAML,
            ruleCount: collector.itemCount,
            singBoxFormat: "source",
            outputBytes: outputBytes,
            warnings: warnings
        )
    }

    // MARK: - Text / .list Compilation

    private static func compileTextRuleList(lines: [String]) throws -> TidewayConvertedRuleSet {
        var collector = RuleCollector()

        for (index, rawLine) in lines.enumerated() {
            let lineNumber = index + 1
            let trimmedRaw = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmedRaw.isEmpty || trimmedRaw.hasPrefix("#") || trimmedRaw.hasPrefix("//") || trimmedRaw.hasPrefix(";") {
                continue
            }
            let content: String
            do {
                content = try TidewayLexer.withoutComment(rawLine)
            } catch {
                throw TidewayError.invalid("第 \(lineNumber) 行：引號未閉合或註解格式無效")
            }
            if content.isEmpty { continue }

            try parseRuleOrLiteral(content, lineNumber: lineNumber, bareDomainIsExact: false, into: &collector)
        }

        let (rules, warnings) = try collector.buildHeadlessRules()
        let outputBytes = try encodePlainRuleSet(rules: rules)
        return TidewayConvertedRuleSet(
            kind: .textRuleList,
            ruleCount: collector.itemCount,
            singBoxFormat: "source",
            outputBytes: outputBytes,
            warnings: warnings
        )
    }

    // MARK: - Line Parser

    private static func splitRegexRuleFields(_ line: String) throws -> [String] {
        guard let firstComma = line.firstIndex(of: ",") else {
            return [line.trimmingCharacters(in: .whitespaces)]
        }
        let ruleType = String(line[..<firstComma]).trimmingCharacters(in: .whitespaces)
        let rest = String(line[line.index(after: firstComma)...]).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("\"") || rest.hasPrefix("'") {
            return try TidewayLexer.fields(line)
        }

        // Unquoted regex rule value: preserve commas inside [...], (...), and RE2 {m,n} quantifiers
        var fields: [String] = [ruleType]
        var current = ""
        let chars = Array(rest)
        var i = 0
        var parenDepth = 0
        var inCharClass = false
        var inLiteralQuote = false
        var escaped = false

        while i < chars.count {
            let ch = chars[i]
            if inLiteralQuote {
                if ch == "\\" && i + 1 < chars.count && chars[i + 1] == "E" {
                    current.append("\\")
                    current.append("E")
                    inLiteralQuote = false
                    i += 2
                    continue
                }
                current.append(ch)
                i += 1
                continue
            }
            if escaped {
                if !inCharClass && ch == "Q" {
                    current.append(ch)
                    escaped = false
                    inLiteralQuote = true
                    i += 1
                    continue
                }
                current.append(ch)
                escaped = false
                i += 1
                continue
            }
            if ch == "\\" {
                current.append(ch)
                escaped = true
                i += 1
                continue
            }
            if inCharClass {
                if ch == "[" && i + 1 < chars.count && chars[i + 1] == ":" {
                    var k = i + 2
                    if k < chars.count && chars[k] == "^" { k += 1 }
                    let nameStart = k
                    while k < chars.count && chars[k].isASCII && chars[k].isLetter {
                        k += 1
                    }
                    if k > nameStart && k + 1 < chars.count && chars[k] == ":" && chars[k + 1] == "]" {
                        current.append(contentsOf: chars[i...(k + 1)])
                        i = k + 2
                        continue
                    }
                }
                if ch == "]" {
                    inCharClass = false
                }
                current.append(ch)
                i += 1
                continue
            }
            if ch == "[" {
                inCharClass = true
                current.append(ch)
                i += 1
                if i < chars.count && chars[i] == "^" {
                    current.append(chars[i])
                    i += 1
                }
                if i < chars.count && chars[i] == "]" {
                    current.append(chars[i])
                    i += 1
                }
                continue
            }
            if ch == "(" {
                parenDepth += 1
                current.append(ch)
                i += 1
                continue
            }
            if ch == ")" {
                if parenDepth > 0 { parenDepth -= 1 }
                current.append(ch)
                i += 1
                continue
            }
            if ch == "{" && parenDepth == 0 {
                // Check for RE2 quantifier {m}, {m,}, or {m,n}
                var j = i + 1
                var mDigits = 0
                while j < chars.count, chars[j].isASCII, chars[j].isNumber {
                    mDigits += 1
                    j += 1
                }
                if mDigits > 0 && j < chars.count {
                    if chars[j] == "," {
                        j += 1
                        while j < chars.count, chars[j].isASCII, chars[j].isNumber {
                            j += 1
                        }
                    }
                    if j < chars.count && chars[j] == "}" {
                        current.append(contentsOf: chars[i...j])
                        i = j + 1
                        continue
                    }
                }
            }
            if ch == "," && parenDepth == 0 {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                i += 1
                continue
            }
            current.append(ch)
            i += 1
        }
        guard !escaped else {
            throw TidewayError.invalid("trailing escape")
        }
        fields.append(current.trimmingCharacters(in: .whitespaces))
        return fields
    }

    private static func parseRuleOrLiteral(
        _ line: String,
        lineNumber: Int,
        bareDomainIsExact: Bool,
        into collector: inout RuleCollector
    ) throws {
        if line.contains("<") || line.contains(">") {
            throw TidewayError.invalid("第 \(lineNumber) 行：包含非規則集字元（疑為 HTML 或設定檔片段）")
        }

        let isPlainRegexRule = line.hasPrefix("regexp:")
        let isCommaRegexRule: Bool = {
            guard !isPlainRegexRule, let comma = line.firstIndex(of: ",") else { return false }
            let prefix = line[..<comma].trimmingCharacters(in: .whitespaces).uppercased()
            return prefix == "DOMAIN-REGEX" || prefix == "PROCESS-PATH-REGEX"
        }()

        if !isCommaRegexRule && !isPlainRegexRule && (line.contains("{") || line.contains("}")) {
            throw TidewayError.invalid("第 \(lineNumber) 行：包含非規則集字元（疑為 HTML 或設定檔片段）")
        }

        if !isPlainRegexRule && line.contains(",") {
            let rawFields: [String]
            do {
                rawFields = isCommaRegexRule ? try splitRegexRuleFields(line) : try TidewayLexer.fields(line)
            } catch {
                throw TidewayError.invalid("第 \(lineNumber) 行：規則欄位語法無效")
            }
            guard rawFields.count >= 2 else {
                throw TidewayError.invalid("第 \(lineNumber) 行：規則欄位不足（預期至少包含類型與值）")
            }

            let ruleType = rawFields[0].trimmingCharacters(in: .whitespaces).uppercased()
            let rawValue: String
            do {
                rawValue = try TidewayLexer.unquote(rawFields[1].trimmingCharacters(in: .whitespaces))
            } catch {
                throw TidewayError.invalid("第 \(lineNumber) 行：規則值引號無效")
            }
            guard !rawValue.isEmpty else {
                throw TidewayError.invalid("第 \(lineNumber) 行：規則值不可為空")
            }

            if rawFields.count > 2 {
                let tail = rawFields.dropFirst(2).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                for opt in tail where !opt.isEmpty {
                    if opt == "no-resolve" || opt == "no_resolve" {
                        continue
                    }
                    throw TidewayError.invalid("第 \(lineNumber) 行：規則集不支援附加選項或策略欄位「\(opt)」")
                }
            }

            switch ruleType {
            case "DOMAIN":
                let normalized = normalizeDomainValue(rawValue)
                guard isValidDomainHost(normalized) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域名稱「\(rawValue)」")
                }
                collector.addString(key: "domain", value: normalized)

            case "DOMAIN-SUFFIX":
                let normalized = normalizeDomainSuffixValue(rawValue)
                guard isValidDomainHost(normalized) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域後綴「\(rawValue)」")
                }
                collector.addString(key: "domain_suffix", value: normalized)

            case "DOMAIN-KEYWORD":
                let kw = rawValue.lowercased()
                guard !kw.contains(where: \.isWhitespace) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域關鍵字「\(rawValue)」")
                }
                collector.addString(key: "domain_keyword", value: kw)

            case "DOMAIN-REGEX":
                guard !(rawValue.hasPrefix("{") && rawValue.hasSuffix("}") && rawValue.contains(":")),
                      CoreNetworkHelpers.isValidRE2(rawValue) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的 RE2 正則表達式「\(rawValue)」")
                }
                collector.addString(key: "domain_regex", value: rawValue)

            case "IP-CIDR":
                let cidr = try normalizeCIDR(rawValue, requireIPv6: false, lineNumber: lineNumber)
                collector.addString(key: "ip_cidr", value: cidr)

            case "IP-CIDR6":
                let cidr = try normalizeCIDR(rawValue, requireIPv6: true, lineNumber: lineNumber)
                collector.addString(key: "ip_cidr", value: cidr)

            case "SRC-IP", "SRC-IP-CIDR":
                let cidr = try normalizeCIDR(rawValue, requireIPv6: false, lineNumber: lineNumber)
                collector.addString(key: "source_ip_cidr", value: cidr)

            case "DST-PORT", "DEST-PORT":
                try addPortToken(rawValue, singleKey: "port", rangeKey: "port_range", lineNumber: lineNumber, into: &collector)

            case "SRC-PORT":
                try addPortToken(rawValue, singleKey: "source_port", rangeKey: "source_port_range", lineNumber: lineNumber, into: &collector)

            case "PROTOCOL":
                let net = rawValue.lowercased()
                guard ["tcp", "udp"].contains(net) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的協定「\(rawValue)」")
                }
                collector.addString(key: "network", value: net)

            case "PROCESS-NAME":
                let compiled: [String: Any]
                do {
                    compiled = try CoreNetworkHelpers.ruleMatch(type: "PROCESS-NAME", value: rawValue)
                } catch {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的程序名稱規則「\(rawValue)」")
                }
                for (k, v) in compiled {
                    if let str = v as? String {
                        collector.addString(key: k, value: str)
                    }
                }

            case "PROCESS-PATH":
                guard rawValue.hasPrefix("/"), rawValue.contains(where: { $0 != "/" }) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：PROCESS-PATH 須以 / 開頭")
                }
                collector.addString(key: "process_path", value: rawValue)

            case "PROCESS-PATH-REGEX":
                guard !(rawValue.hasPrefix("{") && rawValue.hasSuffix("}") && rawValue.contains(":")),
                      CoreNetworkHelpers.isValidRE2(rawValue) else {
                    throw TidewayError.invalid("第 \(lineNumber) 行：無效的程序路徑正則「\(rawValue)」")
                }
                collector.addString(key: "process_path_regex", value: rawValue)

            default:
                throw TidewayError.unsupported("第 \(lineNumber) 行：規則集不支援規則類型「\(ruleType)」")
            }
            return
        }

        // Plain line (no comma): v2ray-rules-dat / domain list / Clash domain behavior / CIDR
        guard !line.contains(where: \.isWhitespace) else {
            throw TidewayError.invalid("第 \(lineNumber) 行：無法辨識的規則行「\(line)」")
        }

        if line.hasPrefix("full:") {
            let host = normalizeDomainValue(String(line.dropFirst(5)))
            guard isValidDomainHost(host) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 full: 網域「\(line)」")
            }
            collector.addString(key: "domain", value: host)
        } else if line.hasPrefix("domain:") {
            let host = normalizeDomainSuffixValue(String(line.dropFirst(7)))
            guard isValidDomainHost(host) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 domain: 網域後綴「\(line)」")
            }
            collector.addString(key: "domain_suffix", value: host)
        } else if line.hasPrefix("keyword:") {
            let kw = String(line.dropFirst(8)).lowercased()
            guard !kw.isEmpty else {
                throw TidewayError.invalid("第 \(lineNumber) 行：keyword: 不可為空")
            }
            collector.addString(key: "domain_keyword", value: kw)
        } else if line.hasPrefix("regexp:") {
            let rx = String(line.dropFirst(7))
            guard !rx.isEmpty,
                  !(rx.hasPrefix("{") && rx.hasSuffix("}") && rx.contains(":")),
                  CoreNetworkHelpers.isValidRE2(rx) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 regexp: 正則表達式「\(line)」")
            }
            collector.addString(key: "domain_regex", value: rx)
        } else if line.hasPrefix("+.") || line.hasPrefix("*.") {
            let host = normalizeDomainSuffixValue(String(line.dropFirst(2)))
            guard isValidDomainHost(host) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域後綴「\(line)」")
            }
            collector.addString(key: "domain_suffix", value: host)
        } else if line.hasPrefix(".") {
            let host = normalizeDomainSuffixValue(String(line.dropFirst(1)))
            guard isValidDomainHost(host) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域後綴「\(line)」")
            }
            collector.addString(key: "domain_suffix", value: host)
        } else if let cidr = try? normalizeCIDR(line, requireIPv6: false, lineNumber: lineNumber) {
            collector.addString(key: "ip_cidr", value: cidr)
        } else {
            let host = normalizeDomainValue(line)
            guard isValidDomainHost(host) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的網域或 IP 項目「\(line)」")
            }
            collector.addString(key: bareDomainIsExact ? "domain" : "domain_suffix", value: host)
        }
    }

    // MARK: - Collectors & Validators

    private struct RuleCollector {
        private var stringBuckets: [String: [String]] = [:]
        private var stringSeen: [String: Set<String>] = [:]
        private var intBuckets: [String: [Int]] = [:]
        private var intSeen: [String: Set<Int>] = [:]
        private(set) var itemCount: Int = 0

        mutating func addString(key: String, value: String) {
            var seen = stringSeen[key] ?? []
            if seen.insert(value).inserted {
                stringSeen[key] = seen
                stringBuckets[key, default: []].append(value)
                itemCount += 1
            }
        }

        mutating func addInt(key: String, value: Int) {
            var seen = intSeen[key] ?? []
            if seen.insert(value).inserted {
                intSeen[key] = seen
                intBuckets[key, default: []].append(value)
                itemCount += 1
            }
        }

        func buildHeadlessRules() throws -> ([[String: Any]], [String]) {
            guard itemCount > 0 else {
                throw TidewayError.invalid("規則集未包含任何有效規則")
            }
            let orderedKeys = [
                "domain",
                "domain_suffix",
                "domain_keyword",
                "domain_regex",
                "ip_cidr",
                "source_ip_cidr",
                "port",
                "port_range",
                "source_port",
                "source_port_range",
                "network",
                "process_name",
                "process_path",
                "process_path_regex"
            ]
            var rules: [[String: Any]] = []
            for key in orderedKeys {
                if let strs = stringBuckets[key], !strs.isEmpty {
                    rules.append([key: strs])
                } else if let ints = intBuckets[key], !ints.isEmpty {
                    rules.append([key: ints])
                }
            }
            return (rules, [])
        }
    }

    private static func encodePlainRuleSet(rules: [[String: Any]]) throws -> Data {
        let payload: [String: Any] = [
            "version": 3,
            "rules": rules
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func isJSONBool(_ value: Any) -> Bool {
        guard let num = value as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func strictUInt16(_ value: Any) -> Int? {
        guard let num = value as? NSNumber,
              CFGetTypeID(num) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(num as CFNumber) else {
            return nil
        }
        let i64 = num.int64Value
        guard (0...65535).contains(i64) else { return nil }
        return Int(i64)
    }

    @discardableResult
    private static func validateStringOrArray(
        _ value: Any,
        path: String,
        allowed: Set<String>? = nil
    ) throws -> [String] {
        let items: [String]
        if let str = value as? String {
            guard !str.isEmpty else {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path) 不可為空字串")
            }
            items = [str]
        } else if let arr = value as? [Any], !arr.isEmpty {
            var collected: [String] = []
            collected.reserveCapacity(arr.count)
            for elem in arr {
                guard let str = elem as? String, !str.isEmpty else {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path) 陣列元素須為非空字串")
                }
                collected.append(str)
            }
            items = collected
        } else {
            throw TidewayError.invalid("sing-box JSON 規則集 \(path) 欄位型別無效（預期非空字串或非空字串陣列）")
        }
        if let allowed {
            for item in items where !allowed.contains(item) {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path) 包含不支援的值「\(item)」")
            }
        }
        return items
    }

    private static func validateUInt16OrArray(_ value: Any, path: String) throws {
        if strictUInt16(value) != nil {
            return
        }
        if let arr = value as? [Any], !arr.isEmpty, arr.allSatisfy({ strictUInt16($0) != nil }) {
            return
        }
        throw TidewayError.invalid("sing-box JSON 規則集 \(path) 欄位型別無效（預期 0–65535 整數或非空整數陣列）")
    }

    private static let allowedDNSQueryTypeStrings: Set<String> = [
        "A", "AAAA", "AFSDB", "AMTRELAY", "ANY", "APL", "ATMA", "AVC", "AXFR",
        "CAA", "CDNSKEY", "CDS", "CERT", "CNAME", "CSYNC", "DHCID", "DLV", "DNAME",
        "DNSKEY", "DS", "EID", "EUI48", "EUI64", "GID", "GPOS", "HINFO", "HIP",
        "HTTPS", "IPSECKEY", "ISDN", "IXFR", "KEY", "KX", "L32", "L64", "LOC", "LP",
        "MAILA", "MAILB", "MB", "MD", "MF", "MG", "MINFO", "MR", "MX", "NAPTR",
        "NID", "NIMLOC", "NINFO", "NS", "NSAP-PTR", "NSEC", "NSEC3", "NSEC3PARAM",
        "NULL", "NXNAME", "NXT", "None", "OPENPGPKEY", "OPT", "PTR", "PX",
        "RESINFO", "RKEY", "RP", "RRSIG", "RT", "Reserved", "SIG", "SMIMEA", "SOA",
        "SPF", "SRV", "SSHFP", "SVCB", "TA", "TALINK", "TKEY", "TLSA", "TSIG",
        "TXT", "UID", "UINFO", "UNSPEC", "URI", "X25", "ZONEMD"
    ]

    private static func validateQueryTypeOrArray(_ value: Any, path: String) throws {
        func isValidQueryTypeElement(_ elem: Any) -> Bool {
            if strictUInt16(elem) != nil { return true }
            if let str = elem as? String {
                return allowedDNSQueryTypeStrings.contains(str)
            }
            return false
        }
        if isValidQueryTypeElement(value) {
            return
        }
        if let arr = value as? [Any], !arr.isEmpty, arr.allSatisfy(isValidQueryTypeElement) {
            return
        }
        throw TidewayError.invalid("sing-box JSON 規則集 \(path) 欄位型別無效（預期有效 DNSQueryType 名稱、0–65535 整數或非空陣列）")
    }

    private static func isValidSingBoxPortRange(_ raw: String) -> Bool {
        guard let colonIdx = raw.firstIndex(of: ":") else {
            return false
        }
        func parseUInt16Digits(_ slice: Substring) -> UInt16? {
            guard !slice.isEmpty, slice.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            return UInt16(slice)
        }
        if colonIdx > raw.startIndex {
            guard parseUInt16Digits(raw[..<colonIdx]) != nil else {
                return false
            }
        }
        let afterColon = raw.index(after: colonIdx)
        if afterColon < raw.endIndex {
            guard parseUInt16Digits(raw[afterColon...]) != nil else {
                return false
            }
        }
        return true
    }

    private static func isValidStrictCIDRPrefix(_ prefixStr: Substring) -> Bool {
        !prefixStr.isEmpty &&
        prefixStr.allSatisfy({ $0.isASCII && $0.isNumber }) &&
        (prefixStr.count == 1 || prefixStr.first != "0")
    }

    private static func validatePrefixable(_ raw: String, path: String) throws {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2 else {
            throw TidewayError.invalid("sing-box JSON 規則集 \(path) 包含無效 CIDR「\(raw)」")
        }
        if parts.count == 2 {
            guard isValidStrictCIDRPrefix(parts[1]) else {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path) 包含無效 CIDR 前綴「\(raw)」")
            }
        }
        do {
            _ = try IPNetwork(raw)
        } catch {
            throw TidewayError.invalid("sing-box JSON 規則集 \(path) 包含無效 CIDR/IP「\(raw)」")
        }
    }

    private static func validateHeadlessRule(_ dict: [String: Any], path: String) throws {
        guard !dict.isEmpty else {
            throw TidewayError.invalid("sing-box JSON 規則集 \(path) 不可為空物件")
        }
        if let rawType = dict["type"] {
            guard let type = rawType as? String else {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path).type 須為字串")
            }
            if type == "logical" {
                let allowedLogicalKeys: Set<String> = ["type", "mode", "rules", "invert"]
                for key in dict.keys where !allowedLogicalKeys.contains(key) {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path) 的 logical 規則包含不支援的欄位「\(key)」")
                }
                guard let mode = dict["mode"] as? String, ["and", "or"].contains(mode) else {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path) 的 logical 規則缺少有效 mode")
                }
                if let rawInvert = dict["invert"], !isJSONBool(rawInvert) {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path).invert 須為布林值")
                }
                guard let rawChildren = dict["rules"] as? [Any], !rawChildren.isEmpty else {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path) 的 logical 規則缺少非空 rules")
                }
                for (i, rawChild) in rawChildren.enumerated() {
                    guard let child = rawChild as? [String: Any] else {
                        throw TidewayError.invalid("sing-box JSON 規則集 \(path).rules[\(i)] 須為物件")
                    }
                    try validateHeadlessRule(child, path: "\(path).rules[\(i)]")
                }
                return
            }
            guard type == "default" || type == "" else {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path) 不支援 type=\(type)")
            }
        }

        let allowedInterfaceTypes: Set<String> = ["cellular", "ethernet", "other", "wifi"]
        let allowedNetworks: Set<String> = ["tcp", "udp", "icmp"]
        var hasMatchKey = false

        for (key, value) in dict {
            if key == "type" { continue }
            guard allowedHeadlessRuleKeys.contains(key) else {
                throw TidewayError.invalid("sing-box JSON 規則集 \(path) 包含不支援的欄位「\(key)」")
            }
            if key != "invert" {
                if key == "network_is_expensive" || key == "network_is_constrained" {
                    if (value as? Bool) == true {
                        hasMatchKey = true
                    }
                } else {
                    hasMatchKey = true
                }
            }

            switch key {
            case "invert", "network_is_expensive", "network_is_constrained":
                guard isJSONBool(value) else {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path).\(key) 須為布林值")
                }
            case "port", "source_port":
                try validateUInt16OrArray(value, path: "\(path).\(key)")
            case "port_range", "source_port_range":
                let items = try validateStringOrArray(value, path: "\(path).\(key)")
                for item in items where !isValidSingBoxPortRange(item) {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path).\(key) 包含無效埠號範圍「\(item)」")
                }
            case "query_type":
                try validateQueryTypeOrArray(value, path: "\(path).query_type")
            case "network":
                try validateStringOrArray(value, path: "\(path).network", allowed: allowedNetworks)
            case "network_type":
                try validateStringOrArray(value, path: "\(path).network_type", allowed: allowedInterfaceTypes)
            case "network_interface_address":
                guard let map = value as? [String: Any], !map.isEmpty else {
                    throw TidewayError.invalid("sing-box JSON 規則集 \(path).network_interface_address 須為非空物件")
                }
                for (iface, addrVal) in map {
                    guard allowedInterfaceTypes.contains(iface) else {
                        throw TidewayError.invalid("sing-box JSON 規則集 \(path).network_interface_address 包含無效介面類型「\(iface)」")
                    }
                    let items = try validateStringOrArray(addrVal, path: "\(path).network_interface_address.\(iface)")
                    for item in items {
                        try validatePrefixable(item, path: "\(path).network_interface_address.\(iface)")
                    }
                }
            case "default_interface_address":
                let items = try validateStringOrArray(value, path: "\(path).default_interface_address")
                for item in items {
                    try validatePrefixable(item, path: "\(path).default_interface_address")
                }
            case "ip_cidr", "source_ip_cidr":
                let items = try validateStringOrArray(value, path: "\(path).\(key)")
                for item in items {
                    try validatePrefixable(item, path: "\(path).\(key)")
                }
            case "domain_regex", "process_path_regex", "package_name_regex":
                let items = try validateStringOrArray(value, path: "\(path).\(key)")
                for item in items {
                    guard CoreNetworkHelpers.isValidRE2(item) else {
                        throw TidewayError.invalid("sing-box JSON 規則集 \(path).\(key) 包含無效正則「\(item)」")
                    }
                }
            default:
                _ = try validateStringOrArray(value, path: "\(path).\(key)")
            }
        }
        guard hasMatchKey else {
            throw TidewayError.invalid("sing-box JSON 規則集 \(path) 未包含任何比對條件")
        }
    }

    private static func normalizeDomainValue(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private static func normalizeDomainSuffixValue(_ raw: String) -> String {
        var s = normalizeDomainValue(raw)
        if s.hasPrefix("*.") { s = String(s.dropFirst(2)) }
        if s.hasPrefix("+.") { s = String(s.dropFirst(2)) }
        while s.hasPrefix(".") { s.removeFirst() }
        return s
    }

    private static func isValidDomainHost(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= 253 else { return false }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" &&
            label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    private static func normalizeCIDR(_ raw: String, requireIPv6: Bool, lineNumber: Int) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if requireIPv6 && !trimmed.contains(":") {
            throw TidewayError.invalid("第 \(lineNumber) 行：無效的 IPv6 CIDR「\(raw)」")
        }
        if trimmed.contains("/") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 CIDR「\(raw)」")
            }
            guard isValidStrictCIDRPrefix(parts[1]) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 CIDR 前綴「\(raw)」")
            }
            do {
                _ = try IPNetwork(trimmed)
                return trimmed
            } catch {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的 CIDR「\(raw)」")
            }
        }
        var addr4 = in_addr()
        if !requireIPv6 && trimmed.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
            return "\(trimmed)/32"
        }
        var addr6 = in6_addr()
        if trimmed.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            return "\(trimmed)/128"
        }
        throw TidewayError.invalid("第 \(lineNumber) 行：無效的 IP 或 CIDR「\(raw)」")
    }

    private static func addPortToken(
        _ raw: String,
        singleKey: String,
        rangeKey: String,
        lineNumber: Int,
        into collector: inout RuleCollector
    ) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") || trimmed.contains("-") {
            guard !(trimmed.contains(":") && trimmed.contains("-")) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的埠號範圍「\(raw)」")
            }
            let sep: Character = trimmed.contains(":") ? ":" : "-"
            let parts = trimmed.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2,
                  !parts[0].isEmpty, !parts[1].isEmpty,
                  parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                  parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let start = Int(parts[0]), let end = Int(parts[1]),
                  (0...65535).contains(start), (0...65535).contains(end),
                  start <= end else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的埠號範圍「\(raw)」")
            }
            collector.addString(key: rangeKey, value: "\(start):\(end)")
        } else {
            guard !trimmed.isEmpty,
                  trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let port = Int(trimmed), (0...65535).contains(port) else {
                throw TidewayError.invalid("第 \(lineNumber) 行：無效的埠號「\(raw)」")
            }
            collector.addInt(key: singleKey, value: port)
        }
    }
}
