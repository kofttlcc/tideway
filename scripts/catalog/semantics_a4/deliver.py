"""Source-only backend supplement and readable A4 evidence; no product changes."""
from common import *
from verify import load_package,validate_package
def main():
 package=load_package();checked=validate_package(package);o=package['overlay.json'];s=package['summary.json'];remaining=package['remaining.json']['remaining']
 limits=[
  {'name':'HTTP2 timers','finding':'Client IdleTimeout -> ReadIdleTimeout; nonzero including negative schedules; every ReadFrame attempt resets before error check. PingTimeout<1 defaults15s. Server custom PRI/h2c positive IdleTimeout only; GOAWAY then zero streams/sent condition then1s shutdown. TLS/H1 and Go1.27 wrappers cannot substitute.','actual_execution':'unverified'},
  {'name':'Tor percent formatting and error disclosure','finding':'Bine SETCONF concatenates original key and quoted value, then passes entire command as fmt format without operands through textproto. Quoting does not escape percent: %% can collapse and valid verbs can produce missing-argument diagnostics. Box error path includes original key/value. Preserve sensitivity/read-policy; future backend/GUI error masking remains required. Tor arbitrary argv/options effects depend on an unfixed externally selected Tor implementation.','actual_execution':'unverified'},
  {'name':'TUN fixed native vs custom platform','finding':'Fixed Darwin NativeTun and System/Mixed/GVisor helpers were traced to entrypoint/typed ownership boundaries. Built-in branches do not consume configured five targets into user-controlled effect; libbox nonempty UID rejects and target getters are absent. Custom PlatformInterface.OpenInterface receives full Options but its external implementation is not fixed: five rows remain partial with that exact consumer gap.','actual_execution':'unverified'},
  {'name':'DERP STUN ownership','finding':'Enabled source opens independent UDP listener/default3478 and responds to validated binding requests. Fixed Service.Close omits stunListener; loop lacks context cancellation branch and ignores write error. Known static lifecycle gap; no socket/goroutine leak observed in execution.','actual_execution':'unverified'},
  {'name':'NTP write result','finding':'Successful offset and true flag reach Darwin Settimeofday after security policy. Clock write failure is logged and update returns nil; Start also logs initial update error. Nil return cannot certify clock write success.','actual_execution':'unverified'},
  {'name':'SSH capability failure','finding':'DisablePTY denies PTY request, DisableForwarding gates TCP handling, DisableSFTP accepts subsystem request then handler exits1 before user/backend lookup. Build tags, ACL/current user and platform shell conditions remain; no hostkey/account/shell/socket work executed.','actual_execution':'unverified'},
  {'name':'Accepted no-op fields','finding':'SOCKS/HTTP/mixed inbound DomainResolver and neighbor DHCP/mDNS options have typed acceptance with proved no corresponding effect in fixed consumers. Legacy M_source=true is not proof of functional macOS support.','actual_execution':'unverified'},
  {'name':'Network and source availability','finding':'WireGuard, bridge PF, DHCP discovery, STUN, NTP, auth, UoT and OpenVPN/OpenConnect effects are source observations only. Build/permission/platform/installation/runtime conditions cannot shrink U or manufacture M=false. DNS PUSH is remote announcement, not local system DNS mutation.','actual_execution':'unverified'}]
 rows=[]
 for p in o['patches']:
  rows.append({k:p[k] for k in ['original_id','target_kind','symbol','json_pointer_pattern','binding','sensitivity_and_read_policy','U_retained','build_OS_conditions','remaining_gap']}|{
   'original_A3_patch_sha256':p['A3_full_patch_sha256'],'effect':p['after']['source_effect'],'status':p['after']['source_effect_status'],
   'legacy_M_source':p['after']['M_source'],'conditions':p['after']['conditions'],'ordered_evidence_refs':p['after']['evidence_refs'],
   'backend_constructor_runtime_GUI':'unverified; GUI unimplemented','final_functional_M':'not inferred'})
 save(EVIDENCE/'backend-source-addendum.json',{'format':'s0-a4-120-backend-source-addendum-v1','fixed_sing_box_commit':COMMIT,
  'exact_ID_count':120,'rows':rows,'known_source_limitations':limits,'runtime':'unverified','source_only':True,'final_functional_M_denominator':'not computed'})
 base='../../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/'
 lines=['# S0-A4 固定來源效果交付','',
  f'已完成 120 個 exact-ID 的來源調查與版本化 overlay：來源效果 closed **{s["source_effect_status_counts"].get("closed",0)}**，partial **{len(remaining)}**。partial 仍是未驗證，不是完成率或功能支援判定。',
  '',f'固定 sing-box v1.14.2 commit `{COMMIT}`；Sing commit `{SING}`。來源版本與行號見每筆 ordered evidence refs 及完整 dependency lock。候選 Go1.26.8 與 module minimum Go1.25.5 分開記錄；HTTP2 Go1.27 wrapper 不適用此候選。',
  '', '## 範圍與來源契約','',
  'Exact 120 = A3 剩餘99 source-unknown + 9 HTTP2 timer + 12 Name/auth-context。每筆保留原 A3 original_id、symbol、pointer、enclosing/type branch、binding、完整 before、敏感度與讀取政策、U、原 build/OS 條件及完整 A3 patch SHA256。其餘588筆逐筆比對 frozen A3；A2 7799 true+2 false 未改。',
  '', '來源 closed 可以表示有效 consumer、條件性 effect、reject、metadata 或 accepted no-op。`M_source` 是歷史來源註記；不能單獨呈現功能可用。8509 是 A2 source table 子集，9506 是 catalog field occurrences；兩者均不是全產品功能 M 分母。B、constructor、check、start、runtime、GUI、R01/S4/S6 仍依各自驗收；本包不提供實機證據。',
  '', '消費順序：catalog9506 → A2 source table8509 → frozen A3 708-row overlay → A4 120-row overlay → 明示 remaining → 分別驗收 backend／GUI／constructor／runtime／功能 M。A4 after 仍保留舊 A3 policy_id/evidence 作歷史 provenance；目前判定須使用 A4 classification、source_effect_status、ordered refs 與完整 after，不能只讀舊 policy 或 boolean。',
  '', '## 主要來源判讀','']
 for limit in limits:lines += [f'- **{limit["name"]}**：{limit["finding"]}']
 lines += ['', '## 尚未閉合的 exact IDs','', '所有 partial 均保留 U、unknown legacy M、已查範圍與下一個具體 consumer。固定 native TUN helper 的已完成追查不再列作未做工作。','']
 for r in remaining:
  lines += [f'### {r["symbol"]} — {r["original_id"]}', '',
   f'- 原 pointer：`{r["json_pointer_pattern"]}`；來源效果：`{r["source_effect_status"]}`；legacy M：`unknown`。',
   '- 精確剩餘原因：'+r['gap']['remaining_effect_evidence'],
   '- 已查來源：'+r['gap']['inspected_source_range'],
   '- 下一 consumer：'+r['gap']['next_production_consumer'], '']
 lines += ['## 驗證與信任邊界','',
  '獨立 review-input seal 在最終驗證前一次封存審核程式、來源、lock 與 metadata。每次 verifier 都讀回 pin，expected rules 由審核程式產生，不信任可改的人工 JSON。source bank 逐項校對固定 commit、Git tree blob SHA1、SHA256、完整 URL、實際行數與 excerpt。完整 after 及所有 keys 精確比較；新增 availability 欄位也拒絕。',
  '', '整包 verifier 直接核對六份成品：overlay、contract、remaining、summary、manual registry、實際708筆 effective source layer。不能只驗 overlay digest 來代替實際588筆 readback。剩餘清單不能省略 partial，summary 不得偽稱全 closed。',
  '', '本地 seal／manifest 可寫，單憑自己雜湊不構成外部認證。最終 manifest SHA256 須由 T0 獨立保存作 trust root；檔案及來源雜湊只證明資料一致性，不能證明 App 或 macOS 行為。',
  '', '已保存 source guard/order assertions、完整 adversarial data mutations、四次六成品 byte-exact 重建、369 A3／62 S2／15 baseline inputs／6 protected／3備份 readback。失敗紀錄及早期版本的 log 保留；沒有執行舊 full suite 或 Go/core/constructor/check。實際計數見下列證據文件，現況以最新成品與驗證報告為準。',
  '', '## 成品與驗證證據','',
  f'- [A4 overlay]({base}overlay.json)、[完整708筆 source layer]({base}A3-effective-source-layer.json)、[精確剩餘清單]({base}remaining.json)、[summary]({base}summary.json)。',
  '- [Backend source addendum](backend-source-addendum.json)、[review-input pins](review-input-pins.json)、[整包驗證](overlay-validation.json)。',
  '- [來源斷言](source-contract-validation.json)、[反例驗證](adversarial-validation.json)、[四次重現](reproducibility.json)、[來源與語法讀回](artifact-readback.json)。',
  '- [範圍／凍結讀回](scope-validation.json)、[失敗與修正紀錄](failure-history.json)、[驗收邊界](acceptance-report.json)、[最終manifest](manifest.json)。',
  '', '## 寫入與實際操作','',
  '僅 scripts/catalog/semantics_a4/、Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/、docs/evidence/v3-s0-a4/、.build/v3-s0-a4/ 四個新範圍。來源只下載固定官方倉庫的必要 production Go/module metadata 個別檔；沒有 archive、test、fixture、key material 或使用者資產。所有 Python 呼叫均設定 PYTHONDONTWRITEBYTECODE=1。',
  '', '沒有 App 修改、安裝 helper、開啟 listener/FD、啟動服務或 core、修改系統代理/DNS/routes、DB/schema、私鑰/credential/user config/vault/global settings，也沒有刪除。非 Git 目錄保留可核對備份，不初始化 Git 或 commit。T0 的 README/acceptance 與 T1-B 的 Swift/Tests/Package/GUI/decisions ownership 保持。',
  '', '## 重現方式','', '僅下列新包資料驗證；不執行 Go 原始碼或產品：','', '```sh',
  'PYTHONDONTWRITEBYTECODE=1 python3 scripts/catalog/semantics_a4/verify.py',
  'PYTHONDONTWRITEBYTECODE=1 python3 scripts/catalog/semantics_a4/test_source_contract.py',
  'PYTHONDONTWRITEBYTECODE=1 python3 scripts/catalog/semantics_a4/test_mutants.py',
  'PYTHONDONTWRITEBYTECODE=1 python3 scripts/catalog/semantics_a4/reproduce.py',
  'PYTHONDONTWRITEBYTECODE=1 python3 scripts/catalog/semantics_a4/manifest.py --verify',
  '```','',
  '最終 manifest 封存後重跑會改動測試報告或測試目錄，須視為新驗證產物，不能覆寫 pins 或把 drift 重新基線化。', '']
 (EVIDENCE/'README.md').write_text('\n'.join(lines))
 acceptance={'contract':read(EVIDENCE/'acceptance-contract.json'),'package_validation':{'status':'passed','evidence':'overlay-validation.json',**checked},
  'source_effect_closure':{'status':'partial; seven exact gaps remain' if remaining else 'passed','counts':s['source_effect_status_counts'],'remaining_exact_IDs':[r['original_id'] for r in remaining],
   'limitations':'No product completion claim; no functional M denominator or B/runtime/GUI/R01/S4/S6 certification'},
  'requirements':[{'requirement':v,'status':'未驗證：remaining exact source consumers' if i==1 and remaining else '通過：A4 source/data package範圍',
   'evidence':[['overlay-validation.json','scope-validation.json'],['backend-source-addendum.json',str((OUT/'remaining.json').relative_to(ROOT))],['README.md','overlay-validation.json'],[str((OUT/'remaining.json').relative_to(ROOT))],['overlay-validation.json','review-input-pins.json','artifact-readback.json'],['adversarial-validation.json'],['reproducibility.json','artifact-readback.json'],['scope-validation.json']][i]} for i,v in enumerate(read(EVIDENCE/'acceptance-contract.json')['requirements'])]}
 save(EVIDENCE/'acceptance-report.json',acceptance)
 print('120-row source addendum and full gap/readable delivery saved; source closure remains',len(remaining),'partial')
if __name__=='__main__':main()
