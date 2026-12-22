import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum GrabShelfFilter: String, CaseIterable, Identifiable {
    case all, color, typography, image, svg, text, element
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return tr("Todo")
        case .color: return tr("Colores")
        case .typography: return tr("Tipografía")
        case .image: return tr("Imágenes")
        case .svg: return tr("Vectores")
        case .text: return tr("Texto")
        case .element: return tr("Elementos")
        }
    }

    func matches(_ kind: GrabItemKind) -> Bool {
        switch self {
        case .all: return true
        case .color: return kind == .color
        case .typography: return kind == .typography
        case .image: return kind == .image
        case .svg: return kind == .svg
        case .text: return kind == .text
        case .element: return kind == .element
        }
    }
}

/// Grab surfaces float over arbitrary page content rather than an opaque chrome panel, so the
/// translucent `palette.surface` tint alone leaves text unreadable. Back it with the popover
/// material plus the palette's own canvas so contrast tracks `palette.text`, not the window appearance.
private struct GrabPanelBackground<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let palette: ChromePalette
    let shape: S

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                if palette.isPureSurface {
                    palette.canvas
                } else if reduceTransparency {
                    // Fully opaque, without relying on the material's own Reduce Transparency fallback.
                    palette.canvas
                    palette.surface
                } else {
                    VisualEffectBlur(material: .popover, blendingMode: .withinWindow)
                    palette.canvas.opacity(0.9)
                    palette.surface
                }
            }
            .clipShape(shape)
            // Decorative only: never take clicks meant for the panel's controls or the page.
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func grabPanelBackground<S: InsettableShape>(_ palette: ChromePalette, in shape: S) -> some View {
        modifier(GrabPanelBackground(palette: palette, shape: shape))
    }
}

struct GrabActiveBannerView: View {
    let palette: ChromePalette
    let shelfCount: Int
    let onOpenShelf: () -> Void
    let onExit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eyedropper")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accent)
            Text(tr("Grab activo · Haz clic en un elemento · Esc para salir"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.text)
            Button(tr("Estantería (%d)", shelfCount), action: onOpenShelf)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button(tr("Listo"), action: onExit)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .grabPanelBackground(palette, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
    }
}

struct GrabCandidateCardView: View {
    let candidate: GrabInspectCandidate
    let palette: ChromePalette
    let onSaveColor: () -> Void
    let onSaveTypography: () -> Void
    let onSaveText: () -> Void
    let onSaveImage: () -> Void
    let onSaveSVG: () -> Void
    let onSaveElement: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(tr("Elemento <%@>", candidate.tagName), systemImage: "eyedropper")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Cerrar captura"))
            }

            if let limitation = candidate.limitation {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(limitation)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.control, in: RoundedRectangle(cornerRadius: 8))
            }

            if let color = candidate.color {
                captureRow(
                    title: tr("Color"),
                    subtitle: "\(color.hex) · \(color.rgb)",
                    leadingSwatch: color.hex,
                    copyValue: color.hex,
                    onSave: onSaveColor
                )
            }

            if let typo = candidate.typography {
                captureRow(
                    title: tr("Tipografía"),
                    subtitle: "\(typo.fontFamily) · \(typo.fontSize) · \(typo.fontWeight)",
                    copyValue: "font-family: \(typo.fontFamily); font-size: \(typo.fontSize); font-weight: \(typo.fontWeight); line-height: \(typo.lineHeight); letter-spacing: \(typo.letterSpacing);",
                    onSave: onSaveTypography
                )
            }

            if let text = candidate.text, !text.isEmpty {
                captureRow(
                    title: tr("Texto"),
                    subtitle: String(text.prefix(80)),
                    copyValue: text,
                    onSave: onSaveText
                )
            }

            if let imgURL = candidate.imageURL, !imgURL.isEmpty {
                let dims = candidate.imageWidth > 0 ? "\(candidate.imageWidth)×\(candidate.imageHeight)" : tr("Imagen accesible")
                captureRow(
                    title: tr("Imagen"),
                    subtitle: dims,
                    copyValue: imgURL,
                    onSave: onSaveImage
                )
            }

            if candidate.svgMarkup != nil {
                captureRow(
                    title: tr("Vector SVG"),
                    subtitle: tr("SVG inline sanitizado"),
                    copyValue: candidate.svgMarkup ?? "",
                    onSave: onSaveSVG
                )
            }

            if candidate.summaryCSS != nil || candidate.sanitizedHTML != nil {
                captureRow(
                    title: tr("Componente"),
                    subtitle: tr("CSS computado y HTML inerte"),
                    copyValue: candidate.summaryCSS ?? "",
                    onSave: onSaveElement
                )
            }
        }
        .padding(14)
        .frame(width: 340)
        .grabPanelBackground(palette, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
    }

    private func captureRow(
        title: String,
        subtitle: String,
        leadingSwatch: String? = nil,
        copyValue: String,
        onSave: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if let hex = leadingSwatch, let swatch = Color(hex: hex) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(swatch)
                    .frame(width: 18, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(palette.border, lineWidth: 0.75))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(tr("Copiar")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyValue, forType: .string)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button(tr("Guardar"), action: onSave)
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
        }
        .padding(8)
        .background(palette.control.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct GrabShelfView: View {
    var state: BrowserState
    let palette: ChromePalette
    let items: [GrabItem]
    let thumbnailProvider: (GrabItem) -> NSImage?
    let assetURLProvider: (GrabItem) -> URL?
    let onCopyItem: (GrabItem) -> Void
    let onDeleteItems: (Set<String>) -> Void
    let onUpdateNote: (String, String) -> Void
    let onExportZIP: ([GrabItem]) -> Void
    let onCancelExport: () -> Void
    let onClose: () -> Void

    @State private var filter: GrabShelfFilter = .all
    @State private var selectedIDs: Set<String> = []
    @State private var editingNoteID: String?
    @State private var noteDraft: String = ""

    private var filteredItems: [GrabItem] {
        items.filter { filter.matches($0.kind) }
    }

    private var selectedItems: [GrabItem] {
        filteredItems.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Estantería Grab"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(tr("%@ · %d elementos", state.activeSpaceName, items.count))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Cerrar Estantería Grab"))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(GrabShelfFilter.allCases) { option in
                        Button(option.title) {
                            filter = option
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(filter == option ? palette.accent : nil)
                    }
                }
            }

            if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 20))
                        .foregroundStyle(palette.secondary)
                    Text(tr("No hay recursos guardados en este Espacio."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredItems) { item in
                            shelfRow(item)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }

            if let status = state.grabStatusMessage, !status.isEmpty {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
            }

            Divider()

            HStack(spacing: 8) {
                if !filteredItems.isEmpty {
                    Button(selectedIDs.count == filteredItems.count ? tr("Deseleccionar") : tr("Seleccionar todo")) {
                        if selectedIDs.count == filteredItems.count {
                            selectedIDs.removeAll()
                        } else {
                            selectedIDs = Set(filteredItems.map(\.id))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !selectedIDs.isEmpty {
                        Button(tr("Eliminar (%d)", selectedIDs.count)) {
                            let targets = selectedIDs
                            selectedIDs.removeAll()
                            onDeleteItems(targets)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Spacer()

                if state.isGrabExporting {
                    ProgressView().controlSize(.small)
                    Button(tr("Cancelar"), action: onCancelExport)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    let exportTargets = selectedItems.isEmpty ? filteredItems : selectedItems
                    Button(selectedItems.isEmpty ? tr("Exportar ZIP (%d)", exportTargets.count) : tr("Exportar selección (%d)", exportTargets.count)) {
                        onExportZIP(exportTargets)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(exportTargets.isEmpty)
                }
            }
        }
        .padding(14)
        .frame(width: 390)
        .grabPanelBackground(palette, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
    }

    private func shelfRow(_ item: GrabItem) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if isSelected { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? palette.accent : palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Seleccionar %@", item.title))

                previewBadge(for: item)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(subtitle(for: item))
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: { onCopyItem(item) }) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help(tr("Copiar"))
                .accessibilityLabel(tr("Copiar"))

                Button {
                    if editingNoteID == item.id {
                        onUpdateNote(item.id, noteDraft)
                        editingNoteID = nil
                    } else {
                        noteDraft = item.notes ?? ""
                        editingNoteID = item.id
                    }
                } label: {
                    Image(systemName: "note.text")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help(tr("Editar nota"))
                .accessibilityLabel(tr("Editar nota"))

                Button {
                    selectedIDs.remove(item.id)
                    onDeleteItems([item.id])
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help(tr("Eliminar"))
                .accessibilityLabel(tr("Eliminar"))
            }

            if editingNoteID == item.id {
                HStack(spacing: 6) {
                    TextField(tr("Nota opcional…"), text: $noteDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button(tr("Guardar")) {
                        onUpdateNote(item.id, noteDraft)
                        editingNoteID = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            } else if let note = item.notes, !note.isEmpty {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.secondary)
                    .padding(.leading, 24)
            }
        }
        .padding(8)
        .background(palette.control.opacity(isSelected ? 0.9 : 0.55), in: RoundedRectangle(cornerRadius: 9))
        .onDrag {
            dragProvider(for: item)
        }
    }

    @ViewBuilder
    private func previewBadge(for item: GrabItem) -> some View {
        switch item.kind {
        case .color:
            let swatch = item.color.flatMap { Color(hex: $0.hex) } ?? palette.accent
            RoundedRectangle(cornerRadius: 5)
                .fill(swatch)
                .frame(width: 24, height: 24)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border, lineWidth: 0.75))
        case .image:
            if let nsImage = thumbnailProvider(item) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                iconBox("photo")
            }
        case .typography:
            iconBox("textformat")
        case .svg:
            iconBox("square.on.circle")
        case .text:
            iconBox("text.quote")
        case .element:
            iconBox("chevron.left.forwardslash.chevron.right")
        }
    }

    private func iconBox(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.secondary)
            .frame(width: 24, height: 24)
            .background(palette.control, in: RoundedRectangle(cornerRadius: 5))
    }

    private func subtitle(for item: GrabItem) -> String {
        switch item.kind {
        case .color:
            return item.color.map { "\($0.hex) · \($0.hsl)" } ?? ""
        case .typography:
            return item.typography.map { "\($0.fontFamily) · \($0.fontSize)" } ?? ""
        case .image:
            if let img = item.image {
                if let reason = img.blockedReason { return reason }
                return img.width > 0 ? "\(img.width)×\(img.height)" : img.sourceURL
            }
            return ""
        case .svg:
            return tr("Vector SVG")
        case .text:
            return item.text ?? item.linkURL ?? ""
        case .element:
            return item.element?.tagName ?? ""
        }
    }

    private func dragProvider(for item: GrabItem) -> NSItemProvider {
        if item.kind == .image, let fileURL = assetURLProvider(item) {
            return NSItemProvider(contentsOf: fileURL) ?? NSItemProvider(object: fileURL.absoluteString as NSString)
        }
        let text: String = {
            switch item.kind {
            case .color: return item.color?.hex ?? item.title
            case .typography:
                return item.typography.map { "font-family: \($0.fontFamily); font-size: \($0.fontSize);" } ?? item.title
            case .text: return item.text ?? item.linkURL ?? item.title
            case .svg: return item.svgMarkup ?? item.title
            case .element: return item.element?.summaryCSS ?? item.title
            case .image: return item.image?.sourceURL ?? item.title
            }
        }()
        return NSItemProvider(object: text as NSString)
    }
}
