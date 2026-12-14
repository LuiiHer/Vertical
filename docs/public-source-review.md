# Public-source review

A public source snapshot must be reviewed independently from the private development archive. Never publish the archive history or rewrite it to prepare a release.

## Scope

- Export only committed files, without Git history or local build outputs. Review all included documentation, workflow files, scripts, source, tests and asset metadata for sensitive information. Automated pattern checks are not exhaustive.
- Proposed exclusions, pending maintainer approval: private security reports, unused legacy `ui/` third-party `Resources/SiteIcons/` and unused `docs/webkit-dnr-initiator-port.patch` pending exact upstream provenance. Keep the private originals intact. Preserve original Vertical branding, copyright, license and provenance files.
- Source-only exports omit compiled uBOL archives. The pinned packaging download is for local verification; do not redistribute it or packaged binaries until matching corresponding source, filter inputs and licenses are verified.
- Review the final source revision, runtime changes, exact exported manifest and license provenance; obtain explicit authorization and the confirmed public destination.

## Evidence limits

B34's earlier 208-file export matched its committed source but contained private metadata and unsupported DNR claims. It was not approved for publication. The final snapshot needs new verification, not reuse of that approval or manifest. Prior automated and manual tests apply only to the revisions actually tested. See [known limitations](../KNOWN_ISSUES.md) and [publication checklist](publication-checklist.md).
