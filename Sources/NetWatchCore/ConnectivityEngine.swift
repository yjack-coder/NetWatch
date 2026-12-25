import Foundation

/// Pure state machine. Only completed, non-overlapping rounds count as evidence.
struct ConnectivityEngine {
    private(set) var status: ConnectionStatus = .checking
    private(set) var detail = "Waiting for the first Internet check."
    private var failures = 0
    private var healthyRounds = 0
    private var recoveryRounds = 0
    private var firstFailure: Date?
    private var firstRecovery: Date?

    mutating func consume(_ batch: ProbeBatch) -> ConnectivityTransition? {
        var next = status
        var effectiveAt = batch.completedAt
        detail = batch.summary

        if !batch.reachable {
            healthyRounds = 0
            recoveryRounds = 0
            firstRecovery = nil
            failures += 1
            if firstFailure == nil { firstFailure = batch.startedAt }
            if failures >= 2 {
                next = .offline
                effectiveAt = firstFailure ?? batch.startedAt
            } else {
                next = status == .offline ? .offline : .degraded
                detail += " Confirming with the next check."
            }
        } else {
            failures = 0
            firstFailure = nil
            healthyRounds = batch.healthy ? healthyRounds + 1 : 0
            if status == .offline {
                if firstRecovery == nil { firstRecovery = batch.completedAt }
                recoveryRounds += 1
                if recoveryRounds >= 2 {
                    next = healthyRounds >= 2 ? .online : .degraded
                    effectiveAt = firstRecovery ?? batch.completedAt
                    recoveryRounds = 0
                    firstRecovery = nil
                } else {
                    detail = "Internet reached. Confirming recovery with the next check."
                }
            } else {
                next = healthyRounds >= 2 ? .online : .degraded
                if batch.healthy && healthyRounds < 2 { detail += " Confirming a stable connection."
                }
            }
        }
        guard next != status else { return nil }
        let transition = ConnectivityTransition(from: status, to: next, effectiveAt: effectiveAt,
                                                confirmedAt: batch.completedAt, reason: detail)
        status = next
        return transition
    }

    mutating func reset(at date: Date, paused: Bool, reason: String) -> ConnectivityTransition? {
        let old = status
        self = ConnectivityEngine()
        status = paused ? .paused : .checking
        detail = reason
        guard old != status else { return nil }
        return ConnectivityTransition(from: old, to: status, effectiveAt: date, confirmedAt: date, reason: reason)
    }

    mutating func discardPendingEvidence() {
        failures = 0
        healthyRounds = status == .online ? 2 : 0
        recoveryRounds = 0
        firstFailure = nil
        firstRecovery = nil
    }
}
