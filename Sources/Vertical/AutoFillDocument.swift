import Foundation
import WebKit

/// The marker lives only in the main frame's isolated world and dies with that document.
@MainActor
struct AutoFillDocument {
    private static let world = WKContentWorld.world(name: "VerticalAutoFill")
    private let marker: String
    private let href: String
    private let origin: String

    static func capture(in web: WKWebView, origin: String) async throws -> Self? {
        let marker = UUID().uuidString
        let result = try await web.callAsyncJavaScript("""
            if (location.origin !== origin) return null;
            globalThis.verticalAutoFillMarker = marker;
            return location.href;
            """, arguments: ["origin": origin, "marker": marker], in: nil, contentWorld: world)
        guard let href = result as? String else { return nil }
        return Self(marker: marker, href: href, origin: origin)
    }

    func fill(in web: WKWebView, username: String, password: String) async throws -> Bool {
        let result = try await web.callAsyncJavaScript("""
            if (globalThis.verticalAutoFillMarker !== marker ||
                location.origin !== origin || location.href !== href) return false;
            delete globalThis.verticalAutoFillMarker;
            const candidates = [...document.querySelectorAll('input[type="password"]')];
            const pwd = candidates.find(input => !input.matches(':disabled,[readonly]'));
            if (!pwd) return false;
            const form = pwd.form || pwd.closest('form');
            let user = form?.querySelector('input[autocomplete="username"], input[type="email"], input[type="text"], input[name*="user"], input[name*="login"]');
            if (!user) {
                const inputs = [...document.querySelectorAll('input')];
                const preceding = inputs.slice(0, inputs.indexOf(pwd));
                user = preceding.reverse().find(input => ['text', 'email'].includes(input.type));
            }
            if (user && (user === pwd || user.matches(':disabled,[readonly]'))) user = null;
            if (user) user.value = username;
            pwd.value = password;
            for (const input of [user, pwd]) {
                if (!input) continue;
                input.dispatchEvent(new Event('input', { bubbles: true }));
                input.dispatchEvent(new Event('change', { bubbles: true }));
            }
            return true;
            """, arguments: ["marker": marker, "href": href, "origin": origin, "username": username, "password": password],
            in: nil, contentWorld: Self.world)
        return result as? Bool == true
    }
}
