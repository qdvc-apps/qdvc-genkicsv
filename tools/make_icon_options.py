#!/usr/bin/env python3
"""Draft app icon options for 元気CSV, for review.

Every option is the same subject: an isometric square sheet of tiles,
alternating white and pastel colours, with 元気 floating above it. Each
option is drawn twice, in the idiom of each platform:

- macOS: Apple's icon template, as in qdvc-progress-mac (tools/make_icon.py):
  a 1024 x 1024 canvas holding an 824 x 824 continuous-corner ("squircle")
  tile with a soft drop shadow; the artwork sits on a coloured backplate.
- GNOME (GTK 4): the 128 x 128 app icon grid from the GNOME HIG, as in
  qdvc-progress-gtk4: no backplate, the object itself is the icon, lit from
  above with a darker "thickness" underneath; the lettering has a light halo
  so it holds up on dark panels as well as light ones.

    python3 tools/make_icon_options.py

writes design/icon-options/<option>-macos.svg and <option>-gnome.svg, PNG
renders in design/icon-options/png/, and design/icon-options/overview.png,
a review sheet showing every option at large and small sizes, on light and
dark backgrounds. Needs rsvg-convert (macOS: `brew install librsvg`) and,
for the overview only, Pillow. The lettering comes from
tools/icon_glyphs.json (see tools/extract_glyphs.py), so no font is needed.

E2 was chosen; the real icon is drawn by tools/make_icon.py. This script
is kept so the review can be reproduced; its drawing code is shared with
make_icon.py through tools/iconkit.py.
"""

import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from iconkit import *  # noqa: E402,F401,F403  (shared drawing code)
from iconkit import _hex, _rgb  # noqa: E402,F401

OUT = ROOT / "design" / "icon-options"


# ---------------------------------------------------------------------------
# The options.

@dataclass
class Option:
    key: str
    name: str
    blurb: str
    macos: callable
    gnome: callable
    notes: list = field(default_factory=list)


# -- A: Ink on tiles --------------------------------------------------------

def a_macos():
    sheet = Sheet(512, 668, 640, n=4, thickness=44)
    defs = [blur("soft", 18)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 236, 512, 318, {"fill": "#000000", "fill-opacity": "0.16",
                                                     "filter": "url(#soft)"}, dy=16),
            lettering("sans-black", 236, 512, 318, {"fill": "#2B2D42"})]
    return macos_frame(defs, "".join(body), "#F4F9FF", "#D3E5F6")


def a_gnome():
    sheet = Sheet(64, 88, 114, n=4, thickness=7)
    defs = [blur("soft", 3)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 40, 64, 30, {"fill": "none", "stroke": "#FFFFFF", "stroke-width": "5",
                                                  "stroke-linejoin": "round"}),
            lettering("sans-black", 40, 64, 30, {"fill": "#2B2D42"})]
    return gnome_frame(defs, "".join(body))


# -- E: A with B's raised tiles and lighter ink (requested at review) -------

def e_macos(ink):
    def make():
        sheet = Sheet(512, 676, 640, n=4, thickness=30, raised=True)
        defs = [blur("soft", 18)]
        body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
                lettering("sans-black", 236, 512, 318, {"fill": "#000000", "fill-opacity": "0.13",
                                                         "filter": "url(#soft)"}, dy=16),
                lettering("sans-black", 236, 512, 318, {"fill": ink})]
        return macos_frame(defs, "".join(body), "#F4F9FF", "#D3E5F6")
    return make


def e_gnome(ink):
    def make():
        sheet = Sheet(64, 89, 114, n=4, thickness=6, raised=True)
        defs = [blur("soft", 3)]
        body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
                lettering("sans-black", 40, 64, 30, {"fill": "none", "stroke": "#FFFFFF", "stroke-width": "5",
                                                      "stroke-linejoin": "round"}),
                lettering("sans-black", 40, 64, 30, {"fill": ink})]
        return gnome_frame(defs, "".join(body))
    return make


INK_E1, INK_E2 = "#474A64", "#5E6385"   # A's ink is #2B2D42


# -- B: Sticker on raised tiles ---------------------------------------------

STICKER_GRAD = ('<linearGradient id="coral" x1="0" y1="0" x2="0" y2="1">'
                '<stop offset="0" stop-color="#FF7A6B"/><stop offset="1" stop-color="#F0476A"/></linearGradient>')


def b_macos():
    sheet = Sheet(512, 676, 640, n=4, thickness=30, raised=True)
    defs = [blur("soft", 18), STICKER_GRAD]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 228, 512, 318, {"fill": "#B03050", "fill-opacity": "0.25",
                                                     "stroke": "#B03050", "stroke-opacity": "0.25",
                                                     "stroke-width": "44", "stroke-linejoin": "round",
                                                     "filter": "url(#soft)"}, dy=18),
            lettering("sans-black", 228, 512, 318, {"fill": "#FFFFFF", "stroke": "#FFFFFF",
                                                     "stroke-width": "44", "stroke-linejoin": "round"}),
            lettering("sans-black", 228, 512, 318, {"fill": "url(#coral)"})]
    return macos_frame(defs, "".join(body), "#FFF8EE", "#FFE2C8")


def b_gnome():
    sheet = Sheet(64, 89, 114, n=4, thickness=6, raised=True)
    defs = [blur("soft", 3), STICKER_GRAD]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 38, 64, 29, {"fill": "#FFFFFF", "stroke": "#FFFFFF", "stroke-width": "7",
                                                  "stroke-linejoin": "round"}),
            lettering("sans-black", 38, 64, 29, {"fill": "url(#coral)"})]
    return gnome_frame(defs, "".join(body))


# -- C: Mincho at night ------------------------------------------------------

NIGHT_TEXT = ('<linearGradient id="moon" x1="0" y1="0" x2="0" y2="1">'
              '<stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#FFE9A8"/></linearGradient>')
HEADER_SLATE = "#AFC3E8"


def c_macos():
    sheet = Sheet(512, 680, 660, n=5, thickness=40, header=HEADER_SLATE, edge="#1E2156", edge_opacity=0.10)
    defs = [blur("soft", 22), blur("glow", 26), NIGHT_TEXT]
    body = [sheet.svg(), sheet.shadow_ellipse(0.18, 0.22, "#1C1F52"),
            lettering("serif-black", 240, 512, 312, {"fill": "#FFE9A8", "fill-opacity": "0.35",
                                                       "filter": "url(#glow)"}),
            lettering("serif-black", 240, 512, 312, {"fill": "url(#moon)"})]
    return macos_frame(defs, "".join(body), "#3B43A6", "#1C1F52")


def c_gnome():
    sheet = Sheet(64, 89, 116, n=5, thickness=7, header=HEADER_SLATE, edge="#1E2156", edge_opacity=0.10)
    defs = [blur("soft", 3)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.16, "#1C1F52"),
            lettering("serif-black", 40, 64, 29, {"fill": "none", "stroke": "#FFFFFF", "stroke-width": "5",
                                                    "stroke-linejoin": "round"}),
            lettering("serif-black", 40, 64, 29, {"fill": "#2E3192"})]
    return gnome_frame(defs, "".join(body))


# -- D: Big extruded type -----------------------------------------------------

def extruded(face, height, cx, cy, depth, step, face_fill, side_fill, outline=None, outline_w=0):
    """Lettering with a solid extrusion down and to the right, built from
    stacked copies (cheap, and renders identically everywhere)."""
    parts = []
    for k in range(depth, 0, -1):
        parts.append(lettering(face, height, cx, cy, {"fill": side_fill, "stroke": side_fill,
                                                       "stroke-width": f"{outline_w or 0.01}",
                                                       "stroke-linejoin": "round"},
                               dx=k * step * 0.55, dy=k * step))
    if outline:
        parts.append(lettering(face, height, cx, cy, {"fill": face_fill, "stroke": outline,
                                                       "stroke-width": f"{outline_w}", "stroke-linejoin": "round"}))
    parts.append(lettering(face, height, cx, cy, {"fill": face_fill}))
    return "".join(parts)


def d_macos():
    sheet = Sheet(512, 724, 540, n=3, thickness=36)
    defs = [blur("soft", 18)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.18, 0.16, "#0F5C55"),
            extruded("sans-black", 300, 500, 352, depth=14, step=2.2, face_fill="#FFFFFF", side_fill="#178A80",
                     outline="#178A80", outline_w=10)]
    return macos_frame(defs, "".join(body), "#9BE6D6", "#3DB3A4")


def d_gnome():
    sheet = Sheet(64, 92, 100, n=3, thickness=6)
    defs = [blur("soft", 3)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.14, "#0F5C55"),
            extruded("sans-black", 46, 62, 36, depth=8, step=0.5, face_fill="#FFFFFF", side_fill="#178A80",
                     outline="#178A80", outline_w=2.4)]
    return gnome_frame(defs, "".join(body))


OPTIONS = [
    Option("a-ink", "A · Ink on tiles",
           "Flat checkered slab, tile colours running down its sides; 元気 in black-weight Gothic, ink navy, "
           "casting a soft shadow. Calm, Finder-like.", a_macos, a_gnome),
    Option("b-sticker", "B · Sticker",
           "Raised tiles with grout, like a game board; 元気 as a coral die-cut sticker with a white border. "
           "The most 'genki'.", b_macos, b_gnome),
    Option("c-night", "C · Mincho at night",
           "Deep indigo backplate, 5 × 5 sheet whose back row is a slate 'header row'; 元気 in Mincho (serif), "
           "moonlit. Most distinctive in the Dock.", c_macos, c_gnome),
    Option("d-pop", "D · Big type",
           "Lettering first: large white 元気 with a teal extrusion over a smaller 3 × 3 sheet on mint. "
           "Best legibility at small sizes.", d_macos, d_gnome),
    Option("e1-ink-raised", "E1 · A with raised tiles, lighter ink",
           "Option A's sky tile and lettering over B's raised tiles; ink lightened from #2B2D42 to #474A64.",
           e_macos(INK_E1), e_gnome(INK_E1)),
    Option("e2-ink-raised", "E2 · A with raised tiles, lighter still",
           "As E1, with the ink lightened further to #5E6385.", e_macos(INK_E2), e_gnome(INK_E2)),
]


# ---------------------------------------------------------------------------
# Rendering and the overview sheet.

def overview(options, name="overview.png", title=None):
    from PIL import Image, ImageDraw, ImageFont

    def font(size, bold=False):
        # Needs CJK coverage for the title (Noto CJK on Linux, Hiragino on macOS).
        for p in ["/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc" if bold else
                  "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
                  "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc",
                  "/System/Library/Fonts/Hiragino Sans GB.ttc"]:
            if Path(p).exists():
                return ImageFont.truetype(p, size, index=0)
        return ImageFont.load_default()

    png = OUT / "png"
    row_h, w = 330, 1640
    sheet = Image.new("RGB", (w, 90 + row_h * len(options)), "#FFFFFF")
    d = ImageDraw.Draw(sheet)
    d.text((30, 24), title or ("元気CSV icon options — macOS (left half) and GNOME (right half), large and "
                               "small sizes, light and dark"), fill="#333333", font=font(20, True))
    for r, opt in enumerate(options):
        y0 = 90 + r * row_h
        d.text((30, y0), opt.name, fill="#111111", font=font(22, True))
        # macOS on light and dark desktop greys, then GNOME on Adwaita's
        # light and dark window backgrounds: a 256 px render with 64, 32 and
        # 16 px renders beside it.
        panels = [("macos", "#ECECEC", 30), ("macos", "#1E1E1E", 430),
                  ("gnome", "#FAFAFA", 850), ("gnome", "#242424", 1240)]
        for platform, bg, x in panels:
            d.rectangle([x, y0 + 36, x + 370, y0 + 300], fill=bg)
            big = Image.open(png / f"{opt.key}-{platform}-256.png").convert("RGBA")
            sheet.paste(big, (x + 6, y0 + 40), big)
            for sz, yy in [(64, y0 + 52), (32, y0 + 140), (16, y0 + 196)]:
                im = Image.open(png / f"{opt.key}-{platform}-{sz}.png").convert("RGBA")
                sheet.paste(im, (x + 280 + (64 - sz) // 2, yy), im)

    sheet.save(OUT / name)


def main():
    try:
        subprocess.run(["rsvg-convert", "--version"], check=True, capture_output=True)
    except (OSError, subprocess.CalledProcessError):
        sys.exit("error: rsvg-convert not found (macOS: brew install librsvg)")
    (OUT / "png").mkdir(parents=True, exist_ok=True)
    for opt in OPTIONS:
        for platform, fn in (("macos", opt.macos), ("gnome", opt.gnome)):
            svg = OUT / f"{opt.key}-{platform}.svg"
            svg.write_text(fn())
            for size in (16, 32, 64, 256, 1024 if platform == "macos" else 128):
                render(svg, size, OUT / "png" / f"{opt.key}-{platform}-{size}.png")
    try:
        overview(OPTIONS)
        overview([o for o in OPTIONS if o.key[0] in "ae"], "review-a-e.png",
                 "元気CSV — A compared with E1 and E2 (raised tiles, lighter ink)")
        print(f"Wrote {len(OPTIONS)} options and {(OUT / 'overview.png').relative_to(ROOT)}")
    except ImportError:
        print(f"Wrote {len(OPTIONS)} options (install Pillow for the overview sheet)")


if __name__ == "__main__":
    main()
