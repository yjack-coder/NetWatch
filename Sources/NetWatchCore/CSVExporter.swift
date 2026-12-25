import Foundation

enum CSVExporter {
    static func render(outages: [Outage], asOf date: Date, timeZone: TimeZone = .current) -> String {
        let timestamp = ISO8601DateFormatter()
        timestamp.timeZone = timeZone
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "yyyy-MM-dd"
        var rows = ["date,outage_start,recovery_time,duration_seconds,observed_until,end_reason"]
        for outage in outages.sorted(by: { $0.start < $1.start }) {
            let endReason = outage.recovery != nil ? "recovered" : (outage.endReason ?? "ongoing")
            rows.append([
                day.string(from: outage.start), timestamp.string(from: outage.start),
                outage.recovery.map(timestamp.string) ?? "",
                String(Int(outage.duration(asOf: date).rounded(.down))),
                timestamp.string(from: outage.end(asOf: date)), endReason
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
