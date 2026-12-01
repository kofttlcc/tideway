import Foundation
import Darwin

// FD absence is a diagnostic observation only. A throwing close stays UNKNOWN
// even when it actually released the descriptor before reporting an error.
package enum NativeScriptFDCloser {
    package typealias Operation=@Sendable (FileHandle)throws->Void
    package static func close(_ handle:FileHandle,label:String,fd:Int32,operation:Operation?=nil)->NativeScriptWorkerFDReceipt {
        let beforeAbsent=fcntl(fd,F_GETFD)==(-1) && errno==EBADF
        let succeeded:Bool,errorDomain:String?,errorCode:Int?,errorMessage:String?
        do {
            if let operation{try operation(handle)}else{try handle.close()}
            succeeded=true;errorDomain=nil;errorCode=nil;errorMessage=nil
        }catch {
            let error=error as NSError
            succeeded=false;errorDomain=error.domain;errorCode=error.code;errorMessage=String(error.localizedDescription.prefix(1024))
        }
        let afterAbsent=fcntl(fd,F_GETFD)==(-1) && errno==EBADF
        return .init(label:label,fd:fd,closed:succeeded,closeReturned:succeeded,beforeCloseFDAbsent:beforeAbsent,afterCloseFDAbsent:afterAbsent,errorDomain:errorDomain,errorCode:errorCode,errorMessage:errorMessage)
    }
}
