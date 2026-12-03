import Foundation
import MachO
import Darwin
import TidewayTUNCore

do {
    signal(SIGPIPE, SIG_IGN)
    _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0)
    var buffer=[CChar](repeating:0,count:4096),length=UInt32(4096)
    guard _NSGetExecutablePath(&buffer,&length)==0 else{throw NativeRuntimeFailure("helperLayout","缺少 helper executable")}
    let binary=URL(fileURLWithPath:String(decoding:buffer.prefix(while:{$0 != 0}).map{UInt8(bitPattern:$0)},as:UTF8.self)).standardizedFileURL
    let contents=binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard contents.lastPathComponent=="Contents",binary.lastPathComponent=="NativeTUNHelper",binary.deletingLastPathComponent().lastPathComponent=="LaunchServices" else{throw NativeRuntimeFailure("helperLayout","必須使用正式 App 內的 helper")}
    if CommandLine.arguments.count==2,CommandLine.arguments[1].hasPrefix("--local-service-") {
        let operation=String(CommandLine.arguments[1].dropFirst("--local-service-".count))
        try NativeLocalServiceAdmin.run(operation,contents:contents,executable:binary)
    }else{
        guard CommandLine.arguments.count==1 else{throw NativeRuntimeFailure("helperArguments","helper 不接受 caller 路徑、程式或 shell 參數")}
        let service=try NativeTUNServiceListener(contents:contents,executable:binary)
        service.onAgentLoss = { receipt in
            FileHandle.standardError.write(Data(("NativeTUNHelper: agent-loss recovered: pid=\(receipt.agentPID) session=\(receipt.sessionID)\n").utf8))
        }
        service.resume()
    }
}catch{
    let message = "NativeTUNHelper refused: " + String(describing: error)
    FileHandle.standardError.write(Data((message + "\n").utf8))
    if geteuid() == 0 {
        var st = stat()
        let statePath = NativeLocalInstallation.state.path
        if lstat(statePath, &st) == 0,
           (st.st_mode & S_IFMT) == S_IFDIR,
           st.st_uid == 0,
           (st.st_mode & 0o077) == 0 {
            let log = NativeTUNBoundedDiagnosticLog(url: NativeLocalInstallation.state.appendingPathComponent("tun-helper-diagnostics.log"))
            log.record(event: "startup", outcome: "refused", code: "helperStartupRefused", message: message)
        }
    }
    exit(1)
}
