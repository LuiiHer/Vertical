import SwiftUI
import UniformTypeIdentifiers
import AppKit

enum ChromeSurfaceVariant: String, Equatable {
    case standard
    case softWhite
    case pureBlack
}

struct ChromePalette: Equatable {
    let dark: Bool
    let accent: Color
    var surfaceVariant: ChromeSurfaceVariant = .standard

    var isSoftWhite: Bool { surfaceVariant == .softWhite }
    var isPureBlack: Bool { surfaceVariant == .pureBlack }
    var isPureSurface: Bool { surfaceVariant != .standard }

    var text: Color {
        if isSoftWhite { return Color(hex: "#141414")! }
        if isPureBlack { return Color(hex: "#F5F5F7")! }
        return Color(hex: dark ? "#F4F4F5" : "#202126")!
    }
    var secondary: Color {
        if isSoftWhite { return Color(hex: "#4A4A47")! }
        if isPureBlack { return Color(hex: "#A1A1A6")! }
        return Color(hex: dark ? "#B4B5BD" : "#393B43")!
    }
    var canvas: Color {
        if isSoftWhite { return Color(hex: "#F7F7F5")! }
        if isPureBlack { return Color(hex: "#000000")! }
        return Color(hex: dark ? "#141519" : "#F3F3F6")!
    }
    var border: Color {
        if isSoftWhite { return .black.opacity(0.09) }
        if isPureBlack { return .white.opacity(0.11) }
        return dark ? .white.opacity(0.11) : .black.opacity(0.17)
    }
    var surface: Color {
        if isSoftWhite { return Color(hex: "#FFFFFF")! }
        if isPureBlack { return .white.opacity(0.06) }
        return dark ? .white.opacity(0.055) : .black.opacity(0.055)
    }
    var control: Color {
        if isSoftWhite { return Color(hex: "#EFEFED")! }
        if isPureBlack { return .white.opacity(0.11) }
        return dark ? .white.opacity(0.11) : .black.opacity(0.10)
    }
    var muted: Color {
        if isSoftWhite { return Color(hex: "#63635F")! }
        if isPureBlack { return Color(hex: "#8E8E93")! }
        return Color(hex: dark ? "#9B9CA5" : "#42444C")!
    }
    var chrome: Color {
        if isSoftWhite { return Color(hex: "#F6F6F4")! }
        if isPureBlack { return Color(hex: "#000000")! }
        return blend(dark ? "#121214" : "#F1F2F4", accentFraction: dark ? 0.18 : 0.13)
    }

    var visibleAccent: Color {
        let lum = Self.relativeLuminance(of: accent)
        if isSoftWhite && lum > 0.82 { return Color(hex: "#141414")! }
        if isPureBlack && lum < 0.04 { return Color(hex: "#F5F5F7")! }
        return accent
    }

    var accentForeground: Color {
        Self.relativeLuminance(of: visibleAccent) > 0.42 ? Color(hex: "#141414")! : .white
    }

    private var isNeutralAccent: Bool {
        let hex = accent.toHex().lowercased()
        return ["#71717a", "#ffffff", "#f6f6f4", "#f7f7f5", "#000000"].contains(hex)
    }

    var selection: Color {
        if isSoftWhite {
            return isNeutralAccent ? Color(hex: "#EAEAE6")! : visibleAccent.opacity(0.14)
        }
        if isPureBlack {
            return isNeutralAccent ? .white.opacity(0.12) : visibleAccent.opacity(0.22)
        }
        return accent.toHex().lowercased() == "#71717a" ? .white.opacity(0.12) : blend("#FFFFFF14", accentFraction: 0.22)
    }
    var selectionBorder: Color {
        if isSoftWhite {
            return isNeutralAccent ? .black.opacity(0.16) : visibleAccent.opacity(0.36)
        }
        if isPureBlack {
            return isNeutralAccent ? .white.opacity(0.24) : visibleAccent.opacity(0.45)
        }
        return accent.toHex().lowercased() == "#71717a" ? .white.opacity(0.22) : blend("#FFFFFF2E", accentFraction: 0.45)
    }

    private static func relativeLuminance(of color: Color) -> Double {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return 0.5 }
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(srgb.redComponent)
            + 0.7152 * linear(srgb.greenComponent)
            + 0.0722 * linear(srgb.blueComponent)
    }

    private func blend(_ baseHex: String, accentFraction fraction: Double) -> Color {
        guard let base = NSColor(Color(hex: baseHex)!).usingColorSpace(.sRGB),
              let tint = NSColor(accent).usingColorSpace(.sRGB) else { return accent }
        let baseWeight = (1 - fraction) * base.alphaComponent
        let alpha = baseWeight + fraction
        return Color(.sRGB,
                     red: (base.redComponent * baseWeight + tint.redComponent * fraction) / alpha,
                     green: (base.greenComponent * baseWeight + tint.greenComponent * fraction) / alpha,
                     blue: (base.blueComponent * baseWeight + tint.blueComponent * fraction) / alpha, opacity: alpha)
    }
}

struct ChromeButton: View {
    let label: String
    let icon: String
    var size: CGFloat = 28
    var glyphSize: CGFloat = 14
    var active = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: glyphSize, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle((active || hovered ? Color.primary : Color.secondary).opacity(enabled ? 1 : 0.45))
                .frame(width: size, height: size)
                .background {
                    LiquidGlassButtonBackground(
                        shape: RoundedRectangle(cornerRadius: 6, style: .continuous),
                        isHovered: hovered,
                        isActive: active,
                        isPressed: false
                    )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassInteractiveButtonStyle(isHovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct ReloadChromeButton: View {
    let isLoading: Bool
    var size: CGFloat = 28
    var glyphSize: CGFloat = 14
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var spinAngle: Double = 0

    var body: some View {
        let label = isLoading ? tr("Detener carga") : tr("Recargar")
        Button {
            if !isLoading, !reduceMotion {
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.30)) {
                    spinAngle += 360
                }
            }
            action()
        } label: {
            Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
                .font(.system(size: glyphSize, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .rotationEffect(.degrees(isLoading || reduceMotion ? 0 : spinAngle))
                .foregroundStyle((hovered ? Color.primary : Color.secondary).opacity(enabled ? 1 : 0.45))
                .frame(width: size, height: size)
                .background {
                    LiquidGlassButtonBackground(
                        shape: RoundedRectangle(cornerRadius: 6, style: .continuous),
                        isHovered: hovered,
                        isActive: false,
                        isPressed: false
                    )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassInteractiveButtonStyle(isHovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct PinTabButton: View {
    let isPinned: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var tiltDegrees: Double = 0
    @State private var settleOffset: CGFloat = 0

    var body: some View {
        let label = isPinned ? tr("Desfijar pestaña") : tr("Fijar pestaña")
        Button(action: action) {
            Image(systemName: isPinned ? "pin.slash" : "pin")
                .font(.system(size: 12, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .rotationEffect(.degrees(reduceMotion ? 0 : tiltDegrees))
                .offset(y: reduceMotion ? 0 : settleOffset)
                .foregroundStyle((hovered ? Color.primary : Color.secondary).opacity(enabled ? 1 : 0.45))
                .frame(width: 20, height: 20)
                .background {
                    LiquidGlassButtonBackground(
                        shape: RoundedRectangle(cornerRadius: 6, style: .continuous),
                        isHovered: hovered,
                        isActive: false,
                        isPressed: false
                    )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassInteractiveButtonStyle(isHovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
        .onChange(of: isPinned) { _, nextPinned in
            guard !reduceMotion else {
                tiltDegrees = 0
                settleOffset = 0
                return
            }
            tiltDegrees = nextPinned ? -18 : 14
            settleOffset = nextPinned ? -1.5 : 1.0
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.21)) {
                tiltDegrees = 0
                settleOffset = 0
            }
        }
    }
}

private struct FaviconBackgroundKey: EnvironmentKey {
    static let defaultValue: ClosedRange<Double>? = nil
}

struct NewTabFaviconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let x = rect.midX - side / 2
        let y = rect.midY - side / 2
        func point(_ px: CGFloat, _ py: CGFloat) -> CGPoint {
            CGPoint(x: x + side * px, y: y + side * py)
        }

        let outline = CGRect(origin: point(0.125, 0.125),
                             size: CGSize(width: side * 0.75, height: side * 0.75))
        var path = Path(roundedRect: outline, cornerRadius: side * 0.19)
        path.move(to: point(0.36, 0.125))
        path.addQuadCurve(to: point(0.32, 0.875), control: point(0.31, 0.50))
        path.move(to: point(0.33, 0.68))
        path.addCurve(to: point(0.875, 0.49), control1: point(0.50, 0.54), control2: point(0.71, 0.46))
        return path
    }
}

public struct FaviconImageView: View {
    public let faviconString: String?
    public let url: String
    public let size: CGFloat
    public let isDiscarded: Bool
    private let fallbackSize: CGFloat?
    @Environment(\.faviconBackground) private var backgrounds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var classified: (key: String, glyph: AdaptiveFavicon)?

    public init(faviconString: String?, url: String, size: CGFloat = 16, isDiscarded: Bool = false, fallbackSize: CGFloat? = nil) {
        self.faviconString = faviconString
        self.url = url
        self.size = size
        self.isDiscarded = isDiscarded
        self.fallbackSize = fallbackSize
    }

    #if VERTICAL_ISOLATED_BUILD
    @MainActor static func qaNewTabFaviconImage() -> CGImage? {
        let row = HStack(spacing: 8) {
            ForEach(0..<3) { index in
                FaviconImageView(faviconString: nil, url: "vertical://newtab", isDiscarded: index == 2)
                    .padding(4)
                    .environment(\.colorScheme, index == 0 ? .light : .dark)
                    .environment(\.faviconBackground, index == 0 ? (0.90...1.0) : (0.02...0.12))
                    .background(index == 0 ? Color.white : index == 1 ? Color(white: 0.14) : Color.indigo)
            }
        }
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        return renderer.cgImage
    }
    #endif

    static func trimCache() {
        LocalFaviconHelper.trimImageCache()
        AdaptiveFavicon.trimCache()
    }

    private var isNewTab: Bool { url == "vertical://newtab" }

    private var image: (key: String, image: NSImage)? {
        guard !isNewTab else { return nil }
        if let faviconString, let image = LocalFaviconHelper.renderableImage(for: faviconString) {
            return (faviconString, image)
        }
        guard let alternate = LocalFaviconHelper.bundledIcon(for: URL(string: url)?.host ?? ""), alternate != faviconString,
              let image = LocalFaviconHelper.renderableImage(for: alternate) else { return nil }
        return (alternate, image)
    }

    public var body: some View {
        let icon = image
        let key = backgrounds == nil ? nil : icon?.key
        let tint = if let backgrounds, let classified, classified.key == key {
            AdaptiveFavicon.tint(classified.glyph, backgrounds: backgrounds)
        } else { AdaptiveFavicon.original }
        Group {
            if isNewTab {
                NewTabFaviconShape()
                    .stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(.secondary)
            } else if let icon {
                let image = Image(nsImage: icon.image)
                if tint == .original {
                    image.resizable().scaledToFit()
                } else {
                    image.renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(tint == .lightGlyph ? Color.white : Color.black)
                }
            } else {
                Image(systemName: url == "vertical://settings" ? "gearshape" : "globe")
                    .font(.system(size: fallbackSize ?? size))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .grayscale(isDiscarded ? 0.9 : 0)
        .opacity(isDiscarded ? 0.45 : 1)
        .scaleEffect(isDiscarded ? 0.94 : 1.0)
        .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.22), value: isDiscarded)
        .accessibilityHidden(true)
        .task(id: key) {
            guard let key, classified?.key != key else { return }
            let glyph = await AdaptiveFavicon.classify(key)
            guard !Task.isCancelled else { return }
            classified = (key, glyph)
        }
    }
}

private extension EnvironmentValues {
    var faviconBackground: ClosedRange<Double>? {
        get { self[FaviconBackgroundKey.self] }
        set { self[FaviconBackgroundKey.self] = newValue }
    }
}

struct SidebarTabDrag: Codable, Transferable {
    let windowID: UUID
    let tabID: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

enum SidebarDrop: Equatable {
    case tabs(pinned: Bool, before: String?, after: String?)
    case space(String)
    case group(String)
    case favorite(before: String?)
    case reorderFavorite(before: String?)
}

enum TabDropEdge: Equatable {
    case top
    case bottom
}

enum SidebarDropZoneID: Hashable {
    case tab(id: String, pinned: Bool)
    case pinnedSection
    case openTop
    case openEnd
    case favorites
    case group(String)
    case space(String)
}

private struct SidebarDropFramesKey: PreferenceKey {
    static var defaultValue: [SidebarDropZoneID: CGRect] = [:]
    static func reduce(value: inout [SidebarDropZoneID: CGRect], nextValue: () -> [SidebarDropZoneID: CGRect]) {
        #if VERTICAL_ISOLATED_BUILD
        QALayoutStats.record("dropFrames.reduce", width: nil)
        #endif
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    @ViewBuilder
    func sidebarDropZone(_ id: SidebarDropZoneID, active: Bool = true) -> some View {
        if active {
            background(
                GeometryReader { geo in
                    Color.clear.preference(key: SidebarDropFramesKey.self, value: [id: geo.frame(in: .named("sidebar"))])
                }
            )
        } else {
            self
        }
    }
}

private struct SiteBadgeColorKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var usesSiteBadgeColor: Bool {
        get { self[SiteBadgeColorKey.self] }
        set { self[SiteBadgeColorKey.self] = newValue }
    }
}

// Keep AppKit's thumb, input handling, and style preference without a bright slot.
final class SidebarScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}

private struct SidebarScrollerAnchor: NSViewRepresentable {
    typealias Rail = (width: CGFloat, edgeInset: CGFloat, right: Bool)
    let hoverRail: Rail?
    let onViewport: (CGRect?) -> Void

    final class Anchor: NSView {
        var hoverRail: Rail? {
            didSet {
                if hoverRail == nil {
                    if lastViewport != nil {
                        lastViewport = nil
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.hoverRail == nil else { return }
                            self.onViewport?(nil)
                        }
                    }
                }
            }
        }
        var onViewport: ((CGRect?) -> Void)?
        private var lastViewport: CGRect?
        private weak var observedClip: NSClipView?
        private var clipObservers: [NSObjectProtocol] = []

        deinit {
            removeClipObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else {
                removeClipObservers()
                return
            }
            // Apply after SwiftUI finishes configuring its hosting scroll view.
            DispatchQueue.main.async { [weak self] in self?.configureScroller() }
        }

        override func layout() {
            super.layout()
            configureScroller()
        }

        private func removeClipObservers() {
            for token in clipObservers {
                NotificationCenter.default.removeObserver(token)
            }
            clipObservers.removeAll()
            observedClip = nil
        }

        private func observeClipIfNeeded(_ clip: NSClipView) {
            guard observedClip !== clip else { return }
            removeClipObservers()
            observedClip = clip
            clip.postsFrameChangedNotifications = true
            clip.postsBoundsChangedNotifications = true
            let handler: (Notification) -> Void = { [weak self] _ in
                self?.configureScroller()
            }
            clipObservers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: clip, queue: .main, using: handler
            ))
            clipObservers.append(NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: handler
            ))
        }

        func configureScroller() {
            guard let scroll = enclosingScrollView else { return }
            if scroll.scrollerStyle != .overlay {
                scroll.scrollerStyle = .overlay
                scroll.tile()
            }
            let clip = scroll.contentView
            observeClipIfNeeded(clip)

            if let rail = hoverRail, let content = window?.contentView {
                // The hover host may overshoot the window edge. Fit a
                // symmetric grid around the rail's center within the clip.
                let windowBounds = clip.convert(content.bounds, from: content)
                let nextViewport = FavoriteGridMetrics.resolvedHoverViewport(
                    railWidth: rail.width,
                    edgeInset: rail.edgeInset,
                    onRight: rail.right,
                    windowBoundsInClip: windowBounds,
                    clipBounds: clip.bounds,
                    contentWidth: content.bounds.width
                )
                let changed: Bool = switch (lastViewport, nextViewport) {
                case (nil, nil): false
                case let (a?, b?): abs(a.width - b.width) > 0.25 || abs(a.minX - b.minX) > 0.25
                default: true
                }
                if changed {
                    lastViewport = nextViewport
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.hoverRail != nil, self.lastViewport == nextViewport else { return }
                        self.onViewport?(nextViewport)
                    }
                }
            }
            guard scroll.hasVerticalScroller, let current = scroll.verticalScroller,
                  !(current is SidebarScroller) else { return }
            let scroller = SidebarScroller(frame: current.frame)
            scroller.controlSize = current.controlSize
            scroller.knobStyle = current.knobStyle
            scroller.target = current.target
            scroller.action = current.action
            scroll.verticalScroller = scroller
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.hoverRail = hoverRail
        view.onViewport = onViewport
        view.configureScroller()
    }
}

struct TabBadgeView: View {
    let badge: TabBadge
    var url: String = ""
    var previewSiteColor: Bool? = nil

    var iconOffset: CGSize {
        badge.isDot ? CGSize(width: 4, height: -4) : CGSize(width: 8, height: -6)
    }

    var body: some View {
        if badge.isDot {
            Color.clear.frame(width: 7, height: 7)
                .modifier(BadgeSurface(shape: Circle(), url: url, dot: true, previewSiteColor: previewSiteColor))
                .accessibilityLabel(tr("Notificaciones sin leer"))
                .allowsHitTesting(false)
        } else if let count = badge.count, count > 0 {
            Text(badge.displayLabel)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .fixedSize()
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .modifier(BadgeSurface(shape: Capsule(), url: url, numeric: true, previewSiteColor: previewSiteColor))
                .accessibilityLabel(tr("Notificaciones sin leer: %@", badge.displayLabel))
                .allowsHitTesting(false)
        }
    }
}

private struct AudioBadgeButton: View {
    let url: String
    let isMuted: Bool
    var compact = true
    var hitSize: CGFloat? = nil
    let onToggleMute: () -> Void

    private var action: String {
        isMuted ? tr("Activar sonido") : tr("Silenciar pestaña")
    }

    var body: some View {
        Button(action: onToggleMute) {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: compact ? 8 : 11, weight: compact ? .bold : .regular))
                .padding(compact ? 2 : 0)
                .frame(width: compact ? nil : 20, height: compact ? nil : 20)
                .modifier(BadgeSurface(shape: Circle(), url: url))
                .frame(width: hitSize, height: hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action)
        .help(action)
    }
}

private struct BadgeSurface<S: Shape>: ViewModifier {
    let shape: S
    let url: String
    var dot = false
    var numeric = false
    var previewSiteColor: Bool? = nil
    @Environment(\.usesSiteBadgeColor) private var siteColorPreference
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var dark: Bool { colorScheme == .dark }

    private var siteColor: Color? {
        guard previewSiteColor ?? siteColorPreference else { return nil }
        switch URL(string: url)?.host?.lowercased() {
        case "youtube.com", "www.youtube.com", "m.youtube.com":
            // A darker red keeps white glyphs readable at this size.
            return Color(red: 0.74, green: 0, blue: 0)
        default: return .accentColor
        }
    }

    func body(content: Content) -> some View {
        if let siteColor {
            content.foregroundStyle(Color.white)
                .background(siteColor, in: shape)
                .overlay(shape.stroke(Color(nsColor: .windowBackgroundColor), lineWidth: dot ? 1.5 : 1.25))
        } else if numeric {
            content.foregroundStyle(Color.primary)
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.24), lineWidth: 1))
        } else if #available(macOS 26.0, *), !reduceTransparency {
            let neutral = dot == dark ? Color.white : Color.black
            content.foregroundStyle(dark ? Color.white : Color.black)
                .background {
                    Color.clear
                        .glassEffect(.regular, in: shape)
                        .overlay(shape.fill(neutral.opacity(dot ? 0.86 : 0.70)))
                        .clipShape(shape)
                }
                .overlay(shape.strokeBorderFallback(dark: dark))
        } else {
            content.foregroundStyle(dark ? Color.white : Color.black)
                .background(dot ? Color.primary : Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorderFallback(dark: dark))
        }
    }
}

private extension Shape {
    func strokeBorderFallback(dark: Bool) -> some View {
        stroke((dark ? Color.white : Color.black).opacity(0.28), lineWidth: 1)
    }
}

private struct RailDownloadIndicatorButton: View {
    var state: BrowserState
    let palette: ChromePalette
    let reduceMotion: Bool
    @State private var buttonGlobalFrame: CGRect = .zero
    @State private var hover = false
    @State private var spin = false

    private var accessibilityText: String {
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

    var body: some View {
        Button {
            let edge: NSRectEdge = state.sidebarOnRight ? .minX : .maxX
            state.onToggleDownloadsAtAnchor?(buttonGlobalFrame, edge)
        } label: {
            ZStack {
                Circle()
                    .fill(hover || state.isDownloadsPopoverOpen ? palette.control : palette.surface.opacity(0.65))
                    .frame(width: 28, height: 28)

                switch state.downloadIndicatorState {
                case .hidden:
                    EmptyView()
                case .downloading(let progress):
                    Circle()
                        .stroke(Color.primary.opacity(0.14), lineWidth: 2)
                        .frame(width: 22, height: 22)
                    if let progress {
                        Circle()
                            .trim(from: 0, to: max(0.06, min(1, progress)))
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 22, height: 22)
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: progress)
                    } else {
                        Circle()
                            .trim(from: 0, to: 0.35)
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 22, height: 22)
                            .rotationEffect(.degrees(spin && !reduceMotion ? 360 : 0))
                            .animation(reduceMotion ? nil : .linear(duration: 0.95).repeatForever(autoreverses: false), value: spin)
                            .onAppear { spin = true }
                            .onDisappear { spin = false }
                    }
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.text)
                case .completed:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.green)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { buttonGlobalFrame = geo.frame(in: .global) }
                        .onChange(of: geo.frame(in: .global)) { _, newFrame in
                            buttonGlobalFrame = newFrame
                        }
                }
            )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(accessibilityText)
        .help(accessibilityText)
    }
}

#if VERTICAL_ISOLATED_BUILD
private enum QASidebarDragStats {
    @MainActor static var sidebarBodyCount = 0
    @MainActor static var favoritesBodyCount = 0
}
#endif

struct SidebarView<Address: View, Footer: View>: View {
    var state: BrowserState
    let compact: Bool
    let railExpanded: Bool
    var expandedWidth: CGFloat = 260
    var railEdgeInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: ChromePalette
    let onSelectSpace: (String) -> Void
    let onSelectTab: (String) -> Void
    let onCloseTab: (String) -> Void
    let onNewTab: () -> Void
    let onFavorite: (String) -> Void
    let onRemoveFavorite: (String) -> Void
    let onEditSpaces: () -> Void
    let onClearTabs: () -> Void
    let onDuplicate: (String) -> Void
    let onCreateSpace: () -> Void
    let onPinTab: (String) -> Void
    let onDropTab: (SidebarTabDrag, SidebarDrop) -> Bool
    let onToggleRail: () -> Void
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
    var onMoveToSpace: (String, String) -> Void = { _, _ in }
    @ViewBuilder let address: () -> Address
    @ViewBuilder let footer: () -> Footer

    // Event handlers use live geometry and scroll progress without invalidating the sidebar.
    private final class EventState {
        var dropZones: [SidebarDropZoneID: CGRect] = [:]
        var scrollViewFrame: CGRect = .zero
        var scrollViewGlobalFrame: CGRect = .zero
        var accumulatedScrollDelta: CGFloat = 0
        var lastSpaceSwitchTime: Date = .distantPast
        var outlineDropHitTest: ((CGPoint, String, Bool) -> (SidebarDropZoneID, TabDropEdge)?)?
        var spaceDropHitTest: ((CGPoint) -> String?)?
    }

    @State private var eventState = EventState()
    @State private var pinnedExpanded = true
    @State private var editingFolderID: String?
    @State private var editingWindowID: ObjectIdentifier?
    @State private var folderName = ""
    @FocusState private var folderNameFocused: Bool
    @State private var draggingFolderID: String?
    @State private var draggingTabID: String?
    @State private var draggingFavoriteID: String?
    @State private var favoriteInsertion: Int?
    @State private var cancelledDrag = false
    @State private var dragEscapeMonitor: Any?
    @State private var dragStartY: CGFloat = 0
    @State private var dragCurrentLocation: CGPoint = .zero
    @State private var activeDropZone: SidebarDropZoneID?
    @State private var activeTabEdge: TabDropEdge = .top
    @State private var hoverViewport: CGRect?
    @State private var scrollMonitor: Any?
    @Namespace private var selectionNS

    private var isCompact: Bool { compact && !railExpanded }
    private var compactWidth: CGFloat {
        state.chromeLayout.usesFaviconRail ? ChromeLayout.railWidth(state.preferences["clearRailWidth"]) : 68
    }
    private var railIconSize: CGFloat {
        state.chromeLayout.usesFaviconRail ? ChromeLayout.railIconSize(state.preferences["clearRailIconSize"]) : 19
    }
    private var rowHeight: CGFloat { (!isCompact && state.compactDensity) ? 30 : 36 }
    private var rowGap: CGFloat { (!isCompact && state.compactDensity) ? 2 : 4 }

    private var favoriteMetrics: FavoriteGridMetrics {
        FavoriteGridMetrics(width: isCompact ? compactWidth : (railExpanded ? hoverViewport?.width ?? expandedWidth : expandedWidth),
                            compact: isCompact,
                            requestedColumns: state.favoriteColumns, hoverLayout: state.sidebarMode != .expanded)
    }

    private var favoriteDragActive: Bool { draggingFavoriteID != nil || draggingTabID != nil }

    private var favoritePreview: TabModel? {
        guard favoriteInsertion != nil else { return nil }
        if let draggingFavoriteID {
            return state.favorites.first { $0.id == draggingFavoriteID }
        }
        guard let tab = draggingTab, tab.favoriteUrl == nil,
              let url = URL(string: tab.url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              !state.favorites.contains(where: { favorite in
                  favorite.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ==
                  tab.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
              }) else { return nil }
        return tab
    }

    private var draggingTab: TabModel? {
        guard let draggingTabID else { return nil }
        return state.tabs.first { $0.id == draggingTabID }
    }

    private func isAtRoot(_ tab: TabModel) -> Bool {
        guard let id = tab.groupID else { return true }
        return !state.sidebarGroups.contains { $0.id == id }
    }

    private var isAnyDragActive: Bool {
        draggingTabID != nil || draggingFolderID != nil
    }

    private var pinnedAtRoot: [TabModel] { state.pinnedTabs.filter(isAtRoot) }
    private var openAtRoot: [TabModel] { state.currentSpaceTabs.filter(isAtRoot) }

    private var visibleFolders: [(folder: SidebarGroup, depth: Int)] {
        let children = Dictionary(grouping: state.sidebarGroups, by: \.parentID)
        func rows(parent: String?, depth: Int) -> [(SidebarGroup, Int)] {
            (children[parent] ?? []).flatMap { folder in
                [(folder, depth)] + (folder.isCollapsed ? [] : rows(parent: folder.id, depth: depth + 1))
            }
        }
        return rows(parent: nil, depth: 0)
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceChromeTransparency

    private var faviconBackground: ClosedRange<Double>? {
        guard let chrome = NSColor(palette.chrome).usingColorSpace(.sRGB),
              let material = NSColor(palette.canvas).usingColorSpace(.sRGB) else { return nil }
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        if palette.isPureSurface {
            let lum = 0.2126 * linear(chrome.redComponent) + 0.7152 * linear(chrome.greenComponent) + 0.0722 * linear(chrome.blueComponent)
            return lum...lum
        }
        let transparency = reduceChromeTransparency ? 0 : state.chromeBackdropTranslucency
        let opacity = max(0.06, min(0.46, state.chromeIntensity * 0.44)) * (0.72 - 0.22 * transparency)
        let chromeOpacity = 1 - transparency * 0.84
        let stops = state.chromeGradientStops.compactMap { Color(hex: $0) }
        let values = (stops.isEmpty ? [state.chromeAccent] : stops).compactMap { stop -> Double? in
            guard let tint = NSColor(stop).usingColorSpace(.sRGB) else { return nil }
            let weight = opacity * tint.alphaComponent
            func component(_ tintValue: Double, _ base: Double, _ backdrop: Double) -> Double {
                linear(tintValue * weight + (base * chromeOpacity + backdrop * (1 - chromeOpacity)) * (1 - weight))
            }
            return 0.2126 * component(tint.redComponent, chrome.redComponent, material.redComponent)
                + 0.7152 * component(tint.greenComponent, chrome.greenComponent, material.greenComponent)
                + 0.0722 * component(tint.blueComponent, chrome.blueComponent, material.blueComponent)
        }
        guard let low = values.min(), let high = values.max() else { return nil }
        return low...high
    }

    var body: some View {
        #if VERTICAL_ISOLATED_BUILD
        let _ = { QASidebarDragStats.sidebarBodyCount += 1 }()
        #endif
        ZStack(alignment: .topLeading) {
            VStack(alignment: railExpanded ? .leading : .center, spacing: 0) {
                if isCompact && state.chromeLayout.usesFaviconRail && state.preferences["hoverExpand"] == "false" {
                    ChromeButton(label: tr("Expandir barra lateral"), icon: "sidebar.left", action: onToggleRail)
                }
                let showSidebarControls = state.sidebarAddress || (state.chromeLayout.isClear && (state.preferences["clearControlsLocation"] ?? "sidebar") != "topHover")
                if !isCompact && showSidebarControls {
                    address()
                        .zIndex(10)
                }
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            let projection = SidebarProjection(
                                tabs: state.tabs, groups: state.sidebarGroups, favorites: state.favorites,
                                spaceID: state.activeSpaceId, activeTabID: state.activeTabId
                            )
                            if SidebarRendererConfig.appkitFavorites {
                                appKitFavoritesView(projection: projection)
                                    .offset(x: railExpanded ? hoverViewport?.minX ?? 0 : 0)
                                    .id("favorites-grid")
                                    .sidebarDropZone(.favorites)
                            } else {
                                FavoritesView(
                                    favorites: state.favorites,
                                    windowID: state.tabDragWindowID,
                                    metrics: favoriteMetrics,
                                    railIconSize: railIconSize,
                                    activeTabFavoriteURL: projection.activeFavoriteURL,
                                    loadedFavoriteURLs: projection.loadedFavoriteURLs,
                                    palette: palette,
                                    isDropTargeted: activeDropZone == .favorites,
                                    preview: favoritePreview,
                                    insertion: favoriteInsertion,
                                    canReorder: !state.privateBrowsing && !state.isSplit,
                                    onSelectFavorite: onFavorite,
                                    onPreview: onPreview,
                                    onRemoveFavorite: onRemoveFavorite,
                                    onToggleMute: onToggleMute,
                                    onDragChanged: updateFavoriteDrag,
                                    onDragEnded: finishFavoriteDrag,
                                    onDragCancelled: finishDragGesture,
                                    onMoveFavorite: moveFavorite
                                )
                                .equatable()
                                .offset(x: railExpanded ? hoverViewport?.minX ?? 0 : 0)
                                .id("favorites-grid")
                                .sidebarDropZone(.favorites)
                            }

                            if !isCompact, let space = state.activeSpace {
                                if SidebarRendererConfig.appkitSpaceHeader {
                                    AppKitSpaceHeaderRepresentable(
                                        snapshot: AppKitSpaceHeaderSnapshot(
                                            space: space,
                                            symbolName: spaceSymbol(space.icon),
                                            spaceTransitionDirection: state.spaceTransitionDirection,
                                            palette: palette,
                                            reduceMotion: reduceMotion,
                                            width: expandedWidth
                                        ),
                                        onEditSpaces: onEditSpaces
                                    )
                                    .equatable()
                                    .frame(height: 32)
                                    .id("space-header-appkit")
                                } else {
                                    HStack(spacing: 8) {
                                        if let symbol = spaceSymbol(space.icon) {
                                            Image(systemName: symbol)
                                                .foregroundStyle(space.swiftUIColor)
                                        } else {
                                            Text(space.icon).lineLimit(1)
                                        }
                                        Text(space.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        ChromeButton(label: tr("Personalizar espacio"), icon: "pencil", size: 20, glyphSize: 12, action: onEditSpaces)
                                    }
                                    .font(.system(size: 14))
                                    .padding(.horizontal, 12)
                                    .padding(.top, 8)
                                    .padding(.bottom, 4)
                                    .id("space-header-\(state.activeSpaceId)")
                                    .transition(spaceSlideTransition)
                                }
                            }

                            if SidebarRendererConfig.appkitOutline {
                                appKitOutlineTree(projection: projection)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .id("space-tabs-appkit")
                            } else {
                                LazyVStack(spacing: rowGap) {
                                    if !projection.pinnedAtRoot.isEmpty || activeDropZone == .pinnedSection {
                                        if !isCompact {
                                            Button {
                                                pinnedExpanded.toggle()
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: pinnedExpanded ? "chevron.down" : "chevron.right")
                                                    Text(tr("FIJADAS"))
                                                    Spacer()
                                                    Text(projection.pinnedAtRoot.count.formatted(.number.locale(AppLanguage.locale)))
                                                        .monospacedDigit()
                                                        .contentTransition(.numericText())
                                                }
                                                .font(.system(size: 10, weight: .semibold))
                                                .tracking(0.6)
                                                .foregroundStyle(palette.muted)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .overlay(alignment: .bottom) {
                                                if activeDropZone == .pinnedSection { insertionMark }
                                            }
                                            .sidebarDropZone(.pinnedSection, active: isAnyDragActive)
                                        }
                                        if pinnedExpanded || isCompact {
                                            ForEach(projection.pinnedAtRoot) { tab in
                                                tabRowView(for: tab)
                                            }
                                        }
                                    }
                                    if !isCompact {
                                        openTabsHeader(hasOpenTabs: projection.hasOpenTabs)
                                            .padding(.top, projection.pinnedAtRoot.isEmpty ? 0 : 8)
                                            .padding(.bottom, 3)
                                            .overlay(alignment: .top) {
                                                if projection.pinnedAtRoot.isEmpty && activeDropZone == .pinnedSection { insertionMark }
                                            }
                                            .sidebarDropZone(projection.pinnedAtRoot.isEmpty ? .pinnedSection : .openTop, active: isAnyDragActive)
                                    }
                                    newTab.padding(.bottom, isCompact ? 0 : 4)
                                        .overlay(alignment: .bottom) {
                                            if activeDropZone == .openTop { insertionMark }
                                        }
                                        .sidebarDropZone(.openTop, active: isAnyDragActive)

                                    ForEach(projection.foldersByParent[nil] ?? [], id: \.id) { rootFolder in
                                        folderRootBlock(rootFolder, projection: projection)
                                    }
                                    ForEach(projection.openAtRoot) { tab in
                                        tabRowView(for: tab)
                                    }
                                    Color.clear.frame(height: 36)
                                        .frame(maxWidth: .infinity)
                                        .contentShape(Rectangle())
                                        .overlay(alignment: .top) {
                                            if activeDropZone == .openEnd { insertionMark }
                                        }
                                        .sidebarDropZone(.openEnd, active: isAnyDragActive)
                                        .accessibilityHidden(true)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .id("space-tabs-\(state.activeSpaceId)")
                                .transition(spaceSlideTransition)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .topLeading) {
                            SidebarScrollerAnchor(
                                hoverRail: railExpanded ? (expandedWidth, railEdgeInset, state.sidebarOnRight) : nil,
                                onViewport: { hoverViewport = $0 }
                            )
                                .frame(width: 0, height: 0)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        .onChange(of: railExpanded) { _, expanded in
                            if !expanded { hoverViewport = nil }
                        }
                        .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24), value: state.activeSpaceId)
                    }
                    // Hover rows can have a wider ideal size than the rail.
                    // Keep the viewport itself anchored to the rail edge.
                    .frame(width: railExpanded ? expandedWidth : nil)
                    .clipped()
                    .scrollIndicators(isCompact ? .never : .automatic, axes: .vertical)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    eventState.scrollViewFrame = geo.frame(in: .named("sidebar"))
                                    eventState.scrollViewGlobalFrame = geo.frame(in: .global)
                                }
                                .onChange(of: geo.frame(in: .named("sidebar"))) { _, newFrame in
                                #if VERTICAL_ISOLATED_BUILD
                                QALayoutStats.record("scrollFrame.changed", width: newFrame.width, height: newFrame.height)
                                #endif
                                eventState.scrollViewFrame = newFrame
                                eventState.scrollViewGlobalFrame = geo.frame(in: .global)
                            }
                        }
                    )
                    .onChange(of: dragCurrentLocation) { _, loc in
                        guard favoriteDragActive, !eventState.scrollViewFrame.isEmpty else { return }
                        if loc.y < eventState.scrollViewFrame.minY + 26 {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                scrollProxy.scrollTo("favorites-grid", anchor: .top)
                            }
                        } else if loc.y > eventState.scrollViewFrame.maxY - 26, let last = state.currentSpaceTabs.last {
                            withAnimation(.easeOut(duration: 0.18)) { scrollProxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: activeDropZone)

                NowPlayingStrip(
                    state: state,
                    compact: isCompact,
                    palette: palette
                )

                if !isCompact || state.chromeLayout.usesFaviconRail { footer() }

                if SidebarRendererConfig.appkitSpaces {
                    appKitSpacesView()
                        .frame(height: 38)
                        .id("spaces-strip-appkit")
                } else {
                    SpacesView(
                        spaces: state.spaces,
                        activeSpaceId: state.activeSpaceId,
                        isCompact: isCompact,
                        palette: palette,
                        dropTargetSpaceId: {
                            if case .space(let id) = activeDropZone { return id }
                            return nil
                        }(),
                        selectionNS: selectionNS,
                        reduceMotion: reduceMotion,
                        onSelectSpace: onSelectSpace,
                        onEditSpaces: onEditSpaces,
                        creationMenu: {
                            Menu { creationActions } label: {
                                Image(systemName: "plus").frame(width: 28, height: 28)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .accessibilityLabel(tr("Crear"))
                        }
                    )
                }
            }

            if let tab = draggingTab, !isCompact {
                HStack(spacing: 10) {
                    FaviconImageView(faviconString: tab.favicon, url: tab.url, size: 16, isDiscarded: tab.isDiscarded)
                        .frame(width: 24, height: 24)
                    Text(tab.title.isEmpty ? tr("Nueva pestaña") : tab.title)
                        .font(.system(size: state.compactDensity ? 13 : 14, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(palette.text)
                }
                .padding(.horizontal, 10)
                .frame(width: min(244, expandedWidth - 16), height: rowHeight, alignment: .leading)
                .background(palette.selection, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.selectionBorder))
                .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
                .scaleEffect(1.02)
                .offset(x: 8, y: dragCurrentLocation.y - rowHeight / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .contextMenu { creationActions }
        .onChange(of: folderNameFocused) { _, focused in
            // Preserve the active field editor when macOS Character Viewer / IME takes key focus (NSApp.keyWindow == nil).
            if !focused, editingFolderID != nil, NSApp.keyWindow != nil {
                finishRenaming(save: true)
            }
        }
        .onChange(of: state.activeSpaceId) {
            finishRenaming(save: false)
            clearDrag()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let window = notification.object as? NSWindow,
                  let editingWindowID,
                  ObjectIdentifier(window) == editingWindowID else { return }
            finishRenaming(save: false)
        }
        .onChange(of: favoriteDragActive) { _, active in
            if active {
                dragEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53, event.window?.isKeyWindow == true else { return event }
                    cancelledDrag = true
                    clearDrag()
                    return nil
                }
            } else {
                removeDragEscapeMonitor()
            }
        }
        .onChange(of: isCompact) {
            if isCompact { finishRenaming(save: true) }
        }
        #if VERTICAL_ISOLATED_BUILD
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("VerticalQAFavDragStep"))) { note in
            guard let info = note.userInfo,
                  let phase = info["phase"] as? String else { return }
            if phase == "resetStats" {
                QASidebarDragStats.sidebarBodyCount = 0
                QASidebarDragStats.favoritesBodyCount = 0
                return
            }
            if phase == "reportStats", let out = info["out"] as? NSMutableDictionary {
                out["sidebarBody"] = QASidebarDragStats.sidebarBodyCount
                out["favoritesBody"] = QASidebarDragStats.favoritesBodyCount
                return
            }
            guard let id = info["id"] as? String else { return }
            let frame = eventState.dropZones[.favorites] ?? CGRect(x: 8, y: 60, width: isCompact ? 52 : 240, height: isCompact ? 320 : 180)
            let nx = (info["nx"] as? CGFloat) ?? 0.5
            let ny = (info["ny"] as? CGFloat) ?? 0.5
            let pt = CGPoint(x: frame.minX + frame.width * nx, y: frame.minY + frame.height * ny)
            switch phase {
            case "changed": updateFavoriteDrag(id, pt)
            case "ended": finishFavoriteDrag(id, pt)
            case "cancel":
                cancelledDrag = true
                clearDrag()
                finishDragGesture()
            default: break
            }
        }
        #endif
        .onAppear {
            installShiftScrollMonitor()
        }
        .onDisappear {
            finishRenaming(save: false)
            removeShiftScrollMonitor()
            removeDragEscapeMonitor()
            clearDrag()
        }
        .environment(\.faviconBackground, faviconBackground)
        .environment(\.usesSiteBadgeColor, state.usesSiteBadgeColor)
        .coordinateSpace(name: "sidebar")
        .onPreferenceChange(SidebarDropFramesKey.self) {
            #if VERTICAL_ISOLATED_BUILD
            QALayoutStats.record(eventState.dropZones == $0 ? "dropFrames.same" : "dropFrames.changed", width: nil)
            #endif
            eventState.dropZones = $0
        }
        .frame(width: isCompact ? compactWidth : expandedWidth, alignment: railExpanded ? .leading : .center)
        .foregroundStyle(palette.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isCompact ? tr("Barra lateral compacta") : tr("Barra lateral"))
    }

    private func liveSidebarWidth(for state: BrowserState) -> CGFloat {
        if state.isSettingsOpen { return 0 }
        let expanded = state.isSidebarHovered || state.isSidebarExpandedTemporarily
        if state.sidebarMode == SidebarMode.hidden && !expanded { return 0 }
        if state.sidebarMode == SidebarMode.collapsed && !expanded {
            return state.chromeLayout.usesFaviconRail
                ? ChromeLayout.railWidth(state.preferences["clearRailWidth"])
                : 68
        }
        return expandedWidth
    }

    private func installShiftScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak state] event in
            guard let state,
                  state.preferences["shiftScrollSpaces"] != "false",
                  !state.isSettingsOpen,
                  event.modifierFlags.contains(.shift),
                  let win = event.window ?? NSApp.keyWindow, win.isKeyWindow else { return event }

            let width = liveSidebarWidth(for: state)
            guard width > 0 else { return event }
            let mousePos: NSPoint = event.window != nil
                ? event.locationInWindow
                : win.convertPoint(fromScreen: event.locationInWindow)
            let minX = state.sidebarOnRight ? (win.frame.width - width) : 0
            let maxX = state.sidebarOnRight ? win.frame.width : width
            guard mousePos.x >= minX && mousePos.x <= maxX,
                  mousePos.y >= 0 && mousePos.y <= win.frame.height else {
                return event
            }

            if event.phase == .ended || event.phase == .cancelled {
                eventState.accumulatedScrollDelta = 0
                return nil
            }
            if !event.momentumPhase.isEmpty {
                return nil
            }

            let rawDelta: CGFloat = {
                if abs(event.scrollingDeltaX) > 0.01 || abs(event.scrollingDeltaY) > 0.01 {
                    return abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
                }
                return abs(event.deltaX) > abs(event.deltaY) ? event.deltaX : event.deltaY
            }()
            guard abs(rawDelta) > 0.05 else { return nil }

            let now = Date()
            let debounce: TimeInterval = 0.25
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 16.0 : 0.1

            eventState.accumulatedScrollDelta += rawDelta
            if abs(eventState.accumulatedScrollDelta) >= threshold {
                if now.timeIntervalSince(eventState.lastSpaceSwitchTime) >= debounce {
                    let isForward = eventState.accumulatedScrollDelta < 0
                    eventState.accumulatedScrollDelta = 0
                    eventState.lastSpaceSwitchTime = now
                    switchSpaceDelta(isForward ? 1 : -1)
                } else {
                    eventState.accumulatedScrollDelta = 0
                }
            }
            return nil
        }
    }

    private func removeShiftScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    private var spaceSlideTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        let forward = state.spaceTransitionDirection >= 0
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func switchSpaceDelta(_ direction: Int) {
        guard !state.spaces.isEmpty else { return }
        guard let currentIndex = state.spaces.firstIndex(where: { $0.id == state.activeSpaceId }) else { return }
        let count = state.spaces.count
        let nextIndex = (currentIndex + direction + count) % count
        let nextSpace = state.spaces[nextIndex]
        state.spaceTransitionDirection = direction >= 0 ? 1 : -1
        onSelectSpace(nextSpace.id)
    }

    @ViewBuilder
    private var creationActions: some View {
        Button(tr("Nueva pestaña"), action: onNewTab)
        if !state.privateBrowsing {
            Button(tr("Nueva carpeta")) { createFolder() }
            Button(tr("Crear nuevo Espacio"), action: onCreateSpace)
            Divider()
            Button(tr("Group Tabs by Domain")) { state.onAutoGroupTabs?() }
            Button(tr("Open Tab Archive")) { state.onOpenTabArchive?() }
        }
    }

    private func createFolder(kind: String = "folder", parent: SidebarGroup? = nil) {
        if let parent, parent.isCollapsed { onToggleGroup(parent.id) }
        guard let id = onCreateGroup(kind, parent?.id) else { return }
        if !isCompact, let folder = state.sidebarGroups.first(where: { $0.id == id }) { beginRenaming(folder) }
    }

    private func beginRenaming(_ folder: SidebarGroup) {
        editingFolderID = folder.id
        editingWindowID = (NSApp.keyWindow ?? NSApp.mainWindow).map { ObjectIdentifier($0) }
        folderName = folder.name
        state.sidebarRenaming = true
    }

    private func finishRenaming(save: Bool) {
        guard let id = editingFolderID else { return }
        editingFolderID = nil
        editingWindowID = nil
        folderNameFocused = false
        state.sidebarRenaming = false
        if save { onRenameGroup(id, folderName) }
    }

    @ViewBuilder
    private func folderRootBlock(
        _ folder: SidebarGroup,
        projection: SidebarProjection
    ) -> some View {
        let childFolders = projection.foldersByParent[folder.id] ?? []
        let folderTabs = projection.groupedTabs[folder.id] ?? []
        let hasChildren = !childFolders.isEmpty || !folderTabs.isEmpty
        let folderColor = folder.color.flatMap { Color(hex: $0) }
        let isExpanded = !folder.isCollapsed
        let expandedAlpha: Double = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.17 : 0.13
        let nextTintedAncestor = isExpanded && folderColor != nil
        let childTabIndent: CGFloat = isCompact ? 0 : 12

        VStack(alignment: .leading, spacing: rowGap) {
            folderRow(folder, selected: projection.activeFolderIDs.contains(folder.id), depth: 0, applyContainerIndent: false)
            if isExpanded && hasChildren {
                VStack(alignment: .leading, spacing: rowGap) {
                    ForEach(childFolders, id: \.id) { child in
                        folderSubBlock(
                            child,
                            depth: 1,
                            projection: projection,
                            hasTintedAncestor: nextTintedAncestor
                        )
                    }
                    ForEach(folderTabs) { tab in
                        tabRowView(for: tab)
                            .padding(.leading, childTabIndent)
                    }
                }
                .clipped()
                .transition(
                    reduceMotion
                        ? .identity
                        : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: -4)),
                            removal: .opacity.combined(with: .offset(y: -4))
                        )
                )
            }
        }
        .background {
            if isExpanded, let folderColor {
                RoundedRectangle(cornerRadius: isCompact ? 7.5 : 8, style: .continuous)
                    .fill(folderColor.opacity(expandedAlpha))
                    .padding(.horizontal, isCompact ? 13 : 0)
                    .padding(.vertical, isCompact ? 3 : 0)
            }
        }
    }

    @ViewBuilder
    private func folderSubBlock(
        _ folder: SidebarGroup,
        depth: Int,
        projection: SidebarProjection,
        hasTintedAncestor: Bool
    ) -> some View {
        let childFolders = projection.foldersByParent[folder.id] ?? []
        let folderTabs = projection.groupedTabs[folder.id] ?? []
        let hasChildren = !childFolders.isEmpty || !folderTabs.isEmpty
        let folderColor = folder.color.flatMap { Color(hex: $0) }
        let isExpanded = !folder.isCollapsed
        let baseAlpha: Double = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.17 : 0.13
        let expandedAlpha: Double = hasTintedAncestor ? min(baseAlpha, 0.07) : baseAlpha
        let nextTintedAncestor = hasTintedAncestor || (isExpanded && folderColor != nil)
        let blockIndent: CGFloat = (!isCompact && depth > 0 && depth <= 6) ? 12 : 0
        let childTabIndent: CGFloat = (!isCompact && depth < 6) ? 12 : 0

        VStack(alignment: .leading, spacing: rowGap) {
            folderRow(folder, selected: projection.activeFolderIDs.contains(folder.id), depth: depth, applyContainerIndent: false)
            if isExpanded && hasChildren {
                VStack(alignment: .leading, spacing: rowGap) {
                    ForEach(childFolders, id: \.id) { child in
                        folderTreeBlock(
                            child,
                            depth: depth + 1,
                            projection: projection,
                            hasTintedAncestor: nextTintedAncestor
                        )
                    }
                    ForEach(folderTabs) { tab in
                        tabRowView(for: tab)
                            .padding(.leading, childTabIndent)
                    }
                }
                .clipped()
                .transition(
                    reduceMotion
                        ? .identity
                        : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: -4)),
                            removal: .opacity.combined(with: .offset(y: -4))
                        )
                )
            }
        }
        .background {
            if isExpanded, let folderColor {
                RoundedRectangle(cornerRadius: isCompact ? 7.5 : 8, style: .continuous)
                    .fill(folderColor.opacity(expandedAlpha))
                    .padding(.horizontal, isCompact ? 13 : 0)
                    .padding(.vertical, isCompact ? 3 : 0)
            }
        }
        .padding(.leading, blockIndent)
    }

    private func folderTreeBlock(
        _ folder: SidebarGroup,
        depth: Int,
        projection: SidebarProjection,
        hasTintedAncestor: Bool
    ) -> AnyView {
        let childFolders = projection.foldersByParent[folder.id] ?? []
        let folderTabs = projection.groupedTabs[folder.id] ?? []
        let hasChildren = !childFolders.isEmpty || !folderTabs.isEmpty
        let folderColor = folder.color.flatMap { Color(hex: $0) }
        let isExpanded = !folder.isCollapsed
        let baseAlpha: Double = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.17 : 0.13
        let expandedAlpha: Double = hasTintedAncestor ? min(baseAlpha, 0.07) : baseAlpha
        let nextTintedAncestor = hasTintedAncestor || (isExpanded && folderColor != nil)
        let blockIndent: CGFloat = (!isCompact && depth > 0 && depth <= 6) ? 12 : 0
        let childTabIndent: CGFloat = (!isCompact && depth < 6) ? 12 : 0

        return AnyView(
            VStack(alignment: .leading, spacing: rowGap) {
                folderRow(folder, selected: projection.activeFolderIDs.contains(folder.id), depth: depth, applyContainerIndent: false)
                if isExpanded && hasChildren {
                    VStack(alignment: .leading, spacing: rowGap) {
                        ForEach(childFolders, id: \.id) { child in
                            folderTreeBlock(
                                child,
                                depth: depth + 1,
                                projection: projection,
                                hasTintedAncestor: nextTintedAncestor
                            )
                        }
                        ForEach(folderTabs) { tab in
                            tabRowView(for: tab)
                                .padding(.leading, childTabIndent)
                        }
                    }
                    .clipped()
                    .transition(
                        reduceMotion
                            ? .identity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: -4)),
                                removal: .opacity.combined(with: .offset(y: -4))
                            )
                    )
                }
            }
            .background {
                if isExpanded, let folderColor {
                    RoundedRectangle(cornerRadius: isCompact ? 7.5 : 8, style: .continuous)
                        .fill(folderColor.opacity(expandedAlpha))
                        .padding(.horizontal, isCompact ? 13 : 0)
                        .padding(.vertical, isCompact ? 3 : 0)
                }
            }
            .padding(.leading, blockIndent)
        )
    }

    @ViewBuilder
    private func folderRow(_ folder: SidebarGroup, selected: Bool, depth: Int, applyContainerIndent: Bool = true) -> some View {
        let indent = (applyContainerIndent && !isCompact) ? CGFloat(min(depth, 6)) * 12 : 0
        let targeted = draggingFolderID != folder.id && activeDropZone == .group(folder.id)
        let folderColor = folder.color.flatMap { Color(hex: $0) }
        Group {
            if editingFolderID == folder.id {
                HStack(spacing: 8) {
                    FolderIconView(
                        isOpen: !folder.isCollapsed,
                        folderColor: folderColor,
                        spaceBackground: palette.chrome,
                        dark: palette.dark,
                        size: 13
                    )
                        .frame(width: 16)
                    TextField(tr("Nombre"), text: $folderName)
                        .textFieldStyle(.plain)
                        .focused($folderNameFocused)
                        .onSubmit { finishRenaming(save: true) }
                        .onExitCommand { finishRenaming(save: false) }
                        .task(id: folder.id) {
                            await Task.yield()
                            guard !Task.isCancelled, editingFolderID == folder.id else { return }
                            folderNameFocused = true
                        }
                }
                .padding(.horizontal, 8)
            } else {
                Button {
                    if reduceMotion {
                        onToggleGroup(folder.id)
                    } else {
                        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)) {
                            onToggleGroup(folder.id)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        FolderIconView(
                            isOpen: !folder.isCollapsed,
                            folderColor: folderColor,
                            spaceBackground: palette.chrome,
                            dark: palette.dark,
                            size: isCompact ? railIconSize - 2 : 13
                        )
                        .frame(width: isCompact ? 24 : 16)
                        if !isCompact {
                            Text(folder.name)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: folder.isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, isCompact ? 0 : 8)
                    .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
                    .frame(height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(folder.name)
                .accessibilityValue(folder.isCollapsed ? tr("Contraída") : tr("Expandida"))
                .help(folder.name)
                .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("sidebar"))
                    .onChanged { value in
                        draggingFolderID = folder.id
                        updateFolderDrop(at: value.location, source: folder)
                    }
                    .onEnded { value in
                        updateFolderDrop(at: value.location, source: folder)
                        if case .group(let id) = activeDropZone { onMoveGroup(folder.id, id) }
                        if activeDropZone == .openEnd { onMoveGroup(folder.id, nil) }
                        draggingFolderID = nil
                        activeDropZone = nil
                    })
                .contextMenu {
                    if !isCompact {
                        Button(tr("Renombrar")) { beginRenaming(folder) }
                        Button(tr("Nueva subcarpeta")) { createFolder(parent: folder) }
                    }
                    Menu(tr("Mover a carpeta")) {
                        Button(tr("Nivel principal")) { onMoveGroup(folder.id, nil) }
                        ForEach(state.sidebarGroups.filter { candidate in
                            !state.sidebarGroups.folderPath(to: candidate.id).contains(where: { $0.id == folder.id })
                        }) { destination in
                            Button(folderTitle(destination)) { onMoveGroup(folder.id, destination.id) }
                        }
                    }
                    Menu(tr("Color de carpeta")) {
                        Button {
                            onSetGroupColor(folder.id, nil)
                        } label: {
                            if folder.color == nil {
                                Label(tr("Predeterminado"), systemImage: "checkmark")
                            } else {
                                Text(tr("Predeterminado"))
                            }
                        }
                        Divider()
                        ForEach(SidebarGroup.folderColorPalette, id: \.hex) { item in
                            Button {
                                onSetGroupColor(folder.id, item.hex)
                            } label: {
                                Label {
                                    Text(folder.color?.uppercased() == item.hex.uppercased() ? "✓ \(item.name)" : item.name)
                                } icon: {
                                    Image(nsImage: SidebarFolderSwatch.image(hex: item.hex))
                                }
                            }
                        }
                    }
                    Button(tr("Copiar todos los enlaces")) { onCopyGroupLinks(folder.id) }
                    Divider()
                    Button(tr("Eliminar carpeta o grupo"), role: .destructive) { onDeleteGroup(folder.id) }
                }
            }
        }
        .frame(height: rowHeight)
        .background {
            let closedTint: Color = folder.isCollapsed
                ? (folderColor?.opacity(palette.dark ? 0.10 : 0.08) ?? .clear)
                : .clear
            RoundedRectangle(cornerRadius: isCompact ? 7.5 : 5, style: .continuous)
                .fill(
                    targeted || selected
                        ? palette.control.opacity(targeted ? 0.65 : 0.35)
                        : closedTint
                )
                .padding(.horizontal, isCompact ? 13 : 0)
                .padding(.vertical, isCompact ? 3 : 0)
        }
        .padding(.leading, indent)
        .sidebarDropZone(.group(folder.id), active: isAnyDragActive)
    }

    static func folderColorSwatch(hex: String) -> NSImage {
        SidebarFolderSwatch.image(hex: hex)
    }

    private func folderTitle(_ folder: SidebarGroup) -> String {
        state.sidebarGroups.folderPath(to: folder.id).map(\.name).joined(separator: " / ")
    }

    private func updateFolderDrop(at point: CGPoint, source: SidebarGroup) {
        activeDropZone = nil
        guard eventState.scrollViewFrame.contains(point) else { return }
        if SidebarRendererConfig.appkitOutline, let hit = eventState.outlineDropHitTest?(point, source.id, true) {
            activeDropZone = hit.0
            return
        }
        if let hit = eventState.dropZones.first(where: { item in
            if case .group = item.key { return item.value.contains(point) }
            return false
        }), case .group(let id) = hit.key {
            if !state.sidebarGroups.folderPath(to: id).contains(where: { $0.id == source.id }) {
                activeDropZone = hit.key
            }
        } else if eventState.dropZones[.openEnd].map({ point.y >= $0.minY }) == true {
            activeDropZone = .openEnd
        }
    }

    @ViewBuilder
    private func tabRowView(for tab: TabModel) -> some View {
        let dropEdge: TabDropEdge? = {
            if case .tab(let id, _) = activeDropZone, id == tab.id {
                return activeTabEdge
            }
            return nil
        }()
        TabRowView(
            tab: tab,
            isActive: state.activeTabId == tab.id,
            isCompact: isCompact,
            isFloatingRail: state.chromeLayout == .clearFloatingRail,
            compactDensity: !isCompact && state.compactDensity,
            titleWidth: state.chromeLayout.usesFaviconRail && railExpanded && !isCompact ? expandedWidth : nil,
            railIconSize: railIconSize,
            palette: palette,
            isDraggingSource: draggingTabID == tab.id,
            isDragSessionActive: draggingTabID != nil,
            dropEdge: dropEdge,
            selectionNS: selectionNS,
            reduceMotion: reduceMotion,
            onSelect: { onSelectTab(tab.id) },
            onSetHibernated: { hibernate in
                SidebarHibernationAction(windowID: state.tabDragWindowID, spaceID: tab.spaceId,
                                         tabID: tab.id, hibernate: hibernate).post()
            },
            onPin: { onPinTab(tab.id) },
            onClose: { onCloseTab(tab.id) },
            onDuplicate: { onDuplicate(tab.id) },
            onRename: { state.onRenameTab?(tab.id) },
            onPreview: onPreview,
            onSaveFavorite: { onSaveFavorite(tab.id) },
            groups: !state.privateBrowsing && tab.url != "vertical://settings" ? state.sidebarGroups : [],
            onMoveToGroup: { onMoveToGroup(tab.id, $0) },
            spaces: state.spaces,
            onMoveToSpace: { onMoveToSpace(tab.id, $0) },
            onToggleMute: { onToggleMute(tab.id) },
            onHoverPreview: { rect in
                guard draggingTabID == nil, !state.isCommandBarOpen, !state.addressEditing, !state.isDownloadsPopoverOpen else { return }
                state.onRequestTabHoverPreview?(tab.id, rect)
            },
            onCancelHoverPreview: {
                state.onCancelTabHoverPreview?(tab.id)
            },
            onDragChanged: { location in
                guard !cancelledDrag else { return }
                if draggingTabID == nil {
                    draggingTabID = tab.id
                    dragStartY = location.y
                }
                dragCurrentLocation = location
                updateActiveDropTarget(at: location, draggedTabID: tab.id)
            },
            onDragEnded: { location in
                guard draggingTabID == tab.id, !cancelledDrag else { return }
                updateActiveDropTarget(at: location, draggedTabID: tab.id)
                commitDrop(for: tab.id)
            },
            onDragCancelled: finishDragGesture
        )
        .equatable()
        .id("\(tab.id)-\(tab.isPinned ? "p" : "o")-\(isCompact ? "c" : "e")")
        .sidebarDropZone(.tab(id: tab.id, pinned: tab.isPinned), active: isAnyDragActive)
    }

    private func updateActiveDropTarget(at point: CGPoint, draggedTabID: String) {
        if !state.privateBrowsing, !state.isSplit,
           let frame = eventState.dropZones[.favorites], frame.contains(point), eventState.scrollViewFrame.contains(point) {
            activeDropZone = .favorites
            favoriteInsertion = favoriteIndex(at: point, frame: frame, excluding: nil)
            return
        }
        favoriteInsertion = nil
        for (zone, frame) in eventState.dropZones {
            guard frame.contains(point) else { continue }
            switch zone {
            case .tab(let id, _):
                guard id != draggedTabID else {
                    activeDropZone = nil
                    return
                }
                activeDropZone = zone
                activeTabEdge = point.y >= frame.midY ? .bottom : .top
                return
            case .space, .group, .pinnedSection, .openTop:
                activeDropZone = zone
                return
            case .openEnd, .favorites:
                continue
            }
        }
        if eventState.scrollViewFrame.contains(point), let endFrame = eventState.dropZones[.openEnd], point.y >= endFrame.minY {
            activeDropZone = .openEnd
            return
        }
        if SidebarRendererConfig.appkitSpaces, let spaceID = eventState.spaceDropHitTest?(point) {
            activeDropZone = .space(spaceID)
            return
        }
        if SidebarRendererConfig.appkitOutline, let hit = eventState.outlineDropHitTest?(point, draggedTabID, false) {
            activeDropZone = hit.0
            activeTabEdge = hit.1
            return
        }
        activeDropZone = nil
    }

    private func commitDrop(for draggedID: String) {
        let targetZone = activeDropZone
        let edge = activeTabEdge
        let favoriteTarget = favoriteInsertion.flatMap { favoriteBefore(at: $0, excluding: nil) }
        clearDrag()

        guard let targetZone else { return }
        let payload = SidebarTabDrag(windowID: state.tabDragWindowID, tabID: draggedID)
        let destination: SidebarDrop
        switch targetZone {
        case .tab(let targetID, let pinned):
            destination = .tabs(
                pinned: pinned,
                before: edge == .top ? targetID : nil,
                after: edge == .bottom ? targetID : nil
            )
        case .pinnedSection:
            destination = .tabs(pinned: true, before: nil, after: pinnedAtRoot.last?.id)
        case .openTop:
            destination = .tabs(pinned: false, before: openAtRoot.first?.id, after: nil)
        case .openEnd:
            destination = .tabs(pinned: false, before: nil, after: nil)
        case .favorites:
            destination = .favorite(before: favoriteTarget)
        case .group(let groupID):
            destination = .group(groupID)
        case .space(let spaceID):
            destination = .space(spaceID)
        }
        _ = onDropTab(payload, destination)
    }

    private func favoriteIndex(at point: CGPoint, frame: CGRect, excluding id: String?) -> Int {
        let count = state.favorites.count - (id == nil ? 0 : 1)
        return favoriteMetrics.insertionIndex(at: point, in: frame, itemCount: count,
                                              topInset: state.favorites.isEmpty ? 0 : 4, insertingNewItem: id == nil)
    }

    private func favoriteBefore(at index: Int, excluding id: String?) -> String? {
        let remaining = state.favorites.filter { $0.id != id }
        return remaining.indices.contains(index) ? remaining[index].id : nil
    }

    private func updateFavoriteDrag(_ id: String, _ point: CGPoint) {
        guard !cancelledDrag else { return }
        if draggingFavoriteID != id { draggingFavoriteID = id }
        let nextInsertion: Int?
        if let frame = eventState.dropZones[.favorites], frame.contains(point), eventState.scrollViewFrame.contains(point) {
            nextInsertion = favoriteIndex(at: point, frame: frame, excluding: id)
        } else {
            nextInsertion = nil
        }
        if favoriteInsertion != nextInsertion {
            favoriteInsertion = nextInsertion
        }
    }

    private func finishFavoriteDrag(_ id: String, _ point: CGPoint) {
        guard draggingFavoriteID == id, !cancelledDrag else { return }
        updateFavoriteDrag(id, point)
        let insertion = favoriteInsertion
        clearDrag()
        if let insertion { moveFavorite(id, insertion) }
    }

    private func moveFavorite(_ id: String, _ insertion: Int) {
        let payload = SidebarTabDrag(windowID: state.tabDragWindowID, tabID: id)
        _ = onDropTab(payload, .reorderFavorite(before: favoriteBefore(at: insertion, excluding: id)))
    }

    private func clearDrag() {
        draggingTabID = nil
        draggingFavoriteID = nil
        activeDropZone = nil
        favoriteInsertion = nil
    }

    private func finishDragGesture() {
        cancelledDrag = false
        clearDrag()
    }

    private func removeDragEscapeMonitor() {
        if let dragEscapeMonitor { NSEvent.removeMonitor(dragEscapeMonitor) }
        dragEscapeMonitor = nil
    }

    private func spaceSymbol(_ name: String) -> String? {
        switch name {
        case "Briefcase": return "briefcase"
        case "Sparkles": return "sparkles"
        case "Folder": return "folder"
        case "Home": return "house"
        case "Compass": return "safari"
        case "Code": return "chevron.left.forwardslash.chevron.right"
        case "Terminal": return "terminal"
        case "BookOpen": return "book"
        case "Music": return "music.note"
        case "Heart": return "heart"
        case "Layers": return "square.stack"
        case "Globe": return "globe"
        default: return nil
        }
    }

    private var insertionMark: some View {
        Capsule().fill(palette.accent).frame(height: 2).allowsHitTesting(false)
    }

    private func openTabsHeader(hasOpenTabs: Bool) -> some View {
        HStack {
            Text(tr("ABIERTAS")).font(.system(size: 10, weight: .semibold)).tracking(0.6)
            Spacer()
            if hasOpenTabs {
                Button(tr("Limpiar"), action: onClearTabs)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .buttonStyle(.plain)
                    .help(tr("Limpiar pestañas no fijadas de este Espacio"))
            }
        }
        .foregroundStyle(palette.muted)
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 5)
    }

    private var newTab: some View {
        let isFloatingRail = state.chromeLayout == .clearFloatingRail
        return Button(action: onNewTab) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: isCompact ? 16 : 14))
                    .frame(width: 24)
                if !isCompact {
                    Text(tr("Nueva Pestaña")).font(.system(size: 12, weight: .medium))
                }
            }
            .padding(.leading, isCompact ? 0 : (isFloatingRail ? 13 : 8))
            .frame(maxWidth: .infinity, minHeight: state.compactDensity ? 28 : 32, alignment: isCompact ? .center : .leading)
            .frame(width: isCompact ? (isFloatingRail ? 38 : 52) : nil)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(palette.surface.opacity(0.4))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.dark ? palette.border.opacity(0.5) : Color(hex: "#E5E7EB")!))
                    .padding(.horizontal, isFloatingRail && !isCompact ? 7 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.secondary)
        .accessibilityLabel(tr("Nueva pestaña"))
        .help(tr("Nueva pestaña (%@)", BrowserShortcut.newTab.binding(in: state.shortcutOverrides).uppercased()))
        .contextMenu {
            if !state.privateBrowsing {
                Button(tr("Crear grupo…")) { createFolder(kind: "group") }
                Button(tr("Crear carpeta…")) { createFolder() }
                Divider()
                Button(tr("Group Tabs by Domain")) { state.onAutoGroupTabs?() }
                Button(tr("Open Tab Archive")) { state.onOpenTabArchive?() }
            }
        }
    }

    @ViewBuilder
    private func appKitOutlineTree(projection: SidebarProjection) -> some View {
        let isFloatingRail = state.chromeLayout == .clearFloatingRail
        let railW = isCompact ? compactWidth : expandedWidth
        let containerW = max(1, railW - 16)
        let titleW: CGFloat? = (state.chromeLayout.usesFaviconRail && railExpanded && !isCompact) ? expandedWidth : nil
        let snapshot = AppKitSidebarSnapshot(
            spaceID: state.activeSpaceId,
            spaceTransitionDirection: state.spaceTransitionDirection,
            palette: palette,
            isCompact: isCompact,
            isFloatingRail: isFloatingRail,
            compactDensity: !isCompact && state.compactDensity,
            titleWidth: titleW,
            railIconSize: railIconSize,
            rowHeight: rowHeight,
            rowGap: rowGap,
            containerWidth: containerW,
            privateBrowsing: state.privateBrowsing,
            isSplit: state.isSplit,
            usesSiteBadgeColor: state.usesSiteBadgeColor,
            faviconBackground: faviconBackground,
            reduceMotion: reduceMotion,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
            pinnedExpanded: pinnedExpanded,
            newTabTooltip: tr("Nueva pestaña (%@)", BrowserShortcut.newTab.binding(in: state.shortcutOverrides).uppercased()),
            activeTabID: state.activeTabId,
            tabDragWindowID: state.tabDragWindowID,
            spaces: state.spaces,
            groups: state.sidebarGroups,
            projection: projection,
            editingFolderID: editingFolderID,
            editingFolderText: folderName,
            activeDropZone: activeDropZone,
            activeTabEdge: activeTabEdge,
            draggingTabID: draggingTabID,
            draggingFolderID: draggingFolderID,
            scrollViewFrameInSidebar: eventState.scrollViewFrame
        )
        let callbacks = AppKitSidebarOutlineCallbacks(
            onSelectTab: onSelectTab,
            onCloseTab: onCloseTab,
            onPinTab: onPinTab,
            onNewTab: onNewTab,
            onClearTabs: onClearTabs,
            onDuplicate: onDuplicate,
            onRenameTab: { state.onRenameTab?($0) },
            onAutoGroupTabs: { state.onAutoGroupTabs?() },
            onOpenTabArchive: { state.onOpenTabArchive?() },
            onPreview: onPreview,
            onSaveFavorite: onSaveFavorite,
            onToggleMute: onToggleMute,
            onMoveToGroup: onMoveToGroup,
            onMoveToSpace: onMoveToSpace,
            onToggleGroup: onToggleGroup,
            onCreateGroup: onCreateGroup,
            onRenameGroup: onRenameGroup,
            onDeleteGroup: onDeleteGroup,
            onCopyGroupLinks: onCopyGroupLinks,
            onMoveGroup: onMoveGroup,
            onSetGroupColor: onSetGroupColor,
            onDropTab: onDropTab,
            onRequestHoverPreview: { tabID, rect in
                guard draggingTabID == nil, !state.isCommandBarOpen, !state.addressEditing, !state.isDownloadsPopoverOpen else { return }
                state.onRequestTabHoverPreview?(tabID, rect)
            },
            onCancelHoverPreview: { tabID in
                state.onCancelTabHoverPreview?(tabID)
            },
            onTogglePinnedExpanded: { pinnedExpanded.toggle() },
            onBeginRenaming: { folder in beginRenaming(folder) },
            onFinishRenaming: { id, text, save in
                if save { folderName = text }
                finishRenaming(save: save && editingFolderID == id)
            },
            onSidebarDragChanged: { tabID, location in
                guard !cancelledDrag, let tabID else { return }
                if draggingTabID == nil {
                    draggingTabID = tabID
                    dragStartY = location.y
                }
                dragCurrentLocation = location
                updateActiveDropTarget(at: location, draggedTabID: tabID)
            },
            onSidebarDragEnded: { tabID in
                guard draggingTabID == tabID, !cancelledDrag else { return }
                updateActiveDropTarget(at: dragCurrentLocation, draggedTabID: tabID)
                commitDrop(for: tabID)
            },
            onSidebarDragCancelled: { finishDragGesture() },
            onSidebarDropZoneUpdate: { zone, edge in
                activeDropZone = zone
                activeTabEdge = edge
            },
            onSidebarFolderDragChanged: { folderID, location in
                guard let folderID, let folder = state.sidebarGroups.first(where: { $0.id == folderID }) else { return }
                draggingFolderID = folderID
                updateFolderDrop(at: location, source: folder)
            },
            onSidebarFolderDragEnded: { folder, location in
                updateFolderDrop(at: location, source: folder)
                if case .group(let id) = activeDropZone { onMoveGroup(folder.id, id) }
                if activeDropZone == .openEnd { onMoveGroup(folder.id, nil) }
                draggingFolderID = nil
                activeDropZone = nil
            }
        )
        AppKitSidebarTreeRepresentable(
            snapshot: snapshot,
            callbacks: callbacks,
            scrollViewFrameProvider: { [eventState] in eventState.scrollViewFrame },
            bindDropHitTester: { hitTester in
                eventState.outlineDropHitTest = hitTester
            }
        )
        .equatable()
    }

    @ViewBuilder
    private func appKitFavoritesView(projection: SidebarProjection) -> some View {
        let metrics = favoriteMetrics
        let snapshot = AppKitFavoritesSnapshot(
            favorites: state.favorites,
            windowID: state.tabDragWindowID,
            width: metrics.width,
            compact: metrics.compact,
            columns: metrics.columns,
            tileWidth: metrics.tileWidth,
            tileHeight: metrics.tileHeight,
            gap: metrics.gap,
            gridWidth: metrics.gridWidth,
            faviconSize: metrics.faviconSize(railIconSize: railIconSize),
            activeTabFavoriteURL: projection.activeFavoriteURL,
            loadedFavoriteURLs: projection.loadedFavoriteURLs,
            palette: palette,
            isDropTargeted: activeDropZone == .favorites,
            preview: favoritePreview,
            insertion: favoriteInsertion,
            canReorder: !state.privateBrowsing && !state.isSplit,
            usesSiteBadgeColor: state.usesSiteBadgeColor,
            faviconBackground: faviconBackground,
            reduceMotion: reduceMotion,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            scrollViewFrameInSidebar: eventState.scrollViewFrame
        )
        let callbacks = AppKitFavoritesCallbacks(
            onSelectFavorite: onFavorite,
            onPreview: onPreview,
            onRemoveFavorite: onRemoveFavorite,
            onToggleMute: onToggleMute,
            onDragChanged: updateFavoriteDrag,
            onDragEnded: finishFavoriteDrag,
            onDragCancelled: finishDragGesture,
            onMoveFavorite: moveFavorite
        )
        AppKitFavoritesRepresentable(
            snapshot: snapshot,
            callbacks: callbacks,
            scrollViewFrameProvider: { [eventState] in eventState.scrollViewFrame }
        )
            .equatable()
    }

    @ViewBuilder
    private func appKitSpacesView() -> some View {
        let dropTarget: String? = {
            if case .space(let id) = activeDropZone { return id }
            return nil
        }()
        let origin = CGPoint(
            x: eventState.scrollViewGlobalFrame.minX - eventState.scrollViewFrame.minX,
            y: eventState.scrollViewGlobalFrame.minY - eventState.scrollViewFrame.minY
        )
        let snapshot = AppKitSpacesSnapshot(
            spaces: state.spaces,
            activeSpaceId: state.activeSpaceId,
            isCompact: isCompact,
            palette: palette,
            dropTargetSpaceId: dropTarget,
            privateBrowsing: state.privateBrowsing,
            reduceMotion: reduceMotion,
            containerWidth: isCompact ? compactWidth : expandedWidth,
            sidebarGlobalOrigin: origin
        )
        let callbacks = AppKitSpacesCallbacks(
            onSelectSpace: onSelectSpace,
            onEditSpaces: onEditSpaces,
            onNewTab: onNewTab,
            onNewFolder: { createFolder() },
            onCreateSpace: onCreateSpace
        )
        AppKitSpacesRepresentable(
            snapshot: snapshot,
            callbacks: callbacks,
            bindDropHitTester: { hitTester in
                eventState.spaceDropHitTest = hitTester
            }
        )
        .equatable()
    }
}

enum SidebarFolderSwatch {
    static func image(hex: String) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            let nsColor = DialColor(hex: hex).map { NSColor($0.color) } ?? NSColor.controlAccentColor
            nsColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

private struct TabRowView: View, Equatable {
    static func == (lhs: TabRowView, rhs: TabRowView) -> Bool {
        lhs.tab == rhs.tab
            && lhs.isActive == rhs.isActive
            && lhs.isCompact == rhs.isCompact
            && lhs.isFloatingRail == rhs.isFloatingRail
            && lhs.compactDensity == rhs.compactDensity
            && lhs.titleWidth == rhs.titleWidth
            && lhs.railIconSize == rhs.railIconSize
            && lhs.palette == rhs.palette
            && lhs.isDraggingSource == rhs.isDraggingSource
            && lhs.isDragSessionActive == rhs.isDragSessionActive
            && lhs.dropEdge == rhs.dropEdge
            && lhs.reduceMotion == rhs.reduceMotion
            && lhs.groups == rhs.groups
            && lhs.spaces == rhs.spaces
    }
    let tab: TabModel
    let isActive: Bool
    let isCompact: Bool
    var isFloatingRail: Bool = false
    let compactDensity: Bool
    let titleWidth: CGFloat?
    let railIconSize: CGFloat
    let palette: ChromePalette
    let isDraggingSource: Bool
    let isDragSessionActive: Bool
    let dropEdge: TabDropEdge?
    let selectionNS: Namespace.ID
    let reduceMotion: Bool
    let onSelect: () -> Void
    let onSetHibernated: (Bool) -> Void
    let onPin: () -> Void
    let onClose: () -> Void
    let onDuplicate: () -> Void
    let onRename: () -> Void
    let onPreview: (String, Bool) -> Void
    let onSaveFavorite: () -> Void
    let groups: [SidebarGroup]
    let onMoveToGroup: (String?) -> Void
    let spaces: [SpaceModel]
    let onMoveToSpace: (String) -> Void
    let onToggleMute: () -> Void
    var onHoverPreview: (CGRect) -> Void = { _ in }
    var onCancelHoverPreview: () -> Void = {}
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: (CGPoint) -> Void
    let onDragCancelled: () -> Void

    @GestureState private var dragging = false

    @State private var hover = false
private final class RowFrameBox {
    var rect: CGRect = .zero
}

    @State private var rowFrameBox = RowFrameBox()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var titleSize: CGFloat {
        let standard: CGFloat = compactDensity ? 13 : 14
        guard let titleWidth, !dynamicTypeSize.isAccessibilitySize else { return standard }
        let minimum = FavoriteGridMetrics.hoverWidth(for: 2)
        let reduction = min(1, max(0, (minimum + 40 - titleWidth) / 40))
        return standard - reduction
    }

    private var rowHeight: CGFloat { compactDensity ? 30 : 36 }
    private var title: String { tab.title.isEmpty ? tr("Nueva pestaña") : tab.title }

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 10) {
                Group {
                    if tab.isLoading && tab.url != "vertical://newtab" {
                        ProgressView().controlSize(.small)
                    } else {
                        FaviconImageView(faviconString: tab.favicon, url: tab.url,
                                         size: isCompact ? railIconSize : 16, isDiscarded: tab.isDiscarded)
                    }
                }
                .frame(width: 24, height: 24)
                .overlay(alignment: .topTrailing) {
                    if isCompact, let badge = tab.badge {
                        let badgeView = TabBadgeView(badge: badge, url: tab.url)
                        badgeView.offset(badgeView.iconOffset)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isCompact && (tab.hasAudioPlaying || tab.isMuted) {
                        AudioBadgeButton(url: tab.url, isMuted: tab.isMuted, onToggleMute: onToggleMute)
                            .offset(x: 4, y: 4)
                    }
                }
                if !isCompact {
                    Text(title)
                        .font(.system(size: titleSize, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(tab.isDiscarded ? palette.muted : isActive || hover ? palette.text : palette.secondary)
                        .opacity(tab.isDiscarded ? 0.75 : 1)
                    if let badge = tab.badge {
                        TabBadgeView(badge: badge, url: tab.url)
                    }
                }
            }
            .padding(.leading, isCompact ? 0 : (isFloatingRail ? 13 : 8))
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: isCompact ? .center : .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named("sidebar"))
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in onDragChanged(value.location) }
                    .onEnded { value in onDragEnded(value.location) }
            )
            .onChange(of: dragging) { _, active in
                if !active { onDragCancelled() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onSelect)
            .accessibilityActions {
                if isCompact && (tab.hasAudioPlaying || tab.isMuted) {
                    Button(tab.isMuted ? tr("Activar sonido") : tr("Silenciar pestaña"), action: onToggleMute)
                }
            }
            .help(title)

            if !isCompact {
                if tab.isDiscarded && !hover {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .accessibilityHidden(true)
                }
                if tab.hasAudioPlaying || tab.isMuted {
                    AudioBadgeButton(url: tab.url, isMuted: tab.isMuted, compact: false, onToggleMute: onToggleMute)
                }
                PinTabButton(isPinned: tab.isPinned, action: onPin)
                    .opacity(hover ? 1 : 0).allowsHitTesting(hover).accessibilityHidden(!hover)
                ChromeButton(label: tr("Cerrar pestaña"), icon: "xmark", size: 20, glyphSize: 12, action: onClose)
                    .opacity(hover ? 1 : 0).allowsHitTesting(hover).accessibilityHidden(!hover)
                    .padding(.trailing, isFloatingRail ? 12 : 4)
            }
        }
        .background {
            let compactCorner: CGFloat = isCompact ? 7.5 : 8
            let shadowRadius: CGFloat = isFloatingRail ? 1.5 : 3
            let shadowY: CGFloat = isFloatingRail ? 1 : 2
            Group {
                if isActive {
                    if !isCompact && !reduceMotion && !isDragSessionActive {
                        RoundedRectangle(cornerRadius: compactCorner)
                            .fill(palette.selection)
                            .overlay(RoundedRectangle(cornerRadius: compactCorner).strokeBorder(palette.selectionBorder))
                            .shadow(color: .black.opacity(isFloatingRail ? 0.12 : 0.15), radius: shadowRadius, y: shadowY)
                            .matchedGeometryEffect(id: "activeTabIndicator", in: selectionNS)
                    } else {
                        RoundedRectangle(cornerRadius: compactCorner)
                            .fill(palette.selection)
                            .overlay(RoundedRectangle(cornerRadius: compactCorner).strokeBorder(palette.selectionBorder))
                            .shadow(color: .black.opacity(isFloatingRail ? 0.12 : 0.15), radius: shadowRadius, y: shadowY)
                    }
                } else if hover && !isDragSessionActive {
                    LiquidGlassHoverSurface(
                        palette: palette,
                        cornerRadius: compactCorner,
                        isHovered: true,
                        isActive: false,
                        reduceTransparency: reduceTransparency
                    )
                }
            }
            .padding(.horizontal, isFloatingRail ? (isCompact ? 15 : 7) : (isCompact ? 13 : 0))
            .padding(.vertical, isCompact ? 3 : 0)
            if hover {
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            let f = geo.frame(in: .global)
                            rowFrameBox.rect = f
                            if !isDragSessionActive { onHoverPreview(f) }
                        }
                        .onChange(of: geo.frame(in: .global)) { _, f in rowFrameBox.rect = f }
                }
            }
        }
        .scaleEffect(isCompact && hover && !reduceMotion && !isDragSessionActive ? 1.05 : 1.0)
        .opacity(isDraggingSource ? 0.38 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isActive)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.70), value: hover)
        .onHover { isHovering in
            hover = isHovering
            if isHovering && !isDragSessionActive {
                if rowFrameBox.rect != .zero {
                    onHoverPreview(rowFrameBox.rect)
                }
            } else {
                onCancelHoverPreview()
            }
        }
        .onChange(of: isDragSessionActive) { _, active in
            if active { onCancelHoverPreview() }
        }
        .overlay(alignment: dropEdge == .bottom ? .bottom : .top) {
            if dropEdge != nil {
                Capsule().fill(palette.accent).frame(height: 2).allowsHitTesting(false)
            }
        }
        .contextMenu {
            if let url = URL(string: tab.url), ["http", "https"].contains(url.scheme ?? "") {
                Button(tr("Rename Tab…"), action: onRename)
                Button(tr("Abrir en Glance")) { onPreview(tab.url, false) }
                Button(tr("Abrir en Float")) { onPreview(tab.url, true) }
            }
            Button(tr("Duplicar pestaña"), action: onDuplicate)
            Button(tab.isPinned ? tr("Desfijar pestaña") : tr("Fijar pestaña"), action: onPin)
            if tab.hasAudioPlaying || tab.isMuted {
                Button(tab.isMuted ? tr("Activar sonido de la pestaña") : tr("Silenciar pestaña"), action: onToggleMute)
            }
            if ![ "vertical://newtab", "vertical://settings", "vertical://cards" ].contains(tab.url) {
                if tab.isDiscarded {
                    Button(tr("Wake Tab")) {
                        onSetHibernated(false)
                    }
                } else {
                    Button(tr("Hibernar pestaña")) {
                        onSetHibernated(true)
                    }
                }
            }
            if !groups.isEmpty {
                Menu(tr("Mover a carpeta o grupo")) {
                    ForEach(groups.filter { $0.id != tab.groupID }) { group in
                        Button(groups.folderPath(to: group.id).map(\.name).joined(separator: " / ")) { onMoveToGroup(group.id) }
                    }
                    if tab.groupID != nil {
                        Button(tr("Sacar de la carpeta o grupo")) { onMoveToGroup(nil) }
                    }
                }
            }
            if spaces.count > 1 {
                Menu(tr("Mover a Espacio")) {
                    ForEach(spaces.filter { $0.id != tab.spaceId }) { space in
                        Button(space.name) { onMoveToSpace(space.id) }
                    }
                }
            }
            Button(tr("Añadir a favoritos"), action: onSaveFavorite)
            Button(tr("Cerrar pestaña"), action: onClose)
        }
    }
}

private struct LiquidGlassHoverSurface: View {
    let palette: ChromePalette
    let cornerRadius: CGFloat
    let isHovered: Bool
    let isActive: Bool
    let reduceTransparency: Bool
    var baseFill: Color = .clear
    var baseBorder: Color = .clear
    var allowsGlass = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *), allowsGlass, !reduceTransparency, isHovered || isActive {
            shape
                .fill(isActive ? palette.selection.opacity(0.45) : .clear)
                .glassEffect(
                    (isActive ? Glass.regular.tint(palette.accent.opacity(0.18)) : Glass.regular).interactive(),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        isActive
                            ? palette.selectionBorder
                            : Color.white.opacity(palette.dark ? 0.24 : 0.65),
                        lineWidth: isActive ? 1 : 0.75
                    )
                }
        } else {
            let fillColor: Color = {
                if isActive {
                    return palette.selection
                }
                if isHovered {
                    if reduceTransparency { return palette.control }
                    return palette.dark ? Color.white.opacity(0.11) : Color.white.opacity(0.72)
                }
                return baseFill
            }()

            shape
                .fill(fillColor)
                .overlay {
                    if isActive {
                        shape.strokeBorder(palette.selectionBorder, lineWidth: 1)
                    } else if isHovered && !reduceTransparency {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(palette.dark ? 0.24 : 0.80),
                                    Color.white.opacity(palette.dark ? 0.06 : 0.22)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.85
                        )
                    } else if baseBorder != .clear {
                        shape.strokeBorder(baseBorder, lineWidth: 1)
                    }
                }
                .shadow(color: isActive ? .black.opacity(0.14) : (isHovered && !reduceTransparency ? .black.opacity(palette.dark ? 0.16 : 0.06) : .clear),
                        radius: isActive ? 3 : 2.5, y: isActive ? 2 : 1)
        }
    }
}

private struct FavoriteTileView: View, Equatable {
    static func == (lhs: FavoriteTileView, rhs: FavoriteTileView) -> Bool {
        lhs.favorite == rhs.favorite
            && lhs.isCompact == rhs.isCompact
            && lhs.faviconSize == rhs.faviconSize
            && lhs.height == rhs.height
            && lhs.active == rhs.active
            && lhs.isLoadedTab == rhs.isLoadedTab
            && lhs.palette == rhs.palette
            && lhs.canReorder == rhs.canReorder
            && (lhs.onMoveEarlier != nil) == (rhs.onMoveEarlier != nil)
            && (lhs.onMoveLater != nil) == (rhs.onMoveLater != nil)
    }

    let favorite: TabModel
    let windowID: UUID
    let isCompact: Bool
    let faviconSize: CGFloat
    let height: CGFloat
    let active: Bool
    let isLoadedTab: Bool
    let palette: ChromePalette
    let onSelect: () -> Void
    let onPreview: (String, Bool) -> Void
    let onRemoveFavorite: (String) -> Void
    let onToggleMute: (String) -> Void
    let canReorder: Bool
    let onMoveEarlier: (() -> Void)?
    let onMoveLater: (() -> Void)?
    let onDragChanged: (String, CGPoint) -> Void
    let onDragEnded: (String, CGPoint) -> Void
    let onDragCancelled: () -> Void

    @GestureState private var dragging = false

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                FaviconImageView(faviconString: favorite.favicon, url: favorite.url, size: faviconSize,
                                 isDiscarded: favorite.isDiscarded, fallbackSize: isCompact ? 16 : 15)
                    .frame(width: 24, height: 24)
                    .overlay(alignment: .topTrailing) {
                        if let badge = favorite.badge {
                            let badgeView = TabBadgeView(badge: badge, url: favorite.url)
                            badgeView.offset(badgeView.iconOffset)
                        }
                    }
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? max(36, faviconSize + 16) : height)
            .background {
                let glassWidth = faviconSize + 14
                let glassRadius = max(6, (faviconSize / 21.0) * 8.0)
                LiquidGlassHoverSurface(
                    palette: palette,
                    cornerRadius: isCompact ? glassRadius : 9,
                    isHovered: isHovered,
                    isActive: active,
                    reduceTransparency: reduceTransparency,
                    baseFill: isCompact ? .clear : palette.surface,
                    baseBorder: !isCompact ? palette.border : .clear,
                    allowsGlass: false
                )
                .frame(width: isCompact ? glassWidth : nil, height: isCompact ? glassWidth : nil)
                .padding(.vertical, isCompact ? 3 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassInteractiveButtonStyle(isHovered: isHovered, hoverScale: isCompact ? 1.06 : 1.02))
        .simultaneousGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("sidebar"))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { onDragChanged(favorite.id, $0.location) }
                .onEnded { onDragEnded(favorite.id, $0.location) },
            including: canReorder ? .all : .none
        )
        .overlay {
            if let tabID = favorite.audioTabID, favorite.hasAudioPlaying || favorite.isMuted {
                AudioBadgeButton(url: favorite.url, isMuted: favorite.isMuted, hitSize: 22) {
                    onToggleMute(tabID)
                }
                .offset(x: 12, y: 12)
            }
        }
        .onChange(of: dragging) { _, active in
            if !active { onDragCancelled() }
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: isHovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: active)
        .accessibilityLabel(favorite.title)
        .help(favorite.title)
        .accessibilityActions { reorderActions }
        .contextMenu {
            reorderActions
            Button(tr("Abrir en Glance")) { onPreview(favorite.url, false) }
            Button(tr("Abrir en Float")) { onPreview(favorite.url, true) }
            if let tabID = favorite.audioTabID, favorite.isDiscarded || isLoadedTab {
                Button(tr(favorite.isDiscarded ? "Wake Tab" : "Hibernar pestaña")) {
                    SidebarHibernationAction(windowID: windowID, spaceID: favorite.spaceId,
                                             tabID: tabID, hibernate: !favorite.isDiscarded).post()
                }
            }
            Button(tr("Quitar de favoritos")) { onRemoveFavorite(favorite.id) }
        }
    }

    @ViewBuilder private var reorderActions: some View {
        if let onMoveEarlier { Button(tr("Mover favorito antes"), action: onMoveEarlier) }
        if let onMoveLater { Button(tr("Mover favorito después"), action: onMoveLater) }
    }
}

private struct FavoritesView: View, Equatable {
    static func == (lhs: FavoritesView, rhs: FavoritesView) -> Bool {
        lhs.favorites == rhs.favorites
            && lhs.metrics.width == rhs.metrics.width
            && lhs.metrics.compact == rhs.metrics.compact
            && lhs.metrics.columns == rhs.metrics.columns
            && lhs.metrics.tileHeight == rhs.metrics.tileHeight
            && lhs.metrics.gap == rhs.metrics.gap
            && lhs.railIconSize == rhs.railIconSize
            && lhs.activeTabFavoriteURL == rhs.activeTabFavoriteURL
            && lhs.loadedFavoriteURLs == rhs.loadedFavoriteURLs
            && lhs.palette == rhs.palette
            && lhs.isDropTargeted == rhs.isDropTargeted
            && lhs.preview == rhs.preview
            && lhs.insertion == rhs.insertion
            && lhs.canReorder == rhs.canReorder
    }
    let favorites: [TabModel]
    let windowID: UUID
    let metrics: FavoriteGridMetrics
    let railIconSize: CGFloat
    let activeTabFavoriteURL: String?
    let loadedFavoriteURLs: Set<String>
    let palette: ChromePalette
    let isDropTargeted: Bool
    let preview: TabModel?
    let insertion: Int?
    let canReorder: Bool
    let onSelectFavorite: (String) -> Void
    let onPreview: (String, Bool) -> Void
    let onRemoveFavorite: (String) -> Void
    let onToggleMute: (String) -> Void
    let onDragChanged: (String, CGPoint) -> Void
    let onDragEnded: (String, CGPoint) -> Void
    let onDragCancelled: () -> Void
    let onMoveFavorite: (String, Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var arrangedFavorites: [TabModel] {
        guard let preview, let insertion else { return favorites }
        var arranged = favorites.filter { $0.id != preview.id }
        arranged.insert(preview, at: min(insertion, arranged.endIndex))
        return arranged
    }

    var body: some View {
        #if VERTICAL_ISOLATED_BUILD
        let _ = { QASidebarDragStats.favoritesBodyCount += 1 }()
        #endif
        let columns = Array(repeating: GridItem(.fixed(metrics.tileWidth), spacing: metrics.gap),
                            count: metrics.columns)
        let indicesByID = (canReorder && preview == nil)
            ? Dictionary(favorites.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            : [:]
        let activeURL = activeTabFavoriteURL?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return LazyVGrid(columns: columns, spacing: metrics.gap) {
            ForEach(arrangedFavorites) { favorite in
                let index = indicesByID[favorite.id]
                let normalizedURL = favorite.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let gap = favorite.id == preview?.id
                FavoriteTileView(
                    favorite: favorite,
                    windowID: windowID,
                    isCompact: metrics.compact,
                    faviconSize: metrics.faviconSize(railIconSize: railIconSize),
                    height: metrics.tileHeight,
                    active: activeURL == normalizedURL,
                    isLoadedTab: loadedFavoriteURLs.contains(favorite.url) || loadedFavoriteURLs.contains(normalizedURL),
                    palette: palette,
                    onSelect: { if !gap { onSelectFavorite(favorite.url) } },
                    onPreview: onPreview,
                    onRemoveFavorite: onRemoveFavorite,
                    onToggleMute: onToggleMute,
                    canReorder: canReorder,
                    onMoveEarlier: index.flatMap { i in i > 0 ? { onMoveFavorite(favorite.id, i - 1) } : nil },
                    onMoveLater: index.flatMap { i in i + 1 < favorites.count ? { onMoveFavorite(favorite.id, i + 1) } : nil },
                    onDragChanged: onDragChanged,
                    onDragEnded: onDragEnded,
                    onDragCancelled: onDragCancelled
                )
                .equatable()
                .opacity(gap ? 0.17 : 1)
                .overlay {
                    if gap {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(palette.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityHidden(gap)
            }
        }
        .frame(width: metrics.gridWidth)
        .padding(.horizontal, FavoriteGridMetrics.inset)
        .frame(width: metrics.width, alignment: .center)
        .padding(.vertical, favorites.isEmpty ? 0 : 4)
        .frame(minHeight: favorites.isEmpty ? (isDropTargeted ? 26 : 16) : 0)
        .overlay {
            if isDropTargeted && preview == nil {
                RoundedRectangle(cornerRadius: 7).strokeBorder(palette.accent, style: StrokeStyle(lineWidth: 1, dash: [4]))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82), value: insertion)
    }
}

private struct SpacesView<CreationMenu: View>: View {
    let spaces: [SpaceModel]
    let activeSpaceId: String
    let isCompact: Bool
    let palette: ChromePalette
    let dropTargetSpaceId: String?
    let selectionNS: Namespace.ID
    let reduceMotion: Bool
    let onSelectSpace: (String) -> Void
    let onEditSpaces: () -> Void
    @ViewBuilder let creationMenu: () -> CreationMenu

    var body: some View {
        HStack(spacing: 8) {
            if !isCompact {
                Color.clear.frame(width: 28, height: 28).accessibilityHidden(true)
            }
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LiquidGlassGroup(spacing: 4) {
                            HStack(spacing: 0) {
                                ForEach(spaces) { space in
                                    spaceDot(space).id(space.id)
                                }
                            }
                        }
                        .padding(.horizontal, 2)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(activeSpaceId, anchor: .center) }
                    .onChange(of: activeSpaceId) { proxy.scrollTo(activeSpaceId, anchor: .center) }
                }
            }
            if !isCompact { creationMenu() }
        }
        .padding(.horizontal, isCompact ? 2 : 12)
        .frame(height: 38)
    }

    private func spaceDot(_ space: SpaceModel) -> some View {
        let active = activeSpaceId == space.id
        let diameter: CGFloat = active ? 7 : 6
        return Button { onSelectSpace(space.id) } label: {
            Circle().fill(space.swiftUIColor)
                .frame(width: diameter, height: diameter)
                .opacity(active ? 1 : 0.55)
                .overlay {
                    if active {
                        if !isCompact && !reduceMotion {
                            Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1.5).padding(-2)
                                .matchedGeometryEffect(id: "activeSpaceRing", in: selectionNS)
                        } else {
                            Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1.5).padding(-2)
                        }
                    }
                }
                .frame(width: isCompact ? 14 : 22, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassInteractiveButtonStyle())
        .accessibilityLabel(space.name)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(space.name)
        .contextMenu { Button(tr("Personalizar espacio"), action: onEditSpaces) }
        .overlay {
            if dropTargetSpaceId == space.id {
                RoundedRectangle(cornerRadius: 6).strokeBorder(palette.accent).allowsHitTesting(false)
            }
        }
        .sidebarDropZone(.space(space.id))
    }
}

@available(macOS 26.0, *)
public struct NativeGlassBackdrop: NSViewRepresentable {
    var style: NSGlassEffectView.Style

    public init(style: NSGlassEffectView.Style = .clear) {
        self.style = style
    }

    public func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = style
        return view
    }

    public func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        if nsView.style != style { nsView.style = style }
    }
}

public struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .sidebar, blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

public struct ChromeBackdropView: View {
    var state: BrowserState
    let palette: ChromePalette
    var overlaysPage = false
    var tintSize: CGSize?
    var tintTop: CGFloat = 0
    var tintLeading = true
    var railExpansion: Double = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var gradientColors: [Color] {
        let parsed = state.chromeGradientStops.compactMap { Color(hex: $0) }
        if parsed.isEmpty { return [state.chromeAccent] }
        return parsed
    }

    private var transparency: Double {
        guard !reduceTransparency, !palette.isPureSurface else { return 0 }
        let base = state.chromeBackdropTranslucency
        return base + (max(base, 0.78) - base) * railExpansion
    }

    private var tintOpacity: Double {
        guard !palette.isPureSurface else { return 0 }
        let intensity = max(0, min(0.46, state.chromeIntensity * 0.44))
        return intensity * (0.72 - 0.22 * transparency)
    }

    public var body: some View {
        ZStack {
            if overlaysPage && transparency > 0 {
                if #available(macOS 26.0, *) {
                    NativeGlassBackdrop(style: transparency >= 0.80 ? .clear : .regular)
                } else {
                    VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow)
                }
            }
            if let tintSize {
                GeometryReader { geometry in
                    tint
                        .frame(width: tintSize.width, height: tintSize.height)
                        .position(x: tintLeading ? tintSize.width / 2 : geometry.size.width - tintSize.width / 2,
                                  y: tintSize.height / 2 - tintTop)
                }
                .clipped()
                .allowsHitTesting(false)
            } else {
                tint
            }
        }
    }

    private var tint: some View {
        ZStack {
            palette.chrome.opacity(max(0, 1 - transparency))
            if !palette.isPureSurface {
                gradientLayer.opacity(tintOpacity)
                if state.chromeGrainAmount > 0 {
                    StaticGrainOverlay().opacity(state.chromeGrainAmount * 0.16)
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var gradientLayer: some View {
        let colors = gradientColors
        if colors.count == 1 {
            colors[0]
        } else if state.chromeGradientPositions.count == colors.count
                    && state.chromeGradientVerticalPositions.count == colors.count {
            SpatialThemeGradient(colors: colors, points: zip(state.chromeGradientPositions,
                state.chromeGradientVerticalPositions).map { UnitPoint(x: $0, y: $1) })
        } else if state.chromeGradientDirection == "radial" {
            RadialGradient(gradient: gradient(colors), center: .topLeading, startRadius: 10, endRadius: 520)
        } else {
            let (start, end): (UnitPoint, UnitPoint) = {
                switch state.chromeGradientDirection {
                case "leftToRight": return (.leading, .trailing)
                case "diagonal": return (.topLeading, .bottomTrailing)
                default: return (.top, .bottom)
                }
            }()
            LinearGradient(gradient: gradient(colors), startPoint: start, endPoint: end)
        }
    }
    private func gradient(_ colors: [Color]) -> Gradient {
        let positions = state.chromeGradientPositions
        guard positions.count == colors.count else { return Gradient(colors: colors) }
        return Gradient(stops: zip(colors, positions).map { .init(color: $0, location: $1) }
            .sorted { $0.location < $1.location })
    }

}

private struct StaticGrainOverlay: View {
    @Environment(\.displayScale) private var scale

    private static let tile: CGImage? = {
        let side = 512
        var seed: UInt64 = 0xBE8A6B63E97A2491
        func sample() -> Int {
            seed &+= 0x9E3779B97F4A7C15
            var mixed = seed
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58476D1CE4E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D049BB133111EB
            return Int((mixed ^ (mixed >> 31)) >> 56)
        }

        // Sum independent samples to soften the tails without introducing a pixel grid.
        let pixels = (0..<(side * side)).map { _ in UInt8((sample() + sample() + 1) / 2) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let grayscale = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: side, space: grayscale, bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    var body: some View {
        if let tile = Self.tile {
            Rectangle().fill(ImagePaint(image: Image(decorative: tile, scale: scale)))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width * 0.94
        let h = rect.height
        let r = min(w, h) * 0.14
        let tabTop = h * 0.10
        let shoulderY = h * 0.25
        let tabEndX = w * 0.38
        let slopeEndX = w * 0.49

        var p = Path()
        p.move(to: CGPoint(x: 0, y: tabTop + r))
        p.addQuadCurve(to: CGPoint(x: r, y: tabTop), control: CGPoint(x: 0, y: tabTop))
        p.addLine(to: CGPoint(x: tabEndX - r * 0.4, y: tabTop))
        p.addQuadCurve(to: CGPoint(x: tabEndX + r * 0.3, y: tabTop + (shoulderY - tabTop) * 0.38),
                       control: CGPoint(x: tabEndX, y: tabTop))
        p.addLine(to: CGPoint(x: slopeEndX, y: shoulderY))
        p.addLine(to: CGPoint(x: w - r, y: shoulderY))
        p.addQuadCurve(to: CGPoint(x: w, y: shoulderY + r), control: CGPoint(x: w, y: shoulderY))
        p.addLine(to: CGPoint(x: w, y: h - r))
        p.addQuadCurve(to: CGPoint(x: w - r, y: h), control: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: r, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}

struct FolderFrontShape: Shape {
    var openProgress: CGFloat

    var animatableData: CGFloat {
        get { openProgress }
        set { openProgress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let baseW = rect.width * 0.94
        let fullW = rect.width
        let h = rect.height
        let r = min(baseW, h) * 0.14
        let t = min(max(openProgress, 0), 1)

        // Hinged front flap: flush when closed (t=0); swings forward-right when open (t=1)
        // exposing the upper-left interior cavity without overflowing the icon bounds.
        let topLeftX = baseW * 0.11 * t
        let topLeftY = h * (0.31 + 0.14 * t)
        let topRightX = baseW + (fullW - baseW) * t
        let topRightY = h * (0.31 + 0.07 * t)
        let bottomRightX = baseW * (1.0 - 0.03 * t)

        var p = Path()
        p.move(to: CGPoint(x: topLeftX + r * 0.20, y: topLeftY + r))
        p.addQuadCurve(to: CGPoint(x: topLeftX + r, y: topLeftY), control: CGPoint(x: topLeftX, y: topLeftY))
        p.addLine(to: CGPoint(x: topRightX - r, y: topRightY))
        p.addQuadCurve(to: CGPoint(x: topRightX - r * 0.15, y: topRightY + r), control: CGPoint(x: topRightX, y: topRightY))
        p.addLine(to: CGPoint(x: bottomRightX, y: h - r))
        p.addQuadCurve(to: CGPoint(x: bottomRightX - r, y: h), control: CGPoint(x: bottomRightX, y: h))
        p.addLine(to: CGPoint(x: r, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}

struct FolderGlassPalette: Equatable {
    struct Key: Equatable {
        let folderHex: String?
        let spaceHex: String
        let dark: Bool
        let highContrast: Bool
    }

    let backFill: Color
    let backCavityTint: Color
    let backStroke: Color
    let frontBaseTop: Color
    let frontBaseBottom: Color
    let frontTintTop: Color
    let frontTintBottom: Color
    let frontStroke: Color
    let highlightTop: Color

    static func resolve(folderColor: Color?, spaceBackground: Color, dark: Bool, highContrast: Bool) -> Self {
        let bg = NSColor(spaceBackground).usingColorSpace(.sRGB)
            ?? NSColor(srgbRed: dark ? 0.09 : 0.94, green: dark ? 0.09 : 0.94, blue: dark ? 0.11 : 0.95, alpha: 1)
        let bgLum = luminance(bg)
        let effectiveDark = dark || bgLum < 0.35

        guard let folderColor, let src = NSColor(folderColor).usingColorSpace(.sRGB) else {
            let border = effectiveDark
                ? Color(.sRGB, red: 0.78, green: 0.80, blue: 0.84, opacity: highContrast ? 0.96 : 0.86)
                : Color(.sRGB, red: 0.24, green: 0.26, blue: 0.31, opacity: highContrast ? 0.96 : 0.86)
            let backBorder = effectiveDark
                ? Color(.sRGB, red: 0.66, green: 0.68, blue: 0.74, opacity: highContrast ? 0.78 : 0.60)
                : Color(.sRGB, red: 0.34, green: 0.36, blue: 0.42, opacity: highContrast ? 0.78 : 0.60)
            return Self(
                backFill: effectiveDark ? Color.black.opacity(0.28) : Color.black.opacity(0.06),
                backCavityTint: effectiveDark ? Color.black.opacity(0.42) : Color.black.opacity(0.11),
                backStroke: backBorder,
                frontBaseTop: effectiveDark ? Color.white.opacity(0.11) : Color.white.opacity(0.62),
                frontBaseBottom: effectiveDark ? Color.white.opacity(0.05) : Color.white.opacity(0.38),
                frontTintTop: Color.clear,
                frontTintBottom: Color.clear,
                frontStroke: border,
                highlightTop: Color.white.opacity(effectiveDark ? 0.22 : 0.46)
            )
        }

        // Convert to HSB, tame extreme neon saturation, and ensure crisp contrast even on same-hue Space backgrounds.
        var hue: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 1
        src.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let moderatedSat = min(sat, effectiveDark ? 0.64 : 0.70)
        var targetBri = effectiveDark ? max(bri, 0.72) : min(max(bri, 0.28), 0.56)
        var borderNS = NSColor(hue: hue, saturation: moderatedSat, brightness: targetBri, alpha: 1)

        // Check WCAG contrast and RGB proximity to the Space background (guards against same-hue Spaces).
        let minContrast: CGFloat = highContrast ? 4.5 : 3.2
        var tries = 0
        while (contrastRatio(borderNS, bg) < minContrast || rgbDistance(borderNS, bg) < 0.28) && tries < 8 {
            tries += 1
            if effectiveDark {
                targetBri = min(0.94, targetBri + 0.05)
                borderNS = blend(borderNS, toward: NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1), fraction: 0.10)
            } else {
                targetBri = max(0.20, targetBri - 0.05)
                borderNS = blend(borderNS, toward: NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1), fraction: 0.10)
            }
            var h2: CGFloat = 0, s2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
            borderNS.getHue(&h2, saturation: &s2, brightness: &b2, alpha: &a2)
            borderNS = NSColor(hue: hue, saturation: min(s2, effectiveDark ? 0.62 : 0.68), brightness: effectiveDark ? max(b2, targetBri) : min(b2, targetBri), alpha: 1)
        }

        let mutedBackNS = blend(borderNS, toward: bg, fraction: effectiveDark ? 0.34 : 0.28)
        let fillBaseNS = NSColor(hue: hue, saturation: min(sat, 0.62), brightness: effectiveDark ? 0.58 : 0.60, alpha: 1)

        return Self(
            backFill: Color(fillBaseNS).opacity(effectiveDark ? 0.14 : 0.11),
            backCavityTint: Color.black.opacity(effectiveDark ? 0.34 : 0.10),
            backStroke: Color(mutedBackNS).opacity(highContrast ? 0.85 : 0.68),
            frontBaseTop: effectiveDark ? Color.white.opacity(0.08) : Color.white.opacity(0.54),
            frontBaseBottom: effectiveDark ? Color.black.opacity(0.14) : Color.white.opacity(0.28),
            frontTintTop: Color(fillBaseNS).opacity(effectiveDark ? 0.28 : 0.24),
            frontTintBottom: Color(fillBaseNS).opacity(effectiveDark ? 0.13 : 0.12),
            frontStroke: Color(borderNS).opacity(highContrast ? 0.98 : 0.90),
            highlightTop: Color.white.opacity(effectiveDark ? 0.22 : 0.40)
        )
    }

    private static func luminance(_ c: NSColor) -> CGFloat {
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }

    private static func contrastRatio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func rgbDistance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let dr = a.redComponent - b.redComponent
        let dg = a.greenComponent - b.greenComponent
        let db = a.blueComponent - b.blueComponent
        return sqrt(dr * dr + dg * dg + db * db)
    }

    private static func blend(_ a: NSColor, toward b: NSColor, fraction t: CGFloat) -> NSColor {
        NSColor(
            srgbRed: a.redComponent * (1 - t) + b.redComponent * t,
            green: a.greenComponent * (1 - t) + b.greenComponent * t,
            blue: a.blueComponent * (1 - t) + b.blueComponent * t,
            alpha: 1
        )
    }
}

private struct FolderIconView: View {
    let isOpen: Bool
    let folderColor: Color?
    let spaceBackground: Color
    let dark: Bool
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var openProgress: CGFloat
    @State private var cachedKey: FolderGlassPalette.Key
    @State private var cachedPalette: FolderGlassPalette

    init(isOpen: Bool, folderColor: Color?, spaceBackground: Color, dark: Bool, size: CGFloat) {
        self.isOpen = isOpen
        self.folderColor = folderColor
        self.spaceBackground = spaceBackground
        self.dark = dark
        self.size = size
        _openProgress = State(initialValue: isOpen ? 1 : 0)
        let key = FolderGlassPalette.Key(
            folderHex: folderColor?.toHex(),
            spaceHex: spaceBackground.toHex(),
            dark: dark,
            highContrast: false
        )
        _cachedKey = State(initialValue: key)
        _cachedPalette = State(initialValue: FolderGlassPalette.resolve(
            folderColor: folderColor,
            spaceBackground: spaceBackground,
            dark: dark,
            highContrast: false
        ))
    }

    private var currentKey: FolderGlassPalette.Key {
        FolderGlassPalette.Key(
            folderHex: folderColor?.toHex(),
            spaceHex: spaceBackground.toHex(),
            dark: dark,
            highContrast: colorSchemeContrast == .increased
        )
    }

    var body: some View {
        let w = size * 1.22
        let h = size
        let strokeWidth = max(1.05, size * 0.088)
        let p = cachedPalette

        ZStack {
            // Back plate + recessed interior cavity (darker/quieter so open silhouette pops cleanly)
            FolderBackShape()
                .fill(p.backFill)
                .overlay(
                    FolderBackShape()
                        .fill(p.backCavityTint.opacity(0.45 + 0.55 * openProgress))
                )
                .overlay(
                    FolderBackShape()
                        .stroke(p.backStroke,
                                style: StrokeStyle(lineWidth: strokeWidth * 0.90, lineCap: .round, lineJoin: .round))
                )

            // Front glass flap with neutral glass base, subtle adaptive tint gradient, moderate border, and soft top rim
            let front = FolderFrontShape(openProgress: openProgress)
            front
                .fill(
                    LinearGradient(
                        colors: [p.frontBaseTop, p.frontBaseBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    front.fill(
                        LinearGradient(
                            colors: [p.frontTintTop, p.frontTintBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(
                    front.stroke(p.frontStroke,
                                 style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
                )
                .overlay(
                    front.stroke(
                        LinearGradient(
                            colors: [p.highlightTop, Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        style: StrokeStyle(lineWidth: max(0.5, strokeWidth * 0.48), lineCap: .round, lineJoin: .round)
                    )
                    .padding(strokeWidth * 0.45)
                )
        }
        .frame(width: w, height: h)
        .accessibilityHidden(true)
        .onChange(of: currentKey) { _, nextKey in
            cachedKey = nextKey
            cachedPalette = FolderGlassPalette.resolve(
                folderColor: folderColor,
                spaceBackground: spaceBackground,
                dark: dark,
                highContrast: nextKey.highContrast
            )
        }
        .onAppear {
            let key = currentKey
            if key != cachedKey {
                cachedKey = key
                cachedPalette = FolderGlassPalette.resolve(
                    folderColor: folderColor,
                    spaceBackground: spaceBackground,
                    dark: dark,
                    highContrast: key.highContrast
                )
            }
        }
        .onChange(of: isOpen) { _, nextOpen in
            let target: CGFloat = nextOpen ? 1 : 0
            if reduceMotion {
                openProgress = target
            } else {
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)) {
                    openProgress = target
                }
            }
        }
    }
}
