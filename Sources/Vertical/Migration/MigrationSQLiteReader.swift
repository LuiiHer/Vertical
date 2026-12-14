import Foundation
import SQLite3

enum MigrationSQLiteReader {
    /// Copies a SQLite database (plus -wal and -shm if present) to an isolated temp directory and opens it strictly read-only.
    /// Never modifies the source database and handles locked or WAL-mode databases cleanly.
    static func withReadOnlySnapshot<T>(at dbURL: URL, body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dbURL.path), fm.isReadableFile(atPath: dbURL.path) else {
            throw MigrationError.unreadableFile(dbURL.lastPathComponent)
        }
        if let attrs = try? fm.attributesOfItem(atPath: dbURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > Int64(MigrationSanitizer.maxSQLiteFileBytes) {
            throw MigrationError.fileTooLarge
        }

        let tempDir = fm.temporaryDirectory.appendingPathComponent("vertical-migration-sqlite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let destDB = tempDir.appendingPathComponent(dbURL.lastPathComponent)
        do {
            try fm.copyItem(at: dbURL, to: destDB)
        } catch {
            throw MigrationError.unreadableFile(error.localizedDescription)
        }

        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: dbURL.path + suffix)
            if fm.fileExists(atPath: sidecar.path), fm.isReadableFile(atPath: sidecar.path) {
                let destSidecar = URL(fileURLWithPath: destDB.path + suffix)
                try? fm.copyItem(at: sidecar, to: destSidecar)
            }
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(destDB.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 code \(rc)"
            if let db { sqlite3_close(db) }
            throw MigrationError.corruptData(msg)
        }
        defer { sqlite3_close(handle) }

        return try body(handle)
    }

    static func columnString(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    static func columnInt64(_ stmt: OpaquePointer?, index: Int32) -> Int64 {
        sqlite3_column_int64(stmt, index)
    }

    static func columnDouble(_ stmt: OpaquePointer?, index: Int32) -> Double {
        sqlite3_column_double(stmt, index)
    }
}
