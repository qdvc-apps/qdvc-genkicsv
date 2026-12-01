# 元気CSV — Requirements

Status: **agreed** (2026-12-01; Q1–Q4 decided the same day). The macOS app implements it, except for the items listed under "Not yet" in `mac/README.md`. The file format is specified in `docs/FILE_FORMAT.md`. Items marked **[Proposed]** are
defaults chosen by the assistant where the brief was silent; items marked
**[Decided]** were confirmed by the project owner. Anything here can change
until the macOS build starts.

## 1. The idea

元気CSV (Genki CSV) opens CSV files. A plain CSV file gets an elegant native
CSV editor, in the spirit of [Easy CSV Editor](https://vdt-labs.com/easy-csv-editor/).
The user can turn any CSV file into a **元気CSV data sheet**, which is two
files side by side:

| File | Contents |
| --- | --- |
| `my-data.csv` | The data. Always a valid, ordinary CSV file that any other tool can read. |
| `my-data.csv.genki` | The sidecar: a JSON file describing the columns, formatting, saved views and queries. |

The CSV file stays the source of truth for the data; the sidecar never holds
cell values. Deleting the sidecar turns the sheet back into a plain CSV file
with nothing lost but the extras.

## 2. Plain CSV editing (both modes)

The baseline every file gets, whether or not it has a sidecar.

- A grid with a frozen header row and row numbers, cell editing in place,
  rectangular selection, and copy and paste that interoperates with Numbers
  and Excel (tab-separated text on the pasteboard).
- Insert, delete and move rows and columns; resize columns; undo and redo
  for everything.
- Find and replace, with regular expressions.
- Sort by one or more columns; filter by rules on one or more columns.
- A status bar: row and column counts, and count, sum and average of the
  selection.
- **[Proposed] Lossless round trip.** On opening, detect the encoding
  (UTF-8 with or without BOM, UTF-16, Windows-1252 as a fallback), the
  delimiter (comma, semicolon, tab, pipe), the quote style and the line
  endings, and write them back the same way. A value is never reformatted
  unless the user edits it (leading zeros, `1.50`, `007` all survive). An
  untouched file saved without edits is byte-identical.
- **[Proposed]** Parsing follows [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180)
  (quoted fields with embedded delimiters, newlines and doubled quotes),
  with tolerance only where the RFC is silent, never changing how valid
  input is read (see the Cursed Knowledge entry on parser rules inferred
  from samples).
- **[Proposed]** Large files load in the background with a progress
  indicator. Target: smooth with 100,000 rows × 50 columns, usable with
  1,000,000 rows.

## 3. Turning a CSV into a 元気CSV data sheet

- **Column titles are database-friendly:** **[Proposed]** they match
  `^[a-z_][a-z0-9_]*$`, are at most 63 characters (PostgreSQL's limit), are
  unique within the sheet, and are not SQL keywords (`select`, `order`,
  `group`…).
- **Each column may have a human-readable label**, shown in the grid header.
- **On conversion,** each title that isn't already valid is slugified and
  the original text becomes the column's label. The CSV's header row is
  rewritten with the slugs. **[Proposed]** slugification: Unicode
  compatibility-decompose and drop accents (`Café` → `cafe`), lower-case,
  replace runs of anything else with `_`, trim underscores; prefix `c_` if
  it starts with a digit; append `_` to a keyword (`order` → `order_`);
  `column_N` if nothing is left (for example an all-kanji title such as
  `氏名`); `_2`, `_3`… for duplicates. The conversion dialog shows every
  proposed title for editing before anything is written.
- Converting is undoable until saved, and the app never writes a sidecar for
  a plain CSV the user hasn't converted.

## 4. Column types

Default type: **Any** (no rules, like a plain CSV).

| Type | Stored in the CSV as | Edited with |
| --- | --- | --- |
| Text | the text | text field |
| Number | **[Proposed]** a plain decimal: `.` as the decimal separator, no thousands separators, optional leading `-` (`1234.5`). Display formatting (decimal places, thousands separators) lives in the sidecar. | text field, right-aligned |
| Date | **[Decided]** ISO 8601 calendar date: `2026-12-01` | date picker + typing |
| Datetime | **[Decided]** ISO 8601 with a UTC offset: `2026-12-01T09:30:00+01:00` | date-and-time picker + typing |
| Local datetime | **[Decided]** ISO 8601 with no time zone (wall-clock time): `2026-12-01T09:30:00` | date-and-time picker + typing |
| Categorical | the category's text | combo box over the sidecar's category list |
| List of *T* | a JSON array, e.g. `["Eggs","Bacon","Toast"]`; numbers as JSON numbers, dates as strings | list editor (popover) |
| Set of *T* | a JSON array with no duplicates; **[Proposed]** stored sorted, so saves diff cleanly | list editor (popover) |
| Case Notes | a JSON array of objects, see below | case-notes editor (popover or sheet) |

*T* is Text, Number, Date, Datetime or Local datetime.

**Dates and times [Decided]:** two datetime types, one with a time zone and
one without, both ISO 8601. **[Proposed]** details: the app writes seconds
always and fractional seconds never, and writes UTC as `+00:00`. On reading
it accepts any valid ISO 8601 extended-format value of the right kind (`Z`,
missing seconds, fractional seconds) and leaves it as written until the
cell is edited. The names "Datetime" and "Local datetime" are
provisional.

**[Proposed] Case Notes** are stored in chronological order as
`[{"id":"<UUID, lower-case>","at":"<Datetime, with offset>","text":"…"}]`. New notes get
a fresh UUID and the current date and time.

**[Proposed] Categorical** columns keep an ordered category list in the
sidecar. The order drives sorting and clustering. Typing a value not in the
list offers to add it. Values found in the data on conversion seed the list.

**Collection display.** Each collection column chooses what its cells show:
**MIN**, **MAX**, or a **preview** of the first *N* entries truncated to the
column width (`Eggs, Bacon, Toast, …`). **[Proposed]** also **count**
(`3 items`). For Case Notes, MIN and MAX pick the earliest and latest note
and show its date and the start of its text.

**Empty values.** An empty CSV field is null. **[Proposed]** For
collections, `[]` is also treated as empty.

**Values that don't fit the type [Decided]:** like a database, the app
refuses to store them: an edit that doesn't fit the column's type, or
leaves a NOT NULL cell empty, is rejected with a message saying why.
Invalid values that are already in the file (from conversion, or from
editing the CSV in another tool) are kept as they are and flagged with a
red marker. **[Proposed]** details: the status bar counts flagged cells and
opens a list of them; a paste containing any invalid value is refused as a
whole (one transaction), naming the first offending cell; changing a
column's type (including converting a column to Date or Datetime, which
offers to rewrite recognisable values such as `01/12/2026` in ISO form,
after a preview) is allowed even if some values won't fit, and those
values are then flagged.

## 5. Column rules and formatting

- **NOT NULL:** the column may not be empty (on violation, see
  "Values that don't fit the type" above).
- **Conditional formatting**, any combination per column:
  - **Colour scale**, green-yellow-red or red-yellow-green, over Number,
    Date, Datetime and Local datetime columns (and collections, by their
    displayed MIN/MAX). Palette fixed by the app for now.
  - **Highlight duplicates** in red. **[Proposed]** Empty cells never count
    as duplicates of each other; Text compares exactly (case-sensitive).
  - **Highlight empty cells** in grey.
  - **[Proposed]** When rules overlap: duplicate red wins over empty grey,
    which wins over the colour scale.

## 6. Saved views and queries

- **Default sort and filter** are saved in the sidecar and applied on
  opening. **[Proposed]** Filters are structured rules (column, operator,
  value) combined with AND, built in a sidebar; anything more complex is a
  SQL query.
- **SQL SELECT queries** can be saved by name and run. **[Proposed]** The
  engine is SQLite (built into macOS, no dependency), on an in-memory copy
  of the sheet: Number columns become `REAL`/`INTEGER`; Date and Local
  datetime values stay ISO 8601 text, which sorts and compares correctly;
  Datetime values are converted to UTC (`2026-12-01T08:30:00Z`), because
  text with different offsets doesn't sort in time order; collections stay
  JSON text so `json_each()` works. The grid itself sorts Datetime by the
  actual instant. Only read-only statements run (enforced by SQLite,
  not by inspecting the text). Results open in a read-only result tab that
  can be copied or exported as CSV. **[Decided]** The sheet is always the
  table `sheet` (`SELECT * FROM sheet`), so saved queries survive renaming
  or copying the file. One sheet per query for now.
- **Clustering:** pick a Categorical column to group rows by it, with a
  header per group, as in the brief's `sales_region` example.
  **[Proposed]** groups follow the category order, then values not in the
  list, then `(empty)`; headers show a count and can be collapsed; the sort
  applies within each group; the cluster column can be saved as the
  default.

## 7. The sidecar file

**[Proposed]** JSON, UTF-8, two-space indent, keys in alphabetical order
and defaults left out, so it diffs cleanly in Git. A sketch (the full format
is in `docs/FILE_FORMAT.md`, enforced by tests):

```json
{
  "genkicsv": 1,
  "columns": [
    { "name": "customer_id", "label": "Customer ID", "type": "number", "notNull": true,
      "format": { "decimals": 0 }, "highlight": { "duplicates": true } },
    { "name": "sales_region", "label": "Sales region", "type": "categorical",
      "categories": ["Copenhagen", "Stockholm"] },
    { "name": "favourite_order", "label": "Favourite order", "type": "list", "of": "text",
      "display": { "mode": "preview", "count": 3 } }
  ],
  "view": {
    "sort": [{ "column": "full_name", "ascending": true }],
    "filter": [],
    "cluster": "sales_region",
    "columnWidths": { "full_name": 180 }
  },
  "queries": [
    { "name": "Stockholm customers", "sql": "SELECT * FROM sheet WHERE sales_region = 'Stockholm'" }
  ]
}
```

**[Proposed] Sort, filter and clustering** apply when they change, not
after every edit, so an edited row doesn't jump away while you work on it.

**[Proposed] When the CSV changes outside the app:** columns are matched by
title. A column the sidecar doesn't know becomes Any; a sidecar column
missing from the CSV is kept but flagged, so renaming a column in another
tool doesn't silently lose its settings.

## 8. Platforms and project layout

- **macOS first** (roadmap step 2), then GTK 4 (to be decided). Both share
  this document, the file format and the icon design.
- **[Proposed]** A monorepo: `mac/` for the Swift app (SwiftPM, no Xcode
  project, `scripts/build-app.sh --install` as in the other QDVC Mac apps),
  later `gtk4/`; `docs/` and `design/` at the root are shared.
- **[Proposed] macOS:** SwiftUI app shell, AppKit `NSTableView` grid (SwiftUI's
  `Table` is too slow for large sheets and has known traps in the Cursed
  Knowledge document), macOS 14 or later, one window per sheet with native
  tabs. All parsing, typing, validation, slugifying, sidecar and query logic
  in a `GenkiCore` module with no AppKit or SwiftUI imports, unit-tested.
- **[Proposed] Names:** display name **元気CSV**; ASCII **GenkiCSV** for the
  executable, module and file names, so no build tool ever sees non-ASCII
  paths. Bundle ID `org.qdvc.genkicsv.mac` (as `org.qdvc.progress.mac`);
  GNOME application ID `qdvc.GenkiCSV`.
- **[Proposed] Not sandboxed**, ad-hoc signed, like the other QDVC Mac apps.
  (A sandboxed app could not write `my-data.csv.genki` next to a CSV the
  user opened without declaring it as a related item, `NSIsRelatedItemType`,
  and coordinating writes through `NSFilePresenter`. Worth knowing if the
  app ever goes to the Mac App Store.)
- **[Proposed]** Opening the `.genki` file in Finder opens its CSV.

## 9. App icon

An isometric square sheet of tiles alternating white and pastels, with 元気
floating above it, adapted to each platform as in the Progress apps
(`qdvc-progress-mac` and `qdvc-progress-gtk4`). **[Decided]** Design E2
from the review in `design/icon-options/`: A's pale sky tile over B's raised
tiles, lettering in `#5E6385`. `tools/make_icon.py` draws it for macOS and
GNOME, with separate artwork for 16 and 32 px and a GNOME symbolic icon
(see `design/icon/README.md`).

## 9a. Added after the first macOS build (2026-12-01)

- **[Decided]** A Settings window: sorting does or doesn't rearrange the
  rows in the CSV file (default: doesn't); each data type uses the app-wide
  sans-serif, serif or monospace font; those three fonts can be chosen or
  reset to the system's; 元気CSV headings show the column name, the label,
  or both (default: both).
- **[Decided]** Each category can have a colour.
- **[Decided]** A Categorical column can use another Categorical column's
  categories instead of its own.
- **[Proposed]** Numbers, dates and times default to monospace, other types
  to sans-serif. Renaming a category renames it in the cells of every column
  using the list. Deleting a column whose categories others use gives them
  their own copy. Settings are app-wide (user defaults), not per sheet.
- The small app icon sizes use the classic `is32`/`il32` formats, after
  qdvc-articulate's fix for garbled 16 px icons in Finder.

## 10. Decisions and open questions

| | Question | Answer |
| --- | --- | --- |
| Q1 | Which icon option? | **Decided:** E2, which the owner asked for after the first four drafts: A with B's raised tiles and lighter lettering (section 9). |
| Q2 | What happens to a value that doesn't fit its column's type, or an empty value in a NOT NULL column? | **Decided:** edits are rejected; existing invalid values are kept and flagged (section 4). |
| Q3 | How are Date and Datetime values written in the CSV? | **Decided:** ISO 8601, with two datetime types: with a UTC offset, and without a time zone (section 4). |
| Q4 | What is the sheet's table called in SQL, and can queries reach other sheets? | **Decided:** always `sheet`; one sheet per query for now (section 6). |

## 11. Cursed Knowledge to keep in mind

From [qdvc-cursed-knowledge](https://github.com/qdvc-apps/qdvc-cursed-knowledge),
the entries most likely to bite this project:

- Full Xcode is required (SwiftUIMacros); copy Progress's `build-app.sh`
  block, including the `vtool` SDK rewrite for Liquid Glass.
- `@Environment` lookups crash in separately hosted views (table cells,
  toolbars, popovers, inspectors): pass the model explicitly.
- Bindings that write back unchanged values cause update loops: guard them.
- Add `import Combine` wherever Combine types appear in declarations.
- Core type names can clash with SwiftUI/AppKit/Foundation (`GridRow`):
  check names such as `Table`, `Column`, `Grid`, `Row`, `Cell` before use.
- CSV that Excel or Numbers will open needs a UTF-8 BOM to read accents
  correctly; here, keep whatever the file had (and use a BOM for exports).
- Write parsers from the format's definition (RFC 4180), not from samples.
- A SwiftUI `Menu` sizes to its widest item; `DatePicker` can't show
  seconds on macOS (wrap `NSDatePicker` for Datetime).
