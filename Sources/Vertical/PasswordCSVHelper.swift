import Foundation

struct ParsedPasswordCredential: Equatable {
    let origin: String
    let username: String
    let password: String
}

struct PasswordCSVImportResult: Equatable {
    let imported: Int
    let duplicated: Int
    let skippedMalformed: Int
    let failed: Int
}

/// RFC 4180-compliant CSV parser/serializer for browser password exports (Chrome, Edge, Brave,
/// 1Password, Bitwarden, Firefox, Safari). Never logs plaintext passwords or writes temp files.
enum PasswordCSVHelper {
    static func parseCSVRows(_ text: String) -> [[String]] {
        let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var i = cleaned.startIndex

        while i < cleaned.endIndex {
            let c = cleaned[i]
            if inQuotes {
                if c == "\"" {
                    let next = cleaned.index(after: i)
                    if next < cleaned.endIndex, cleaned[next] == "\"" {
                        field.append("\"")
                        i = cleaned.index(after: next)
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    row.append(field)
                    field = ""
                } else if c == "\r\n" || c == "\r" || c == "\n" {
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                } else {
                    field.append(c)
                }
            }
            i = cleaned.index(after: i)
        }
        if inQuotes {
            // Unclosed quote on trailing row: treat trailing row as malformed by returning empty if nothing else
            return rows
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) }
    }

    static func parseCredentials(from csvText: String) -> (credentials: [ParsedPasswordCredential], skippedMalformed: Int) {
        let rows = parseCSVRows(csvText)
        guard let header = rows.first else { return ([], 0) }
        let normalized = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        let urlIdx = normalized.firstIndex(where: { ["url", "login_uri", "website", "origin", "uri"].contains($0) })
        let userIdx = normalized.firstIndex(where: { ["username", "login_username", "user", "email", "account"].contains($0) })
        let passIdx = normalized.firstIndex(where: { ["password", "login_password", "pass"].contains($0) })

        guard let uIdx = urlIdx, let aIdx = userIdx, let pIdx = passIdx else {
            return ([], max(0, rows.count - 1))
        }

        var results: [ParsedPasswordCredential] = []
        var skipped = 0
        for row in rows.dropFirst() {
            let maxIdx = max(uIdx, max(aIdx, pIdx))
            guard row.count > maxIdx else {
                skipped += 1
                continue
            }
            let rawURL = row[uIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            let username = row[aIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            let password = row[pIdx]
            guard let origin = normalizedOrigin(from: rawURL), !username.isEmpty, !password.isEmpty else {
                skipped += 1
                continue
            }
            results.append(ParsedPasswordCredential(origin: origin, username: username, password: password))
        }
        return (results, skipped)
    }

    static func normalizedOrigin(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.user == nil,
              url.password == nil,
              let host = url.host, !host.isEmpty else {
            return nil
        }
        if let port = url.port {
            return "\(scheme)://\(host.lowercased()):\(port)"
        }
        return "\(scheme)://\(host.lowercased())"
    }

    static func escapeCSVField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    /// Neutralizes spreadsheet formula triggers on exported metadata cells while keeping passwords verbatim.
    static func escapeCSVMetadataField(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let formulaPrefixes: [Character] = ["=", "+", "-", "@", "\t", "\r"]
        if let first = value.first, formulaPrefixes.contains(first) ||
            (trimmed.first.map { formulaPrefixes.contains($0) } == true) {
            return escapeCSVField("'" + value)
        }
        return escapeCSVField(value)
    }

    static func serializeCSV(_ entries: [(origin: String, username: String, password: String)]) -> String {
        var lines = ["name,url,username,password"]
        for entry in entries {
            let name = URL(string: entry.origin)?.host ?? entry.origin
            let row = [
                escapeCSVMetadataField(name),
                escapeCSVMetadataField(entry.origin),
                escapeCSVMetadataField(entry.username),
                escapeCSVField(entry.password)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
