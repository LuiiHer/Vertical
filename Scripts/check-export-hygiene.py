#!/usr/bin/env python3
"""Check a curated source tree for obvious sensitive material.

This is a narrow preflight, not a comprehensive security or privacy audit.
Optional VERTICAL_EXPORT_DENYLIST points to a local file of literal private
identifiers (one per line); never copy that file into the export.
"""
import os
import re
import sys
from pathlib import Path

PATTERNS = {
    "private-key": re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"),
    "github-token": re.compile(rb"ghp_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,}"),
    "aws-access-key": re.compile(rb"AKIA[A-Z0-9]{16}"),
    "machine-path": re.compile(rb"/Users/[A-Za-z0-9_-]+/|/private/tmp/[A-Za-z0-9_.-]+/"),
}

def main():
    if len(sys.argv) != 2:
        raise SystemExit("Usage: check-export-hygiene.py <export-directory>")
    root = Path(sys.argv[1]).resolve(strict=True)
    if not root.is_dir():
        raise SystemExit("Expected an export directory.")
    denylist_path = os.environ.get("VERTICAL_EXPORT_DENYLIST")
    literals = []
    if denylist_path:
        private_file = Path(denylist_path).resolve(strict=True)
        if root == private_file or root in private_file.parents:
            raise SystemExit("Private denylist must remain outside the export.")
        literals = [x.strip().lower() for x in private_file.read_bytes().splitlines()
                    if x.strip() and not x.lstrip().startswith(b"#")]
        if not literals:
            raise SystemExit("Private denylist is empty.")
    failures = []
    checked = 0
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root).as_posix()
        if path.is_symlink():
            failures.append((rel, "unexpected symlink"))
            continue
        if path.is_dir():
            continue
        if not path.is_file():
            failures.append((rel, "unexpected file type"))
            continue
        data = path.read_bytes() + b"\n" + os.fsencode(rel)
        checked += 1
        for label, pattern in PATTERNS.items():
            if pattern.search(data):
                failures.append((rel, label))
        if any(literal in data.lower() for literal in literals):
            failures.append((rel, "private identifier"))
    for rel, label in failures:
        print(f"FAIL: {rel}: {label}", file=sys.stderr)
    print(f"[EXPORT_HYGIENE] {checked} files checked; "
          f"private denylist={'enabled' if literals else 'not supplied'}; "
          f"{len(failures)} findings")
    return int(bool(failures))

if __name__ == "__main__":
    sys.exit(main())
