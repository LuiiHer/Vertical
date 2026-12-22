import AppKit
import SwiftUI

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case importData = 1
    case workspace = 2
    case protection = 3
    case ready = 4

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .welcome: return tr("Welcome")
        case .importData: return tr("Import")
        case .workspace: return tr("Workspace")
        case .protection: return tr("Protection")
        case .ready: return tr("Ready")
        }
    }
}

enum UBOLConsentPhase: Equatable {
    case idle
    case enabling
    case enabled
    case baselineOnly
    case failed(String)
}

@MainActor
enum BrowserAppIconCache {
    private static var cache: [String: NSImage] = [:]

    private static let bundleIDs: [String: [String]] = [
        "Google Chrome": ["com.google.Chrome"],
        "Chromium": ["org.chromium.Chromium"],
        "Brave": ["com.brave.Browser"],
        "Microsoft Edge": ["com.microsoft.edgemac"],
        "Arc": ["company.thebrowser.Browser"],
        "Dia": ["company.thebrowser.dia"],
        "Ardia": ["com.ardia.browser"],
        "Helium": ["net.imput.helium"],
        "Vivaldi": ["com.vivaldi.Vivaldi"],
        "Opera": ["com.operasoftware.Opera"],
        "Search": ["com.officecommun.search"],
        "Orion": ["com.kagi.kagimacOS"],
        "Firefox": ["org.mozilla.firefox"],
        "Zen": ["app.zen-browser.zen", "org.mozilla.zen"],
        "Safari": ["com.apple.Safari"]
    ]

    static func icon(for browserName: String, appURL: URL? = nil) -> NSImage? {
        let key = appURL?.path ?? browserName
        if let cached = cache[key] { return cached }
        if let appURL {
            let img = NSWorkspace.shared.icon(forFile: appURL.path)
            cache[key] = img
            return img
        }
        let candidates = bundleIDs[browserName] ?? []
        for bid in candidates {
            if let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                let img = NSWorkspace.shared.icon(forFile: resolved.path)
                cache[key] = img
                return img
            }
        }
        return nil
    }
}

struct NativeTranslucentBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}

@MainActor
final class OnboardingModel: ObservableObject {
    @Published var step: OnboardingStep = .welcome
    @Published var layoutChoice: ChromeLayout = .normal
    @Published var accentHex: String = "#3B82F6"
    @Published var theme = "system" {
        didSet {
            if theme != oldValue { onPreviewTheme?(theme) }
        }
    }
    @Published var searchEngine: String = "google"
    var ubolAvailable = false
    @Published var ubolPhase: UBOLConsentPhase = .idle
    @Published var defaultBrowserSet: Bool = false
    @Published var defaultBrowserRequesting: Bool = false
    @Published var defaultBrowserFeedback: String?
    @Published var discoveredBrowsers: [DiscoveredBrowserEntry] = []
    @Published var selectedProfileID: String?
    @Published var selectedManualBrowserNotice: String?
    @Published var importSummary: String?
    @Published var importError: String?
    @Published var passwordImportSummary: String?

    var ubolAllSitesGranted: Bool { ubolPhase == .enabled }

    var onApplySearchEngine: ((String) -> Void)?
    var onSelectProfile: ((MigrationDetectedProfile) -> Void)?
    var onClearProfile: (() -> Void)?
    var onPickBookmarksOrBrowser: ((MigrationBrowserSource) -> Void)?
    var onImportPasswordsCSV: (() -> Void)?
    var onRunProfileImport: (() -> Void)?
    var onSetUBOLAllSites: ((Bool) async -> Result<Void, Error>)?
    var onSetDefaultBrowser: (() async -> DefaultBrowserManager.RequestOutcome)?
    var onPreviewTheme: ((String) -> Void)?
    var onComplete: (() -> Void)?
    var onSkip: (() -> Void)?

    func requestDefaultBrowser() {
        guard !defaultBrowserRequesting, !defaultBrowserSet else { return }
        defaultBrowserRequesting = true
        defaultBrowserFeedback = nil
        Task { @MainActor in
            let outcome = await onSetDefaultBrowser?()
            defaultBrowserRequesting = false
            if let outcome {
                defaultBrowserSet = (outcome.status == .isDefault || outcome.status == .partial)
                defaultBrowserFeedback = outcome.feedback
            }
        }
    }

    func activateUBOLAllSites() {
        guard ubolAvailable, ubolPhase != .enabling else { return }
        ubolPhase = .enabling
        Task { @MainActor in
            let outcome = await onSetUBOLAllSites?(true) ?? .success(())
            switch outcome {
            case .success:
                ubolPhase = .enabled
            case .failure(let err):
                ubolPhase = .failed(err.localizedDescription)
            }
        }
    }

    func useBaselineOnly() {
        guard ubolAvailable, ubolPhase != .enabling else { return }
        ubolPhase = .enabling
        Task { @MainActor in
            let outcome = await onSetUBOLAllSites?(false) ?? .success(())
            switch outcome {
            case .success:
                ubolPhase = .baselineOnly
            case .failure(let err):
                ubolPhase = .failed(err.localizedDescription)
            }
        }
    }

    func advance() {
        if let next = OnboardingStep(rawValue: step.rawValue + 1) {
            step = next
        } else {
            finish()
        }
    }

    func back() {
        if let prev = OnboardingStep(rawValue: step.rawValue - 1) {
            step = prev
        }
    }

    func finish() {
        onComplete?()
    }

    func skip() {
        onSkip?()
    }
}

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    let browserState: BrowserState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var pointerOffset: CGSize = .zero

    private let searchEngines: [(id: String, name: String)] = [
        ("google", "Google"),
        ("duckduckgo", "DuckDuckGo"),
        ("kagi", "Kagi"),
        ("brave", "Brave"),
        ("bing", "Bing"),
        ("ecosia", "Ecosia")
    ]

    var body: some View {
        ZStack {
            backgroundSurface
            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 28)
                    .padding(.top, 22)

                Spacer(minLength: 12)

                stepContent
                    .id(model.step)
                    .frame(maxWidth: 880, maxHeight: 520)
                    .padding(.horizontal, 28)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 12)),
                        removal: .opacity
                    ))

                Spacer(minLength: 12)

                footerBar
                    .padding(.horizontal, 28)
                    .padding(.bottom, 22)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: model.step)
        .onKeyPress(.escape) {
            model.skip()
            return .handled
        }
    }

    private var backgroundSurface: some View {
        let base = colorScheme == .dark
            ? Color(red: 0.043, green: 0.071, blue: 0.063)
            : Color(red: 0.980, green: 0.969, blue: 0.941)
        let accent = Color(hex: model.accentHex) ?? Color(red: 0.055, green: 0.353, blue: 0.278)
        return ZStack {
            if reduceTransparency {
                base.ignoresSafeArea()
            } else {
                NativeTranslucentBackdrop(material: .hudWindow).ignoresSafeArea()
                base.opacity(colorScheme == .dark ? 0.92 : 0.94).ignoresSafeArea()
            }
            RadialGradient(
                colors: [accent.opacity(colorScheme == .dark ? 0.30 : 0.16), .clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 680
            )
            .ignoresSafeArea()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 22, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Text("Vertical")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.88))
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { s in
                    Capsule()
                        .fill(s.rawValue <= model.step.rawValue ? (Color(hex: model.accentHex) ?? .accentColor) : Color.primary.opacity(0.14))
                        .frame(width: s == model.step ? 22 : 7, height: 6)
                        .accessibilityLabel(s.label)
                }
            }

            Spacer()

            Button(tr("Skip Setup")) {
                model.skip()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .welcome:
            welcomeStep
        case .importData:
            importStep
        case .workspace:
            workspaceStep
        case .protection:
            protectionStep
        case .ready:
            readyStep
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 22) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 88, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
            }

            VStack(spacing: 10) {
                Text(tr("A calmer, spatial way to browse."))
                    .font(.system(size: 32, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                Text(tr("Vertical organizes your work into Spaces, keeps tabs quiet when idle, and puts privacy and speed first."))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }

            liveBrowserPreview(interactive: false)
                .frame(height: 230)
                .frame(maxWidth: 560)
        }
    }

    private var importStep: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("Bring your world with you"))
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                Text(tr("Import bookmarks, folders, history, or passwords CSV without touching your existing browser."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)

                if !model.discoveredBrowsers.isEmpty {
                    Text(tr("Detected browsers"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(model.discoveredBrowsers) { browser in
                                if browser.profiles.isEmpty {
                                    let isSelected = model.selectedProfileID == browser.id
                                    Button {
                                        model.selectedProfileID = browser.id
                                        model.onClearProfile?()
                                        if case .manualExportOnly(let reason) = browser.support {
                                            model.selectedManualBrowserNotice = reason
                                        }
                                    } label: {
                                        browserRowLabel(
                                            name: browser.browserName,
                                            subtitle: tr("Manual import (HTML / CSV)"),
                                            appURL: browser.appURL,
                                            selected: isSelected
                                        )
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    ForEach(browser.profiles) { prof in
                                        let selected = model.selectedProfileID == prof.id
                                        Button {
                                            model.selectedProfileID = prof.id
                                            model.selectedManualBrowserNotice = nil
                                            model.onSelectProfile?(prof)
                                        } label: {
                                            browserRowLabel(
                                                name: prof.label,
                                                subtitle: capabilityText(for: prof),
                                                appURL: browser.appURL,
                                                selected: selected
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 165)
                } else {
                    Text(tr("No readable browser profiles were found. You can still choose an exported file."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
                }

                Menu(tr("Choose a file…")) {
                    Button(tr("Bookmarks HTML…")) {
                        model.onPickBookmarksOrBrowser?(.bookmarksHTML)
                    }
                    Button(tr("Safari…")) {
                        model.onPickBookmarksOrBrowser?(.safari)
                    }
                    Button(tr("History CSV…")) {
                        model.onPickBookmarksOrBrowser?(.historyCSV)
                    }
                    Divider()
                    Button(tr("Passwords CSV…")) {
                        model.onImportPasswordsCSV?()
                    }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Preview & Import Status Panel
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Import Preview"))
                        .font(.system(size: 13, weight: .semibold))
                    if browserState.migrationPreviewLoading {
                        ProgressView(tr("Reading selected data…"))
                            .controlSize(.small)
                    } else if let preview = browserState.migrationPreview {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(preview.sourceLabel + (preview.profileName.map { " · \($0)" } ?? ""))
                                .font(.system(size: 12, weight: .medium))
                            HStack(spacing: 16) {
                                Label(tr("migration.bookmarkCount", preview.bookmarkCount), systemImage: "bookmark")
                                Label(tr("migration.folderCount", preview.folderCount), systemImage: "folder")
                                Label(tr("migration.historyCount", preview.historyCount), systemImage: "clock")
                            }
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            ForEach(MigrationCategory.allCases.filter { preview.availableCategories.contains($0) }) { category in
                                Toggle(category.title, isOn: Binding(
                                    get: { browserState.migrationCategories.contains(category) },
                                    set: { selected in
                                        if selected { browserState.migrationCategories.insert(category) }
                                        else { browserState.migrationCategories.remove(category) }
                                    }))
                                .controlSize(.small)
                            }
                            if preview.skippedUnsafeCount > 0 {
                                Text(tr("Skipped %d unsupported URLs.", preview.skippedUnsafeCount))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(preview.warnings.indices, id: \.self) { index in
                                Text(preview.warnings[index])
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button(tr("Import Selected")) {
                                model.onRunProfileImport?()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(browserState.migrationCategories.isEmpty)
                            .tint(Color(hex: model.accentHex) ?? .accentColor)
                        }
                    } else {
                        Text(model.selectedManualBrowserNotice ??
                             tr("Select a detected profile or choose an exported file to preview counts before importing."))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    if let msg = model.importSummary {
                        Label(msg, systemImage: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if let pwdMsg = model.passwordImportSummary {
                        Label(pwdMsg, systemImage: "key")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if let err = model.importError ?? browserState.migrationError {
                        Label(err, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .frame(width: 310, height: 320, alignment: .topLeading)
            .background(doubleBezelCard)
        }
    }

    private var workspaceStep: some View {
        let variant: ChromeSurfaceVariant = model.theme == AppearanceMode.softWhite.rawValue ? .softWhite
            : model.theme == AppearanceMode.pureBlack.rawValue ? .pureBlack : .standard
        let palette = ChromePalette(dark: workspaceColorScheme == .dark,
                                    accent: Color(hex: model.accentHex) ?? .accentColor,
                                    surfaceVariant: variant)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("Shape your workspace"))
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                Text(tr("Choose how tabs frame your page, pick a Space accent, and set your default search engine."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)

                ChromeLayoutPicker(selection: model.layoutChoice, palette: palette,
                                   sidebarOnRight: browserState.sidebarOnRight,
                                   normalSidebarMode: browserState.preferences["sidebarMode"] ?? "expanded") {
                    model.layoutChoice = $0
                }

                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(tr("Tema"), selection: $model.theme) {
                            Text(tr("Sistema")).tag("system")
                            Text(tr("Claro")).tag("light")
                            Text(tr("Blanco suave")).tag("softWhite")
                            Text(tr("Oscuro")).tag("dark")
                            Text(tr("Negro puro")).tag("pureBlack")
                        }
                        .pickerStyle(.menu)

                        Text(tr("Space Accent"))
                            .font(.system(size: 12, weight: .semibold))
                        SpatialThemeSwatches(
                            selection: model.accentHex,
                            activeColorScheme: model.theme,
                            onSelect: { hex in
                                model.accentHex = hex
                                if model.theme == AppearanceMode.softWhite.rawValue {
                                    model.theme = AppearanceMode.light.rawValue
                                } else if model.theme == AppearanceMode.pureBlack.rawValue {
                                    model.theme = AppearanceMode.dark.rawValue
                                }
                            },
                            onSelectAppearance: { model.theme = $0 }
                        )
                        DisclosureGroup(tr("Ajustes del tema")) {
                            ColorDialView(hex: model.accentHex) { model.accentHex = $0 }
                        }

                        Picker(tr("Search Engine"), selection: $model.searchEngine) {
                            ForEach(searchEngines, id: \.id) { eng in
                                Text(eng.name).tag(eng.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    liveBrowserPreview(interactive: true)
                        .environment(\.colorScheme, workspaceColorScheme)
                        .frame(width: 380, height: 245)
                }
            }
            .padding(2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var workspaceColorScheme: ColorScheme {
        switch model.theme {
        case "light", "softWhite": return .light
        case "dark", "pureBlack": return .dark
        default: return colorScheme
        }
    }

    private var protectionStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(tr("Privacy & Ad Protection"))
                .font(.system(size: 24, weight: .semibold, design: .serif))
            Text(model.ubolAvailable
                 ? tr("Vertical includes baseline content blocking. WebKit requires your explicit consent before uBlock Origin Lite can filter requests across websites.")
                 : tr("Vertical applies its built-in content blocker. This build does not include uBlock Origin Lite."))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: 640, alignment: .leading)

            HStack(spacing: 16) {
                if model.ubolAvailable {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Label(tr("uBlock Origin Lite"), systemImage: "shield.lefthalf.filled")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            switch model.ubolPhase {
                            case .enabling:
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.small)
                                    Text(tr("Enabling…"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            case .enabled:
                                Label(tr("Active on All Sites"), systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.green)
                            case .baselineOnly:
                                Label(tr("Baseline Active"), systemImage: "checkmark.shield")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                            case .failed:
                                Label(tr("Failed"), systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.orange)
                            case .idle:
                                EmptyView()
                            }
                        }

                        Text({
                            switch model.ubolPhase {
                            case .enabling:
                                return tr("Compiling filter lists and applying WebKit site permissions…")
                            case .enabled:
                                return tr("Protected on all websites with uBlock Origin Lite. You can revoke or adjust per-site access anytime in Settings.")
                            case .baselineOnly:
                                return tr("Using Vertical's built-in baseline blocker. You can enable uBlock Origin Lite on specific sites or all sites later.")
                            case .failed(let msg):
                                return tr("Could not apply extension permissions: %@", msg)
                            case .idle:
                                return tr("Installed and ready. Grant access on all websites now, or keep Vertical's built-in baseline blocker and enable per-site later.")
                            }
                        }())
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        Spacer()

                        HStack(spacing: 8) {
                            if model.ubolPhase == .enabled {
                                Button {
                                    model.useBaselineOnly()
                                } label: {
                                    Text(tr("Switch to Baseline Only"))
                                }
                                .controlSize(.regular)
                            } else {
                                Button {
                                    model.activateUBOLAllSites()
                                } label: {
                                    if case .failed = model.ubolPhase {
                                        Text(tr("Retry All Sites"))
                                    } else {
                                        Text(tr("Enable on All Sites"))
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color(hex: model.accentHex) ?? .accentColor)
                                .disabled(model.ubolPhase == .enabling)

                                Button(tr("Use Baseline Only")) {
                                    model.useBaselineOnly()
                                }
                                .controlSize(.regular)
                                .disabled(model.ubolPhase == .enabling || model.ubolPhase == .baselineOnly)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: model.ubolPhase)
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
                    .background(doubleBezelCard)

                }

                VStack(alignment: .leading, spacing: 10) {
                    Label(tr("Default Browser"), systemImage: "safari")
                        .font(.system(size: 14, weight: .semibold))
                    Text(tr("Open links from Mail, Slack, or Terminal directly in Vertical."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if let feedback = model.defaultBrowserFeedback, !feedback.isEmpty {
                        Text(feedback)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(model.defaultBrowserSet ? tr("Default Browser Requested") : tr("Set as Default Browser")) {
                        model.requestDefaultBrowser()
                    }
                    .disabled(model.defaultBrowserSet || model.defaultBrowserRequesting)
                }
                .padding(18)
                .frame(width: 270)
                .frame(minHeight: 170, alignment: .topLeading)
                .background(doubleBezelCard)
            }
        }
        .frame(maxWidth: 740, alignment: .leading)
    }

    private var readyStep: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color(hex: model.accentHex) ?? .accentColor)
            Text(tr("You're ready to browse."))
                .font(.system(size: 28, weight: .semibold, design: .serif))
            Text(tr("You can revisit the interactive Getting Started Guide anytime from the Help menu."))
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 10) {
                Label(model.layoutChoice.title, systemImage: "sidebar.left")
                Divider().frame(height: 12)
                Label(model.ubolAllSitesGranted ? tr("uBlock Origin Lite") : tr("Baseline Active"),
                      systemImage: model.ubolAllSitesGranted ? "shield.lefthalf.filled" : "checkmark.shield")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            Button {
                model.finish()
            } label: {
                Text(tr("Start Browsing"))
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 26)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: model.accentHex) ?? .accentColor)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var footerBar: some View {
        HStack {
            if model.step != .welcome {
                Button(tr("Back")) {
                    model.back()
                }
                .controlSize(.large)
            }
            Spacer()
            if model.step != .ready {
                Button(model.step == .welcome ? tr("Begin Setup") : tr("Continue")) {
                    model.advance()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: model.accentHex) ?? .accentColor)
                .controlSize(.large)
                .disabled(model.step == .importData && browserState.migrationPreviewLoading)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func liveBrowserPreview(interactive: Bool) -> some View {
        let accent = Color(hex: model.accentHex) ?? Color(red: 0.055, green: 0.353, blue: 0.278)
        let showSidebar = !model.layoutChoice.isClear || model.layoutChoice == .clearFavicons || model.layoutChoice == .clearFixed
        let floatingRail = model.layoutChoice == .clearFloatingRail
        let compactSidebar = model.layoutChoice.usesFaviconRail
        let tiltX = reduceMotion ? 0.0 : Double(pointerOffset.height) * -0.025
        let tiltY = reduceMotion ? 0.0 : Double(pointerOffset.width) * 0.025

        return ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))

            HStack(spacing: 8) {
                if showSidebar {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            Circle().fill(.red.opacity(0.75)).frame(width: 7, height: 7)
                            Circle().fill(.yellow.opacity(0.75)).frame(width: 7, height: 7)
                            Circle().fill(.green.opacity(0.75)).frame(width: 7, height: 7)
                        }
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(accent.opacity(0.28))
                            .frame(height: 18)
                        ForEach(0..<3, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(idx == 0 ? 0.16 : 0.08))
                                .frame(height: 14)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .frame(width: compactSidebar ? 44 : 112)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accent.opacity(0.14))
                    )
                }

                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 20)
                        .overlay(alignment: .leading) {
                            Text("vertical://space")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 8)
                        }
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.16), Color.primary.opacity(0.03)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((interactive ? workspaceColorScheme : colorScheme) == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.72))
                )
            }
            .padding(10)
            .overlay(alignment: .leading) {
                if floatingRail {
                    VStack(spacing: 5) {
                        ForEach(0..<4) { _ in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(accent.opacity(0.5))
                                .frame(width: 12, height: 12)
                        }
                    }
                    .padding(7)
                    .background(.regularMaterial, in: .rect(cornerRadius: 10))
                    .padding(.leading, 18)
                }
            }
        }
        .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0))
        .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0))
        .onContinuousHover { phase in
            guard interactive, !reduceMotion else { return }
            switch phase {
            case .active(let loc):
                pointerOffset = CGSize(width: loc.x - 190, height: loc.y - 122.5)
            case .ended:
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    pointerOffset = .zero
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82), value: model.layoutChoice)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82), value: model.accentHex)
    }

    private var doubleBezelCard: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
    }

    private func browserRowLabel(name: String, subtitle: String, appURL: URL?, selected: Bool) -> some View {
        HStack(spacing: 10) {
            if let appIcon = BrowserAppIconCache.icon(for: name, appURL: appURL) {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 16))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 12.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color(hex: model.accentHex) ?? .accentColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.08 : 0.04))
        )
    }

    private func capabilityText(for profile: MigrationDetectedProfile) -> String {
        var parts: [String] = []
        if profile.hasBookmarks { parts.append(tr("Bookmarks")) }
        if profile.hasHistory { parts.append(tr("History")) }
        return parts.isEmpty ? tr("Profile folder") : parts.joined(separator: " · ")
    }
}
