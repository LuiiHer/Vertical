# uBlock Origin Lite — Vertical Safari/WebKit Fork

This directory contains Vertical's modified fork overlay for uBlock Origin Lite (uBOL) targeting macOS WebKit (`WKWebExtension`).

- **Upstream Repository**: `https://github.com/uBlockOrigin/uBOL-home`
- **Upstream Release Tag**: `2026.1127.1828`
- **Upstream Artifact**: `uBOLite_2026.1127.1828.safari.zip`
- **Upstream SHA-256**: `d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6`
- **License**: GNU General Public License v3.0 (see `LICENSE.txt`)
- **Distinction**: Modified downstream fork (`uBlock Origin Lite (Vertical Fork)`); not endorsed by or affiliated with Raymond Hill / uBlock Origin.

## Modifications Over Upstream
1. `rulesets/vertical-popunder-guard.json`: Additional MV3 `declarativeNetRequest` rules targeting common ad-network script/image/frame/popunder endpoints (`/pagead/`, `/popunder`, `doubleclick.net`, `googlesyndication.com`, `adnxs.com`, `taboola.com`, `outbrain.com`, `criteo.com`).
2. `js/vertical-cosmetic-shield.js`: Conservative cosmetic ad-overlay masking and `window.open` popunder guard that hides ad overlays (`ins.adsbygoogle`, `.ad-overlay`, `[id^="google_ads_"]`) while preserving `<video>` playback, seek, and fullscreen controls.
3. `build-fork.sh`: Reproducible build script that verifies the pinned upstream archive SHA-256 and assembles the runnable MV3 Safari/WebKit extension bundle.
