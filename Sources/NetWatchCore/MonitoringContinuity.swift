import Foundation

enum MonitoringContinuity {
    static func interruption(wallElapsed: TimeInterval, steadyElapsed: TimeInterval) -> String? {
        if abs(wallElapsed - steadyElapsed) > 2 { return "System clock changed" }
        if steadyElapsed > 20 { return "Monitoring was interrupted" }
        return nil
    }
}
