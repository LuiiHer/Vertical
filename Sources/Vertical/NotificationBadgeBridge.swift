import Foundation
import WebKit

/// Event-driven, zero-polling DOM unread badge bridge running in an isolated `WKContentWorld`.
/// Observes known notification targets and bounds discovery when YouTube renders its controls late.
@MainActor
enum NotificationBadgeBridge {
    static let world = WKContentWorld.world(name: "VerticalUnreadBadge")
    static let name = "verticalUnreadBadge"

    private static let scriptSource = """
    (() => {
        if (window.__verticalUnreadBadgeInstalled) return;
        window.__verticalUnreadBadgeInstalled = true;

        const EXCLUDE_RE = /\\b(like|dislike|me gusta|cart|carrito|basket|cesta|bag|share|compartir|comment|comentario|reply|responder|views?|vistas|followers?|seguidores|subscrib|suscrib|price|precio)\\b/i;
        const YT_HOST_RE = /(^|\\.)youtube\\.com$/i;
        const GENERIC_SEL = '[data-unread-count],[data-notification-count],[aria-label*="notification" i],[aria-label*="notificaci" i],[aria-label*="unread" i],[aria-label*="sin leer" i]';
        const BADGE_CHILD_SEL = '[class*="badge" i],[class*="count" i],[class*="counter" i],[class*="pill" i],[data-unread-count],[data-notification-count]';

        const documentID = crypto.randomUUID?.() || Math.random().toString(36).slice(2);
        window.__verticalUnreadBadgeDocument = documentID;
        const isYouTube = YT_HOST_RE.test(location.hostname);
        let lastKey = '0|0|none';
        let sending = false;
        let pending = null;
        let deliveryEpoch = 0;
        let scheduled = false;
        let targetObserver = null;
        let parentObserver = null;
        let bootObserver = null;
        let observedTarget = null;
        let bootTimeout = null;
        let discoveryAllowed = true;

        function parseBadgeText(raw) {
            if (!raw) return null;
            const s = String(raw).trim();
            if (!s || s.length > 24) return null;
            const m = s.match(/^([0-9]{1,4})(\\+)?$/);
            if (!m) return null;
            const n = parseInt(m[1], 10);
            if (!Number.isFinite(n) || n <= 0 || n > 9999) return null;
            if (!m[2] && n >= 1900 && n <= 2100) return null;
            return { count: n, overflow: Boolean(m[2]) || n > 99 };
        }

        function parseAriaCount(label) {
            if (!label || EXCLUDE_RE.test(label)) return null;
            const s = String(label).trim();
            if (!s || s.length > 96) return null;
            const m = s.match(/\\b([0-9]{1,4})(\\+)?\\s*(?:unread|new|notifications?|notificaciones?|sin leer)\\b/i)
                   || s.match(/\\b(?:unread|notifications?|notificaciones?|sin leer)\\s*[:\\(]?\\s*([0-9]{1,4})(\\+)?/i);
            if (!m) return null;
            const n = parseInt(m[1], 10);
            if (!Number.isFinite(n) || n <= 0 || n > 9999) return null;
            if (!m[2] && n >= 1900 && n <= 2100) return null;
            return { count: n, overflow: Boolean(m[2]) || n > 99 };
        }

        function isHidden(el) {
            if (!el || !el.isConnected) return true;
            if (el.hasAttribute('hidden')) return true;
            const style = window.getComputedStyle(el);
            return style && (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0');
        }

        function readYouTubeBell() {
            const btn = document.querySelector('ytd-notification-topbar-button-renderer');
            if (!btn) return { target: null, result: null };
            const badgeEl = btn.querySelector('.yt-spec-icon-badge-shape__badge, [class*="icon-badge-shape__badge"]');
            let parsed = null;
            if (badgeEl && !isHidden(badgeEl)) {
                parsed = parseBadgeText(badgeEl.textContent);
            }
            if (!parsed) {
                const ariaHost = btn.querySelector('button[aria-label], [aria-label]');
                if (ariaHost) parsed = parseAriaCount(ariaHost.getAttribute('aria-label'));
            }
            return {
                target: btn,
                result: parsed ? { count: parsed.count, overflow: parsed.overflow, source: 'youtube' } : { count: 0, overflow: false, source: 'youtube' }
            };
        }

        function readSemanticBadge() {
            const nodes = document.querySelectorAll(GENERIC_SEL);
            const limit = Math.min(nodes.length, 40);
            for (let i = 0; i < limit; i++) {
                const el = nodes[i];
                const meta = (el.getAttribute('aria-label') || '') + ' ' + (typeof el.className === 'string' ? el.className : '');
                if (EXCLUDE_RE.test(meta)) continue;

                const dataCount = el.getAttribute('data-unread-count') || el.getAttribute('data-notification-count');
                if (dataCount !== null) {
                    const p = parseBadgeText(dataCount);
                    if (p) return { target: el, result: { count: p.count, overflow: p.overflow, source: 'aria' } };
                    return { target: el, result: { count: 0, overflow: false, source: 'aria' } };
                }

                const child = el.querySelector(BADGE_CHILD_SEL);
                if (child && !isHidden(child)) {
                    const p = parseBadgeText(child.textContent);
                    if (p) return { target: el, result: { count: p.count, overflow: p.overflow, source: 'aria' } };
                }

                const ariaParsed = parseAriaCount(el.getAttribute('aria-label'));
                if (ariaParsed) {
                    return { target: el, result: { count: ariaParsed.count, overflow: ariaParsed.overflow, source: 'aria' } };
                }

                if (child) {
                    return { target: el, result: { count: 0, overflow: false, source: 'aria' } };
                }
            }
            return { target: null, result: null };
        }

        function emit(res) {
            const payload = res || { count: 0, overflow: false, source: 'none' };
            pending = payload;
            if (!sending) deliver();
        }

        function deliver() {
            const payload = pending;
            pending = null;
            if (!payload) return;
            const key = payload.count + '|' + (payload.overflow ? 1 : 0) + '|' + payload.source;
            if (key === lastKey) return;
            const epoch = deliveryEpoch;
            sending = true;
            Promise.resolve().then(() => window.webkit.messageHandlers.verticalUnreadBadge
                .postMessage({ ...payload, documentID })).then(accepted => {
                    if (accepted === true && epoch === deliveryEpoch) lastKey = key;
                }).catch(() => {}).finally(() => {
                    sending = false;
                    deliver();
                });
        }

        function attachTargetObserver(target) {
            if (observedTarget === target) return;
            targetObserver?.disconnect();
            parentObserver?.disconnect();
            observedTarget = target;
            if (!target) return;
            targetObserver = new MutationObserver(scheduleScan);
            targetObserver.observe(target, {
                childList: true,
                subtree: true,
                characterData: true,
                attributes: true,
                attributeFilter: ['aria-label', 'hidden', 'class', 'style', 'data-unread-count', 'data-notification-count']
            });
            parentObserver = new MutationObserver(() => {
                if (!target.isConnected) restartDiscovery();
            });
            // Direct child lists detect removal of the bell or its entire masthead.
            // No ancestor receives subtree observation after discovery.
            for (let parent = target.parentElement;
                 parent && parent !== document.body && parent !== document.documentElement;
                 parent = isYouTube ? parent.parentElement : null) {
                parentObserver.observe(parent, { childList: true });
            }
        }

        function stopDiscovery() {
            bootObserver?.disconnect();
            bootObserver = null;
            clearTimeout(bootTimeout);
            bootTimeout = null;
        }

        function ensureBootObserver() {
            if (bootObserver || !discoveryAllowed || document.hidden) return;
            const root = document.body || document.documentElement;
            if (!root) return;
            bootObserver = new MutationObserver(scheduleScan);
            bootObserver.observe(root, { childList: true, subtree: true });
            bootTimeout = setTimeout(() => {
                stopDiscovery();
                discoveryAllowed = false;
                scheduleScan();
            }, 2000);
        }

        function restartDiscovery() {
            discoveryAllowed = true;
            scheduleScan();
        }

        function scan() {
            scheduled = false;
            if (isYouTube && document.hidden) return;
            const found = isYouTube ? readYouTubeBell() : readSemanticBadge();
            attachTargetObserver(found.target);
            if (found.target) stopDiscovery();
            else if (isYouTube) ensureBootObserver();
            emit(found.result);
        }

        function scheduleScan() {
            if (scheduled) return;
            scheduled = true;
            Promise.resolve().then(scan);
        }

        if (isYouTube) {
            document.addEventListener('yt-navigate-finish', restartDiscovery, true);
            document.addEventListener('visibilitychange', () => {
                if (document.hidden) {
                    stopDiscovery();
                    attachTargetObserver(null);
                } else restartDiscovery();
            });
        }
        window.addEventListener('pageshow', event => {
            if (!event.persisted) return;
            deliveryEpoch++;
            lastKey = '';
            restartDiscovery();
        });
        scan();
    })();
    """

    private static let script = WKUserScript(
        source: scriptSource,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true,
        in: world
    )

    private final class Handler: NSObject, WKScriptMessageHandlerWithReply {
        private let onMessage: (WKScriptMessage, @escaping (Any?, String?) -> Void) -> Void
        init(onMessage: @escaping (WKScriptMessage, @escaping (Any?, String?) -> Void) -> Void) { self.onMessage = onMessage }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            onMessage(message, replyHandler)
        }
    }

    static func install(in webView: WKWebView, onMessage: @escaping (WKScriptMessage, @escaping (Any?, String?) -> Void) -> Void) {
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: name, contentWorld: world)
        controller.addScriptMessageHandler(Handler(onMessage: onMessage), contentWorld: world, name: name)
        controller.addUserScript(script)
    }

    static func uninstall(from webView: WKWebView) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: name, contentWorld: world)
    }
}
