import AppKit
import SwiftUI

struct ExtensionIconView: View {
    let path: String?
    let size: CGFloat
    var enabled: Bool = true
    var accent: Color = .accentColor

    var body: some View {
        Group {
            if let path, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                    .opacity(enabled ? 1.0 : 0.45)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: size * 0.54, weight: .medium))
                        .foregroundStyle(enabled ? accent : Color.secondary)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

private final class NonHitTestingMarkerView: NSView {
    var onDetach: ((NSView) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { onDetach?(self) }
    }
}

struct WindowViewMarker: NSViewRepresentable {
    let onAttach: (NSView) -> Void
    var onDetach: ((NSView) -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = NonHitTestingMarkerView()
        view.onDetach = onDetach
        onAttach(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onAttach(nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView as? NonHitTestingMarkerView)?.onDetach?(nsView)
    }
}

struct ExtensionsView: View {
    var state: BrowserState
    let onOpenExtensionPopup: (String) -> Void
    let onOpenBundledDashboard: () -> Void
    let onToggleExtension: (String, Bool) -> Void
    let onRemove: (String) -> Void
    let onManageExtensions: () -> Void
    let onOpenStore: () -> Void
    let onClose: () -> Void

    @State private var hoveredID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tr("Extensiones"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                ChromeButton(label: tr("Cerrar extensiones"), icon: "xmark", size: 20, glyphSize: 11, action: onClose)
            }

            Divider()

            if state.extensions.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text(tr("No hay extensiones instaladas."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(state.extensions) { item in
                            extensionRow(item)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            Divider()

            VStack(spacing: 2) {
                footerAction(title: tr("Administrar extensiones"), icon: "slider.horizontal.3") {
                    onClose()
                    onManageExtensions()
                }
                footerAction(title: tr("Chrome Web Store"), icon: "bag") {
                    onClose()
                    onOpenStore()
                }
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(width: 280)
        .background {
            if state.usesPureSurface {
                state.surfaceVariant == .softWhite ? Color.white : Color.black
            } else {
                VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
            }
        }
        .background(WindowViewMarker(onAttach: { state.extensionsPopupView = $0 }, onDetach: { view in
            if state.extensionsPopupView === view { state.extensionsPopupView = nil }
        }))
        .clipShape(.rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(state.usesPureSurface
                              ? (state.surfaceVariant == .softWhite ? Color.black.opacity(0.10) : Color.white.opacity(0.12))
                              : Color.primary.opacity(0.11))
        )
        .shadow(color: .black.opacity(0.24), radius: 18, y: 7)
    }

    private func extensionRow(_ item: ExtensionItem) -> some View {
        let canOpen = item.enabled && item.isLoaded && item.hasPopup
        let isHovered = hoveredID == item.id
        return HStack(spacing: 8) {
            Button {
                if canOpen { onOpenExtensionPopup(item.id) }
            } label: {
                HStack(spacing: 8) {
                    ExtensionIconView(path: item.iconPath, size: 22, enabled: item.enabled, accent: state.accentColor)
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(item.enabled ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            .help(canOpen ? tr("Abrir %@", item.name) : item.name)
            .accessibilityLabel(canOpen ? tr("Abrir %@", item.name) : item.name)

            Toggle(tr("Activar %@", item.name), isOn: Binding(
                get: { item.enabled },
                set: { onToggleExtension(item.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel(tr("Activar %@", item.name))

            Menu {
                if canOpen {
                    Button(tr("Abrir popup")) { onOpenExtensionPopup(item.id) }
                }
                if item.isBundled && canOpen {
                    Button(tr("Abrir panel de control")) {
                        onClose()
                        onOpenBundledDashboard()
                    }
                }
                Button(tr("Administrar extensión")) {
                    onClose()
                    onManageExtensions()
                }
                if !item.isFreshBitwardenTrial && !item.isBundled {
                    Divider()
                    Button(tr("Desinstalar…"), role: .destructive) { onRemove(item.id) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22, height: 22)
            .help(tr("Más acciones para %@", item.name))
            .accessibilityLabel(tr("Más acciones para %@", item.name))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
        )
        .onHover { hovering in
            hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
    }

    private func footerAction(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
