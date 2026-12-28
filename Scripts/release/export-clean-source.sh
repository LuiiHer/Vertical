#!/bin/bash
set -euo pipefail

# Export a history-free curated public source snapshot from a committed Git ref,
# verify hygiene/licenses/branding invariants, emit MANIFEST.sha256, and optionally
# verify compilation + ad-hoc packaging without personal signing credentials.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

REF="HEAD"
OUTPUT_DIR=""
FORCE=0
VERIFY_BUILD=0
ARCHIVE=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --ref)
            shift
            REF="${1:-}"
            [ -n "$REF" ] || { printf 'Missing value for --ref\n' >&2; exit 2; }
            ;;
        --output)
            shift
            OUTPUT_DIR="${1:-}"
            [ -n "$OUTPUT_DIR" ] || { printf 'Missing value for --output\n' >&2; exit 2; }
            ;;
        --archive)
            shift
            ARCHIVE="${1:-}"
            [ -n "$ARCHIVE" ] || { printf 'Missing value for --archive\n' >&2; exit 2; }
            ;;
        --force)
            FORCE=1
            ;;
        --verify-build)
            VERIFY_BUILD=1
            ;;
        *)
            printf 'Usage: %s --output <dir> [--ref <git-ref>] [--archive <tar>] [--force] [--verify-build]\n' "$0" >&2
            exit 2
            ;;
    esac
    shift
done

if [ -z "$OUTPUT_DIR" ]; then
    OUTPUT_DIR="$(cd "$ROOT/.." && pwd)/export-b36-clean-source"
fi

if [ -e "$OUTPUT_DIR" ]; then
    if [ "$FORCE" -ne 1 ]; then
        printf 'Error: output directory already exists (%s). Pass --force to replace.\n' "$OUTPUT_DIR" >&2
        exit 1
    fi
    rm -rf "$OUTPUT_DIR"
fi

mkdir -p "$OUTPUT_DIR"
RESOLVED_SHA="$(git rev-parse --verify "${REF}^{commit}")"
printf '[EXPORT] Source ref=%s sha=%s\n' "$REF" "$RESOLVED_SHA"

# Export tracked files only (never .git history, local untracked files, build/, or .build/).
git archive --format=tar "$RESOLVED_SHA" | tar --no-mac-metadata --no-xattrs --no-acls -x -C "$OUTPUT_DIR"

# Proposed curated public exclusions (require founder approval prior to public publish):
# 1. Private security audit report
# 2. Legacy Electron/React shell (including Arc/React assets, unused in Swift build)
# 3. Third-party SiteIcons brand marks (runtime falls back to local monograms)
# 4. Unused WebKit research patch with unverified upstream provenance
PROPOSED_EXCLUDES=(
    "docs/security-prelaunch-audit.md"
    "ui"
    "Resources/SiteIcons"
    "docs/webkit-dnr-initiator-port.patch"
)

for rel in "${PROPOSED_EXCLUDES[@]}"; do
    if [ -e "$OUTPUT_DIR/$rel" ]; then
        rm -rf "$OUTPUT_DIR/$rel"
        printf '[EXPORT] Excluded (proposed): %s\n' "$rel"
    fi
done

# Verify excluded paths and prohibited archive/binary types are absent.
for rel in "${PROPOSED_EXCLUDES[@]}" ".git" "build" ".build" ".build-isolated"; do
    if [ -e "$OUTPUT_DIR/$rel" ]; then
        printf 'FAIL: forbidden path present in clean export: %s\n' "$rel" >&2
        exit 1
    fi
done

if find "$OUTPUT_DIR" \( -name '*.zip' -o -name '*.crx' -o -name '*.xpi' -o -name '*.dmg' -o -name '*.pkg' -o -name '*.app' -o -name '.DS_Store' \) | grep -q .; then
    printf 'FAIL: binary archive, package, or .DS_Store present in export.\n' >&2
    find "$OUTPUT_DIR" \( -name '*.zip' -o -name '*.crx' -o -name '*.xpi' -o -name '*.dmg' -o -name '*.pkg' -o -name '*.app' -o -name '.DS_Store' \) >&2
    exit 1
fi

# Verify preserved founder branding (13 files) and required legal notices.
REQUIRED_FILES=(
    "LICENSE"
    "COPYRIGHT.md"
    "THIRD_PARTY_NOTICES.md"
    "TRADEMARK.md"
    "licenses/Search-MIT.txt"
    "licenses/Vane-MIT.txt"
    "licenses/Sparkle-MIT.txt"
    "licenses/adblock-rust-MPL-2.0.txt"
    "Resources/ContentRules-LICENSE.txt"
    "docs/dependency-provenance.md"
    "docs/release-component-inventory.md"
    "Resources/AppIcon.icns"
    "Resources/AppIcons/crystalPurple.png"
    "Resources/AppIcons/dark.png"
    "Resources/AppIcons/oceanBlue.png"
    "Resources/AppIcons/palletePink.png"
    "Resources/AppIcons/principal.png"
    "Resources/AppIcons/whistleGreen.png"
    "Resources/NewTabLogos/crystalPurple.png"
    "Resources/NewTabLogos/dark.png"
    "Resources/NewTabLogos/oceanBlue.png"
    "Resources/NewTabLogos/palletePink.png"
    "Resources/NewTabLogos/principal.png"
    "Resources/NewTabLogos/whistleGreen.png"
)

for req in "${REQUIRED_FILES[@]}"; do
    [ -f "$OUTPUT_DIR/$req" ] || { printf 'FAIL: required preserved file missing: %s\n' "$req" >&2; exit 1; }
done
printf '[EXPORT] Preserved 13 original Vertical branding assets and 10 license/provenance documents.\n'

# Run static CI and hygiene checks inside exported tree.
(
    cd "$OUTPUT_DIR"
    python3 -m json.tool Resources/ContentRules.json > /dev/null
    python3 Scripts/check-localization.py
    python3 Scripts/check-qa-isolation.py
    python3 Scripts/check-sidebar-projection.py
    python3 Scripts/check-security-transports.py

    python3 Scripts/check-export-hygiene.py .

)
printf '[EXPORT] Hygiene and static verification passed.\n'

# Write deterministic MANIFEST.sha256 (verified immediately).
(
    cd "$OUTPUT_DIR"
    find . -type f ! -name 'MANIFEST.sha256' | LC_ALL=C sort | sed 's|^\./||' | xargs shasum -a 256 > MANIFEST.sha256
    shasum -a 256 -c MANIFEST.sha256 > /dev/null
    FILE_COUNT="$(wc -l < MANIFEST.sha256 | tr -d ' ')"
    MANIFEST_DIGEST="$(shasum -a 256 MANIFEST.sha256 | awk '{print $1}')"
    printf '[EXPORT] MANIFEST.sha256 generated and verified (%s files, manifest sha256=%s).\n' "$FILE_COUNT" "$MANIFEST_DIGEST"
)

if [ "$VERIFY_BUILD" -eq 1 ]; then
    STAGE_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/vertical-export-verify.XXXXXX")"
    trap 'rm -rf "$STAGE_BUILD"' EXIT
    cp -R "$OUTPUT_DIR"/. "$STAGE_BUILD"/
    (
        cd "$STAGE_BUILD"
        shasum -a 256 -c MANIFEST.sha256 > /dev/null
        swift build -c release
        ./Scripts/build-app.sh --configuration release --without-ubol
        codesign --verify --deep --strict "build/Vertical Alpha Native.app"
        APP_BIN="build/Vertical Alpha Native.app/Contents/MacOS/Vertical"
        printf '[EXPORT_VERIFY_BUILD] swift_release_and_adhoc_package PASS exe_sha256=%s\n' \
            "$(shasum -a 256 "$APP_BIN" | awk '{print $1}')"
    )
fi

if [ -n "$ARCHIVE" ]; then
    python3 "$OUTPUT_DIR/Scripts/release/archive-clean-source.py" "$OUTPUT_DIR" "$ARCHIVE"
    printf '[EXPORT] Portable source archive sha256=%s\n' "$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
fi

printf '[EXPORT] Clean snapshot ready at: %s\n' "$OUTPUT_DIR"
