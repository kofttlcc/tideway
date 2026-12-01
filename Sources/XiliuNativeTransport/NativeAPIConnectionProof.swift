import Foundation

// Private diagnostic metadata. No API secret, certificate, opaque identity
// reference or kernel pointer is retained. Exposed only by fixture-mode RPC.
package struct NativeAPIConnectionProof:Codable,Sendable {
    package let workerID:UUID, pid:Int32, listenerID:String, peerID:String
    package let listenerFD:Int32, acceptedFD:Int32, listenerGeneration:UInt64, acceptedGeneration:UInt64
    package let listenHost:String, listenPort:UInt16, acceptedLocalHost:String, acceptedRemoteHost:String, acceptedRemotePort:UInt16
    package let executionRevalidatedBeforeAndAfter:Bool, at:Date
    package var beforeSendRechecks:Int
}
