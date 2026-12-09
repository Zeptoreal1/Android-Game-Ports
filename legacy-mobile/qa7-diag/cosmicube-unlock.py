#!/usr/bin/env python3
"""Stage stock-preserving Cosmicube unlocks for the side-by-side Android QA build."""
import argparse
import hashlib
from pathlib import Path

NODE = "source/funkin/objects/menu/CosmicubeNode.hx"
LOCKER = "source/funkin/states/substates/CosmeticsSubstate.hx"
PINS = {NODE: "07c7bda00a60fa83d7312d16e845d1befbbbca3c",
        LOCKER: "970c7363082b71615a663d5324a78d1d3ff3e5c6"}
FLAG = "#if (android && LEGACY_UNLOCKED_QA)"

def git_blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode("ascii") + b"\0" + data).hexdigest()

def once(text, before, after):
    if text.count(before) != 1:
        raise ValueError("Cosmicube unlock source anchor drifted")
    return text.replace(before, after, 1)

def transform(files):
    if set(files) != set(PINS) or any(git_blob(files[k]) != v for k, v in PINS.items()):
        raise ValueError("Cosmicube unlock source identity mismatch")
    node = files[NODE].decode("utf-8")
    stock = "\t\t\tunlocked = ClientPrefs.cosmicubeUnlocks.contains(id);"
    node = once(node, stock, "\t\t\t" + FLAG + "\n\t\t\tunlocked = true;\n\t\t\t#else\n"
                + stock + "\n\t\t\t#end")
    head = "public function requirementIsComplete():Bool\n\t{\n"
    node = once(node, head, head + "\t\t" + FLAG + "\n\t\treturn true;\n\t\t#else\n")
    tail = "\t\t}\n\t}\n\t\n\tfunction parseCompletionPercent"
    node = once(node, tail, "\t\t}\n\t\t#end\n\t}\n\t\n\tfunction parseCompletionPercent")
    locker = files[LOCKER].decode("utf-8")
    anchor = "\t\tfor (itemID in ClientPrefs.cosmicubeUnlocks)\n\t\t{\n\t\t\tvar itemType = itemTypes.get(itemID);"
    locker = once(locker, anchor, "\t\t" + FLAG + "\n"
                  "\t\tvar qaOwnedIds:Array<String> = [for (itemID in itemTypes.keys()) itemID];\n"
                  "\t\tqaOwnedIds.sort(function(a, b) return Reflect.compare(a, b));\n"
                  "\t\tfor (itemID in qaOwnedIds)\n"
                  "\t\t#else\n"
                  "\t\tfor (itemID in ClientPrefs.cosmicubeUnlocks)\n"
                  "\t\t#end\n"
                  "\t\t{\n\t\t\tvar itemType = itemTypes.get(itemID);")
    return {NODE: node.encode("utf-8"), LOCKER: locker.encode("utf-8")}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="isolated c5455d2 Legacy engine checkout")
    parser.add_argument("--check", action="store_true", help="validate inputs without writing")
    args = parser.parse_args()
    inputs = {path: (args.source / path).read_bytes() for path in PINS}
    outputs = transform(inputs)
    if not args.check:
        for path, data in outputs.items():
            (args.source / path).write_bytes(data)
    for path, data in outputs.items():
        print(f"Cosmicube QA {'check' if args.check else 'staged'}: {path} {git_blob(data)}")

if __name__ == "__main__":
    main()
