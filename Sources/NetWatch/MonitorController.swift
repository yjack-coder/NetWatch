import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class MonitorController: ObservableObject {
    @Published private(set) var status: ConnectionStatus = .checking
    @Published private(set) var detail = "Starting Internet monitoring…"
    @Published private(set) var latencyMS: Double?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var results: [ProbeResult] = []
    @Published private(set) var interface = "Checking network path…"
    @Published private(set) var isProbing = false
    @Published private(set) var isClearingHistory = false
    @Published private(set) var isExporting = false
    @Published private(set) var outages: [Outage] = []
    @Published private(set) var gaps: [MonitoringGap] = []
    @Published var errorMessage: String?
    @Published private(set) var storageError: String?

    let notifications = NotificationService()
    private let pathMonitor = NetworkPathMonitor()
    private let prober = InternetProber()
    private var engine = ConnectivityEngine()
    private let history = HistoryWorker()
    private var pathAvailable: Bool?
    private var pathRevision = 0
    private var timer: Timer?
    private var probeTask: Task<Void, Never>?
    private var generation = UUID()
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?
    private var suspended = false
    private var stopped = false
    private var lastCheckpoint = Date()
    private var lastCheckInstant: ContinuousClock.Instant?

    init() {
        let launchedAt = Date()
        updateHistory { try $0.beginSession(at: launchedAt); return true }
        pathMonitor.start { [weak self] available, interface in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                self.pathAvailable = available
                self.interface = interface
                self.pathRevision += 1
                self.engine.discardPendingEvidence()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause(reason: "Mac was asleep") }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
        })
        // Prevent App Nap from stretching the sampling interval, while allowing normal system sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Sample Internet connectivity every five seconds")
        startTimer()
        probeNow()
        Task { await notifications.requestPermission() }
    }

    func probeNow() {
        guard !stopped, !suspended, !isProbing, !isClearingHistory else { return }
        // A delayed timer must not join observations across an unmonitored interval.
        checkContinuity()
        isProbing = true
        let token = generation
        let path = pathAvailable
        let revision = pathRevision
        probeTask = Task { [weak self, prober] in
            let batch = await prober.check(pathAvailable: path)
            guard let self, !Task.isCancelled, self.generation == token else { return }
            // The path may have changed while the requests were in flight. Try a fresh round.
            guard self.pathRevision == revision else {
                self.isProbing = false
                self.probeTask = nil
                return
            }
            self.accept(batch)
        }
    }

    private func accept(_ batch: ProbeBatch) {
        isProbing = false
        probeTask = nil
        if checkContinuity() { return }
        lastChecked = batch.completedAt
        lastCheckInstant = .now
        latencyMS = batch.latencyMS
        results = batch.results
        let transition = engine.consume(batch)
        status = engine.status
        detail = engine.detail
        let checkpoint = batch.completedAt.timeIntervalSince(lastCheckpoint) >= 30
        if checkpoint || transition != nil { lastCheckpoint = batch.completedAt }
        updateHistory({ logger in
            logger.observed(at: batch.completedAt)
            if let transition { _ = try logger.record(transition); return true }
            if checkpoint { try logger.flush(); return true }
            return false
        }, then: { [weak self] snapshot in
            guard let self, let transition else { return }
            if transition.to == .offline { self.notifications.lost(at: transition.effectiveAt) }
            if transition.from == .offline, transition.to == .online || transition.to == .degraded,
               let recovered = snapshot.outages.first(where: { $0.recovery == transition.effectiveAt }) {
                self.notifications.restored(recovered)
            }
        })
    }

    @discardableResult
    private func checkContinuity() -> Bool {
        guard let lastChecked, let lastCheckInstant else { return false }
        let date = Date()
        let elapsed = lastCheckInstant.duration(to: .now).components
        let steadyElapsed = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        guard let reason = MonitoringContinuity.interruption(wallElapsed: date.timeIntervalSince(lastChecked), steadyElapsed: steadyElapsed) else {
            return false
        }
        let transition = engine.reset(at: date, paused: false, reason: reason)
        updateHistory { logger in
            logger.interrupt(at: lastChecked, reason: reason)
            logger.resume(at: date)
            if let transition { _ = try logger.record(transition) }
            try logger.flush()
            return true
        }
        self.lastChecked = nil
        self.lastCheckInstant = nil
        lastCheckpoint = date
        status = .checking
        detail = reason
        latencyMS = nil
        results = []
        return true
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.probeNow() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func pause(reason: String) {
        guard !suspended else { return }
        suspended = true
        timer?.invalidate()
        probeTask?.cancel()
        probeTask = nil
        generation = UUID()
        isProbing = false
        let observedUntil = lastChecked ?? Date()
        let transition = engine.reset(at: Date(), paused: true, reason: reason)
        updateHistory { logger in
            logger.interrupt(at: observedUntil, reason: reason)
            if let transition { _ = try logger.record(transition) }
            try logger.flush()
            return true
        }
        status = .paused
        detail = "Monitoring resumes when your Mac wakes."
        latencyMS = nil
    }

    private func resume() {
        guard suspended, !stopped else { return }
        suspended = false
        pathAvailable = nil // Let active probes verify the path again after wake.
        let date = Date()
        let transition = engine.reset(at: date, paused: false, reason: "Checking after wake.")
        updateHistory { logger in
            logger.resume(at: date)
            if let transition { _ = try logger.record(transition) }
            try logger.flush()
            return true
        }
        lastChecked = nil
        lastCheckInstant = nil
        lastCheckpoint = date
        status = .checking
        detail = engine.detail
        startTimer()
        probeNow()
    }

    func stop(completion: @escaping () -> Void) {
        guard !stopped else { completion(); return }
        pause(reason: "NetWatch was quit")
        stopped = true
        pathMonitor.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        updateHistory({ try $0.flush(); return true }, then: { _ in completion() })
    }

    func clearHistory() {
        guard !isClearingHistory else { return }
        isClearingHistory = true
        // Cancel an in-flight sample so cleared history cannot reappear with an earlier start.
        probeTask?.cancel()
        generation = UUID()
        isProbing = false
        let date = Date()
        let currentStatus = status
        updateHistory({ try $0.clear(at: date, currentStatus: currentStatus); return true }, then: { [weak self] _ in
            guard let self else { return }
            self.isClearingHistory = false
            self.engine.discardPendingEvidence()
            self.probeNow()
        })
    }

    func exportLog() {
        guard !isExporting else { return }
        isExporting = true
        let panel = NSSavePanel()
        panel.title = "Export NetWatch Outage History"
        panel.nameFieldStringValue = "NetWatch-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard response == .OK, let url = panel.url else { self.isExporting = false; return }
                let rows = self.outages
                let date = Date()
                Task { [weak self] in
                    let failure = await Task.detached(priority: .utility) { () -> String? in
                        // NSSavePanel grants access for this URL; release it when writing finishes.
                        defer { url.stopAccessingSecurityScopedResource() }
                        do {
                            try CSVExporter.render(outages: rows, asOf: date).write(to: url, atomically: true, encoding: .utf8)
                            return nil
                        } catch { return error.localizedDescription }
                    }.value
                    self?.isExporting = false
                    if let failure { self?.errorMessage = "Could not export history: \(failure)" }
                }
            }
        }
    }

    private func updateHistory(_ operation: @escaping (OutageLogger) throws -> Bool,
                               then: ((HistoryWorker.Snapshot) -> Void)? = nil) {
        history.submit(operation) { [weak self] snapshot in
            MainActor.assumeIsolated {
                self?.outages = snapshot.outages
                self?.gaps = snapshot.gaps
                self?.storageError = snapshot.error
                then?(snapshot)
            }
        }
    }
}
