#!/usr/bin/env python3
"""Generate an NDK-style stub library source + version script from a bionic *.map.txt.
Usage: stubgen.py map.txt api out.c out.map"""
import re, sys
src, api, out_c, out_map = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
EXCLUDE = {"apex", "systemapi", "llndk", "platform-only", "future", "vndk", "introduced=future"}
ARCHES = {"arm", "arm64", "x86", "x86_64", "riscv64"}
blocks = []  # (name, parent, [(sym, is_var)])
cur = None
for raw in open(src):
    line = raw.rstrip("\n")
    m = re.match(r"^\s*([A-Za-z0-9_]+)\s*\{\s*(#.*)?$", line)
    if m:
        tags = (m.group(2) or "").lstrip("#").split()
        def too_new(t):
            for pre in ("introduced-arm64=", "introduced="):
                if t.startswith(pre):
                    v = t[len(pre):]
                    return not v.isdigit() or int(v) > api
            return False
        a64 = [t for t in tags if t.startswith("introduced-arm64=")]
        check = a64 if a64 else [t for t in tags if t.startswith("introduced=")]
        skip = any(t in EXCLUDE for t in tags) or any(too_new(t) for t in check) \
            or m.group(1).endswith("_PRIVATE") or m.group(1).endswith("_PLATFORM")
        cur = [m.group(1), None, [], skip]
        continue
    m = re.match(r"^\s*\}\s*([A-Za-z0-9_]*)\s*;", line)
    if m and cur:
        cur[1] = m.group(1) or None
        blocks.append(cur)
        cur = None
        continue
    if cur is None:
        continue
    m = re.match(r"^\s*([A-Za-z0-9_.$]+)\s*;\s*(#.*)?$", line)
    if not m:
        continue
    sym = m.group(1)
    tags = (m.group(2) or "").lstrip("#").split()
    arches = [t for t in tags if t in ARCHES]
    if arches and "arm64" not in arches:
        continue
    if any(t in EXCLUDE for t in tags):
        continue
    intro = None
    for t in tags:
        if t.startswith("introduced-arm64="):
            intro = t.split("=", 1)[1]
        elif t.startswith("introduced=") and intro is None:
            intro = t.split("=", 1)[1]
    if intro is not None and (not intro.isdigit() or int(intro) > api):
        continue
    cur[2].append((sym, "var" in tags or "weak" in tags and False))
seen = set()
with open(out_c, "w") as c, open(out_map, "w") as mp:
    c.write("/* generated stub, never executed */\n")
    kept = {b[0] for b in blocks if not b[3]}
    for name, parent, syms, skip in blocks:
        if skip:
            continue
        if parent and parent not in kept:
            parent = None
        mp.write(name + " {\n  global:\n")
        for sym, is_var in syms:
            mp.write(f"    {sym};\n")
            if sym in seen:
                continue
            seen.add(sym)
            if is_var:
                c.write(f"__attribute__((visibility(\"default\"))) char {sym}[8];\n")
            else:
                c.write(f"__attribute__((visibility(\"default\"))) void {sym}(void) {{}}\n")
        if name == blocks[0][0]:
            pass
        mp.write("};\n" if not parent else f"}} {parent};\n")
    mp.write("")
print(f"{len(seen)} symbols")
