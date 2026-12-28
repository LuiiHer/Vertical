# Vertical 0.1.0 component inventory

This inventory covers the native bundle and the source tree proposed for publication. Record the final Git revision, archive hashes and source locations with the signed release. Reserve 0.1.1 and higher build numbers for patches.

| Component | Version or source reference | License and release evidence |
| --- | --- | --- |
| Vertical native application | Release commit and macOS SDK used to build it | GPL-3.0-only for Vertical-owned code. Ship the license, notices, exact corresponding source and build scripts. |
| Search adaptations | Pinned revisions in THIRD_PARTY_NOTICES.md and source headers | MIT. Bundle licenses/Search-MIT.txt; the reviewed DNR grant, popup/worker and format-compatibility mappings are recorded in [dependency provenance](dependency-provenance.md). |
| Vane session recovery | 60513013950aa7a16047cab225c57a802c14d440 | MIT. Bundle licenses/Vane-MIT.txt. |
| uBlock Origin Lite | Safari archive 2026.1127.1828, upstream release tag points to ecd9790, SHA-256 d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6 | Preserve upstream GPL and dependency notices. Match the corresponding source and filter data to the final archive. The archive hash verifies provenance of the packaged bytes, not completeness of the corresponding source. |
| Shield rules | Resources/ContentRules.json at the release commit | Retain ContentRules-LICENSE.txt. Verify provenance for any rule data derived from external lists. |
| Vertical Shield (`adblock-rust`) | `Core/VerticalShieldEngine` (`adblock` `0.14.0`, `brave/adblock-rust`) + `ShieldLists/` (`ublock-filters`, `easylist`, `easyprivacy`, `block-lan`) | MPL-2.0 (`licenses/adblock-rust-MPL-2.0.txt`) for `adblock-rust`; GPL-3.0 / CC BY-SA 3.0 for pinned filter lists from `Extensions/uBOL-Redistributable/mv3-data-safari.tar.gz`. |
| macOS SDK | Xcode and macOS SDK version from the release runner | Apple system components. Record toolchain and minimum supported versions without redistributing the SDK. |
| Sparkle | 2.9.6, revision ac2def288cbff5cfc7df3ffef6abdf45b72bcb0a in Package.resolved | Include licenses/Sparkle-MIT.txt and the dependency notices preserved in the framework. |
| Experimental WebKit source patch | `docs/webkit-dnr-initiator-port.patch` | Exact upstream revision and applicable notice unverified; proposed exclusion from the source-only export, not part of the normal build. |
| Legacy React UI, site icons and other media | Track asset paths and historical revisions | Rights and provenance remain open. Verify each asset before exposing the relevant Git history or including it in a release. |

The unmodified upstream uBOL archive is staged by the build script. At first installation Vertical also adapts the profile-local copy for WebKit. Review the shipped transformation code and its inputs as part of the corresponding-source inventory. Keep the historical experimental uBO overlay distinct from the stock bundle.

## Release checks

- Verify that the bundle contains the root license, component notices, and the upstream extension's license files.
- Add the release commit and SHA-256 of each distributed archive to the release record. Independently verify corresponding source and filter-list provenance.
- Review actual network traffic in an isolated profile at idle and on explicit actions, including extension installation and filter updates. The installation counter is deferred.
- Verify installation, session restoration, downloads, Bitwarden and other extension paths, and the update and rollback flow on supported macOS releases before publishing.

## Pinned upstream source and filter input gap

The upstream Safari archive matches the SHA-256 above. The [uBOL release tag](https://github.com/uBlockOrigin/uBOL-home/releases/tag/2026.1127.1828) points to `ecd9790e0e74f0084734f632e10b668569270b04`. Its gitlinks pin [uBlock](https://github.com/gorhill/uBlock/tree/e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9) and [publish-extension](https://github.com/gorhill/publish-extension/tree/e45c4c9b9deff033ceabf5b6717967ebca2dce67). The upstream workflow builds the Safari archive from these sources. The ruleset generator fetches external list inputs. The archive's ruleset details catalogue 51 rule sets, but do not identify the exact fetched bytes and redistribution terms for each input. The tag establishes the code provenance. Close the filter input gap using build-time snapshots or an upstream record of exact inputs before distributing the archive.

Verify the pinned Safari output locally with `python3 Scripts/release/check-ubol-inventory.py <safari.zip>`. The committed inventory records all 51 ruleset IDs, category counts, the catalogue and manifest hashes, and the digest of the sorted per-member hash manifest. This verifies output identity without staging or distributing the extension. The [pinned generator](https://github.com/gorhill/uBlock/blob/e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9/platform/mv3/make-rulesets.js) resolves and fetches list data, including included lists. Obtain the exact original build's fetched bytes and include expansions, URL/revision/hash manifest, redistribution notices and toolchain inputs from upstream or its build logs. Rebuild offline against those inputs and compare generated ruleset/member hashes. A freshly downloaded list or a verified compiled ZIP cannot substitute for that evidence.

## Asset rights register

| Paths | Known origin | Permission evidence |
| --- | --- | --- |
| `Resources/AppIcon.icns`, `Resources/AppIcons/`, `Resources/NewTabLogos/` | Tracked as Vertical branding | Founder confirmed original design of the icons and logo variants on 2026-12-10. Retain with the existing trademark policy; separately review any third-party inputs if identified. See [provenance record](dependency-provenance.md). |
| `Resources/SiteIcons/` | Site marks for ChatGPT, GitHub, Google, Reddit, X, and YouTube | The tree identifies the brands but does not document acquisition or redistribution permission. Keep private pending review. |
| `ui/src/renderer/src/assets/arc/`, `ui/src/renderer/public/icon.png` | Historical UI resources. Includes site marks, SVG artwork, sound, and background imagery. | No file-level chain of permission was verified. Native packaging excludes this UI. Publication of historical refs remains blocked by unresolved rights. |

Preserve the private archive. If an asset cannot be cleared, obtain approval for a curated public source snapshot that excludes the affected files and their historical objects. Do not simply remove resources referenced by the native packaging script: verify an approved replacement or explicit supported fallback, and build the curated tree in isolation. The source-only snapshot must not include the compiled uBOL archive unless corresponding-source compliance is closed. Assess the source and notice obligations of that snapshot before distribution.
