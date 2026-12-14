# Vertical Layers — experimental concept

Future research, not a shipped feature or a claim of worldwide uniqueness. A project by LuiiHer at Clear UX Studio.

Goal: let the user select a useful region of a web page and keep it in a compact, interactive view without duplicating unnecessary browser chrome.

Prototype order:
1. Explicit user-initiated element selection, visual outline, cancel, and source attribution.
2. Local metadata (origin, page URL, robust selector, bounds); snapshot preview with explicit refresh and clear stale state. No private-tab persistence.
3. Explore single live WKWebView ownership/reparenting versus a separate isolated view. A DOM clone is not a working independent application; iframes, cross-origin boundaries, DRM, login, CSP and dynamic DOM can prevent extraction. Do not bypass them.
4. Optional floating native panel with source-open, close, resize and restore controls. Keep resource budget low; release inactive views, preserve existing tab audio/session and avoid duplicated network loads where possible.
5. Consider multi-layer layouts only after a single layer passes tests.

Privacy: opt-in, no remote service, never capture password fields or sensitive form data, clear private content when closed, no background surveillance. User must understand whether content is snapshot or live. Test navigation, login boundaries, accessibility, keyboard selection, changing layout, memory and failure recovery.

Keep detailed concept private until owner chooses public disclosure. Not required for pre-alpha.
