"""Shared drawing code for the 元気CSV icons.

Used by tools/make_icon.py (the real icon) and tools/make_icon_options.py
(the drafts kept from the icon review). Everything here returns SVG source
as strings; rendering needs rsvg-convert (macOS: `brew install librsvg`).
"""

import json
import math
import subprocess
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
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

def tile_colour(i, j, n, header=None, palette=None):
    """Checkerboard: white on even squares, a pastel on odd ones, the pastel
    cycling along the diagonal so neighbours never repeat."""
    if header and j == 0:
        return header
    if (i + j) % 2 == 0:
        return WHITE
    palette = palette or PASTELS
    return palette[((i - j) // 2 + i) % len(palette)]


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
    # Horizontal run per unit of drop is hx / 0.5: COS30 is true isometric
    # (30 degree edges); 1.0 gives the 2:1 "pixel art" angle, whose edges step
    # cleanly across whole pixels at 16 and 32 px.
    hx: float = COS30
    lip: bool = True
    palette: list | None = None     # pastels; None for PASTELS
    side_shades: tuple = (0.84, 0.70)  # left-front, right-front face shading

    @property
    def s(self):
        return self.width / (2 * self.n * self.hx)

    def p(self, i, j, lift=0.0):
        s = self.s
        top_y = self.cy - self.n * s / 2
        return (self.cx + (i - j) * self.hx * s, top_y + (i + j) * 0.5 * s - lift)

    def poly(self, pts, fill, extra=""):
        d = " ".join(f"{x:.2f},{y:.2f}" for x, y in pts)
        return f'<polygon points="{d}" fill="{fill}" {extra}/>'

    def svg(self):
        n, t = self.n, self.thickness
        out = []
        down = lambda q: (q[0], q[1] + t)
        colour = lambda i, j: tile_colour(i, j, n, self.header, self.palette)
        lit, shaded = self.side_shades
        if not self.raised:
            # Front faces: left-front (lit) and right-front (shaded), one
            # segment per tile so the sides carry the tiles' colours.
            for i in range(n):
                a, b = self.p(i, n), self.p(i + 1, n)
                out.append(self.poly([a, b, down(b), down(a)], shade(colour(i, n - 1), lit)))
            for j in range(n):
                a, b = self.p(n, j), self.p(n, j + 1)
                out.append(self.poly([a, b, down(b), down(a)], shade(colour(n - 1, j), shaded)))
            for i in range(n):
                for j in range(n):
                    out.append(self.poly([self.p(i, j), self.p(i + 1, j), self.p(i + 1, j + 1), self.p(i, j + 1)],
                                         colour(i, j),
                                         f'stroke="{self.edge}" stroke-opacity="{self.edge_opacity}" '
                                         f'stroke-width="{max(0.4, self.s * 0.012):.2f}" stroke-linejoin="round"'))
            if not self.lip:
                return "".join(out)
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

    def outline(self, colour, opacity, width):
        """A line round the whole silhouette (top face and front faces), to
        keep the sheet's edge on a background of the same lightness."""
        n, t = self.n, self.thickness
        pts = [self.p(0, 0), self.p(n, 0), (self.p(n, 0)[0], self.p(n, 0)[1] + t),
               (self.p(n, n)[0], self.p(n, n)[1] + t), (self.p(0, n)[0], self.p(0, n)[1] + t), self.p(0, n)]
        d = " ".join(f"{x:.2f},{y:.2f}" for x, y in pts)
        return (f'<polygon points="{d}" fill="none" stroke="{colour}" stroke-opacity="{opacity}" '
                f'stroke-width="{width}" stroke-linejoin="round"/>')

    def shadow_ellipse(self, rx_frac=0.30, opacity=0.22, colour="#000000", blur_id="soft"):
        rx = self.width * rx_frac
        return (f'<ellipse cx="{self.cx:.2f}" cy="{self.cy:.2f}" rx="{rx:.2f}" ry="{rx * 0.5774:.2f}" '
                f'fill="{colour}" fill-opacity="{opacity}" filter="url(#{blur_id})"/>')


# ---------------------------------------------------------------------------
# Frames and filters.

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


# ---------------------------------------------------------------------------
# Rendering.

def render(svg_path, size, png_path):
    subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), str(svg_path), "-o", str(png_path)],
                   check=True)
