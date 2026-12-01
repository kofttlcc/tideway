"""Write local documentation from accepted fixed inputs and actual test receipts."""
from common_v2 import *
from reader_v2 import CatalogV2
def main():
 c=CatalogV2(OUT);b=read_baseline();v=read(EVIDENCE/'validation.json');iso=read(EVIDENCE/'standalone-validation.json');repro=read(EVIDENCE/'reproduction.json');wire=read(EVIDENCE/'wire-validation.json')
 cost=iso['Python_only_observations'];inputs='\n'.join('| `'+n+'` | '+str(r['bytes'])+' | `'+r['sha256']+'` |' for n,r in b['inputs'].items())
 gaps='\n'.join('| `'+id+'` | `'+c.occurrence_view(id)['json_pointer_pattern']+'` | '+('外部 Tor 版本與消費鏈未固定' if '/tor' in c.occurrence_view(id)['json_pointer_pattern'] or 'Tor' in str(c.source_gap(id)) else '所選 concrete PlatformInterface.OpenInterface 實作未固定')+' |' for id in c.index_view()['remaining_ordered_IDs'])
 content=f'''# S2-CATALOG-2：固定來源目錄的離線增量 adapter

本包交付新版 `s2-catalog-2.0.0` Python metadata reader 與 `s2-catalog-2-query-wire-1` wire。七項 package 驗收的資料／隔離檢查已通過，最終封存及凍結範圍的結果見同目錄 acceptance-report、scope-validation、readback 及 manifest；它不完成 sing-box 來源剩餘調查、SwiftUI、macOS 系統接管或日常版驗收。

## 固定內容與證據層

舊 `contract.json`、`pool.json`、`index.json`、`schema.json` 四檔逐 byte 保留；舊 reader／exact／format_contract 三個 modules 在新目錄亦逐 byte 複製。既有 public API 的簽名、實作與回傳契約保持原快照。新 API 使用獨立 `CatalogV2`；舊 API 的 708 pending IDs 仍是歷史快照，新 index 額外列出目前 7 個 source unknown IDs，兩者不能互換。

| 固定原生資料 | 完整保留數量 |
| --- | ---: |
| 唯一 occurrence IDs | 17,957 |
| field occurrences | 9,506 |
| branches | 3,924 |
| schema nodes／recursive edges | 4,790／3 |
| active／removed factories | 72／3 |
| A3 full effective rows／A4 overrides／非目標原件 | 708／120／588 |
| A4 source closed／partial | 113／7 |
| A3／A4 anchors／shared／完整 union | 470／617／92／995 |

合成順序固定為 base/A2 → A3 708 rows → A4 exact 120 overrides。每筆 A4.before 等於原 A3.after；完整 binding、方向／branch、before／after、conditions、declaration／consumer／investigation refs 與 gap 均保留。5048 個有序 current refs 使用 824 個 distinct anchors，其中 207 個不在 A4 bank；因此 adapter 保留完整 995 個定義，包括歷史／before／調查 refs，沒有只取 617 或 824 的子集。

| 新 view 的 source status | 數量 | 判讀 |
| --- | ---: | --- |
| no_additional_review | 17,249 | 此 ID 存在，本次沒有追加審查；不推導 closed、available、supported 或 applied |
| A3 reviewed_source_annotation | 588 | 原 A3 缺 source_effect_status，保留原 effect_state；不補 closed |
| A4 closed | 113 | 只表示固定來源調查關閉，包含合法 no-op、reject 或 metadata 分支 |
| A4 partial | 7 | 明列未固定來源 gap，不排除 U 或 factory fields |

每個 view 分別回傳 U/editability、B source candidate、legacy M_source、source_effect、sensitivity/read policy 及 execution evidence。constructor、check、start、runtime、integration 均 unverified；GUI 為 unimplemented。U 不由 M、OS、partial 或來源調查結果過濾。沒有計算最終 functional M 分母，也沒有新增 green／supported／macOS available 的結論。

## Bundle 與無損 raw metadata

完整 bundle 為 **20 檔、{repro['total_bundle_bytes']:,} bytes**：原四檔、下列 14 份選定 raw metadata、review-index.json、contract-v2.json。這 14 份是本契約列明的 inputs；不是全部 A3/A4 JSON artifacts。未收錄的 summary、A3 source-effect-follow-up、A4 review-input-pins 等仍在凍結的舊 evidence 中，本 reader 不會打開那些外部檔案。

reader 只讀傳入 bundle 下的固定 metadata 檔；source、Vendor、evidence、資產、檔案／Keychain／credential path 均是惰性資料字串。raw metadata 可用 source_metadata_bytes 逐 byte 取回，source_metadata 回傳包含 ExactNumber 的獨立副本。outer contract 與 payload symlink／越界在內容讀取前拒絕；固定 input identities 即使未提供 expected outer hash 仍必須符合 PINS。contract 的 module pins 是 metadata 身分聲明；真正執行 modules 的 bytes／origins 另由 verifier 與 portable receipt／外部 manifest 核對。

| 固定 input | bytes | SHA-256 |
| --- | ---: | --- |
{inputs}

## 新 API 與表單接線

將下列 **8 個 modules** 放在同一模組搜尋目錄，再提供完整 20 檔 bundle：format_contract、exact、reader、pins_v2、contract_v2、wire_v2、projection_v2、reader_v2。common_v2、baseline/build/verify/standalone/reproduce/demo/document/seal 均是開發／驗收工具，不是 portable reader dependency。

```python
from reader_v2 import CatalogV2
c = CatalogV2(bundle_directory, expected_contract_sha256="{sha((OUT/'contract-v2.json').read_bytes())}")
view = c.occurrence_view("sb142-e10ee46a11d2e91f2cb5cc83")
gap = c.source_gap(view["occurrence_id"])
refs = c.occurrence_evidence(view["occurrence_id"])
factory = c.factory_view(c.factory_id("outbounds", "socks"))
draft = c.factory_draft_view(factory["registry_id"])
wire = c.query_wire("occurrence", {{"occurrence_id": view["occurrence_id"]}})
```

| API | 回傳／用途 |
| --- | --- |
| occurrence_view(id) | 完整 occurrence、舊 snapshot、U/B/M/source/execution 分離 |
| source_evidence(ref)、occurrence_evidence(id) | 單一 anchor 定義／按 occurrence refs 原順序取回定義；不打開來源路徑 |
| source_gap(id) | 原樣 gap；無 gap 回傳 None；未知 ID 拋 KeyError |
| index_view()、contract_view() | 新版 index／固定身份與判讀規則的深副本 |
| source_metadata(name)、source_metadata_bytes(name) | 所列 14 份 raw metadata 的完整 value／immutable bytes |
| factory_view(id) | 全部 factory field IDs、順序、每個 field view 與 source-only 狀態彙總 |
| form_view(id) | 原有 form 與全部 descendant fields 的 source-only 彙總；不預先裁掉未驗證欄位 |
| factory_draft_view(id) | 固定原 unfinished draft；removed type 可 inspect，不能建立 draft |
| required_view(id, value, instance_pointer, selected_branches) | 原 concrete-instance required evaluator 的深副本 |
| children／at_path／of_kind／factories／factory_id | 原索引圖的完整查詢；精確數字、schema 與 G03 roots 可由 legacy snapshot 取回 |
| legacy_occurrence_snapshot／legacy_source_snapshot | 固定舊快照，不套用新 status 推論 |
| query_wire(operation, arguments) | occurrence／evidence／gap／factory／form 的固定 tagged wire envelope |

所有公開 mutable 回傳值使用 fresh／deep copies；raw bytes 是 immutable。candidate validators 比對完整 canonical value 並保留型別，True／1、False／0 不視為相等。它們只驗證 metadata view，沒有執行 configuration、core 或 user value validation。八種 presence 狀態、unknown structured values、Unicode／duplicate member order、exact numeric lexemes、schema required activation、removed stubs 與 unfinished drafts 皆保留。

Wire schema 見 [wire-contract.json](wire-contract.json)，六個實際 adapter 回應見 [query-examples.json](query-examples.json)，Swift 解碼範例見 [wire-swift.md](wire-swift.md)。這些是固定接線規格與資料示例；沒有編譯 Swift、改動 Sources／Package 或接上產品 UI。

## 七筆來源 partial

| occurrence ID | 原生 pointer | 未固定的來源條件 |
| --- | --- | --- |
{gaps}

五筆 TUN 的 built-in／stack helper 分支調查結果仍保留；overall partial 是所選 custom PlatformInterface.OpenInterface concrete implementation/version 未固定。兩筆 Tor 的 external version 未固定。此次沒有新 source investigation 或 Go constructor/check/start。

## 實際驗證與界線

完整 verifier 已通過 {len(v['checks'])} 項檢查及 {v['negative_count']} 個負案例，逐項覆核全部 IDs/content/ordered graph/schema/factories、708/120/588/7、995 refs、sensitivity/read policy/G03 及固定身份。負案例涵蓋跨 ID／owner／direction／version／OS／Go／order、partial 隱藏、boolean→supported、boolean→number、source→constructor/check/start/runtime/integration/GUI、U/factory/sensitive/read-policy 排除與 input identity。具體拒絕理由保存在 validation.json。outer synthetic symlink test 確認零次內容 read attempts。

獨立 process 複製完整 20 檔與全部 8 modules，以 -I -B 啟動；在 reader modules import 前安裝固定 whitelist。實際查詢有 {iso['positive_open_count']} 次 allowed opens，正向 outside／resource/process/write attempts 為 0。四個 outside-open entry probes 被拒絕；七個 synthetic audit control probes覆蓋 allowed-file write/create flags、socket/process/shell/library/filesystem mutation，底層 operation 執行次數為 0。這些 negative probes 的禁止嘗試分開記錄，不混入正向零次聲明。

固定 metadata 路徑未被 follow；實際載入 module origins／SHA 與原 module files 核對。隔離是 metadata reader 的預期 IO 證據，並非對任意惡意 Python 程式的安全 sandbox 保證。獨立 producer 從固定 inputs 重建全部 20 檔，與交付 bundle 逐 byte 一致。

| 同一次 Python process 觀察 | 數值 |
| --- | ---: |
| module import | {cost['module_import_seconds']:.6f} s |
| catalog load | {cost['catalog_load_seconds']:.6f} s |
| 100 次單 ID lookup median／max | {cost['lookup100_median_seconds']:.6f}／{cost['lookup100_max_seconds']:.6f} s |
| socks factory summary | {cost['socks_factory_view_seconds']:.6f} s |
| process max RSS | {cost['max_RSS_bytes']:,} bytes |

以上為此機器單次 Python 觀察，沒有重複樣本、Swift Codable／SwiftUI benchmark 或 macOS runtime integration 證據，不能外推成 UI 記憶體或效能承諾。

## 凍結、失敗與保存

Baseline 凍結 {len(b['frozen_files'])} 個既有 accepted files、{len(b['protected'])} 個 protected files、18 個直接 inputs 及三個 legacy module bytes；保留一筆較舊 capabilities.md receipt 被 T0 accepted lineage 取代的歷史紀錄，固定的是開始時現況，不會 rebaseline 遮蔽後續變更。

僅寫 scripts/catalog/runtime_v2、Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2、docs/evidence/v3-s2-catalog-2、.build/v3-s2-catalog-2。所有首次 receipt、失敗 log、舊 isolate、synthetic negative fixtures 與新 isolate 保留；唯一 symlink 是明列的 Agent synthetic outer-contract fixture，指向同一自建測試 scope 內的 inert target。Readback 只記錄 symlink target 字串，沒有跟隨該連結；inert target 本身按一般自建測試檔保存 hash。實際失敗及修正見 failure-history.json。

沒有 Git 初始化／commit，本專案仍為 non-Git；沒有動到 product core、SwiftUI／B、舊 suites、主方案、AGENTS、Sources、Tests、Package 或 protected implementation docs。沒有網路、Go、服務／helper、socket、代理設定、DNS／路由、資料庫或使用者配置／key／credential／user assets 操作。模型、推理設定及 Fast 沿用原值。

本包最後由 seal_v2 對 allowed scope 的檔案做 JSON／Python AST／UTF-8 readback、SHA inventory 與 frozen/protected hash 覆核。manifest 不含自己，外部 SHA 隨交付提供，供 T0 固定與獨立驗收；manifest 自我聲明不能充當外部信任根。
'''
 (EVIDENCE/'README.md').write_text(content)
 (EVIDENCE/'wire-swift.md').write_text('''# 固定 tagged wire 與 Swift 接線

wire version 是 `s2-catalog-2-query-wire-1`。request 有 operation、arguments，response 有 wire_version、operation、value；operation 僅 occurrence、evidence、gap、factory、form，identifier keys 依 wire-contract.json。query_wire 是 Python API，未建立 process／HTTP／socket server。

value 是 tagged union：null、boolean(value Bool)、number(lexeme String)、string(value String)、array(elements)、object(members [{key,value}])。所有數字進入 value 時都是 lexeme 字串，不經 Double／JSONDecoder 數字轉換；envelope 外的 docs 計量欄位不是 source value。object members 及 arrays 保持順序；unknown native value 內的既有 ordered members list 不轉 Dictionary，因此 duplicate member keys 仍保留。null、omitted、false、zero、empty states 是相異資料，不能由 Swift truthiness 合併。

以下是與固定 wire 匹配的 Decodable 文件範例。未編譯、未寫入 Sources，也未建立 GUI/runtime 接線證據。

```swift
struct CatalogResponse: Decodable {
    let wire_version: String
    let operation: String
    let value: CatalogValue
}

indirect enum CatalogValue: Decodable {
    case null
    case boolean(Bool)
    case number(String)
    case string(String)
    case array([CatalogValue])
    case object([Member])

    struct Member: Decodable {
        let key: String
        let value: CatalogValue
    }

    private enum Keys: String, CodingKey { case kind, value, lexeme, elements, members }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "null": self = .null
        case "boolean": self = .boolean(try c.decode(Bool.self, forKey: .value))
        case "number": self = .number(try c.decode(String.self, forKey: .lexeme))
        case "string": self = .string(try c.decode(String.self, forKey: .value))
        case "array": self = .array(try c.decode([CatalogValue].self, forKey: .elements))
        case "object": self = .object(try c.decode([Member].self, forKey: .members))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c,
                debugDescription: "Unsupported catalog value kind")
        }
    }
}
```

呼叫端先核對 wire_version，再按 operation 讀資料；source_effect 與 execution_evidence 分開呈現。closed 不顯示為 runtime supported。Unknown identifier 顯示查詢錯誤，不當成 no_additional_review。Factory/form 的 U fields 不由 partial、M_source、OS 或 runtime evidence 過濾。Removed factory 只提供 inspection；unfinished draft 保留 omitted states，不宣稱 completed/applicable。

Python demo 對六個真實 reader queries 做完整 tagged JSON encode/decode equality 及遞迴 tag-key/type 檢查，包含 number lexemes -0、9007199254740993、1e+99 與未知 Unicode duplicate members fixture。JSON Schema 檔案已讀回；本驗證不宣稱獨立第三方 JSON Schema engine 或 Swift JSONDecoder 已執行。
''')
 history=[
  {'item':'first build redirection','observed':'BUILD directory had not yet been created, so shell log redirection failed before Python started','retained_evidence':'active native conversation terminal receipt; no log file created','resolution':'create Agent-owned BUILD then run build-attempt-2; final20file reproduction passed'},
  {'item':'T0 outer contract/module identity static review','observed':'initial v2 read outer contract before boundary check and did not enforce fixed legacy module pins','retained_evidence':'.build/v3-s2-catalog-2/reader-before-T0-boundary-review.py','resolution':'boundary before read and fixed MODULE_PINS; actual inert symlink zero reads and altered module pin rejection passed','pre_fix_actual_sensitive_read_claim':False},
  {'item':'child boolean/number equality static review','observed':'ordinary Python equality admits True==1 and False==0 in candidate views','retained_evidence':'.build/v3-s2-catalog-2/isolated/modules/reader_v2.py and validation-attempt-1.log','resolution':'typed_equal in reader validators/composition; U, legacyM, removed factory and source-only flag mutants rejected in validation-attempt-3'},
  {'item':'validation-attempt-2 failed','observed':'new nested-copy test used nonexistent draft_value key; KeyError, exit1','retained_evidence':'.build/v3-s2-catalog-2/validation-attempt-2.log','resolution':'test real field_states nested copy; full final verifier exit0 with'+str(len(v['checks']))+'checks/'+str(v['negative_count'])+'negative cases','product_failure':False},
  {'item':'portable readonly flags/fixed-copy static review','observed':'initial audit checked mode strings but not os.open flags; whitelist derived from discovered files/copytree','retained_evidence':'.build/v3-s2-catalog-2/isolated/run.py and standalone-before-typed-equality.json','resolution':'fixed20file preflight and non-symlink copy, read-only flags, seven synthetic controls; final reader positive forbidden attempts0','pre_fix_actual_write_or_resource_operation':False},
  {'item':'descriptor type/profiling phase static review','observed':'one descriptor comparison still used Python equality and profiling was after the trap control buckets','retained_evidence':'.build/v3-s2-catalog-2/isolated-final/modules/reader_v2.py and isolated-final/run.py','resolution':'typed descriptor equality rejects equal-valued float byte counts; final profiling asserts unchanged blocked/forbidden counts; before-wire-fix validation-attempt-4 and isolated-sealed retained','content_hash_bypass':False},
  {'item':'T0 wire request/schema contract mismatch','observed':'T0 and local metadata-only reproduction confirmed extra argument accepted although schema additionalProperties=false','retained_evidence':'.build/v3-s2-catalog-2/T0-wire-request-mismatch-reproduction.json and reader-before-T0-wire-request-review.py','resolution':'exact supported string operation, object arguments, exact per-operation identifier key and string type checked before dispatch; all five operations extra/missing/wrong-key/wrong-type plus malformed operation/object mutants rejected; six normal response bytes unchanged; final isolated-wire-final corresponds to fixed reader'},
  {'item':'historical superseded capabilities receipt','observed':b['historically_superseded_receipts'],'retained_evidence':'baseline.json','resolution':'preserve historical hash and freeze current T0 accepted lineage; not a new-task drift'}]
 save(EVIDENCE/'failure-history.json',{'result':'retained','actual_failures_and_review_findings':history,'initial_validation_log':'.build/v3-s2-catalog-2/validation-attempt-1.log','final_validation_log':'.build/v3-s2-catalog-2/validation-attempt-5-wire-final.log','no_test_assets_deleted':True})
 print('README, fixed Swift wire document and real failure history saved; raw input14 scope explicit')
if __name__=='__main__':main()
