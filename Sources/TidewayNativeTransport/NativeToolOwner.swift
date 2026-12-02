import Foundation
import Darwin

package actor NativeToolOwner {
    private struct Job {
        var invocation: NativeToolInvocation
        let connectionID: UUID, peerPID: Int32, uid: UInt32, generation: UUID
        var received: [String: Data] = [:]
        var result: NativeToolResult
        var process: NativeToolProcess?, task: Task<Void, Never>?
        var files: [String: URL] = [:], sensitiveBytes: [String: Data] = [:]
        var metadataVersions:[String:Data] = [:]
        var admissionMetadata=Data(),admissionLength:Int?
        var touched = Date().timeIntervalSince1970
    }
    private let manifest: NativeRuntimeManifest, core: NativeCodePin
    private var jobs: [UUID: Job] = [:], closed = false
    private var admissions: [UUID: UUID] = [:], barriers: [UUID: UUID] = [:], peers: [UUID: Int32] = [:]
    private var retiredConnections: Set<UUID> = [], closingPeers: Set<Int32> = []
    private var closeReplies: [UUID: (Int32, UInt32, String, NativeToolReply)] = [:]
    private var released:[UUID:(Int32,UInt32,String)] = [:],releaseOrder:[UUID]=[]
    package init(manifest: NativeRuntimeManifest, core: NativeCodePin) { self.manifest = manifest; self.core = core }
    private func isAsset(_ role: String) -> Bool { ["public-asset", "sensitive-asset", "owned-output"].contains(role) }
    private func failure(_ error: Error) -> NativeRuntimeFailure { error as? NativeRuntimeFailure ?? .init("toolUnavailable", "工具工作無法完成；來源與隔離結果保留。") }
    private func authorized(_ id: UUID, request: NativeToolRequest, identity: NativeConnectionIdentity) throws -> Job {
        guard let job = jobs[id], job.peerPID == identity.peerPID, job.uid == identity.effectiveUID,
              request.invocationDigest == job.result.invocationDigest else { throw NativeRuntimeFailure("toolIdentity", "工具 job／來源 fingerprint／App 程序身分不符，禁止重送。") }
        return job
    }
    private func envelope(_ original:NativeToolReply) throws -> NativeToolReply {
        var reply=original
        if let result=reply.result {
            let bytes=try NativeWire.canonical(result)
            guard bytes.count<=NativeToolLimits.metadata else{throw NativeRuntimeFailure("toolMetadataLimit","工具結果 metadata 超過可核對界線")}
            reply.result=nil;reply.metadataBytes=bytes.count;reply.metadataSHA256=NativeWire.digest(bytes)
            if jobs[result.jobID]?.metadataVersions[reply.metadataSHA256!] == nil {
                if jobs[result.jobID]!.metadataVersions.count>=4 { jobs[result.jobID]!.metadataVersions.removeValue(forKey:jobs[result.jobID]!.metadataVersions.keys.first!) }
                jobs[result.jobID]!.metadataVersions[reply.metadataSHA256!]=bytes
            }
            reply.jobID=result.jobID;reply.childrenJoined=result.childrenJoined
        }
        return reply
    }
    package func handle(_ request: NativeToolRequest, identity: NativeConnectionIdentity) async -> NativeToolReply {
        var reply = NativeToolReply(sessionID: request.sessionID, id: request.id)
        do {
            guard !closed, !retiredConnections.contains(identity.id) else { throw NativeRuntimeFailure("toolAdmissionClosed", "工具連線世代已退役，舊排隊請求不能啟動。") }
            if request.command=="queryClose" {
                guard let id=request.closeOperationID,let prior=closeReplies[id],prior.0==identity.peerPID,prior.1==identity.effectiveUID,prior.2==request.closeDigest else{throw NativeRuntimeFailure("toolCloseUnavailable","原 close 回條尚未確認；不建立新的 close")}
                let old=prior.3
                reply.jobID=old.jobID;reply.generation=old.generation;reply.metadataBytes=old.metadataBytes;reply.metadataSHA256=old.metadataSHA256;reply.childrenJoined=old.childrenJoined;reply.complete=old.complete
                return reply
            }
            if request.command == "open" {
                guard !closingPeers.contains(identity.peerPID), request.generation == barriers[identity.id] else { throw NativeRuntimeFailure("toolAdmissionClosed", "工具正在關閉，或 open 屬於關閉前的舊世代。") }
                let generation = admissions[identity.id] ?? UUID(); admissions[identity.id] = generation; peers[identity.id] = identity.peerPID
                reply.generation = generation; reply.complete = true; return reply
            }
            if request.command == "close" {
                let fingerprint = NativeWire.digest(try NativeWire.canonical(request))
                if let prior = closeReplies[request.id] {
                    guard prior.0 == identity.peerPID,prior.1==identity.effectiveUID, prior.2 == fingerprint else { throw NativeRuntimeFailure("toolOperationReuse", "close 身分已用於不同世代／內容。") }
                    return prior.3
                }
                guard !closingPeers.contains(identity.peerPID), request.generation == admissions[identity.id],
                      request.generation != nil || barriers[identity.id] == nil else { throw NativeRuntimeFailure("toolAdmissionClosed", "舊 close／重複關閉不屬於目前世代，不影響新工作。") }
                closingPeers.insert(identity.peerPID)
                let affected = peers.filter { $0.value == identity.peerPID }.map(\.key)
                for connection in affected { admissions[connection] = nil; barriers[connection] = UUID() }
                if barriers[identity.id] == nil { barriers[identity.id] = UUID() }
                defer { closingPeers.remove(identity.peerPID) }
                let ids = jobs.filter { $0.value.peerPID == identity.peerPID && $0.value.uid == identity.effectiveUID && !$0.value.result.completed }.map(\.key)
                for id in ids { await cancel(id) }
                reply.generation = barriers[identity.id]
                if let id = request.jobID, let job = jobs[id], job.peerPID == identity.peerPID, request.invocationDigest == job.result.invocationDigest { reply.jobID = id; reply.result = job.result }
                reply.childrenJoined = ids.allSatisfy { jobs[$0]?.result.childrenJoined == true }; reply.complete = reply.childrenJoined
                reply=try envelope(reply)
                if closeReplies.count>=128 { closeReplies.removeValue(forKey:closeReplies.keys.first!) }
                closeReplies[request.id] = (identity.peerPID,identity.effectiveUID, fingerprint, reply)
                return reply
            }
            // Metadata is a readback of a particular source-bound result, also
            // after close revokes admission. It cannot open/start any job.
            if request.command == "metadata" || request.command == "release" {
                guard let id=request.jobID else{throw NativeRuntimeFailure("toolIdentity","缺少工具結果身分")}
                if request.command=="release",let prior=released[id],prior.0==identity.peerPID,prior.1==identity.effectiveUID,prior.2==request.invocationDigest {reply.jobID=id;reply.complete=true;reply.childrenJoined=true;return reply}
                let job=try authorized(id,request:request,identity:identity);reply.jobID=id
                if request.command == "release" {
                    guard job.result.completed,job.result.childrenJoined else{throw NativeRuntimeFailure("toolReleasePending","工具尚未回收，不能釋放回讀狀態")}
                    jobs[id]=nil;released[id]=(identity.peerPID,identity.effectiveUID,job.result.invocationDigest);releaseOrder.append(id)
                    if releaseOrder.count>256{released.removeValue(forKey:releaseOrder.removeFirst())}
                    reply.complete=true;reply.childrenJoined=true;return reply
                }
                guard let digest=request.metadataDigest,let bytes=job.metadataVersions[digest],request.offset>=0,request.offset<=bytes.count else{throw NativeRuntimeFailure("toolMetadataChanged","工具 metadata 世代已變更；回讀同一 job，不重送執行")}
                let end=min(bytes.count,request.offset+NativeToolLimits.page)
                reply.data=bytes.subdata(in:request.offset..<end);reply.offset=request.offset;reply.nextOffset=end;reply.complete=end==bytes.count;reply.childrenJoined=job.result.childrenJoined
                return reply
            }
            guard !closingPeers.contains(identity.peerPID), let generation = admissions[identity.id], request.generation == generation else { throw NativeRuntimeFailure("toolAdmissionClosed", "工具請求不屬於目前已認證的開啟世代。") }
            guard let id = request.jobID else { throw NativeRuntimeFailure("toolIdentity", "缺少工具 job 身分") }; reply.jobID = id
            if request.command=="beginMetadata" {
                guard let minimal=request.invocation,minimal.jobID==id,let digest=request.invocationDigest,digest.count==64,
                      let count=request.invocationBytes,count>0,count<=NativeToolLimits.metadata,jobs[id]==nil,released[id]==nil,jobs.count<64,
                      jobs.values.filter({$0.result.stage=="receivingMetadata"}).count<8 else{throw NativeRuntimeFailure("toolAdmission","入場 metadata 不符或預算已滿")}
                try validateDirectory(minimal)
                var result=NativeToolResult(jobID:id,invocationDigest:digest,kind:minimal.kind,directory:minimal.directory);result.stage="receivingMetadata"
                var job=Job(invocation:minimal,connectionID:identity.id,peerPID:identity.peerPID,uid:identity.effectiveUID,generation:generation,result:result)
                job.admissionLength=count;jobs[id]=job;reply.result=result;return try envelope(reply)
            }
            if request.command == "begin" {
                guard !closed, let invocation = request.invocation, invocation.jobID == id,
                      request.invocationDigest == invocation.fingerprint, jobs[id] == nil,released[id]==nil, jobs.count < 64 else { throw NativeRuntimeFailure("toolAdmission", "工具 admission 關閉、身分重用或工作上限已滿。請回讀原 job。") }
                try validate(invocation)
                let reserved=jobs.values.filter{!$0.result.completed}.reduce(0){sum,job in sum+job.invocation.inputs.reduce(0){$0+$1.byteCount}}
                guard reserved+invocation.inputs.reduce(0,{$0+$1.byteCount})<=NativeToolLimits.reservedInputs else{throw NativeRuntimeFailure("toolResourceBusy","工具輸入記憶體預算已滿；尚未接收這次輸入")}
                let result = NativeToolResult(jobID: id, invocationDigest: invocation.fingerprint, kind: invocation.kind,
                    inputs: invocation.inputs, revision: invocation.revision, sourceBase: invocation.sourceBase,
                    directory: invocation.directory, sensitive: invocation.kind.sensitive)
                jobs[id] = Job(invocation: invocation, connectionID: identity.id, peerPID: identity.peerPID, uid: identity.effectiveUID, generation: generation, result: result)
                reply.result = result; return try envelope(reply)
            }
            var job = try authorized(id, request: request, identity: identity)
            switch request.command {
            case "invocationPage":
                guard job.connectionID==identity.id,job.generation==generation,job.result.stage=="receivingMetadata",let count=job.admissionLength,
                      let bytes=request.data,!bytes.isEmpty,bytes.count<=NativeToolLimits.page,request.offset==job.admissionMetadata.count,bytes.count<=count-job.admissionMetadata.count else{throw NativeRuntimeFailure("toolInputIdentity","入場 metadata 分頁／世代不符")}
                job.admissionMetadata.append(bytes);job.touched=Date().timeIntervalSince1970;jobs[id]=job;reply.nextOffset=job.admissionMetadata.count
            case "commitBegin":
                guard job.connectionID==identity.id,job.generation==generation,job.result.stage=="receivingMetadata",job.admissionMetadata.count==job.admissionLength,
                      NativeWire.digest(job.admissionMetadata)==job.result.invocationDigest else{throw NativeRuntimeFailure("toolInputIdentity","完整入場 metadata 長度／SHA／世代不符")}
                let invocation=try JSONDecoder().decode(NativeToolInvocation.self,from:job.admissionMetadata)
                guard invocation.jobID==id,invocation.kind==job.invocation.kind,invocation.directory==job.invocation.directory else{throw NativeRuntimeFailure("toolIdentity","入場 metadata 與工作目錄／kind 身分不符")}
                try validate(invocation)
                let reserved=jobs.values.filter{!$0.result.completed}.reduce(0){$0+$1.invocation.inputs.reduce(0){$0+$1.byteCount}}
                guard reserved+invocation.inputs.reduce(0,{$0+$1.byteCount})<=NativeToolLimits.reservedInputs else{throw NativeRuntimeFailure("toolResourceBusy","工具輸入記憶體預算已滿，未接受資料")}
                job.invocation=invocation;job.admissionMetadata=Data();job.admissionLength=nil
                job.result=NativeToolResult(jobID:id,invocationDigest:invocation.fingerprint,kind:invocation.kind,inputs:invocation.inputs,revision:invocation.revision,sourceBase:invocation.sourceBase,directory:invocation.directory,sensitive:invocation.kind.sensitive)
                jobs[id]=job
            case "input":
                guard job.connectionID == identity.id, job.generation == generation, job.result.stage == "receiving", let path = request.path,
                      let input = job.invocation.inputs.first(where: { $0.path == path }), let bytes = request.data,
                      !bytes.isEmpty, bytes.count <= NativeToolLimits.page else { throw NativeRuntimeFailure("toolInput", "工具輸入頁面不合法") }
                let current = job.received[path] ?? Data()
                guard request.offset == current.count, bytes.count <= input.byteCount - current.count else { throw NativeRuntimeFailure("toolInputIdentity", "工具輸入 offset／長度不符；不採用部分輸入。") }
                job.received[path, default: Data()].append(bytes); job.touched = Date().timeIntervalSince1970; jobs[id] = job
                reply.nextOffset = current.count + bytes.count
            case "start":
                guard !closed, !retiredConnections.contains(identity.id), !closingPeers.contains(identity.peerPID),
                      job.connectionID == identity.id, job.generation == generation, admissions[identity.id] == generation,
                      job.result.stage == "receiving" else { throw NativeRuntimeFailure("toolAlreadyStarted", "原 job 已啟動或連線世代已關閉，請回讀而不要重送。") }
                do {
                    guard jobs.values.filter({$0.result.stage=="running"}).count<NativeToolLimits.concurrentProcesses else{throw NativeRuntimeFailure("toolResourceBusy","工具程序名額已滿，這次核心未啟動")}
                    for input in job.invocation.inputs {
                        let bytes = job.received[input.path] ?? Data()
                        guard bytes.count == input.byteCount, NativeWire.digest(bytes) == input.sha256 else { throw NativeRuntimeFailure("toolInputIdentity", "完整工具輸入 bytes／SHA 不符") }
                        let inspection = try NativeToolPreflight.inspect(bytes, kind: isAsset(input.role) ? .ruleFormat : job.invocation.kind)
                        if !isAsset(input.role) { try NativeToolPreflight.admit(inspection, inputs: job.invocation.inputs, userConfirmed: job.invocation.userConfirmedMaterials, ownedLocations: job.invocation.ownedLocations) }
                        if inspection.sensitive || input.role == "sensitive-asset" { job.result.sensitive = true }
                    }
                    guard !job.result.sensitive || job.invocation.userConfirmedSensitive else { throw NativeRuntimeFailure("humanConfirmationRequired", "此來源含敏感值；需使用者在 App 確認遮罩與隔離材料流程，未啟動工具。") }
                    try NativeFiles.verify(job.invocation.directory)
                    let cwd = URL(fileURLWithPath: job.invocation.directory.path).appendingPathComponent("working", isDirectory: true)
                    try NativeToolFiles.directory(cwd)
                    for input in job.invocation.inputs { try NativeToolFiles.create(job.received[input.path] ?? Data(), at: cwd.appendingPathComponent(input.path)) }
                    for location in job.invocation.ownedLocations {try NativeToolFiles.directory(cwd.appendingPathComponent(location).deletingLastPathComponent())}
                    try NativeToolFiles.directory(cwd.appendingPathComponent("result", isDirectory: true))
                    let working = try NativeFiles.directory(cwd)
                    guard !job.invocation.kind.sensitive || job.invocation.userConfirmedSensitive else { throw NativeRuntimeFailure("humanConfirmationRequired", "需使用者在 App 內確認私密材料生成，工具未執行。") }
                    let args = try arguments(job.invocation, cwd: cwd)
                    let process = try NativeToolProcess(pin: core, manifest: manifest, directory: working, argv: args)
                    job.result.stage = "running"; job.result.process = process.currentReceipt(); job.process = process; job.received.removeAll()
                    job.task = Task { [self] in let joined = await process.join(); await finish(id, joined) }
                    jobs[id] = job
                } catch {
                    let issue = failure(error); job.received.removeAll(); job.result.stage = "rejected"; job.result.code = issue.code; job.result.message = issue.message; job.result.childrenJoined = true; jobs[id] = job; try persist(id)
                }
            case "query": break
            case "page":
                guard job.result.completed, let path = request.path, let spec = job.result.outputs.first(where: { $0.id == path }),
                      request.offset >= 0, request.offset <= spec.byteCount else { throw NativeRuntimeFailure("toolOutputIdentity", "工具結果尚未完成或分頁身分不符") }
                let end = min(spec.byteCount, request.offset + NativeToolLimits.page)
                if let bytes = job.sensitiveBytes[path] { reply.data = bytes.subdata(in: request.offset..<end) }
                else if let url = job.files[path] { reply.data = try NativeToolFiles.page(url, offset: request.offset, count: end - request.offset, size: spec.byteCount) }
                else { throw NativeRuntimeFailure("toolOutputUnavailable", "完整結果不可用，不把缺頁當作成功。") }
                reply.offset = request.offset; reply.nextOffset = end; reply.complete = end == spec.byteCount
            case "cancel": await cancel(id)
            default: throw NativeRuntimeFailure("toolCommandUnsupported", "沒有此工具傳輸操作")
            }
            // Pages carry bytes only. Repeating inputs/argv beside a base64
            // page would exceed the unchanged 64 KiB XPC control boundary.
            if !["page","input","invocationPage"].contains(request.command) {reply.result = jobs[id]?.result}
            reply.childrenJoined = jobs[id]?.result.childrenJoined ?? false
            reply=try envelope(reply)
        } catch { let issue = failure(error); reply.code = issue.code; reply.message = issue.message }
        return reply
    }
    private func validate(_ invocation: NativeToolInvocation) throws {
        try validateDirectory(invocation)
        try validateInputs(invocation)
    }
    private func validateDirectory(_ invocation:NativeToolInvocation) throws {
        guard invocation.directory.path.hasPrefix("/"), URL(fileURLWithPath: invocation.directory.path).lastPathComponent == invocation.jobID.uuidString,
              URL(fileURLWithPath: invocation.directory.path).deletingLastPathComponent().lastPathComponent == "tools-jobs" else { throw NativeRuntimeFailure("toolDirectory", "工具需使用新建、專用且帶 job 身分的隔離目錄") }
        try NativeFiles.verify(invocation.directory)
        var info = stat()
        guard lstat(invocation.directory.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700,
              try FileManager.default.contentsOfDirectory(atPath: invocation.directory.path).isEmpty else { throw NativeRuntimeFailure("toolDirectory", "工具目錄不是自己的空白 0700 目錄；不寫入既有檔案。") }
    }
    private func validateInputs(_ invocation:NativeToolInvocation) throws {
        guard invocation.inputs.count <= 32, Set(invocation.inputs.map(\.path)).count == invocation.inputs.count,
              invocation.inputs.reduce(0, { $0 + max(0, $1.byteCount) }) <= NativeToolLimits.totalInput else { throw NativeRuntimeFailure("toolInputLimit", "工具輸入超過數量或總 bytes 界線") }
        for input in invocation.inputs {
            guard NativeToolLimits.relative(input.path), input.byteCount >= 0, input.byteCount <= NativeToolLimits.input,
                  input.sha256.count == 64, ["configuration", "source", "binary", "adguard", "public-asset", "sensitive-asset", "owned-output"].contains(input.role),
                  input.path != "result", !input.path.hasPrefix("result/"),
                  isAsset(input.role) ? !input.path.hasPrefix("sources/") : input.path.hasPrefix("sources/") else { throw NativeRuntimeFailure("toolInput", "工具輸入位置／角色／大小不符") }
        }
        guard invocation.ownedLocations.count<=32,Set(invocation.ownedLocations).count==invocation.ownedLocations.count,
              invocation.ownedLocations.allSatisfy({location in NativeToolLimits.relative(location) && location.hasPrefix("locations/") && !invocation.inputs.contains(where:{$0.path==location})}) else{throw NativeRuntimeFailure("toolOutputLocation","輸出位置須為隔離工作區內的新位置")}
        try validateOptions(invocation)
    }
    private func validateOptions(_ invocation:NativeToolInvocation) throws {
        let primary = invocation.inputs.filter { !isAsset($0.role) }
        guard invocation.kind.needsInput ? !primary.isEmpty : primary.isEmpty else { throw NativeRuntimeFailure("toolInput", "此工具的來源數量不符") }
        if invocation.kind.needsInput, !invocation.kind.multipleInputs, primary.count != 1 { throw NativeRuntimeFailure("toolInput", "此工具需要一份明確的來源") }
        if invocation.kind.multipleInputs {
            guard !invocation.configFiles.isEmpty || !invocation.configDirectories.isEmpty,
                  invocation.configFiles.allSatisfy({ path in primary.contains { $0.path == path } }),
                  invocation.configDirectories.allSatisfy({ dir in NativeToolLimits.relative(dir) && dir.hasPrefix("sources/") && primary.contains { $0.path.hasPrefix(dir + "/") } }),
                  primary.allSatisfy({ input in invocation.configFiles.contains(input.path) || invocation.configDirectories.contains { input.path.hasPrefix($0 + "/") } }) else { throw NativeRuntimeFailure("toolInput", "-c／-C 與來源副本清單不符") }
        }
        guard !invocation.writeCopy || invocation.kind.supportsWriteCopy, !invocation.schemaFile || invocation.kind == .schema else { throw NativeRuntimeFailure("toolOptions", "此工具不接受這個輸出選項") }
        if invocation.kind == .rand { guard (0...NativeToolLimits.input).contains(invocation.randomLength), ["raw", "hex", "base64"].contains(invocation.randomEncoding) else { throw NativeRuntimeFailure("toolOptions", "亂數長度或格式不合法") } }
        if invocation.kind == .ruleMatch { guard !invocation.matchValue.isEmpty,!invocation.matchValue.hasPrefix("-"), invocation.matchValue.utf8.count <= 1024, !invocation.matchValue.contains("\0"), ["source", "binary"].contains(invocation.matchFormat) else { throw NativeRuntimeFailure("toolOptions", "請選擇 source／binary 並填入 IP 或 domain；不可填入命令旗標") } }
        if invocation.kind == .ruleConvert { guard invocation.convertType == "adguard" else { throw NativeRuntimeFailure("toolOptions", "固定核心的 convert 僅支援 adguard") } }
        if invocation.kind == .tls || invocation.kind == .ech {
            guard !invocation.serverName.isEmpty, invocation.serverName.utf8.count <= 253, invocation.serverName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }), !invocation.serverName.hasPrefix("-") else { throw NativeRuntimeFailure("toolOptions", "請填入公開 server_name，不能使用控制字元或旗標") }
        }
        if invocation.kind == .tls { guard (1...1200).contains(invocation.months) else { throw NativeRuntimeFailure("toolOptions", "TLS 有效月份需介於 1 與 1200") } }
    }
    private func arguments(_ invocation: NativeToolInvocation, cwd: URL) throws -> [String] {
        var args: [String] = []
        let binaryName = core.binary.lastPathComponent
        if binaryName == "NativeCoreWorker" || binaryName.hasPrefix("NativeCoreWorker-") {
            args += ["--mode", "cli"]
        }
        args += ["--disable-color"] + invocation.kind.rawValue.split(separator: " ").map(String.init)
        let primary = invocation.inputs.filter { !isAsset($0.role) }
        if invocation.kind.multipleInputs {
            for path in invocation.configFiles { args += ["-c", cwd.appendingPathComponent(path).path] }
            for path in invocation.configDirectories { args += ["-C", cwd.appendingPathComponent(path).path] }
        } else if invocation.kind.needsInput { args.append(cwd.appendingPathComponent(primary[0].path).path) }
        switch invocation.kind {
        case .merge, .ruleMerge: args.append(cwd.appendingPathComponent("result/output.json").path)
        case .schema: if invocation.schemaFile { args += ["-o", cwd.appendingPathComponent("result/schema.json").path] }
        case .ruleCompile, .ruleConvert: args += ["-o", cwd.appendingPathComponent("result/output.srs").path]; if invocation.kind == .ruleConvert { args += ["-t", invocation.convertType] }
        case .ruleDecompile: args += ["-o", cwd.appendingPathComponent("result/output.json").path]
        case .ruleMatch: args += [invocation.matchValue, "-f", invocation.matchFormat]
        case .rand: args.append(String(invocation.randomLength)); if invocation.randomEncoding != "raw" { args.append("--" + invocation.randomEncoding) }
        case .tls: args += [invocation.serverName, "-m", String(invocation.months)]
        case .ech: args.append(invocation.serverName)
        default: break
        }
        if invocation.writeCopy { args.append("-w") }
        args += ["-D", cwd.path]
        return args
    }
    private func output(_ name: String, role: String, bytes: Data, sensitive: Bool, binary: Bool = false) -> NativeToolOutput {
        .init(id: name, role: role, byteCount: bytes.count, sha256: sensitive ? nil : NativeWire.digest(bytes), binary: binary)
    }
    private func finish(_ id: UUID, _ joined: (NativeToolProcessReceipt, Data, Data, NativeRuntimeFailure?)) async {
        guard var job = jobs[id] else { return }
        job.result.process = joined.0; job.result.childrenJoined = joined.0.reaped; job.process = nil
        job.result.stage = joined.0.cancelled ? "cancelled" : joined.3 != nil || joined.0.exit != 0 ? "failed" : "completed"
        job.result.code = joined.3?.code ?? (joined.0.exit == 0 ? nil : "nativeExit")
        job.result.message = joined.3?.message ?? (joined.0.exit == 0 ? "固定核心執行完成；結果尚未套用。" : "固定核心回覆失敗；完整 stderr 與 exit 可查看。")
        do {
            let binary = job.invocation.kind == .rand && job.invocation.randomEncoding == "raw"
            for (name, bytes) in [("stdout", joined.1), ("stderr", joined.2)] {
                var spec=output(name, role: name, bytes: bytes, sensitive: job.result.sensitive, binary: name == "stdout" && binary)
                spec.complete=joined.3?.code != "toolOutputLimit";job.result.outputs.append(spec)
                if job.result.sensitive { job.sensitiveBytes[name] = bytes }
                else {
                    let url = URL(fileURLWithPath: job.invocation.directory.path).appendingPathComponent(name + ".bytes")
                    try NativeToolFiles.create(bytes, at: url); job.files[name] = url
                }
            }
            if !job.invocation.kind.sensitive {
                let cwd = URL(fileURLWithPath: job.invocation.directory.path).appendingPathComponent("working")
                let nativeOutput: String? = [.merge, .ruleMerge, .ruleDecompile].contains(job.invocation.kind) ? "result/output.json" : [.ruleCompile, .ruleConvert].contains(job.invocation.kind) ? "result/output.srs" : job.invocation.schemaFile ? "result/schema.json" : nil
                var paths = nativeOutput.map { [$0] } ?? []
                if job.invocation.writeCopy { paths += job.invocation.inputs.filter { !isAsset($0.role) }.map(\.path) }
                for path in paths {
                    let url = cwd.appendingPathComponent(path)
                    if !FileManager.default.fileExists(atPath: url.path) { continue }
                    let bytes = try NativeToolFiles.read(url, limit: NativeToolLimits.output)
                    let name = "file/" + path
                    if job.result.sensitive { job.sensitiveBytes[name] = bytes } else { job.files[name] = url }
                    job.result.outputs.append(output(name, role: "native-file", bytes: bytes, sensitive: job.result.sensitive, binary: path.hasSuffix(".srs")))
                }
            }
            if job.invocation.kind == .ruleMatch, job.result.stage == "completed" {
                job.result.matches = String(decoding: joined.2, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("match rules.[") }.count
                job.result.message = "執行完成 · " + String(job.result.matches ?? 0) + " 匹配（原生 stderr）"
            }
        } catch { let issue = failure(error); job.result.stage = "failed"; job.result.code = issue.code; job.result.message = issue.message }
        job.task = nil; jobs[id] = job
        do { try persist(id) } catch { jobs[id]?.result.stage = "failed"; jobs[id]?.result.code = "toolReceiptSave"; jobs[id]?.result.message = "原生程序已回收，但結果回條保存失敗；不可採用。" }
    }
    private func persist(_ id: UUID) throws {
        guard let job = jobs[id] else { return }
        try NativeToolFiles.create(try NativeWire.canonical(job.result), at: URL(fileURLWithPath: job.invocation.directory.path).appendingPathComponent("result.json"))
    }
    private func cancel(_ id: UUID) async {
        guard var job = jobs[id], !job.result.completed else { return }
        if let process = job.process {
            process.cancel(); await job.task?.value
        } else {
            job.received.removeAll();job.admissionMetadata=Data(); job.result.stage = "cancelled"; job.result.code = "cancelled"; job.result.message = "未啟動的輸入已釋放。"; job.result.childrenJoined = true
            jobs[id] = job; try? persist(id)
        }
    }
    package func disconnected(_ connectionID: UUID) async {
        retiredConnections.insert(connectionID); admissions[connectionID] = nil
        for id in jobs.filter({ $0.value.connectionID == connectionID && !$0.value.result.completed }).map(\.key) { await cancel(id) }
    }
    package func terminate() async {
        closed = true
        admissions.removeAll()
        for id in jobs.filter({ !$0.value.result.completed }).map(\.key) { await cancel(id) }
    }
    package func expire() async {
        let now = Date().timeIntervalSince1970
        for id in jobs.filter({ ["receiving","receivingMetadata"].contains($0.value.result.stage) && now - $0.value.touched > 60 }).map(\.key) { await cancel(id) }
    }
}

private enum NativeToolFiles {
    static func directory(_ url: URL) throws {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix("/"), path.utf8.count < Int(PATH_MAX) else { throw NativeRuntimeFailure("toolPath", "工具目錄路徑超過平台界線") }
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        for segment in path.split(separator: "/") {
            current.appendPathComponent(String(segment), isDirectory: true)
            var value = stat()
            if lstat(current.path, &value) != 0 {
                guard errno == ENOENT, mkdir(current.path, 0o700) == 0 else { throw NativeRuntimeFailure("toolDirectory", "工具目錄建立失敗") }
            } else { guard value.st_mode & S_IFMT == S_IFDIR else { throw NativeRuntimeFailure("toolDirectory", "工具位置含連結或非目錄；未寫入。") } }
        }
    }
    static func create(_ bytes: Data, at url: URL) throws {
        try directory(url.deletingLastPathComponent())
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NativeRuntimeFailure("toolFileExists", "工具只寫入不存在的自建目標；既有檔案保留。") }
        defer { close(fd) }
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!.advanced(by: offset), $0.count - offset) }
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { throw NativeRuntimeFailure("toolFileWrite", "工具結果寫入失敗") }; offset += written
        }
        guard fsync(fd) == 0 else { throw NativeRuntimeFailure("toolFileWrite", "工具結果同步失敗") }
    }
    static func read(_ url: URL, limit: Int) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NativeRuntimeFailure("toolOutputUnavailable", "原生結果無法開啟") }; defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG, value.st_size >= 0, value.st_size <= limit else { throw NativeRuntimeFailure("toolOutputLimit", "原生檔案結果不是完整可核對的一般檔案，或超過 32 MiB") }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0, bytes.count <= limit - max(0, count) else { throw NativeRuntimeFailure("toolOutputChanged", "原生結果讀取失敗／增長") }
            if count == 0 { break }; bytes.append(contentsOf: buffer.prefix(count))
        }
        guard bytes.count == value.st_size else { throw NativeRuntimeFailure("toolOutputChanged", "原生結果長度變更") }; return bytes
    }
    static func page(_ url: URL, offset: Int, count: Int, size: Int) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NativeRuntimeFailure("toolOutputUnavailable", "結果分頁無法開啟") }; defer { close(fd) }
        var before = stat(), after = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_size == size else { throw NativeRuntimeFailure("toolOutputChanged", "結果頁面型態／大小改變") }
        var bytes = [UInt8](repeating: 0, count: count), readCount = 0
        while readCount < count {
            let amount = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress!.advanced(by: readCount), count - readCount, off_t(offset + readCount)) }
            if amount < 0, errno == EINTR { continue }
            guard amount > 0 else { throw NativeRuntimeFailure("toolOutputChanged", "結果頁面缺少 bytes") }; readCount += amount
        }
        guard fstat(fd, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw NativeRuntimeFailure("toolOutputChanged", "讀取期間結果頁面變更") }
        return Data(bytes)
    }
}
