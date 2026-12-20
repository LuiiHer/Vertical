# Roadmap

Vertical is a native, minimal and customizable browser for macOS. This roadmap expresses direction, not deadlines or guarantees. Priorities may change with testing, platform constraints and community feedback.

## Now — public source and Pre-Alpha readiness

- [x] Implement and verify Find in Page, printing, PDF viewing, Glance & Float, and AppKit sidebar/favorites/spaces architecture in isolated QA suites (active-window QA still pending for final sign-off).
- [x] Prepare curated history-free public source snapshot (`export-clean-source.sh`, offline `--without-ubol` reproducible build, GPL-3.0-clean 42-ruleset `--with-redistributable-ubol` option, verified provenance & license notices, and exclusion of legacy `ui/`, external `Resources/SiteIcons/`, private audit reports, and unverified patches).
- [x] Fix YouTube volume-slider drag hijack and post-ad mute restoration (`YouTubePlayerFix`, `VerticalShieldEngine`), fix Peek `WKWebView` retention leak, and harden extension persistence/security/Sparkle UX in Build 48; active-window manual QA and unbuffered MSE seek decode latency remain tracked in [KNOWN_ISSUES.md](KNOWN_ISSUES.md).
- [x] Publish the [Pre-Alpha ARM64 Build 48 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build48) (Developer ID signed and notarized) and update the Sparkle HTTPS feed.
- [x] Publish the [Pre-Alpha ARM64 Build 51 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build51) (Developer ID signed and notarized) and update the signed Sparkle HTTPS feed.
- [ ] Complete wider live-user verification of the downloaded B48 DMG and HTTPS Sparkle transition, and track Apple entitlement approval for iCloud Passwords (`apple/password-manager-resources#1978`).
- [x] Establish baseline privacy, security, known limitations, and CI static-check workflows (`localization`, `sidebar-projection`, release compilation).

## Next reliability and compatibility

- Validate native Picture-in-Picture across supported playback routes.
- Improve WebKit memory behavior, tab switching and long-session reliability.
- Strengthen content blocking and extension compatibility.
- Improve password autofill and supported migration routes.
- Expand macOS, hardware and accessibility testing.
- Refine update recovery and release reproducibility.

## Later thoughtful productivity

- Native PDF annotations and form tools, where supported.
- Compact media controls in the sidebar.
- Improve Space Cards layout, discoverability and snapshot efficiency.
- More keyboard customization and accessibility refinements.
- Explore Apple Passwords integration, subject to platform authorization.
- Explore optional privacy-respecting synchronization and community customization.

## Community direction

When the repository opens, propose features through GitHub Discussions or Issues, and submit focused pull requests according to [CONTRIBUTING.md](CONTRIBUTING.md). Explain the problem, expected benefit, performance and privacy implications, and alternatives. Maintainers decide whether proposals fit [our philosophy](PHILOSOPHY.md).

A new feature should earn its place. Stability, privacy, native behavior and user control come before feature count.

See [known issues](KNOWN_ISSUES.md) for current limitations and [changelog](CHANGELOG.md) for release history.
