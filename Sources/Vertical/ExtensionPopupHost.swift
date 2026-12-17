import AppKit
import Foundation
import WebKit

/// Custom extension popup host built exclusively on public macOS 15.4+ WebKit and AppKit APIs
/// (`WKWebExtensionContext.webViewConfiguration`, `WKWebView`, `NSPopover`, `WKWebExtensionTab`).
///
/// Attribution (MIT License):
/// Popup hosting architecture, dynamic Blink-style content sizing (`preferred` / `watch`),
/// remembered per-extension sizes, and `WKWebExtensionTab` popup registration are adapted from
/// `driceroland/Search` (`Sources/Search/ExtensionPopup.swift`, commit `e1e383f3051dbe55fa7c9210570a8528f28d5e47`),
/// Copyright (c) driceroland, licensed under the MIT License.
/// All private WebKit SPI selectors from the reference were omitted; only public `WKNavigationDelegate`
/// and `WKUIDelegate` APIs are used here.
@available(macOS 15.4, *)
@MainActor
final class ExtensionPopupHost: NSObject, WKUIDelegate, WKNavigationDelegate, NSPopoverDelegate {
    static let shared = ExtensionPopupHost()

    private(set) var popover: NSPopover?
    private(set) var webView: WKWebView?
    private(set) var extensionID: String?
    private weak var context: WKWebExtensionContext?
    private weak var controller: WKWebExtensionController?
    private weak var hostWindow: NSWindow?
    private var measureTimer: Timer?
    private var wakeDeadlineItem: DispatchWorkItem?
    private var revealFallbackItem: DispatchWorkItem?
    private var shown = false
    private var didRetryAfterTerminate = false

    private struct NativeMessagingInteractionToken: Equatable {
        let id: UUID
        let contextUniqueID: String
        let contextObjectID: ObjectIdentifier
        let popoverObjectID: ObjectIdentifier
        let hostWindowID: ObjectIdentifier?
    }

    private var activeNativeMessagingTokens: [UUID: NativeMessagingInteractionToken] = [:]
    private var appActivationObserver: Any?
    private var appResignObserver: Any?
    private var outsideClickMonitor: Any?
    private var nonBiometricTimeoutTask: Task<Void, Never>?
    private var didResignActiveDuringInteraction = false

    private static let lastSizeKey = "verticalExtensionPopupSizes"

    var isShown: Bool { popover?.isShown == true }

    func matchesShownContext(_ context: WKWebExtensionContext) -> Bool {
        isShown && self.context === context && self.extensionID == context.uniqueIdentifier
    }

    private func cleanupInteractionObservers() {
        nonBiometricTimeoutTask?.cancel()
        nonBiometricTimeoutTask = nil
        if let obs = appActivationObserver {
            NotificationCenter.default.removeObserver(obs)
            appActivationObserver = nil
        }
        if let obs = appResignObserver {
            NotificationCenter.default.removeObserver(obs)
            appResignObserver = nil
        }
        if let mon = outsideClickMonitor {
            NSEvent.removeMonitor(mon)
            outsideClickMonitor = nil
        }
        didResignActiveDuringInteraction = false
    }

    private func releaseAllNativeMessagingHoldsAndRestoreTransient() {
        activeNativeMessagingTokens.removeAll()
        cleanupInteractionObservers()
        if let popover, popover.isShown, popover.behavior != .transient {
            popover.behavior = .transient
        }
    }

    /// Holds the anchored popover open (`.applicationDefined`) while an authorized Bitwarden/QA
    /// native messaging interaction (e.g. Touch ID prompt) temporarily takes window focus.
    /// Bound to the exact context, popover, and host window; releases promptly on app reactivation,
    /// outside click, or if no focus-stealing modal occurs (e.g. persistent non-biometric port).
    func beginNativeMessagingInteraction(for context: WKWebExtensionContext) -> UUID? {
        guard isShown,
              let popover, popover.isShown,
              let activeCtx = self.context, activeCtx === context,
              activeCtx.uniqueIdentifier == context.uniqueIdentifier,
              activeCtx.isLoaded,
              context.hasPermission(.nativeMessaging) else {
            return nil
        }
        cleanupInteractionObservers()
        let tokenID = UUID()
        activeNativeMessagingTokens[tokenID] = NativeMessagingInteractionToken(
            id: tokenID,
            contextUniqueID: context.uniqueIdentifier,
            contextObjectID: ObjectIdentifier(context),
            popoverObjectID: ObjectIdentifier(popover),
            hostWindowID: hostWindow.map { ObjectIdentifier($0) }
        )
        if popover.behavior != .applicationDefined {
            popover.behavior = .applicationDefined
        }
        if appResignObserver == nil {
            appResignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: NSApp,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.activeNativeMessagingTokens.isEmpty else { return }
                    self.didResignActiveDuringInteraction = true
                }
            }
        }
        if appActivationObserver == nil {
            appActivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: NSApp,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // System modal / Touch ID dismissed and Vertical regained focus: restore .transient
                    // immediately even if a persistent connectNative port stays open.
                    self.releaseAllNativeMessagingHoldsAndRestoreTransient()
                }
            }
        }
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let popover = self.popover, popover.isShown else { return }
                    if event.window !== popover.contentViewController?.view.window {
                        self.close()
                    }
                }
                return event
            }
        }
        nonBiometricTimeoutTask = Task { @MainActor [weak self, weak popover] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, let popover, popover === self.popover else { return }
            if !self.didResignActiveDuringInteraction {
                self.releaseAllNativeMessagingHoldsAndRestoreTransient()
            }
        }
        return tokenID
    }

    func endNativeMessagingInteraction(tokenID: UUID) {
        guard let token = activeNativeMessagingTokens.removeValue(forKey: tokenID) else { return }
        guard activeNativeMessagingTokens.isEmpty,
              let popover, popover.isShown,
              ObjectIdentifier(popover) == token.popoverObjectID else {
            return
        }
        if NSApp.isActive && (popover.contentViewController?.view.window?.isKeyWindow == true || hostWindow?.isKeyWindow == true) {
            releaseAllNativeMessagingHoldsAndRestoreTransient()
        }
    }

    /// Resolves the extension's declared `default_popup` URL relative to `context.baseURL`,
    /// strictly confined to the extension's own scheme and host.
    static func popupURL(for context: WKWebExtensionContext) -> URL? {
        let manifest = context.webExtension.manifest
        let action = (manifest["action"] ?? manifest["browser_action"] ?? manifest["page_action"]) as? [String: Any]
        guard let rawPath = action?["default_popup"] as? String else { return nil }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let resolved = URL(string: trimmed, relativeTo: context.baseURL)?.absoluteURL,
              resolved.scheme == context.baseURL.scheme,
              resolved.host == context.baseURL.host else { return nil }
        return resolved
    }

    static var lastSizes: [String: NSSize] {
        get {
            let stored = UserDefaults.standard.dictionary(forKey: lastSizeKey) as? [String: [Double]] ?? [:]
            return stored.compactMapValues { pair in
                guard pair.count == 2 else { return nil }
                return bounded(NSSize(width: pair[0], height: pair[1]))
            }
        }
        set {
            UserDefaults.standard.set(newValue.mapValues { [Double($0.width), Double($0.height)] }, forKey: lastSizeKey)
        }
    }

    static func bounded(_ size: NSSize) -> NSSize? {
        guard size.width.isFinite, size.height.isFinite else { return nil }
        return NSSize(
            width: min(800, max(25, size.width.rounded(.up))),
            height: min(600, max(25, size.height.rounded(.up)))
        )
    }

    static func forgetSize(for uniqueIdentifier: String) {
        var sizes = lastSizes
        sizes.removeValue(forKey: uniqueIdentifier)
        lastSizes = sizes
    }

    /// Presents `url` inside a `WKWebView` built from `context.webViewConfiguration`, keeping
    /// the extension's exact `WKWebExtensionContext`, `runtimeID`, `baseURL`, storage, and worker.
    @discardableResult
    func show(url: URL,
              for context: WKWebExtensionContext,
              controller: WKWebExtensionController,
              relativeTo rect: NSRect,
              of view: NSView,
              preferredEdge: NSRectEdge = .maxY,
              boundWorkerWait: Bool = false) -> Bool {
        guard context.isLoaded, view.window?.isVisible == true,
              let configuration = context.webViewConfiguration else { return false }

        // Toggle off if the same extension's popup is already visible.
        if isShown, extensionID == context.uniqueIdentifier {
            close()
            return true
        }

        close()

        #if VERTICAL_UBO
        let isBundledUBlock = context.uniqueIdentifier == UBlockCandidate.identifier
        #else
        let isBundledUBlock = false
        #endif
        let initialSize = isBundledUBlock ? NSSize(width: 260, height: 250) :
            Self.lastSizes[context.uniqueIdentifier] ?? NSSize(width: 380, height: 520)
        let web = WKWebView(frame: NSRect(origin: .zero, size: initialSize), configuration: configuration)
        web.autoresizingMask = [.width, .height]
        web.uiDelegate = self
        web.navigationDelegate = self
        web.alphaValue = 0
        #if VERTICAL_ISOLATED_BUILD
        if CommandLine.arguments.contains("--qa-inspectable") {
            web.isInspectable = true
        }
        #endif

        let stage = NSView(frame: NSRect(origin: .zero, size: initialSize))
        stage.wantsLayer = true
        stage.addSubview(web)

        let vc = NSViewController()
        vc.view = stage
        vc.preferredContentSize = initialSize

        let popover = NSPopover()
        popover.contentViewController = vc
        popover.contentSize = initialSize
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.appearance = view.window?.effectiveAppearance
        popover.delegate = self

        self.webView = web
        self.popover = popover
        self.context = context
        self.controller = controller
        self.hostWindow = view.window
        self.extensionID = context.uniqueIdentifier
        self.shown = false
        self.didRetryAfterTerminate = false

        // Note: Do NOT register the popup WKWebView via `controller.didOpenTab(...)`:
        // `context.webViewConfiguration` already binds the view to the extension origin, storage,
        // and service worker; registering it as a tab with `indexInWindow == NSNotFound` triggers
        // a WebKit SIGSEGV in WebCore::JSDOMWindow::getOwnPropertySlot on macOS 27.3 for Bitwarden.

        popover.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
        guard popover.isShown else {
            teardown()
            return false
        }

        // Ensure the extension's background service worker / page is awake and has registered
        // runtime.onConnect / storage.onChanged listeners before loading the popup page.
        // Leaving a task group still joins its children; WebKit's callback can outlive
        // cancellation, so a DispatchWorkItem deadline owns navigation directly.
        _ = boundWorkerWait
        var started = false
        let navigate: @MainActor () -> Void = { [weak self, weak web, weak popover] in
            guard !started, let self, let web, let popover,
                  web === self.webView, popover === self.popover, popover.isShown else { return }
            started = true
            self.wakeDeadlineItem?.cancel()
            self.wakeDeadlineItem = nil
            web.load(URLRequest(url: url))
        }
        Task { @MainActor [weak context] in
            if let context, context.isLoaded { try? await context.loadBackgroundContent() }
            navigate()
        }
        let deadlineItem = DispatchWorkItem {
            MainActor.assumeIsolated { navigate() }
        }
        wakeDeadlineItem = deadlineItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: deadlineItem)

        // Guaranteed reveal fallback for slow-loading popups.
        let revealItem = DispatchWorkItem { [weak self, weak popover] in
            MainActor.assumeIsolated {
                guard let self, let popover, popover === self.popover else { return }
                self.measure(force: true)
                self.reveal()
            }
        }
        revealFallbackItem = revealItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: revealItem)
        return true
    }

    func close() {
        measureTimer?.invalidate()
        measureTimer = nil
        let closing = popover
        teardown()
        closing?.performClose(nil)
    }

    private func teardown() {
        wakeDeadlineItem?.cancel()
        wakeDeadlineItem = nil
        revealFallbackItem?.cancel()
        revealFallbackItem = nil
        measureTimer?.invalidate()
        measureTimer = nil
        activeNativeMessagingTokens.removeAll()
        cleanupInteractionObservers()
        if let closingPopover = popover {
            BitwardenPopupDiagnostics.shared.closed(closingPopover)
        }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        popover = nil
        webView = nil
        context = nil
        controller = nil
        hostWindow = nil
        extensionID = nil
        shown = false
    }

    private func follow() {
        measure()
        guard measureTimer == nil else { return }
        measureTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.measure() }
        }
    }

    private func reveal() {
        guard !shown, let web = webView, let stage = popover?.contentViewController?.view else { return }
        shown = true
        let targetSize = popover?.contentSize ?? stage.bounds.size
        web.frame = NSRect(origin: .zero, size: targetSize)
        web.autoresizingMask = [.width, .height]
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            web.alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                web.animator().alphaValue = 1
            }
        }
        DispatchQueue.main.async { [weak self, weak web] in
            guard let self, let web, web === self.webView else { return }
            self.popover?.contentViewController?.view.window?.makeKey()
            web.window?.makeFirstResponder(web)
        }
    }

    private func measure(force: Bool = false) {
        guard let web = webView, !web.isLoading else { return }
        // Evaluate in `.defaultClient` (never a secondary named WKContentWorld, which triggers a
        // WebCore::JSDOMWindow::getOwnPropertySlot crash on macOS 27.3 for Angular/Zone.js popups).
        web.evaluateJavaScript(Self.measureSizeJS, in: nil, in: .defaultClient) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, web === self.webView, let popover = self.popover,
                      case .success(let value) = result,
                      let pair = value as? [Double], pair.count == 2 else { return }
                let wanted = NSSize(width: pair[0], height: pair[1])
                if !self.shown, max(wanted.width, wanted.height) <= 48 {
                    if force { self.reveal() }
                    return
                }
                let current = popover.contentSize
                if !self.shown || abs(wanted.width - current.width) > 2 || abs(wanted.height - current.height) > 2 {
                    self.apply(wanted)
                }
            }
        }
    }

    private func apply(_ measured: NSSize) {
        guard let popover, let size = Self.bounded(measured) else { return }
        if abs(size.width - popover.contentSize.width) > 1 || abs(size.height - popover.contentSize.height) > 1 {
            popover.contentViewController?.preferredContentSize = size
            popover.contentSize = size
            popover.contentViewController?.view.setFrameSize(size)
            if shown {
                webView?.frame = NSRect(origin: .zero, size: size)
            }
        }
        if let id = extensionID, max(size.width, size.height) > 25 {
            var sizes = Self.lastSizes
            if sizes[id] != size {
                sizes[id] = size
                Self.lastSizes = sizes
            }
        }
        reveal()
    }

    // MARK: - WKNavigationDelegate & WKUIDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        follow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak webView] in
            guard let self, let webView, webView === self.webView, !self.shown else { return }
            self.measure(force: true)
            self.reveal()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        if let popover {
            BitwardenPopupDiagnostics.shared.recordWebContentTerminated(for: popover)
        }
        if !didRetryAfterTerminate, let url = webView.url {
            didRetryAfterTerminate = true
            webView.load(URLRequest(url: url))
        } else {
            close()
        }
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        close()
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard webView === self.webView else { return nil }
        openOutOfPopup(navigationAction.request.url)
        return nil
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard webView === self.webView else {
            decisionHandler(.cancel)
            return
        }
        guard let url = navigationAction.request.url,
              let context,
              ExtensionPopupWindowController.isAllowedURL(url, context: context) else {
            decisionHandler(.cancel)
            return
        }
        #if VERTICAL_UBO
        if let url = navigationAction.request.url, let context,
           context === UBlockCandidate.shared.context,
           url.scheme == context.baseURL.scheme, url.host == context.baseURL.host,
           url.path == "/dashboard.html" {
            decisionHandler(.cancel)
            openOutOfPopup(url)
            return
        }
        #endif
        if navigationAction.targetFrame == nil {
            decisionHandler(.cancel)
            openOutOfPopup(navigationAction.request.url)
            return
        }
        if navigationAction.targetFrame?.isMainFrame == true,
           navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            decisionHandler(.cancel)
            openOutOfPopup(url)
            return
        }
        decisionHandler(.allow)
    }

    private func openOutOfPopup(_ url: URL?) {
        defer { close() }
        #if VERTICAL_UBO
        if let url, let context, context === UBlockCandidate.shared.context,
           url.scheme == context.baseURL.scheme, url.host == context.baseURL.host,
           url.path == "/dashboard.html" {
            DispatchQueue.main.async { UBlockCandidate.shared.openDashboard(url.absoluteString) }
            return
        }
        #endif
        guard let url, let scheme = url.scheme?.lowercased() else { return }
        let isWebURL = scheme == "https" || scheme == "http"
        let isOwnExtensionPage = (context != nil && url.scheme == context?.baseURL.scheme && url.host == context?.baseURL.host)
        guard isWebURL || isOwnExtensionPage else { return }
        guard let win = VerticalController.focusedWindow ?? VerticalController.openWindows.first else { return }
        let tab = win.addTabFromExtension(url.absoluteString, pinned: false)
        win.activateFromExtension(tab)
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        teardown()
    }

    // MARK: - Read-only popup content sizing (adapted from driceroland/Search ExtensionPopup.swift, MIT)

    private static let measureSizeJS = """
    (() => {
      const d = document.documentElement, b = document.body;
      if (!d || !b) return null;
      const compact = d.classList.contains('vertical-ubo-compact') && document.querySelector('#main');
      if (compact && !b.classList.contains('loading')) return [260, Math.ceil(compact.getBoundingClientRect().height)];
      const ds = getComputedStyle(d), bs = getComputedStyle(b);
      const parsePx = (v) => { const n = parseFloat(v); return isFinite(n) && n > 0 ? n : 0; };
      const declaredW = Math.max(parsePx(ds.width), parsePx(bs.width), parsePx(ds.minWidth), parsePx(bs.minWidth));
      const declaredH = Math.max(parsePx(ds.height), parsePx(bs.height), parsePx(ds.minHeight), parsePx(bs.minHeight));
      const emptyUnmounted = !b.children.length && !b.innerText.trim() && !declaredW && !declaredH;
      if (emptyUnmounted) return [0, 0];
      const w = Math.min(800, Math.max(260, Math.ceil(Math.max(declaredW, b.scrollWidth, d.scrollWidth))));
      const h = Math.min(600, Math.max(120, Math.ceil(Math.max(declaredH, b.scrollHeight, d.scrollHeight))));
      return [w, h];
    })()
    """
}
