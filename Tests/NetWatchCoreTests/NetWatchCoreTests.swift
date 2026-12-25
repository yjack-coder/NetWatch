import Foundation
import XCTest
import SQLite3
@testable import NetWatchCore

final class NetWatchCoreTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    private func batch(_ seconds: Double, latencies: [Double?] = [20, 30, 40], path: Bool? = true) -> ProbeBatch {
        ProbeBatch(startedAt: origin.addingTimeInterval(seconds), completedAt: origin.addingTimeInterval(seconds + 0.1),
                   pathAvailable: path, results: latencies.enumerated().map {
            ProbeResult(endpoint: "endpoint\($0.offset)", latencyMS: $0.element, error: $0.element == nil ? "timeout" : nil)
        })
    }

    private func onlineEngine() -> ConnectivityEngine {
        var engine = ConnectivityEngine()
        _ = engine.consume(batch(0))
        _ = engine.consume(batch(5))
        return engine
    }

    func testRequiresTwoHealthyRoundsInitially() {
        var engine = ConnectivityEngine()
        XCTAssertEqual(engine.status, .checking)
        XCTAssertEqual(engine.consume(batch(0))?.to, .degraded)
        XCTAssertEqual(engine.consume(batch(5))?.to, .online)
    }

    func testSingleFailedRoundDoesNotCreateOutage() {
        var engine = onlineEngine()
        XCTAssertEqual(engine.consume(batch(10, latencies: [nil, nil, nil]))?.to, .degraded)
        XCTAssertNil(engine.consume(batch(15)))
        XCTAssertEqual(engine.consume(batch(20))?.to, .online)
    }

    func testTwoFailedRoundsBackdateOutageStart() {
        var engine = onlineEngine()
        _ = engine.consume(batch(10, latencies: [nil, nil, nil]))
        let change = engine.consume(batch(15, latencies: [nil, nil, nil]))
        XCTAssertEqual(change?.to, .offline)
        XCTAssertEqual(change?.effectiveAt, origin.addingTimeInterval(10))
        XCTAssertEqual(change?.confirmedAt, origin.addingTimeInterval(15.1))
        XCTAssertNil(engine.consume(batch(20, latencies: [nil, nil, nil])))
    }

    func testUnusablePathStillRequiresTwoChecks() {
        var engine = onlineEngine()
        XCTAssertEqual(engine.consume(batch(10, path: false))?.to, .degraded)
        XCTAssertEqual(engine.consume(batch(15, path: false))?.to, .offline)
    }

    func testOneReachableProviderMeansDegradedNotOffline() {
        var engine = onlineEngine()
        for seconds in stride(from: 10.0, through: 40, by: 5) {
            _ = engine.consume(batch(seconds, latencies: [nil, 50, nil]))
            XCTAssertEqual(engine.status, .degraded)
        }
    }

    func testSlowProviderAndMedianLatency() {
        var engine = onlineEngine()
        let slow = batch(10, latencies: [10, 20, 1_200])
        XCTAssertEqual(slow.latencyMS, 20)
        XCTAssertEqual(engine.consume(slow)?.to, .degraded)
    }

    func testRecoveryNeedsTwoConsecutiveReachableRounds() {
        var engine = onlineEngine()
        _ = engine.consume(batch(10, latencies: [nil, nil, nil]))
        _ = engine.consume(batch(15, latencies: [nil, nil, nil]))
        XCTAssertNil(engine.consume(batch(20)))
        XCTAssertEqual(engine.status, .offline)
        _ = engine.consume(batch(25, latencies: [nil, nil, nil]))
        _ = engine.consume(batch(30))
        let recovered = engine.consume(batch(35))
        XCTAssertEqual(recovered?.to, .online)
        XCTAssertEqual(recovered?.effectiveAt, origin.addingTimeInterval(30.1))
    }

    func testPartialRecoveryCanEndOutageAsDegraded() {
        var engine = onlineEngine()
        _ = engine.consume(batch(10, latencies: [nil, nil, nil]))
        _ = engine.consume(batch(15, latencies: [nil, nil, nil]))
        _ = engine.consume(batch(20, latencies: [20, nil, nil]))
        XCTAssertEqual(engine.consume(batch(25, latencies: [20, nil, nil]))?.to, .degraded)
    }

    func testResetDiscardsFailureEvidenceAcrossSleep() {
        var engine = onlineEngine()
        _ = engine.consume(batch(10, latencies: [nil, nil, nil]))
        _ = engine.reset(at: origin.addingTimeInterval(12), paused: true, reason: "Sleep")
        _ = engine.reset(at: origin.addingTimeInterval(100), paused: false, reason: "Wake")
        XCTAssertEqual(engine.consume(batch(105, latencies: [nil, nil, nil]))?.to, .degraded)
    }

    func testPersistedOutageAndRecoverySurviveReload() throws {
        let store = try temporaryStore()
        let logger = try OutageLogger(store: store)
        try logger.beginSession(at: origin)
        _ = try logger.record(transition(.online, .offline, 10))
        _ = try logger.record(transition(.offline, .online, 1_057))
        let rows = try store.loadOutages()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].duration(asOf: origin), 1_047)
        XCTAssertEqual(rows[0].recovery, origin.addingTimeInterval(1_057))
    }

    func testCrashDoesNotInventRecoveryOrCountUnobservedTime() throws {
        let store = try temporaryStore()
        let logger = try OutageLogger(store: store)
        try logger.beginSession(at: origin)
        _ = try logger.record(transition(.online, .offline, 10))
        logger.observed(at: origin.addingTimeInterval(30))
        try logger.flush()
        let restarted = try OutageLogger(store: store)
        try restarted.beginSession(at: origin.addingTimeInterval(3_600))
        XCTAssertNil(restarted.outages[0].recovery)
        XCTAssertTrue(restarted.outages[0].isInterrupted)
        XCTAssertEqual(restarted.outages[0].duration(asOf: origin.addingTimeInterval(3_600)), 20)
        XCTAssertEqual(restarted.gaps[0].start, origin.addingTimeInterval(30))
        XCTAssertEqual(restarted.gaps[0].end, origin.addingTimeInterval(3_600))
    }

    func testSleepSplitsOutageIntoObservedSegments() throws {
        let logger = try OutageLogger(store: temporaryStore())
        try logger.beginSession(at: origin)
        _ = try logger.record(transition(.online, .offline, 10))
        logger.interrupt(at: origin.addingTimeInterval(25), reason: "Sleep")
        logger.resume(at: origin.addingTimeInterval(3_600))
        _ = try logger.record(transition(.checking, .offline, 3_605))
        XCTAssertEqual(logger.outages.count, 2)
        XCTAssertTrue(logger.outages[0].isOngoing)
        XCTAssertEqual(logger.outages[1].duration(asOf: origin), 15)
    }

    func testClearDuringOutageStartsFreshSegment() throws {
        let store = try temporaryStore()
        let logger = try OutageLogger(store: store)
        _ = try logger.record(transition(.online, .offline, 10))
        try logger.clear(at: origin.addingTimeInterval(50), currentStatus: .offline)
        XCTAssertEqual(try store.loadOutages().count, 1)
        XCTAssertEqual(logger.outages[0].start, origin.addingTimeInterval(50))
        XCTAssertTrue(logger.outages[0].isOngoing)
        try logger.clear(at: origin.addingTimeInterval(60), currentStatus: .online)
        XCTAssertTrue(try store.loadOutages().isEmpty)
    }

    func testDailyTotalsClipAtMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.startOfDay(for: origin)
        let outages = [Outage(id: UUID(), start: midnight.addingTimeInterval(-60), recovery: midnight.addingTimeInterval(120)),
                       Outage(id: UUID(), start: midnight.addingTimeInterval(300), recovery: midnight.addingTimeInterval(600))]
        let stats = DailyStatistics(outages: outages, date: midnight.addingTimeInterval(1_000), calendar: calendar)
        XCTAssertEqual(stats.outages.count, 2)
        XCTAssertEqual(stats.totalDowntime, 420)
        XCTAssertEqual(stats.longestOutage, 300)
    }

    func testCSVIncludesTimezoneAndMarksUnknownRecovery() {
        let outage = Outage(id: UUID(), start: origin, observedUntil: origin.addingTimeInterval(67), endReason: "Mac was asleep")
        let csv = CSVExporter.render(outages: [outage], asOf: origin.addingTimeInterval(500), timeZone: TimeZone(secondsFromGMT: -14_400)!)
        XCTAssertTrue(csv.hasPrefix("date,outage_start,recovery_time,duration_seconds,observed_until,end_reason\r\n"))
        XCTAssertTrue(csv.contains("-04:00"))
        XCTAssertTrue(csv.contains(",\"\",\"67\","))
        XCTAssertTrue(csv.contains("Mac was asleep"))
    }

    func testCaptivePortalBodyRejected() {
        let apple = InternetProber.endpoints[0]
        XCTAssertFalse(InternetProber.validBody(Data("<html>Please sign in</html>".utf8), endpoint: apple))
        XCTAssertTrue(InternetProber.validBody(Data("<HTML><BODY>Success</BODY></HTML>".utf8), endpoint: apple))
        XCTAssertFalse(InternetProber.validBody(Data("login".utf8), endpoint: InternetProber.endpoints[1]))
    }

    func testClearingDiscardsUnconfirmedFailureTimestamp() {
        var engine = onlineEngine()
        _ = engine.consume(batch(10, latencies: [nil, nil, nil]))
        engine.discardPendingEvidence()
        XCTAssertNil(engine.consume(batch(15, latencies: [nil, nil, nil])))
        let offline = engine.consume(batch(20, latencies: [nil, nil, nil]))
        XCTAssertEqual(offline?.to, .offline)
        XCTAssertEqual(offline?.effectiveAt, origin.addingTimeInterval(15))
    }

    func testOutageEndingExactlyAtMidnightBelongsToPreviousDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.startOfDay(for: origin)
        let outage = Outage(id: UUID(), start: midnight.addingTimeInterval(-60), recovery: midnight)
        let stats = DailyStatistics(outages: [outage], date: midnight.addingTimeInterval(100), calendar: calendar)
        XCTAssertTrue(stats.outages.isEmpty)
        XCTAssertEqual(stats.totalDowntime, 0)
    }

    func testNoPathDoesNotNeedInternetRequests() async {
        let round = await InternetProber().check(pathAvailable: false)
        XCTAssertFalse(round.reachable)
        XCTAssertEqual(round.results.count, 3)
        XCTAssertTrue(round.results.allSatisfy { $0.error == "No network path" })
    }

    func testClockChangeAndSuspensionBreakObservationContinuity() {
        XCTAssertNil(MonitoringContinuity.interruption(wallElapsed: 5.1, steadyElapsed: 5))
        XCTAssertEqual(MonitoringContinuity.interruption(wallElapsed: 65, steadyElapsed: 5), "System clock changed")
        XCTAssertEqual(MonitoringContinuity.interruption(wallElapsed: -55, steadyElapsed: 5), "System clock changed")
        XCTAssertEqual(MonitoringContinuity.interruption(wallElapsed: 25, steadyElapsed: 25), "Monitoring was interrupted")
    }

    func testSuspendTransitionDoesNotInventNewObservation() throws {
        let logger = OutageLogger()
        logger.observed(at: origin.addingTimeInterval(10))
        _ = try logger.record(transition(.offline, .paused, 15))
        XCTAssertEqual(logger.lastObservedAt, origin.addingTimeInterval(10))
    }

    func testClearRollsBackWithoutLosingMemoryWhenDatabaseLocked() throws {
        let url = temporaryURL()
        let store = try PersistentStore(url: url)
        let logger = try OutageLogger(store: store)
        _ = try logger.record(transition(.online, .offline, 10))
        let originalID = logger.outages[0].id
        var lock: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &lock), SQLITE_OK)
        defer { sqlite3_close(lock) }
        XCTAssertEqual(sqlite3_exec(lock, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try logger.clear(at: origin.addingTimeInterval(50), currentStatus: .offline))
        XCTAssertEqual(logger.outages[0].id, originalID)
        XCTAssertEqual(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try store.loadOutages()[0].id, originalID)
    }

    func testFailedTransitionWriteRetriesWithoutDuplicateOutages() throws {
        let url = temporaryURL()
        let store = try PersistentStore(url: url)
        let logger = try OutageLogger(store: store)
        var lock: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &lock), SQLITE_OK)
        defer { sqlite3_close(lock) }
        XCTAssertEqual(sqlite3_exec(lock, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try logger.record(transition(.online, .offline, 10)))
        XCTAssertEqual(logger.outages.count, 1)
        XCTAssertEqual(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        _ = try logger.record(transition(.offline, .online, 100))
        try logger.flush()
        let rows = try store.loadOutages()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].duration(asOf: origin), 90)
        XCTAssertNotNil(rows[0].recovery)
    }

    func testHistoryWorkerSerializesDiskWorkAwayFromMainThread() async {
        let worker = HistoryWorker(storageURL: temporaryURL())
        let start = origin
        let offline = transition(.online, .offline, 10)
        let recovered = transition(.offline, .online, 100)
        worker.submit({ logger in
            XCTAssertFalse(Thread.isMainThread)
            try logger.beginSession(at: start)
            _ = try logger.record(offline)
            return true
        }, completion: { _ in XCTAssertTrue(Thread.isMainThread) })
        let snapshot = await withCheckedContinuation { continuation in
            worker.submit({ logger in
                _ = try logger.record(recovered)
                return true
            }, completion: { continuation.resume(returning: $0) })
        }
        XCTAssertNil(snapshot.error)
        XCTAssertEqual(snapshot.outages.count, 1)
        XCTAssertEqual(snapshot.outages[0].duration(asOf: start), 90)
    }

    func testHistoryWorkerReportsStorageFailureWithoutCrashing() async throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Not a SQLite database".utf8).write(to: url)
        let worker = HistoryWorker(storageURL: url)
        let offline = transition(.online, .offline, 10)
        let snapshot = await withCheckedContinuation { continuation in
            worker.submit({ logger in _ = try logger.record(offline); return true }, completion: { continuation.resume(returning: $0) })
        }
        XCTAssertNotNil(snapshot.error)
        XCTAssertEqual(snapshot.outages.count, 1)
        XCTAssertEqual(try Data(contentsOf: url), Data("Not a SQLite database".utf8))
    }

    func testLiveInternetEndpointsWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["NETWATCH_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set NETWATCH_LIVE_TESTS=1 for the live Internet smoke test.")
        }
        let batch = await InternetProber().check(pathAvailable: nil)
        for result in batch.results {
            print("LIVE \(result.endpoint): \(result.latencyMS.map { "\(Int($0)) ms" } ?? result.error ?? "unknown")")
        }
        XCTAssertTrue(batch.healthy, batch.summary)
    }

    private func transition(_ from: ConnectionStatus, _ to: ConnectionStatus, _ seconds: Double) -> ConnectivityTransition {
        ConnectivityTransition(from: from, to: to, effectiveAt: origin.addingTimeInterval(seconds),
                               confirmedAt: origin.addingTimeInterval(seconds + 5), reason: "Test")
    }

    private func temporaryStore() throws -> PersistentStore {
        try PersistentStore(url: temporaryURL())
    }

    private func temporaryURL() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NetWatchTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("history.sqlite")
    }
}
