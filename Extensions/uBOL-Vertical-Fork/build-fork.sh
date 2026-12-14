#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UPSTREAM_TAG="2026.1127.1828"
UPSTREAM_ZIP="uBOLite_${UPSTREAM_TAG}.safari.zip"
EXPECTED_SHA256="d5d316ca151789b696d3f6ffcedceefa48ee0c60d037c85bab6ed421a9abefa6"
OUT_DIR="${1:-${VERTICAL_UBOL_FORK_DIR:-${TMPDIR:-/tmp}/ubol-fork-build}}"
CACHE_ZIP="${VERTICAL_UBOL_CACHE_DIR:-${TMPDIR:-/tmp}/ubol-upstream}/${UPSTREAM_ZIP}"

if [ ! -f "$CACHE_ZIP" ]; then
    mkdir -p "$(dirname "$CACHE_ZIP")"
    curl -sL "https://github.com/uBlockOrigin/uBOL-home/releases/download/${UPSTREAM_TAG}/${UPSTREAM_ZIP}" -o "$CACHE_ZIP"
fi

ACTUAL_SHA256="$(shasum -a 256 "$CACHE_ZIP" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
    echo "SHA-256 mismatch: expected $EXPECTED_SHA256, got $ACTUAL_SHA256" >&2
    exit 1
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
unzip -q "$CACHE_ZIP" -d "$OUT_DIR"

cp "$SCRIPT_DIR/NOTICE.md" "$OUT_DIR/NOTICE.md"
cp "$SCRIPT_DIR/rulesets/vertical-popunder-guard.json" "$OUT_DIR/rulesets/vertical-popunder-guard.json"
cp "$SCRIPT_DIR/js/vertical-cosmetic-shield.js" "$OUT_DIR/js/vertical-cosmetic-shield.js"

python3 - "$OUT_DIR/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    m = json.load(f)
m["name"] = "uBlock Origin Lite (Vertical Fork)"
dnr = m.setdefault("declarative_net_request", {})
resources = dnr.setdefault("rule_resources", [])
if not any(r.get("id") == "vertical-popunder-guard" for r in resources):
    resources.insert(0, {
        "id": "vertical-popunder-guard",
        "enabled": True,
        "path": "/rulesets/vertical-popunder-guard.json"
    })
cs = m.setdefault("content_scripts", [])
cs.append({
    "matches": ["http://*/*", "https://*/*"],
    "js": ["/js/vertical-cosmetic-shield.js"],
    "run_at": "document_start",
    "all_frames": False
})
with open(path, "w", encoding="utf-8") as f:
    json.dump(m, f, indent=2)
PY

echo "Built uBOL Vertical Fork at $OUT_DIR (upstream $UPSTREAM_TAG, sha256=$ACTUAL_SHA256)"
