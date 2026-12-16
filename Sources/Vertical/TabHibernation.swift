import Foundation
import WebKit

struct SidebarHibernationAction: Sendable {
    static let notification = Notification.Name("VerticalSidebarHibernationAction")

    let windowID: UUID
    let spaceID: String
    let tabID: String
    let hibernate: Bool

    func post() {
        NotificationCenter.default.post(name: Self.notification, object: self)
    }
}

enum TabHibernation: String, CaseIterable {
    case off
    case fifteen = "15"
    case thirty = "30"
    case hour = "60"
    case twoHours = "120"

    static let preference = "tabHibernationMinutes"
    static let defaultValue = Self.fifteen

    var label: String {
        switch self {
        case .off: return tr("Desactivada")
        case .fifteen: return tr("15 min")
        case .thirty: return tr("30 min")
        case .hour: return tr("1 h")
        case .twoHours: return tr("2 h")
        }
    }

    func isDue(since idleSince: TimeInterval?, now: TimeInterval) -> Bool {
        guard let minutes = Int(rawValue), let idleSince else { return false }
        return now - idleSince >= TimeInterval(minutes * 60)
    }

    static let world = WKContentWorld.world(name: "vertical.hibernation")
    static let safetyCheck = "globalThis.verticalCanHibernate?.() === true"

    // Block hibernation while the user has unsent edits, active editable focus,
    // or active async generation/streaming; fail closed on any ambiguity.
    static let monitor = WKUserScript(source: """
        (() => {
            if (typeof globalThis.verticalCanHibernate === 'function') return;
            const seen = new WeakSet();
            const tracked = new Set();
            let nonTextDirty = false;
            let detachedDirty = false;

            function isTextControl(el) {
                if (!el || el.nodeType !== 1) return false;
                if (el.isContentEditable) return true;
                if (el.tagName === 'TEXTAREA') return true;
                if (el.tagName === 'INPUT') {
                    const t = (el.type || 'text').toLowerCase();
                    return !['hidden', 'submit', 'button', 'reset', 'image', 'checkbox', 'radio', 'file', 'range', 'color'].includes(t);
                }
                return false;
            }

            function rawHasText(el) {
                if (!el) return false;
                if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
                    return (el.value || '').trim().length > 0;
                }
                if (el.isContentEditable) {
                    return (el.textContent || '').trim().length > 0;
                }
                return true;
            }

            function hasContent(el) {
                return Boolean(el && el.isConnected && rawHasText(el));
            }

            function track(target) {
                if (!target || target.nodeType !== 1) return;
                if (!isTextControl(target)) {
                    nonTextDirty = true;
                    return;
                }
                if (seen.has(target)) return;
                seen.add(target);
                tracked.add(new WeakRef(target));
            }

            for (const event of ['beforeinput', 'input', 'change']) {
                addEventListener(event, (e) => track(e.target), { capture: true, passive: true });
            }
            addEventListener('submit', (e) => {
                if (e.defaultPrevented) return;
                nonTextDirty = false;
                detachedDirty = false;
            }, { capture: false, passive: true });
            addEventListener('reset', () => {
                nonTextDirty = false;
                detachedDirty = false;
            }, { capture: true, passive: true });

            globalThis.verticalCanHibernate = () => {
                try {
                    if (document.readyState !== 'complete') return false;
                    if (document.designMode && document.designMode.match(/^on$/i)) return false;
                    const active = document.activeElement;
                    if (active && (active.isContentEditable || /^(INPUT|TEXTAREA|SELECT|IFRAME)$/i.test(active.tagName))) {
                        return false;
                    }
                    if (nonTextDirty || detachedDirty) return false;
                    if (document.querySelector('[aria-busy="true"], [data-testid="stop-button"], button[aria-label*="Stop" i], button[aria-label*="Detener" i]')) {
                        return false;
                    }
                    let hasDraft = false;
                    for (const reference of tracked) {
                        const el = reference.deref();
                        if (!el) { tracked.delete(reference); continue; }
                        if (!el.isConnected) {
                            if (rawHasText(el)) {
                                detachedDirty = true;
                            }
                            tracked.delete(reference);
                            seen.delete(el);
                        } else if (hasContent(el)) {
                            hasDraft = true;
                        }
                    }
                    if (hasDraft || detachedDirty) return false;
                    return true;
                } catch {
                    return false;
                }
            };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
}
