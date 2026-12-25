import Foundation

/// Owns the existing logger on one serial utility queue. UI callers never wait for SQLite.
/// Submission order is preserved, including sleep, clear, and final writes before termination.
final class HistoryWorker: @unchecked Sendable {
    struct Snapshot: Sendable {
        let outages: [Outage]
        let gaps: [MonitoringGap]
        let error: String?
    }

    private let queue = DispatchQueue(label: "netwatch.history", qos: .utility)
    // These properties are accessed exclusively on queue.
    private var logger = OutageLogger()
    private var storageUnavailable: String?
    private var writeError: String?

    init(storageURL: URL? = nil) {
        queue.async { [self] in
            do {
                let url: URL
                if let storageURL { url = storageURL }
                else {
                    url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true)
                        .appendingPathComponent("NetWatch/history.sqlite")
                }
                logger = try OutageLogger(store: PersistentStore(url: url))
            } catch {
                storageUnavailable = "History is only in memory: \(error.localizedDescription) Restart NetWatch after resolving the storage problem."
            }
        }
    }

    /// Return true only when the operation successfully wrote to storage.
    func submit(_ operation: @escaping (OutageLogger) throws -> Bool,
                completion: @escaping (Snapshot) -> Void) {
        queue.async { [self] in
            do {
                if try operation(logger) { writeError = nil }
            } catch {
                writeError = "Could not save history: \(error.localizedDescription) NetWatch will retry."
            }
            let snapshot = Snapshot(outages: logger.outages, gaps: logger.gaps, error: storageUnavailable ?? writeError)
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
}
