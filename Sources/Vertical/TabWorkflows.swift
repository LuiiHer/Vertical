import Foundation

enum TabSweep: String, CaseIterable {
    static let preference = "tabSweep"
    case off, twelveHours = "12h", oneDay = "24h", oneWeek = "7d"

    func isDue(lastUsed: Date, now: Date) -> Bool {
        switch self {
        case .off: return false
        case .twelveHours: return now.timeIntervalSince(lastUsed) >= 43_200
        case .oneDay: return now.timeIntervalSince(lastUsed) >= 86_400
        case .oneWeek: return now.timeIntervalSince(lastUsed) >= 604_800
        }
    }
}

enum SpaceRouting {
    static let preference = "spaceRouting"

    static func pattern(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let wildcard = value.hasPrefix("*.")
        let rawHost = wildcard ? String(value.dropFirst(2)) : value
        guard let host = SiteIdentity.host(rawHost), host.contains(".") else { return nil }
        return wildcard ? "*." + host : host
    }

    static func destination(for url: URL, rules: [String: String], validSpace: (String) -> Bool) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, let host = url.host.flatMap(SiteIdentity.host) else { return nil }
        if let exact = rules[host], validSpace(exact) { return exact }
        let labels = host.split(separator: ".")
        for index in labels.indices.dropFirst() {
            let suffix = labels[index...].joined(separator: ".")
            if let space = rules["*." + suffix], validSpace(space) { return space }
        }
        return nil
    }
}

struct ArchivedTab: Identifiable, Codable, Equatable {
    let id: String
    let url: String
    let title: String
    let customTitle: String?
    let spaceID: String
    let groupID: String?
    let storeID: UUID?
    let isMuted: Bool?
    let archivedAt: Date

    var displayTitle: String { customTitle ?? (title.isEmpty ? url : title) }

    func matches(_ query: String) -> Bool {
        query.isEmpty || displayTitle.localizedStandardContains(query) || url.localizedStandardContains(query)
    }
}

final class TabWorkflowState {
    var sweep: TabSweep
    var routes: [String: String]
    var archive: [ArchivedTab]
    // WebKit state is opaque and may contain page or form data. Keep it in memory.
    var interactionStates: [String: Any] = [:]

    init(sweep: TabSweep = .off, routes: [String: String] = [:], archive: [ArchivedTab] = []) {
        self.sweep = sweep
        self.routes = routes
        self.archive = archive
    }
}
