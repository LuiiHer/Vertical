import SwiftUI
import AppKit
import Darwin

struct ResourceLensProcessRow: Identifiable {
    let id: Int32
    let kind: String
    let cpuPercent: Double
    let rssMB: Double
}

struct ResourceLensTabRow: Identifiable {
    let id: String
    let title: String
    let url: String
    let spaceName: String
    let isActive: Bool
    let isHibernated: Bool
    let isAudible: Bool
}

@MainActor
@Observable
final class ResourceLensModel {
    var hostFootprintMB: Double = 0
    var hostRSSMB: Double = 0
    var hostCPUPercent: Double = 0
    var processes: [ResourceLensProcessRow] = []
    var tabs: [ResourceLensTabRow] = []
    var lastUpdated: Date = Date()

    private var timer: Timer?
    private var prevCPUSeconds: Double = 0
    private var prevWallTime: TimeInterval = 0
    private let tabsProvider: () -> [ResourceLensTabRow]
    private let samplingQueue = DispatchQueue(label: "com.vertical.resourcelens", qos: .utility)

    init(tabsProvider: @escaping () -> [ResourceLensTabRow]) {
        self.tabsProvider = tabsProvider
    }

    func start() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        tabs = tabsProvider()
        let nowWall = ProcessInfo.processInfo.systemUptime
        var ru = rusage()
        getrusage(RUSAGE_SELF, &ru)
        let cpuSec = Double(ru.ru_utime.tv_sec + ru.ru_stime.tv_sec)
            + Double(ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1_000_000.0
        if prevWallTime > 0, nowWall > prevWallTime {
            hostCPUPercent = max(0, ((cpuSec - prevCPUSeconds) / (nowWall - prevWallTime)) * 100.0)
        }
        prevCPUSeconds = cpuSec
        prevWallTime = nowWall
        hostFootprintMB = ResourceManager.currentHostFootprintMB()

        let hostPID = ProcessInfo.processInfo.processIdentifier
        samplingQueue.async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-axo", "pid=,ppid=,%cpu=,rss=,comm="]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            try? p.run()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()

            var hostRSS = 0.0
            var wkRows: [ResourceLensProcessRow] = []
            for line in out.split(whereSeparator: \.isNewline) {
                let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
                guard parts.count == 5,
                      let pid = Int32(parts[0]),
                      let cpu = Double(parts[2]),
                      let rssKB = Double(parts[3]) else { continue }
                let comm = String(parts[4])
                if pid == hostPID {
                    hostRSS = rssKB / 1024.0
                } else if comm.contains("com.apple.WebKit.") {
                    let kind = comm.components(separatedBy: "com.apple.WebKit.").last ?? comm
                    wkRows.append(ResourceLensProcessRow(id: pid, kind: kind, cpuPercent: cpu, rssMB: rssKB / 1024.0))
                }
            }
            wkRows.sort { $0.rssMB > $1.rssMB }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.timer != nil else { return }
                self.hostRSSMB = hostRSS
                self.processes = wkRows
                self.lastUpdated = Date()
            }
        }
    }
}

struct ResourceLensView: View {
    var model: ResourceLensModel
    let onHibernateTab: (String) -> Void
    let onWakeTab: (String) -> Void
    let onCloseTab: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                metricCard(tr("Host Footprint"), value: String(format: "%.1f MB", model.hostFootprintMB))
                metricCard(tr("Host RSS"), value: String(format: "%.1f MB", model.hostRSSMB))
                metricCard(tr("Host CPU"), value: String(format: "%.1f%%", model.hostCPUPercent))
                metricCard(tr("Procesos WebKit"), value: "\(model.processes.count)")
                Spacer()
                Button(tr("Actualizar")) { model.refresh() }
                    .buttonStyle(.bordered)
            }

            Text(tr("Nota: WebKit comparte procesos entre pestañas; la memoria de procesos hijos se muestra por proceso y no se atribuye por pestaña."))
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                Section(tr("Procesos WebKit activos")) {
                    if model.processes.isEmpty {
                        Text(tr("Sin procesos WebKit auxiliares activos."))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.processes) { proc in
                            HStack {
                                Text(verbatim: "\(proc.kind) (#\(proc.id))")
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                Text(String(format: "%.1f%% CPU", proc.cpuPercent))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(String(format: "%.1f MB RSS", proc.rssMB))
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 84, alignment: .trailing)
                            }
                        }
                    }
                }

                Section(tr("Pestañas (%d)", model.tabs.count)) {
                    ForEach(model.tabs) { tab in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(tab.title.isEmpty ? tab.url : tab.title)
                                        .font(.system(size: 12, weight: tab.isActive ? .semibold : .regular))
                                        .lineLimit(1)
                                    if tab.isAudible {
                                        Image(systemName: "speaker.wave.2.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.blue)
                                    }
                                    if tab.isHibernated {
                                        Text(tr("Hibernada"))
                                            .font(.caption2)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.quaternary, in: Capsule())
                                    }
                                }
                                Text(verbatim: "\(tab.spaceName) · \(tab.url)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if tab.isHibernated {
                                Button(tr("Despertar")) { onWakeTab(tab.id) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            } else if !tab.isActive {
                                Button(tr("Hibernar")) { onHibernateTab(tab.id) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            Button {
                                onCloseTab(tab.id)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                            .help(tr("Cerrar pestaña"))
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 480)
    }

    private func metricCard(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .semibold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
}
