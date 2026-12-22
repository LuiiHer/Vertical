import SwiftUI
import AppKit

struct AddressAutocompleteSuggestion: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let url: String
    let favicon: String?
    let iconName: String
    let isSearch: Bool
    let isDismissable: Bool

    init(
        id: String,
        title: String,
        subtitle: String,
        url: String,
        favicon: String? = nil,
        iconName: String = "globe",
        isSearch: Bool = false,
        isDismissable: Bool = true
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.favicon = favicon
        self.iconName = iconName
        self.isSearch = isSearch
        self.isDismissable = isDismissable
    }
}

@MainActor
enum AddressAutocompleteEngine {
    static func suggestions(
        for query: String,
        state: BrowserState?,
        currentAddress: String
    ) -> [AddressAutocompleteSuggestion] {
        guard let state = state else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hidden = state.hiddenSuggestions
        let isPrivate = state.privateBrowsing
        func favicon(for address: String, host: String) -> String? {
            state.cachedFaviconForAddress?(address) ?? LocalFaviconHelper.bundledIcon(for: host)
        }

        // When field is empty or on internal newtab: return recents/visited
        if trimmed.isEmpty || trimmed == "vertical://newtab" {
            var results: [AddressAutocompleteSuggestion] = []
            var seen = Set<String>()

            // 1. Recent visits from local history (strictly non-private)
            if !isPrivate {
                for item in state.historyItems {
                    let u = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !u.isEmpty, !hidden.contains(u), !hidden.contains(item.title) else { continue }
                    guard !u.hasPrefix("vertical://") else { continue }
                    let norm = normalizeURL(u)
                    guard !seen.contains(norm) else { continue }
                    seen.insert(norm)

                    let host = URL(string: u)?.host ?? ""
                    let title = item.title.isEmpty ? (host.isEmpty ? u : host) : item.title
                    results.append(AddressAutocompleteSuggestion(
                        id: "hist-\(u)",
                        title: title,
                        subtitle: host,
                        url: u,
                        favicon: favicon(for: u, host: host),
                        iconName: "clock",
                        isSearch: false,
                        isDismissable: true
                    ))
                    if results.count >= 5 { break }
                }
            }

            // 2. Favorites as recents fallback if history has few items
            if results.count < 4 {
                for fav in state.favorites {
                    let u = fav.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !u.isEmpty, !hidden.contains(u) else { continue }
                    let norm = normalizeURL(u)
                    guard !seen.contains(norm) else { continue }
                    seen.insert(norm)

                    let host = URL(string: u)?.host ?? ""
                    let title = fav.title.isEmpty ? (host.isEmpty ? u : host) : fav.title
                    results.append(AddressAutocompleteSuggestion(
                        id: "fav-\(u)",
                        title: title,
                        subtitle: host,
                        url: u,
                        favicon: fav.favicon ?? favicon(for: u, host: host),
                        iconName: "star.fill",
                        isSearch: false,
                        isDismissable: false
                    ))
                    if results.count >= 5 { break }
                }
            }

            return Array(results.prefix(5))
        }

        // When user is typing text:
        let q = trimmed.lowercased()
        var results: [AddressAutocompleteSuggestion] = []
        var seen = Set<String>()

        // 1. Direct navigation suggestion if query looks like a domain / URL
        let looksLikeURL = (q.contains(".") && !q.contains(" ")) || q.hasPrefix("http://") || q.hasPrefix("https://") || q.hasPrefix("localhost")
        if looksLikeURL {
            let dest = q.hasPrefix("http://") || q.hasPrefix("https://") ? trimmed : "https://\(trimmed)"
            let norm = normalizeURL(dest)
            seen.insert(norm)
            let host = URL(string: dest)?.host ?? trimmed
            results.append(AddressAutocompleteSuggestion(
                id: "nav-direct",
                title: tr("Ir a %@", host),
                subtitle: tr("Navegación directa"),
                url: dest,
                favicon: favicon(for: dest, host: host),
                iconName: "globe",
                isSearch: false,
                isDismissable: false
            ))
        }

        // 2. Search suggestion
        let searchEngineName = (state.preferences["searchEngine"] ?? "google").capitalized
        let searchSuggestion = AddressAutocompleteSuggestion(
            id: "search-\(trimmed)",
            title: tr("Buscar «%@» en la web", trimmed),
            subtitle: tr("Búsqueda con %@", searchEngineName),
            url: trimmed,
            favicon: nil,
            iconName: "magnifyingglass",
            isSearch: true,
            isDismissable: false
        )

        // 3. Matched local history (non-private only)
        if !isPrivate {
            var scoredHistory: [(AddressAutocompleteSuggestion, Int)] = []
            for item in state.historyItems {
                let u = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !u.isEmpty, !hidden.contains(u), !hidden.contains(item.title) else { continue }
                guard !u.hasPrefix("vertical://") else { continue }
                let norm = normalizeURL(u)
                guard !seen.contains(norm) else { continue }

                let title = item.title
                let host = URL(string: u)?.host ?? ""
                let lowerTitle = title.lowercased()
                let lowerURL = u.lowercased()
                let lowerHost = host.lowercased()

                var score = 0
                if lowerHost.hasPrefix(q) || lowerTitle.hasPrefix(q) {
                    score = 100
                } else if lowerHost.contains(q) || lowerTitle.contains(q) {
                    score = 50
                } else if lowerURL.contains(q) {
                    score = 25
                } else {
                    continue
                }

                let displayTitle = title.isEmpty ? (host.isEmpty ? u : host) : title
                scoredHistory.append((AddressAutocompleteSuggestion(
                    id: "hist-\(u)",
                    title: displayTitle,
                    subtitle: host,
                    url: u,
                    favicon: favicon(for: u, host: host),
                    iconName: "clock",
                    isSearch: false,
                    isDismissable: true
                ), score))
            }
            scoredHistory.sort { $0.1 > $1.1 }
            for (sugg, _) in scoredHistory {
                seen.insert(normalizeURL(sugg.url))
                results.append(sugg)
                if results.count >= 3 { break }
            }
        }

        // 4. Matched Favorites
        for fav in state.favorites {
            let u = fav.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !u.isEmpty, !hidden.contains(u) else { continue }
            let norm = normalizeURL(u)
            guard !seen.contains(norm) else { continue }

            let title = fav.title
            let host = URL(string: u)?.host ?? ""
            if title.lowercased().contains(q) || u.lowercased().contains(q) {
                seen.insert(norm)
                let displayTitle = title.isEmpty ? (host.isEmpty ? u : host) : title
                results.append(AddressAutocompleteSuggestion(
                    id: "fav-\(u)",
                    title: displayTitle,
                    subtitle: host,
                    url: u,
                    favicon: fav.favicon ?? favicon(for: u, host: host),
                    iconName: "star.fill",
                    isSearch: false,
                    isDismissable: false
                ))
            }
            if results.count >= 4 { break }
        }

        // Append search suggestion
        results.append(searchSuggestion)

        return Array(results.prefix(5))
    }

    private static func normalizeURL(_ u: String) -> String {
        var str = u.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if str.hasSuffix("/") { str.removeLast() }
        return str
    }
}

struct AddressAutocompletePanelView: View {
    let suggestions: [AddressAutocompleteSuggestion]
    let selectedIndex: Int
    let palette: ChromePalette
    let onSelect: (AddressAutocompleteSuggestion) -> Void
    let onDismissSuggestion: (AddressAutocompleteSuggestion) -> Void
    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, item in
                AddressAutocompleteRowView(
                    item: item,
                    isSelected: index == selectedIndex,
                    palette: palette,
                    onSelect: { onSelect(item) },
                    onDismiss: { onDismissSuggestion(item) }
                )
            }
        }
        .padding(5)
        .background {
            if palette.isPureSurface {
                palette.isSoftWhite ? palette.surface : Color.black
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
                    .overlay(
                        (colorScheme == .dark ? Color(white: 0.12).opacity(0.92) : Color(white: 0.98).opacity(0.94))
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(palette.isPureSurface ? palette.border : palette.border.opacity(colorScheme == .dark ? 0.8 : 0.55), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 14, x: 0, y: 7)
    }
}

private struct AddressAutocompleteRowView: View {
    let item: AddressAutocompleteSuggestion
    let isSelected: Bool
    let palette: ChromePalette
    let onSelect: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            // Icon or Favicon
            if let fav = item.favicon, !fav.isEmpty {
                FaviconImageView(faviconString: fav, url: item.url, size: 14)
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: item.iconName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isSelected ? palette.accent : palette.secondary)
                    .frame(width: 16, height: 16)
            }

            // Text column
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? palette.text : palette.text.opacity(0.92))

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 9.5))
                        .lineLimit(1)
                        .foregroundStyle(palette.secondary.opacity(0.75))
                }
            }

            Spacer(minLength: 4)

            // Small dismiss button (X)
            if item.isDismissable {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(palette.secondary.opacity(hovered ? 0.9 : 0.45))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Quitar sugerencia"))
                .opacity(hovered || isSelected ? 1 : 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isSelected
                        ? palette.accent.opacity(colorScheme == .dark ? 0.24 : 0.14)
                        : (hovered ? Color.primary.opacity(0.05) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSelected ? palette.accent.opacity(0.4) : Color.clear,
                    lineWidth: 0.5
                )
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { onSelect() }
    }
}
