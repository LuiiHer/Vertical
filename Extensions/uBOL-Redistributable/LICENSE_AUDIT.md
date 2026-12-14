# Redistributable uBlock Origin Lite (GPL-3.0-clean, 42 rulesets)

This directory defines Vertical's redistributable build of **uBlock Origin Lite** (`2026.1127.1828` codebase, `gorhill/uBlock` commit `e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9`), filtered to the **42 rulesets** whose licenses and sources are compatible with **GPL-3.0-only** redistribution.

## Included coverage (42 of 51 Safari stock rulesets)

- **Default / Core (100% preserved):**
  - `ublock-filters` (`GPL-3.0`, `uAssets`) — general ads, trackers, anti-adblock, quick-fixes, unbreak, and YouTube rules (`41` DNR rules, `8` `googlevideo.com` DNR rules, core scriptlets)
  - `easylist` (`GPL-3.0 / CC BY-SA 3.0`, EasyList) — general ads
  - `easyprivacy` (`GPL-3.0 / CC BY-SA 3.0`, EasyList) — trackers
- **Optional Privacy, Mobile & Annoyances (100% preserved):**
  - `adguard-mobile`, `block-lan`, `ublock-experimental`, `ubol-tests` (`GPL-3.0`)
  - `annoyances-ai`, `annoyances-cookies`, `annoyances-overlays`, `annoyances-social`, `annoyances-widgets`, `annoyances-others`, `annoyances-notifications` (`GPL-3.0 / CC BY-SA 3.0`)
- **Verified Regional Lists (28):**
  - `AdguardFilters` (`GPL-3.0`): `chn-0`, `fra-0`, `jpn-1`, `nld-0`, `spa-1`, `tur-0`, `ukr-0`
  - `easylist.to` (`GPL-3.0 / CC BY-SA 3.0`): `deu-0`, `ind-0`, `isr-0`, `ita-0`, `spa-0`
  - `GPL-3.0`: `kor-1`, `ltu-0`, `swe-1`, `vie-1`
  - `CC BY-SA 4.0` (one-way GPL-3.0 compatible): `cze-0`, `grc-0`, `lva-0`
  - `CC BY 4.0`: `hun-0`
  - `CC0-1.0` / `Unlicense`: `alb-0`, `est-0`, `fin-0`, `svn-0`
  - `MPL-2.0`: `isl-0`
  - `MIT`: `mkd-0`, `rou-1`
  - `Apache-2.0`: `tha-0`

## Embedded third-party components (notices retained in built extension)

- `css/fonts/Inter/LICENSE.txt` — SIL Open Font License 1.1
- `lib/csstree/LICENSE` — MIT License
- `lib/codemirror/codemirror.LICENSE` & `codemirror-quickstart.LICENSE` — MIT License
- `lib/regexanalyzer/README.md` — Copyleft
- `img/flags-of-the-world/README` — Public Domain (`flagpedia.net`)

## Excluded rulesets (9 regional lists — coverage lost vs stock 51-ruleset ZIP)

These 9 disabled-by-default regional lists are omitted from the redistributable build due to GPL-3.0 incompatibility or unverified/missing license terms:

| Ruleset ID | Region | Reason excluded |
| --- | --- | --- |
| `pol-0` | Polish (`MajkiIT/polish-ads-filter`) | `CC BY-NC-SA 4.0` (non-commercial restriction incompatible with GPL-3.0) |
| `ara-0` | Arabic (`easylist/listear`) | `CC BY-SA 3.0` (not one-way compatible with GPL-3.0) |
| `irn-0` | Persian (`PersianBlocker`) | `AGPL-3.0` |
| `bgr-0` | Bulgarian (`stanev.org`) | No license header in filter file |
| `hrv-0` | Croatian/Serbian (`DandelionSprout/adfilt`) | `NOASSERTION` / missing file-level license header |
| `nor-0` | Norwegian (`DandelionSprout/adfilt`) | `NOASSERTION` |
| `idn-0` | Indonesian (`ABPindo`) | `NOASSERTION` / custom license terms |
| `rus-0` | Russian (`easylist/ruadlist`) | `NONE` / missing file-level license header |
| `rus-1` | Russian/Cyrillic (`easylist/ruadlist`) | `NONE` |

## Representative effectiveness comparison vs Stock (`2026.1127.1828`)

- **Core DNR & CSS rules:** `ublock-filters` (`7,063` vs `7,070` stock), `easylist` (`54,711` vs `50,491`), `easyprivacy` (`56,959` vs `56,799`), `adguard-mobile` (`1,529` vs `1,557`), `block-lan` (`82` vs `82`), `annoyances-cookies` (`2,163` vs `2,170`).
- **YouTube parity:** `41/41` `youtube.com` DNR rules and `8/8` `googlevideo.com` DNR rules preserved in core `ublock-filters`; `40` vs `46` scriptlet files referencing `youtube` (6 fewer come solely from the 9 excluded regional lists).
- **Vertical native QA (`--qa-privacy-native`):** `14/14 PASS` with redistributable uBOL staged in `Vertical Alpha QA.app`.
