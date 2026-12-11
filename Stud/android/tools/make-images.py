"""Makes the Android port's pictures from Stud's own resources.

usage: python3 make-images.py   (needs Pillow, plus Playwright's Chromium for the SVG title)

Stud draws its logo with a glow: the drawing, blurred, under itself
(ui/src/glow.cpp, reach 14 px at a 96 px cube). The same is done here once,
at build-time resolution, instead of on every frame.
"""
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
STUD = os.path.normpath(os.path.join(HERE, "..", ".."))
RES = os.path.join(HERE, "..", "app", "src", "main", "res")
UP = os.path.join(STUD, "ui", "resources")
ICONS = os.path.join(STUD, "packaging", "icons")


def with_glow(img, reach):
    pad = reach * 2
    canvas = Image.new("RGBA", (img.width + 2 * pad, img.height + 2 * pad), (0, 0, 0, 0))
    canvas.alpha_composite(img, (pad, pad))
    glow = canvas.filter(ImageFilter.GaussianBlur(reach / 2))
    glow.alpha_composite(canvas)
    return glow


def save(img, *parts):
    path = os.path.join(RES, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)
    print("wrote", os.path.relpath(path, STUD))


def render_title(width):
    """stud-title.svg drawn by Chromium, transparent, `width` px wide."""
    svg = os.path.join(UP, "stud-title.svg")
    out = os.path.join(tempfile.mkdtemp(), "title.png")
    # viewBox -86.9772 -875.459 3186.62 1153.79
    height = round(width * 1153.79 / 3186.62)
    script = f"""
const {{ chromium }} = require("playwright");
(async () => {{
  const b = await chromium.launch();
  const p = await b.newPage({{ viewport: {{ width: {width}, height: {height} }} }});
  await p.setContent('<html><body style="margin:0;background:transparent">' +
    '<img src="file://{svg}" style="width:{width}px;height:{height}px;display:block"></body></html>');
  await p.waitForTimeout(300);
  await p.screenshot({{ path: "{out}", omitBackground: true }});
  await b.close();
}})();"""
    subprocess.run(["node", "-e", script], check=True)
    return Image.open(out).convert("RGBA")


def main():
    cube = 288  # 96 px at 3x
    save(with_glow(Image.open(os.path.join(UP, "stud-logo-color.png")).convert("RGBA")
                   .resize((cube, cube), Image.LANCZOS), 42), "drawable-nodpi", "stud_cube.png")
    for name in ("studred", "studblu"):
        save(Image.open(os.path.join(UP, name + ".png")).convert("RGBA").resize((144, 144), Image.LANCZOS),
             "drawable-nodpi", name + ".png")
    for name in ("discord", "github"):
        im = Image.open(os.path.join(UP, name + ".png")).convert("RGBA")
        save(im, "drawable-nodpi", "ic_" + name + ".png")
    save(with_glow(render_title(414), 42), "drawable-nodpi", "stud_title.png")
    big = Image.open(os.path.join(ICONS, "256.png")).convert("RGBA")
    for folder, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        save(big.resize((size, size), Image.LANCZOS), "mipmap-" + folder, "ic_launcher.png")


if __name__ == "__main__":
    sys.exit(main())
