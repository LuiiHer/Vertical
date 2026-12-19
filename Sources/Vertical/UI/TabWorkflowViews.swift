import SwiftUI

extension TabSweep {
    var label: String {
        switch self {
        case .off: tr("Off")
        case .twelveHours: tr("12 hours")
        case .oneDay: tr("24 hours")
        case .oneWeek: tr("7 days")
        }
    }
}

struct TabArchiveView: View {
    let state: BrowserState
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var pendingRemoval: ArchivedTab?

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = state.tabArchive.filter { $0.matches(query) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Tab Archive")).font(.headline)
                Spacer()
                Button(tr("Cerrar")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            TextField(tr("Search archived tabs"), text: $search)
            if entries.isEmpty {
                Text(query.isEmpty ? tr("No archived tabs") : tr("No matching tabs"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.displayTitle).lineLimit(1)
                            Text(entry.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let space = state.spaces.first(where: { $0.id == entry.spaceID }) {
                                Text(space.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        if state.restorableArchivedTabs.contains(entry.id) {
                            Button(tr("Reopen Tab")) { state.onRestoreArchivedTab?(entry.id) }
                        } else {
                            Text(tr("Original Space unavailable")).font(.caption).foregroundStyle(.secondary)
                        }
                        Button(tr("Eliminar"), role: .destructive) { pendingRemoval = entry }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(18)
        .frame(width: 570, height: 360)
        .alert(tr("Remove Archived Tab?"), isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { entry in
            Button(tr("Eliminar"), role: .destructive) { state.onRemoveArchivedTab?(entry.id) }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: { entry in
            Text(entry.displayTitle)
        }
    }
}

struct SpaceRoutingSettings: View {
    let state: BrowserState
    @State private var domain = ""
    @State private var selectedSpace = ""

    var body: some View {
        let destination = Binding(
            get: { state.spaces.contains(where: { $0.id == selectedSpace }) ? selectedSpace : (state.spaces.first?.id ?? "") },
            set: { selectedSpace = $0 }
        )
        let pattern = SpaceRouting.pattern(domain)
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Space Routing")).font(.headline)
            Text(tr("Use example.com for an exact domain or *.example.com for its subdomains."))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            ForEach(state.spaceRoutes.keys.sorted(), id: \.self) { rule in
                if let space = state.spaces.first(where: { $0.id == state.spaceRoutes[rule] }) {
                    HStack {
                        Text(rule).textSelection(.enabled)
                        Spacer()
                        Text(space.name).foregroundStyle(.secondary)
                        Button(tr("Eliminar"), role: .destructive) { state.onSetSpaceRoute?(rule, nil) }
                    }
                }
            }
            HStack {
                TextField(tr("Domain pattern"), text: $domain)
                SettingsMenu(label: tr("Espacio"), selection: destination,
                             options: state.spaces.map { ($0.id, $0.name) })
                Button(pattern.flatMap { state.spaceRoutes[$0] } == nil ? tr("Add Rule") : tr("Update Rule")) {
                    guard let pattern else { return }
                    state.onSetSpaceRoute?(pattern, destination.wrappedValue)
                    domain = ""
                }
                .disabled(pattern == nil || destination.wrappedValue.isEmpty)
            }
        }
    }
}
