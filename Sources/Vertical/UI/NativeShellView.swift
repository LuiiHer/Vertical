import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PageHostRepresentable: NSViewRepresentable {
    let pageHost: PageHostView

    func makeNSView(context: Context) -> PageHostView { pageHost }
    func updateNSView(_ nsView: PageHostView, context: Context) {}
}

struct WindowDragView: NSViewRepresentable {
    var explicitToolbarArea = false

    func makeNSView(context: Context) -> WindowDragStrip {
        let view = WindowDragStrip()
        view.explicitToolbarArea = explicitToolbarArea
        return view
    }
    func updateNSView(_ nsView: WindowDragStrip, context: Context) {}
}

private struct RailWidthFrame: ViewModifier, Animatable {
    var width: CGFloat
    let resting: CGFloat
    let alignment: Alignment
    let open: Bool
    let pinned: Bool
    let singleSidebar: Bool

    var animatableData: CGFloat {
        get { width }
        set {
            width = newValue
            #if VERTICAL_ISOLATED_BUILD
            if CommandLine.arguments.contains("--qa-rail-trace"), !pinned {
                fputs("[RAIL_FRAME] open=\(open) width=\(Int(newValue.rounded())) resting=\(Int(resting))\n", stderr)
            }
            #endif
        }
    }

    func body(content: Content) -> some View {
        let visibleWidth = singleSidebar ? max(resting, width) : max(0, width)
        content
            .frame(width: visibleWidth, alignment: alignment)
            .clipped()
    }
}

private struct RailReveal<Compact: View, Expanded: View, Backdrop: View>: View {
    let width: CGFloat
    let resting: CGFloat
    let alignment: Alignment
    let open: Bool
    let pinned: Bool
    let reduceMotion: Bool
    let singleSidebar: Bool
    @ViewBuilder let compact: Compact
    @ViewBuilder let expanded: Expanded
    @ViewBuilder let backdrop: () -> Backdrop

    var body: some View {
        let expandedVisible = singleSidebar || open || pinned
        ZStack(alignment: alignment) {
            if !singleSidebar && !pinned {
                compact
                    .opacity(open ? 0 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: open ? 0.09 : 0.14), value: open)
                    .allowsHitTesting(!open)
                    .accessibilityHidden(open)
            }
            expanded
                .opacity(expandedVisible ? 1 : 0)
                .animation(!singleSidebar && !reduceMotion ? .easeInOut(duration: open ? 0.16 : 0.14) : nil, value: open)
                .allowsHitTesting(expandedVisible)
                .accessibilityHidden(!expandedVisible)
        }
        .modifier(RailWidthFrame(width: width, resting: resting, alignment: alignment,
                                  open: open, pinned: pinned, singleSidebar: singleSidebar))
        .background {
            if !pinned {
                backdrop()
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct RailTintMask: View, Animatable {
    var width: CGFloat
    let headerHeight: CGFloat
    let leading: Bool

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.white.frame(height: headerHeight)
            HStack(spacing: 0) {
                if leading { Color.clear.frame(width: max(0, width)) }
                Color.white
                if !leading { Color.clear.frame(width: max(0, width)) }
            }
        }
    }
}

struct NativeShellView: View {
    var state: BrowserState
    let pageHost: PageHostView
    let onSelectSpace: (String) -> Void
    let onSelectTab: (String) -> Void
    let onCloseTab: (String) -> Void
    let onNewTab: () -> Void
    let onToggleSidebarMode: () -> Void
    let onGoBack: () -> Void
    let onGoForward: () -> Void
    let onReload: () -> Void
    let onSubmitURL: (String) -> Void
    let onSelectCommand: (CommandItem, Bool) -> Void
    let commandWindows: () -> [BrowserState]
    let onOpenExtensionPopup: (String) -> Void
    let onOpenBundledDashboard: () -> Void
    let onToggleExtension: (String, Bool) -> Void
    let onBitwardenTrial: (Bool) -> Void
    let onAdaptExtension: (String) -> Void
    let onImportExtension: (Bool) -> Void
    let onInstallFromWebStore: () -> Void
    let onRemoveExtension: (String) -> Void
    let onSelectSplitTab: (String) -> Void
    let onNewSplitTab: () -> Void
    let onToggleSplit: () -> Void
    let onSwapSplit: () -> Void
    let onSplitRatio: (Double) -> Void
    let onOpenSettings: () -> Void
    let onCloseSettings: () -> Void
    let onEditSpaces: () -> Void
    let onToggleDownloads: () -> Void
    let onAutoFill: () -> Void
    let onFavorite: (String) -> Void
    let onRemoveFavorite: (String) -> Void
    let onPinTab: (String) -> Void
    let onDropTab: (SidebarTabDrag, SidebarDrop) -> Bool
    let onCreateGroup: (String, String?) -> String?
    let onToggleGroup: (String) -> Void
    let onRenameGroup: (String, String) -> Void
    let onDeleteGroup: (String) -> Void
    let onCopyGroupLinks: (String) -> Void
    let onMoveGroup: (String, String?) -> Void
    var onSetGroupColor: (String, String?) -> Void = { _, _ in }
    let onMoveToGroup: (String, String?) -> Void
    let onPreview: (String, Bool) -> Void
    let onSaveFavorite: (String) -> Void
    var onToggleMute: (String) -> Void = { _ in }
    var onMoveTabToSpace: (String, String) -> Void = { _, _ in }
    let onClearTabs: () -> Void
    let onDuplicate: (String) -> Void
    let onOpenCommandBar: () -> Void
    let onCloseCommandBar: () -> Void
    let onSetColor: (String) -> Void
    let onSelectSettingsSpace: (String) -> Void
    let onSelectSettingsSection: (SettingsSection) -> Void
    @State private var enteredNewTabs: Set<String> = []
    @State private var settingsVisited = false
    let onSetPreference: (String, String) -> Void
    let onCreateSpace: () -> Void
    let onEditShortcut: (String?) -> Void
    let onRemoveShortcut: (String) -> Void
    let onSiteInfo: () -> Void
    let onAddCardURL: (String) -> Void
    let onAddCurrentCard: () -> Void
    let onOpenCard: (String) -> Void
    let onRefreshCard: (String) -> Void
    let onRefreshAllCards: () -> Void
    let onToggleCardAutoRefresh: (String) -> Void
    let onMoveCard: (String, Int) -> Void
    let onRemoveCard: (String) -> Void
    let onCloseCards: () -> Void
    let onSelectTabSwitcherIndex: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @GestureState private var sidebarResize: CGFloat = 0
    @State private var downloadsQuickAnchor: CGRect = .zero
    @State private var downloadsQuickHover = false
    @State private var settingsQuickHover = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var showsNewTab: Bool {
        state.activeTabURL == "vertical://newtab" && !state.isSettingsOpen && !state.isSplit
    }

    private var clear: Bool { state.chromeLayout.isClear }
    private var faviconRail: Bool { state.chromeLayout.usesFaviconRail }
    private var isFloatingRail: Bool { state.chromeLayout == .clearFloatingRail }
    private var isClearFloating: Bool { state.chromeLayout == .clear || state.chromeLayout == .clearFloatingRail }
    private var floatingSidebarInset: CGFloat { isClearFloating ? 8 : 0 }
    private var clearControlsInSidebar: Bool { clear && (state.preferences["clearControlsLocation"] ?? "sidebar") != "topHover" }
    private var toolbarVisible: Bool { !clear || (!clearControlsInSidebar && (state.clearToolbarVisible || state.isSettingsOpen || state.addressEditing)) }

    private var palette: ChromePalette {
        ChromePalette(dark: colorScheme == .dark, accent: state.accentColor, surfaceVariant: state.surfaceVariant)
    }
    private var pinLeading: Bool { !state.sidebarOnRight }
    private var isRailHoverOpen: Bool {
        state.sidebarMode != .expanded && state.isSidebarExpandedTemporarily
    }

    private var toolbar: some View {
        ToolbarView(
            state: state, palette: palette, onToggleSidebar: onToggleSidebarMode,
            onGoBack: onGoBack, onGoForward: onGoForward, onReload: onReload,
            onSubmitURL: onSubmitURL, onToggleShield: toggleShield, onAutoFill: onAutoFill,
            onToggleExtensionsMenu: { toggleExtensions() }, onOpenExtensionPopup: onOpenExtensionPopup, onToggleDownloads: onToggleDownloads,
            onToggleSplit: onToggleSplit,
            onToggleGrab: { state.onGrabAction?(.toggleMode) },
            onToggleGrabShelf: { state.onGrabAction?(.toggleShelf) },
            onOpenCommandBar: onOpenCommandBar, onOpenSettings: onOpenSettings,
            compact: clear && !state.clearToolbarVisible
        )
    }

    var body: some View {
        #if VERTICAL_ISOLATED_BUILD
        let _ = { BrowserState.qaNativeShellBodyEvalCount += 1 }()
        #endif
        GeometryReader { geometry in
            shell(windowSize: geometry.size)
        }
        .ignoresSafeArea()
        .environment(\.usesPanelControlFill, palette.isPureSurface)
        .environment(\.locale, AppLanguage.locale)
    }

    private var pageTopInset: CGFloat { state.compactToolbar && !clear ? 0 : pageInset }

    private var pageInset: CGFloat { state.frameRadius > 0 && !state.isFullscreen ? 6 : 0 }

    private func shell(windowSize: CGSize) -> some View {
        let windowWidth = windowSize.width
        let headerHeight: CGFloat = clear ? 0 : state.toolbarHeight
        // Keep the window backdrop through the existing top page gutter.
        let backdropInset = faviconRail ? pageTopInset : clear || state.isSplit ? 0 : pageTopInset
        let fixed = state.chromeLayout == .clearFixed
        let preferred = CGFloat(Double(state.preferences["clearSidebarWidth"] ?? "") ?? 260)
        let baseWidth = ChromeLayout.fixedWidth(preferred, windowWidth: windowWidth)
        let hoverExpandedWidth = FavoriteGridMetrics.hoverWidth(for: state.favoriteColumns)
        let expandedWidth = fixed ? ChromeLayout.fixedWidth(baseWidth + sidebarResize, windowWidth: windowWidth)
            : state.sidebarMode == .expanded ? FavoriteGridMetrics.maximumHoverWidth : hoverExpandedWidth
        let restingSidebarWidth: CGFloat = state.sidebarMode == .hidden ? 0 : state.sidebarMode == .collapsed ? (faviconRail ? ChromeLayout.railWidth(state.preferences["clearRailWidth"]) : 68) : expandedWidth
        let hoverRailWidth = isRailHoverOpen ? expandedWidth : restingSidebarWidth
        let railUsesOwnBackdrop = state.sidebarMode != .expanded && !state.usesNewTabBackdrop
        let floatingInset = floatingSidebarInset
        let floatingRadius: CGFloat = isClearFloating ? 14 : 0
        let railAnimation: Animation? = reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.94)

        let reservation: CGFloat = {
            if isFloatingRail {
                return restingSidebarWidth + floatingInset * 2
            }
            if isClearFloating {
                return 0
            }
            return restingSidebarWidth
        }()

        return VStack(spacing: 0) {
            if !clear {
                toolbar
                    .overlay(alignment: .bottom) {
                        if palette.isPureSurface {
                            Rectangle().fill(palette.border).frame(height: 0.75).allowsHitTesting(false)
                        }
                    }
                    .zIndex(10)
            }

            HStack(spacing: 0) {
                if pinLeading {
                    Color.clear.frame(width: reservation)
                        .animation(railAnimation, value: reservation)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    if state.isSplit { splitToolbar }
                    canvas(favoritesExpandedWidth: expandedWidth)
                }
                if !pinLeading {
                    Color.clear.frame(width: reservation)
                        .animation(railAnimation, value: reservation)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: pinLeading ? .leading : .trailing) {
                let edge: Alignment = pinLeading ? .leading : .trailing
                let open = isRailHoverOpen
                let resting = restingSidebarWidth
                let targetWidth = hoverRailWidth
                RailReveal(width: targetWidth, resting: resting, alignment: edge, open: open,
                           pinned: state.sidebarMode == .expanded, reduceMotion: reduceMotion, singleSidebar: faviconRail) {
                    sidebar(compact: true)
                        .padding(.top, clear ? state.toolbarHeight : 0)
                } expanded: {
                    if faviconRail && !isFloatingRail {
                        VStack(spacing: 0) {
                            WindowDragView()
                                .frame(height: state.toolbarHeight)
                                .accessibilityHidden(true)
                            sidebar(compact: !open, hover: open, expandedWidth: expandedWidth)
                        }
                    } else {
                        sidebar(compact: !open && isFloatingRail, hover: open, expandedWidth: expandedWidth)
                            .padding(.top, isFloatingRail && !open ? 10 : (clear && !isClearFloating ? state.toolbarHeight : 0))
                    }
                } backdrop: {
                    if railUsesOwnBackdrop {
                        ChromeBackdropView(state: state, palette: palette, overlaysPage: true,
                                           tintSize: windowSize, tintTop: headerHeight + (isClearFloating ? 0 : backdropInset),
                                           tintLeading: pinLeading, railExpansion: open ? 1 : 0)
                            .padding(.top, isClearFloating ? 0 : backdropInset)
                    }
                }
                .overlay(alignment: pinLeading ? .trailing : .leading) {
                    if fixed {
                        Color.clear.frame(width: 8)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                                .updating($sidebarResize) { value, width, _ in
                                    width = value.translation.width * (pinLeading ? 1 : -1)
                                }
                                .onEnded { value in
                                    let delta = value.translation.width * (pinLeading ? 1 : -1)
                                    let width = ChromeLayout.fixedWidth(baseWidth + delta, windowWidth: windowWidth)
                                    onSetPreference("clearSidebarWidth", String(Int(width)))
                                })
                            .accessibilityHidden(true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: floatingRadius, style: .continuous))
                .background {
                    if isClearFloating {
                        RoundedRectangle(cornerRadius: floatingRadius, style: .continuous)
                            .fill(Color.clear)
                            .shadow(
                                color: Color.black.opacity((isFloatingRail || open) ? (colorScheme == .dark ? 0.42 : 0.16) : 0),
                                radius: 18,
                                x: 0,
                                y: 8
                            )
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if isClearFloating {
                        RoundedRectangle(cornerRadius: floatingRadius, style: .continuous)
                            .strokeBorder(
                                palette.isPureSurface ? palette.border : (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)),
                                lineWidth: 1
                            )
                            .opacity((isFloatingRail || open) ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.top, floatingInset)
                .padding(.bottom, floatingInset)
                .padding(.leading, pinLeading ? floatingInset : 0)
                .padding(.trailing, pinLeading ? 0 : floatingInset)
                .animation(railAnimation, value: fixed ? 0 : targetWidth)
                .allowsHitTesting(resting > 0 || open)
                .accessibilityHidden(resting == 0 && !open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if !isClearFloating && railUsesOwnBackdrop {
                ChromeBackdropView(state: state, palette: palette)
                    .mask {
                        RailTintMask(width: hoverRailWidth,
                                     headerHeight: headerHeight + backdropInset, leading: pinLeading)
                            .animation(railAnimation, value: hoverRailWidth)
                    }
            } else {
                ChromeBackdropView(state: state, palette: palette)
            }
        }
        .background {
            if state.usesNewTabBackdrop && state.privateBrowsing {
                // Keep desktop contents out of private windows while applying the theme tint.
                palette.chrome
            } else if state.usesNewTabBackdrop && !reduceTransparency && state.chromeBackdropTranslucency > 0 {
                Group {
                    if #available(macOS 26.0, *) {
                        NativeGlassBackdrop(style: state.chromeBackdropTranslucency >= 0.80 ? .clear : .regular)
                    } else {
                        VisualEffectBlur(material: .underWindowBackground, blendingMode: .behindWindow)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            if clear && !faviconRail {
                toolbar
                    .background {
                        if !state.usesNewTabBackdrop {
                            ChromeBackdropView(state: state, palette: palette, overlaysPage: true, tintSize: windowSize)
                        }
                    }
                    .opacity(toolbarVisible ? 1 : 0)
                    .allowsHitTesting(toolbarVisible)
                    .accessibilityHidden(!toolbarVisible)
                    .zIndex(10)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: toolbarVisible)
        .overlay(alignment: .topTrailing) {
            let popoverTransition: AnyTransition = reduceMotion
                ? .opacity
                : .scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity)
            ZStack(alignment: .topTrailing) {
                if state.isShieldOpen {
                    ShieldView(state: state, onSetProtection: { onSetPreference("shieldEnabled", $0 ? "true" : "false") },
                               onManagePermissions: { state.isShieldOpen = false; onSiteInfo() },
                               onClose: { state.isShieldOpen = false })
                        .padding(.trailing, state.privateBrowsing ? 72 : 136)
                        .padding(.top, state.toolbarHeight)
                        .transition(popoverTransition)
                }
                if state.isExtensionsMenuOpen && !state.extensionsMenuFromSidebar {
                    ExtensionsView(state: state, onOpenExtensionPopup: onOpenExtensionPopup,
                                   onOpenBundledDashboard: onOpenBundledDashboard,
                                   onToggleExtension: onToggleExtension,
                                   onRemove: onRemoveExtension,
                                   onManageExtensions: {
                                       onSelectSettingsSection(.extensions)
                                       onOpenSettings()
                                   },
                                   onOpenStore: { onSubmitURL("https://chromewebstore.google.com/category/extensions") },
                                   onClose: { state.isExtensionsMenuOpen = false })
                        .padding(.trailing, 72)
                        .padding(.top, state.toolbarHeight)
                        .transition(popoverTransition)
                }
                if state.isSplitPickerOpen {
                    SplitPickerView(state: state, onSelectSplitTab: onSelectSplitTab,
                                    onNewSplitTab: onNewSplitTab, onClose: { state.isSplitPickerOpen = false })
                        .padding(.trailing, 172)
                        .padding(.top, state.toolbarHeight)
                        .transition(popoverTransition)
                }
                if state.isGrabShelfOpen {
                    GrabShelfView(
                        state: state,
                        palette: palette,
                        items: state.grabItems,
                        thumbnailProvider: { state.grabThumbnailProvider?($0) },
                        assetURLProvider: { state.grabAssetURLProvider?($0) },
                        onCopyItem: { state.onGrabAction?(.copyItem($0)) },
                        onDeleteItems: { state.onGrabAction?(.deleteItems($0)) },
                        onUpdateNote: { id, note in state.onGrabAction?(.updateNote(id, note)) },
                        onExportZIP: { state.onGrabAction?(.exportZIP($0)) },
                        onCancelExport: { state.onGrabAction?(.cancelExport) },
                        onClose: { state.onGrabAction?(.closeShelf) }
                    )
                    .padding(.trailing, state.privateBrowsing ? 96 : 164)
                    .padding(.top, state.toolbarHeight)
                    .transition(popoverTransition)
                }
            }
            .environment(\.usesPanelControlFill, true)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isShieldOpen)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isExtensionsMenuOpen)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isSplitPickerOpen)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isGrabShelfOpen)
        }
        .overlay(alignment: .top) {
            if state.isGrabActive {
                GrabActiveBannerView(
                    palette: palette,
                    shelfCount: state.grabItems.count,
                    onOpenShelf: { state.onGrabAction?(.toggleShelf) },
                    onExit: { state.onGrabAction?(.exitMode) }
                )
                .padding(.top, state.toolbarHeight + 10)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let candidate = state.grabCandidate {
                GrabCandidateCardView(
                    candidate: candidate,
                    palette: palette,
                    onSaveColor: { state.onGrabAction?(.saveColor) },
                    onSaveTypography: { state.onGrabAction?(.saveTypography) },
                    onSaveText: { state.onGrabAction?(.saveText) },
                    onSaveImage: { state.onGrabAction?(.saveImage) },
                    onSaveSVG: { state.onGrabAction?(.saveSVG) },
                    onSaveElement: { state.onGrabAction?(.saveElement) },
                    onDismiss: { state.onGrabAction?(.dismissCandidate) }
                )
                .padding(.trailing, 18)
                .padding(.bottom, 18)
            }
        }
        .overlay(alignment: pinLeading ? .bottomLeading : .bottomTrailing) {
            if state.isExtensionsMenuOpen && state.extensionsMenuFromSidebar {
                let railOffset: CGFloat = hoverRailWidth + 8
                let railPopoverTransition: AnyTransition = reduceMotion
                    ? .opacity
                    : .scale(scale: 0.95, anchor: pinLeading ? .bottomLeading : .bottomTrailing).combined(with: .opacity)
                ExtensionsView(state: state, onOpenExtensionPopup: onOpenExtensionPopup,
                                   onOpenBundledDashboard: onOpenBundledDashboard,
                               onToggleExtension: onToggleExtension,
                               onRemove: onRemoveExtension,
                               onManageExtensions: {
                                   onSelectSettingsSection(.extensions)
                                   onOpenSettings()
                               },
                               onOpenStore: { onSubmitURL("https://chromewebstore.google.com/category/extensions") },
                               onClose: { state.isExtensionsMenuOpen = false })
                    .environment(\.usesPanelControlFill, true)
                    .padding(pinLeading ? .leading : .trailing, railOffset)
                    .padding(.bottom, 12)
                    .transition(railPopoverTransition)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isExtensionsMenuOpen)
        .overlay {
            if state.isCommandBarOpen && !showsNewTab {
                CommandBarView(state: state, palette: palette, onSelectCommand: onSelectCommand,
                               otherWindows: commandWindows, onClose: onCloseCommandBar)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96, anchor: .center).combined(with: .opacity))
            }
            if state.isTabSwitcherOpen {
                TabSwitcherView(state: state, palette: palette, onSelectIndex: onSelectTabSwitcherIndex)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.96, anchor: .center).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.92), value: state.isCommandBarOpen)
        .animation(reduceMotion ? nil : .spring(response: 0.16, dampingFraction: 0.92), value: state.isTabSwitcherOpen)
        .overlay(alignment: .bottom) {
            if let toast = state.toast {
                Label(toast.message, systemImage: toast.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.isPureSurface ? palette.text : .primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background {
                        if palette.isPureSurface {
                            Capsule()
                                .fill(palette.isSoftWhite ? palette.surface : Color.black)
                                .overlay(Capsule().strokeBorder(palette.border, lineWidth: 1))
                        } else {
                            Capsule().fill(.regularMaterial)
                        }
                    }
                    .padding(.bottom, 22)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: state.toast?.message)
        .accentColor(state.accentColor)
    }

    private func sidebar(compact: Bool, hover: Bool = false, expandedWidth: CGFloat = 260) -> some View {
        SidebarView(state: state, compact: compact, railExpanded: hover, expandedWidth: expandedWidth, railEdgeInset: floatingSidebarInset, palette: palette,
                    onSelectSpace: onSelectSpace, onSelectTab: onSelectTab, onCloseTab: onCloseTab,
                    onNewTab: onNewTab, onFavorite: onFavorite, onRemoveFavorite: onRemoveFavorite,
                    onEditSpaces: onEditSpaces, onClearTabs: onClearTabs,
                    onDuplicate: onDuplicate, onCreateSpace: onCreateSpace, onPinTab: onPinTab, onDropTab: onDropTab, onToggleRail: onToggleSidebarMode, onCreateGroup: onCreateGroup,
                    onToggleGroup: onToggleGroup, onRenameGroup: onRenameGroup, onDeleteGroup: onDeleteGroup,
                    onCopyGroupLinks: onCopyGroupLinks, onMoveGroup: onMoveGroup, onSetGroupColor: onSetGroupColor,
                    onMoveToGroup: onMoveToGroup, onPreview: onPreview, onSaveFavorite: onSaveFavorite,
                    onToggleMute: onToggleMute, onMoveToSpace: onMoveTabToSpace) {
            if faviconRail || clearControlsInSidebar {
                HStack(spacing: 2) {
                    if isClearFloating {
                        Color.clear.frame(width: 62, height: 24)
                            .accessibilityHidden(true)
                    }
                    ChromeButton(label: tr("Atrás"), icon: "arrow.left", action: onGoBack).disabled(!state.canGoBack)
                    ChromeButton(label: tr("Adelante"), icon: "arrow.right", action: onGoForward).disabled(!state.canGoForward)
                    ReloadChromeButton(isLoading: state.isLoadingCurrentTab, action: onReload)
                    Spacer(minLength: 0)
                    ChromeButton(label: tr("Buscar"), icon: "magnifyingglass", action: onOpenCommandBar)
                }
                .padding(.horizontal, 12)
                .padding(.top, isClearFloating ? 10 : 0)
            } else if isClearFloating {
                Color.clear.frame(height: 38)
                    .accessibilityHidden(true)
            }
            AddressView(
                address: state.omniboxText,
                palette: palette,
                onSubmit: onSubmitURL,
                state: state,
                sidebar: true,
                minimal: state.preferences["minimalAddress"] == "true",
                focusRequestID: state.focusRequestID,
                shouldFocus: state.focusTarget == .sidebarAddress,
                onEditing: { state.addressEditing = $0 }
            )
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        } footer: {
            if faviconRail || clearControlsInSidebar { sidebarTools(compact: compact && !hover) }
        }
    }

    private var downloadsQuickAccessibilityLabel: String {
        switch state.downloadIndicatorState {
        case .hidden: return tr("Descargas")
        case .downloading(let progress):
            if let progress {
                return tr("Descargando (%@%%)", String(Int((progress * 100).rounded())))
            }
            return tr("Descargando")
        case .completed: return tr("Descarga completada")
        case .failed: return tr("Error en la descarga")
        }
    }

    private func sidebarTools(compact: Bool) -> some View {
        let controlSize: CGFloat = compact ? 24 : 28
        let glyphSize: CGFloat = compact ? 13 : 14
        return HStack(spacing: compact ? 2 : 6) {
            if !state.privateBrowsing {
                ChromeButton(
                    label: tr("Extensiones"),
                    icon: "puzzlepiece.extension",
                    size: controlSize,
                    glyphSize: glyphSize,
                    active: state.isExtensionsMenuOpen,
                    action: { toggleExtensions(fromSidebar: true) }
                )
                .background(WindowViewMarker {
                    state.sidebarExtensionsToggle = $0
                    state.registerExtensionsToggleView($0)
                })
                .environment(\.usesPanelControlFill, true)
            }
            Button {
                let edge: NSRectEdge = state.sidebarOnRight ? .minX : .maxX
                if let toggleAnchored = state.onToggleDownloadsAtAnchor, !downloadsQuickAnchor.isEmpty {
                    toggleAnchored(downloadsQuickAnchor, edge)
                } else {
                    onToggleDownloads()
                }
            } label: {
                ZStack {
                    if case .downloading(let progress) = state.downloadIndicatorState {
                        Circle()
                            .stroke(Color.primary.opacity(0.16), lineWidth: 1.75)
                            .frame(width: controlSize - 5, height: controlSize - 5)
                        Circle()
                            .trim(from: 0, to: max(0.12, min(1, progress ?? 0.35)))
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                            .frame(width: controlSize - 5, height: controlSize - 5)
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "arrow.down")
                            .font(.system(size: compact ? 9 : 10, weight: .bold))
                            .foregroundStyle(palette.text)
                    } else {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: glyphSize, weight: .medium))
                            .foregroundStyle(state.isDownloadsPopoverOpen || downloadsQuickHover ? palette.text : palette.secondary)
                    }
                }
                .frame(width: controlSize, height: controlSize)
                .background(
                    state.isDownloadsPopoverOpen || downloadsQuickHover ? palette.control : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(alignment: .topTrailing) {
                    switch state.downloadIndicatorState {
                    case .completed:
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                            .offset(x: -2, y: 2)
                    case .failed:
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: -2, y: 2)
                    default:
                        EmptyView()
                    }
                }
                .contentShape(Rectangle())
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { downloadsQuickAnchor = geo.frame(in: .global) }
                            .onChange(of: geo.frame(in: .global)) { _, newFrame in downloadsQuickAnchor = newFrame }
                    }
                )
            }
            .buttonStyle(LiquidGlassInteractiveButtonStyle(isHovered: downloadsQuickHover))
            .onHover { downloadsQuickHover = $0 }
            .accessibilityLabel(downloadsQuickAccessibilityLabel)
            .help(downloadsQuickAccessibilityLabel)

            Menu {
                Button { onOpenSettings() } label: { Label(tr("Ajustes"), systemImage: "gearshape") }
                Divider()
                if !state.privateBrowsing {
                    Button { onAutoFill() } label: { Label(tr("Rellenar contraseña"), systemImage: "key") }
                }
                Button { toggleShield() } label: { Label(tr("Escudo"), systemImage: "shield") }
                Button { onToggleSplit() } label: { Label(tr("Vista dividida"), systemImage: "rectangle.split.2x1") }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: glyphSize, weight: .medium))
                    .foregroundStyle(state.isSettingsOpen || settingsQuickHover ? palette.text : palette.secondary)
                    .frame(width: controlSize, height: controlSize)
                    .background(
                        state.isSettingsOpen || settingsQuickHover ? palette.control : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .scaleEffect(!reduceMotion && settingsQuickHover ? 1.05 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.70), value: settingsQuickHover)
            .onHover { settingsQuickHover = $0 }
            .accessibilityLabel(tr("Ajustes y herramientas"))
            .help(tr("Ajustes y herramientas"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func canvas(favoritesExpandedWidth: CGFloat) -> some View {
        let effectiveRadius: CGFloat = state.isFullscreen ? 0 : state.frameRadius
        let inset = pageInset
        let hasCanvasOverlay = showsNewTab || state.isSettingsOpen || (state.activeTabURL == "vertical://cards" && !state.isSplit)
        return ZStack {
            // PageHostView already clips web layers via CALayer (cornerRadius/cornerCurve/masksToBounds),
            // avoiding an extra SwiftUI CAShapeLayer mask pass over live WKWebView backing stores.
            PageHostRepresentable(pageHost: pageHost)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(showsNewTab ? 0 : 1)
                .accessibilityHidden(showsNewTab || state.isSettingsOpen || state.activeTabURL == "vertical://cards")

            if hasCanvasOverlay {
                ZStack {
                    if showsNewTab {
                        let tabID = state.activeTabId
                        NewTabView(state: state, palette: palette, onSubmit: onSubmitURL,
                                   onEditShortcut: onEditShortcut, onRemoveShortcut: onRemoveShortcut,
                                   onSetColor: onSetColor, onSetPreference: onSetPreference,
                                   onDropLocalPDFs: { urls in state.onDropLocalPDFs?(urls) },
                                   consumeEntrance: { enteredNewTabs.insert(tabID).inserted }) { entrance in
                            CommandBarView(state: state, palette: palette, onSelectCommand: onSelectCommand,
                                           otherWindows: commandWindows, onClose: onCloseCommandBar,
                                           inNewTab: true, newTabEntrance: entrance)
                        }
                        .id(tabID)
                    }

                    if state.isSettingsOpen {
                        SettingsView(state: state, palette: palette, favoritesExpandedWidth: favoritesExpandedWidth, onClose: onCloseSettings, onSetColor: onSetColor,
                                     onSelectSection: onSelectSettingsSection,
                                     onSetPreference: onSetPreference, onSelectSpace: onSelectSettingsSpace, onCreateSpace: onCreateSpace,
                                     onImportExtension: onImportExtension,
                                     onInstallFromWebStore: onInstallFromWebStore,
                                     onToggleExtension: onToggleExtension,
                                     onAdaptExtension: onAdaptExtension,
                                     onBitwardenTrial: onBitwardenTrial,
                                     onRemoveExtension: onRemoveExtension,
                                     onShowDownloads: onToggleDownloads)
                    }
                    if state.activeTabURL == "vertical://cards" && !state.isSettingsOpen && !state.isSplit {
                        LiveCardsView(
                            state: state,
                            palette: palette,
                            onAddURL: onAddCardURL,
                            onAddCurrentPage: onAddCurrentCard,
                            onOpenCard: onOpenCard,
                            onRefreshCard: onRefreshCard,
                            onRefreshAll: onRefreshAllCards,
                            onToggleAutoRefresh: onToggleCardAutoRefresh,
                            onMoveCard: onMoveCard,
                            onRemoveCard: onRemoveCard,
                            onClose: onCloseCards
                        )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if palette.isPureSurface && !state.isFullscreen && !showsNewTab {
                if effectiveRadius > 0 {
                    RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.75)
                        .allowsHitTesting(false)
                } else if state.sidebarMode != .hidden {
                    HStack(spacing: 0) {
                        if pinLeading {
                            Rectangle().fill(palette.border).frame(width: 0.75)
                            Spacer(minLength: 0)
                        } else {
                            Spacer(minLength: 0)
                            Rectangle().fill(palette.border).frame(width: 0.75)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .background {
            if !state.usesNewTabBackdrop {
                if effectiveRadius > 0 {
                    RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                        .fill(palette.canvas)
                } else {
                    palette.canvas
                }
            }
        }
        .padding(EdgeInsets(top: pageTopInset, leading: inset, bottom: inset, trailing: inset))
    }

    private var splitToolbar: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.split.2x1").foregroundStyle(palette.accent)
            Text(tr("Vista Dividida")).fontWeight(.medium).fixedSize()
            Text(state.tabs.first { $0.id == state.splitLeftTabId }?.title ?? tr("Pestaña 1")).lineLimit(1)
            Text("|")
            Text(state.splitTab?.title ?? tr("Pestaña 2")).lineLimit(1)
            Spacer(minLength: 0)
            ForEach([0.5, 0.66], id: \.self) { ratio in
                Button { onSplitRatio(ratio) } label: {
                    Text(ratio == 0.5 ? "50:50" : "70:30")
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(state.splitRatio == ratio ? palette.control : .clear, in: .rect(cornerRadius: 4))
                }
                .buttonStyle(.plain)
            }
            ChromeButton(label: tr("Intercambiar paneles"), icon: "arrow.left.arrow.right", size: 22, glyphSize: 12, action: onSwapSplit)
            ChromeButton(label: tr("Cerrar vista dividida"), icon: "xmark", size: 22, glyphSize: 12, action: onToggleSplit)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .frame(height: 28)
        .foregroundStyle(palette.secondary)
        .background(palette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border).frame(height: 1) }
    }

    private func toggleShield() {
        let open = state.isShieldOpen
        state.closeAllPopovers()
        state.isShieldOpen = !open
    }

    private func toggleExtensions(fromSidebar: Bool = false) {
        let open = state.isExtensionsMenuOpen
        state.closeAllPopovers()
        if !open { state.extensionsMenuFromSidebar = fromSidebar }
        state.isExtensionsMenuOpen = !open
    }
}

private struct NewTabView<Search: View>: View {
    var state: BrowserState
    let palette: ChromePalette
    let onSubmit: (String) -> Void
    let onEditShortcut: (String?) -> Void
    let onRemoveShortcut: (String) -> Void
    let onSetColor: (String) -> Void
    let onSetPreference: (String, String) -> Void
    let onDropLocalPDFs: ([URL]) -> Void
    let consumeEntrance: () -> Bool
    @ViewBuilder let search: (Bool) -> Search
    @State private var entrance = false
    @State private var hoveredShortcut: String?
    #if VERTICAL_ISOLATED_BUILD
    @State private var isAppearanceOpen = CommandLine.arguments.contains("--qa-open-theme-dial")
    #else
    @State private var isAppearanceOpen = false
    #endif
    @State private var isPDFDropTargeted = false

    var body: some View {
        #if VERTICAL_ISOLATED_BUILD
        let _ = { BrowserState.qaNativeShellBodyEvalCount += 1 }()
        #endif
        GeometryReader { geometry in
            ScrollView {
                content(columns: geometry.size.width >= 640 ? 5 : 3)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 48)
                    .frame(minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottom) {
                NewTabAppearanceControl(
                    state: state,
                    palette: palette,
                    onSetColor: onSetColor,
                    onSetPreference: onSetPreference,
                    isPresented: $isAppearanceOpen
                )
                .padding(.bottom, 14)
            }
            .overlay(alignment: .bottomTrailing) {
                if isAppearanceOpen {
                    NewTabAppearanceInspector(
                        state: state,
                        palette: palette,
                        onSetColor: onSetColor,
                        onSetPreference: onSetPreference,
                        onClose: { isAppearanceOpen = false }
                    )
                    .padding(.trailing, 18)
                    .padding(.bottom, 56)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
                }
            }
        }
        .foregroundStyle(palette.text)
        .overlay {
            if isPDFDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .padding(14)
                    .overlay(alignment: .bottom) {
                        Label(tr("Suelta para abrir PDF"), systemImage: "doc.richtext")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.surface.opacity(0.92), in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.border))
                            .padding(.bottom, 54)
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isPDFDropTargeted) { providers in
            guard !providers.isEmpty else { return false }
            let typeID = UTType.fileURL.identifier
            let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(typeID) }
            guard !matching.isEmpty else { return false }
            Task { @MainActor in
                var urls: [URL] = []
                for provider in matching {
                    let loaded: URL? = await withCheckedContinuation { cont in
                        provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
                            if let url = item as? URL {
                                cont.resume(returning: url)
                            } else if let data = item as? Data,
                                      let url = URL(dataRepresentation: data, relativeTo: nil) {
                                cont.resume(returning: url)
                            } else if let str = item as? String, let url = URL(string: str) {
                                cont.resume(returning: url)
                            } else {
                                cont.resume(returning: nil)
                            }
                        }
                    }
                    if let loaded, loaded.isFileURL {
                        urls.append(loaded)
                    }
                }
                if !urls.isEmpty {
                    onDropLocalPDFs(urls)
                }
            }
            return true
        }
        .task { if !entrance { entrance = consumeEntrance() } }
        .task(id: state.activeSpaceId) { state.onResolveShortcutIcons?() }
    }

    private func content(columns: Int) -> some View {
        let isEmpty = state.quickAccess.isEmpty
        return VStack(spacing: 0) {
            if let logo = NewTabLogo.resolve(state.preferences[NewTabLogo.preference]) {
                NewTabBrand(
                    logo: logo,
                    entrance: entrance,
                    accentColor: palette.accent,
                    adaptiveEnabled: NewTabLogo.isAdaptiveEnabled(state.preferences),
                    adaptiveIntensity: NewTabLogo.adaptiveIntensity(state.preferences)
                )
                .padding(.bottom, 13)
            }
            search(entrance)
                .padding(.bottom, 24)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: isEmpty ? 1 : columns), spacing: 12) {
                ForEach(state.quickAccess) { item in
                    Button { onSubmit(item.url) } label: {
                        VStack(spacing: 8) {
                            Group {
                                if let icon = item.favicon, !LocalFaviconHelper.isGeneratedFallback(icon),
                                   LocalFaviconHelper.renderableImage(for: icon) != nil {
                                    FaviconImageView(faviconString: item.favicon, url: item.url, size: 20)
                                } else {
                                    Text(item.title.prefix(1).uppercased())
                                        .font(.system(size: 14, weight: .medium)).foregroundStyle(palette.secondary)
                                }
                            }
                            .frame(width: 40, height: 40)
                            .background(palette.isSoftWhite ? palette.control : palette.surface, in: .rect(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
                            Text(item.title).font(.system(size: 11.5)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 95)
                        .background(palette.surface, in: .rect(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 1) {
                            ChromeButton(label: tr("Editar ") + item.title, icon: "pencil", size: 20, glyphSize: 11) {
                                onEditShortcut(item.id)
                            }
                            ChromeButton(label: tr("Quitar ") + item.title, icon: "trash", size: 20, glyphSize: 11) {
                                onRemoveShortcut(item.id)
                            }
                        }
                        .padding(4)
                        .opacity(hoveredShortcut == item.id ? 1 : 0)
                        .allowsHitTesting(hoveredShortcut == item.id)
                        .accessibilityHidden(hoveredShortcut != item.id)
                    }
                    .onHover { hoveredShortcut = $0 ? item.id : nil }
                    .contextMenu {
                        Button(tr("Editar")) { onEditShortcut(item.id) }
                        Button(tr("Quitar")) { onRemoveShortcut(item.id) }
                    }
                }
                if state.quickAccess.count < 10 {
                    Button { onEditShortcut(nil) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 16))
                                .frame(width: 40, height: 40)
                                .background(palette.surface, in: .rect(cornerRadius: 12))
                            Text(tr("Añadir acceso")).font(.system(size: 11.5))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 95)
                        .foregroundStyle(palette.secondary)
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border, style: StrokeStyle(dash: [4])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: isEmpty ? 124 : 672)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
    }
}
