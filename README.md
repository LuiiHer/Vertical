<p align="center">
  <img src="Resources/AppIcons/principal.png" alt="Vertical app icon" width="112">
</p>

<h1 align="center">Vertical</h1>

<p align="center"><strong>A different direction.</strong></p>
<p align="center">A native, minimal, and customizable browser for macOS.</p>

<p align="center">
  <img alt="Pre-Alpha" src="https://img.shields.io/badge/status-pre--alpha-879b83?style=flat-square">
  <img alt="Apple silicon" src="https://img.shields.io/badge/platform-Apple%20silicon-454b50?style=flat-square">
  <img alt="WebKit" src="https://img.shields.io/badge/engine-WebKit-454b50?style=flat-square">
  <img alt="GPL-3.0-only" src="https://img.shields.io/badge/license-GPL--3.0--only-454b50?style=flat-square">
</p>

<p align="center">
  <a href="https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build45">Download</a> · <a href="INSTALLATION.md#install-the-dmg">Installation</a> · <a href="USER_GUIDE.md">User Guide</a> · <a href="https://github.com/LuiiHer/Vertical/issues">Report a bug</a>
</p>

> **Pre-Alpha 0.1.0 build 45.** [Download for Apple silicon](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build45) or build from source. The DMG is ad-hoc signed and not notarized. The maintainer opened the public B40 download on one Mac using the per-app Gatekeeper exception. See [installation](INSTALLATION.md#install-the-dmg) for checksum verification and the per-app Gatekeeper procedure. Public Build 43 can update through **Vertical → Check for Updates…**. Install manually from Build 41 or a Build 42 without a feed.

<p align="center">
  <img src="docs/images/clear-with-favicons-compact.png" alt="Vertical Clear with Favicons layout in isolated QA" width="760">
</p>

## A browser that feels at home on your Mac

Vertical gives your tabs, favorites, and workspaces a native home. Keep the things you need close, give the page room to breathe, and move between different parts of your day without losing your place.

**Native by design. Minimal by choice. Powerful when needed. Efficient by default.**

Built with Swift, AppKit, SwiftUI, and WebKit. No Electron shell. No Vertical account required.

## Features

| Make it yours | Keep your flow |
| --- | --- |
| **Spaces** — organize different parts of your day with individual colors, browsing contexts, and per-Space appearance schedules. | **Clear with Favicons** *(recommended)* — keep a compact icon rail that expands on hover without shifting page content. |
| **Vertical tabs** — favorites, pinned tabs, folders, groups, and reordering. | **Split View** — work with two pages side by side (`⇧⌘D`). |
| **Native appearance** — Liquid Glass on macOS 26, five window layouts, and custom appearance preferences. | **Glance & Float** — preview links with `Shift`+Click and open companion Float windows (`⌥⌘N`). |
| **Command Bar** — search, navigate, and switch tabs from the keyboard (`⌘K`). | **Space Cards** — workspace dashboards with local, on-demand snapshots (`⇧⌘L`). |

### Everyday browsing

- Session restoration, local history, and configurable idle-tab hibernation (`⌥⇧H`).
- Native downloads, Find in Page (`⌘F`), PDF viewing, printing (`⌘P`), and Picture-in-Picture (`⇧⌘P`).
- Local browser migration and credential storage.
- WebExtensions on macOS 15.4+, including a Chrome Web Store installation flow and tested Bitwarden integration paths.
- We recommend Bitwarden as an optional password manager. See [Password Management in Vertical](docs/password-management.md).
- Built-in Vertical Shield (`Resources/ContentRules.json`) and optional GPL-3.0-clean [uBlock Origin Lite](Extensions/uBOL-Redistributable/LICENSE_AUDIT.md) integration.

These are Pre-Alpha development capabilities, not a claim of complete site or extension compatibility. See the [User Guide](USER_GUIDE.md) and [known issues](KNOWN_ISSUES.md).

## Native architecture

| Layer | Implementation |
| --- | --- |
| Browser engine | WebKit / `WKWebView` |
| Interface | AppKit and SwiftUI, including reusable native sidebar cells |
| Extensions | `WKWebExtension` on supported macOS versions (`15.4+`) |
| Content protection | `WKContentRuleList` (`OfflineContentRules`) and optional uBlock Origin Lite |
| State | Local persistence and session recovery |
| Build | Swift Package Manager |

Vertical is designed to avoid unnecessary background work while preserving the browsing experience. Memory and CPU usage depend on the workload, websites, and extensions. We do not claim a universal performance advantage. Some existing WebKit compatibility adapters use guarded private selectors; compatibility across OS updates is not guaranteed.

## Privacy & security

No required account or cloud profile. Browser state is designed to remain local. Vertical is designed without first-party browsing analytics; an independent network/privacy audit is not complete. Websites, extensions, search providers, and platform services can make network requests. Content blocking is not a guarantee of anonymity.

- Read [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- Report security vulnerabilities privately via [GitHub Private Vulnerability Reporting](https://github.com/LuiiHer/Vertical/security/advisories/new) — never in public issues.

## Quick start (build from source)

| Requirement | Target |
| --- | --- |
| Hardware | Apple silicon (ARM64); Intel not validated |
| macOS | macOS 26 primary development and testing platform |
| Deployment minimum | macOS 14 declared; older versions not fully validated |
| Extensions | macOS 15.4+; compatibility varies |
| Toolchain | Xcode with macOS 26 SDK and command-line tools |

From a checkout of [LuiiHer/Vertical](https://github.com/LuiiHer/Vertical):

```sh
swift build -c release
# Offline reproducible app bundle (without third-party uBOL binary; built-in ContentRules.json remains active):
./Scripts/build-app.sh --configuration release --without-ubol
```

For a **GPL-3.0-clean redistributable uBOL build** (42 license-verified rulesets preserving core ads, trackers, and YouTube rules; see [uBOL license audit](Extensions/uBOL-Redistributable/LICENSE_AUDIT.md)), pass `--with-redistributable-ubol` (requires `node`, `jq`, and `git`):

```sh
./Scripts/build-app.sh --configuration release --with-redistributable-ubol
```

Local builds are ad-hoc or Apple Development signed and **not notarized**; macOS Gatekeeper may warn or block unsigned/un-notarized bundles. Never disable Gatekeeper globally. See [INSTALLATION.md](INSTALLATION.md) for full instructions, QA options, and upstream archive verification.

## Documentation & community

- [User Guide](USER_GUIDE.md) · [Installation](INSTALLATION.md) · [Known Issues](KNOWN_ISSUES.md)
- [Philosophy](PHILOSOPHY.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md) · [Code of Conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md)
- [Privacy](PRIVACY.md) · [Authors](AUTHORS.md) · [Support](SUPPORT.md)

## Acknowledgments

Vertical is built on the work of the open-source community, including [WebKit](https://webkit.org/), [Search](https://github.com/driceroland/Search), [Vane](https://github.com/notnaki/vane), [uBlock Origin Lite](https://github.com/uBlockOrigin/uBOL-home), and [Sparkle](https://sparkle-project.org/). See [third-party notices](THIRD_PARTY_NOTICES.md) for applicable licenses and provenance.

Vertical-owned source is licensed under [GPL-3.0-only](LICENSE). Third-party components and brand assets retain their applicable rights and terms. See [copyright](COPYRIGHT.md) and [trademark policy](TRADEMARK.md).

<p align="center">
  Built for macOS. Independently built. Thoughtfully designed.<br>
  A project by <a href="https://github.com/LuiiHer">LuiiHer</a> at Clear UX Studio.
</p>
