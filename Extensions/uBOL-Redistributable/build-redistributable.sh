#!/bin/bash
set -euo pipefail

# Build a GPL-3.0-compatible, redistributable uBlock Origin Lite Safari WebExtension
# from pinned upstream source (gorhill/uBlock e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9)
# using only the 42 license-verified rulesets in rulesets-gpl3.json.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UPSTREAM_REPO="https://github.com/gorhill/uBlock.git"
UPSTREAM_COMMIT="e159d57496ebacd6cfa3a30e6e8d618ee2dcb6a9"
TAGNAME="2026.1127.1828"
OUT_DIR=""
UBLOCK_DIR="${VERTICAL_UBOL_SOURCE_DIR:-}"
CACHE_DIR="${VERTICAL_UBOL_MV3_DATA_DIR:-}"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --ublock-dir)
            shift
            UBLOCK_DIR="${1:-}"
            [ -n "$UBLOCK_DIR" ] || { echo "Missing path for --ublock-dir" >&2; exit 2; }
            ;;
        --cache-dir)
            shift
            CACHE_DIR="${1:-}"
            [ -n "$CACHE_DIR" ] || { echo "Missing path for --cache-dir" >&2; exit 2; }
            ;;
        *)
            if [ -z "$OUT_DIR" ]; then
                OUT_DIR="$1"
            else
                echo "Usage: $0 [--ublock-dir <dir>] [--cache-dir <mv3-data-dir>] <out-dir>" >&2
                exit 2
            fi
            ;;
    esac
    shift
done

OUT_DIR="${OUT_DIR:-${TMPDIR:-/tmp}/ubol-redistributable-build}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ubol-redist-work.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

if [ -n "$UBLOCK_DIR" ]; then
    cp -R "$UBLOCK_DIR" "$WORK_DIR/uBlock"
else
    mkdir -p "$WORK_DIR/uBlock"
    git -C "$WORK_DIR/uBlock" init -q
    git -C "$WORK_DIR/uBlock" remote add origin "$UPSTREAM_REPO"
    git -C "$WORK_DIR/uBlock" fetch --depth 1 origin "$UPSTREAM_COMMIT"
    git -C "$WORK_DIR/uBlock" checkout -q FETCH_HEAD
    git -C "$WORK_DIR/uBlock" submodule update --init --depth 1
fi

cp "$SCRIPT_DIR/rulesets-gpl3.json" "$WORK_DIR/uBlock/platform/mv3/rulesets.json"
ARCHIVED_INPUTS="$SCRIPT_DIR/mv3-data-safari.tar.gz"
ARCHIVED_INPUTS_SHA256="c75f3b48e4bfb8b4555113171043a0e3c07038c99b1baf033b66468d032284c0"
if [ -n "$CACHE_DIR" ] && [ -d "$CACHE_DIR" ]; then
    mkdir -p "$WORK_DIR/uBlock/dist/build"
    cp -R "$CACHE_DIR" "$WORK_DIR/uBlock/dist/build/mv3-data"
elif [ -f "$ARCHIVED_INPUTS" ]; then
    ACTUAL_INPUTS_SHA256="$(shasum -a 256 "$ARCHIVED_INPUTS" | awk '{print $1}')"
    if [ "$ACTUAL_INPUTS_SHA256" != "$ARCHIVED_INPUTS_SHA256" ]; then
        echo "Archived filter inputs SHA-256 mismatch: expected $ARCHIVED_INPUTS_SHA256, got $ACTUAL_INPUTS_SHA256" >&2
        exit 1
    fi
    mkdir -p "$WORK_DIR/uBlock/dist/build/mv3-data"
    tar -xzf "$ARCHIVED_INPUTS" -C "$WORK_DIR/uBlock/dist/build/mv3-data"
fi

(
    cd "$WORK_DIR/uBlock"
    bash tools/make-mv3.sh safari "$TAGNAME"
)

python3 - "$WORK_DIR/uBlock/dist/build/uBOLite.safari/rulesets/ruleset-details.json" "$SCRIPT_DIR/rulesets-gpl3.json" <<'PYVERIFY'
import json, sys
from pathlib import Path

built = {d["id"] for d in json.loads(Path(sys.argv[1]).read_text())}
allowed = {d["id"] for d in json.loads(Path(sys.argv[2]).read_text())}
extra = built - allowed
if extra or built != allowed:
    raise SystemExit(f"Ruleset mismatch: extra={sorted(extra)} missing={sorted(allowed - built)}")
print(f"Verified GPL-3.0-clean uBOLite Safari build with {len(built)} approved rulesets.")
PYVERIFY

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
cp -R "$WORK_DIR/uBlock/dist/build/uBOLite.safari"/. "$OUT_DIR"/
echo "Staged redistributable GPL-3.0 uBOL at $OUT_DIR (uBlock $UPSTREAM_COMMIT, 42 rulesets)"
