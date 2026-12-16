#!/bin/bash
set -euo pipefail

# Reproducible Developer ID Application signing + notarization + Sparkle ZIP archive script.
# Never falls back to ad-hoc signing or unrelated certificates, and fails safely if credentials
# are absent unless --dry-run is specified.

usage() {
    cat <<'EOF'
Usage: sign-and-notarize.sh [options]
  --app <path>              Path to built .app bundle (default: build/Vertical Alpha Native.app)
  --identity <name>         Developer ID Application certificate common name or SHA-1
  --entitlements <path>     Entitlements plist (default: Scripts/release/Vertical.entitlements)
  --output-dir <dir>        Directory for notarized Sparkle .zip (default: build/release)
  --notary-profile <name>   Keychain profile created with `xcrun notarytool store-credentials`
  --skip-notarize           Sign and package Sparkle ZIP without submitting to Apple notarization
  --dry-run                 Validate bundle layout and print exact commands without signing/submitting
EOF
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/notary-submission.sh"

app_path="$REPO_ROOT/build/Vertical Alpha Native.app"
identity="${DEVELOPER_ID_APPLICATION:-}"
entitlements="$SCRIPT_DIR/Vertical.entitlements"
output_dir="$REPO_ROOT/build/release"
notary_profile="${NOTARYTOOL_PROFILE:-}"
skip_notarize=0
dry_run=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --app) shift; app_path="${1:-}" ;;
        --identity) shift; identity="${1:-}" ;;
        --entitlements) shift; entitlements="${1:-}" ;;
        --output-dir) shift; output_dir="${1:-}" ;;
        --notary-profile) shift; notary_profile="${1:-}" ;;
        --skip-notarize) skip_notarize=1 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

[ -d "$app_path" ] || { echo "Error: .app bundle not found at $app_path" >&2; exit 1; }
[ -f "$entitlements" ] || { echo "Error: entitlements file not found at $entitlements" >&2; exit 1; }

if [ "$dry_run" -eq 0 ]; then
    if [ -z "$identity" ]; then
        echo "Error: missing Developer ID Application identity (--identity or DEVELOPER_ID_APPLICATION)." >&2
        exit 1
    fi
    if ! security find-identity -v -p codesigning | awk -v id="$identity" '
        /"Developer ID Application: / {
            label = $0
            sub(/^[^"]*"/, "", label)
            sub(/".*$/, "", label)
            if (toupper($2) == toupper(id) || label == id) found = 1
        }
        END { exit !found }
    '; then
        echo "Error: a valid matching Developer ID Application identity is required in the keychain." >&2
        exit 1
    fi
    if [ "$skip_notarize" -eq 0 ] && [ -z "$notary_profile" ]; then
        echo "Error: missing notarytool keychain profile (--notary-profile or NOTARYTOOL_PROFILE)." >&2
        exit 1
    fi
else
    [ -n "$identity" ] || identity="Developer ID Application: <PENDING_APPLE_DEVELOPER_ID>"
    [ -n "$notary_profile" ] || notary_profile="<PENDING_NOTARY_PROFILE>"
fi

short_ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app_path/Contents/Info.plist" 2>/dev/null || echo "0.1.0")
build_num=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app_path/Contents/Info.plist" 2>/dev/null || echo "1")
zip_name="Vertical-${short_ver}-build${build_num}-arm64.zip"
zip_path="$output_dir/$zip_name"

run_cmd() {
    if [ "$dry_run" -eq 1 ]; then
        printf '[DRY-RUN]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

[ "$dry_run" -eq 1 ] || mkdir -p "$output_dir"

# 1. Nested inside-out Developer ID signing with Hardened Runtime + secure timestamp.
sparkle_ver="$app_path/Contents/Frameworks/Sparkle.framework/Versions/B"
if [ -d "$sparkle_ver" ]; then
    for xpc in "$sparkle_ver/XPCServices/"*.xpc; do
        [ -d "$xpc" ] && run_cmd codesign --force --options runtime --timestamp --sign "$identity" "$xpc"
    done
    [ -d "$sparkle_ver/Updater.app" ] && run_cmd codesign --force --options runtime --timestamp --sign "$identity" "$sparkle_ver/Updater.app"
    [ -f "$sparkle_ver/Autoupdate" ] && run_cmd codesign --force --options runtime --timestamp --sign "$identity" "$sparkle_ver/Autoupdate"
    run_cmd codesign --force --options runtime --timestamp --sign "$identity" "$app_path/Contents/Frameworks/Sparkle.framework"
fi

run_cmd codesign --force --options runtime --timestamp --entitlements "$entitlements" --sign "$identity" "$app_path"
run_cmd codesign --verify --deep --strict --verbose=2 "$app_path"

# Submit a temporary archive, then package the stapled app for Sparkle.
# Use a new ZIP because ditto otherwise merges into an existing archive.
if [ "$dry_run" -eq 1 ]; then
    zip_stage="$output_dir/<staging>"
else
    zip_stage=$(mktemp -d "$output_dir/.vertical-zip.XXXXXX")
    trap 'rm -rf "$zip_stage"' EXIT
fi
if [ "$skip_notarize" -eq 0 ]; then
    submission="$zip_stage/submission.zip"
    run_cmd ditto -c -k --sequesterRsrc --keepParent "$app_path" "$submission"
    if [ "$dry_run" -eq 1 ]; then
        run_cmd xcrun notarytool submit "$submission" --keychain-profile "$notary_profile" --wait --output-format json
    else
        submit_for_notarization "$submission" "$notary_profile"
    fi
    run_cmd xcrun stapler staple "$app_path"
    run_cmd xcrun stapler validate "$app_path"
    run_cmd codesign --verify --deep --strict "$app_path"
    run_cmd spctl --assess --type execute --verbose=4 "$app_path"
fi
run_cmd ditto -c -k --sequesterRsrc --keepParent "$app_path" "$zip_stage/$zip_name"
run_cmd mv -f "$zip_stage/$zip_name" "$zip_path"

echo "Done: $zip_path"
