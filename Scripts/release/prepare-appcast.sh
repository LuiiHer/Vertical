#!/bin/bash
set -euo pipefail

# Generates an HTTPS Sparkle appcast.xml from signed release archives using Sparkle's
# bundled `generate_appcast` tool. Use --dry-run to inspect the invocation.
# Private EdDSA keys are NEVER stored in the repository or printed to logs.

usage() {
    cat <<'EOF'
Usage: prepare-appcast.sh --archives-dir <dir> --download-prefix <https://...> [options]
  --archives-dir <dir>      Directory containing signed Sparkle .zip/.dmg releases and .html notes
  --download-prefix <url>   HTTPS base URL prefix for enclosures (e.g. https://github.com/<owner>/<repo>/releases/download/v0.1.0/)
  --output <path>           Output appcast XML path (default: <archives-dir>/appcast.xml)
  --ed-key-account <name>   Sparkle Keychain account for release signing
  --ed-key-file <path>      Optional EdDSA private key file path for isolated test fixtures only (never commit!)
  --dry-run                 Validate inputs and print exact generate_appcast command
EOF
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

archives_dir=""
download_prefix=""
output_xml=""
ed_key_file=""
ed_key_account=""
dry_run=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --archives-dir) shift; archives_dir="${1:-}" ;;
        --download-prefix) shift; download_prefix="${1:-}" ;;
        --output) shift; output_xml="${1:-}" ;;
        --ed-key-account) shift; ed_key_account="${1:?missing Keychain account}" ;;
        --ed-key-file) shift; ed_key_file="${1:-}" ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

[ -n "$archives_dir" ] && [ -d "$archives_dir" ] || { echo "Error: valid --archives-dir is required." >&2; exit 2; }
[ -n "$download_prefix" ] || { echo "Error: --download-prefix is required." >&2; exit 2; }
python3 - "$download_prefix" <<'PYURL'
import sys
from urllib.parse import urlsplit

try:
    url = urlsplit(sys.argv[1])
    valid = (url.scheme == "https" and url.hostname and url.port != 0
             and url.username is None and url.password is None
             and not url.query and not url.fragment
             and not any(c.isspace() or ord(c) < 32 for c in sys.argv[1]))
except ValueError:
    valid = False
if not valid:
    sys.exit("Error: --download-prefix must be an HTTPS base URL without credentials, query or fragment.")
PYURL
[ -n "$output_xml" ] || output_xml="$archives_dir/appcast.xml"

if [ -n "$ed_key_account" ] && [ -n "$ed_key_file" ]; then
    echo "Error: choose either a Keychain account or a fixture key file." >&2
    exit 2
fi
gen_tool=""
for candidate in \
    "$REPO_ROOT/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    "$REPO_ROOT/.build-isolated/artifacts/sparkle/Sparkle/bin/generate_appcast"
do
    if [ -x "$candidate" ]; then
        gen_tool="$candidate"
        break
    fi
done
[ -n "$gen_tool" ] || { echo "Error: Sparkle generate_appcast binary not found (run swift package resolve first)." >&2; exit 1; }

args=(--download-url-prefix "$download_prefix" -o "$output_xml")
if [ -n "$ed_key_account" ]; then
    args+=(--account "$ed_key_account")
fi
if [ -n "$ed_key_file" ]; then
    args+=(--ed-key-file "$ed_key_file")
fi
args+=("$archives_dir")

if [ "$dry_run" -eq 1 ]; then
    printf '[DRY-RUN] %q' "$gen_tool"
    printf ' %q' "${args[@]}"
    printf '\n'
    exit 0
fi

"$gen_tool" "${args[@]}"
echo "Appcast generated: $output_xml"
