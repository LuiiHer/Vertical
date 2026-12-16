import Foundation

@main
struct CommandHistoryChecks {
    static func search(_ store: HistoryStore, _ input: String, limit: Int = 24, offset: Int = 0) async -> [HistoryRecord] {
        await withCheckedContinuation { continuation in
            store.searchCommandHistory(input, limit: limit, offset: offset) {
                precondition(Thread.isMainThread)
                continuation.resume(returning: $0)
            }
        }
    }

    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-check-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        var store: HistoryStore? = HistoryStore(directory: dir)
        let developer = "https://developer.apple.com/documentation/"
        store!.migrateLegacyHistory([["url": "https://legacy.example/", "title": "Legacy fixture", "visitedAt": 1.0]])
        for visit in 2...20 {
            store!.recordVisit(url: developer, title: "Apple Developer Documentation", visitedAt: Double(visit))
        }
        store!.recordVisit(url: "https://developer.apple.com.example/", title: "Developer tools", visitedAt: 21)
        store!.recordVisit(url: "https://elsewhere.example/developer", title: "Developer articles", visitedAt: 22)
        store!.recordVisit(url: "https://literal.example/", title: "100% _literal !", visitedAt: 23)
        store!.flush()
        let writer = HistoryStore(directory: dir)
        for index in 0..<2_000 {
            let destination = index.isMultiple(of: 2) ? writer : store!
            destination.recordVisit(url: "https://recent.example/\(index)", title: "Recent fixture \(index)", visitedAt: Double(100 + index))
        }
        writer.flush()
        store!.flush()
        store = nil

        let reopened = HistoryStore(directory: dir)
        reopened.migrateLegacyHistory([["url": "https://unexpected.example/", "title": "Unexpected repeat", "visitedAt": 0.0]])
        let start = ContinuousClock.now
        for query in ["dev", "developer", "developer.apple.com", "apple documentation"] {
            let result = await search(reopened, query)
            precondition(result.first?.url == developer)
            precondition(result.filter { $0.url == developer }.count == 1)
        }
        print("Four developer searches across 2,023 retained records: \(start.duration(to: .now))")
        let literal = await search(reopened, "% _ !")
        precondition(literal.map(\.url) == ["https://literal.example/"])
        let injection = await search(reopened, "' OR 1=1 --")
        precondition(injection.isEmpty)
        async let first = search(reopened, "recent", limit: 10)
        async let second = search(reopened, "recent", limit: 10, offset: 10)
        async let legacy = search(reopened, "legacy fixture")
        async let unexpected = search(reopened, "unexpected repeat")
        let (pageOne, pageTwo, previous, repeatSeed) = await (first, second, legacy, unexpected)
        precondition(pageOne.count == 10 && pageTwo.count == 10 && previous.count == 1 && repeatSeed.isEmpty)
        precondition(Set(pageOne.map(\.id)).isDisjoint(with: pageTwo.map(\.id)))
        async let quickFirst = search(reopened, "dev")
        async let quickNext = search(reopened, "_literal")
        let (olderQuery, newerQuery) = await (quickFirst, quickNext)
        precondition(olderQuery.first?.url == developer && newerQuery.map(\.url) == ["https://literal.example/"])
        let capped = await search(reopened, "recent", limit: 500)
        precondition(capped.count == 60)
        reopened.deleteSince(msSinceEpoch: 0)
        reopened.flush()
        let afterClear = HistoryStore(directory: dir)
        afterClear.migrateLegacyHistory([["url": developer, "title": "Stale developer snapshot", "visitedAt": 2.0]])
        let cleared = await search(afterClear, "developer")
        precondition(cleared.isEmpty)
        print("PASS literals, URL deduplication, concurrent reads and writes, page limits, restart and one-time migration")
    }
}
