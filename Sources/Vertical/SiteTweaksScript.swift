import WebKit

enum SiteTweaksScript {
    static let world = WKContentWorld.world(name: "vertical.site-tweaks")
    static let bootstrap = WKUserScript(source: """
        (() => {
            if (window !== window.top || !["http:", "https:"].includes(location.protocol)) return;
            const sheet = new CSSStyleSheet();
            let stopPicker;
            globalThis.verticalSiteTweaks = {
                apply(host, css) {
                    if (location.hostname.toLowerCase().replace(/\\.$/, "") !== host) return;
                    sheet.replaceSync(css);
                    if (!document.adoptedStyleSheets.includes(sheet))
                        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
                },
                pick(host) {
                    if (location.hostname.toLowerCase().replace(/\\.$/, "") !== host) return null;
                    stopPicker?.();
                    return new Promise(resolve => {
                        const pickerSheet = new CSSStyleSheet();
                        pickerSheet.replaceSync("* { cursor: crosshair !important; }");
                        document.adoptedStyleSheets = [...document.adoptedStyleSheets, pickerSheet];
                        const controller = new AbortController();
                        const options = { capture: true, signal: controller.signal };
                        const stop = selector => {
                            controller.abort();
                            clearTimeout(timer);
                            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(item => item !== pickerSheet);
                            stopPicker = undefined;
                            resolve(selector ?? null);
                        };
                        stopPicker = stop;
                        const timer = setTimeout(stop, 15000);
                        function select(event) {
                            if (!event.isTrusted || event.button !== 0) return;
                            event.preventDefault();
                            event.stopImmediatePropagation();
                            let node = event.target;
                            const parts = [];
                            while (node instanceof Element && node !== document.body && parts.length < 16) {
                                if (!/^[a-z][a-z0-9-]{0,31}$/.test(node.localName)) return stop();
                                let index = 1;
                                for (let sibling = node.previousElementSibling; sibling; sibling = sibling.previousElementSibling)
                                    if (sibling.localName === node.localName && ++index > 99999) return stop();
                                parts.unshift(node.localName + ":nth-of-type(" + index + ")");
                                node = node.parentElement;
                            }
                            stop(node === document.body && parts.length ? "body > " + parts.join(" > ") : null);
                        }
                        window.addEventListener("click", select, options);
                        window.addEventListener("keydown", event => {
                            if (event.isTrusted && event.key === "Escape") {
                                event.preventDefault();
                                event.stopImmediatePropagation();
                                stop();
                            }
                        }, options);
                        window.addEventListener("pagehide", () => stop(), options);
                    });
                },
                cancel() { stopPicker?.(); }
            };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
}
