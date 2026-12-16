import Darwin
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

    private static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        if Darwin.lstat(url.path, &st) == 0 {
            return (st.st_mode & S_IFMT) == S_IFLNK
        }
        return errno == ELOOP || errno == ENOTDIR
    }

    private func openAndMigrate() {
        guard let dbURL else { return }
        let parent = dbURL.deletingLastPathComponent()
        guard !Self.isSymlink(parent), !Self.isSymlink(dbURL) else {
            NSLog("Vertical history: refused symlink storage path")
            return
        }
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            NSLog("Vertical history: could not create storage directory")
            return
        }
        var handle: OpaquePointer?
        let openStatus = sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard openStatus == SQLITE_OK, let handle else {
            Self.reportFailure("open", code: openStatus)
            if let handle { sqlite3_close(handle) }
            return
        }
        sqlite3_busy_timeout(handle, 500)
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
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        guard status == SQLITE_OK else {
            Self.reportFailure("initialize schema", code: status)
            sqlite3_close(handle)
            return
        }
        db = handle
    }

    func recordVisit(url: String, title: String, visitedAt: Double) {
        guard !url.isEmpty else { return }
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            var stmt: OpaquePointer?
            let sql = "INSERT INTO visits (url, title, visited_at) VALUES (?, ?, ?);"
            let prepared = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
            guard prepared == SQLITE_OK else {
                Self.reportFailure("prepare visit", code: prepared)
                return
            }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, url, -1, transient)
            sqlite3_bind_text(stmt, 2, title, -1, transient)
            sqlite3_bind_double(stmt, 3, visitedAt)
            let status = sqlite3_step(stmt)
            if status != SQLITE_DONE { Self.reportFailure("write visit", code: status) }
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

    func migrateLegacyHistory(_ legacy: [[String: Any]]) {
        queue.async { [weak self] in
            guard let db = self?.db else { return }
            let begun = sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)
            guard begun == SQLITE_OK else {
                Self.reportFailure("begin legacy migration", code: begun)
                return
            }
            var committed = false
            defer {
                if !committed { sqlite3_exec(db, "ROLLBACK;", nil, nil, nil) }
            }
            var countStmt: OpaquePointer?
            let countPrepared = sqlite3_prepare_v2(db, """
                SELECT EXISTS(SELECT 1 FROM visits), user_version FROM pragma_user_version;
                """, -1, &countStmt, nil)
            guard countPrepared == SQLITE_OK else {
                Self.reportFailure("check legacy migration", code: countPrepared)
                return
            }
            let countStatus = sqlite3_step(countStmt)
            let empty = sqlite3_column_int(countStmt, 0) == 0
            let version = sqlite3_column_int(countStmt, 1)
            sqlite3_finalize(countStmt)
            guard countStatus == SQLITE_ROW else {
                Self.reportFailure("read legacy migration state", code: countStatus)
                return
            }
            guard version == 0 else { return }

            if empty && !legacy.isEmpty {
                var stmt: OpaquePointer?
                let prepared = sqlite3_prepare_v2(db, "INSERT INTO visits (url, title, visited_at) VALUES (?, ?, ?);", -1, &stmt, nil)
                guard prepared == SQLITE_OK else {
                    Self.reportFailure("prepare legacy migration", code: prepared)
                    return
                }
                defer { sqlite3_finalize(stmt) }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                for row in legacy {
                    guard let url = row["url"] as? String, !url.isEmpty else { continue }
                    let title = (row["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
                    let timestamp = row["visitedAt"] as? Double ?? 0
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, url, -1, transient)
                    sqlite3_bind_text(stmt, 2, title, -1, transient)
                    sqlite3_bind_double(stmt, 3, timestamp)
                    let status = sqlite3_step(stmt)
                    guard status == SQLITE_DONE else {
                        Self.reportFailure("write legacy migration", code: status)
                        return
                    }
                }
            }
            // A subsequent user clear or retention prune must not reimport
            // an older session snapshot into an empty SQLite store.
            let marked = sqlite3_exec(db, "PRAGMA user_version = 1;", nil, nil, nil)
            guard marked == SQLITE_OK else {
                Self.reportFailure("mark legacy migration", code: marked)
                return
            }
            let status = sqlite3_exec(db, "COMMIT;", nil, nil, nil)
            committed = status == SQLITE_OK
            if !committed { Self.reportFailure("commit legacy migration", code: status) }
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
                : "SELECT id, url, title, visited_at FROM visits WHERE url LIKE ? ESCAPE '!' OR title LIKE ? ESCAPE '!' ORDER BY visited_at DESC LIMIT ? OFFSET ?;"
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
                let pattern = "%\(Self.escapeLike(trimmed))%"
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

    func searchCommandHistory(_ input: String, limit: Int = 24, offset: Int = 0,
                              completion: @escaping ([HistoryRecord]) -> Void) {
        let tokens = input.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty, tokens.count <= 8, input.utf8.count <= 256, !input.utf8.contains(0) else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        let escaped = tokens.map { Self.escapeLike($0) }
        // Bind literal domain, prefix, and substring patterns. Rank in
        // SQLite before LIMIT so older matches can beat unrelated recent visits.
        let scores = escaped.indices.map { index in
            let domain = index * 3 + 1
            let prefix = domain + 1
            let anywhere = domain + 2
            return """
            CASE
                WHEN address LIKE ?\(domain) ESCAPE '!'
                  OR address LIKE (?\(domain) || '/%') ESCAPE '!'
                  OR address LIKE (?\(domain) || '?%') ESCAPE '!'
                  OR address LIKE (?\(domain) || '#%') ESCAPE '!' THEN 200
                WHEN address LIKE ?\(prefix) ESCAPE '!' THEN 160
                WHEN title LIKE ?\(prefix) ESCAPE '!' THEN 120
                WHEN title LIKE ?\(anywhere) ESCAPE '!' THEN 80
                WHEN url LIKE ?\(anywhere) ESCAPE '!' THEN 55
                ELSE 0
            END
            """
        }
        let conditions = scores.map { "(\($0)) > 0" }.joined(separator: " AND ")
        let score = scores.map { "(\($0))" }.joined(separator: " + ")
        let sql = """
        WITH web AS (
            SELECT id, url, title, visited_at,
                CASE WHEN substr(url, instr(url, '://') + 3, 4) = 'www.'
                     THEN substr(url, instr(url, '://') + 7)
                     ELSE substr(url, instr(url, '://') + 3) END AS address
            FROM visits WHERE url LIKE 'https://%' OR url LIKE 'http://%'
        ), ranked AS (
            SELECT MAX(id) AS latest_id, MAX(\(score)) AS relevance,
                   COUNT(*) AS frequency, MAX(visited_at) AS recent
            FROM web WHERE \(conditions)
            GROUP BY url
            ORDER BY relevance DESC, frequency DESC, recent DESC, latest_id DESC
            LIMIT ? OFFSET ?
        )
        SELECT visits.id, visits.url, visits.title, visits.visited_at
        FROM ranked JOIN visits ON visits.id = ranked.latest_id
        ORDER BY ranked.relevance DESC, ranked.frequency DESC, ranked.recent DESC, ranked.latest_id DESC;
        """

        queue.async { [weak self] in
            var rows: [HistoryRecord] = []
            defer {
                let results = rows
                DispatchQueue.main.async { completion(results) }
            }
            guard let db = self?.db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                Self.reportFailure("prepare command history", code: sqlite3_errcode(db))
                return
            }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, token) in escaped.enumerated() {
                sqlite3_bind_text(statement, Int32(index * 3 + 1), token, -1, transient)
                sqlite3_bind_text(statement, Int32(index * 3 + 2), token + "%", -1, transient)
                sqlite3_bind_text(statement, Int32(index * 3 + 3), "%" + token + "%", -1, transient)
            }
            sqlite3_bind_int64(statement, Int32(escaped.count * 3 + 1), Int64(max(1, min(limit, 60))))
            sqlite3_bind_int64(statement, Int32(escaped.count * 3 + 2), Int64(max(0, offset)))
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                rows.append(HistoryRecord(
                    id: sqlite3_column_int64(statement, 0),
                    url: sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? "",
                    title: sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? "",
                    visitedAt: sqlite3_column_double(statement, 3)
                ))
                status = sqlite3_step(statement)
            }
            if status != SQLITE_DONE {
                Self.reportFailure("read command history", code: status)
                rows.removeAll()
            }
        }
    }

    private static func escapeLike(_ value: String) -> String {
        value.replacingOccurrences(of: "!", with: "!!")
            .replacingOccurrences(of: "%", with: "!%")
            .replacingOccurrences(of: "_", with: "!_")
    }

    private static func reportFailure(_ operation: String, code: Int32) {
        NSLog("Vertical history: %@ failed (SQLite %d)", operation, code)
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
