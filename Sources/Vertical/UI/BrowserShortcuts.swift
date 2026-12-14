import AppKit
import SwiftUI

public enum ShortcutCategory: String, CaseIterable, Identifiable {
    case tabs = "Pestañas"
    case navigation = "Navegación y Espacios"
    case window = "Ventana y Barra lateral"

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .tabs: return tr("Pestañas")
        case .navigation: return tr("Navegación y Espacios")
        case .window: return tr("Ventana y Barra lateral")
        }
    }
}

public enum BrowserShortcut: String, CaseIterable, Identifiable {
    case newTab, closeTab, reopenTab, duplicateTab, favorite, hibernateTab
    case address, commandBar, nextSpace, previousSpace, history, downloads
    case sidebar, clear, split, copyLink, reload, hardReload

    public var id: String { rawValue }

    public var category: ShortcutCategory {
        switch self {
        case .newTab, .closeTab, .reopenTab, .duplicateTab, .favorite, .hibernateTab:
            return .tabs
        case .address, .commandBar, .nextSpace, .previousSpace, .history, .downloads:
            return .navigation
        case .sidebar, .clear, .split, .copyLink, .reload, .hardReload:
            return .window
        }
    }

    public var title: String {
        switch self {
        case .newTab: return tr("Nueva pestaña")
        case .closeTab: return tr("Cerrar pestaña")
        case .reopenTab: return tr("Reabrir pestaña cerrada")
        case .duplicateTab: return tr("Duplicar pestaña")
        case .favorite: return tr("Añadir página a favoritos")
        case .hibernateTab: return tr("Hibernar pestaña")
        case .address: return tr("Buscar o escribir una dirección")
        case .commandBar: return tr("Abrir barra de comandos")
        case .nextSpace: return tr("Espacio siguiente")
        case .previousSpace: return tr("Espacio anterior")
        case .history: return tr("Abrir Historial")
        case .downloads: return tr("Ver Descargas")
        case .sidebar: return tr("Mostrar u ocultar barra lateral")
        case .clear: return tr("Alternar modo Clear")
        case .split: return tr("Alternar vista dividida")
        case .copyLink: return tr("Copiar enlace de la pestaña")
        case .reload: return tr("Recargar")
        case .hardReload: return tr("Recarga forzada")
        }
    }

    public var standard: String {
        switch self {
        case .newTab: return "⌘t"
        case .closeTab: return "⌘w"
        case .reopenTab: return "⇧⌘t"
        case .duplicateTab: return "⌥⌘d"
        case .favorite: return "⌘d"
        case .hibernateTab: return "⌥⇧h"
        case .address: return "⌘l"
        case .commandBar: return "⌘k"
        case .nextSpace: return "⌥⇧→"
        case .previousSpace: return "⌥⇧←"
        case .history: return "⌘y"
        case .downloads: return "⌥⌘l"
        case .sidebar: return "⌘b"
        case .clear: return "⌥⌘b"
        case .split: return "⇧⌘d"
        case .copyLink: return "⇧⌘c"
        case .reload: return "⌘r"
        case .hardReload: return "⇧⌘r"
        }
    }

    public func binding(in overrides: [String: String]) -> String { overrides[rawValue] ?? standard }

    public static func modifiers(_ value: String) -> NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if value.contains("⌘") { mask.insert(.command) }
        if value.contains("⌥") { mask.insert(.option) }
        if value.contains("⇧") { mask.insert(.shift) }
        if value.contains("⌃") { mask.insert(.control) }
        return mask
    }

    public static func capture(_ event: NSEvent) -> String? {
        let flags = event.modifierFlags
        // Support Arrow keys for space navigation
        if event.keyCode == 124 { // Right arrow
            return (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + "→"
        }
        if event.keyCode == 123 { // Left arrow
            return (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + "←"
        }

        guard flags.contains(.command) || (flags.contains(.option) && flags.contains(.shift)),
              !flags.contains(.control),
              let key = event.characters(byApplyingModifiers: [])?.lowercased(),
              key.count == 1, key.range(of: "^[a-z0-9]$", options: .regularExpression) != nil else { return nil }

        var res = ""
        if flags.contains(.option) { res += "⌥" }
        if flags.contains(.shift) { res += "⇧" }
        if flags.contains(.command) { res += "⌘" }
        res += key
        return res
    }

    public func problem(with candidate: String, in overrides: [String: String]) -> String? {
        let validKeyPattern = candidate.range(of: "^[⌥⇧⌘]+[a-z0-9→←]$", options: .regularExpression) != nil
        guard validKeyPattern else {
            return tr("Usa un atajo con teclas modificadoras y una letra, número o flecha.")
        }
        let reserved: Set<String> = ["⌘q", "⌘n", "⇧⌘n", "⌘h", "⌥⌘h", "⌘m", "⌥⌘m",
                                     "⌘a", "⌘c", "⌘x", "⌘v", "⌘z", "⇧⌘z", "⌘f", "⇧⌘f",
                                     "⌘s", "⌘p", "⌘o", "⌘g", "⇧⌘g", "⌥⌘i", "⌥⌘c"]
        if reserved.contains(candidate) { return tr("Esta combinación está reservada por el sistema.") }
        if let other = Self.allCases.first(where: { $0 != self && $0.binding(in: overrides) == candidate }) {
            return tr("Ya se usa para «%@».", other.title)
        }
        return nil
    }
}

public struct ShortcutEditor: View {
    let overrides: [String: String]
    let active: Bool
    var shiftScrollSpaces: Bool = true
    let onSetPreference: (String, String) -> Void
    let save: (String) -> Void
    @State private var recording: BrowserShortcut?
    @State private var monitor: Any?
    @State private var recordingWindow: NSWindow?
    @State private var error: String?
    @State private var searchQuery: String = ""

    public init(overrides: [String: String], active: Bool, shiftScrollSpaces: Bool = true, onSetPreference: @escaping (String, String) -> Void = { _, _ in }, save: @escaping (String) -> Void) {
        self.overrides = overrides
        self.active = active
        self.shiftScrollSpaces = shiftScrollSpaces
        self.onSetPreference = onSetPreference
        self.save = save
    }

    private var filteredShortcuts: [BrowserShortcut] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return BrowserShortcut.allCases }
        return BrowserShortcut.allCases.filter { action in
            action.title.lowercased().contains(q) ||
            action.binding(in: overrides).lowercased().contains(q) ||
            action.category.title.lowercased().contains(q)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 11))
                TextField(tr("Buscar atajo…"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchQuery.isEmpty {
                    Button(action: { searchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 6))

            let shiftLabel = tr("Cambiar de Espacio con Shift + desplazamiento sobre la barra lateral")
            HStack {
                Text(shiftLabel)
                Spacer()
                Toggle(shiftLabel, isOn: Binding(
                    get: { shiftScrollSpaces },
                    set: { onSetPreference("shiftScrollSpaces", $0 ? "true" : "false") }
                ))
                .labelsHidden()
            }
            .frame(minHeight: 38)

            ForEach(ShortcutCategory.allCases) { cat in
                let items = filteredShortcuts.filter { $0.category == cat }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(cat.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)

                        ForEach(items) { action in
                            HStack {
                                Text(action.title)
                                    .font(.system(size: 13))
                                Spacer()
                                Button(recording == action ? tr("Pulsa el atajo…") : action.binding(in: overrides).uppercased()) {
                                    startRecording(action)
                                }
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .accessibilityLabel(tr("Cambiar atajo de %@", action.title))

                                if overrides[action.rawValue] != nil {
                                    Button(tr("Restablecer")) { apply(action.standard, to: action) }
                                        .font(.system(size: 11))
                                        .accessibilityLabel(tr("Restablecer atajo de %@", action.title))
                                }
                            }
                            .frame(minHeight: 36)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Cambiar entre pestañas · ⌃⇥ / ⌃⇧⇥"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(tr("Ir a pestaña 1–9 · ⌘1 … ⌘9"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(tr("Ir a Espacio 1–9 · ⌥⌘1 … ⌥⌘9"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(tr("Zoom de página · ⌘+ / ⌘− / ⌘0"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)

            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Button(tr("Restablecer todos")) {
                    stopRecording()
                    error = nil
                    save("reset")
                }
                .disabled(overrides.isEmpty)
                Spacer()
            }
        }
        .onDisappear(perform: stopRecording)
        .onChange(of: active) { if !active { stopRecording() } }
    }

    private func startRecording(_ action: BrowserShortcut) {
        stopRecording()
        error = nil
        recording = action
        recordingWindow = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let recordingWindow, event.window === recordingWindow else {
                stopRecording()
                return event
            }
            if event.keyCode == 53 { // Escape
                stopRecording()
            } else if let value = BrowserShortcut.capture(event) {
                apply(value, to: action)
            } else {
                error = tr("Usa modificadores con una letra, número o flecha.")
            }
            return nil
        }
    }

    private func apply(_ value: String, to action: BrowserShortcut) {
        if let problem = action.problem(with: value, in: overrides) {
            error = problem
            return
        }
        stopRecording()
        error = nil
        save("\(action.rawValue)=\(value)")
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        recordingWindow = nil
    }
}
