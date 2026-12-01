#!/usr/bin/env python3
"""Extract the outlines of 元気 from Noto CJK into tools/icon_glyphs.json.

The icon generator (tools/make_icon_options.py) draws the two characters as
plain SVG paths, so the icons never depend on a font being installed where
they are rendered. This script only needs to run again if the typefaces
change; its output is committed.

    python3 tools/extract_glyphs.py [--fonts-dir /usr/share/fonts/opentype/noto]

Needs fontTools (`pip install fonttools`) and the Noto Sans CJK and Noto
Serif CJK collections (Debian/Ubuntu: `apt install fonts-noto-cjk`;
macOS: https://github.com/notofonts/noto-cjk). The fonts are licensed under
the SIL Open Font License 1.1, which permits embedding their outlines in
artwork such as an icon.
"""

import argparse
import json
from pathlib import Path

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTCollection

TEXT = "元気"
ROOT = Path(__file__).resolve().parents[1]

# Face name -> (collection file, index of the Japanese member).
FACES = {
    "sans-black": ("NotoSansCJK-Black.ttc", 0),
    "sans-bold": ("NotoSansCJK-Bold.ttc", 0),
    "serif-black": ("NotoSerifCJK-Black.ttc", 0),
}


def extract(path, index):
    font = TTCollection(str(path)).fonts[index]
    glyph_set = font.getGlyphSet()
    cmap = font.getBestCmap()
    upm = font["head"].unitsPerEm
    glyphs = []
    for ch in TEXT:
        name = cmap[ord(ch)]
        pen = SVGPathPen(glyph_set)
        glyph_set[name].draw(pen)
        bounds = BoundsPen(glyph_set)
        glyph_set[name].draw(bounds)
        glyphs.append({
            "char": ch,
            "d": pen.getCommands(),
            "advance": glyph_set[name].width,
            "bounds": bounds.bounds,  # xMin, yMin, xMax, yMax in font units, y up
        })
    return {"unitsPerEm": upm, "glyphs": glyphs}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--fonts-dir", default="/usr/share/fonts/opentype/noto")
    args = parser.parse_args()
    out = {face: extract(Path(args.fonts_dir) / f, i) for face, (f, i) in FACES.items()}
    target = ROOT / "tools" / "icon_glyphs.json"
    target.write_text(json.dumps(out, indent=1) + "\n")
    print(f"Wrote {target.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
