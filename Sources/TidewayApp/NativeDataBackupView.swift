import SwiftUI
import TidewayNativeUI

@MainActor struct NativeDataBackupView:View {
    @ObservedObject var workspace:NativeAppWorkspace
    @ObservedObject var data:TidewayDataBackup
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            Text("原生設定與歷史加密備份").font(.headline)
            NativeTextInput(text:$data.backupPath,id:"native-data-backup-path",placeholder:"新的備份檔，或要還原的加密備份").frame(height:28).disabled(workspace.busy)
            HStack{
                NativeAction("另存位置…",id:"native-data-backup-choose",enabled:!workspace.busy){workspace.perform{await data.chooseBackupPath(workspace,restoring:false)}}.frame(width:115,height:28)
                NativeAction("選擇備份…",id:"native-data-backup-open",enabled:!workspace.busy){workspace.perform{await data.chooseBackupPath(workspace,restoring:true)}}.frame(width:115,height:28)
            }
            NativeTextInput(text:$data.backupPassword,id:"native-data-backup-password",placeholder:"至少 12 個字元的新備份密碼",secure:true).frame(height:28).disabled(workspace.busy)
            NativeAction("建立新加密備份",id:"native-data-backup-create",enabled:!workspace.busy && !workspace.hasUnsavedState){workspace.perform{try await data.createBackup(workspace)}}.frame(width:160,height:28)
            NativeTextInput(text:$data.restoreDestination,id:"native-data-restore-destination",placeholder:"新還原副本位置").frame(height:28).disabled(workspace.busy)
            HStack{
                NativeAction("準備新副本位置",id:"native-data-restore-new",enabled:!workspace.busy){data.newRestoreDestination(workspace)}.frame(width:160,height:28)
                NativeAction("驗證並還原新副本",id:"native-data-backup-restore",enabled:!workspace.busy && !workspace.hasUnsavedState){workspace.perform{try await data.restoreBackup(workspace)}}.frame(width:180,height:28)
            }
            Text(data.backupStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text("密碼只用於本次 AES-GCM 認證加密，操作完成即清除輸入。備份保留可能含 credential 的原生來源；不讀取私鑰引用、Keychain 金鑰或核心快取。此格式不包含 App、helper、core binary 與版本能力目錄。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
