#!/usr/bin/env python3
"""Stage the reviewable report, then freeze/read back own artifact trees only."""
import argparse,hashlib,json,time
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,write
from package_candidate import NAME,EXPECTED,identify

def load(name):return json.loads((EVIDENCE/name).read_text())
def update(path,data):
 if path.exists() and path.read_bytes()==data:return
 path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)

def stage():
 if (EVIDENCE/'manifest.json').exists():raise RuntimeError('frozen packet cannot be restaged')
 candidate=ROOT/'Vendor/candidates'/NAME;protected=load('protected-and-frozen-audit.json');source=load('source-freeze.json');exit=load('owned-process-audit.json');net=load('network-exit-audit.json');cap=load('capability-result.json')
 for p in sorted((ROOT/'scripts/native-core-candidate').iterdir()):
  if p.is_file() and p.suffix in ['.py','.go','.c','.h']:update(EVIDENCE/'final-source/runner'/p.name,p.read_bytes())
 results={
 'C01':{'status':'PASS','scope':'fixed production source / locally reproducible candidate preparation','binarySHA256':EXPECTED,'sameToolchainUnpatchedSHA256':load('latest-build-unpatched.json')['binarySHA256'],'candidateIndependentBuilds':load('candidate-receipt.json')['reproducibleLocalBuild'],'proofBoundary':'same local toolchain/cache/SDK; not a fresh-host or full module archive hash proof'},
 'C02':{'status':'PASS','scope':'native StartSTUNTest / grpc-websockets controlled loopback, unchanged same core after cancellation','candidateRows':len(load('native-stun-all-result.json')['rows']),'candidateAllRowsPassed':all(x['passed'] for x in load('native-stun-all-result.json')['rows']),'allCancelRawDatagramsStrictlyAfterClose':sum(sum(e['atNS']>row['closeAtNS'] for e in row['events']) for row in load('native-stun-all-result.json')['rows'] if 'closeAtNS' in row),'proofBoundary':'synthetic RFC5780 classification branches and owned configured SOCKS relay; real WAN NAT behavior unverified'},
 'C03':{'status':'UNVERIFIED','scope':'controlled requested regressions passed; remaining physical/platform cases retained','controls':{'finalRoutes':{'rows':26,'allPassed':all(x['passed'] for x in load('routes-both-latest.json')['rows'])},'finalInherited':{'rows':2,'allPassed':all(x['passed'] for x in load('ambiguity-latest.json')['rows'])},'finalWildcardDerived':load('wildcard-derived.json')['counts'],'finalBurst':{'rows':32,'allPassed':all(x['passed'] for x in load('burst-latest.json')['rows'])},'udpLifecycle':{'allVariantsRows':36,'candidateRows':12,'allPassed':load('udp-lifecycle-result.json')['passed']},'cleanupGoCases':6,'OSInjectedCases':63,'nonCGODiagnosticCases':4},'remaining':[{'case':'physical foreign source IP','status':'UNVERIFIED','evidence':'Errno49 when binding unconfigured 127.0.0.2; no alias/system changes; address rejection helper is controlled injection'}, {'case':'exact real OS PID reuse / cross-user/root/permission boundary','status':'UNVERIFIED','evidence':'actual holder exit and same-port new socket generation passed; controlled OS-response injection passed, not actual PID reuse or elevated execution'}],'processBudget':'one scan at a time, at most 16 active/waiting requests, total queue+scan cooperative 100ms budget; synchronous libproc calls cannot be forcibly interrupted','corePIDAttributionBoundary':'core logs expose path/user, not matched PID; self-owned PID/FD/tuple/generation are independently inspected; coreReturnedPID remains null'},
 'C04':{'status':'UNVERIFIED','schemaTagsSourceParityStatus':'PASS','schemaSHA256':cap['rows']['corrected']['schemaSHA256'],'all17BaseTagsPreserved':True,'adapterIncludeOptionSchemaSourceUnchanged':cap['publicCapabilitySourceUnchanged'],'remaining':[{'case':'complete M runtime / account / real private-key / hardware / helper / TUN / formal signing / daily use','status':'UNVERIFIED','evidence':'scope excluded; no capabilities removed to pass controlled checks'}, {'case':'nonCGO with_purego complete M equivalence and Naive libcronet.dylib runtime','status':'UNVERIFIED','evidence':'diagnostic process unknown behavior only; not the selected formal candidate'}],'AppSelectedCandidate':False},
 'C05':{'status':'UNVERIFIED','currentExitProtectionFreezeStatus':'PASS','protectedFilesUnchanged':protected['protectedCount'],'olderFrozenEvidenceFilesUnchanged':protected['frozenFiles'],'canonicalUniqueSourceInputsUnchanged':source['canonicalUniqueActualFiles'],'coreLaunchesReapedWithExit0':exit['coreLaunchCount'],'ownLiveProcesses':len(exit['ownedLiveProcesses']),'savedNetworkPairsEqual':net['allSavedNetworkPairsEqual'],'rawCopies':load('raw-index.json')['copiedFiles'],'historicalEvidenceGaps':[{'case':'failed first route run immediate after-network snapshot','status':'UNVERIFIED','evidence':net['failedRouteSupplement']}, {'case':'early unpatched/STUN-only before-build complete source hashes','status':'UNVERIFIED','evidence':'original receipts and after-build supplements retained; final canonical build has pre/after hashes'}, {'case':'nonCGO original standalone Python runner source','status':'UNVERIFIED','evidence':'original was inline Python; actual config/traffic/log/PID/build raw retained, no saved standalone source claim'}]}
 }
 if not protected['allUnchanged'] or not source['allCanonicalInputsUnchanged'] or not exit['allCoresReapedWithExit0'] or exit['ownedLiveProcesses'] or not net['auditNetworkUnchanged']:raise RuntimeError('required current audit incomplete')
 for group in ['finalRoutes','finalInherited','finalBurst','udpLifecycle']:
  if not results['C03']['controls'][group]['allPassed']:raise RuntimeError('required current regression failed')
 write(EVIDENCE/'result.json',{'packet':'S4-NATIVE-CORE-CANDIDATE-1','preparedAtNS':time.time_ns(),'candidate':str(candidate),'candidateSHA256':EXPECTED,'state':'candidate prepared; controlled checks verified; explicit platform and historical evidence gaps retained','checks':results,'wholeS4Complete':False,'O01O06GUIComplete':False,'defaultChanged':False,'helperInstalled':False,'privateKeyMaterialAccessed':False,'databaseSchemaChanged':False,'GitCommitCreated':False,'soleWriter':True,'childAgents':0,'noFurtherRuntimeRerunsRequired':True,'finalFreeze':'manifest generated only after review of staged report'})
 report=f'''# S4-NATIVE-CORE-CANDIDATE-1 交付

候選已建置並保存為 `{NAME}`，正式候選為 **CGO enabled / Go 1.26.7 / darwin arm64**。本包完成可供後續版本管理明確選用的候選準備及受控驗證；**C03 的實際平台項、C04 完整 M runtime、C05 的歷史證據缺口仍列未驗證，尚未宣告完整 S4、O01/O06 GUI 或日常版通過**。

## 候選身分

| 項目 | 實際結果 |
|---|---|
| Binary | `Vendor/candidates/{NAME}/binary/sing-box` |
| SHA256 | `{EXPECTED}` |
| 大小 | 84,413,570 bytes |
| Core | v1.14.2 / `af6e64c3b69e6132ebaee0e1a3d24e93903f6709`，tree `d4edc37a0f8ea49f5307aefdbcaf67295c56c45c` |
| sing | `v0.9.6-0.20260922013354-87c33f17688f` / `87c33f17688fe3dd80eeabef7c3f7a69152ccd42`，tree `417152b537e585fbe56268867618890a64eadfca` |
| Go | 候選及未修正對照 1.26.7；既有官方 binary 1.26.8，兩者分列 |
| 相同工具鏈未修正 SHA | `9939cf834be76391c4b660e1db2421aebf284729bba82b94a3057ecd895344af` |
| Schema SHA | `{cap['rows']['corrected']['schemaSHA256']}`；三個實際核心及既有 schema bytes 一致 |
| 原官方 SHA | `d652879eed7e38b866fa980bc2e119dcdb13968fe5e6583670293a258686d0e7`，原 bytes 未變 |
| Version / buildinfo | 實際候選輸出 1.14.2、Go1.26.7、全部 17 tags、CGO enabled；未印 Revision，未假造內嵌 commit |
| 簽署 metadata | 實際 `Signature=adhoc`、`linker-signed`、無 TeamIdentifier；正式 Apple 簽署／日常版驗收未驗證 |

兩個獨立輸出目錄的完整候選 bytes 相同。固定 production source 以 commit→tree→blob 查核，未下載或解壓完整來源／module archive，未取得 testdata／真實私鑰。新取得來源與明確 production library/embeds 保留 Git blob SHA；原唯讀 cache 的實際 production files 保留 SHA。**完整 module archive h1、完整 SDK/系統函式庫及新主機冷建置並未重新認證**。原未修正版早期命令有 absolute replacements 及無效的 `constant.Commit` ldflag；其不存在於固定 constant source，未產生 Revision。不能將該原始 binary 與 final 的差異宣稱只由三份 patch 造成。

## C01–C05 判定

| 判準 | 狀態 | 證據及界線 |
|---|---|---|
| C01 固定來源／候選準備／本機可重現 | 通過 | 1,077 core + 300 sing production 檔案、130 module bindings、兩次相同 SHA；receipt/provenance/來源/授權條款已保存。重現界線如上 |
| C02 原生 STUN | 通過（受控範圍） | 最終候選 14/14：literal/FQDN、6 個 NAT 分類分支、binding/mapping/filtering 取消及自有 configured SOCKS relay。4 次取消 socket 1→0；嚴格 close marker 後封包亦為 0，同一 core/relay 持續活著且 GetVersion 正確 |
| C03 UDP／Darwin process 完整回歸 | 未驗證（受控部分通過） | final routes 26、same-core burst 32、inherited 2、wildcard 8、候選 lifecycle 12 全通過；實際外部 source IP、真 PID reuse、跨用戶/root/permission 仍未驗證 |
| C04 完整能力 | 未驗證（結構相同性通過） | 三版 schema bytes、17 tags、adapter/include/option/schema bytes 一致，63 個 option Go 檔案未變。未用刪功能通過；完整 M runtime、帳戶/key/硬體/helper/TUN/簽署保留必要驗收 |
| C05 完整證據要求 | 未驗證（目前退出／保護／凍結通過） | 161 次 core launch 均有原始同 PID exit0/reaped、目前 own residual 0；273 protected + 6,297 frozen evidence 檔案未變；15 組保存前後 raw proxy/DNS 全一致。早期失敗 run 的即時 after、早期完整 pre-build hash、nonCGO 原 inline runner 缺口如實保留 |

## 已修正的具體失敗

STUN 的原始 literal-IP 路徑沒有實際 UDP request 且出錯；FQDN 原路徑成功。原生取消後官方／同工具鏈未修正版仍有 retransmission 及存活 UDP socket。修正統一透過 packet adapter 發送，context cancel 關閉 Run 所有 socket，並在返回前 join watcher/in-flight 工作；NAT 相位取消不再當作有效分類。

上游已提供 mixed TCP `OriginDestination` 與 UDP actual source，不再增加舊公開 adapter fields。仍需 private peer lock、response-write failure close、firstPacket error release，以及 Darwin 同 EUID nonroot 的唯一 holder／audit token／socket generation 檢查。Darwin bypass 原 200ms positive cache，每次重新驗證。初版重用舊 100ms miss cooldown 造成 **24 筆 burst 中 20 筆 unknown**；原失敗保存，後由 context-aware 序列化取代，32 筆無刻意等待的正常正反 flow 均通過。

目前 process lookup 一次一個 scan、至多 16 個活動／等待請求，queue+scan 使用 **cooperative 100ms 預算**；同步 libproc syscall 不能強制中斷，這不是 hard wall-clock deadline。core 日誌回傳 path/user，未回傳 matched PID；fixture 的 physical PID/FD/tuple/generation 另行查核，`coreReturnedPID` 保留 null。

UDP lifecycle 三版共 36 筆通過，包括已建立 association 的 idle timeout、再次建立及實際核心重啟；原版在這些 descriptor 關閉案例也通過。獨立 Go cleanup fixture 真正執行原版 3 FAIL／候選 6 PASS；63 個 OS-response fault injection PASS，不冒充真實提權、PID reuse 或權限實機覆核。

Wildcard 原始報告以「沒找到 Python」誤把找到另一 holder 的官方／未修正版列 PASS。原報告未改，`wildcard-derived.json` 依 raw logs 要求「沒有任何 found process path 且明確 unknown」，更正為官方 6 PASS/2 FAIL、未修正版 6 PASS/2 FAIL、候選 8 PASS。mechanisms 首次 compile failure 與後續真 runtime FAIL 也由 `mechanisms-history-derived.json` 分列。`regression-patch-decision.json` 的舊 cooldown 語意／舊 process SHA 是歷史原件，已被 `process-budget-refinement.json` 與 `regression-final-decision.json` 取代。

## 必須保留的未驗證項目

- physical foreign source IP：macOS 無 127.0.0.2 alias，bind 回傳 Errno49；未變更系統網路。不同 port 實際案例通過，地址拒絕 helper injection 通過，不替代物理不同 IP。
- 真 OS PID reuse、跨用戶/root/permission：實際 holder exit 與同一 port 的新 socket generation 通過；OS faults 為受控回應注入。
- RFC5780 fixture 的 OTHER-ADDRESS 是相同自有 loopback IP、不同 port，mapped address 變化是腳本產生。它證明分類／控制分支，不證明真 WAN NAT。
- nonCGO diagnostic SHA `a76429fb5e6739bccf3b4691013db2518693c74bcec1e2d69343f1711947ca9d`，使用原 tags 另加 `with_purego`；4 筆 v4/v6 TCP/UDP 保守 unknown 通過，不宣稱 Naive libcronet.dylib 或全部 M runtime 等價，未作正式候選。
- 首次 route failure bypass 即時 after-network snapshot。13 個原始 core exit0/reaped receipts 保留；稍後獨立 network/ps 觀察與 before 值相同且無 own residual，**不回填為當時 after 證據**。
- 初次 unpatched/STUN-only 沒有完整 pre-build hashes；after-build supplement 留原時間界線。final canonical build 有 pre/after full-scope hashes。
- nonCGO 首次測試為 inline Python；實際 config/traffic/log/PID/build raw 保留，未宣稱原 standalone runner 已保存。

## 保存與後續接點

`receipt.json`、schema、catalog-reference、三份 patch、source/core、source/sing、public licenses/NOTICE 及 acquisition/build provenance 位於獨立候選目錄。完整 raw／失敗／historical source／final runners／四份 T0 independent readback 位於本 evidence packet；3,263 個 runtime/build/inspection raw copies 已保存。core binary 各有 exact SHA 並留原 build output，未重複複製所有中間 binary。

canonical unique **source/library/embed inputs 為 7,517**；T0 的 **7,519** 包含另外兩個相同 binary outputs，bytes/count 在 `source-count-reconciliation.json` 對齊。三份 patch 的 final diff 僅在新 core 8 個、新 sing 2 個來源檔案；既有 product、TidewayCore／ProcessIdentityBridge 公開契約、DB schema、AGENTS、主方案、README、acceptance 未變。原官方與兩個 1.14.0 修正核心對歷史 receipt 的 bytes/SHA 核對通過。

此專案實際無 `.git`，因此保留 before/patch/provenance/readback，未自行初始化或建立 commit。沒有安裝 helper、切換代理、改系統 DNS/路由、讀／產生真實私鑰、選取 App default 或取消原開發暫停點。下一包 O01/O06 組合與 GUI 明確選用由 T0 另行 dispatch；本候選的選用需要使用本 receipt 身分，不沿用原官方 binary SHA 的信任宣告。

`reproduce.md` 提供保存 input 的本機重現方式。最後 `manifest.json` 及候選 `manifest.json` 才固定 members；其 SHA 與讀回驗證另存 `.build/v3-s4-native-core-candidate-1/freeze-readback.json`，避免 manifest 自我引用。
'''
 update(EVIDENCE/'delivery.md',report.encode())
 reproduction='''# 本機重現契約

此文件供 Codex Desktop 工具覆核，未在交付收尾後自動重跑。

保存的 canonical input 在 `source-freeze.json`；它固定 7,517 個 source/library/embed files。候選 `provenance/build.mod` / `build.sum` 與 raw canonical build 記錄固定來源/版本/relative module replacements。兩個既有 final output 的 bytes 相同，SHA 為 `c027da3e8f431adeb7303dcba10caac5756205ac190868db255dc416d67f77f1`。

在相同 workspace/toolchain/cache/SDK 中可使用：

```sh
python3 -B scripts/native-core-candidate/reproduce_local.py
```

Runner 先驗證全部 saved source bytes，使用 canonical build.mod/sum 建立新的同深度 reproduction output 目錄，固定 Go 1.26.7、CGO1、全部原 tags、GOTOOLCHAIN=local、GOPROXY=off、GOSUMDB=off、GOENV=off、GOWORK=off。它不下載／解壓、不改 App/default、不覆寫候選、原 source 或 cache；輸出與 stdout/stderr/receipt 保留於新 `.build/.../reproduction/local-<uuid>`。完成後再次核對 saved sources 並要求同一 binary SHA；任何 drift 或 mismatch 都保存失敗且不替換候選。

新取得 production blobs 的來源 recipe 是 acquire.py / acquire_deps.py / acquire_assets.py：先 commit metadata→tree SHA→非截斷 tree inventory，再按 allowlist 取得 exact raw blobs 並驗 Git blob/SHA256。保留 LICENSE/NOTICE，未知 non-code、testdata、tests、私鑰及完整 archives 排除；Go 不得自動下載。只取得 actual production imports 所需依賴及明確公開 library/embed，不承諾跨環境完整 module archive h1。

補丁 recipe 為 prepare_stun.py、prepare_regressions.py、refine_process_budget.py；final patch SHA 與 candidate receipt 對齊。recipe 的早期 decision 欄位可能保留歷史 cooldown 說明，final 判斷必須讀 regression-final-decision.json。不得在原 packet 目錄覆寫重新取得來源／baseline／receipts，重做 acquisition 應使用新的隔離 packet。

官方 Go1.26.8、未修正版 Go1.26.7、候選 Go1.26.7 的實際 version/buildinfo 分列；候選 version 不印 Revision，固定 commit 證明在 receipt/inventory，不能假造內嵌官方修訂號。未修正版早期 command 的 absolute replacements／多餘 constant.Commit ldflag 也保留，不把 binary difference 都歸因為 patch。
'''
 update(EVIDENCE/'reproduce.md',reproduction.encode());update(candidate/'README.md',('本目錄是獨立 local corrected candidate，未被 App 選用。\n\n候選身分、SHA、來源與能力界線見 receipt.json；交付及正式未驗證項目見 '+str(EVIDENCE/'delivery.md')+'。本機重現方式見 '+str(EVIDENCE/'reproduce.md')+'。原官方及既有修正版未被取代。\n').encode())
 print(json.dumps({'staged':str(EVIDENCE/'delivery.md'),'C01C02':'PASS controlled/local scope','C03C04C05':'UNVERIFIED with tested components and exact evidence gaps','candidateSHA256':EXPECTED}),flush=True)

def freeze():
 candidate=ROOT/'Vendor/candidates'/NAME
 if (EVIDENCE/'manifest.json').exists() or (candidate/'manifest.json').exists():raise RuntimeError('already frozen; use existing readback')
 if not (EVIDENCE/'delivery.md').is_file() or not (EVIDENCE/'result.json').is_file():raise RuntimeError('report must be staged and reviewed')
 baseline=load('baseline.json');unchanged=all(identify(ROOT/p)==v for p,v in baseline['existingProtected'].items()) and all(identify(ROOT/p)==v for files in baseline['frozenEvidence'].values() for p,v in files.items())
 if not unchanged or identify(candidate/'binary/sing-box')['sha256']!=EXPECTED:raise RuntimeError('protected or artifact drift at freeze')
 for tree in [candidate,EVIDENCE]:
  files={str(p.relative_to(tree)):identify(p) for p in sorted(tree.rglob('*')) if p.is_file()}
  if any(p.is_symlink() for p in tree.rglob('*')):raise RuntimeError('freeze symlink')
  write(tree/'manifest.json',{'formatVersion':1,'frozenAtNS':time.time_ns(),'packet':'S4-NATIVE-CORE-CANDIDATE-1','root':str(tree),'candidateSHA256':EXPECTED,'fileCount':len(files),'files':files,'selfExcluded':True,'candidateManifest':identify(candidate/'manifest.json') if tree==EVIDENCE else None,'mutablePointersInsidePacket':False,'scope':'only this newly prepared isolated candidate/evidence tree; does not modify or redefine older frozen packets'})
 audits={}
 for tree in [candidate,EVIDENCE]:
  manifest=json.loads((tree/'manifest.json').read_text());drift=[name for name,value in manifest['files'].items() if identify(tree/name)!=value];actual={str(p.relative_to(tree)) for p in tree.rglob('*') if p.is_file() and p!=tree/'manifest.json'};extra=sorted(actual-set(manifest['files']));missing=sorted(set(manifest['files'])-actual);audits[str(tree)]={'manifest':identify(tree/'manifest.json'),'members':len(manifest['files']),'drift':drift,'extra':extra,'missing':missing,'readbackPassed':not drift and not extra and not missing}
 result={'atNS':time.time_ns(),'audits':audits,'protectedAndOlderFrozenUnchangedAtFreeze':unchanged,'candidateSHA256':EXPECTED,'evidenceResult':identify(EVIDENCE/'result.json'),'evidenceDelivery':identify(EVIDENCE/'delivery.md'),'sourceFreeze':identify(EVIDENCE/'source-freeze.json'),'finalDiff':identify(EVIDENCE/'final-diff.json'),'candidateReceipt':identify(candidate/'receipt.json'),'noRuntimeRerun':True,'frozen':all(x['readbackPassed'] for x in audits.values())};write(BUILD/'freeze-readback.json',result);print(json.dumps(result,ensure_ascii=False),flush=True)

def main():
 parser=argparse.ArgumentParser();parser.add_argument('phase',choices=['stage','freeze']);args=parser.parse_args();stage() if args.phase=='stage' else freeze()

if __name__=='__main__':main()
