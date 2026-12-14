import Foundation

/// Universal, domain-independent unread badge parser inspired by Search's
/// `Unread.count` and `Glance.unread` heuristics (MIT).
/// - Uses an O(1) zero-allocation first-character fast-path to skip regex work on ordinary titles.
/// - Supports delimited leading counters `(N)`, `(N+)`, `[N]`, `[N+]`, `(•)`, `(*)`, `[•]`, `[*]`.
/// - Supports localized webmail inbox patterns such as `"Inbox (N) - ..."` and `"Recibidos (N) - ..."`.
/// - Rejects malformed tokens, zero counts, middle-of-title numbers, and likely calendar years (`1900...2100`)
///   unless paired with an explicit inbox/unread context.
enum UnreadTitleSignal {
    private static let leadingPrefix = #/^\s*(?:\(([0-9]{1,9}\+?|[•*])\)|\[([0-9]{1,9}\+?|[•*])\])\s+/#
    private static let inboxContext = #/^(?:Inbox|Notifications?|Unread|Bandeja de entrada|Notificaciones?|Sin leer|Recibidos|Entrada)(?:\b|$)/#.ignoresCase()
    private static let webmailFolderCount = #/^\s*(?:Inbox|Notifications?|Unread|Bandeja de entrada|Notificaciones?|Sin leer|Recibidos|Entrada)\s+(?:\(([0-9]{1,4}\+?)\)|\[([0-9]{1,4}\+?)\])(?:\s*(?:[-–—|·:]\s*|$))/#.ignoresCase()

    static func badge(title: String, host: String?) -> TabBadge? {
        guard !title.isEmpty, title.utf8.count <= 2048,
              let firstIdx = title.firstIndex(where: { !$0.isWhitespace }) else { return nil }
        let firstChar = title[firstIdx]

        // 1. Universal leading delimited badge: `(N)`, `(N+)`, `[N]`, `[N+]`, `(•)`, `(*)`, `[•]`, `[*]`
        if firstChar == "(" || firstChar == "[" {
            let trimmed = title[firstIdx...]
            if let match = trimmed.prefixMatch(of: leadingPrefix),
               let token = match.1 ?? match.2 {
                let remainder = trimmed[match.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !remainder.isEmpty else { return nil }
                let hasExplicitContext = remainder.prefixMatch(of: inboxContext) != nil
                return parseToken(String(token), requireNonYearHeuristic: !hasExplicitContext)
            }
            return nil
        }

        // 2. Bounded webmail fallback: fast-path on first ASCII letter before running regex
        switch firstChar {
        case "I", "i", "N", "n", "U", "u", "B", "b", "S", "s", "R", "r", "E", "e":
            let trimmed = title[firstIdx...]
            if let mailMatch = trimmed.prefixMatch(of: webmailFolderCount),
               let token = mailMatch.1 ?? mailMatch.2 {
                return parseToken(String(token), requireNonYearHeuristic: true)
            }
        default:
            break
        }

        return nil
    }

    private static func parseToken(_ token: String, requireNonYearHeuristic: Bool) -> TabBadge? {
        if token == "•" || token == "*" {
            return TabBadge(isDot: true)
        }
        let hasPlus = token.hasSuffix("+")
        let digits = hasPlus ? String(token.dropLast()) : token
        guard let count = Int(digits), count > 0, count <= 9999 else { return nil }

        // Conservative year filter: reject 4-digit calendar years (1900...2100) such as "(2026) Video"
        // unless preceded/paired with explicit inbox/notification context.
        if requireNonYearHeuristic && !hasPlus && (1900...2100).contains(count) {
            return nil
        }

        if hasPlus {
            return count < 99 ? TabBadge(isDot: true) : TabBadge(count: 100)
        }
        return TabBadge(count: min(100, count))
    }
}
