import Foundation

struct QuickSearchCatalog: Sendable {
    struct Entry: Codable, Equatable {
        let name: String
        let keywords: [String]
        let template: String

        enum CodingKeys: String, CodingKey {
            case name = "s", keywords = "ts", template = "u"
        }

        var sanitized: Self? {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let template = QuickSearchShortcut.normalizedTemplate(template)
            let keywords = keywords.compactMap(QuickSearchShortcut.normalizedKeyword)
            guard QuickSearchShortcut.validName(name), !keywords.isEmpty,
                  QuickSearchShortcut.isValidTemplate(template) else { return nil }
            return Self(name: name, keywords: keywords, template: template)
        }
    }

    private struct SearchRow: Sendable {
        let shortcut: QuickSearchShortcut
        let text: String
    }

    private let byKeyword: [String: QuickSearchShortcut]
    private let sortedKeywords: [String]
    private let rows: [SearchRow]
    let shortcutCount: Int
    var keywordCount: Int { byKeyword.count }

    static let featured = Self(entries: [])

    init(data: Data) throws {
        try self.init(entries: JSONDecoder().decode([Entry].self, from: data))
    }

    private init(entries: [Entry]) {
        let entries = entries.compactMap(\.sanitized)
        var lookup: [String: QuickSearchShortcut] = [:]
        var reserved = Set(QuickSearchShortcut.builtIns.flatMap(\.keywords))
        var shortcuts = QuickSearchShortcut.builtIns.map { featured in
            let aliases = entries.lazy.filter { $0.template == featured.template }.flatMap(\.keywords)
                .filter { reserved.insert($0).inserted }
            let shortcut = QuickSearchShortcut(id: featured.id, name: featured.name,
                                               keywords: featured.keywords + aliases, template: featured.template,
                                               accent: featured.accent)
            for keyword in shortcut.keywords { lookup[keyword] = shortcut }
            return shortcut
        }
        for entry in entries {
            var seen = Set<String>()
            let keywords = entry.keywords.filter { lookup[$0] == nil && seen.insert($0).inserted }
            guard let first = keywords.first else { continue }
            let shortcut = QuickSearchShortcut(id: first, name: entry.name, keywords: keywords,
                                               template: entry.template, accent: 0x5752A3)
            for keyword in keywords { lookup[keyword] = shortcut }
            shortcuts.append(shortcut)
        }
        byKeyword = lookup
        sortedKeywords = lookup.keys.sorted()
        rows = shortcuts.map {
            SearchRow(shortcut: $0, text: ([$0.name, $0.domain] + $0.keywords).joined(separator: " ").lowercased())
        }
        shortcutCount = shortcuts.count
    }

    func exact(_ keyword: String, custom: [QuickSearchShortcut] = []) -> QuickSearchShortcut? {
        let keyword = keyword.lowercased()
        return custom.first { $0.keywords[0] == keyword } ?? byKeyword[keyword]
    }

    // Return the alias that matched so selecting a suggestion retains that alias's override.
    func suggestions(_ keyword: String, custom: [QuickSearchShortcut], limit: Int = 7) -> [(keyword: String, shortcut: QuickSearchShortcut)] {
        guard !keyword.isEmpty, limit > 0 else { return [] }
        var results: [(String, QuickSearchShortcut)] = []
        var seen = Set<String>()
        func append(_ key: String, _ shortcut: QuickSearchShortcut) {
            if results.count < limit, seen.insert(shortcut.id).inserted { results.append((key, shortcut)) }
        }
        if let match = exact(keyword, custom: custom) { append(keyword, match) }
        let overrides = Set(custom.map { $0.keywords[0] })
        for row in rows.prefix(QuickSearchShortcut.builtIns.count) {
            let shortcut = row.shortcut
            if let key = shortcut.keywords.first(where: { $0.hasPrefix(keyword) && !overrides.contains($0) }) {
                append(key, shortcut)
            }
        }
        for shortcut in custom where shortcut.keywords[0].hasPrefix(keyword) {
            append(shortcut.keywords[0], shortcut)
        }

        var low = 0
        var high = sortedKeywords.count
        while low < high {
            let middle = low + (high - low) / 2
            if sortedKeywords[middle] < keyword { low = middle + 1 } else { high = middle }
        }
        while low < sortedKeywords.count, results.count < limit {
            let key = sortedKeywords[low]
            guard key.hasPrefix(keyword) else { break }
            if !overrides.contains(key), let shortcut = byKeyword[key] { append(key, shortcut) }
            low += 1
        }
        return results
    }

    func search(_ input: String, limit: Int = 40) -> [QuickSearchShortcut] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array(rows.lazy.filter { query.isEmpty || $0.text.contains(query) }.prefix(limit).map(\.shortcut))
    }

    func bang(_ input: String, custom: [QuickSearchShortcut] = []) -> (shortcut: QuickSearchShortcut, query: String)? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = Self.prefixBang(input), let shortcut = exact(first.keyword, custom: custom) {
            return (shortcut, first.query)
        }
        guard let split = input.lastIndex(where: \.isWhitespace) else { return nil }
        let last = input[input.index(after: split)...]
        guard last.first == "!", let shortcut = exact(String(last.dropFirst()), custom: custom) else { return nil }
        let query = input[..<split].trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? nil : (shortcut, query)
    }

    private static func prefixBang(_ input: String) -> (keyword: String, query: String)? {
        guard input.first == "!", let parts = QuickSearchShortcut.commandParts(input), !parts.query.isEmpty else { return nil }
        return (String(parts.keyword.dropFirst()), parts.query)
    }
}

@MainActor
enum BundledQuickSearchCatalog {
    private static var loading: Task<QuickSearchCatalog?, Never>?

    static func load() async -> QuickSearchCatalog? {
        if let loading { return await loading.value }
        guard let url = Bundle.main.url(forResource: "QuickSearchCatalog", withExtension: "json") else { return nil }
        let task = Task.detached(priority: .userInitiated) {
            try? QuickSearchCatalog(data: Data(contentsOf: url))
        }
        loading = task
        return await task.value
    }
}
