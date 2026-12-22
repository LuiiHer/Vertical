import Foundation

struct QuickSearchShortcut: Equatable, Identifiable, Sendable {
    static let enabledKey = "quickSearchEnabled"
    static let bangsKey = "quickSearchBangsEnabled"
    static let customKey = "quickSearchShortcuts"

    let id: String
    let name: String
    let keywords: [String]
    let template: String
    let accent: UInt32

    var domain: String { Self.templateComponents(template)?.host ?? "" }

    static let builtIns = [
        builtIn("ChatGPT", ["gpt", "chatgpt", "chat"], "https://chatgpt.com/?q={query}", 0x10A37F),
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

    static func commandParts(_ input: String) -> (keyword: String, query: String)? {
        let parts = input.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = parts.first else { return nil }
        return (first.lowercased(), parts.count == 2 ? String(parts[1].drop(while: \.isWhitespace)) : "")
    }

    static func custom(id: String, name: String, keyword: String, template: String) -> Self? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: id) != nil, validName(name),
              let keyword = normalizedKeyword(keyword.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let template = normalizedTemplate(template.trimmingCharacters(in: .whitespacesAndNewlines))
        guard isValidTemplate(template) else { return nil }
        let accent = builtIns.first { $0.keywords.contains(keyword) }?.accent ?? 0x5752A3
        return Self(id: id, name: name, keywords: [keyword], template: template, accent: accent)
    }

    static func normalizedKeyword(_ keyword: String) -> String? {
        guard (1...32).contains(keyword.utf8.count),
              keyword.allSatisfy({ $0.isLetter || $0.isNumber || "-_.+/@&'".contains($0) }) else { return nil }
        return keyword.lowercased()
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 100 && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    var configEntry: [String: String] {
        ["id": id, "name": name, "keyword": keywords[0], "template": template]
    }

    static func customShortcuts(from entries: [[String: String]]) -> [Self] {
        var keywords = Set<String>()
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

    static func normalizedTemplate(_ template: String) -> String {
        template.replacingOccurrences(of: "{searchTerms}", with: "{query}")
            .replacingOccurrences(of: "%s", with: "{query}")
    }

    static func isValidTemplate(_ template: String) -> Bool {
        templateComponents(normalizedTemplate(template)) != nil
    }

    private static func templateComponents(_ template: String) -> URLComponents? {
        guard template.utf8.count <= 2048, template.lowercased().hasPrefix("https://"),
              template.contains("{query}"), !template.contains("\\"),
              !template.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
              }) else { return nil }
        let authority = template.dropFirst(8).prefix { !"/?#".contains($0) }
        guard !authority.contains("{"), !authority.contains("%"),
              let components = URLComponents(
                string: template.replacingOccurrences(of: "{query}", with: "vertical-query"),
                encodingInvalidCharacters: false
              ),
              components.user == nil, components.password == nil,
              let host = components.host, SiteIdentity.host(host) != nil,
              !authority.hasSuffix(":"), components.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        return components.url == nil ? nil : components
    }

    private static let queryCharacters = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    func request(for query: String) -> URLRequest? {
        guard let url = destination(for: query) else { return nil }
        guard id == "gemini",
              let prompt = query.addingPercentEncoding(withAllowedCharacters: Self.queryCharacters),
              let endpoint = URL(string: "https://gemini.google.com/prompt") else { return URLRequest(url: url) }
        // Gemini's omnibox endpoint receives the prompt in a request header.
        var request = URLRequest(url: endpoint)
        request.setValue(prompt, forHTTPHeaderField: "X-Omnibox-Gemini")
        return request
    }

    func destination(for query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: Self.queryCharacters),
              !encoded.isEmpty else { return nil }
        return URLComponents(
            string: template.replacingOccurrences(of: "{query}", with: encoded),
            encodingInvalidCharacters: false
        )?.url
    }
}
