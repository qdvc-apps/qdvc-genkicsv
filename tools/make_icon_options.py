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

Once an option is chosen it becomes tools/make_icon.py, which writes the
real Resources/AppIcon.{svg,icns} and the hicolor icons, as in the Progress
apps.
"""

import json
import math
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "design" / "icon-options"
GLYPHS = json.loads((ROOT / "tools" / "icon_glyphs.json").read_text())

COS30 = math.cos(math.radians(30))

# Pastels for the tiles, and the white they alternate with.
WHITE = "#FFFFFF"
MINT, PEACH, LAVENDER, SKY, BUTTER, ROSE = "#BDEBD3", "#FFD2B3", "#D8CBF6", "#BEDDFB", "#FFEC9E", "#F9C6D7"
PASTELS = [MINT, PEACH, LAVENDER, SKY, BUTTER, ROSE]


# ---------------------------------------------------------------------------
# Colour helpers.

def _rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def _hex(rgb):
    return "#" + "".join(f"{max(0, min(255, round(c))):02X}" for c in rgb)


def shade(h, f):
    """Multiply a colour towards black (f < 1)."""
    return _hex(c * f for c in _rgb(h))


def mix(a, b, t):
    return _hex(x + (y - x) * t for x, y in zip(_rgb(a), _rgb(b)))


# ---------------------------------------------------------------------------
# Apple's continuous-corner rounded rectangle (PaintCode's published curve),
# exactly as in qdvc-progress-mac/tools/make_icon.py.

_CORNER = [
    ("L", (1.52866471, 0.0)),
    ("C", (1.08849323, 0.0), (0.86840689, 0.0), (0.66993427, 0.06549600)),
    ("L", (0.63149399, 0.07491100)),
    ("C", (0.37282392, 0.16905899), (0.16906013, 0.37282401), (0.07491176, 0.63149399)),
    ("C", (0.0, 0.86840701), (0.0, 1.08849299), (0.0, 1.52866483)),
]


def continuous_rounded_rect(x, y, w, h, r):
    r = min(r, min(w, h) / 2 / 1.52866483)
    corners = [
        lambda u, v: (x + w - u * r, y + v * r),
        lambda u, v: (x + w - v * r, y + h - u * r),
        lambda u, v: (x + u * r, y + h - v * r),
        lambda u, v: (x + v * r, y + u * r),
    ]

    def fmt(p):
        return f"{p[0]:.2f},{p[1]:.2f}"

    d = [f"M{fmt((x + 1.52866483 * r, y))}"]
    for corner in corners:
        for seg in _CORNER:
            if seg[0] == "L":
                d.append("L" + fmt(corner(*seg[1])))
            else:
                d.append("C" + " ".join(fmt(corner(*p)) for p in seg[1:]))
    d.append("Z")
    return " ".join(d)


TILE_ORIGIN, TILE_SIZE, CORNER_RADIUS = 100, 824, 185.4
TILE = continuous_rounded_rect(TILE_ORIGIN, TILE_ORIGIN, TILE_SIZE, TILE_SIZE, CORNER_RADIUS)


# ---------------------------------------------------------------------------
# The lettering.

def lettering(face, height, cx, cy, attrs, tracking=-40, dx=0.0, dy=0.0):
    """元気 as SVG paths, its bounding box centred on (cx, cy) and `height`
    tall. `attrs` are the SVG presentation attributes for the paths; a
    stroke width in it is in canvas pixels."""
    font = GLYPHS[face]
    g0, g1 = font["glyphs"]
    x_min = g0["bounds"][0]
    x_max = g0["advance"] + tracking + g1["bounds"][2]
    y_min = min(g0["bounds"][1], g1["bounds"][1])
    y_max = max(g0["bounds"][3], g1["bounds"][3])
    s = height / (y_max - y_min)
    tx = cx - s * (x_min + x_max) / 2 + dx
    ty = cy + s * (y_min + y_max) / 2 + dy
    attrs = dict(attrs)
    if "stroke-width" in attrs:
        attrs["stroke-width"] = f"{float(attrs['stroke-width']) / s:.2f}"
    a = " ".join(f'{k}="{v}"' for k, v in attrs.items())
    return (f'<g transform="translate({tx:.2f} {ty:.2f}) scale({s:.5f} {-s:.5f})" {a}>'
            f'<path d="{g0["d"]}"/>'
            f'<path transform="translate({g0["advance"] + tracking} 0)" d="{g1["d"]}"/></g>')


def lettering_width(face, height, tracking=-40):
    g0, g1 = GLYPHS[face]["glyphs"]
    y_min = min(g0["bounds"][1], g1["bounds"][1])
    y_max = max(g0["bounds"][3], g1["bounds"][3])
    return height / (y_max - y_min) * (g0["advance"] + tracking + g1["bounds"][2] - g0["bounds"][0])


# ---------------------------------------------------------------------------
# The isometric sheet.

def tile_colour(i, j, n, header=None):
    """Checkerboard: white on even squares, a pastel on odd ones, the pastel
    cycling along the diagonal so neighbours never repeat."""
    if header and j == 0:
        return header
    if (i + j) % 2 == 0:
        return WHITE
    return PASTELS[((i - j) // 2 + i) % len(PASTELS)]


@dataclass
class Sheet:
    cx: float           # centre of the top face
    cy: float
    width: float        # left vertex to right vertex
    n: int = 4          # tiles per side
    thickness: float = 0.0
    raised: bool = False   # tiles as little blocks with grout between them
    header: str | None = None  # colour for the back row, like a header row
    edge: str = "#000000"      # hairline between tiles
    edge_opacity: float = 0.07

    @property
    def s(self):
        return self.width / (2 * self.n * COS30)

    def p(self, i, j, lift=0.0):
        s = self.s
        top_y = self.cy - self.n * s / 2
        return (self.cx + (i - j) * COS30 * s, top_y + (i + j) * 0.5 * s - lift)

    def poly(self, pts, fill, extra=""):
        d = " ".join(f"{x:.2f},{y:.2f}" for x, y in pts)
        return f'<polygon points="{d}" fill="{fill}" {extra}/>'

    def svg(self):
        n, t = self.n, self.thickness
        out = []
        down = lambda q: (q[0], q[1] + t)
        colour = lambda i, j: tile_colour(i, j, n, self.header)
        if not self.raised:
            # Front faces: left-front (lit) and right-front (shaded), one
            # segment per tile so the sides carry the tiles' colours.
            for i in range(n):
                a, b = self.p(i, n), self.p(i + 1, n)
                out.append(self.poly([a, b, down(b), down(a)], shade(colour(i, n - 1), 0.84)))
            for j in range(n):
                a, b = self.p(n, j), self.p(n, j + 1)
                out.append(self.poly([a, b, down(b), down(a)], shade(colour(n - 1, j), 0.70)))
            for i in range(n):
                for j in range(n):
                    out.append(self.poly([self.p(i, j), self.p(i + 1, j), self.p(i + 1, j + 1), self.p(i, j + 1)],
                                         colour(i, j),
                                         f'stroke="{self.edge}" stroke-opacity="{self.edge_opacity}" '
                                         f'stroke-width="{max(0.4, self.s * 0.012):.2f}" stroke-linejoin="round"'))
            # A bright lip along the two front edges of the top face.
            lip = [self.p(0, n), self.p(n, n), self.p(n, 0)]
            out.append(f'<polyline points="{" ".join(f"{x:.2f},{y:.2f}" for x, y in lip)}" fill="none" '
                       f'stroke="#FFFFFF" stroke-opacity="0.7" stroke-width="{max(0.5, self.s * 0.025):.2f}" '
                       'stroke-linejoin="round"/>')
            return "".join(out)

        # Raised tiles: a grout slab, then each tile as a block, back to front.
        grout = "#E7E3EE"
        for i in range(n):
            a, b = self.p(i, n), self.p(i + 1, n)
            out.append(self.poly([a, b, down(b), down(a)], shade(grout, 0.84)))
        for j in range(n):
            a, b = self.p(n, j), self.p(n, j + 1)
            out.append(self.poly([a, b, down(b), down(a)], shade(grout, 0.70)))
        out.append(self.poly([self.p(0, 0), self.p(n, 0), self.p(n, n), self.p(0, n)], grout))
        g, h = 0.09, self.s * 0.16
        for k in range(2 * n - 1):
            for i in range(n):
                j = k - i
                if not 0 <= j < n:
                    continue
                c = colour(i, j)
                a, b = self.p(i + g, j + g, h), self.p(i + 1 - g, j + g, h)
                cc, d = self.p(i + 1 - g, j + 1 - g, h), self.p(i + g, j + 1 - g, h)
                lift = lambda q: (q[0], q[1] + h)
                out.append(self.poly([d, cc, lift(cc), lift(d)], shade(c, 0.86)))
                out.append(self.poly([b, cc, lift(cc), lift(b)], shade(c, 0.72)))
                out.append(self.poly([a, b, cc, d], c))
        return "".join(out)

    def shadow_ellipse(self, rx_frac=0.30, opacity=0.22, colour="#000000", blur_id="soft"):
        rx = self.width * rx_frac
        return (f'<ellipse cx="{self.cx:.2f}" cy="{self.cy:.2f}" rx="{rx:.2f}" ry="{rx * 0.5774:.2f}" '
                f'fill="{colour}" fill-opacity="{opacity}" filter="url(#{blur_id})"/>')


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


def blur(fid, sd):
    return (f'<filter id="{fid}" x="-50%" y="-50%" width="200%" height="200%">'
            f'<feGaussianBlur stdDeviation="{sd}"/></filter>')


def macos_frame(defs, body, bg_top, bg_bottom):
    """Apple template: shadowed squircle tile with a vertical gradient."""
    sigma = 14
    defs = [
        f'<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{bg_top}"/>'
        f'<stop offset="1" stop-color="{bg_bottom}"/></linearGradient>',
        '<linearGradient id="edge" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#000000" stop-opacity="0.03"/>'
        '<stop offset="1" stop-color="#000000" stop-opacity="0.12"/></linearGradient>',
        f'<clipPath id="clip"><path d="{TILE}"/></clipPath>',
        '<filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">'
        f'<feGaussianBlur in="SourceAlpha" stdDeviation="{sigma}"/><feOffset dy="12"/>'
        '<feComponentTransfer><feFuncA type="linear" slope="0.5"/></feComponentTransfer>'
        '<feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>',
        *defs,
    ]
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'<defs>{"".join(defs)}</defs>'
            f'<g filter="url(#shadow)"><path d="{TILE}" fill="url(#bg)"/></g>'
            f'<g clip-path="url(#clip)">{body}</g>'
            f'<path d="{TILE}" fill="none" stroke="url(#edge)" stroke-width="3"/></svg>\n')


def gnome_frame(defs, body):
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128">'
            f'<defs>{"".join(defs)}</defs>{body}</svg>\n')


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

def render(svg_path, size, png_path):
    subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), str(svg_path), "-o", str(png_path)],
                   check=True)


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
