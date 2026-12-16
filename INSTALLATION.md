# Download & Installation

## Release status (Pre-Alpha `0.1.0`)

Vertical is in **Pre-Alpha** development. The source is public and [build 45 is available as an Apple silicon DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build45) for manual installation. The DMG is ad-hoc signed and not notarized.

> Do not use Pre-Alpha builds for critical workflows without keeping regular backups and an alternative browser.

## Install the DMG

The maintainer opened the public B40 download on one Mac after an initial Gatekeeper block, using the per-app exception in System Settings. B45 first launch from the public download is unverified.

1. In Safari, open the [build 45 release](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build45) and select **Vertical-0.1.0-build45-arm64.dmg** under **Assets**. GitHub sign-in is not required. The release includes `SHA256SUMS` for optional integrity verification.
2. Mount the DMG and open **Read Me.rtf** for the installation and Gatekeeper steps. Copy **Vertical** to **Applications**, and open that copy from Finder.
3. If macOS warns that it cannot verify the developer, confirm that the file came from the official release. After attempting to open it, use **System Settings → Privacy & Security → Open Anyway**, if offered. This creates an exception for that copy of Vertical. Leave Gatekeeper enabled. Stop if macOS reports damage or malware, or if the exception is unavailable. [Apple’s official instructions](https://support.apple.com/en-us/102445).

### System requirements

| Component | Requirement |
| --- | --- |
| Hardware | Apple silicon (ARM64). Intel Macs are not validated. |
| Primary OS | macOS 26 (primary development and testing platform). |
| Minimum declared OS | macOS 14 (`Package.swift`); older versions are not fully validated. |
| WebExtensions | macOS 15.4 or later (`WKWebExtension`). |

## Updates (Sparkle)

Install Build 45 manually from the DMG if you are on Build 41 or a Build 42 without an update feed. Public Build 43 and later use [Sparkle](https://sparkle-project.org/) 2.9.6 for public updates. Use **Vertical → Check for Updates…**. Apple Development-signed local builds should use a separate channel with compatible signatures or continue updating manually.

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
