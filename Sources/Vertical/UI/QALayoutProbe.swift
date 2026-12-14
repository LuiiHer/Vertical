#if VERTICAL_ISOLATED_BUILD
import AppKit
import SwiftUI

enum QALayoutStats {
    struct Counter {
        var calls = 0
        var widths: Set<CGFloat> = []
        var minWidth: CGFloat = .infinity
        var maxWidth: CGFloat = -.infinity
        var heights: Set<CGFloat> = []
        var placements: Set<[CGFloat]> = []
        var unbounded = 0
    }

    static let enabled = CommandLine.arguments.contains("--qa-layout-counters")
    static var appkitOutline: Bool { SidebarRendererConfig.appkitOutline }
    static var appkitFavorites: Bool { SidebarRendererConfig.appkitFavorites }
    static var appkitSpaces: Bool { SidebarRendererConfig.appkitSpaces }
    static var appkitSpaceHeader: Bool { SidebarRendererConfig.appkitSpaceHeader }
    private static let lock = NSLock()
    private static var counters: [String: Counter] = [:]

    static func reset() {
        guard enabled else { return }
        lock.withLock { counters.removeAll(keepingCapacity: true) }
    }

    static func record(_ key: String, width: CGFloat?, height: CGFloat? = nil, placement: CGRect? = nil) {
        guard enabled else { return }
        lock.withLock {
            var counter = counters[key, default: Counter()]
            counter.calls += 1
            if let width, width.isFinite {
                counter.widths.insert(width)
                counter.minWidth = min(counter.minWidth, width)
                counter.maxWidth = max(counter.maxWidth, width)
            } else {
                counter.unbounded += 1
            }
            if let height, height.isFinite { counter.heights.insert(height) }
            if let placement { counter.placements.insert([placement.minX, placement.minY, placement.width, placement.height]) }
            counters[key] = counter
        }
    }

    static func report(_ phase: String) {
        guard enabled else { return }
        let snapshot = lock.withLock { counters }
        for (key, item) in snapshot.sorted(by: { $0.key < $1.key }) {
            let range = item.widths.isEmpty ? "-" : "\(item.minWidth)...\(item.maxWidth)"
            fputs("[QA_LAYOUT] \(phase) \(key) calls=\(item.calls) widths=\(item.widths.count) range=\(range) heights=\(item.heights.count) rects=\(item.placements.count) unbounded=\(item.unbounded)\n", stderr)
        }
    }
}

final class QALayoutHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        QALayoutStats.record("host.layout", width: bounds.width, height: bounds.height)
        super.layout()
    }
}

private struct QALayoutProbe: Layout {
    let name: String

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(proposal)
        QALayoutStats.record(name + ".proposal", width: proposal.width, height: proposal.height)
        QALayoutStats.record(name + ".size", width: size.width, height: size.height)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        QALayoutStats.record(name + ".placement", width: bounds.width, height: bounds.height, placement: bounds)
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}

extension View {
    @ViewBuilder
    func qaLayoutProbe(_ name: String) -> some View {
        if QALayoutStats.enabled {
            QALayoutProbe(name: name) { self }
        } else {
            self
        }
    }
}
#endif
