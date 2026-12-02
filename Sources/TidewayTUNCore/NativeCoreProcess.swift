import Foundation
import Darwin
import CryptoKit
import TidewayDaemonCore
import NativeRouteBridge

package final class NativeRuntimeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    private var handler:(@Sendable()->Void)?
    package init(){}
    package func cancel() {let callback=lock.withLock{requested=true;return handler};callback?()}
    package func onCancel(_ callback:@escaping @Sendable()->Void){let run=lock.withLock{handler=callback;return requested};if run{callback()}}
    package var isCancelled: Bool { lock.withLock { requested } }
}

/// A fixed executable, child-scoped cwd and an owned unreaped child. No shell,
/// parent chdir, inherited stdin or unrelated-process signalling is used.
package final class NativeCoreProcess: @unchecked Sendable {
    package let instanceID: UUID
    package let codePin: NativeCodePin, directory: NativeDirectoryPin
    package let cancellation: NativeRuntimeCancellation
    package let runtimeOwnerID: UUID?
    private let stopCancellation = NativeRuntimeCancellation()
    private let lock = NSLock(), ioLock = NSLock()
    private var pid: Int32 = 0, status: Int32 = 0, reaped = true
    private var input: Int32 = -1, output: Int32 = -1
    private var sent: UInt64 = 0, inputHasher = SHA256(), inputDigest = ""
    private var text = Data(), _diagnosticsRevision: UInt64 = 1, ready = false, streamFinished = false, observation: ProcessExecutionObservation?
    private var pump: Task<Void, Never>?
    private var apiConnectionProofs:[NativeAPIConnectionProof]=[]
    private var coreClaim:NativeCoreArbiter.Claim?
    private var ownWaitConfirmed=false
    private var initialObservationFailure:NativeRuntimeFailure?
    private var stdinCloseConfirmed=true,stdoutStderrCloseConfirmed=true,closeFailures=[String]()
    private var requiresNetworkReconcile=false
    private let preparation:NativeCorePreparation
    package init(codePin: NativeCodePin, command: String, bytes: Data, directory: NativeDirectoryPin,
                 cancellation: NativeRuntimeCancellation = .init(), runtimeOwnerID: UUID? = nil) throws {
        let startupInstance=UUID();instanceID=startupInstance
        self.codePin=codePin;self.directory=directory;self.cancellation=cancellation;self.runtimeOwnerID=runtimeOwnerID
        preparation=NativeCorePreparation(instanceID:startupInstance,ownerID:runtimeOwnerID)
        do {
            guard ["check","run"].contains(command), !cancellation.isCancelled else { throw NativeRuntimeFailure("cancelled","核心工作已取消") }
            requiresNetworkReconcile=try command == "run" && NativeTUNPlan.inspect(bytes) != nil
            try codePin.revalidate();try NativeFiles.verify(directory)
            if command == "run" {
                let claim=try NativeCoreArbiter.shared.reserve(session:instanceID,instance:instanceID,generation:UUID(),backend:"official-executable",ownerID:runtimeOwnerID)
                coreClaim=claim;preparation.holdClaim(claim)
            }
            preparation.setPhase("pipes")
            var incoming=[Int32](repeating:-1,count:2),outgoing=incoming
            guard pipe(&incoming)==0 else { throw NativeRuntimeFailure("resourceUnavailable","stdin pipe") }
            preparation.acquired("stdinChildRead",fd:incoming[0]);preparation.acquired("stdinParentWrite",fd:incoming[1])
            guard pipe(&outgoing)==0 else { throw NativeRuntimeFailure("resourceUnavailable","stdout pipe") }
            preparation.acquired("stdoutParentRead",fd:outgoing[0]);preparation.acquired("stdoutChildWrite",fd:outgoing[1])
            preparation.setPhase("childCwd")
            let cwd=open(directory.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
            guard cwd>=0 else { throw NativeRuntimeFailure("workDirectoryUnavailable","child cwd") }
            preparation.acquired("childCwd",fd:cwd)
            var heldDirectory=stat()
            guard fstat(cwd,&heldDirectory)==0,heldDirectory.st_mode&S_IFMT==S_IFDIR,
                  UInt64(heldDirectory.st_dev)==directory.device,heldDirectory.st_ino==directory.inode else {
                throw NativeRuntimeFailure("workDirectoryChanged","實際 child cwd FD 與固定 device／inode 不符")
            }
            preparation.setPhase("spawnActions")
            guard posix_spawn_file_actions_init(&preparation.actions)==0 else { throw NativeRuntimeFailure("resourceUnavailable","spawn actions") }
            preparation.acquired("spawnActions")
            guard posix_spawnattr_init(&preparation.attributes)==0 else { throw NativeRuntimeFailure("resourceUnavailable","spawn attributes") }
            preparation.acquired("spawnAttributes")
            var failure=posix_spawnattr_setflags(&preparation.attributes,Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
            for fd in incoming+outgoing { if fcntl(fd,F_SETFD,FD_CLOEXEC)<0 { failure=errno } }
            failure |= posix_spawn_file_actions_adddup2(&preparation.actions,incoming[0],STDIN_FILENO)
            failure |= posix_spawn_file_actions_adddup2(&preparation.actions,outgoing[1],STDOUT_FILENO)
            failure |= posix_spawn_file_actions_adddup2(&preparation.actions,outgoing[1],STDERR_FILENO)
            failure |= posix_spawn_file_actions_addfchdir_np(&preparation.actions,cwd)
            for fd in incoming+outgoing where fd>STDERR_FILENO { failure |= posix_spawn_file_actions_addclose(&preparation.actions,fd) }
            failure |= posix_spawn_file_actions_addclose(&preparation.actions,cwd)
            guard failure==0 else { throw NativeRuntimeFailure("resourceUnavailable","spawn file actions") }
            preparation.setPhase("beforeSpawn")
            let binaryPath: String = codePin.binary.path
            let argStrings: [String] = [binaryPath, command, "-c", "stdin"]
            var argv: [UnsafeMutablePointer<CChar>?] = argStrings.map { $0.withCString { strdup($0) } } + [nil]
            var environment=[strdup("PATH=/usr/bin:/bin"),strdup("HOME="+directory.path),nil]
            defer { for pointer in argv+environment { free(pointer) } }
            guard argv.dropLast().allSatisfy({$0 != nil}),environment.dropLast().allSatisfy({$0 != nil}) else { throw NativeRuntimeFailure("resourceUnavailable","spawn argv allocation") }
            _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0)
            let result=posix_spawn(&pid,binaryPath,&preparation.actions,&preparation.attributes,&argv,&environment)
            guard result==0 else { throw NativeRuntimeFailure("coreSpawn","核心啟動失敗 \(result)") }
            if pid > 0 {
                _ = Darwin.setpriority(PRIO_DARWIN_PROCESS, id_t(pid), 0)
            }
            // Every operation after a successful spawn preserves this own child;
            // no post-spawn error may escape a constructor and lose the handle.
            preparation.didSpawn()
            reaped=false;input=incoming[1];output=outgoing[0]
            stdinCloseConfirmed=false;stdoutStderrCloseConfirmed=false
            preparation.transfer("stdinParentWrite");preparation.transfer("stdoutParentRead")
            preparation.cleanup()
            if let coreClaim {
                do { try NativeCoreArbiter.shared.launched(coreClaim) }
                catch { initialObservationFailure = .init("launchClaimUnknown",String(describing:error));NativeCoreArbiter.shared.markUnknown(coreClaim) }
            }
            if !preparation.evidence().resourcesReleased { initialObservationFailure = .init("startupResourceCleanupUnknown","啟動資源關閉未確認");if let coreClaim{NativeCoreArbiter.shared.markUnknown(coreClaim)} }
            do { observation=try ProcessExecutionObservation.observe(pid:pid,expectedUID:geteuid(),expectedExecutable:codePin.binary,expectedSHA256:codePin.sha256,expectedCDHash:codePin.cdhash,expectedRequirement:codePin.requirement) }
            catch { initialObservationFailure = .init("initialExecutionUnknown",String(describing:error));if let coreClaim{NativeCoreArbiter.shared.markUnknown(coreClaim)} }
            for fd in [input,output] {
                let flags=fcntl(fd,F_GETFL)
                if flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0 { initialObservationFailure = .init("startupIOUnknown","核心 pipe 非阻塞設定未確認") }
            }
            if fcntl(input,F_SETNOSIGPIPE,1)<0 { initialObservationFailure = .init("startupIOUnknown","核心 stdin SIGPIPE 設定未確認") }
            let startupFailed=initialObservationFailure != nil
            pump=Task.detached { [self] in
                if startupFailed { lock.withLock { streamFinished=true };return }
                stream(bytes)
            }
        } catch {
            preparation.cleanup()
            let cleanup=preparation.failureCleanup()
            let cause=error as? NativeRuntimeFailure ?? .init("startFailed",String(describing:error))
            throw NativeCorePreparationFailure(cause:cause,cleanup:cleanup)
        }
    }
    private func update() {
        guard !reaped else { return }
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid { reaped = true; ownWaitConfirmed=true }
        else if result < 0 && errno == ECHILD { reaped = true; if let coreClaim { NativeCoreArbiter.shared.markUnknown(coreClaim) } }
    }
    package var running: Bool { lock.withLock { update(); return !reaped } }
    package var diagnostics: String { lock.withLock { String(decoding: text, as: UTF8.self) } }
    package var diagnosticsRevision: UInt64 { lock.withLock { _diagnosticsRevision } }
    private func stream(_ bytes: Data) {
        defer { lock.withLock { streamFinished = true } }
        var offset = 0, inputOpen = true, ended = false
        let seconds = max(UInt64(30), UInt64(bytes.count / (256 * 1024)) + 30)
        let deadline = DispatchTime.now().uptimeNanoseconds + seconds * 1_000_000_000
        do {
            while running || !ended {
                if cancellation.isCancelled || stopCancellation.isCancelled { throw NativeRuntimeFailure("cancelled", "核心工作已取消或清理") }
                if inputOpen {
                    guard DispatchTime.now().uptimeNanoseconds < deadline else { throw NativeRuntimeFailure("inputTimeout", "核心 stdin 超過資源期限") }
                    offset += try write(bytes, offset: offset)
                    if offset == bytes.count { closeInput(); inputOpen = false; lock.withLock { inputDigest = inputHasher.finalize().map { String(format: "%02x", $0) }.joined() } }
                }
                if let chunk = try read() {
                    if !chunk.isEmpty {
                        lock.withLock {
                            text.append(chunk)
                            if text.count > 8192 { text = Data(text.suffix(8192)) }
                            _diagnosticsRevision &+= 1
                            if String(decoding: text, as: UTF8.self).contains("sing-box started") { ready = true }
                        }
                    }
                } else { ended = true }
                _ = poll(nil, 0, 5)
            }
        } catch {
            lock.withLock { text.append(Data(("\n" + String(describing: error)).utf8)); if text.count > 8192 { text = Data(text.suffix(8192)) }; _diagnosticsRevision &+= 1 }
            stopAndReap()
        }
        closeInput()
        lock.withLock { if inputDigest.isEmpty { inputDigest = inputHasher.finalize().map { String(format: "%02x", $0) }.joined() } }
    }
    private func write(_ bytes: Data, offset: Int) throws -> Int {
        try ioLock.withLock {
            guard input >= 0, offset < bytes.count else { return 0 }
            let count = bytes.withUnsafeBytes { Darwin.write(input, $0.baseAddress!.advanced(by: offset), min(65536, $0.count - offset)) }
            if count < 0 { if errno == EAGAIN || errno == EINTR { return 0 }; throw NativeRuntimeFailure("coreInput", "核心 stdin 提前關閉") }
            if count > 0 { lock.withLock { sent += UInt64(count); inputHasher.update(data: bytes.subdata(in: offset..<(offset + count))) } }
            return count
        }
    }
    private func read() throws -> Data? {
        try ioLock.withLock {
            guard output >= 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: 65536); let count = Darwin.read(output, &buffer, buffer.count)
            if count == 0 { closeOutputLocked(); return nil }
            if count < 0 { if errno == EAGAIN || errno == EINTR { return Data() }; throw NativeRuntimeFailure("coreOutput", "核心 output pipe") }
            return Data(buffer.prefix(count))
        }
    }
    private func closeInput() {ioLock.withLock{if input>=0{if close(input)==0{stdinCloseConfirmed=true}else{closeFailures.append("stdinClose:"+String(errno))};input = -1}}}
    private func closeOutputLocked(){if output>=0{if close(output)==0{stdoutStderrCloseConfirmed=true}else{closeFailures.append("mergedStdoutStderrClose:"+String(errno))};output = -1}}
    private func ioCleanup()->(Bool,Bool,[String]){ioLock.withLock{(stdinCloseConfirmed,stdoutStderrCloseConfirmed,closeFailures)}}
    private func signalOwned(_ signal: Int32) { lock.withLock { update(); if !reaped { _ = kill(pid, signal) } } }
    private func stopAndReap() {
        signalOwned(SIGTERM)
        let end = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
        while running && DispatchTime.now().uptimeNanoseconds < end { _ = poll(nil, 0, 10) }
        if running { signalOwned(SIGKILL) }
        lock.withLock {
            if !reaped { var result: Int32; repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR; reaped = true; ownWaitConfirmed=result==pid }
        }
    }
    package func joinCheck(deadlineSeconds: UInt64 = 90) async throws -> NativeProcessReceipt {
        let end = DispatchTime.now().uptimeNanoseconds + deadlineSeconds * 1_000_000_000
        while running && !cancellation.isCancelled && DispatchTime.now().uptimeNanoseconds < end { try await Task.sleep(for: .milliseconds(10)) }
        let timedOut = running && !cancellation.isCancelled
        if running { stopCancellation.cancel() }
        await pump?.value
        await Task.detached { [self] in stopAndReap() }.value
        closeInput();ioLock.withLock{closeOutputLocked()}
        let result = receipt()
        guard !cancellation.isCancelled else { throw NativeRuntimeFailure("cancelled", "check 已停止並 join/reap") }
        guard !timedOut else { throw NativeRuntimeFailure("checkTimeout", "check 資源期限已到；子程序已 join/reap") }
        return result
    }
    package func awaitReady(_ expected: [NativeListenerExpectation], deadlineSeconds: UInt64 = 8) async throws -> NativeProcessReceipt {
        let began = DispatchTime.now().uptimeNanoseconds
        let end = began + deadlineSeconds * 1_000_000_000
        if let failure=initialObservationFailure{throw failure}
        var verified: ProcessExecutionObservation? = lock.withLock{observation}
        while running && !cancellation.isCancelled && !stopCancellation.isCancelled && DispatchTime.now().uptimeNanoseconds < end {
            if lock.withLock({ !inputDigest.isEmpty }) {
                if verified == nil {
                    do { verified = try ProcessExecutionObservation.observe(pid: pid, expectedUID: geteuid(), expectedExecutable: codePin.binary,
                        expectedSHA256: codePin.sha256, expectedCDHash: codePin.cdhash, expectedRequirement: codePin.requirement) }
                    catch { if !running { throw await exitedFailure() }; throw error }
                }
                let observed = verified!
                do { try observed.revalidate() }
                catch { if !running { throw await exitedFailure() }; throw error }
                if !expected.isEmpty {
                    do {
                        for start in stride(from: 0, to: expected.count, by: 16) {
                            try observed.verifyLoopbackListeners(expected[start..<min(start + 16, expected.count)].map { .init(port: $0.port, ipv6: $0.ipv6, transport: $0.udp ? .udp : .tcp) })
                        }
                        lock.withLock { ready = true; observation = observed }; return receipt()
                    } catch {
                        if !running { throw await exitedFailure() }
                        // Only a still-pinned execution whose expected socket
                        // is absent may retry. Identity failures never retry.
                        let initial = error
                        do { try observed.revalidate() }
                        catch { if !running { throw await exitedFailure() }; throw error }
                        guard case TidewayError.unavailable(let message) = initial,
                              message == "observed process listener mismatch (POSIX 2, Mach 0)" else { throw initial }
                        try await Task.sleep(for: .milliseconds(25)); continue
                    }
                }
                if lock.withLock({ ready }) || DispatchTime.now().uptimeNanoseconds - began >= 750_000_000 {
                    lock.withLock { observation = observed }; return receipt()
                }
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        if !running { throw await exitedFailure() }
        throw NativeRuntimeFailure(cancellation.isCancelled ? "cancelled" : "startFailed", diagnostics.isEmpty ? "核心未確認 ready" : diagnostics)
    }
    private func exitedFailure() async -> NativeRuntimeFailure {
        let end = DispatchTime.now().uptimeNanoseconds + 250_000_000
        while !lock.withLock({ streamFinished }), DispatchTime.now().uptimeNanoseconds < end { try? await Task.sleep(for: .milliseconds(5)) }
        if !lock.withLock({ streamFinished }) { _ = await stop() } else { await pump?.value }
        return .init(cancellation.isCancelled ? "cancelled" : "startFailed", diagnostics.isEmpty ? "自有核心已退出並回收，無原生日誌" : diagnostics)
    }
    package func stop() async -> NativeProcessReceipt {
        stopCancellation.cancel()
        await Task.detached { [self] in stopAndReap() }.value
        await pump?.value
        closeInput();ioLock.withLock{closeOutputLocked()}
        let io=ioCleanup()
        lock.withLock {
            if let coreClaim, !requiresNetworkReconcile {
                let verified=ownedResourceGate(io:io) && observation != nil && initialObservationFailure == nil
                do { try NativeCoreArbiter.shared.release(coreClaim,ownedChildReaped:verified,channelJoined:verified,effectsReadback:verified); self.coreClaim=nil }
                catch { NativeCoreArbiter.shared.markUnknown(coreClaim) }
            }
        }
        return receipt()
    }
    // Child exit cannot stand in for a TUN route/DNS readback. Only the
    // helper's same-worker restored journal can discharge this local claim.
    package func acceptNetworkReconciliation(_ journal:NativeTUNJournal) throws {
        guard requiresNetworkReconcile, journal.worker?.instanceID == instanceID,
              NativeTUNReconcile.cleanupConfirmed(recovered:true,activeWorker:false,upload:false,admissionReady:true,journal:journal) else {
            throw NativeRuntimeFailure("cleanupOutcomeUnknown","缺少原 TUN worker 的完整恢復 journal")
        }
        let io=ioCleanup()
        try lock.withLock {
            if let coreClaim {
                let verified=ownedResourceGate(io:io) && observation != nil && initialObservationFailure == nil
                try NativeCoreArbiter.shared.release(coreClaim,ownedChildReaped:verified,channelJoined:verified,effectsReadback:true)
                self.coreClaim=nil
            }
        }
    }
    private func ownedResourceGate(io:(Bool,Bool,[String]))->Bool {
        NativeOwnedChildCleanup(spawnState:"spawned",parentOwnWait:ownWaitConfirmed,readerJoined:streamFinished,stdinClosed:io.0,stdoutStderrClosed:io.1,closeFailures:io.2,confirmed:false,preparation:preparation.evidence()).ownedResourcesConfirmed
    }
    package var ownedCleanupConfirmed:Bool {cleanupEvidence().confirmed}
    package func cleanupEvidence()->NativeOwnedChildCleanup {
      let io=ioCleanup()
      return lock.withLock{.init(spawnState:"spawned",parentOwnWait:ownWaitConfirmed,readerJoined:streamFinished,stdinClosed:io.0,stdoutStderrClosed:io.1,closeFailures:io.2,
       confirmed:ownedResourceGate(io:io) && observation != nil && initialObservationFailure == nil && coreClaim == nil,preparation:preparation.evidence())}
    }
    package func stopWithoutCoreNetworkClose() async -> NativeProcessReceipt {
        // The helper owns this unreaped child; avoid sing-tun's unconditional RTM_DELETE in Close.
        signalOwned(SIGKILL)
        return await stop()
    }
    package func ownedTUNInterface() throws -> NativeTUNInterface {
        try withOwnedObservation { pid in
            var raw=XTUtun();let result=xt_owned_utun(pid,&raw)
            guard result==0 else{throw NativeRuntimeFailure("tunOwnershipUnavailable","核心 utun FD 所有權未確認（\(result)）")}
            let name=withUnsafeBytes(of:raw.name){String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}
            return .init(name:name,index:raw.index,fd:raw.fd,unit:raw.unit,socketDigest:NativeWire.digest(Data(String(raw.socket).utf8)))
        }
    }
    package func verifyAPIListener(port: UInt16, ipv6: Bool) throws {
        guard running, let observed = lock.withLock({ observation }) else { throw NativeRuntimeFailure("workerExited", "有效 worker 身分未知") }
        try observed.revalidate()
        try observed.verifyLoopbackListeners([.init(port: port, ipv6: ipv6, transport: .tcp)])
    }
    // Private observations broaden product support without changing the public
    // exact-loopback contract or using a PID/open port as execution identity.
    private func withOwnedObservation<T>(codeCheckTTL: TimeInterval = 0, _ body: (Int32) throws -> T) throws -> T {
        try lock.withLock {
            update()
            guard !reaped else { throw NativeRuntimeFailure("workerExited", "自有未回收 worker 已失效") }
            if observation==nil {observation=try ProcessExecutionObservation.observe(pid:pid,expectedUID:geteuid(),expectedExecutable:codePin.binary,expectedSHA256:codePin.sha256,expectedCDHash:codePin.cdhash,expectedRequirement:codePin.requirement)}
            guard let observation else{throw NativeRuntimeFailure("workerExited","自有 kernel execution 尚未確認")}
            let previousProofs=apiConnectionProofs
            do {
                try observation.revalidate(maxCodeCheckAgeSeconds: codeCheckTTL)
                let value = try body(pid)
                try observation.revalidate(maxCodeCheckAgeSeconds: codeCheckTTL); update()
                guard !reaped else { throw NativeRuntimeFailure("workerExited", "socket 觀察期間 worker 已退出") }
                return value
            }catch{apiConnectionProofs=previousProofs;throw error}
        }
    }
    package func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket] {
        try withOwnedObservation { pid in try NativeOwnedTCPSocket.inventory(pid: pid).filter { $0.raw.state == 1 }.sorted { ($0.host, $0.port, $0.identity) < ($1.host, $1.port, $1.identity) } }
    }
    package func observedExecutionReceipt()throws->NativeProcessReceipt {
        try withOwnedObservation{_ in ()}
        return receipt()
    }
    package func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws {
        try withOwnedObservation(codeCheckTTL: 8.0) { pid in
            guard listener.raw.state == 1 else { throw NativeRuntimeFailure("listenerIdentity", "此 socket 並非原 listening socket") }
            try listener.recheck(pid: pid)
        }
    }
    package func acceptedAPIPeer(listener: NativeOwnedTCPSocket, localHost: String, localPort: UInt16, remoteHost: String) async throws -> NativeOwnedTCPSocket {
        try withOwnedObservation { pid in
            try listener.recheck(pid: pid)
            let values = try NativeOwnedTCPSocket.inventory(pid: pid)
            guard let peer = values.first(where: { $0.raw.state == 4 && $0.port == listener.port && $0.raw.remote_port == localPort && $0.peerHost == localHost && $0.host == remoteHost }) else {
                throw NativeRuntimeFailure("apiPeerUnconfirmed", "已建立連線尚未證實由目前自有核心接受；未送出認證")
            }
            try peer.recheck(pid: pid); try listener.recheck(pid: pid)
            if !apiConnectionProofs.contains(where:{$0.peerID==peer.identity}) {
                if apiConnectionProofs.count==64{apiConnectionProofs.removeFirst()}
                apiConnectionProofs.append(.init(workerID:instanceID,pid:pid,listenerID:listener.identity,peerID:peer.identity,
                    listenerFD:listener.raw.fd,acceptedFD:peer.raw.fd,listenerGeneration:listener.raw.generation,acceptedGeneration:peer.raw.generation,
                    listenHost:listener.host,listenPort:listener.port,acceptedLocalHost:peer.host,acceptedRemoteHost:peer.peerHost,acceptedRemotePort:peer.raw.remote_port,
                    executionRevalidatedBeforeAndAfter:true,at:Date(),beforeSendRechecks:0))
            }
            return peer
        }
    }
    package func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws {
        try withOwnedObservation { pid in
            try listener.recheck(pid: pid); try peer.recheck(pid: pid)
            if let index=apiConnectionProofs.firstIndex(where:{$0.peerID==peer.identity}){apiConnectionProofs[index].beforeSendRechecks+=1}
        }
    }
    package func apiOwnershipProofs() async throws ->[NativeAPIConnectionProof]{try withOwnedObservation{_ in apiConnectionProofs}}
    package func receipt() -> NativeProcessReceipt {
        lock.withLock {
            update()
            return .init(pid: pid, instanceID: instanceID, executableSHA256: codePin.sha256, cdhash: codePin.cdhash,
                         startedAt: observation?.identity.startedAt, bootID: observation?.identity.bootID,
                         inputLength: sent, inputSHA256: inputDigest, cwd: directory,
                         exitStatus: ownWaitConfirmed ? (status & 0x7f == 0 ? (status >> 8) & 255 : 128 + (status & 0x7f)) : nil,
                         reaped: ownWaitConfirmed, alive: !reaped, ready: ready && !reaped && observation != nil)
        }
    }
    package func executionBinding()->NativeExecutionBinding {
        let receipt=receipt()
        guard let observed=lock.withLock({observation}) else{return .unknown(receipt,reason:"official executable has no verified kernel observation yet")}
        if receipt.alive{do{try observed.revalidate()}catch{return .unknown(receipt,reason:"official executable kernel revalidation failed")}}
        return .observed(receipt,observed)
    }
    deinit { stopAndReap(); closeInput(); if output >= 0 { close(output) } }
}
