import SwiftUI

struct CommandBarView: View {
    var state: BrowserState

    var onSelectCommand: (CommandItem, Bool) -> Void
    var otherWindows: () -> [BrowserState]
    var onClose: () -> Void

    private let inNewTab: Bool
    private let newTabEntrance: Bool
    private let palette: ChromePalette?
    private var elasticMotion = NewTabElasticMotion()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showInitialResults = false
    @State private var query: String = ""
    @State private var historyMatches: (input: String, items: [HistoryRecord])?
    @State private var keyboardSelection: CommandItem?
    @FocusState private var isFieldFocused: Bool

    private var effectivePalette: ChromePalette {
        palette ?? ChromePalette(dark: colorScheme == .dark, accent: state.accentColor, surfaceVariant: state.surfaceVariant)
    }

    private var historyQuery: String {
        state.activeQuickSearch == nil ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private var catalog: QuickSearchCatalog { state.quickSearchCatalog ?? .featured }

    private var quickSearchParts: (keyword: String, query: String)? {
        guard state.quickSearchEnabled, state.activeQuickSearch == nil else { return nil }
        return QuickSearchShortcut.commandParts(query)
    }

    init(
        state: BrowserState,
        palette: ChromePalette? = nil,
        onSelectCommand: @escaping (CommandItem, Bool) -> Void,
        otherWindows: @escaping () -> [BrowserState],
        onClose: @escaping () -> Void,
        inNewTab: Bool = false,
        newTabEntrance: Bool = false
    ) {
        self.state = state
        self.palette = palette
        self.onSelectCommand = onSelectCommand
        self.otherWindows = otherWindows
        self.inNewTab = inNewTab
        self.newTabEntrance = newTabEntrance
        self.onClose = onClose
    }

    private var allCandidates: [CommandItem] {
        var items: [CommandItem] = []
        var seenURLs = Set<String>()

        // Keep distinct tab identities, even when their URLs are identical.
        let windows = [state] + otherWindows()
        let tabs = windows.flatMap { owner in
            owner.tabs.map { (owner: owner, tab: $0) }
        }.sorted { lhs, rhs in
            let lhsCurrent = lhs.owner === state && lhs.tab.spaceId == state.activeSpaceId
            let rhsCurrent = rhs.owner === state && rhs.tab.spaceId == state.activeSpaceId
            if lhsCurrent != rhsCurrent { return lhsCurrent }
            return lhs.tab.isPinned && !rhs.tab.isPinned
        }
        let favoriteURLs = Dictionary(uniqueKeysWithValues: windows.map { owner in
            (owner.tabDragWindowID, Set(owner.favorites.map { CommandDestination.urlKey($0.url) }))
        })
        var representedFavorites = Set<String>()
        for (owner, tab) in tabs {
            guard let space = owner.spaces.first(where: { $0.id == tab.spaceId }) else { continue }
            let favorite = tab.favoriteUrl.map(CommandDestination.urlKey).flatMap { key in
                favoriteURLs[owner.tabDragWindowID]?.contains(key) == true ? key : nil
            }
            if let favorite { representedFavorites.insert(favorite) }
            seenURLs.insert(CommandDestination.urlKey(tab.url))
            let pinned = tab.isPinned && tab.favoriteUrl == nil
            let category = favorite != nil ? tr("Favoritos") : pinned ? tr("Fijadas") : tr("Pestañas")
            var details = CommandDestination.displayURL(tab.url)
            if tab.spaceId != state.activeSpaceId || owner !== state {
                details = [details, space.name].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            items.append(CommandItem(
                id: "tab-\(owner.tabDragWindowID)-\(tab.id)",
                title: CommandDestination.displayTitle(tab.title.isEmpty ? tr("Pestaña sin título") : tab.title, url: tab.url),
                subtitle: details,
                icon: pinned ? "pin.fill" : "globe",
                category: category,
                shortcut: owner === state && tab.id == state.activeTabId ? tr("Activa") : nil,
                favicon: tab.favicon,
                destination: .tab(window: owner.tabDragWindowID, id: tab.id, fallbackURL: tab.url)
            ))
        }

        // 2. Real Browser Actions
        items.append(CommandItem(
            id: "act-newtab",
            title: tr("Nueva pestaña"),
            subtitle: tr("Abrir una nueva pestaña en el espacio activo"),
            icon: "plus.circle",
            category: tr("Acciones"),
            shortcut: BrowserShortcut.newTab.binding(in: state.shortcutOverrides).uppercased(),
            destination: .action("act-newtab")
        ))
        if !state.activeTabId.isEmpty {
            items.append(CommandItem(
                id: "act-closetab",
                title: tr("Cerrar pestaña actual"),
                subtitle: tr("Cerrar la pestaña activa"),
                icon: "xmark.circle",
                category: tr("Acciones"),
                shortcut: BrowserShortcut.closeTab.binding(in: state.shortcutOverrides).uppercased(),
                destination: .action("act-closetab")
            ))
        }
        if state.canReopenClosedTab {
            items.append(CommandItem(
                id: "act-reopentab",
                title: tr("Reabrir pestaña cerrada"),
                subtitle: tr("Restaurar la última pestaña cerrada"),
                icon: "arrow.uturn.backward.circle",
                category: tr("Acciones"),
                shortcut: BrowserShortcut.reopenTab.binding(in: state.shortcutOverrides).uppercased(),
                destination: .action("act-reopentab")
            ))
        }
        items.append(CommandItem(
            id: "act-cards",
            title: tr("Abrir Tarjetas del Espacio"),
            subtitle: tr("Vista previa en vivo de sitios guardados (vertical://cards)"),
            icon: "rectangle.grid.2x2",
            category: tr("Acciones"),
            shortcut: "⌥⌘L",
            destination: .action("act-cards")
        ))
        items.append(CommandItem(
            id: "act-sidebar",
            title: tr("Alternar barra lateral"),
            subtitle: tr("Expandir o contraer el panel lateral"),
            icon: "sidebar.left",
            category: tr("Acciones"),
            shortcut: BrowserShortcut.sidebar.binding(in: state.shortcutOverrides).uppercased(),
            destination: .action("act-sidebar")
        ))
        items.append(CommandItem(
            id: "act-split",
            title: tr("Alternar Vista Dividida (Split View)"),
            subtitle: tr("Dividir la pantalla con otra pestaña"),
            icon: "rectangle.split.2x1",
            category: tr("Acciones"),
            shortcut: BrowserShortcut.split.binding(in: state.shortcutOverrides).uppercased(),
            destination: .action("act-split")
        ))
        items.append(CommandItem(
            id: "act-downloads",
            title: tr("Abrir Descargas"),
            subtitle: tr("Ver archivos descargados"),
            icon: "arrow.down.circle",
            category: tr("Acciones"),
            destination: .action("act-downloads")
        ))
        if !state.privateBrowsing {
            items.append(CommandItem(
                id: "act-extensions",
                title: tr("Abrir Extensiones"),
                subtitle: tr("Gestionar extensiones web"),
                icon: "puzzlepiece.extension",
                category: tr("Acciones"),
                destination: .action("act-extensions")
            ))
        }
        items.append(CommandItem(
            id: "act-settings",
            title: tr("Abrir Ajustes"),
            subtitle: tr("Configuración y preferencias de Vertical"),
            icon: "gearshape",
            category: tr("Acciones"),
            shortcut: "⌘,",
            destination: .action("act-settings")
        ))

        // 3. Spaces
        for space in state.spaces {
            items.append(CommandItem(
                id: "space-\(space.id)",
                title: tr("Cambiar a espacio: %@", String(describing: space.name)),
                subtitle: space.id == state.activeSpaceId ? tr("Espacio activo") : tr("Espacio de trabajo"),
                icon: space.icon,
                category: tr("Spaces"),
                destination: .space(space.id)
            ))
        }

        for fav in state.favorites {
            guard CommandDestination.webURL(fav.url) != nil else { continue }
            let key = CommandDestination.urlKey(fav.url)
            guard representedFavorites.insert(key).inserted, seenURLs.insert(key).inserted else { continue }
            items.append(CommandItem(
                id: "fav-\(fav.id)",
                title: CommandDestination.displayTitle(fav.title, url: fav.url),
                subtitle: CommandDestination.displayURL(fav.url),
                icon: "star.fill",
                category: tr("Favoritos"),
                favicon: fav.favicon,
                destination: .favorite(url: fav.url)
            ))
        }

        if !state.privateBrowsing {
            if historyQuery.isEmpty {
                for entry in state.historyItems {
                    appendHistory(id: String(entry.id.hashValue), url: entry.url, title: entry.title)
                }
            } else if historyMatches?.input == historyQuery, let matches = historyMatches {
                for entry in matches.items {
                    appendHistory(id: String(entry.id), url: entry.url, title: entry.title)
                }
            }
        }

        func appendHistory(id: String, url: String, title: String) {
            guard CommandDestination.webURL(url) != nil,
                  seenURLs.insert(CommandDestination.urlKey(url)).inserted else { return }
            items.append(CommandItem(
                id: "hist-\(id)",
                title: CommandDestination.displayTitle(title, url: url),
                subtitle: CommandDestination.displayURL(url),
                icon: "clock",
                category: tr("Historial"),
                destination: .history(url: url)
            ))
        }

        return items
    }

    private func filteredCommands() -> [CommandItem] {
        guard state.activeQuickSearch == nil else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = allCandidates
        guard !trimmed.isEmpty else {
            return Array(candidates.prefix(14))
        }
        let tokens = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let typedURL = CommandDestination.typedWebURL(trimmed)
        let typed = inputItem(trimmed)
        let scored: [(CommandItem, Int, Int)] = candidates.enumerated().compactMap { index, item in
            if let rank = urlMatch(item, input: trimmed, typedURL: typedURL) { return (item, rank, index) }
            if case .history = item.destination { return (item, 95, index) }
            guard let score = matchScore(tokens: tokens, item: item) else { return nil }
            return (item, score, index)
        }
        let ranked = (scored + [(typed, typedURL == nil ? 0 : Int.max - 2, candidates.count)])
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.2 < rhs.2
            }
            .prefix(13)
            .map(\.0)
        let results = ranked.contains { $0.id == typed.id } ? ranked : ranked + [typed]
        var suggestions: [CommandItem] = []
        if let parts = quickSearchParts {
            suggestions = catalog.suggestions(parts.keyword, custom: state.customQuickSearchShortcuts).map { match in
                CommandItem(id: "quick-search-\(match.shortcut.id)", title: match.shortcut.name,
                            subtitle: match.keyword, icon: "magnifyingglass",
                            category: tr("Búsqueda rápida"),
                            shortcut: match.keyword == parts.keyword ? "⇥" : nil,
                            destination: .quickSearchSuggestion(match.shortcut))
            }
        }
        return suggestions + results
    }

    private func urlMatch(_ item: CommandItem, input: String, typedURL: URLComponents?) -> Int? {
        guard let typedURL, let typed = typedURL.string, let raw = item.destination.url else { return nil }
        // An abbreviated domain can activate an existing page. Replaying a History URL
        // (especially a redirect or auth URL) requires explicitly selecting its row.
        if case .history = item.destination { return nil }
        if CommandDestination.urlKey(typed) == CommandDestination.urlKey(raw) { return Int.max }
        guard !input.contains("://"), typedURL.query == nil, typedURL.fragment == nil,
              typedURL.path.isEmpty || typedURL.path == "/",
              let candidate = CommandDestination.webURL(raw), candidate.port == typedURL.port,
              let host = typedURL.host, host.caseInsensitiveCompare(candidate.host ?? "") == .orderedSame else { return nil }
        return Int.max - 1
    }

    private func inputItem(_ input: String) -> CommandItem {
        let url = CommandDestination.typedWebURL(input)?.string
        let title = url.map(CommandDestination.displayURL) ?? (input.contains("://") ? tr("Búsqueda web") : input)
        return CommandItem(id: "input", title: title, subtitle: "", icon: url != nil ? "globe" : "magnifyingglass",
                           category: url != nil ? "URL" : tr("Búsqueda web"), destination: .input(input))
    }

    private func matchScore(tokens: [String], item: CommandItem) -> Int? {
        let title = item.title.lowercased()
        let subtitle = item.subtitle.lowercased()
        let category = item.category.lowercased()
        var total = 0

        for token in tokens {
            if title.hasPrefix(token) {
                total += 120
            } else if title.contains(token) {
                total += 80
            } else if subtitle.contains(token) {
                total += 55
            } else if category.contains(token) {
                total += 35
            } else if isSubsequence(token, in: title) {
                total += 5
            } else if isSubsequence(token, in: subtitle) {
                total += 3
            } else {
                return nil
            }
        }

        if item.category == tr("Pestañas") || item.category == tr("Fijadas") { total += 15 }
        else if item.category == tr("Acciones") { total += 10 }
        else if item.category == tr("Favoritos") { total += 8 }
        return total
    }

    private func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        var needleIndex = needle.startIndex
        for ch in haystack where needleIndex < needle.endIndex {
            if ch == needle[needleIndex] {
                needleIndex = needle.index(after: needleIndex)
            }
        }
        return needleIndex == needle.endIndex
    }

    var body: some View {
        let showsResults = !inNewTab || (isFieldFocused && (showInitialResults || !query.isEmpty))
        let visibleResults = showsResults ? filteredCommands() : []
        ZStack {
            elasticMotion.transform(
                commandSurface(visibleResults: visibleResults, showsResults: showsResults),
                enabled: inNewTab
            )
            .modifier(NewTabGlassArrival(entrance: newTabEntrance))
            .padding(.horizontal, inNewTab ? 0 : 24)
        }
        .onChange(of: isFieldFocused, initial: true) { _, focused in
            state.commandBarFieldFocused = focused
        }
        .onDisappear {
            state.activeQuickSearch = nil
            state.commandBarFieldFocused = false
        }
        .onChange(of: state.quickSearchEnabled) { _, enabled in
            if !enabled { state.activeQuickSearch = nil }
        }
        .task(id: isFieldFocused) {
            guard isFieldFocused, state.quickSearchCatalog == nil else { return }
            state.quickSearchCatalog = await BundledQuickSearchCatalog.load()
        }
        .task(id: historyQuery) { [input = historyQuery] in
            historyMatches = nil
            guard !state.privateBrowsing, !input.isEmpty, let search = state.searchCommandHistory else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled else { return }
            let items = await search(input)
            guard !Task.isCancelled, input == historyQuery, !state.privateBrowsing else { return }
            historyMatches = (input, items)
        }
    }

    private func searchField(visibleResults: [CommandItem], showsResults: Bool) -> some View {
        let prompt = state.activeQuickSearch.map { tr("Buscar con %@", $0.name) }
            ?? (inNewTab ? tr("Buscar en la web o escribir una URL…")
                         : tr("Buscar pestañas, historial, acciones o escribir una URL..."))
        return TextField(prompt, text: $query)
            .accessibilityIdentifier("command-bar-query")
            .font(.system(size: inNewTab ? 18 : 14))
            .textFieldStyle(.plain)
            .focused($isFieldFocused)
            .onExitCommand {
                if state.activeQuickSearch != nil {
                    state.activeQuickSearch = nil
                    query = ""
                } else {
                    dismissSearch()
                }
            }
            .onKeyPress(.tab, phases: .down) { press in
                guard press.modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
                      let parts = quickSearchParts,
                      let shortcut = catalog.exact(parts.keyword, custom: state.customQuickSearchShortcuts) else { return .ignored }
                activateQuickSearch(shortcut)
                return .handled
            }
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.intersection([.command, .option, .shift, .control]) == .command else {
                    return .ignored
                }
                submit(visibleResults, forceNewTab: true)
                return .handled
            }
            .onSubmit { submit(visibleResults, forceNewTab: false) }
            .onChange(of: query) { keyboardSelection = nil }
            .onKeyPress(.downArrow) {
                if inNewTab && !showsResults {
                    showInitialResults = true
                    keyboardSelection = filteredCommands().first
                    return .handled
                }
                guard !visibleResults.isEmpty else { return .ignored }
                let index = visibleResults.firstIndex { $0.id == keyboardSelection?.id } ?? -1
                keyboardSelection = visibleResults[min(index + 1, visibleResults.count - 1)]
                return .handled
            }
            .onKeyPress(.upArrow) {
                guard let index = visibleResults.firstIndex(where: { $0.id == keyboardSelection?.id }) else { return .ignored }
                keyboardSelection = index == 0 ? nil : visibleResults[index - 1]
                return .handled
            }
    }

    private func commandSurface(visibleResults: [CommandItem], showsResults: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: inNewTab ? 22 : 14)
        let activePalette = effectivePalette
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let shortcut = state.activeQuickSearch {
                    quickSearchPill(shortcut)
                } else {
                    elasticMotion.handle(
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: inNewTab ? 20 : 15, weight: .medium))
                            .foregroundStyle(activePalette.isPureSurface ? activePalette.secondary : .secondary)
                            .frame(width: inNewTab ? 36 : nil, height: inNewTab ? 48 : nil)
                            .contentShape(Rectangle())
                            .accessibilityHidden(true),
                        enabled: inNewTab
                    )
                }

                searchField(visibleResults: visibleResults, showsResults: showsResults)
                    .foregroundStyle(activePalette.isPureSurface ? activePalette.text : .primary)

                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(activePalette.isPureSurface ? activePalette.secondary : .secondary)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, inNewTab ? 20 : 14)
            .padding(.vertical, inNewTab ? 0 : 12)
            .frame(height: inNewTab ? 76 : nil)
            .overlay {
                if inNewTab {
                    NewTabSpecularSweep(entrance: newTabEntrance) {
                        shape.strokeBorder(lineWidth: 1.25)
                    }
                }
            }

            if !visibleResults.isEmpty {
                Divider().opacity(0.2)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 2) {
                            ForEach(visibleResults) { item in
                                resultRow(item)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: inNewTab ? 144 : 340)
                    .onChange(of: keyboardSelection?.id, initial: true) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .frame(maxWidth: 720)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if activePalette.isPureSurface {
                if activePalette.isSoftWhite {
                    Color.white
                } else {
                    Color.black
                        .overlay(inNewTab ? Color.white.opacity(0.055) : Color.white.opacity(0.03))
                }
            } else if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
                    .overlay {
                        if !inNewTab {
                            (colorScheme == .dark ? Color.black : Color.white).opacity(0.48)
                        }
                    }
            }
        }
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(activePalette.isPureSurface ? activePalette.border : Color.primary.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(activePalette.isSoftWhite ? (inNewTab ? 0.06 : 0.14) : (inNewTab ? 0.16 : 0.28)),
                radius: inNewTab ? 14 : 24, y: inNewTab ? 6 : 12)
        .background(WindowViewMarker(onAttach: { state.commandBarSurface = $0 }, onDetach: { view in
            if state.commandBarSurface === view { state.commandBarSurface = nil }
        }))
        .task(id: state.focusRequestID) {
            guard !inNewTab || state.focusTarget == .newTab || state.isCommandBarOpen else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            isFieldFocused = true
        }
        .onChange(of: state.isCommandBarOpen) { wasOpen, isOpen in
            if inNewTab && wasOpen && !isOpen { resetNewTabSearch() }
        }
    }

    private func quickSearchPill(_ shortcut: QuickSearchShortcut) -> some View {
        let red = Double(shortcut.accent >> 16) / 255
        let green = Double((shortcut.accent >> 8) & 255) / 255
        let blue = Double(shortcut.accent & 255) / 255
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        let foreground: Color = luminance > 0.179 ? .black : .white
        return Text(shortcut.name)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(foreground)
            .background(Color(red: red, green: green, blue: blue), in: .capsule)
            .overlay { Capsule().strokeBorder(effectivePalette.text.opacity(0.24)) }
            .frame(maxWidth: 140)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(tr("Búsqueda rápida: %@", shortcut.name))
            .accessibilityHint(tr("Presiona Escape para quitar el atajo."))
            .accessibilityIdentifier("quick-search-chip")
    }

    private func activateQuickSearch(_ shortcut: QuickSearchShortcut) {
        guard let parts = quickSearchParts else { return }
        state.activeQuickSearch = shortcut
        query = parts.query
        keyboardSelection = nil
        isFieldFocused = true
    }

    private func resultRow(_ item: CommandItem) -> some View {
        let isSelected = keyboardSelection?.id == item.id
        let activePalette = effectivePalette
        let selectedFg = activePalette.accentForeground
        return Button(action: {
            choose(item, forceNewTab: false)
        }) {
            HStack(spacing: 10) {
                if item.favicon != nil || item.id.hasPrefix("tab-") || item.id.hasPrefix("fav-") {
                    FaviconImageView(faviconString: item.favicon, url: item.destination.url.map(CommandDestination.displayURL) ?? "", size: 16)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: item.icon)
                        .font(.system(size: 13))
                        .foregroundColor(isSelected ? selectedFg : activePalette.visibleAccent)
                        .frame(width: 20)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(isSelected ? selectedFg : (activePalette.isPureSurface ? activePalette.text : .primary))
                        .lineLimit(1)

                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 10))
                            .foregroundColor(isSelected ? selectedFg.opacity(0.8) : (activePalette.isPureSurface ? activePalette.secondary : .secondary))
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let shortcut = item.shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(isSelected ? selectedFg : (activePalette.isPureSurface ? activePalette.secondary : .secondary))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(isSelected ? selectedFg.opacity(0.20) : Color.primary.opacity(0.07))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text(item.category)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(isSelected ? selectedFg.opacity(0.85) : (activePalette.isPureSurface ? activePalette.muted : .secondary.opacity(0.75)))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isSelected ? selectedFg.opacity(0.18) : Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? activePalette.visibleAccent : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(item.id)
        .accessibilityIdentifier("cmdbar-row-\(item.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func submit(_ results: [CommandItem], forceNewTab: Bool, waitForCatalog: Bool = true) {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let shortcut = state.activeQuickSearch {
            submitQuickSearch(shortcut, query: input, forceNewTab: forceNewTab)
            return
        }
        let selected = results.first { $0.id == keyboardSelection?.id }
        if selected == nil, state.quickSearchBangsEnabled,
           let bang = catalog.bang(input, custom: state.customQuickSearchShortcuts) {
            submitQuickSearch(bang.shortcut, query: bang.query, forceNewTab: forceNewTab)
            return
        }
        if waitForCatalog, selected == nil, state.quickSearchBangsEnabled, state.quickSearchCatalog == nil,
           let parts = QuickSearchShortcut.commandParts(input), !parts.query.isEmpty,
           parts.keyword.hasPrefix("!") || input.split(whereSeparator: \.isWhitespace).last?.hasPrefix("!") == true {
            Task { @MainActor in
                let catalog = await BundledQuickSearchCatalog.load()
                guard isFieldFocused, query.trimmingCharacters(in: .whitespacesAndNewlines) == input,
                      state.activeQuickSearch == nil else { return }
                state.quickSearchCatalog = catalog
                submit(results, forceNewTab: forceNewTab, waitForCatalog: false)
            }
            return
        }
        let typed = CommandDestination.typedWebURL(input)
        let exact = results.first { item in
            if urlMatch(item, input: input, typedURL: typed) != nil { return true }
            if case .action = item.destination { return item.title.caseInsensitiveCompare(input) == .orderedSame }
            if case .space = item.destination { return item.title.caseInsensitiveCompare(input) == .orderedSame }
            return false
        }
        let item = selected ?? exact ?? (input.isEmpty ? results.first : inputItem(input))
        if let item { choose(item, forceNewTab: forceNewTab) } else { dismissSearch() }
    }

    private func submitQuickSearch(_ shortcut: QuickSearchShortcut, query: String, forceNewTab: Bool) {
        guard let request = shortcut.request(for: query) else { return }
        choose(CommandItem(id: "quick-search-submit", title: shortcut.name, subtitle: "",
                           icon: "magnifyingglass", category: tr("Búsqueda rápida"),
                           destination: .quickSearch(request)), forceNewTab: forceNewTab)
    }

    private func choose(_ item: CommandItem, forceNewTab: Bool) {
        if case .quickSearchSuggestion(let shortcut) = item.destination {
            activateQuickSearch(shortcut)
            return
        }
        state.activeQuickSearch = nil
        onSelectCommand(item, forceNewTab)
        if inNewTab { resetNewTabSearch() }
    }

    private func dismissSearch() {
        if inNewTab { resetNewTabSearch() }
        if !inNewTab || state.isCommandBarOpen { onClose() }
    }

    private func resetNewTabSearch() {
        state.activeQuickSearch = nil
        query = ""
        keyboardSelection = nil
        showInitialResults = false
        isFieldFocused = false
    }
}
