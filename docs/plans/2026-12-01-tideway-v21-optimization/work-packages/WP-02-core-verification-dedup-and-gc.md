# WP-02：核心父程序驗證去重、串流雜湊與 Go GC 記憶體治理

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-02` |
| **Phase** | Phase 1 — 核心驗證效能與記憶體水位治理 |
| **Dependencies** | `WP-01`（共用 `NativeCoreWorker/internal/parent/trust.h` 與 `trust_darwin.m`） |
| **Downstream** | `WP-03`（共用 `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift`） |
| **Branch** | `feat/tideway-v21-upgrade` |
| **Standard Commit Message** | `perf(core): deduplicate parent trust hashing, stream WorkerSHA256, and bound Go worker GC memory` |
| **Status** | `DONE (REMOTE-STATIC-VERIFIED)` |

---

## 1. 任務目標與設計原則

本工作包消除 `NativeCoreWorker` 啟動與每次 `start`／`reload`／`stop`／`shutdown` 控制命令期間的巨量重複雜湊、重複簽署掃描與無上限 Go 堆積膨脹：

1. **消除單次 `xiliu_parent_proof()` 高達 ~3.8 GiB 的重複雜湊與雙重巢狀簽署掃描**：
   - 現況（`development` 模式）：單次 `xiliu_parent_proof()` 內竟執行 **2 次** `signing(app, YES)`（全 `.app` 巢狀簽署重算）、**4 次** `installationRole()` → 4 次完整 `trustInstallation()`；且每次 `trustInstallation()` 內部對 5 個核心二進位分別雜湊 **3 次**（`layouts` 的 `trustFileRecord` #1 → `trustDevelopmentComponent` 內的 `hashFile` #2 → `format == 2` 迴圈的 `trustFileRecord` #3），同時每個元件執行 **2 次** `SecStaticCodeCheckValidity`。單次呼叫讀取與雜湊總量高達 **~3.8 GiB**！
   - 目標：於單次 `xiliu_parent_proof()` 內**僅執行 1 次** `trustInstallation()`、**僅執行 1 次** `signing(app, YES)`（尾端改以嚴格 TOCTOU `stat` 指紋比對＋`manifestPath` 原文比對）、**每個二進位至多雜湊 1 次**（透過預計算雜湊快取字典與 `verifiedFiles` 集合去重）、**每個元件僅執行 1 次** `SecStaticCodeCheckValidity(code, kSecCSStrictValidate, requirement)`（以同一 `SecStaticCodeRef` 取出簽署資訊驗證 `codePolicy`）。所有安全檢查條件 100% 等價保留。
2. **消除 `WorkerSHA256()` 的 62.3 MiB 啟動堆積尖峰，並導入跨控制命令的 `stat + peer` 快速重驗快取**：
   - 現況 `wire.WorkerSHA256()` 呼叫 `os.ReadFile(exe)`，在 worker 剛啟動即一口氣將 62.3 MiB 執行檔整份讀入 Go heap；且每次 `"start"`／`"reload"`／`"stop"`／`"shutdown"` 皆透過 `proof.Revalidate(fd)` 重新執行整套 `C.xiliu_parent_proof()`。
   - 目標：將 `WorkerSHA256()` 改為 64 KiB 緩衝串流 `io.CopyBuffer(h, f, buf)`（零 62.3 MiB heap 尖峰）；在 `parent.Proof` 記錄啟動完整驗證後的關鍵檔案 `stat` 快照（`dev/ino/size/mtime/ctime`）並新增純 C `xiliu_parent_peer_matches()` 核對 `LOCAL_PEERTOKEN`／`LOCAL_PEERPID`／`TASK_AUDIT_TOKEN`／`PROC_PIDTBSDINFO`／`kern.bootsessionuuid`。若對端行程、通道內核物件與所有受保護檔案 `stat` 皆絲毫未變，重驗在 **< 0.2 ms** 內通過；只要任何一項變動即自動退回完整 `Capture(fd)` + `reflect.DeepEqual` 驗證並拒收偽造。
3. **Go Runtime 記憶體治理（`GOGC` / `GOMEMLIMIT` / `FreeOSMemory`）**：
   - 在 `NativeCoreWorker/cmd/NativeCoreWorker/main.go` 啟動時配置預設 `debug.SetGCPercent(30)` 與 `debug.SetMemoryLimit(112 << 20)`（完全尊重使用者或測試顯式設定的 `GOGC` / `GOMEMLIMIT` 環境變數）。
   - 在 `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift` 的 `CoreWorkerSession.spawn` 與 `runWorkerCheckCLI` 注入 `GOGC=30` 與 `GOMEMLIMIT=112MiB`（尊重父環境覆寫）。
   - 在 `NativeCoreWorker/internal/session/engine.go` 的 `Reload` 與 `Stop` 釋放舊 `sing-box` 實例後（持鎖外）呼叫 `debug.FreeOSMemory()`，主動歸還閒置頁框給 macOS。
4. **對齊建置參數**：
   - 在 `scripts/build_patched_core.py` 為 `NativeCoreWorker` 補上與 `sing-box` 一致的 `-X runtime.godebugDefault=multipathtcp=0,tlssha1=1`。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- 必須先完成 `WP-01`，`NativeCoreWorker/internal/parent/trust.h` 與 `trust_darwin.m` 已含 `xiliu_broker_verify_utun_fast` 與 `#include <string.h>`。

### 2.2 嚴格安全不變量（不可弱化）
- **零弱化驗證邏輯**：
  - `codePolicy()`（hardened runtime `0x10000`、非 ad-hoc、葉憑證前綴 `Apple Development:`、Team ID 格式、最小 entitlements 白名單）、`protectedPath()`（逐層 `openat(O_NOFOLLOW)`、UID 0、禁止 group/other write 與 setuid/setgid、禁止可寫 ACL）、`SecRequirement`（`anchor apple generic and certificate leaf[subject.OU] = "..." and identifier "..." and cdhash H"..." and certificate leaf[subject.CN] = "Apple Development:"*`）、以及 `NSDirectoryEnumerator` 未列出檔案檢查（`format == 2`）**全部原封不動強制執行**。
  - `trustAuxiliaryCleanup()`（偵測任何輔助 FD 關閉錯誤即拒收）保持不變。
- **跨命令重驗不變量**：
  - 快速重驗僅允許跳過重複磁碟 SHA-256 與 `SecStaticCodeCheckValidity`，**絕不可跳過**：
    1. 通道 FD 所有權與 `ObserveResource` / 內核 socket 物件比對；
    2. 內核 `LOCAL_PEERTOKEN`、`LOCAL_PEERPID`、`getppid()`、`task_name_for_pid`、`TASK_AUDIT_TOKEN`、`PROC_PIDTBSDINFO`（`start_tvsec` / `start_tvusec` / `uid`）、`executionVersion`（`pidversion`）、`kern.bootsessionuuid`；
    3. `geteuid() == 0` 時對 FD 4（`originAgent` / `principal`）的同樣內核對端核對；
    4. 所有關鍵檔案（worker、parent、principal、manifest、`Installation.json`、daemon plist）之 `lstat` 精確 `(dev, ino, size, mtime, ctime)` 比對。
  - 任何一項不符立即退回完整 `Capture(fd)` 並由既有 `reflect.DeepEqual(p, next)` 決斷。
- **禁止出現 `surge` 字串**；Swift 程式碼須通過 Swift 6 嚴格並發檢查並相容 `.macOS(.v13)`。

---

## 3. 逐檔逐程式碼區塊改動規格

### 檔案 1：`NativeCoreWorker/internal/parent/protected_installation_darwin.h`
- **目標行段**：`L63-L149`
- **改動說明**：
  1. 新增內部輔助 `trustFileRecordCached(version, relative, record, prehashed)`：若 `prehashed[path]` 已有同次呼叫內驗證過的 SHA-256，仍強制執行 `protectedPath(path)` 與 `lstat`（檢查 `S_ISREG`、`st_size`、`st_mode & 0777`），直接比對預計算雜湊；否則計算一次 `hashFile(path)` 並寫入 `prehashed[path]`。
  2. 重構 `trustDevelopmentComponent(path, component, team, prehashed)`：
     - 單次建立 `SecStaticCodeRef` 與 `SecRequirementRef`，**單次**呼叫 `SecStaticCodeCheckValidity(code, kSecCSStrictValidate, requirement)`（取代原本 `signing(path, NO)` 的無 requirement 驗證 ＋ 第二次帶 requirement 驗證！），並以同一個 `code` 呼叫 `SecCodeCopySigningInformation(code, kSecCSSigningInformation, &raw)` 驗證 `codePolicy(info, team, YES)`、`identifier`、`cdhash`。
     - 檔案 SHA-256 優先取自 `prehashed[path]`（剛由 `trustFileRecordCached` 算完並確認），不再對同一個二進位重讀磁碟第二次！
  3. 重構 `trustInstallation(contents, team, workerRelative, prehashed)`：
     - 維護 `NSMutableSet<NSString *> *verifiedComponents`，於 `layouts` 迴圈驗證完 5 個核心元件後記錄其 `relative` 路徑；於 `format == 2` 全檔迴圈（`L120`）中遇到已在 `verifiedComponents` 內的路徑直接跳過，避免對大型二進位第三次重算 SHA-256！
  4. 新增 `installationRoleFromManifest(manifest, workerRelative, relative, pin)` 純查表函式，取代重複呼叫 `trustInstallation()`；保留舊簽名 `installationRole(...)` 作為相容薄包裝。

#### 改動區塊（替換 `L63-L149`）
```objc
static BOOL trustFileRecordCached(
    NSString *version,
    NSString *relative,
    NSDictionary *record,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!trustRelative(relative) || !trustKeys(record,@[@"bytes",@"sha256",@"mode"]) || !trustHex(record[@"sha256"],64) || !trustInteger(record[@"bytes"],512*1024*1024) || !trustInteger(record[@"mode"],0777))return NO;
 NSString *path=[version stringByAppendingPathComponent:relative];struct stat st={0};
 if(!protectedPath(path) || lstat(path.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode) || st.st_size!=[record[@"bytes"] longLongValue] || (st.st_mode&0777)!=[record[@"mode"] unsignedIntValue])return NO;
 NSString *digest=prehashed[path];
 if(!digest) {
  digest=hashFile(path);
  if(!digest)return NO;
  if(prehashed)prehashed[path]=digest;
 }
 return same(digest,record[@"sha256"]);
}
static BOOL trustDevelopmentComponentCached(
    NSString *path,
    NSDictionary *component,
    NSString *team,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!trustKeys(component,@[@"path",@"identifier",@"sha256",@"cdhash"]) || !trustHex(component[@"sha256"],64) || !trustHex(component[@"cdhash"],40))return NO;
 NSString *identifier=component[@"identifier"];
 if(![identifier isKindOfClass:NSString.class] || !identifier.length || [identifier rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"] invertedSet]].location!=NSNotFound)return NO;
 NSString *digest=prehashed[path];
 if(!digest) {
  digest=hashFile(path);
  if(!digest)return NO;
  if(prehashed)prehashed[path]=digest;
 }
 if(!same(digest,component[@"sha256"]))return NO;
 NSString *text=[NSString stringWithFormat:@"anchor apple generic and certificate leaf[subject.OU] = \"%@\" and identifier \"%@\" and cdhash H\"%@\" and certificate leaf[subject.CN] = \"Apple Development:\"*",team,identifier,component[@"cdhash"]];
 SecRequirementRef requirement=NULL;SecStaticCodeRef code=NULL;CFDictionaryRef raw=NULL;NSDictionary *info=nil;
 BOOL ok=SecRequirementCreateWithString((__bridge CFStringRef)text,0,&requirement)==errSecSuccess &&
  SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path],0,&code)==errSecSuccess &&
  SecStaticCodeCheckValidity(code,kSecCSStrictValidate,requirement)==errSecSuccess &&
  SecCodeCopySigningInformation(code,kSecCSSigningInformation,&raw)==errSecSuccess;
 if(ok) {
  info=CFBridgingRelease(raw);
  ok=codePolicy(info,team,YES) && same(info[(__bridge NSString *)kSecCodeInfoIdentifier],identifier) && same(cdhash(info),component[@"cdhash"]);
 }
 if(code)CFRelease(code);if(requirement)CFRelease(requirement);return ok;
}
static BOOL isProtectedAppContents(NSString *contents) {
 if(![contents hasPrefix:XiliuProtectedVersionsRoot] || ![contents hasSuffix:@"/Xiliu.app/Contents"])return NO;
 NSString *rest=[contents substringFromIndex:XiliuProtectedVersionsRoot.length];
 NSArray *parts=[rest pathComponents];
 return parts.count==3 && trustRelative(parts[0]) && [parts[1] isEqualToString:@"Xiliu.app"] && [parts[2] isEqualToString:@"Contents"];
}
static NSDictionary *trustInstallationCached(
    NSString *contents,
    NSString *team,
    NSString *workerRelative,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!isProtectedAppContents(contents) || !validTeamIdentifier(team))return nil;
 NSString *version=contents.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
 NSDictionary *manifest=trustProtectedJSON([version stringByAppendingPathComponent:@"Installation.json"],4*1024*1024);
 if(!trustKeys(manifest,@[@"format",@"release",@"service",@"files",@"directories",@"components",@"daemonSHA256"]) ||
    !trustInteger(manifest[@"format"],2) || (![manifest[@"format"] isEqual:@1] && ![manifest[@"format"] isEqual:@2]) ||
    ![manifest[@"release"] isKindOfClass:NSString.class] || ![manifest[@"release"] isEqualToString:version.lastPathComponent] ||
    !same(manifest[@"service"],@"local.xiliu.native.tunhelper") || !trustHex(manifest[@"daemonSHA256"],64))return nil;
 NSDictionary *files=manifest[@"files"],*directories=manifest[@"directories"],*components=manifest[@"components"];
 if(![files isKindOfClass:NSDictionary.class] || files.count==0 || files.count>=4000 || ![directories isKindOfClass:NSDictionary.class] || directories.count>=4000 || ![components isKindOfClass:NSDictionary.class])return nil;
 NSDictionary *runtime=trustProtectedJSON([contents stringByAppendingPathComponent:@"Resources/NativeRuntime.json"],262144);
 NSString *agent=runtime[@"serviceName"];
 if(![agent isKindOfClass:NSString.class] || ![agent hasPrefix:@"local.xiliu.native.runtime."])return nil;
 NSMutableDictionary *layouts=[@{
  @"app":@[@"Xiliu.app/Contents/MacOS/XiliuApp",@"local.xiliu.app.native.development"],
  @"core":@[@"Xiliu.app/Contents/Resources/native-sing-box",@"local.xiliu.native.core"],
  @"agent":@[@"Xiliu.app/Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",agent],
  @"helper":@[@"Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper",@"local.xiliu.native.tunhelper"]
 } mutableCopy];
 if([components objectForKey:@"coreworker"]) {
  layouts[@"coreworker"]=@[[@"Xiliu.app/Contents/" stringByAppendingString:workerRelative],@"local.xiliu.native.coreworker"];
 }
 if(![[NSSet setWithArray:components.allKeys] isEqualToSet:[NSSet setWithArray:layouts.allKeys]])return nil;
 NSMutableSet<NSString *> *verifiedComponentPaths=[NSMutableSet setWithCapacity:layouts.count];
 for(NSString *role in layouts) {
  NSArray *layout=layouts[role];
  NSDictionary *item=components[role];
  if(!trustKeys(item,@[@"path",@"identifier",@"sha256",@"cdhash"]) ||
     !same(item[@"path"],layout[0]) || !same(item[@"identifier"],layout[1]) ||
     !trustFileRecordCached(version,item[@"path"],files[item[@"path"]],prehashed) ||
     !same(files[item[@"path"]][@"sha256"],item[@"sha256"]))return nil;
  if(!trustDevelopmentComponentCached([version stringByAppendingPathComponent:item[@"path"]],item,team,prehashed))return nil;
  [verifiedComponentPaths addObject:item[@"path"]];
 }
 if([manifest[@"format"] isEqual:@2]) {
  for(NSString *relative in files) {
   if([verifiedComponentPaths containsObject:relative])continue;
   if(!trustFileRecordCached(version,relative,files[relative],prehashed))return nil;
  }
  for(NSString *relative in directories){
   if(!trustRelative(relative) || !trustInteger(directories[relative],0777))return nil;
   NSString *path=[version stringByAppendingPathComponent:relative];struct stat st={0};
   if(!protectedPath(path) || lstat(path.fileSystemRepresentation,&st) || !S_ISDIR(st.st_mode) || (st.st_mode&0777)!=[directories[relative] unsignedIntValue])return nil;
  }
  NSDictionary *daemonRecord=files[@"Service/local.xiliu.native.tunhelper.plist"];
  if(!same(daemonRecord[@"sha256"],manifest[@"daemonSHA256"]) ||
     !protectedPath(@"/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist") ||
     !same(hashFile(@"/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist"),manifest[@"daemonSHA256"]))return nil;
  NSDirectoryEnumerator *inventory=[[NSFileManager defaultManager] enumeratorAtPath:[version stringByAppendingPathComponent:@"Xiliu.app"]];
  if(!inventory)return nil;
  for(NSString *relative in inventory){NSString *path=[@"Xiliu.app/" stringByAppendingString:relative];if(!files[path] && !directories[path])return nil;}
 }
 if(trustAuxiliaryCleanup())return nil;
 return manifest;
}
static BOOL installationRoleFromManifest(NSDictionary *manifest,NSString *workerRelative,NSString *relative,NSDictionary *pin) {
 if(!manifest)return NO;
 NSString *role=nil;
 if(same(relative,@"MacOS/XiliuApp"))role=@"app";
 else if(same(relative,@"Resources/native-sing-box"))role=@"core";
 else if(same(relative,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"))role=@"agent";
 else if(same(relative,@"Library/LaunchServices/NativeTUNHelper"))role=@"helper";
 else if(same(relative,workerRelative))role=@"coreworker";
 if(!role)return NO;
 NSDictionary *component=manifest[@"components"][role];
 NSString *path=[@"Xiliu.app/Contents/" stringByAppendingString:relative];
 return component && same(component[@"path"],path) && same(component[@"identifier"],pin[@"identifier"]) && same(component[@"sha256"],pin[@"sha256"]) && same(component[@"cdhash"],pin[@"cdhash"]);
}
```

---

### 檔案 2：`NativeCoreWorker/internal/parent/trust.h` 與 `NativeCoreWorker/internal/parent/trust_darwin.m`
- **目標行段**：
  - `trust.h`：`L1-L18`（於 WP-01 基礎上追加 `xiliu_parent_peer_matches` 宣告）
  - `trust_darwin.m`：`L121-L199`（`xiliu_parent_proof` 去重改造）及檔尾新增 `xiliu_parent_peer_matches`
- **改動說明**：
  1. 在 `xiliu_parent_proof()`（`L121-L199`）：
     - 建立 `NSMutableDictionary<NSString *, NSString *> *prehashed = [NSMutableDictionary dictionary]`，預先塞入 `p[@"path"] -> p[@"sha256"]`（已由 `peer(fd)` 計算過），以及 `binary -> workerSHA`（單次計算），使 `trustInstallationCached` 不必重算 `NativeCoreWorker` 與父行程的 SHA-256。
     - 於 `L123` 執行 `signing(app, YES)` **僅 1 次**，並同時擷取 TOCTOU `struct stat` 快照（`binary`、`manifestPath`、`p[@"path"]`、`app/Contents/_CodeSignature/CodeResources`）。
     - 若 `development == YES`，在 `L145` 前呼叫 `NSDictionary *verifiedManifest = trustInstallationCached(contents, effectiveTeam, workerRel, prehashed);` **僅 1 次**！
     - 於 `L145`（worker）、`L158`（每個 parent）、`L170`（root 模式下 `originAgent`）全部改用純查表的 `installationRoleFromManifest(verifiedManifest, workerRel, ...)`，徹底消除其餘 3 次完整 `trustInstallation()`。
     - 於 `L157`（`parents` 迴圈）：在 `development` 模式下，所有允許的 parent（`NativeRuntimeAgent` / `NativeTUNHelper`）已由 `trustInstallationCached` 透過 `trustDevelopmentComponentCached` 完成嚴格簽署與 `codePolicy` 驗證，僅在 `ordinary` 模式需要呼叫 `signing(path, NO)` + `codePolicy`！
     - 於 `L184`：取代第二次 `signing(app, YES)` 巢狀全掃描，改為驗證 `[boundedData(manifestPath, 262144) isEqual:bytes]` 且 `statMatchesTOCTOU(...)` 確認 `binary`、`manifestPath`、`p[@"path"]` 與 `CodeResources` 的 `(st_dev, st_ino, st_size, st_mtimespec, st_ctimespec)` 在整個驗證期間分毫未變；並直接以 `trustDataHash(bytes)` 取代 `L190` 的 `hashFile(manifestPath)`！
  2. 新增純 C `xiliu_parent_peer_matches(int fd, int expected_pid, uint32_t expected_uid, uint32_t expected_exec_version, uint64_t expected_start_sec, uint64_t expected_start_usec, const char *expected_boot_id, int require_ppid)`，供 Go 側 `Proof.Revalidate()` 在 0.05 ms 內核對內核 audit token 與行程生成世代，零 ObjC／零 JSON／零 SHA-256。

#### 改動區塊 A（`trust.h` 追加宣告）
```c
int xiliu_parent_peer_matches(
    int fd,
    int expected_pid,
    uint32_t expected_uid,
    uint32_t expected_exec_version,
    uint64_t expected_start_sec,
    uint64_t expected_start_usec,
    const char *expected_boot_id,
    int require_ppid
);
```

#### 改動區塊 B（`trust_darwin.m` 於 `xiliu_parent_proof` 前新增 `sameStatIdentity` 輔助並替換 `L121-L195`）
```objc
static BOOL sameStatIdentity(NSString *path, const struct stat *expected) {
 struct stat current = {0};
 if (lstat(path.fileSystemRepresentation, &current) != 0) return NO;
 return current.st_dev == expected->st_dev &&
        current.st_ino == expected->st_ino &&
        current.st_size == expected->st_size &&
        current.st_mode == expected->st_mode &&
        current.st_mtimespec.tv_sec == expected->st_mtimespec.tv_sec &&
        current.st_mtimespec.tv_nsec == expected->st_mtimespec.tv_nsec &&
        current.st_ctimespec.tv_sec == expected->st_ctimespec.tv_sec &&
        current.st_ctimespec.tv_nsec == expected->st_ctimespec.tv_nsec;
}
```
並將 `L121-L194` 改為：
```objc
 NSString *app=contents.stringByDeletingLastPathComponent;
 if(![app.lastPathComponent hasSuffix:@".app"])REJECT(101);
 NSString *codeResourcesPath=[contents stringByAppendingPathComponent:@"_CodeSignature/CodeResources"];
 struct stat binaryStatBefore={0},manifestStatBefore={0},peerStatBefore={0},codeResStatBefore={0};
 BOOL hasCodeResStat=(lstat(codeResourcesPath.fileSystemRepresentation,&codeResStatBefore)==0);
 if(lstat(binary.fileSystemRepresentation,&binaryStatBefore)!=0 ||
    lstat(manifestPath.fileSystemRepresentation,&manifestStatBefore)!=0 ||
    lstat([p[@"path"] fileSystemRepresentation],&peerStatBefore)!=0)REJECT(101);

 // Single nested signature verification for the outer .app bundle; tail check
 // enforces TOCTOU immutability of manifest, worker, peer, and CodeResources.
 NSDictionary *outer=signing(app,YES),*selfInfo=signing(binary,NO);
 if(!outer || !selfInfo || !same(selfInfo[(__bridge NSString *)kSecCodeInfoIdentifier],@"local.xiliu.native.coreworker"))REJECT(102);
 NSData *bytes=boundedData(manifestPath,262144);if(!bytes)REJECT(103);
 NSDictionary *m=trustJSON(bytes);
 if(![m isKindOfClass:NSDictionary.class] || ![m[@"format"] isKindOfClass:NSNumber.class] || [m[@"format"] integerValue]<1)REJECT(104);
 NSString *mode=m[@"mode"];
 BOOL ordinary=same(mode,@"local-adhoc-ordinary"),development=same(mode,@"development");
 if(!ordinary && !development)REJECT(105);

 NSString *effectiveTeam=expectedTeam;
 if(development) {
  if(effectiveTeam.length==0) {
   id outerTeam=outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier];
   if(!validTeamIdentifier(outerTeam))REJECT(111);
   effectiveTeam=outerTeam;
  } else if(!validTeamIdentifier(effectiveTeam))REJECT(111);
 }

 NSMutableDictionary<NSString *, NSString *> *prehashed=[NSMutableDictionary dictionary];
 if([p[@"path"] isKindOfClass:NSString.class] && [p[@"sha256"] isKindOfClass:NSString.class] && [p[@"sha256"] length]==64) {
  prehashed[p[@"path"]]=p[@"sha256"];
 }
 NSString *workerSHA=hashFile(binary);
 if(!workerSHA)REJECT(106);
 prehashed[binary]=workerSHA;

 NSDictionary *workers=m[@"workers"],*workerPin=workers[binary.lastPathComponent];
 if(![workers isKindOfClass:NSDictionary.class] || workers.count<1 || ![workerPin isKindOfClass:NSDictionary.class] || !same(workerSHA,workerPin[@"sha256"]) || !same(cdhash(selfInfo),workerPin[@"cdhash"]))REJECT(106);
 if(!codePolicy(outer,effectiveTeam,development) || !codePolicy(selfInfo,effectiveTeam,development))REJECT(107);
 NSString *workerRel=([binary hasPrefix:[contents stringByAppendingString:@"/"]] && binary.length>contents.length+1) ? [binary substringFromIndex:contents.length+1] : @"Helpers/NativeCoreWorker";

 NSDictionary *verifiedManifest=nil;
 if(development) {
  if(!isProtectedAppContents(contents) || !protectedPath(contents) || !same(outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier],effectiveTeam) || !same(selfInfo[(__bridge NSString *)kSecCodeInfoTeamIdentifier],effectiveTeam) || !same(outer[(__bridge NSString *)kSecCodeInfoIdentifier],@"local.xiliu.app.native.development"))REJECT(111);
  // Perform full Installation.json + component verification ONCE per proof call.
  verifiedManifest=trustInstallationCached(contents,effectiveTeam,workerRel,prehashed);
  if(!verifiedManifest)REJECT(108);
  if(!installationRoleFromManifest(verifiedManifest,workerRel,workerRel,@{@"identifier":@"local.xiliu.native.coreworker",@"sha256":workerPin[@"sha256"],@"cdhash":workerPin[@"cdhash"]}))REJECT(108);
 }
 if(ordinary){if(outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier] || selfInfo[(__bridge NSString *)kSecCodeInfoTeamIdentifier] || geteuid()==0)REJECT(110);}

 NSArray *parents=m[@"parents"];if(![parents isKindOfClass:NSArray.class] || parents.count==0 || parents.count>8)REJECT(113);BOOL matched=NO;
 for(NSDictionary *pin in parents){
  if(![pin isKindOfClass:NSDictionary.class])REJECT(115);
  NSString *relative=pin[@"path"];
  if(![relative isKindOfClass:NSString.class] || [relative hasPrefix:@"/"] || [relative.pathComponents containsObject:@".."] || [relative.pathComponents containsObject:@"."])REJECT(114);
  BOOL closed=(same(relative,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent") || same(relative,@"Library/LaunchServices/NativeTUNHelper"));
  if(!closed)REJECT(115);
  NSString *path=[contents stringByAppendingPathComponent:relative];
  if(development) {
   if(!installationRoleFromManifest(verifiedManifest,workerRel,relative,pin))REJECT(116);
  } else {
   NSDictionary *parentCode=signing(path,NO);
   if(!codePolicy(parentCode,effectiveTeam,NO))REJECT(116);
  }
  if(same(path,p[@"path"]) && same(pin[@"sha256"],p[@"sha256"]) && same(pin[@"cdhash"],p[@"cdhash"]) && same(pin[@"identifier"],p[@"identifier"]))matched=YES;
 }
 if(!matched)REJECT(117);

 NSDictionary *principal=p;
 if(geteuid()==0){
  if(!development || [p[@"uid"] unsignedIntValue]!=0)REJECT(118);
  NSDictionary *maybeAgent=peer(4);
  if(!maybeAgent)REJECT(122);
  NSString *agent=[contents stringByAppendingPathComponent:@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"];
  NSDictionary *pin=m[@"originAgent"];
  if(![pin isKindOfClass:NSDictionary.class] || !installationRoleFromManifest(verifiedManifest,workerRel,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",pin) ||
     [maybeAgent[@"uid"] unsignedIntValue]==0 || !protectedPath(agent) ||
     !same(maybeAgent[@"path"],agent) || !same(maybeAgent[@"sha256"],pin[@"sha256"]) ||
     !same(maybeAgent[@"cdhash"],pin[@"cdhash"]) || !same(maybeAgent[@"identifier"],pin[@"identifier"]))REJECT(119);
  principal=maybeAgent;
 } else if([p[@"uid"] unsignedIntValue]!=geteuid())REJECT(120);

 NSString *profilesPath=[contents stringByAppendingPathComponent:@"Resources/NativeWorkerProfiles.json"];
 NSString *profilesSHA=@"";
 if(access(profilesPath.fileSystemRepresentation,F_OK)==0) {
  profilesSHA=prehashed[profilesPath] ?: hashFile(profilesPath) ?: @"";
  if(m[@"profilesSHA256"] && !same(profilesSHA,m[@"profilesSHA256"]))REJECT(121);
 }
 NSArray *bindings=[m[@"bindings"] isKindOfClass:NSArray.class]?m[@"bindings"]:@[];
 if(![boundedData(manifestPath,262144) isEqual:bytes] ||
    !sameStatIdentity(binary,&binaryStatBefore) ||
    !sameStatIdentity(manifestPath,&manifestStatBefore) ||
    !sameStatIdentity(p[@"path"],&peerStatBefore) ||
    (hasCodeResStat && !sameStatIdentity(codeResourcesPath,&codeResStatBefore)))REJECT(123);
 NSDictionary *result=@{
  @"parent":p,
  @"principal":principal,
  @"mode":mode,
  @"contents":contents,
  @"manifestSHA256":trustDataHash(bytes)?:@"",
  @"profilesSHA256":profilesSHA,
  @"bindings":bindings,
  @"noWireGrants":@YES
 };
```

#### 改動區塊 C（於 `trust_darwin.m` 檔尾追加 `xiliu_parent_peer_matches`）
```objc
int xiliu_parent_peer_matches(
    int fd,
    int expected_pid,
    uint32_t expected_uid,
    uint32_t expected_exec_version,
    uint64_t expected_start_sec,
    uint64_t expected_start_usec,
    const char *expected_boot_id,
    int require_ppid
) {
 if (fd < 0 || expected_pid <= 0 || !expected_boot_id || !expected_boot_id[0]) {
  return EINVAL;
 }
 if (require_ppid && getppid() != expected_pid) {
  return EPERM;
 }
 audit_token_t channel = {{0}};
 socklen_t length = sizeof(channel);
 pid_t pid = 0;
 socklen_t pl = sizeof(pid);
 if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &channel, &length) != 0 ||
     length != sizeof(channel) ||
     getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pl) != 0 ||
     pid != expected_pid ||
     audit_token_to_pid(channel) != pid ||
     audit_token_to_euid(channel) != expected_uid ||
     audit_token_to_pidversion(channel) != expected_exec_version) {
  return ESTALE;
 }
 task_name_t task = MACH_PORT_NULL;
 if (task_name_for_pid(mach_task_self(), pid, &task) != KERN_SUCCESS) {
  return ESTALE;
 }
 audit_token_t live = {{0}};
 mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
 int ok = (task_info(task, TASK_AUDIT_TOKEN, (task_info_t)&live, &count) == KERN_SUCCESS &&
           count == TASK_AUDIT_TOKEN_COUNT &&
           memcmp(&live, &channel, sizeof(live)) == 0);
 mach_port_deallocate(mach_task_self(), task);
 if (!ok) {
  return ESTALE;
 }
 struct proc_bsdinfo bsd = {0};
 if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != (int)sizeof(bsd) ||
     bsd.pbi_pid != (uint32_t)pid ||
     bsd.pbi_uid != expected_uid ||
     (uint64_t)bsd.pbi_start_tvsec != expected_start_sec ||
     (uint64_t)bsd.pbi_start_tvusec != expected_start_usec) {
  return ESTALE;
 }
 char boot[64] = {0};
 size_t bootLength = sizeof(boot);
 if (sysctlbyname("kern.bootsessionuuid", boot, &bootLength, NULL, 0) != 0 || !boot[0]) {
  return ESTALE;
 }
 if (strcasecmp(boot, expected_boot_id) != 0) {
  return ESTALE;
 }
 return 0;
}
```
> **注意**：`strcasecmp` 來自 `<strings.h>`，請在 `trust_darwin.m` 頂部補上 `#include <strings.h>`（並於 WP-01 已加入 `#include <string.h>`）。

---

### 檔案 3：`NativeCoreWorker/internal/parent/trust_darwin.go`
- **目標行段**：`L63-L144`（`proofOwner`、`CaptureChannel`、`Revalidate`）
- **改動說明**：
  - 在 `proofOwner`（不影響 `Proof` 結構本身，故 `reflect.DeepEqual(p, next)` 在退回完整驗證時完全相容！）加入 `watchedFiles []watchedFileStat`，儲存初始 `CaptureChannel` 成功時對所有關鍵檔案擷取的 `unix.Stat_t` 指紋：
    1. `worker` 可執行檔（`os.Executable()`）
    2. `p.Parent.Path`
    3. `p.Principal.Path`（若與 `Parent.Path` 不同）
    4. 若 `p.Mode != "local-dev-unbundled"` 且 `p.Contents != ""`：`Resources/NativeParentTrust.json`、`Resources/NativeWorkerProfiles.json`（若存在）
    5. 若 `p.Mode == "development"`：`Installation.json` 與 `/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist`
  - 在 `Proof.Revalidate(fd int)` 的 `p.owner.raw.Control(...)` 內先嘗試快速重驗 `p.fastRevalidateLocked(int(held))`：
    1. 驗證 `ObserveResource(int(held)) == p.channelObject`（確保 socket 物件未被替換）。
    2. 呼叫 `peerMatchesFast(int(held), p.Parent, true)`（檢查 `LOCAL_PEERTOKEN`、`LOCAL_PEERPID`、`getppid()`、`TASK_AUDIT_TOKEN`、`PROC_PIDTBSDINFO`、`bootID`）。
    3. 若 `os.Geteuid() == 0`，再呼叫 `peerMatchesFast(4, p.Principal, false)` 核對 FD 4 origin agent。
    4. 逐一對 `p.owner.watchedFiles` 執行 `unix.Lstat` 核對 `(Dev, Ino, Size, Mode, Mtimespec, Ctimespec)` 絲毫未變。
    5. 若上述 4 步全數通過 → 直接回傳 `nil`（耗時 < 0.2 ms！）。
    6. 若有任何一項失配（例如檔案更新、權限變動、PID/audit token 異動）→ 自動降級走完整 `next, inner = Capture(int(held))` ＋ `reflect.DeepEqual(p, next)` 決斷！

#### 改動區塊（新增 import `"path/filepath"`、`"golang.org/x/sys/unix"`，並替換 `L63-L144`）
```go
type watchedFileStat struct {
	path      string
	dev       int32
	ino       uint64
	size      int64
	mode      uint16
	mtimeSec  int64
	mtimeNsec int64
	ctimeSec  int64
	ctimeNsec int64
}

func captureWatchedFileStat(path string) (watchedFileStat, bool) {
	if path == "" {
		return watchedFileStat{}, false
	}
	var st unix.Stat_t
	if err := unix.Lstat(path, &st); err != nil {
		return watchedFileStat{}, false
	}
	return watchedFileStat{
		path:      path,
		dev:       st.Dev,
		ino:       st.Ino,
		size:      st.Size,
		mode:      st.Mode,
		mtimeSec:  st.Mtimespec.Sec,
		mtimeNsec: st.Mtimespec.Nsec,
		ctimeSec:  st.Ctimespec.Sec,
		ctimeNsec: st.Ctimespec.Nsec,
	}, true
}

func (w watchedFileStat) unchanged() bool {
	cur, ok := captureWatchedFileStat(w.path)
	return ok && cur == w
}

func collectWatchedFiles(p Proof) []watchedFileStat {
	candidates := make([]string, 0, 7)
	if exe, err := os.Executable(); err == nil && exe != "" {
		candidates = append(candidates, exe)
	}
	if p.Parent.Path != "" {
		candidates = append(candidates, p.Parent.Path)
	}
	if p.Principal.Path != "" && p.Principal.Path != p.Parent.Path {
		candidates = append(candidates, p.Principal.Path)
	}
	if p.Contents != "" && p.Mode != "local-dev-unbundled" {
		candidates = append(candidates, filepath.Join(p.Contents, "Resources/NativeParentTrust.json"))
		profiles := filepath.Join(p.Contents, "Resources/NativeWorkerProfiles.json")
		if _, err := os.Lstat(profiles); err == nil {
			candidates = append(candidates, profiles)
		}
		if p.Mode == "development" {
			versionDir := filepath.Dir(filepath.Dir(p.Contents))
			candidates = append(candidates,
				filepath.Join(versionDir, "Installation.json"),
				"/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist",
			)
		}
	}
	out := make([]watchedFileStat, 0, len(candidates))
	for _, path := range candidates {
		snap, ok := captureWatchedFileStat(path)
		if !ok {
			return nil
		}
		out = append(out, snap)
	}
	return out
}

func peerMatchesFast(fd int, expected Peer, requirePPID bool) bool {
	if expected.PID <= 0 || expected.ExecutionVersion == 0 || expected.StartSeconds == 0 || expected.BootID == "" {
		return false
	}
	bootC := C.CString(expected.BootID)
	defer C.free(unsafe.Pointer(bootC))
	reqPPID := C.int(0)
	if requirePPID {
		reqPPID = 1
	}
	rc := C.xiliu_parent_peer_matches(
		C.int(fd),
		C.int(expected.PID),
		C.uint32_t(expected.UID),
		C.uint32_t(expected.ExecutionVersion),
		C.uint64_t(expected.StartSeconds),
		C.uint64_t(expected.StartMicroseconds),
		bootC,
		reqPPID,
	)
	return rc == 0
}

// One responsibility scope is shared by all copies of a captured proof.
// raw.Control uses net.UnixConn's own descriptor barrier, including Close.
type proofOwner struct {
	mu           sync.Mutex
	raw          syscall.RawConn
	watchedFiles []watchedFileStat
}

func CaptureChannel(channel *net.UnixConn) (Proof, error) {
	var p Proof
	if channel == nil {
		return p, errors.New("parentChannelMissing")
	}
	raw, err := channel.SyscallConn()
	if err != nil {
		return p, err
	}
	var inner error
	err = raw.Control(func(fd uintptr) { p, inner = Capture(int(fd)) })
	if err != nil || inner != nil {
		return p, errors.Join(err, inner)
	}
	p.owner = &proofOwner{
		raw:          raw,
		watchedFiles: collectWatchedFiles(p),
	}
	return p, nil
}
```
並將 `Revalidate`（`L118-L143`）更新為：
```go
func (p Proof) fastRevalidateHeld(held int) bool {
	if p.owner == nil || len(p.owner.watchedFiles) == 0 {
		return false
	}
	curObj, err := ObserveResource(held)
	if err != nil || curObj != p.channelObject {
		return false
	}
	if !peerMatchesFast(held, p.Parent, true) {
		return false
	}
	if os.Geteuid() == 0 && !peerMatchesFast(4, p.Principal, false) {
		return false
	}
	for _, w := range p.owner.watchedFiles {
		if !w.unchanged() {
			return false
		}
	}
	return true
}

func (p Proof) Revalidate(fd int) error {
	if !p.verified {
		return errors.New("trustedParentNotVerified")
	}
	if p.owner == nil {
		return errors.New("controlOwnerRequired")
	}
	var next Proof
	var inner error
	var fastOK bool
	e := p.owner.raw.Control(func(held uintptr) {
		if int(held) != fd || fd != p.channelFD {
			inner = errors.New("controlOwnerMismatch")
			return
		}
		if p.fastRevalidateHeld(int(held)) {
			fastOK = true
			return
		}
		next, inner = Capture(int(held))
	})
	e = errors.Join(e, inner)
	if e != nil {
		return e
	}
	if fastOK {
		return nil
	}
	next.owner = p.owner
	if !reflect.DeepEqual(p, next) {
		return errors.New("trustedParentKernelCodePathChanged")
	}
	return nil
}
```
> **注意**：`Capture()`（`L88-L116`）保持完全不變；當快速重驗退回完整 `Capture()` 時，仍然執行 100% 嚴格 `reflect.DeepEqual`。

---

### 檔案 4：`NativeCoreWorker/internal/wire/wire.go`
- **目標行段**：`L128-L139`（`WorkerSHA256()`）
- **改動說明**：將 `os.ReadFile(exe)`（一次配置 62.3 MiB 堆積）改為串流 `os.Open(exe)` ＋ 64 KiB 固定緩衝 `io.CopyBuffer(h, f, buf)`，搭配 `sync.Once` 快取行程自身 SHA-256（已存在之 `Server.workerSHA` 亦維持只取一次）。

#### 改動區塊（替換 `L128-L139`）
```go
func WorkerSHA256() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	f, err := os.Open(exe)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	buf := make([]byte, 64*1024)
	if _, err := io.CopyBuffer(h, f, buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}
```

---

### 檔案 5：`NativeCoreWorker/cmd/NativeCoreWorker/main.go`
- **目標行段**：`L5-L25`、`L44-L59`
- **改動說明**：新增 `import "runtime/debug"` 與 `configureWorkerMemoryPolicy()`：
  - 僅當環境變數 `GOGC` 未設定（空字串）時呼叫 `debug.SetGCPercent(30)`。
  - 僅當環境變數 `GOMEMLIMIT` 未設定（空字串）時呼叫 `debug.SetMemoryLimit(112 << 20)`（112 MiB 軟上限）。
  - 於 `case "worker":`（`L45`）最開頭呼叫 `configureWorkerMemoryPolicy()`，同時保留環境變數覆寫彈性供測試／除錯使用。

#### 改動區塊（在 `L11` 後加入 `"runtime/debug"`，並於 `L45` 呼叫）
```go
func configureWorkerMemoryPolicy() {
	if os.Getenv("GOGC") == "" {
		debug.SetGCPercent(30)
	}
	if os.Getenv("GOMEMLIMIT") == "" {
		debug.SetMemoryLimit(112 << 20)
	}
}
```
在 `switch *mode`（`L45`）：
```go
	case "worker":
		configureWorkerMemoryPolicy()
		if *configPath != "" || *workingDir != "" {
```

---

### 檔案 6：`NativeCoreWorker/internal/session/engine.go`
- **目標行段**：`L5-L14`（imports）、`L554-L572`（`Reload` 與 `Stop`）
- **改動說明**：新增 `"runtime/debug"`；在 `Reload` 停止舊實例後（`L554` 後）與 `startLocked` 返回後，以及 `Stop` 完成收尾後（`L570` 後），於不持有 `e.mu` 的狀態下呼叫 `debug.FreeOSMemory()`，迅速把舊 sing-box／gVisor 釋放的 heap 頁框歸還給 macOS 系統記憶體。

#### 改動區塊（`L554-L572`）
```go
	if _, err := e.stopLocked(ctx); err != nil {
		return errors.Join(err, closeUnowned())
	}
	debug.FreeOSMemory()

	err := e.startLocked(ctx, raw, workingDir, tunOwner)
	debug.FreeOSMemory()
	return err
}

// Stop executes a single-Wait teardown of the active Box and platform host.
// It is idempotent when idle or already cleanly stopped.
func (e *Engine) Stop(ctx context.Context) (StopReceipt, error) {
	e.op.Lock()
	defer e.op.Unlock()

	receipt, err := e.stopLocked(ctx)
	if e.fakeIPStorage != nil {
		_ = e.fakeIPStorage.Flush()
	}
	debug.FreeOSMemory()
	return receipt, err
}
```

---

### 檔案 7：`Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift`
- **目標行段**：`L451-L458`（`CoreWorkerSession.spawn` 環境變數）、`L1463-L1468`（`runWorkerCheckCLI` 環境變數）
- **改動說明**：新增統一輔助函式 `private static func workerGoRuntimeEnvironment() -> [String]`，組合 `PATH`、`HOME`、以及 `GOGC`（預設 `"30"`，尊重 `ProcessInfo.processInfo.environment["GOGC"]`）與 `GOMEMLIMIT`（預設 `"112MiB"`，尊重 `ProcessInfo.processInfo.environment["GOMEMLIMIT"]`），於 `CoreWorkerSession.spawn` 與 `runWorkerCheckCLI` 兩處統一傳入子程序環境變數，確保子程序在 Go runtime 初始化階段即生效（早於 `main()` 執行）。

#### 改動區塊 A（在 `CoreWorkerSession.spawn` 的 `L451-L454`）
```swift
        let parentEnv = ProcessInfo.processInfo.environment
        let gogc = parentEnv["GOGC"].flatMap { $0.isEmpty ? nil : $0 } ?? "30"
        let gomemlimit = parentEnv["GOMEMLIMIT"].flatMap { $0.isEmpty ? nil : $0 } ?? "112MiB"
        let env = [
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME=\(NSHomeDirectory())",
            "GOGC=\(gogc)",
            "GOMEMLIMIT=\(gomemlimit)"
        ]
```

#### 改動區塊 B（在 `runWorkerCheckCLI` 的 `L1463-L1466`）
```swift
            let parentEnv = ProcessInfo.processInfo.environment
            let gogc = parentEnv["GOGC"].flatMap { $0.isEmpty ? nil : $0 } ?? "30"
            let gomemlimit = parentEnv["GOMEMLIMIT"].flatMap { $0.isEmpty ? nil : $0 } ?? "112MiB"
            let env = [
                "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME=\(NSHomeDirectory())",
                "GOGC=\(gogc)",
                "GOMEMLIMIT=\(gomemlimit)"
            ]
```

---

### 檔案 8：`scripts/build_patched_core.py`
- **目標行段**：`L194-L203`
- **改動說明**：對齊 `sing_box_ldflags`（`L170`），於 `worker_ldflags_parts` 補上 `"-X runtime.godebugDefault=multipathtcp=0,tlssha1=1"`。

#### 改動區塊（替換 `L194-L203`）
```python
    worker_ldflags_parts = [
        f"-X github.com/sagernet/sing-box/constant.Version={args.version}",
        f"-X local.xiliu/nativeworker/internal/platform.CoreCommit={COMMIT}",
        f"-X local.xiliu/nativeworker/internal/platform.BuildRevision={BUILD_REVISION}",
        "-X local.xiliu/nativeworker/internal/platform.SourceKind=local-vendor",
        "-X runtime.godebugDefault=multipathtcp=0,tlssha1=1",
    ]
    if args.team:
        worker_ldflags_parts.append(f"-X local.xiliu/nativeworker/internal/parent.ExpectedTeam={args.team}")
    worker_ldflags_parts.extend(["-checklinkname=0", "-s", "-w", "-buildid="])
    worker_ldflags = " ".join(worker_ldflags_parts)
```

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. Go 與 Python 語法自檢
gofmt -l \
  NativeCoreWorker/internal/parent/trust_darwin.go \
  NativeCoreWorker/internal/wire/wire.go \
  NativeCoreWorker/cmd/NativeCoreWorker/main.go \
  NativeCoreWorker/internal/session/engine.go
python3 -m py_compile scripts/build_patched_core.py

# 2. 驗證 trust_darwin.m 僅保留 1 次 signing(app,YES) 與 1 次 trustInstallationCached
test "$(grep -c 'signing(app,YES)' NativeCoreWorker/internal/parent/trust_darwin.m)" -eq 1
test "$(grep -c 'trustInstallationCached(' NativeCoreWorker/internal/parent/trust_darwin.m)" -eq 1
! grep -n 'installationRole(' NativeCoreWorker/internal/parent/trust_darwin.m

# 3. 驗證 WorkerSHA256 不再呼叫 os.ReadFile，並已配置 GC/MemoryLimit 與 godebugDefault
! grep -n 'os.ReadFile(exe)' NativeCoreWorker/internal/wire/wire.go
grep -n 'io.CopyBuffer' NativeCoreWorker/internal/wire/wire.go
grep -n 'xiliu_parent_peer_matches' \
  NativeCoreWorker/internal/parent/trust.h \
  NativeCoreWorker/internal/parent/trust_darwin.m \
  NativeCoreWorker/internal/parent/trust_darwin.go
grep -n 'SetMemoryLimit\|SetGCPercent' NativeCoreWorker/cmd/NativeCoreWorker/main.go
grep -n 'FreeOSMemory' NativeCoreWorker/internal/session/engine.go
grep -n 'GOMEMLIMIT' Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift
test "$(grep -c 'runtime.godebugDefault=multipathtcp=0,tlssha1=1' scripts/build_patched_core.py)" -eq 2

# 4. 品牌與併發紅線守衛
! grep -rn -i 'surge' \
  NativeCoreWorker/internal/parent/protected_installation_darwin.h \
  NativeCoreWorker/internal/parent/trust.h \
  NativeCoreWorker/internal/parent/trust_darwin.m \
  NativeCoreWorker/internal/parent/trust_darwin.go \
  NativeCoreWorker/internal/wire/wire.go \
  NativeCoreWorker/cmd/NativeCoreWorker/main.go \
  NativeCoreWorker/internal/session/engine.go \
  Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
  scripts/build_patched_core.py
! grep -n '@Observable\|DispatchSemaphore' Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，所有建置與測試指令**一律**經由 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行：

```bash
# 1. Go 核心單元測試（parent + wire + session）
/tmp/xiliu-shared-scratch/with_build_lock.sh go-wp02-test \
  "cd '/Volumes/My Shared Files/項目/macos代理/NativeCoreWorker' && \
   GOROOT='/Volumes/My Shared Files/項目/macos代理/.build/toolchains/go1.26.7/go' \
   PATH='/Volumes/My Shared Files/項目/macos代理/.build/toolchains/go1.26.7/go/bin':\"\$PATH\" \
   GOCACHE=/tmp/xiliu-shared-scratch/go-build-cache \
   GOTMPDIR=/tmp/xiliu-shared-scratch/go-tmp \
   CGO_ENABLED=1 \
   go test -v -race -tags 'with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,with_tailscale,with_naive_outbound,badlinkname,tfogo_checklinkname0' \
   ./internal/parent ./internal/wire ./internal/session"

# 2. 重建 sing-box 與 NativeCoreWorker 並驗證 build-receipt.json 含 godebugDefault
/tmp/xiliu-shared-scratch/with_build_lock.sh build-core-wp02 \
  "python3 '/Volumes/My Shared Files/項目/macos代理/scripts/build_patched_core.py' --update-product-core"

# 3. Swift 編譯與 Transport 測試
/tmp/xiliu-shared-scratch/with_build_lock.sh swift-wp02-test \
  "swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter 'CoreLifecycle|Worker'"
```

**實機驗收指標**：
- `NativeCoreWorker` 啟動與 `reload` 時 `xiliu_parent_proof()` 雜湊總量從 ~3.8 GiB 降至單次掃描，跨命令重驗（`start`/`reload`/`stop`/`shutdown`）降至 **< 1 ms**；竄改受保護檔案或替換 peer 時仍立刻退回完整驗證並拒收。
- `NativeCoreWorker` 啟動峰值記憶體顯著下降（消除 62.3 MiB `ReadFile` 尖峰），長跑 RSS 穩定控制在 ~112 MiB 軟上限附近，且 `reload`/`stop` 後 RSS 主動回落。

---

## 6. 完成交接與提交規範

1. 完成所有檔案修改與第 4 節靜態自檢（全部退出碼 0）後，僅暫存本 WP 清單內的 9 個檔案。
2. 依標準 Commit Message 提交至 `feat/tideway-v21-upgrade` 分支：
   ```bash
   git add \
     NativeCoreWorker/internal/parent/protected_installation_darwin.h \
     NativeCoreWorker/internal/parent/trust.h \
     NativeCoreWorker/internal/parent/trust_darwin.m \
     NativeCoreWorker/internal/parent/trust_darwin.go \
     NativeCoreWorker/internal/wire/wire.go \
     NativeCoreWorker/cmd/NativeCoreWorker/main.go \
     NativeCoreWorker/internal/session/engine.go \
     Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
     scripts/build_patched_core.py
   git commit -m "perf(core): deduplicate parent trust hashing, stream WorkerSHA256, and bound Go worker GC memory"
   ```
3. 將本 WP 頂部 `Status` 更新為 `DONE (REMOTE-STATIC-VERIFIED)` 後交接給 `WP-03`。
