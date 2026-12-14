import Foundation
import WebKit
import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class LiveCardSnapshotter: NSObject, WKNavigationDelegate {
    struct Request {
        let cardID: String
        let spaceID: String
        let url: URL
        let generation = UUID()
    }

    private var queue: [Request] = []
    private var current: Request?
    private var webView: WKWebView?
    private var navigation: WKNavigation?
    private var snapshotWrite: SnapshotWrite?
    private static let encodingQueue = DispatchQueue(label: "com.vertical.cardSnapshot", qos: .utility)

    private final class SnapshotWrite: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        func commit(_ staged: URL, to file: URL) throws -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !cancelled else { return false }
            if rename(staged.path, file.path) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return true
        }
    }
    private var timeoutWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private let dataStore: WKWebsiteDataStore
    private let contentRuleList: WKContentRuleList?
    private let privateBrowsing: Bool
    private let storageRoot: URL?
    private let onComplete: (String, NSImage?, String?, String?) -> Void

    init(
        dataStore: WKWebsiteDataStore,
        contentRuleList: WKContentRuleList?,
        privateBrowsing: Bool,
        storageRoot: URL?,
        onComplete: @escaping (String, NSImage?, String?, String?) -> Void
    ) {
        self.dataStore = dataStore
        self.contentRuleList = contentRuleList
        self.privateBrowsing = privateBrowsing
        self.storageRoot = storageRoot
        self.onComplete = onComplete
        super.init()
    }

    func enqueue(_ request: Request) {
        if current?.cardID == request.cardID || queue.contains(where: { $0.cardID == request.cardID }) {
            return
        }
        queue.append(request)
        processNextIfNeeded()
    }

    func cancel(cardID: String) {
        queue.removeAll { $0.cardID == cardID }
        if current?.cardID == cardID {
            timeoutWork?.cancel()
            timeoutWork = nil
            settleWork?.cancel()
            settleWork = nil
            navigation = nil
            snapshotWrite?.cancel()
            snapshotWrite = nil
            current = nil
            webView?.stopLoading()
            processNextIfNeeded()
        }
    }

    func cancelAll() {
        queue.removeAll()
        timeoutWork?.cancel()
        timeoutWork = nil
        settleWork?.cancel()
        settleWork = nil
        navigation = nil
        snapshotWrite?.cancel()
        snapshotWrite = nil
        current = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
    }

    private func ensureWebView() -> WKWebView {
        if let webView { return webView }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = dataStore
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        if let contentRuleList {
            cfg.userContentController.add(contentRuleList)
        }
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 600), configuration: cfg)
        wv.navigationDelegate = self
        webView = wv
        return wv
    }

    private func processNextIfNeeded() {
        guard current == nil else { return }
        guard !queue.isEmpty else {
            // Release single WKWebView when idle to bound memory
            webView?.navigationDelegate = nil
            webView = nil
            return
        }
        let next = queue.removeFirst()
        current = next

        let wv = ensureWebView()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.current?.generation == next.generation else { return }
            wv.stopLoading()
            self.finishCurrent(image: nil, path: nil, error: tr("Tiempo agotado"))
        }
        timeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: timeout)

        navigation = wv.load(URLRequest(url: next.url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 10))
    }

    private func finishCurrent(image: NSImage?, path: String?, error: String?) {
        timeoutWork?.cancel()
        timeoutWork = nil
        settleWork?.cancel()
        settleWork = nil
        guard let done = current else { return }
        navigation = nil
        snapshotWrite?.cancel()
        snapshotWrite = nil
        current = nil
        onComplete(done.cardID, image, path, error)
        processNextIfNeeded()
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            guard let self, let activeReq = self.current, self.webView === webView, self.navigation === navigation else { return }
            self.settleWork?.cancel()
            let settle = DispatchWorkItem { [weak self] in
                guard let self, self.current?.generation == activeReq.generation else { return }
                let snapConfig = WKSnapshotConfiguration()
                snapConfig.rect = NSRect(x: 0, y: 0, width: 960, height: 600)
                let scale = NSScreen.main?.backingScaleFactor ?? 2.0
                snapConfig.snapshotWidth = NSNumber(value: Int(min(680, max(340, 340 * scale))))
                webView.takeSnapshot(with: snapConfig) { [weak self] img, err in
                    Task { @MainActor [weak self] in
                        guard let self, self.current?.generation == activeReq.generation else { return }
                        if let img {
                            self.persistSnapshot(img, request: activeReq)
                        } else {
                            self.finishCurrent(image: nil, path: nil, error: err?.localizedDescription ?? tr("Vista previa no disponible"))
                        }
                    }
                }
            }
            self.settleWork = settle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: settle)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.webView === webView, self.navigation === navigation, self.current != nil else { return }
            self.finishCurrent(image: nil, path: nil, error: tr("Vista previa no disponible"))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.webView === webView, self.navigation === navigation, self.current != nil else { return }
            self.finishCurrent(image: nil, path: nil, error: tr("No se pudo cargar vista previa"))
        }
    }

    private func persistSnapshot(_ image: NSImage, request: Request) {
        guard !privateBrowsing, let storageRoot,
              let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            finishCurrent(image: image, path: nil, error: nil)
            return
        }
        let directory = storageRoot
            .appendingPathComponent("cards", isDirectory: true)
            .appendingPathComponent(request.spaceID, isDirectory: true)
        let file = directory.appendingPathComponent("\(request.cardID).png")
        let token = SnapshotWrite()
        let generation = request.generation
        snapshotWrite = token
        let publish: @MainActor (String?) -> Void = { [weak self] path in
            guard let self, self.current?.generation == generation else { return }
            self.finishCurrent(image: image, path: path, error: nil)
        }
        Self.encodingQueue.async {
            let path = Self.encodeSnapshot(pixels, directory: directory, file: file, token: token)
            Task { @MainActor in publish(path) }
        }
    }

    private nonisolated static func encodeSnapshot(
        _ image: CGImage, directory: URL, file: URL, token: SnapshotWrite
    ) -> String? {
        let staged = directory.appendingPathComponent(".\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard let destination = CGImageDestinationCreateWithURL(staged as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), try token.commit(staged, to: file) else { return nil }
            return file.path
        } catch {
            return nil
        }
    }
}
