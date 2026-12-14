import Foundation
import WebKit

/// Provides a strictly isolated, origin-validated "Add to Vertical" UX on official
/// `https://chromewebstore.google.com/detail/...` extension pages.
enum CWSInstallHelper {
    static let handlerName = "verticalCWSInstall"
    static let contentWorld = WKContentWorld.world(name: "verticalCWSInstall")

    static let userScript: WKUserScript = {
        let addLabel = tr("Añadir a Vertical")
        let installingLabel = tr("Instalando…")
        let installedLabel = tr("Instalada en Vertical")
        let source = """
        (() => {
          if (window !== window.top || location.protocol !== "https:" || location.hostname !== "chromewebstore.google.com") return;
          if (window.__verticalCWSInit) return;
          window.__verticalCWSInit = true;

          const LABELS = {
            add: \(String(data: try! JSONEncoder().encode(addLabel), encoding: .utf8)!),
            installing: \(String(data: try! JSONEncoder().encode(installingLabel), encoding: .utf8)!),
            installed: \(String(data: try! JSONEncoder().encode(installedLabel), encoding: .utf8)!)
          };

          let currentId = null;
          let busy = false;
          let debounceTimer = null;

          function extractId() {
            const parts = location.pathname.split("/").filter(Boolean);
            if (parts[0] !== "detail" || parts.length < 2 || parts.length > 3) return null;
            const id = parts[parts.length - 1].toLowerCase();
            return /^[a-p]{32}$/.test(id) ? id : null;
          }

          function removeButton() {
            const existing = document.getElementById("vertical-cws-btn");
            if (existing) existing.remove();
          }

          function applyButtonState(btn, state) {
            btn.dataset.state = state;
            if (state === "installed") {
              btn.textContent = LABELS.installed;
              btn.disabled = true;
              btn.style.background = "#188038";
              btn.style.color = "#fff";
              btn.style.cursor = "default";
              btn.style.opacity = "0.92";
            } else if (state === "installing") {
              btn.textContent = LABELS.installing;
              btn.disabled = true;
              btn.style.background = "#1a73e8";
              btn.style.color = "#fff";
              btn.style.cursor = "progress";
              btn.style.opacity = "0.85";
            } else {
              btn.textContent = LABELS.add;
              btn.disabled = false;
              btn.style.background = "#1a73e8";
              btn.style.color = "#fff";
              btn.style.cursor = "pointer";
              btn.style.opacity = "1";
            }
          }

          function ensureButton(extId, initialState) {
            let btn = document.getElementById("vertical-cws-btn");
            if (!btn) {
              btn = document.createElement("button");
              btn.id = "vertical-cws-btn";
              btn.type = "button";
              btn.style.cssText = [
                "position:fixed", "top:74px", "right:24px", "z-index:2147483647",
                "height:38px", "padding:0 18px", "border:none", "border-radius:19px",
                "font:600 13px/1 -apple-system,BlinkMacSystemFont,sans-serif",
                "box-shadow:0 4px 14px rgba(0,0,0,0.22)",
                "transition:transform 0.12s ease, opacity 0.15s ease"
              ].join(";");
              btn.addEventListener("click", async (ev) => {
                if (!ev.isTrusted || busy || !currentId) return;
                const targetId = currentId;
                busy = true;
                applyButtonState(btn, "installing");
                try {
                  const res = await window.webkit.messageHandlers.verticalCWSInstall.postMessage({
                    action: "install",
                    extensionId: targetId
                  });
                  if (currentId !== targetId) return;
                  if (res && res.state === "installed") {
                    applyButtonState(btn, "installed");
                  } else {
                    applyButtonState(btn, "available");
                  }
                } catch (_) {
                  if (currentId === targetId) applyButtonState(btn, "available");
                } finally {
                  busy = false;
                }
              });
              (document.body || document.documentElement).appendChild(btn);
            }
            applyButtonState(btn, initialState || "available");
          }

          async function sync() {
            const extId = extractId();
            if (!extId) {
              currentId = null;
              removeButton();
              return;
            }
            if (extId === currentId && document.getElementById("vertical-cws-btn")) return;
            currentId = extId;
            busy = false;
            try {
              const res = await window.webkit.messageHandlers.verticalCWSInstall.postMessage({
                action: "queryState",
                extensionId: extId
              });
              if (currentId !== extId) return;
              ensureButton(extId, (res && res.state) || "available");
            } catch (_) {}
          }

          function scheduleSync() {
            if (debounceTimer) clearTimeout(debounceTimer);
            debounceTimer = setTimeout(sync, 120);
          }

          const wrapHistory = (fn) => function () {
            const out = fn.apply(this, arguments);
            scheduleSync();
            return out;
          };
          history.pushState = wrapHistory(history.pushState);
          history.replaceState = wrapHistory(history.replaceState);
          window.addEventListener("popstate", scheduleSync);
          window.addEventListener("hashchange", scheduleSync);
          new MutationObserver(scheduleSync).observe(document.documentElement, { childList: true, subtree: true });
          sync();
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: contentWorld)
    }()

    /// Validates origin, main frame, active URL match, and payload schema.
    static func validateRequest(
        body: Any,
        isMainFrame: Bool,
        originProtocol: String,
        originHost: String,
        pageURL: URL?,
        privateBrowsing: Bool
    ) -> (action: String, extensionId: String)? {
        guard !privateBrowsing,
              isMainFrame,
              originProtocol.lowercased() == "https",
              originHost.lowercased() == "chromewebstore.google.com",
              let pageURL,
              let urlExtId = CRXPackageHelper.extractExtensionId(from: pageURL.absoluteString),
              let dict = body as? [String: Any],
              let action = dict["action"] as? String,
              ["queryState", "install"].contains(action),
              let payloadId = dict["extensionId"] as? String,
              CRXPackageHelper.isValidExtensionId(payloadId),
              payloadId.lowercased() == urlExtId else {
            return nil
        }
        return (action, urlExtId)
    }
}
