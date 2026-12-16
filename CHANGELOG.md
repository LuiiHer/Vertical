# Changelog

Notable changes are recorded here. Development candidates are not public releases.

## Pre-Alpha 0.1.0 (B47)

### Fixed & Hardened
- **QA profile isolation & first-run boundaries (`QAIsolationGuard.swift`, `Scripts/check-qa-isolation.py`, `Tests/FirstRunIsolationChecks.swift`):** Enforced fail-closed QA profile isolation and first-run storage boundaries so isolated QA runners never read or mutate user profiles, history, sessions, or export paths.
- **UI & YouTube Shield performance (`NativeShellView.swift`, `VerticalController.swift`, `VerticalShieldEngine.swift`, `Tests/check-youtube-perf-static.py`):** Reduced static drag/hover overhead, tightened compositor masking and hibernation cleanup, and eliminated YouTube Shield observer churn.

## Historical notes — Pre-Alpha 0.1.0 (B40)

### Integrated & Fixed
- **Onboarding:** Improve backdrop legibility, apply the search engine when setup completes, show macOS default-browser feedback, and preserve baseline protection when setup is skipped during bundled extension installation.
- **Distribution tooling:** Support a dedicated Sparkle Keychain account, require Developer ID Application for distribution signing, and package the final Sparkle archive after stapling.
- **Browsing history:** Record committed visits before loading finishes and capture same-document navigation. Save pending visits on clean exit, exclude private browsing, and avoid counting cold session restores as new visits.
- **Spaces and hibernation:** Store edited appearance schedules per Space, refresh the sidebar on Space switches, and scope hibernate and wake actions to their originating window, Space, and tab.
- **First-run protection:** The onboarding describes the bundled protection accurately, exposes uBlock Origin Lite controls only when the bundle includes it, and records baseline-only consent through the same permission update as other choices.
- **Personal B40 package:** The redistributable uBlock Origin Lite bundle includes the 42 audited rulesets. Existing profiles retain their installed extensions and preferences.
- **Offline reproducible source build & uBOL handling (`Scripts/build-app.sh`, `Extensions/uBOL-Stock/build-stock.sh`):**
  - Added `--without-ubol` (used by `Scripts/release/export-clean-source.sh --verify-build`) so clean source builds succeed offline without bundling third-party uBOL archives while keeping built-in `OfflineContentRules` (`Resources/ContentRules.json`) active, plus `--ubol-stock-zip <path>` / `--from-zip <path>` for offline SHA-256-verified staging of user-acquired upstream uBOL (`2026.1127.1828`).
- **Background extension staging offload (`76febd9`, `ae932bb`):**
  - Offloaded extension staging I/O from `MainActor` and restricted background staging to unpublished stock files, preserving first-run extension state.
- **Extension focus isolation (`15485c6`):**
  - Captures exact owner/window/Space/store/key ticket before awaiting `wakeBackgroundContent`, replaying `didFocusWindow` strictly to the matching `WKWebExtensionController` only when the window and Space isolation scope still match (`ExtensionFocusReplay.swift`, `Tests/ExtensionFocusReplayChecks.swift`).
- **Detached/hidden web view input & drag rejection (`BrowserPreview.swift`, `VerticalController.swift`):**
  - Tightened `VerticalWebView.acceptsPageInput` (`hitTest`, `draggingEntered`, `draggingUpdated`, `performDragOperation`) to require an attached superview, non-miniaturized window, visible non-hidden/non-zero-alpha ancestor chain, and `PageInputHost.isDisplayingPage(_:)` conformance on `PageHostView`, while preserving valid Glance/Float/popup and Split containers (`Tests/PageInputChecks.swift`).
- **Export hygiene & provenance hardening:**
  - Integrated `Scripts/check-export-hygiene.py`, sanitized release/provenance docs (`THIRD_PARTY_NOTICES.md`, `docs/dependency-provenance.md`, `docs/apple-icloud-passwords-requirements.md`, `AGENTS.md`), and added `docs/webkit-dnr-initiator-port.patch` to proposed curated exclusions (`Scripts/release/export-clean-source.sh`).
- **Media permission lifecycle (`fix/b33-media-permission-lifecycle` `90d88c8` merged at `3a8cc17`):**
  - Replaced single raw gesture flag with async transaction + per-device policy revision tracking in `MediaPermissionLifecycle.swift`, enforcing one-shot consent consumption and preventing stale modal approvals/denials across `didCommit`, `didStartProvisionalNavigation`, `didFailProvisionalNavigation`, `webViewWebContentProcessDidTerminate`, Space isolation changes, or window/view departures.
  - Added cross-window regular media-policy propagation (`setAllSitePermissions`), plus unit verification (`Tests/MediaPermissionLifecycleChecks.swift`).
- **`--qa-hibernation read` restart timeout (`1f83a12`):**
  - Root cause: `BrowserProfile.resolve` sets `profile.isQA = true` for `--qa-*` flags even when bare `--qa` is absent, while `VerticalController` previously passed `isQA: qa` to `OnboardingPersistence.shouldShowAutomatically(...)` and checked only `!qa` in `maybePromptFirstRunAdblockConsent()`. On restart (`read`), `maybePromptFirstRunAdblockConsent()` attached an `NSAlert` sheet to `window`, blocking `NSApp.terminate(nil)`. Passing `profile.isQA || qa` and guarding `!profile.isQA` resolved `--qa-hibernation read` (`0.5–0.7s`, `1/1 PASS`, `write` `31/31 PASS`).
- **Native privacy QA port (`--qa-privacy-native`, `34c45a8`):**
  - Added `#if VERTICAL_ISOLATED_BUILD` `--qa-privacy-native` (`Scripts/qa-privacy.py --native`) covering the 3 remaining non-React invariants (`ContentRules.json` DOM blocking + `shieldExceptions` + global `shieldEnabled` toggle; private-window DOM cookie/storage isolation; `WKDownload` `collision (2).txt` + `cancelDownload`; `clearBrowsingData` cancel & scoped history/siteData clear) while preserving `shell == nil` verification and keeping legacy `--qa-privacy` intact.
- **Startup DNR gate & focus re-delivery (`b6757f6`):**
  - Extended the bounded `0.6s` `onInitialRestoreCompleted` startup gate to external `homeUrl` launches (`new-tab` mode when `active == nil`) without slowing `newTabURL` launches.
  - Re-delivers `didFocusWindow` once after `wakeBackgroundContent` finishes on an already-key regular window so extensions relying on `windows.onFocusChanged` (stock uBOL `#300236` workaround) do not miss the initial `windowDidBecomeKey` event (`~103ms` vs worker load `~500ms`).
  - Isolated DNR tests found a first-request gap before initial ruleset compilation (14.7–21 seconds). With a valid cache the matching sentinel was blocked on restart. Early shutdown and focus-triggered ruleset refresh can interrupt coverage. The native Shield remains active; these probes do not establish a universal blocking rate.

### Added (carried from B33 `d2ae5fd`)
- Native Glance and Float companion windows with contextual navigation and handoff.
- Interactive, gesture-gated native media permission sheet (`NSAlert.beginSheetModal(for:)`) for unset HTTPS origins (`Browse`, Glance, Float, or popup) with per-origin Space UUID persistence and in-memory-only tracking for Private windows.
- Browser migration, selective backup restoration, native Find in Page, printing, PDF viewing, Picture-in-Picture, and improved download controls.

### Improved (carried from B33 `d2ae5fd`)
- Reusable AppKit sidebar, favorites grid, Spaces strip and header, one-pass sidebar projection, preserved spring animations, drag/reorder, folder collapse reuse, and startup tab/theme synchronization.
- Distinct Shield site permission states (`Permitido` / `Preguntar` / `Bloqueado`) and explicit `deny` handling.
- Native messaging support (Bitwarden locator/CRX3 verification) and an isolated idle check that observed no Internet sockets in five main-process samples. The check did not cover WebKit, XPC or system traffic. Automatic update checks were off (`SUEnableAutomaticChecks = false`).

### Manual Verification History (Non-Exhaustive — Must Be Re-Checked on B35 Before Personal Install)
- **B33 `63c26d59d70b7cd401f163b878185ebaf88a48a6`:** founder manual testing passed `15/17` items.
- **B33 `d2ae5fd03c10d97d4c95f36d61f6a208766ecd61`:** founder confirmed the remaining `2/2` items (**Google Meet camera/microphone access** and **Glance → Float**) worked after installing `d2ae5fd` (not all 17 items were manually re-run on `d2ae5fd`).
- **B34 `0.1.0(34)` (`release/b34-final-candidate`):** superseded by B35 to integrate extension focus isolation (`15485c6`), `acceptsPageInput` detached/hidden-view fixes, and export hygiene hardening.
- **B35 `0.1.0(35)` (`release/b35-candidate`):** full `17/17` manual checklist, visible active-window checks (focus replay switching, popup close/reopen, ordered-out/minimized drag & live Finder drops, hardware Meet cam/mic, Bitwarden Touch ID), and independent final audit remain required before replacing personal B33.

### Distribution status (`NO-GO` public / DMG)
At the time of this audit, the repository and installer were not public. Proposed exclusions (`docs/security-prelaunch-audit.md`, `ui/`, `Resources/SiteIcons/`, `docs/webkit-dnr-initiator-port.patch`), public repository URL decision, uBOL `2026.1127.1828` corresponding-source/filter-input closure, Developer ID/notarization, and final Codex review remain gated.

## Versioning

The intended first public version is `0.1.0`. Maintenance releases increment the patch version, and internal macOS build numbers increase monotonically (`35` on B35 candidate). Never replace a published signed artifact in place.

[Roadmap](ROADMAP.md) · [Installation](INSTALLATION.md)
