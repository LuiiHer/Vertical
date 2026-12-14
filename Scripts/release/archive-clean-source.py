#!/usr/bin/env python3
"""Write a deterministic source tar containing only audited bytes and portable modes."""
import argparse
import hashlib
import io
from pathlib import Path
import re
import tarfile


def archive(root: Path, output: Path) -> None:
    root = root.resolve(strict=True)
    output = output.resolve()
    if output == root or root in output.parents:
        raise ValueError("Archive must be outside the export tree.")

    manifest = root / "MANIFEST.sha256"
    if manifest.is_symlink() or not manifest.is_file():
        raise ValueError("Expected a regular source manifest.")
    manifest_bytes = manifest.read_bytes()
    entries = {}
    for line in manifest_bytes.decode("utf-8").splitlines():
        match = re.fullmatch(r"([a-f0-9]{64})  ([A-Za-z0-9_./-]+)", line)
        if not match:
            raise ValueError("Invalid source manifest entry.")
        digest, name = match.groups()
        if (name.startswith("/") or any(part in {"", ".", ".."} for part in name.split("/"))
                or name == manifest.name or name in entries):
            raise ValueError("Unsafe or duplicate source manifest entry.")
        entries[name] = digest

    files = set()
    for path in root.rglob("*"):
        if path.is_symlink() or (not path.is_file() and not path.is_dir()):
            raise ValueError("Unexpected source export file type.")
        if path.is_file():
            files.add(path.relative_to(root).as_posix())
    if files != set(entries) | {manifest.name}:
        raise ValueError("Source manifest does not cover the export exactly.")

    with output.open("xb") as handle:
        try:
            with tarfile.open(fileobj=handle, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                for name in sorted(files):
                    path = root / name
                    data = manifest_bytes if name == manifest.name else path.read_bytes()
                    if name != manifest.name and hashlib.sha256(data).hexdigest() != entries[name]:
                        raise ValueError("Source manifest hash mismatch.")
                    member = tarfile.TarInfo(name)
                    member.size = len(data)
                    member.mode = 0o755 if path.stat().st_mode & 0o111 else 0o644
                    tar.addfile(member, io.BytesIO(data))
        except BaseException:
            output.unlink()
            raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    try:
        archive(args.export, args.archive)
    except (OSError, ValueError, tarfile.TarError) as error:
        parser.exit(1, f"Archive failed: {error}\n")
