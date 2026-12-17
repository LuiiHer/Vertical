#!/bin/bash
set -euo pipefail


# Reproducible minimalist DMG packager for Vertical.
# Uses the official Resources/AppIcon.icns and /Applications symlink with no external/unverified assets.

usage() {
    cat <<'EOF'
Usage: create-dmg.sh [options]
  --app <path>              Path to .app bundle (default: build/Vertical Alpha Native.app)
  --output <dmg-path>       Output DMG path (default: build/release/Vertical-<ver>-arm64.dmg)
  --volume-name <name>      Mounted volume name (default: Vertical)
  --icon <icns-path>        Volume icon (default: Resources/AppIcon.icns)
  --sign-identity <id>      Optional Developer ID Application identity to sign DMG
  --notary-profile <name>   Optional notarytool keychain profile to notarize & staple DMG
  --read-me <rtf-path>      Include an RTF named Read Me.rtf at the volume root
  --no-finder              Skip Finder window customization for offscreen QA
  --dry-run                 Validate inputs and print planned steps without creating/modifying DMG
EOF
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/notary-submission.sh"

app_path="$REPO_ROOT/build/Vertical Alpha Native.app"
output_dmg=""
volume_name="Vertical"
icon_path="$REPO_ROOT/Resources/AppIcon.icns"
sign_identity="${DEVELOPER_ID_APPLICATION:-}"
notary_profile="${NOTARYTOOL_PROFILE:-}"
dry_run=0
use_finder=1
read_me=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --app) shift; app_path="${1:-}" ;;
        --output) shift; output_dmg="${1:-}" ;;
        --volume-name) shift; volume_name="${1:-}" ;;
        --icon) shift; icon_path="${1:-}" ;;
        --sign-identity) shift; sign_identity="${1:-}" ;;
        --notary-profile) shift; notary_profile="${1:-}" ;;
        --read-me) shift; read_me="${1:?Missing RTF path}";;
        --no-finder) use_finder=0 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

[ -d "$app_path" ] || { echo "Error: .app bundle not found at $app_path" >&2; exit 1; }
[ -f "$icon_path" ] || { echo "Error: official icon not found at $icon_path" >&2; exit 1; }

if [ -n "$read_me" ] && { [ ! -f "$read_me" ] || [[ "$read_me" != *.rtf ]]; }; then
    printf 'Error: --read-me requires an existing RTF file.\n' >&2
    exit 1
fi

short_ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app_path/Contents/Info.plist" 2>/dev/null || echo "0.1.0")
build_num=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app_path/Contents/Info.plist" 2>/dev/null || echo "1")
if [ -z "$output_dmg" ]; then
    output_dmg="$REPO_ROOT/build/release/Vertical-${short_ver}-build${build_num}-arm64.dmg"
fi

if [ "$dry_run" -eq 0 ] && [ -n "$sign_identity" ]; then
    if ! security find-identity -v -p codesigning | awk -v id="$sign_identity" '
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
fi

if [ "$dry_run" -eq 0 ] && [ -n "$notary_profile" ] && [ -z "$sign_identity" ]; then
    echo "Error: --notary-profile requires --sign-identity for DMG notarization." >&2
    exit 1
fi

if [ "$dry_run" -eq 1 ]; then
    echo "[DRY-RUN] Create minimalist DMG from $app_path -> $output_dmg (volume='$volume_name', icon='$icon_path', symlink='/Applications')"
    [ -z "$read_me" ] || echo "[DRY-RUN] Include Read Me.rtf from $read_me"
    [ -n "$sign_identity" ] && echo "[DRY-RUN] codesign --force --timestamp --sign '$sign_identity' '$output_dmg'"
    [ -n "$notary_profile" ] && echo "[DRY-RUN] xcrun notarytool submit '$output_dmg' --keychain-profile '$notary_profile' --wait --output-format json [require Accepted] && xcrun stapler staple '$output_dmg'"
    exit 0
fi

mkdir -p "$(dirname "$output_dmg")"
work_dir=$(mktemp -d)
chmod 700 "$work_dir"
stage_dir="$work_dir/stage"
rw_dmg="$work_dir/rw.dmg"
mount_candidate="$work_dir/mnt"
mkdir -p "$stage_dir" "$mount_candidate"
mount_point=""

cleanup() {
    if [ -n "$mount_point" ] && mount | grep -Fq "on $mount_point "; then
        hdiutil detach "$mount_point" -quiet || hdiutil detach "$mount_point" -force -quiet || true
    fi
    rm -rf "$work_dir"
}
trap cleanup EXIT

app_bundle_name="$(basename "$app_path")"
ditto "$app_path" "$stage_dir/$app_bundle_name"
ln -s /Applications "$stage_dir/Applications"
if [ -n "$read_me" ]; then
    install -m 644 "$read_me" "$stage_dir/Read Me.rtf"
fi
cp "$icon_path" "$stage_dir/.VolumeIcon.icns"

# Estimate required size with generous 80 MB headroom for APFS/HFS+ metadata.
app_kb=$(du -sk "$stage_dir" | awk '{print $1}')
dmg_mb=$(( (app_kb / 1024) + 80 ))

hdiutil create -srcfolder "$stage_dir" -volname "$volume_name" -fs HFS+ -format UDRW -size "${dmg_mb}m" "$rw_dmg" >/dev/null
hdiutil attach -readwrite -noverify -noautoopen -mountpoint "$mount_candidate" "$rw_dmg" >/dev/null
mount_point="$mount_candidate"
[ -n "$mount_point" ] && [ -d "$mount_point" ] || { echo "Error: failed mounting writable DMG." >&2; exit 1; }

cp -f "$icon_path" "$mount_point/.VolumeIcon.icns"
if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$mount_point" || true
    SetFile -a V "$mount_point/.VolumeIcon.icns" || true
fi

# Apply minimalist Finder layout when WindowServer/Finder is available; ignore failures in headless CI.
if [ "$use_finder" -eq 1 ] && pgrep -x Finder >/dev/null 2>&1; then
    osascript - "$volume_name" "$app_bundle_name" <<'OSA' >/dev/null 2>&1 || true
on run argv
    set volName to item 1 of argv
    set appBundleName to item 2 of argv
    tell application "Finder"
        tell disk volName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set the bounds of container window to {240, 180, 780, 540}
            set viewOptions to the icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 96
            set background color of viewOptions to {6168, 6168, 6939}
            set position of item appBundleName of container window to {155, 175}
            set position of item "Applications" of container window to {385, 175}
            close
            open
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
OSA
fi

sync
hdiutil detach "$mount_point" -quiet
mount_point=""

rm -f "$output_dmg"
hdiutil convert "$rw_dmg" -format UDZO -imagekey zlib-level=9 -o "$output_dmg" >/dev/null

if [ -n "$sign_identity" ]; then
    codesign --force --timestamp --sign "$sign_identity" "$output_dmg"
    codesign --verify --verbose=2 "$output_dmg"
fi

if [ -n "$notary_profile" ]; then
    submit_for_notarization "$output_dmg" "$notary_profile"
    xcrun stapler staple "$output_dmg"
    xcrun stapler validate "$output_dmg"
    codesign --verify --strict "$output_dmg"
    hdiutil verify "$output_dmg"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$output_dmg"
fi

echo "DMG created: $output_dmg"
