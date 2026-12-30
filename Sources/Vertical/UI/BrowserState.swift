import Foundation
import SwiftUI
import Observation

public enum SidebarMode: String, Codable {
    case expanded
    case collapsed
    case hidden
}

public enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case search = "Búsqueda"
    case appearance = "Apariencia"
    case navigation = "Pestañas y navegación"
    case downloads = "Descargas"
    case shortcuts = "Atajos"
    case extensions = "Contraseñas y extensiones"
    case privacy = "Privacidad y Escudo"
    case about = "Acerca de"

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("General")
        case .search: return tr("Búsqueda")
        case .appearance: return tr("Apariencia")
        case .navigation: return tr("Pestañas y navegación")
        case .downloads: return tr("Descargas")
        case .shortcuts: return tr("Atajos")
        case .extensions: return tr("Contraseñas y extensiones")
        case .privacy: return tr("Privacidad y Escudo")
        case .about: return tr("Acerca de")
        }
    }

    public var iconName: String {
        switch self {
        case .general: return "gearshape"
        case .search: return "magnifyingglass"
        case .appearance: return "paintpalette"
        case .navigation: return "sidebar.left"
        case .downloads: return "arrow.down.to.line"
        case .shortcuts: return "command"
        case .privacy: return "shield.lefthalf.filled"
        case .extensions: return "puzzlepiece.extension"
        case .about: return "info.circle"
        }
    }
}

public struct SpaceModel: Identifiable, Codable, Equatable {
    public var id: String
    public var name: String
    public var icon: String
    public var color: String // Hex string: "#3B82F6"
    public var hue: Double = 217.0
    public var saturation: Double = 0.91
    public var luminosity: Double = 0.60
    public var sharesSignIns: Bool?
    public var sessionStoreId: String?
    public var webColorScheme: String? // "system", "light", "dark"

    public init(id: String, name: String, icon: String, color: String, hue: Double = 217, saturation: Double = 0.9, luminosity: Double = 0.6, sharesSignIns: Bool? = nil, sessionStoreId: String? = nil, webColorScheme: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.hue = hue
        self.saturation = saturation
        self.luminosity = luminosity
        self.sharesSignIns = sharesSignIns
        self.sessionStoreId = sessionStoreId
        self.webColorScheme = webColorScheme
    }

    public var swiftUIColor: Color {
        Color(hex: color) ?? Color.accentColor
    }
}

struct SidebarGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: String
    let parentID: String?
    let isCollapsed: Bool
    var spaceId: String = ""
    var color: String? = nil

    static let folderColorPalette: [(name: String, hex: String)] = [
        (tr("Cobalto"), "#3B82F6"),
        (tr("Esmeralda"), "#10B981"),
        (tr("Violeta"), "#7C3AED"),
        (tr("Ámbar"), "#F59E0B"),
        (tr("Rosa"), "#EC4899"),
        (tr("Cian"), "#06B6D4"),
        (tr("Coral"), "#EF4444"),
        (tr("Grafito"), "#64748B")
    ]
}

extension Array where Element == SidebarGroup {
    func folderPath(to id: String) -> [SidebarGroup] {
        var path: [SidebarGroup] = []
        var visited = Set<String>()
        var nextID: String? = id
        while let id = nextID, visited.insert(id).inserted, let folder = first(where: { $0.id == id }) {
            path.append(folder)
            nextID = folder.parentID
        }
        return path.reversed()
    }
}

public struct TabBadge: Equatable {
    public var count: Int?
    public var isDot: Bool
    public var customLabel: String?

    public init(count: Int? = nil, isDot: Bool = false, customLabel: String? = nil) {
        self.count = count
        self.isDot = isDot
        self.customLabel = customLabel
    }

    public var displayLabel: String {
        if let customLabel, !customLabel.isEmpty { return customLabel }
        guard let count else { return "" }
        return count > 99 ? "99+" : "\(count)"
    }
}

public struct TabModel: Identifiable, Equatable {
    public var id: String
    public var url: String
    public var title: String
    public var favicon: String?
    public var spaceId: String
    public var isPinned: Bool
    public var isDiscarded: Bool
    public var isLoading: Bool
    public var favoriteUrl: String?
    public var hasAudioPlaying: Bool
    public var isMuted: Bool
    public var badge: TabBadge?
    public var audioTabID: String?
    var groupID: String? = nil

    public init(id: String, url: String, title: String, favicon: String? = nil, spaceId: String, isPinned: Bool = false, isDiscarded: Bool = false, isLoading: Bool = false, favoriteUrl: String? = nil, hasAudioPlaying: Bool = false, isMuted: Bool = false, badge: TabBadge? = nil, audioTabID: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.favicon = favicon
        self.spaceId = spaceId
        self.isPinned = isPinned
        self.isDiscarded = isDiscarded
        self.isLoading = isLoading
        self.favoriteUrl = favoriteUrl
        self.hasAudioPlaying = hasAudioPlaying
        self.isMuted = isMuted
        self.badge = badge
        self.audioTabID = audioTabID
    }
}

public struct ExtensionItem: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var version: String
    public var description: String
    public var iconPath: String?
    public var enabled: Bool
    public var isLoaded: Bool
    public var hasPopup: Bool
    public var isAdapted: Bool
    public var isFreshBitwardenTrial = false
    public var isBundled: Bool
    public var canAdapt: Bool
    public var compatibilityWarning: String?
    public var permissions: [String]
    public var hostPermissions: [String]

    public init(id: String, name: String, version: String, description: String, iconPath: String? = nil, enabled: Bool, isLoaded: Bool, hasPopup: Bool = true, isAdapted: Bool = false, canAdapt: Bool = false, isFreshBitwardenTrial: Bool = false, isBundled: Bool = false, compatibilityWarning: String? = nil, permissions: [String] = [], hostPermissions: [String] = []) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.iconPath = iconPath
        self.enabled = enabled
        self.isLoaded = isLoaded
        self.hasPopup = hasPopup
        self.isAdapted = isAdapted
        self.canAdapt = canAdapt
        self.isFreshBitwardenTrial = isFreshBitwardenTrial
        self.isBundled = isBundled
        self.compatibilityWarning = compatibilityWarning
        self.permissions = permissions
        self.hostPermissions = hostPermissions
    }
}

public struct DownloadItem: Identifiable, Equatable {
    public var id: String
    public var filename: String
    public var url: String
    public var progress: Double // 0.0 .. 1.0
    public var state: String // "progressing", "completed", "interrupted", "cancelled"
    public var bytesReceived: Int64
    public var totalBytes: Int64

    public init(id: String, filename: String, url: String, progress: Double, state: String, bytesReceived: Int64 = 0, totalBytes: Int64 = 0) {
        self.id = id
        self.filename = filename
        self.url = url
        self.progress = progress
        self.state = state
        self.bytesReceived = bytesReceived
        self.totalBytes = totalBytes
    }
}

public struct HistoryItem: Identifiable, Equatable {
    public var id: String
    public var url: String
    public var title: String
    public var visitedAt: Double

    public init(id: String, url: String, title: String, visitedAt: Double = 0) {
        self.id = id
        self.url = url
        self.title = title
        self.visitedAt = visitedAt
    }
}

public enum CardSnapshotStatus: Equatable {
    case idle
    case loading
    case ready
    case unavailable(String)
}

public struct LiveCardModel: Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var url: String
    public var title: String
    public var favicon: String?
    public var snapshotPath: String?
    public var lastUpdatedAt: Date?
    public var status: CardSnapshotStatus
    public var autoRefresh: Bool

    public init(
        id: String,
        spaceId: String,
        url: String,
        title: String,
        favicon: String? = nil,
        snapshotPath: String? = nil,
        lastUpdatedAt: Date? = nil,
        status: CardSnapshotStatus = .idle,
        autoRefresh: Bool = false
    ) {
        self.id = id
        self.spaceId = spaceId
        self.url = url
        self.title = title
        self.favicon = favicon
        self.snapshotPath = snapshotPath
        self.lastUpdatedAt = lastUpdatedAt
        self.status = status
        self.autoRefresh = autoRefresh
    }
}

enum CommandDestination: Equatable {
    case tab(window: UUID, id: String, fallbackURL: String)
    case favorite(url: String)
    case history(url: String)
    case input(String)
    case quickSearchSuggestion(QuickSearchShortcut)
    case quickSearch(URLRequest)
    case space(String)
    case action(String)

    var url: String? {
        switch self {
        case .tab(_, _, let url), .favorite(let url), .history(let url): return url
        case .input, .quickSearchSuggestion, .quickSearch, .space, .action: return nil
        }
    }

    static func webURL(_ raw: String) -> URLComponents? {
        guard let parts = URLComponents(string: raw), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil, parts.url != nil else { return nil }
        return parts
    }

    static func typedWebURL(_ text: String) -> URLComponents? {
        if let url = webURL(text) { return url }
        guard !text.contains("://"), !text.contains(where: \.isWhitespace),
              text.contains(".") || text.hasPrefix("localhost") else { return nil }
        return webURL("https://" + text)
    }

    static func urlKey(_ raw: String) -> String {
        guard var parts = webURL(raw) else { return raw }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        return parts.string ?? raw
    }

    static func displayURL(_ raw: String) -> String {
        guard var parts = webURL(raw) else {
            return ["vertical://newtab", "vertical://settings", "vertical://cards"].contains(raw) ? raw : ""
        }
        parts.query = nil
        parts.fragment = nil
        return parts.string ?? ""
    }

    static func displayTitle(_ title: String, url: String) -> String {
        guard let parts = webURL(url) else { return title == url ? displayURL(url) : title }
        if title.isEmpty || title == url || title.contains("://") { return displayURL(url) }
        if parts.queryItems?.contains(where: { item in
            guard let value = item.value, value.count >= 8 else { return false }
            return title.contains(value)
        }) == true {
            return parts.host ?? ""
        }
        if let fragment = parts.fragment, fragment.count >= 8, title.contains(fragment) { return parts.host ?? "" }
        return title
    }
}

struct CommandItem: Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var icon: String
    var category: String
    var shortcut: String? = nil
    var favicon: String? = nil
    var destination: CommandDestination
}

enum MigrationUIAction {
    case selectSource(MigrationBrowserSource)
    case selectProfile(MigrationDetectedProfile)
    case pickFileOrFolder
    case runImport
    case reinstallExtensions
    case undoLastImport
    case clearPreview
}

public enum DownloadIndicatorState: Equatable {
    case hidden
    case downloading(progress: Double?) // nil = indeterminate
    case completed
    case failed
}

public enum VerticalExportAction {
    case exportBookmarksHTML
    case exportHistoryCSV
    case exportDataJSON(includeHistory: Bool)
    case importBackupJSON
    case importPasswordsCSV
    case exportPasswordsCSV
}

@MainActor
@Observable
public final class BrowserState {

    // Spaces & Navigation
    public var spaces: [SpaceModel] = []
    public var activeSpaceId: String = "space-general" {
        didSet { cachedSidebarProjection = nil }
    }
    public var spaceTransitionDirection: Int = 1
    public var tabs: [TabModel] = [] {
        didSet { cachedSidebarProjection = nil }
    }
    public var activeTabId: String = "" {
        didSet { cachedSidebarProjection = nil }
    }
    public var activeTabURL: String = ""

    var usesNewTabBackdrop: Bool {
        activeTab?.url == "vertical://newtab" && !isSettingsOpen && !isSplit
    }

    var surfaceVariant: ChromeSurfaceVariant {
        switch preferences[AppearanceMode.preference] {
        case AppearanceMode.softWhite.rawValue: return .softWhite
        case AppearanceMode.pureBlack.rawValue: return .pureBlack
        default: return .standard
        }
    }

    var usesPureSurface: Bool {
        surfaceVariant != .standard
    }

    var chromeBackdropTranslucency: Double {
        if usesPureSurface { return 0 }
        return usesNewTabBackdrop || translucentChrome ? min(max(chromeTranslucency, 0), 1) : 0
    }

    // Split View
    public var isSplit: Bool = false
    var splitLeftTabId: String?
    public var splitTabId: String? = nil
    var onDropLocalPDFs: (([URL]) -> Void)?
    public var splitRatio: CGFloat = 0.5
    public var isSplitPickerOpen: Bool = false

    // Sidebar
    public var sidebarMode: SidebarMode = .expanded
    public var isSidebarHovered: Bool = false
    public var isSidebarExpandedTemporarily: Bool = false

    var compactToolbar: Bool { preferences["toolbarDensity"] == "compact" }

    var toolbarHeight: CGFloat { Self.toolbarHeight(for: preferences["toolbarDensity"]) }

    static func toolbarHeight(for density: String?) -> CGFloat { density == "compact" ? 29 : 40 }

    var preferences: [String: String] = [:]
    var customQuickSearchShortcuts: [QuickSearchShortcut] = []
    var quickSearchCatalog: QuickSearchCatalog?
    var quickSearchBangsEnabled: Bool { preferences[QuickSearchShortcut.bangsKey] == "true" }
    var activeQuickSearch: QuickSearchShortcut?
    @ObservationIgnored var commandBarFieldFocused = false
    var quickSearchEnabled: Bool { preferences[QuickSearchShortcut.enabledKey] != "false" }
    @ObservationIgnored var onSetQuickSearchShortcuts: (([QuickSearchShortcut]) -> Void)?
    var tabSweep: TabSweep = .off
    var tabArchive: [ArchivedTab] = []
    var restorableArchivedTabs: Set<String> = []
    var isTabArchiveOpen = false
    var spaceRoutes: [String: String] = [:]
    var nowPlaying: NowPlayingItem?
    var onToggleNowPlaying: ((String) -> Void)?
    var onMuteNowPlaying: ((String) -> Void)?
    var onPreviousNowPlaying: ((String) -> Void)?
    var onNextNowPlaying: ((String) -> Void)?
    var onFocusNowPlaying: ((String) -> Void)?
    var onDismissNowPlaying: ((String) -> Void)?
    var onRenameTab: ((String) -> Void)?
    var onAutoGroupTabs: (() -> Void)?
    var onOpenTabArchive: (() -> Void)?
    var onRestoreArchivedTab: ((String) -> Void)?
    var onRemoveArchivedTab: ((String) -> Void)?
    var onSetSpaceRoute: ((String, String?) -> Void)?
    var quickAccess: [TabModel] = []
    var onResolveShortcutIcons: (() -> Void)?
    var favorites: [TabModel] = [] {
        didSet { cachedSidebarProjection = nil }
    }
    var favoriteColumns = 0
    var favoriteRows: Int {
        guard let raw = preferences["favoriteRows"], let rows = Int(raw),
              FavoriteGridMetrics.rowChoices.contains(rows) else { return FavoriteGridMetrics.preferredRows }
        return rows
    }
    var compactDensity = false
    var sidebarOnRight = false
    var sidebarAddress = false
    var topAddress = true
    var hoverExpand = true
    var translucentChrome = false
    var frameRadius: CGFloat = 10
    var isFullscreen = false
    var chromeAccent = Color(hex: "#3B82F6")!
    var chromeGradientStops: [String] = ["#3B82F6"]
    var chromeIntensity: Double = 0.55
    var chromeTranslucency: Double = 0.76
    var chromeGradientDirection: String = "topToBottom"
    var chromeGrainEnabled: Bool = false
    var chromeGrainAmount: Double = 0
    var chromeGradientPositions: [Double] = []
    var chromeGradientVerticalPositions: [Double] = []
    var privateBrowsing = false
    var defaultBrowserStatus: DefaultBrowserStatus = .notDefault
    var defaultBrowserBusy = false
    var defaultBrowserFeedback: String? = nil
    var defaultBrowserFeedbackIsError = false
    var onRequestDefaultBrowser: (() -> Void)?
    var onRefreshDefaultBrowser: (() -> Void)?

    // Software Updates (Sparkle 2)
    public var appShortVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    public var appBuildVersion: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "48"
    var updateChannelKind: UpdateManager.UpdateChannel = .unconfigured
    public var isUpdateFeedConfigured: Bool = false
    public var hasValidUpdatePublicKey: Bool = false
    public var canCheckForUpdates: Bool = true
    public var automaticUpdateChecks: Bool = false
    public var automaticUpdateDownloads: Bool = false
    public var pendingInstallOnQuitVersion: String? = nil
    public var privateUpdateChannelEnabled: Bool = false
    public var privateUpdateFeedURL: String = ""
    public var privateUpdateFeedback: String? = nil
    public var privateUpdateFeedbackIsError: Bool = false
    public var updateStatusMessage: String = ""
    var onCheckForUpdates: (() -> Void)?
    var onInstallPendingUpdateNow: (() -> Void)?
    var onSetAutomaticUpdateChecks: ((Bool) -> Void)?
    var onSetAutomaticUpdateDownloads: ((Bool) -> Void)?
    var onSetPrivateUpdateChannelEnabled: ((Bool) -> Void)?
    var onApplyPrivateUpdateFeedURL: ((String) -> Void)?

    // Contextual Autofocus (P0)
    public enum FocusTarget: Equatable {
        case none
        case newTab
        case sidebarAddress
        case toolbarAddress
        case commandBar
    }
    var shortcutOverrides: [String: String] = [:]
    var chromeLayout: ChromeLayout = .normal
    var clearToolbarVisible = false
    var addressEditing = false {
        didSet {
            if oldValue && !addressEditing { onAddressEditingEnded?() }
        }
    }
    var sidebarRenaming = false {
        didSet {
            if oldValue && !sidebarRenaming { onAddressEditingEnded?() }
        }
    }
    var onAddressEditingEnded: (() -> Void)?
    public var hiddenSuggestions: Set<String> = []
    public func hideSuggestion(_ str: String) {
        hiddenSuggestions.insert(str)
    }
    var toast: (message: String, icon: String)?
    public var focusRequestID: UUID = UUID()
    public var focusTarget: FocusTarget = .none

    // Visual Tab Switcher HUD (P0)
    public var isTabSwitcherOpen: Bool = false
    public var tabSwitcherItems: [TabModel] = []
    public var tabSwitcherSelectedIndex: Int = 0
    public var tabSwitcherOriginalTabId: String = ""

    // Omnibox
    public var omniboxText: String = ""
    public var isOmniboxFocused: Bool = false
    public var canGoBack: Bool = false
    public var canGoForward: Bool = false
    public var isLoadingCurrentTab: Bool = false

    // Command Bar
    public var isCommandBarOpen: Bool = false
    @ObservationIgnored weak var normalAddressField: NSControl?
    @ObservationIgnored weak var addressSuggestionSurface: NSView?
    @ObservationIgnored weak var commandBarSurface: NSView?

    // Settings Tab / Page
    public var isSettingsOpen: Bool = false
    var sidebarGroups: [SidebarGroup] = [] {
        didSet { cachedSidebarProjection = nil }
    }

    @ObservationIgnored private var cachedSidebarProjection: SidebarProjection?

    var sidebarProjection: SidebarProjection {
        // Read the observable inputs even on a cache hit so each sidebar tracks them.
        let inputs = (tabs: tabs, groups: sidebarGroups, favorites: favorites,
                      spaceID: activeSpaceId, activeTabID: activeTabId)
        if let cachedSidebarProjection { return cachedSidebarProjection }
        let projection = SidebarProjection(
            tabs: inputs.tabs, groups: inputs.groups, favorites: inputs.favorites,
            spaceID: inputs.spaceID, activeTabID: inputs.activeTabID
        )
        cachedSidebarProjection = projection
        return projection
    }

    var allSidebarGroups: [SidebarGroup] = []
    let tabDragWindowID = UUID()
    public var settingsSection: SettingsSection = .general
    public var settingsScrollOffset: CGFloat = 0

    // Migration Engine
    public var migrationSource: MigrationBrowserSource = .bookmarksHTML
    public var migrationProfiles: [MigrationDetectedProfile] = []
    public var migrationSelectedProfileId: String? = nil
    public var migrationSelectedFileName: String? = nil
    public var migrationPreview: MigrationPreview? = nil
    public var migrationCategories: Set<MigrationCategory> = [.bookmarks, .history]
    public var migrationTargetSpaceId: String = ""
    public var migrationTargetFolderId: String? = nil
    public var migrationRootToFavorites: Bool = true
    public var migrationPreviewLoading = false
    public var migrationInProgress: Bool = false
    public var migrationError: String? = nil
    public var migrationResult: MigrationImportResult? = nil
    public var migrationCanUndo: Bool = false
    var onMigrationAction: ((MigrationUIAction) -> Void)?

    // Data Export
    public var exportIncludeHistory: Bool = false
    public var exportStatusMessage: String? = nil
    var onExportAction: ((VerticalExportAction) -> Void)?
    var cachedFaviconForAddress: ((String) -> String?)?

    // Shield (Site permissions & protection)
    public var isShieldOpen: Bool = false
    public var shieldSiteHost: String = ""
    public var shieldTrackersBlocked: Int = 0
    public var shieldAdBlockEnabled: Bool = true
    public var shieldEngineMode: String = "auto"
    public var shieldUbolActive: Bool = false
    public var shieldRustReady: Bool = false
    public var shieldRustRuleCount: Int = 0
    public var shieldHttpsOnly: Bool = true
    public var shieldPermissions: [String: Bool] = [
        "camera": false,
        "microphone": false,
        "location": false
    ]
    public var shieldPermissionStates: [String: String] = [:]

    // Extensions
    public var isExtensionsMenuOpen: Bool = false
    public var extensions: [ExtensionItem] = []
    public var activePopoverExtensionId: String? = nil
    @ObservationIgnored weak var extensionsPopupView: NSView?
    @ObservationIgnored private let extensionsToggleViews = NSHashTable<NSView>.weakObjects()

    @ObservationIgnored weak var toolbarExtensionsToggle: NSView?
    @ObservationIgnored weak var sidebarExtensionsToggle: NSView?
    @ObservationIgnored let extensionToolbarButtons = NSMapTable<NSString, NSView>.strongToWeakObjects()
    var extensionsMenuFromSidebar = false

    func registerExtensionsToggleView(_ view: NSView) {
        if !extensionsToggleViews.contains(view) {
            extensionsToggleViews.add(view)
        }
    }

    func isPointInsideExtensionsUI(_ windowPoint: NSPoint, in window: NSWindow) -> Bool {
        if let popup = extensionsPopupView,
           popup.window === window,
           !popup.isHiddenOrHasHiddenAncestor,
           popup.convert(popup.bounds, to: nil).contains(windowPoint) {
            return true
        }
        for toggle in extensionsToggleViews.allObjects {
            if toggle.window === window,
               !toggle.isHiddenOrHasHiddenAncestor,
               toggle.convert(toggle.bounds, to: nil).contains(windowPoint) {
                return true
            }
        }
        return false
    }

    // Downloads
    public var isDownloadsOpen: Bool = false
    public var downloads: [DownloadItem] = []
    public var downloadIndicatorState: DownloadIndicatorState = .hidden
    public var isDownloadsPopoverOpen: Bool = false
    var onToggleDownloadsAtAnchor: ((CGRect, NSRectEdge) -> Void)?
    var onRequestTabHoverPreview: ((String, CGRect) -> Void)?
    var onCancelTabHoverPreview: ((String?) -> Void)?

    // Color Customizer Dial (for Active Space)
    public var colorDialHex: String = "#3B82F6"

    // Vertical Grab + Grab Shelf
    public enum GrabUIAction {
        case toggleMode
        case exitMode
        case toggleShelf
        case openShelf
        case closeShelf
        case dismissCandidate
        case saveColor
        case saveTypography
        case saveText
        case saveImage
        case saveSVG
        case saveElement
        case copyItem(GrabItem)
        case deleteItems(Set<String>)
        case updateNote(String, String)
        case exportZIP([GrabItem])
        case cancelExport
    }
    public var isGrabActive: Bool = false
    public var isGrabShelfOpen: Bool = false
    public var grabCandidate: GrabInspectCandidate? = nil
    public var grabItems: [GrabItem] = []
    public var isGrabExporting: Bool = false
    public var grabStatusMessage: String? = nil
    @ObservationIgnored var grabThumbnailProvider: ((GrabItem) -> NSImage?)?
    @ObservationIgnored var grabAssetURLProvider: ((GrabItem) -> URL?)?
    var onGrabAction: ((GrabUIAction) -> Void)?

    var usesSiteBadgeColor = false

    // Command Bar & History & Live Cards
    public var historyItems: [HistoryItem] = []
    var searchCommandHistory: ((String) async -> [HistoryRecord])?
    public var canReopenClosedTab: Bool = false
    public var liveCards: [LiveCardModel] = []
    public private(set) var liveCardSnapshots: [String: NSImage] = [:]
    private var liveCardSnapshotOrder: [String] = []
    private var liveCardSnapshotCosts: [String: Int] = [:]
    public private(set) var liveCardSnapshotTotalBytes: Int = 0

    public static let maxLiveCardSnapshotBytes = 16 * 1024 * 1024
    public static let maxLiveCardSnapshotCount = 12

    public static func decodedBitmapCost(for image: NSImage) -> Int {
        var total = 0
        for rep in image.representations {
            if let bmp = rep as? NSBitmapImageRep {
                total += bmp.bytesPerRow * bmp.pixelsHigh
            } else if rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
                total += rep.pixelsWide * rep.pixelsHigh * 4
            }
        }
        if total == 0 {
            total = Int(image.size.width.rounded()) * Int(image.size.height.rounded()) * 4
        }
        return max(1, total)
    }

    public func setLiveCardSnapshot(_ image: NSImage, for id: String) {
        let cost = Self.decodedBitmapCost(for: image)
        guard cost <= Self.maxLiveCardSnapshotBytes else {
            removeLiveCardSnapshot(for: id)
            return
        }
        if let oldCost = liveCardSnapshotCosts[id] {
            liveCardSnapshotTotalBytes = max(0, liveCardSnapshotTotalBytes - oldCost)
        }
        liveCardSnapshots[id] = image
        liveCardSnapshotCosts[id] = cost
        liveCardSnapshotTotalBytes += cost
        liveCardSnapshotOrder.removeAll { $0 == id }
        liveCardSnapshotOrder.append(id)
        while (liveCardSnapshotTotalBytes > Self.maxLiveCardSnapshotBytes || liveCardSnapshots.count > Self.maxLiveCardSnapshotCount),
              !liveCardSnapshotOrder.isEmpty {
            let evicted = liveCardSnapshotOrder.removeFirst()
            liveCardSnapshots.removeValue(forKey: evicted)
            if let evictedCost = liveCardSnapshotCosts.removeValue(forKey: evicted) {
                liveCardSnapshotTotalBytes = max(0, liveCardSnapshotTotalBytes - evictedCost)
            }
        }
    }

    public func removeLiveCardSnapshot(for id: String) {
        liveCardSnapshots.removeValue(forKey: id)
        liveCardSnapshotOrder.removeAll { $0 == id }
        if let oldCost = liveCardSnapshotCosts.removeValue(forKey: id) {
            liveCardSnapshotTotalBytes = max(0, liveCardSnapshotTotalBytes - oldCost)
        }
    }

    public func clearLiveCardSnapshots() {
        liveCardSnapshots.removeAll()
        liveCardSnapshotOrder.removeAll()
        liveCardSnapshotCosts.removeAll()
        liveCardSnapshotTotalBytes = 0
    }

    public init() {}

    // Browser Essentials
    public struct WebsiteDataSiteItem: Identifiable, Equatable {
        public let id: String
        public let displayName: String
        public let dataTypes: [String]
        public init(displayName: String, dataTypes: [String]) {
            self.id = displayName
            self.displayName = displayName
            self.dataTypes = dataTypes
        }
    }
    public var websiteDataRecords: [WebsiteDataSiteItem] = []
    public var isRefreshingWebsiteData: Bool = false
    public var developerMode: Bool = false
    public var responsiveViewportMode: String = "desktop"
    var onRefreshWebsiteData: (() -> Void)?
    var onClearWebsiteData: ((String, String?) -> Void)?
    var onOpenHistoryWindow: (() -> Void)?
    var onOpenResourceLens: (() -> Void)?
    var onChooseDownloadsFolder: (() -> Void)?
    var onExportBookmarksHTML: (() -> Void)?
    var onInspectTLS: (() -> Void)?
    var onSetSpaceSessionIsolation: ((String, Bool) -> Void)?

    #if VERTICAL_ISOLATED_BUILD
    public static var qaNativeShellBodyEvalCount = 0
    #endif

    public var currentSpaceCards: [LiveCardModel] {
        liveCards.filter { $0.spaceId == activeSpaceId }
    }

    public var activeSpace: SpaceModel? {
        spaces.first { $0.id == activeSpaceId } ?? spaces.first
    }

    public var activeTab: TabModel? {
        tabs.first { $0.id == activeTabId }
    }

    public var splitTab: TabModel? {
        guard let id = splitTabId else { return nil }
        return tabs.first { $0.id == id }
    }

    public var currentSpaceTabs: [TabModel] {
        tabs.filter { $0.spaceId == activeSpaceId && !$0.isPinned && $0.favoriteUrl == nil }
    }

    public var pinnedTabs: [TabModel] {
        tabs.filter { $0.spaceId == activeSpaceId && $0.isPinned && $0.favoriteUrl == nil }
    }

    public var accentColor: Color {
        chromeAccent
    }

    public var activeSpaceName: String {
        spaces.first { $0.id == activeSpaceId }?.name ?? tr("General")
    }

    public func closeAllPopovers() {
        isShieldOpen = false
        isExtensionsMenuOpen = false
        isDownloadsOpen = false
        isSplitPickerOpen = false
        isGrabShelfOpen = false
    }
}

// Extension to parse HEX colors in SwiftUI
extension Color {
    public init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0
        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }

        let r, g, b, a: Double
        let length = hexSanitized.count

        if length == 6 {
            r = Double((rgb & 0xFF0000) >> 16) / 255.0
            g = Double((rgb & 0x00FF00) >> 8) / 255.0
            b = Double(rgb & 0x0000FF) / 255.0
            a = 1.0
        } else if length == 8 {
            r = Double((rgb & 0xFF000000) >> 24) / 255.0
            g = Double((rgb & 0x00FF0000) >> 16) / 255.0
            b = Double((rgb & 0x0000FF00) >> 8) / 255.0
            a = Double(rgb & 0x000000FF) / 255.0
        } else {
            return nil
        }

        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    public func toHex() -> String {
        guard let components = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(components.redComponent * 255)
        let g = Int(components.greenComponent * 255)
        let b = Int(components.blueComponent * 255)
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
