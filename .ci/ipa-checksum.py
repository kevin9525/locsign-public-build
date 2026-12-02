#!/usr/bin/env python3
"""Write a SHA-256 check file with the version of the packaged app."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import tempfile
import zipfile


def version_field(info, key):
    value = info.get(key)
    if not isinstance(value, str) or not value.strip() or not value.isprintable():
        raise ValueError(f"Missing or invalid {key}")
    return value


def write_checksum(ipa: Path) -> Path:
    with ipa.open("rb") as source:
        with zipfile.ZipFile(source) as archive:
            plists = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.count("/") == 2
                and name.endswith(".app/Info.plist")
            ]
            if len(plists) != 1:
                raise ValueError("Expected exactly one top-level app Info.plist")
            info = plistlib.loads(archive.read(plists[0]))
        if not isinstance(info, dict):
            raise ValueError("Expected a dictionary in the app Info.plist")
        version = version_field(info, "CFBundleShortVersionString")
        build = version_field(info, "CFBundleVersion")
        source.seek(0)
        digest = hashlib.sha256()
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)

    filename = ipa.name
    if any(ch in filename for ch in "\\\r\n"):
        raise ValueError("A portable checksum filename cannot contain backslashes or line breaks")
    output = ipa.with_name(filename + ".sha256")
    fd, temporary = tempfile.mkstemp(dir=ipa.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as dest:
            dest.write(f"# Version {version} ({build})\n{digest.hexdigest()} *{filename}\n")
        os.replace(temporary, output)
    finally:
        Path(temporary).unlink(missing_ok=True)
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    args = parser.parse_args()
    try:
        print(write_checksum(args.ipa))
    except (OSError, ValueError, zipfile.BadZipFile, plistlib.InvalidFileException) as exc:
        parser.exit(1, f"IPA checksum failed: {exc}\n")
