import Foundation
import TidewayNativeDocument

package final class ValidationDiagnostics {
    let snapshot:NativeDocumentSnapshot;let tree:ValidationTree;let control:ValidationControl
    var rows:[NativeValidationDiagnostic]=[]
    var pointers:[Int:NativeKeyIdentity]=[:]
    init(_ snapshot:NativeDocumentSnapshot,tree:ValidationTree,control:ValidationControl){self.snapshot=snapshot;self.tree=tree;self.control=control}
    func pointer(_ i:Int)throws->NativeKeyIdentity{if let p=pointers[i]{return p};let p=try tree.pointer(i,control:control);pointers[i]=p;return p}
    func add(code:String,kind:NativeValidationEvidenceKind,severity:NativeValidationSeverity = .error,slot:ValidationSlot,schema:String?=nil,schemaIdentity:NativeKeyIdentity?=nil,missing:NativeKeyIdentity?=nil,evidence:[NativeValidationEvidence]=[],branches:[Int]=[])throws{
        try control.account(256+branches.count*8)
        let i=slot.memberKey ? tree.document.members[slot.index].valueNodeIndex:slot.index
        let p=try pointer(i),node=tree.document.nodes[i]
        let span=slot.memberKey ? tree.document.tokens[tree.document.members[slot.index].keyTokenIndex].span:node.span
        try control.tick(tree.depths[i]+1)
        let ref=try tree.document.reference(at:i,documentID:snapshot.revision.documentID,generation:snapshot.revision.draftGeneration)
        rows.append(.init(code:code,severity:severity,evidenceKind:kind,message:Self.message(code),instancePointer:p.scalarProjection ?? "",instancePointerIdentity:p,instancePointerRepresentable:p.scalarProjection != nil,
            occurrence:tree.occurrences[i],reference:ref,span:span,schemaPointer:schemaIdentity == nil ? schema:schemaIdentity?.scalarProjection,schemaPointerIdentity:schemaIdentity ?? schema.map{NativeKeyIdentity($0)},missingProperty:missing,evidence:evidence,branchResultIDs:branches))
    }
    package static func message(_ code:String)->String{
        switch code {
        case "schema.type":"值的型別不符合此 schema；原草稿仍可保存。"
        case "schema.const","schema.enum":"值不符合此欄位的固定值或合法值集合。"
        case "schema.minimum":"數值低於此 schema 的下限。"
        case "schema.maximum":"數值高於此 schema 的上限。"
        case "schema.required":"目前物件缺少此分支的必要欄位；定位指向父物件。"
        case "schema.pattern":"字串不符合固定 schema 的格式要求。"
        case "schema.false":"此位置不允許目前的值或額外欄位。"
        case "schema.anyOf","schema.oneOfNone":"沒有符合目前值的分支；可展開查看各分支的求值結果。"
        case "schema.oneOfMultiple":"同時符合多個互斥分支，無法唯一選定。"
        case "document.duplicateKey","document.equalityAmbiguous":"此位置有重複名稱或不唯一的物件身分；沒有選用第一個或最後一個值。"
        case "reference.targetMissing":"此命名空間缺少引用目標；保留手填草稿並補齊目標。"
        case "reference.wrongNamespace":"相同名稱只出現在其他命名空間，不能當作此欄位的引用。"
        case "reference.targetAmbiguous","reference.duplicateTag":"同一命名空間內有重複名稱，無法唯一定位。"
        case "reference.unknownKind":"引用種類未知，需要對應版本的來源查核。"
        case "reference.empty":"引用尚未指定；是否需要填入仍依欄位與核心語義決定。"
        case "core.httpClientTagRequired":"固定版核心要求 HTTP client 有非空名稱。"
        case "core.outboundDependencyCycle":"固定版的策略群組或已確認 dialer 相依形成循環，無法按相依順序啟動。"
        case "core.remoteRuleSetConflict":"固定版來源顯示 HTTP client 與舊 download detour 同時指定會衝突。"
        case "source.schemaGap":"此原生欄位的來源資訊超出 schema；schema 結果不能單獨判定核心接受性。"
        case "source.partial","source.unknown":"此項來源語義仍部分或未完成查核；沒有提升為有效或無效。"
        case "platform.networkNamespace":"network namespace 是 Linux 平台能力；此 OS 仍可編輯與保存，執行不適用。"
        case "build.unverified":"所需 build 能力沒有本次純資料驗證的執行證據。"
        case "app.unimplemented":"此項 App 整合沒有完成證據；保留原生欄位。"
        case "material.needsUser":"此位置需要使用者提供或確認材料／資產；驗證器不讀取或解析材料。"
        case "runtime.unverified":"此報告只提供純本地診斷；核心 check、啟動與實際行為仍未驗證。"
        case "catalog.notProvided":"未提供 caller 的已核對 catalog 投影；來源／build／材料狀態只保留未知。"
        case "catalog.removedFactory":"固定版 registry 將此類型列為已移除；原草稿仍保留。"
        case "catalog.factoryUnknown":"此類型未出現在提供的固定 registry；不因本機 build 或 App 狀態刪除內容。"
        case "guardedBoundaryRejection:tailscale:endpointProducerAuthorizationRequired":
            "Tailscale 端點私鑰/配置屬於特權邊界，文檔/表單層已安全受控保留，核心執行需要授權 producer。"
        case "guardedBoundaryRejection:wireguard:unmanagedPrivateKey":
            "WireGuard 私鑰檔案或內聯金鑰受安全邊界保護；文檔/表單允許結構化編輯與保存，未受管私鑰受控拒絕執行。"
        case "guardedBoundaryRejection:openvpn:serverSystem":
            "OpenVPN 系統管理員/伺服器邊界配置已受控保留，未授權系統掃描受安全拒絕。"
        case "guardedBoundaryRejection:openvpn:unmanagedPrivateKey":
            "OpenVPN 私鑰或證書受安全邊界保護；表單可結構化編輯，未受管私鑰拒絕執行。"
        case "guardedBoundaryRejection:openconnect:anyconnectDefaultScan":
            "OpenConnect AnyConnect 任意路徑預設掃描屬於高危邊界；表單層完整保留編輯，掃描受安全拒絕回執保護。"
        case "guardedBoundaryRejection:certificate_providers:unauthorizedProvider":
            "非空 certificate_providers (ACME/Cloudflare) 包含憑證私鑰產生能力；表單結構化保存，未授權 provider 受控安全拒絕。"
        case "guardedBoundaryRejection:certificate_providers:certificateKeyProducerAuthorizationRequired":
            "憑證私鑰金鑰產生器需要授權；表單已受控保留並回傳安全回執。"
        default:"驗證器無法可靠完成此位置的求值；請查看穩定代碼與來源定位。"
        }
    }
}
