import Foundation
import SQLite3

// MARK: - Universal Netscape Bookmarks HTML Adapter

enum HTMLBookmarksAdapter {
    static func parse(fileURL: URL) throws -> MigrationPayload {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path), fm.isReadableFile(atPath: fileURL.path) else {
            throw MigrationError.unreadableFile(fileURL.lastPathComponent)
        }
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > Int64(MigrationSanitizer.maxHTMLFileBytes) {
            throw MigrationError.fileTooLarge
        }
        let data = try Data(contentsOf: fileURL)
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw MigrationError.corruptData("UTF-8 / Latin-1 decoding failed")
        }
        return try parse(htmlString: html)
    }

    static func parse(htmlString: String) throws -> MigrationPayload {
        let lowerCheck = htmlString.lowercased()
        guard lowerCheck.contains("<dl") || lowerCheck.contains("<a ") || lowerCheck.contains("netscape-bookmark-file") else {
            throw MigrationError.unsupportedFormat("Not a Netscape Bookmarks HTML file")
        }

        struct Frame {
            var title: String
            var dateAdded: Date?
            var children: [NormalizedBookmarkNode] = []
        }

        var stack: [Frame] = [Frame(title: "__ROOT__", dateAdded: nil)]
        var pendingFolder: (title: String, dateAdded: Date?)?
        var totalNodes = 0
        var skippedUnsafe = 0
        var warnings: [String] = []
        var depthTruncated = false

        // Tokenize tags and text segments sequentially without regex backtracking risks
        var cursor = htmlString.startIndex
        let end = htmlString.endIndex

        func appendNode(_ node: NormalizedBookmarkNode) {
            guard totalNodes < MigrationSanitizer.maxNodes else { return }
            totalNodes += 1
            let idx = stack.count - 1
            stack[idx].children.append(node)
        }

        while cursor < end && totalNodes < MigrationSanitizer.maxNodes {
            guard let lt = htmlString[cursor...].firstIndex(of: "<") else { break }
            guard let gt = htmlString[lt...].firstIndex(of: ">") else { break }

            let tagContent = String(htmlString[htmlString.index(after: lt)..<gt])
            let trimmedTag = tagContent.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerTag = trimmedTag.lowercased()
            cursor = htmlString.index(after: gt)

            if lowerTag == "dl" || lowerTag.hasPrefix("dl ") {
                if let pending = pendingFolder {
                    if stack.count <= MigrationSanitizer.maxDepth {
                        stack.append(Frame(title: pending.title, dateAdded: pending.dateAdded))
                    } else if !depthTruncated {
                        depthTruncated = true
                        warnings.append(tr("Algunas subcarpetas superaron el límite de profundidad (%d) y se aplanaron.", MigrationSanitizer.maxDepth))
                    }
                    pendingFolder = nil
                }
            } else if lowerTag == "/dl" {
                if stack.count > 1 {
                    let completed = stack.removeLast()
                    appendNode(.folder(title: completed.title, children: completed.children, dateAdded: completed.dateAdded))
                }
                pendingFolder = nil
            } else if lowerTag == "h3" || lowerTag.hasPrefix("h3 ") {
                // Read until </H3> or next <
                let closeRange = htmlString[cursor...].range(of: "</h3>", options: .caseInsensitive)
                let nextTag = htmlString[cursor...].firstIndex(of: "<")
                let textEnd = closeRange?.lowerBound ?? nextTag ?? end
                let rawTitle = String(htmlString[cursor..<textEnd])
                if let closeRange { cursor = closeRange.upperBound }
                let decoded = MigrationSanitizer.cleanTitle(decodeHTMLEntities(stripTags(rawTitle)), fallback: tr("Carpeta sin título"))
                let dateAdded = extractDateAttr("add_date", from: trimmedTag)
                pendingFolder = (decoded, dateAdded)
            } else if lowerTag.hasPrefix("a ") {
                let closeRange = htmlString[cursor...].range(of: "</a>", options: .caseInsensitive)
                let nextTag = htmlString[cursor...].firstIndex(of: "<")
                let textEnd = closeRange?.lowerBound ?? nextTag ?? end
                let rawTitle = String(htmlString[cursor..<textEnd])
                if let closeRange { cursor = closeRange.upperBound }

                if let rawHref = extractAttr("href", from: trimmedTag) {
                    let decodedHref = decodeHTMLEntities(rawHref)
                    if let safeURL = MigrationSanitizer.sanitizeURL(decodedHref) {
                        let fallback = URL(string: safeURL)?.host ?? safeURL
                        let title = MigrationSanitizer.cleanTitle(decodeHTMLEntities(stripTags(rawTitle)), fallback: fallback)
                        let dateAdded = extractDateAttr("add_date", from: trimmedTag)
                        appendNode(.bookmark(title: title, url: safeURL, dateAdded: dateAdded))
                    } else {
                        skippedUnsafe += 1
                    }
                }
            }
        }

        // Close any unclosed folders gracefully
        while stack.count > 1 {
            let completed = stack.removeLast()
            appendNode(.folder(title: completed.title, children: completed.children, dateAdded: completed.dateAdded))
        }

        if totalNodes >= MigrationSanitizer.maxNodes {
            warnings.append(tr("Se alcanzó el límite máximo de %d elementos por importación.", MigrationSanitizer.maxNodes))
        }

        return MigrationPayload(
            source: .bookmarksHTML,
            profileName: nil,
            rootNodes: stack[0].children,
            history: [],
            warnings: warnings,
            skippedUnsafeCount: skippedUnsafe
        )
    }

    private static func stripTags(_ input: String) -> String {
        var result = ""
        var inside = false
        for ch in input {
            if ch == "<" { inside = true }
            else if ch == ">" { inside = false }
            else if !inside { result.append(ch) }
        }
        return result
    }

    private static func extractAttr(_ name: String, from tag: String) -> String? {
        let lower = tag.lowercased()
        let pattern = name.lowercased() + "="
        guard let range = lower.range(of: pattern) else { return nil }
        var idx = range.upperBound
        while idx < tag.endIndex && tag[idx].isWhitespace { idx = tag.index(after: idx) }
        guard idx < tag.endIndex else { return nil }
        let quote = tag[idx]
        if quote == "\"" || quote == "'" {
            let start = tag.index(after: idx)
            guard let endQuote = tag[start...].firstIndex(of: quote) else { return nil }
            return String(tag[start..<endQuote])
        } else {
            let endPos = tag[idx...].firstIndex(where: { $0.isWhitespace }) ?? tag.endIndex
            return String(tag[idx..<endPos])
        }
    }

    private static func extractDateAttr(_ name: String, from tag: String) -> Date? {
        guard let raw = extractAttr(name, from: tag), let seconds = Double(raw), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var result = ""
        result.reserveCapacity(input.count)
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == "&", let semi = input[i...].firstIndex(of: ";"),
               input.distance(from: i, to: semi) <= 12 {
                let entity = String(input[input.index(after: i)..<semi])
                if let decoded = decodeSingleEntity(entity) {
                    result.append(decoded)
                    i = input.index(after: semi)
                    continue
                }
            }
            result.append(input[i])
            i = input.index(after: i)
        }
        return result
    }

    private static func decodeSingleEntity(_ entity: String) -> Character? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39", "#x27": return "'"
        case "nbsp": return " "
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let code = UInt32(entity.dropFirst(2), radix: 16), let scalar = UnicodeScalar(code) {
                    return Character(scalar)
                }
            } else if entity.hasPrefix("#") {
                if let code = UInt32(entity.dropFirst(), radix: 10), let scalar = UnicodeScalar(code) {
                    return Character(scalar)
                }
            }
            return nil
        }
    }
}

// MARK: - Chromium Family Adapter (Chrome, Brave, Edge, Arc, Helium)

enum ChromiumMigrationAdapter {
    private static let browserRoots: [(name: String, relPath: String)] = [
        ("Google Chrome", "Google/Chrome"),
        ("Brave", "BraveSoftware/Brave-Browser"),
        ("Microsoft Edge", "Microsoft Edge"),
        ("Arc", "Arc/User Data"),
        ("Helium", "net.imput.helium"),
        ("Vivaldi", "Vivaldi"),
        ("Opera", "com.operasoftware.Opera"),
        ("Chromium", "Chromium"),
        ("Dia", "Dia/User Data"),
        ("Ardia", "com.ardia.browser/Chromium"),
        ("Google Chrome", "Google/Chrome Beta"),
        ("Google Chrome", "Google/Chrome Dev"),
        ("Google Chrome", "Google/Chrome Canary")
    ]

    static func discoverReadableProfiles(in supportDirectory: URL? = nil) -> [MigrationDetectedProfile] {
        let fm = FileManager.default
        guard let appSupport = supportDirectory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return [] }
        var results: [MigrationDetectedProfile] = []

        for browser in browserRoots {
            let userData = appSupport.appendingPathComponent(browser.relPath, isDirectory: true)
            guard fm.fileExists(atPath: userData.path), fm.isReadableFile(atPath: userData.path) else { continue }

            // Read Local State only to map profile directories to friendly names
            var profileNames: [String: String] = [:]
            let localStateURL = userData.appendingPathComponent("Local State")
            if fm.isReadableFile(atPath: localStateURL.path),
               let data = try? Data(contentsOf: localStateURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let profile = json["profile"] as? [String: Any],
               let infoCache = profile["info_cache"] as? [String: [String: Any]] {
                for (dirName, meta) in infoCache {
                    if let name = meta["name"] as? String, !name.isEmpty {
                        profileNames[dirName] = name
                    }
                }
            }

            let candidates = (try? fm.contentsOfDirectory(at: userData, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for dir in [userData] + candidates {
                let name = dir.lastPathComponent
                guard dir == userData || name == "Default" || name.hasPrefix("Profile ") ||
                    profileNames[name] != nil else { continue }
                guard name != "Guest Profile", name != "System Profile" else { continue }
                let bookmarksURL = dir.appendingPathComponent("Bookmarks")
                let historyURL = dir.appendingPathComponent("History")
                let hasB = fm.isReadableFile(atPath: bookmarksURL.path)
                let hasH = fm.isReadableFile(atPath: historyURL.path)
                guard hasB || hasH else { continue }
                let friendly = profileNames[name] ?? name
                results.append(MigrationDetectedProfile(
                    id: "\(browser.name)::\(dir.path)",
                    source: .chromiumFamily,
                    browserName: browser.name,
                    profileName: friendly,
                    path: dir,
                    hasBookmarks: hasB,
                    hasHistory: hasH
                ))
            }
        }
        return results
    }

    static func load(from url: URL, profileName: String? = nil) throws -> MigrationPayload {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw MigrationError.unreadableFile(url.lastPathComponent)
        }

        var rootNodes: [NormalizedBookmarkNode] = []
        var history: [NormalizedHistoryEntry] = []
        var extensionCandidates: [MigrationExtensionCandidate] = []
        var warnings: [String] = []
        var skippedUnsafe = 0

        if isDir.boolValue {
            let directBookmarks = url.appendingPathComponent("Bookmarks")
            let directHistory = url.appendingPathComponent("History")
            let defaultDir = url.appendingPathComponent("Default", isDirectory: true)
            let profileDir = (fm.isReadableFile(atPath: directBookmarks.path) || fm.isReadableFile(atPath: directHistory.path))
                ? url
                : ((fm.isReadableFile(atPath: defaultDir.appendingPathComponent("Bookmarks").path)
                    || fm.isReadableFile(atPath: defaultDir.appendingPathComponent("History").path)) ? defaultDir : url)
            let bookmarksURL = profileDir.appendingPathComponent("Bookmarks")
            let historyURL = profileDir.appendingPathComponent("History")
            if fm.isReadableFile(atPath: bookmarksURL.path) {
                do {
                    let parsed = try parseBookmarksJSON(at: bookmarksURL)
                    rootNodes = parsed.nodes
                    skippedUnsafe += parsed.skippedUnsafe
                    warnings.append(contentsOf: parsed.warnings)
                } catch {
                    warnings.append(tr("No se pudieron leer los marcadores: %@", error.localizedDescription))
                }
            }
            if fm.isReadableFile(atPath: historyURL.path) {
                do {
                    let h = try parseHistorySQLite(at: historyURL)
                    history = h.entries
                    skippedUnsafe += h.skippedUnsafe
                } catch {
                    warnings.append(tr("No se pudo leer el historial SQLite: %@", error.localizedDescription))
                }
            }
            extensionCandidates = discoverCWSExtensions(in: profileDir, sourceLabel: profileName ?? profileDir.lastPathComponent)
            guard !rootNodes.isEmpty || !history.isEmpty || !extensionCandidates.isEmpty
                    || fm.isReadableFile(atPath: bookmarksURL.path) || fm.isReadableFile(atPath: historyURL.path) else {
                throw MigrationError.unsupportedFormat(tr("La carpeta no contiene archivos Bookmarks ni History legibles."))
            }
        } else {
            // Single explicit file selected (Bookmarks JSON or History SQLite)
            if let parsed = try? parseBookmarksJSON(at: url) {
                rootNodes = parsed.nodes
                skippedUnsafe += parsed.skippedUnsafe
                warnings.append(contentsOf: parsed.warnings)
            } else {
                let h = try parseHistorySQLite(at: url)
                history = h.entries
                skippedUnsafe += h.skippedUnsafe
            }
        }

        return MigrationPayload(
            source: .chromiumFamily,
            profileName: profileName ?? url.lastPathComponent,
            rootNodes: rootNodes,
            history: history,
            extensionCandidates: extensionCandidates,
            warnings: warnings,
            skippedUnsafeCount: skippedUnsafe
        )
    }

    /// Reads ONLY public Chrome Web Store IDs + display names from `Extensions/<id>/<ver>/manifest.json`.
    /// Never reads cookies, tokens, extension storage, Local Extension Settings, or passwords.
    static func discoverCWSExtensions(in profileDir: URL, sourceLabel: String) -> [MigrationExtensionCandidate] {
        let fm = FileManager.default
        let extRoot = profileDir.appendingPathComponent("Extensions", isDirectory: true)
        guard let ids = try? fm.contentsOfDirectory(at: extRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var results: [MigrationExtensionCandidate] = []
        var seen = Set<String>()
        for extDir in ids {
            let extID = extDir.lastPathComponent.lowercased()
            guard extID.range(of: "^[a-p]{32}$", options: .regularExpression) != nil,
                  seen.insert(extID).inserted else { continue }
            let versions = (try? fm.contentsOfDirectory(at: extDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            var displayName: String?
            for verDir in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                let manifestURL = verDir.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifestURL),
                      let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let name = manifest["name"] as? String, !name.isEmpty, !name.hasPrefix("__MSG_") {
                    displayName = name
                }
                break
            }
            results.append(MigrationExtensionCandidate(
                id: extID,
                name: MigrationSanitizer.cleanTitle(displayName, fallback: extID),
                sourceLabel: sourceLabel
            ))
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func parseBookmarksJSON(at fileURL: URL) throws -> (nodes: [NormalizedBookmarkNode], skippedUnsafe: Int, warnings: [String]) {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > Int64(MigrationSanitizer.maxJSONFileBytes) {
            throw MigrationError.fileTooLarge
        }
        let data = try Data(contentsOf: fileURL)
        guard let rootObj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = rootObj["roots"] as? [String: Any] else {
            throw MigrationError.unsupportedFormat("Invalid Chromium Bookmarks JSON")
        }

        var nodes: [NormalizedBookmarkNode] = []
        var totalNodes = 0
        var skippedUnsafe = 0
        var warnings: [String] = []
        var depthTruncated = false

        func walk(_ dict: [String: Any], depth: Int) -> NormalizedBookmarkNode? {
            guard totalNodes < MigrationSanitizer.maxNodes else { return nil }
            let type = dict["type"] as? String ?? ""
            let dateMicros = (dict["date_added"] as? String).flatMap { Int64($0) }
                ?? (dict["date_added"] as? Int64)
                ?? 0
            let dateAdded = MigrationSanitizer.chromeTimestampToDate(dateMicros)

            if type == "url" {
                guard let rawURL = dict["url"] as? String else { return nil }
                guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                    skippedUnsafe += 1
                    return nil
                }
                totalNodes += 1
                let fallback = URL(string: safeURL)?.host ?? safeURL
                let title = MigrationSanitizer.cleanTitle(dict["name"] as? String, fallback: fallback)
                return .bookmark(title: title, url: safeURL, dateAdded: dateAdded)
            } else if type == "folder" || dict["children"] is [[String: Any]] {
                let rawChildren = dict["children"] as? [[String: Any]] ?? []
                if depth >= MigrationSanitizer.maxDepth {
                    if !depthTruncated {
                        depthTruncated = true
                        warnings.append(tr("Algunas subcarpetas superaron el límite de profundidad (%d) y se omitieron niveles extra.", MigrationSanitizer.maxDepth))
                    }
                    return nil
                }
                totalNodes += 1
                var children: [NormalizedBookmarkNode] = []
                for child in rawChildren {
                    if let node = walk(child, depth: depth + 1) {
                        children.append(node)
                    }
                }
                let title = MigrationSanitizer.cleanTitle(dict["name"] as? String, fallback: tr("Carpeta sin título"))
                return .folder(title: title, children: children, dateAdded: dateAdded)
            }
            return nil
        }

        for key in ["bookmark_bar", "other", "synced"] {
            guard let section = roots[key] as? [String: Any],
                  let children = section["children"] as? [[String: Any]], !children.isEmpty else { continue }
            for child in children {
                if let node = walk(child, depth: 0) {
                    nodes.append(node)
                }
            }
        }

        return (nodes, skippedUnsafe, warnings)
    }

    static func parseHistorySQLite(at fileURL: URL) throws -> (entries: [NormalizedHistoryEntry], skippedUnsafe: Int) {
        try MigrationSQLiteReader.withReadOnlySnapshot(at: fileURL) { db in
            let sql = "SELECT url, title, last_visit_time, visit_count FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT \(MigrationSanitizer.maxHistoryEntries)"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw MigrationError.corruptData(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }

            var entries: [NormalizedHistoryEntry] = []
            var skippedUnsafe = 0
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let rawURL = MigrationSQLiteReader.columnString(stmt, index: 0) else { continue }
                guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                    skippedUnsafe += 1
                    continue
                }
                let rawTitle = MigrationSQLiteReader.columnString(stmt, index: 1)
                let lastVisitMicros = MigrationSQLiteReader.columnInt64(stmt, index: 2)
                let visitCount = max(1, Int(MigrationSQLiteReader.columnInt64(stmt, index: 3)))
                let fallback = URL(string: safeURL)?.host ?? safeURL
                let title = MigrationSanitizer.cleanTitle(rawTitle, fallback: fallback)
                let date = MigrationSanitizer.clampDate(MigrationSanitizer.chromeTimestampToDate(lastVisitMicros))
                entries.append(NormalizedHistoryEntry(url: safeURL, title: title, visitedAt: date, visitCount: visitCount))
            }
            return (entries, skippedUnsafe)
        }
    }
}

// MARK: - Firefox / Zen Adapter (places.sqlite)

enum FirefoxMigrationAdapter {
    private static let browserRoots: [(name: String, relPath: String)] = [
        ("Firefox", "Firefox/Profiles"),
        ("Zen", "zen/Profiles")
    ]

    static func discoverReadableProfiles(in supportDirectory: URL? = nil) -> [MigrationDetectedProfile] {
        let fm = FileManager.default
        guard let appSupport = supportDirectory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return [] }
        var results: [MigrationDetectedProfile] = []

        for browser in browserRoots {
            let profilesDir = appSupport.appendingPathComponent(browser.relPath, isDirectory: true)
            let dirs = (try? fm.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            let profileRoot = profilesDir.deletingLastPathComponent()
            let named = registeredProfiles(in: profileRoot)
            var seen = Set<URL>()
            for (rawDirectory, displayName) in named + dirs.map({ ($0, $0.lastPathComponent) }) {
                let dir = rawDirectory.resolvingSymlinksInPath().standardizedFileURL
                guard seen.insert(dir).inserted else { continue }
                let places = dir.appendingPathComponent("places.sqlite")
                guard fm.isReadableFile(atPath: places.path) else { continue }
                results.append(MigrationDetectedProfile(
                    id: "\(browser.name)::\(dir.path)",
                    source: .firefoxFamily,
                    browserName: browser.name,
                    profileName: displayName,
                    path: dir,
                    hasBookmarks: true,
                    hasHistory: true
                ))
            }
        }
        return results
    }

    private static func registeredProfiles(in root: URL) -> [(URL, String)] {
        let ini = root.appendingPathComponent("profiles.ini")
        guard let size = try? ini.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 256 * 1024,
              let text = try? String(contentsOf: ini, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "[Profile").dropFirst().compactMap { section in
            var values: [String: String] = [:]
            for row in section.split(whereSeparator: \.isNewline).dropFirst() {
                if row.hasPrefix("[") { break }
                let field = row.split(separator: "=", maxSplits: 1)
                if field.count == 2 { values[String(field[0])] = String(field[1]) }
            }
            guard let path = values["Path"], !path.isEmpty else { return nil }
            let url: URL
            if values["IsRelative"] == "1", !path.hasPrefix("/") {
                url = root.appendingPathComponent(path, isDirectory: true)
            } else if values["IsRelative"] == "0", path.hasPrefix("/") {
                url = URL(fileURLWithPath: path, isDirectory: true)
            } else { return nil }
            return (url, values["Name"] ?? url.lastPathComponent)
        }
    }

    static func load(from url: URL, profileName: String? = nil) throws -> MigrationPayload {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw MigrationError.unreadableFile(url.lastPathComponent)
        }
        let placesURL = isDir.boolValue ? url.appendingPathComponent("places.sqlite") : url
        guard fm.isReadableFile(atPath: placesURL.path) else {
            throw MigrationError.unreadableFile("places.sqlite")
        }

        return try MigrationSQLiteReader.withReadOnlySnapshot(at: placesURL) { db in
            // 1. Parse bookmarks from moz_bookmarks + moz_places
            var skippedUnsafe = 0
            var totalNodes = 0
            var warnings: [String] = []

            struct RawBookmarkRow {
                let id: Int64
                let type: Int64
                let parent: Int64
                let position: Int64
                let title: String?
                let url: String?
                let dateAdded: Int64
            }

            var rowsByParent: [Int64: [RawBookmarkRow]] = [:]
            let bSql = """
                SELECT b.id, b.type, b.parent, b.position, b.title, p.url, b.dateAdded
                FROM moz_bookmarks b
                LEFT JOIN moz_places p ON b.fk = p.id
                WHERE b.type IN (1, 2)
                ORDER BY b.parent ASC, b.position ASC
                """
            var bStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, bSql, -1, &bStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(bStmt) }
                while sqlite3_step(bStmt) == SQLITE_ROW {
                    let row = RawBookmarkRow(
                        id: MigrationSQLiteReader.columnInt64(bStmt, index: 0),
                        type: MigrationSQLiteReader.columnInt64(bStmt, index: 1),
                        parent: MigrationSQLiteReader.columnInt64(bStmt, index: 2),
                        position: MigrationSQLiteReader.columnInt64(bStmt, index: 3),
                        title: MigrationSQLiteReader.columnString(bStmt, index: 4),
                        url: MigrationSQLiteReader.columnString(bStmt, index: 5),
                        dateAdded: MigrationSQLiteReader.columnInt64(bStmt, index: 6)
                    )
                    rowsByParent[row.parent, default: []].append(row)
                }
            } else {
                warnings.append(tr("No se pudo leer la tabla de marcadores de places.sqlite."))
            }

            var visitedFolders = Set<Int64>()
            func buildTree(parentID: Int64, depth: Int) -> [NormalizedBookmarkNode] {
                guard depth < MigrationSanitizer.maxDepth, totalNodes < MigrationSanitizer.maxNodes else { return [] }
                guard let children = rowsByParent[parentID] else { return [] }
                var nodes: [NormalizedBookmarkNode] = []
                for row in children {
                    guard totalNodes < MigrationSanitizer.maxNodes else { break }
                    let dateAdded = MigrationSanitizer.prTimeToDate(row.dateAdded)
                    if row.type == 1 {
                        guard let rawURL = row.url else { continue }
                        guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                            skippedUnsafe += 1
                            continue
                        }
                        totalNodes += 1
                        let fallback = URL(string: safeURL)?.host ?? safeURL
                        nodes.append(.bookmark(
                            title: MigrationSanitizer.cleanTitle(row.title, fallback: fallback),
                            url: safeURL,
                            dateAdded: dateAdded
                        ))
                    } else if row.type == 2 {
                        guard visitedFolders.insert(row.id).inserted else { continue }
                        totalNodes += 1
                        let sub = buildTree(parentID: row.id, depth: depth + 1)
                        let title = MigrationSanitizer.cleanTitle(row.title, fallback: tr("Carpeta sin título"))
                        nodes.append(.folder(title: title, children: sub, dateAdded: dateAdded))
                    }
                }
                return nodes
            }

            // Resolve standard Mozilla bookmark roots by GUID when available, falling back to IDs 3, 2, 5.
            var resolvedRootIDs: [Int64] = []
            let gSql = "SELECT id, guid FROM moz_bookmarks WHERE guid IN ('toolbar_____', 'menu________', 'unfiled_____')"
            var gStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, gSql, -1, &gStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(gStmt) }
                var byGuid: [String: Int64] = [:]
                while sqlite3_step(gStmt) == SQLITE_ROW {
                    let gid = MigrationSQLiteReader.columnInt64(gStmt, index: 0)
                    if let guid = MigrationSQLiteReader.columnString(gStmt, index: 1) {
                        byGuid[guid] = gid
                    }
                }
                for g in ["toolbar_____", "menu________", "unfiled_____"] {
                    if let id = byGuid[g] { resolvedRootIDs.append(id) }
                }
            }
            if resolvedRootIDs.isEmpty {
                resolvedRootIDs = [3, 2, 5]
            }
            var rootNodes: [NormalizedBookmarkNode] = []
            for rootID in resolvedRootIDs {
                rootNodes.append(contentsOf: buildTree(parentID: rootID, depth: 0))
            }

            // 2. Parse history from moz_places
            var history: [NormalizedHistoryEntry] = []
            let hSql = """
                SELECT url, title, last_visit_date, visit_count
                FROM moz_places
                WHERE hidden = 0 AND visit_count > 0
                ORDER BY last_visit_date DESC
                LIMIT \(MigrationSanitizer.maxHistoryEntries)
                """
            var hStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, hSql, -1, &hStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(hStmt) }
                while sqlite3_step(hStmt) == SQLITE_ROW {
                    guard let rawURL = MigrationSQLiteReader.columnString(hStmt, index: 0) else { continue }
                    guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                        skippedUnsafe += 1
                        continue
                    }
                    let rawTitle = MigrationSQLiteReader.columnString(hStmt, index: 1)
                    let lastVisit = MigrationSQLiteReader.columnInt64(hStmt, index: 2)
                    let visitCount = max(1, Int(MigrationSQLiteReader.columnInt64(hStmt, index: 3)))
                    let fallback = URL(string: safeURL)?.host ?? safeURL
                    let title = MigrationSanitizer.cleanTitle(rawTitle, fallback: fallback)
                    let date = MigrationSanitizer.clampDate(MigrationSanitizer.prTimeToDate(lastVisit))
                    history.append(NormalizedHistoryEntry(url: safeURL, title: title, visitedAt: date, visitCount: visitCount))
                }
            } else {
                warnings.append(tr("No se pudo leer el historial de places.sqlite."))
            }

            return MigrationPayload(
                source: .firefoxFamily,
                profileName: profileName ?? placesURL.deletingLastPathComponent().lastPathComponent,
                rootNodes: rootNodes,
                history: history,
                warnings: warnings,
                skippedUnsafeCount: skippedUnsafe
            )
        }
    }
}

// MARK: - Safari Authorized File Adapter (Bookmarks.plist / History.db)

enum SafariMigrationAdapter {
    static func load(from url: URL) throws -> MigrationPayload {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path), fm.isReadableFile(atPath: url.path) else {
            throw MigrationError.unreadableFile(url.lastPathComponent)
        }

        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()

        if ext == "html" || ext == "htm" {
            return try HTMLBookmarksAdapter.parse(fileURL: url)
        }

        if ext == "plist" || name.contains("bookmarks") {
            let parsed = try parseBookmarksPlist(at: url)
            return MigrationPayload(
                source: .safari,
                profileName: url.lastPathComponent,
                rootNodes: parsed.nodes,
                history: [],
                warnings: parsed.warnings,
                skippedUnsafeCount: parsed.skippedUnsafe
            )
        }

        if ext == "db" || ext == "sqlite" || name.contains("history") {
            let h = try parseHistoryDB(at: url)
            return MigrationPayload(
                source: .safari,
                profileName: url.lastPathComponent,
                rootNodes: [],
                history: h.entries,
                warnings: [],
                skippedUnsafeCount: h.skippedUnsafe
            )
        }

        throw MigrationError.unsupportedFormat(tr("Selecciona Bookmarks.plist, History.db o un archivo HTML exportado desde Safari."))
    }

    static func parseBookmarksPlist(at fileURL: URL) throws -> (nodes: [NormalizedBookmarkNode], skippedUnsafe: Int, warnings: [String]) {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > Int64(MigrationSanitizer.maxJSONFileBytes) {
            throw MigrationError.fileTooLarge
        }
        let data = try Data(contentsOf: fileURL)
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw MigrationError.unsupportedFormat("Invalid Safari Bookmarks.plist")
        }

        var totalNodes = 0
        var skippedUnsafe = 0
        var warnings: [String] = []
        var depthTruncated = false

        func walk(_ dict: [String: Any], depth: Int) -> [NormalizedBookmarkNode] {
            guard totalNodes < MigrationSanitizer.maxNodes else { return [] }
            let type = dict["WebBookmarkType"] as? String ?? ""

            if type == "WebBookmarkTypeLeaf" {
                guard let rawURL = dict["URLString"] as? String else { return [] }
                guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                    skippedUnsafe += 1
                    return []
                }
                totalNodes += 1
                let uriDict = dict["URIDictionary"] as? [String: Any]
                let rawTitle = uriDict?["title"] as? String
                let fallback = URL(string: safeURL)?.host ?? safeURL
                return [.bookmark(title: MigrationSanitizer.cleanTitle(rawTitle, fallback: fallback), url: safeURL, dateAdded: nil)]
            } else if type == "WebBookmarkTypeList" {
                let rawTitle = dict["Title"] as? String ?? ""
                let children = dict["Children"] as? [[String: Any]] ?? []
                // Skip Safari internal Reading List / History proxy containers if empty or special
                if rawTitle == "History" { return [] }
                if rawTitle.isEmpty || rawTitle == "BookmarksBar" || rawTitle == "BookmarksMenu" {
                    return children.flatMap { walk($0, depth: depth) }
                }
                if depth >= MigrationSanitizer.maxDepth {
                    if !depthTruncated {
                        depthTruncated = true
                        warnings.append(tr("Algunas subcarpetas superaron el límite de profundidad (%d).", MigrationSanitizer.maxDepth))
                    }
                    return []
                }
                totalNodes += 1
                let sub = children.flatMap { walk($0, depth: depth + 1) }
                return [.folder(title: MigrationSanitizer.cleanTitle(rawTitle, fallback: tr("Carpeta sin título")), children: sub, dateAdded: nil)]
            }
            return []
        }

        let topChildren = root["Children"] as? [[String: Any]] ?? []
        let nodes = topChildren.flatMap { walk($0, depth: 0) }
        return (nodes, skippedUnsafe, warnings)
    }

    static func parseHistoryDB(at fileURL: URL) throws -> (entries: [NormalizedHistoryEntry], skippedUnsafe: Int) {
        try MigrationSQLiteReader.withReadOnlySnapshot(at: fileURL) { db in
            let sql = """
                SELECT i.url, MAX(v.title), MAX(v.visit_time), i.visit_count
                FROM history_items i
                JOIN history_visits v ON v.history_item = i.id
                GROUP BY i.id
                ORDER BY MAX(v.visit_time) DESC
                LIMIT \(MigrationSanitizer.maxHistoryEntries)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw MigrationError.corruptData(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }

            var entries: [NormalizedHistoryEntry] = []
            var skippedUnsafe = 0
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let rawURL = MigrationSQLiteReader.columnString(stmt, index: 0) else { continue }
                guard let safeURL = MigrationSanitizer.sanitizeURL(rawURL) else {
                    skippedUnsafe += 1
                    continue
                }
                let rawTitle = MigrationSQLiteReader.columnString(stmt, index: 1)
                let cocoaTime = MigrationSQLiteReader.columnDouble(stmt, index: 2)
                let visitCount = max(1, Int(MigrationSQLiteReader.columnInt64(stmt, index: 3)))
                let fallback = URL(string: safeURL)?.host ?? safeURL
                let title = MigrationSanitizer.cleanTitle(rawTitle, fallback: fallback)
                let date = MigrationSanitizer.clampDate(MigrationSanitizer.cocoaTimestampToDate(cocoaTime))
                entries.append(NormalizedHistoryEntry(url: safeURL, title: title, visitedAt: date, visitCount: visitCount))
            }
            return (entries, skippedUnsafe)
        }
    }
}
