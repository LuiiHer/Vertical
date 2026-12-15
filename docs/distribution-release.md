# Vertical macOS Distribution & Updates Guide

The [Pre-Alpha Build 41 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build41) is a manual, ad-hoc release with the Sparkle feed disabled. See [installation](../INSTALLATION.md#install-the-dmg). The signing, hosting, and appcast procedures below govern the transition to notarized Developer ID releases and automatic Sparkle updates.

## 1. Versioning & Channels
- **Marketing Version (`CFBundleShortVersionString`)**: strict numeric semver `X.Y.Z`, starting at `0.1.0` (`0.1.1` for patches, `0.2.0` for feature milestones).
- **Build Number (`CFBundleVersion`)**: strictly monotonic positive integer (`2`, `3`, ..., `41`, `42`), configured via `Scripts/build-app.sh --version 0.1.0 --build-number <N>`.
- **Channel Label**: `Pre-Alpha` is displayed as a separate UI pill in `Settings > About`, never embedded inside `CFBundleShortVersionString`, preserving Sparkle version comparison semantics.
- **Bundle Identifier & Profile Continuity**: `com.vertical.webkit` and `~/Library/Application Support/Vertical WebKit` remain unchanged across updates.

## 2. Sparkle 2 Integration
- **Pinned Dependency**: `https://github.com/sparkle-project/Sparkle` `2.9.6` (`Package.swift` + `Package.resolved`), embedded at `Contents/Frameworks/Sparkle.framework` with `@executable_path/../Frameworks` rpath.
- **User Consent & Privacy**:
  - `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` default to `false` (strictly opt-in).
  - Sparkle system-profile reporting is disabled (`sendsSystemProfile = false`, `SUEnableSystemProfiling = false`).
  - `SUFeedURL` (HTTPS-only) and `SUPublicEDKey` are omitted from `Info.plist` unless explicitly provided at build time (`--feed-url`, `--public-ed-key`), so unconfigured Pre-Alpha builds never contact an inactive or invented endpoint.
  - Before Sparkle relaunches for an update, `UpdateManager.updaterWillRelaunchApplication` synchronously flushes `VerticalController` session state (`persist()` + `persistQueue.sync`) so tabs, Spaces, history, extensions, and preferences survive intact.

## 3. Free HTTPS Hosting & Versioned URLs
- **Stable Appcast Feed URL (Owner-Controlled)**: `https://luiiher.github.io/Vertical/updates/appcast.xml` served over HTTPS via GitHub Pages on `LuiiHer/Vertical`. Do not enable or publish an active `appcast.xml` until Developer ID signing and end-to-end feed validation pass.
- **Versioned Enclosure URLs (No `/latest/download`)**:
  `https://github.com/LuiiHer/Vertical/releases/download/v<X.Y.Z>-build<N>/Vertical-<X.Y.Z>-b<N>.zip`
  Using explicit versioned release tags prevents `/latest/download` redirect drift across pre-releases, staged rollouts, and rollbacks.

## 4. EdDSA Key Custody & Recovery
- **Production Keychain Account**: `com.vertical.webkit.production` in the release maintainer’s login Keychain (`SUPublicEDKey`: `KzkeHktZ97BZ1Ikbo9ncKVkBNwC30EqnKIlMAAvg7/U=`).
- **Read-Only Public Lookup**: `generate_keys --account com.vertical.webkit.production -p`.
- **Custody Rules**:
  - Never export, print, log, or commit the private EdDSA key into git, CI logs, or unencrypted files.
  - Back up the Keychain item only in an encrypted offline archive controlled by the repository owner.
  - Every update archive (`.zip` / `.dmg`) in the appcast must be signed individually (`sparkle:edSignature`) using this same production key.
- **Key Rotation / Recovery**: If the private key is ever rotated, Sparkle 2 requires the installed and new apps to share a valid Apple Developer ID Designated Requirement so code-signature verification can trust the updated `SUPublicEDKey`.

## 5. Ad-Hoc Blocker & Developer ID Transition Plan
- **Why Ad-Hoc Builds Cannot Self-Update**: Sparkle 2.9.6 (`SUCodeSigningVerifier`) validates the incoming app against the installed app's macOS Designated Requirement (`SecCodeCopyDesignatedRequirement`). Ad-hoc signatures (`codesign -s -`) pin the Designated Requirement to the binary's `cdhash`, so any new build fails with `errSecCSReqFailed` (`OSStatus -67050`). Keychain/Bitwarden ACLs also bind to `cdhash` on ad-hoc builds.
- **First Installation from B41/B42**: Users on manual ad-hoc Pre-Alpha builds (B41 or B42) must perform **one manual DMG/ZIP installation** to move onto the first Developer ID-signed and notarized build. Once on a Developer ID build, all subsequent updates share a stable Team ID Designated Requirement and update automatically via Sparkle.

## 6. Ordered Release Flow
1. **Bump monotonic build**: Choose `N > current CFBundleVersion` with numeric `X.Y.Z`.
2. **Verify public EdDSA key**: Read `generate_keys --account com.vertical.webkit.production -p` (confirm `KzkeHktZ97BZ1Ikbo9ncKVkBNwC30EqnKIlMAAvg7/U=`).
3. **Build Release app**:
   ```bash
   ./Scripts/build-app.sh --configuration release --version X.Y.Z --build-number N \
     --feed-url "https://luiiher.github.io/Vertical/updates/appcast.xml" \
     --public-ed-key "KzkeHktZ97BZ1Ikbo9ncKVkBNwC30EqnKIlMAAvg7/U="
   ```
4. **Developer ID nested signing, notarization & Sparkle ZIP** (supports `--dry-run`):
   ```bash
   ./Scripts/release/sign-and-notarize.sh \
     --app "build/Vertical Alpha Native.app" \
     --identity "Developer ID Application: <NAME> (<TEAM_ID>)" \
     --notary-profile "<NOTARYTOOL_PROFILE>"
   ```
5. **Create & verify DMG**:
   ```bash
   ./Scripts/release/create-dmg.sh \
     --app "build/Vertical Alpha Native.app" \
     --sign-identity "Developer ID Application: <NAME> (<TEAM_ID>)" \
     --notary-profile "<NOTARYTOOL_PROFILE>"
   ```
   Verify Gatekeeper (`spctl -a -vv` and `codesign --verify --deep --strict`) on both the stapled `.app` and `.dmg`.
6. **Generate signed Appcast**:
   ```bash
   ./Scripts/release/prepare-appcast.sh \
     --archives-dir "build/release" \
     --ed-key-account com.vertical.webkit.production \
     --download-prefix "https://github.com/LuiiHer/Vertical/releases/download/vX.Y.Z-buildN/"
   ```
7. **Pre-publication validation**: Verify `sign_update --verify` passes on the archive and rejects a 1-byte tampered copy, then test HTTPS download, GUI update, relaunch, version bump, and session/Spaces/preferences/history/extensions/Keychain continuity.
8. **Publish in order**: Upload the stapled DMG and Sparkle `.zip` to GitHub Release `vX.Y.Z-buildN` first, verify the enclosure URL returns HTTP 200, and only then update `appcast.xml` on GitHub Pages.

## 7. Rollback with Increasing Build Number
- Never decrement or reuse `CFBundleVersion`.
- To roll back a faulty build `N`, check out the last known-good commit, build it with `CFBundleVersion = N + 1`, sign/notarize/package it, sign the archive with `com.vertical.webkit.production`, verify it against a copy of profile data created by build `N`, and publish it as build `N + 1` in the appcast.
