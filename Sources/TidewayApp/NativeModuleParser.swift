import Foundation
import TidewayCore
import TidewayNativeDocument

enum NativeModuleDisplay {
    static func origin(_ raw:String)->String {
        guard var url=URLComponents(string:raw),["http","https"].contains(url.scheme ?? "") else{return raw}
        url.user=nil;url.password=nil
        if let items=url.queryItems{url.queryItems=items.map{URLQueryItem(name:$0.name,value:"[已遮罩]")}}
        url.fragment=nil;return url.string ?? "[URL 已遮罩]"
    }
    static func source(_ raw:String)->String {
        guard let regex=try? NSRegularExpression(pattern:#"https?://[^\s\"',]+"#) else{return "[來源未顯示]"}
        var result=raw
        for match in regex.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)).reversed(){if let original=Range(match.range,in:raw),let range=Range(match.range,in:result){result.replaceSubrange(range,with:origin(String(raw[original])))}}
        return result
    }
}
struct NativeModuleEntry:Sendable {let section:String,text:String,line:Int}
struct NativeModuleScript:Sendable {let name:String,options:[String:String],line:Int}
struct NativeModuleStaticPanel:Sendable {let presentation:NativeScriptPanelPresentation,line:Int}
struct NativeModulePanel:Sendable {
    let scriptName:String,presentation:NativeScriptPanelPresentation,interval:Double,line:Int
    func automationOptions()throws->NativeScriptAutomationOptions {
        var value=NativeScriptAutomationOptions();value.panel=true;value.panelInterval=interval;value.presentation=presentation
        try value.verify(type:"generic");return value
    }
}
struct NativeModuleAnalysis:Sendable {
    var sourceDigest:String?,argumentBasis:[String:String]=[:]
    var metadata:[String:String]=[:],parameters:[String:String]=[:],argumentOrder:[String]=[],expanded=""
    var argumentDescriptions:[String:String]=[:],argumentDescriptionNotes:[String]=[]
    var entries:[NativeModuleEntry]=[],scripts:[NativeModuleScript]=[],blockers:[String]=[],differenceBlockers:[String]=[],differences:[String]=[],excludedLines:Set<Int>=[]
    var panels:[NativeModulePanel]=[]
    var staticPanels:[NativeModuleStaticPanel]=[]
    var requirement:NativeModuleCondition = .allowed
    var hardBlockers:[String]{blockers.filter{!differenceBlockers.contains($0)}}
    var hasHardBlockers:Bool{requirement != .allowed || !excludedLines.isEmpty || !hardBlockers.isEmpty}
    var canEnable:Bool{blockers.isEmpty && requirement == .allowed}
}
enum NativeModuleParser {
    static func analyze(_ bytes:Data,arguments:[String:String],environment:NativeModuleEnvironment = .current) throws->NativeModuleAnalysis {
        guard bytes.count<=16*1024*1024,let raw=String(data:bytes,encoding:.utf8),!raw.utf8.contains(0) else{throw NativeProductFailure.message("模組須為 ≤16 MiB 的 UTF-8 原文")}
        var result=NativeModuleAnalysis()
        result.sourceDigest=NativeDigest.hash(bytes).hex;result.argumentBasis=arguments
        for line in raw.components(separatedBy:.newlines) {
            let value=line.trimmingCharacters(in:.whitespaces)
            if value.hasPrefix("#!"),!value.hasPrefix("#!REQUIREMENT "),let equal=value.firstIndex(of:"=") {
                let rawKey=String(value[value.index(value.startIndex,offsetBy:2)..<equal]).trimmingCharacters(in:.whitespaces);let key=rawKey=="REQUIREMENT" ? "requirement":rawKey
                guard result.metadata[key]==nil else{throw NativeProductFailure.message("模組 metadata 重複")}
                result.metadata[key]=String(value[value.index(after:equal)...])
            }
        }
        func validateParameterValue(_ value:String,message:String) throws {
            guard value.utf8.count<=4096,
                  !value.contains(where:{$0.isNewline}),
                  !value.utf8.contains(0),
                  !value.contains("{{{") else {
                throw NativeProductFailure.message(message)
            }
        }
        if let declaration=result.metadata["arguments"] {
            for field in try TidewayLexer.fields(declaration) {
                let colon=field.firstIndex(of:":")
                let name=(colon.map{String(field[..<$0])} ?? field).trimmingCharacters(in:.whitespaces)
                guard name.range(of:"^[A-Za-z0-9_]+$",options:.regularExpression) != nil,result.parameters[name]==nil else{throw NativeProductFailure.message("參數名稱須唯一且大小寫敏感")}
                let rawValue=colon.map{String(field[field.index(after:$0)...]).trimmingCharacters(in:.whitespaces)}
                let value=try rawValue.map(TidewayLexer.unquote) ?? ""
                try validateParameterValue(value,message:"參數預設值超出界線或包含禁止字元")
                result.argumentOrder.append(name);result.parameters[name]=value
            }
        }
        for (name,value) in arguments {
            guard result.parameters[name] != nil else{throw NativeProductFailure.message("未宣告或無效的大小寫敏感參數")}
            try validateParameterValue(value,message:"未宣告或無效的大小寫敏感參數")
            result.parameters[name]=value
        }
        let expanded=try expandParameters(raw,parameters:result.parameters)
        guard !expanded.contains("{{{") else{throw NativeProductFailure.message("來源有未解析的參數預留位置；沒有遞迴代換")}
        result.expanded=expanded
        // Evaluate metadata after the single replacement pass too.
        for line in expanded.components(separatedBy:.newlines) {
            let value=line.trimmingCharacters(in:.whitespaces)
            if value.hasPrefix("#!"),!value.hasPrefix("#!REQUIREMENT "),let equal=value.firstIndex(of:"=") {
                let rawKey=String(value[value.index(value.startIndex,offsetBy:2)..<equal]).trimmingCharacters(in:.whitespaces);let key=rawKey=="REQUIREMENT" ? "requirement":rawKey
                result.metadata[key]=String(value[value.index(after:equal)...])
            }
        }
        if let argDescRaw=result.metadata["arguments-desc"] {
            let normalized=argDescRaw
                .replacingOccurrences(of:"\\r\\n",with:"\n")
                .replacingOccurrences(of:"\\n",with:"\n")
            for rawDescLine in normalized.components(separatedBy:.newlines) {
                let descLine=rawDescLine.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !descLine.isEmpty else{continue}
                if let sepIndex=descLine.firstIndex(where:{$0==":" || $0=="："}) {
                    let candidateKey=String(descLine[..<sepIndex]).trimmingCharacters(in:.whitespaces)
                    let descText=String(descLine[descLine.index(after:sepIndex)...]).trimmingCharacters(in:.whitespaces)
                    if result.parameters[candidateKey] != nil {
                        if let existing=result.argumentDescriptions[candidateKey],!existing.isEmpty {
                            result.argumentDescriptions[candidateKey]=existing+"\n"+descText
                        } else {
                            result.argumentDescriptions[candidateKey]=descText
                        }
                        continue
                    }
                }
                result.argumentDescriptionNotes.append(descLine)
            }
        }
        let known:Set<String>=["name","desc","category","author","arguments","arguments-desc","system","requirement","icon","homepage","date","openurl","compatible"]
        for key in result.metadata.keys where !known.contains(key){result.blockers.append("未知 metadata："+key)}
        if let system=result.metadata["system"]?.trimmingCharacters(in:.whitespaces),system != "mac"{result.requirement=["ios","tvos"].contains(system) ? .denied:.unknown;result.blockers.append("#!system 不符合或未知")}
        if let requirement=result.metadata["requirement"] {
            let state=NativeModuleRequirement.evaluate(requirement,environment:environment)
            if state != .allowed{result.requirement=state;result.blockers.append("requirement："+state.rawValue+"；Tideway CORE_VERSION 未知")}
        }
        var section="",seen=Set<String>()
        for (index,rawLine) in expanded.components(separatedBy:.newlines).enumerated() {
            var line=rawLine.trimmingCharacters(in:.whitespaces);let ordinal=index+1
            if line.hasPrefix("#!"),!line.hasPrefix("#!REQUIREMENT "){continue}
            if line.hasPrefix("#!REQUIREMENT ") {
                let rest=String(line.dropFirst(14));let split=try conditionPrefix(rest)
                let state=NativeModuleRequirement.evaluate(split.0,environment:environment)
                if state == .denied{result.differences.append("第 \(ordinal) 行條件為 false，保留原文但不合成");continue}
                if state != .allowed{result.blockers.append("第 \(ordinal) 行條件 "+state.rawValue);continue};line=split.1
            }
            for marker in [" #!REQUIREMENT "," //!REQUIREMENT ","\t#!REQUIREMENT ","\t//!REQUIREMENT "] {
                if let range=line.range(of:marker){let condition=String(line[range.upperBound...]);line=String(line[..<range.lowerBound]);let state=NativeModuleRequirement.evaluate(condition,environment:environment);if state == .denied{line="";result.differences.append("第 \(ordinal) 行條件為 false")};if state != .allowed && state != .denied{result.blockers.append("第 \(ordinal) 行條件 "+state.rawValue);line=""}}
            }
            for (marker,allowed) in [("#!MACOS-ONLY",true),("#!IOS-ONLY",false),("#!TVOS-ONLY",false)] {if let range=line.range(of:marker){line=allowed ? String(line[..<range.lowerBound]):""}}
            line=try TidewayLexer.withoutComment(line);if line.isEmpty{continue}
            if line.first=="[",line.last=="]"{section=String(line.dropFirst().dropLast());if !["General","Host","Rule","Script","Panel"].contains(section){result.blockers.append("第 \(ordinal) 行 [\(section)] 未提供對應功能，完整原件保持停用");result.excludedLines.insert(ordinal)};continue}
            guard !section.isEmpty else{throw NativeProductFailure.message("模組第 \(ordinal) 行不在 section 中")}
            let entry=NativeModuleEntry(section:section,text:line,line:ordinal);result.entries.append(entry)
            if !["General","Host","Rule","Script","Panel"].contains(section){result.blockers.append("第 \(ordinal) 行 [\(section)] 完整來源保持停用");result.excludedLines.insert(ordinal);continue}
            if section != "Rule" {
                let (key,_)=try TidewayLexer.assignment(line),identity=section+":"+(section=="Host" ? key.lowercased():key)
                guard seen.insert(identity).inserted else{throw NativeProductFailure.message("模組同一 section/key 重複")}
            }
            if section=="Script" {
                let (name,value)=try TidewayLexer.assignment(line),options=try TidewayLexer.options(value)
                let known:Set<String>=["type","script-path","engine","timeout","argument","cronexp","event-name","wake-system","requires-body"]
                if options.keys.contains(where:{!known.contains($0)}) || !["generic","cron","event"].contains(options["type"] ?? "generic") {
                    result.blockers.append("第 \(ordinal) 行 Script hook/option 未支援，完整來源停用");result.excludedLines.insert(ordinal)
                }
                if let requiresBody=options["requires-body"]?.trimmingCharacters(in:.whitespaces).lowercased() {
                    if ["true","1"].contains(requiresBody) {
                        result.blockers.append("第 \(ordinal) 行 Script requires-body 僅適用於 HTTP 攔截腳本，目前不支援");result.excludedLines.insert(ordinal)
                    } else if !["false","0"].contains(requiresBody) {
                        result.blockers.append("第 \(ordinal) 行 Script requires-body 值無效：\(requiresBody)");result.excludedLines.insert(ordinal)
                    }
                }
                guard options["script-path"]?.isEmpty==false else{throw NativeProductFailure.message("Script 缺 script-path")}
                if let engine=options["engine"],!["jsc","auto"].contains(engine){result.blockers.append("Script engine 待對應執行器");result.excludedLines.insert(ordinal)}
                if options["wake-system"]=="true"{result.blockers.append("iOS wake-system 在 macOS 不可執行");result.excludedLines.insert(ordinal)}
                if let timeout=options["timeout"],Double(timeout).map({$0>0 && $0<=300 && $0.isFinite}) != true{throw NativeProductFailure.message("Script timeout 無效")}
                if options["type"]=="cron" {_ = try CronExpression(options["cronexp"] ?? "")}
                if options["type"]=="event",!["network-changed","engine-started","profile-reloaded","notification"].contains(options["event-name"] ?? ""){throw NativeProductFailure.message("Script event 無效")}
                result.scripts.append(.init(name:name,options:options,line:ordinal));result.differences.append("Script \(name)：固定 child 原文與展開參數由模組版本管理；完整模組通過阻擋檢查且配置已套用後，須在腳本頁另行明示啟用。採用新版保留舊啟用選擇")
            }
            if section=="Panel" {
                do {
                    let (name,value)=try TidewayLexer.assignment(line),options=try TidewayLexer.options(value)
                    guard Set(options.keys).isSubset(of:["script-name","title","content","update-interval","style","icon","icon-color"]) else{throw NativeProductFailure.message("Panel 未知欄位；完整原件保持停用")}
                    let presentation=NativeScriptPanelPresentation(name:name,title:options["title"],content:options["content"],style:options["style"],icon:options["icon"],iconColor:options["icon-color"])
                    if let script=options["script-name"] {
                        guard !script.isEmpty else{throw NativeProductFailure.message("Panel script-name 不可空白；完整原件保持停用")}
                        let interval=options["update-interval"].flatMap(Double.init) ?? (options["update-interval"]==nil ? 600:.nan)
                        result.panels.append(.init(scriptName:script,presentation:presentation,interval:interval,line:ordinal))
                        guard interval.isFinite,(0...86400).contains(interval) else{throw NativeProductFailure.message("Panel update-interval 須為本 App 0…86400 秒")}
                    } else {
                        result.staticPanels.append(.init(presentation:presentation,line:ordinal))
                        guard options["update-interval"]==nil else{throw NativeProductFailure.message("靜態 Panel 的 update-interval 不適用；請移除此欄位，原件保持停用，不建立執行計時")}
                    }
                    do{try presentation.verify()}catch{throw NativeProductFailure.message("Panel 外觀資料無效；style 須為 good/info/alert/error，icon 須為有效名稱格式，icon-color 只接受六位 RGB HEX（可帶 #）；原字面保留，完整模組停用")}
                    if options["script-name"]==nil {
                        result.differences.append("靜態 Panel \(name)：已採用模組中的文字與外觀，不建立腳本／worker／刷新計時或成功時間；module Panel 等價 UNKNOWN，須接受本 App 原生差異")
                    } else {
                        result.differences.append("Panel \(name)：本 App 原生擴充；update-interval 採本 App 秒值（0…86400，缺省600），Tideway 單位／module Panel 相容性 UNKNOWN；Mac position 省略；四種 style 優先呈現，保留 icon 與六位 RGB HEX icon-color；SF Symbol 實際可用性須由介面確認")
                    }
                } catch {result.blockers.append("第 \(ordinal) 行 Panel："+NativeModuleDisplay.source(String(describing:error)));result.excludedLines.insert(ordinal)}
            }
        }
        for panel in result.panels {
            let scripts=result.scripts.filter{$0.name==panel.scriptName && !result.excludedLines.contains($0.line)}
            if scripts.count != 1 || (scripts.first?.options["type"] ?? "generic") != "generic" {
                result.blockers.append("第 \(panel.line) 行 Panel 必須引用同模組唯一 generic script");result.excludedLines.insert(panel.line)
            }
            if result.panels.filter({$0.scriptName==panel.scriptName}).count != 1 {
                result.blockers.append("第 \(panel.line) 行 Panel 同一 generic 不接受多重綁定");result.excludedLines.insert(panel.line)
            }
        }
        return result
    }
    private static func validateUnquotedParameterValue(
        _ value:String,
        precededBySlashCommentStart:Bool
    ) throws {
        if value.hasPrefix("//") || (precededBySlashCommentStart && value.hasPrefix("/")) {
            throw NativeProductFailure.message("模組參數不可包含未加引號的註解起始符號")
        }
        var parenDepth=0
        for c in value {
            if c.isWhitespace || c=="," || c=="=" || c=="\"" || c=="'" || c=="\\" || c=="#" || c==";" {
                throw NativeProductFailure.message("模組參數不可包含未加引號的分隔或跳脫字元")
            }
            if c=="(" {
                parenDepth += 1
            } else if c==")" {
                parenDepth -= 1
                if parenDepth<0 {
                    throw NativeProductFailure.message("模組參數不可包含未配對括號")
                }
            }
        }
        if parenDepth != 0 {
            throw NativeProductFailure.message("模組參數不可包含未配對括號")
        }
    }
    private static func containsParameterPlaceholder(_ text:String)->Bool {
        var index=text.startIndex
        while index<text.endIndex {
            if text[index]=="{",text[index...].hasPrefix("{{{") {
                let keyStart=text.index(index,offsetBy:3)
                var cursor=keyStart
                while cursor<text.endIndex {
                    let ch=text[cursor]
                    if (ch>="A" && ch<="Z") || (ch>="a" && ch<="z") || (ch>="0" && ch<="9") || ch=="_" {
                        cursor=text.index(after:cursor)
                    } else {
                        break
                    }
                }
                if cursor>keyStart,text[cursor...].hasPrefix("}}}") {return true}
            }
            index=text.index(after:index)
        }
        return false
    }
    private static func validateNoPlaceholdersInRequirements(_ raw:String) throws {
        for rawLine in raw.components(separatedBy:.newlines) {
            let trimmed=rawLine.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("#!") || trimmed.hasPrefix("//!") {
                let directive=String(trimmed.dropFirst(trimmed.hasPrefix("#!") ? 2:3))
                if directive.hasPrefix("REQUIREMENT ") || directive.hasPrefix("REQUIREMENT=") || directive=="REQUIREMENT" {
                    let rest=String(directive.dropFirst("REQUIREMENT".count)).trimmingCharacters(in:.whitespaces)
                    if rest.hasPrefix("=") {
                        if containsParameterPlaceholder(rest) {
                            throw NativeProductFailure.message("模組 #!REQUIREMENT 條件不支援參數預留位置")
                        }
                        continue
                    }
                    let condSegment:String
                    let trailing:String
                    if rest.first=="\"" {
                        guard let end=rest.dropFirst().firstIndex(of:"\"") else {
                            throw NativeProductFailure.message("模組 #!REQUIREMENT 條件引號未閉合")
                        }
                        condSegment=String(rest[...end])
                        trailing=String(rest[rest.index(after:end)...])
                    } else if let end=rest.firstIndex(where:{$0.isWhitespace}) {
                        condSegment=String(rest[..<end])
                        trailing=String(rest[end...])
                    } else {
                        condSegment=rest
                        trailing=""
                    }
                    if containsParameterPlaceholder(condSegment) {
                        throw NativeProductFailure.message("模組 #!REQUIREMENT 條件不支援參數預留位置")
                    }
                    for marker in ["#!REQUIREMENT","//!REQUIREMENT"] {
                        var searchStart=trailing.startIndex
                        while let range=trailing.range(of:marker,range:searchStart..<trailing.endIndex) {
                            let precededBySpace=range.lowerBound==trailing.startIndex || trailing[trailing.index(before:range.lowerBound)].isWhitespace
                            if precededBySpace,containsParameterPlaceholder(String(trailing[range.lowerBound...])) {
                                throw NativeProductFailure.message("模組 #!REQUIREMENT 條件不支援參數預留位置")
                            }
                            searchStart=range.upperBound
                        }
                    }
                    continue
                }
                if let equal=directive.firstIndex(of:"=") {
                    let key=String(directive[..<equal]).trimmingCharacters(in:.whitespaces).lowercased()
                    if key=="requirement",containsParameterPlaceholder(String(directive[directive.index(after:equal)...])) {
                        throw NativeProductFailure.message("模組 #!REQUIREMENT 條件不支援參數預留位置")
                    }
                }
            }
            for marker in ["#!REQUIREMENT","//!REQUIREMENT"] {
                var searchStart=rawLine.startIndex
                while let range=rawLine.range(of:marker,range:searchStart..<rawLine.endIndex) {
                    let precededBySpace=range.lowerBound==rawLine.startIndex || rawLine[rawLine.index(before:range.lowerBound)].isWhitespace
                    if precededBySpace,containsParameterPlaceholder(String(rawLine[range.lowerBound...])) {
                        throw NativeProductFailure.message("模組 #!REQUIREMENT 條件不支援參數預留位置")
                    }
                    searchStart=range.upperBound
                }
            }
        }
    }
    private static func expandParameters(_ raw:String,parameters:[String:String]) throws->String {
        try validateNoPlaceholdersInRequirements(raw)
        var output="",index=raw.startIndex
        var atLineStart=true,isDirectiveLine=false,inComment=false,escaped=false
        var quote:Character?=nil,prevChar:Character?=nil,prevPrevChar:Character?=nil
        while index<raw.endIndex {
            let c=raw[index]
            if c.isNewline {
                output.append(c)
                atLineStart=true;isDirectiveLine=false;inComment=false;escaped=false;quote=nil;prevChar=nil;prevPrevChar=nil
                index=raw.index(after:index)
                continue
            }
            if atLineStart,!c.isWhitespace {
                atLineStart=false
                let tail=raw[index...]
                if tail.hasPrefix("#!"),!tail.hasPrefix("#!REQUIREMENT ") {
                    isDirectiveLine=true
                }
            }
            if c=="{",raw[index...].hasPrefix("{{{") {
                let keyStart=raw.index(index,offsetBy:3)
                var cursor=keyStart
                while cursor<raw.endIndex {
                    let ch=raw[cursor]
                    if (ch>="A" && ch<="Z") || (ch>="a" && ch<="z") || (ch>="0" && ch<="9") || ch=="_" {
                        cursor=raw.index(after:cursor)
                    } else {
                        break
                    }
                }
                if cursor>keyStart,raw[cursor...].hasPrefix("}}}") {
                    let key=String(raw[keyStart..<cursor])
                    guard let value=parameters[key],!value.contains("{{{") else{throw NativeProductFailure.message("來源有未宣告的參數；沒有遞迴代換")}
                    let inserted:String
                    if !isDirectiveLine,!inComment {
                        if let q=quote {
                            inserted=value
                                .replacingOccurrences(of:"\\",with:"\\\\")
                                .replacingOccurrences(of:String(q),with:"\\"+String(q))
                        } else {
                            let precededBySlashCommentStart=prevChar=="/" && (prevPrevChar==nil || prevPrevChar!.isWhitespace)
                            try validateUnquotedParameterValue(value,precededBySlashCommentStart:precededBySlashCommentStart)
                            inserted=value
                        }
                    } else {
                        inserted=value
                    }
                    output.append(inserted)
                    for ch in inserted {
                        prevPrevChar=prevChar
                        prevChar=ch
                    }
                    index=raw.index(cursor,offsetBy:3)
                    continue
                }
            }
            if !isDirectiveLine,!inComment {
                if escaped {
                    escaped=false
                } else if quote != nil,c=="\\" {
                    escaped=true
                } else if c==quote {
                    quote=nil
                } else if quote==nil,(c=="\"" || c=="'") {
                    quote=c
                } else if quote==nil {
                    let nextIndex=raw.index(after:index)
                    let isCommentStart=c==";" || c=="#" || (c=="/" && nextIndex<raw.endIndex && raw[nextIndex]=="/")
                    if isCommentStart,(prevChar==nil || prevChar!.isWhitespace) {
                        inComment=true
                    }
                }
            }
            output.append(c)
            prevPrevChar=prevChar
            prevChar=c
            index=raw.index(after:index)
        }
        return output
    }
    private static func conditionPrefix(_ input:String) throws->(String,String) {
        let text=input.trimmingCharacters(in:.whitespaces)
        if text.first=="\"",let end=text.dropFirst().firstIndex(of:"\""){return (String(text[...end]),String(text[text.index(after:end)...]).trimmingCharacters(in:.whitespaces))}
        guard let end=text.firstIndex(where:{$0.isWhitespace}) else{throw NativeProductFailure.message("line requirement 缺配置內容")}
        return (String(text[..<end]),String(text[end...]).trimmingCharacters(in:.whitespaces))
    }
}
