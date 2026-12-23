# Vertical User Guide (Pre-Alpha `0.1.0`)

Welcome to **Vertical**, a native macOS browser built with Swift, AppKit, SwiftUI, and WebKit.

> **Pre-Alpha notice:** Vertical is experimental software. Keep backups of important bookmarks and workflows, and review [Known Issues](KNOWN_ISSUES.md) for current limitations.

---

## 1. Window layouts (recommended: Clear with Favicons)

Vertical offers five native window layouts in **Settings → Appearance** (`⌘,`).

![Vertical Appearance settings showing the five window layouts](docs/images/appearance-settings.png)

### Recommended mode: **Clear with Favicons**

> **Founder's recommendation:** **Clear with Favicons** is currently the most polished and balanced layout in Vertical.

- At rest, a slim icon rail holds your window controls, favorites/pinned icons, extension/download/settings buttons, and Space dots—leaving maximum horizontal and vertical room for the webpage.
- Moving the pointer over the rail expands the full sidebar without shifting webpage content.

| Clear with Favicons (resting rail) | Clear with Favicons (expanded on hover) |
| --- | --- |
| ![Clear with Favicons compact rail](docs/images/clear-with-favicons-compact.png) | ![Clear with Favicons expanded sidebar](docs/images/clear-with-favicons-expanded.png) |

| Dark mode (expanded sidebar with hibernated tab indicator) |
| --- |
| ![Clear with Favicons dark mode expanded](docs/images/clear-with-favicons-dark.png) |

### All five layouts

| Layout | Behavior |
| --- | --- |
| **Normal** | Classic persistent sidebar alongside the webpage and top toolbar. |
| **Clear** | Maximizes page area; hides window controls and sidebar until you hover near the window edge. |
| **Clear with Favicons** *(recommended)* | Keeps a compact icon rail visible at rest and expands on hover without moving WebKit content. |
| **Floating Rail** | Displays an inset floating icon rail that expands as an overlay panel on hover. |
| **Clear with Pinned Sidebar** | Keeps the full sidebar pinned with Clear-style chrome. |

You can also customize **Sidebar Side** (Left/Right), **Expand on Hover**, **Address Field Position** (Toolbar or Sidebar), **Material** (Solid or Translucent / Liquid Glass on macOS 26), **Page Corner Radius**, and **Color Scheme** (including per-Space scheduled light/dark appearance).

### Soft White and Pure Black

Choose **Soft White** for a paper-white surface or **Pure Black** for a true black surface. Both modes turn off blur and grain effects in Vertical's chrome. Find them in **Settings → Appearance** or at the end of the swatch row in the New Tab **Color** popover.

---

## 2. Spaces

**Spaces** let you separate different parts of your day (for example, *General*, *Work*, *Research*) with their own name, accent color, tabs, and appearance schedule.

- **Switch Spaces:** Use `⌥⇧→` (Next Space) and `⌥⇧←` (Previous Space), click the colored Space dots at the bottom of the sidebar, or enable **Shift + scroll over sidebar** in **Settings → Shortcuts**.
- **Per-Space Appearance:** Scheduled light/dark appearance is stored per Space (`Settings → Appearance`).
- **Space Cards (`⇧⌘L`):** Open a workspace dashboard showing on-demand local snapshots of tabs in the current Space.
- **Move tabs between Spaces:** Right-click a tab in the sidebar → **Move to Space**.

---

## 3. Tabs, Favorites & Hibernation

- **Favorites & Pinned Tabs:** Pin frequently used sites at the top of a Space (`⌘D` to add the current page to Favorites), organize open tabs into **Folders** or groups, and drag to reorder.
- **Idle-Tab Hibernation:** Vertical can automatically hibernate inactive tabs to reduce memory usage, or you can hibernate/wake any tab manually with `⌥⇧H` or via right-click → **Hibernate / Wake**. Hibernated tabs display a crescent-moon indicator in the sidebar and reload cleanly when selected.
- **Session Recovery:** Open tabs, Spaces, and pinned items are persisted locally so your session restores after relaunch.

---

## 4. Split View, Glance & Float

- **Split View (`⇧⌘D`):** View and interact with two pages side by side in the same Space.
- **Glance:** Quickly preview a link without leaving your current tab by using `Shift`+Click, dragging a link, or right-clicking a tab/favorite → **Open in Glance**. Press `Return` to promote the preview to a full tab, or `Esc` to close it. You can toggle Glance in **Settings → Tabs and Navigation**.
- **Float Windows (`⌥⌘N`):** Open a lightweight companion Float window for side-by-side reference or video playback.

---

## 5. Command Bar & Navigation

- **Command Bar (`⌘K`):** Search open tabs, local history, and browser actions from anywhere.
- **Address Bar (`⌘L`):** Focus the URL/search field directly.
- **Find in Page (`⌘F`):** Native WebKit page search.
- **Picture-in-Picture (`⇧⌘P`):** Detach supported video into a native floating macOS PiP window.
- **Vertical Grab (`⌥⌘G`):** Toggle Vertical Grab capture mode and open the Space-scoped Grab Shelf from the Navigation menu.

### Quick Search

Open a new tab with `⌘T` or open the Command Bar with `⌘K`. In layouts where `⌘L` opens the Command Bar, it works here too. If `⌘L` focuses the address field, use `⌘K`.

1. Type a keyword such as `gpt`, `chat`, `yt`, or `gh` and press **Tab** to create a chip.
2. Type your query and press **Enter**. Press **Backspace** with an empty query or **Esc** to remove the chip.

The offline catalog contains **10,495 destinations and 13,185 keywords**. Both `gpt` and `chat` open ChatGPT. The `gemini` chip sends your prompt directly to Gemini using your web session.

Find shortcuts by keyword, name, or domain under **Settings → Search**. Choose **Custom shortcuts → Add** to set your own keyword and HTTPS URL template. Put `{query}` where the query belongs. A custom shortcut can override a catalog keyword.

---

## 6. Keyboard Shortcuts

Most navigation, tab, and window shortcuts can be viewed and customized in **Settings → Shortcuts**.

### Tabs

| Action | Default Shortcut |
| --- | --- |
| New Tab | `⌘T` |
| Close Tab | `⌘W` |
| Reopen Closed Tab | `⇧⌘T` |
| Duplicate Tab | `⌥⌘D` |
| Add Page to Favorites | `⌘D` |
| Hibernate Tab | `⌥⇧H` |

### Navigation & Spaces

| Action | Default Shortcut |
| --- | --- |
| Focus Address Field | `⌘L` |
| Open Command Bar | `⌘K` |
| Next Space | `⌥⇧→` |
| Previous Space | `⌥⇧←` |
| Open History | `⌘Y` |
| View Downloads | `⌥⌘L` |
| Back / Forward | `⌘[` / `⌘]` |

### Window, Views & Developer

| Action | Default Shortcut |
| --- | --- |
| Toggle Sidebar | `⌘B` |
| Toggle Clear Mode | `⌥⌘B` |
| Toggle Split View | `⇧⌘D` |
| Space Cards | `⇧⌘L` |
| Copy Tab Link | `⇧⌘C` |
| Reload / Hard Reload | `⌘R` / `⇧⌘R` |
| New Window / Private Window / Float Window | `⌘N` / `⇧⌘N` / `⌥⌘N` |
| Settings | `⌘,` |
| Picture in Picture | `⇧⌘P` |
| Vertical Grab | `⌥⌘G` |
| Clear Browsing Data… | `⇧⌘⌫` |
| Zoom In / Out / Actual Size | `⌘+` / `⌘-` / `⌘0` |
| Web Inspector / Resource Lens / View Source | `⌥⌘I` / `⌥⌘R` / `⌥⌘U` |
| Open PDF / Save Page / Print | `⌘O` / `⌘S` / `⌘P` |

---

## 7. Extensions & Content Protection

- **Built-in Vertical Shield:** Vertical includes a built-in 40-rule `OfflineContentRules` list (`Resources/ContentRules.json`) that works offline without external downloads. Toggle Shield per site or globally in **Settings → Privacy and Shield**.
- **uBlock Origin Lite (optional):** Source builds with `--with-redistributable-ubol` include a **GPL-3.0-clean** 42-ruleset build of uBlock Origin Lite covering core ads, trackers, annoyances, and YouTube rules. Clean offline source builds (`--without-ubol`) omit uBOL and rely on built-in Shield.
- **WebExtensions (macOS 15.4+):** Manage extensions in **Settings → Passwords and Extensions**, including Chrome Web Store installation flows and Bitwarden support. Compatibility varies by extension API.
- **Password management:** We recommend Bitwarden as an optional extension. See [Password Management in Vertical](docs/password-management.md) for installation, migration, and manual autofill.

---

## 8. Backups, Known Bugs & Limitations

Because Vertical is **Pre-Alpha**:

- **Backups:** Local browser state is stored under `~/Library/Application Support/Vertical WebKit` (or `VerticalQA` for `--isolated` QA builds). Export bookmarks via **File → Export Bookmarks…** and keep an alternative browser available for critical tasks.
- **YouTube playback notes:** Volume-slider dragging and post-ad mute restoration are fixed in Build 48; unbuffered VP9 MSE seeks may still pause briefly while waiting for keyframe decoding.
- **Pre-Alpha DMG:** [Build 51](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build51) is the current Apple silicon download (Developer ID signed and notarized). See the [installation guide](INSTALLATION.md) for installation and Sparkle updates.
- **Content blocking cold start:** On a cold profile, uBOL ruleset compilation can take ~15–21 seconds before first-request blocking is active.
- **Full list:** See [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

---

## 9. Reporting Bugs & Vulnerabilities

- **Bugs & Compatibility Issues:** Open an issue at [github.com/LuiiHer/Vertical/issues](https://github.com/LuiiHer/Vertical/issues) with your macOS version, Vertical build/commit, and reproduction steps. **Never attach private browsing data, cookies, tokens, or passwords.**
- **Security Vulnerabilities:** Do **not** post security issues publicly. Report them privately via [GitHub Security Advisories](https://github.com/LuiiHer/Vertical/security/advisories/new) following [SECURITY.md](SECURITY.md).
