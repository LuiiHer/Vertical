import Foundation

@main
enum QuickSearchChecks {
    static func main() throws {
        let featured = QuickSearchCatalog.featured
        let builtIns = QuickSearchShortcut.builtIns
        for shortcut in builtIns {
            precondition(QuickSearchShortcut.isValidTemplate(shortcut.template))
            for keyword in shortcut.keywords {
                precondition(featured.exact(keyword.uppercased()) == shortcut)
            }
        }
        precondition(QuickSearchShortcut.commandParts("  Yt   Swift UI")?.query == "Swift UI")
        for input in ["", "y", "youtu", "youtube.com", "not yt"] {
            precondition(featured.exact(input) == nil)
        }

        for invalid in [
            "http://example.com/?q={query}", "javascript:{query}", "file:///tmp/{query}",
            "https://example.com/?q=plain", "https:///search?q={query}",
            "https://user@example.com/?q={query}", "https://user:pass@example.com/{query}",
            "https://{query}.example.com/", "https://example.com:{query}/",
            "https://example.com:99999/{query}", "https://example.com:/{query}",
            "https://example..com/{query}", "https://-example.com/{query}",
            "https://example.com\\other.test/{query}", "https://%65xample.com/{query}",
            "https://example.com/?q={query}&broken=%XX", "https://example.com/a b/{query}",
            "https://example.com/\n{query}",
        ] {
            precondition(!QuickSearchShortcut.isValidTemplate(invalid), invalid)
        }
        let query = "café ☕?&#+%=/"
        let shortcut = builtIns[0]
        let url = shortcut.destination(for: query)!
        precondition(url.absoluteString == "https://chatgpt.com/?q=caf%C3%A9%20%E2%98%95%3F%26%23%2B%25%3D%2F")
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        precondition(components.queryItems == [URLQueryItem(name: "q", value: query)])
        precondition(components.fragment == nil)
        precondition(shortcut.destination(for: "") == nil)

        let gemini = featured.exact("gemini")!.request(for: query)!
        precondition(gemini.url?.absoluteString == "https://gemini.google.com/prompt")
        precondition(gemini.value(forHTTPHeaderField: "X-Omnibox-Gemini") == "caf%C3%A9%20%E2%98%95%3F%26%23%2B%25%3D%2F")
        precondition(shortcut.request(for: query)?.allHTTPHeaderFields?.isEmpty != false)

        let custom = QuickSearchShortcut.custom(id: UUID().uuidString, name: "Docs", keyword: " DOC ",
                                               template: "https://example.com:443/find/{query}?source=vertical")!
        precondition(custom.destination(for: query)?.host == "example.com")
        precondition(custom.destination(for: "a/b")?.absoluteString == "https://example.com:443/find/a%2Fb?source=vertical")
        precondition(featured.exact("doc", custom: [custom]) == custom)
        var reserved = custom.configEntry
        reserved["keyword"] = "GPT"
        reserved["id"] = UUID().uuidString
        let overrides = QuickSearchShortcut.customShortcuts(from: [reserved, custom.configEntry, custom.configEntry])
        precondition(overrides.count == 2)
        precondition(featured.exact("gpt", custom: overrides) == overrides[0])
        precondition(featured.exact("chatgpt", custom: overrides) == builtIns[0])
        precondition(overrides[0].accent == builtIns[0].accent)
        precondition(featured.bang("!Gh swift ui")?.query == "swift ui")
        precondition(featured.bang("swift ui !GH")?.shortcut.name == "GitHub")
        precondition(featured.bang(" !gpt   café & tea ", custom: overrides)?.shortcut == overrides[0])
        for input in ["!yt", "!unknown text", "text !yt middle", "test!yt", "https://example.com/!gh"] {
            precondition(featured.bang(input) == nil)
        }
        let template = "https://example.com/?a={query}&b={query}"
        let repeated = QuickSearchShortcut.custom(id: UUID().uuidString, name: "Repeat", keyword: "repeat", template: template)!
        precondition(repeated.destination(for: "&x=#")?.absoluteString == "https://example.com/?a=%26x%3D%23&b=%26x%3D%23")
        let legacy = QuickSearchShortcut.custom(id: UUID().uuidString, name: "Legacy", keyword: "legacy",
                                                 template: "https://example.com/?q=%s")!
        precondition(legacy.destination(for: query)?.absoluteString == url.absoluteString.replacingOccurrences(of: "chatgpt.com", with: "example.com"))

        let unsafe = Data("""
            [{"s":"Bad","ts":["bad"],"u":"http://example.com/?q=%s"},
             {"s":"Credential","ts":["cred"],"u":"https://u:p@example.com/?q=%s"},
             {"s":"Host","ts":["host"],"u":"https://%s.example.com/"},
             {"s":"Good","ts":["good"],"u":"https://example.com/?q=%s"}]
            """.utf8)
        let filtered = try QuickSearchCatalog(data: unsafe)
        precondition(filtered.shortcutCount == builtIns.count + 1 && filtered.exact("good")?.domain == "example.com")
        precondition(filtered.exact("bad") == nil && filtered.exact("cred") == nil && filtered.exact("host") == nil)

        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let entries = try JSONDecoder().decode([QuickSearchCatalog.Entry].self, from: data)
        precondition(entries.count > 10_000 && entries.allSatisfy { $0 == $0.sanitized })
        let catalog = try QuickSearchCatalog(data: data)
        precondition(catalog.shortcutCount > 10_000 && catalog.keywordCount > 13_000)
        precondition(catalog.exact("gh")?.template == builtIns[2].template)
        precondition(catalog.exact("CHAT") == builtIns[0])
        precondition(catalog.suggestions("chat", custom: []).first?.shortcut == builtIns[0])
        precondition(catalog.exact("5")?.domain == "fiverr.com")
        precondition(catalog.bang("vector assets !5")?.query == "vector assets")
        precondition(catalog.search("fiverr.com").first?.name == "Fiverr")
        precondition(catalog.search("").count == 40)

        let time = ProcessInfo.processInfo.systemUptime
        var hits = 0
        for _ in 0..<2_000 {
            hits += catalog.suggestions("git", custom: []).count
            if catalog.exact("5") != nil { hits += 1 }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - time
        precondition(hits == 16_000 && elapsed < 2, "2,000 lookup pairs took \(elapsed) seconds")
        precondition(catalog.suggestions("git", custom: []).first?.shortcut.name == "GitHub")
        print("Quick Search checks passed (\(catalog.shortcutCount) destinations, \(catalog.keywordCount) keywords, 2,000 lookup pairs in \(elapsed)s)")
    }
}
