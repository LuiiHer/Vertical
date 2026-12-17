import Foundation
import WebKit

/// Adapted under the MIT License from `driceroland/Search`
/// (`Sources/Search/ExtensionPageScript.swift`, commit `cc88ef4a4f193b992805524102d5b95a5c0812ce`),
/// Copyright (c) 2026 Office Commun / driceroland.
///
/// Validates and runs an extension's own `web_accessible_resources` script in a
/// top-level http(s) page when explicitly permitted by manifest & host grants.
@available(macOS 15.4, *)
@MainActor
enum ExtensionPageScript {
    static let handlerName = "verticalPageScript"
    private static var ran = Set<String>()

    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    nonisolated static func normalized(_ path: String) -> String? {
        guard let decoded = path.removingPercentEncoding else { return nil }
        var parts = decoded.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.first == "" { parts.removeFirst() }
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\0") || $0.contains("\\") })
        else { return nil }
        return parts.joined(separator: "/")
    }

    nonisolated static func accessible(_ path: String, to page: URL, manifest: [String: Any]) -> Bool {
        let entries = manifest["web_accessible_resources"] as? [Any] ?? []
        for entry in entries {
            if let glob = entry as? String {
                if globMatches(glob, path) { return true }
                continue
            }
            guard let entry = entry as? [String: Any],
                  let resources = entry["resources"] as? [String],
                  resources.contains(where: { globMatches($0, path) }) else { continue }
            if patterns(entry["matches"], cover: page) { return true }
        }
        return false
    }

    nonisolated static func patterns(_ list: Any?, cover page: URL) -> Bool {
        for string in list as? [String] ?? [] {
            if string == "<all_urls>", ["http", "https"].contains(page.scheme?.lowercased() ?? "") { return true }
            if let pattern = try? WKWebExtension.MatchPattern(string: string), pattern.matches(page) { return true }
        }
        return false
    }

    nonisolated static func mayScript(_ page: URL, manifest: [String: Any], hasScripting: Bool) -> Bool {
        if hasScripting { return true }
        for entry in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            if patterns(entry["matches"], cover: page), !patterns(entry["exclude_matches"], cover: page) { return true }
        }
        return false
    }

    nonisolated static func globMatches(_ glob: String, _ path: String) -> Bool {
        let trimmed = glob.hasPrefix("/") ? String(glob.dropFirst()) : glob
        let pattern = "^" + trimmed.split(separator: "*", omittingEmptySubsequences: false)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".*") + "$"
        return path.range(of: pattern, options: .regularExpression) != nil
    }

    @MainActor
    final class Handler: NSObject, WKScriptMessageHandlerWithReply {
        let id: String
        let world: WKContentWorld
        weak var context: WKWebExtensionContext?
        var rootDirectory: URL?

        init(id: String, context: WKWebExtensionContext?, rootDirectory: URL?) {
            self.id = id
            self.context = context
            self.rootDirectory = rootDirectory
            self.world = .world(name: "WebExtension-" + id)
            super.init()
        }

        func attach(_ controller: WKUserContentController) {
            controller.addScriptMessageHandler(self, contentWorld: world, name: ExtensionPageScript.handlerName)
        }

        func detach(_ controller: WKUserContentController) {
            controller.removeScriptMessageHandler(forName: ExtensionPageScript.handlerName, contentWorld: world)
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
            guard let body = message.body as? [String: Any],
                  let rawPath = body["path"] as? String,
                  let token = body["token"] as? String, !token.isEmpty, token.count <= 128,
                  let webView = message.webView,
                  message.frameInfo.isMainFrame,
                  let pageURL = webView.url,
                  ["http", "https"].contains(pageURL.scheme?.lowercased() ?? ""),
                  let context, context.isLoaded,
                  let rootDirectory else {
                replyHandler(nil, "Page script request refused")
                return
            }

            let dedupKey = "\(id):\(token)"
            guard !ExtensionPageScript.ran.contains(dedupKey) else {
                replyHandler(["ok": true, "dedup": true], nil)
                return
            }

            guard context.hasPermission(.scripting) || ExtensionPageScript.mayScript(pageURL, manifest: context.webExtension.manifest, hasScripting: false),
                  context.hasAccess(to: pageURL),
                  SecuritySanitizers.matchingSecurityOrigin(
                      scheme: message.frameInfo.securityOrigin.protocol,
                      host: message.frameInfo.securityOrigin.host,
                      port: message.frameInfo.securityOrigin.port,
                      against: pageURL
                  ),
                  let cleanPath = ExtensionPageScript.normalized(rawPath),
                  ExtensionPageScript.accessible(cleanPath, to: pageURL, manifest: context.webExtension.manifest) else {
                replyHandler(nil, "Page script not permitted for \(pageURL.host ?? "")")
                return
            }

            let fileURL = rootDirectory.appendingPathComponent(cleanPath).standardizedFileURL
            guard SecuritySanitizers.isContainedRegularFile(fileURL, inside: rootDirectory),
                  let source = try? String(contentsOf: fileURL, encoding: .utf8) else {
                replyHandler(nil, "Page script file unavailable")
                return
            }

            ExtensionPageScript.ran.insert(dedupKey)
            if ExtensionPageScript.ran.count > 4096 { ExtensionPageScript.ran.removeAll() }

            let wrapper = """
            if (location.href !== expectedHref) return { ok: false, reason: 'navigated' };
            (0, eval)(scriptSource);
            return { ok: true };
            """
            webView.callAsyncJavaScript(
                wrapper,
                arguments: ["expectedHref": pageURL.absoluteString, "scriptSource": source],
                in: nil,
                in: .page
            ) { result in
                MainActor.assumeIsolated {
                    switch result {
                    case .success(let val): replyHandler(val ?? ["ok": true], nil)
                    case .failure(let err): replyHandler(nil, err.localizedDescription)
                    }
                }
            }
        }
    }
}
