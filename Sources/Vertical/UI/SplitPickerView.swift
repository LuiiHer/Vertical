import SwiftUI

public struct SplitPickerView: View {
    public var state: BrowserState
    public var onSelectSplitTab: (String) -> Void
    public var onNewSplitTab: () -> Void
    public var onClose: () -> Void

    public init(state: BrowserState, onSelectSplitTab: @escaping (String) -> Void, onNewSplitTab: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.state = state
        self.onSelectSplitTab = onSelectSplitTab
        self.onNewSplitTab = onNewSplitTab
        self.onClose = onClose
    }

    private var candidateTabs: [TabModel] {
        state.tabs.filter {
            $0.id != state.activeTabId && $0.spaceId == state.activeSpaceId
                && ["http", "https"].contains(URL(string: $0.url)?.scheme ?? "")
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Elegir pestaña para dividir"))
                    .font(.system(size: 13, weight: .semibold))

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .padding(4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
            }

            Divider().opacity(0.2)

            Button(action: {
                onNewSplitTab()
                onClose()
            }) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.system(size: 13))
                        .foregroundColor(state.accentColor)

                    Text(tr("Abrir nueva pestaña en división"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.primary)

                    Spacer()
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(state.accentColor.opacity(0.1)))
            }
            .buttonStyle(PlainButtonStyle())

            if !candidateTabs.isEmpty {
                Text(tr("PESTAÑAS ABIERTAS"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(.top, 4)

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        ForEach(candidateTabs) { tab in
                            Button(action: {
                                onSelectSplitTab(tab.id)
                                onClose()
                            }) {
                                HStack(spacing: 8) {
                                    FaviconImageView(faviconString: tab.favicon, url: tab.url, size: 14,
                                                     isDiscarded: tab.isDiscarded)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tab.title.isEmpty ? tr("Nueva pestaña") : tab.title)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                            .foregroundColor(.primary)

                                        Text(tab.url)
                                            .font(.system(size: 9))
                                            .lineLimit(1)
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()
                                }
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .padding(12)
        .frame(width: 280)
        .background {
            if state.usesPureSurface {
                state.surfaceVariant == .softWhite ? Color.white : Color.black
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(state.usesPureSurface
                        ? (state.surfaceVariant == .softWhite ? Color.black.opacity(0.10) : Color.white.opacity(0.12))
                        : Color.primary.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.2), radius: 16, x: 0, y: 8)
    }
}
