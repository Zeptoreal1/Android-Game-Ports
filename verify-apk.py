#!/usr/bin/env python3
"""Check an APK against the SHA-256 published for a release. No dependencies."""
import argparse
import hashlib
import re
import zipfile
from pathlib import Path

BUILDS = {
    "impostor-v4-touch-fix2": "1ad4e539656f7d9359bd85679426cca7de50e6af02eaa8c6d53bd6f80139bb3a",
    "impostor-v4-test1": "98923ceea307de42dbf5f452db975a11ba3c4ec49b1835a3197a8cd6a8fabdc5",
    "qt-rewired-2.1.0": "e9d6b315bc7fd4cd7c5a5659809a9e4c959f044eec7eb7a3c63417a163a04cb3",
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    known = parser.add_mutually_exclusive_group(required=True)
    known.add_argument("--build", choices=BUILDS)
    known.add_argument("--sha256", help="Expected digest from the matching GitHub asset")
    args = parser.parse_args()
    expected = BUILDS[args.build] if args.build else args.sha256.lower()
    if not re.fullmatch(r"[0-9a-f]{64}", expected):
        parser.error("Expected SHA-256 must be 64 hexadecimal characters")
    sha = hashlib.sha256()
    try:
        with args.apk.open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                sha.update(block)
        got = sha.hexdigest()
        if got != expected:
            parser.exit(1, f"SHA-256 mismatch\nExpected: {expected}\nActual:   {got}\n")
        with zipfile.ZipFile(args.apk) as apk:
            names = apk.namelist()
            if "AndroidManifest.xml" not in names or not any(
                n.startswith("lib/arm64-v8a/") and n.endswith(".so") for n in names
            ):
                parser.exit(1, "Missing Android manifest or ARM64 native code\n")
    except (OSError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Cannot read APK: {error}\n")
    print(f"Verified: {args.apk.name}\nSHA-256: {got}")

if __name__ == "__main__":
    main()
