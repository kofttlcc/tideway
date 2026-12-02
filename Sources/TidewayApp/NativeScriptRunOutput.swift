import Foundation
import TidewayNativeTransport
import TidewayNativeDocument

enum NativeScriptRunOutputFailure:Error,CustomStringConvertible {
    case invalidReceipt,invalidPage,digestMismatch,scopeExpired
    var description:String {switch self {
    case .invalidReceipt:"原 terminal 回條的長度／SHA／儲存狀態不完整，原資料保留"
    case .invalidPage:"原輸出分頁的 offset／長度／進展／complete 不符，未發布半套資料"
    case .digestMismatch:"完整輸出 SHA 與原 terminal 回條不符，原資料保留"
    case .scopeExpired:"原文件／來源／執行 owner 已失效，舊回覆未發布"
    }}
}
struct NativeScriptRunOutputSnapshot:Sendable {
    let receipt:NativeScriptRunReceipt
    let result:Data,logs:Data
    private let receiptBytes:Data
    init(receipt:NativeScriptRunReceipt,result:Data,logs:Data)throws {
        try Self.verifyReceipt(receipt)
        guard result.count==receipt.resultBytes,logs.count==receipt.logBytes else{throw NativeScriptRunOutputFailure.invalidReceipt}
        guard NativeWire.digest(result)==receipt.resultSHA256,NativeWire.digest(logs)==receipt.logSHA256 else{throw NativeScriptRunOutputFailure.digestMismatch}
        receiptBytes=try NativeWire.canonical(receipt);self.receipt=receipt;self.result=result;self.logs=logs
    }
    func matches(_ receipt:NativeScriptRunReceipt)->Bool {
        receipt.finishedAt != nil && (try? NativeWire.canonical(receipt))==receiptBytes
    }
    static func verifyReceipt(_ receipt:NativeScriptRunReceipt)throws {
        func valid(_ value:String?)->Bool{value.map{$0.utf8.count==64 && $0.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}} ?? false}
        guard receipt.finishedAt != nil,!["admitted","running","resultStorageFailed"].contains(receipt.status),receipt.resultBytes>=0,receipt.logBytes>=0,
              valid(receipt.resultSHA256),valid(receipt.logSHA256) else{throw NativeScriptRunOutputFailure.invalidReceipt}
        _ = try NativeWire.canonical(receipt)
    }
}
enum NativeScriptRunOutputState:Sendable {
    case empty
    case reading(runID:UUID)
    case ready(NativeScriptRunOutputSnapshot)
    case unavailable(runID:UUID,message:String)
}
struct NativeScriptRunOutputPage:Sendable {
    let data:Data,nextOffset:Int,complete:Bool
}
// This is the production collector. UI never publishes either partial buffer.
@MainActor enum NativeScriptRunOutputCollector {
    typealias Reader=(_ command:String,_ offset:Int)async throws->NativeScriptRunOutputPage
    typealias Verify=()throws->Void
    static func collect(_ receipt:NativeScriptRunReceipt,reader:Reader,verify:Verify)async throws->NativeScriptRunOutputSnapshot {
        try NativeScriptRunOutputSnapshot.verifyReceipt(receipt)
        func checked()throws{try Task.checkCancellation();try verify()}
        func read(_ command:String,total:Int)async throws->Data {
            var bytes=Data() // No capacity allocation from an untrusted receipt length.
            while true {
                try checked()
                let page=try await reader(command,bytes.count)
                try checked()
                let (end,overflow)=bytes.count.addingReportingOverflow(page.data.count)
                guard !overflow,page.data.count<=32768,end<=total,page.nextOffset==end,
                      page.complete==(end==total),!page.data.isEmpty || page.complete else{throw NativeScriptRunOutputFailure.invalidPage}
                bytes.append(page.data)
                if page.complete{return bytes}
            }
        }
        let result=try await read("result",total:receipt.resultBytes)
        let logs=try await read("logs",total:receipt.logBytes)
        try checked()
        let snapshot=try NativeScriptRunOutputSnapshot(receipt:receipt,result:result,logs:logs)
        try checked();return snapshot
    }
}
enum NativeScriptRunOutputSource:Equatable,Sendable {
    case selected(id:UUID)
    case candidate(id:UUID,versionID:UUID,sourceDigest:String,editorDigest:String,basis:String)
    var id:UUID{switch self{case .selected(let id),.candidate(let id,_,_,_,_):id}}
    static func candidate(record:NativeScriptRecord,version:NativeScriptVersion,bytes:Data,editorDigest:String,basis:String)throws->Self {
        struct Identity:Encodable {let record:NativeScriptRecord,version:NativeScriptVersion,bytesSHA256:String}
        let identity=NativeWire.digest(try NativeWire.canonical(Identity(record:record,version:version,bytesSHA256:NativeWire.digest(bytes))))
        return .candidate(id:record.id,versionID:version.id,sourceDigest:identity,editorDigest:editorDigest,basis:basis)
    }
}
struct NativeScriptRunOutputScope:Equatable {
    let epoch:UUID,generation:UUID,editor:ObjectIdentifier,basis:String,root:NativeDirectoryPin
    let source:NativeScriptRunOutputSource
    func verify(_ current:Self,ownerValid:Bool)throws {
        guard self==current,ownerValid else{throw NativeScriptRunOutputFailure.scopeExpired}
    }
}
