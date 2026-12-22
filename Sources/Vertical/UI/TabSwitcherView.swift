import SwiftUI

public struct TabSwitcherView: View {
    public var state: BrowserState
    let palette: ChromePalette
    let onSelectIndex: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var body: some View {
        let items = state.tabSwitcherItems
        let selected = min(max(0, state.tabSwitcherSelectedIndex), max(0, items.count - 1))

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let space = state.activeSpace {
                    Image(systemName: space.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(space.swiftUIColor)
                    Text(space.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                }
                Spacer()
                Text(tr("⌃⇥ · Esc to cancel"))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondary.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Divider().opacity(0.22)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: items.count > 8) {
                    VStack(spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, tab in
                            let isSelected = index == selected
                            Button {
                                onSelectIndex(index)
                            } label: {
                                HStack(spacing: 10) {
                                    FaviconImageView(faviconString: tab.favicon, url: tab.url, size: 16, isDiscarded: tab.isDiscarded)
                                        .frame(width: 20, height: 20)

                                    let selectedFg = palette.accentForeground
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tab.title.isEmpty ? tr("Pestaña sin título") : tab.title)
                                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? selectedFg : palette.text)
                                            .lineLimit(1)

                                        if !tab.url.isEmpty {
                                            Text(displaySubtitle(for: tab.url))
                                                .font(.system(size: 10))
                                                .foregroundStyle(isSelected ? selectedFg.opacity(0.78) : palette.secondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer(minLength: 8)

                                    if tab.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(isSelected ? selectedFg.opacity(0.85) : palette.secondary)
                                    }
                                    if tab.id == state.activeTabId {
                                        Text(tr("Actual"))
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(isSelected ? selectedFg : palette.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(isSelected ? selectedFg.opacity(0.2) : palette.control)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? palette.visibleAccent : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 340)
                .onChange(of: selected) { _, newIdx in
                    if reduceMotion {
                        proxy.scrollTo(newIdx, anchor: .center)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if palette.isPureSurface {
                palette.isSoftWhite ? palette.surface : Color.black
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
                    .overlay(palette.chrome.opacity(0.25))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.border.opacity(0.9), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 24, x: 0, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Selector visual de pestañas"))
    }

    private func displaySubtitle(for url: String) -> String {
        if url == "vertical://newtab" { return tr("Nueva pestaña") }
        if url == "vertical://cards" { return tr("Tarjetas del Espacio") }
        return URL(string: url)?.host ?? url
    }
}
