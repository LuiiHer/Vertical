import SwiftUI
import AppKit

struct LiveCardsView: View {
    var state: BrowserState
    let palette: ChromePalette
    let onAddURL: (String) -> Void
    let onAddCurrentPage: () -> Void
    let onOpenCard: (String) -> Void
    let onRefreshCard: (String) -> Void
    let onRefreshAll: () -> Void
    let onToggleAutoRefresh: (String) -> Void
    let onMoveCard: (String, Int) -> Void
    let onRemoveCard: (String) -> Void
    let onClose: () -> Void

    @State private var newCardURL = ""
    @State private var hoveredCardID: String?

    private static let diskSnapshotCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    static func trimDiskSnapshotCache() {
        diskSnapshotCache.removeAllObjects()
    }

    static func invalidateDiskSnapshot(path: String) {
        diskSnapshotCache.removeObject(forKey: path as NSString)
    }

    #if VERTICAL_ISOLATED_BUILD
    static func qaHasDiskSnapshot(path: String) -> Bool {
        diskSnapshotCache.object(forKey: path as NSString) != nil
    }
    #endif

    private func cachedDiskSnapshot(path: String) -> NSImage? {
        let key = path as NSString
        if let cached = Self.diskSnapshotCache.object(forKey: key) { return cached }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        let cost = img.representations.reduce(0) { sum, representation in
            sum + ((representation as? NSBitmapImageRep).map { $0.bytesPerRow * $0.pixelsHigh } ?? representation.pixelsWide * representation.pixelsHigh * 4)
        }
        Self.diskSnapshotCache.setObject(img, forKey: key, cost: max(1, cost))
        return img
    }

    private var cards: [LiveCardModel] { state.currentSpaceCards }
    private var canAddCurrentPage: Bool {
        state.tabs.contains { tab in
            tab.spaceId == state.activeSpaceId &&
            (tab.url.hasPrefix("http://") || tab.url.hasPrefix("https://"))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.border).frame(height: 1)

            if cards.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 340), spacing: 14)], spacing: 14) {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            cardTile(card, index: index, total: cards.count)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .foregroundStyle(palette.text)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Label(tr("Volver"), systemImage: "arrow.left")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.surface, in: .rect(cornerRadius: 7))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(tr("Tarjetas del Espacio · %@", state.activeSpace?.name ?? "General"))
                    .font(.system(size: 14, weight: .semibold))
                Text(tr("Vistas previas locales bajo demanda (%@/12)", String(describing: cards.count)))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.muted)
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                TextField("https://…", text: $newCardURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .frame(width: 220, height: 28)
                    .background(palette.surface, in: .rect(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border))
                    .onSubmit { submitURL() }

                Button(tr("Añadir"), action: submitURL)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(palette.accent.opacity(0.18), in: .rect(cornerRadius: 7))
                    .foregroundStyle(palette.accent)
                    .disabled(newCardURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cards.count >= 12)
            }

            if canAddCurrentPage {
                Button(tr("Añadir pestaña reciente"), action: onAddCurrentPage)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(palette.surface, in: .rect(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border))
                    .disabled(cards.count >= 12)
            }

            if !cards.isEmpty {
                ChromeButton(label: tr("Actualizar todas"), icon: "arrow.clockwise", action: onRefreshAll)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.grid.2x2")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.muted)
            Text(tr("Sin tarjetas en este Espacio"))
                .font(.system(size: 15, weight: .semibold))
            Text(tr("Añade sitios web que quieras consultar en un vistazo. Las vistas previas solo se actualizan cuando abres esta vista."))
                .font(.system(size: 12.5))
                .foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cardTile(_ card: LiveCardModel, index: Int, total: Int) -> some View {
        let hovered = hoveredCardID == card.id
        let snapshotImage = state.liveCardSnapshots[card.id] ?? card.snapshotPath.flatMap { cachedDiskSnapshot(path: $0) }
        let host = URL(string: card.url)?.host ?? card.url

        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let img = snapshotImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 164)
                        .clipped()
                } else {
                    VStack(spacing: 8) {
                        if case .loading = card.status {
                            ProgressView().controlSize(.small)
                            Text(tr("Capturando vista previa…"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.muted)
                        } else if case .unavailable(let reason) = card.status {
                            Image(systemName: "photo")
                                .font(.system(size: 22))
                                .foregroundStyle(palette.muted)
                            Text(reason)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.muted)
                        } else {
                            FaviconImageView(faviconString: card.favicon, url: card.url, size: 28)
                            Text(host)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 164, maxHeight: 164)
                    .background(palette.surface)
                }

                if case .loading = card.status, snapshotImage != nil {
                    VStack {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                                .padding(8)
                        }
                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpenCard(card.id) }

            Rectangle().fill(palette.border).frame(height: 1)

            HStack(spacing: 8) {
                FaviconImageView(faviconString: card.favicon, url: card.url, size: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title.isEmpty ? host : card.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Text(subtitle(for: card, host: host))
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)

                if hovered {
                    HStack(spacing: 2) {
                        if index > 0 {
                            ChromeButton(label: tr("Mover izquierda"), icon: "chevron.left", size: 22, glyphSize: 11) {
                                onMoveCard(card.id, -1)
                            }
                        }
                        if index < total - 1 {
                            ChromeButton(label: tr("Mover derecha"), icon: "chevron.right", size: 22, glyphSize: 11) {
                                onMoveCard(card.id, 1)
                            }
                        }
                        ChromeButton(
                            label: card.autoRefresh ? tr("Desactivar actualización inteligente") : tr("Activar actualización inteligente"),
                            icon: card.autoRefresh ? "bolt.fill" : "bolt",
                            size: 22,
                            glyphSize: 11,
                            active: card.autoRefresh
                        ) {
                            onToggleAutoRefresh(card.id)
                        }
                        ChromeButton(label: tr("Actualizar tarjeta"), icon: "arrow.clockwise", size: 22, glyphSize: 11) {
                            onRefreshCard(card.id)
                        }
                        ChromeButton(label: tr("Eliminar tarjeta"), icon: "trash", size: 22, glyphSize: 11) {
                            onRemoveCard(card.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(palette.surface, in: .rect(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovered ? palette.accent.opacity(0.5) : palette.border))
        .onHover { hoveredCardID = $0 ? card.id : nil }
        .contextMenu {
            Button(tr("Abrir en pestaña")) { onOpenCard(card.id) }
            Button(tr("Actualizar vista previa")) { onRefreshCard(card.id) }
            Button(card.autoRefresh ? tr("Pausar actualización inteligente") : tr("Activar actualización inteligente")) {
                onToggleAutoRefresh(card.id)
            }
            Divider()
            Button(tr("Quitar tarjeta")) { onRemoveCard(card.id) }
        }
    }

    private func subtitle(for card: LiveCardModel, host: String) -> String {
        if let updated = card.lastUpdatedAt {
            let fmt = RelativeDateTimeFormatter()
            fmt.locale = AppLanguage.locale
            fmt.unitsStyle = .abbreviated
            return "\(host) · \(fmt.localizedString(for: updated, relativeTo: Date()))"
        }
        return host
    }

    private func submitURL() {
        let trimmed = newCardURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAddURL(trimmed)
        newCardURL = ""
    }
}
