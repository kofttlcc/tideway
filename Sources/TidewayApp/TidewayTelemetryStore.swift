import Foundation
import Combine
import TidewayCore

/// High-frequency (1Hz) runtime telemetry store isolated from `TidewayConfigCoordinator`
/// so shell navigation, policy, rules, DNS, and settings views never re-render on traffic ticks.
/// Compatible with macOS 13 (`ObservableObject`, without macOS 14+ Observation macros).
@MainActor
final class TidewayTelemetryStore: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayTelemetryStore(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published private(set) var trafficHistory: [TidewayTrafficSample] = []
    @Published private(set) var currentUpSpeed: UInt64 = 0
    @Published private(set) var currentDownSpeed: UInt64 = 0
    @Published private(set) var totalUpBytes: UInt64 = 0
    @Published private(set) var totalDownBytes: UInt64 = 0
    @Published private(set) var sessionTotalUpBytes: UInt64 = 0
    @Published private(set) var sessionTotalDownBytes: UInt64 = 0
    @Published private(set) var statsSnapshot: TidewayTrafficStatsSnapshot = .empty(window: .cumulative)
    @Published private(set) var activeConnectionCount: Int = 0
    @Published private(set) var memoryBytes: UInt64 = 0

    func updateLiveRates(
        upSpeed: UInt64,
        downSpeed: UInt64,
        memoryBytes: UInt64,
        activeConnectionCount: Int,
        sampleDate: Date?,
        lastTimestamp: inout Date?
    ) {
        if self.currentUpSpeed != upSpeed { self.currentUpSpeed = upSpeed }
        if self.currentDownSpeed != downSpeed { self.currentDownSpeed = downSpeed }
        if self.memoryBytes != memoryBytes { self.memoryBytes = memoryBytes }
        if self.activeConnectionCount != activeConnectionCount { self.activeConnectionCount = activeConnectionCount }
        if let sampleDate, lastTimestamp != sampleDate {
            lastTimestamp = sampleDate
            var next = trafficHistory
            next.append(TidewayTrafficSample(timestamp: sampleDate, upBytesPerSec: upSpeed, downBytesPerSec: downSpeed))
            if next.count > 60 {
                next.removeFirst(next.count - 60)
            }
            trafficHistory = next
        }
    }

    func updateActiveConnectionCount(_ count: Int) {
        if activeConnectionCount != count {
            activeConnectionCount = count
        }
    }

    func resetLiveRates(resetConnections: Bool = false) {
        if currentUpSpeed != 0 { currentUpSpeed = 0 }
        if currentDownSpeed != 0 { currentDownSpeed = 0 }
        if memoryBytes != 0 { memoryBytes = 0 }
        if resetConnections && activeConnectionCount != 0 {
            activeConnectionCount = 0
        }
    }

    func updateTotals(
        windowUp: UInt64,
        windowDown: UInt64,
        sessionUp: UInt64,
        sessionDown: UInt64
    ) {
        if totalUpBytes != windowUp { totalUpBytes = windowUp }
        if totalDownBytes != windowDown { totalDownBytes = windowDown }
        if sessionTotalUpBytes != sessionUp { sessionTotalUpBytes = sessionUp }
        if sessionTotalDownBytes != sessionDown { sessionTotalDownBytes = sessionDown }
    }

    func updateStatsSnapshot(_ windowSnapshot: TidewayTrafficStatsSnapshot) {
        statsSnapshot = windowSnapshot
        if totalUpBytes != windowSnapshot.totalUploadBytes { totalUpBytes = windowSnapshot.totalUploadBytes }
        if totalDownBytes != windowSnapshot.totalDownloadBytes { totalDownBytes = windowSnapshot.totalDownloadBytes }
    }

    func updateStats(
        windowSnapshot: TidewayTrafficStatsSnapshot,
        sessionUp: UInt64,
        sessionDown: UInt64
    ) {
        statsSnapshot = windowSnapshot
        if totalUpBytes != windowSnapshot.totalUploadBytes { totalUpBytes = windowSnapshot.totalUploadBytes }
        if totalDownBytes != windowSnapshot.totalDownloadBytes { totalDownBytes = windowSnapshot.totalDownloadBytes }
        if sessionTotalUpBytes != sessionUp { sessionTotalUpBytes = sessionUp }
        if sessionTotalDownBytes != sessionDown { sessionTotalDownBytes = sessionDown }
    }

    func clearStats(window: TidewayTrafficTimeWindow) {
        statsSnapshot = .empty(window: window)
        if totalUpBytes != 0 { totalUpBytes = 0 }
        if totalDownBytes != 0 { totalDownBytes = 0 }
        if sessionTotalUpBytes != 0 { sessionTotalUpBytes = 0 }
        if sessionTotalDownBytes != 0 { sessionTotalDownBytes = 0 }
    }
}
