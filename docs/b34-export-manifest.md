# Clean source export preparation

B34 is an internal integration candidate, not a public release. The earlier 208-file snapshot matched its audited source byte for byte but was rejected for private metadata and inaccurate DNR documentation. Subsequent candidates require their own verification; the earlier manifest does not certify them.

## Reproducibility

Run `Scripts/release/export-clean-source.sh --ref HEAD --output ../vertical-source-export --verify-build` from a committed candidate. Verify the generated `MANIFEST.sha256` using `shasum -a 256 -c MANIFEST.sha256` inside the export. Use a new output directory. The export excludes Git history, private security reports, unused legacy UI, external site logos and the unused WebKit research patch with unverified upstream provenance (curation subject to maintainer approval), and compiled extension archives. Retain the 13 original branding assets and all required license notices.

## Release gates

- Integration: independently review the final runtime changes and exact revision.
- Personal installation: explicit authorization, isolated visible-window checks and manual hardware verification.
- Public source: fresh export verification, rights and exclusion approval, public destination, and explicit publish authorization.
- Binary distribution: matching uBOL corresponding source and filter inputs, Developer ID, notarization and Sparkle verification. Local packaging tests do not authorize redistribution.

See [publication checklist](publication-checklist.md) and [release readiness](release-readiness.md).
