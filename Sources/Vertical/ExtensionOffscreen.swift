import Foundation
import WebKit

/// Adapted under the MIT License from `driceroland/Search`
/// (`Sources/Search/ExtensionOffscreen.swift`, commit `cc88ef4a4f193b992805524102d5b95a5c0812ce`),
/// Copyright (c) 2026 Office Commun / driceroland.
///
/// A DOM owned by an extension, never a browser tab. Creation, discovery and
/// teardown use the same record, including while its first page is loading.
/// Note: omits Search's private `_setGetUserMediaRequiresFocus:` selector per no-private-API policy.
@available(macOS 15.4, *)
@MainActor
final class ExtensionOffscreen: NSObject, WKNavigationDelegate, WKUIDelegate, WKWebExtensionTab {
    struct OffscreenError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static var documents: [String: ExtensionOffscreen] = [:]

    static func resolvePage(_ path: String, in context: WKWebExtensionContext) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed, relativeTo: context.baseURL)?.absoluteURL,
              url.scheme == context.baseURL.scheme,
              url.host == context.baseURL.host,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func create(_ path: String, reasons: [String] = [], for context: WKWebExtensionContext) async throws {
        let permissions = (context.webExtension.manifest["permissions"] as? [String] ?? [])
            + (context.webExtension.manifest["optional_permissions"] as? [String] ?? [])
        guard permissions.contains("offscreen") else {
            throw OffscreenError(message: "Missing offscreen permission.")
        }
        let id = context.uniqueIdentifier
        guard documents[id] == nil else {
            throw OffscreenError(message: "Only a single offscreen document may be created.")
        }
        guard let url = resolvePage(path, in: context),
              let configuration = context.webViewConfiguration,
              let preferences = configuration.preferences.copy() as? WKPreferences
        else {
            throw OffscreenError(message: "The offscreen document must belong to this extension.")
        }

        preferences.inactiveSchedulingPolicy = .throttle
        preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences = preferences

        let document = ExtensionOffscreen(context: context, url: url, reasons: Set(reasons), configuration: configuration)
        documents[id] = document
        context.didOpenTab(document)
        try await document.load()
    }

    static func close(for id: String) {
        documents[id]?.close(error: OffscreenError(message: "The offscreen document was closed."))
    }

    static func hasDocument(for id: String) -> Bool { documents[id] != nil }

    static func url(for id: String) -> URL? { documents[id].flatMap { $0.ready ? $0.web.url : nil } }

    static func contexts(for id: String, matching filter: [String: Any]) -> [[String: Any]] {
        guard let document = documents[id], document.ready else { return [] }
        let value = document.context
        let fields = [
            "contextIds": "contextId", "contextTypes": "contextType",
            "documentIds": "documentId", "documentOrigins": "documentOrigin",
            "documentUrls": "documentUrl", "frameIds": "frameId",
            "tabIds": "tabId", "windowIds": "windowId"
        ]
        for (plural, singular) in fields {
            guard let asked = filter[plural] else { continue }
            guard let choices = asked as? NSArray, let actual = value[singular], choices.contains(actual) else { return [] }
        }
        if let incognito = filter["incognito"] as? Bool, incognito { return [] }
        return [value]
    }

    private let extensionID: String
    private let extensionContext: WKWebExtensionContext
    private let url: URL
    private let contextID = UUID().uuidString
    private let documentID = UUID().uuidString
    private let web: WKWebView
    private var loading: CheckedContinuation<Void, Error>?
    private var deadline: Task<Void, Never>?
    private var closed = false
    private var ready = false
    private var readiness: [CheckedContinuation<Void, Error>] = []
    private let reasons: Set<String>

    private var context: [String: Any] {
        [
            "contextId": contextID,
            "contextType": "OFFSCREEN_DOCUMENT",
            "documentId": documentID,
            "documentUrl": url.absoluteString,
            "documentOrigin": "\(url.scheme ?? "")://\(url.host ?? "")\(url.port.map { ":\($0)" } ?? "")",
            "frameId": 0,
            "tabId": -1,
            "windowId": -1,
            "incognito": false
        ]
    }

    private init(context: WKWebExtensionContext, url: URL, reasons: Set<String>, configuration: WKWebViewConfiguration) {
        extensionContext = context
        extensionID = context.uniqueIdentifier
        self.url = url
        self.reasons = reasons
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    private func load() async throws {
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.close(error: OffscreenError(message: "The offscreen document did not finish loading."))
            }
            web.load(URLRequest(url: url))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        deadline?.cancel()
        deadline = nil
        let waiting = readiness
        readiness = []
        waiting.forEach { $0.resume(with: result) }
        let continuation = loading
        loading = nil
        continuation?.resume(with: result)
    }

    private func close(error: Error) {
        guard !closed else { return }
        closed = true
        if Self.documents[extensionID] === self { Self.documents[extensionID] = nil }
        extensionContext.didCloseTab(self, windowIsClosing: false)
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
        finish(.failure(error))
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard webView === web,
              let targetURL = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let sameExtensionOrigin = targetURL.scheme == extensionContext.baseURL.scheme
            && targetURL.host == extensionContext.baseURL.host
            && targetURL.user == nil && targetURL.password == nil
        if navigationAction.targetFrame?.isMainFrame == true {
            decisionHandler(sameExtensionOrigin ? .allow : .cancel)
            return
        }
        let allowedSubframe = sameExtensionOrigin || ExtensionPopupWindowController.isAllowedURL(targetURL, context: extensionContext)
        decisionHandler(allowedSubframe ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !closed, !ready else { return }
        ready = true
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        close(error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        close(error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        close(error: OffscreenError(message: "The offscreen document process terminated."))
    }

    // MARK: - WKWebExtensionTab

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { nil }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { NSNotFound }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { web }
    func title(for context: WKWebExtensionContext) -> String? { web.title }
    func url(for context: WKWebExtensionContext) -> URL? { web.url ?? url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { ready && !web.isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { false }
    func close(for context: WKWebExtensionContext) async throws {
        Self.close(for: extensionID)
    }
}
