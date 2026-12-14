import Foundation
import SQLite3

struct HistoryRecord: Identifiable, Equatable {
    let id: Int64
    let url: String
    let title: String
    let visitedAt: Double
}

final class HistoryStore {
    private let queue = DispatchQueue(label: "com.vertical.history.sqlite", qos: .utility)
    private var db: OpaquePointer?
    private let dbURL: URL?

    init(directory: URL?) {
        self.dbURL = directory?.appendingPathComponent("history.sqlite")
        queue.async { [weak self] in
            self?.openAndMigrate()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func openAndMigrate() {
        guard let dbURL else { return }
        try? FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            return
        }
        sqlite3_busy_timeout(handle, 500)
        db = handle
        let sql = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS visits (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            url TEXT NOT NULL,
            title TEXT NOT NULL,
            visited_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_visits_time ON visits(visited_at DESC);
        CREATE INDEX IF NOT EXISTS idx_visits_url ON visits(url);
        """
        sqlite3_exec(handle, sql, nil, nil, nil)
    }

    func recordVisit(url: String, title: String, visitedAt: Double) {
        guard !url.isEmpty else { return }
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            var stmt: OpaquePointer?
            let sql = "INSERT INTO visits (url, title, visited_at) VALUES (?, ?, ?);"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, url, -1, transient)
            sqlite3_bind_text(stmt, 2, title, -1, transient)
            sqlite3_bind_double(stmt, 3, visitedAt)
            sqlite3_step(stmt)
        }
    }

    func flush() {
        queue.sync {}
    }

    func updateTitle(url: String, visitedAt: Double, title: String) {
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            var statement: OpaquePointer?
            let sql = "UPDATE visits SET title = ? WHERE url = ? AND visited_at = ?;"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(statement, 1, title, -1, transient)
            sqlite3_bind_text(statement, 2, url, -1, transient)
            sqlite3_bind_double(statement, 3, visitedAt)
            sqlite3_step(statement)
        }
    }

    func seedIfEmpty(from legacy: [[String: Any]]) {
        guard !legacy.isEmpty else { return }
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            var countStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(1) FROM visits;", -1, &countStmt, nil) == SQLITE_OK else { return }
            var existing = 0
            if sqlite3_step(countStmt) == SQLITE_ROW {
                existing = Int(sqlite3_column_int64(countStmt, 0))
            }
            sqlite3_finalize(countStmt)
            guard existing == 0 else { return }
            sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT INTO visits (url, title, visited_at) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                for row in legacy {
                    guard let url = row["url"] as? String, !url.isEmpty else { continue }
                    let title = (row["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
                    let ts = row["visitedAt"] as? Double ?? 0
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, url, -1, transient)
                    sqlite3_bind_text(stmt, 2, title, -1, transient)
                    sqlite3_bind_double(stmt, 3, ts)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    func query(search: String, limit: Int = 100, offset: Int = 0, completion: @escaping ([HistoryRecord]) -> Void) {
        queue.async { [weak self] in
            guard let db = self?.db else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
            var stmt: OpaquePointer?
            let sql = trimmed.isEmpty
                ? "SELECT id, url, title, visited_at FROM visits ORDER BY visited_at DESC LIMIT ? OFFSET ?;"
                : "SELECT id, url, title, visited_at FROM visits WHERE url LIKE ? OR title LIKE ? ORDER BY visited_at DESC LIMIT ? OFFSET ?;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if trimmed.isEmpty {
                sqlite3_bind_int(stmt, 1, Int32(limit))
                sqlite3_bind_int(stmt, 2, Int32(offset))
            } else {
                let pattern = "%\(trimmed)%"
                sqlite3_bind_text(stmt, 1, pattern, -1, transient)
                sqlite3_bind_text(stmt, 2, pattern, -1, transient)
                sqlite3_bind_int(stmt, 3, Int32(limit))
                sqlite3_bind_int(stmt, 4, Int32(offset))
            }
            var rows: [HistoryRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let url = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let title = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let ts = sqlite3_column_double(stmt, 3)
                rows.append(HistoryRecord(id: id, url: url, title: title, visitedAt: ts))
            }
            DispatchQueue.main.async { completion(rows) }
        }
    }

    func deleteVisit(id: Int64, completion: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let db = self?.db else {
                DispatchQueue.main.async { completion() }
                return
            }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM visits WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            DispatchQueue.main.async { completion() }
        }
    }

    func deleteSince(msSinceEpoch: Double, completion: (() -> Void)? = nil) {
        queue.async { [weak self] in
            guard let db = self?.db else {
                DispatchQueue.main.async { completion?() }
                return
            }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM visits WHERE visited_at >= ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt, 1, msSinceEpoch)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            DispatchQueue.main.async { completion?() }
        }
    }

    func pruneOlderThan(msCutoff: Double) {
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM visits WHERE visited_at < ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt, 1, msCutoff)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }
}
