# Native interface localization

Vertical offers English, Spanish, and System. System uses the first supported language in macOS's preferred-language list and defaults to English if none matches. An explicit selection takes precedence. Settings saves the selection immediately. Restart Vertical to apply it together to SwiftUI views, AppKit menus, dialogs, and browser-provided overlays. The Settings notice is shown while a different language is pending.

`AppLanguage` selects one bundled language for the lifetime of the process. Lookups fall back to the English table, then to the source key. Existing persisted identifiers and source keys are preserved. New default Space names follow the language at creation. Previously saved names, titles from websites, URLs, browser profile names, extension names, and brands are used as provided.

The audit covered native Settings and Appearance, first-run setup, the Help guide, sidebars and contextual actions, chrome controls, downloads, site protection, extension consent, import and export, page search, and native menu and accessibility labels. The internal New Tab, Settings, and Space Cards screens in the shipped bundle use SwiftUI. The legacy React shell under `ui/` is a separately packaged fixture for an isolated test configuration. It is outside the native app audit.

Both language resource sets include permission usage descriptions. macOS owns the language of its file picker controls, permission dialogs, and system error descriptions. Vertical supplies its localized file-picker instructions, confirm label and app-owned error context. Websites and WebExtensions control their own language.

Migration preview counts use Foundation plural rules. Relative dates and displayed percentages follow the selected language or the system locale in System mode. Portable date, URL and data formats are independent of the interface language.

Run `python3 Scripts/check-localization.py` to check the two catalogs, duplicated and missing keys, printf argument compatibility, plural forms, and direct hardcoded strings in common native controls. The source scan cannot follow arbitrary computed strings or validate wording and layout. Run `--qa --qa-language-test` on the isolated app to check Appearance and onboarding strings, singular and plural rendering, menu integration, Find feedback, and the restart boundary.

## Checkpoint verification

The signed ARM64 QA build passed the catalog check with 746 literal source keys and 781 resource keys per language. App-level checks passed with English selected under Spanish system preferences and vice versa. A change made in the isolated preferences took effect after restart. Native UI inspection confirmed the English and Spanish Appearance controls and onboarding, including the import action and preview labels. The onboarding checkpoint's native file sheet accepted a synthetic HTML bookmark file and reported the completed import.

The integrated build passed 26 migration checks, 8 page-search checks and the isolated session restart fixture. Native paste isolation passed 16 checks on the onboarding checkpoint. The separate navigation suite reported the same two failures on both builds, holding Ctrl+Tab across the MRU list and exact PageHost geometry after Space transitions. Those failures are outside this localization change.
