import Foundation

enum ConnectionStatus: String, Codable, Sendable {
    case checking, online, degraded, offline, paused

    var title: String { rawValue.capitalized }
    var indicator: String {
        switch self {
        case .online: return "🟢"
        case .degraded, .checking, .paused: return "🟡"
        case .offline: return "🔴"
        }
    }
}

struct ProbeResult: Identifiable, Sendable {
    var id: String { endpoint }
    let endpoint: String
    let latencyMS: Double?
    let error: String?
    var succeeded: Bool { latencyMS != nil && error == nil }
}

struct ProbeBatch: Sendable {
    let startedAt: Date
    let completedAt: Date
    let pathAvailable: Bool?
    let results: [ProbeResult]

    var reachable: Bool { pathAvailable != false && results.contains(where: \.succeeded) }
    var healthy: Bool {
        reachable && !results.isEmpty && results.allSatisfy { $0.succeeded && ($0.latencyMS ?? .infinity) < 1_000 }
    }
    var latencyMS: Double? {
        let values = results.compactMap(\.latencyMS).sorted()
        guard !values.isEmpty else { return nil }
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
    }
    var summary: String {
        if pathAvailable == false { return "No usable local network path." }
        let successes = results.filter(\.succeeded).count
        if successes == 0 { return "All Internet endpoints failed." }
        if successes < results.count { return "\(successes) of \(results.count) Internet endpoints reached." }
        if !healthy { return "Internet reachable; a probe took at least 1 second." }
        return "All \(results.count) Internet endpoints reached."
    }
}

struct ConnectivityTransition: Identifiable, Sendable {
    let id: UUID
    let from: ConnectionStatus
    let to: ConnectionStatus
    let effectiveAt: Date
    let confirmedAt: Date
    let reason: String

    init(from: ConnectionStatus, to: ConnectionStatus, effectiveAt: Date, confirmedAt: Date, reason: String) {
        self.id = UUID()
        self.from = from
        self.to = to
        self.effectiveAt = effectiveAt
        self.confirmedAt = confirmedAt
        self.reason = reason
    }
}

struct Outage: Identifiable, Sendable {
    let id: UUID
    let start: Date
    var recovery: Date?
    var observedUntil: Date?
    var endReason: String?

    var isOngoing: Bool { recovery == nil && observedUntil == nil }
    var isInterrupted: Bool { recovery == nil && observedUntil != nil }
    func end(asOf date: Date) -> Date { recovery ?? observedUntil ?? date }
    func duration(asOf date: Date) -> TimeInterval { max(0, end(asOf: date).timeIntervalSince(start)) }
}

struct MonitoringGap: Identifiable, Sendable {
    let id: UUID
    let start: Date
    var end: Date?
    let reason: String
}

struct DailyStatistics {
    let outages: [Outage]
    let totalDowntime: TimeInterval
    let longestOutage: TimeInterval

    init(outages: [Outage], date: Date, calendar: Calendar = .current) {
        let day = calendar.dateInterval(of: .day, for: date)!
        self.outages = outages.filter {
            $0.start < day.end && ($0.start >= day.start || $0.end(asOf: date) > day.start)
        }
        let durations = self.outages.map {
            max(0, min($0.end(asOf: date), min(date, day.end)).timeIntervalSince(max($0.start, day.start)))
        }
        totalDowntime = durations.reduce(0, +)
        longestOutage = durations.max() ?? 0
    }
}

enum DisplayFormat {
    static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        if seconds >= 3_600 { return "\(seconds / 3_600)h \((seconds % 3_600) / 60)m \(seconds % 60)s" }
        return String(format: "%dm %02ds", seconds / 60, seconds % 60)
    }
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
}
