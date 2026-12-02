import Foundation

public struct TidewayEntry: Codable, Equatable, Sendable {
    public let section: String
    public let text: String
    public let line: Int
    public let source: String
}
public struct TidewayDocument: Sendable {
    public let original: String
    public let source: String
    public let metadata: [String: String]
    public let entries: [TidewayEntry]
    public init(composedEntries:[TidewayEntry]) {
        original="";source="module-composition";metadata=[:];entries=composedEntries
    }
    public init(_ text: String, source: String) throws {
        guard text.utf8.count <= 16 * 1024 * 1024 else { throw TidewayError.invalid("profile size") }
        original = text; self.source = source
        var metadata = [String: String](), entries = [TidewayEntry](), section = ""
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#!") || line.hasPrefix("//!") {
                let directive = String(line.dropFirst(line.hasPrefix("#!") ? 2 : 3))
                if directive.hasPrefix("REQUIREMENT ") || directive.hasPrefix("REQUIREMENT=") {
                    guard metadata["REQUIREMENT"] == nil else { throw TidewayError.invalid("duplicate requirement") }
                    metadata["REQUIREMENT"] = String(directive.dropFirst("REQUIREMENT".count)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "=")))
                    continue
                }
                let pair = directive.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if pair.count == 2 {
                    let key = String(pair[0]).trimmingCharacters(in: .whitespaces)
                    guard metadata[key] == nil else { throw TidewayError.invalid("duplicate directive at \(index + 1)") }
                    metadata[key] = String(pair[1]).trimmingCharacters(in: .whitespaces)
                } else if directive.hasPrefix("REQUIREMENT") {
                    metadata["REQUIREMENT"] = String(directive.dropFirst("REQUIREMENT".count)).trimmingCharacters(in: .whitespaces)
                } else { metadata[directive] = "" }
                continue
            }
            if line.contains("#!") || line.contains("//!") {
                throw TidewayError.unsupported("inline requirement requires evaluation; entry retained in original source")
            }
            let content = try TidewayLexer.withoutComment(line)
            if content.isEmpty { continue }
            if content.first == "[" && content.last == "]" {
                section = String(content.dropFirst().dropLast())
                continue
            }
            guard !section.isEmpty else { throw TidewayError.invalid("content outside section at \(index + 1)") }
            entries.append(TidewayEntry(section: section, text: content, line: index + 1, source: source))
        }
        self.metadata = metadata; self.entries = entries
    }
}
public enum TidewayLexer {
    /// Delimiters only separate fields outside quoted strings and balanced logical-rule parentheses.
    public static func fields(_ text: String, separator: Character = ",") throws -> [String] {
        var quote:Character?, escaped = false, depth = 0, part = "", result = [String]()
        for c in text {
            if escaped { part.append(c); escaped = false; continue }
            if quote != nil && c == "\\" { escaped = true; part.append(c); continue }
            if c==quote {quote=nil;part.append(c);continue}
            if quote==nil && (c=="\"" || c=="'") {quote=c;part.append(c);continue}
            if quote==nil {
                if c == "(" { depth += 1 }
                if c == ")" { depth -= 1; guard depth >= 0 else { throw TidewayError.invalid("unbalanced parentheses") } }
                if c == separator && depth == 0 { result.append(part.trimmingCharacters(in: .whitespaces)); part = ""; continue }
            }
            part.append(c)
        }
        guard quote==nil && !escaped && depth == 0 else { throw TidewayError.invalid("unclosed quoted field or parentheses") }
        result.append(part.trimmingCharacters(in: .whitespaces))
        return result
    }
    public static func assignment(_ text: String) throws -> (String, String) {
        var quote:Character?, escaped = false
        for index in text.indices {
            let c = text[index]
            if escaped { escaped = false; continue }
            if quote != nil && c == "\\" { escaped = true; continue }
            if c==quote {quote=nil;continue}
            if quote==nil && (c=="\"" || c=="'") {quote=c;continue}
            if c == "=" && quote==nil {
                let key = String(text[..<index]).trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { throw TidewayError.invalid("empty assignment key") }
                return (key, String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespaces))
            }
        }
        throw TidewayError.invalid("missing assignment")
    }
    public static func unquote(_ text: String) throws -> String {
        guard let quote=text.first,quote=="\"" || quote=="'" else { return text }
        guard text.last==quote, text.count >= 2 else { throw TidewayError.invalid("unclosed quote") }
        // Tideway only defines escaped quote and backslash; reject accidental JSON-only escapes.
        var result = "", escaped = false
        for c in text.dropFirst().dropLast() {
            if escaped {
                guard c == quote || c == "\\" else { throw TidewayError.unsupported("Tideway escape sequence") }
                result.append(c); escaped = false
            } else if c == "\\" { escaped = true }
            else {guard c != quote else {throw TidewayError.invalid("unescaped quote inside field")};result.append(c) }
        }
        guard !escaped else { throw TidewayError.invalid("trailing escape") }
        return result
    }
    public static func withoutComment(_ line: String) throws -> String {
        let a = Array(line); var quote:Character?, escaped = false
        for i in a.indices {
            let c = a[i]
            if escaped { escaped = false; continue }
            if quote != nil && c == "\\" { escaped = true; continue }
            if c==quote {quote=nil;continue}
            if quote==nil && (c=="\"" || c=="'") {quote=c;continue}
            let delimiter = c == ";" || c == "#" || (c == "/" && i + 1 < a.count && a[i + 1] == "/")
            if quote==nil && delimiter && (i == 0 || a[i-1].isWhitespace) {
                return String(a[..<i]).trimmingCharacters(in: .whitespaces)
            }
        }
        guard quote==nil && !escaped else { throw TidewayError.invalid("unclosed line quote") }
        return line.trimmingCharacters(in: .whitespaces)
    }
    public static func options(_ text: String) throws -> [String: String] {
        var result = [String: String]()
        for field in try fields(text) {
            let (key, value) = try assignment(field)
            guard result[key] == nil else { throw TidewayError.invalid("duplicate option \(key)") }
            result[key] = try unquote(value)
        }
        return result
    }
}
public struct ModuleCandidate: Sendable {
    public let source: TidewayDocument
    public let expanded: TidewayDocument
    public let parameters: [String: String]
    public var report: CompatibilityReport
    public var enabled: Bool { report.canApply }
}
public struct ModuleCapabilities: Sendable {
    public var panelExtension = false
    public var literalIPNoResolve = false
    public init() {}
}
public enum ModuleCompiler {
    private static func validateUnquotedParameterValue(
        _ value: String,
        precededBySlashCommentStart: Bool
    ) throws {
        if value.hasPrefix("//") || (precededBySlashCommentStart && value.hasPrefix("/")) {
            throw TidewayError.invalid("module parameter contains forbidden unquoted comment delimiter")
        }
        var parenDepth = 0
        for c in value {
            if c.isWhitespace || c == "," || c == "=" || c == "\"" || c == "'" || c == "\\" || c == "#" || c == ";" {
                throw TidewayError.invalid("module parameter contains forbidden unquoted delimiter")
            }
            if c == "(" {
                parenDepth += 1
            } else if c == ")" {
                parenDepth -= 1
                if parenDepth < 0 {
                    throw TidewayError.invalid("module parameter contains unbalanced parentheses")
                }
            }
        }
        if parenDepth != 0 {
            throw TidewayError.invalid("module parameter contains unbalanced parentheses")
        }
    }

    private static func expandParameters(_ raw: String, parameters: [String: String]) throws -> String {
        var output = ""
        var index = raw.startIndex
        var atLineStart = true
        var isDirectiveLine = false
        var inComment = false
        var escaped = false
        var quote: Character? = nil
        var prevChar: Character? = nil
        var prevPrevChar: Character? = nil

        while index < raw.endIndex {
            let c = raw[index]
            if c.isNewline {
                output.append(c)
                atLineStart = true
                isDirectiveLine = false
                inComment = false
                escaped = false
                quote = nil
                prevChar = nil
                prevPrevChar = nil
                index = raw.index(after: index)
                continue
            }
            if atLineStart && !c.isWhitespace {
                atLineStart = false
                let tail = raw[index...]
                if tail.hasPrefix("#!") || tail.hasPrefix("//!") {
                    isDirectiveLine = true
                }
            }
            if c == "{", raw[index...].hasPrefix("{{{") {
                let keyStart = raw.index(index, offsetBy: 3)
                var cursor = keyStart
                while cursor < raw.endIndex {
                    let ch = raw[cursor]
                    if (ch >= "A" && ch <= "Z") || (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_" {
                        cursor = raw.index(after: cursor)
                    } else {
                        break
                    }
                }
                if cursor > keyStart && raw[cursor...].hasPrefix("}}}") {
                    let key = String(raw[keyStart..<cursor])
                    guard let value = parameters[key], !value.contains("{{{") else {
                        throw TidewayError.invalid("unresolved module parameter \(key)")
                    }
                    let inserted: String
                    if !isDirectiveLine && !inComment {
                        if let q = quote {
                            inserted = value
                                .replacingOccurrences(of: "\\", with: "\\\\")
                                .replacingOccurrences(of: String(q), with: "\\" + String(q))
                        } else {
                            let precededBySlashCommentStart = prevChar == "/" && (prevPrevChar == nil || prevPrevChar!.isWhitespace)
                            try validateUnquotedParameterValue(value, precededBySlashCommentStart: precededBySlashCommentStart)
                            inserted = value
                        }
                    } else {
                        inserted = value
                    }
                    output.append(inserted)
                    for ch in inserted {
                        prevPrevChar = prevChar
                        prevChar = ch
                    }
                    index = raw.index(cursor, offsetBy: 3)
                    continue
                }
            }
            if !isDirectiveLine && !inComment {
                if escaped {
                    escaped = false
                } else if quote != nil && c == "\\" {
                    escaped = true
                } else if c == quote {
                    quote = nil
                } else if quote == nil && (c == "\"" || c == "'") {
                    quote = c
                } else if quote == nil {
                    let nextIndex = raw.index(after: index)
                    let isCommentStart = c == ";" || c == "#" || (c == "/" && nextIndex < raw.endIndex && raw[nextIndex] == "/")
                    if isCommentStart && (prevChar == nil || prevChar!.isWhitespace) {
                        inComment = true
                    }
                }
            }
            output.append(c)
            prevPrevChar = prevChar
            prevChar = c
            index = raw.index(after: index)
        }
        return output
    }

    public static func prepare(_ text: String, source: String, arguments: [String: String] = [:],
                               capabilities: ModuleCapabilities = .init()) throws -> ModuleCandidate {
        let raw = try TidewayDocument(text, source: source)
        var params = [String: String]()
        func validateParameterValue(_ value: String) throws {
            guard !value.contains(where: { $0.isNewline }),
                  !value.utf8.contains(0),
                  !value.contains("{{{") else {
                throw TidewayError.invalid("module parameter contains forbidden control character or placeholder")
            }
        }
        if let declaration = raw.metadata["arguments"] {
            for field in try TidewayLexer.fields(declaration) {
                let pair = field.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                guard pair.count <= 2, let key = pair.first,
                      key.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil,
                      params[key] == nil else { throw TidewayError.invalid("module parameter declaration") }
                let defaultValue = pair.count == 2 ? try TidewayLexer.unquote(pair[1]) : ""
                try validateParameterValue(defaultValue)
                params[key] = defaultValue
            }
        }
        for (key, value) in arguments {
            guard params[key] != nil else { throw TidewayError.invalid("undeclared module parameter \(key)") }
            try validateParameterValue(value)
            params[key] = value
        }
        // One substitution pass: a value cannot introduce a second interpolation stage.
        let expanded = try expandParameters(text, parameters: params)
        guard !expanded.contains("{{{") else { throw TidewayError.invalid("unresolved module placeholder") }
        let doc = try TidewayDocument(expanded, source: source)
        var report = CompatibilityReport()
        func issue(_ entry: TidewayEntry?, _ key: String, _ reason: String, _ level: CompatibilityIssue.Severity = .blocking) {
            report.issues.append(.init(level, source: source, line: entry?.line ?? 1, key: key, reason: reason))
        }
        let metadataKeys = Set(["name", "desc", "category", "author", "arguments", "arguments-desc", "system", "REQUIREMENT", "requirement"])
        for key in doc.metadata.keys where !metadataKeys.contains(key) { issue(nil, key, "unknown module directive requires review") }
        if let system = doc.metadata["system"]?.trimmingCharacters(in: .whitespaces), system != "mac" { issue(nil, "system", "module is not declared for mac") }
        if doc.metadata["REQUIREMENT"] != nil || doc.metadata["requirement"] != nil {
            issue(nil, "REQUIREMENT", "requirement evaluation pending; Tideway CORE_VERSION is unavailable")
        }
        for entry in doc.entries {
            switch entry.section {
            case "Rule":
                let fields = try TidewayLexer.fields(entry.text)
                guard fields.count >= 3 else { issue(entry, "Rule", "invalid rule"); continue }
                let type = fields[0]
                if !["DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "IP-CIDR", "IP-CIDR6"].contains(type) {
                    issue(entry, type, "rule type not in PoC capability set")
                }
                if !["DIRECT", "REJECT"].contains(fields[2]) { issue(entry, fields[2], "module policy unsupported") }
                for flag in fields.dropFirst(3) {
                    if flag == "no-resolve" && capabilities.literalIPNoResolve && ["IP-CIDR", "IP-CIDR6"].contains(type) {
                        issue(entry, flag, "literal-IP no-resolve extension requires routing/DNS evidence", .difference)
                    } else { issue(entry, flag, "rule flag not verified") }
                }
            case "Script":
                let (_, value) = try TidewayLexer.assignment(entry.text)
                let options = try TidewayLexer.options(value)
                let supported = Set(["type", "script-path", "engine", "timeout", "argument", "cronexp", "event-name", "wake-system"])
                for key in options.keys where !supported.contains(key) { issue(entry, key, "script option unsupported") }
                if options["script-path"]?.isEmpty != false { issue(entry, "script-path", "script source required") }
                if !["generic", "event", "cron"].contains(options["type"] ?? "generic") { issue(entry, "type", "script hook deferred") }
                if let engine = options["engine"], engine != "jsc" {
                    issue(entry, "engine", engine == "auto" ? "auto is pinned to JSC by this App" : "WebView engine deferred", engine == "auto" ? .difference : .blocking)
                }
                if let wake = options["wake-system"] {
                    issue(entry, "wake-system", "iOS-only option; false does not request wake", wake == "false" ? .difference : .blocking)
                }
                if let timeout = options["timeout"], Double(timeout).map({ $0 > 0 && $0 <= 300 && $0.isFinite }) != true {
                    issue(entry, "timeout", "timeout must be 0 < seconds <= 300")
                }
                if options["type"] == "event", !["network-changed", "engine-started", "profile-reloaded", "notification"].contains(options["event-name"] ?? "") {
                    issue(entry, "event-name", "unknown event")
                }
                if options["type"] == "cron" {
                    if let expression=options["cronexp"] {
                        do {
                            let parsed=try CronExpression(expression)
                            if parsed.hasDOMAndDOWRestriction { issue(entry,"cronexp","App requires both day-of-month and weekday (AND); Tideway equivalence unverified",.difference) }
                        } catch { issue(entry,"cronexp","invalid cron expression") }
                    } else { issue(entry, "cronexp", "cron expression required") }
                }
            case "General", "Host":
                let (key, value) = try TidewayLexer.assignment(entry.text)
                if entry.section == "General" {
                    if !["skip-proxy", "dns-server", "ipv6"].contains(key) { issue(entry, key, "General key not in composition PoC") }
                    else if key == "ipv6" && !["true", "false"].contains(value) { issue(entry, key, "ipv6 requires Boolean") }
                    else if key != "ipv6" {
                        let hasOperator=value.hasPrefix("%APPEND%") || value.hasPrefix("%INSERT%")
                        let stripped=(hasOperator ? String(value.dropFirst(8)) : value).trimmingCharacters(in:.whitespaces)
                        if stripped.contains("%APPEND%") || stripped.contains("%INSERT%") { issue(entry,key,"only one leading list operator is allowed") }
                        if stripped.isEmpty { issue(entry, key, "empty General list") }
                        else if try TidewayLexer.fields(stripped).contains(where: { $0.isEmpty }) { issue(entry,key,"empty General list member") }
                    }
                } else {
                    let labels=key.split(separator:".",omittingEmptySubsequences:false)
                    if key.utf8.count > 253 || labels.contains(where: { $0.isEmpty || $0.utf8.count > 63 || $0.hasPrefix("-") || $0.hasSuffix("-") || $0.range(of:"^[A-Za-z0-9-]+$",options:.regularExpression)==nil }) {
                        issue(entry,key,"Host PoC only supports exact ASCII hostnames")
                    }
                    for address in try TidewayLexer.fields(value) {
                        if (try? IPNetwork.addressBytes(address)) == nil { issue(entry,key,"Host alias/resolver/wildcard mapping not yet compiled") }
                    }
                }
            case "Panel":
                issue(entry, "Panel", capabilities.panelExtension ? "App module Panel extension; Tideway module equivalence unverified" : "module Panel semantics unverified",
                      capabilities.panelExtension ? .difference : .blocking)
            default: issue(entry, entry.section, "unsupported section disables the entire module")
            }
        }
        return ModuleCandidate(source: raw, expanded: doc, parameters: params, report: report)
    }
}
