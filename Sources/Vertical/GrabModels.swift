import AppKit
import Foundation
import UniformTypeIdentifiers

public enum GrabItemKind: String, Codable, CaseIterable, Identifiable {
    case color
    case typography
    case text
    case image
    case svg
    case element

    public var id: String { rawValue }
}

public struct GrabColorValue: Codable, Equatable {
    public let hex: String
    public let rgb: String
    public let hsl: String
    public let backgroundHex: String?
    public let backgroundRGB: String?
    public let backgroundHSL: String?
}

public struct GrabTypographyValue: Codable, Equatable {
    public let fontFamily: String
    public let fontSize: String
    public let fontWeight: String
    public let lineHeight: String
    public let letterSpacing: String
}

public struct GrabImageValue: Codable, Equatable {
    public let sourceURL: String
    public let mimeType: String?
    public let width: Int
    public let height: Int
    public let byteCount: Int?
    public let assetFilename: String?
    public let blockedReason: String?
}

public struct GrabElementValue: Codable, Equatable {
    public let tagName: String
    public let summaryCSS: String
    public let sanitizedHTML: String?
}

public struct GrabItem: Codable, Identifiable, Equatable {
    public let id: String
    public let spaceId: String
    public let kind: GrabItemKind
    public var title: String
    public let sourceURL: String
    public let capturedAt: Date
    public let color: GrabColorValue?
    public let typography: GrabTypographyValue?
    public let text: String?
    public let linkURL: String?
    public let image: GrabImageValue?
    public let svgMarkup: String?
    public let element: GrabElementValue?
    public var notes: String?
}

/// Transient inspection payload emitted by the on-demand page overlay when the user clicks an element.
public struct GrabInspectCandidate: Equatable {
    public let tagName: String
    public let sourceURL: String
    public let limitation: String?
    public let color: GrabColorValue?
    public let typography: GrabTypographyValue?
    public let text: String?
    public let linkURL: String?
    public let imageURL: String?
    public let imageWidth: Int
    public let imageHeight: Int
    public let svgMarkup: String?
    public let summaryCSS: String?
    public let sanitizedHTML: String?
}

enum GrabSecurity {
    static let maxItemsPerSpace = 120
    static let maxTotalItems = 400
    static let maxImageBytes = 5 * 1024 * 1024
    static let maxTextBytes = 64 * 1024
    static let maxMarkupBytes = 256 * 1024
    static let allowedImageMIMEs: Set<String> = [
        "image/png", "image/jpeg", "image/jpg", "image/webp", "image/gif", "image/svg+xml", "image/avif"
    ]

    private static let sensitiveQueryKeys: Set<String> = [
        "token", "access_token", "refresh_token", "id_token", "auth", "apikey", "api_key",
        "key", "secret", "password", "passwd", "pass", "session", "sessionid", "sid",
        "cookie", "jwt", "bearer", "code", "sig", "signature", "x-amz-signature",
        "x-amz-security-token", "x-amz-credential"
    ]

    static func sanitizedOriginURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else { return "" }
        guard let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return "" }
        components.user = nil
        components.password = nil
        components.fragment = nil
        if let items = components.queryItems, !items.isEmpty {
            let filtered = items.filter { !sensitiveQueryKeys.contains($0.name.lowercased()) }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        return components.string ?? ""
    }

    static func sanitizedFilename(_ raw: String, fallback: String = "asset") -> String {
        let base = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "..", with: "-")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: ".- "))
        let bounded = String(collapsed.prefix(80))
        return bounded.isEmpty ? fallback : bounded
    }

    static func boundedUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var result = ""
        result.reserveCapacity(min(text.count, maxBytes))
        var count = 0
        for ch in text {
            let len = String(ch).utf8.count
            if count + len > maxBytes { break }
            result.append(ch)
            count += len
        }
        return result
    }

    static func sanitizeSVG(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased().contains("<svg") else { return nil }
        var sanitized = boundedUTF8(trimmed, maxBytes: maxMarkupBytes)
        let dangerousTags = [
            #"(?is)<script\b[^>]*>.*?</script>"#,
            #"(?is)<foreignObject\b[^>]*>.*?</foreignObject>"#,
            #"(?is)<iframe\b[^>]*>.*?</iframe>"#,
            #"(?is)<object\b[^>]*>.*?</object>"#,
            #"(?is)<embed\b[^>]*?/?>"#,
            #"(?is)<form\b[^>]*>.*?</form>"#
        ]
        for pattern in dangerousTags {
            sanitized = sanitized.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        // Strip inline event handlers (on*) and external href/xlink:href references
        sanitized = sanitized.replacingOccurrences(
            of: #"(?is)\s+on[a-z0-9_-]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            with: "",
            options: .regularExpression
        )
        sanitized = sanitized.replacingOccurrences(
            of: #"(?is)\s+(?:xlink:)?href\s*=\s*(?:"\s*(?:https?:|//|javascript:|data:text/html)[^"]*"|'\s*(?:https?:|//|javascript:|data:text/html)[^']*')"#,
            with: "",
            options: .regularExpression
        )
        sanitized = sanitized.replacingOccurrences(
            of: #"(?is)javascript\s*:"#,
            with: "",
            options: .regularExpression
        )
        return sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sanitizeInertHTML(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var sanitized = boundedUTF8(trimmed, maxBytes: maxMarkupBytes)
        let dangerousTags = [
            #"(?is)<script\b[^>]*>.*?</script>"#,
            #"(?is)<style\b[^>]*>.*?</style>"#,
            #"(?is)<iframe\b[^>]*>.*?</iframe>"#,
            #"(?is)<object\b[^>]*>.*?</object>"#,
            #"(?is)<embed\b[^>]*?/?>"#,
            #"(?is)<form\b[^>]*>.*?</form>"#,
            #"(?is)<input\b[^>]*?/?>"#,
            #"(?is)<textarea\b[^>]*>.*?</textarea>"#,
            #"(?is)<select\b[^>]*>.*?</select>"#
        ]
        for pattern in dangerousTags {
            sanitized = sanitized.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let sensitiveAttrs = [
            #"(?is)\s+on[a-z0-9_-]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            #"(?is)\s+(?:value|autocomplete|nonce|integrity)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            #"(?is)\s+data-[a-z0-9_-]*(?:token|auth|secret|session|user|email|pass|key)[a-z0-9_-]*\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#
        ]
        for pattern in sensitiveAttrs {
            sanitized = sanitized.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        sanitized = sanitized.replacingOccurrences(
            of: #"(?is)javascript\s*:"#,
            with: "",
            options: .regularExpression
        )
        return sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func imageExtension(for mime: String?, url: String) -> String {
        switch mime?.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/webp": return "webp"
        case "image/gif": return "gif"
        case "image/svg+xml": return "svg"
        case "image/avif": return "avif"
        default:
            let ext = URL(string: url)?.pathExtension.lowercased() ?? ""
            return ["png", "jpg", "jpeg", "webp", "gif", "svg", "avif"].contains(ext) ? ext : "png"
        }
    }
}

/// Manages local Grab Shelf metadata and bounded image assets per profile.
final class GrabShelfStore {
    private let rootDirectory: URL?
    private let metadataFile: URL?
    private let assetsDirectory: URL?
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private(set) var items: [GrabItem] = []

    init(profileRoot: URL?) {
        self.rootDirectory = profileRoot
        self.metadataFile = profileRoot?.appendingPathComponent("grab-shelf.json")
        self.assetsDirectory = profileRoot?.appendingPathComponent("grab-assets", isDirectory: true)
        thumbnailCache.countLimit = 64
        thumbnailCache.totalCostLimit = 24 * 1024 * 1024
        load()
    }

    func items(for spaceId: String) -> [GrabItem] {
        items.filter { $0.spaceId == spaceId }
    }

    func assetURL(for item: GrabItem) -> URL? {
        guard let assetsDirectory, let filename = item.image?.assetFilename else { return nil }
        let safeSpace = GrabSecurity.sanitizedFilename(item.spaceId, fallback: "space")
        let safeName = GrabSecurity.sanitizedFilename(filename, fallback: "image.png")
        let file = assetsDirectory.appendingPathComponent(safeSpace, isDirectory: true).appendingPathComponent(safeName)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func thumbnail(for item: GrabItem) -> NSImage? {
        guard let file = assetURL(for: item) else { return nil }
        let key = file.path as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOf: file) else { return nil }
        let cost = Int(image.size.width * image.size.height * 4)
        thumbnailCache.setObject(image, forKey: key, cost: max(1, cost))
        return image
    }

    @discardableResult
    func saveImageAsset(_ data: Data, spaceId: String, itemId: String, fileExtension: String) -> String? {
        guard data.count <= GrabSecurity.maxImageBytes, let assetsDirectory else { return nil }
        let safeSpace = GrabSecurity.sanitizedFilename(spaceId, fallback: "space")
        let dir = assetsDirectory.appendingPathComponent(safeSpace, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let ext = GrabSecurity.sanitizedFilename(fileExtension, fallback: "png")
        let filename = "\(GrabSecurity.sanitizedFilename(itemId, fallback: "img")).\(ext)"
        let target = dir.appendingPathComponent(filename)
        do {
            try data.write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return filename
        } catch {
            return nil
        }
    }

    @discardableResult
    func add(_ item: GrabItem) -> Bool {
        guard items.count < GrabSecurity.maxTotalItems else { return false }
        let spaceCount = items.reduce(into: 0) { if $1.spaceId == item.spaceId { $0 += 1 } }
        guard spaceCount < GrabSecurity.maxItemsPerSpace else { return false }
        items.insert(item, at: 0)
        persist()
        return true
    }

    func updateNotes(id: String, notes: String?) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let cleaned = notes.map { GrabSecurity.boundedUTF8($0.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: 4096) }
        items[idx].notes = (cleaned?.isEmpty == true) ? nil : cleaned
        persist()
    }

    func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let removed = items.filter { ids.contains($0.id) }
        for item in removed {
            if let file = assetURL(for: item) {
                thumbnailCache.removeObject(forKey: file.path as NSString)
                try? FileManager.default.removeItem(at: file)
            }
        }
        items.removeAll { ids.contains($0.id) }
        persist()
    }

    func clear(spaceId: String) {
        let ids = Set(items.filter { $0.spaceId == spaceId }.map(\.id))
        remove(ids: ids)
    }

    private func load() {
        guard let metadataFile, let data = try? Data(contentsOf: metadataFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([GrabItem].self, from: data) {
            items = decoded
        }
    }

    private func persist() {
        guard let metadataFile, let rootDirectory else { return }
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: metadataFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadataFile.path)
    }
}
