import Foundation

// Optional private evidence. A failed child and a later restored child keep
// separate PID/instance/execution identities. No request can create this proof.
package struct NativeOwnedChildCleanup: Codable,Sendable {
 package let spawnState:String
 package let parentOwnWait,readerJoined,stdinClosed,stdoutStderrClosed:Bool
 package let closeFailures:[String]
 package let confirmed:Bool
 package let preparation:NativeStartupPreparationEvidence?
 package init(spawnState:String,parentOwnWait:Bool,readerJoined:Bool,stdinClosed:Bool,stdoutStderrClosed:Bool,closeFailures:[String],confirmed:Bool,preparation:NativeStartupPreparationEvidence?=nil){self.spawnState=spawnState;self.parentOwnWait=parentOwnWait;self.readerJoined=readerJoined;self.stdinClosed=stdinClosed;self.stdoutStderrClosed=stdoutStderrClosed;self.closeFailures=closeFailures;self.confirmed=confirmed;self.preparation=preparation}
 package var ownedResourcesConfirmed:Bool{parentOwnWait && readerJoined && stdinClosed && stdoutStderrClosed && closeFailures.isEmpty && (preparation?.resourcesReleased ?? true)}
 package static func unobserved()->Self{.init(spawnState:"unknown",parentOwnWait:false,readerJoined:false,stdinClosed:false,stdoutStderrClosed:false,closeFailures:["constructorCleanupUnobserved"],confirmed:false)}
}
package struct NativeStartupCleanup: Codable,Sendable {
 package let failureCode:String
 package let child:NativeProcessReceipt?
 package let execution:NativeExecutionBinding?
 package let cleanup:NativeOwnedChildCleanup
}
package struct NativeRuntimeStartupFailure: Codable,Sendable {
 package let sessionID,operationID:UUID
 package let snapshotID:UUID?
 package let phase:String
 package let evidence:NativeStartupCleanup
}
package struct NativeWorkerStartFailure: Error,Sendable {
 package let cause:NativeRuntimeFailure
 package let evidence:NativeStartupCleanup
}
package enum NativeWorkerStartup {
 package static func official(pin:NativeCodePin,bytes:Data,descriptor:NativeSnapshotDescriptor,cancellation:NativeRuntimeCancellation,ownerID:UUID?) async throws->NativeCoreProcess {
  let next:NativeCoreProcess
  do{next=try NativeCoreProcess(codePin:pin,command:"run",bytes:bytes,directory:descriptor.directory,cancellation:cancellation,runtimeOwnerID:ownerID)}catch let preparation as NativeCorePreparationFailure{
   throw NativeWorkerStartFailure(cause:preparation.cause,evidence:.init(failureCode:preparation.cause.code,child:nil,execution:nil,cleanup:preparation.cleanup))
  }catch{
   let cause=error as? NativeRuntimeFailure ?? .init("startFailed",String(describing:error))
   throw NativeWorkerStartFailure(cause:cause,evidence:.init(failureCode:cause.code,child:nil,execution:nil,cleanup:.unobserved()))
  }
  do{_ = try await next.awaitReady(descriptor.listeners);return next}catch{
   let cause=error as? NativeRuntimeFailure ?? .init("startFailed",String(describing:error))
   let receipt=await next.stop(),cleanup=next.cleanupEvidence()
   throw NativeWorkerStartFailure(cause:cause,evidence:.init(failureCode:cause.code,child:receipt,execution:next.executionBinding(),cleanup:cleanup))
  }
 }
}
