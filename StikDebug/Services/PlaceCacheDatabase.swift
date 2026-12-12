import Foundation
import SQLite3

struct PlaceCachePolicy: Equatable, Sendable {
    static let limitKey = "RouteLocation.placeCacheMB"
    static let intervalKey = "RouteLocation.placeRefreshDays"
    static let limits = [10, 25, 50, 100, 250, 0]
    static let intervals = [30, 90, 180, 365, 0]

    let megabytes: Int
    let days: Int

    init(defaults: UserDefaults = .standard) {
        let limit = defaults.object(forKey: Self.limitKey) as? Int ?? 0
        let interval = defaults.object(forKey: Self.intervalKey) as? Int ?? 0
        megabytes = Self.limits.contains(limit) ? limit : 0
        days = Self.intervals.contains(interval) ? interval : 0
    }

    func needsRefresh(_ date: Date, now: Date) -> Bool {
        days > 0 && now.timeIntervalSince(date) >= Double(days) * 86_400
    }
}

struct PlaceCacheStats: Sendable {
    let bytes: Int
    let count: Int
    let removable: Int
    let estimatedBytes: Int
}

// All operations, including migration, run synchronously inside PlaceInfoResolver.
final class PlaceCacheDatabase {
    enum Failure: Error { case storage }
    private let db: OpaquePointer
    private let pageSize: Int
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var limit = 0
    var favorites = Set<String>()

    init(directory: URL, maxBytes: Int, protectedKeys: Set<String> = []) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("places.sqlite")
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.storage
        }
        db = handle
        pageSize = 4096
        favorites = protectedKeys
        try run("PRAGMA page_size=4096")
        try run("PRAGMA auto_vacuum=FULL")
        try run("PRAGMA secure_delete=ON")
        try run("CREATE TABLE IF NOT EXISTS places (id TEXT PRIMARY KEY, payload BLOB NOT NULL, used REAL NOT NULL, refresh INTEGER NOT NULL DEFAULT 0)")
        try run("CREATE INDEX IF NOT EXISTS last_used ON places(used)")
        try run("CREATE TABLE IF NOT EXISTS migration (done INTEGER PRIMARY KEY)")
        var file = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
        try files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)

        let legacy = directory.appendingPathComponent("place-info.json")
        if files.fileExists(atPath: legacy.path) {
            if try number("SELECT count(*) FROM migration") == 0 {
                let records = try JSONDecoder().decode([String: PlaceInfo].self, from: Data(contentsOf: legacy))
                try transaction {
                    for (key, value) in records where value.coordinate.isValid {
                        try insert(value, key: key, now: value.resolvedAt)
                    }
                    try run("INSERT INTO migration VALUES(1)")
                }
            }
            // Never reimport an old file after a committed migration or user cleanup.
            try files.removeItem(at: legacy)
        }
        try setLimit(maxBytes)
    }

    deinit { sqlite3_close(db) }

    private func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func statement<T>(_ sql: String, key: String? = nil, _ body: (OpaquePointer) throws -> T) throws -> T {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else { throw Failure.storage }
        defer { sqlite3_finalize(pointer) }
        if let key {
            guard sqlite3_bind_text(pointer, 1, key, -1, transient) == SQLITE_OK else { throw Failure.storage }
        }
        return try body(pointer)
    }

    private func number(_ sql: String) throws -> Int {
        try statement(sql) { query in
            guard sqlite3_step(query) == SQLITE_ROW else { throw Failure.storage }
            return Int(sqlite3_column_int64(query, 0))
        }
    }

    private func done(_ query: OpaquePointer) throws {
        guard sqlite3_step(query) == SQLITE_DONE else { throw Failure.storage }
    }

    func lookup(_ key: String, now: Date) throws -> (value: PlaceInfo, refresh: Bool)? {
        let row: (PlaceInfo, Bool, Double)? = try statement("SELECT payload, refresh, used FROM places WHERE id=?", key: key) { query in
            let code = sqlite3_step(query)
            if code == SQLITE_DONE { return nil }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(query, 0) else { throw Failure.storage }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
            return (try JSONDecoder().decode(PlaceInfo.self, from: data),
                    sqlite3_column_int(query, 1) != 0, sqlite3_column_double(query, 2))
        }
        guard let row else { return nil }
        if now.timeIntervalSince1970 - row.2 >= 60 {
            try? statement("UPDATE places SET used=?2 WHERE id=?1", key: key) { query in
                sqlite3_bind_double(query, 2, now.timeIntervalSince1970)
                try done(query)
            }
        }
        return (row.0, row.1)
    }

    private func insert(_ value: PlaceInfo, key: String, now: Date) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= Int32.max else { throw Failure.storage }
        try statement("INSERT OR REPLACE INTO places(id,payload,used) VALUES(?,?,?)", key: key) { query in
            let result = data.withUnsafeBytes { raw in
                sqlite3_bind_blob(query, 2, raw.baseAddress, Int32(raw.count), transient)
            }
            guard result == SQLITE_OK, sqlite3_bind_double(query, 3, now.timeIntervalSince1970) == SQLITE_OK else { throw Failure.storage }
            try done(query)
        }
    }

    func put(_ value: PlaceInfo, key: String, now: Date) throws {
        try transaction {
            try insert(value, key: key, now: now)
            try trim(to: limit)
        }
    }

    func setLimit(_ bytes: Int) throws {
        try transaction { try trim(to: bytes) }
        limit = bytes
    }

    private func trim(to bytes: Int) throws {
        guard bytes > 0 else { return }
        // Leave headroom for the next few inserts. FULL auto-vacuum shrinks on commit.
        while try (number("PRAGMA page_count") - number("PRAGMA freelist_count")) * pageSize > bytes {
            let ids: [String] = try statement("SELECT id FROM places ORDER BY used, id") { query in
                var regular = [String]()
                var protected = [String]()
                while regular.count < 64 {
                    let code = sqlite3_step(query)
                    if code == SQLITE_DONE { break }
                    guard code == SQLITE_ROW, let text = sqlite3_column_text(query, 0) else { throw Failure.storage }
                    let key = String(cString: text)
                    if favorites.contains(key) {
                        if protected.count < 64 { protected.append(key) }
                    } else { regular.append(key) }
                }
                return regular.isEmpty ? protected : regular
            }
            guard !ids.isEmpty else { break }
            for id in ids {
                try statement("DELETE FROM places WHERE id=?", key: id) { try done($0) }
                guard sqlite3_changes(db) == 1 else { throw Failure.storage }
            }
        }
    }

    func markForRefresh() throws { try run("UPDATE places SET refresh=1") }

    func stats(before date: Date) throws -> PlaceCacheStats {
        let size = try number("PRAGMA page_count") * pageSize
        let condition = "used < \(date.timeIntervalSince1970)"
        return try PlaceCacheStats(bytes: size, count: number("SELECT count(*) FROM places"),
            removable: number("SELECT count(*) FROM places WHERE \(condition)"),
            estimatedBytes: number("SELECT coalesce(sum(length(payload)),0) FROM places WHERE \(condition)"))
    }

    func clear(before date: Date?) throws {
        if let date {
            try run("DELETE FROM places WHERE used < \(date.timeIntervalSince1970)")
        } else {
            try run("DELETE FROM places")
        }
    }
}
