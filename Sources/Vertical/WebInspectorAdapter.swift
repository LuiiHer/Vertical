import Foundation
import WebKit

/// Runtime-checked adapter around WebKit's built-in `_WKInspector` and
/// `developerExtrasEnabled` preference. Never allocates an inspector session
/// until explicitly invoked, and returns `false` cleanly if WebKit changes SPI
/// so callers can fall back to the Safari guide without crashing.
@MainActor
enum WebInspectorAdapter {
    private static let inspectorSelector = NSSelectorFromString("_inspector")
    private static let showSelector = NSSelectorFromString("show")
    private static let detachSelector = NSSelectorFromString("detach")
    private static let closeSelector = NSSelectorFromString("close")
    private static let showConsoleSelector = NSSelectorFromString("showConsole")
    private static let toggleSelectionSelector = NSSelectorFromString("toggleElementSelection")
    private static let isVisibleSelector = NSSelectorFromString("isVisible")
    private static let isConnectedSelector = NSSelectorFromString("isConnected")
    private static let setDeveloperExtrasSelector = NSSelectorFromString("_setDeveloperExtrasEnabled:")
    private static var activeViewIDs: Set<ObjectIdentifier> = []

    static var isSupported: Bool {
        WKWebView.instancesRespond(to: inspectorSelector)
    }

    static func setDeveloperExtrasEnabled(_ enabled: Bool, on webView: WKWebView) {
        let id = ObjectIdentifier(webView)
        if !enabled && !activeViewIDs.contains(id) { return }
        let prefs = webView.configuration.preferences
        if prefs.responds(to: setDeveloperExtrasSelector) {
            prefs.setValue(enabled, forKey: "developerExtrasEnabled")
        }
        if enabled { activeViewIDs.insert(id) }
    }

    private static func inspectorObject(for webView: WKWebView) -> NSObject? {
        guard webView.responds(to: inspectorSelector) else { return nil }
        return webView.value(forKey: "_inspector") as? NSObject
    }

    static func isVisible(for webView: WKWebView) -> Bool {
        guard activeViewIDs.contains(ObjectIdentifier(webView)),
              let inspector = inspectorObject(for: webView),
              inspector.responds(to: isVisibleSelector) else { return false }
        return (inspector.value(forKey: "isVisible") as? Bool) ?? false
    }

    static func isConnected(for webView: WKWebView) -> Bool {
        guard activeViewIDs.contains(ObjectIdentifier(webView)),
              let inspector = inspectorObject(for: webView),
              inspector.responds(to: isConnectedSelector) else { return false }
        return (inspector.value(forKey: "isConnected") as? Bool) ?? false
    }

    @discardableResult
    static func show(for webView: WKWebView) -> Bool {
        setDeveloperExtrasEnabled(true, on: webView)
        activeViewIDs.insert(ObjectIdentifier(webView))
        guard let inspector = inspectorObject(for: webView),
              inspector.responds(to: showSelector) else { return false }
        inspector.perform(showSelector)
        detachIfPossible(inspector, for: webView)
        return true
    }

    private static func detachIfPossible(_ inspector: NSObject, for webView: WKWebView) {
        guard inspector.responds(to: detachSelector) else { return }
        inspector.perform(detachSelector)
        // WebKit attaches the docked WKInspectorWKWebView asynchronously after IPC;
        // re-invoke detach once the frontend view appears if it docked into superview.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak webView] in
            guard let webView, activeViewIDs.contains(ObjectIdentifier(webView)),
                  let current = inspectorObject(for: webView),
                  current.responds(to: detachSelector) else { return }
            current.perform(detachSelector)
        }
    }

    @discardableResult
    static func toggle(for webView: WKWebView) -> Bool {
        if isVisible(for: webView) {
            close(for: webView)
            return true
        }
        return show(for: webView)
    }

    @discardableResult
    static func showConsole(for webView: WKWebView) -> Bool {
        setDeveloperExtrasEnabled(true, on: webView)
        activeViewIDs.insert(ObjectIdentifier(webView))
        guard let inspector = inspectorObject(for: webView) else { return false }
        if inspector.responds(to: showConsoleSelector) {
            inspector.perform(showConsoleSelector)
            detachIfPossible(inspector, for: webView)
            return true
        }
        return show(for: webView)
    }

    @discardableResult
    static func inspectElement(for webView: WKWebView) -> Bool {
        guard show(for: webView) else { return false }
        if let inspector = inspectorObject(for: webView),
           inspector.responds(to: toggleSelectionSelector) {
            inspector.perform(toggleSelectionSelector)
        }
        return true
    }

    static func close(for webView: WKWebView) {
        let id = ObjectIdentifier(webView)
        guard activeViewIDs.contains(id) else { return }
        activeViewIDs.remove(id)
        guard let inspector = inspectorObject(for: webView) else { return }
        let connected = inspector.responds(to: isConnectedSelector)
            && ((inspector.value(forKey: "isConnected") as? Bool) ?? false)
        let visible = inspector.responds(to: isVisibleSelector)
            && ((inspector.value(forKey: "isVisible") as? Bool) ?? false)
        if (connected || visible), inspector.responds(to: closeSelector) {
            inspector.perform(closeSelector)
        }
    }
}
