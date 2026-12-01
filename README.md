# 元気CSV (Genki CSV)

Work with CSV data sheets with the power of database tables and
spreadsheets, in a native desktop app. Part of the
[QDVC suite](https://github.com/qdvc-apps).

Open any CSV file and 元気CSV is an elegant native CSV editor. Turn it into a
**元気CSV data sheet** and it gains database-friendly column names with
human-readable labels, column types (text, numbers, dates, categories, lists,
sets and case notes), NOT NULL rules, conditional formatting, saved sorts and
filters, saved SQL queries and clustering by category. The data stays an
ordinary CSV file; everything else lives in a small JSON sidecar beside it
(`my-data.csv` → `my-data.csv.genki`), so other tools can still read the data
and deleting the sidecar loses nothing but the extras.

## Status

Planning done; the macOS app is next. The requirements and decisions are
in [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md); the app icon is in
[design/icon/](design/icon/) (macOS copy in `mac/Resources/`).

Roadmap:

1. Requirements and app icon (done).
2. Native macOS app (Swift, SwiftUI and AppKit).
3. To be decided (a GTK 4 edition is planned for the icon already).

## Repository layout

```
docs/REQUIREMENTS.md          what the app does, decisions and open questions
mac/                          the macOS app (so far: Resources/AppIcon.{svg,icns})
design/icon/                  the app icon: GNOME hicolor set, small-size masters, preview
design/icon-options/          the drafts from the icon review (E2 was chosen)
tools/make_icon.py            draws the app icon for macOS and GNOME (needs rsvg-convert)
tools/make_icon_options.py    redraws the review drafts
tools/iconkit.py              drawing code shared by the two
tools/extract_glyphs.py       one-off: 元気 outlines from Noto CJK → tools/icon_glyphs.json
cursed-knowledge-reports/     reports for qdvc-cursed-knowledge, when there are any
```

## Credits

The lettering in the icon is drawn from the outlines of
[Noto Sans CJK and Noto Serif CJK](https://github.com/notofonts/noto-cjk),
licensed under the SIL Open Font License 1.1.
