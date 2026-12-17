#!/bin/bash
set -euo pipefail

# Stages and optionally serves a secure local private Sparkle channel over loopback
# (127.0.0.1) without altering the public appcast feed, GitHub Releases, or gh-pages.
# Enforces Developer ID Application code signatures (unless --allow-adhoc-qa is passed),
# monotonic build numbering (default >= 48), and EdDSA verification on archives and XML.

usage() {
    cat <<'EOF'
Usage: private-channel.sh --archives-dir <dir> [options]
  --archives-dir <dir>      Directory containing packaged Sparkle .zip archives (and optional .html notes)
  --channel-dir <dir>       Isolated local staging output directory (default: build/private-channel)
  --port <port>             Loopback HTTP port (default: 8787)
  --min-build <N>           Minimum monotonic CFBundleVersion required (default: 48)
  --ed-key-account <name>   Sparkle Keychain account for EdDSA signing
  --ed-key-file <path>      Disposable EdDSA private key file for isolated QA (never commit!)
  --allow-adhoc-qa          Allow non-Developer-ID QA archives (refused by default)
  --serve                   Serve the staged private channel on 127.0.0.1:<port>
  --dry-run                 Validate arguments and print planned steps without executing
EOF
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

archives_dir=""
channel_dir="$REPO_ROOT/build/private-channel"
port="8787"
min_build="48"
ed_key_account=""
ed_key_file=""
allow_adhoc_qa=0
serve=0
dry_run=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --archives-dir) shift; archives_dir="${1:-}" ;;
        --channel-dir) shift; channel_dir="${1:-}" ;;
        --port) shift; port="${1:-}" ;;
        --min-build) shift; min_build="${1:-}" ;;
        --ed-key-account) shift; ed_key_account="${1:?missing Keychain account}" ;;
        --ed-key-file) shift; ed_key_file="${1:-}" ;;
        --allow-adhoc-qa) allow_adhoc_qa=1 ;;
        --serve) serve=1 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

[ -n "$archives_dir" ] && [ -d "$archives_dir" ] || { echo "Error: valid --archives-dir is required." >&2; exit 2; }
[[ "$port" =~ ^[1-9][0-9]*$ ]] && [ "$port" -le 65535 ] || { echo "Error: invalid --port ($port)." >&2; exit 2; }
[[ "$min_build" =~ ^[1-9][0-9]*$ ]] || { echo "Error: invalid --min-build ($min_build)." >&2; exit 2; }

if [ -n "$ed_key_account" ] && [ -n "$ed_key_file" ]; then
    echo "Error: choose either --ed-key-account or --ed-key-file." >&2
    exit 2
fi
if [ -z "$ed_key_account" ] && [ -z "$ed_key_file" ]; then
    echo "Error: EdDSA signing credentials required (--ed-key-account or --ed-key-file)." >&2
    exit 2
fi
if [ -n "$ed_key_file" ] && [ ! -f "$ed_key_file" ]; then
    echo "Error: --ed-key-file not found at $ed_key_file" >&2
    exit 2
fi

python3 - "$channel_dir" "$REPO_ROOT" <<'PYGUARD'
from pathlib import Path
import sys

channel = Path(sys.argv[1]).resolve()
repo = Path(sys.argv[2]).resolve()
forbidden = (repo / "docs" / "updates").resolve()
if channel == forbidden or forbidden in channel.parents or channel in forbidden.parents:
    raise SystemExit("Error: --channel-dir must never point to docs/updates or alter public feeds.")
PYGUARD

download_prefix="http://127.0.0.1:${port}/"

if [ "$dry_run" -eq 1 ]; then
    echo "[DRY-RUN] Stage private channel from $archives_dir -> $channel_dir (prefix=$download_prefix, min_build=$min_build, allow_adhoc_qa=$allow_adhoc_qa)"
    key_args=()
    [ -n "$ed_key_account" ] && key_args=(--ed-key-account "$ed_key_account")
    [ -n "$ed_key_file" ] && key_args=(--ed-key-file "$ed_key_file")
    bash "$SCRIPT_DIR/prepare-appcast.sh" \
        --archives-dir "$archives_dir" \
        --download-prefix "$download_prefix" \
        --output "$channel_dir/appcast.xml" \
        --allow-local-loopback \
        --sign-appcast \
        "${key_args[@]}" \
        --dry-run
    [ "$serve" -eq 1 ] && echo "[DRY-RUN] python3 -m http.server $port --bind 127.0.0.1 --directory $channel_dir"
    exit 0
fi

shopt -s nullglob
zips=("$archives_dir"/*.zip)
shopt -u nullglob
[ "${#zips[@]}" -gt 0 ] || { echo "Error: no .zip archives found in $archives_dir" >&2; exit 1; }

rm -rf "$channel_dir"
mkdir -p "$channel_dir"

inspect_stage=$(mktemp -d)
cleanup() {
    rm -rf "$inspect_stage"
}
trap cleanup EXIT

for zip_file in "${zips[@]}"; do
    base="$(basename "$zip_file")"
    unpack_dir="$inspect_stage/${base%.zip}"
    mkdir -p "$unpack_dir"
    ditto -x -k "$zip_file" "$unpack_dir"

    app_bundle=""
    for candidate_app in "$unpack_dir"/*.app; do
        if [ -d "$candidate_app" ]; then
            app_bundle="$candidate_app"
            break
        fi
    done
    [ -n "$app_bundle" ] || { echo "Error: $base does not contain an .app bundle." >&2; exit 1; }

    short_ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app_bundle/Contents/Info.plist" 2>/dev/null || true)
    build_num=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app_bundle/Contents/Info.plist" 2>/dev/null || true)
    [[ "$short_ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Error: invalid CFBundleShortVersionString ($short_ver) in $base." >&2; exit 1; }
    [[ "$build_num" =~ ^[1-9][0-9]*$ ]] || { echo "Error: invalid CFBundleVersion ($build_num) in $base." >&2; exit 1; }
    if [ "$build_num" -lt "$min_build" ]; then
        echo "Error: CFBundleVersion $build_num in $base is below required --min-build $min_build." >&2
        exit 1
    fi

    codesign --verify --deep --strict "$app_bundle"
    if [ "$allow_adhoc_qa" -eq 0 ]; then
        sign_info="$(codesign -dvv "$app_bundle" 2>&1)"
        if ! printf '%s\n' "$sign_info" | grep -q "Authority=Developer ID Application:"; then
            echo "Error: $base is not signed with Developer ID Application (use --allow-adhoc-qa only for QA)." >&2
            exit 1
        fi
        if ! printf '%s\n' "$sign_info" | grep -q "flags=0x[0-9a-fA-F]*(runtime)"; then
            echo "Error: $base is missing Hardened Runtime." >&2
            exit 1
        fi
    fi

    cp "$zip_file" "$channel_dir/$base"
    notes_html="${zip_file%.zip}.html"
    if [ -f "$notes_html" ]; then
        cp "$notes_html" "$channel_dir/${base%.zip}.html"
    fi
done

sign_tool=""
for candidate in \
    "$REPO_ROOT/.build/artifacts/sparkle/Sparkle/bin/sign_update" \
    "$REPO_ROOT/.build-isolated/artifacts/sparkle/Sparkle/bin/sign_update"
do
    if [ -x "$candidate" ]; then
        sign_tool="$candidate"
        break
    fi
done
[ -n "$sign_tool" ] || { echo "Error: Sparkle sign_update binary not found." >&2; exit 1; }

key_args=()
[ -n "$ed_key_account" ] && key_args=(--ed-key-account "$ed_key_account")
[ -n "$ed_key_file" ] && key_args=(--ed-key-file "$ed_key_file")

bash "$SCRIPT_DIR/prepare-appcast.sh" \
    --archives-dir "$channel_dir" \
    --download-prefix "$download_prefix" \
    --output "$channel_dir/appcast.xml" \
    --allow-local-loopback \
    --sign-appcast \
    "${key_args[@]}"

sign_verify_args=(--verify)
if [ -n "$ed_key_account" ]; then
    sign_verify_args+=(--account "$ed_key_account")
fi
if [ -n "$ed_key_file" ]; then
    sign_verify_args+=(--ed-key-file "$ed_key_file")
fi

# Verify appcast XML signature and every enclosure signature (+ negative 1-byte tamper check).
"$sign_tool" "${sign_verify_args[@]}" "$channel_dir/appcast.xml"

python3 - "$channel_dir" "$sign_tool" "${ed_key_account:-}" "${ed_key_file:-}" <<'PYVERIFY'
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

channel = Path(sys.argv[1])
sign_tool = sys.argv[2]
account = sys.argv[3]
key_file = sys.argv[4]
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}

tree = ET.parse(channel / "appcast.xml")
enclosures = tree.findall(".//enclosure")
if not enclosures:
    raise SystemExit("Error: generated private appcast has no enclosure items.")

auth_args = ["--account", account] if account else ["--ed-key-file", key_file]

for enc in enclosures:
    url = enc.attrib.get("url", "")
    sig = enc.attrib.get(f"{{{ns['sparkle']}}}edSignature", "")
    filename = url.rsplit("/", 1)[-1]
    archive = channel / filename
    if not archive.is_file() or not sig:
        raise SystemExit(f"Error: missing archive or EdDSA signature for {url}")
    subprocess.run([sign_tool, "--verify", *auth_args, str(archive), sig], check=True)
    with tempfile.NamedTemporaryFile(dir=str(channel), delete=True) as tampered:
        data = bytearray(archive.read_bytes())
        data[0] ^= 0x01
        tampered.write(data)
        tampered.flush()
        bad = subprocess.run([sign_tool, "--verify", *auth_args, tampered.name, sig], capture_output=True)
        if bad.returncode == 0:
            raise SystemExit(f"Error: tampered archive unexpectedly passed EdDSA verification for {filename}")

print(f"[PRIVATE_CHANNEL] Verified {len(enclosures)} enclosure(s), signed appcast.xml, and tamper rejection.")
PYVERIFY

echo "Private channel ready: ${download_prefix}appcast.xml"
if [ "$serve" -eq 1 ]; then
    exec python3 -m http.server "$port" --bind 127.0.0.1 --directory "$channel_dir"
fi
