import SwiftUI

enum NowPlayingStyle: String, CaseIterable {
    case liquidGlass
    case subtle
    case compact

    static let preference = "nowPlayingStyle"

    static func resolved(_ raw: String?) -> NowPlayingStyle {
        raw.flatMap(NowPlayingStyle.init(rawValue:)) ?? .liquidGlass
    }

    var label: String {
        switch self {
        case .liquidGlass: return tr("Liquid Glass")
        case .subtle: return tr("Subtle")
        case .compact: return tr("Compact")
        }
    }
}

struct NowPlayingItem: Equatable {
    let id: String
    let title: String
    let url: String
    let favicon: String?
    let paused: Bool
    let muted: Bool
    let progress: Double?
}

struct NowPlayingStrip: View {
    let state: BrowserState
    let compact: Bool
    let palette: ChromePalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var titleHovered = false

    private var isEnabled: Bool { state.preferences["nowPlayingEnabled"] != "false" }
    private var style: NowPlayingStyle { NowPlayingStyle.resolved(state.preferences[NowPlayingStyle.preference]) }
    private var showMute: Bool { state.preferences["nowPlayingShowMute"] != "false" }
    private var showProgress: Bool { state.preferences["nowPlayingShowProgress"] != "false" }

    var body: some View {
        if isEnabled, let item = state.nowPlaying {
            let playPauseLabel = item.paused ? tr("Resume playback") : tr("Pause playback")
            if compact {
                compactPill(item: item, playPauseLabel: playPauseLabel)
            } else if style == .compact {
                compactExpandedRow(item: item, playPauseLabel: playPauseLabel)
            } else {
                expandedCard(item: item, playPauseLabel: playPauseLabel)
            }
        }
    }

    private func expandedCard(item: NowPlayingItem, playPauseLabel: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let displayTitle = item.title.isEmpty ? tr("Now Playing") : item.title
        let focusHelp = item.title.isEmpty ? tr("Focus playing tab") : tr("Focus playing tab: %@", item.title)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    state.onFocusNowPlaying?(item.id)
                } label: {
                    Text(displayTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(titleHovered ? palette.text : palette.text.opacity(0.92))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { titleHovered = $0 }
                .help(focusHelp)
                .accessibilityLabel(tr("Focus playing tab"))

                NowPlayingIconButton(
                    label: tr("Dismiss Now Playing"),
                    icon: "xmark",
                    frameSize: 18,
                    glyphSize: 9.5,
                    weight: .semibold,
                    palette: palette
                ) {
                    state.onDismissNowPlaying?(item.id)
                }
            }

            ZStack {
                HStack(spacing: 0) {
                    Button {
                        state.onFocusNowPlaying?(item.id)
                    } label: {
                        faviconBadge(for: item, size: 18)
                    }
                    .buttonStyle(.plain)
                    .help(focusHelp)
                    .accessibilityHidden(true)

                    Spacer(minLength: 4)

                    if showMute {
                        NowPlayingIconButton(
                            label: item.muted ? tr("Unmute playing tab") : tr("Mute playing tab"),
                            icon: item.muted ? "speaker.slash" : "speaker.wave.2",
                            frameSize: 22,
                            glyphSize: 11,
                            palette: palette
                        ) {
                            state.onMuteNowPlaying?(item.id)
                        }
                    }
                }

                HStack(spacing: 4) {
                    NowPlayingIconButton(
                        label: tr("Previous track"),
                        icon: "backward.end",
                        frameSize: 22,
                        glyphSize: 11.5,
                        palette: palette
                    ) {
                        state.onPreviousNowPlaying?(item.id)
                    }
                    NowPlayingIconButton(
                        label: playPauseLabel,
                        icon: item.paused ? "play" : "pause",
                        frameSize: 24,
                        glyphSize: 12.5,
                        weight: .semibold,
                        prominent: true,
                        palette: palette
                    ) {
                        state.onToggleNowPlaying?(item.id)
                    }
                    NowPlayingIconButton(
                        label: tr("Next track"),
                        icon: "forward.end",
                        frameSize: 22,
                        glyphSize: 11.5,
                        palette: palette
                    ) {
                        state.onNextNowPlaying?(item.id)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            NowPlayingCardSurface(
                style: style,
                palette: palette,
                cornerRadius: 12,
                reduceTransparency: reduceTransparency
            )
        }
        .overlay(alignment: .bottom) {
            if showProgress, let progress = item.progress {
                progressHairline(progress: progress)
            }
        }
        .clipShape(shape)
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Now Playing"))
    }

    private func compactExpandedRow(item: NowPlayingItem, playPauseLabel: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let displayTitle = item.title.isEmpty ? tr("Now Playing") : item.title
        let focusHelp = item.title.isEmpty ? tr("Focus playing tab") : tr("Focus playing tab: %@", item.title)

        return HStack(spacing: 5) {
            Button {
                state.onFocusNowPlaying?(item.id)
            } label: {
                HStack(spacing: 5) {
                    faviconBadge(for: item, size: 16)
                    Text(displayTitle)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(titleHovered ? palette.text : palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { titleHovered = $0 }
            .help(focusHelp)
            .accessibilityLabel(tr("Focus playing tab"))

            HStack(spacing: 1) {
                NowPlayingIconButton(
                    label: tr("Previous track"),
                    icon: "backward.end",
                    frameSize: 19,
                    glyphSize: 10,
                    palette: palette
                ) {
                    state.onPreviousNowPlaying?(item.id)
                }
                NowPlayingIconButton(
                    label: playPauseLabel,
                    icon: item.paused ? "play" : "pause",
                    frameSize: 20,
                    glyphSize: 11,
                    weight: .semibold,
                    prominent: true,
                    palette: palette
                ) {
                    state.onToggleNowPlaying?(item.id)
                }
                NowPlayingIconButton(
                    label: tr("Next track"),
                    icon: "forward.end",
                    frameSize: 19,
                    glyphSize: 10,
                    palette: palette
                ) {
                    state.onNextNowPlaying?(item.id)
                }
                if showMute {
                    NowPlayingIconButton(
                        label: item.muted ? tr("Unmute playing tab") : tr("Mute playing tab"),
                        icon: item.muted ? "speaker.slash" : "speaker.wave.2",
                        frameSize: 19,
                        glyphSize: 10,
                        palette: palette
                    ) {
                        state.onMuteNowPlaying?(item.id)
                    }
                }
                NowPlayingIconButton(
                    label: tr("Dismiss Now Playing"),
                    icon: "xmark",
                    frameSize: 17,
                    glyphSize: 8.5,
                    weight: .semibold,
                    palette: palette
                ) {
                    state.onDismissNowPlaying?(item.id)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            NowPlayingCardSurface(
                style: style,
                palette: palette,
                cornerRadius: 10,
                reduceTransparency: reduceTransparency
            )
        }
        .overlay(alignment: .bottom) {
            if showProgress, let progress = item.progress {
                progressHairline(progress: progress)
            }
        }
        .clipShape(shape)
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Now Playing"))
    }

    private func compactPill(item: NowPlayingItem, playPauseLabel: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let compactHelp = item.title.isEmpty ? tr("Now Playing") : item.title
        let playPauseHelp = item.title.isEmpty ? playPauseLabel : "\(playPauseLabel) · \(item.title)"

        return HStack(spacing: 2) {
            NowPlayingIconButton(
                label: tr("Previous track"),
                icon: "backward.end",
                frameSize: 14,
                glyphSize: 8.5,
                palette: palette
            ) {
                state.onPreviousNowPlaying?(item.id)
            }
            NowPlayingIconButton(
                label: playPauseLabel,
                helpText: playPauseHelp,
                icon: item.paused ? "play" : "pause",
                frameSize: 18,
                glyphSize: 9.5,
                weight: .semibold,
                prominent: true,
                palette: palette
            ) {
                state.onToggleNowPlaying?(item.id)
            }
            NowPlayingIconButton(
                label: tr("Next track"),
                icon: "forward.end",
                frameSize: 14,
                glyphSize: 8.5,
                palette: palette
            ) {
                state.onNextNowPlaying?(item.id)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background {
            NowPlayingCardSurface(
                style: style,
                palette: palette,
                cornerRadius: 10,
                reduceTransparency: reduceTransparency
            )
        }
        .overlay(alignment: .bottom) {
            if showProgress, let progress = item.progress {
                progressHairline(progress: progress)
            }
        }
        .clipShape(shape)
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .help(compactHelp)
        .contextMenu {
            Button(tr("Focus playing tab")) { state.onFocusNowPlaying?(item.id) }
            if showMute {
                Button(item.muted ? tr("Unmute playing tab") : tr("Mute playing tab")) {
                    state.onMuteNowPlaying?(item.id)
                }
            }
            Button(tr("Dismiss Now Playing")) { state.onDismissNowPlaying?(item.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Now Playing"))
    }

    @ViewBuilder
    private func faviconBadge(for item: NowPlayingItem, size: CGFloat) -> some View {
        let cornerRadius = max(4, size * 0.25)
        if hasRenderableFavicon(favicon: item.favicon, url: item.url) {
            FaviconImageView(faviconString: item.favicon, url: item.url, size: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(palette.text.opacity(0.08))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: max(8, size * 0.52), weight: .medium))
                        .foregroundStyle(palette.muted)
                }
        }
    }

    private func hasRenderableFavicon(favicon: String?, url: String) -> Bool {
        if let favicon, LocalFaviconHelper.renderableImage(for: favicon) != nil {
            return true
        }
        if let host = URL(string: url)?.host,
           let alternate = LocalFaviconHelper.bundledIcon(for: host),
           LocalFaviconHelper.renderableImage(for: alternate) != nil {
            return true
        }
        return false
    }

    private func progressHairline(progress: Double) -> some View {
        let clamped = min(1, max(0, progress))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(palette.text.opacity(0.10))
                Rectangle()
                    .fill(palette.text.opacity(0.60))
                    .frame(width: geo.size.width * clamped)
                    .animation(reduceMotion ? nil : .linear(duration: 0.25), value: clamped)
            }
        }
        .frame(height: 1.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct NowPlayingCardSurface: View {
    let style: NowPlayingStyle
    let palette: ChromePalette
    let cornerRadius: CGFloat
    let reduceTransparency: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency || palette.isPureSurface {
            shape
                .fill(palette.isSoftWhite ? palette.surface : palette.canvas)
                .overlay {
                    shape.strokeBorder(palette.border, lineWidth: 1)
                }
        } else if style == .subtle || style == .compact {
            shape
                .fill(palette.surface)
                .overlay {
                    shape.strokeBorder(palette.border, lineWidth: 0.75)
                }
        } else if #available(macOS 26.0, *) {
            shape
                .fill(palette.surface.opacity(0.35))
                .glassEffect(.regular, in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(palette.dark ? 0.22 : 0.65),
                                Color.white.opacity(palette.dark ? 0.06 : 0.18)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(palette.dark ? 0.20 : 0.60),
                                Color.white.opacity(palette.dark ? 0.05 : 0.16)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.65
                    )
                }
        }
    }
}

private struct NowPlayingIconButton: View {
    let label: String
    var helpText: String? = nil
    let icon: String
    let frameSize: CGFloat
    let glyphSize: CGFloat
    var weight: Font.Weight = .medium
    var prominent: Bool = false
    let palette: ChromePalette
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: glyphSize, weight: weight))
                .foregroundStyle(hovered ? palette.text : (prominent ? palette.text.opacity(0.92) : palette.secondary))
                .frame(width: frameSize, height: frameSize)
                .background {
                    shape.fill(palette.text.opacity(hovered ? (palette.dark ? 0.12 : 0.08) : 0))
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(helpText ?? label)
    }
}
