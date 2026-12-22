import Foundation

struct QuickSearchShortcut: Equatable, Identifiable {
    static let enabledKey = "quickSearchEnabled"
    static let customKey = "quickSearchShortcuts"

    let id: String
    let name: String
    let keywords: [String]
    let template: String
    let accent: UInt32

    static let builtIns = [
        builtIn("ChatGPT", ["gpt", "chatgpt"], "https://chatgpt.com/?q={query}", 0x10A37F),
        builtIn("YouTube", ["yt", "youtube"], "https://www.youtube.com/results?search_query={query}", 0xFF0033),
        builtIn("GitHub", ["gh", "github"], "https://github.com/search?q={query}", 0x24292F),
        builtIn("Wikipedia", ["wiki", "wikipedia"], "https://en.wikipedia.org/w/index.php?search={query}", 0x3366CC),
        builtIn("Perplexity", ["pplx", "perplexity"], "https://www.perplexity.ai/search?q={query}", 0x20808D),
        builtIn("Gemini", ["gemini"], "https://gemini.google.com/app?q={query}", 0x4E8DF5),
        builtIn("Reddit", ["reddit"], "https://www.reddit.com/search/?q={query}", 0xFF4500),
    ]

    private static func builtIn(_ name: String, _ keywords: [String], _ template: String, _ accent: UInt32) -> Self {
        Self(id: keywords[0], name: name, keywords: keywords, template: template, accent: accent)
    }

    static func match(_ input: String, in shortcuts: [Self]) -> (shortcut: Self, query: String)? {
        let parts = input.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let keyword = parts.first?.lowercased(),
              let shortcut = shortcuts.first(where: { $0.keywords.contains(keyword) }) else { return nil }
        return (shortcut, parts.count == 2 ? String(parts[1].drop(while: \.isWhitespace)) : "")
    }

    static func custom(id: String, name: String, keyword: String, template: String) -> Self? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: id) != nil, !name.isEmpty, name.count <= 60,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (1...32).contains(keyword.utf8.count),
              keyword.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              isValidTemplate(template) else { return nil }
        return Self(id: id, name: name, keywords: [keyword], template: template, accent: 0x5752A3)
    }

    var configEntry: [String: String] {
        ["id": id, "name": name, "keyword": keywords[0], "template": template]
    }

    static func customShortcuts(from entries: [[String: String]]) -> [Self] {
        var keywords = Set(builtIns.flatMap(\.keywords))
        var ids = Set<String>()
        return entries.compactMap { entry in
            guard let id = entry["id"], let name = entry["name"],
                  let keyword = entry["keyword"], let template = entry["template"],
                  let shortcut = custom(id: id, name: name, keyword: keyword, template: template),
                  !ids.contains(id), !keywords.contains(shortcut.keywords[0]) else { return nil }
            ids.insert(id)
            keywords.insert(shortcut.keywords[0])
            return shortcut
        }
    }

    static func isValidTemplate(_ template: String) -> Bool {
        guard template.utf8.count <= 2048, template.lowercased().hasPrefix("https://"),
              template.contains("{query}"), !template.contains("\\"),
              !template.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
              }) else { return false }
        let authority = template.dropFirst(8).prefix { !"/?#".contains($0) }
        guard !authority.contains("{"), !authority.contains("%"),
              let components = URLComponents(
                string: template.replacingOccurrences(of: "{query}", with: "vertical-query"),
                encodingInvalidCharacters: false
              ),
              components.user == nil, components.password == nil,
              let host = components.host, SiteIdentity.host(host) != nil,
              !authority.hasSuffix(":"), components.port.map({ (1...65535).contains($0) }) ?? true
        else { return false }
        return components.url != nil
    }

    private static let queryCharacters = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    func destination(for query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: Self.queryCharacters),
              !encoded.isEmpty else { return nil }
        return URLComponents(
            string: template.replacingOccurrences(of: "{query}", with: encoded),
            encodingInvalidCharacters: false
        )?.url
    }
}
