# Vertical macOS Distribution & Updates Guide

The [Pre-Alpha Build 41 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build41) is a manual, ad-hoc release with the Sparkle feed disabled. See [installation](../INSTALLATION.md#install-the-dmg). The signing, hosting, and appcast procedures below govern Sparkle 2 updates for `B42+` (both ad-hoc Pre-Alpha and future notarized Developer ID releases).

## 1. Versioning & Channels
- **Marketing Version (`CFBundleShortVersionString`)**: strict numeric semver `X.Y.Z`, starting at `0.1.0` (`0.1.1` for patches, `0.2.0` for feature milestones).
- **Build Number (`CFBundleVersion`)**: strictly monotonic positive integer (`2`, `3`, ..., `41`, `42`, `43`), configured via `Scripts/build-app.sh --version 0.1.0 --build-number <N>`.
- **Channel Label**: `Pre-Alpha` is displayed as a separate UI pill in `Settings > About`, never embedded inside `CFBundleShortVersionString`, preserving Sparkle version comparison semantics.
- **Bundle Identifier & Profile Continuity**: `com.vertical.webkit` and `~/Library/Application Support/Vertical WebKit` remain unchanged across updates.

## 2. Sparkle 2 Integration
- **Pinned Dependency**: `https://github.com/sparkle-project/Sparkle` `2.9.6` (`Package.swift` + `Package.resolved`), embedded at `Contents/Frameworks/Sparkle.framework` with `@executable_path/../Frameworks` rpath.
- **User Consent & Privacy**:
  - `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` default to `false` (strictly opt-in).
  - Sparkle system-profile reporting is disabled (`sendsSystemProfile = false`, `SUEnableSystemProfiling = false`).
  - `SUFeedURL` (HTTPS-only) and `SUPublicEDKey` are omitted from `Info.plist` unless explicitly provided at build time (`--feed-url`, `--public-ed-key`), so unconfigured builds never contact an inactive or invented endpoint.
  - Before Sparkle relaunches for an update, `UpdateManager.updaterWillRelaunchApplication` synchronously flushes `VerticalController` session state (`persist()` + `persistQueue.sync`) so tabs, Spaces, history, extensions, and preferences survive intact.

## 3. Free HTTPS Hosting & Versioned URLs
- **Stable Appcast Feed URL (Owner-Controlled)**: `https://luiiher.github.io/Vertical/updates/appcast.xml` served over HTTPS via GitHub Pages on `LuiiHer/Vertical` (HTTPS enforced; publish the appcast only after its enclosure is downloadable).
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

## 5. Ad-Hoc Sparkle Behavior, Keychain ACLs & Developer ID Transition
- **Ad-Hoc Self-Updates Work via EdDSA (`SUUpdateValidator.m`)**: In Sparkle 2.9.6 (`validateUpdateForHost`), validation requires `passedDSACheck || passedCodeSigning`. When both the installed app and the update carry the same `SUPublicEDKey` and the archive passes EdDSA verification (`passedDSACheck == YES`), Sparkle only verifies the new bundle's own signature integrity (`codeSignatureIsValidAtBundleURL:`), allowing a signing identity transition in the validator without matching `cdhash`. Test **ad-hoc → Developer ID** with the actual notarized artifacts before enabling the feed.
- **Keep signature channels separate**: A valid EdDSA signature alone does not guarantee continuity of the macOS designated requirement. Keep Apple Development-signed builds off the public ad-hoc feed. Verify the designated requirement and test Keychain-dependent behavior on the specific transition before claiming continuity.
- **Manual upgrade from B41 or an unconfigured B42**: Install the first feed-enabled public build from the DMG. Subsequent public updates use Sparkle once a newer signed archive is available.

## 6. Ordered Release Flow
1. **Bump monotonic build**: Choose `N > current CFBundleVersion` with numeric `X.Y.Z`.
2. **Verify public EdDSA key**: Read `generate_keys --account com.vertical.webkit.production -p` (confirm `KzkeHktZ97BZ1Ikbo9ncKVkBNwC30EqnKIlMAAvg7/U=`).
3. **Build Release app** (with stable HTTPS feed & production public key):
   ```bash
   ./Scripts/build-app.sh --configuration release --version X.Y.Z --build-number N \
     --feed-url "https://luiiher.github.io/Vertical/updates/appcast.xml" \
     --public-ed-key "KzkeHktZ97BZ1Ikbo9ncKVkBNwC30EqnKIlMAAvg7/U="
   ```
4. **Signing & Packaging**:
   - *Ad-hoc Pre-Alpha*: package the ad-hoc-signed `.app` into `Vertical-X.Y.Z-bN.zip` (`ditto -c -k --sequesterRsrc --keepParent`) and optional DMG (`./Scripts/release/create-dmg.sh --app "build/Vertical Alpha Native.app"`).
   - *Developer ID*: prepare a clean copy of the Release bundle, including any size or metadata cleanup, before signing. Run `./Scripts/release/sign-and-notarize.sh` with a valid `Developer ID Application` identity and a validated local `notarytool` Keychain profile. This signs nested code and the app with Hardened Runtime and secure timestamps, waits for Apple to accept it, staples the app and creates the Sparkle ZIP. Run `./Scripts/release/create-dmg.sh` from that same stapled app with the same identity and profile. It signs, notarizes and staples the DMG separately. Verify Gatekeeper and stapler on the app extracted from the final ZIP and mounted DMG.
   - Confirm B45’s public ad-hoc build can install the Developer ID update via an isolated HTTPS feed. Then test a higher build signed with the same Developer ID. Compare designated requirements and test Keychain access using disposable records and a test Bitwarden vault. Treat the Apple Development-signed personal profile as a separate migration.
5. **Generate the appcast and sign its XML**: Put only Sparkle update ZIPs and their release notes in the archive directory. The generator signs each enclosure.
   ```bash
   ./Scripts/release/prepare-appcast.sh \
     --archives-dir "build/release" \
     --ed-key-account com.vertical.webkit.production \
     --download-prefix "https://github.com/LuiiHer/Vertical/releases/download/vX.Y.Z-buildN/"
   ```
   Use Sparkle’s `sign_update --account com.vertical.webkit.production appcast.xml` to sign the feed itself. Verify the signed XML after staging and again after deployment. The build embeds the production public key for archive verification.
6. **Pre-publication validation**: Verify `sign_update --verify` passes on the archive and rejects a 1-byte tampered copy, then test HTTPS download, GUI update, relaunch, version bump, and session/Spaces/preferences/history/extensions/Keychain continuity.
7. **Publish in order**: Upload the DMG and Sparkle `.zip` to GitHub Release `vX.Y.Z-buildN` first, verify the enclosure URL returns HTTP 200, and only then update `appcast.xml` at `https://luiiher.github.io/Vertical/updates/appcast.xml`.

## 7. Rollback with Increasing Build Number
- Never decrement or reuse `CFBundleVersion`.
- To roll back a faulty build `N`, check out the last known-good commit, build it with `CFBundleVersion = N + 1`, package and sign the archive with `com.vertical.webkit.production`, verify it against a copy of profile data created by build `N`, and publish it as build `N + 1` in the appcast.
