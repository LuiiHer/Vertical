import Foundation

@main
struct TabWorkflowChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (policy, interval): (TabSweep, TimeInterval) in [
            (.twelveHours, 43_200), (.oneDay, 86_400), (.oneWeek, 604_800)
        ] {
            precondition(!policy.isDue(lastUsed: now - interval + 1, now: now))
            precondition(policy.isDue(lastUsed: now - interval, now: now))
            precondition(!policy.isDue(lastUsed: now + 1, now: now))
        }
        precondition(!TabSweep.off.isDue(lastUsed: .distantPast, now: now))

        precondition(SpaceRouting.pattern(" *.Example.COM. ") == "*.example.com")
        precondition(SpaceRouting.pattern("example.com") == "example.com")
        for invalid in ["", "*", "https://example.com", "example.com/path", "a.*.example.com",
                        "example.com:443", "example.com@other.com", "-abc.example.com"] {
            precondition(SpaceRouting.pattern(invalid) == nil)
        }
        let rules = [
            "example.com": "apex", "*.example.com": "wildcard", "*.docs.example.com": "docs",
            "a.docs.example.com": "exact", "other.com": "deleted"
        ]
        func target(_ raw: String) -> String? {
            SpaceRouting.destination(for: URL(string: raw)!, rules: rules) { $0 != "deleted" }
        }
        precondition(target("https://example.com") == "apex")
        precondition(target("https://DOCS.EXAMPLE.COM./path") == "wildcard")
        precondition(target("https://a.docs.example.com") == "exact")
        precondition(target("https://b.docs.example.com:8443") == "docs")
        precondition(target("https://fakeexample.com") == nil)
        precondition(target("https://example.com.evil.net") == nil)
        precondition(target("https://other.com") == nil)
        precondition(target("https://name@example.com") == nil)
        precondition(target("file://example.com") == nil)

        let entry = ArchivedTab(id: UUID().uuidString, url: "https://example.com/page",
                                title: "Page title", customTitle: "Résumé", spaceID: "work",
                                groupID: "group", storeID: UUID(), isMuted: true, archivedAt: now)
        precondition(entry.matches("resume"))
        precondition(entry.matches("EXAMPLE.com"))
        precondition(!entry.matches("unrelated"))
        let data = try JSONEncoder().encode([entry])
        let decoded = try JSONDecoder().decode([ArchivedTab].self, from: data)
        precondition(decoded == [entry])
        print("Tab workflow checks passed")
    }
}
