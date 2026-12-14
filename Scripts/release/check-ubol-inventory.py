#!/usr/bin/env python3
"""Verify stock uBOL output evidence without fetching or extracting the archive."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path, PurePosixPath
import re
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
STOCK = ROOT / "Extensions/uBOL-Stock"
LOCK = STOCK / "archive-inventory.json"


def inventory(archive: Path) -> dict:
    recipe = (STOCK / "build-stock.sh").read_text()
    pin = re.search(r'^EXPECTED_SHA256="([0-9a-f]{64})"$', recipe, re.M)
    version = re.search(r'^UPSTREAM_TAG="([^"]+)"$', recipe, re.M)
    archive_hash = sha256(archive.read_bytes()).hexdigest()
    if not pin or not version or archive_hash != pin[1]:
        raise ValueError("Archive does not match the stock build pin.")

    with ZipFile(archive) as bundle:
        members = sorted(info.filename for info in bundle.infolist() if not info.is_dir())
        if len(members) != len(set(members)) or any(
            PurePosixPath(name).is_absolute() or ".." in PurePosixPath(name).parts for name in members
        ):
            raise ValueError("Unexpected archive paths.")
        rules = json.loads(bundle.read("rulesets/ruleset-details.json"))
        manifest = json.loads(bundle.read("manifest.json"))
        names = [rule["id"] for rule in rules]
        resource_ids = [rule["id"] for rule in manifest["declarative_net_request"]["rule_resources"]]
        if len(names) != len(set(names)) or set(names) != set(resource_ids):
            raise ValueError("Ruleset catalogue differs from the Safari manifest.")
        file_tree = sha256()
        for name in members:
            file_tree.update(f"{sha256(bundle.read(name)).hexdigest()}  {name}\n".encode())
        return {
            "release_tag": version[1],
            "archive_sha256": archive_hash,
            "zip_file_count": len(members),
            "sorted_member_sha256_manifest_sha256": file_tree.hexdigest(),
            "safari_manifest_sha256": sha256(bundle.read("manifest.json")).hexdigest(),
            "ruleset_catalogue_sha256": sha256(bundle.read("rulesets/ruleset-details.json")).hexdigest(),
            "ruleset_ids": sorted(names),
            "ruleset_files_by_category": dict(sorted(Counter(
                PurePosixPath(name).parts[1] for name in members
                if name.startswith("rulesets/") and len(PurePosixPath(name).parts) > 2
            ).items())),
        }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("safari_zip", type=Path)
    parser.add_argument("--print-inventory", action="store_true")
    args = parser.parse_args()
    try:
        observed = inventory(args.safari_zip)
        if args.print_inventory:
            print(json.dumps(observed, indent=2))
        elif observed != json.loads(LOCK.read_text()):
            raise ValueError("Archive member or ruleset inventory differs from the committed record.")
        else:
            print(f"PASS pinned Safari archive and {len(observed['ruleset_ids'])} compiled rulesets.")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"uBOL inventory failed: {error}\n")
