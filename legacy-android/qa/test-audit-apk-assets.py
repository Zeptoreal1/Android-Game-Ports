from tempfile import TemporaryDirectory
from pathlib import Path
from zipfile import ZipFile, ZIP_STORED, ZIP_DEFLATED
from runpy import run_path
import json
import subprocess
m = run_path("audit-apk-assets.py")
with TemporaryDirectory() as d:
    p = Path(d) / "demo.apk"
    for mode in ("pass", "native-lime-v2", "missing", "wrong-path", "compressed", "placeholder", "no-manifest"):
        records = []
        with ZipFile(p, "w") as z:
            for key, kind in m["REQUIRED"].items():
                if mode == "missing" and key.endswith("starBG.png"):
                    continue
                data = b"test-payload"
                if kind == "IMAGE":
                    n = 16 if mode == "placeholder" else 2048
                    data = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\x0dIHDR" + n.to_bytes(4, "big") * 2
                z.writestr("assets/" + key, data, compress_type=ZIP_DEFLATED if mode == "compressed" else ZIP_STORED)
                records.append({"id": key, "path": key, "type": kind.lower()})
            if mode != "no-manifest":
                data = json.dumps({"assets": records,"rootPath":"./" if mode == "wrong-path" else "../"}).encode()
                if mode == "native-lime-v2":
                    data = subprocess.run(["haxe", "--run", "MakeTestManifest"], input=data, capture_output=True, check=True).stdout
                z.writestr(m["MANIFEST"], data)
        errors = m["audit"](p)
        assert bool(errors) == (mode not in {"pass", "native-lime-v2"}), (mode,errors)
        print(mode, "passed")
