import SwiftUI

enum GettingStartedTopic: String, CaseIterable, Identifiable {
    case clearMode
    case spaces
    case splitView
    case commandBar
    case pinsFolders
    case privacyExtensions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clearMode: return tr("Clear Mode")
        case .spaces: return tr("Spaces")
        case .splitView: return tr("Split View")
        case .commandBar: return tr("Command Bar")
        case .pinsFolders: return tr("Pins & Folders")
        case .privacyExtensions: return tr("Privacy & Extensions")
        }
    }

    var icon: String {
        switch self {
        case .clearMode: return "rectangle.expand.vertical"
        case .spaces: return "square.stack.3d.up"
        case .splitView: return "rectangle.split.2x1"
        case .commandBar: return "command"
        case .pinsFolders: return "pin"
        case .privacyExtensions: return "shield.lefthalf.filled"
        }
    }
}

/// Interactive Getting Started guide opened manually from the Help menu.
/// Completely separate from first-run onboarding and never auto-shown.
struct GettingStartedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var topic: GettingStartedTopic = .clearMode
    @State private var demoClearMode: Bool = false
    @State private var demoSpaceIndex: Int = 0
    @State private var demoSplitRatio: Double = 0.5
    @State private var demoCommandQuery: String = "chatgpt"
    @State private var demoFolderExpanded: Bool = true

    var onClose: () -> Void

    private let demoSpaces: [(name: String, color: Color)] = [
        ("Work", Color(red: 0.055, green: 0.353, blue: 0.278)),
        ("Research", Color(red: 0.20, green: 0.32, blue: 0.52)),
        ("Personal", Color(red: 0.48, green: 0.22, blue: 0.42))
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Getting Started"))
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .padding(.bottom, 8)
                ForEach(GettingStartedTopic.allCases) { item in
                    let active = topic == item
                    Button {
                        topic = item
                    } label: {
                        Label(item.title, systemImage: item.icon)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(active ? Color.accentColor.opacity(0.16) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(tr("Close Guide")) {
                    onClose()
                }
                .controlSize(.regular)
            }
            .padding(18)
            .frame(width: 210)
            .background(Color.primary.opacity(0.035))

            Divider()

            VStack(alignment: .leading, spacing: 18) {
                demoStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(24)
        }
        .frame(width: 760, height: 480)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                ZStack {
                    NativeTranslucentBackdrop(material: .sidebar)
                    Color(nsColor: .windowBackgroundColor).opacity(0.55)
                }
            }
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    @ViewBuilder
    private var demoStage: some View {
        switch topic {
        case .clearMode:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Clear Mode — Edge-to-Edge Focus"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("Hide the sidebar instantly with Cmd+Shift+F or hover near the edge to peek your tabs."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Toggle(tr("Simulate Clear Mode"), isOn: $demoClearMode)
                HStack(spacing: 8) {
                    if !demoClearMode {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.16))
                            .frame(width: 120)
                    }
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .overlay(Text(demoClearMode ? tr("Full-width canvas") : tr("Sidebar + Canvas")).font(.system(size: 12)).foregroundStyle(.secondary))
                }
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: demoClearMode)
            }
        case .spaces:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Spaces — Separate Contexts"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("Group pinned tabs, folders, and colors per Space. Switch with Ctrl+Left/Right or sidebar pills."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Picker(tr("Active Space"), selection: $demoSpaceIndex) {
                    ForEach(0..<demoSpaces.count, id: \.self) { idx in
                        Text(demoSpaces[idx].name).tag(idx)
                    }
                }
                .pickerStyle(.segmented)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(demoSpaces[demoSpaceIndex].color.opacity(0.22))
                    .overlay(Text(demoSpaces[demoSpaceIndex].name).font(.system(size: 16, weight: .semibold)))
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: demoSpaceIndex)
            }
        case .splitView:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Split View — Side-by-Side Pages"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("View two tabs side by side and drag the divider to resize."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Slider(value: $demoSplitRatio, in: 0.3...0.7)
                GeometryReader { geo in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: max(80, geo.size.width * demoSplitRatio - 4))
                            .overlay(Text(tr("Primary Pane")).font(.system(size: 12)).foregroundStyle(.secondary))
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                            .overlay(Text(tr("Secondary Pane")).font(.system(size: 12)).foregroundStyle(.secondary))
                    }
                }
            }
        case .commandBar:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Command Bar — Jump Anywhere"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("Press Cmd+L or Cmd+K to search open tabs, history, favorites, or browser actions."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                TextField(tr("Type a query…"), text: $demoCommandQuery)
                    .textFieldStyle(.roundedBorder)
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Matching Open Tab: %@ (Switch)", demoCommandQuery.isEmpty ? "chatgpt.com" : demoCommandQuery))
                        .font(.system(size: 12))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.14)))
                }
            }
        case .pinsFolders:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Pins & Folders"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("Pin essential tabs at the top of a Space and organize projects into collapsible folders."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                DisclosureGroup(tr("Project Folder"), isExpanded: $demoFolderExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("• " + tr("Documentation")).font(.system(size: 12))
                        Text("• " + tr("Issue Tracker")).font(.system(size: 12))
                    }
                    .padding(.top, 4)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            }
        case .privacyExtensions:
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Privacy, Keychain & Extensions"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Text(tr("Vertical pairs built-in content blocking and popup protection with MV3 WebExtensions (including uBlock Origin Lite and Bitwarden) and macOS Keychain autofill."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    Label(tr("Manage site permissions anytime in Settings → Extensions"), systemImage: "puzzlepiece.extension")
                    Label(tr("Import or export Bookmarks HTML, Passwords CSV, and JSON backups in Settings → Data"), systemImage: "arrow.up.arrow.down.circle")
                }
                .font(.system(size: 12.5))
            }
        }
    }
}
