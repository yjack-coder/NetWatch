import Foundation
import SQLite3

/// SQLite keeps updates small; WAL transactions atomically pair state changes with outages.
final class PersistentStore {
    private var database: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    struct StoreError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let failure = error()
            sqlite3_close(database)
            database = nil
            throw failure
        }
        do {
            sqlite3_busy_timeout(database, 1_000)
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=NORMAL")
            var version = 0
            try query("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
            guard version <= 1 else { throw StoreError(message: "This history was created by a newer NetWatch version.") }
            try execute("""
                CREATE TABLE IF NOT EXISTS outages (
                    id TEXT PRIMARY KEY, start REAL NOT NULL, recovery REAL, observed_until REAL, end_reason TEXT);
                CREATE TABLE IF NOT EXISTS transitions (
                    id TEXT PRIMARY KEY, from_status TEXT NOT NULL, to_status TEXT NOT NULL,
                    effective_at REAL NOT NULL, confirmed_at REAL NOT NULL, reason TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS gaps (
                    id TEXT PRIMARY KEY, start REAL NOT NULL, end REAL, reason TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value REAL NOT NULL);
                PRAGMA user_version=1;
                """)
        } catch {
            sqlite3_close(database)
            database = nil
            throw error
        }
    }

    deinit { sqlite3_close(database) }

    func loadOutages() throws -> [Outage] {
        var rows: [Outage] = []
        try query("SELECT id,start,recovery,observed_until,end_reason FROM outages ORDER BY start DESC") { statement in
            guard let id = UUID(uuidString: string(statement, 0) ?? "") else {
                throw StoreError(message: "Invalid outage record in the history database.")
            }
            rows.append(Outage(id: id, start: date(statement, 1)!, recovery: date(statement, 2),
                               observedUntil: date(statement, 3), endReason: string(statement, 4)))
        }
        return rows
    }

    func loadGaps() throws -> [MonitoringGap] {
        var rows: [MonitoringGap] = []
        try query("SELECT id,start,end,reason FROM gaps ORDER BY start DESC") { statement in
            guard let id = UUID(uuidString: string(statement, 0) ?? "") else {
                throw StoreError(message: "Invalid monitoring gap in the history database.")
            }
            rows.append(MonitoringGap(id: id, start: date(statement, 1)!, end: date(statement, 2),
                                      reason: string(statement, 3) ?? "Monitoring interrupted"))
        }
        return rows
    }

    func lastObservedAt() throws -> Date? {
        var result: Date?
        try query("SELECT value FROM metadata WHERE key='last_observed'") { result = date($0, 0) }
        return result
    }

    func save(outages: [Outage], transitions: [ConnectivityTransition], gaps: [MonitoringGap], lastObservedAt: Date?, replacingHistory: Bool = false) throws {
        try transaction {
            if replacingHistory {
                try execute("DELETE FROM outages; DELETE FROM transitions; DELETE FROM gaps; DELETE FROM metadata;")
            }
            for row in outages {
                try write("INSERT OR REPLACE INTO outages VALUES (?,?,?,?,?)", [
                    row.id.uuidString, row.start, row.recovery, row.observedUntil, row.endReason
                ])
            }
            for row in transitions {
                try write("INSERT OR IGNORE INTO transitions VALUES (?,?,?,?,?,?)", [
                    row.id.uuidString, row.from.rawValue, row.to.rawValue,
                    row.effectiveAt, row.confirmedAt, row.reason
                ])
            }
            for row in gaps {
                try write("INSERT OR REPLACE INTO gaps VALUES (?,?,?,?)", [row.id.uuidString, row.start, row.end, row.reason])
            }
            if let lastObservedAt {
                try write("INSERT OR REPLACE INTO metadata VALUES ('last_observed',?)", [lastObservedAt])
            }
        }
    }

    func clear() throws {
        try transaction { try execute("DELETE FROM outages; DELETE FROM transitions; DELETE FROM gaps; DELETE FROM metadata;") }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func query(_ sql: String, row: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            try row(statement)
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw error() }
    }

    private func write(_ sql: String, _ values: [Any?]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let column = Int32(offset + 1)
            let result: Int32
            switch value {
            case let date as Date: result = sqlite3_bind_double(statement, column, date.timeIntervalSince1970)
            case let text as String: result = sqlite3_bind_text(statement, column, text, -1, transient)
            default: result = sqlite3_bind_null(statement, column)
            }
            guard result == SQLITE_OK else { throw error() }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error() }
    }

    private func error() -> StoreError {
        StoreError(message: database.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open history database.")
    }
    private func string(_ statement: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(statement, index).map { String(cString: $0) }
    }
    private func date(_ statement: OpaquePointer, _ index: Int32) -> Date? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }
}
