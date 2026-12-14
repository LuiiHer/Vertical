import Foundation

public enum MigrationBrowserSource: String, Sendable, CaseIterable, Identifiable {
    case bookmarksHTML = "html"
    case historyCSV = "historyCSV"
    case chromiumFamily = "chromium"
    case firefoxFamily = "firefox"
    case safari = "safari"
    case search = "search"

    public var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bookmarksHTML: return tr("Archivo HTML de marcadores")
        case .historyCSV: return tr("History CSV")
        case .chromiumFamily: return tr("Chromium browsers")
        case .firefoxFamily: return "Firefox / Zen"
        case .safari: return tr("Safari (archivo autorizado)")
        case .search: return "Search"
        }
    }

    var fileHint: String {
        switch self {
        case .bookmarksHTML:
            return tr("Archivo .html exportado desde cualquier navegador.")
        case .historyCSV:
            return tr("Vertical history CSV with url, title, and visited_at columns.")
        case .chromiumFamily:
            return tr("Carpeta de perfil o archivo Bookmarks / History de familia Chromium.")
        case .firefoxFamily:
            return tr("Carpeta de perfil o archivo places.sqlite de Firefox / Zen.")
        case .safari:
            return tr("Selecciona Bookmarks.plist, History.db o exporta HTML desde Safari. macOS restringe el acceso automático a ~/Library/Safari.")
        case .search:
            return tr("Choose the Search profile folder, bookmarks.json, or history.json.")
        }
    }
}

public enum MigrationCategory: String, Sendable, CaseIterable, Hashable, Identifiable {
    case bookmarks = "bookmarks"
    case history = "history"

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .bookmarks: return tr("Marcadores y carpetas")
        case .history: return tr("Historial de navegación")
        }
    }
}

public struct MigrationDetectedProfile: Identifiable, Hashable {
    public let id: String
    public let source: MigrationBrowserSource
    public let browserName: String
    public let profileName: String
    public let path: URL
    public let hasBookmarks: Bool
    public let hasHistory: Bool

    public var label: String {
        "\(browserName) — \(profileName)"
    }
}

public enum BrowserImportSupport: Hashable {
    case directProfiles
    case manualExportOnly(String)
}

public struct DiscoveredBrowserEntry: Identifiable, Hashable {
    public let id: String
    public let browserName: String
    public let bundleIdentifier: String?
    public let appURL: URL?
    public let profiles: [MigrationDetectedProfile]
    public let support: BrowserImportSupport
}

public indirect enum NormalizedBookmarkNode: Equatable, Sendable {
    case folder(title: String, children: [NormalizedBookmarkNode], dateAdded: Date?)
    case bookmark(title: String, url: String, dateAdded: Date?)

    var title: String {
        switch self {
        case .folder(let title, _, _), .bookmark(let title, _, _):
            return title
        }
    }
}

public struct NormalizedHistoryEntry: Equatable, Sendable {
    public let url: String
    public let title: String
    public let visitedAt: Date
    public let visitCount: Int
}

public struct MigrationExtensionCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let sourceLabel: String

    public init(id: String, name: String, sourceLabel: String) {
        self.id = id
        self.name = name
        self.sourceLabel = sourceLabel
    }
}

public struct MigrationPayload: Sendable {
    public let source: MigrationBrowserSource
    public let profileName: String?
    public let rootNodes: [NormalizedBookmarkNode]
    public let history: [NormalizedHistoryEntry]
    public let extensionCandidates: [MigrationExtensionCandidate]
    public let warnings: [String]
    public let skippedUnsafeCount: Int

    public init(
        source: MigrationBrowserSource,
        profileName: String?,
        rootNodes: [NormalizedBookmarkNode],
        history: [NormalizedHistoryEntry],
        extensionCandidates: [MigrationExtensionCandidate] = [],
        warnings: [String],
        skippedUnsafeCount: Int
    ) {
        self.source = source
        self.profileName = profileName
        self.rootNodes = rootNodes
        self.history = history
        self.extensionCandidates = extensionCandidates
        self.warnings = warnings
        self.skippedUnsafeCount = skippedUnsafeCount
    }
}

public struct MigrationPreview: Equatable, Sendable {
    public let source: MigrationBrowserSource
    public let sourceLabel: String
    public let profileName: String?
    public let availableCategories: Set<MigrationCategory>
    public let bookmarkCount: Int
    public let folderCount: Int
    public let historyCount: Int
    public let extensionCandidates: [MigrationExtensionCandidate]
    public let topFolderNames: [String]
    public let warnings: [String]
    public let skippedUnsafeCount: Int
}

public struct MigrationImportOptions {
    public var categories: Set<MigrationCategory>
    public var targetSpaceId: String
    public var targetParentFolderId: String?
    public var importRootBookmarksToFavorites: Bool

    public init(
        categories: Set<MigrationCategory> = [.bookmarks, .history],
        targetSpaceId: String,
        targetParentFolderId: String? = nil,
        importRootBookmarksToFavorites: Bool = true
    ) {
        self.categories = categories
        self.targetSpaceId = targetSpaceId
        self.targetParentFolderId = targetParentFolderId
        self.importRootBookmarksToFavorites = importRootBookmarksToFavorites
    }
}

public struct MigrationImportResult: Equatable {
    public let batchId: UUID
    public var bookmarksImported: Int = 0
    public var bookmarksDuplicated: Int = 0
    public var bookmarksSkipped: Int = 0
    public var foldersCreated: Int = 0
    public var foldersReused: Int = 0
    public var historyImported: Int = 0
    public var historyDuplicated: Int = 0
    public var historySkipped: Int = 0
    public var errors: [String] = []
    public var canUndo: Bool = false
}

public struct MigrationBatchUndoRecord {
    public let batchId: UUID
    public var addedFavoriteIds: [String] = []
    public var addedGroupIds: [String] = []
    public var addedTabIds: [String] = []
    public var addedHistoryEntries: [(url: String, visitedAt: Double)] = []

    public var isEmpty: Bool {
        addedFavoriteIds.isEmpty && addedGroupIds.isEmpty && addedTabIds.isEmpty && addedHistoryEntries.isEmpty
    }
}

public enum MigrationError: LocalizedError {
    case privateModeBlocked
    case fileTooLarge
    case unreadableFile(String)
    case unsupportedFormat(String)
    case corruptData(String)
    case emptySelection
    case invalidTargetSpace

    public var errorDescription: String? {
        switch self {
        case .privateModeBlocked:
            return tr("La importación está deshabilitada en navegación privada.")
        case .fileTooLarge:
            return tr("El archivo seleccionado supera el tamaño máximo permitido para importación.")
        case .unreadableFile(let detail):
            return tr("No se pudo leer el archivo seleccionado: %@", detail)
        case .unsupportedFormat(let detail):
            return tr("Formato no soportado o no reconocido: %@", detail)
        case .corruptData(let detail):
            return tr("Datos dañados o inválidos: %@", detail)
        case .emptySelection:
            return tr("No hay datos válidos seleccionados para importar.")
        case .invalidTargetSpace:
            return tr("El Espacio de destino no es válido.")
        }
    }
}

enum MigrationSanitizer {
    static let maxDepth = 32
    static let maxNodes = 25_000
    static let maxHistoryEntries = 2_000
    static let maxHTMLFileBytes = 50 * 1024 * 1024
    static let maxJSONFileBytes = 50 * 1024 * 1024
    static let maxSQLiteFileBytes = 250 * 1024 * 1024

    /// Validates and sanitizes an imported URL, allowing only http/https with non-empty host and no embedded credentials.
    static func sanitizeURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096 else { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return nil
        }
        let durable = SessionStore.durableURL(url.absoluteString)
        guard let verified = URL(string: durable),
              let vScheme = verified.scheme?.lowercased(),
              vScheme == "http" || vScheme == "https",
              verified.host?.isEmpty == false else {
            return nil
        }
        return durable
    }

    static func normalizedComparisonKey(_ raw: String) -> String {
        guard var components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        if components.path == "/" { components.path = "" }
        else if components.path.hasSuffix("/") { components.path.removeLast() }
        return components.string ?? raw.lowercased()
    }

    static func cleanTitle(_ raw: String?, fallback: String) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return String(fallback.prefix(200)) }
        return String(trimmed.prefix(200))
    }

    static func clampDate(_ date: Date?) -> Date {
        let now = Date()
        guard let date else { return now }
        let minTime = Date(timeIntervalSince1970: 946684800) // 2000-01-01
        if date < minTime || date > now.addingTimeInterval(86400) {
            return now
        }
        return date
    }

    static func chromeTimestampToDate(_ microseconds: Int64) -> Date? {
        guard microseconds > 0 else { return nil }
        let unixSeconds = (Double(microseconds) / 1_000_000.0) - 11_644_473_600.0
        guard unixSeconds > 0 else { return nil }
        return Date(timeIntervalSince1970: unixSeconds)
    }

    static func prTimeToDate(_ microseconds: Int64) -> Date? {
        guard microseconds > 0 else { return nil }
        let unixSeconds = Double(microseconds) / 1_000_000.0
        guard unixSeconds > 0 else { return nil }
        return Date(timeIntervalSince1970: unixSeconds)
    }

    static func cocoaTimestampToDate(_ secondsSince2001: Double) -> Date? {
        guard secondsSince2001 > 0 else { return nil }
        return Date(timeIntervalSince1970: secondsSince2001 + 978_307_200.0)
    }
}
