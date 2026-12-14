#if VERTICAL_UBO
import AppKit
import CryptoKit
import WebKit

@available(macOS 15.4, *)
@MainActor
final class UBlockCandidate: NSObject, WKNavigationDelegate {
    static let shared = UBlockCandidate()
    static let identifier = "vertical-ubo-candidate"
    static let package: URL? = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("uBlock0.chromium"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path)
        else { return nil }
        return url
    }()

    private(set) var context: WKWebExtensionContext?
    private(set) var appliedRevision = 0
    private(set) var status = tr("Starting uBlock Origin")
    private static let disabledKey = "vertical.uBlockOrigin.disabled"
    var enabled: Bool { !UserDefaults.standard.bool(forKey: Self.disabledKey) }
    private var loading = false

    func setEnabled(_ enabled: Bool, controller: WKWebExtensionController) throws {
        if !enabled, let context, context.isLoaded { try controller.unload(context) }
        UserDefaults.standard.set(!enabled, forKey: Self.disabledKey)
        if !enabled {
            context = nil
            dashboardWindow?.close()
            dashboardWindow = nil
            dashboard = nil
            revision += 1
            list = nil
            trustedHosts = []
            status = tr("Disabled")
            onPolicyChange?()
        }
    }
    private var revision = 0
    private var list: WKContentRuleList?
    private var trustedHosts: Set<String> = []
    private let installed = NSMapTable<WKUserContentController, WKContentRuleList>(
        keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var store: WKContentRuleListStore?
    private var dashboardWindow: NSWindow?
    private(set) var dashboard: WKWebView?
    var onPolicyChange: (() -> Void)?

    func load(controller: WKWebExtensionController, profile: BrowserProfile,
              register: (WKWebExtensionContext) -> Void) async {
        guard enabled, !loading, context == nil, let package = Self.package,
              FileManager.default.fileExists(atPath: package.appendingPathComponent("manifest.json").path),
              let root = profile.root else { return }
        loading = true
        defer { loading = false }
        do {
            let directory = root.appendingPathComponent("UBlockRules", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            store = WKContentRuleListStore(url: directory)
            let staged = try await Task.detached {
                let runtime = root.appendingPathComponent("UBlockRuntime", isDirectory: true)
                let revision = try String(contentsOf: package.appendingPathComponent("vertical-revision"),
                                          encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
                guard revision.count == 64, revision.allSatisfy(\.isHexDigit) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let location = runtime.appendingPathComponent(revision, isDirectory: true)
                let manager = FileManager.default
                if manager.fileExists(atPath: location.path) { return location }
                try manager.createDirectory(at: runtime, withIntermediateDirectories: true)
                let stage = runtime.appendingPathComponent(UUID().uuidString, isDirectory: true)
                defer { try? manager.removeItem(at: stage) }
                try manager.copyItem(at: package, to: stage)
                do { try manager.moveItem(at: stage, to: location) }
                catch where manager.fileExists(atPath: location.path) {}
                return location
            }.value
            fputs("[UBO_CANDIDATE] opening staged MV2 manifest\n", stderr)
            let ext = try await WKWebExtension(resourceBaseURL: staged)
            guard enabled else { return }
            let candidate = WKWebExtensionContext(for: ext)
            candidate.uniqueIdentifier = Self.identifier
            candidate.baseURL = URL(string: "webkit-extension://\(Self.identifier)/")!
            for permission in ext.requestedPermissions {
                candidate.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in ext.requestedPermissionMatchPatterns {
                candidate.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            context = candidate
            fputs("[UBO_CANDIDATE] loading MV2 context\n", stderr)
            try controller.load(candidate)
            register(candidate)
            fputs("[UBO_CANDIDATE] waking original background\n", stderr)
            try await candidate.loadBackgroundContent()
            print("[UBO_CANDIDATE] context loaded \(candidate.errors.map(\.localizedDescription))")
        } catch {
            status = tr("uBlock Origin could not start")
            print("[UBO_CANDIDATE] background error \(error)")
            if context?.isLoaded != true { context = nil }
        }
    }

    func accept(_ message: Any, application: String?, from sender: WKWebExtensionContext,
                reply: @escaping (Any?, Error?) -> Void) -> Bool {
        guard enabled, application == "vertical-ubo-policy", sender === context else { return false }
        if let data = message as? [String: Any], let failure = data["failure"] as? String {
            status = tr("uBlock Origin could not start")
            print("[UBO_CANDIDATE] original startup failed: \(failure.prefix(350))")
            reply([:], nil)
            return true
        }
        guard let data = message as? [String: Any],
              let rules = data["rules"] as? [[String: Any]], rules.count <= 500,
              let hosts = data["hosts"] as? [String], hosts.count <= 1_000,
              let unsupported = data["unsupported"] as? [String: Int], unsupported.count <= 10,
              unsupported.values.allSatisfy({ $0 > 0 }),
              hosts.allSatisfy({ SiteIdentity.host($0) != nil }),
              let encoded = try? JSONSerialization.data(withJSONObject: rules),
              encoded.count <= 512_000,
              rules.allSatisfy(Self.isSupportedRule) else {
            reply(nil, NSError(domain: Self.identifier, code: 1))
            return true
        }
        let valid = unsupported.isEmpty
        let report = unsupported.sorted(by: { $0.key < $1.key })
            .map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        let newTrustedHosts = Set(hosts.compactMap(SiteIdentity.host))
        if newTrustedHosts != trustedHosts {
            trustedHosts = newTrustedHosts
            onPolicyChange?()
        }
        revision += 1
        let version = revision
        Task {
            var replacement: WKContentRuleList?
            var nextStatus = tr("Partial network coverage · %d rules", valid ? rules.count : 0)
            if !valid { nextStatus = tr("Network rules skipped: %@", report) }
            do {
                if valid, !rules.isEmpty, let store {
                    let digest = SHA256.hash(data: encoded).prefix(8).map { String(format: "%02x", $0) }.joined()
                    let identifier = "ubo-\(digest)"
                    if let cached = try? await store.lookUpContentRuleList(forIdentifier: identifier) {
                        replacement = cached
                    } else {
                        replacement = try await store.compileContentRuleList(
                            forIdentifier: identifier, encodedContentRuleList: String(decoding: encoded, as: UTF8.self))
                        if replacement == nil { nextStatus = tr("WebKit could not compile the network rules") }
                    }
                }
            } catch {
                nextStatus = tr("WebKit could not compile the network rules")
            }
            guard version == revision else {
                if let replacement, replacement.identifier != list?.identifier {
                    try? await store?.removeContentRuleList(forIdentifier: replacement.identifier)
                }
                reply(["superseded": true], nil)
                return
            }
            let previous = list
            list = replacement
            appliedRevision = version
            status = nextStatus
            onPolicyChange?()
            print("[UBO_CANDIDATE] \(status), revision=\(version)")
            reply(["revision": version, "unsupported": unsupported], nil)
            if let previous, previous.identifier != replacement?.identifier {
                try? await store?.removeContentRuleList(forIdentifier: previous.identifier)
            }
        }
        return true
    }

    private static func isSupportedRule(_ rule: [String: Any]) -> Bool {
        guard rule.count == 2, let trigger = rule["trigger"] as? [String: Any],
              let regex = trigger["url-filter"] as? String, regex.hasPrefix("^http"),
              regex.utf8.count <= 512, let types = trigger["resource-type"] as? [String],
              !types.isEmpty, Set(types).isSubset(of: ["image", "script", "style-sheet", "font", "media"]),
              trigger["url-filter-is-case-sensitive"] is Bool,
              let action = rule["action"] as? [String: String], action.count == 1,
              let type = action["type"], ["block", "ignore-previous-rules"].contains(type)
        else { return false }
        if let frames = trigger["if-frame-url"] as? [String] {
            return trigger.count == 4 && !frames.isEmpty && frames.count <= 64 &&
                frames.allSatisfy { $0.hasPrefix("^http") && $0.utf8.count <= 512 }
        }
        return trigger.count == 3
    }

    func apply(to web: WKWebView, url: URL, shieldEnabled: Bool) {
        let content = web.configuration.userContentController
        let host = url.host?.lowercased()
        let trusted = host.map { host in
            trustedHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        } ?? false
        let desired = shieldEnabled && !trusted ? list : nil
        let previous = installed.object(forKey: content)
        if previous !== desired {
            if let previous { content.remove(previous) }
            installed.removeObject(forKey: content)
            if let desired {
                content.add(desired)
                installed.setObject(desired, forKey: content)
            }
        }
    }

    func openDashboard(_ path: String = "/dashboard.html") {
        guard let context, let configuration = context.webViewConfiguration else { return }
        if dashboardWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "uBlock Origin · Experimental"
            window.center()
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = self
            window.contentView = view
            dashboard = view
            dashboardWindow = window
        }
        if let url = URL(string: path, relativeTo: context.baseURL)?.absoluteURL {
            dashboard?.load(URLRequest(url: url))
        }
        dashboardWindow?.makeKeyAndOrderFront(nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        decisionHandler(url?.scheme == context?.baseURL.scheme &&
                        url?.host == context?.baseURL.host && action.targetFrame != nil ? .allow : .cancel)
    }
}
#endif
