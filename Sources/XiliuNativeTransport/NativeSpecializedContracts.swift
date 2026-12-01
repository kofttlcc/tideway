import Foundation

package enum NativeSpecializedMethods {
    package static let all:Set<String> = ["SubscribeOutbounds","StartNetworkQualityTest","StartSTUNTest","SubscribeTailscaleStatus","StartTailscalePing","SetTailscaleExitNode","TailscaleLogout","GetTailscaleCertificate","ProvideUSBDevices","SubscribeUSBIPServerStatus","SubscribeOpenConnectStatus","SubmitOpenConnectAuthResponse","CancelOpenConnectAuthChallenge","SubscribeOpenVPNStatus","SubmitOpenVPNChallengeResponse","CancelOpenVPNChallenge","SubscribeNotifications"]
    package static let subscriptions:Set<String> = ["SubscribeOutbounds","SubscribeTailscaleStatus","SubscribeUSBIPServerStatus","SubscribeOpenConnectStatus","SubscribeOpenVPNStatus","SubscribeNotifications"]
    package static let udpSessions:Set<String> = ["StartSTUNTest","StartNetworkQualityTest"]
}
package struct NativeSpecializedReceipt:Codable,Sendable {
    package var operationID:UUID,method:String,messageSHA256:String,binding:NativeAPIBinding
    package var stage="running",acknowledged=false,joined=false,messageCount=0,receivedBytes=0
    package var started=Date(),finished:Date?,code:String?,message:String?
    package var mock=false
    package var readbackObserved=false,readbackConfirmed=false
    package var endpointTag:String?,challengeID:String?
    package var certificateAvailable=false
    package var retryCount=0,rebound=false,isLiteralIP=false
    package var normalizedServer:String?
}

