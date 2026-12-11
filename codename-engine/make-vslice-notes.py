#!/usr/bin/env python3
"""Replaces Codename Engine's default note skin with the V-Slice arrows.

Downloads FNF V-Slice's own note art (notes, receptors and hold trails) from
FunkinCrew/Funkin.assets at a pinned commit, checks every file's SHA-256, and
packs it into one Sparrow atlas under Codename's animation names:

  purple0 / blue0 / green0 / red0          <- noteLeft / noteDown / noteUp / noteRight
  arrowLEFT ... arrowRIGHT                 <- staticLeft ... (trimmed to the arrow)
  left press / left confirm, ...           <- pressLeft / confirmLeft, ...
  purple hold piece / purple hold end, ... <- NOTE_hold_assets body and end columns

Usage: make-vslice-notes.py <engine checkout> <download cache folder>
"""
import hashlib
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image

engine, cache = Path(sys.argv[1]), Path(sys.argv[2])
COMMIT = "724eba9de9e76761d9cefd52169926bc51c760a5"
BASE = f"https://raw.githubusercontent.com/FunkinCrew/Funkin.assets/{COMMIT}/shared/images/"
FILES = {
    "notes.png": "a7dbb7cef6c5c67c8a4e3603f7e45ac65fc2341cf4551cbed640ac472477bde4",
    "notes.xml": "5f5b89aca985b35b2936d6f400a81d62e97ac2ff80ddf0e518c245af16ff415c",
    "noteStrumline.png": "4078d91008dc503015fb2d34242cd6d540139c92456ec53d401e239099325bb2",
    "noteStrumline.xml": "f189409abd23d233d927427e4b4aec1883b95b0037532a769ea4d332b69b4c17",
    "NOTE_hold_assets.png": "c9890e2fd1ef8f05a25570cd71fbe1294c044f819086e6521345544180e3be96",
}

cache.mkdir(parents=True, exist_ok=True)
for name, digest in FILES.items():
    path = cache / name
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        with urllib.request.urlopen(BASE + name, timeout=60) as r:
            path.write_bytes(r.read())
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != digest:
        sys.exit(f"{name}: SHA-256 {actual} does not match the pinned {digest}")


def frames(sheet):
    """name -> list of (image, frameX, frameY, frameW, frameH) in frame order."""
    img = Image.open(cache / f"{sheet}.png").convert("RGBA")
    out = {}
    for st in ET.parse(cache / f"{sheet}.xml").getroot():
        a = st.attrib
        x, y, w, h = (int(a[k]) for k in ("x", "y", "width", "height"))
        fx, fy = -int(a.get("frameX", 0)), -int(a.get("frameY", 0))
        fw, fh = int(a.get("frameWidth", w)), int(a.get("frameHeight", h))
        out.setdefault(re.sub(r"\d+$", "", a["name"]), []).append((img.crop((x, y, x + w, y + h)), fx, fy, fw, fh))
    return out


notes, strums = frames("notes"), frames("noteStrumline")
hold = Image.open(cache / "NOTE_hold_assets.png").convert("RGBA")

DIRS = [("Left", "LEFT", "left", "purple"), ("Down", "DOWN", "down", "blue"),
        ("Up", "UP", "up", "green"), ("Right", "RIGHT", "right", "red")]
entries = []  # (codename name, image, frameX, frameY, frameW, frameH)

# Receptors first: Codename sizes the strum hitbox from the atlas' first frame.
for v, upper, lower, color in DIRS:
    img, *_ = strums[f"static{v}"][0]
    entries.append((f"arrow{upper}0000", img, 0, 0, img.width, img.height))
for v, upper, lower, color in DIRS:
    for i, f in enumerate(strums[f"press{v}"]):
        entries.append((f"{lower} press{i:04d}", *f))
    for i, f in enumerate(strums[f"confirm{v}"]):
        entries.append((f"{lower} confirm{i:04d}", *f))
for d, (v, upper, lower, color) in enumerate(DIRS):
    img, *_ = notes[f"note{v}"][0]
    entries.append((f"{color}0000", img, 0, 0, img.width, img.height))
    body = hold.crop((d * 104, 0, d * 104 + 52, hold.height))
    end = hold.crop((d * 104 + 52, 0, d * 104 + 104, hold.height))
    end = end.crop((0, 0, 52, end.getbbox()[3]))
    entries.append((f"{color} hold piece0000", body, 0, 0, body.width, body.height))
    entries.append((f"{color} hold end0000", end, 0, 0, end.width, end.height))

# Simple shelf packing with 2 px padding.
width, pad = 2048, 2
x = y = row_h = 0
placed = []
for name, img, fx, fy, fw, fh in entries:
    if x + img.width > width:
        x, y, row_h = 0, y + row_h + pad, 0
    placed.append((name, img, x, y, fx, fy, fw, fh))
    x += img.width + pad
    row_h = max(row_h, img.height)
atlas = Image.new("RGBA", (width, y + row_h), (0, 0, 0, 0))
root = ET.Element("TextureAtlas", imagePath="default.png")
for name, img, px, py, fx, fy, fw, fh in placed:
    atlas.paste(img, (px, py))
    ET.SubElement(root, "SubTexture", name=name, x=str(px), y=str(py), width=str(img.width), height=str(img.height),
                  frameX=str(-fx), frameY=str(-fy), frameWidth=str(fw), frameHeight=str(fh))

out = engine / "assets/images/game/notes"
atlas.save(out / "default.png", optimize=True)
ET.ElementTree(root).write(out / "default.xml", encoding="utf-8", xml_declaration=True)
print(f"V-Slice note skin: {len(placed)} frames, atlas {atlas.width}x{atlas.height} -> {out}/default.png")
