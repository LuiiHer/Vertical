import AppKit
import SwiftUI
import WebKit

@MainActor
final class TabHoverPreviewController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<TabHoverPreviewContentView>?
    private var hoverTimer: Timer?
    private(set) var currentTabID: String?
    private let snapshotCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    var isShown: Bool { panel?.isVisible == true }

    func clearCache() {
        snapshotCache.removeAllObjects()
    }

    func cancel(tabID: String? = nil) {
        if let tabID, currentTabID != tabID { return }
        hoverTimer?.invalidate()
        hoverTimer = nil
        currentTabID = nil
        panel?.orderOut(nil)
    }

    func schedulePreview(
        tabID: String,
        title: String,
        urlString: String,
        favicon: String?,
        isHibernated: Bool,
        isPrivate: Bool,
        webView: WKWebView?,
        isLoaded: Bool,
        anchorGlobalRect: CGRect,
        parentWindow: NSWindow,
        sidebarOnRight: Bool
    ) {
        hoverTimer?.invalidate()
        currentTabID = tabID

        let delay: TimeInterval = 0.38
        hoverTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self, weak webView, weak parentWindow] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentTabID == tabID, let parentWindow, parentWindow.isVisible else { return }
                let domain = URL(string: urlString)?.host ?? urlString
                let cached = self.snapshotCache.object(forKey: tabID as NSString)
                self.showPanel(
                    title: title.isEmpty ? domain : title,
                    domain: domain,
                    favicon: favicon,
                    isHibernated: isHibernated,
                    snapshot: cached,
                    anchorGlobalRect: anchorGlobalRect,
                    parentWindow: parentWindow,
                    sidebarOnRight: sidebarOnRight
                )

                // On-demand snapshot ONLY if already loaded, not hibernated, and no extra WKWebView created
                if !isHibernated, isLoaded, let webView, cached == nil {
                    let bounds = webView.bounds
                    guard bounds.width > 40, bounds.height > 40 else { return }
                    let cfg = WKSnapshotConfiguration()
                    let aspectHeight = min(bounds.height, bounds.width * 0.625)
                    cfg.rect = NSRect(x: 0, y: 0, width: bounds.width, height: aspectHeight)
                    let scale = parentWindow.backingScaleFactor
                    cfg.snapshotWidth = NSNumber(value: Int(260 * scale))
                    webView.takeSnapshot(with: cfg) { [weak self, weak parentWindow] img, _ in
                        Task { @MainActor [weak self] in
                            guard let self, let img, self.currentTabID == tabID, let parentWindow else { return }
                            let pixelScale = max(1.0, parentWindow.backingScaleFactor)
                            let cost = Int(img.size.width * pixelScale * img.size.height * pixelScale * 4)
                            self.snapshotCache.setObject(img, forKey: tabID as NSString, cost: max(1, cost))
                            if !isPrivate {
                                // Ephemeral memory only; never persisted to disk
                            }
                            self.showPanel(
                                title: title.isEmpty ? domain : title,
                                domain: domain,
                                favicon: favicon,
                                isHibernated: false,
                                snapshot: img,
                                anchorGlobalRect: anchorGlobalRect,
                                parentWindow: parentWindow,
                                sidebarOnRight: sidebarOnRight
                            )
                        }
                    }
                }
            }
        }
    }

    private func showPanel(
        title: String,
        domain: String,
        favicon: String?,
        isHibernated: Bool,
        snapshot: NSImage?,
        anchorGlobalRect: CGRect,
        parentWindow: NSWindow,
        sidebarOnRight: Bool
    ) {
        let previewWidth: CGFloat = 264
        let previewHeight: CGFloat = snapshot != nil ? 210 : 76

        let content = TabHoverPreviewContentView(
            title: title,
            domain: domain,
            favicon: favicon,
            isHibernated: isHibernated,
            snapshot: snapshot
        )

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: previewWidth, height: previewHeight),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.disableSnapshotRestoration()
            let host = NSHostingView(rootView: content)
            p.contentView = host
            self.panel = p
            self.hostingView = host
        } else {
            hostingView?.rootView = content
        }

        guard let panel else { return }
        let winFrame = parentWindow.frame
        let anchorAppKitY = winFrame.minY + (parentWindow.contentView?.bounds.height ?? winFrame.height) - anchorGlobalRect.midY
        let targetX = sidebarOnRight
            ? (winFrame.minX + anchorGlobalRect.minX - previewWidth - 10)
            : (winFrame.minX + anchorGlobalRect.maxX + 10)
        var targetY = anchorAppKitY - (previewHeight / 2)
        if let screen = parentWindow.screen ?? NSScreen.main {
            let vis = screen.visibleFrame
            targetY = max(vis.minY + 12, min(vis.maxY - previewHeight - 12, targetY))
        }
        panel.setFrame(NSRect(x: targetX, y: targetY, width: previewWidth, height: previewHeight), display: true)
        panel.orderFront(nil)
    }
}

private struct TabHoverPreviewContentView: View {
    let title: String
    let domain: String
    let favicon: String?
    let isHibernated: Bool
    let snapshot: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot {
                Image(nsImage: snapshot)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 244, height: 136)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            }

            HStack(spacing: 8) {
                FaviconImageView(faviconString: favicon, url: "https://\(domain)", size: 16, isDiscarded: isHibernated)
                    .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    HStack(spacing: 4) {
                        Text(domain)
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                        if isHibernated {
                            Text("• " + tr("Hibernada"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(width: 264)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
    }
}
