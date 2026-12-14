import Foundation

enum SearchMigrationAdapter {
    private struct Bookmark: Decodable {
        let title: String
        let url: String?
        let children: [Bookmark]?
    }

    private struct Visit: Decodable {
        let url: String
        let title: String
        let count: Int
        let last: Date
    }

    private static let bookmarkFile = "bookmarks.json"
    private static let historyFile = "history.json"

    static func discoverReadableProfiles(in support: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)) -> [MigrationDetectedProfile] {
        let root = support.appendingPathComponent("Search", isDirectory: true)
        let fm = FileManager.default
        let bookmarks = fm.isReadableFile(atPath: root.appendingPathComponent(bookmarkFile).path)
        let history = fm.isReadableFile(atPath: root.appendingPathComponent(historyFile).path)
        guard bookmarks || history else { return [] }
        return [.init(id: root.path, source: .search, browserName: "Search", profileName: "Personal",
                      path: root, hasBookmarks: bookmarks, hasHistory: history)]
    }

    static func load(from url: URL, profileName: String?) throws -> MigrationPayload {
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        guard isDirectory || [bookmarkFile, historyFile].contains(url.lastPathComponent) else {
            throw MigrationError.unsupportedFormat(url.lastPathComponent)
        }
        let decoder = JSONDecoder()
        var warnings: [String] = []
        func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
            let file = isDirectory ? url.appendingPathComponent(name) : url
            guard file.lastPathComponent == name, FileManager.default.fileExists(atPath: file.path) else { return nil }
            do {
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= MigrationSanitizer.maxJSONFileBytes else { throw MigrationError.fileTooLarge }
                return try decoder.decode(type, from: Data(contentsOf: file))
            } catch {
                warnings.append(tr("Could not read %@.", name))
                return nil
            }
        }

        let bookmarks = read(bookmarkFile, as: [Bookmark].self)
        let visits = read(historyFile, as: [Visit].self)
        guard bookmarks != nil || visits != nil else { throw MigrationError.corruptData(url.lastPathComponent) }
        var skipped = 0
        var remaining = MigrationSanitizer.maxNodes
        var truncated = false
        func convert(_ nodes: [Bookmark], depth: Int) -> [NormalizedBookmarkNode] {
            var converted: [NormalizedBookmarkNode] = []
            for node in nodes {
                guard remaining > 0, depth < MigrationSanitizer.maxDepth else {
                    truncated = true
                    break
                }
                remaining -= 1
                if let children = node.children {
                    let title = MigrationSanitizer.cleanTitle(node.title, fallback: tr("Folder"))
                    converted.append(.folder(title: title, children: convert(children, depth: depth + 1), dateAdded: nil))
                } else if let url = node.url.flatMap(MigrationSanitizer.sanitizeURL) {
                    converted.append(.bookmark(title: MigrationSanitizer.cleanTitle(node.title, fallback: url),
                                               url: url, dateAdded: nil))
                } else {
                    skipped += 1
                }
            }
            return converted
        }
        let nodes = convert(bookmarks ?? [], depth: 0)
        if truncated { warnings.append(tr("Some bookmarks exceeded the import limits.")) }
        let history = (visits ?? []).sorted { $0.last > $1.last }.lazy.compactMap { visit -> NormalizedHistoryEntry? in
            guard let url = MigrationSanitizer.sanitizeURL(visit.url), visit.count > 0 else { return nil }
            return .init(url: url, title: MigrationSanitizer.cleanTitle(visit.title, fallback: url),
                         visitedAt: MigrationSanitizer.clampDate(visit.last), visitCount: visit.count)
        }.prefix(MigrationSanitizer.maxHistoryEntries)
        return .init(source: .search, profileName: profileName, rootNodes: nodes, history: Array(history),
                     warnings: warnings, skippedUnsafeCount: skipped)
    }
}

enum HistoryCSVMigrationAdapter {
    static func load(from url: URL) throws -> MigrationPayload {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= MigrationSanitizer.maxHTMLFileBytes else { throw MigrationError.fileTooLarge }
        let rows = PasswordCSVHelper.parseCSVRows(try String(contentsOf: url, encoding: .utf8))
        guard rows.first == ["url", "title", "visited_at"] else {
            throw MigrationError.unsupportedFormat(url.lastPathComponent)
        }
        let dates = ISO8601DateFormatter()
        var skipped = 0
        let history = rows.dropFirst().compactMap { row -> NormalizedHistoryEntry? in
            guard row.count == 3, let url = MigrationSanitizer.sanitizeURL(row[0]),
                  let date = dates.date(from: row[2]) else {
                skipped += 1
                return nil
            }
            return .init(url: url, title: MigrationSanitizer.cleanTitle(row[1], fallback: url),
                         visitedAt: MigrationSanitizer.clampDate(date), visitCount: 1)
        }.sorted { $0.visitedAt > $1.visitedAt }
        let capped = Array(history.prefix(MigrationSanitizer.maxHistoryEntries))
        return .init(source: .historyCSV, profileName: nil, rootNodes: [], history: capped, warnings: [],
                     skippedUnsafeCount: skipped + history.count - capped.count)
    }
}
