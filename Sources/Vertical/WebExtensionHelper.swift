import Foundation
import WebKit
import AppKit
import CryptoKit

@available(macOS 15.4, *)
@MainActor
private final class ExtensionPopupTab: NSObject, WKWebExtensionTab {
    let webView: WKWebView
    weak var ownerWindow: ExtensionPopupWindowController?

    init(webView: WKWebView, ownerWindow: ExtensionPopupWindowController) {
        self.webView = webView
        self.ownerWindow = ownerWindow
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        // Keep the logical tab for Bitwarden's lookup and window removal, but
        // do not bind its extension UI document as a browser tab. WebKit
        // already connects the document to its context through configuration.
        guard ownerWindow?.isInlineUnlock == false else { return nil }
        return webView
    }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { ownerWindow }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { 0 }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
    func isPinned(for context: WKWebExtensionContext) -> Bool { false }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionPopupWindowController: NSObject, NSWindowDelegate, NSPopoverDelegate, WKUIDelegate, WKNavigationDelegate, WKWebExtensionWindow {
    let extensionID: String
    private let standaloneWindow: NSWindow?
    private let unlockPopover: NSPopover?
    var window: NSWindow? { standaloneWindow ?? webView.window }
    var isInlineUnlock: Bool { unlockPopover != nil }
    func belongs(to window: NSWindow?) -> Bool { parentWindow === window }
    let webView: WKWebView
    private weak var extensionContext: WKWebExtensionContext?
    private weak var extensionController: WKWebExtensionController?
    private weak var parentWindow: NSWindow?
    private var tab: ExtensionPopupTab!
    private var closed = false
    private var hasCommittedInitialLoad = false
    private var didRetryAfterTerminate = false
    private var loadTimeoutTask: Task<Void, Never>?
    private let initialURL: URL
    private let onClose: (ExtensionPopupWindowController) -> Void

    init?(context: WKWebExtensionContext,
          controller: WKWebExtensionController,
          extensionID: String,
          urls: [URL],
          requestedFrame: CGRect,
          shouldBeFocused: Bool,
          parentWindow: NSWindow?,
          unlockAnchor: (view: NSView, rect: NSRect, edge: NSRectEdge)? = nil,
          onClose: @escaping (ExtensionPopupWindowController) -> Void) {
        guard context.isLoaded, let first = urls.first, let configuration = context.webViewConfiguration else { return nil }
        for url in urls {
            guard Self.isAllowedURL(url, context: context) else { return nil }
        }

        self.extensionID = extensionID
        self.extensionContext = context
        self.extensionController = controller
        self.parentWindow = parentWindow
        self.initialURL = first
        self.onClose = onClose

        let frame = Self.clampedFrame(requested: requestedFrame, near: parentWindow)
        let size = frame.size
        if unlockAnchor != nil {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            popover.appearance = parentWindow?.effectiveAppearance
            unlockPopover = popover
            standaloneWindow = nil
        } else {
            let win = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable],
                               backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.backgroundColor = NSColor.windowBackgroundColor
            win.title = context.webExtension.displayName ?? tr("Extensión")
            standaloneWindow = win
            unlockPopover = nil
        }

        let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        web.autoresizingMask = [.width, .height]
        #if VERTICAL_ISOLATED_BUILD
        if CommandLine.arguments.contains("--qa-inspectable") {
            web.isInspectable = true
        }
        #endif

        self.webView = web
        super.init()

        self.tab = ExtensionPopupTab(webView: web, ownerWindow: self)
        standaloneWindow?.delegate = self
        standaloneWindow?.contentView = web
        web.uiDelegate = self
        web.navigationDelegate = self

        if let unlockAnchor, let unlockPopover {
            let host = NSViewController()
            host.view = web
            host.preferredContentSize = size
            unlockPopover.contentViewController = host
            unlockPopover.contentSize = size
            unlockPopover.delegate = self
            unlockPopover.show(relativeTo: unlockAnchor.rect, of: unlockAnchor.view, preferredEdge: unlockAnchor.edge)
            guard unlockPopover.isShown else { return nil }
        }

        controller.didOpenWindow(self)
        if !isInlineUnlock {
            controller.didOpenTab(tab)
            controller.didActivateTab(tab, previousActiveTab: nil)
        }

        // Bounded initial-load watchdog (only during initial navigation; cancelled on commit/finish/close)
        loadTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled, let self, !self.closed, !self.hasCommittedInitialLoad else { return }
            self.closeNow()
        }

        if isInlineUnlock {
            // This request already came from the running Bitwarden worker. Keep
            // its original URL and registration so it can locate and close the popout.
            web.load(URLRequest(url: first))
        } else {
            Task { @MainActor [weak context, weak web, weak self] in
                if let context, context.isLoaded {
                    await withTaskGroup(of: Void.self) { group in
                        group.addTask { @MainActor in
                            try? await context.loadBackgroundContent()
                        }
                        group.addTask {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                        }
                        _ = await group.next()
                        group.cancelAll()
                    }
                }
                guard let self, !self.closed, let web else { return }
                web.load(URLRequest(url: self.initialURL))
            }
        }

        if shouldBeFocused, let win = standaloneWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            win.makeFirstResponder(web)
            controller.didFocusWindow(self)
        } else if let win = standaloneWindow {
            win.orderFront(nil)
        } else {
            web.window?.makeFirstResponder(web)
        }
    }

    static func isInlineUnlockRequest(_ url: URL, context: WKWebExtensionContext) -> Bool {
        guard let popupURL = ExtensionPopupHost.popupURL(for: context),
              url.scheme == popupURL.scheme, url.host == popupURL.host, url.path == popupURL.path,
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        return query.contains(URLQueryItem(name: "uilocation", value: "popout"))
            && query.contains(URLQueryItem(name: "singleActionPopout", value: "auth_unlockExtension"))
    }

    static func isAllowedURL(_ url: URL, context: WKWebExtensionContext) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if url.absoluteString == "about:blank" { return true }
        if scheme == context.baseURL.scheme?.lowercased(),
           url.host?.lowercased() == context.baseURL.host?.lowercased() {
            return true
        }
        return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private static func clampedFrame(requested: CGRect, near parentWindow: NSWindow?) -> NSRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        let defaultWidth: CGFloat = 390
        let defaultHeight: CGFloat = 620
        let fallbackScreen = parentWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1280, height: 800)

        let hasValidSize = requested.size.width.isFinite && requested.size.height.isFinite
            && requested.size.width >= 260 && requested.size.height >= 200
        let width = min(hasValidSize ? requested.size.width : defaultWidth, max(280, fallbackScreen.width - 40))
        let height = min(hasValidSize ? requested.size.height : defaultHeight, max(240, fallbackScreen.height - 40))

        if !requested.isNull,
           requested.origin.x.isFinite, requested.origin.y.isFinite,
           let hostScreen = screens.max(by: { $0.intersection(requested).width * $0.intersection(requested).height < $1.intersection(requested).width * $1.intersection(requested).height }),
           !hostScreen.isEmpty {
            let x = min(max(requested.minX, hostScreen.minX), hostScreen.maxX - width)
            let y = min(max(requested.minY, hostScreen.minY), hostScreen.maxY - height)
            return NSRect(x: x, y: y, width: width, height: height)
        }

        if let parentFrame = parentWindow?.frame {
            let x = min(max(parentFrame.maxX - width - 20, fallbackScreen.minX), fallbackScreen.maxX - width)
            let y = min(max(parentFrame.maxY - height - 64, fallbackScreen.minY), fallbackScreen.maxY - height)
            return NSRect(x: x, y: y, width: width, height: height)
        }
        return NSRect(x: fallbackScreen.midX - width / 2, y: fallbackScreen.midY - height / 2, width: width, height: height)
    }

    func closeNow() {
        guard !closed else { return }
        closed = true
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        if !isInlineUnlock {
            extensionController?.didCloseTab(tab, windowIsClosing: true)
        }
        extensionController?.didCloseWindow(self)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        unlockPopover?.delegate = nil
        unlockPopover?.close()
        standaloneWindow?.delegate = nil
        if let standaloneWindow, standaloneWindow.isVisible {
            standaloneWindow.orderOut(nil)
            standaloneWindow.close()
        }
        if !isInlineUnlock, let parentWindow, parentWindow.isVisible {
            parentWindow.makeKeyAndOrderFront(nil)
        }
        onClose(self)
    }

    func popoverDidClose(_ notification: Notification) { closeNow() }

    // MARK: - NSWindowDelegate
    func windowDidBecomeKey(_ notification: Notification) {
        guard !closed else { return }
        extensionController?.didFocusWindow(self)
    }

    func windowWillClose(_ notification: Notification) {
        closeNow()
    }

    // MARK: - WKUIDelegate & WKNavigationDelegate
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        hasCommittedInitialLoad = true
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        hasCommittedInitialLoad = true
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, !hasCommittedInitialLoad else { return }
        if (error as NSError).code != NSURLErrorCancelled {
            closeNow()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, !hasCommittedInitialLoad else { return }
        if (error as NSError).code != NSURLErrorCancelled {
            closeNow()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView, !closed else { return }
        if !isInlineUnlock, !didRetryAfterTerminate {
            didRetryAfterTerminate = true
            hasCommittedInitialLoad = false
            webView.load(URLRequest(url: initialURL))
            return
        }
        closeNow()
    }

    func webViewDidClose(_ webView: WKWebView) {
        closeNow()
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url,
              let extensionContext,
              Self.isAllowedURL(url, context: extensionContext) else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame == nil {
            openInBrowserTab(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            openInBrowserTab(url)
        }
        return nil
    }

    private func openInBrowserTab(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let win = VerticalController.focusedWindow ?? VerticalController.openWindows.first else { return }
        let newTab = win.addTabFromExtension(url.absoluteString, pinned: false)
        win.activateFromExtension(newTab)
    }

    // MARK: - WKWebExtensionWindow
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { [tab] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tab }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .popup }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        if window?.isMiniaturized == true { return .minimized }
        return .normal
    }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect {
        window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .null
    }
    func frame(for context: WKWebExtensionContext) -> CGRect { window?.frame ?? .null }
    func setFrame(_ frame: CGRect, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        let clamped = Self.clampedFrame(requested: frame, near: parentWindow)
        standaloneWindow?.setFrame(clamped, display: true)
        completionHandler(nil)
    }
    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        standaloneWindow?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(webView)
        NSApp.activate(ignoringOtherApps: true)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        closeNow()
        completionHandler(nil)
    }
}

struct ExtensionPresentationStamp: Equatable {
    struct ActionState: Equatable {
        let isLoaded: Bool
        let hasPopup: Bool
    }

    let revision: UInt64
    let actions: [ActionState]
}

@available(macOS 15.4, *)
@MainActor
final class WebExtensionHelper: NSObject, WKWebExtensionControllerDelegate {
    static let shared = WebExtensionHelper()

    private(set) var controller: WKWebExtensionController
    private var contexts: [String: WKWebExtensionContext] = [:]
    private final class IsolatedSpaceScope {
        let storeUUID: UUID
        let controller: WKWebExtensionController
        var contexts: [String: WKWebExtensionContext] = [:]
        init(storeUUID: UUID, controller: WKWebExtensionController) {
            self.storeUUID = storeUUID
            self.controller = controller
        }
    }
    private var isolatedScopes: [UUID: IsolatedSpaceScope] = [:]
    private var extensionsData: [String: [String: Any]] = [:] {
        didSet { presentationRevision &+= 1 }
    }
    private var presentationRevision: UInt64 = 0

    func presentationStamp() -> ExtensionPresentationStamp? {
        #if VERTICAL_UBO
        if UBlockCandidate.package != nil { return nil }
        #endif
        // Development packages can change on disk outside registry operations.
        guard extensionsData.allSatisfy({ id, record in
            id == Self.defaultAdblockerID || record["source"] as? String == Source.publisherCRX3.rawValue
        }) else { return nil }
        return ExtensionPresentationStamp(revision: presentationRevision, actions: extensionsData.keys.map { id in
            let context = contexts[id]
            return ExtensionPresentationStamp.ActionState(
                isLoaded: context?.isLoaded ?? false,
                hasPopup: context?.action(for: nil)?.presentsPopup ?? true
            )
        })
    }
    private var activePopup: (context: WKWebExtensionContext, action: WKWebExtension.Action, popover: NSPopover)?
    private var popupWindows: [ExtensionPopupWindowController] = []
    var onRegistryChanged: (() -> Void)?
    var onInitialRestoreCompleted: (() -> Void)?
    #if VERTICAL_ISOLATED_BUILD
    var qaPhaseLogger: ((String) -> Void)?
    #endif
    private(set) var hasCompletedInitialRestore = true
    private var initialRestorePending = 0
    private var bundledConsentDeclinedDuringInstall = false
    private var configured = false
    private var extensionsDirectory: URL?
    private var persistenceFile: URL?
    private var writable = false
    private var busy: Set<String> = []
    private var closingPopovers: Set<ObjectIdentifier> = []
    private var sessionRulesGiven: Set<String> = []
    private var sessionRulesSpilled: Set<String> = []
    private var contextLoadTimes: [String: Date] = [:]
    private var pendingFocusReplays = ExtensionFocusReplay.Pending()
    private var iconPathCache: [String: String] = [:]

    private enum Source: String { case publisherCRX3, developmentFolder }
    private struct Staged {
        let info: StagedExtensionInfo
        let directory: URL
        let source: Source
        let freshTrial: Bool
        let permissions: Set<WKWebExtension.Permission>
        let hosts: Set<WKWebExtension.MatchPattern>
    }
    private var stagedExtensions: [String: Staged] = [:]

    override init() {
        let extConfig = WKWebExtensionController.Configuration.nonPersistent()
        self.controller = WKWebExtensionController(configuration: extConfig)
        super.init()
        self.controller.delegate = self
        ExtensionTrim.start()
        NotificationCenter.default.addObserver(self, selector: #selector(popupWillClose(_:)),
                                               name: NSPopover.willCloseNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(popupDidClose(_:)),
                                               name: NSPopover.didCloseNotification, object: nil)
    }

    func setup(profile: BrowserProfile, dataStore: WKWebsiteDataStore) {
        guard !configured else { return }
        configured = true
        let configuration: WKWebExtensionController.Configuration
        #if VERTICAL_ISOLATED_BUILD
        let qaDefaultController = profile.isQA && dataStore.isPersistent
            && Bundle.main.bundleIdentifier == "com.vertical.webkit.qa"
            && CommandLine.arguments.contains("--qa-bw-toolbar-default-controller")
        #else
        let qaDefaultController = false
        #endif
        if !qaDefaultController, let id = profile.extensionStoreID {
            configuration = dataStore.isPersistent ? .init(identifier: id) : .nonPersistent()
        } else {
            configuration = .default()
        }
        configuration.defaultWebsiteDataStore = dataStore
        #if VERTICAL_ISOLATED_BUILD
        let useConfiguredUA = !CommandLine.arguments.contains("--qa-bitwarden-stock-ua")
        #else
        let useConfiguredUA = true
        #endif
        if useConfiguredUA, let appName = GoogleSearchUserAgent.safariApplicationName {
            let webCfg = configuration.webViewConfiguration ?? WKWebViewConfiguration()
            webCfg.applicationNameForUserAgent = appName
            configuration.webViewConfiguration = webCfg
        }
        controller = WKWebExtensionController(configuration: configuration)
        controller.delegate = self
        ExtensionCompatibilityEngine.shared.onReportUpdated = { [weak self] _ in
            guard let self else { return }
            self.presentationRevision &+= 1
            self.onRegistryChanged?()
        }
        ExtensionCompatibilityEngine.shared.onQuarantineRequested = { [weak self] id, _ in
            try? self?.setExtensionEnabled(id: id, enabled: false)
        }
        extensionsDirectory = profile.root?.appendingPathComponent("Extensions", isDirectory: true)
        persistenceFile = profile.root?.appendingPathComponent("extensions.json")
        guard let directory = extensionsDirectory, let file = persistenceFile else { return }
        do {
            try createDirectory(directory)
            if FileManager.default.fileExists(atPath: file.path) {
                let data = try Data(contentsOf: file)
                guard let records = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
                    throw CRXError.registryUnavailable
                }
                extensionsData = records
            }
            writable = true
        } catch {
            NSLog("Vertical: extension registry unavailable (code %ld)", (error as NSError).code)
            return
        }

        migrateLegacyBundledForkIfNeeded(in: directory)
        deduplicateBundledAdblockerIfNeeded(in: directory)

        busy = Set(extensionsData.keys)
        let enabledCount = extensionsData.values.filter { ($0["enabled"] as? Bool ?? true) }.count
        initialRestorePending = enabledCount
        hasCompletedInitialRestore = enabledCount == 0
        for (id, record) in extensionsData {
            let isInitiallyEnabled = record["enabled"] as? Bool ?? true
            Task { @MainActor in
                defer {
                    busy.remove(id)
                    if isInitiallyEnabled {
                        initialRestorePending = max(0, initialRestorePending - 1)
                        if initialRestorePending == 0 && !hasCompletedInitialRestore {
                            hasCompletedInitialRestore = true
                            #if VERTICAL_ISOLATED_BUILD
                            qaPhaseLogger?("ubolInitialRestoreCompleted")
                            #endif
                            onInitialRestoreCompleted?()
                            onInitialRestoreCompleted = nil
                        }
                    }
                    onRegistryChanged?()
                }
                do {
                    let url = try managedURL(for: id, record: record)
                    let isDevFolder = (record["source"] as? String) == Source.developmentFolder.rawValue
                    let alreadyAdapted = (record["isAdapted"] as? Bool) == true
                    if (!isDevFolder || alreadyAdapted),
                       FileManager.default.isWritableFile(atPath: url.path),
                       ExtensionAdaptationLayer.ensureCurrentAdaptation(in: url, extensionId: id) {
                        var updated = extensionsData[id] ?? record
                        updated["isAdapted"] = true
                        updated["adaptationVersion"] = ExtensionAdaptationLayer.adaptationVersion
                        extensionsData[id] = updated
                        try? persist(extensionsData)
                    }
                    let context = try await makeContext(url: url, record: extensionsData[id] ?? record)
                    let enabled = record["enabled"] as? Bool ?? true
                    if enabled {
                        try controller.load(context)
                        #if VERTICAL_ISOLATED_BUILD
                        qaPhaseLogger?("extContextLoaded_\(id)")
                        #endif
                        ExtensionCompatibilityEngine.shared.observe(context: context, extensionID: id)
                        wakeBackgroundContent(for: context)
                    }
                    contexts[id] = context
                } catch {
                    NSLog("Vertical: could not restore extension %@ (code %ld)", id, (error as NSError).code)
                }
            }
        }
        installBundledStockUBOLIfNeeded()
    }

    private func migrateLegacyBundledForkIfNeeded(in directory: URL) {
        let legacyID = "vertical-ubol-fork"
        guard let legacy = extensionsData[legacyID] else { return }
        let legacyPath = legacy["path"] as? String ?? ""
        let legacyManifest = (legacyPath as NSString).appendingPathComponent("manifest.json")
        let isBrokenOrBundle = !FileManager.default.fileExists(atPath: legacyManifest)
            || !legacyPath.hasPrefix(directory.resolvingSymlinksInPath().path)
        guard isBrokenOrBundle else { return }

        extensionsData.removeValue(forKey: legacyID)
        let stockID = Self.defaultAdblockerID
        if extensionsData[stockID] == nil,
           let bundledURL = Bundle.main.url(forResource: "ubol-stock", withExtension: nil, subdirectory: "BundledExtensions"),
           FileManager.default.fileExists(atPath: bundledURL.appendingPathComponent("manifest.json").path) {
            do {
                let installDir = directory.appendingPathComponent(stockID, isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try createDirectory(installDir.deletingLastPathComponent())
                try FileManager.default.copyItem(at: bundledURL, to: installDir)
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: installDir, sourceCRXData: Data(), extensionId: stockID)
                let wasEnabled = legacy["enabled"] as? Bool ?? true
                let allowedPerms = [
                    WKWebExtension.Permission.activeTab.rawValue,
                    WKWebExtension.Permission.alarms.rawValue,
                    WKWebExtension.Permission.declarativeNetRequest.rawValue,
                    WKWebExtension.Permission.storage.rawValue,
                    WKWebExtension.Permission.unlimitedStorage.rawValue
                ]
                extensionsData[stockID] = [
                    "id": stockID,
                    "name": "uBlock Origin Lite",
                    "version": "2026.1127.1828",
                    "path": installDir.path,
                    "enabled": wasEnabled,
                    "source": Source.developmentFolder.rawValue,
                    "isAdapted": true,
                    "adaptationVersion": ExtensionAdaptationLayer.adaptationVersion,
                    "runtimeID": stockID,
                    "baseURL": "webkit-extension://\(stockID)/",
                    "requestedPermissions": allowedPerms,
                    "requestedPatterns": [],
                    "allSitesConsentResolved": false
                ]
                let marker = directory.appendingPathComponent(".bundled-ubol-installed")
                try? Data().write(to: marker, options: .atomic)
            } catch {
                NSLog("Vertical: could not migrate legacy bundled fork to stock uBOL: %@", error.localizedDescription)
            }
        }
        try? persist(extensionsData)
    }

    private func deduplicateBundledAdblockerIfNeeded(in directory: URL) {
        let stockID = Self.defaultAdblockerID
        let cwsUbolID = "ddkjiahejlhfcafbddmgiahcphecmpfh"
        guard let stock = extensionsData[stockID],
              (stock["enabled"] as? Bool ?? true),
              let redundant = extensionsData[cwsUbolID],
              (redundant["source"] as? String) == Source.publisherCRX3.rawValue else {
            return
        }
        extensionsData.removeValue(forKey: cwsUbolID)
        ExtensionCompatibilityEngine.shared.removeAllState(for: cwsUbolID)
        if let url = try? managedURL(for: cwsUbolID, record: redundant) {
            try? FileManager.default.removeItem(at: url)
        }
        try? persist(extensionsData)
    }

    private func installBundledStockUBOLIfNeeded() {
        let id = "ubol-stock-default"
        guard writable,
              let directory = extensionsDirectory,
              let bundledURL = Bundle.main.url(forResource: "ubol-stock", withExtension: nil, subdirectory: "BundledExtensions"),
              FileManager.default.fileExists(atPath: bundledURL.appendingPathComponent("manifest.json").path) else {
            return
        }
        let marker = directory.appendingPathComponent(".bundled-ubol-installed")
        if FileManager.default.fileExists(atPath: marker.path) {
            return
        }
        let hasExistingAdblocker = extensionsData[id] != nil
            || extensionsData["vertical-ubol-fork"] != nil
            || extensionsData.values.contains { (($0["name"] as? String) ?? "").localizedCaseInsensitiveContains("uBlock Origin Lite") }
        if hasExistingAdblocker {
            try? Data().write(to: marker, options: .atomic)
            return
        }
        busy.insert(id)
        initialRestorePending += 1
        hasCompletedInitialRestore = false
        Task { @MainActor in
            defer {
                busy.remove(id)
                initialRestorePending = max(0, initialRestorePending - 1)
                if initialRestorePending == 0 && !hasCompletedInitialRestore {
                    hasCompletedInitialRestore = true
                    onInitialRestoreCompleted?()
                    onInitialRestoreCompleted = nil
                }
                onRegistryChanged?()
            }
            let parent = directory.appendingPathComponent(id, isDirectory: true)
            let installDir = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let staging = parent.appendingPathComponent(".staging-" + installDir.lastPathComponent, isDirectory: true)
            let worker = Task.detached(priority: .utility) {
                let files = FileManager.default
                defer { try? files.removeItem(at: staging) }
                try Task.checkCancellation()
                try files.createDirectory(at: parent, withIntermediateDirectories: true,
                                          attributes: [.posixPermissions: 0o700])
                try files.copyItem(at: bundledURL, to: staging)
                _ = try ExtensionAdaptationLayer.adaptIfNeeded(directory: staging, sourceCRXData: Data(), extensionId: id)
                try Task.checkCancellation()
                try files.moveItem(at: staging, to: installDir)
            }
            do {
                try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                let ext = try await WKWebExtension(resourceBaseURL: installDir)
                // Grant only non-host standard DNR/storage/alarms permissions on first run;
                // never grant blanket <all_urls> host access without explicit user consent.
                let allowedDefaultPerms: Set<String> = [
                    WKWebExtension.Permission.activeTab.rawValue,
                    WKWebExtension.Permission.alarms.rawValue,
                    WKWebExtension.Permission.declarativeNetRequest.rawValue,
                    WKWebExtension.Permission.storage.rawValue,
                    WKWebExtension.Permission.unlimitedStorage.rawValue
                ]
                let grantedPerms = ext.requestedPermissions.map(\.rawValue).filter { allowedDefaultPerms.contains($0) }.sorted()
                var record: [String: Any] = [
                    "id": id,
                    "name": ext.displayName ?? "uBlock Origin Lite",
                    "version": ext.version ?? "2026.1127.1828",
                    "path": installDir.path,
                    "enabled": true,
                    "source": Source.developmentFolder.rawValue,
                    "isAdapted": true,
                    "adaptationVersion": ExtensionAdaptationLayer.adaptationVersion,
                    "runtimeID": id,
                    "baseURL": "webkit-extension://\(id)/",
                    "requestedPermissions": grantedPerms,
                    "requestedPatterns": []
                ]
                let context = try await makeContext(url: installDir, record: record)
                try Task.checkCancellation()
                if bundledConsentDeclinedDuringInstall { record["allSitesConsentResolved"] = true }
                var records = self.extensionsData
                records[id] = record
                try self.updateContext(from: nil, to: context, records: records)
                self.contexts[id] = context
                self.reloadExtensionInIsolatedScopes(id: id, record: record)
                try? Data().write(to: marker, options: .atomic)
                ExtensionCompatibilityEngine.shared.observe(context: context, extensionID: id)
                self.wakeBackgroundContent(for: context)
                ExtensionTrim.rulesBuilt()
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: installDir)
            } catch {
                NSLog("Vertical: could not install default stock uBOL (code %ld)", (error as NSError).code)
            }
        }
    }

    static let defaultAdblockerID = "ubol-stock-default"
    static let cwsAdblockerID = "ddkjiahejlhfcafbddmgiahcphecmpfh"

    /// Returns true when bundled or CWS uBlock Origin Lite is enabled, loaded, and has access to `url`.
    func isAdblockerActive(for url: URL) -> Bool {
        for id in [Self.defaultAdblockerID, Self.cwsAdblockerID] {
            guard let rec = extensionsData[id],
                  (rec["enabled"] as? Bool ?? true),
                  let ctx = contexts[id],
                  ctx.isLoaded,
                  ctx.hasAccess(to: url) else {
                continue
            }
            return true
        }
        return false
    }

    /// Returns true when bundled or CWS uBlock Origin Lite is enabled, loaded, and granted all-sites access.
    func hasActiveAdblockerWithAllSitesAccess() -> Bool {
        for id in [Self.defaultAdblockerID, Self.cwsAdblockerID] {
            guard let rec = extensionsData[id],
                  (rec["enabled"] as? Bool ?? true),
                  let ctx = contexts[id],
                  ctx.isLoaded else {
                continue
            }
            let hosts = Set(rec["requestedPatterns"] as? [String] ?? [])
                .union(rec["grantedOptionalPatterns"] as? [String] ?? [])
            if hosts.contains("<all_urls>") || hosts.contains("*://*/*") {
                return true
            }
        }
        return false
    }

    /// Returns true when bundled or CWS uBlock Origin Lite is enabled with all-sites access
    /// in the persisted registry, even while initial context restoration is still completing.
    func hasConfiguredAdblockerWithAllSitesAccess() -> Bool {
        for id in [Self.defaultAdblockerID, Self.cwsAdblockerID] {
            guard let rec = extensionsData[id],
                  (rec["enabled"] as? Bool ?? true) else {
                continue
            }
            let hosts = Set(rec["requestedPatterns"] as? [String] ?? [])
                .union(rec["grantedOptionalPatterns"] as? [String] ?? [])
            if hosts.contains("<all_urls>") || hosts.contains("*://*/*") {
                return true
            }
        }
        return false
    }

    func needsFirstRunAdblockConsent() -> Bool {
        guard let rec = extensionsData[Self.defaultAdblockerID],
              (rec["enabled"] as? Bool ?? true),
              (rec["allSitesConsentResolved"] as? Bool ?? false) == false else {
            return false
        }
        let hosts = Set(rec["requestedPatterns"] as? [String] ?? [])
            .union(rec["grantedOptionalPatterns"] as? [String] ?? [])
        return !hosts.contains("<all_urls>") && !hosts.contains("*://*/*")
    }

    func markFirstRunConsentDeclined() {
        guard var rec = extensionsData[Self.defaultAdblockerID] else {
            if busy.contains(Self.defaultAdblockerID) { bundledConsentDeclinedDuringInstall = true }
            return
        }
        rec["allSitesConsentResolved"] = true
        var records = extensionsData
        records[Self.defaultAdblockerID] = rec
        do {
            try persist(records)
            extensionsData = records
            onRegistryChanged?()
        } catch {
            NSLog("Vertical: could not persist declined consent: %@", error.localizedDescription)
        }
    }

    private func applySiteAccessChange(
        id: String,
        mutate: (_ rec: inout [String: Any], _ perms: inout Set<String>, _ hosts: inout Set<String>) -> Void
    ) async throws {
        guard var rec = extensionsData[id] else { throw CRXError.registryUnavailable }
        let url = try managedURL(for: id, record: rec)
        var perms = Set(rec["requestedPermissions"] as? [String] ?? [])
        var hosts = Set(rec["requestedPatterns"] as? [String] ?? [])
        mutate(&rec, &perms, &hosts)
        let optionalHosts = Set(rec["grantedOptionalPatterns"] as? [String] ?? [])
        if hosts.isEmpty && optionalHosts.isEmpty {
            perms.remove(WKWebExtension.Permission.declarativeNetRequestWithHostAccess.rawValue)
            if contexts[id]?.webExtension.requestedPermissions.contains(.scripting) != true {
                perms.remove(WKWebExtension.Permission.scripting.rawValue)
            }
        }
        rec["requestedPermissions"] = perms.sorted()
        rec["requestedPatterns"] = hosts.sorted()
        rec["allSitesConsentResolved"] = true
        var records = extensionsData
        records[id] = rec
        let existing = contexts[id]
        let candidate = try await makeContext(url: url, record: rec)
        try updateContext(from: existing, to: candidate, records: records)
        contexts[id] = candidate
        reloadExtensionInIsolatedScopes(id: id, record: rec)
        ExtensionCompatibilityEngine.shared.observe(context: candidate, extensionID: id)
        if rec["enabled"] as? Bool ?? true {
            wakeBackgroundContent(for: candidate)
        }
        ExtensionTrim.rulesBuilt()
    }

    func setAllSitesAccess(id: String, granted: Bool) async throws {
        try await applySiteAccessChange(id: id) { _, perms, hosts in
            if granted {
                perms.insert(WKWebExtension.Permission.declarativeNetRequestWithHostAccess.rawValue)
                perms.insert(WKWebExtension.Permission.scripting.rawValue)
                hosts.insert("<all_urls>")
            } else {
                hosts.remove("<all_urls>")
                hosts.remove("*://*/*")
            }
        }
    }

    func setSiteAccess(id: String, host: String, granted: Bool) async throws {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { throw CRXError.registryUnavailable }
        let pattern = "*://\(normalized)/*"
        try await applySiteAccessChange(id: id) { _, perms, hosts in
            if granted {
                perms.insert(WKWebExtension.Permission.declarativeNetRequestWithHostAccess.rawValue)
                perms.insert(WKWebExtension.Permission.scripting.rawValue)
                hosts.insert(pattern)
            } else {
                hosts.remove(pattern)
            }
        }
    }

    #if VERTICAL_UBO
    func loadUBlockCandidate(profile: BrowserProfile) async {
        defer { onRegistryChanged?() }
        await UBlockCandidate.shared.load(controller: controller, profile: profile) { context in
            contexts[UBlockCandidate.identifier] = context
        }
    }
    #endif
    private func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func persist(_ records: [String: [String: Any]]) throws {
        guard writable, let file = persistenceFile else { throw CRXError.registryUnavailable }
        let data = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: file, options: .atomic)
    }

    private func managedURL(for id: String, record: [String: Any]) throws -> URL {
        guard !id.isEmpty, id != ".", id != "..", !id.contains("/"),
              let directory = extensionsDirectory?.resolvingSymlinksInPath(),
              let path = record["path"] as? String else { throw CRXError.registryUnavailable }
        let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let allowedParent = directory.appendingPathComponent(id, isDirectory: true)
        guard url.path == allowedParent.path ||
                (url.deletingLastPathComponent().path == allowedParent.path && UUID(uuidString: url.lastPathComponent) != nil)
        else { throw CRXError.registryUnavailable }
        return url
    }

    func stageExtensionFromCRX(fileURL: URL, expectedId: String? = nil) async throws -> StagedExtensionInfo {
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else {
            throw CRXError.invalidHeader
        }
        guard size <= CRXPackageHelper.maxPackageBytes else { throw CRXError.packageTooLarge(size) }
        let data = try Data(contentsOf: fileURL)
        return try await stageExtensionFromData(data, expectedId: expectedId)
    }

    func stageExtensionFromWebStore(input: String) async throws -> StagedExtensionInfo {
        let (data, extId) = try await CRXPackageHelper.downloadFromChromeWebStore(input: input)
        return try await stageExtensionFromData(data, expectedId: extId)
    }

    func stageExtensionFromData(_ data: Data, expectedId: String? = nil, freshTrial: Bool = false) async throws -> StagedExtensionInfo {
        guard data.count <= CRXPackageHelper.maxPackageBytes else { throw CRXError.packageTooLarge(data.count) }
        let directory = try stagingDirectory()
        let extractedDir = directory.appendingPathComponent("resources", isDirectory: true)
        try createDirectory(extractedDir)
        do {
            let rawInfo = try CRXPackageHelper.extractAndInspect(crxData: data, expectedId: expectedId, stagingDir: extractedDir)
            let crxHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            try data.write(to: directory.appendingPathComponent("original.crx"), options: .atomic)
            let adapted = try ExtensionAdaptationLayer.adaptIfNeeded(
                directory: extractedDir,
                sourceCRXData: data,
                extensionId: rawInfo.id
            )
            let info = StagedExtensionInfo(
                id: rawInfo.id, name: rawInfo.name, version: rawInfo.version, description: rawInfo.description,
                manifestVersion: rawInfo.manifestVersion, permissions: rawInfo.permissions,
                optionalPermissions: rawInfo.optionalPermissions, unsupportedPermissions: rawInfo.unsupportedPermissions,
                hostPermissions: rawInfo.hostPermissions, icons: rawInfo.icons,
                stagingPath: rawInfo.stagingPath, isUpdate: rawInfo.isUpdate, currentVersion: rawInfo.currentVersion,
                adaptationSummary: adapted?.summary, sourceSHA256: crxHash
            )
            return try await stage(info: info, directory: directory, source: .publisherCRX3, freshTrial: freshTrial)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func stageFreshBitwardenTrial() async throws -> StagedExtensionInfo {
        let id = BitwardenPopupDiagnostics.extensionID
        let input = "https://chromewebstore.google.com/detail/bitwarden-password-manager/" + id
        let (data, downloadedId) = try await CRXPackageHelper.downloadFromChromeWebStore(input: input)
        guard downloadedId == id else { throw CRXError.invalidReplacement }
        return try await stageExtensionFromData(data, expectedId: id, freshTrial: true)
    }

    func stageExtensionFromFolder(folderURL: URL) async throws -> StagedExtensionInfo {
        let directory = try stagingDirectory()
        let snapshot = directory.appendingPathComponent("resources", isDirectory: true)
        do {
            try CRXPackageHelper.validateDirectory(folderURL)
            try FileManager.default.copyItem(at: folderURL, to: snapshot)
            try CRXPackageHelper.validateDirectory(snapshot)
            // A developer folder never claims an ID from its manifest or replaces a signed package.
            let fingerprint = CRXPackageHelper.computeExtensionId(fromPublicKey: Data(folderURL.resolvingSymlinksInPath().path.utf8))
            let info = try CRXPackageHelper.inspectExtractedDirectory(directory: snapshot, extensionId: "local-\(fingerprint)")
            return try await stage(info: info, directory: directory, source: .developmentFolder)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private func stagingDirectory() throws -> URL {
        guard writable, let parent = extensionsDirectory else { throw CRXError.registryUnavailable }
        let directory = parent.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try createDirectory(directory)
        return directory
    }

    private func stage(info: StagedExtensionInfo, directory: URL, source: Source, freshTrial: Bool = false) async throws -> StagedExtensionInfo {
        guard !busy.contains(info.id), stagedExtensions[info.id] == nil else { throw CRXError.transactionInProgress }
        let resources = URL(fileURLWithPath: info.stagingPath, isDirectory: true)
        let ext = try await WKWebExtension(resourceBaseURL: resources)
        guard !busy.contains(info.id), stagedExtensions[info.id] == nil else { throw CRXError.transactionInProgress }
        let current = extensionsData[info.id]
        try validateReplacement(info, source: source, current: current, freshTrial: freshTrial)
        let permissions = Set(info.permissions).union(ext.requestedPermissions.map(\.rawValue)).sorted()
        let hosts = Set(info.hostPermissions).union(ext.requestedPermissionMatchPatterns.map(\.string)).sorted()
        let disclosed = StagedExtensionInfo(
            id: info.id, name: ext.displayName ?? info.name, version: info.version, description: info.description,
            manifestVersion: info.manifestVersion, permissions: permissions, optionalPermissions: info.optionalPermissions,
            unsupportedPermissions: info.unsupportedPermissions, hostPermissions: hosts, icons: info.icons,
            stagingPath: info.stagingPath, isUpdate: current != nil && !freshTrial, currentVersion: current?["version"] as? String,
            adaptationSummary: info.adaptationSummary, sourceSHA256: info.sourceSHA256
        )
        stagedExtensions[info.id] = Staged(info: disclosed, directory: directory, source: source, freshTrial: freshTrial,
                                            permissions: ext.requestedPermissions, hosts: ext.requestedPermissionMatchPatterns)
        return disclosed
    }

    private func validateReplacement(_ info: StagedExtensionInfo, source: Source, current: [String: Any]?, freshTrial: Bool = false) throws {
        if freshTrial {
            guard info.id == BitwardenPopupDiagnostics.extensionID, source == .publisherCRX3,
                  let current, current["archivedBitwarden"] == nil, current["retiredBitwardenTrial"] == nil,
                  contexts[info.id] != nil,
                  current["source"] as? String != Source.developmentFolder.rawValue,
                  let oldString = current["version"] as? String,
                  let old = CRXPackageHelper.versionParts(oldString),
                  let new = CRXPackageHelper.versionParts(info.version),
                  !new.lexicographicallyPrecedes(old), info.adaptationSummary != nil else { throw CRXError.invalidReplacement }
            return
        }
        guard let current else { return }
        guard current["archivedBitwarden"] == nil else { throw CRXError.invalidReplacement }
        let recordedSource = current["source"] as? String
        guard recordedSource == source.rawValue || (recordedSource == nil && source == .publisherCRX3),
              let oldVersion = current["version"] as? String, let old = CRXPackageHelper.versionParts(oldVersion),
              let new = CRXPackageHelper.versionParts(info.version), old.lexicographicallyPrecedes(new)
        else { throw CRXError.invalidReplacement }
    }

    func cancelStagedExtension(_ info: StagedExtensionInfo) {
        guard let staged = stagedExtensions[info.id], staged.info.stagingPath == info.stagingPath else { return }
        stagedExtensions.removeValue(forKey: info.id)
        try? FileManager.default.removeItem(at: staged.directory)
    }

    /// Call only after the user accepted the permissions shown for this exact staging ticket.
    @discardableResult
    func confirmInstallExtension(_ info: StagedExtensionInfo, enableImmediately: Bool = true) async throws -> [String: Any] {
        let id = info.id
        guard let staged = stagedExtensions[id], staged.info.stagingPath == info.stagingPath,
              let parent = extensionsDirectory else { throw CRXError.registryUnavailable }
        guard busy.insert(id).inserted else { throw CRXError.transactionInProgress }
        defer {
            busy.remove(id)
            cancelStagedExtension(info)
        }

        let previous = extensionsData[id]
        try validateReplacement(staged.info, source: staged.source, current: previous, freshTrial: staged.freshTrial)
        if let previous, (previous["enabled"] as? Bool ?? true), contexts[id] == nil {
            // Keep the known registered version on disk when its live context could not be recovered.
            throw CRXError.registryUnavailable
        }
        let idDirectory = parent.appendingPathComponent(id, isDirectory: true)
        try createDirectory(idDirectory)
        guard idDirectory.resolvingSymlinksInPath().deletingLastPathComponent().path == parent.resolvingSymlinksInPath().path,
              idDirectory.resolvingSymlinksInPath().lastPathComponent == id else {
            throw CRXError.registryUnavailable
        }
        let revision = idDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.moveItem(at: URL(fileURLWithPath: staged.info.stagingPath, isDirectory: true), to: revision)
        var keepRevision = false
        defer { if !keepRevision { try? FileManager.default.removeItem(at: revision) } }
        let stagedOriginalCRX = staged.directory.appendingPathComponent("original.crx")
        if FileManager.default.fileExists(atPath: stagedOriginalCRX.path) {
            if staged.freshTrial {
                try FileManager.default.moveItem(at: stagedOriginalCRX,
                                                 to: revision.appendingPathComponent("original.crx"))
            } else {
                let archivedCRX = idDirectory.appendingPathComponent("original.crx")
                try? FileManager.default.removeItem(at: archivedCRX)
                try? FileManager.default.moveItem(at: stagedOriginalCRX, to: archivedCRX)
            }
        }

        // Keep the live identity on upgrade. Fresh installations get a durable identity.
        let oldContext = contexts[id]
        let enabled = staged.freshTrial ? enableImmediately : previous?["enabled"] as? Bool ?? enableImmediately
        let newIdentity = staged.freshTrial ? UUID().uuidString.lowercased() : nil
        var record = staged.freshTrial ? [:] : previous ?? [:]
        if staged.freshTrial, var archived = previous {
            if let oldContext {
                archived["runtimeID"] = oldContext.uniqueIdentifier
                archived["baseURL"] = oldContext.baseURL.absoluteString
            }
            record["archivedBitwarden"] = archived
        }
        var merged: [String: Any] = [
            "id": id, "name": staged.info.name, "version": staged.info.version, "description": staged.info.description,
            "enabled": enabled, "path": revision.path, "source": staged.source.rawValue,
            "runtimeID": newIdentity ?? oldContext?.uniqueIdentifier ?? (record["runtimeID"] as? String ?? id),
            "baseURL": newIdentity.map { "webkit-extension://\($0)/" } ?? oldContext?.baseURL.absoluteString ?? (record["baseURL"] as? String ?? "webkit-extension://\(id)/"),
            "requestedPermissions": staged.permissions.map(\.rawValue).sorted(),
            "requestedPatterns": staged.hosts.map(\.string).sorted(),
            "isAdapted": staged.info.adaptationSummary != nil
        ]
        if staged.info.adaptationSummary != nil {
            merged["adaptationVersion"] = ExtensionAdaptationLayer.adaptationVersion
        }
        if let sha = staged.info.sourceSHA256 {
            merged["sourceSHA256"] = sha
        }
        record.merge(merged) { _, value in value }
        let candidate = try await makeContext(url: revision, record: record)
        guard candidate.webExtension.manifest["version"] as? String == staged.info.version,
              candidate.webExtension.requestedPermissions == staged.permissions,
              candidate.webExtension.requestedPermissionMatchPatterns == staged.hosts else {
            throw CRXError.invalidReplacement
        }

        var records = extensionsData
        records[id] = record
        do {
            try updateContext(from: oldContext, to: enabled ? candidate : nil, records: records)
        } catch {
            keepRevision = candidate.isLoaded
            throw error
        }
        keepRevision = true
        contexts[id] = candidate
        reloadExtensionInIsolatedScopes(id: id, record: record)
        ExtensionCompatibilityEngine.shared.registerManifestAssessment(
            extensionID: id,
            unsupportedPermissions: staged.info.unsupportedPermissions
        )
        if staged.freshTrial { ExtensionCompatibilityEngine.shared.resetRuntimeState(for: id) }
        if enabled {
            ExtensionCompatibilityEngine.shared.observe(context: candidate, extensionID: id)
            wakeBackgroundContent(for: candidate)
        } else {
            ExtensionCompatibilityEngine.shared.unobserve(extensionID: id)
        }

        // Legacy packages may contain this revision as a child. Leave legacy resources in place.
        if !staged.freshTrial, let previous, let oldURL = try? managedURL(for: id, record: previous),
           oldURL.deletingLastPathComponent().path == idDirectory.resolvingSymlinksInPath().path {
            try? FileManager.default.removeItem(at: oldURL)
        }
        return record
    }

    private func makeContext(url: URL, record: [String: Any], isolatedScopeID: UUID? = nil) async throws -> WKWebExtensionContext {
        #if VERTICAL_ISOLATED_BUILD
        let traceStart = CommandLine.arguments.contains("--qa-startup-timing")
            ? ProcessInfo.processInfo.systemUptime : nil
        defer {
            if let traceStart {
                let elapsed = (ProcessInfo.processInfo.systemUptime - traceStart) * 1_000
                fputs("[STARTUP_EXTENSION] context_ms=\(elapsed)\n", stderr)
            }
        }
        #endif
        let ext = try await WKWebExtension(resourceBaseURL: url)
        let context = WKWebExtensionContext(for: ext)
        if let id = record["runtimeID"] as? String, !id.isEmpty {
            context.uniqueIdentifier = isolatedScopeID.map { "\(id)#\($0.uuidString)" } ?? id
        } else if let isolatedScopeID {
            context.uniqueIdentifier = "\(context.uniqueIdentifier)#\(isolatedScopeID.uuidString)"
        }
        if isolatedScopeID == nil, let rawBaseURL = record["baseURL"] as? String {
            guard let baseURL = URL(string: rawBaseURL), baseURL.scheme == "webkit-extension",
                  let host = baseURL.host, SiteIdentity.host(host) == host,
                  baseURL.user == nil, baseURL.password == nil, baseURL.port == nil else {
                throw CRXError.registryUnavailable
            }
            context.baseURL = baseURL
        }
        let permissions = Set(record["requestedPermissions"] as? [String] ?? [])
        let hosts = Set(record["requestedPatterns"] as? [String] ?? [])
        let grantedOptionalPerms = Set(record["grantedOptionalPermissions"] as? [String] ?? [])
        let grantedOptionalHosts = Set(record["grantedOptionalPatterns"] as? [String] ?? [])
        for permission in ext.requestedPermissions where permissions.contains(permission.rawValue) {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        // Adapted from driceroland/Search (MIT): WebKit requires declarativeNetRequestWithHostAccess
        // to execute redirect/modifyHeaders rules on granted hosts. Only grant it when host patterns
        // have actually been consented to by the user.
        if ext.requestedPermissions.contains(.declarativeNetRequest),
           permissions.contains(WKWebExtension.Permission.declarativeNetRequest.rawValue),
           (!hosts.isEmpty || !grantedOptionalHosts.isEmpty) {
            context.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
        }
        for host in ext.requestedPermissionMatchPatterns where hosts.contains(host.string) {
            context.setPermissionStatus(.grantedExplicitly, for: host)
        }
        for permission in ext.optionalPermissions where grantedOptionalPerms.contains(permission.rawValue) {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for host in ext.optionalPermissionMatchPatterns where grantedOptionalHosts.contains(host.string) {
            context.setPermissionStatus(.grantedExplicitly, for: host)
        }
        if (record["source"] as? String) == Source.publisherCRX3.rawValue,
           (grantedOptionalPerms.contains(WKWebExtension.Permission.nativeMessaging.rawValue)
            || permissions.contains(WKWebExtension.Permission.nativeMessaging.rawValue)),
           let extID = record["id"] as? String {
            let expectedVer = (record["version"] as? String) ?? ""
            let expectedSHA = record["sourceSHA256"] as? String
            let uid = context.uniqueIdentifier
            let objID = ObjectIdentifier(context)
            Task { @MainActor [weak context] in
                guard context != nil else { return }
                _ = try? await NativeMessagingBridge.shared.verifyExtensionIntegrityIfNeeded(
                    contextUniqueID: uid,
                    contextObjectID: objID,
                    extensionID: extID,
                    expectedVersion: expectedVer,
                    installedDirectory: url,
                    expectedCRXSHA256: expectedSHA
                )
            }
        }
        return context
    }

    /// Publish only after WebKit and the atomic registry write both succeed.
    private func updateContext(from previous: WKWebExtensionContext?, to candidate: WKWebExtensionContext?,
                               records: [String: [String: Any]]) throws {
        let previousWasLoaded = previous?.isLoaded == true
        if let previous {
            let prevUID = previous.uniqueIdentifier
            NativeMessagingBridge.shared.closeSessions(forContextUniqueID: prevUID)
            NativeMessagingBridge.shared.invalidateIntegrity(forContextUniqueID: prevUID)
            ExtensionOffscreen.close(for: prevUID)
            ExtensionWatch.workerGone(of: prevUID)
            ExtensionSocket.closeAll(for: previous)
            sessionRulesGiven.remove(prevUID)
            sessionRulesSpilled.remove(prevUID)
            contextLoadTimes.removeValue(forKey: prevUID)
            if activePopup?.context === previous || ExtensionPopupHost.shared.extensionID == prevUID {
                closeActivePopup()
            }
            closePopupWindows(forExtensionID: prevUID)
            pendingFocusReplays.invalidate(ObjectIdentifier(previous))
            if previousWasLoaded { try controller.unload(previous) }
        }
        do {
            if let candidate {
                try controller.load(candidate)
                contextLoadTimes[candidate.uniqueIdentifier] = Date()
            }
            try persist(records)
        } catch {
            do {
                if let candidate, candidate.isLoaded { try controller.unload(candidate) }
                if let previous, previousWasLoaded { try controller.load(previous) }
            } catch {
                throw CRXError.rollbackFailed(error.localizedDescription)
            }
            throw error
        }
        extensionsData = records
    }

    func setExtensionEnabled(id: String, enabled: Bool) throws {
        #if VERTICAL_UBO
        if id == UBlockCandidate.identifier, UBlockCandidate.package != nil {
            try UBlockCandidate.shared.setEnabled(enabled, controller: controller)
            if enabled {
                Task { await loadUBlockCandidate(profile: .current) }
            } else {
                contexts.removeValue(forKey: id)
                if ExtensionPopupHost.shared.extensionID == id { ExtensionPopupHost.shared.close() }
            }
            onRegistryChanged?()
            return
        }
        #endif
        guard !busy.contains(id), stagedExtensions[id] == nil else { throw CRXError.transactionInProgress }
        guard let context = contexts[id], var record = extensionsData[id] else { throw CRXError.registryUnavailable }
        let recordedEnabled = record["enabled"] as? Bool ?? true
        guard context.isLoaded != enabled || recordedEnabled != enabled else { return }
        record["enabled"] = enabled
        var records = extensionsData
        records[id] = record
        try updateContext(from: enabled ? nil : context, to: enabled && !context.isLoaded ? context : nil, records: records)
        if enabled {
            ExtensionCompatibilityEngine.shared.resetRuntimeState(for: id)
            ExtensionCompatibilityEngine.shared.observe(context: context, extensionID: id)
            wakeBackgroundContent(for: context)
        } else {
            ExtensionCompatibilityEngine.shared.unobserve(extensionID: id)
        }
        for scope in isolatedScopes.values {
            if enabled {
                if let scopedCtx = scope.contexts[id] {
                    if !scopedCtx.isLoaded {
                        try? scope.controller.load(scopedCtx)
                        wakeBackgroundContent(for: scopedCtx)
                    }
                } else {
                    loadExtensionIntoScope(id: id, record: record, scope: scope)
                }
            } else if let scopedCtx = scope.contexts[id] {
                let uid = scopedCtx.uniqueIdentifier
                ExtensionOffscreen.close(for: uid)
                ExtensionWatch.workerGone(of: uid)
                ExtensionSocket.closeAll(for: scopedCtx)
                NativeMessagingBridge.shared.closeSessions(forContextUniqueID: uid)
                NativeMessagingBridge.shared.invalidateIntegrity(forContextUniqueID: uid)
                pendingFocusReplays.invalidate(ObjectIdentifier(scopedCtx))
                if scopedCtx.isLoaded { try? scope.controller.unload(scopedCtx) }
            }
        }
    }

    func restoreArchivedBitwarden() async throws {
        let id = BitwardenPopupDiagnostics.extensionID
        guard stagedExtensions[id] == nil, !busy.contains(id),
              let trial = extensionsData[id], var archived = trial["archivedBitwarden"] as? [String: Any]
        else { throw CRXError.registryUnavailable }
        busy.insert(id)
        defer { busy.remove(id) }
        let url = try managedURL(for: id, record: archived)
        let candidate = try await makeContext(url: url, record: archived)
        // Keep the trial files and identity recoverable even after switching back.
        archived["retiredBitwardenTrial"] = trial.filter { $0.key != "archivedBitwarden" }
        var records = extensionsData
        records[id] = archived
        let enabled = archived["enabled"] as? Bool ?? true
        try updateContext(from: contexts[id], to: enabled ? candidate : nil, records: records)
        contexts[id] = candidate
        reloadExtensionInIsolatedScopes(id: id, record: archived)
        ExtensionCompatibilityEngine.shared.resetRuntimeState(for: id)
        if enabled {
            ExtensionCompatibilityEngine.shared.observe(context: candidate, extensionID: id)
            wakeBackgroundContent(for: candidate)
        }
    }

    func removeExtension(id: String) throws {
        guard !busy.contains(id), stagedExtensions[id] == nil else { throw CRXError.transactionInProgress }
        guard let record = extensionsData[id] else { return }
        guard record["archivedBitwarden"] == nil else { throw CRXError.invalidReplacement }
        let resources = try managedURL(for: id, record: record)
        var records = extensionsData
        records.removeValue(forKey: id)
        try updateContext(from: contexts[id], to: nil, records: records)
        contexts.removeValue(forKey: id)
        for scope in isolatedScopes.values {
            if let scopedCtx = scope.contexts.removeValue(forKey: id) {
                let uid = scopedCtx.uniqueIdentifier
                ExtensionOffscreen.close(for: uid)
                ExtensionWatch.workerGone(of: uid)
                ExtensionSocket.closeAll(for: scopedCtx)
                NativeMessagingBridge.shared.closeSessions(forContextUniqueID: uid)
                NativeMessagingBridge.shared.invalidateIntegrity(forContextUniqueID: uid)
                pendingFocusReplays.invalidate(ObjectIdentifier(scopedCtx))
                if scopedCtx.isLoaded { try? scope.controller.unload(scopedCtx) }
            }
        }
        ExtensionCompatibilityEngine.shared.removeAllState(for: id)
        try? FileManager.default.removeItem(at: resources)
    }

    /// Reversibly adapts a pre-ECE II extension installation in place (preserving `runtimeID`,
    /// `baseURL`, granted permissions, and all WebExtension storage), keeping the original
    /// unadapted revision directory as a local backup. Must only be called after explicit user consent.
    @discardableResult
    func adaptExistingExtension(id: String) async throws -> [String: Any] {
        guard !busy.contains(id), stagedExtensions[id] == nil else { throw CRXError.transactionInProgress }
        guard var record = extensionsData[id],
              let parent = extensionsDirectory else { throw CRXError.registryUnavailable }
        guard (record["isAdapted"] as? Bool ?? false) == false else { return record }
        guard busy.insert(id).inserted else { throw CRXError.transactionInProgress }
        defer { busy.remove(id) }

        let oldURL = try managedURL(for: id, record: record)
        let idDirectory = parent.appendingPathComponent(id, isDirectory: true)
        let tempStage = parent.appendingPathComponent(".adapt-\(UUID().uuidString)", isDirectory: true)
        try createDirectory(tempStage)
        defer { try? FileManager.default.removeItem(at: tempStage) }

        let tempResources = tempStage.appendingPathComponent("resources", isDirectory: true)
        if oldURL.resolvingSymlinksInPath().path == idDirectory.resolvingSymlinksInPath().path {
            // Legacy flat layout: copy only extension files into tempResources, skipping any UUID/backup dirs.
            try createDirectory(tempResources)
            let contents = try FileManager.default.contentsOfDirectory(at: oldURL, includingPropertiesForKeys: nil)
            for item in contents {
                let name = item.lastPathComponent
                if UUID(uuidString: name) != nil || name.hasPrefix("pre-adaptation-backup") || name == "original.crx" {
                    continue
                }
                try FileManager.default.copyItem(at: item, to: tempResources.appendingPathComponent(name))
            }
        } else {
            try FileManager.default.copyItem(at: oldURL, to: tempResources)
        }

        let originalCRX = idDirectory.appendingPathComponent("original.crx")
        let sourceData = (try? Data(contentsOf: originalCRX))
            ?? (try? Data(contentsOf: tempResources.appendingPathComponent("manifest.json")))
            ?? Data()
        guard let adapted = try ExtensionAdaptationLayer.adaptIfNeeded(
            directory: tempResources,
            sourceCRXData: sourceData,
            extensionId: id
        ) else {
            return record
        }

        let revision = idDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.moveItem(at: tempResources, to: revision)
        var keepRevision = false
        defer { if !keepRevision { try? FileManager.default.removeItem(at: revision) } }

        let oldContext = contexts[id]
        let enabled = record["enabled"] as? Bool ?? true
        record["path"] = revision.path
        record["isAdapted"] = true
        record["adaptationVersion"] = ExtensionAdaptationLayer.adaptationVersion
        record["preAdaptationBackupPath"] = oldURL.path
        if record["runtimeID"] == nil {
            record["runtimeID"] = oldContext?.uniqueIdentifier ?? id
        }
        if record["baseURL"] == nil {
            record["baseURL"] = oldContext?.baseURL.absoluteString ?? "webkit-extension://\(id)/"
        }

        let candidate = try await makeContext(url: revision, record: record)
        if record["requestedPermissions"] == nil {
            let perms = candidate.webExtension.requestedPermissions
            record["requestedPermissions"] = perms.map(\.rawValue).sorted()
            for p in perms { candidate.setPermissionStatus(.grantedExplicitly, for: p) }
        }
        if record["requestedPatterns"] == nil {
            let hosts = candidate.webExtension.requestedPermissionMatchPatterns
            record["requestedPatterns"] = hosts.map(\.string).sorted()
            for h in hosts { candidate.setPermissionStatus(.grantedExplicitly, for: h) }
        }
        var records = extensionsData
        records[id] = record
        do {
            try updateContext(from: oldContext, to: enabled ? candidate : nil, records: records)
        } catch {
            keepRevision = candidate.isLoaded
            throw error
        }
        keepRevision = true
        contexts[id] = candidate
        reloadExtensionInIsolatedScopes(id: id, record: record)
        ExtensionCompatibilityEngine.shared.resetRuntimeState(for: id)
        if enabled {
            ExtensionCompatibilityEngine.shared.observe(context: candidate, extensionID: id)
            wakeBackgroundContent(for: candidate)
        }
        NSLog("Vertical: adapted existing extension %@ (%@)", id, adapted.appliedTransforms.joined(separator: ","))
        return record
    }

    func listExtensions() -> [[String: Any]] {
        var items: [[String: Any]] = extensionsData.map { id, record in
            var metadata = record
            let ctx = contexts[id]
            metadata["isLoaded"] = ctx?.isLoaded ?? false
            metadata["hasPopup"] = ctx?.action(for: nil)?.presentsPopup ?? true
            let source = record["source"] as? String
            let adapted = record["isAdapted"] as? Bool ?? false
            metadata["isFreshBitwardenTrial"] = record["archivedBitwarden"] != nil
            metadata["canAdapt"] = !adapted && (source == Source.publisherCRX3.rawValue || source == nil)
            if let dir = try? managedURL(for: id, record: record) {
                metadata["iconPath"] = resolvedManifestIconPath(in: dir)
            }
            if let warning = ExtensionCompatibilityEngine.shared.report(for: id)?.userFacingWarning {
                metadata["compatibilityWarning"] = warning
            }
            let grantedPermissions = Set(record["requestedPermissions"] as? [String] ?? [])
                .union(record["grantedOptionalPermissions"] as? [String] ?? [])
            let grantedHosts = Set(record["requestedPatterns"] as? [String] ?? [])
                .union(record["grantedOptionalPatterns"] as? [String] ?? [])
            metadata["hasAllSitesAccess"] = grantedHosts.contains("<all_urls>") || grantedHosts.contains("*://*/*")
            metadata["grantedPermissions"] = grantedPermissions.sorted()
            metadata["grantedHosts"] = grantedHosts.sorted()
            return metadata
        }
        #if VERTICAL_UBO
        if let package = UBlockCandidate.package {
            let candidate = UBlockCandidate.shared
            var item: [String: Any] = [
                "id": UBlockCandidate.identifier, "name": "uBlock Origin", "version": "1.76.0",
                "description": candidate.status,
                "enabled": candidate.enabled, "isLoaded": candidate.context?.isLoaded == true,
                "hasPopup": true, "isBundled": true
            ]
            item["iconPath"] = resolvedManifestIconPath(in: package)
            items.insert(item, at: 0)
        }
        #endif
        return items
    }

    private func resolvedManifestIconPath(in directory: URL) -> String? {
        if let cached = iconPathCache[directory.path] {
            return cached.isEmpty ? nil : cached
        }
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            iconPathCache[directory.path] = ""
            return nil
        }
        var candidates: [String: String] = [:]
        if let icons = json["icons"] as? [String: String] {
            candidates = icons
        } else {
            for key in ["action", "browser_action", "page_action"] {
                guard let action = json[key] as? [String: Any] else { continue }
                if let defIcons = action["default_icon"] as? [String: String], !defIcons.isEmpty {
                    candidates = defIcons
                    break
                } else if let single = action["default_icon"] as? String, !single.isEmpty {
                    candidates = ["48": single]
                    break
                }
            }
        }
        guard !candidates.isEmpty else {
            iconPathCache[directory.path] = ""
            return nil
        }
        let preferredSizes = ["64", "48", "128", "32", "96", "256", "16"]
        let sortedPaths = preferredSizes.compactMap { candidates[$0] }
            + candidates.sorted { (Int($0.key) ?? 0) > (Int($1.key) ?? 0) }.map(\.value)
        let rootPath = directory.standardizedFileURL.path
        for rel in sortedPaths {
            let cleaned = rel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleaned.isEmpty, !cleaned.contains("..") else { continue }
            let url = directory.appendingPathComponent(cleaned).standardizedFileURL
            guard url.path.hasPrefix(rootPath + "/"),
                  let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  vals.isRegularFile == true, vals.isSymbolicLink != true else { continue }
            iconPathCache[directory.path] = url.path
            return url.path
        }
        iconPathCache[directory.path] = ""
        return nil
    }

    func context(forExtensionID id: String, spaceStoreID: UUID? = nil) -> WKWebExtensionContext? {
        if let spaceStoreID { return isolatedScopes[spaceStoreID]?.contexts[id] }
        return contexts[id]
    }

    func scopeID(for controller: WKWebExtensionController) -> UUID? {
        if controller === self.controller { return nil }
        return isolatedScopes.first(where: { $0.value.controller === controller })?.key
    }

    func scopeID(for context: WKWebExtensionContext) -> UUID? {
        if contexts.values.contains(where: { $0 === context }) { return nil }
        return isolatedScopes.first(where: { $0.value.contexts.values.contains(where: { $0 === context }) })?.key
    }

    private func isKnownController(_ controller: WKWebExtensionController) -> Bool {
        controller === self.controller || isolatedScopes.values.contains(where: { $0.controller === controller })
    }

    private static func deterministicExtensionScopeUUID(for storeUUID: UUID) -> UUID {
        let digest = Array(SHA256.hash(data: Data("vertical.space.ext.\(storeUUID.uuidString)".utf8)))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5],
                           digest[6], digest[7], digest[8], digest[9], digest[10], digest[11],
                           digest[12], digest[13], digest[14], digest[15]))
    }

    func extensionController(forIsolatedSpace storeUUID: UUID, dataStore: WKWebsiteDataStore) -> WKWebExtensionController {
        if let existing = isolatedScopes[storeUUID] { return existing.controller }
        let extUUID = Self.deterministicExtensionScopeUUID(for: storeUUID)
        let cfg: WKWebExtensionController.Configuration = dataStore.isPersistent
            ? .init(identifier: extUUID)
            : .nonPersistent()
        cfg.defaultWebsiteDataStore = dataStore
        if let appName = GoogleSearchUserAgent.safariApplicationName {
            let webCfg = cfg.webViewConfiguration ?? WKWebViewConfiguration()
            webCfg.applicationNameForUserAgent = appName
            cfg.webViewConfiguration = webCfg
        }
        let scopedController = WKWebExtensionController(configuration: cfg)
        scopedController.delegate = self
        let scope = IsolatedSpaceScope(storeUUID: storeUUID, controller: scopedController)
        isolatedScopes[storeUUID] = scope
        for win in VerticalController.openWindows {
            scopedController.didOpenWindow(win)
        }
        for (id, record) in extensionsData where (record["enabled"] as? Bool ?? true) {
            loadExtensionIntoScope(id: id, record: record, scope: scope)
        }
        return scopedController
    }

    func loadedController(forIsolatedSpace storeUUID: UUID) -> WKWebExtensionController? {
        isolatedScopes[storeUUID]?.controller
    }

    private func loadExtensionIntoScope(id: String, record: [String: Any], scope: IsolatedSpaceScope) {
        Task { @MainActor [weak self] in
            guard let self, self.isolatedScopes[scope.storeUUID] === scope,
                  scope.contexts[id] == nil else { return }
            let latestRecord = self.extensionsData[id] ?? record
            guard (latestRecord["enabled"] as? Bool ?? true) else { return }
            do {
                let url = try self.managedURL(for: id, record: latestRecord)
                let ctx = try await self.makeContext(url: url, record: latestRecord, isolatedScopeID: scope.storeUUID)
                guard self.isolatedScopes[scope.storeUUID] === scope,
                      (self.extensionsData[id]?["enabled"] as? Bool ?? true) else { return }
                try scope.controller.load(ctx)
                scope.contexts[id] = ctx
                for win in VerticalController.openWindows {
                    win.registerOpenTabsForExtensionController(scope.controller, scope: scope.storeUUID)
                }
                self.wakeBackgroundContent(for: ctx)
            } catch {
                NSLog("Vertical: could not load extension %@ in isolated space %@ (code %ld)",
                      id, scope.storeUUID.uuidString, (error as NSError).code)
            }
        }
    }

    var allLoadedControllers: [WKWebExtensionController] {
        [controller] + isolatedScopes.values.map(\.controller)
    }

    private func isExtensionID(_ id: String, context: WKWebExtensionContext) -> Bool {
        if contexts[id] === context { return true }
        return isolatedScopes.values.contains(where: { $0.contexts[id] === context })
    }

    private func reloadExtensionInIsolatedScopes(id: String, record: [String: Any]) {
        for scope in isolatedScopes.values {
            if let existing = scope.contexts.removeValue(forKey: id) {
                NativeMessagingBridge.shared.closeSessions(forContextUniqueID: existing.uniqueIdentifier)
                NativeMessagingBridge.shared.invalidateIntegrity(forContextUniqueID: existing.uniqueIdentifier)
                ExtensionOffscreen.close(for: existing.uniqueIdentifier)
                ExtensionWatch.workerGone(of: existing.uniqueIdentifier)
                ExtensionSocket.closeAll(for: existing)
                pendingFocusReplays.invalidate(ObjectIdentifier(existing))
                try? scope.controller.unload(existing)
            }
            if record["enabled"] as? Bool ?? true {
                loadExtensionIntoScope(id: id, record: record, scope: scope)
            }
        }
    }

    func isLoadedExtensionURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "webkit-extension",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if contexts.values.contains(where: { $0.isLoaded && $0.baseURL.host?.lowercased() == host }) {
            return true
        }
        if isolatedScopes.values.contains(where: { scope in
            scope.contexts.values.contains(where: { $0.isLoaded && $0.baseURL.host?.lowercased() == host })
        }) {
            return true
        }
        #if VERTICAL_UBO
        if let uboCtx = UBlockCandidate.shared.context,
           uboCtx.isLoaded,
           uboCtx.baseURL.host?.lowercased() == host {
            return true
        }
        #endif
        return false
    }

    private func focusReplay(for context: WKWebExtensionContext) -> (VerticalController, ExtensionFocusReplay)? {
        guard context.isLoaded, let owner = context.webExtensionController,
              isKnownController(owner), owner.extensionContexts.contains(context),
              let focused = VerticalController.focusedWindow,
              !focused.isPrivate(for: context), !ExtensionPopupHost.shared.isShown,
              let target = focused.extensionFocusReplay(for: owner, scope: scopeID(for: owner)) else { return nil }
        return (focused, target)
    }

    private func wakeBackgroundContent(for context: WKWebExtensionContext, diagnosticID: UUID? = nil) {
        guard context.isLoaded else { return }
        Task { @MainActor in
            if let diagnosticID {
                BitwardenPopupDiagnostics.shared.append("worker_requested", for: diagnosticID)
            }
            let contextID = ObjectIdentifier(context)
            let ticket = pendingFocusReplays.begin(for: contextID)
            weak var initialWindow: VerticalController?
            let target: ExtensionFocusReplay?
            if let (focused, snapshot) = focusReplay(for: context) {
                initialWindow = focused
                target = snapshot
            } else {
                target = nil
            }
            weak var initialOwner = context.webExtensionController
            defer { _ = pendingFocusReplays.finish(ticket, for: contextID) }
            do {
                try await context.loadBackgroundContent()
                #if VERTICAL_ISOLATED_BUILD
                qaPhaseLogger?("extBgLoaded_\(context.webExtension.displayName ?? "ext")")
                #endif
                // Replay only to the awakened worker. The controller API broadcasts to its peers.
                if pendingFocusReplays.finish(ticket, for: contextID),
                   let target, let initialOwner, context.webExtensionController === initialOwner,
                   let (focused, current) = focusReplay(for: context),
                   focused === initialWindow, current == target {
                    context.didFocusWindow(focused)
                }
                if let diagnosticID {
                    BitwardenPopupDiagnostics.shared.append("worker_callback", for: diagnosticID, values: ["success": true])
                }
            } catch {
                if let diagnosticID {
                    let values = BitwardenPopupDiagnostics.errorCode(error)
                    BitwardenPopupDiagnostics.shared.append("worker_callback", for: diagnosticID, values: values)
                }
            }
        }
    }

    func presentPopup(forExtensionID id: String, in tab: (any WKWebExtensionTab)? = nil, relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge = .minY) -> Bool {
        let diagnosticID = id == BitwardenPopupDiagnostics.extensionID ? BitwardenPopupDiagnostics.shared.begin(for: id) : nil
        let targetWin = VerticalController.focusedWindow ?? VerticalController.openWindows.first
        let targetTab = tab ?? targetWin?.active
        let activeTabScopeID: UUID? = (targetTab as? Tab).flatMap { targetWin?.extensionScopeID(for: $0) }
            ?? targetWin?.activeSpaceExtensionScopeID
        guard let ctx = context(forExtensionID: id, spaceStoreID: activeTabScopeID), ctx.isLoaded else {
            if let diagnosticID { BitwardenPopupDiagnostics.shared.finish(diagnosticID, reason: "context_unavailable") }
            return false
        }
        let targetController = activeTabScopeID.flatMap { isolatedScopes[$0]?.controller } ?? controller
        if let targetTab {
            ctx.userGesturePerformed(in: targetTab)
        }
        wakeBackgroundContent(for: ctx, diagnosticID: diagnosticID)

        // Primary host: dedicated WKWebView built from `ctx.webViewConfiguration` inside our own NSPopover
        // (MIT architecture from driceroland/Search), avoiding WebKit's native action popover disconnect/blank issues.
        // Fallback: WebKit's native action.popupPopover if no static default_popup is declared or config is unavailable.
        #if VERTICAL_ISOLATED_BUILD
        let preferNativeForLegacyQA = CommandLine.arguments.contains("--qa-bw-toolbar")
        #else
        let preferNativeForLegacyQA = false
        #endif

        if !preferNativeForLegacyQA, ExtensionPopupHost.shared.matchesShownContext(ctx) {
            ExtensionPopupHost.shared.close()
            if let diagnosticID {
                BitwardenPopupDiagnostics.shared.finish(diagnosticID, reason: "popup_toggled")
            }
            return true
        }

        if !preferNativeForLegacyQA,
           let popupURL = ExtensionPopupHost.popupURL(for: ctx),
           ctx.action(for: targetTab)?.presentsPopup == true {
            closeActivePopup()
            let shown = ExtensionPopupHost.shared.show(
                url: popupURL,
                for: ctx,
                controller: targetController,
                relativeTo: rect,
                of: view,
                preferredEdge: preferredEdge,
                boundWorkerWait: id == BitwardenPopupDiagnostics.extensionID
            )
            if let diagnosticID {
                if shown, let popover = ExtensionPopupHost.shared.popover {
                    BitwardenPopupDiagnostics.shared.observe(
                        diagnosticID,
                        context: ctx,
                        popup: popover,
                        web: ExtensionPopupHost.shared.webView,
                        hostKind: "extension_popup_host"
                    )
                } else {
                    BitwardenPopupDiagnostics.shared.finish(diagnosticID, reason: "presentation_rejected")
                }
            }
            return shown
        }

        let action = ctx.action(for: targetTab)
        let shown = action.map { showPopup($0, for: ctx, relativeTo: rect, of: view, preferredEdge: preferredEdge) } ?? false
        if let diagnosticID {
            if shown, let popup = activePopup, popup.context === ctx {
                BitwardenPopupDiagnostics.shared.observe(diagnosticID, context: ctx, popup: popup.popover,
                                                         web: popup.action.popupWebView,
                                                         hostKind: "native_action_popover")
            } else {
                BitwardenPopupDiagnostics.shared.finish(diagnosticID, reason: "presentation_rejected")
            }
        }
        return shown
    }

    private func showPopup(_ action: WKWebExtension.Action, for context: WKWebExtensionContext,
                           relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge = .minY) -> Bool {
        guard context.isLoaded, action.presentsPopup, view.window?.isVisible == true else { return false }
        if let activePopup, activePopup.action === action, activePopup.popover.isShown,
           !closingPopovers.contains(ObjectIdentifier(activePopup.popover)) { return true }
        closeActivePopup()
        guard let popover = action.popupPopover else { return false }
        let popID = ObjectIdentifier(popover)
        if closingPopovers.contains(popID) || popover.isShown {
            popover.close()
            closingPopovers.remove(popID)
        }
        activePopup = (context, action, popover)
        popover.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
        if !popover.isShown { closeActivePopup(); return false }
        return true
    }

    private func closePopupWindows(forExtensionID uid: String) {
        let matching = popupWindows.filter { $0.extensionID == uid }
        for win in matching {
            win.closeNow()
        }
    }

    private func closeActivePopup() {
        if ExtensionPopupHost.shared.isShown {
            ExtensionPopupHost.shared.close()
        }
        guard let popup = activePopup else { return }
        activePopup = nil
        popup.action.closePopup()
        if popup.popover.isShown {
            popup.popover.close()
        }
        BitwardenPopupDiagnostics.shared.closed(popup.popover)
    }

    #if VERTICAL_ISOLATED_BUILD
    func closePopupForDiagnosticsQA() { closeActivePopup() }
    var qaPopupWindows: [ExtensionPopupWindowController] { popupWindows }
    #endif

    @objc private func popupWillClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        closingPopovers.insert(ObjectIdentifier(popover))
        BitwardenPopupDiagnostics.shared.closed(popover)
        if activePopup?.popover === popover {
            activePopup = nil
        }
    }

    @objc private func popupDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        closingPopovers.remove(ObjectIdentifier(popover))
        BitwardenPopupDiagnostics.shared.closed(popover)
        if let activePopup, activePopup.popover === popover, !popover.isShown {
            self.activePopup = nil
        }
    }

    #if VERTICAL_ISOLATED_BUILD
    weak var qaWindowOverride: (any WKWebExtensionWindow)?
    #endif

    // MARK: - WKWebExtensionControllerDelegate Window and Tab Management
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        #if VERTICAL_ISOLATED_BUILD
        if let qaWin = qaWindowOverride { return [qaWin] + popupWindows }
        #endif
        let scope = scopeID(for: controller)
        let matchingWindows = VerticalController.openWindows.filter { $0.hasTabsInExtensionScope(scope) }
        let matchingPopups = popupWindows.filter { $0.extensionID == extensionContext.uniqueIdentifier }
        var combined: [any WKWebExtensionWindow] = matchingWindows + matchingPopups
        if let focused = webExtensionController(controller, focusedWindowFor: extensionContext) {
            combined.removeAll { $0 === focused }
            combined.insert(focused, at: 0)
        }
        return combined
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        if let keyPopup = popupWindows.first(where: {
            !$0.isInlineUnlock && $0.extensionID == extensionContext.uniqueIdentifier && $0.window?.isKeyWindow == true
        }) {
            return keyPopup
        }
        #if VERTICAL_ISOLATED_BUILD
        if let qaWin = qaWindowOverride { return qaWin }
        #endif
        let scope = scopeID(for: controller)
        if let focused = VerticalController.focusedWindow, focused.hasTabsInExtensionScope(scope) {
            return focused
        }
        return VerticalController.openWindows.first(where: { $0.hasTabsInExtensionScope(scope) })
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        let scope = scopeID(for: controller)
        let targetWin = VerticalController.focusedWindow.flatMap({ $0.hasTabsInExtensionScope(scope) ? $0 : nil })
            ?? VerticalController.openWindows.first(where: { $0.hasTabsInExtensionScope(scope) })
            ?? VerticalController.focusedWindow
            ?? VerticalController.openWindows.first
        guard let win = targetWin else {
            completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 404, userInfo: [NSLocalizedDescriptionKey: tr("No hay ventanas abiertas")]))
            return
        }
        #if VERTICAL_UBO
        if extensionContext === UBlockCandidate.shared.context, let url = configuration.url,
           url.scheme == extensionContext.baseURL.scheme, url.host == extensionContext.baseURL.host {
            if url.path != "/logger-ui.html" { UBlockCandidate.shared.openDashboard(url.absoluteString) }
            completionHandler(nil, nil)
            return
        }
        #endif
        if let requestedURL = configuration.url,
           !Self.isPermittedExtensionTabURL(requestedURL, for: extensionContext) {
            completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 403, userInfo: [NSLocalizedDescriptionKey: "URL scheme not permitted"]))
            return
        }
        let urlStr = configuration.url?.absoluteString ?? "vertical://newtab"
        let targetSpaceID = win.spaceIDForExtensionScope(scope)
        let tab = win.addTabFromExtension(urlStr, pinned: configuration.shouldBePinned, spaceID: targetSpaceID, active: configuration.shouldBeActive)
        if configuration.shouldBeActive {
            win.activateFromExtension(tab)
        }
        completionHandler(tab, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        guard isKnownController(controller), extensionContext.isLoaded else {
            completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 404, userInfo: [NSLocalizedDescriptionKey: tr("No hay ventanas abiertas")]))
            return
        }
        if configuration.shouldBePrivate && !extensionContext.hasAccessToPrivateData {
            completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 403, userInfo: [NSLocalizedDescriptionKey: tr("La extensión no tiene acceso a navegación privada")]))
            return
        }
        let scope = scopeID(for: controller)
        if configuration.windowType == .popup && configuration.tabs.isEmpty && !configuration.shouldBePrivate {
            let host = VerticalController.focusedWindow.flatMap({ $0.hasTabsInExtensionScope(scope) ? $0 : nil })
                ?? VerticalController.openWindows.first(where: { $0.hasTabsInExtensionScope(scope) })
                ?? VerticalController.focusedWindow
                ?? VerticalController.openWindows.first
            let parentNSWindow = host?.extensionHostWindow ?? NSApp.keyWindow
            var unlockAnchor: (view: NSView, rect: NSRect, edge: NSRectEdge)?
            if isExtensionID(BitwardenPopupDiagnostics.extensionID, context: extensionContext),
               configuration.tabURLs.count == 1, let url = configuration.tabURLs.first,
               ExtensionPopupWindowController.isInlineUnlockRequest(url, context: extensionContext) {
                if let existing = popupWindows.first(where: {
                    $0.isInlineUnlock && $0.extensionID == extensionContext.uniqueIdentifier &&
                    $0.belongs(to: parentNSWindow)
                }) {
                    completionHandler(existing, nil)
                    return
                }
                let anchor = host?.extensionPopupAnchor()
                var anchorView = host?.extensionHostView
                #if VERTICAL_ISOLATED_BUILD
                if anchorView == nil, qaWindowOverride != nil { anchorView = parentNSWindow?.contentView }
                #endif
                guard let view = anchorView, view.window?.isKeyWindow == true else {
                    completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 404))
                    return
                }
                let rect = anchor?.rect ?? NSRect(x: view.bounds.maxX - 34, y: view.bounds.maxY - 34, width: 28, height: 28)
                unlockAnchor = (view, rect, anchor?.edge ?? .minY)
                closeActivePopup()
            }
            if let popupWin = ExtensionPopupWindowController(
                context: extensionContext,
                controller: controller,
                extensionID: extensionContext.uniqueIdentifier,
                urls: configuration.tabURLs,
                requestedFrame: configuration.frame,
                shouldBeFocused: configuration.shouldBeFocused,
                parentWindow: parentNSWindow,
                unlockAnchor: unlockAnchor,
                onClose: { [weak self] closedWin in
                    self?.popupWindows.removeAll { $0 === closedWin }
                }
            ) {
                popupWindows.append(popupWin)
                completionHandler(popupWin, nil)
                return
            }
            completionHandler(nil, NSError(domain: "WebExtensionHelper", code: 403, userInfo: [NSLocalizedDescriptionKey: tr("No se pudo abrir la ventana emergente de la extensión.")]))
            return
        }
        let allowedWindowURLs = configuration.tabURLs.filter {
            Self.isPermittedExtensionTabURL($0, for: extensionContext)
        }
        let win = VerticalController.openExtensionWindow(
            urls: allowedWindowURLs,
            frame: configuration.frame,
            shouldBeFocused: configuration.shouldBeFocused,
            shouldBePrivate: configuration.shouldBePrivate
        )
        completionHandler(win, nil)
    }

    private static func isPermittedExtensionTabURL(_ url: URL, for context: WKWebExtensionContext) -> Bool {
        if url.absoluteString == "vertical://newtab" { return true }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == context.baseURL.scheme?.lowercased(),
           url.host?.lowercased() == context.baseURL.host?.lowercased(),
           url.user == nil, url.password == nil {
            return true
        }
        return (scheme == "http" || scheme == "https")
            && url.host?.isEmpty == false
            && url.user == nil && url.password == nil
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                presentActionPopup action: WKWebExtension.Action,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        guard isKnownController(controller), extensionContext.isLoaded else {
            completionHandler(NSError(domain: "WebExtensionHelper", code: 404))
            return
        }
        let scope = scopeID(for: controller)
        let hostWin = VerticalController.focusedWindow.flatMap({ $0.hasTabsInExtensionScope(scope) ? $0 : nil })
            ?? VerticalController.openWindows.first(where: { $0.hasTabsInExtensionScope(scope) })
            ?? VerticalController.focusedWindow
            ?? VerticalController.openWindows.first
        let contentView = hostWin?.extensionHostView ?? NSApp.keyWindow?.contentView
        guard let contentView else {
            completionHandler(NSError(domain: "WebExtensionHelper", code: 404))
            return
        }
        let candidateURL = action.popupWebView?.url
        let popupURL: URL?
        if let candidateURL,
           candidateURL.scheme?.lowercased() == extensionContext.baseURL.scheme?.lowercased(),
           candidateURL.host?.lowercased() == extensionContext.baseURL.host?.lowercased() {
            popupURL = candidateURL
        } else {
            popupURL = ExtensionPopupHost.popupURL(for: extensionContext)
        }
        let baseID = baseExtensionID(for: extensionContext) ?? extensionContext.uniqueIdentifier
        let anchor = hostWin?.extensionPopupAnchor(for: baseID)
            ?? (rect: NSRect(x: contentView.bounds.maxX - 102, y: contentView.bounds.maxY - 34, width: 28, height: 28), edge: .minY)
        if let popupURL, action.presentsPopup {
            action.closePopup()
            closeActivePopup()
            let shown = ExtensionPopupHost.shared.show(
                url: popupURL,
                for: extensionContext,
                controller: controller,
                relativeTo: anchor.rect,
                of: contentView,
                preferredEdge: anchor.edge,
                boundWorkerWait: isExtensionID(BitwardenPopupDiagnostics.extensionID, context: extensionContext)
            )
            completionHandler(shown ? nil : NSError(domain: "WebExtensionHelper", code: 404))
            return
        }
        let shown = showPopup(action, for: extensionContext, relativeTo: anchor.rect, of: contentView, preferredEdge: anchor.edge)
        completionHandler(shown ? nil : NSError(domain: "WebExtensionHelper", code: 404))
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        guard isKnownController(controller), context.isLoaded else { return }
        presentationRevision &+= 1
        onRegistryChanged?()
    }

    // MARK: - Runtime consent

    /// Resolve the window from the requesting tab or extension UI, and prompt for consent.
    private func askForRuntimeAccess<Value>(
        _ values: Set<Value>, labels: [String], in tab: (any WKWebExtensionTab)?,
        context: WKWebExtensionContext, controller: WKWebExtensionController,
        persistKey: String? = nil,
        completion: @escaping (Set<Value>, Date?) -> Void
    ) {
        guard !values.isEmpty, isKnownController(controller), context.isLoaded else {
            completion([], nil)
            return
        }
        let web = tab?.webView?(for: context)
        let webOrigin = web.flatMap { SiteIdentity.origin($0.url) }
        let isExtensionUI = web == nil || web?.url?.scheme == "webkit-extension"
        let hostWindow: NSWindow? = {
            if let win = web?.window, win.isVisible, win.attachedSheet == nil, !(win is NSPanel) {
                return win
            }
            return NSApp.keyWindow.flatMap({ $0.isVisible && $0.attachedSheet == nil && !($0 is NSPanel) ? $0 : nil })
                ?? NSApp.windows.first(where: { $0.isVisible && $0.attachedSheet == nil && !($0 is NSPanel) })
        }()
        guard let window = hostWindow, (webOrigin != nil || isExtensionUI) else {
            completion([], nil)
            return
        }
        let contextLabel = webOrigin ?? (context.webExtension.displayName ?? tr("Extensión"))
        let alert = NSAlert()
        alert.messageText = tr("¿Permitir acceso adicional a «%@»?", context.webExtension.displayName ?? tr("Extensión"))
        alert.informativeText = ([contextLabel] + labels.sorted()).joined(separator: "\n")
        alert.addButton(withTitle: isExtensionUI ? tr("Permitir") : tr("Permitir durante una hora"))
        alert.addButton(withTitle: tr("Denegar"))
        alert.buttons.first?.keyEquivalent = ""
        alert.buttons.last?.keyEquivalent = "\r"
        alert.beginSheetModal(for: window) { [weak self, weak window, weak context] response in
            guard response == .alertFirstButtonReturn, let self, let window, let context, context.isLoaded else {
                completion([], nil)
                return
            }
            if !isExtensionUI {
                guard let web, web.window === window, tab?.webView?(for: context) === web,
                      SiteIdentity.origin(web.url) == webOrigin else {
                    completion([], nil)
                    return
                }
            }
            if isExtensionUI, let persistKey, let extID = self.baseExtensionID(for: context) {
                var records = self.extensionsData
                if var rec = records[extID] {
                    var existing = Set(rec[persistKey] as? [String] ?? [])
                    existing.formUnion(labels)
                    rec[persistKey] = existing.sorted()
                    if persistKey == "grantedOptionalPatterns",
                       existing.contains("<all_urls>") || existing.contains("*://*/*") {
                        rec["allSitesConsentResolved"] = true
                    }
                    records[extID] = rec
                    if (try? self.persist(records)) != nil {
                        self.extensionsData = records
                    }
                    let hasAnyHostAccess = !(rec["requestedPatterns"] as? [String] ?? []).isEmpty
                        || !(rec["grantedOptionalPatterns"] as? [String] ?? []).isEmpty
                    let hasDNR = (rec["requestedPermissions"] as? [String] ?? []).contains(WKWebExtension.Permission.declarativeNetRequest.rawValue)
                        || (rec["grantedOptionalPermissions"] as? [String] ?? []).contains(WKWebExtension.Permission.declarativeNetRequest.rawValue)
                    let grantDNRHosts = hasAnyHostAccess && hasDNR && context.webExtension.requestedPermissions.contains(.declarativeNetRequest)
                    let siblingContexts = [self.contexts[extID]].compactMap { $0 }
                        + self.isolatedScopes.values.compactMap { $0.contexts[extID] }
                    for peer in siblingContexts where peer !== context && peer.isLoaded {
                        if let grantedPerms = values as? Set<WKWebExtension.Permission> {
                            for perm in grantedPerms {
                                peer.setPermissionStatus(.grantedExplicitly, for: perm)
                            }
                        }
                        if let grantedPatterns = values as? Set<WKWebExtension.MatchPattern> {
                            for pattern in grantedPatterns {
                                peer.setPermissionStatus(.grantedExplicitly, for: pattern)
                            }
                        }
                        if grantDNRHosts {
                            peer.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
                        }
                    }
                    if grantDNRHosts {
                        context.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
                    }
                    self.onRegistryChanged?()
                    ExtensionTrim.rulesBuilt()
                }
            }
            completion(values, isExtensionUI ? nil : Date().addingTimeInterval(3600))
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        askForRuntimeAccess(permissions, labels: permissions.map(\.rawValue), in: tab,
                            context: extensionContext, controller: controller,
                            persistKey: "grantedOptionalPermissions", completion: completionHandler)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        askForRuntimeAccess(matchPatterns, labels: matchPatterns.map(\.string), in: tab,
                            context: extensionContext, controller: controller,
                            persistKey: "grantedOptionalPatterns", completion: completionHandler)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let labels = urls.compactMap { SiteIdentity.origin($0) }
        guard labels.count == urls.count else { completionHandler([], nil); return }
        askForRuntimeAccess(urls, labels: Array(Set(labels)), in: tab,
                            context: extensionContext, controller: controller, completion: completionHandler)
    }

    // MARK: - WKWebExtensionControllerDelegate Native Messaging
    private func baseExtensionID(for context: WKWebExtensionContext) -> String? {
        if let match = contexts.first(where: { $0.value === context })?.key { return match }
        for scope in isolatedScopes.values {
            if let match = scope.contexts.first(where: { $0.value === context })?.key { return match }
        }
        return nil
    }

    private func extensionID(for context: WKWebExtensionContext) -> String {
        baseExtensionID(for: context) ?? context.uniqueIdentifier
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?,
                                for extensionContext: WKWebExtensionContext,
                                replyHandler: @escaping (Any?, Error?) -> Void) {
        #if VERTICAL_UBO
        if controller === self.controller,
           UBlockCandidate.shared.accept(message, application: applicationIdentifier,
                                         from: extensionContext, reply: replyHandler) { return }
        #endif
        if isKnownController(controller), extensionContext.isLoaded,
           let appID = applicationIdentifier,
           let body = message as? [String: Any] {
            let uid = extensionContext.uniqueIdentifier
            if appID == "com.vertical.webkit.offscreen", let op = body["op"] as? String {
                switch op {
                case "create":
                    let path = body["url"] as? String ?? ""
                    let reasons = body["reasons"] as? [String] ?? []
                    Task { @MainActor in
                        do {
                            try await ExtensionOffscreen.create(path, reasons: reasons, for: extensionContext)
                            replyHandler(["ok": true], nil)
                        } catch {
                            replyHandler(nil, error)
                        }
                    }
                    return
                case "close":
                    ExtensionOffscreen.close(for: uid)
                    replyHandler(["ok": true], nil)
                    return
                case "has":
                    replyHandler(["has": ExtensionOffscreen.hasDocument(for: uid)], nil)
                    return
                case "contexts":
                    let filter = body["filter"] as? [String: Any] ?? [:]
                    replyHandler(["contexts": ExtensionOffscreen.contexts(for: uid, matching: filter)], nil)
                    return
                default: break
                }
            }
            if appID == "com.vertical.webkit.idle", let op = body["op"] as? String, op == "query" {
                let threshold = (body["threshold"] as? TimeInterval) ?? 60
                replyHandler(["state": ExtensionWatch.currentIdleState(threshold: threshold)], nil)
                return
            }
            if appID == "com.vertical.webkit.dnr.session", let op = body["op"] as? String {
                switch op {
                case "state":
                    let age = contextLoadTimes[uid].map { Date().timeIntervalSince($0) } ?? 0
                    replyHandler([
                        "given": sessionRulesGiven.contains(uid),
                        "age": age,
                        "spilled": sessionRulesSpilled.contains(uid)
                    ], nil)
                    return
                case "given":
                    sessionRulesGiven.insert(uid)
                    replyHandler(["ok": true], nil)
                    return
                case "kept":
                    replyHandler(["ok": true], nil)
                    return
                case "spilled":
                    sessionRulesSpilled.insert(uid)
                    replyHandler(["ok": true], nil)
                    return
                default: break
                }
            }
        }
        if isKnownController(controller), extensionContext.isLoaded,
           let appID = applicationIdentifier,
           NativeMessagingBridge.shared.hasAuthorizedHost(named: appID) {
            let verifiedID = baseExtensionID(for: extensionContext) ?? ""
            let rec = extensionsData[verifiedID] ?? [:]
            let isCRX3 = (rec["source"] as? String) == Source.publisherCRX3.rawValue
            let crxSHA = rec["sourceSHA256"] as? String
            let hasSHA = !(crxSHA ?? "").isEmpty
            let installedDir = try? managedURL(for: verifiedID, record: rec)
            let expectedVer = (rec["version"] as? String) ?? ""
            let validator: @MainActor () -> Bool = { [weak self, weak controller, weak extensionContext] in
                guard let self, let controller, let extensionContext else { return false }
                return self.isKnownController(controller)
                    && controller.extensionContexts.contains(extensionContext)
                    && self.isExtensionID(verifiedID, context: extensionContext)
                    && (self.extensionsData[verifiedID]?["enabled"] as? Bool ?? true)
            }
            Task { @MainActor in
                do {
                    let reply = try await NativeMessagingBridge.shared.sendSingleMessage(
                        message,
                        applicationIdentifier: appID,
                        for: extensionContext,
                        verifiedExtensionID: verifiedID,
                        isPublisherCRX3: isCRX3,
                        hasSourceSHA256: hasSHA,
                        installedDirectory: installedDir,
                        expectedVersion: expectedVer,
                        expectedCRXSHA256: crxSHA,
                        contextValidator: validator
                    )
                    replyHandler(reply, nil)
                } catch {
                    replyHandler(nil, error)
                }
            }
            return
        }
        let extID = extensionID(for: extensionContext)
        switch ExtensionCompatibilityEngine.shared.evaluateNativeMessage(
            extensionID: extID,
            applicationIdentifier: applicationIdentifier
        ) {
        case .deny(let code, let reason), .quarantine(let code, let reason):
            replyHandler(nil, NSError(domain: "WKWebExtension", code: code, userInfo: [NSLocalizedDescriptionKey: reason]))
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                connectUsing port: WKWebExtension.MessagePort,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        if isKnownController(controller),
           extensionContext.isLoaded, controller.extensionContexts.contains(extensionContext),
           port.applicationIdentifier == ExtensionSocket.applicationName,
           extensionContext.hasPermission(.nativeMessaging),
           extensionContext.baseURL.scheme == "webkit-extension", extensionContext.baseURL.host != nil {
            ExtensionSocket.connect(port, from: extensionContext)
            completionHandler(nil)
            return
        }
        if isKnownController(controller),
           extensionContext.isLoaded,
           port.applicationIdentifier == ExtensionWatch.groupsPort || port.applicationIdentifier == ExtensionWatch.idlePort {
            try? ExtensionWatch.connect(port, from: extensionContext)
            completionHandler(nil)
            return
        }
        if isKnownController(controller),
           extensionContext.isLoaded,
           port.applicationIdentifier == ExtensionFetch.portName {
            let error = NSError(domain: "WKWebExtension", code: 403,
                                userInfo: [NSLocalizedDescriptionKey: "Native fetch requires an attributable request origin and data store."])
            port.disconnect(throwing: error)
            completionHandler(error)
            return
        }
        if isKnownController(controller),
           extensionContext.isLoaded,
           let appID = port.applicationIdentifier,
           NativeMessagingBridge.shared.hasAuthorizedHost(named: appID) {
            let verifiedID = baseExtensionID(for: extensionContext) ?? ""
            let rec = extensionsData[verifiedID] ?? [:]
            let isCRX3 = (rec["source"] as? String) == Source.publisherCRX3.rawValue
            let crxSHA = rec["sourceSHA256"] as? String
            let hasSHA = !(crxSHA ?? "").isEmpty
            let installedDir = try? managedURL(for: verifiedID, record: rec)
            let expectedVer = (rec["version"] as? String) ?? ""
            let validator: @MainActor () -> Bool = { [weak self, weak controller, weak extensionContext] in
                guard let self, let controller, let extensionContext else { return false }
                return self.isKnownController(controller)
                    && controller.extensionContexts.contains(extensionContext)
                    && self.isExtensionID(verifiedID, context: extensionContext)
                    && (self.extensionsData[verifiedID]?["enabled"] as? Bool ?? true)
            }
            Task { @MainActor in
                do {
                    try await NativeMessagingBridge.shared.connect(
                        port: port,
                        applicationIdentifier: appID,
                        for: extensionContext,
                        verifiedExtensionID: verifiedID,
                        isPublisherCRX3: isCRX3,
                        hasSourceSHA256: hasSHA,
                        installedDirectory: installedDir,
                        expectedVersion: expectedVer,
                        expectedCRXSHA256: crxSHA,
                        contextValidator: validator
                    )
                    completionHandler(nil)
                } catch {
                    port.disconnect(throwing: error)
                    completionHandler(error)
                }
            }
            return
        }
        let extID = extensionID(for: extensionContext)
        switch ExtensionCompatibilityEngine.shared.evaluateNativeMessage(
            extensionID: extID,
            applicationIdentifier: port.applicationIdentifier
        ) {
        case .deny(let code, let reason), .quarantine(let code, let reason):
            let error = NSError(domain: "WKWebExtension", code: code, userInfo: [NSLocalizedDescriptionKey: reason])
            port.disconnect(throwing: error)
            completionHandler(error)
        }
    }
}
