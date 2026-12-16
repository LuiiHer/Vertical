import Darwin
import Foundation

/// The document owns UI state only. Cookies and site storage stay in WebKit.
struct SessionStore {
    static let version = 1
    let file: URL

    func read() throws -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        try Self.restrictExistingFile(file)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        guard var document = raw as? [String: Any],
              document["config"] is [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        let version = document["version"] as? Int ?? 0
        guard version == 0 || version == Self.version else { throw CocoaError(.fileReadUnsupportedScheme) }
        // Unversioned builds already used the same config and tab keys.
        document["version"] = Self.version
        document["downloads"] = Self.durableDownloads(document["downloads"])
        document["history"] = document["history"] ?? []
        return document
    }

    func write(_ document: [String: Any]) throws {
        var versioned = document
        versioned["version"] = Self.version
        versioned["downloads"] = Self.durableDownloads(document["downloads"])
        let data = try JSONSerialization.data(withJSONObject: versioned)
        let directory = file.deletingLastPathComponent()
        try QAIsolationGuard.rejectSymlink(at: directory)
        try QAIsolationGuard.rejectSymlink(at: file)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try QAIsolationGuard.writeRestrictedAtomic(data: data, to: file)
    }

    static let writerQueue = DispatchQueue(label: "com.vertical.sessionPersist", qos: .utility)
    // The queue owns the last successful write. Keep only one document in memory.
    private static var lastWrite: (file: URL, data: Data)?

    func writeIfChanged(_ document: [String: Any]) throws {
        dispatchPrecondition(condition: .onQueue(Self.writerQueue))
        var versioned = document
        versioned["version"] = Self.version
        versioned["downloads"] = Self.durableDownloads(document["downloads"])
        let data = try JSONSerialization.data(withJSONObject: versioned, options: [.sortedKeys])
        if let last = Self.lastWrite, last.file == file, last.data == data,
           FileManager.default.fileExists(atPath: file.path) { return }
        let directory = file.deletingLastPathComponent()
        try QAIsolationGuard.rejectSymlink(at: directory)
        try QAIsolationGuard.rejectSymlink(at: file)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try QAIsolationGuard.writeRestrictedAtomic(data: data, to: file)
        Self.lastWrite = (file, data)
    }

    private static func durableDownloads(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]] ?? []).map { item in
            var record = item
            // Signed URLs can carry secrets in the path as well as the query.
            // Retry URLs and resume data belong to the current process only.
            record.removeValue(forKey: "url")
            record.removeValue(forKey: "errorMessage")
            record["canRetry"] = false
            record["canResume"] = false
            return record
        }
    }

    fileprivate static func restrictExistingFile(_ url: URL) throws {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { Darwin.close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    static func durableURL(_ raw: String) -> String {
        if raw.hasPrefix("data:") || (!raw.contains("?") && !raw.contains("#") && !raw.contains("@")) {
            return raw
        }
        guard var url = URLComponents(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return raw }
        let secrets: Set<String> = ["token", "access_token", "refresh_token", "id_token",
                                    "password", "passwd", "code", "session_token", "oauth_token"]
        url.user = nil
        url.password = nil
        if let items = url.queryItems { url.queryItems = items.filter { !secrets.contains($0.name.lowercased()) } }
        if let fragment = url.fragment, let items = URLComponents(string: "?" + fragment)?.queryItems,
           items.contains(where: { secrets.contains($0.name.lowercased()) }) { url.fragment = nil }
        return url.string ?? raw
    }
}

/// Dirty-exit marker and pre-restore session preservation.
/// Adapted from Vane (`Crash.swift`, MIT License, Copyright (c) 2026 Nuh Naci Kusculu,
/// pinned at `notnaki/vane` commit `60513013950aa7a16047cab225c57a802c14d440`).
enum CrashRecovery {
    private static let markerName = "running"
    private static let sessionName = "session.json"
    private static let backupName = "session.recovery.json"

    @discardableResult
    static func begin(in directory: URL) -> Bool {
        let fm = FileManager.default
        let marker = directory.appendingPathComponent(markerName)
        guard (try? QAIsolationGuard.rejectSymlink(at: directory)) != nil,
              (try? QAIsolationGuard.rejectSymlink(at: marker)) != nil else {
            return false
        }
        let didCrash = fm.fileExists(atPath: marker.path)
        let backup = SessionStore(file: directory.appendingPathComponent(backupName))
        if didCrash {
            let session = SessionStore(file: directory.appendingPathComponent(sessionName))
            if let document = try? session.read() { try? backup.write(document) }
        } else if fm.fileExists(atPath: backup.file.path) {
            // Migrate older recovery documents too. Preserve unreadable or
            // newer formats as-is under restricted permissions.
            if let document = try? backup.read() { try? backup.write(document) }
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try QAIsolationGuard.writeRestrictedAtomic(data: Data(), to: marker)
        } catch {
            NSLog("Vertical: could not write crash marker: %@", error.localizedDescription)
        }
        return didCrash
    }

    static func markClean(in directory: URL) {
        let marker = directory.appendingPathComponent(markerName)
        guard (try? QAIsolationGuard.rejectSymlink(at: directory)) != nil,
              (try? QAIsolationGuard.rejectSymlink(at: marker)) != nil else {
            return
        }
        try? FileManager.default.removeItem(at: marker)
    }
}

struct PersistenceQA {
    let writing: Bool
    let directory: URL
    let identifier: UUID
    let site: URL

    static func parse(_ args: [String]) -> Self? {
        guard let action = args.firstIndex(of: "--qa-persistence"), args.count > action + 4,
              ["write", "read"].contains(args[action + 1]),
              let identifier = UUID(uuidString: args[action + 3]),
              let site = URL(string: args[action + 4]), site.scheme == "http", site.host == "127.0.0.1" else { return nil }
        return Self(writing: args[action + 1] == "write",
                    directory: URL(fileURLWithPath: args[action + 2], isDirectory: true),
                    identifier: identifier, site: site)
    }
}
