import AppKit
import SwiftUI
import ServiceManagement
import TidewayNativeTransport
import TidewayNativeUI

@MainActor final class NativeTUNInstallation:ObservableObject {
    @Published var status="尚未檢查 helper 安裝"
    @Published var failure:String?
    @Published var signed=false
    @Published var localInstalled=false
    @Published var localServiceDisabled=false
    @Published var finishReady=false
    private var cachedLocalTrust: NativeLocalInstallation.Trust?
    private var cachedSignedValid: Bool = false
    private var pendingSheet: (host: NSWindow, sheet: NSWindow)?
    private var contents:URL{Bundle.main.bundleURL.appendingPathComponent("Contents")}
    var localMode:Bool{NativeLocalInstallation.isLocalContents(contents)}
    private var initialPackage:URL{Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Tideway-local-install.pkg")}
    private var updatePackage:URL{Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Tideway-local-update.pkg")}
    var isInitialLocalCandidate:Bool{
        localMode && !localInstalled && FileManager.default.fileExists(atPath:initialPackage.path) && !FileManager.default.fileExists(atPath:NativeLocalInstallation.root.path)
    }
    var installPackage:URL{isInitialLocalCandidate ? initialPackage : updatePackage}
    var installReady:Bool{localMode ? !localInstalled && FileManager.default.fileExists(atPath:installPackage.path) : signed}
    var managementReady:Bool{localMode ? (localInstalled && !localServiceDisabled) : signed}
    var available:Bool{FileManager.default.fileExists(atPath:Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/NativeTUN.json").path)}

    private enum OffMainLocalCheckResult: Sendable {
        case ready(trust: NativeLocalInstallation.Trust, serviceEnabled: Bool, hasUpdateRecord: Bool)
        case failed(errorDescription: String, isInstalledPath: Bool, finishReady: Bool)
    }

    private enum OffMainSignedCheckResult: Sendable {
        case valid
        case invalid(String)
    }

    func verifyManagementReadyForWatchdog() async -> Bool {
        guard available else {
            status = "此版本未附正式 TUN helper"
            localInstalled = false
            localServiceDisabled = false
            signed = false
            return false
        }
        let targetContents = contents
        if localMode {
            let existingTrust = cachedLocalTrust
            let outcome = await Task.detached(priority: .utility) { () -> OffMainLocalCheckResult in
                do {
                    let trust: NativeLocalInstallation.Trust
                    if let existingTrust {
                        do {
                            try existingTrust.revalidate()
                            trust = existingTrust
                        } catch {
                            let fresh = try NativeLocalInstallation.verify(contents: targetContents)
                            try fresh.revalidate()
                            trust = fresh
                        }
                    } else {
                        let fresh = try NativeLocalInstallation.verify(contents: targetContents)
                        try fresh.revalidate()
                        trust = fresh
                    }
                    let serviceEnabled = (try? NativeLocalInstallation.serviceEnabled()) ?? true
                    let hasUpdateRecord = FileManager.default.fileExists(
                        atPath: NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.transactionName).path
                    )
                    return .ready(trust: trust, serviceEnabled: serviceEnabled, hasUpdateRecord: hasUpdateRecord)
                } catch {
                    let isInstalledPath = targetContents.path == NativeLocalInstallation.contents.path
                    let finishOK = isInstalledPath
                        && (try? NativeLocalInstallation.verifyInstallerPayload(contents: targetContents)) != nil
                    return .failed(
                        errorDescription: String(describing: error),
                        isInstalledPath: isInstalledPath,
                        finishReady: finishOK
                    )
                }
            }.value

            if signed != false { signed = false }
            switch outcome {
            case .ready(let trust, let serviceEnabled, let hasUpdateRecord):
                cachedLocalTrust = trust
                if localInstalled != true { localInstalled = true }
                if localServiceDisabled != !serviceEnabled { localServiceDisabled = !serviceEnabled }
                if finishReady != true { finishReady = true }
                if failure != nil { failure = nil }
                let nextStatus: String
                if !serviceEnabled {
                    nextStatus = "本機接管服務已停用；請在服務管理中重新啟用同版服務。"
                } else {
                    nextStatus = hasUpdateRecord
                        ? "新版本安裝檔已核對。請檢查服務連通；更新未提交時 helper 會拒絕新的 TUN 接管。可由安裝程式驗證或續行更新，全機流量須另按套用。"
                        : "本機接管服務安裝檔已核對。請檢查服務連通，全機流量須另按套用。"
                }
                if status != nextStatus { status = nextStatus }
                return serviceEnabled
            case .failed(let errorDescription, let isInstalledPath, let finishOK):
                cachedLocalTrust = nil
                if localInstalled != false { localInstalled = false }
                if localServiceDisabled != false { localServiceDisabled = false }
                if finishReady != finishOK { finishReady = finishOK }
                if !isInstalledPath {
                    let nextStatus = isInitialLocalCandidate
                        ? "這是本機初次安裝候選。點擊「安裝本機服務」由系統安裝程式要求管理員批准安裝至受保護目錄；完成後請啟動 /Library/Application Support/TidewayLocal/versions/current/Tideway.app。"
                        : "這是本機更新候選。更新僅接受既有 20261008-local-self-use-tun-1-r1，保留舊版及資料；由系統安裝程式要求管理員批准。完成後請使用新安裝樹內的汐流。"
                    if status != nextStatus { status = nextStatus }
                } else {
                    let nextStatus = "本機安裝驗證失敗；請保留安裝檔與 journal，先核對版本及權限。禁止接管或覆蓋。"
                    if status != nextStatus { status = nextStatus }
                    if failure != errorDescription { failure = errorDescription }
                }
                return false
            }
        }

        if !cachedSignedValid {
            let signedOutcome = await Task.detached(priority: .utility) { () -> OffMainSignedCheckResult in
                do {
                    let packageInfo = try NativeTUNPackage.load(targetContents)
                    _ = try packageInfo.authenticate(targetContents)
                    return .valid
                } catch {
                    return .invalid(String(describing: error))
                }
            }.value
            switch signedOutcome {
            case .valid:
                cachedSignedValid = true
                if signed != true { signed = true }
                if failure != nil { failure = nil }
            case .invalid(let err):
                cachedSignedValid = false
                if signed != false { signed = false }
                if failure != err { failure = err }
            }
        } else if !signed {
            signed = true
        }
        updateSMAppServiceStatus()
        return signed
    }

    private func updateSMAppServiceStatus() {
        let current = SMAppService.daemon(plistName: NativeTUNPackage.plist).status
        var nextStatus: String
        switch current {
        case .notRegistered: nextStatus = "helper 未安裝"
        case .requiresApproval: nextStatus = "helper 等待系統設定中的使用者批准"
        case .enabled: nextStatus = "helper 已獲系統批准；連通與接管需另行回讀"
        case .notFound: nextStatus = "helper plist／服務尚未找到"
        @unknown default: nextStatus = "helper 系統狀態未知"
        }
        if !signed { nextStatus += " · 此為 Apple 簽署選項；目前元件未符合該選項的簽署需求" }
        if status != nextStatus { status = nextStatus }
    }

    func refresh(){
        guard available else{status="此版本未附正式 TUN helper";return}
        if localMode {
            finishReady=false
            do{
                let trust = try NativeLocalInstallation.verify(contents:contents)
                try trust.revalidate()
                cachedLocalTrust=trust
                localInstalled=true
                let serviceEnabled=(try? NativeLocalInstallation.serviceEnabled()) ?? true
                localServiceDisabled = !serviceEnabled
                finishReady=true
                failure=nil
                let hasUpdateRecord=FileManager.default.fileExists(atPath:NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.transactionName).path)
                if !serviceEnabled {
                    status = "本機接管服務已停用；請在服務管理中重新啟用同版服務。"
                } else {
                    status = hasUpdateRecord
                        ? "新版本安裝檔已核對。請檢查服務連通；更新未提交時 helper 會拒絕新的 TUN 接管。可由安裝程式驗證或續行更新，全機流量須另按套用。"
                        : "本機接管服務安裝檔已核對。請檢查服務連通，全機流量須另按套用。"
                }
            }
            catch {
                cachedLocalTrust=nil
                localInstalled=false
                localServiceDisabled=false
                if contents.path != NativeLocalInstallation.contents.path {
                    status = isInitialLocalCandidate
                        ? "這是本機初次安裝候選。點擊「安裝本機服務」由系統安裝程式要求管理員批准安裝至受保護目錄；完成後請啟動 /Library/Application Support/TidewayLocal/versions/current/Tideway.app。"
                        : "這是本機更新候選。更新僅接受既有 20261008-local-self-use-tun-1-r1，保留舊版及資料；由系統安裝程式要求管理員批准。完成後請使用新安裝樹內的汐流。"
                }else{status="本機安裝驗證失敗；請保留安裝檔與 journal，先核對版本及權限。禁止接管或覆蓋。";failure=String(describing:error);finishReady=(try? NativeLocalInstallation.verifyInstallerPayload(contents:contents)) != nil}
            }
            signed=false;return
        }
        do{let packageInfo=try NativeTUNPackage.load(contents);_ = try packageInfo.authenticate(contents);cachedSignedValid=true;signed=true}catch{cachedSignedValid=false;signed=false;failure=String(describing:error)}
        updateSMAppServiceStatus()
    }
    func install() async {
        refresh()
        if localMode {
            guard installReady else{failure="找不到本版本更新包，或新版本已安裝；請使用交付目錄內的更新包或續行更新。";return}
            let alert=NSAlert()
            if isInitialLocalCandidate {
                alert.messageText="開啟本機服務安裝程式？"
                alert.informativeText="將受保護核心與 NativeTUNHelper 安裝至 /Library/Application Support/TidewayLocal/versions/current 並註冊系統服務。管理員批准後不自動套用 TUN；完成後請啟動安裝樹內的汐流並回讀服務狀態。"
            } else {
                alert.messageText="開啟本機服務更新程式？"
                alert.informativeText="僅將已核定 r1 更新至 20261009-function-completeness-1-r1。管理員批准後先停止並確認舊 helper 的網路恢復，再切換至新版本；舊版 App 及資料保留。新版本目的地已存在或恢復未知會拒絕覆蓋。更新不自動套用 TUN；原服務停用時保持停用。"
            }
            alert.addButton(withTitle:"取消");alert.addButton(withTitle:"開啟安裝程式")
            guard await response(alert) == .alertSecondButtonReturn else{return}
            guard NSWorkspace.shared.open(installPackage) else{failure="系統安裝程式未能開啟；尚未確認安裝。";return}
            status="安裝程式已開啟；完成管理員批准後，啟動安裝樹內的汐流並回讀服務狀態。";return
        }
        guard signed else{return}
        let alert=NSAlert();alert.messageText="安裝汐流 TUN helper？";alert.informativeText="透過 SMAppService 註冊 "+NativeTUNPackage.service+"。系統可能要求批准背景項目；helper 只執行此 App 的固定核心。安裝後須另按套用或啟動代理，才會接管網路。";alert.addButton(withTitle:"取消");alert.addButton(withTitle:"安裝 helper")
        guard await response(alert) == .alertSecondButtonReturn else{return}
        do{try SMAppService.daemon(plistName:NativeTUNPackage.plist).register();failure=nil}catch{failure=error.localizedDescription};refresh()
    }
    func uninstall(runtime:NativeAppRuntime) async {
        guard await runtime.stop() else{failure="請先確認核心與網路已回復，再解除 helper";return}
        if localMode {await management("disable");return}
        let alert=NSAlert();alert.messageText="解除汐流 TUN helper？";alert.informativeText="透過 SMAppService 解除 "+NativeTUNPackage.service+"；保留設定、來源及接管 journal。";alert.addButton(withTitle:"取消");alert.addButton(withTitle:"解除 helper")
        guard await response(alert) == .alertSecondButtonReturn else{return}
        do{try await SMAppService.daemon(plistName:NativeTUNPackage.plist).unregister();failure=nil}catch{failure=error.localizedDescription};refresh()
    }
    func management(_ operation:String) async {
        do {
            let finishing=operation=="update",rollingBack=operation=="rollback",trust=try finishing || rollingBack ? NativeLocalInstallation.verifyInstallerPayload(contents:contents):NativeLocalInstallation.verify(contents:contents),package=try NativeLocalInstallation.managementPackage(operation,trust:trust)
            let disable=operation=="disable",alert=NSAlert()
            alert.messageText=finishing ? "續行已核對的本機更新？":rollingBack ? "回復已保留的 r1 版本？":disable ? "解除本機接管服務？" : "重新啟用同版本機服務？"
            alert.informativeText=finishing ? "僅續行固定 r1 到新版本的既有更新交易；完整 payload、服務及停止恢復結果都須符合核定身分。恢復未知會停止；舊版及資料保持。":rollingBack ? "先停止並確認目前 helper 的子程序回收及網路恢復，再切回已保留的固定 r1。保留兩版 App、最新使用資料與 journal；不把舊資料快照覆蓋回來。未知責任會拒絕回復，全機流量仍須另按套用。":disable ? "先核對停止、子程序回收與網路恢復，再由安裝程式要求管理員批准解除服務。停止或恢復未知會拒絕解除；所有 App 檔案、設定及 journal 保留。" : "由安裝程式要求管理員批准，重新啟用已安裝的同一固定版本。未知的停止或恢復責任會拒絕重啟；全機流量仍須另按套用。"
            alert.addButton(withTitle:"取消");alert.addButton(withTitle:"開啟安裝程式")
            guard await response(alert) == .alertSecondButtonReturn else{return}
            try trust.revalidate();guard NSWorkspace.shared.open(package) else{throw NativeProductFailure.message("服務管理安裝程式未能開啟")}
            status="服務管理安裝程式已開啟；完成後請回讀狀態。"
        }catch{failure=String(describing:error)}
    }
    func revealPackage(){NSWorkspace.shared.selectFile(installPackage.path,inFileViewerRootedAtPath:installPackage.deletingLastPathComponent().path)}
    nonisolated static func resolveTopmostSheet<W: AnyObject>(from root: W, attachedSheet: (W) -> W?) -> W {
        var host = root
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(root)]
        while let attached = attachedSheet(host), seen.insert(ObjectIdentifier(attached)).inserted {
            host = attached
        }
        return host
    }

    static func sheetHostWindow(for baseWindow: NSWindow) -> NSWindow {
        resolveTopmostSheet(from: baseWindow, attachedSheet: \.attachedSheet)
    }

    func cancelPendingConfirmation() {
        guard let pending = pendingSheet else { return }
        pendingSheet = nil
        pending.host.endSheet(pending.sheet, returnCode: .alertFirstButtonReturn)
    }

    func response(_ alert:NSAlert) async->NSApplication.ModalResponse {
        guard let baseWindow = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && !$0.isSheet && $0.canBecomeMain }) else { return .alertFirstButtonReturn }
        let hostWindow = Self.sheetHostWindow(for: baseWindow)
        return await withCheckedContinuation { continuation in
            let sheetWindow = alert.window
            pendingSheet = (hostWindow, sheetWindow)
            alert.beginSheetModal(for: hostWindow) { [weak self] modalResponse in
                Task { @MainActor in
                    if self?.pendingSheet?.sheet === sheetWindow {
                        self?.pendingSheet = nil
                    }
                    continuation.resume(returning: modalResponse)
                }
            }
        }
    }
}
private typealias NativeTUNControlsState=SwiftUI.State
@MainActor struct NativeTUNControls:View {
    @NativeTUNControlsState private var showDetails=false
    @ObservedObject var runtime:NativeAppRuntime
    @ObservedObject var installation:NativeTUNInstallation
    @ObservedObject var workspace:NativeAppWorkspace
    private var approvalSummary:String {
        if !installation.available{return "這個版本未附接管服務。"}
        if installation.localMode{return installation.status}
        if !installation.signed{return "此為 Apple 簽署安裝選項，目前簽署未符合該選項。可繼續設定與檢查。"}
        return installation.status.replacingOccurrences(of:"helper",with:"接管服務")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            Text("全機流量接管（TUN）").font(.headline)
            Text("讓包含遊戲的全機流量經過汐流。先在「網路入口」填寫 TUN 位址及自動路由，保存並檢查設定，再安裝本機服務與確認網路影響。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Text(approvalSummary).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:8){
                NativeAction("檢視網路影響",id:"native-tun-preview",enabled:!runtime.busy){Task{await runtime.previewTUN(workspace)}}.frame(width:132,height:28)
                NativeAction(installation.localMode ? "查看安裝狀態":"查看批准狀態",id:"native-tun-install-status"){installation.refresh()}.frame(width:132,height:28)
                if installation.localMode {
                    NativeAction(installation.isInitialLocalCandidate ? "安裝本機服務" : "更新本機服務",id:"native-tun-install",enabled:installation.installReady && !runtime.busy){Task{await installation.install()}}.frame(width:132,height:28)
                }else{NativeAction("開啟系統批准",id:"native-tun-settings"){SMAppService.openSystemSettingsLoginItems()}.frame(width:132,height:28)}
            }
            if let preview=runtime.tunPreview{Text(preview).font(.caption).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
            Text("批准與檢查完成後，使用上方「套用」啟動。使用「停止」或退出汐流時會核對網路恢復結果；尚未觀察的接管狀態保持未知。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            NativeAction(showDetails ? "收起服務安裝與恢復詳情":"服務安裝與恢復詳情",id:"native-tun-details"){showDetails.toggle()}.frame(width:240,height:28)
            if showDetails {
                VStack(alignment:.leading,spacing:8){
                    Text(installation.status).font(.caption).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    HStack(spacing:8){
                        NativeAction("檢查接管服務",id:"native-tun-connect",enabled:!runtime.busy){Task{await runtime.helperStatus()}}.frame(width:132,height:28)
                        if !installation.localMode{NativeAction("安裝接管服務",id:"native-tun-install",enabled:installation.installReady && !runtime.busy){Task{await installation.install()}}.frame(width:132,height:28)}
                        NativeAction("解除接管服務",id:"native-tun-uninstall",enabled:installation.managementReady && !runtime.busy){Task{await installation.uninstall(runtime:runtime)}}.frame(width:132,height:28)
                    }
                    if installation.localMode {
                        HStack(spacing:8){
                            NativeAction("重新啟用同版服務",id:"native-tun-enable",enabled:installation.managementReady && !runtime.busy){Task{await installation.management("enable")}}.frame(width:146,height:28)
                            NativeAction("停止並恢復網路",id:"native-tun-recover",enabled:!runtime.busy){Task{_ = await runtime.stop()}}.frame(width:146,height:28)
                            NativeAction("顯示本機安裝包",id:"native-tun-package"){installation.revealPackage()}.frame(width:146,height:28)
                        }
                        if installation.finishReady{NativeAction("驗證或續行本機更新",id:"native-tun-finish",enabled:!runtime.busy){Task{await installation.management("update")}}.frame(width:168,height:28)}
                        NativeAction("回復已保留的 r1",id:"native-tun-rollback",enabled:(installation.localInstalled || installation.finishReady) && !runtime.busy){Task{await installation.management("rollback")}}.frame(width:168,height:28)
                    }
                    if let failure=installation.failure{Text(failure).font(.caption).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
                }.padding(.top,8)
            }
        }.padding(12).background(Color.blue.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius:8)).onAppear{installation.refresh()}
    }
}
