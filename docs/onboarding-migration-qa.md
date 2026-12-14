# Onboarding and migration QA

The welcome flow runs for a new profile. The same import controls are available in Settings for existing profiles. Choose a profile or file to preview applicable categories before adding records. A Vertical JSON restore has a separate category confirmation. History is off by default there.

## Browser coverage on macOS

| Browser | Detection and direct read | File and category limits |
| --- | --- | --- |
| Safari | Detects the app. System-protected profile discovery stays manual. | Authorized `Bookmarks.plist`, `History.db`, and Netscape HTML work. The current Safari all-data ZIP and automatic separation by Safari profile are unsupported. |
| Google Chrome | Detects readable Chromium profiles under `Google/Chrome`, including supported channel directories. | Reads `Bookmarks` and `History` when present. Choose a custom profile directory manually. |
| Chromium | Same reader under `Chromium`. | Bookmarks and history. |
| Helium | Same reader under `net.imput.helium`. Path confirmed locally. | Bookmarks and history when present. |
| Ardia | Same reader under `com.ardia.browser/Chromium`. Nested profiles confirmed locally. | Bookmarks and history when present. |
| Zen | `zen/profiles.ini` or `zen/Profiles`. Profile and database layout confirmed locally. | Firefox-style bookmarks and history in `places.sqlite`. |
| Arc | Same Chromium reader under `Arc/User Data`. History path confirmed locally. | Standard Chromium data only. Arc-specific sidebar, Spaces, and pinned tabs are unsupported. |
| Dia | Same Chromium reader under `Dia/User Data`. Bookmark and history paths confirmed locally. | Standard Chromium data only. |
| Search | Personal profile under `Search`; verified against Search source and file metadata. | `bookmarks.json` and `history.json`. Search Spaces, pins and per-Space files are unsupported. |
| Brave | Chromium reader under `BraveSoftware/Brave-Browser`. | Bookmarks and history. Select other channel/custom paths manually. |
| Vivaldi | Chromium reader under `Vivaldi`. | Bookmarks and history. Workspaces are unsupported. |
| Firefox | `Firefox/profiles.ini` or `Firefox/Profiles`. | Bookmarks and history in `places.sqlite`. Supports registered custom paths and manual selection. |
| Orion | Detects the app. | Import Netscape HTML or supported Passwords CSV when supplied. Orion profile stores, history and named windows are unsupported. |
| Microsoft Edge | Chromium reader under `Microsoft Edge`. | Bookmarks and history. Select other channel/custom paths manually. |
| Opera | Chromium reader under `com.operasoftware.Opera`, including data stored at the root. | Bookmarks and history. Select custom/GX profile paths manually. |

Chromium and Firefox-family formats were tested with synthetic profiles. Detection of a readable path is not evidence that a particular browser profile contains both categories. SQLite reads operate on a temporary copy of the database and available WAL, keeping source profiles read-only.

- **Passwords.** An explicitly selected compatible CSV is imported into Vertical's own credential store. Vertical's local CSV export requires macOS authentication and a plaintext warning. Profile password stores, passkeys, authenticated sessions and cookies are excluded.
- **Extensions.** Vertical exports an inventory in JSON with ID, name, version and enablement. Use Settings → Extensions to reinstall supported packages from Chrome Web Store, CRX or an unpacked folder and review the compatibility and permission prompt. The loader evaluates the package for WebKit. Import never copies extension state or grants permissions from another profile.
- **Spaces and tabs.** Vertical JSON restores Spaces, nested folders or groups, tabs and favorites, with history opt-in. Tabs stay unloaded until selected. Restores add missing records and preserve selection. Unsupported URLs and unresolved folders are skipped. JSON is a portable workspace export and contains no authentication state or general app preferences.
- **History.** Vertical CSV exports and reimports the `url,title,visited_at` schema. The 2,000-record history limit applies. A migration adds entries into free capacity and retains existing records.
- **Bookmarks.** HTML preserves nested folders and can be moved across browsers. The destination Space and folder can be set in Settings. A matching normalized URL is deduplicated within its destination.

References: [Chromium user data directories](https://chromium.googlesource.com/chromium/src.git/+/HEAD/docs/user_data_dir.md), [Mozilla profile locations](https://support.mozilla.org/en-US/kb/how-run-firefox-when-profile-missing-inaccessible), [Safari export](https://support.apple.com/guide/safari/export-browsing-data-ibrwebf10132/mac), [Orion profile boundaries](https://help.kagi.com/orion/features/profiles.html), [Search bookmarks source](https://github.com/driceroland/Search/blob/0f890237c4ab810d92222c5bc935e674be51437e/Sources/Search/Bookmarks.swift), [Search history source](https://github.com/driceroland/Search/blob/0f890237c4ab810d92222c5bc935e674be51437e/Sources/Search/History.swift).
