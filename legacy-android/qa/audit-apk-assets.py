#!/usr/bin/env python3
"""Verify the original Legacy Android startup assets are loadable by Lime."""
import argparse
import json
import posixpath
import subprocess
from pathlib import Path
from zipfile import ZipFile, ZIP_STORED

REQUIRED = {
    "assets/images/menu/common/starBG.png": "IMAGE",
    "assets/images/menu/common/starFG.png": "IMAGE",
    "assets/images/menu/main/redmenu.png": "IMAGE",
    "assets/images/menu/main/redmenu.xml": "TEXT",
    "assets/images/menu/main/greenmenu.png": "IMAGE",
    "assets/images/menu/main/greenmenu.xml": "TEXT",
    "assets/videos/intro.mp4": "BINARY",
}
def decode_manifest(raw):
    data = json.loads(raw)
    if isinstance(data.get("assets"), str) and data.get("version", 0) <= 2:
        tool = Path(__file__).resolve().parent
        try:
            process = subprocess.run(["haxe", "-cp", str(tool), "--run", "DecodeLimeManifest"],
                                     input=raw, capture_output=True, check=True, timeout=20)
        except (OSError, subprocess.SubprocessError) as e:
            raise ValueError(f"could not decode native Lime v2 manifest: {e}") from e
        data = json.loads(process.stdout)
    if not isinstance(data.get("assets"), list):
        raise ValueError("asset manifest has no readable entries")
    return data

MANIFEST = "assets/manifest/default.json"

def audit(apk):
    errors = []
    with ZipFile(apk) as z:
        members = z.namelist()
        by_name = {x.filename: x for x in z.infolist()}
        try:
            manifest = decode_manifest(z.read(MANIFEST))
        except (KeyError, ValueError) as e:
            return [f"cannot load {MANIFEST}: {e}"]
        root = manifest.get("rootPath") or ""
        paths = {}
        for entry in manifest["assets"]:
            if entry["id"] in paths and entry["id"] in REQUIRED:
                errors.append(f"duplicate manifest ID: {entry['id']}")
            paths[entry["id"]] = entry
        for key, kind in REQUIRED.items():
            entry = paths.get(key)
            if not entry:
                errors.append(f"missing Lime ID: {key}")
                continue
            if entry.get("type", "").upper() not in ({"TEXT", "BINARY"} if kind == "TEXT" else {kind}):
                errors.append(f"{key}: expected type {kind}, got {entry.get('type')}")
            relative = entry.get("path")
            if not isinstance(relative, str):
                errors.append(f"{key}: no asset path in manifest")
                continue
            arc = posixpath.normpath(posixpath.join("assets/manifest", root, relative))
            if not arc.startswith("assets/") or arc != "assets/" + key:
                errors.append(f"{key}: manifest resolves to {arc}, expected assets/{key}")
            info = by_name.get(arc)
            if info is None or info.file_size == 0 or members.count(arc) != 1:
                errors.append(f"{key}: missing, empty, or duplicate ZIP payload {arc}")
                continue
            if key.endswith(".mp4") and info.compress_type != ZIP_STORED:
                errors.append(f"{key}: compressed; cannot use Android AssetManager.openFd")
            if kind == "IMAGE":
                with z.open(info) as data:
                    header = data.read(24)
                if header[:8] != b"\x89PNG\r\n\x1a\n" or len(header) != 24 or not all(int.from_bytes(header[i:i+4], "big") > 16 for i in (16, 20)):
                    errors.append(f"{key}: invalid PNG or 16px placeholder")
    return errors

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path)
    args = parser.parse_args()
    failures = audit(args.apk)
    if failures:
        parser.exit(1, "\n".join(failures) + "\n")
    print("Legacy startup asset manifest and APK payload passed.")
