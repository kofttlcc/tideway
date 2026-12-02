import Foundation

package final class NativeTUNAdmission:@unchecked Sendable {
    let generation=UUID()
    package let cancellation=NativeRuntimeCancellation()
    private let lock=NSLock()
    private var child:NativeCoreProcess?
    package init(){}
    package func attach(_ process:NativeCoreProcess)throws {
        try lock.withLock{guard child==nil,!cancellation.isCancelled else{throw NativeRuntimeFailure("tunAdmissionCancelled","已取消的 check 不再入場")};child=process}
    }
    package var joined:Bool {lock.withLock{child?.receipt().reaped ?? true}}
    package func cancelAndJoin() async {
        cancellation.cancel()
        let process=lock.withLock{child}
        if let process{_ = await process.stop()}
    }
}
