#!/bin/bash
set -euo pipefail

UPSTREAM_TAG="2026.1127.1828"
UPSTREAM_ZIP="uBOLite_${UPSTREAM_TAG}.safari.zip"
EXPECTED_SHA256="d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6"
FROM_ZIP="${VERTICAL_UBOL_STOCK_ZIP:-}"
OUT_DIR=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --from-zip)
            shift
            FROM_ZIP="${1:-}"
            [ -n "$FROM_ZIP" ] || { echo "Missing path for --from-zip" >&2; exit 2; }
            ;;
        *)
            if [ -z "$OUT_DIR" ]; then
                OUT_DIR="$1"
            else
                echo "Usage: $0 [--from-zip <safari.zip>] [<out-dir>]" >&2
                exit 2
            fi
            ;;
    esac
    shift
done

OUT_DIR="${OUT_DIR:-${VERTICAL_UBOL_STOCK_DIR:-${TMPDIR:-/tmp}/ubol-stock-build}}"
CACHE_ZIP="${FROM_ZIP:-${VERTICAL_UBOL_CACHE_DIR:-${TMPDIR:-/tmp}/ubol-upstream}/${UPSTREAM_ZIP}}"

if [ -n "$FROM_ZIP" ] && [ ! -f "$CACHE_ZIP" ]; then
    echo "Provided uBOL archive not found: $CACHE_ZIP" >&2
    exit 1
fi

if [ ! -f "$CACHE_ZIP" ]; then
    mkdir -p "$(dirname "$CACHE_ZIP")"
    curl -fsSL "https://github.com/uBlockOrigin/uBOL-home/releases/download/${UPSTREAM_TAG}/${UPSTREAM_ZIP}" -o "$CACHE_ZIP"
fi

ACTUAL_SHA256="$(shasum -a 256 "$CACHE_ZIP" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
    echo "SHA-256 mismatch: expected $EXPECTED_SHA256, got $ACTUAL_SHA256" >&2
    exit 1
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
unzip -q "$CACHE_ZIP" -d "$OUT_DIR"

echo "Staged unmodified upstream uBOL at $OUT_DIR (upstream $UPSTREAM_TAG, sha256=$ACTUAL_SHA256)"
