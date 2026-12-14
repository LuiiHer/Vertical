# Dependency provenance record

Verified on 2026-12-10 against upstream GitHub objects and the private launch-preparation tree. This record establishes identity and license-text provenance, not a complete legal or runtime audit.

## License text verification

The following tracked license files match their upstream Git blob SHA exactly at the listed source revision:

| Component | Upstream revision | Local notice | Matching Git blob |
| --- | --- | --- | --- |
| [Search](https://github.com/driceroland/Search/tree/3e37194be6b4186f7bf97fbede6ac79ef55e054a) | `3e37194be6b4186f7bf97fbede6ac79ef55e054a` | [Search-MIT.txt](../licenses/Search-MIT.txt) | `af2f9abd82aa49309e13c187d85bd274577cb384` |
| [Vane](https://github.com/notnaki/vane/tree/60513013950aa7a16047cab225c57a802c14d440) | `60513013950aa7a16047cab225c57a802c14d440` | [Vane-MIT.txt](../licenses/Vane-MIT.txt) | `d4c83a58276542343e85d4bd1f0670af28934e46` |
| [Sparkle](https://github.com/sparkle-project/Sparkle/tree/ac2def288cbff5cfc7df3ffef6abdf45b72bcb0a) | `ac2def288cbff5cfc7df3ffef6abdf45b72bcb0a` | [Sparkle-MIT.txt](../licenses/Sparkle-MIT.txt) | `abe6e04c37e0b94e3a25078b6fd4abdafc299af4` |

Retain these texts and the copyright notices of the adapted source. A subsequent static comparison on 2026-12-11 reviewed the documented Search and Vane pins against the extension helper, migration files and session recovery. The mapping below distinguishes identified adaptations, format compatibility and shared API signatures. Exact-run comparison and manual inspection do not establish exhaustive derivative-code or legal clearance.

## uBlock Origin Lite upstream dependency

- [Official release 2026.1127.1828](https://github.com/uBlockOrigin/uBOL-home/releases/tag/2026.1127.1828).
- Release asset: `uBOLite_2026.1127.1828.safari.zip`.
- Upstream release API digest: `sha256:d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6`; matches the pin in `Extensions/uBOL-Stock/build-stock.sh`.
- [uBOL-home source tree](https://github.com/uBlockOrigin/uBOL-home/tree/ecd9790e0e74f0084734f632e10b668569270b04), with verified gitlinks [uBlock](https://github.com/gorhill/uBlock/tree/e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9) and [publish-extension](https://github.com/gorhill/publish-extension/tree/e45c4c9b9deff033ceabf5b6717967ebca2dce67).
- Embedded components inside `uBOLite_2026.1127.1828.safari.zip`: `Inter` (`SIL OFL 1.1`), `css-tree` (`MIT`), `CodeMirror` & `codemirror-quickstart` (`MIT`), `RegexAnalyzer` (`Copyleft`), `flags-of-the-world` (`Public Domain`).
- **51-ruleset license & corresponding-source audit (2026-12-12):** Cross-checking `ruleset-details.json` against `gorhill/uBlock` `platform/mv3/rulesets.json` (`e159d5749`) confirmed:
  - Core & many regional lists are `GPL-3.0` (`uAssets`, `AdguardFilters`, `kor-1`, `ltu-0`, `swe-1`, `vie-1`), `GPL-3.0 + CC BY-SA 3.0` (`easylist`/`easyprivacy`/`annoyances-*`), `MIT` (`mkd-0`, `rou-1`), `Apache-2.0` (`tha-0`), `MPL-2.0` (`isl-0`), `CC0-1.0`/`Unlicense` (`est-0`, `fin-0`, `svn-0`, `alb-0`), `CC BY 4.0` (`hun-0`), or `CC BY-SA 4.0` (`cze-0`, `grc-0`, `lva-0`); `irn-0` is `AGPL-3.0`.
  - **Hard blockers preventing binary redistribution of the stock 51-ruleset ZIP under GPL-3.0:** `pol-0` (`MajkiIT/polish-ads-filter`) declares **`CC BY-NC-SA 4.0`** (non-commercial, incompatible with GPL-3.0); `ara-0` declares **`CC BY-SA 3.0`**; `bgr-0` (`stanev.org`) has no license header; `hrv-0`/`nor-0`, `idn-0`, and `rus-0`/`rus-1` lack verified SPDX/file headers. Additionally, upstream `create_release.yml` fetches live external URLs (`2026-11-27 14:29 UTC`) without archiving the raw filter inputs, so the exact compiled ZIP cannot be rebuilt bit-for-bit from git alone.
- **Public source handling:** The curated source export omits `uBOLite_2026.1127.1828.safari.zip`, builds offline via `--without-ubol` (retaining built-in `OfflineContentRules` from `Resources/ContentRules.json`), and documents `--ubol-stock-zip` / `Extensions/uBOL-Stock/build-stock.sh` for users who acquire the upstream release themselves.

The source-only candidate must not redistribute the compiled extension. Preserve the integration source, notices, source references and accurate build instructions, and review the contents and licenses of the actual export. A local build that fetches the upstream archive is not an approved redistribution artifact. Keep the existing blocking behavior unchanged.

The separate packaged-release gate remains open: the exact external filter-input snapshots and their applicable terms have not been established, and the downloaded release digest alone does not establish complete corresponding source. Review the actual distributed archive, transformation code, build scripts, inputs, and applicable GPLv3 obligations before shipping it or a bundle containing it.

See [component inventory](release-component-inventory.md), [third-party notices](../THIRD_PARTY_NOTICES.md), and [GPLv3](https://www.gnu.org/licenses/gpl-3.0.html).

## Asset review

The tracked tree at `1699561` has 241 blobs, including 36 under legacy `ui/`, six bundled site marks and 13 branding icon/logo files. The native packaging script copies the site icons and branding assets; exclusion without a verified compatible build path is not sufficient. The source archive must retain only cleared material or verified replacements. Preserve the original assets and development history privately. **Founder confirmation (2026-12-10):** LuiiHer confirmed that the Vertical logos and icons, including color variants, were designed by him. This covers the project's own branding under `Resources/AppIcon.icns`, `Resources/AppIcons/`, and `Resources/NewTabLogos/`. Preserve these assets and the existing trademark policy in the proposed export. This is a maintainer attestation of authorship, not an independent review of any third-party inputs or a new blanket license grant. It does not cover external site marks or historical Arc/React resources.

## File-level adaptation mapping (Search, Vane, Sparkle, SPI)

| Component | Upstream revision(s) | Local files & notes |
| --- | --- | --- |
| Search (`driceroland/Search`) | `e1e383f3051dbe55fa7c9210570a8528f28d5e47` | `Sources/Vertical/ExtensionAdaptationLayer.swift` (`ExtensionShims.swift`, `ExtensionSocket.swift`), `Sources/Vertical/ExtensionPopupHost.swift` (`ExtensionPopup.swift`; omits private WebKit selectors), `Sources/Vertical/ExtensionSocket.swift` (`ExtensionSocket.swift`; public `URLSessionWebSocketTask`), `Sources/Vertical/WebExtensionHelper.swift` (identified DNR host-access adaptation and popup/worker architecture; [Extensions.swift grant](https://github.com/driceroland/Search/blob/e1e383f3051dbe55fa7c9210570a8528f28d5e47/Sources/Search/Extensions.swift#L675), [ExtensionPopup.swift](https://github.com/driceroland/Search/blob/e1e383f3051dbe55fa7c9210570a8528f28d5e47/Sources/Search/ExtensionPopup.swift#L73)). Vertical adds consent/host checks and independent scoped focus replay. |
| Search (`driceroland/Search`) | `cc88ef4a4f193b992805524102d5b95a5c0812ce` | `Sources/Vertical/ExtensionAdaptationLayer.swift` (DNR/menus/offscreen/idle shims), `Sources/Vertical/ExtensionFetch.swift`, `Sources/Vertical/ExtensionOffscreen.swift` (omits `_setGetUserMediaRequiresFocus:`), `Sources/Vertical/ExtensionPageScript.swift`, `Sources/Vertical/ExtensionRedirectPolicy.swift`, `Sources/Vertical/ExtensionTrim.swift` (`Trim.swift`), `Sources/Vertical/ExtensionWatch.swift`. |
| Search (`driceroland/Search`) | `3e37194be6b4186f7bf97fbede6ac79ef55e054a` | `Sources/Vertical/NativePiP.swift` (`Sources/Search/NativePiP.swift` + references to `Tab.swift`, `Stage.swift`, `Browser.swift`; Vertical consolidates tab/browser state in `VerticalController.swift`). `Sources/Vertical/UnreadTitleSignal.swift` notes inspiration from Search `Unread.count` / `Glance.unread`. |
| Search (`driceroland/Search`) | `0f890237c4ab810d92222c5bc935e674be51437e` | Format compatibility for `PortableMigrationAdapters.swift` (Search [Bookmarks.swift](https://github.com/driceroland/Search/blob/0f890237c4ab810d92222c5bc935e674be51437e/Sources/Search/Bookmarks.swift), [History.swift](https://github.com/driceroland/Search/blob/0f890237c4ab810d92222c5bc935e674be51437e/Sources/Search/History.swift), [Profiles.swift](https://github.com/driceroland/Search/blob/0f890237c4ab810d92222c5bc935e674be51437e/Sources/Search/Profiles.swift)). Vertical implements its own narrower DTOs, traversal, sanitization and limits; no distinctive matching implementation run identified in reviewed migration files. |
| Vane (`notnaki/vane`) | `60513013950aa7a16047cab225c57a802c14d440` | `Sources/Vertical/SessionStore.swift` (identified dirty-marker/preserve-before-restore/clean-marker adaptation from [Crash.swift](https://github.com/notnaki/vane/blob/60513013950aa7a16047cab225c57a802c14d440/Sources/Vane/Crash.swift#L33); own restricted session format and atomic writes). Shared WebKit delegate signatures are not evidence of a copied Vane implementation in the helper. |
| Sparkle | `ac2def288cbff5cfc7df3ffef6abdf45b2bcb0a` (`2.9.6`) | `Package.swift`, `Package.resolved`, `Scripts/build-app.sh` (framework copy + inside-out signing + `Info.plist` keys). |
| Guarded WebKit runtime selectors | Local Objective-C bridge | `Sources/WebKitAudioSPI/WebKitAudioSPI.m` wraps `_isPlayingAudio`, `_mediaMutedState`, `_setPageMuted:`, `_displayCaptureState`, `_setAllowsPictureInPictureMediaPlayback:`, `_windowOcclusionDetectionEnabled`, `_setWindowOcclusionDetectionEnabled:` behind runtime `respondsToSelector:` / `@try` checks; `WebInspectorAdapter.swift` and guarded PiP delegate callbacks also use runtime-checked private selectors. `AGENTS.md` restricts new SPI; see the inventory in `KNOWN_ISSUES.md`. These guards do not guarantee compatibility. |

The unused experimental `docs/webkit-dnr-initiator-port.patch` is proposed for exclusion from the curated export until the exact upstream WebKit revision and applicable notice can be verified. No system WebKit patch is needed for the normal source build.

## Tracked asset inventory (SHA-256)

- **Legacy `ui/` (36 blobs):** `Package.swift`, `Scripts/build-app.sh`, and `Sources/` hold 0 references to `ui/`; unused by the native Swift build and packaging, and excluded from curated source export while kept intact in private Git history.
- **Optional `Resources/SiteIcons/` (6 blobs):** `LocalFaviconHelper.fallbackIcon(for:)` generates local monograms without making a request itself when the optional assets are absent, and `Scripts/build-app.sh` guards the resource copy. Excluded from curated source export pending brand-asset decision:
  - `Resources/SiteIcons/chatgpt.com.png` (`1904` bytes, `35dc3224839a91856f83d0c524ccc209d75bf89a352b8721756d8197df0897be`)
  - `Resources/SiteIcons/github.com.png` (`897` bytes, `e2608877c736625c581ad2dd86b1574566fe9682d334487edd50be25453ac4a0`)
  - `Resources/SiteIcons/google.com.png` (`1291` bytes, `f5cbd87a5927ec0494b34bdb2137be7f231cc271d35398d05ca99fab38618e59`)
  - `Resources/SiteIcons/reddit.com.png` (`1550` bytes, `683826981510ed241a823a12bc9c7f335d8c98cacfd468f27e6a828014591926`)
  - `Resources/SiteIcons/x.com.png` (`560` bytes, `0268f9e369136b1b3fa1e0566973accd2ba9e93e81f3cbf10dc434a9652d2d43`)
  - `Resources/SiteIcons/youtube.com.png` (`216` bytes, `fb522efdff2f65a647c64368defa49e970418db88cce632fa5fde28be96f56f8`)
- **Vertical branding retained in export (13 blobs, founder authorship attestation 2026-12-10):**
  - `Resources/AppIcon.icns` (`1457155` bytes, `b5695980ee2e22cd4c622797a897796704a2ae3048aa775c8d4b28a71fe57df6`)
  - `Resources/AppIcons/crystalPurple.png` (`182499` bytes, `d6d612286f29c923bcf65164abf11ba04417a13f46415d35929d8551d22d9b64`)
  - `Resources/AppIcons/dark.png` (`181182` bytes, `855e0514cabbab0d80caac528d06f045ea2f56a0a33f5a0181eca17b2f9abdc9`)
  - `Resources/AppIcons/oceanBlue.png` (`178810` bytes, `fa09891a76e2307e330f94a95126cba637f9f360c9015bc56332e62f83e82304`)
  - `Resources/AppIcons/palletePink.png` (`179310` bytes, `dfe09729d47ed4260fafb896abd8a04f667d908f0f52a0bea6ccb06c087973ab`)
  - `Resources/AppIcons/principal.png` (`177741` bytes, `06658fbd844bbce1805644d09551053718ff138b126f37008dbb4db8c39ab0d1`)
  - `Resources/AppIcons/whistleGreen.png` (`184306` bytes, `021bb3f1f3cd47f3cb0ec0d55165956f77833a32213e1e0a3fa5d884b1ded55a`)
  - `Resources/NewTabLogos/crystalPurple.png` (`271320` bytes, `fa3acff9e3a8c5e4857d2cc2606bef1c18381afaec5aa8241319e52437bd6ff0`)
  - `Resources/NewTabLogos/dark.png` (`274844` bytes, `c3cfd8a23b441c989d1d0c99dbfb0fed286d5ff1669e02040004a20801e30974`)
  - `Resources/NewTabLogos/oceanBlue.png` (`260873` bytes, `0769c9d4462e8b586a1b7026e00aa6ae857fa9dbc9c7044c3e561ce7f2309b24`)
  - `Resources/NewTabLogos/palletePink.png` (`266995` bytes, `a725ec1364af3ce5f891e957b59703a895a73783e121dd104a12172afe8c3b19`)
  - `Resources/NewTabLogos/principal.png` (`1099276` bytes, `d9441c2d1f5140b5ebaf676f35c6e204ec2893684e3a00848f73a4d317375715`)
  - `Resources/NewTabLogos/whistleGreen.png` (`278695` bytes, `771dbbf3d90b6ae0c0740bcef0d18809dcd877a46bd5793eb383c6331076be19`)

