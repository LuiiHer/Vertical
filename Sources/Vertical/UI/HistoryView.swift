import SwiftUI

struct ClosedWindowSummary: Identifiable {
    let id: UUID
    let title: String
    let tabCount: Int
    let closedAt: Date
}

struct HistoryView: View {
    let records: [HistoryRecord]
    let closedWindows: [ClosedWindowSummary]
    @Binding var searchText: String
    let onSearchChanged: (String) -> Void
    let onOpenURL: (String) -> Void
    let onDeleteRecord: (HistoryRecord) -> Void
    let onClearInterval: (Date) -> Void
    let onReopenWindow: (UUID) -> Void
    let onLoadMore: () -> Void
    let canLoadMore: Bool

    private enum DateBucket: String, CaseIterable, Identifiable {
        case today, yesterday, last7Days, older
        var id: String { rawValue }
        var title: String {
            switch self {
            case .today: return tr("Hoy")
            case .yesterday: return tr("Ayer")
            case .last7Days: return tr("Últimos 7 días")
            case .older: return tr("Anteriores")
            }
        }
    }

    private var grouped: [(DateBucket, [HistoryRecord])] {
        let cal = Calendar.current
        let now = Date()
        let startToday = cal.startOfDay(for: now)
        let startYesterday = cal.date(byAdding: .day, value: -1, to: startToday) ?? startToday
        let start7Days = cal.date(byAdding: .day, value: -7, to: startToday) ?? startToday
        var map: [DateBucket: [HistoryRecord]] = [:]
        for rec in records {
            let date = Date(timeIntervalSince1970: rec.visitedAt / 1000)
            let bucket: DateBucket
            if date >= startToday { bucket = .today }
            else if date >= startYesterday { bucket = .yesterday }
            else if date >= start7Days { bucket = .last7Days }
            else { bucket = .older }
            map[bucket, default: []].append(rec)
        }
        return DateBucket.allCases.compactMap { b in
            guard let items = map[b], !items.isEmpty else { return nil }
            return (b, items)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Buscar en el historial…"), text: $searchText)
                        .textFieldStyle(.plain)
                        .onChange(of: searchText) { _, val in onSearchChanged(val) }
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                            onSearchChanged("")
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

                Menu(tr("Borrar historial…")) {
                    Button(tr("Última hora")) { onClearInterval(Date().addingTimeInterval(-3600)) }
                    Button(tr("Hoy")) { onClearInterval(Calendar.current.startOfDay(for: Date())) }
                    Button(tr("Últimos 7 días")) { onClearInterval(Date().addingTimeInterval(-7 * 86400)) }
                    Divider()
                    Button(tr("Todo el historial"), role: .destructive) { onClearInterval(.distantPast) }
                }
                .menuStyle(.borderedButton)
                .fixedSize()
            }
            .padding(14)

            Divider()

            List {
                if !closedWindows.isEmpty {
                    Section(tr("Ventanas cerradas recientemente")) {
                        ForEach(closedWindows) { win in
                            HStack {
                                Image(systemName: "macwindow")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(win.title).lineLimit(1)
                                    Text(tr("%d pestañas", win.tabCount))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(tr("Reabrir")) { onReopenWindow(win.id) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                if records.isEmpty {
                    Text(tr("No hay visitas en el historial."))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 32)
                } else {
                    ForEach(grouped, id: \.0) { bucket, items in
                        Section(bucket.title) {
                            ForEach(items) { rec in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rec.title.isEmpty ? rec.url : rec.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        Text(rec.url)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(Date(timeIntervalSince1970: rec.visitedAt / 1000), style: .time)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button {
                                        onDeleteRecord(rec)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(tr("Eliminar visita"))
                                }
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { onOpenURL(rec.url) }
                            }
                        }
                    }
                    if canLoadMore {
                        Button(tr("Cargar más")) { onLoadMore() }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 560, minHeight: 460)
    }
}
