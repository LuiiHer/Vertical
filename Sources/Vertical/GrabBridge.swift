import Foundation
import WebKit

private final class WeakGrabMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: GrabBridge?

    init(_ target: GrabBridge) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handleMessage(message)
    }
}

@MainActor
final class GrabBridge {
    static let messageHandlerName = "verticalGrab"
    static let contentWorld = WKContentWorld.world(name: "VerticalGrab")

    private weak var activeWebView: WKWebView?
    private var activeTabID: String?
    private var sessionToken: String?
    private var registeredController: WKUserContentController?

    var onCandidateCaptured: ((GrabInspectCandidate) -> Void)?
    var onExitRequested: (() -> Void)?

    var isActive: Bool { activeWebView != nil && sessionToken != nil }
    var currentTabID: String? { activeTabID }

    func activate(on webView: WKWebView, tabID: String) {
        deactivate()
        let token = UUID().uuidString
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: Self.messageHandlerName, contentWorld: Self.contentWorld)
        controller.add(WeakGrabMessageHandler(self), contentWorld: Self.contentWorld, name: Self.messageHandlerName)

        activeWebView = webView
        activeTabID = tabID
        sessionToken = token
        registeredController = controller

        // The overlay runs in an isolated content world so hostile page scripts can
        // neither see the message handler nor read the session token.
        let script = Self.buildOverlayScript(token: token)
        webView.evaluateJavaScript(script, in: nil, in: Self.contentWorld, completionHandler: nil)
    }

    func deactivate() {
        if let webView = activeWebView {
            webView.evaluateJavaScript(
                "window.__verticalGrabCleanup && window.__verticalGrabCleanup();",
                in: nil, in: Self.contentWorld, completionHandler: nil)
        }
        registeredController?.removeScriptMessageHandler(forName: Self.messageHandlerName, contentWorld: Self.contentWorld)
        registeredController = nil
        activeWebView = nil
        activeTabID = nil
        sessionToken = nil
    }

    func handleMessage(_ message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              message.world == Self.contentWorld,
              message.frameInfo.isMainFrame,
              let webView = activeWebView,
              message.webView === webView,
              let expectedToken = sessionToken,
              let body = message.body as? [String: Any],
              let token = body["token"] as? String,
              token == expectedToken,
              let type = body["type"] as? String else {
            return
        }

        if type == "exit" {
            onExitRequested?()
            return
        }

        guard type == "select" else { return }
        let pageURL = GrabSecurity.sanitizedOriginURL(webView.url?.absoluteString ?? "")
        let tagName = (body["tagName"] as? String ?? "element").lowercased()
        let limitation = body["limitation"] as? String

        if limitation == "protected-input" {
            let candidate = GrabInspectCandidate(
                tagName: tagName,
                sourceURL: pageURL,
                limitation: tr("Campo protegido o editable excluido por privacidad."),
                color: nil, typography: nil, text: nil, linkURL: nil,
                imageURL: nil, imageWidth: 0, imageHeight: 0,
                svgMarkup: nil, summaryCSS: nil, sanitizedHTML: nil
            )
            onCandidateCaptured?(candidate)
            return
        }

        var color: GrabColorValue?
        if let c = body["color"] as? [String: Any],
           let hex = c["hex"] as? String,
           let rgb = c["rgb"] as? String,
           let hsl = c["hsl"] as? String {
            color = GrabColorValue(
                hex: hex,
                rgb: rgb,
                hsl: hsl,
                backgroundHex: c["bgHex"] as? String,
                backgroundRGB: c["bgRgb"] as? String,
                backgroundHSL: c["bgHsl"] as? String
            )
        }

        var typography: GrabTypographyValue?
        if let t = body["typography"] as? [String: Any],
           let family = t["fontFamily"] as? String,
           let size = t["fontSize"] as? String,
           let weight = t["fontWeight"] as? String,
           let lineHeight = t["lineHeight"] as? String,
           let letterSpacing = t["letterSpacing"] as? String {
            typography = GrabTypographyValue(
                fontFamily: family,
                fontSize: size,
                fontWeight: weight,
                lineHeight: lineHeight,
                letterSpacing: letterSpacing
            )
        }

        let rawText = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedText = rawText.flatMap { $0.isEmpty ? nil : GrabSecurity.boundedUTF8($0, maxBytes: GrabSecurity.maxTextBytes) }
        let rawLink = body["linkURL"] as? String
        let cleanLink = rawLink.flatMap {
            let s = GrabSecurity.sanitizedOriginURL($0)
            return s.isEmpty ? nil : s
        }
        let rawImageURL = body["imageURL"] as? String
        let cleanImageURL = rawImageURL.flatMap { url -> String? in
            if url.hasPrefix("data:image/") && !url.hasPrefix("data:image/svg+xml") {
                return GrabSecurity.boundedUTF8(url, maxBytes: GrabSecurity.maxImageBytes)
            }
            let s = GrabSecurity.sanitizedOriginURL(url)
            return s.isEmpty ? nil : s
        }
        let imgWidth = body["imageWidth"] as? Int ?? 0
        let imgHeight = body["imageHeight"] as? Int ?? 0
        let safeSVG = (body["svgMarkup"] as? String).flatMap { GrabSecurity.sanitizeSVG($0) }
        let summaryCSS = (body["summaryCSS"] as? String).flatMap {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : GrabSecurity.boundedUTF8(trimmed, maxBytes: GrabSecurity.maxTextBytes)
        }
        let safeHTML = (body["html"] as? String).flatMap { GrabSecurity.sanitizeInertHTML($0) }

        let localizedLimitation: String? = {
            switch limitation {
            case "cross-origin-iframe":
                return tr("Iframe de origen cruzado: el contenido interno está aislado por seguridad.")
            case "tainted-canvas":
                return tr("Canvas protegido o tainted: no se pueden extraer píxeles.")
            case "protected-media":
                return tr("Elemento multimedia protegido: solo se capturan metadatos de estilo.")
            default:
                return nil
            }
        }()

        let candidate = GrabInspectCandidate(
            tagName: tagName,
            sourceURL: pageURL,
            limitation: localizedLimitation,
            color: color,
            typography: typography,
            text: boundedText,
            linkURL: cleanLink,
            imageURL: cleanImageURL,
            imageWidth: imgWidth,
            imageHeight: imgHeight,
            svgMarkup: safeSVG,
            summaryCSS: summaryCSS,
            sanitizedHTML: safeHTML
        )
        onCandidateCaptured?(candidate)
    }

    /// Downloads an accessible image only after an explicit user gesture.
    static func downloadAccessibleImage(urlString: String) async -> (data: Data?, mimeType: String?, blockedReason: String?) {
        if urlString.hasPrefix("data:image/"), let comma = urlString.firstIndex(of: ",") {
            let header = String(urlString[..<comma]).lowercased()
            guard !header.contains("svg+xml"), header.contains(";base64") else {
                return (nil, nil, tr("Formato data URI no permitido para descarga directa."))
            }
            let mime = header.replacingOccurrences(of: "data:", with: "").replacingOccurrences(of: ";base64", with: "")
            guard GrabSecurity.allowedImageMIMEs.contains(mime),
                  let data = Data(base64Encoded: String(urlString[urlString.index(after: comma)...])),
                  data.count <= GrabSecurity.maxImageBytes else {
                return (nil, nil, tr("Imagen fuera de límite de tamaño o MIME."))
            }
            return (data, mime, nil)
        }

        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return (nil, nil, tr("URL de imagen no accesible."))
        }

        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (nil, nil, tr("Respuesta inválida al obtener la imagen."))
            }
            guard (200..<300).contains(http.statusCode) else {
                return (nil, nil, tr("Acceso restringido (%d); guardada solo URL de referencia.", http.statusCode))
            }
            let mime = http.mimeType?.lowercased() ?? ""
            guard GrabSecurity.allowedImageMIMEs.contains(mime) else {
                return (nil, nil, tr("Tipo MIME no compatible (%@); guardada solo URL de referencia.", mime))
            }
            guard data.count <= GrabSecurity.maxImageBytes else {
                return (nil, nil, tr("La imagen supera el límite de 5 MB; guardada solo URL de referencia."))
            }
            return (data, mime, nil)
        } catch {
            return (nil, nil, tr("No se pudo descargar la imagen; guardada URL de referencia."))
        }
    }

    private static func buildOverlayScript(token: String) -> String {
        let escapedToken = token.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        return """
        (() => {
          if (window.__verticalGrabCleanup) { window.__verticalGrabCleanup(); }
          const TOKEN = '\(escapedToken)';
          const overlay = document.createElement('div');
          overlay.id = '__vertical-grab-overlay';
          Object.assign(overlay.style, {
            position: 'fixed',
            pointerEvents: 'none',
            zIndex: '2147483647',
            border: '2px solid #0A84FF',
            background: 'rgba(10, 132, 255, 0.10)',
            borderRadius: '4px',
            boxSizing: 'border-box',
            display: 'none',
            transition: 'none'
          });
          (document.documentElement || document.body).appendChild(overlay);

          let rafId = 0;
          let lastTarget = null;
          let pendingX = 0;
          let pendingY = 0;

          function isSensitiveElement(el) {
            if (!el || el.nodeType !== 1) return false;
            const tag = el.tagName.toLowerCase();
            if (tag === 'input' || tag === 'textarea' || tag === 'select') return true;
            if (el.isContentEditable) return true;
            if (el.closest && el.closest('input, textarea, select, [contenteditable], [type="password"]')) return true;
            const ac = (el.getAttribute && (el.getAttribute('autocomplete') || '')).toLowerCase();
            if (ac.includes('cc-') || ac.includes('pass') || ac.includes('one-time-code')) return true;
            return false;
          }

          function parseRGBA(str) {
            const m = /rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)(?:,\\s*([\\d.]+))?\\)/i.exec(str || '');
            if (!m) return null;
            const r = Number(m[1]), g = Number(m[2]), b = Number(m[3]);
            const a = m[4] !== undefined ? Number(m[4]) : 1;
            if (a === 0) return null;
            const hex = '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join('').toUpperCase();
            const rn = r / 255, gn = g / 255, bn = b / 255;
            const max = Math.max(rn, gn, bn), min = Math.min(rn, gn, bn);
            let h = 0, s = 0;
            const l = (max + min) / 2;
            if (max !== min) {
              const d = max - min;
              s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
              if (max === rn) h = (gn - bn) / d + (gn < bn ? 6 : 0);
              else if (max === gn) h = (bn - rn) / d + 2;
              else h = (rn - gn) / d + 4;
              h /= 6;
            }
            return {
              hex,
              rgb: `rgb(${r}, ${g}, ${b})`,
              hsl: `hsl(${Math.round(h * 360)}, ${Math.round(s * 100)}%, ${Math.round(l * 100)}%)`
            };
          }

          function resolveBackground(el) {
            let cur = el;
            while (cur && cur.nodeType === 1) {
              const cs = getComputedStyle(cur);
              const parsed = parseRGBA(cs.backgroundColor);
              if (parsed) return parsed;
              cur = cur.parentElement;
            }
            return null;
          }

          function updateHighlight() {
            rafId = 0;
            const el = document.elementFromPoint(pendingX, pendingY);
            if (!el || el === overlay || el === document.documentElement || el === document.body) {
              overlay.style.display = 'none';
              lastTarget = null;
              return;
            }
            lastTarget = el;
            const rect = el.getBoundingClientRect();
            overlay.style.display = 'block';
            overlay.style.left = rect.left + 'px';
            overlay.style.top = rect.top + 'px';
            overlay.style.width = rect.width + 'px';
            overlay.style.height = rect.height + 'px';
            overlay.style.borderColor = isSensitiveElement(el) ? '#FF9F0A' : '#0A84FF';
          }

          function onPointerMove(e) {
            pendingX = e.clientX;
            pendingY = e.clientY;
            if (!rafId) rafId = requestAnimationFrame(updateHighlight);
          }

          function onClick(e) {
            e.preventDefault();
            e.stopPropagation();
            e.stopImmediatePropagation();
            const el = document.elementFromPoint(e.clientX, e.clientY) || lastTarget;
            if (!el) return;

            if (isSensitiveElement(el)) {
              window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                token: TOKEN,
                type: 'select',
                tagName: el.tagName.toLowerCase(),
                limitation: 'protected-input'
              });
              return;
            }

            const tag = el.tagName.toLowerCase();
            let limitation = null;
            if (tag === 'iframe') {
              limitation = 'cross-origin-iframe';
            } else if (tag === 'canvas') {
              try {
                const ctx = el.getContext('2d');
                if (ctx) ctx.getImageData(0, 0, 1, 1);
              } catch (_) {
                limitation = 'tainted-canvas';
              }
            } else if (tag === 'video' || tag === 'audio') {
              limitation = 'protected-media';
            }

            const cs = getComputedStyle(el);
            const fg = parseRGBA(cs.color) || { hex: '#000000', rgb: 'rgb(0, 0, 0)', hsl: 'hsl(0, 0%, 0%)' };
            const bg = resolveBackground(el);
            const selText = (window.getSelection && window.getSelection().toString() || '').trim();
            const elText = (el.innerText || '').trim().slice(0, 8192);
            const anchor = el.closest ? el.closest('a[href]') : null;

            let imageURL = null;
            let imageWidth = 0;
            let imageHeight = 0;
            if (tag === 'img') {
              imageURL = el.currentSrc || el.src || null;
              imageWidth = el.naturalWidth || Math.round(el.getBoundingClientRect().width);
              imageHeight = el.naturalHeight || Math.round(el.getBoundingClientRect().height);
            } else if (cs.backgroundImage && cs.backgroundImage !== 'none') {
              const m = /url\\(["']?([^"')]+)["']?\\)/i.exec(cs.backgroundImage);
              if (m) imageURL = m[1];
            }

            const svgEl = tag === 'svg' ? el : (el.closest ? el.closest('svg') : null);
            const svgMarkup = svgEl ? svgEl.outerHTML.slice(0, 65536) : null;

            const summaryCSS = [
              `display: ${cs.display};`,
              `padding: ${cs.padding};`,
              `border-radius: ${cs.borderRadius};`,
              `border: ${cs.border};`,
              cs.boxShadow && cs.boxShadow !== 'none' ? `box-shadow: ${cs.boxShadow};` : null,
              cs.gap && cs.gap !== 'normal' ? `gap: ${cs.gap};` : null
            ].filter(Boolean).join('\\n');

            const html = (tag !== 'html' && tag !== 'body') ? el.outerHTML.slice(0, 32768) : null;

            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
              token: TOKEN,
              type: 'select',
              tagName: tag,
              limitation: limitation,
              color: {
                hex: fg.hex,
                rgb: fg.rgb,
                hsl: fg.hsl,
                bgHex: bg ? bg.hex : null,
                bgRgb: bg ? bg.rgb : null,
                bgHsl: bg ? bg.hsl : null
              },
              typography: {
                fontFamily: cs.fontFamily,
                fontSize: cs.fontSize,
                fontWeight: cs.fontWeight,
                lineHeight: cs.lineHeight,
                letterSpacing: cs.letterSpacing
              },
              text: selText || elText,
              linkURL: anchor ? anchor.href : null,
              imageURL: imageURL,
              imageWidth: imageWidth,
              imageHeight: imageHeight,
              svgMarkup: svgMarkup,
              summaryCSS: summaryCSS,
              html: html
            });
          }

          function onKeyDown(e) {
            if (e.key === 'Escape') {
              e.preventDefault();
              e.stopPropagation();
              window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                token: TOKEN,
                type: 'exit'
              });
            }
          }

          document.addEventListener('pointermove', onPointerMove, true);
          document.addEventListener('click', onClick, true);
          document.addEventListener('keydown', onKeyDown, true);

          window.__verticalGrabCleanup = () => {
            if (rafId) cancelAnimationFrame(rafId);
            document.removeEventListener('pointermove', onPointerMove, true);
            document.removeEventListener('click', onClick, true);
            document.removeEventListener('keydown', onKeyDown, true);
            overlay.remove();
            delete window.__verticalGrabCleanup;
          };
        })();
        """
    }
}
