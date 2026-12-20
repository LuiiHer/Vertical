import Darwin
import Foundation

/// Pure defensive validators and sanitizers shared across navigation, storage, downloads, and extension hosts.
enum SecuritySanitizers {
    static let maxDownloadedImageBytes = 50 * 1024 * 1024
    static let maxMigrationSQLiteBytes: UInt64 = 512 * 1024 * 1024

    private static let wallpaperMIMEExtensions: [String: String] = [
        "image/png": "png",
        "image/jpeg": "jpg",
        "image/jpg": "jpg",
        "image/webp": "webp",
        "image/gif": "gif",
        "image/tiff": "tiff",
        "image/heic": "heic",
        "image/heif": "heif",
        "image/bmp": "bmp",
        "image/avif": "avif"
    ]

    /// Strips path separators, directional overrides, control characters, and leading dots from suggested download filenames.
    static func sanitizedDownloadFilename(_ raw: String, fallback: String = "Descarga") -> String {
        let components = raw
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
        guard let lastComponent = components.last else { return fallback }

        var cleanedScalars: [Unicode.Scalar] = []
        cleanedScalars.reserveCapacity(lastComponent.unicodeScalars.count)
        for scalar in String(lastComponent).unicodeScalars {
            if isForbiddenFilenameScalar(scalar) { continue }
            if scalar == ":" {
                cleanedScalars.append("-")
                continue
            }
            cleanedScalars.append(scalar)
        }

        var candidate = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while candidate.hasPrefix(".") {
            candidate.removeFirst()
        }
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !candidate.isEmpty, candidate != ".", candidate != ".." else {
            return fallback
        }
        return clampFilenameLength(candidate, maxUTF16: 200)
    }

    private static func isForbiddenFilenameScalar(_ scalar: Unicode.Scalar) -> Bool {
        if CharacterSet.controlCharacters.contains(scalar) { return true }
        switch scalar.value {
        case 0x061C,           // Arabic Letter Mark
             0x200E, 0x200F,   // LRM, RLM
             0x202A...0x202E,  // Bidi embeddings / overrides (includes RTLO U+202E)
             0x2066...0x2069:  // Bidi isolates
            return true
        default:
            return false
        }
    }

    private static func clampFilenameLength(_ name: String, maxUTF16: Int) -> String {
        guard name.utf16.count > maxUTF16 else { return name }
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, ext.utf16.count <= 16 {
            let dotExt = "." + ext
            let stemBudget = max(1, maxUTF16 - dotExt.utf16.count)
            let stem = String(name.prefix(stemBudget))
            if !stem.isEmpty {
                return stem + dotExt
            }
        }
        return String(name.prefix(maxUTF16))
    }

    static func isContextImageDownloadURL(_ url: URL) -> Bool {
        validatedHTTPURL(url) != nil || url.scheme?.lowercased() == "blob"
            || url.absoluteString.lowercased().hasPrefix("data:image/")
    }

    static func downloadDestinationExists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    static func nonemptyDownloadSize(at url: URL) -> Int64? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0 else { return nil }
        return info.st_size
    }

    /// Returns true only when `url` points directly to a regular file (never a symlink, FIFO, or device), within optional byte limits.
    static func isRegularNonSymlinkFile(_ url: URL, maxBytes: UInt64? = nil) -> Bool {
        guard url.isFileURL else { return false }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return false }
        if let maxBytes {
            return st.st_size >= 0 && UInt64(st.st_size) <= maxBytes
        }
        return true
    }

    /// Returns true only when `url` resolves canonically inside `rootDir` (resolving parent symlinks) and is itself a regular non-symlink file.
    static func isContainedRegularFile(_ url: URL, inside rootDir: URL) -> Bool {
        guard isRegularNonSymlinkFile(url) else { return false }
        let canonicalRoot = rootDir.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalTarget = url.resolvingSymlinksInPath().standardizedFileURL.path
        return canonicalTarget.hasPrefix(canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/")
    }

    /// Validates configured download directory preference values without following symlinks.
    static func isSafeDirectoryPath(_ raw: String) -> Bool {
        if raw.isEmpty { return true }
        guard raw.count <= 1024,
              raw.hasPrefix("/"),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return false
        }
        let segments = raw.split(separator: "/", omittingEmptySubsequences: true)
        if segments.contains("..") || segments.contains(".") {
            return false
        }
        var st = stat()
        if lstat(raw, &st) == 0 {
            return (st.st_mode & S_IFMT) == S_IFDIR
        }
        return true
    }

    /// Normalizes and validates explicit credential origins to `http(s)://host[:port]` without credentials, paths, or query components.
    static func validatedCredentialOrigin(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespaces.contains($0) }),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/" else {
            return nil
        }
        if let port = components.port, !(1...65535).contains(port) {
            return nil
        }
        let portSuffix = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(rawHost)\(portSuffix)"
    }

    /// Validates `customSearchURL` edits while permitting progressive typing of `http`/`https` prefixes in Settings.
    static func isValidCustomSearchTemplate(_ raw: String) -> Bool {
        if raw.isEmpty { return true }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 2048,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return false
        }
        let lower = trimmed.lowercased()
        if lower.contains("://") {
            return lower.hasPrefix("http://") || lower.hasPrefix("https://")
        }
        if let colonIndex = lower.firstIndex(of: ":") {
            let prefix = String(lower[..<colonIndex])
            return "https".hasPrefix(prefix) || "http".hasPrefix(prefix)
        }
        return "https://".hasPrefix(lower) || "http://".hasPrefix(lower)
    }

    /// Returns `url` only for `http`/`https` targets with a non-empty host and no embedded userinfo.
    static func validatedHTTPURL(_ url: URL?) -> URL? {
        guard let url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return nil
        }
        return url
    }

    /// Resolves a safe raster image file extension from a server Content-Type MIME header.
    static func safeImageExtension(mimeType: String?) -> String? {
        guard let rawMIME = mimeType?.split(separator: ";").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() else {
            return nil
        }
        return wallpaperMIMEExtensions[rawMIME]
    }

    /// Strictly matches a WKSecurityOrigin tuple `(protocol, host, port)` against a page `URL`.
    static func matchingSecurityOrigin(scheme: String, host: String, port: Int, against url: URL) -> Bool {
        let normFrameScheme = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normFrameHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normFrameScheme.isEmpty,
              !normFrameHost.isEmpty,
              let urlScheme = url.scheme?.lowercased(),
              urlScheme == "http" || urlScheme == "https",
              let urlHost = url.host?.lowercased(),
              !urlHost.isEmpty,
              normFrameScheme == urlScheme,
              normFrameHost == urlHost else {
            return false
        }
        let defaultPort = urlScheme == "https" ? 443 : 80
        let effectiveFramePort = port == 0 ? defaultPort : port
        let effectiveURLPort = url.port ?? defaultPort
        return effectiveFramePort == effectiveURLPort
    }

    /// Rejects CR/LF/NUL and ASCII control characters from HTTP/WebSocket header values.
    static func sanitizedHeaderToken(_ raw: String?) -> String? {
        guard let raw else { return nil }
        guard !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Neutralizes CSS comment delimiters and line breaks before embedding metadata into exported stylesheets.
    static func sanitizedCSSCommentText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "/*", with: "/ *")
            .replacingOccurrences(of: "*/", with: "* /")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
