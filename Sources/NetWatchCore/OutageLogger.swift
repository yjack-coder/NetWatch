import Foundation

final class OutageLogger {
    private let store: PersistentStore?
    private(set) var outages: [Outage]
    private(set) var gaps: [MonitoringGap]
    private(set) var lastObservedAt: Date?
    private var pendingOutages: [Outage] = []
    private var pendingTransitions: [ConnectivityTransition] = []
    private var pendingGaps: [MonitoringGap] = []

    init() {
        store = nil
        outages = []
        gaps = []
    }

    init(store: PersistentStore?) throws {
        self.store = store
        outages = try store?.loadOutages() ?? []
        gaps = try store?.loadGaps() ?? []
        lastObservedAt = try store?.lastObservedAt()
    }

    /// A prior process may have stopped without receiving a termination notification.
    func beginSession(at date: Date) throws {
        if let lastObservedAt {
            interrupt(at: lastObservedAt, reason: "App was not running or stopped unexpectedly")
        }
        resume(at: date)
        lastObservedAt = date
        try flush()
    }

    @discardableResult
    func record(_ transition: ConnectivityTransition) throws -> Outage? {
        pendingTransitions.append(transition)
        var changed: Outage?
        if transition.to == .offline, !outages.contains(where: \.isOngoing) {
            let outage = Outage(id: UUID(), start: transition.effectiveAt)
            outages.insert(outage, at: 0)
            changed = outage
        } else if transition.from == .offline,
                  transition.to == .online || transition.to == .degraded,
                  let index = outages.firstIndex(where: \.isOngoing) {
            outages[index].recovery = max(outages[index].start, transition.effectiveAt)
            outages[index].endReason = "recovered"
            changed = outages[index]
        }
        if let changed { pendingOutages.append(changed) }
        if transition.to == .online || transition.to == .degraded || transition.to == .offline {
            lastObservedAt = transition.confirmedAt
        }
        try flush()
        return changed
    }

    func observed(at date: Date) { lastObservedAt = date }

    /// Interrupted records have no recovery timestamp: recovery was never observed.
    func interrupt(at date: Date, reason: String) {
        if let index = outages.firstIndex(where: \.isOngoing) {
            outages[index].observedUntil = max(outages[index].start, date)
            outages[index].endReason = reason
            pendingOutages.append(outages[index])
        }
        if !gaps.contains(where: { $0.end == nil }) {
            let gap = MonitoringGap(id: UUID(), start: date, reason: reason)
            gaps.insert(gap, at: 0)
            pendingGaps.append(gap)
        }
        lastObservedAt = date
    }

    func resume(at date: Date) {
        for index in gaps.indices where gaps[index].end == nil {
            gaps[index].end = max(gaps[index].start, date)
            pendingGaps.append(gaps[index])
        }
    }

    func clear(at date: Date, currentStatus: ConnectionStatus) throws {
        let replacement = currentStatus == .offline ? [Outage(id: UUID(), start: date)] : []
        // Deleting history and preserving the active segment must be one transaction.
        // A failed clear leaves both disk and in-memory history intact.
        try store?.save(outages: replacement, transitions: [], gaps: [], lastObservedAt: date, replacingHistory: true)
        outages = replacement
        gaps.removeAll()
        pendingOutages.removeAll()
        pendingGaps.removeAll()
        pendingTransitions.removeAll()
        lastObservedAt = date
    }

    /// Failed writes remain queued in memory and are retried by the next checkpoint.
    func flush() throws {
        guard let store else { return }
        try store.save(outages: pendingOutages, transitions: pendingTransitions, gaps: pendingGaps, lastObservedAt: lastObservedAt)
        pendingOutages.removeAll()
        pendingTransitions.removeAll()
        pendingGaps.removeAll()
    }
}
