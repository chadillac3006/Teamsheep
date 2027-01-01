#!/usr/bin/env python3
"""Makes the README's pictures from those the screenshots workflow took (branch "showcase-shots").

    scripts/readme-pictures.py <folder with the simulator's pictures> docs/screenshots

Upright ones become half as large with the phone's round corners; "fullscreen" is turned the way the phone was held, and
of "lockscreen" only the cards are kept. Needs Pillow, and imagequant for small files."""
import os, sys
from PIL import Image, ImageDraw

try:
    import imagequant
except ImportError:
    imagequant = None


def rounded(im, radius):
    big = Image.new("L", (im.width * 4, im.height * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, big.width - 1, big.height - 1), radius * 4, fill=255)
    out = im.convert("RGBA")
    out.putalpha(big.resize(im.size, Image.LANCZOS))
    return out


src, dst = sys.argv[1:3]
os.makedirs(dst, exist_ok=True)
for name in sorted(os.listdir(src)):
    if not name.endswith(".png"):
        continue
    im = Image.open(os.path.join(src, name)).convert("RGB")
    if name.startswith("fullscreen"):
        im = im.rotate(90, expand=True)
        im = rounded(im.resize((1311, 603), Image.LANCZOS), 80)
    elif name == "lockscreen.png":
        im = rounded(im.crop((0, 1040, im.width, 1670)).resize((603, 315), Image.LANCZOS), 40)
    else:
        im = rounded(im.resize((603, 1311), Image.LANCZOS), 80)
    if imagequant:
        im = imagequant.quantize_pil_image(im, dithering_level=1.0, max_colors=256, min_quality=0, max_quality=100)
    to = os.path.join(dst, name)
    im.save(to, optimize=True)
    print(name, im.size, os.path.getsize(to) // 1024, "KB")
