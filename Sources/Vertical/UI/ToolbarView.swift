import SwiftUI
import AppKit

struct AddressView: View {
    let address: String
    let palette: ChromePalette
    let onSubmit: (String) -> Void
    var state: BrowserState? = nil
    var sidebar = false
    var compactHeight = false
    var minimal = false
    var focusRequestID: UUID = UUID()
    var shouldFocus: Bool = false
    var onEditing: (Bool) -> Void = { _ in }
    @State private var text = ""
    @State private var nativeEditing = false
    @State private var securityOpen = false
    @FocusState private var focused: Bool

    // Autocomplete state
    @State private var currentInputText: String = ""
    @State private var isShowingAutocomplete: Bool = false
    @State private var selectedIndex: Int = -1

    private var host: String {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme ?? "") else { return "" }
        return url.host ?? ""
    }

    private var displayedAddress: String {
        if !minimal { return host.isEmpty ? "" : sidebar ? address : host }
        return Self.minimalAddress(for: address)
    }

    static func minimalAddress(for address: String) -> String {
        guard let url = URL(string: address) else { return "" }
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host(percentEncoded: true), !host.isEmpty else {
            return address == "vertical://newtab" ? "" : address
        }
        let port = url.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : ":\($0)" } ?? ""
        let origin = port.isEmpty ? host : (host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host) + port
        return scheme == "http" ? "http://\(origin)" : origin
    }

    private var suggestions: [AddressAutocompleteSuggestion] {
        guard let state = state else { return [] }
        return AddressAutocompleteEngine.suggestions(
            for: currentInputText,
            state: state,
            currentAddress: address
        )
    }

    private var addressPlaceholder: String {
        sidebar ? tr("Escribir URL o buscar…") : tr("Buscar o escribir una dirección")
    }

    var body: some View {
        HStack(spacing: 8) {
            if sidebar {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            } else {
                securityButton
            }
            if minimal {
                OriginAddressField(
                    address: address == "vertical://newtab" ? "" : address,
                    origin: displayedAddress,
                    color: NSColor(palette.text),
                    placeholderColor: NSColor(palette.secondary),
                    sidebar: sidebar,
                    focusRequestID: focusRequestID,
                    shouldFocus: shouldFocus,
                    onEditing: { editing in
                        nativeEditing = editing
                        onEditing(editing)
                    },
                    onSubmit: { submit($0) },
                    onTextChange: { handleTextChange($0) },
                    onBeginEditing: { handleBeginEditing($0) },
                    onEndEditing: { handleEndEditing() },
                    onMoveDown: { handleMoveDown() },
                    onMoveUp: { handleMoveUp() },
                    onEscape: { handleEscape() },
                    onEnter: { handleEnter($0) }
                )
                .frame(height: 20)
            } else {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: sidebar ? .regular : .medium))
                    .multilineTextAlignment(focused || sidebar ? .leading : .center)
                    // macOS ignores a SwiftUI prompt's color, so draw the placeholder in the palette color.
                    .background(alignment: focused || sidebar ? .leading : .center) {
                        if text.isEmpty {
                            Text(addressPlaceholder)
                                .font(.system(size: 12, weight: sidebar ? .regular : .medium))
                                .foregroundStyle(palette.secondary)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(addressPlaceholder)
                    .focused($focused)
                    .onAppear {
                        text = displayedAddress
                        if shouldFocus { requestFocus() }
                    }
                    .onChange(of: focusRequestID) {
                        if shouldFocus { requestFocus() }
                    }
                    .onChange(of: address) { if !focused { text = displayedAddress } }
                    .onChange(of: focused) {
                        if focused {
                            onEditing(true)
                            text = (address == "vertical://newtab" || host.isEmpty) ? "" : address
                            handleBeginEditing(text)
                        } else {
                            handleEndEditing()
                            text = displayedAddress
                        }
                    }
                    .onChange(of: text) {
                        if focused { handleTextChange(text) }
                    }
                    .onKeyPress(.downArrow) {
                        if handleMoveDown() { return .handled }
                        return .ignored
                    }
                    .onKeyPress(.upArrow) {
                        if handleMoveUp() { return .handled }
                        return .ignored
                    }
                    .onDisappear { if focused { handleEndEditing() } }
                    .onExitCommand {
                        if !handleEscape() {
                            focused = false
                        }
                    }
                    .onSubmit {
                        _ = handleEnter(text)
                    }
            }
            if !sidebar {
                Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: sidebar ? 30 : compactHeight ? 22 : 28)
        .foregroundStyle(palette.text)
        .background(palette.surface, in: .rect(cornerRadius: sidebar ? 12 : 8))
        .overlay(RoundedRectangle(cornerRadius: sidebar ? 12 : 8).strokeBorder((focused || nativeEditing) ? palette.accent : palette.border))
        .overlay(alignment: .top) {
            if isShowingAutocomplete && !suggestions.isEmpty {
                AddressAutocompletePanelView(
                    suggestions: suggestions,
                    selectedIndex: selectedIndex,
                    palette: palette,
                    onSelect: { sugg in
                        submit(sugg.url)
                    },
                    onDismissSuggestion: { sugg in
                        state?.hideSuggestion(sugg.url)
                        if selectedIndex >= suggestions.count - 1 {
                            selectedIndex = max(-1, suggestions.count - 2)
                        }
                    }
                )
                .frame(maxWidth: sidebar ? .infinity : 384)
                .offset(y: (sidebar ? 30 : compactHeight ? 22 : 28) + 4)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .zIndex(isShowingAutocomplete ? 100 : 1)
    }

    private func handleBeginEditing(_ currentStr: String) {
        if currentStr.isEmpty || currentStr == "vertical://newtab" || host.isEmpty {
            currentInputText = ""
            isShowingAutocomplete = true
            selectedIndex = -1
        } else {
            currentInputText = currentStr
            isShowingAutocomplete = false
            selectedIndex = -1
        }
    }

    private func handleTextChange(_ newStr: String) {
        currentInputText = newStr
        selectedIndex = -1
        isShowingAutocomplete = true
    }

    private func handleEndEditing() {
        isShowingAutocomplete = false
        selectedIndex = -1
        onEditing(false)
    }

    private func handleMoveDown() -> Bool {
        guard !suggestions.isEmpty else { return false }
        if !isShowingAutocomplete {
            isShowingAutocomplete = true
            selectedIndex = 0
            return true
        }
        selectedIndex = min(selectedIndex + 1, suggestions.count - 1)
        return true
    }

    private func handleMoveUp() -> Bool {
        guard isShowingAutocomplete, !suggestions.isEmpty else { return false }
        if selectedIndex <= 0 {
            selectedIndex = -1
        } else {
            selectedIndex -= 1
        }
        return true
    }

    private func handleEscape() -> Bool {
        if isShowingAutocomplete {
            isShowingAutocomplete = false
            selectedIndex = -1
            return true
        }
        return false
    }

    private func handleEnter(_ currentStr: String) -> Bool {
        if isShowingAutocomplete && selectedIndex >= 0 && selectedIndex < suggestions.count {
            let chosen = suggestions[selectedIndex]
            submit(chosen.url)
            return true
        } else {
            submit(currentStr)
            return true
        }
    }

    private func submit(_ target: String) {
        isShowingAutocomplete = false
        selectedIndex = -1
        focused = false
        onEditing(false)
        onSubmit(target)
    }

    private func requestFocus() {
        DispatchQueue.main.async { focused = true }
    }

    private var securityButton: some View {
            Button {
                securityOpen.toggle()
            } label: {
                Image(systemName: address.hasPrefix("https://") ? "lock" : "lock.open")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .frame(width: 16, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Seguridad de la conexión"))
            .accessibilityLabel(tr("Seguridad de la conexión"))
            .popover(isPresented: $securityOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(address.hasPrefix("https://") ? tr("Conexión segura") : tr("Conexión sin HTTPS")).fontWeight(.semibold)
                    Text(host).foregroundStyle(.secondary)
                }
                .padding(14)
            }

    }
}

private struct OriginAddressField: NSViewRepresentable {
    let address: String
    let origin: String
    let color: NSColor
    let placeholderColor: NSColor
    let sidebar: Bool
    let focusRequestID: UUID
    let shouldFocus: Bool
    let onEditing: (Bool) -> Void
    let onSubmit: (String) -> Void
    var onTextChange: ((String) -> Void)? = nil
    var onBeginEditing: ((String) -> Void)? = nil
    var onEndEditing: (() -> Void)? = nil
    var onMoveDown: (() -> Bool)? = nil
    var onMoveUp: (() -> Bool)? = nil
    var onEscape: (() -> Bool)? = nil
    var onEnter: ((String) -> Bool)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.stringValue = origin
        field.onFocus = { [weak coordinator = context.coordinator] field in coordinator?.beginEditing(field) }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(tr("Buscar o escribir una dirección"))
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if field.currentEditor() == nil {
            field.textColor = color
            field.font = .systemFont(ofSize: 12, weight: sidebar ? .regular : .medium)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            field.placeholderAttributedString = NSAttributedString(
                string: sidebar ? tr("Escribir URL o buscar…") : tr("Buscar o escribir una dirección"),
                attributes: [
                    .foregroundColor: placeholderColor,
                    .font: NSFont.systemFont(ofSize: 12, weight: sidebar ? .regular : .medium),
                    .paragraphStyle: paragraph
                ]
            )
            field.alignment = .center
            if field.stringValue != origin { field.stringValue = origin }
        }
        if coordinator.lastRequest != focusRequestID {
            coordinator.lastRequest = focusRequestID
            if shouldFocus {
                DispatchQueue.main.async { [weak field, weak coordinator] in
                    guard let field, field.window != nil else { return }
                    field.selectText(nil)
                    coordinator?.beginEditing(field)
                    field.currentEditor()?.selectAll(nil)
                }
            }
        }
    }

    final class Field: NSTextField {
        var onFocus: ((Field) -> Void)?

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onFocus?(self)
            }
            return true
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OriginAddressField
        var lastRequest: UUID?
        private var editing = false

        init(_ parent: OriginAddressField) { self.parent = parent }

        func beginEditing(_ field: NSTextField) {
            guard !editing, let editor = field.currentEditor() else { return }
            editing = true
            editor.alignment = .left
            editor.string = parent.address
            editor.selectAll(nil)
            parent.onEditing(true)
            parent.onBeginEditing?(editor.string)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            editing = false
            field.alignment = .center
            field.stringValue = parent.origin
            parent.onEditing(false)
            parent.onEndEditing?()
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let text = field.stringValue
            parent.onTextChange?(text)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if command == #selector(NSResponder.moveDown(_:)) || command == #selector(NSResponder.moveDownAndModifySelection(_:)) {
                if parent.onMoveDown?() == true { return true }
            }
            if command == #selector(NSResponder.moveUp(_:)) || command == #selector(NSResponder.moveUpAndModifySelection(_:)) {
                if parent.onMoveUp?() == true { return true }
            }
            if command == #selector(NSResponder.insertNewline(_:)) {
                let submitted = textView.string
                if parent.onEnter?(submitted) == true {
                    control.window?.makeFirstResponder(nil)
                    return true
                }
                control.window?.makeFirstResponder(nil)
                parent.onSubmit(submitted)
                return true
            }
            if command == #selector(NSResponder.cancelOperation(_:)) {
                if parent.onEscape?() == true {
                    return true
                }
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

struct ToolbarView: View {
    var state: BrowserState
    let palette: ChromePalette
    let onToggleSidebar: () -> Void
    let onGoBack: () -> Void
    let onGoForward: () -> Void
    let onReload: () -> Void
    let onSubmitURL: (String) -> Void
    let onToggleShield: () -> Void
    let onAutoFill: () -> Void
    let onToggleExtensionsMenu: () -> Void
    let onOpenExtensionPopup: (String) -> Void
    let onToggleDownloads: () -> Void
    let onToggleSplit: () -> Void
    let onToggleGrab: () -> Void
    let onToggleGrabShelf: () -> Void
    let onOpenCommandBar: () -> Void
    let onOpenSettings: () -> Void
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var controlSize: CGFloat { state.compactToolbar ? 24 : 28 }
    private var primaryControlSize: CGFloat { state.compactToolbar ? 26 : 36 }

    private var hasActiveDownload: Bool {
        state.downloads.contains { $0.state == "progressing" }
    }

    private var dragSpace: some View {
        WindowDragView(explicitToolbarArea: true)
            .frame(minWidth: 8, maxWidth: .infinity)
            .frame(height: state.toolbarHeight)
            .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 0) {
            LiquidGlassGroup(spacing: 2) {
                HStack(spacing: 2) {
                    ChromeButton(label: tr("Mostrar u ocultar barra lateral"), icon: "sidebar.left", size: primaryControlSize, glyphSize: 16, action: onToggleSidebar)
                        .padding(.trailing, 4)
                    ChromeButton(label: tr("Atrás"), icon: "arrow.left", size: controlSize, dimsWhenDisabled: false, action: onGoBack).disabled(!state.canGoBack)
                    ChromeButton(label: tr("Adelante"), icon: "arrow.right", size: controlSize, dimsWhenDisabled: false, action: onGoForward).disabled(!state.canGoForward)
                    ReloadChromeButton(isLoading: state.isLoadingCurrentTab, size: controlSize, action: onReload)
                    ChromeButton(label: tr("Abrir barra de comandos (%@)", BrowserShortcut.commandBar.binding(in: state.shortcutOverrides).uppercased()), icon: "magnifyingglass", size: primaryControlSize, glyphSize: 16, action: onOpenCommandBar)
                }
            }
            .padding(.leading, 72)

            dragSpace
            if state.topAddress {
                AddressView(
                    address: state.omniboxText,
                    palette: palette,
                    onSubmit: onSubmitURL,
                    state: state,
                    compactHeight: state.compactToolbar,
                    minimal: state.preferences["minimalAddress"] == "true",
                    focusRequestID: state.focusRequestID,
                    shouldFocus: state.focusTarget == .toolbarAddress,
                    onEditing: { state.addressEditing = $0 }
                )
                    .frame(maxWidth: 384)
                dragSpace
            }

            LiquidGlassGroup(spacing: 4) {
                HStack(spacing: 4) {
                    if !compact {
                        ChromeButton(label: tr("Vista dividida"), icon: "rectangle.split.2x1", size: controlSize, active: state.isSplit, action: onToggleSplit)
                        ChromeButton(label: tr("Vertical Grab (⌥⌘G)"), icon: "eyedropper", size: controlSize, active: state.isGrabActive || state.isGrabShelfOpen, action: onToggleGrab)
                            .contextMenu {
                                Button(state.isGrabActive ? tr("Salir de Grab") : tr("Activar Grab (⌥⌘G)"), action: onToggleGrab)
                                Button(state.isGrabShelfOpen ? tr("Cerrar Estantería Grab") : tr("Abrir Estantería Grab"), action: onToggleGrabShelf)
                            }
                        ChromeButton(label: tr("Protección y permisos del sitio"), icon: "shield", size: controlSize, active: state.isShieldOpen, action: onToggleShield)
                        if !state.privateBrowsing {
                            ChromeButton(label: tr("AutoFill"), icon: "key", size: controlSize, action: onAutoFill)
                            ForEach(state.extensions.filter { $0.isBundled && $0.enabled && $0.isLoaded }) { item in
                                Button { onOpenExtensionPopup(item.id) } label: {
                                    ExtensionIconView(path: item.iconPath, size: 16)
                                        .frame(width: controlSize, height: controlSize)
                                }
                                .buttonStyle(.plain)
                                .background(WindowViewMarker {
                                    state.extensionToolbarButtons.setObject($0, forKey: item.id as NSString)
                                })
                                .accessibilityLabel(item.name)
                                .help(item.name)
                            }
                            ChromeButton(label: tr("Extensiones"), icon: "puzzlepiece.extension", size: controlSize, active: state.isExtensionsMenuOpen, action: onToggleExtensionsMenu)
                                .background(WindowViewMarker {
                                    state.toolbarExtensionsToggle = $0
                                    state.registerExtensionsToggleView($0)
                                })
                        }
                        ChromeButton(label: tr("Descargas"), icon: "arrow.down.to.line", size: controlSize, active: state.isDownloadsOpen, action: onToggleDownloads)
                            .symbolEffect(.pulse, options: .repeating, isActive: hasActiveDownload && !reduceMotion)
                    }
                    ChromeButton(label: tr("Ajustes"), icon: "gearshape", size: controlSize, active: state.isSettingsOpen, action: onOpenSettings)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: state.toolbarHeight)
        .environment(\.usesPanelControlFill, true)
        .background { WindowDragView() }
    }
}
