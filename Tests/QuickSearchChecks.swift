import Foundation

@main
enum QuickSearchChecks {
    static func main() {
        let builtIns = QuickSearchShortcut.builtIns
        for shortcut in builtIns {
            precondition(QuickSearchShortcut.isValidTemplate(shortcut.template))
            for keyword in shortcut.keywords {
                precondition(QuickSearchShortcut.match(keyword.uppercased(), in: builtIns)?.shortcut == shortcut)
            }
        }
        precondition(QuickSearchShortcut.match("  Yt   Swift UI", in: builtIns)?.query == "Swift UI")
        for input in ["", "y", "youtu", "youtube.com", "not yt"] {
            precondition(QuickSearchShortcut.match(input, in: builtIns) == nil)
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

        let custom = QuickSearchShortcut.custom(id: UUID().uuidString, name: "Docs", keyword: " DOC ",
                                               template: "https://example.com:443/find/{query}?source=vertical")!
        precondition(custom.destination(for: query)?.host == "example.com")
        precondition(custom.destination(for: "a/b")?.absoluteString == "https://example.com:443/find/a%2Fb?source=vertical")
        precondition(QuickSearchShortcut.match("doc", in: [custom])?.shortcut == custom)
        var reserved = custom.configEntry
        reserved["keyword"] = "GPT"
        precondition(QuickSearchShortcut.customShortcuts(from: [reserved, custom.configEntry, custom.configEntry]) == [custom])
        let template = "https://example.com/?a={query}&b={query}"
        let repeated = QuickSearchShortcut.custom(id: UUID().uuidString, name: "Repeat", keyword: "repeat", template: template)!
        precondition(repeated.destination(for: "&x=#")?.absoluteString == "https://example.com/?a=%26x%3D%23&b=%26x%3D%23")
        print("Quick Search checks passed")
    }
}
