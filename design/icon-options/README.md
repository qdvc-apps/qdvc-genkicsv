# App icon drafts

**E2 was chosen** (2026-12-01); the real icon is in [`../icon/`](../icon/). These
drafts are kept as the record of the review.

Every draft shows the same subject: an isometric square sheet of tiles,
alternating white and pastels, with 元気 floating above it. Each comes in two
versions, adapted to each platform as in the Progress apps:

- `*-macos.svg`: Apple's icon template (1024 × 1024 canvas, 824 × 824
  continuous-corner tile, soft drop shadow), with a coloured backplate.
- `*-gnome.svg`: the GNOME HIG's 128 × 128 grid, no backplate, darker
  "thickness" underneath, and a light halo around the lettering so it reads
  on dark panels too.

| Draft | Idea |
| --- | --- |
| A · Ink on tiles | Pale sky tile, flat checkered slab with the tile colours running down its sides, ink-navy Gothic 元気. |
| B · Sticker | Cream tile, raised tiles with grout like a game board, coral die-cut sticker 元気. |
| C · Mincho at night | Deep indigo tile, 5 × 5 sheet with a slate "header row", moonlit Mincho (serif) 元気. |
| D · Big type | Mint tile, large white 元気 with a teal extrusion over a smaller 3 × 3 sheet. |
| E1 · A with raised tiles, lighter ink | Requested at the first review: A's tile and lettering over B's raised tiles, ink lightened to `#474A64`. |
| E2 · A with raised tiles, lighter still | As E1, ink `#5E6385`. |

`overview.png` shows all of them, and `review-a-e.png` compares A, E1 and E2,
each at 256, 64, 32 and 16 px on light and dark backgrounds. None of the
drafts is legible at 16 px; the chosen one gets hand-tuned 16 and 32 px
artwork (and a GNOME symbolic icon) when it becomes `tools/make_icon.py`.

Regenerate with `python3 tools/make_icon_options.py` (drawing code shared with
the real icon in `tools/iconkit.py`) (needs `rsvg-convert`;
Pillow for the overview sheets). PNG renders go to `png/`, which is not
committed.
