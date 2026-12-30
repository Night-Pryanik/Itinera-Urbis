#!/usr/bin/env python3
# Bake the date-easter-egg title logos (backgrounds/main_menu/logo_title_*.png):
# the main-menu title in a national language, shown on that country's national day
# (see scripts/title_dates.gd for the date table that picks the file).
#
# The look follows logo_geometric.png: gold vertical-gradient letters, a thin dark
# keyline, a hard offset shadow, transparent background, and the same 1148x269
# canvas, so a variant swaps into the TitleLogo TextureRect without moving
# anything. The gradient stops and the keyline colour are sampled from the
# original logo; the title block fills the canvas height (the subtitle is absent
# on an easter-egg day, by design).
#
# Fonts (all OFL, from the google/fonts repository — sparse-clone them into
# tools/title_fonts/, which is gitignored):
#   git clone --depth 1 --filter=blob:none --sparse \
#       https://github.com/google/fonts.git tools/title_fonts
#   cd tools/title_fonts && git sparse-checkout set ofl/cinzel \
#       ofl/notoserifdisplay ofl/notoserifjp ofl/notoserifsc ofl/notoserifkr \
#       ofl/notonaskharabic ofl/notoserifhebrew
# Cinzel covers the Latin scripts (it is the closest free match to the original
# logo's Roman capitals); Noto Serif Display covers Greek (polytonic included)
# and Cyrillic. Requires Pillow, fontTools, uharfbuzz and freetype-py (Pillow is
# used without libraqm, so Arabic/Hebrew are shaped with HarfBuzz and rasterised
# glyph by glyph through FreeType; modern Arabic fonts join via OpenType GSUB,
# which the presentation-form reshaping of older tools cannot reproduce).
#
# Usage: python3 tools/make_title_logos.py [fonts_root] [code ...]
#   fonts_root defaults to tools/title_fonts/ofl; the codes filter the variants
#   to render (default: all). Prints the scripts/title_dates.gd table rows.
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SS = 3  # supersampling: render at 3x and downscale for smooth edges
CANVAS_W, CANVAS_H = 1148, 269
MAX_W = (CANVAS_W - 56) * SS
MAX_H = 150 * SS
GRAD_TOP = (223, 204, 178)
GRAD_BOTTOM = (168, 142, 111)
KEYLINE = (50, 47, 44, 255)
SHADOW = (46, 43, 40, 255)
SHADOW_DX, SHADOW_DY = 5 * SS, 3 * SS
STROKE = max(2, round(2.2 * SS))

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "backgrounds" / "main_menu"

# code -> (font key, text, month, day, tracking in em). Month/day are the
# national day the variant is shown on; the Hebrew entry uses hebrew (5 Iyar)
# instead — see scripts/hebrew_calendar.gd.
TITLES = {
    "gr": ("serifdisplay", "Ὁδοὶ τῆς Πόλεως", 3, 25, 0.03),
    "us": ("cinzel", "PATHS OF THE CITY", 7, 4, 0.10),
    "ru": ("serifdisplay", "ПУТИ ГОРОДА", 6, 12, 0.08),
    "de": ("cinzel", "WEGE DER STADT", 10, 3, 0.10),
    "fr": ("cinzel", "LES VOIES DE LA VILLE", 7, 14, 0.08),
    "es": ("cinzel", "LOS CAMINOS DE LA CIUDAD", 10, 12, 0.07),
    "it": ("cinzel", "LE VIE DELLA CITTÀ", 6, 2, 0.10),
    "pt": ("cinzel", "OS CAMINHOS DA CIDADE", 6, 10, 0.08),
    "pl": ("cinzel", "DROGI MIASTA", 11, 11, 0.10),
    "tr": ("cinzel", "ŞEHRİN YOLLARI", 10, 29, 0.09),
    "ua": ("serifdisplay", "ШЛЯХИ МІСТА", 8, 24, 0.08),
    "cs": ("cinzel", "CESTY MĚSTA", 10, 28, 0.10),
    "jp": ("serifjp", "都市の道", 2, 11, 0.08),
    "cn": ("serifsc", "城市之路", 10, 1, 0.08),
    "kr": ("serifkr", "도시의 길", 3, 1, 0.08),
    "sa": ("naskh", "طرق المدينة", 9, 23, 0.0),
    "il": ("serifhebrew", "שבילי העיר", None, None, 0.0),
}
# The Greek title as given (polytonic, mixed case — the user's wording).
TITLES["gr"] = ("serifdisplay", "Ὁδοὶ τῆς Πόλεως", 3, 25, 0.03)

FONT_FILES = {
    "cinzel": "cinzel/Cinzel[wght].ttf",
    "serifdisplay": "notoserifdisplay/NotoSerifDisplay[wdth,wght].ttf",
    "serifjp": "notoserifjp/NotoSerifJP[wght].ttf",
    "serifsc": "notoserifsc/NotoSerifSC[wght].ttf",
    "serifkr": "notoserifkr/NotoSerifKR[wght].ttf",
    "naskh": "notonaskharabic/NotoNaskhArabic[wght].ttf",
    "serifhebrew": "notoserifhebrew/NotoSerifHebrew[wdth,wght].ttf",
}
WEIGHT = 700
# Scripts drawn through HarfBuzz shaping (no per-letter tracking): joining and
# right-to-left order must come from the shaper, not the pen position.
SHAPED = {"sa", "il"}

_axis_cache = {}


def load_font(path: Path, size: int) -> ImageFont.FreeTypeFont:
    font = ImageFont.truetype(str(path), size)
    if path not in _axis_cache:
        from fontTools.ttLib import TTFont

        fvar = TTFont(str(path), lazy=True)["fvar"]
        _axis_cache[path] = [axis.axisTag for axis in fvar.axes]
    values = []
    for tag in _axis_cache[path]:
        values.append(100 if tag == "wdth" else WEIGHT)
    font.set_variation_by_axes(values)
    return font


def instantiate_static(path: Path, weight: int) -> Path:
    """A static TTF of one variable-font instance, cached in the temp dir.

    The shaped path needs HarfBuzz (for the glyph IDs and advances) and
    FreeType (for the rasterised glyphs) to agree on metrics; a static
    instance makes both read the same file.
    """
    import tempfile

    from fontTools.ttLib import TTFont
    from fontTools.varLib.instancer import instantiateVariableFont

    out = Path(tempfile.gettempdir()) / "title_fonts_static" / f"{path.stem}_{weight}.ttf"
    if not out.exists():
        out.parent.mkdir(parents=True, exist_ok=True)
        tt = TTFont(str(path))
        instantiateVariableFont(tt, {"wght": weight}, inplace=True)
        tt.save(str(out))
    return out


def render_shaped_mask(text: str, static_path: Path, size: int) -> Image.Image:
    """Arabic/Hebrew: shape with HarfBuzz, rasterise glyph by glyph."""
    import freetype
    import uharfbuzz as hb
    from PIL import ImageChops

    hb_face = hb.Face(static_path.read_bytes())
    hb_font = hb.Font(hb_face)
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(hb_font, buf)
    upem = hb_face.upem
    ft = freetype.Face(str(static_path))
    ft.set_char_size(0, size * 64)
    asc = ft.size.ascender / 64.0
    total_w = sum(p.x_advance for p in buf.glyph_positions) * size / upem
    mask = Image.new("L", (int(total_w) + size, int(size * 2.4) + 10), 0)
    pen_x = size * 0.25
    baseline = size * 0.35 + asc
    for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
        ft.load_glyph(info.codepoint, freetype.FT_LOAD_RENDER)
        bm = ft.glyph.bitmap
        if bm.width and bm.rows:
            glyph_img = Image.frombytes("L", (bm.width, bm.rows), bytes(bm.buffer))
            if bm.pitch < 0:
                glyph_img = glyph_img.transpose(Image.FLIP_TOP_BOTTOM)
            layer = Image.new("L", mask.size, 0)
            x = round(pen_x + ft.glyph.bitmap_left + pos.x_offset * size / upem)
            y = round(baseline - ft.glyph.bitmap_top - pos.y_offset * size / upem)
            layer.paste(glyph_img, (x, y))
            mask = ImageChops.lighter(mask, layer)
        pen_x += pos.x_advance * size / upem
    return mask


def render_mask(code: str, text: str, font: ImageFont.FreeTypeFont,
                tracking_px: float, stroke: int) -> Image.Image:
    """The glyphs in white on black, as large as the mask canvas allows."""
    mask = Image.new("L", (MAX_W * 2, MAX_H * 2), 0)
    draw = ImageDraw.Draw(mask)
    x = 0.0
    for ch in text:
        draw.text((x, 0), ch, font=font, fill=255,
                  stroke_width=stroke, stroke_fill=255)
        x += font.getlength(ch) + tracking_px
    return mask


def fit_mask(code: str, text: str, font_path: Path, tracking_em: float):
    """Render the fill and silhouette masks at the largest size that fits."""
    from PIL import ImageFilter

    size = 170 * SS
    fill = sil = None
    static_path = instantiate_static(font_path, WEIGHT) if code in SHAPED else None
    for _ in range(5):
        if static_path is not None:
            fill = render_shaped_mask(text, static_path, int(size))
            sil = fill.filter(ImageFilter.MaxFilter(STROKE * 2 + 1))
        else:
            font = load_font(font_path, int(size))
            tracking_px = tracking_em * size
            fill = render_mask(code, text, font, tracking_px, 0)
            sil = render_mask(code, text, font, tracking_px, STROKE)
        bbox = sil.getbbox()
        w, h = bbox[2] - bbox[0], bbox[3] - bbox[1]
        scale = min(MAX_W / w, MAX_H / h)
        if 0.98 <= scale <= 1.02:
            break
        size *= scale
    return fill, sil


def compose(fill_small: Image.Image, sil_small: Image.Image) -> Image.Image:
    W, H = CANVAS_W * SS, CANVAS_H * SS
    bbox = sil_small.getbbox()
    ox = (W - (bbox[2] - bbox[0])) // 2 - bbox[0]
    oy = (H - (bbox[3] - bbox[1])) // 2 - bbox[1]
    fill = Image.new("L", (W, H), 0)
    fill.paste(fill_small, (ox, oy))
    sil = Image.new("L", (W, H), 0)
    sil.paste(sil_small, (ox, oy))
    top = oy + bbox[1]
    bottom = oy + bbox[3]

    gradient = Image.new("RGBA", (W, H), GRAD_TOP + (255,))
    for y in range(bottom - top):
        t = y / max(1, bottom - top - 1)
        color = tuple(round(GRAD_TOP[i] + (GRAD_BOTTOM[i] - GRAD_TOP[i]) * t)
                      for i in range(3)) + (255,)
        gradient.paste(Image.new("RGBA", (W, 1), color), (0, top + y))

    shifted = Image.new("L", (W, H), 0)
    shifted.paste(sil, (SHADOW_DX, SHADOW_DY))
    out = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    out.paste(Image.new("RGBA", (W, H), SHADOW), (0, 0), shifted)
    out.paste(Image.new("RGBA", (W, H), KEYLINE), (0, 0), sil)
    out.paste(gradient, (0, 0), fill)
    return out.resize((CANVAS_W, CANVAS_H), Image.LANCZOS)


def main() -> int:
    args = sys.argv[1:]
    fonts_root = Path(args[0]) if args and Path(args[0]).is_dir() else ROOT / "tools" / "title_fonts" / "ofl"
    codes = [a for a in args if a in TITLES] or list(TITLES)
    for code in codes:
        font_key, text, month, day, tracking_em = TITLES[code]
        font_path = fonts_root / FONT_FILES[font_key]
        fill, sil = fit_mask(code, text, font_path, tracking_em)
        out_path = OUT_DIR / f"logo_title_{code}.png"
        compose(fill, sil).save(out_path, optimize=True)
        if code == "il":
            print(f'{{"hebrew_month": 8, "hebrew_day": 5, "texture": "{out_path.name}"}},  # 5 Iyar')
        else:
            print(f'{{"month": {month}, "day": {day}, "texture": "{out_path.name}"}},')
        print(f"  wrote {out_path.relative_to(ROOT)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
