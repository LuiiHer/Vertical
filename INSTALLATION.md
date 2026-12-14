# Download & Installation

## Release status (Pre-Alpha `0.1.0`)

Vertical is in **Pre-Alpha** development. Public source code and binary distribution are tracked separately:

- **Source code:** Available on [GitHub (`LuiiHer/Vertical`)](https://github.com/LuiiHer/Vertical) once the repository opens, so you can inspect the code and build locally.
- **DMG / binary installer:** **Not yet available.** No Developer ID-signed, notarized DMG has been published to [GitHub Releases](https://github.com/LuiiHer/Vertical/releases). Download links will only appear after Apple Developer ID Application signing, notarization, and release verification pass.

> Do not use Pre-Alpha builds for critical workflows without keeping regular backups and an alternative browser.

## System requirements

| Component | Requirement |
| --- | --- |
| Hardware | Apple silicon (ARM64). Intel Macs are not validated. |
| Primary OS | macOS 26 (primary development and testing platform). |
| Minimum declared OS | macOS 14 (`Package.swift`); older versions are not fully validated. |
| WebExtensions | macOS 15.4 or later (`WKWebExtension`). |
| Build toolchain | Xcode with macOS 26 SDK and Xcode Command Line Tools (`swift`). |
| Optional (`--with-redistributable-ubol`) | `node`, `jq`, and `git` to build the 42-ruleset GPL-3.0-clean uBOL extension. |

## Download

- **Pre-built DMG:** Not yet published. Check [LuiiHer/Vertical Releases](https://github.com/LuiiHer/Vertical/releases) after binary distribution opens.
- **Source code:** Clone from [https://github.com/LuiiHer/Vertical](https://github.com/LuiiHer/Vertical):

```sh
git clone https://github.com/LuiiHer/Vertical.git
cd Vertical
```

## Build from source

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

## macOS Gatekeeper & signing notice

Public DMG installers are gated on **Apple Developer ID Application** signing and **Apple notarization**. Because those gates are not yet complete:

- Local builds created with `./Scripts/build-app.sh` are **ad-hoc signed** by default (or Apple Development signed if you pass `--stable-dev-sign`) and are **not notarized**.
- macOS Gatekeeper may display a warning that Apple cannot verify the developer or block launching downloaded/un-notarized binaries.
- **Do not disable macOS Gatekeeper globally** (for example, do not run `spctl --master-disable`) and do not bypass organizational security policies.
- Only run binaries that you built yourself from reviewed source code, or official notarized releases once published on [GitHub Releases](https://github.com/LuiiHer/Vertical/releases).

## Planned DMG installation (once published)

Once a Developer ID-signed and notarized DMG is announced on [Releases](https://github.com/LuiiHer/Vertical/releases):

1. Download the official DMG and verify its published SHA-256 checksum (`shasum -a 256 <file>.dmg`).
2. Open the DMG and drag **Vertical** to **Applications**.
3. Launch Vertical normally (Gatekeeper will verify the Apple notarization ticket).
4. Complete the welcome setup or preserve your existing profile.

## Updates (Sparkle)

Vertical integrates [Sparkle](https://sparkle-project.org/) (`2.9.6`) for future HTTPS + EdDSA-signed updates. Automatic update checks and downloads default to `false`, and Pre-Alpha source builds omit `SUFeedURL` and `SUPublicEDKey` unless explicitly configured at build time (`--feed-url`, `--public-ed-key`).

## Reporting issues & security

- **Bugs & compatibility reports:** [GitHub Issues](https://github.com/LuiiHer/Vertical/issues)
- **Private security vulnerabilities:** [SECURITY.md](SECURITY.md) / [GitHub Security Advisories](https://github.com/LuiiHer/Vertical/security/advisories/new)
- **Known limitations:** [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [User Guide](USER_GUIDE.md)
