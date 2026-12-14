# uBlock Origin Lite (Safari / WebKit) Integration

## Pinned Upstream Artifact & License
- **Repository**: `https://github.com/uBlockOrigin/uBOL-home`
- **Release Tag**: `2026.1127.1828`
- **Artifact**: `uBOLite_2026.1127.1828.safari.zip`
- **SHA-256**: `d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6`
- **License**: GNU General Public License v3.0 (GPL-3.0), per `LICENSE.txt` inside the upstream archive.
  - Because Vertical's core Swift sources are not GPL-3.0, upstream uBOL is loaded as an isolated `WKWebExtension` (`WKWebExtensionController`) rather than linking GPL-3.0 code into the host binary. All upstream notices and `LICENSE.txt` must be preserved intact whenever the extension bundle is distributed.

## Root Causes Resolved in Vertical
1. **Optional Host Permissions (`<all_urls>`)**: Chrome Web Store uBOL requests `optional_host_permissions` (`<all_urls>`) from its popup/dashboard (`webkit-extension://...`). `WebExtensionHelper.askForRuntimeAccess` previously required an `http`/`https` tab origin and silently denied all extension-UI requests. It now prompts on the frontmost visible window and persists `grantedOptionalPermissions` / `grantedOptionalPatterns` across restarts.
2. **Unsolicited Popups / Popunders**: `VerticalController.makeExternalWebView()` now sets `pageConfig.preferences.javaScriptCanOpenWindowsAutomatically = false` to block timer- and script-initiated `window.open` popups without a user gesture while preserving user-clicked links and OAuth/payment flows.

## Empirical Verification (`--qa-ubol-real`)
Tested `uBOLite_2026.1127.1828.safari.zip` on `WKWebExtension` (`errors=[]`):
- `https://myanimelist.net/`: `totalRes` `103 -> 79`, `adHits` `12 -> 2`
- `https://anitrendz.net/`: `totalRes` `105 -> 101`, `adHits` `13 -> 11`
