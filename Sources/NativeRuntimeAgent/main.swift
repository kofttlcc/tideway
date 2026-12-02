import Foundation
import TidewayNativeTransport
import Darwin

@main enum NativeRuntimeMain {
    static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        let service = Bundle.main.bundleURL
        guard service.pathExtension == "xpc", let executable = Bundle.main.executableURL else { throw NativeRuntimeFailure("identityMismatch", "原生 runtime 必須由私有 XPC bundle 啟動") }
        let appContents = service.deletingLastPathComponent().deletingLastPathComponent()
        guard geteuid() != 0 else { throw NativeRuntimeFailure("identityMismatch", "不以 root 執行 user-agent") }
        let manifest = try NativeRuntimeManifest.load(contents: appContents)
        var limits = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limits) == 0, manifest.fileDescriptorBudget >= 256,
              manifest.fileDescriptorBudget <= limits.rlim_max else { throw NativeRuntimeFailure("resourceUnavailable", "native runtime 檔案描述元預算不可用") }
        limits.rlim_cur = manifest.fileDescriptorBudget
        guard setrlimit(RLIMIT_NOFILE, &limits) == 0 else { throw NativeRuntimeFailure("resourceUnavailable", "無法設定此自建 runtime 程序的檔案描述元預算") }
        let listener = try NativeRuntimeListener(appContents: appContents, serviceBinary: executable)
        signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        termination.setEventHandler { Task { if await listener.owner.terminate(){exit(0)} } }; termination.resume()
        let maintenance = Task {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); await listener.owner.expireIdleTransfers(); await listener.owner.maintainNativeTUN(); await listener.owner.scriptCoreMaintenance() }
        }
        withExtendedLifetime((termination, maintenance)) { listener.resume() }
    }
}
