import Foundation
import SQLite3

public struct StoreError: Error, CustomStringConvertible {
    public var description: String
}

/// The database: `rows` as recorded, every minute, `quarters` rolled up from them for fast ranges, and the
/// recorder's last reading. One file in WAL mode, so the window reads while the recorder writes. Only the recorder
/// writes; the window opens it read-only.
///
/// Every write is one transaction: rows, their quarters and the reading move together, so a crash or power loss
/// leaves either all of a minute or none of it (`synchronous=FULL` with `fullfsync`).
public final class Store: @unchecked Sendable {
    /// The schema, in `PRAGMA user_version`.
    public static let version: Int32 = 1

    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(url: URL, readOnly: Bool = false) throws {
        if !readOnly {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        guard sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(db)
            db = nil
            throw StoreError(description: "\(url.path): \(message)")
        }
        sqlite3_busy_timeout(db, 5_000)
        if readOnly {
            try execute("PRAGMA query_only = ON")
        } else {
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = FULL")
            try execute("PRAGMA fullfsync = ON")
            try execute("PRAGMA checkpoint_fullfsync = ON")
            try create()
        }
    }

    deinit { sqlite3_close_v2(db) }

    /// Creates the tables, once.
    private func create() throws {
        guard try (integer("PRAGMA user_version") ?? 0) < Int64(Self.version) else { return }
        try transaction {
            // A minute (or a stretch) as recorded; `samples` and `fill` say how much the controller sampled and how
            // the rest was measured (`Row`), the peaks are its highest second, mW.
            try execute("""
                CREATE TABLE IF NOT EXISTS rows (
                    start INTEGER NOT NULL, "end" INTEGER NOT NULL, kind INTEGER NOT NULL, reason INTEGER NOT NULL,
                    battery INTEGER NOT NULL, adapter INTEGER NOT NULL, charge INTEGER NOT NULL, loss INTEGER,
                    seconds INTEGER NOT NULL, spread INTEGER NOT NULL, samples INTEGER, fill INTEGER NOT NULL,
                    peak INTEGER NOT NULL, peak_battery INTEGER NOT NULL, peak_adapter INTEGER NOT NULL,
                    PRIMARY KEY (start, kind)
                ) STRICT, WITHOUT ROWID
                """)
            try execute("""
                CREATE TABLE IF NOT EXISTS quarters (
                    q INTEGER PRIMARY KEY, battery INTEGER NOT NULL, adapter INTEGER NOT NULL, charge INTEGER NOT NULL,
                    loss INTEGER NOT NULL, loss_seconds INTEGER NOT NULL, estimated INTEGER NOT NULL,
                    measured_seconds INTEGER NOT NULL, gap_seconds INTEGER NOT NULL, spread INTEGER NOT NULL,
                    peak INTEGER NOT NULL, peak_battery INTEGER NOT NULL, peak_adapter INTEGER NOT NULL
                ) STRICT
                """)
            try execute("CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value BLOB NOT NULL) STRICT")
            try execute("PRAGMA user_version = \(Self.version)")
        }
    }

    // MARK: Writing (the recorder)

    /// Records `rows` and the `reading` they end at, and the sensor's `calibration` as it stands, in one transaction.
    public func record(_ rows: [Row], reading: Reading, now: Int64, calibration: Calibration? = nil) throws {
        try transaction {
            let insert = try prepare("""
                INSERT OR IGNORE INTO rows (start, "end", kind, reason, battery, adapter, charge, loss, seconds, spread,
                                            samples, fill, peak, peak_battery, peak_adapter)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            defer { sqlite3_finalize(insert) }
            var inserted: [Row] = []                                // a row recorded before counts once
            for row in rows {
                sqlite3_reset(insert)
                bind(insert, [row.start, row.end, Int64(row.kind.rawValue), Int64(row.reason.rawValue), row.battery,
                              row.adapter, row.charge, row.loss, row.seconds, row.spread ? 1 : 0, row.samples,
                              Int64(row.fill.rawValue), row.peak, row.peakBattery, row.peakAdapter])
                try step(insert)
                if sqlite3_changes(db) > 0 { inserted.append(row) }
            }
            let upsert = try prepare("""
                INSERT INTO quarters (q, battery, adapter, charge, loss, loss_seconds, estimated, measured_seconds,
                                      gap_seconds, spread, peak, peak_battery, peak_adapter)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (q) DO UPDATE SET
                    battery = battery + excluded.battery, adapter = adapter + excluded.adapter,
                    charge = charge + excluded.charge, loss = loss + excluded.loss,
                    loss_seconds = loss_seconds + excluded.loss_seconds, estimated = estimated + excluded.estimated,
                    measured_seconds = measured_seconds + excluded.measured_seconds,
                    gap_seconds = gap_seconds + excluded.gap_seconds, spread = max(spread, excluded.spread),
                    peak = max(peak, excluded.peak), peak_battery = max(peak_battery, excluded.peak_battery),
                    peak_adapter = max(peak_adapter, excluded.peak_adapter)
                """)
            defer { sqlite3_finalize(upsert) }
            for q in Quarter.rollUp(inserted) {
                sqlite3_reset(upsert)
                bind(upsert, [q.index, q.battery, q.adapter, q.charge, q.loss, q.lossSeconds, q.estimated,
                              q.measuredSeconds, q.gapSeconds, q.spread ? 1 : 0, q.peak, q.peakBattery, q.peakAdapter])
                try step(upsert)
            }
            try setState("reading", try JSONEncoder().encode(reading))
            if let calibration { try setState("calibration", try JSONEncoder().encode(calibration)) }
        }
    }

    /// Forgets the last reading, so the next one starts afresh (after Delete All Data, or a reset counter).
    public func setReading(_ reading: Reading?) throws {
        if let reading {
            try setState("reading", try JSONEncoder().encode(reading))
        } else {
            try execute("DELETE FROM state WHERE key = 'reading'")
        }
    }

    /// Deletes everything recorded.
    public func deleteAll() throws {
        try transaction {
            try execute("DELETE FROM rows")
            try execute("DELETE FROM quarters")
            try execute("DELETE FROM state")
        }
        try execute("VACUUM")
    }

    // MARK: Reading (both)

    public func reading() throws -> Reading? {
        try state("reading")
    }

    /// How the SMC's sensors read against the power controller, as the recorder last compared them.
    public func calibration() throws -> Calibration? {
        try state("calibration")
    }

    private func state<Value: Decodable>(_ key: String) throws -> Value? {
        let statement = try prepare("SELECT value FROM state WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    /// The quarters starting in `from..<to` (epoch seconds), in order.
    public func quarters(from: Int64, to: Int64) throws -> [Quarter] {
        let statement = try prepare("""
            SELECT q, battery, adapter, charge, loss, loss_seconds, estimated, measured_seconds, gap_seconds, spread,
                   peak, peak_battery, peak_adapter
            FROM quarters WHERE q >= ? AND q < ? ORDER BY q
            """)
        defer { sqlite3_finalize(statement) }
        bind(statement, [floorDiv(from, Quarter.length), floorDiv(to + Quarter.length - 1, Quarter.length)])
        var result: [Quarter] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func c(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
            var q = Quarter(index: c(0))
            q.battery = c(1); q.adapter = c(2); q.charge = c(3); q.loss = c(4); q.lossSeconds = c(5)
            q.estimated = c(6); q.measuredSeconds = c(7); q.gapSeconds = c(8); q.spread = c(9) != 0
            q.peak = c(10); q.peakBattery = c(11); q.peakAdapter = c(12)
            result.append(q)
        }
        return result
    }

    /// The rows ending after `since`, in order.
    public func rows(since: Int64) throws -> [Row] {
        let statement = try prepare("""
            SELECT start, "end", kind, reason, battery, adapter, charge, loss, seconds, spread, samples, fill,
                   peak, peak_battery, peak_adapter
            FROM rows WHERE "end" > ? ORDER BY start, kind
            """)
        defer { sqlite3_finalize(statement) }
        bind(statement, [since])
        var result: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func c(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
            result.append(Row(start: c(0), end: c(1), kind: Kind(rawValue: Int(c(2))) ?? .gap,
                              reason: Reason(rawValue: Int(c(3))) ?? .none, battery: c(4), adapter: c(5), charge: c(6),
                              loss: sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : c(7), seconds: c(8),
                              spread: c(9) != 0,
                              samples: sqlite3_column_type(statement, 10) == SQLITE_NULL ? nil : c(10),
                              fill: Fill(rawValue: Int(c(11))) ?? .none,
                              peak: c(12), peakBattery: c(13), peakAdapter: c(14)))
        }
        return result
    }

    /// Everything recorded, summed in SQLite: one row back however long the history.
    public func total() throws -> Quarter {
        let statement = try prepare("""
            SELECT coalesce(sum(battery), 0), coalesce(sum(adapter), 0), coalesce(sum(charge), 0),
                   coalesce(sum(loss), 0), coalesce(sum(loss_seconds), 0), coalesce(sum(estimated), 0),
                   coalesce(sum(measured_seconds), 0), coalesce(sum(gap_seconds), 0), coalesce(max(spread), 0),
                   coalesce(max(peak), 0), coalesce(max(peak_battery), 0), coalesce(max(peak_adapter), 0)
            FROM quarters
            """)
        defer { sqlite3_finalize(statement) }
        var q = Quarter(index: 0)
        guard sqlite3_step(statement) == SQLITE_ROW else { return q }
        func c(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        q.battery = c(0); q.adapter = c(1); q.charge = c(2); q.loss = c(3); q.lossSeconds = c(4)
        q.estimated = c(5); q.measuredSeconds = c(6); q.gapSeconds = c(7); q.spread = c(8) != 0
        q.peak = c(9); q.peakBattery = c(10); q.peakAdapter = c(11)
        return q
    }

    /// The first and last recorded quarter's start, epoch seconds.
    public func extent() throws -> (first: Int64, last: Int64)? {
        let statement = try prepare("SELECT min(q), max(q) FROM quarters")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return (sqlite3_column_int64(statement, 0) * Quarter.length, sqlite3_column_int64(statement, 1) * Quarter.length)
    }

    // MARK: SQLite

    private func setState(_ key: String, _ value: Data) throws {
        let statement = try prepare("INSERT OR REPLACE INTO state (key, value) VALUES (?, ?)")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, transient)
        _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(value.count), transient) }
        try step(statement)
    }

    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func transaction(_ body: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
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
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func integer(_ sql: String) throws -> Int64? {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int64(statement, 0) : nil
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        return statement
    }

    private func bind(_ statement: OpaquePointer?, _ values: [Int64?]) {
        for (index, value) in values.enumerated() {
            if let value {
                sqlite3_bind_int64(statement, Int32(index + 1), value)
            } else {
                sqlite3_bind_null(statement, Int32(index + 1))
            }
        }
    }

    private func step(_ statement: OpaquePointer?) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }

    private func failure() -> StoreError {
        StoreError(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database")
    }
}

/// Division rounding towards −∞, for negative offsets.
@inline(__always) func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}
