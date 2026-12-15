# Vertical macOS Distribution & Updates Guide

The [Pre-Alpha Build 41 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build41) is a manual, ad-hoc release with the Sparkle feed disabled. See [installation](../INSTALLATION.md#install-the-dmg). The signing and appcast procedures below are for future notarized releases and automatic updates.

## 1. Versioning & Channels
- **Marketing Version (`CFBundleShortVersionString`)**: strict numeric semver `X.Y.Z`, starting at `0.1.0` (`0.1.1` for patches, `0.2.0` for feature milestones).
- **Build Number (`CFBundleVersion`)**: strictly monotonic positive integer (`2`, `3`, ...), configured via `Scripts/build-app.sh --version 0.1.0 --build-number <N>`.
- **Channel Label**: `Pre-Alpha` is displayed as a separate UI pill in `Settings > About`, never embedded inside `CFBundleShortVersionString`, preserving Sparkle version comparison semantics.
- **Bundle Identifier & Profile Continuity**: `com.vertical.webkit` and `~/Library/Application Support/Vertical WebKit` remain unchanged across updates.

## 2. Sparkle 2 Integration
- **Pinned Dependency**: `https://github.com/sparkle-project/Sparkle` `2.9.6` (`Package.swift` + `Package.resolved`), embedded at `Contents/Frameworks/Sparkle.framework` with `@executable_path/../Frameworks` rpath.
- **User Consent & Privacy**:
  - `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` default to `false`.
  - Sparkle system-profile reporting is disabled (`sendsSystemProfile = false`). A configured update check contacts its feed. See the [bounded idle observation](../KNOWN_ISSUES.md) for the scope of the network evidence.
  - `SUFeedURL` (HTTPS-only) and `SUPublicEDKey` are omitted from `Info.plist` unless explicitly provided at build time (`--feed-url`, `--public-ed-key`), so unconfigured Pre-Alpha builds never contact an invented endpoint.
  - Before Sparkle relaunches for an update, `UpdateManager.updaterWillRelaunchApplication` synchronously flushes `VerticalController` session state (`persist()` + `persistQueue.sync`) so tabs, Spaces, history, extensions, and preferences survive intact.

## 3. EdDSA Keychain Account

Use the dedicated Sparkle account `com.vertical.webkit.production` in the release maintainer’s login Keychain. `generate_keys --account com.vertical.webkit.production` creates the item if it is missing and reuses an existing key. Read only the public key with `generate_keys --account com.vertical.webkit.production -p`. Pass the same account to `prepare-appcast.sh --ed-key-account`. Keep the private key in Keychain and approve access only for the intended Sparkle signing tool. Keep the feed and public key out of distributed builds until the HTTPS appcast and archive URLs are operational.

## 4. Reproducible Signing, Notarization & Packaging
1. **Build release app** (with HTTPS feed URL & public EdDSA key once finalized):
   ```bash
   ./Scripts/build-app.sh --configuration release --version 0.1.0 --build-number 39 \
     --feed-url "https://<approved-host>/appcast.xml" \
     --public-ed-key "<PUBLIC_EDDSA_KEY>"
   ```
2. **Developer ID nested signing, notarization & Sparkle ZIP** (supports `--dry-run`):
   ```bash
   ./Scripts/release/sign-and-notarize.sh \
     --app "build/Vertical Alpha Native.app" \
     --identity "Developer ID Application: <NAME> (<TEAM_ID>)" \
     --notary-profile "<NOTARYTOOL_PROFILE>"
   ```
3. **Minimalist DMG with official icon & `/Applications` symlink** (supports `--dry-run`):
   ```bash
   ./Scripts/release/create-dmg.sh \
     --app "build/Vertical Alpha Native.app" \
     --sign-identity "Developer ID Application: <NAME> (<TEAM_ID>)" \
     --notary-profile "<NOTARYTOOL_PROFILE>"
   ```
4. **HTTPS Appcast generation** (supports `--dry-run`):
   ```bash
   ./Scripts/release/prepare-appcast.sh \
     --archives-dir "build/release" \
     --ed-key-account com.vertical.webkit.production \
     --download-prefix "https://<approved-host>/<archive-path>/"
   ```

## 5. Distribution Gates

- An available `Developer ID Application` identity and an authenticated `notarytool` Keychain profile are required. Verify the executable and the DMG under Gatekeeper after stapling. The final Sparkle ZIP must contain the stapled app.
- A local DMG made with `--no-finder` exercises packaging without opening Finder. It can be mounted read-only to verify the bundle, the volume icon, and the `Applications` link.
- Validate signed update delivery over the approved HTTPS host before enabling the feed. Keep the automatic checks and downloads opt-in. For recovery, advertise the previous known-good code under a newer build number. Verify the recovered build against a copy of data created by the newer build before publishing it.
