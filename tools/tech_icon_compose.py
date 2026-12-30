#!/usr/bin/env python3
"""Composes a technology icon: central illustration over the original template.

Stage 1 of icons/tech/AGENTS.md is the generator: it draws the central
illustration alone on a flat background. This script is stage 2: it cuts the
background out with the shared pipeline, places the object in the middle of
the blue disc of the ORIGINAL template.png and writes the icon at 256 px.

The template is never redrawn, recoloured or resized before the composition:
it is used as it is, and only the central area receives the illustration.

Usage:
  python tools/tech_icon_compose.py <raw_dir> <name> [--out icons/tech]
        [--span 0.78] [--radius 0.92]
"""

import argparse
import os
import subprocess
import sys

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import icons_pipeline as pipeline  # noqa: E402

TEMPLATE = os.path.join(ROOT, "icons", "tech", "template.png")

# The blue disc of the template, measured on the horizontal centre line:
# the blue runs from x=105 to x=1146 of 1254, so the disc is centred and has
# a radius of about 520 px. The object keeps a margin to the inner edge of
# the frame: it may use 92% of the radius, and its bounding box is kept near
# 78% of the disc diameter, which is how the objects of the collection read.
# A wide or round object is held back by the radius limit before it reaches the
# span, so --span and --radius override the two shares for one icon (for
# example a wide envelope at 0.86 / 0.97 fills the medallion better while its
# corners still keep a margin to the inner edge of the frame).
DISC_RADIUS = 520.0
DISC_DIAMETER = 2 * DISC_RADIUS
PLACE_RADIUS = 0.92 * DISC_RADIUS
TARGET_SPAN = 0.78 * DISC_DIAMETER
DEFAULT_SPAN = 0.78
DEFAULT_RADIUS = 0.92

MASTER_SIZE = 512
FINAL_SIZE = 256


def find_magick():
    return pipeline.find_magick()


# Faint residue of the background cut (alpha at most this) is not part of the object: it
# must not stretch the measured bounding box or the distance from the centre.
SOLID_ALPHA = 16


def object_span(im):
    """Width, height, the greatest distance from the centre and the solid bbox."""
    alpha = im.getchannel("A")
    px = alpha.load()
    width, height = alpha.size
    minx, miny, maxx, maxy = width, height, -1, -1
    for y in range(height):
        for x in range(width):
            if px[x, y] > SOLID_ALPHA:
                if x < minx:
                    minx = x
                if x > maxx:
                    maxx = x
                if y < miny:
                    miny = y
                if y > maxy:
                    maxy = y
    if maxx < 0:
        return None
    w, h = maxx - minx + 1, maxy - miny + 1
    cx, cy = (minx + maxx) / 2.0, (miny + maxy) / 2.0
    max_r = 0.0
    for y in range(miny, maxy + 1):
        for x in range(minx, maxx + 1):
            if px[x, y] > SOLID_ALPHA:
                dx = x - cx
                dy = y - cy
                r = (dx * dx + dy * dy) ** 0.5
                if r > max_r:
                    max_r = r
    return w, h, max_r, (minx, miny, maxx + 1, maxy + 1)


def compose(magick, master_path, out_path, offset_y=0.0, offset_x=0.0,
        target_span=TARGET_SPAN, place_radius=PLACE_RADIUS):
    with Image.open(master_path) as im:
        master = im.convert("RGBA")
    template = Image.open(TEMPLATE).convert("RGBA")
    tw, th = template.size
    scale_factor = tw / 1254.0            # the template is authored at 1254

    span = object_span(master)
    if span is None:
        raise SystemExit("the master is empty")
    w, h, max_r, box = span

    scale = min(target_span / max(w, h),
                place_radius / max_r if max_r > 0 else 1e9)
    new = (max(1, round(w * scale)), max(1, round(h * scale)))
    obj = master.crop(box).resize(new, Image.LANCZOS)

    centre = (tw // 2, th // 2)
    pos = (centre[0] - new[0] // 2 + int(round(offset_x)),
           centre[1] - new[1] // 2 + int(round(offset_y)))
    template.alpha_composite(obj, pos)

    # the frame must stay untouched: the rim and the outlines of the template
    # are compared with the file that comes out
    with Image.open(TEMPLATE) as original:
        orig = original.convert("RGBA")
    diff = 0
    for y in range(th):
        if y < 100 or y > th - 100:
            for x in range(tw):
                if x < 100 or x > tw - 100:
                    a = orig.getpixel((x, y))
                    b = template.getpixel((x, y))
                    if a != b:
                        diff += 1

    tmp = out_path + ".tmp.png"
    template.save(tmp)
    final = out_path + ".final.png"
    subprocess.run([magick, tmp, "-resize", "%dx%d" % (FINAL_SIZE, FINAL_SIZE),
                    "-filter", "MagicKernelSharp2021",
                    "-define", "filter:support=2",
                    "-background", "none", "-strip", final],
                   check=True, capture_output=True)
    os.replace(final, out_path)
    os.remove(tmp)

    with Image.open(out_path) as im:
        a = im.convert("RGBA")
        alpha = a.getchannel("A")
        corner = alpha.getpixel((0, 0))
        bbox = alpha.getbbox()
        size = im.size
    return {
        "object": new,
        "scale": scale,
        "frame_pixels_changed": diff,
        "corner_alpha": corner,
        "alpha_bbox": bbox,
        "size": size,
        "disc_pct": round(100.0 * max(new) / DISC_DIAMETER, 1),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("raw_dir")
    ap.add_argument("name")
    ap.add_argument("--out", default=os.path.join(ROOT, "icons", "tech"))
    ap.add_argument("--keep-master", default="")
    ap.add_argument("--span", type=float, default=DEFAULT_SPAN,
                    help="max bounding box as a share of the disc diameter (default 0.78)")
    ap.add_argument("--radius", type=float, default=DEFAULT_RADIUS,
                    help="max distance from the centre as a share of the disc radius (default 0.92)")
    args = ap.parse_args()
    if not (0.0 < args.span <= 1.0) or not (0.0 < args.radius <= 1.0):
        raise SystemExit("--span and --radius must be within (0, 1]")

    magick = find_magick()
    if magick is None:
        raise SystemExit("ImageMagick not found")

    raw = None
    for ext in (".img", ".png", ".jpg", ".jpeg"):
        candidate = os.path.join(args.raw_dir, args.name + ext)
        if os.path.exists(candidate):
            raw = candidate
            break
    if raw is None:
        raise SystemExit("no raw file for " + args.name + " in " + args.raw_dir)

    master_dir = args.keep_master or os.path.join(
        os.path.dirname(args.raw_dir.rstrip(os.sep)), "masters")
    os.makedirs(master_dir, exist_ok=True)
    master = os.path.join(master_dir, args.name + ".png")
    print("raw:", raw)
    bg = pipeline.normalize_one(magick, raw, master, MASTER_SIZE, 6)
    print("background colour of the raw:", bg)

    out_path = os.path.join(args.out, args.name + ".png")
    os.makedirs(args.out, exist_ok=True)
    info = compose(magick, master, out_path,
            target_span=args.span * DISC_DIAMETER,
            place_radius=args.radius * DISC_RADIUS)
    print("written:", out_path)
    for key, value in info.items():
        print("   %-22s %s" % (key, value))


if __name__ == "__main__":
    main()
