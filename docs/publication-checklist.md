# Publication checklist

Current Pre-Alpha: the source and [ad-hoc Build 41 DMG](https://github.com/LuiiHer/Vertical/releases/tag/v0.1.0-build41) are public. This checklist describes approval for future source and signed binary releases.

## Source-only gate

- [ ] Integrate and independently review the extension focus isolation and detached-view input corrections.
- [ ] Run isolated tests on the final revision; repeat active-window navigation, popup and file handling checks. Confirm Meet camera/microphone and Bitwarden Touch ID with authorization. Prior B33 manual results do not certify a later build.
- [ ] Review DNR limitations in [KNOWN_ISSUES.md](../KNOWN_ISSUES.md). Do not claim complete blocking or zero telemetry.
- [ ] Confirm third-party provenance, required notices and the proposed source-only exclusions: private security reports, unused `ui/`, external `Resources/SiteIcons/`, and the unused `docs/webkit-dnr-initiator-port.patch` pending upstream provenance. Preserve the private archive, original branding and license notices.
- [ ] Generate a history-free snapshot with [export-clean-source.sh](../Scripts/release/export-clean-source.sh); verify all included files, credentials/metadata hygiene, manifest integrity and compilation without personal credentials. Scans are limited checks, not a comprehensive security audit.
- [ ] Review screenshots, links, repository settings and commit metadata; use the confirmed public destination for issue links.
- [ ] Obtain explicit maintainer authorization before publication. No public visibility or installer is authorized by this checklist.

## Binary gate

Before shipping a notarized bundle with automatic updates, verify matching uBOL source and exact filter-list inputs and terms, Developer ID signing, hardened runtime, notarization, Gatekeeper and end-to-end Sparkle update/rollback. See [release readiness](release-readiness.md).

Use the source export script with `--archive <new-output.tar>` for the publication artifact. The tar includes the verified manifest and portable file modes, with no filesystem ownership, extended attributes, resource forks or ACLs carried from staging. Upload the tar artifact after approval. A Finder copy of the working export directory may acquire local metadata.
