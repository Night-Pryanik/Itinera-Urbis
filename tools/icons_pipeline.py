#!/usr/bin/env python3
"""Normalises generated icons into the master format used by the game.

The generator does not always honour "put it on a magenta background", so the
background is detected from the border of the picture instead of being
assumed. That covers a flat magenta, a flat white or grey, and a slightly
shaded flat background.

  raw (1024)
    -> downscale to the working resolution (4x the master, never above the raw)
    -> detect the background colour from the border
    -> flood fill it out from the border (only what is connected to the edge,
       so a white object on a white background survives, and so does a dark
       detail that merely matches an achromatic background)
    -> soft edge: pixels that blend into the background get partial alpha
    -> de-fringe: the colour of the nearest opaque pixel is carried into the
       blended edge, so no halo of the background colour is left
    -> trim the transparent margin
    -> fit the object into a fixed optical box on a transparent canvas
    -> resample the canvas down to the master size

The silhouette is cut at the working resolution, not at the master one: a
colour threshold can only decide whole pixels, so at the master size its steps
are a pixel wide and read as stair-stepping on a curve. Cutting four times
finer and resampling turns those steps into a graded edge instead.

The fixed optical box is what makes a set of 300+ icons look uniform: every
object occupies the same share of the frame, so nothing jumps around in the
UI and nothing reads as "smaller" next to its neighbour.

Usage:
  python tools/icons_pipeline.py <raw_dir> <out_dir> [--size 512] [--margin 6]
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from collections import deque

from PIL import Image, ImageChops, ImageFilter

MAGICK_CANDIDATES = [
    os.path.join(os.environ.get("ProgramFiles", r"C:\Program Files"),
                 "ImageMagick", "magick.exe"),
    r"D:\Program Files\ImageMagick\magick.exe",
    "magick",
    "convert",
]

TOL = 70        # colour distance that counts as "background"
SOFT = 34       # below this distance the pixel is fully transparent
BLEED_RADIUS = 6
SATURATED_KEY = 100   # channel spread from which a background is a key colour


def find_magick():
    for cmd in MAGICK_CANDIDATES:
        try:
            subprocess.run([cmd, "-version"], check=True,
                           capture_output=True, timeout=10)
            return cmd
        except Exception:
            continue
    return None


def downscale(magick, src, dst, size):
    subprocess.run([magick, src, "-resize", "%dx%d" % (size, size),
                    "-filter", "MagicKernelSharp2021",
                    "-define", "filter:support=2",
                    "-background", "none", dst],
                   check=True, capture_output=True)


def _dist(c, bg):
    return (abs(c[0] - bg[0]) * 2 + abs(c[1] - bg[1]) * 3
            + abs(c[2] - bg[2]) * 2)


def detect_background(im: Image.Image):
    """The dominant colour of the border ring."""
    im = im.convert("RGB")
    w, h = im.size
    px = im.load()
    step = max(1, min(w, h) // 120)
    samples = []
    for x in range(0, w, step):
        for y in list(range(0, min(step * 3, h))) + \
                 list(range(max(0, h - step * 3), h)):
            samples.append(px[x, y])
    for y in range(0, h, step):
        for x in list(range(0, min(step * 3, w))) + \
                 list(range(max(0, w - step * 3), w)):
            samples.append(px[x, y])
    # median per channel - robust against the object touching the border
    med = []
    for ch in range(3):
        vals = sorted(s[ch] for s in samples)
        med.append(vals[len(vals) // 2])
    return tuple(med)


def _border_reachable(is_bg, w, h):
    """Cells of the background colour that a flood from the picture edge hits."""
    seen = [bytearray(w) for _ in range(h)]
    q = deque()
    for x in range(w):
        if is_bg[0][x]:
            q.append((x, 0))
        if is_bg[h - 1][x]:
            q.append((x, h - 1))
    for y in range(h):
        if is_bg[y][0]:
            q.append((0, y))
        if is_bg[y][w - 1]:
            q.append((w - 1, y))
    while q:
        x, y = q.popleft()
        if seen[y][x]:
            continue
        seen[y][x] = 1
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h \
                    and is_bg[ny][nx] and not seen[ny][nx]:
                q.append((nx, ny))
    return seen


def cut_background(im: Image.Image, bg, tol=TOL):
    """Cut the background out and return the image plus the silhouette mask.

    The silhouette is decided by position, not by colour: a cell is
    background only when it carries the background colour AND the flood from
    the edge of the picture reaches it. Matching the colour is not enough -
    a black, white or grey background is a colour the artwork itself uses, so
    a dark powder grain or a shadowed facet would otherwise be cut out and
    left behind as a transparent hole with its original colour still in it.

    An enclosed pocket of the key colour is cut as well, but only when the
    background is a saturated key: magenta cannot occur in the drawing, so a
    pocket of it is the generator leaving key colour behind, while a pocket of
    an achromatic background is a plausible part of the object.
    """
    im = im.convert("RGBA")
    px = im.load()
    w, h = im.size

    is_bg = [[_dist(px[x, y][:3], bg) < tol for x in range(w)] for y in range(h)]
    reached = _border_reachable(is_bg, w, h)
    cut_pockets = max(bg) - min(bg) >= SATURATED_KEY

    mask = Image.new("L", (w, h), 0)
    mp = mask.load()
    for y in range(h):
        row = is_bg[y]
        seen = reached[y]
        for x in range(w):
            inside = not seen[x] and not (cut_pockets and row[x])
            r, g, b, _ = px[x, y]
            px[x, y] = (r, g, b, 255 if inside else 0)
            if inside:
                mp[x, y] = 255
    return im, mask


def de_fringe(im: Image.Image, fg: Image.Image, radius=BLEED_RADIUS) -> Image.Image:
    """Replace the colour of the outer pixels with the colour of the interior.

    The antialiased edge of the object is blended with the background colour,
    and that blend is not only in the semi transparent pixels - the darkest
    pixels of the outline are tinted as well. So the colour is not taken from
    the pixel itself but from the nearest pixel that is safely inside the
    silhouette: the foreground mask is eroded by two pixels, and that eroded
    area hands its colour outwards.
    """
    from PIL import ImageFilter
    px = im.load()
    w, h = im.size
    # erode by one pixel only: a deeper erosion would reach past a thin
    # outline and hand out the colour of the body instead
    interior = fg.filter(ImageFilter.MinFilter(3))
    ipx = interior.load()
    carried = {}
    q = deque()
    for y in range(h):
        for x in range(w):
            if ipx[x, y] >= 255:
                r, g, b, _ = px[x, y]
                carried[(x, y)] = (r, g, b)
                q.append((x, y, 0))
    seen = set(carried)
    while q:
        x, y, d = q.popleft()
        if d >= radius:
            continue
        parent = carried.get((x, y))
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and (nx, ny) not in seen:
                seen.add((nx, ny))
                q.append((nx, ny, d + 1))
                if parent is not None:
                    carried[(nx, ny)] = parent
                    r, g, b, a = px[nx, ny]
                    px[nx, ny] = (parent[0], parent[1], parent[2], a)
    return im


def unmix_tint(im: Image.Image, fg: Image.Image, bg, band=3) -> Image.Image:
    """Undo the blend of the object colour with the background colour.

    On the edge of the object the colour is a mix of the object and the
    background. The background is known, and the colour of the object next to
    the edge is known as well, so the mix can be solved back: for every
    channel   P = t * B + (1 - t) * O   gives   t = (P - O) / (B - O).
    The result is the clean colour of the object, without the halo of the
    background colour.
    """
    px = im.load()
    w, h = im.size
    br, bg_, bb = bg

    # the band: pixels that touch the background
    edge = fg.filter(ImageFilter.MinFilter(7))     # erode by 3 px
    diff = ImageChops.difference(fg, edge)
    bbox = diff.getbbox()
    if not bbox:
        return im
    x0, y0, x1, y1 = bbox
    x0 = max(0, x0 - band)
    y0 = max(0, y0 - band)
    x1 = min(w, x1 + band)
    y1 = min(h, y1 + band)

    for y in range(y0, y1):
        for x in range(x0, x1):
            if fg.getpixel((x, y)) == 0:
                continue
            pr, pg, pb, _ = px[x, y]
            orr, og, ob, _ = px[x, y]      # placeholder, replaced below
            # the clean colour is the one the bleed carried in: it is stored
            # in the pixels further inside, so look one pixel inward
            inside = _inside_colour(px, fg, x, y)
            if inside is None:
                continue
            orr, og, ob = inside
            ts = []
            for p, o, b in ((pr, orr, br), (pg, og, bg_), (pb, ob, bb)):
                denom = b - o
                if abs(denom) > 40:
                    ts.append((p - o) / denom)
            if not ts:
                continue
            ts.sort()
            t = ts[len(ts) // 2]
            if not (0.04 < t < 0.96):
                continue
            out = []
            for p, b in ((pr, br), (pg, bg_), (pb, bb)):
                val = (p - t * b) / (1.0 - t)
                out.append(max(0, min(255, int(round(val)))))
            px[x, y] = (out[0], out[1], out[2], px[x, y][3])
    return im


def _inside_colour(px, fg, x, y, radius=6):
    """The colour of the nearest fully opaque pixel inside the silhouette."""
    w, h = fg.size
    seen = {(x, y)}
    q = deque([(x, y)])
    while q:
        cx, cy = q.popleft()
        if fg.getpixel((cx, cy)) == 0:
            continue
        if (cx, cy) != (x, y):
            r, g, b, a = px[cx, cy]
            if a == 255:
                return (r, g, b)
        if len(seen) > 4000:
            return None
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = cx + dx, cy + dy
            if 0 <= nx < w and 0 <= ny < h and (nx, ny) not in seen:
                seen.add((nx, ny))
                q.append((nx, ny))
    return None


def fit(im: Image.Image, size=512, margin=6) -> Image.Image:
    """Trim the transparent margin and place the object in a fixed box."""
    bbox = im.getbbox()
    if not bbox:
        return Image.new("RGBA", (size, size), (0, 0, 0, 0))
    obj = im.crop(bbox)
    inner = int(round(size * (1 - 2 * margin / 100.0)))
    scale = min(inner / obj.width, inner / obj.height)
    new = (max(1, round(obj.width * scale)), max(1, round(obj.height * scale)))
    obj = obj.resize(new, Image.LANCZOS)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.alpha_composite(obj, ((size - new[0]) // 2, (size - new[1]) // 2))
    return out


def interior_colours(fg: Image.Image, px, radius=4):
    """The colour of the nearest pixel that lies safely inside the silhouette.

    The interior is the foreground mask eroded by two pixels: that is where
    the colour of the object is free of the background blend.
    """
    from PIL import ImageFilter
    w, h = fg.size
    interior = fg.filter(ImageFilter.MinFilter(5))
    ipx = interior.load()
    colours = {}
    q = deque()
    for y in range(h):
        for x in range(w):
            if ipx[x, y] >= 255:
                r, g, b, _ = px[x, y]
                colours[(x, y)] = (r, g, b)
                q.append((x, y, 0))
    seen = set(colours)
    while q:
        x, y, d = q.popleft()
        if d >= radius:
            continue
        parent = colours.get((x, y))
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and (nx, ny) not in seen:
                seen.add((nx, ny))
                q.append((nx, ny, d + 1))
                if parent is not None:
                    colours[(nx, ny)] = parent
    return colours


def unmix_edge(im: Image.Image, fg: Image.Image, bg, colours):
    """Solve the background blend of the edge pixels back to the object colour.

    On the edge the colour is a mix   P = t * B + (1 - t) * O   of the
    background colour B and the colour O of the object. B is known, O is the
    colour of the object just inside the edge, so t can be solved and the
    clean colour O restored. The outline keeps its width and loses the halo.
    """
    px = im.load()
    w, h = im.size
    br, bgc, bb = bg
    fixed = 0
    for y in range(h):
        for x in range(w):
            if fg.getpixel((x, y)) == 0:
                continue
            ref = colours.get((x, y))
            if ref is None:
                continue
            pr, pg, pb, _ = px[x, y]
            orr, og, ob = ref
            ts = []
            for p, o, b in ((pr, orr, br), (pg, og, bgc), (pb, ob, bb)):
                denom = b - o
                if abs(denom) > 40:
                    ts.append((p - o) / denom)
            if not ts:
                continue
            ts.sort()
            t = ts[len(ts) // 2]
            if not (0.03 < t < 0.97):
                continue
            out = []
            for p, o, b in ((pr, orr, br), (pg, og, bgc), (pb, ob, bb)):
                if abs(b - o) <= 40:
                    out.append(o)
                else:
                    out.append(max(0, min(255, int(round((p - t * b) / (1.0 - t))))))
            if out != [pr, pg, pb]:
                px[x, y] = (out[0], out[1], out[2], px[x, y][3])
                fixed += 1
    return fixed


def despeckle(im: Image.Image, fg: Image.Image, bg, tol=170):
    """Replace the few pixels that still carry the background colour.

    After the unmix a handful of isolated pixels can keep a shade of the
    background: they are replaced by the colour of the nearest pixel that is
    not tinted, which removes the speckles without touching the artwork.
    """
    px = im.load()
    w, h = im.size
    bad = set()
    for y in range(h):
        for x in range(w):
            if fg.getpixel((x, y)) == 0:
                continue
            if _dist(px[x, y][:3], bg) < tol:
                bad.add((x, y))
    if not bad:
        return 0
    q = deque()
    seen = set(bad)
    for y in range(h):
        for x in range(w):
            if (x, y) in bad:
                continue
            if fg.getpixel((x, y)) == 0:
                continue
            if _dist(px[x, y][:3], bg) >= tol:
                q.append((x, y))
                seen.add((x, y))
    # seed the neighbours of the bad pixels with their colour
    carry = {}
    while q:
        x, y = q.popleft()
        r, g, b, a = px[x, y]
        carry[(x, y)] = (r, g, b)
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and (nx, ny) in bad \
                    and (nx, ny) not in carry:
                carry[(nx, ny)] = (r, g, b)
    for (x, y), col in carry.items():
        if (x, y) in bad:
            px[x, y] = (col[0], col[1], col[2], px[x, y][3])
    return len(bad)


def normalize_one(magick, src, dst, size=512, margin=6):
    with Image.open(src) as raw:
        native = max(raw.size)
    work = min(native, size * 4)
    with tempfile.TemporaryDirectory() as tmp:
        small = os.path.join(tmp, "small.png")
        box = os.path.join(tmp, "box.png")
        downscale(magick, src, small, work)
        im = Image.open(small).convert("RGB")
        bg = detect_background(im)
        im, fg = cut_background(im, bg)
        im = im.convert("RGBA")
        colours = interior_colours(fg, im.load())
        unmix_edge(im, fg, bg, colours)
        despeckle(im, fg, bg)
        im.putalpha(fg)
        fit(im, work, margin).save(box)
        downscale(magick, box, dst, size)
        return bg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("raw_dir")
    ap.add_argument("out_dir")
    ap.add_argument("--size", type=int, default=512)
    ap.add_argument("--margin", type=int, default=6)
    args = ap.parse_args()

    magick = find_magick()
    if magick is None:
        print("ImageMagick not found", file=sys.stderr)
        sys.exit(1)

    os.makedirs(args.out_dir, exist_ok=True)
    files = sorted(f for f in os.listdir(args.raw_dir)
                   if f.lower().endswith((".png", ".jpg", ".jpeg", ".img")))
    for i, name in enumerate(files, 1):
        src = os.path.join(args.raw_dir, name)
        dst = os.path.join(args.out_dir, os.path.splitext(name)[0] + ".png")
        try:
            bg = normalize_one(magick, src, dst, args.size, args.margin)
            with Image.open(dst) as im:
                cov = sum(im.getchannel("A").getdata()) / (255.0 * args.size ** 2)
            print("[%d/%d] %-34s bg=%s coverage=%.2f"
                  % (i, len(files), os.path.basename(dst), bg, cov))
        except Exception as exc:
            print("FAIL %s: %s" % (name, exc))


if __name__ == "__main__":
    main()
