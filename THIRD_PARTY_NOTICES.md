# Third-Party Notices

Vertical is an independent browser project built with Apple platform technologies and contributions from the open-source community.

Third-party components retain their applicable copyright notices and license terms. The root GPL-3.0-only license applies to Vertical-owned software, not to third-party material under separate terms.

## WebKit

https://webkit.org/

Vertical uses WebKit as its browser engine through Apple's WebKit framework.

## Search

https://github.com/driceroland/Search

License: MIT

Copyright (c) 2026 Office Commun.

Vertical adapts selected WebKit extension compatibility and browser lifecycle mechanisms from Search.

The applicable upstream copyright and license notices are preserved in [licenses/Search-MIT.txt](licenses/Search-MIT.txt).

Previously identified source references: `e1e383f3051dbe55fa7c9210570a8528f28d5e47`, `cc88ef4a4f193b992805524102d5b95a5c0812ce`. Recent lifecycle work also references `0f890237c4ab810d92222c5bc935e674be51437e`, and native macOS Picture-in-Picture lifecycle and stage handling (`Sources/Vertical/NativePiP.swift` and upstream stage/tab/browser implementation references) reference `3e37194be6b4186f7bf97fbede6ac79ef55e054a`; extension compatibility patterns also inform `Sources/Vertical/WebExtensionHelper.swift`. The reviewed adaptation includes the DNR host-access grant and app-owned popup/worker architecture. Migration uses Search's bookmark/history JSON format as a compatibility contract, not an identified copied implementation. See the [file-level provenance mapping](docs/dependency-provenance.md) for pinned references and review limits.

## Vane

https://github.com/notnaki/vane

License: MIT

Copyright (c) 2026 Nuh Naci Kusculu.

Vertical incorporates adapted session recovery and crash-state preservation patterns.

The applicable upstream copyright and license notices are preserved in [licenses/Vane-MIT.txt](licenses/Vane-MIT.txt).

Source reference: `60513013950aa7a16047cab225c57a802c14d440`, [Crash.swift](https://github.com/notnaki/vane/blob/60513013950aa7a16047cab225c57a802c14d440/Sources/Vane/Crash.swift#L33). The adapted dirty-marker and preservation-before-restore pattern is in `Sources/Vertical/SessionStore.swift`; Vertical uses its own restricted session format. Common WebKit delegate signatures do not establish Vane implementation copying in extension or migration code.

## uBlock Origin Lite

https://github.com/uBlockOrigin/uBOL-home

License: GPL-3.0

Developed by Raymond Hill and upstream contributors.

Vertical integrates the upstream Safari WebExtension distribution. The currently pinned upstream version is `2026.1127.1828` (archive `uBOLite_2026.1127.1828.safari.zip`, SHA-256 `d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6`), built from:
- `uBlockOrigin/uBOL-home` @ `ecd9790e0e74f0084734f632e10b668569270b04` (GPL-3.0)
- `gorhill/uBlock` @ `e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9` (GPL-3.0)
- `gorhill/publish-extension` @ `e45c4c9b9deff033ceabf5b6717967ebca2dce67` (GPL-3.0)

Embedded third-party components inside the upstream `uBOLite_2026.1127.1828.safari.zip` archive carry their own notices:
- **Inter** font (`css/fonts/Inter/LICENSE.txt`) — SIL Open Font License 1.1 (Copyright (c) 2016-2020 The Inter Project Authors)
- **css-tree** (`lib/csstree/LICENSE`) — MIT License (Copyright (C) 2016-2022 Roman Dvornov)
- **CodeMirror** (`lib/codemirror/codemirror.LICENSE`) & **codemirror-quickstart** (`lib/codemirror/codemirror-quickstart.LICENSE`) — MIT License (Copyright (C) 2018-2021 Marijn Haverbeke and others; Copyright (c) 2025 Bryan Gillespie)
- **RegexAnalyzer** (`lib/regexanalyzer/README.md`) — Copyleft / GPLv3-compatible
- **flags-of-the-world** (`img/flags-of-the-world/README`, `flagpedia.net`) — Public Domain

**Verified distribution & licensing resolution:** An audit of all 51 rulesets in `uBOLite_2026.1127.1828.safari.zip` (against `gorhill/uBlock` `platform/mv3/rulesets.json` at `e159d5749`) found GPL-3.0-incompatible or unverified regional list licenses (`pol-0` `CC BY-NC-SA 4.0`, `ara-0` `CC BY-SA 3.0`, `irn-0` `AGPL-3.0`, `bgr-0`, `hrv-0`/`nor-0`, `idn-0`, `rus-0`/`rus-1`). Vertical therefore provides a **GPL-3.0-clean redistributable recipe** in [Extensions/uBOL-Redistributable/](Extensions/uBOL-Redistributable/LICENSE_AUDIT.md) (`--with-redistributable-ubol`, building from pinned `gorhill/uBlock` `e159d5749` with the **42 license-verified rulesets**, retaining full core ads, trackers, and YouTube coverage), as well as offline `--without-ubol` builds (`OfflineContentRules`). See [the dependency provenance record](docs/dependency-provenance.md) and [the component inventory](docs/release-component-inventory.md). The historical fork overlay (`Extensions/uBOL-Vertical-Fork/`) is separate from both builds.

Vertical is not affiliated with or endorsed by the uBlock Origin project.

## Content blocking rules and Vertical Shield (`adblock-rust`)

Vertical Shield integrates [`brave/adblock-rust`](https://github.com/brave/adblock-rust) (crate `adblock` `0.14.0`, compiled into the native static library `Core/VerticalShieldEngine` with features `content-blocking`, `css-validation`, `embedded-domain-resolver`, and `full-regex-handling`) to convert filter rules into Apple `WKContentRuleList` chunks and evaluate cosmetic CSS selectors and unprivileged scriptlets.

- **Engine:** `brave/adblock-rust` — **MPL-2.0** ([licenses/adblock-rust-MPL-2.0.txt](licenses/adblock-rust-MPL-2.0.txt)). In accordance with Mozilla Public License 2.0 §3.2, the corresponding Rust wrapper source (`Core/VerticalShieldEngine`) and pinned `Cargo.lock` dependency graph are preserved in this repository.
- **Built-in minimal baseline rules:** `Resources/ContentRules.json` — **MIT** ([Resources/ContentRules-LICENSE.txt](Resources/ContentRules-LICENSE.txt)).
- **Bundled redistributable filter lists (`ShieldLists/`):** Staged at build time by `Scripts/prepare-shield-lists.py` from the license-verified, SHA-256-pinned snapshot in `Extensions/uBOL-Redistributable/mv3-data-safari.tar.gz` (`gorhill/uBlock` `e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9`; see [Extensions/uBOL-Redistributable/LICENSE_AUDIT.md](Extensions/uBOL-Redistributable/LICENSE_AUDIT.md)):
  - `ublock-filters` (`GPL-3.0`, `uBlockOrigin/uAssets`)
  - `easylist` (`GPL-3.0 / CC BY-SA 3.0`, EasyList)
  - `easyprivacy` (`GPL-3.0 / CC BY-SA 3.0`, EasyPrivacy)
  - `block-lan` (`GPL-3.0`, `uBlockOrigin/uAssets`)

External filter lists and imported rule definitions remain subject to their respective license terms.

## Apple technologies

Vertical uses Swift, SwiftUI, AppKit, WebKit, and other macOS platform frameworks.

Apple technologies and trademarks remain subject to their respective terms. Do not redistribute proprietary Apple SDKs.

## Sparkle

https://github.com/sparkle-project/Sparkle

License: MIT (with external BSD/zlib-style notices for `bsdiff`, `sais-lite`, `ed25519`, and `SUSignatureVerifier`)

Pinned version: `2.9.6` (tag `ac2def288cbff5cfc7df3ffef6abdf45b2bcb0a`)

Vertical integrates `Sparkle.framework` for user-controlled macOS software updates and EdDSA signature verification. The full upstream copyright and license text is preserved in [licenses/Sparkle-MIT.txt](licenses/Sparkle-MIT.txt).

## Other assets and dependencies

The following tracked files/directories have **unverified redistribution rights** and must be excluded or replaced with cleared original assets before creating a curated public snapshot:
- `Resources/SiteIcons/` (`chatgpt.com.png`, `github.com.png`, `google.com.png`, `reddit.com.png`, `x.com.png`, `youtube.com.png` — third-party brand marks)
- `ui/src/renderer/src/assets/arc/` (`static-bg.png`, `capture.wav`, `figma.svg`, `github-black.svg`, `github-white.svg`, `linear.svg`, `EmptyFavicon.svg`, `popularDomains.json`) and `ui/src/renderer/public/icon.png` (legacy React/Electron assets lacking clear redistribution provenance)

- `docs/webkit-dnr-initiator-port.patch` — unused experimental WebKit source patch; exact upstream revision and applicable notice have not been established. Proposed exclusion from the source-only export, while preserving the private original.

Vertical's own branding (`Resources/AppIcon.icns`, `Resources/AppIcons/`, `Resources/NewTabLogos/`) was confirmed by the founder as his original design, including color variants, on 2026-12-10. Retain the branding and its existing [trademark policy](TRADEMARK.md); this attestation does not establish rights in any third-party inputs or grant a new asset license. See [provenance record](docs/dependency-provenance.md).

Do not assume third-party or legacy assets are GPL-licensed. Remove excluded assets from the public snapshot tree as well as public Git history while preserving the full archive privately.

## Independence

Vertical is an independent project and is not officially affiliated with Apple, Search, Vane, or uBlock Origin Lite.

This inventory remains subject to completion of the public release provenance audit.

## Helium and Kagi bang catalog

Vertical bundles a sanitized snapshot of the [Helium bang catalog](https://github.com/imputnet/helium-services/blob/84366baaff06c185e0ae62787a48e4a75b3e9b32/svc/bangs/bangs.json), derived upstream from the [Kagi bang catalog](https://github.com/kagisearch/bangs). The catalog file is MIT-licensed by Kagi Search and imput. Its notice is included in [Resources/QuickSearchCatalog-LICENSE.txt](Resources/QuickSearchCatalog-LICENSE.txt).

Vertical retains names, aliases and HTTPS templates. It normalizes placeholders and encodes every query as a URL component.
