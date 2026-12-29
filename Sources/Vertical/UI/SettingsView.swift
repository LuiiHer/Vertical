import SwiftUI

struct SettingsView: View {
    @Bindable var state: BrowserState
    @ObservedObject private var diagnostic = BitwardenPopupDiagnostics.shared
    let palette: ChromePalette
    let favoritesExpandedWidth: CGFloat
    let onClose: () -> Void
    let onSetColor: (String) -> Void
    let onSelectSection: (SettingsSection) -> Void
    @State private var homeDraft = ""
    @State private var homeInvalid = false
    @State private var privateFeedDraft = ""
    @State private var quickSearchDraft = QuickSearchDraft()
    @State private var showsQuickSearchEditor = false
    @State private var catalogSearch = ""
    @State private var catalogResults: [QuickSearchShortcut] = []
    @State private var catalogUnavailable = false

    private struct QuickSearchDraft {
        var id = UUID().uuidString
        var name = ""
        var keyword = ""
        var template = ""
    }
    let onSetPreference: (String, String) -> Void
    let onSelectSpace: (String) -> Void
    let onCreateSpace: () -> Void
    let onImportExtension: (Bool) -> Void
    let onInstallFromWebStore: () -> Void
    let onToggleExtension: (String, Bool) -> Void
    let onAdaptExtension: (String) -> Void
    let onBitwardenTrial: (Bool) -> Void
    let onRemoveExtension: (String) -> Void
    let onShowDownloads: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Label(tr("Volver"), systemImage: "arrow.left")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(palette.surface, in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                Text(tr("Ajustes")).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(palette.isPureSurface ? palette.chrome : Color.primary.opacity(0.035))
            .overlay(alignment: .bottom) {
                if palette.isPureSurface {
                    Rectangle().fill(palette.border).frame(height: 0.75)
                }
            }

            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(SettingsSection.allCases) { section in
                            let selected = state.settingsSection == section
                            Button { onSelectSection(section) } label: {
                                Label {
                                    Text(section.title)
                                } icon: {
                                    Image(systemName: section.iconName)
                                        .frame(width: 19)
                                }
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 37)
                                    .background(selected ? palette.visibleAccent.opacity(palette.dark ? 0.23 : 0.13) : .clear, in: .rect(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 20)
                }
                .frame(width: 216)
                .background(palette.isPureSurface ? palette.chrome : Color.primary.opacity(0.035))
                .overlay(alignment: .trailing) {
                    if palette.isPureSurface {
                        Rectangle().fill(palette.border).frame(width: 0.75)
                    }
                }

                GeometryReader { geometry in
                    ScrollView {
                        detailContent
                            .frame(maxWidth: 920, alignment: .leading)
                            .padding(geometry.size.width >= 700 ? 32 : 24)
                            .frame(maxWidth: .infinity)
                    }
                    .id(state.settingsSection)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.isPureSurface ? palette.canvas : Color(nsColor: .windowBackgroundColor))
        .foregroundStyle(palette.isPureSurface ? palette.text : .primary)
        .controlSize(.regular)
        .font(.system(size: 13))
        .toggleStyle(.switch)
        .sheet(isPresented: $state.isTabArchiveOpen) {
            TabArchiveView(state: state)
        }
    }

    private func choice(_ label: String, _ key: String, fallback: String, values: [(String, String)]) -> some View {
        let selection = Binding(get: { state.preferences[key] ?? fallback },
                                set: { onSetPreference(key, $0) })
        return settingsRow(label) {
            if key == "spaceThemeMode" {
                SettingsSegmentedControl(
                    label: label,
                    selection: selection,
                    options: values
                )
                .frame(width: 204)
            } else {
                SettingsMenu(label: label, selection: selection, options: values)
            }
        }
    }

    private func settingsRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 14) {
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            control()
        }
        .frame(minHeight: 38)
    }

    private func preferenceToggle(_ label: String, key: String, defaultValue: Bool = false) -> some View {
        settingsRow(label) {
            Toggle(label, isOn: Binding(
                get: { (state.preferences[key] ?? String(defaultValue)) == "true" },
                set: { onSetPreference(key, $0 ? "true" : "false") }
            ))
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.settingsSection {
        case .general:
            generalSection
        case .search:
            searchSection
        case .appearance:
            VStack(alignment: .leading, spacing: 22) {
                appearanceSection
                spacesSection
            }
        case .navigation:
            navigationSection
        case .downloads:
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(title: tr("Descargas"), subtitle: tr("Consulta el progreso y abre archivos descargados."))
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(tr("Ver descargas"), action: onShowDownloads).frame(minHeight: 34)
                        Divider()
                        preferenceToggle(tr("Preguntar dónde guardar cada archivo"), key: "askWhereToSave", defaultValue: true)
                        settingsRow(tr("Carpeta de descargas")) {
                            let folder = state.preferences["downloadsDirectory"] ?? ""
                            Text(folder.isEmpty ? tr("Descargas (predeterminada)") : URL(fileURLWithPath: folder).lastPathComponent)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Button(tr("Elegir…")) { state.onChooseDownloadsFolder?() }
                            if !folder.isEmpty {
                                Button(tr("Restablecer")) { onSetPreference("downloadsDirectory", "") }
                            }
                        }
                    }
                }
            }
        case .shortcuts:
            shortcutsSection
        case .privacy:
            privacySection
        case .extensions:
            extensionsSection
        case .about:
            aboutSection
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("General"), subtitle: tr("Qué abre Vertical al iniciar."))
            cardContainer {
                VStack(alignment: .leading, spacing: 3) {
                    choice(tr("Idioma"), AppLanguage.preference, fallback: AppLanguage.system.rawValue,
                           values: [("system", tr("Automático (sistema)")), ("es", "Español"), ("en", "English")])
                    if AppLanguage.resolve(AppLanguage.selected, preferred: Locale.preferredLanguages) != AppLanguage.current {
                        Text(tr("Reinicia Vertical para aplicar el cambio de idioma."))
                            .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    }
                    Text(tr("El idioma de los sitios web se configura por separado en cada sitio."))
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    settingsRow(tr("Navegador predeterminado")) {
                        if state.defaultBrowserStatus == .isDefault {
                            Label(tr("Predeterminado"), systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.green)
                        } else {
                            Button(tr("Establecer como predeterminado")) {
                                state.onRequestDefaultBrowser?()
                            }
                            .disabled(state.defaultBrowserBusy || state.defaultBrowserStatus == .unavailable)
                        }
                    }
                    Text(defaultBrowserSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(state.defaultBrowserFeedbackIsError ? Color.red : palette.secondary)
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 3) {
                    choice(tr("Al iniciar Vertical"), "startupBehavior", fallback: "restore-session",
                           values: [("restore-session", tr("Restaurar sesión")), ("new-tab", tr("Abrir página de inicio"))])
                    settingsRow(tr("Página de inicio")) {
                        TextField(tr("Página de inicio"), text: $homeDraft, prompt: Text("https://…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 230)
                            .onSubmit(saveHome)
                        Button(tr("Guardar"), action: saveHome)
                    }
                    Text(homeInvalid ? tr("Escribe una dirección HTTP o HTTPS válida.") :
                         tr("Se usa al elegir «Abrir página de inicio». Deja el campo vacío para abrir Nueva pestaña."))
                        .font(.system(size: 12)).foregroundStyle(homeInvalid ? Color.red : Color.secondary)
                }
            }
            cardContainer {
                VStack(spacing: 3) {
                    preferenceToggle(tr("Gestos de trackpad (atrás/adelante horizontal)"), key: "trackpadGestures", defaultValue: true)
                    preferenceToggle(tr("Zoom con pellizco (pinch-to-zoom)"), key: "pinchZoom", defaultValue: true)
                    preferenceToggle(tr("Glance: vista rápida flotante con Shift+clic y al arrastrar enlaces"), key: "peekEnabled", defaultValue: true)
                    preferenceToggle(tr("Float: abrir enlaces externos y Option+clic en ventana independiente"), key: "littleArcEnabled", defaultValue: true)
                }
            }

            migrationSection
                .padding(.top, 10)

            exportSection
                .padding(.top, 10)
        }
        .onAppear {
            let value = state.preferences["homeUrl"] ?? "vertical://newtab"
            homeDraft = value == "vertical://newtab" ? "" : value
            state.onRefreshDefaultBrowser?()
        }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("Búsqueda"), subtitle: tr("Motor de búsqueda y atajos de la barra de comandos."))
            cardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    choice(tr("Motor de búsqueda"), "searchEngine", fallback: "google",
                           values: [("google", "Google"), ("duckduckgo", "DuckDuckGo"), ("brave", "Brave"),
                                    ("kagi", "Kagi"), ("bing", "Bing"), ("custom", tr("Personalizado"))])
                    if state.preferences["searchEngine"] == "custom" {
                        settingsRow(tr("URL de búsqueda")) {
                            TextField("", text: Binding(
                                get: { state.preferences["customSearchURL"] ?? "" },
                                set: { onSetPreference("customSearchURL", $0) }
                            ), prompt: Text(verbatim: "https://example.com/search?q={query}"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                        }
                        Text(tr("Usa {query} donde deba insertarse el texto buscado."))
                            .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    }
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    preferenceToggle(tr("Búsqueda rápida con Tab"), key: QuickSearchShortcut.enabledKey, defaultValue: true)
                    quickSearchGuide
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(tr("Atajos personalizados")).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button(tr("Añadir")) {
                            quickSearchDraft = QuickSearchDraft()
                            showsQuickSearchEditor = true
                        }
                    }
                    if state.privateBrowsing {
                        Text(tr("Los cambios solo se guardan mientras esta ventana privada esté abierta."))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondary)
                    }
                    ForEach(state.customQuickSearchShortcuts) { shortcut in
                        quickSearchRow(shortcut) {
                            Button(tr("Editar")) { editQuickSearch(shortcut, keyword: shortcut.keywords[0]) }
                                .accessibilityLabel(tr("Editar %@", shortcut.name))
                            Button(tr("Eliminar"), role: .destructive) {
                                state.onSetQuickSearchShortcuts?(state.customQuickSearchShortcuts.filter { $0.id != shortcut.id })
                            }
                            .accessibilityLabel(tr("Eliminar %@", shortcut.name))
                        }
                    }
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 10) {
                    if let catalog = state.quickSearchCatalog {
                        Text(tr("%@ atajos · %@ palabras clave",
                                catalog.shortcutCount.formatted(.number.locale(AppLanguage.locale)),
                                catalog.keywordCount.formatted(.number.locale(AppLanguage.locale))))
                            .font(.system(size: 13, weight: .semibold))
                    } else {
                        Text(catalogUnavailable ? tr("Catálogo no disponible") : tr("Cargando catálogo…"))
                            .foregroundStyle(palette.secondary)
                    }
                    TextField(tr("Buscar por palabra clave, nombre o dominio"), text: $catalogSearch)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("quick-search-catalog-filter")
                    if catalogResults.isEmpty, state.quickSearchCatalog != nil {
                        Text(tr("No se encontraron atajos"))
                            .foregroundStyle(palette.secondary)
                    }
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(catalogResults) { shortcut in
                            quickSearchRow(shortcut) {
                                if shortcut.keywords.count == 1 {
                                    Button(tr("Personalizar")) { editQuickSearch(shortcut, keyword: shortcut.keywords[0]) }
                                        .accessibilityLabel(tr("Personalizar %@", shortcut.name))
                                } else {
                                    Menu(tr("Personalizar")) {
                                        ForEach(shortcut.keywords, id: \.self) { keyword in
                                            Button(keyword) { editQuickSearch(shortcut, keyword: keyword) }
                                        }
                                    }
                                    .fixedSize()
                                    .accessibilityLabel(tr("Personalizar %@", shortcut.name))
                                }
                            }
                        }
                    }
                }
            }
            cardContainer {
                preferenceToggle(tr("Atajos con !bang"), key: QuickSearchShortcut.bangsKey, defaultValue: false)
            }
        }
        .task(id: catalogSearch) { [input = catalogSearch] in
            let catalog: QuickSearchCatalog?
            if let loaded = state.quickSearchCatalog {
                catalog = loaded
            } else {
                catalog = await BundledQuickSearchCatalog.load()
                state.quickSearchCatalog = catalog
            }
            guard let catalog else {
                catalogUnavailable = true
                return
            }
            let results = await Task.detached(priority: .userInitiated) { catalog.search(input) }.value
            guard !Task.isCancelled else { return }
            catalogResults = results
        }
        .sheet(isPresented: $showsQuickSearchEditor) {
            quickSearchEditor
                .padding(24)
                .frame(width: 450)
                .background(palette.isPureSurface ? palette.canvas : Color(nsColor: .windowBackgroundColor))
                .foregroundStyle(palette.isPureSurface ? palette.text : .primary)
        }
    }

    private var quickSearchGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Abre una pestaña con ⌘T o la barra de comandos con ⌘K (⌘L según el diseño). Escribe gpt, chat, yt o gh y pulsa Tab. Escribe tu consulta y pulsa Enter."))
            Text(tr("Pulsa Retroceso con la consulta vacía o Esc para quitar el chip."))
            Text(tr("En Atajos personalizados, pulsa Añadir para crear tu propio atajo."))
            Link(tr("Guía de búsqueda rápida"),
                 destination: URL(string: "https://github.com/LuiiHer/Vertical/blob/main/USER_GUIDE.md#quick-search")!)
                .foregroundStyle(palette.visibleAccent)
        }
        .font(.system(size: 12))
        .foregroundStyle(palette.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 3)
    }

    private func editQuickSearch(_ shortcut: QuickSearchShortcut, keyword: String) {
        let existing = state.customQuickSearchShortcuts.first { $0.keywords[0] == keyword }
        let source = existing ?? shortcut
        quickSearchDraft = QuickSearchDraft(id: existing?.id ?? UUID().uuidString, name: source.name,
                                           keyword: keyword, template: source.template)
        showsQuickSearchEditor = true
    }

    private func quickSearchRow<Actions: View>(
        _ shortcut: QuickSearchShortcut, @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(shortcut.name).lineLimit(1)
                Text(shortcut.domain)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(shortcut.keywords.joined(separator: ", "))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
                .frame(maxWidth: 190, alignment: .trailing)
            actions()
        }
    }

    private var quickSearchEditor: some View {
        let entry = quickSearchDraft
        let shortcut = QuickSearchShortcut.custom(id: entry.id, name: entry.name, keyword: entry.keyword, template: entry.template)
        let canSave = shortcut.map { candidate in
            !state.customQuickSearchShortcuts.contains { $0.id != entry.id && $0.keywords[0] == candidate.keywords[0] }
        } ?? false
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(tr("Nombre")) {
                TextField(tr("Nombre"), text: $quickSearchDraft.name).labelsHidden()
            }
            LabeledContent(tr("Palabra clave")) {
                TextField(tr("Palabra clave"), text: $quickSearchDraft.keyword).labelsHidden()
            }
            LabeledContent(tr("Plantilla de URL")) {
                TextField(tr("Plantilla de URL"), text: $quickSearchDraft.template,
                          prompt: Text(verbatim: "https://example.com/search?q={query}")).labelsHidden()
            }
            Text(tr("Usa una URL HTTPS con {query} o %@.", "%s"))
                .font(.system(size: 11))
                .foregroundStyle(palette.secondary)
            HStack {
                Spacer()
                Button(tr("Cancelar")) { showsQuickSearchEditor = false }
                Button(tr("Guardar")) {
                    guard canSave, let shortcut else { return }
                    var shortcuts = state.customQuickSearchShortcuts
                    if let index = shortcuts.firstIndex(where: { $0.id == shortcut.id }) {
                        shortcuts[index] = shortcut
                    } else {
                        shortcuts.append(shortcut)
                    }
                    state.onSetQuickSearchShortcuts?(shortcuts)
                    showsQuickSearchEditor = false
                }
                .disabled(!canSave)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.top, 4)
    }

    private var defaultBrowserSubtitle: String {
        if let feedback = state.defaultBrowserFeedback, !feedback.isEmpty {
            return feedback
        }
        switch state.defaultBrowserStatus {
        case .isDefault:
            return tr("Vertical es tu navegador predeterminado para enlaces HTTP y HTTPS.")
        case .partial:
            return tr("Vertical está configurado parcialmente. Pulsa para completar HTTP y HTTPS.")
        case .notDefault:
            return tr("Vertical no es el navegador predeterminado.")
        case .unavailable:
            return tr("No disponible fuera del paquete de la aplicación.")
        }
    }

    private func saveHome() {
        let draft = homeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isEmpty {
            homeInvalid = false
            onSetPreference("homeUrl", "vertical://newtab")
        } else if let url = URL(string: draft), ["http", "https"].contains(url.scheme ?? ""),
                  let host = url.host, !host.isEmpty, url.user == nil, url.password == nil {
            homeInvalid = false
            onSetPreference("homeUrl", url.absoluteString)
        } else {
            homeInvalid = true
        }
    }

    private var navigationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title: tr("Pestañas y navegación"), subtitle: tr("Comportamiento de las pestañas y del rail."))
            cardContainer {
                VStack(alignment: .leading, spacing: 3) {
                    choice(tr("Densidad de las pestañas"), "tabDensity", fallback: "editorial",
                           values: [("compact", tr("Compacta")), ("editorial", "Editorial")])
                    choice(tr("Hibernar tras"), TabHibernation.preference, fallback: TabHibernation.defaultValue.rawValue,
                           values: TabHibernation.allCases.map { ($0.rawValue, $0.label) })
                        .disabled(state.privateBrowsing)
                    Text(tr("Las pestañas aptas pueden hibernar cuando dejan de estar a la vista. Se reactivan al seleccionarlas."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if !state.privateBrowsing {
                cardContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        settingsRow(tr("Tab Sweep")) {
                            SettingsMenu(
                                label: tr("Tab Sweep"),
                                selection: Binding(get: { state.tabSweep }, set: {
                                    onSetPreference(TabSweep.preference, $0.rawValue)
                                }),
                                options: TabSweep.allCases.map { ($0, $0.label) }
                            )
                            Button(tr("Open Tab Archive")) { state.isTabArchiveOpen = true }
                        }
                        Text(tr("Archive inactive unpinned tabs. Reopen them from the archive."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                cardContainer { SpaceRoutingSettings(state: state) }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    choice(tr("Reproducción automática"), "autoplayPolicy", fallback: "allow",
                           values: [("allow", tr("Permitir")), ("block-audio", tr("Bloquear audio")), ("block-all", tr("Bloquear todo"))])
                    preferenceToggle(tr("Corrector ortográfico al escribir"), key: "spellCheckEnabled", defaultValue: true)
                    choice(tr("Tamaño mínimo de texto"), "minimumFontSize", fallback: "0",
                           values: [("0", tr("Predeterminado")), ("10", "10 pt"), ("12", "12 pt"), ("14", "14 pt"), ("16", "16 pt")])
                }
            }
        }
    }

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title: tr("Atajos"), subtitle: tr("Comandos disponibles desde el teclado."))
            cardContainer {
                ShortcutEditor(
                overrides: state.shortcutOverrides,
                active: state.isSettingsOpen,
                shiftScrollSpaces: state.preferences["shiftScrollSpaces"] != "false",
                onSetPreference: onSetPreference
            ) { onSetPreference("shortcutEdit", $0) }
                .disabled(state.privateBrowsing)
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("Apariencia"), subtitle: tr("Tema, barra lateral y marco"))
            cardContainer {
                VStack(alignment: .leading, spacing: 14) {
                    ChromeLayoutPicker(selection: state.chromeLayout, palette: palette, sidebarOnRight: state.sidebarOnRight,
                                       normalSidebarMode: state.preferences["sidebarMode"] ?? "expanded") {
                        onSetPreference("chromeLayout", $0.rawValue)
                    }
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 3) {
                    if state.chromeLayout.isClear {
                        choice(tr("Clear controls"), "clearControlsLocation", fallback: "sidebar",
                               values: [("sidebar", tr("In sidebar")),
                                        ("topHover", tr("Top bar on hover"))])
                    }
                    if state.chromeLayout.usesFaviconRail {
                        choice(tr("Ancho del rail"), "clearRailWidth", fallback: "84",
                               values: [("84", "84 pt"), ("96", "96 pt")])
                        let iconSizeBinding = Binding<Double>(
                            get: { Double(ChromeLayout.railIconSize(state.preferences["clearRailIconSize"])) },
                            set: { onSetPreference("clearRailIconSize", String(Int($0.rounded()))) }
                        )
                        HStack(spacing: 10) {
                            Text(tr("Favicon size"))
                                .font(.system(size: 12.5))
                            Spacer(minLength: 8)
                            Slider(value: iconSizeBinding, in: 12...24, step: 1)
                                .frame(width: 140)
                            Text(tr("%d pt", Int(iconSizeBinding.wrappedValue.rounded())))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .trailing)
                        }
                        .padding(.vertical, 4)
                        Text(state.chromeLayout == .clearFloatingRail
                             ? tr("El rail flotante oculta los controles de ventana cuando está contraído y los muestra dentro del panel al expandir.")
                             : tr("Clear con favicons usa el lado izquierdo para alojar los controles de ventana."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if state.chromeLayout == .normal || state.chromeLayout.usesFaviconRail {
                        preferenceToggle(tr("Expandir al pasar el puntero"), key: "hoverExpand")
                    }
                    if state.chromeLayout == .normal {
                        choice(tr("Barra lateral"), "sidebarMode", fallback: "expanded",
                               values: [("expanded", tr("Expandida")), ("compact", tr("Compacta")), ("hidden", tr("Oculta"))])
                    }
                    if state.chromeLayout != .clearFavicons {
                        choice(tr("Lado"), "sidebarPosition", fallback: "left", values: [("left", tr("Izquierda")), ("right", tr("Derecha"))])
                        choice(tr("Posición de la dirección"), "urlBarPosition", fallback: "top",
                               values: [("top", tr("Toolbar")), ("sidebar", tr("Barra lateral"))])
                        choice(tr("Altura de la barra superior"), "toolbarDensity", fallback: "standard",
                               values: [("standard", tr("Estándar")), ("compact", tr("Compacta"))])
                        choice(tr("Toolbar"), "topBarMode", fallback: "full", values: [("full", tr("Completa")), ("minimal", tr("Mínima"))])
                    }
                    preferenceToggle(tr("Mostrar solo el dominio en la dirección"), key: "minimalAddress")
                    choice(tr("Material"), "material", fallback: "solid", values: [("solid", tr("Sólido")), ("translucent", tr("Translúcido"))])
                    choice(tr("Radio de la página"), "frameRadius", fallback: "10px", values: [("0px", "0"), ("6px", "6"), ("10px", "10"), ("14px", "14"), ("18px", "18")])
                }
            }
            favoritesGridSettings
            nowPlayingSettings
            cardContainer {
                HStack(spacing: 8) {
                    choice(tr("Insignias de notificación"), "tabBadgeStyle", fallback: "glass",
                           values: [("glass", tr("Cristal neutro")), ("site", tr("Color del sitio"))])
                    TabBadgeView(badge: TabBadge(count: 100), url: "https://www.youtube.com",
                                 previewSiteColor: state.preferences["tabBadgeStyle"] == "site")
                    .accessibilityHidden(true)
                }
            }
            cardContainer {
                VStack(alignment: .leading, spacing: 3) {
                    choice(tr("Aplicar tema"), "spaceThemeMode", fallback: "per-space",
                           values: [("per-space", tr("Por espacio")), ("global", tr("Global"))])
                    choice(tr("Tema"), "colorScheme", fallback: "system",
                           values: [("system", tr("Sistema")),
                                    ("light", tr("Claro")),
                                    ("softWhite", tr("Blanco suave")),
                                    ("dark", tr("Oscuro")),
                                    ("pureBlack", tr("Negro puro")),
                                    ("scheduled", tr("Por horario"))])
                    if state.preferences["colorScheme"] == "scheduled" {
                        AppearanceScheduleControls(preferences: state.preferences, onChange: onSetPreference)
                    }
                    choice(tr("Acento"), "accentColor", fallback: "blue",
                           values: [("blue", tr("Azul Cobalto")), ("emerald", tr("Esmeralda")), ("purple", tr("Violeta")),
                                    ("rose", tr("Rosa")), ("steel", tr("Acero"))])
                }
            }
            cardContainer {
                AppIconPicker(
                    selection: state.preferences["appIcon"] ?? "principal",
                    palette: palette,
                    onSelect: { id in onSetPreference("appIcon", id) }
                )
            }
            if !NewTabLogo.available.isEmpty {
                cardContainer {
                    VStack(alignment: .leading, spacing: 12) {
                        NewTabLogoPicker(selection: state.preferences[NewTabLogo.preference]) { logo in
                            onSetPreference(NewTabLogo.preference, logo)
                        }
                        Divider()
                        let adaptiveEnabled = NewTabLogo.isAdaptiveEnabled(state.preferences)
                        let adaptiveBinding = Binding<Bool>(
                            get: { adaptiveEnabled },
                            set: { onSetPreference(NewTabLogo.adaptivePreference, $0 ? "true" : "false") }
                        )
                        Picker(tr("Color del logo"), selection: adaptiveBinding) {
                            Text(tr("Color original")).tag(false)
                            Text(tr("Adaptar al color del Space")).tag(true)
                        }
                        .pickerStyle(.segmented)
                        if adaptiveEnabled {
                            let intensityBinding = Binding<Double>(
                                get: { NewTabLogo.adaptiveIntensity(state.preferences) },
                                set: { onSetPreference(NewTabLogo.intensityPreference, String(format: "%.2f", $0)) }
                            )
                            HStack(spacing: 10) {
                                Text(tr("Intensidad"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Slider(value: intensityBinding, in: 0.15...1.0, step: 0.05)
                                Text(intensityBinding.wrappedValue.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.locale)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 38, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
    }

    private var favoritesGridSettings: some View {
        let metrics = FavoriteGridMetrics(width: favoritesExpandedWidth, compact: false,
                                          requestedColumns: state.favoriteColumns, hoverLayout: state.sidebarMode != .expanded)
        let storedColumns = state.favoriteColumns
        let columnLimit = state.sidebarMode == .expanded ? metrics.columnLimit : 5
        let supportedColumns = Array(2...columnLimit)
        let columnSelection = Binding(get: { storedColumns == 0 ? "auto" : String(storedColumns) },
                                      set: { onSetPreference("pinnedTabsColumns", $0) })
        var columns = [("auto", tr("Automático (favoritos)"))] + supportedColumns.map { (String($0), String($0)) }
        if storedColumns > 0 && !supportedColumns.contains(storedColumns) {
            columns.append((String(storedColumns), tr("%d guardadas", storedColumns)))
        }
        let occupiedRows = metrics.rows(for: state.favorites.count)
        let capacity = max(state.favoriteRows, occupiedRows)
        return cardContainer {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Favoritos")).font(.headline)
                settingsRow(tr("Columnas de favoritos")) {
                    SettingsMenu(label: tr("Columnas de favoritos"), selection: columnSelection, options: columns)
                }
                choice(tr("Filas preferidas"), "favoriteRows", fallback: String(FavoriteGridMetrics.preferredRows),
                       values: FavoriteGridMetrics.rowChoices.map { (String($0), String($0)) })
                Text(tr("Columnas: %d · Filas ocupadas: %d · Capacidad: %d", metrics.columns, occupiedRows, capacity))
                    .font(.footnote).foregroundStyle(.secondary)
                Text(tr("Los favoritos adicionales ocupan nuevas filas. El rail compacto usa una columna."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var nowPlayingSettings: some View {
        let enabled = state.preferences["nowPlayingEnabled"] != "false"
        return cardContainer {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Now Playing")).font(.headline)
                preferenceToggle(tr("Show Now Playing"), key: "nowPlayingEnabled", defaultValue: true)
                Group {
                    choice(
                        tr("Now Playing style"),
                        NowPlayingStyle.preference,
                        fallback: NowPlayingStyle.liquidGlass.rawValue,
                        values: NowPlayingStyle.allCases.map { ($0.rawValue, $0.label) }
                    )
                    preferenceToggle(tr("Show mute button"), key: "nowPlayingShowMute", defaultValue: true)
                    preferenceToggle(tr("Show progress line"), key: "nowPlayingShowProgress", defaultValue: true)
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.55)
            }
        }
    }

    // MARK: - Spaces Section (Features ColorDialView!)
    private var spacesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Espacios")).font(.headline)

            cardContainer {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        spaceList.frame(width: 188)
                        spaceColorEditor.frame(minWidth: 440, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        spaceList
                        spaceColorEditor
                        spaceSessionEditor
                    }
                }
            }
        }
    }

    private var spaceList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(state.spaces) { space in
                let selected = state.activeSpaceId == space.id
                Button {
                    if !selected { onSelectSpace(space.id) }
                } label: {
                    HStack(spacing: 9) {
                        Circle().fill(space.swiftUIColor).frame(width: 10, height: 10)
                        Text(space.name).fontWeight(selected ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 37)
                    .background(selected ? state.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button(action: onCreateSpace) { Label(tr("Crear espacio"), systemImage: "plus") }
                .padding(.top, 7)
        }
    }

    private var spaceColorEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            let global = state.preferences["spaceThemeMode"] == "global"
            Text(global ? tr("Acento global") : tr("Acento de ") + (state.activeSpace?.name ?? "este espacio"))
                .font(.system(size: 13, weight: .semibold))
            SpatialThemeDial(state: state, onPreference: onSetPreference)
                .id(global ? "global" : state.activeSpaceId)
        }
    }

    @State private var pendingSessionSwitch: (spaceID: String, spaceName: String, isolated: Bool)?

    private var spaceSessionEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            let space = state.activeSpace
            let isIsolated = space?.sharesSignIns == false
            Text(tr("Sesión"))
                .font(.system(size: 13, weight: .semibold))
            Picker("", selection: Binding(
                get: { isIsolated },
                set: { nextIsolated in
                    guard let space, nextIsolated != isIsolated else { return }
                    pendingSessionSwitch = (space.id, space.name, nextIsolated)
                }
            )) {
                Text(tr("Compartida (predeterminada)")).tag(false)
                Text(tr("Aislada (este espacio)")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(state.privateBrowsing || space == nil)

            Text(isIsolated
                 ? tr("Este espacio usa un almacén separado para cookies, sesiones y datos locales. Las extensiones y el autocompletado de contraseñas globales se desactivan aquí para evitar fugas entre almacenes.")
                 : tr("Comparte cookies y sesiones con el almacén predeterminado. Cambiar a modo aislado requiere iniciar sesión de nuevo y recargar las pestañas de este espacio."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .alert(
            tr("¿Cambiar el modo de sesión de «%@»?", pendingSessionSwitch?.spaceName ?? ""),
            isPresented: Binding(
                get: { pendingSessionSwitch != nil },
                set: { if !$0 { pendingSessionSwitch = nil } }
            )
        ) {
            Button(tr("Cambiar y recargar"), role: .none) {
                if let pending = pendingSessionSwitch {
                    state.onSetSpaceSessionIsolation?(pending.spaceID, pending.isolated)
                }
                pendingSessionSwitch = nil
            }
            Button(tr("Cancelar"), role: .cancel) {
                pendingSessionSwitch = nil
            }
        } message: {
            if pendingSessionSwitch?.isolated == true {
                Text(tr("Este espacio usará su propio almacén persistente. Tendrás que iniciar sesión de nuevo y las pestañas abiertas de este espacio se recargarán. No se copiarán cookies ni se borrarán tus datos compartidos; las extensiones y el autocompletado compartido quedarán desactivados en este espacio."))
            } else {
                Text(tr("Este espacio volverá al almacén predeterminado y sus pestañas abiertas se recargarán. Las sesiones y datos del almacén aislado se conservarán por si vuelves a activarlo."))
            }
        }
    }

    // MARK: - Privacy Section
    private var shieldEngineStatusSummary: String {
        if !state.shieldAdBlockEnabled {
            return tr("El bloqueo de anuncios y rastreadores está desactivado.")
        }
        let mode = state.shieldEngineMode
        if mode == "ubol" || (mode == "auto" && state.shieldUbolActive) {
            return tr("uBlock Origin Lite está activo; el filtrado nativo pesado se pausa para evitar doble bloqueo.")
        }
        if state.shieldRustReady {
            return tr("Vertical Shield nativo activo (%d reglas WebKit y filtrado cosmético).", state.shieldRustRuleCount)
        }
        return tr("Compilando reglas nativas de Vertical Shield en segundo plano…")
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("Privacidad y Seguridad"), subtitle: tr("Control de rastreo, cookies y aislamiento WebKit"))

            cardContainer {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(tr("Bloqueo de rastreadores y anuncios"), isOn: Binding(
                        get: { state.shieldAdBlockEnabled },
                        set: { onSetPreference("shieldEnabled", $0 ? "true" : "false") }
                    ))
                        .font(.system(size: 12, weight: .medium))

                    choice(tr("Motor de bloqueo"), "shieldEngineMode", fallback: "auto",
                           values: [
                               ("auto", tr("Automático (Escudo nativo salvo que uBOL esté activo)")),
                               ("native", tr("Vertical Shield nativo (adblock-rust)")),
                               ("ubol", tr("uBlock Origin Lite + base ligera"))
                           ])
                    .disabled(!state.shieldAdBlockEnabled)
                    .opacity(state.shieldAdBlockEnabled ? 1 : 0.55)

                    Text(shieldEngineStatusSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)

                    Divider()

                    choice(tr("Eliminación automática del historial"), "autoClearHistory", fallback: "never",
                           values: [("never", tr("Nunca")), ("7d", tr("Más de 7 días")), ("30d", tr("Más de 30 días")), ("on-quit", tr("Al salir"))])

                    HStack(spacing: 8) {
                        Button(tr("Borrar cookies…")) { state.onClearWebsiteData?("cookies", nil) }
                        Button(tr("Borrar caché…")) { state.onClearWebsiteData?("cache", nil) }
                        Button(tr("Borrar todos los datos…"), role: .destructive) { state.onClearWebsiteData?("all", nil) }
                    }
                    .disabled(state.privateBrowsing)

                    Divider()

                    HStack {
                        Text(tr("Datos almacenados por sitio"))
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button(tr("Consultar sitios")) { state.onRefreshWebsiteData?() }
                            .disabled(state.isRefreshingWebsiteData)
                    }
                    if !state.websiteDataRecords.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(state.websiteDataRecords.prefix(20)) { record in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(record.displayName).font(.system(size: 12))
                                        Text(record.dataTypes.joined(separator: ", "))
                                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Button(tr("Eliminar")) {
                                        state.onClearWebsiteData?("all", record.displayName)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    Divider()

                    Toggle(tr("Modo desarrollador (Inspector web)"), isOn: Binding(
                        get: { state.developerMode },
                        set: { onSetPreference("developerMode", $0 ? "true" : "false") }
                    ))
                    .font(.system(size: 12, weight: .medium))
                    Text(tr("Habilita Inspeccionar elemento en el menú contextual, Ver código fuente (⌥⌘U) y herramientas de desarrollo."))
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)

                    HStack(spacing: 8) {
                        Button(tr("Historial completo…")) { state.onOpenHistoryWindow?() }
                        Button(tr("Vertical Resource Lens…")) { state.onOpenResourceLens?() }
                        Button(tr("Certificado TLS…")) { state.onInspectTLS?() }
                    }
                }
            }
        }
    }

    // MARK: - Extensions Section
    private var extensionsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("Extensiones"), subtitle: tr("Administrar extensiones, permisos y compatibilidad de WebKit"))

            if !state.privateBrowsing {
                cardContainer {
                    HStack(spacing: 8) {
                        Button { onInstallFromWebStore() } label: {
                            Label(tr("Instalar desde Chrome Web Store…"), systemImage: "arrow.down.circle")
                        }
                        Button { onImportExtension(false) } label: {
                            Label(tr("Importar archivo CRX"), systemImage: "doc.badge.plus")
                        }
                        Button { onImportExtension(true) } label: {
                            Label(tr("Cargar carpeta"), systemImage: "folder.badge.plus")
                        }
                    }
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    if state.extensions.isEmpty {
                        Text(tr("No tienes extensiones instaladas aún."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(state.extensions) { ext in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    ExtensionIconView(path: ext.iconPath, size: 28, enabled: ext.enabled, accent: state.accentColor)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(ext.name)
                                                .font(.system(size: 13, weight: .semibold))
                                            Text("v\(ext.version)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                            if ext.isAdapted {
                                                Text(tr("Adaptada"))
                                                    .font(.system(size: 10, weight: .medium))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                                    .help(tr("Copia derivada adaptada localmente (no firmada por el publicador)."))
                                            }
                                        }
                                        Text(ext.id)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Toggle(ext.name, isOn: Binding(
                                        get: { ext.enabled },
                                        set: { onToggleExtension(ext.id, $0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(SwitchToggleStyle())
                                }

                                if !ext.permissions.isEmpty || !ext.hostPermissions.isEmpty {
                                    let summary = (ext.permissions + ext.hostPermissions).prefix(6).joined(separator: " · ")
                                    Text(tr("Permisos: %@", summary))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                if let warning = ext.compatibilityWarning {
                                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.orange)
                                }

                                HStack(spacing: 8) {
                                    if ext.canAdapt {
                                        Button(tr("Adaptar compatibilidad…")) { onAdaptExtension(ext.id) }
                                    }
                                    if ext.id == BitwardenPopupDiagnostics.extensionID {
                                        Button(ext.isFreshBitwardenTrial ? tr("Restaurar Bitwarden anterior") : tr("Probar instalación limpia")) {
                                            onBitwardenTrial(ext.isFreshBitwardenTrial)
                                        }
                                        bitwardenDiagnosticControl(enabled: ext.isLoaded && ext.hasPopup)
                                    }
                                    Spacer()
                                    if !ext.isFreshBitwardenTrial && !ext.isBundled {
                                        Button(tr("Desinstalar…"), role: .destructive) { onRemoveExtension(ext.id) }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            if ext.id != state.extensions.last?.id {
                                Divider().opacity(0.2)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func bitwardenDiagnosticControl(enabled: Bool) -> some View {
        switch diagnostic.status {
        case .armed, .capturing:
            HStack(spacing: 6) {
                Text(tr("Abre Bitwarden sin introducir credenciales."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button(tr("Detener diagnóstico")) { diagnostic.stop() }
            }
        case .saving:
            Text(tr("Guardando diagnóstico local…"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        default:
            HStack(spacing: 6) {
                Button(tr("Activar diagnóstico local")) { diagnostic.arm() }
                    .disabled(!enabled)
                if diagnostic.status == .saved {
                    Text(tr("Diagnóstico guardado."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if diagnostic.status == .failed {
                    Text(tr("No se pudo guardar."))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                } else if diagnostic.status == .expired {
                    Text(tr("Caducó sin abrir Bitwarden."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - About Section (NO hue sliders here!)
    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title: tr("Acerca de Vertical"), subtitle: tr("Información de versión, motor y licencias"))

            cardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "compass.drawing")
                            .font(.system(size: 32))
                            .foregroundColor(state.accentColor)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Vertical")
                                    .font(.system(size: 16, weight: .bold))
                                Text(tr("Pre-Alpha"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(Capsule())
                            }
                            Text(tr("Versión %@ (Build %@) • Native SwiftUI + AppKit Engine", state.appShortVersion, state.appBuildVersion))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    Divider().opacity(0.2)

                    Text(tr("Navegador para macOS con motor WebKit."))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)

                    Divider().opacity(0.2)

                    HStack {
                        Text(tr("Runtime de WebKit:"))
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text("WKWebView / WebKit2 macOS 14+")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    HStack {
                        Text(tr("Licencia:"))
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text(tr("GPL-3.0-only (componentes de terceros bajo sus licencias)"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 10) {
                    settingsRow(tr("Canal de actualizaciones")) {
                        Text(updateChannelBadgeTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(updateChannelBadgeColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Capsule())
                    }

                    settingsRow(tr("Actualizaciones")) {
                        Button(tr("Buscar actualizaciones…")) {
                            state.onCheckForUpdates?()
                        }
                        .disabled(state.isUpdateFeedConfigured && !state.canCheckForUpdates)
                    }

                    if let pendingVersion = state.pendingInstallOnQuitVersion {
                        HStack(spacing: 8) {
                            Text(tr("Actualización %@ lista para instalar al cerrar.", pendingVersion))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.secondary)
                            Spacer()
                            Button(tr("Instalar y reiniciar ahora")) {
                                state.onInstallPendingUpdateNow?()
                            }
                            .controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.accentColor.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    Toggle(isOn: Binding(
                        get: { state.automaticUpdateChecks },
                        set: { state.onSetAutomaticUpdateChecks?($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Comprobar actualizaciones automáticamente"))
                                .font(.system(size: 13))
                            Text(tr("Solo se consulta el canal configurado si activas esta opción o pulsas Buscar actualizaciones."))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondary)
                        }
                    }
                    .disabled(!state.isUpdateFeedConfigured)

                    Toggle(isOn: Binding(
                        get: { state.automaticUpdateDownloads },
                        set: { state.onSetAutomaticUpdateDownloads?($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Descargar e instalar actualizaciones automáticamente"))
                                .font(.system(size: 13))
                            Text(tr("Requiere comprobaciones automáticas activadas y firma EdDSA válida."))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondary)
                        }
                    }
                    .disabled(!state.isUpdateFeedConfigured || !state.automaticUpdateChecks)

                    Divider().opacity(0.2)

                    Toggle(isOn: Binding(
                        get: { state.privateUpdateChannelEnabled },
                        set: { state.onSetPrivateUpdateChannelEnabled?($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Canal privado local (opt-in)"))
                                .font(.system(size: 13))
                            Text(tr("Usa un feed local loopback o HTTPS privado con verificación EdDSA y Developer ID sin alterar el canal público."))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondary)
                        }
                    }
                    .disabled(!state.hasValidUpdatePublicKey)

                    if state.privateUpdateChannelEnabled {
                        settingsRow(tr("URL del canal privado")) {
                            TextField(tr("URL del canal privado"), text: $privateFeedDraft, prompt: Text(tr("http://127.0.0.1:8787/appcast.xml")))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 250)
                                .onSubmit { state.onApplyPrivateUpdateFeedURL?(privateFeedDraft) }
                            Button(tr("Aplicar")) {
                                state.onApplyPrivateUpdateFeedURL?(privateFeedDraft)
                            }
                        }
                    }

                    if let feedback = state.privateUpdateFeedback, !feedback.isEmpty {
                        Text(feedback)
                            .font(.system(size: 11))
                            .foregroundStyle(state.privateUpdateFeedbackIsError ? Color.red : Color.green)
                    }

                    if !state.updateStatusMessage.isEmpty {
                        Text(state.updateStatusMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondary)
                    }
                }
                .onAppear {
                    privateFeedDraft = state.privateUpdateFeedURL
                }
                .onChange(of: state.privateUpdateFeedURL) { _, updated in
                    if privateFeedDraft != updated {
                        privateFeedDraft = updated
                    }
                }
            }
        }
    }

    private var updateChannelBadgeTitle: String {
        switch state.updateChannelKind {
        case .privateLocal:
            return tr("Canal privado local (EdDSA)")
        case .publicHTTPS:
            return tr("HTTPS + EdDSA activo")
        case .unconfigured:
            return tr("Manual (Pre-Alpha)")
        }
    }

    private var updateChannelBadgeColor: Color {
        switch state.updateChannelKind {
        case .privateLocal:
            return .blue
        case .publicHTTPS:
            return .green
        case .unconfigured:
            return palette.secondary
        }
    }

    // MARK: - Migration Engine Section

    @ViewBuilder
    private var migrationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: tr("Importar desde otro navegador"),
                compact: true,
                subtitle: tr("Importa marcadores, carpetas e historial de forma segura sin modificar tus datos actuales.")
            )

            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    if state.privateBrowsing {
                        Text(tr("La importación está deshabilitada en navegación privada."))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondary)
                    } else {
                        settingsRow(tr("Origen")) {
                            SettingsMenu(label: tr("Origen"), selection: Binding(
                                get: { state.migrationSource },
                                set: { state.onMigrationAction?(.selectSource($0)) }
                            ), options: MigrationBrowserSource.allCases.map { ($0, $0.displayName) })
                        }

                        Text(state.migrationSource.fileHint)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondary)

                        if !state.migrationProfiles.isEmpty {
                            settingsRow(tr("Perfil detectado")) {
                                SettingsMenu(label: tr("Perfil detectado"), selection: Binding(
                                    get: { state.migrationSelectedProfileId ?? "" },
                                    set: { id in
                                        if let profile = state.migrationProfiles.first(where: { $0.id == id }) {
                                            state.onMigrationAction?(.selectProfile(profile))
                                        }
                                    }
                                ), options: [("", tr("Seleccionar perfil…"))] + state.migrationProfiles.map { ($0.id, $0.label) })
                            }
                        }

                        HStack(spacing: 10) {
                            Button(tr("Seleccionar archivo o carpeta…")) {
                                state.onMigrationAction?(.pickFileOrFolder)
                            }
                            if let fileName = state.migrationSelectedFileName {
                                Text(fileName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if state.migrationCanUndo {
                                Button(tr("Deshacer última importación")) {
                                    state.onMigrationAction?(.undoLastImport)
                                }
                            }
                        }

                        if let preview = state.migrationPreview {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(tr("Vista previa"))
                                    .font(.system(size: 12, weight: .semibold))

                                if preview.availableCategories.contains(.bookmarks) {
                                    Toggle(isOn: Binding(
                                        get: { state.migrationCategories.contains(.bookmarks) },
                                        set: { enabled in
                                            if enabled { state.migrationCategories.insert(.bookmarks) }
                                            else { state.migrationCategories.remove(.bookmarks) }
                                        }
                                    )) {
                                        Text(tr("Marcadores y carpetas (%d marcadores, %d carpetas)", preview.bookmarkCount, preview.folderCount))
                                            .font(.system(size: 12))
                                    }
                                }

                                if preview.availableCategories.contains(.history) {
                                    Toggle(isOn: Binding(
                                        get: { state.migrationCategories.contains(.history) },
                                        set: { enabled in
                                            if enabled { state.migrationCategories.insert(.history) }
                                            else { state.migrationCategories.remove(.history) }
                                        }
                                    )) {
                                        Text(tr("Historial de navegación (%d entradas)", preview.historyCount))
                                            .font(.system(size: 12))
                                    }
                                }

                                if !preview.topFolderNames.isEmpty {
                                    Text(tr("Carpetas principales: %@", preview.topFolderNames.joined(separator: ", ")))
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondary)
                                        .lineLimit(2)
                                }

                                if state.migrationCategories.contains(.bookmarks) {
                                    settingsRow(tr("Espacio de destino")) {
                                        SettingsMenu(label: tr("Espacio de destino"), selection: Binding(
                                            get: { state.migrationTargetSpaceId },
                                            set: { newSpace in
                                                state.migrationTargetSpaceId = newSpace
                                                state.migrationTargetFolderId = nil
                                            }
                                        ), options: state.spaces.map { ($0.id, $0.name) })
                                    }

                                    let spaceFolders = state.allSidebarGroups.filter {
                                        $0.spaceId == state.migrationTargetSpaceId && $0.kind == "folder"
                                    }
                                    if !spaceFolders.isEmpty {
                                        settingsRow(tr("Carpeta de destino")) {
                                            SettingsMenu(label: tr("Carpeta de destino"), selection: Binding(
                                                get: { state.migrationTargetFolderId ?? "" },
                                                set: { state.migrationTargetFolderId = $0.isEmpty ? nil : $0 }
                                            ), options: [("", tr("Raíz del Espacio"))] + spaceFolders.map { folder in
                                                (folder.id, spaceFolders.folderPath(to: folder.id).map(\.name).joined(separator: " / "))
                                            })
                                        }
                                    }

                                    if state.migrationTargetFolderId == nil {
                                        Toggle(tr("Añadir marcadores raíz a Favoritos"), isOn: $state.migrationRootToFavorites)
                                            .font(.system(size: 12))
                                    }
                                }

                                if !preview.extensionCandidates.isEmpty {
                                    HStack(spacing: 8) {
                                        Text(tr("Compatible Chrome Web Store extensions detected: %d", preview.extensionCandidates.count))
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondary)
                                        Spacer()
                                        Button(tr("Reinstall compatible extensions…")) {
                                            state.onMigrationAction?(.reinstallExtensions)
                                        }
                                        .controlSize(.small)
                                    }
                                }

                                if preview.skippedUnsafeCount > 0 {
                                    Text(tr("Se omitirán %d enlaces con esquema interno o no seguro.", preview.skippedUnsafeCount))
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondary)
                                }
                                ForEach(preview.warnings, id: \.self) { warning in
                                    Text(warning)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.orange)
                                }

                                HStack(spacing: 10) {
                                    Button(tr("Importar datos seleccionados")) {
                                        state.onMigrationAction?(.runImport)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(state.migrationInProgress || state.migrationCategories.intersection(preview.availableCategories).isEmpty)

                                    Button(tr("Cancelar")) {
                                        state.onMigrationAction?(.clearPreview)
                                    }

                                    if state.migrationInProgress {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                }
                                .padding(.top, 2)
                            }

                        }

                        if state.migrationPreviewLoading {
                            ProgressView(tr("Reading selected data…")).controlSize(.small)
                        }

                        if let err = state.migrationError {
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.red)
                        }

                        if let res = state.migrationResult {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tr("Resumen de importación"))
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tr("Marcadores: %d importados, %d duplicados, %d omitidos • Carpetas: %d creadas, %d reutilizadas",
                                        res.bookmarksImported, res.bookmarksDuplicated, res.bookmarksSkipped, res.foldersCreated, res.foldersReused))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                                Text(tr("Historial: %d importados, %d duplicados, %d omitidos",
                                        res.historyImported, res.historyDuplicated, res.historySkipped))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                            }

                        }
                    }
                }
            }
        }
        .onAppear {
            if state.migrationProfiles.isEmpty {
                state.onMigrationAction?(.selectSource(state.migrationSource))
            }
        }
    }

    // MARK: - Data Export Section

    @ViewBuilder
    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: tr("Exportar datos de Vertical"),
                compact: true,
                subtitle: tr("Export bookmarks or save a portable backup of selected browsing data.")
            )

            if state.privateBrowsing {
                Text(tr("La exportación está deshabilitada en navegación privada."))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
            } else {
                cardContainer {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("Exportar marcadores a HTML"))
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tr("Formato Netscape compatible con todos los navegadores."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                            }
                            Spacer()
                            Button(tr("Exportar HTML…")) {
                                state.onExportAction?(.exportBookmarksHTML)
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tr("Export Vertical Backup (JSON)"))
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(tr("Incluye Espacios, Favoritos, Carpetas y Pestañas."))
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondary)
                                }
                                Spacer()
                                Button(tr("Exportar JSON…")) {
                                    state.onExportAction?(.exportDataJSON(includeHistory: state.exportIncludeHistory))
                                }
                            }

                            Button(tr("Exportar historial a CSV…")) {
                                state.onExportAction?(.exportHistoryCSV)
                            }
                            Toggle(tr("Incluir historial de navegación"), isOn: $state.exportIncludeHistory)
                                .font(.system(size: 12))

                            if state.exportIncludeHistory {
                                Text(tr("Browsing history includes page titles and visited addresses that may contain sensitive data."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.orange)
                            }
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("Restore Vertical Backup (JSON)"))
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tr("Choose Spaces, folders, tabs, favorites, or history to add from a Vertical JSON export."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                            }
                            Spacer()
                            Button(tr("Restore JSON…")) {
                                state.onExportAction?(.importBackupJSON)
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tr("Passwords (CSV & Keychain)"))
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(tr("Stores credentials in macOS Keychain. Exporting writes plaintext CSV and requires confirmation + authentication."))
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondary)
                                }
                                Spacer()
                                HStack(spacing: 8) {
                                    Button(tr("Import CSV…")) {
                                        state.onExportAction?(.importPasswordsCSV)
                                    }
                                    Button(tr("Export CSV…")) {
                                        state.onExportAction?(.exportPasswordsCSV)
                                    }
                                }
                            }
                        }

                        if let status = state.exportStatusMessage {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                    .font(.system(size: 12))
                                Text(status)
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.secondary)
                            }
                            .padding(.top, 4)
                        }
                    }

                }
            }
        }
    }

    // MARK: - Helpers
    private func sectionHeader(title: String, compact: Bool = false, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: compact ? 17 : 24, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
        .padding(.bottom, 4)
    }

    private func cardContainer<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(
                palette.isPureSurface ? palette.surface : Color.primary.opacity(palette.dark ? 0.055 : 0.045),
                in: .rect(cornerRadius: 11)
            )
            .overlay {
                if palette.isPureSurface {
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(palette.border, lineWidth: 0.75)
                }
            }
    }
}


struct SettingsMenu<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]

    private var currentTitle: String {
        options.first(where: { $0.0 == selection })?.1 ?? ""
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { option in
                Button {
                    selection = option.0
                } label: {
                    if option.0 == selection {
                        Label(option.1, systemImage: "checkmark")
                    } else {
                        Text(option.1)
                    }
                }
            }
        } label: {
            Text(currentTitle)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .padding(.horizontal, 9)
        .frame(width: 204, height: 30, alignment: .trailing)
        .background(Color.primary.opacity(0.065), in: .rect(cornerRadius: 6))
        .accessibilityLabel(label)
        .accessibilityValue(currentTitle)
    }
}

private struct AppIconVariant: Identifiable {
    let id: String
    let name: String
}

private struct AppIconPicker: View {
    let selection: String
    let palette: ChromePalette
    let onSelect: (String) -> Void

    private static let variants: [AppIconVariant] = [
        AppIconVariant(id: "principal", name: tr("Principal")),
        AppIconVariant(id: "dark", name: tr("Dark")),
        AppIconVariant(id: "crystalPurple", name: tr("Crystal Purple")),
        AppIconVariant(id: "oceanBlue", name: tr("Ocean Blue")),
        AppIconVariant(id: "palletePink", name: tr("Palette Pink")),
        AppIconVariant(id: "whistleGreen", name: tr("Whistle Green"))
    ]

    private static let variantImages: [String: NSImage] = {
        var result: [String: NSImage] = [:]
        for variant in variants {
            if let url = Bundle.main.url(forResource: variant.id, withExtension: "png", subdirectory: "AppIcons"),
               let image = NSImage(contentsOf: url) {
                result[variant.id] = image
            }
        }
        return result
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Ícono de la aplicación"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(tr("Cambia el ícono de Vertical en el Dock al instante"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 10)], spacing: 10) {
                ForEach(Self.variants) { variant in
                    let isSelected = selection == variant.id
                    Button {
                        onSelect(variant.id)
                    } label: {
                        VStack(spacing: 7) {
                            Group {
                                if let nsImage = Self.variantImages[variant.id] {
                                    Image(nsImage: nsImage)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.surface)
                                }
                            }
                            .frame(width: 56, height: 56)

                            Text(variant.name)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.text : palette.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? palette.accent.opacity(0.12) : palette.surface.opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent.opacity(0.45) : .clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(variant.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
    }
}


private struct AppearanceScheduleControls: View {
    let preferences: [String: String]
    let onChange: (String, String) -> Void
    @State private var equalTimes = false
    private let timeZone = TimeZone(secondsFromGMT: 0)!

    var body: some View {
        let schedule = AppearanceSchedule.read(preferences)
        VStack(alignment: .leading, spacing: 8) {
            timePicker(tr("Claro desde"), key: AppearanceSchedule.lightKey, minute: schedule.light, other: schedule.dark)
            timePicker(tr("Oscuro desde"), key: AppearanceSchedule.darkKey, minute: schedule.dark, other: schedule.light)
            if equalTimes { Text(tr("Elige horas distintas para claro y oscuro.")).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 5)
        .environment(\.timeZone, timeZone)
    }

    private func timePicker(_ label: String, key: String, minute: Int, other: Int) -> some View {
        DatePicker(label, selection: Binding(
            get: { Date(timeIntervalSince1970: TimeInterval(minute * 60)) },
            set: { date in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                let selected = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
                equalTimes = selected == other
                if !equalTimes { onChange(key, String(selected)) }
            }
        ), displayedComponents: .hourAndMinute)
        .datePickerStyle(.stepperField)
    }
}
