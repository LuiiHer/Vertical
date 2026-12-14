# Release readiness — engineering checklist

> This checklist records Build 34 readiness. For the current ad-hoc Build 40 manual release and installation status, see [INSTALLATION.md](../INSTALLATION.md).

Status (updated for Build 34 integration candidate on `release/b34-final-candidate`, merging `release/b33-final-prep` `22653e0` + `fix/b33-media-permission-lifecycle` `90d88c8`):

1. **Integration Candidate Gate (`release/b34-final-candidate` — `0.1.0 build 34`):** integrates `MediaPermissionLifecycle` fix, `--qa-hibernation read` root-cause fix (`profile.isQA` onboarding/adblock consent gates), non-React `--qa-privacy-native`, and `homeUrl` extension-restore gating + post-worker focus re-delivery. Pending independent **Codex audit** on the exact final B34 SHA before promoting or installing over habitual B33.
2. **Personal Local Install Gate (`NO-GO` until post-Codex authorization):** do **not** replace or restart habitual B33 (`d2ae5fd`) until Codex finishes reviewing the integrated B34 SHA and founder authorizes installation + re-tests Google Meet & Bitwarden Touch ID (founder manual `15/17` on `63c26d5` and `2/2` on `d2ae5fd` do not transfer unverified to B34).
3. **Public Source Code Gate (`NO-GO`, independent of Apple notarized DMG):** requires founder approval of proposed exclusions (`docs/security-prelaunch-audit.md`, legacy `ui/`, third-party `Resources/SiteIcons/`), verified clean curated export + `MANIFEST.sha256` ([`Scripts/release/export-clean-source.sh`](../Scripts/release/export-clean-source.sh) and [`docs/b34-export-manifest.md`](b34-export-manifest.md)), public repository URL decision, resolved third-party Search/Vane/notice sign-off, completion of Codex independent audit on B34, and explicit founder authorization to publish.
4. **Binary Distribution Gate (`NO-GO`, independent DMG / Developer ID / Sparkle track):** gated on uBOL `2026.1127.1828` GPLv3 corresponding-source/filter-input closure, Apple Developer ID Application signing, hardened runtime, inside-out notarized DMG, and end-to-end Sparkle cryptographic update verification below. Never sign or replace a user's habitual app without explicit authorization.

## Signing and notarization (DMG gate)

- Integrate approved release candidate via reviewed fast-forward/merge; retain bundle ID `com.vertical.webkit`.
- Build ARM64 release in an isolated clean staging directory. Inspect executable, nested Sparkle XPCs/frameworks, extensions, resources, and `Legal/` notices.
- Sign nested code inside-out using **Developer ID Application** (`--options runtime`, secure timestamp), avoiding blanket `--deep` signing. Audit entitlements (avoid `get-task-allow` and avoid disabling library validation without necessity).
- Confirm monotonically increasing `CFBundleVersion` (`34` on B34; `> 34` for subsequent builds) and `CFBundleShortVersionString` (`0.1.0`). Assess Keychain behavior after signature identity change.
- Verify `codesign --verify --deep --strict --verbose=2`, submit a `ditto`-created ZIP to `notarytool`, inspect log, staple, stage DMG with `/Applications` symlink + licenses, sign + notarize + staple DMG, and verify with `spctl` on a clean macOS machine under Gatekeeper quarantine.
- Never commit certificates, exported keys, provisioning profiles, or notarization credentials.

## Sparkle architecture (DMG gate)

- Pin Sparkle 2 (`2.9.6`, `ac2def288cbff5cfc7df3ffef6abdf45b2bcb0a`), embed and sign `Sparkle.framework` + nested helpers inside-out. Keep `SUEnableAutomaticChecks` `false` until live hosting & verification are ready.
- Keep private EdDSA key strictly offline/Keychain-protected; publish `SUPublicEDKey` and HTTPS `SUFeedURL` only once release hosting is live.
- Validate upgrade, invalid signature rejection, interrupted download, relaunch, profile, and Keychain preservation across two signed release builds before enabling automatic checks.

Sources: https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution ; https://sparkle-project.org/documentation/ ; https://sparkle-project.org/documentation/publishing/
