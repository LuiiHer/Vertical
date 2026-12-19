import SwiftUI

struct NowPlayingItem: Equatable {
    let id: String
    let title: String
    let paused: Bool
    let muted: Bool
}

struct NowPlayingStrip: View {
    let state: BrowserState
    let compact: Bool

    var body: some View {
        if let item = state.nowPlaying {
            let layout = compact ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 3))
            layout {
                Button {
                    state.onFocusNowPlaying?(item.id)
                } label: {
                    if compact || item.title.isEmpty {
                        Image(systemName: "music.note")
                            .frame(width: 24, height: 24)
                    } else {
                        Label(item.title, systemImage: "music.note")
                            .font(.caption)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .help(item.title.isEmpty ? tr("Focus playing tab") : tr("Focus playing tab: %@", item.title))
                .accessibilityLabel(tr("Focus playing tab"))
                control(item.paused ? tr("Resume playback") : tr("Pause playback"),
                        icon: item.paused ? "play.fill" : "pause.fill") {
                    state.onToggleNowPlaying?(item.id)
                }
                control(item.muted ? tr("Unmute playing tab") : tr("Mute playing tab"),
                        icon: item.muted ? "speaker.wave.2" : "speaker.slash") {
                    state.onMuteNowPlaying?(item.id)
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, compact ? 0 : 10)
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(tr("Now Playing"))
        }
    }

    private func control(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .help(title)
    }
}
