# Legacy `--qa-privacy` Harness Audit (`B33` / `B34` Update)

Status: audited on `release/b33-final-prep` (`d2ae5fd`) and **3 remaining non-React invariants ported in `release/b34-final-candidate` (`#if VERTICAL_ISOLATED_BUILD` `--qa-privacy-native` + `Scripts/qa-privacy.py --native`)**.

## Why legacy `--qa-privacy` timed out in Native builds

1. [`Scripts/qa-privacy.py`](../Scripts/qa-privacy.py) previously defaulted exclusively to `build/Vertical Alpha.app` (`--qa-privacy`).
2. Inside [`VerticalController.startBrowser`](../Sources/Vertical/VerticalController.swift), the legacy internal `shell` `WKWebView` is initialized **only if** `Bundle.main.resourceURL?.appendingPathComponent("UI/index.html")` exists on disk.
3. Native builds omit legacy React `ui/`, so `shell` stays `nil`, `webView(_:didFinish:)` is never invoked on `shell`, and `runPrivacyQA(_:)` never starts. The legacy React runner is obsolete for native builds. `Scripts/qa-privacy.py` defaults to the native offscreen suite and requires an isolated QA executable. The `--native` alias remains accepted.

## Invariant-by-invariant mapping

| Legacy `runPrivacyQA` invariant | B34 Native coverage | Semantics & differences |
| --- | --- | --- |
| `OfflineContentRules.shared.list != nil` compiled & `Passwords` handoff capability check | **Covered in `--qa-privacy-native`:** asserts `capabilities["blocker"] == true`, `capabilities["passwords"]` matches installed `com.apple.Passwords`, and explicitly asserts `shell == nil`. | Same semantics; removes wait on `shell.url != nil`. |
| React `shell` CSP blocks remote image loads & `shell` has no `WKWebExtensionController` | **N/A in Native builds (`shell == nil`):** verified explicitly via `try check(self.shell == nil, ...)`. | Legacy HTML/JS shell attack surface does not exist in Native AppKit builds. |
| Live `WKWebView` tab enforces `ContentRules.json` (1P img allowed, tracker blocked, cosmetic `<ins>` hidden), external page has no `zenBrowser`/`vertical` bridge, `shieldExceptions` per-site toggle & `shieldEnabled` off switch | **Covered in `--qa-privacy-native`:** exercises live `WKWebView` DOM (`#first-party`, `#tracker`, `ins.adsbygoogle`), bridge absence, `shieldExceptions = ["127.0.0.1"]` bypass, `shieldEnabled = false` off switch, and reload restoration with `shieldEnabled = true`. | Exact parity with legacy assertions (`Scripts/qa-privacy.py --native` also checks HTTP server hit counters). |
| Camera, microphone, and location denied by default without user gesture | **Covered in `--qa-media-permissions` (`15/15`)**: unset/auto `getUserMedia` rejects silently `.deny`, plus gesture-gated prompts & Space isolation. | Separated into dedicated media-permission suite. |
| Private window ephemeral store, zero cookie/localStorage leakage from regular window, Shield active in private window | **Covered in `--qa-privacy-native` + `--qa-space-isolation`:** sets `document.cookie` & `localStorage` in regular tab, opens headless `--qa-offscreen` private window, verifies DOM isolation + `nonPersistent` store + `session == nil` + `history.isEmpty` + `trackerBlocked == true`. | Headless offscreen window instead of `makeKeyAndOrderFront` focus-steal. |
| Glance (`Peek`), Little Arc / Float handoff & promotion | **Covered in `--qa-glance-float` (`16/16`)** & `check-security-transports.py`. | Active-window physical click/handoff checks tracked separately (`--qa-nav-suite`, `--qa-popup-guard`). |
| `WKDownload` collision naming `collision (2).txt` and `cancelDownload` cancellation | **Covered in `--qa-privacy-native`:** navigates `/download` with pre-existing `collision.txt` -> asserts `collision (2).txt` (`original file\n` preserved on disk) and navigates `/slow` -> `cancelDownload` -> `state == "cancelled"`. | Exact parity. |
| User-confirmed `clearBrowsingData` (cancelled preserves history; confirmed clears matching host history and site cookies via `WKWebsiteDataStore`) | **Covered in `--qa-privacy-native`:** appends `https://example.test/keep`, tests cancelled `history` dialog, confirmed scoped `history` clear, and confirmed scoped `siteData` cookie removal (`!document.cookie.includes('vertical_synthetic=')`). | Exact parity. |
| 25 unvisited tabs allocate zero `WKWebView`s; wake on demand | **Covered in `--qa-hibernation` (`write` `31/31`, `read` `1/1`)**: root-cause `profile.isQA` fix resolved `read` timeout. | Verified across both two-phase `write` and `read` restarts. |
| Keychain AutoFill & `WKWebExtension` + native messaging + CRX validation | **Covered in `--qa-native-messaging` (`47/47`), `--qa-space-isolation` (`28/28`), `--qa-cws-direct` (`11/11`).** | Same isolated native messaging & extension stores. |

## Explicit Temporary Root & Anti-Production Guardrails

- QA harnesses, first-run bootstrap checks, and standalone tests are strictly prohibited from calling `BrowserProfile.resolve(...)` with production bundle identifiers or `forceQA: false`, and must never rely on `HOME` / `CFFIXED_USER_HOME` to redirect Foundation storage APIs away from the user's `~/Library`.
- Isolated QA harnesses must instantiate profiles exclusively via `BrowserProfile.isolatedTemporary(root:...)` and validate directories through `QAIsolationGuard` (enforcing canonical temporary paths, rejecting symlinks anywhere in the path or profile files, and failing closed before any disk I/O).
- Static regression verification is enforced by `Scripts/check-qa-isolation.py` alongside `Tests/FirstRunIsolationChecks.swift`.
