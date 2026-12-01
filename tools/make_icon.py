#!/usr/bin/env python3
"""Generate the 元気CSV app icons (design E2 from the icon review).

An isometric square sheet of raised tiles, alternating white and pastels,
with 元気 floating above it in a soft slate ink (#5E6385), drawn in each
platform's idiom as in the Progress apps:

- macOS: Apple's icon template, as in qdvc-progress-mac (tools/make_icon.py):
  1024 x 1024 canvas, 824 x 824 continuous-corner tile on a pale sky
  gradient, soft drop shadow.
- GNOME: the HIG's 128 x 128 app icon grid, as in qdvc-progress-gtk4: no
  backplate, darker thickness underneath, and a white halo around the
  lettering so it reads on dark panels.

Small sizes are drawn separately, not shrunk. At 32 px the lettering is
larger, blurs (shadows, glows) are dropped because they turn to mud, and the
sheet has flat tiles at the 2:1 "pixel art" angle so its edges step across
whole pixels. At 16 px, where 気 cannot be drawn legibly, the icon shows the
sheet alone. The .icns uses the 16 px artwork for both 16 pt slots and the
32 px artwork for both 32 pt slots, as Apple's icon sets allow; the 1x
renditions of those two sizes are in the classic formats (is32, il32).

    python3 tools/make_icon.py            # writes the files below
    python3 tools/make_icon.py --preview  # also design/icon/preview.png (needs Pillow)

Writes:
  mac/Resources/AppIcon.svg, mac/Resources/AppIcon.icns
  design/icon/macos-32.svg, design/icon/macos-16.svg   (small-size masters)
  design/icon/hicolor/scalable/apps/qdvc.GenkiCSV.svg
  design/icon/gnome-32.svg, design/icon/gnome-16.svg   (small-size masters)
  design/icon/hicolor/32x32/apps/qdvc.GenkiCSV.png
  design/icon/hicolor/16x16/apps/qdvc.GenkiCSV.png
  design/icon/hicolor/symbolic/apps/qdvc.GenkiCSV-symbolic.svg

Needs rsvg-convert (macOS: `brew install librsvg`). The .icns is written
directly (see ".icns writing" below for why 16 and 32 px use the classic
formats), so Apple's iconutil is not needed. The lettering comes from
tools/icon_glyphs.json, so no font is needed either.
"""

import argparse
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from iconkit import (ROOT, Sheet, blur, gnome_frame, lettering, macos_frame,  # noqa: E402
                     render)

APP_ID = "qdvc.GenkiCSV"
MAC_RESOURCES = ROOT / "mac" / "Resources"
DESIGN = ROOT / "design" / "icon"
HICOLOR = DESIGN / "hicolor"

INK = "#5E6385"           # E2's lettering
INK_SMALL = "#50557A"     # a touch darker at 32 px, where thin strokes lose contrast
SKY_TOP, SKY_BOTTOM = "#F4F9FF", "#D3E5F6"
SYMBOLIC = "#2E3436"

# Stronger pastels for the 16 and 32 px artwork, where the review palette
# washes into white: same hues, about twice the saturation.
PASTELS_SMALL = ["#8EDBB5", "#FFB98A", "#B9A3F0", "#94C5F6", "#FFDD5C", "#F4A0BE"]
SIDES_SMALL = (0.74, 0.56)
OUTLINE = "#5E5C64"       # GNOME's dark grey, faint, round the small sheets      # GNOME's symbolic icon colour (recoloured by the theme)


# ---------------------------------------------------------------------------
# macOS

def mac_full():
    sheet = Sheet(512, 676, 640, n=4, thickness=30, raised=True)
    defs = [blur("soft", 18)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 236, 512, 318, {"fill": "#000000", "fill-opacity": "0.13",
                                                     "filter": "url(#soft)"}, dy=16),
            lettering("sans-black", 236, 512, 318, {"fill": INK})]
    return macos_frame(defs, "".join(body), SKY_TOP, SKY_BOTTOM)


def mac_small():
    """32 px: bigger lettering, flat 3 x 3 tiles at 2:1, no blurs."""
    sheet = Sheet(512, 708, 700, n=3, thickness=64, hx=1.0, lip=False, edge_opacity=0.0,
                  palette=PASTELS_SMALL, side_shades=SIDES_SMALL)
    body = [sheet.svg(), lettering("sans-black", 330, 512, 330, {"fill": INK_SMALL})]
    return macos_frame([], "".join(body), SKY_TOP, SKY_BOTTOM)


def mac_tiny():
    """16 px: the sheet alone, large, flat 2:1 tiles."""
    sheet = Sheet(512, 470, 780, n=3, thickness=100, hx=1.0, lip=False, edge_opacity=0.0,
                  palette=PASTELS_SMALL, side_shades=SIDES_SMALL)
    return macos_frame([], sheet.svg(), SKY_TOP, SKY_BOTTOM)


# ---------------------------------------------------------------------------
# GNOME

def gnome_full():
    sheet = Sheet(64, 89, 114, n=4, thickness=6, raised=True)
    defs = [blur("soft", 3)]
    body = [sheet.svg(), sheet.shadow_ellipse(0.17, 0.13),
            lettering("sans-black", 40, 64, 30, {"fill": "none", "stroke": "#FFFFFF", "stroke-width": "5",
                                                  "stroke-linejoin": "round"}),
            lettering("sans-black", 40, 64, 30, {"fill": INK})]
    return gnome_frame(defs, "".join(body))


def gnome_small():
    """32 x 32 canvas: lettering across the top with a 1 px halo, 3 x 3 sheet."""
    sheet = Sheet(16, 23, 29, n=3, thickness=3, hx=1.0, lip=False, edge_opacity=0.0,
                  palette=PASTELS_SMALL, side_shades=SIDES_SMALL)
    body = [sheet.svg(), sheet.outline(OUTLINE, 0.45, 1),
            lettering("sans-black", 13, 16, 8, {"fill": "none", "stroke": "#FFFFFF", "stroke-width": "2",
                                                 "stroke-linejoin": "round"}),
            lettering("sans-black", 13, 16, 8, {"fill": INK_SMALL})]
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">'
            f'{"".join(body)}</svg>\n')


def gnome_tiny():
    """16 x 16 canvas: the sheet alone."""
    sheet = Sheet(8, 6.5, 15, n=3, thickness=3, hx=1.0, lip=False, edge_opacity=0.0,
                  palette=PASTELS_SMALL, side_shades=SIDES_SMALL)
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">'
            f'{sheet.svg()}{sheet.outline(OUTLINE, 0.45, 1)}</svg>\n')


def symbolic():
    """GNOME symbolic icon: one colour, the theme recolours it. The sheet at
    2:1 on the 16 px grid; pastel tiles solid, white tiles at 35 % (GNOME's
    usual secondary opacity), the thickness solid underneath."""
    n, s = 3, 7 / 3                    # 14 px wide, 7 px tall top face
    top = (8.0, 3.0)
    p = lambda i, j: (top[0] + (i - j) * s, top[1] + (i + j) * 0.5 * s)
    out = []
    for i in range(n):
        for j in range(n):
            g = 0.22                   # gap between tiles, in tile units
            pts = [p(i + g, j + g), p(i + 1 - g, j + g), p(i + 1 - g, j + 1 - g), p(i + g, j + 1 - g)]
            op = "" if (i + j) % 2 else ' fill-opacity="0.35"'
            out.append(f'<polygon points="{" ".join(f"{x:.2f},{y:.2f}" for x, y in pts)}"{op}/>')
    # Thickness: the two front faces, 2 px deep, 1 px below the top face.
    l, b, r = p(0, n), p(n, n), p(n, 0)
    d = 1.0
    face = [(l[0], l[1] + d), (b[0], b[1] + d), (r[0], r[1] + d),
            (r[0], r[1] + d + 2), (b[0], b[1] + d + 2), (l[0], l[1] + d + 2)]
    out.append(f'<polygon points="{" ".join(f"{x:.2f},{y:.2f}" for x, y in face)}"/>')
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">'
            f'<g fill="{SYMBOLIC}">{"".join(out)}</g></svg>\n')


# ---------------------------------------------------------------------------
# .icns writing, after qdvc-articulate (commit 6d20951, "Write the 16 and 32 px
# app icon in classic icns formats so small icons are no longer garbled").
#
# 16 and 32 px are written in the classic formats: run-length-encoded RGB
# ("is32", "il32") plus an 8-bit alpha mask ("s8mk", "l8mk"). Every macOS
# version decodes them the same way. Do NOT store PNG under "icp4"/"icp5" for
# those sizes: Apple defines those codes as PNG, JPEG 2000 *or* raw RGB, and
# some drawing paths (Finder's list view, for one) read the PNG bytes as raw
# RGB, which shows as coloured noise at 16 px. Larger sizes are PNG under the
# codes iconutil uses for them.
#
# Each element names its artwork: the 16 pt slots use the 16 px design (the
# sheet alone), the 32 pt slots the 32 px design, the rest the full design.

LEGACY_ELEMENTS = [  # (RGB code, mask code, pixel size, artwork)
    ("is32", "s8mk", 16, "tiny"),    # 16 pt @1x
    ("il32", "l8mk", 32, "small"),   # 32 pt @1x
]
PNG_ELEMENTS = [  # (code, pixel size, artwork)
    ("ic11", 32, "tiny"),    # 16 pt @2x
    ("ic12", 64, "small"),   # 32 pt @2x
    ("ic07", 128, "full"), ("ic13", 256, "full"),   # 128 pt @1x, @2x
    ("ic08", 256, "full"), ("ic14", 512, "full"),   # 256 pt @1x, @2x
    ("ic09", 512, "full"), ("ic10", 1024, "full"),  # 512 pt @1x, @2x
]


def decode_png_rgba(data):
    """Pixels of an 8-bit, non-interlaced RGBA PNG (what rsvg-convert writes)
    as a list of rows of (r, g, b, a). Standard library only."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, idat, header = 8, b"", None
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        pos += 12 + length
    width, height, depth, colour, _, _, interlace = header
    if (depth, colour, interlace) != (8, 6, 0):
        raise ValueError(f"unsupported PNG layout (depth {depth}, colour type {colour}, interlace {interlace})")
    raw = zlib.decompress(idat)
    stride, bpp = width * 4, 4
    rows, previous, i = [], bytearray(stride), 0
    for _ in range(height):
        filter_type = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = previous[x]
            c = previous[x - bpp] if x >= bpp else 0
            if filter_type == 1:
                line[x] = (line[x] + a) & 0xFF
            elif filter_type == 2:
                line[x] = (line[x] + b) & 0xFF
            elif filter_type == 3:
                line[x] = (line[x] + (a + b) // 2) & 0xFF
            elif filter_type == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                predictor = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + predictor) & 0xFF
        rows.append([tuple(line[x:x + 4]) for x in range(0, stride, 4)])
        previous = line
    return rows


def icns_rle(channel):
    """Apple's icns run-length encoding of one colour channel."""
    out, i, n = bytearray(), 0, len(channel)
    while i < n:
        run = 1
        while i + run < n and run < 130 and channel[i + run] == channel[i]:
            run += 1
        if run >= 3:
            out += bytes([0x80 + run - 3, channel[i]])
            i += run
            continue
        start = i
        while i < n and i - start < 128 and not (i + 2 < n and channel[i] == channel[i + 1] == channel[i + 2]):
            i += 1
        out.append(i - start - 1)
        out += channel[start:i]
    return bytes(out)


def legacy_elements(png):
    """(RGB data, mask data) for one classic icon size."""
    pixels = [px for row in decode_png_rgba(png) for px in row]
    # Fully transparent pixels get black RGB, so they compress well and carry no stray colour.
    red = bytes(r if a else 0 for r, _, _, a in pixels)
    green = bytes(g if a else 0 for _, g, _, a in pixels)
    blue = bytes(b if a else 0 for _, _, b, a in pixels)
    mask = bytes(a for *_, a in pixels)
    return icns_rle(red) + icns_rle(green) + icns_rle(blue), mask


def write_icns(svgs, out_path):
    def element(code, data):
        return code.encode("ascii") + struct.pack(">I", len(data) + 8) + data

    chunks = b""
    with tempfile.TemporaryDirectory() as tmp:
        def png(size, art):
            path = Path(tmp) / f"{art}-{size}.png"
            render(svgs[art], size, path)
            return path.read_bytes()

        for rgb_code, mask_code, size, art in LEGACY_ELEMENTS:
            rgb, mask = legacy_elements(png(size, art))
            chunks += element(rgb_code, rgb) + element(mask_code, mask)
        for code, size, art in PNG_ELEMENTS:
            chunks += element(code, png(size, art))
    out_path.write_bytes(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)


# ---------------------------------------------------------------------------

def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


def preview(paths):
    """design/icon/preview.png: every rendition at its real size and enlarged
    8x with no smoothing, on light and dark backgrounds."""
    from PIL import Image, ImageDraw, ImageFont

    def font(size):
        for p in ["/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc", "/System/Library/Fonts/Hiragino Sans GB.ttc"]:
            if Path(p).exists():
                return ImageFont.truetype(p, size, index=0)
        return ImageFont.load_default()

    items = [  # (label, svg, render size, enlarge)
        ("macOS 1024 art @256", paths["mac_full"], 256, 1),
        ("macOS 128", paths["mac_full"], 128, 1),
        ("macOS 64", paths["mac_small"], 64, 1),
        ("macOS 32 px ×4", paths["mac_small"], 32, 4),
        ("macOS 16 px ×8", paths["mac_tiny"], 16, 8),
        ("GNOME 128", paths["gnome_full"], 128, 1),
        ("GNOME 64", paths["gnome_full"], 64, 1),
        ("GNOME 32 px ×4", paths["gnome_small"], 32, 4),
        ("GNOME 16 px ×8", paths["gnome_tiny"], 16, 8),
        ("symbolic 16 px ×8", paths["symbolic"], 16, 8),
    ]
    w, h = 1640, 760
    sheet = Image.new("RGB", (w, h), "#FFFFFF")
    d = ImageDraw.Draw(sheet)
    d.text((24, 16), "元気CSV app icon (E2): every rendition, enlarged ones without smoothing",
           fill="#333333", font=font(20))
    with tempfile.TemporaryDirectory() as tmp:
        for band, bg, fg, y0 in [(0, "#ECECEC", "#333333", 60), (1, "#242424", "#DDDDDD", 410)]:
            d.rectangle([0, y0, w, y0 + 340], fill=bg)
            x = 24
            for k, (label, svg, size, scale) in enumerate(items):
                png = Path(tmp) / f"{k}.png"
                if band == 1 and svg == paths["symbolic"]:
                    light = Path(tmp) / "symbolic-light.svg"
                    light.write_text(svg.read_text().replace(SYMBOLIC, "#FFFFFF"))
                    svg = light
                render(svg, size, png)
                im = Image.open(png).convert("RGBA")
                if scale > 1:
                    im = im.resize((size * scale, size * scale), Image.NEAREST)
                sheet.paste(im, (x, y0 + 40), im)
                d.text((x, y0 + 12), label, fill=fg, font=font(13))
                x += max(im.width, int(d.textlength(label, font=font(13)))) + 24
                if x > w - 140:
                    break
    out = DESIGN / "preview.png"
    sheet.save(out)
    return out


def main():
    parser = argparse.ArgumentParser(description="Generate the 元気CSV app icons.")
    parser.add_argument("--preview", action="store_true", help="also write design/icon/preview.png")
    args = parser.parse_args()
    try:
        subprocess.run(["rsvg-convert", "--version"], check=True, capture_output=True)
    except (OSError, subprocess.CalledProcessError):
        sys.exit("error: rsvg-convert not found (macOS: brew install librsvg)")

    paths = {
        "mac_full": write(MAC_RESOURCES / "AppIcon.svg", mac_full()),
        "mac_small": write(DESIGN / "macos-32.svg", mac_small()),
        "mac_tiny": write(DESIGN / "macos-16.svg", mac_tiny()),
        "gnome_full": write(HICOLOR / "scalable" / "apps" / f"{APP_ID}.svg", gnome_full()),
        "gnome_small": write(DESIGN / "gnome-32.svg", gnome_small()),
        "gnome_tiny": write(DESIGN / "gnome-16.svg", gnome_tiny()),
        "symbolic": write(HICOLOR / "symbolic" / "apps" / f"{APP_ID}-symbolic.svg", symbolic()),
    }
    write_icns({"full": paths["mac_full"], "small": paths["mac_small"], "tiny": paths["mac_tiny"]},
               MAC_RESOURCES / "AppIcon.icns")
    # PNGs for the fixed-size hicolor folders (one file per name per folder,
    # so the icon theme lookup is unambiguous).
    (HICOLOR / "32x32" / "apps").mkdir(parents=True, exist_ok=True)
    (HICOLOR / "16x16" / "apps").mkdir(parents=True, exist_ok=True)
    render(paths["gnome_small"], 32, HICOLOR / "32x32" / "apps" / f"{APP_ID}.png")
    render(paths["gnome_tiny"], 16, HICOLOR / "16x16" / "apps" / f"{APP_ID}.png")
    print("Wrote mac/Resources/AppIcon.{svg,icns} and design/icon/")
    if args.preview:
        print(f"Wrote {preview(paths).relative_to(ROOT)}")


if __name__ == "__main__":
    main()
