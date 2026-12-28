#!/usr/bin/env python3
"""Stage license-verified filter lists from Extensions/uBOL-Redistributable into ShieldLists."""

from hashlib import sha256
from pathlib import Path
import sys
import tarfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "Extensions/uBOL-Redistributable/mv3-data-safari.tar.gz"
EXPECTED_ARCHIVE_SHA256 = "c75f3b48e4bfb8b4555113171043a0e3c07038c99b1baf033b66468d032284c0"
APPROVED_MEMBERS = (
    ("safari/ublock-filters", "ublock-filters.txt.zlib"),
    ("safari/easylist", "easylist.txt.zlib"),
    ("safari/easyprivacy", "easyprivacy.txt.zlib"),
    ("safari/block-lan", "block-lan.txt.zlib"),
)


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: prepare-shield-lists.py <output-dir>", file=sys.stderr)
        return 2
    out_dir = Path(sys.argv[1])
    if not ARCHIVE.is_file():
        print(f"[SHIELD_LISTS] Missing archive {ARCHIVE}; skipping ShieldLists staging.", file=sys.stderr)
        return 0

    digest = sha256(ARCHIVE.read_bytes()).hexdigest()
    if digest != EXPECTED_ARCHIVE_SHA256:
        print(
            f"Error: {ARCHIVE} SHA-256 mismatch: expected {EXPECTED_ARCHIVE_SHA256}, got {digest}",
            file=sys.stderr,
        )
        return 1

    out_dir.mkdir(parents=True, exist_ok=True)
    with tarfile.open(ARCHIVE, "r:gz") as tf:
        for member_name, out_name in APPROVED_MEMBERS:
            member = tf.getmember(member_name)
            raw = tf.extractfile(member).read()
            compressor = zlib.compressobj(level=9, wbits=-zlib.MAX_WBITS)
            compressed = compressor.compress(raw) + compressor.flush()
            (out_dir / out_name).write_bytes(compressed)
    print(f"[SHIELD_LISTS] Staged {len(APPROVED_MEMBERS)} license-verified filter lists into {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
