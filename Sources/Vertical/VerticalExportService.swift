import Foundation
import AppKit
import Darwin

public struct VerticalExportOptions {
    public var includeHistory: Bool
    public var selectedSpaceId: String? // nil = all spaces

    public init(includeHistory: Bool = false, selectedSpaceId: String? = nil) {
        self.includeHistory = includeHistory
        self.selectedSpaceId = selectedSpaceId
    }
}

public enum VerticalExportError: LocalizedError {
    case privateModeBlocked
    case emptyExportData
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .privateModeBlocked:
            return tr("La exportación está deshabilitada en navegación privada.")
        case .emptyExportData:
            return tr("No hay datos disponibles para exportar.")
        case .writeFailed(let detail):
            return tr("Error al guardar el archivo: %@", detail)
        }
    }
}

enum VerticalExportService {
    /// Generates standard Netscape Bookmarks HTML string compatible with all modern browsers and Migration Engine.
    static func generateHistoryCSV(_ history: [[String: Any]]) -> String {
        let dates = ISO8601DateFormatter()
        func quoted(_ value: String) -> String {
            let leading = value.drop(while: { $0.isWhitespace }).first
            let safe = leading.map { "=+-@".contains($0) } == true ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = history.compactMap { entry -> String? in
            guard let raw = entry["url"] as? String, let url = MigrationSanitizer.sanitizeURL(raw),
                  let timestamp = entry["visitedAt"] as? Double, timestamp.isFinite else { return nil }
            let date = dates.string(from: Date(timeIntervalSince1970: timestamp / 1000))
            return [url, entry["title"] as? String ?? "", date].map(quoted).joined(separator: ",")
        }
        return (["url,title,visited_at"] + rows).joined(separator: "\r\n") + "\r\n"
    }

    static func generateBookmarksHTML(
        spaces: [SpaceModel],
        favorites: [TabModel],
        folders: [SidebarGroup],
        tabs: [TabModel]
    ) -> String {
        var html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- This is an automatically generated file.
             It will be read and overwritten.
             DO NOT EDIT! -->
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>

        """

        let nowEpoch = Int(Date().timeIntervalSince1970)

        // 1. Favorites folder
        let validFavorites = favorites.filter { MigrationSanitizer.sanitizeURL($0.url) != nil }
        if !validFavorites.isEmpty {
            html += "    <DT><H3 ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(tr("Favoritos")))</H3>\n"
            html += "    <DL><p>\n"
            for fav in validFavorites {
                if let safeURL = MigrationSanitizer.sanitizeURL(fav.url) {
                    let title = fav.title.isEmpty ? (URL(string: safeURL)?.host ?? safeURL) : fav.title
                    html += "        <DT><A HREF=\"\(escapeHTML(safeURL))\" ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(title))</A>\n"
                }
            }
            html += "    </DL><p>\n"
        }

        // 2. Spaces and their folder trees
        let foldersBySpace = Dictionary(grouping: folders.filter { $0.kind == "folder" }, by: \.spaceId)
        let tabsBySpace = Dictionary(grouping: tabs.filter { $0.url != "vertical://newtab" && $0.url != "vertical://settings" && $0.url != "vertical://cards" }, by: \.spaceId)

        for space in spaces {
            let spaceFolders = foldersBySpace[space.id] ?? []
            let spaceTabs = tabsBySpace[space.id] ?? []
            let foldersByParent = Dictionary(grouping: spaceFolders, by: \.parentID)
            let tabsByGroup = Dictionary(grouping: spaceTabs, by: \.groupID)

            html += "    <DT><H3 ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(space.name))</H3>\n"
            html += "    <DL><p>\n"

            // Recursive folder renderer
            func renderFolders(parentID: String?, indent: String) {
                let currentFolders = foldersByParent[parentID] ?? []
                for folder in currentFolders {
                    html += "\(indent)<DT><H3 ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(folder.name))</H3>\n"
                    html += "\(indent)<DL><p>\n"

                    // Tabs inside this folder
                    if let folderTabs = tabsByGroup[folder.id] {
                        for tab in folderTabs {
                            if let safeURL = MigrationSanitizer.sanitizeURL(tab.url) {
                                let title = tab.title.isEmpty ? (URL(string: safeURL)?.host ?? safeURL) : tab.title
                                html += "\(indent)    <DT><A HREF=\"\(escapeHTML(safeURL))\" ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(title))</A>\n"
                            }
                        }
                    }

                    // Nested subfolders
                    renderFolders(parentID: folder.id, indent: indent + "    ")

                    html += "\(indent)</DL><p>\n"
                }
            }

            // Render root folders
            renderFolders(parentID: nil, indent: "        ")

            // Render root tabs (not in any folder)
            let rootTabs = spaceTabs.filter { tab in
                guard let gid = tab.groupID else { return true }
                return !spaceFolders.contains { $0.id == gid }
            }
            for tab in rootTabs {
                if let safeURL = MigrationSanitizer.sanitizeURL(tab.url) {
                    let title = tab.title.isEmpty ? (URL(string: safeURL)?.host ?? safeURL) : tab.title
                    html += "        <DT><A HREF=\"\(escapeHTML(safeURL))\" ADD_DATE=\"\(nowEpoch)\">\(escapeHTML(title))</A>\n"
                }
            }

            html += "    </DL><p>\n"
        }

        html += "</DL><p>\n"
        return html
    }

    /// Generates a versioned portable backup without Keychain records or website storage.
    /// Exported titles and URLs may still contain sensitive data.
    static func generateExportJSON(
        spaces: [SpaceModel],
        favorites: [TabModel],
        folders: [SidebarGroup],
        tabs: [TabModel],
        history: [[String: Any]],
        options: VerticalExportOptions
    ) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        let exportedAt = formatter.string(from: Date())

        let sanitizedFavorites: [[String: Any]] = favorites.compactMap { fav in
            guard let safeURL = MigrationSanitizer.sanitizeURL(fav.url) else { return nil }
            return [
                "id": fav.id,
                "url": safeURL,
                "title": fav.title.isEmpty ? (URL(string: safeURL)?.host ?? safeURL) : fav.title
            ]
        }

        let filteredSpaces = options.selectedSpaceId.flatMap { sel in spaces.filter { $0.id == sel } } ?? spaces
        let spaceIds = Set(filteredSpaces.map(\.id))

        let sanitizedSpaces: [[String: Any]] = filteredSpaces.map { sp in
            var dict: [String: Any] = [
                "id": sp.id,
                "name": sp.name,
                "icon": sp.icon,
                "color": sp.color,
                "hue": sp.hue,
                "saturation": sp.saturation,
                "luminosity": sp.luminosity
            ]
            if let sharesSignIns = sp.sharesSignIns { dict["sharesSignIns"] = sharesSignIns }
            if let webColorScheme = sp.webColorScheme, !webColorScheme.isEmpty { dict["webColorScheme"] = webColorScheme }
            return dict
        }

        let sanitizedFolders: [[String: Any]] = folders.compactMap { f in
            guard spaceIds.contains(f.spaceId) else { return nil }
            var dict: [String: Any] = [
                "id": f.id,
                "spaceId": f.spaceId,
                "name": f.name,
                "kind": f.kind,
                "isCollapsed": f.isCollapsed
            ]
            if let pid = f.parentID { dict["parentId"] = pid }
            if let color = f.color, !color.isEmpty { dict["color"] = color }
            return dict
        }

        let sanitizedTabs: [[String: Any]] = tabs.compactMap { t in
            guard spaceIds.contains(t.spaceId) else { return nil }
            guard t.url != "vertical://newtab" && t.url != "vertical://settings" && t.url != "vertical://cards" else { return nil }
            guard let safeURL = MigrationSanitizer.sanitizeURL(t.url) else { return nil }
            var dict: [String: Any] = [
                "id": t.id,
                "spaceId": t.spaceId,
                "url": safeURL,
                "title": t.title.isEmpty ? (URL(string: safeURL)?.host ?? safeURL) : t.title,
                "isPinned": t.isPinned
            ]
            if let gid = t.groupID { dict["groupId"] = gid }
            return dict
        }

        var root: [String: Any] = [
            "version": 1,
            "exportedAt": exportedAt,
            "application": "Vertical",
            "spaces": sanitizedSpaces,
            "favorites": sanitizedFavorites,
            "folders": sanitizedFolders,
            "tabs": sanitizedTabs
        ]

        if options.includeHistory {
            let sanitizedHistory: [[String: Any]] = history.compactMap { row in
                guard let raw = row["url"] as? String, let safeURL = MigrationSanitizer.sanitizeURL(raw) else { return nil }
                return [
                    "url": safeURL,
                    "title": (row["title"] as? String) ?? safeURL,
                    "visitedAt": row["visitedAt"] ?? 0
                ]
            }
            root["history"] = sanitizedHistory
        }

        return root
    }

    static func escapeHTML(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": result.append("&amp;")
            case "<": result.append("&lt;")
            case ">": result.append("&gt;")
            case "\"": result.append("&quot;")
            case "'": result.append("&#39;")
            default: result.append(ch)
            }
        }
        return result
    }

    struct BackupValidationSummary {
        let spaces: [[String: Any]]
        let favorites: [[String: Any]]
        let folders: [[String: Any]]
        let tabs: [[String: Any]]
        let history: [[String: Any]]
        let extensionCandidates: [MigrationExtensionCandidate]

        init(
            spaces: [[String: Any]],
            favorites: [[String: Any]],
            folders: [[String: Any]],
            tabs: [[String: Any]],
            history: [[String: Any]],
            extensionCandidates: [MigrationExtensionCandidate] = []
        ) {
            self.spaces = spaces
            self.favorites = favorites
            self.folders = folders
            self.tabs = tabs
            self.history = history
            self.extensionCandidates = extensionCandidates
        }
    }

    static func parseAndValidateBackup(data: Data) throws -> BackupValidationSummary {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (raw["application"] as? String) == "Vertical",
              (raw["version"] as? Int) == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let spaces = raw["spaces"] as? [[String: Any]] ?? []
        let favorites = raw["favorites"] as? [[String: Any]] ?? []
        let folders = raw["folders"] as? [[String: Any]] ?? []
        let tabs = raw["tabs"] as? [[String: Any]] ?? []
        let history = raw["history"] as? [[String: Any]] ?? []
        let rawExtensions = raw["extensions"] as? [[String: Any]] ?? []
        let candidates: [MigrationExtensionCandidate] = rawExtensions.compactMap { item in
            guard item["bundled"] as? Bool != true,
                  let id = (item["id"] as? String)?.lowercased(),
                  id.range(of: "^[a-p]{32}$", options: .regularExpression) != nil else {
                return nil
            }
            let name = MigrationSanitizer.cleanTitle(item["name"] as? String, fallback: id)
            return MigrationExtensionCandidate(id: id, name: name, sourceLabel: "Vertical Backup")
        }
        return BackupValidationSummary(spaces: spaces, favorites: favorites, folders: folders, tabs: tabs, history: history, extensionCandidates: candidates)
    }

    /// Atomically writes `data` to `destinationURL` using a `0o600` temporary sibling file
    /// so sensitive exports (passwords CSV, history, backups) are never world-readable at any point.
    static func writeRestrictedAtomic(data: Data, to destinationURL: URL) throws {
        let dir = destinationURL.deletingLastPathComponent()
        let tempName = ".vertical-export-\(UUID().uuidString).tmp"
        let tempURL = dir.appendingPathComponent(tempName)
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw VerticalExportError.writeFailed(String(cString: strerror(errno)))
        }
        var moved = false
        defer {
            if !moved {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }
        do {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard Darwin.rename(tempURL.path, destinationURL.path) == 0 else {
                throw VerticalExportError.writeFailed(String(cString: strerror(errno)))
            }
            moved = true
            _ = Darwin.chmod(destinationURL.path, S_IRUSR | S_IWUSR)
        } catch {
            throw VerticalExportError.writeFailed(error.localizedDescription)
        }
    }

    static func writeRestrictedAtomic(string: String, to destinationURL: URL) throws {
        try writeRestrictedAtomic(data: Data(string.utf8), to: destinationURL)
    }
}
