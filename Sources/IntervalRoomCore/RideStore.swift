import Foundation
import SQLite3

public enum RideState: String, Codable { case recording, completed, shortened, interrupted }

public struct RideRecord: Codable, Identifiable, Equatable {
    public let id: UUID
    public let startedAt: Date
    public let source: RideSource
    public var plan: WorkoutPlan
    public let trainerModel: String?
    public let trainerFirmware: String?
    public var state: RideState
    public var elapsed: Double
    public var active: Double
}

public struct RideSample: Codable, Equatable, Identifiable {
    public var id: Int { elapsedSecond }
    public let elapsedSecond: Int
    public let activeSecond: Double?
    public let stepIndex: Int?
    public let requestedWatts: Int?
    public let acknowledgedWatts: Int?
    public let measuredWatts: Double?
    public let cadence: Double?
}

public struct RideEvent: Codable, Equatable {
    public let sequence: Int
    public let elapsed: Double
    public let kind: String
    public let detail: String
}

public struct SavedRide {
    public let record: RideRecord
    public let samples: [RideSample]
    public let events: [RideEvent]
    public let test: FTPResult?

    public var activeSamples: [RideSample] { samples.filter { $0.activeSecond != nil } }
    public var coverage: Double {
        guard !activeSamples.isEmpty else { return 0 }
        return Double(activeSamples.compactMap(\.measuredWatts).count) / Double(activeSamples.count)
    }
    public func average(step: Int? = nil) -> Double? {
        let valid = samples.filter { $0.activeSecond != nil && (step == nil || $0.stepIndex == step) }
            .compactMap(\.measuredWatts)
        return valid.isEmpty ? nil : valid.reduce(0, +) / Double(valid.count)
    }

    public func csv() -> String {
        let header = "elapsed_seconds,active_seconds,step,requested_watts,acknowledged_watts,actual_watts,cadence"
        let locale = Locale(identifier: "en_US_POSIX")
        func decimal(_ value: Double?) -> String {
            value.map { String(format: "%.3f", locale: locale, $0) } ?? ""
        }
        return ([header] + samples.sorted { $0.elapsedSecond < $1.elapsedSecond }.map { sample in
            [
                String(sample.elapsedSecond), decimal(sample.activeSecond), sample.stepIndex.map { String($0 + 1) } ?? "",
                sample.requestedWatts.map { String($0) } ?? "", sample.acknowledgedWatts.map { String($0) } ?? "",
                decimal(sample.measuredWatts), decimal(sample.cadence)
            ].joined(separator: ",")
        }).joined(separator: "\n") + "\n"
    }

    public func export(to url: URL) throws {
        try Data(csv().utf8).write(to: url, options: .atomic)
    }
}

public struct FTPSetting: Codable, Equatable {
    public let watts: Int
    public let testID: UUID?
}

public struct StoreError: LocalizedError {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public final class RideStore {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "IntervalRoom.sqlite")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public static func applicationStore() throws -> RideStore {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Interval Room", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try RideStore(path: directory.appendingPathComponent("rides.sqlite").path)
    }

    public init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let error = databaseError()
            sqlite3_close(db)
            db = nil
            throw error
        }
        do {
            try execute("PRAGMA foreign_keys = ON")
            try execute("PRAGMA journal_mode = WAL")
            try migrate()
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    deinit { sqlite3_close(db) }

    private func migrate() throws {
        let version = try statement("PRAGMA user_version") { cursor -> Int32 in
            guard sqlite3_step(cursor) == SQLITE_ROW else { throw databaseError() }
            return sqlite3_column_int(cursor, 0)
        }
        guard version <= 2 else { throw StoreError("This history requires a newer version of Interval Room.") }
        if version < 1 {
            try transaction {
                try execute("""
                    CREATE TABLE rides (id TEXT PRIMARY KEY, started REAL NOT NULL, state TEXT NOT NULL, body BLOB NOT NULL);
                    CREATE TABLE samples (ride TEXT NOT NULL REFERENCES rides(id), idx INTEGER NOT NULL, body BLOB NOT NULL, PRIMARY KEY (ride, idx));
                    CREATE TABLE events (ride TEXT NOT NULL REFERENCES rides(id), seq INTEGER NOT NULL, body BLOB NOT NULL, PRIMARY KEY (ride, seq));
                    PRAGMA user_version = 1;
                    """)
            }
        }
        if version < 2 {
            try transaction {
                try execute("""
                    CREATE TABLE tests (ride TEXT PRIMARY KEY REFERENCES rides(id), body BLOB NOT NULL, decision TEXT);
                    CREATE TABLE settings (key TEXT PRIMARY KEY, body BLOB NOT NULL);
                    PRAGMA user_version = 2;
                    """)
            }
        }
    }

    public func checkpoint(_ ride: RideRecord, samples: [RideSample], events: [RideEvent], test: FTPResult?) throws {
        try queue.sync {
            try transaction {
                let id = ride.id.uuidString
                try statement("""
                    INSERT INTO rides (id,started,state,body) VALUES (?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET state=excluded.state,body=excluded.body
                    WHERE rides.state='recording'
                    """) { cursor in
                    try bind(id, at: 1, to: cursor)
                    sqlite3_bind_double(cursor, 2, ride.startedAt.timeIntervalSince1970)
                    try bind(ride.state.rawValue, at: 3, to: cursor)
                    try bind(ride, at: 4, to: cursor)
                    try done(cursor)
                }
                try insert(samples, id: id, key: \.elapsedSecond,
                           sql: "INSERT OR IGNORE INTO samples (ride,idx,body) VALUES (?,?,?)")
                try insert(events, id: id, key: \.sequence,
                           sql: "INSERT OR IGNORE INTO events (ride,seq,body) VALUES (?,?,?)")
                if let test {
                    try statement("INSERT OR IGNORE INTO tests (ride,body) VALUES (?,?)") { cursor in
                        try bind(id, at: 1, to: cursor)
                        try bind(test, at: 2, to: cursor)
                        try done(cursor)
                    }
                }
            }
        }
    }

    public func recover() throws {
        try queue.sync {
            try transaction {
                let rides = try rows(RideRecord.self, "SELECT body FROM rides WHERE state='recording'")
                for var ride in rides {
                    ride.state = .interrupted
                    try statement("UPDATE rides SET state='interrupted',body=? WHERE id=?") { cursor in
                        try bind(ride, at: 1, to: cursor)
                        try bind(ride.id.uuidString, at: 2, to: cursor)
                        try done(cursor)
                    }
                    if let configuration = ride.plan.test {
                        let invalid = FTPScorer.evaluate(configuration: configuration, start: nil, end: nil,
                                                         power: [], interruption: "The app closed during this test.")
                        try statement("INSERT OR IGNORE INTO tests (ride,body) VALUES (?,?)") { cursor in
                            try bind(ride.id.uuidString, at: 1, to: cursor)
                            try bind(invalid, at: 2, to: cursor)
                            try done(cursor)
                        }
                    }
                }
            }
        }
    }

    public func history() throws -> [RideRecord] {
        try queue.sync {
            try rows(RideRecord.self, "SELECT body FROM rides WHERE state!='recording' ORDER BY started DESC, id")
        }
    }

    public func ride(_ id: UUID) throws -> SavedRide? {
        try queue.sync {
            let key = id.uuidString
            guard let head = try rows(RideRecord.self, "SELECT body FROM rides WHERE id=?", key).first else { return nil }
            let samples = try rows(RideSample.self, "SELECT body FROM samples WHERE ride=? ORDER BY idx", key)
            let events = try rows(RideEvent.self, "SELECT body FROM events WHERE ride=? ORDER BY seq", key)
            let test = try rows(FTPResult.self, "SELECT body FROM tests WHERE ride=?", key).first
            return SavedRide(record: head, samples: samples, events: events, test: test)
        }
    }

    public func ftp() throws -> FTPSetting? {
        try queue.sync { try rows(FTPSetting.self, "SELECT body FROM settings WHERE key='ftp'").first }
    }

    public func setManualFTP(_ watts: Int?) throws {
        try queue.sync {
            if let watts {
                guard (1...32767).contains(watts) else { throw StoreError("Enter positive whole watts.") }
                try save(FTPSetting(watts: watts, testID: nil))
            } else {
                try execute("DELETE FROM settings WHERE key='ftp'")
            }
        }
    }

    @discardableResult
    public func decideFTP(for id: UUID, accept: Bool) throws -> Bool {
        try queue.sync {
            try transaction {
                let key = id.uuidString
                guard let ride = try rows(RideRecord.self, "SELECT body FROM rides WHERE id=? AND state!='recording'", key).first,
                      ride.source == .physical,
                      let result = try rows(FTPResult.self, "SELECT body FROM tests WHERE ride=? AND decision IS NULL", key).first,
                      let estimate = result.estimate, estimate.rounded() >= 1 else { return false }
                try statement("UPDATE tests SET decision=? WHERE ride=?") { cursor in
                    try bind(accept ? "accepted" : "kept", at: 1, to: cursor)
                    try bind(key, at: 2, to: cursor)
                    try done(cursor)
                }
                if accept { try save(FTPSetting(watts: Int(estimate.rounded()), testID: id)) }
                return true
            }
        }
    }

    public func ftpDecision(for id: UUID) throws -> String? {
        try queue.sync {
            try statement("SELECT decision FROM tests WHERE ride=?") { cursor in
                try bind(id.uuidString, at: 1, to: cursor)
                switch sqlite3_step(cursor) {
                case SQLITE_ROW: return sqlite3_column_text(cursor, 0).map { String(cString: $0) }
                case SQLITE_DONE: return nil
                default: throw databaseError()
                }
            }
        }
    }

    private func save(_ setting: FTPSetting) throws {
        try statement("INSERT OR REPLACE INTO settings (key,body) VALUES ('ftp',?)") { cursor in
            try bind(setting, at: 1, to: cursor)
            try done(cursor)
        }
    }

    private func insert<T: Encodable>(_ entries: [T], id: String, key: KeyPath<T, Int>, sql: String) throws {
        guard !entries.isEmpty else { return }
        try statement(sql) { cursor in
            for entry in entries {
                try bind(id, at: 1, to: cursor)
                sqlite3_bind_int64(cursor, 2, Int64(entry[keyPath: key]))
                try bind(entry, at: 3, to: cursor)
                try done(cursor)
                sqlite3_reset(cursor)
                sqlite3_clear_bindings(cursor)
            }
        }
    }

    private func rows<T: Decodable>(_ type: T.Type, _ sql: String, _ key: String? = nil) throws -> [T] {
        try statement(sql) { cursor in
            if let key { try bind(key, at: 1, to: cursor) }
            var result: [T] = []
            while true {
                switch sqlite3_step(cursor) {
                case SQLITE_ROW:
                    guard let bytes = sqlite3_column_blob(cursor, 0) else { throw StoreError("Missing history row.") }
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(cursor, 0)))
                    result.append(try decoder.decode(type, from: data))
                case SQLITE_DONE: return result
                default: throw databaseError()
                }
            }
        }
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw databaseError() }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var cursor: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &cursor, nil) == SQLITE_OK, let cursor else {
            throw databaseError()
        }
        defer { sqlite3_finalize(cursor) }
        return try body(cursor)
    }

    private func bind(_ value: String, at index: Int32, to cursor: OpaquePointer) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(cursor, index, value, -1, transient) == SQLITE_OK else { throw databaseError() }
    }

    private func bind<T: Encodable>(_ value: T, at index: Int32, to cursor: OpaquePointer) throws {
        let data = try encoder.encode(value)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let result = data.withUnsafeBytes { sqlite3_bind_blob(cursor, index, $0.baseAddress, Int32($0.count), transient) }
        guard result == SQLITE_OK else { throw databaseError() }
    }

    private func done(_ cursor: OpaquePointer) throws {
        guard sqlite3_step(cursor) == SQLITE_DONE else { throw databaseError() }
    }

    private func databaseError() -> StoreError {
        StoreError(sqlite3_errmsg(db).map { String(cString: $0) } ?? "SQLite unavailable.")
    }
}
