import Foundation
import TidewayDaemonCore

// Private observation for Logbook/Versions. Configuration draftGeneration
// never fills an unknown kernel executionVersion. Public process receipts,
// CoreAPI and XPC method signatures remain unchanged.
package struct NativeExecutionBinding: Codable, Sendable, Equatable {
    package let instanceID: UUID
    package let pid: Int32
    package let executableSHA256, cdhash: String
    package let executionVersion: UInt32?
    package let startedAt: UInt64?
    package let bootID: String?
    package let state, reason: String
    package init(
        instanceID: UUID,
        pid: Int32,
        executableSHA256: String,
        cdhash: String,
        executionVersion: UInt32?,
        startedAt: UInt64?,
        bootID: String?,
        state: String,
        reason: String
    ) {
        self.instanceID = instanceID
        self.pid = pid
        self.executableSHA256 = executableSHA256
        self.cdhash = cdhash
        self.executionVersion = executionVersion
        self.startedAt = startedAt
        self.bootID = bootID
        self.state = state
        self.reason = reason
    }
    package func matches(_ receipt:NativeProcessReceipt)->Bool {
        instanceID==receipt.instanceID && pid==receipt.pid && executableSHA256==receipt.executableSHA256 && cdhash==receipt.cdhash && startedAt==receipt.startedAt && bootID==receipt.bootID
    }
    package static func unknown(_ receipt:NativeProcessReceipt, reason:String)->Self {
        .init(instanceID:receipt.instanceID,pid:receipt.pid,executableSHA256:receipt.executableSHA256,cdhash:receipt.cdhash,
              executionVersion:nil,startedAt:receipt.startedAt,bootID:receipt.bootID,state:"unknown",reason:reason)
    }
    package static func observed(_ receipt:NativeProcessReceipt, _ observation:ProcessExecutionObservation)->Self {
        .init(instanceID:receipt.instanceID,pid:receipt.pid,executableSHA256:observation.identity.executableDigest,cdhash:observation.cdhash,
              executionVersion:observation.executionVersion,startedAt:observation.identity.startedAt,bootID:observation.identity.bootID,
              state:receipt.alive ? "kernelObservedCurrent" : "kernelObservedRetired",reason:"")
    }
}
