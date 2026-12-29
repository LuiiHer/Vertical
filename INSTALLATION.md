# Download & Installation

## Release status (Pre-Alpha `0.1.0`)

[Build 53 for Apple silicon](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build53) is the current public Pre-Alpha download. It is signed with Developer ID Application and notarized by Apple. The public bundle includes the native Vertical Shield (`brave/adblock-rust` `0.14.0`, MPL-2.0) engine alongside the redistributable uBlock Origin Lite variant with 42 audited rulesets.

## Install the DMG

1. Open the [current release](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build53) and download [`Vertical-0.1.0-build53-arm64.dmg`](https://github.com/LuiiHer/Vertical/releases/download/v0.1.0-build53/Vertical-0.1.0-build53-arm64.dmg). Use [`SHA256SUMS`](https://github.com/LuiiHer/Vertical/releases/download/v0.1.0-build53/SHA256SUMS) to verify the download.
2. Open the disk image, drag **Vertical** to **Applications**, and open that copy from Finder.
3. macOS may ask you to confirm the first opening of an app downloaded from the internet, including a notarized app. If macOS blocks Vertical or reports damage or malware, stop and check the download source. Keep Gatekeeper enabled and follow any policies set by your organization. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

### System requirements

| Component | Requirement |
| --- | --- |
| Hardware | Apple silicon (ARM64). Intel Macs are not validated. |
| Primary OS | macOS 26 (primary development and testing platform). |
| Minimum declared OS | macOS 14 (`Package.swift`); older versions are not fully validated. |
| WebExtensions | macOS 15.4 or later (`WKWebExtension`). |

## Updates (Sparkle)

On public builds with an update feed, use **Vertical → Check for Updates…**. [Sparkle](https://sparkle-project.org/) checks the HTTPS feed and verifies the signatures on the feed and update archive. Automatic checks are off by default. The public feed currently offers Build 53 through the [Sparkle ZIP](https://github.com/LuiiHer/Vertical/releases/download/v0.1.0-build53/Vertical-0.1.0-build53-arm64.zip). Builds without a configured feed require manual installation. Apple Development-signed local builds should stay on a compatible signing channel or be updated manually.

## Build from source

### Build requirements

Use Xcode with the macOS 26 SDK and Xcode Command Line Tools. The optional 42-ruleset uBOL build also requires `node`, `jq`, and `git`.

```sh
git clone https://github.com/LuiiHer/Vertical.git
cd Vertical
```

### 1. Compile the Swift package

```sh
swift build -c release
```

### 2. Package a local macOS app bundle

**Offline reproducible bundle (no third-party uBOL binary; built-in 40-rule `Resources/ContentRules.json` remains active):**

```sh
./Scripts/build-app.sh --configuration release --without-ubol
```

**With GPL-3.0-clean redistributable uBlock Origin Lite (42 audited rulesets, requires `node`, `jq`, and `git`):**

```sh
./Scripts/build-app.sh --configuration release --with-redistributable-ubol
```

**With an isolated QA profile (keeps personal data separate):**

```sh
./Scripts/build-app.sh --isolated --configuration debug --without-ubol
```

**Optional user-acquired upstream uBOL archive (`2026.1127.1828`, 51 rulesets):**

If you obtain `uBOLite_2026.1127.1828.safari.zip` (SHA-256 `d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6`) yourself, verify its inventory first:

```sh
python3 Scripts/release/check-ubol-inventory.py /path/to/uBOLite_2026.1127.1828.safari.zip
./Scripts/build-app.sh --configuration release --ubol-stock-zip /path/to/uBOLite_2026.1127.1828.safari.zip
```

> A local build containing the upstream 51-ruleset archive is for local use only and is not an approved redistribution artifact until corresponding filter-list inputs are closed. See [Extensions/uBOL-Redistributable/LICENSE_AUDIT.md](Extensions/uBOL-Redistributable/LICENSE_AUDIT.md) and [docs/release-component-inventory.md](docs/release-component-inventory.md).

## Reporting issues & security

- **Bugs & compatibility reports:** [GitHub Issues](https://github.com/LuiiHer/Vertical/issues)
- **Private security vulnerabilities:** [SECURITY.md](SECURITY.md) / [GitHub Security Advisories](https://github.com/LuiiHer/Vertical/security/advisories/new)
- **Known limitations:** [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [User Guide](USER_GUIDE.md)
