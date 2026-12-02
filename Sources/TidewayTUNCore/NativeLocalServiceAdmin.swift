import Foundation
import Darwin
import TidewayDaemonCore

// Only the administrator-approved Installer invokes these fixed operations.
// The ordinary GUI opens a reviewed pkg; it never runs sudo or a root shell.
package enum NativeLocalServiceAdmin {
    package static func run(_ operation: String, contents: URL, executable: URL) throws {
        guard geteuid() == 0, ["finalize", "disable", "enable", "update", "rollback"].contains(operation),
              contents.path == NativeLocalInstallation.contents.path else { throw NativeRuntimeFailure("localAdminDenied", "本機管理只允許 Installer 的固定已安裝 helper") }
        if operation == "update" || operation == "rollback" {
            try versionTransition(operation, contents: contents, executable: executable)
            return
        }
        let trust = try operation == "finalize" ? NativeLocalInstallation.verifyInstallerPayload(contents: contents) : NativeLocalInstallation.verify(contents: contents), info = try NativeTUNPackage.load(contents)
        let observation = try ProcessExecutionObservation.observe(pid: getpid(), expectedUID: 0, expectedExecutable: executable,
            expectedSHA256: info.helperSHA256, expectedCDHash: info.helperCDHash, expectedRequirement: trust.requirement("helper"))
        try observation.revalidate()
        if operation == "finalize" {
            guard try !serviceState().registered else { throw NativeRuntimeFailure("localServiceConflict", "同名系統服務已存在；拒絕初次安裝覆蓋") }
            for path in [NativeLocalInstallation.state.path,NativeLocalInstallation.daemon.path,"/Library/Application Support/Tideway/NativeTUN"] {
                var value=stat();guard lstat(path,&value) != 0,errno==ENOENT else{throw NativeRuntimeFailure("localInitialConflict","新或舊的狀態／服務已存在或未知；拒絕初次安裝，不讀取或覆寫")}
            }
            try createDaemon(trust: trust)
            guard mkdir(NativeLocalInstallation.state.path, 0o700) == 0 else { throw NativeRuntimeFailure("localStateConflict", "初次安裝狀態目錄已存在；拒絕覆寫，保留資料") }
            try writeState(enabled: true, initial: true)
            _ = try NativeLocalInstallation.verify(contents: contents)
            try launchctl(["bootstrap", "system", NativeLocalInstallation.daemon.path])
            return
        }
        let verifiedState = try stateDirectory(); close(verifiedState)
        if operation == "disable" {
            // This inhibits new admissions before waiting for the existing owner
            // to cancel/join/restore. Failed restoration never bootouts the service.
            try writeState(enabled: false, initial: false)
            if let pid = try servicePID() {
                let running = try ProcessExecutionObservation.observe(pid: pid, expectedUID: 0, expectedExecutable: executable,
                    expectedSHA256: info.helperSHA256, expectedCDHash: info.helperCDHash, expectedRequirement: trust.requirement("helper"))
                try running.revalidate()
                try launchctl(["kill", "SIGTERM", "system/" + NativeTUNPackage.service])
                let deadline = Date().addingTimeInterval(30)
                while Date() < deadline {
                    if kill(pid, 0) != 0, errno == ESRCH { break }
                    usleep(50_000)
                }
                guard kill(pid, 0) != 0, errno == ESRCH else { throw NativeRuntimeFailure("localStopUnknown", "服務停止或網路恢復尚未確認；保留服務及 journal，不解除") }
            }
            try requireRestoredJournal()
            try trust.revalidate()
            try launchctl(["disable", "system/" + NativeTUNPackage.service])
            let result = try execute(["bootout", "system/" + NativeTUNPackage.service])
            if result.0 != 0 {
                guard result.0 == 113 else { throw NativeRuntimeFailure("localServiceRemovalUnknown", "解除服務尚未確認；安裝檔與 journal 保留") }
                guard try servicePID() == nil else { throw NativeRuntimeFailure("localServiceRemovalUnknown", "服務仍存在；安裝檔與 journal 保留") }
            }
            return
        }
        try requireRestoredJournal()
        let existing=try serviceState()
        guard existing.pid == nil else { throw NativeRuntimeFailure("localServiceConflict", "同版服務仍在執行；請先在 GUI 停止與恢復，不重複啟動") }
        try writeState(enabled: true, initial: false)
        try launchctl(["enable", "system/" + NativeTUNPackage.service])
        let result = try execute(existing.registered ? ["kickstart","system/" + NativeTUNPackage.service] : ["bootstrap", "system", NativeLocalInstallation.daemon.path])
        guard result.0 == 0 else { throw NativeRuntimeFailure("localServiceEnableUnknown", "同版服務啟用未確認；保留檔案與 journal，請回讀服務狀態") }
    }
    // Deliberately one transition, not an updater accepting arbitrary versions.
    // Both immutable payloads are preserved. The old helper performs its own
    // exact stop/join/restore before the daemon can be exchanged.
    private static func versionTransition(_ operation: String, contents: URL, executable: URL) throws {
        let current = try NativeLocalInstallation.verifyInstallerPayload(contents: contents)
        let previous = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: false)
        let helper = current.definition.components["helper"]!
        let expectedExecutable = NativeLocalInstallation.version.appendingPathComponent(helper.path)
        guard executable.path == expectedExecutable.path else { throw NativeRuntimeFailure("localAdminDenied", "更新只允許固定新 helper executable") }
        let selfObservation = try ProcessExecutionObservation.observe(pid: getpid(), expectedUID: 0, expectedExecutable: expectedExecutable,
            expectedSHA256: helper.sha256, expectedCDHash: helper.cdhash, expectedRequirement: current.requirement("helper"))
        try selfObservation.revalidate()
        let stateFD = try stateDirectory(); defer { close(stateFD) }
        let stateIdentity = try NativeLocalInstallation.Identity(stateFD, directory: true)
        let lockFD = try updateLock(); defer { flock(lockFD, LOCK_UN); close(lockFD) }
        var record: NativeLocalInstallation.UpdateRecord
        let recordURL = NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.transactionName)
        var recordStat = stat()
        if lstat(recordURL.path, &recordStat) == 0 {
            record = try JSONDecoder().decode(NativeLocalInstallation.UpdateRecord.self,
                from: NativeLocalInstallation.protectedBytes(recordURL, limit: 16 * 1024))
            try NativeLocalInstallation.validateUpdateRecord(record, current: current, previous: previous)
        } else {
            guard errno == ENOENT, operation == "update", try daemonDigest() == previous.definition.daemonSHA256 else {
                throw NativeRuntimeFailure("localUpdateOriginUnknown", "更新缺少既有核定 daemon／交易；不覆蓋既有服務")
            }
            let daemonFD = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.daemon, directory: false); defer { close(daemonFD) }
            let daemonIdentity = try NativeLocalInstallation.Identity(daemonFD, directory: false)
            record = .init(format: 1, from: NativeLocalInstallation.previousRelease, to: NativeLocalInstallation.release,
                previousManifest: previous.manifestDigest, currentManifest: current.manifestDigest,
                previousDaemon: previous.definition.daemonSHA256, currentDaemon: current.definition.daemonSHA256,
                previousDaemonDevice: daemonIdentity.device, previousDaemonInode: daemonIdentity.inode,
                stateDevice: stateIdentity.device, stateInode: stateIdentity.inode, stateOwner: stateIdentity.owner, stateGroup: stateIdentity.group, stateMode: stateIdentity.mode,
                previousEnabled: try NativeLocalInstallation.serviceEnabled(), exchangeName: ".tideway-daemon-exchange-" + UUID().uuidString,
                currentDaemonDevice: nil, currentDaemonInode: nil,
                phase: "prepared", rollbackEnabled: nil)
            try saveUpdate(record, current: current, previous: previous, initial: true)
        }
        try NativeLocalInstallation.validateUpdateState(record)
        try current.revalidate(); try previous.revalidate()
        if operation == "update" {
            try updateVersion(&record, current: current, previous: previous)
        } else {
            try rollbackVersion(&record, current: current, previous: previous)
        }
        let checkState = try stateDirectory(); defer { close(checkState) }
        let after = try NativeLocalInstallation.Identity(checkState, directory: true)
        guard after.device == stateIdentity.device, after.inode == stateIdentity.inode,
              after.owner == stateIdentity.owner, after.group == stateIdentity.group, after.mode == stateIdentity.mode else {
            throw NativeRuntimeFailure("localStateIdentityChanged", "State 目錄身分已變；保留交易及全部回復責任")
        }
    }
    private static func updateVersion(_ record: inout NativeLocalInstallation.UpdateRecord, current: NativeLocalInstallation.Trust, previous: NativeLocalInstallation.Trust) throws {
        try NativeLocalUpdateTransitionPolicy.admit(operation: "update", phase: record.phase)
        if record.phase == "committed" {
            _ = try NativeLocalInstallation.verify(contents: NativeLocalInstallation.contents)
            try verifyRunningHelper(current, version: NativeLocalInstallation.version)
            return // Do not re-enable a service the user subsequently disabled.
        }
        if record.phase == "prepared" {
            guard try daemonDigest() == record.previousDaemon else { throw NativeRuntimeFailure("localDaemonChanged", "停止前 daemon 已不是原核定版本") }
            let installed = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: true)
            try invokeHelper("disable", trust: installed, version: NativeLocalInstallation.previousVersion)
            try requireStoppedVersion()
            try installed.revalidate()
            record.phase = "previousStopped"; try saveUpdate(record, current: current, previous: previous)
        }
        if record.phase == "previousStopped" {
            try requireStoppedVersion()
            try prepareExchange(&record, current: current)
            try saveUpdate(record, current: current, previous: previous)
            try exchangeDaemon(record, forward: true)
            _ = try NativeLocalInstallation.verify(contents: NativeLocalInstallation.contents)
            try requireStoppedVersion()
            record.phase = "published"; try saveUpdate(record, current: current, previous: previous)
        }
        guard try daemonDigest() == record.currentDaemon else { throw NativeRuntimeFailure("localDaemonChanged", "新 daemon 未保持此交易的精確內容") }
        let installed = try NativeLocalInstallation.verify(contents: NativeLocalInstallation.contents)
        try requireRestoredJournal()
        if !record.previousEnabled {
            try requireStoppedVersion()
            record.phase = "committed"; try saveUpdate(record, current: current, previous: previous)
            return
        }
        record.phase = "activating"; try saveUpdate(record, current: current, previous: previous)
        do {
            if try servicePID() == nil { try invokeHelper("enable", trust: installed, version: NativeLocalInstallation.version) }
            try awaitHelper(installed, version: NativeLocalInstallation.version)
            try requireRestoredJournal()
            guard try NativeLocalInstallation.serviceEnabled() else { throw NativeRuntimeFailure("localServiceEnableUnknown", "新服務的啟用狀態未確認") }
            record.phase = "committed"; try saveUpdate(record, current: current, previous: previous)
        } catch {
            record.phase = "activationUnknown"; try? saveUpdate(record, current: current, previous: previous)
            throw error // No blind bootstrap retry, rollback, or TUN start.
        }
    }
    private static func rollbackVersion(_ record: inout NativeLocalInstallation.UpdateRecord, current: NativeLocalInstallation.Trust, previous: NativeLocalInstallation.Trust) throws {
        try NativeLocalUpdateTransitionPolicy.admit(operation: "rollback", phase: record.phase)
        if record.phase == "rolledBack" {
            _ = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: true)
            try verifyRunningHelper(previous, version: NativeLocalInstallation.previousVersion)
            return
        }
        let rollingBack = ["rollbackPrepared", "currentStopped", "rollbackPublished", "rollbackActivating", "rollbackUnknown"].contains(record.phase)
        if !rollingBack {
            // A later manual rollback preserves CURRENT enable/disable semantics.
            // An uncommitted update restores its recorded pre-update semantics.
            record.rollbackEnabled = record.phase == "committed" ? try NativeLocalInstallation.serviceEnabled() : record.previousEnabled
            record.phase = "rollbackPrepared"; try saveUpdate(record, current: current, previous: previous)
        }
        if record.phase == "rollbackPrepared" {
            let active = try daemonDigest()
            if active == record.currentDaemon {
                let installed = try NativeLocalInstallation.verify(contents: NativeLocalInstallation.contents)
                try invokeHelper("disable", trust: installed, version: NativeLocalInstallation.version)
            } else if active == record.previousDaemon {
                let installed = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: true)
                try invokeHelper("disable", trust: installed, version: NativeLocalInstallation.previousVersion)
            } else { throw NativeRuntimeFailure("localDaemonChanged", "回復前 daemon 身分未知；不停止未知 helper 或交換") }
            try requireStoppedVersion()
            record.phase = "currentStopped"; try saveUpdate(record, current: current, previous: previous)
        }
        if record.phase == "currentStopped" {
            try requireStoppedVersion()
            try exchangeDaemon(record, forward: false)
            _ = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: true)
            try requireStoppedVersion()
            record.phase = "rollbackPublished"; try saveUpdate(record, current: current, previous: previous)
        }
        guard try daemonDigest() == record.previousDaemon, let enabled = record.rollbackEnabled else {
            throw NativeRuntimeFailure("localRollbackUnknown", "回復 daemon 或啟用語義未知；保留兩版及 State")
        }
        let installed = try NativeLocalInstallation.verifyPreviousPayload(installedDaemon: true)
        try requireRestoredJournal()
        if !enabled {
            try requireStoppedVersion()
            record.phase = "rolledBack"; try saveUpdate(record, current: current, previous: previous)
            return
        }
        record.phase = "rollbackActivating"; try saveUpdate(record, current: current, previous: previous)
        do {
            if try servicePID() == nil { try invokeHelper("enable", trust: installed, version: NativeLocalInstallation.previousVersion) }
            try awaitHelper(installed, version: NativeLocalInstallation.previousVersion)
            guard try NativeLocalInstallation.serviceEnabled() else { throw NativeRuntimeFailure("localRollbackUnknown", "舊版服務的啟用狀態未確認") }
            record.phase = "rolledBack"; try saveUpdate(record, current: current, previous: previous)
        } catch {
            record.phase = "rollbackUnknown"; try? saveUpdate(record, current: current, previous: previous)
            throw error
        }
    }
    private static func updateLock() throws -> Int32 {
        let root = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.root, directory: true); defer { close(root) }
        if mkdirat(root, "Updates", 0o700) != 0 { guard errno == EEXIST else { throw NativeRuntimeFailure("localUpdateLock", "更新目錄無法建立") } }
        guard fsync(root) == 0 else { throw NativeRuntimeFailure("localUpdateLock", "更新目錄未確認保存") }
        let directory = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.updates, directory: true); defer { close(directory) }
        var value = stat(); guard fstat(directory, &value) == 0, value.st_mode & 0o777 == 0o700 else { throw NativeRuntimeFailure("localUpdateLock", "更新目錄須為 root-only 0700") }
        let fd = openat(directory, "transaction.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NativeRuntimeFailure("localUpdateLock", "更新鎖无法開啟") }
        do {
            guard fstat(fd, &value) == 0, value.st_uid == 0, value.st_nlink == 1, value.st_mode & S_IFMT == S_IFREG, value.st_mode & 0o777 == 0o600 else { throw NativeRuntimeFailure("localUpdateLock", "更新鎖檔身分不安全") }
            try NativeLocalInstallation.validateACL(fd, info: value)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0, fsync(fd) == 0, fsync(directory) == 0 else { throw NativeRuntimeFailure("localUpdateBusy", "另一更新正在執行或鎖未保存；不變更服務") }
            return fd
        } catch { close(fd); throw error }
    }
    private static func saveUpdate(_ record: NativeLocalInstallation.UpdateRecord, current: NativeLocalInstallation.Trust, previous: NativeLocalInstallation.Trust, initial: Bool = false) throws {
        try NativeLocalInstallation.validateUpdateRecord(record, current: current, previous: previous)
        try NativeLocalInstallation.validateUpdateState(record)
        let directory = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.updates, directory: true); defer { close(directory) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let url = NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.transactionName)
        if initial {
            try NativeLocalInstallation.createUpdateMetadata(NativeLocalInstallation.transactionName, bytes: encoder.encode(record))
        } else {
            let before = try JSONDecoder().decode(NativeLocalInstallation.UpdateRecord.self, from: NativeLocalInstallation.protectedBytes(url, limit: 16 * 1024))
            try NativeLocalInstallation.validateUpdateRecord(before, current: current, previous: previous)
            guard before.previousManifest == record.previousManifest, before.currentManifest == record.currentManifest,
                  before.previousDaemonDevice == record.previousDaemonDevice, before.previousDaemonInode == record.previousDaemonInode,
                  before.stateDevice == record.stateDevice, before.stateInode == record.stateInode,
                  before.previousEnabled == record.previousEnabled, before.exchangeName == record.exchangeName,
                  before.currentDaemonInode == nil || (before.currentDaemonDevice == record.currentDaemonDevice && before.currentDaemonInode == record.currentDaemonInode) else {
                throw NativeRuntimeFailure("localUpdateRecordChanged", "更新交易的固定身分已變；保留原件及服務")
            }
            try DurableFile.write(encoder.encode(record), to: url)
        }
        let readback = try NativeLocalInstallation.protectedBytes(NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.transactionName), limit: 16 * 1024)
        guard readback == (try encoder.encode(record)), fsync(directory) == 0 else { throw NativeRuntimeFailure("localUpdateWrite", "更新交易未確認保存") }
    }
    private static func requireStoppedVersion() throws {
        try requireRestoredJournal()
        guard try !NativeLocalInstallation.serviceEnabled(), try !serviceState().registered else {
            throw NativeRuntimeFailure("localStopUnknown", "服務／worker 停止及恢復未完整確認；禁止交換 daemon")
        }
    }
    private static func invokeHelper(_ operation: String, trust: NativeLocalInstallation.Trust, version: URL) throws {
        guard ["disable", "enable"].contains(operation), [NativeLocalInstallation.version.path, NativeLocalInstallation.previousVersion.path].contains(version.path),
              let helper = trust.definition.components["helper"] else { throw NativeRuntimeFailure("localAdminDenied", "更新 helper 呼叫不符固定操作／版本") }
        try trust.revalidate()
        let binary = version.appendingPathComponent(helper.path)
        _ = try NativeLocalInstallation.inspectComponent(binary, identifier: helper.identifier, sha256: helper.sha256, cdhash: helper.cdhash)
        let process = Process(), output = Pipe()
        process.executableURL = binary; process.arguments = ["--local-service-" + operation]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"]
        process.standardOutput = output; process.standardError = output
        try process.run(); let bytes = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard bytes.count < 1024 * 1024, process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw NativeRuntimeFailure("localTransitionStopUnknown", "同版 helper 管理未確認；保留服務、journal 及交易，不輸出私人狀態")
        }
    }
    private static func verifyRunningHelper(_ trust: NativeLocalInstallation.Trust, version: URL) throws {
        guard let pid = try servicePID() else { return }
        let helper = trust.definition.components["helper"]!
        let execution = try ProcessExecutionObservation.observe(pid: pid, expectedUID: 0, expectedExecutable: version.appendingPathComponent(helper.path),
            expectedSHA256: helper.sha256, expectedCDHash: helper.cdhash, expectedRequirement: trust.requirement("helper"))
        try execution.revalidate()
    }
    private static func awaitHelper(_ trust: NativeLocalInstallation.Trust, version: URL) throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let pid = try servicePID() {
                try verifyRunningHelper(trust, version: version)
                if version.path == NativeLocalInstallation.previousVersion.path { return }
                let helper = trust.definition.components["helper"]!
                let execution = try ProcessExecutionObservation.observe(pid: pid, expectedUID: 0, expectedExecutable: version.appendingPathComponent(helper.path),
                    expectedSHA256: helper.sha256, expectedCDHash: helper.cdhash, expectedRequirement: trust.requirement("helper"))
                let readyURL = NativeLocalInstallation.updates.appendingPathComponent(NativeLocalInstallation.helperReadyName)
                if let bytes = try? NativeLocalInstallation.protectedBytes(readyURL, limit: 16 * 1024),
                   let ready = try? JSONDecoder().decode(NativeLocalInstallation.HelperReady.self, from: bytes),
                   ready.format == 1, ready.manifestDigest == trust.manifestDigest, ready.daemonDigest == trust.definition.daemonSHA256,
                   ready.execution == execution.identity {
                    try execution.revalidate(); return
                }
            }
            usleep(50_000)
        }
        throw NativeRuntimeFailure("localTransitionAckUnknown", "固定 helper 執行身分未確認；禁止自動回復或 TUN 接管")
    }
    private static func daemonDigest() throws -> String { try NativeWire.digest(NativeLocalInstallation.protectedBytes(NativeLocalInstallation.daemon)) }
    private static func prepareExchange(_ record: inout NativeLocalInstallation.UpdateRecord, current: NativeLocalInstallation.Trust) throws {
        let directory = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.daemon.deletingLastPathComponent(), directory: true); defer { close(directory) }
        var value = stat()
        if fstatat(directory, record.exchangeName, &value, AT_SYMLINK_NOFOLLOW) == 0 {
            let url = NativeLocalInstallation.daemon.deletingLastPathComponent().appendingPathComponent(record.exchangeName)
            let digest = try NativeWire.digest(NativeLocalInstallation.protectedBytes(url))
            if digest == record.currentDaemon {
                let fd = try NativeLocalInstallation.protectedFD(url, directory: false); defer { close(fd) }
                let identity = try NativeLocalInstallation.Identity(fd, directory: false)
                if let device = record.currentDaemonDevice, let inode = record.currentDaemonInode {
                    guard identity.device == device, identity.inode == inode else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交換 inode 已變；不覆寫") }
                } else { record.currentDaemonDevice = identity.device; record.currentDaemonInode = identity.inode }
            } else {
                guard digest == record.previousDaemon, record.currentDaemonDevice != nil, record.currentDaemonInode != nil else {
                    throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交換檔不是核定版本；保留材料")
                }
            }
            return
        }
        guard errno == ENOENT else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "服務交換檔身分未知") }
        let bytes = try NativeLocalInstallation.protectedBytes(NativeLocalInstallation.version.appendingPathComponent("Service/" + NativeTUNPackage.plist))
        guard NativeWire.digest(bytes) == current.definition.daemonSHA256,
              let definition = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              definition["Label"] as? String == NativeTUNPackage.service,
              definition["ProgramArguments"] as? [String] == [NativeLocalInstallation.contents.appendingPathComponent("Library/LaunchServices/NativeTUNHelper").path],
              definition["UserName"] as? String == "root", definition["MachServices"] as? [String: Bool] == [NativeTUNPackage.service: true], definition["BundleProgram"] == nil else {
            throw NativeRuntimeFailure("localDaemonPolicy", "新 daemon 模板不是固定 immutable helper")
        }
        let fd = openat(directory, record.exchangeName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交換檔衝突；不覆寫") }; defer { close(fd) }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交換檔寫入失敗；保留材料") }; offset += count
            }
        }
        guard fsync(fd) == 0, fsync(directory) == 0 else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交換檔未確認保存") }
        let identity = try NativeLocalInstallation.Identity(fd, directory: false)
        record.currentDaemonDevice = identity.device; record.currentDaemonInode = identity.inode
    }
    private static func exchangeDaemon(_ record: NativeLocalInstallation.UpdateRecord, forward: Bool) throws {
        let activeURL = NativeLocalInstallation.daemon, exchangeURL = activeURL.deletingLastPathComponent().appendingPathComponent(record.exchangeName)
        let directory = try NativeLocalInstallation.protectedFD(activeURL.deletingLastPathComponent(), directory: true); defer { close(directory) }
        let before = forward ? record.previousDaemon : record.currentDaemon, after = forward ? record.currentDaemon : record.previousDaemon
        let activeDigest = try daemonDigest()
        let activeFD = try NativeLocalInstallation.protectedFD(activeURL, directory: false); defer { close(activeFD) }
        let activeIdentity = try NativeLocalInstallation.Identity(activeFD, directory: false)
        let previousAnchor = NativeLocalDaemonExchange.Anchor(device: record.previousDaemonDevice, inode: record.previousDaemonInode, owner: 0, mode: 0o644, sha256: record.previousDaemon)
        let currentAnchor: NativeLocalDaemonExchange.Anchor?
        if let device = record.currentDaemonDevice, let inode = record.currentDaemonInode {
            currentAnchor = .init(device: device, inode: inode, owner: 0, mode: 0o644, sha256: record.currentDaemon)
        } else { currentAnchor = nil }
        let observedActive = try NativeLocalDaemonExchange.anchor(activeFD)
        guard observedActive.sha256 == activeDigest else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "daemon 在讀回間改變") }
        var exchangeStat = stat()
        if lstat(exchangeURL.path, &exchangeStat) != 0 {
            guard errno == ENOENT, try NativeLocalDaemonExchange.action(active: observedActive, retained: nil, previous: previousAnchor, current: currentAnchor, forward: forward) == .cancelledBeforePublication else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "服務交換材料缺失；拒絕猜測回復") }
            return // Cancelled before publication; old daemon was never exchanged.
        }
        let exchangeDigest = try NativeWire.digest(NativeLocalInstallation.protectedBytes(exchangeURL))
        let exchangeFD = try NativeLocalInstallation.protectedFD(exchangeURL, directory: false); defer { close(exchangeFD) }
        let exchangeIdentity = try NativeLocalInstallation.Identity(exchangeFD, directory: false)
        let observedRetained = try NativeLocalDaemonExchange.anchor(exchangeFD)
        guard observedRetained.sha256 == exchangeDigest else { throw NativeRuntimeFailure("localDaemonExchangeUnknown", "保留 daemon 在讀回間改變") }
        let action = try NativeLocalDaemonExchange.action(active: observedActive, retained: observedRetained, previous: previousAnchor, current: currentAnchor, forward: forward)
        if action != .exchange { return } // Validated exact roles after an interrupted phase write.
        try requireStoppedVersion()
        try NativeLocalDaemonExchange.exchange(directory: directory, stagedName: record.exchangeName, stagedFD: exchangeFD,
            activeName: NativeTUNPackage.plist, activeFD: activeFD, expectedStaged: observedRetained, expectedActive: observedActive)
        let captured = try NativeLocalInstallation.protectedFD(exchangeURL, directory: false), published = try NativeLocalInstallation.protectedFD(activeURL, directory: false)
        defer { close(captured); close(published) }
        let capturedIdentity = try NativeLocalInstallation.Identity(captured, directory: false), publishedIdentity = try NativeLocalInstallation.Identity(published, directory: false)
        guard capturedIdentity.device == activeIdentity.device, capturedIdentity.inode == activeIdentity.inode,
              publishedIdentity.device == exchangeIdentity.device, publishedIdentity.inode == exchangeIdentity.inode,
              try NativeWire.digest(NativeLocalInstallation.protectedBytes(exchangeURL)) == before,
              try daemonDigest() == after else {
            throw NativeRuntimeFailure("localDaemonExchangeUnknown", "交换取得的 inode／bytes 不符；不啟用，保留外部材料及全部責任")
        }
    }
    private static func createDaemon(trust: NativeLocalInstallation.Trust) throws {
        let bytes = try NativeLocalInstallation.protectedBytes(NativeLocalInstallation.version.appendingPathComponent("Service/" + NativeTUNPackage.plist))
        guard NativeWire.digest(bytes) == trust.definition.daemonSHA256,
              let dictionary = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              dictionary["Label"] as? String == NativeTUNPackage.service,
              dictionary["ProgramArguments"] as? [String] == [NativeLocalInstallation.contents.appendingPathComponent("Library/LaunchServices/NativeTUNHelper").path],
              dictionary["MachServices"] as? [String: Bool] == [NativeTUNPackage.service: true],
              dictionary["UserName"] as? String == "root", dictionary["BundleProgram"] == nil else { throw NativeRuntimeFailure("localDaemonPolicy", "服務模板不是固定 system helper") }
        let directory = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.daemon.deletingLastPathComponent(), directory: true); defer { close(directory) }
        let fd = openat(directory, NativeTUNPackage.plist, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw NativeRuntimeFailure("localDaemonConflict", "同名 plist 已存在；不覆寫或刪除") }; defer { close(fd) }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count { let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset); if count < 0 && errno == EINTR { continue }; guard count > 0 else { throw NativeRuntimeFailure("localDaemonWrite", "服務 plist 寫入失敗；保留檔案") }; offset += count }
        }
        guard fsync(fd) == 0, fsync(directory) == 0 else { throw NativeRuntimeFailure("localDaemonWrite", "服務 plist 未確認保存") }
    }
    private static func stateDirectory() throws -> Int32 {
        let fd = try NativeLocalInstallation.protectedFD(NativeLocalInstallation.state, directory: true)
        var value = stat(); guard fstat(fd, &value) == 0, value.st_mode & 0o777 == 0o700 else { close(fd); throw NativeRuntimeFailure("localStateUnsafe", "本機狀態葉須為 root-only 0700") }
        return fd
    }
    private static func writeState(enabled: Bool, initial: Bool) throws {
        let directory = try stateDirectory(); defer { close(directory) }
        if !initial { _ = try NativeLocalInstallation.serviceEnabled() }
        let fd = openat(directory, "service-state", O_WRONLY | O_NOFOLLOW | O_CLOEXEC | (initial ? O_CREAT | O_EXCL : 0), 0o600)
        guard fd >= 0 else { throw NativeRuntimeFailure("localStateConflict", "本機服務狀態存在衝突；不覆寫未知項目") }; defer { close(fd) }
        var value = stat(); guard fstat(fd, &value) == 0, value.st_uid == 0, value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1, value.st_mode & 0o777 == 0o600 else { throw NativeRuntimeFailure("localStateUnsafe", "本機服務狀態檔不安全") }
        let bytes = Data((enabled ? "enabled\n" : "disabled\n").utf8)
        guard ftruncate(fd, 0) == 0 else { throw NativeRuntimeFailure("localStateWrite", "本機服務狀態寫入失敗") }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let size = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if size < 0 && errno == EINTR { continue }
                guard size > 0 else { throw NativeRuntimeFailure("localStateWrite", "本機服務狀態寫入失敗；停止新接管") }; offset += size
            }
        }
        guard fsync(fd) == 0, fsync(directory) == 0 else { throw NativeRuntimeFailure("localStateWrite", "本機服務狀態未確認保存") }
    }
    private static func requireRestoredJournal() throws {
        let network = try NativeTUNNetwork(root: NativeLocalInstallation.state)
        if let snapshot = try network.loadRecoverySnapshot(), !snapshot.cleaned {
            throw NativeRuntimeFailure("localRecoveryRequired", "停止／恢復未知或快照尚有接管責任；禁止解除、重啟或替代核心")
        }
        guard let journal = try network.load() else { return }
        guard NativeLocalUpdateTransitionPolicy.restored(journalPhase: journal.phase, workerStopped: NativeTUNReconcile.workerStopped(journal.worker)) else { throw NativeRuntimeFailure("localRecoveryRequired", "停止／恢復未知或 journal 尚有接管責任；禁止解除、重啟或替代核心") }
    }
    private static func servicePID() throws -> Int32? { try serviceState().pid }
    private static func serviceState() throws -> (registered:Bool,pid:Int32?) {
        let result = try execute(["print", "system/" + NativeTUNPackage.service])
        if result.0 == 113, result.1.contains("Could not find service \"" + NativeTUNPackage.service + "\" in domain for system") { return (false,nil) }
        guard result.0 == 0 else { throw NativeRuntimeFailure("localServiceStatusUnknown", "系統服務狀態未知；不解除或替代") }
        for line in result.1.split(separator: "\n") {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("pid = ") {
                guard let pid = Int32(value.dropFirst(6)), pid > 0 else { throw NativeRuntimeFailure("localServiceStatusUnknown", "系統服務 PID 不合法") }
                return (true,pid)
            }
        }
        return (true,nil)
    }
    private static func launchctl(_ arguments: [String]) throws {
        let result = try execute(arguments)
        guard result.0 == 0 else { throw NativeRuntimeFailure("localServiceOperation", "系統服務操作未完成（" + arguments[0] + "）；保留所有檔案與 journal") }
    }
    private static func execute(_ arguments: [String]) throws -> (Int32, String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl"); process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"]
        process.standardOutput = output; process.standardError = output
        try process.run(); let bytes = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard bytes.count < 1024 * 1024 else { throw NativeRuntimeFailure("localServiceStatusUnknown", "系統服務回覆超出限制") }
        return (process.terminationStatus, String(decoding: bytes, as: UTF8.self))
    }
}
