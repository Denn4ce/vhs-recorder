#!/usr/bin/env python3
"""Move a VHS library to another drive: copy, verify, and only then remove the local file.

Usage: python3 move.py LIBRARY DESTINATION
"""
import hashlib
import shutil
import sys
from pathlib import Path


class MoveError(Exception):
    pass


def digest(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def move_library(library, destination):
    """Move clips, recordings and lists. Returns the number of files moved."""
    library, destination = Path(library).resolve(), Path(destination).resolve()
    if not destination.is_dir():
        raise MoveError(f"{destination} is not available; files stay in {library}")
    if destination == library or library in destination.parents or destination in library.parents:
        raise MoveError("The library and the drive folder must not contain each other")

    moved = 0
    for source in sorted(p for p in library.rglob("*") if p.suffix in (".mp4", ".mov", ".csv")):
        if source.name.startswith("."):
            continue
        wanted = destination / source.relative_to(library)
        wanted.parent.mkdir(parents=True, exist_ok=True)
        target, n, checksum = wanted, 1, digest(source)
        while target.exists() and digest(target) != checksum:
            n += 1
            target = wanted.with_name(f"{wanted.stem}_{n}{wanted.suffix}")
        if not target.exists():
            part = target.with_name(target.name + ".part")
            shutil.copy2(source, part)
            if digest(part) != checksum:
                part.unlink()
                raise MoveError(f"Copy of {source.name} did not match; the local file is kept")
            part.rename(target)
        source.unlink()
        moved += 1
    return moved


if __name__ == "__main__":
    try:
        print(f"Moved {move_library(*sys.argv[1:3])} files to {sys.argv[2]}")
    except (MoveError, OSError) as error:
        sys.exit(str(error))
