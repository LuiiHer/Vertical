import Foundation

// Compile with QuickSearch.swift, QuickSearchCatalog.swift and SiteIdentity.swift.
// Pass the pinned Helium JSON5 file, the output JSON and the output MIT notice.
@main
enum ImportQuickSearchCatalog {
    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 4 else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let source = try String(contentsOfFile: arguments[1], encoding: .utf8)
        let header = source.split(separator: "\n").prefix { $0.hasPrefix("//") }.map { line in
            line == "//" ? "" : String(line.dropFirst(3))
        }
        guard let licenseStart = header.firstIndex(of: "MIT License"),
              header.contains("Copyright (c) 2024 Kagi Search, 2026 imput") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let upstream = try decoder.decode([QuickSearchCatalog.Entry].self, from: Data(source.utf8))
        let entries = upstream.compactMap(\.sanitized)
        guard entries.count > 10_000 else { throw CocoaError(.fileReadCorruptFile) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let lines = try entries.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        try ("[\n" + lines.joined(separator: ",\n") + "\n]\n").write(toFile: arguments[2], atomically: true, encoding: .utf8)
        let license = header[licenseStart...].joined(separator: "\n").trimmingCharacters(in: .newlines)
        try (license + "\n").write(toFile: arguments[3], atomically: true, encoding: .utf8)
        print("Imported \(entries.count) of \(upstream.count) catalog entries")
    }
}
