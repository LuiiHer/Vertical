import Foundation
import WebKit

@main
struct SecurityTransportChecks {
    @MainActor
    static func main() async throws {
        let endpoint = URL(string: CommandLine.arguments[1])!
        let manifestDirectory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let iconURL = endpoint.appendingPathComponent("icon.png")
        let first = LocalFaviconHelper()
        let second = LocalFaviconHelper()
        let icons = await fetchPair(from: first, url: iconURL)
        precondition(icons[0] != nil && icons[0] == icons[1], "Same partition coalesces concurrent fetches")
        precondition(second.cachedIcon(for: iconURL.absoluteString) == nil)
        let secondIcon = await fetch(from: second, url: iconURL)
        precondition(secondIcon == icons[0])
        let scoped = LocalFaviconHelper.scopedPresentation(secondIcon)!
        precondition(LocalFaviconHelper.isScopedPresentation(scoped))
        precondition(LocalFaviconHelper.renderableImage(for: scoped) != nil)
        let (count, _) = try await URLSession.shared.data(from: endpoint.appendingPathComponent("requests"))
        precondition(String(decoding: count, as: UTF8.self) == "2,0", "Two partitions, two requests, zero cookie or auth headers")
        print("PASS favicon deduplication, partition isolation, stateless requests and scoped rendering")

        let shortcuts = LocalFaviconHelper()
        async let coldA = resolveShortcut(from: shortcuts, url: endpoint.appendingPathComponent("one"))
        async let coldB = resolveShortcut(from: shortcuts, url: endpoint.appendingPathComponent("two"))
        let (a, b) = await (coldA, coldB)
        precondition(a == icons[0] && a == b, "Cold shortcuts coalesce discovery by origin")
        let warm = await resolveShortcut(from: shortcuts, url: endpoint.appendingPathComponent("warm"))
        precondition(warm == a)
        var otherOrigin = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        otherOrigin.host = "localhost"
        let missing = await resolveShortcut(from: shortcuts, url: otherOrigin.url!)
        let retry = await resolveShortcut(from: shortcuts, url: otherOrigin.url!)
        precondition(missing == nil && retry == nil, "An unavailable origin cannot borrow another icon")
        let (shortcutCount, _) = try await URLSession.shared.data(from: endpoint.appendingPathComponent("shortcut-count"))
        precondition(String(decoding: shortcutCount, as: UTF8.self) == "2,3,0", "Warm and negative lookups generate no traffic")
        print("PASS cold discovery, warm shortcut cache, negative cache and origin isolation")

        guard #available(macOS 15.4, *) else { return }
        let ext = try await WKWebExtension(resourceBaseURL: manifestDirectory)
        let context = WKWebExtensionContext(for: ext)
        let pattern = try WKWebExtension.MatchPattern(string: "http://127.0.0.1/*")
        var websocket = URLComponents(url: endpoint.appendingPathComponent("socket"), resolvingAgainstBaseURL: false)!
        websocket.scheme = "ws"
        let address = websocket.url!.absoluteString
        func authorize(_ candidate: String = address) -> URL? {
            ExtensionSocket.authorizedDestination(candidate,
                hasNativeMessaging: context.hasPermission(.nativeMessaging),
                hasHostAccess: { context.hasAccess(to: $0) })
        }
        precondition(authorize() == nil, "Requested permissions are insufficient")
        context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)
        precondition(authorize() == nil, "Native messaging alone is insufficient")
        context.setPermissionStatus(.grantedExplicitly, for: pattern)
        let approved = authorize()!
        precondition(approved == websocket.url)
        var wrongHost = websocket
        wrongHost.host = "localhost"
        precondition(authorize(wrongHost.url!.absoluteString) == nil)
        var wrongScheme = websocket
        wrongScheme.scheme = "wss"
        precondition(authorize(wrongScheme.url!.absoluteString) == nil)
        precondition(authorize(address + "#fragment") == nil)
        precondition(!ExtensionSocket.allowsNativeHandshake(policy: ["extension_pages": "default-src 'none'"]))
        precondition(!ExtensionSocket.allowsNativeHandshake(policy: "CONNECT-SRC 'self'"))
        precondition(ExtensionSocket.allowsNativeHandshake(policy: "script-src 'self'; object-src 'none'"))

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let socket = session.webSocketTask(with: approved)
        socket.resume()
        let frame = try await socket.receive()
        guard case .string("vertical-security-fixture") = frame else { preconditionFailure("Unexpected loopback frame") }
        socket.cancel(with: .normalClosure, reason: nil)

        context.setPermissionStatus(.deniedExplicitly, for: pattern)
        precondition(authorize() == nil, "Revoked host grants fail closed")
        print("PASS WebKit grant decisions, CSP guard and approved loopback handshake")
    }

    private static func resolveShortcut(from store: LocalFaviconHelper, url: URL) async -> String? {
        await withCheckedContinuation { continuation in
            store.resolveShortcutIcon(for: url) { continuation.resume(returning: $0) }
        }
    }

    private static func fetch(from store: LocalFaviconHelper, url: URL) async -> String? {
        await withCheckedContinuation { continuation in
            store.fetchFavicon(from: url, forSiteURL: url) { continuation.resume(returning: $0) }
        }
    }

    private static func fetchPair(from store: LocalFaviconHelper, url: URL) async -> [String?] {
        async let first = fetch(from: store, url: url)
        async let second = fetch(from: store, url: url)
        return await [first, second]
    }
}
