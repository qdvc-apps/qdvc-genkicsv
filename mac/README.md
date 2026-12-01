# 元気CSV for macOS

A native CSV editor for macOS 14 (Sonoma) and later, whose files can become
**元気CSV data sheets**: typed columns with labels, NOT NULL rules,
conditional formatting, saved views, clustering and SQL queries. The data
stays an ordinary CSV file; the extras live in a small JSON file beside it
(`my-data.csv.genki`). The format is in [../docs/FILE_FORMAT.md](../docs/FILE_FORMAT.md),
the requirements in [../docs/REQUIREMENTS.md](../docs/REQUIREMENTS.md).

## What it does

**Any CSV file**

- A grid with a fixed header row and row numbers. Click, drag or Shift-click
  to select cells; click row numbers for whole rows and a heading for a whole
  column. Arrows move (⌘ to the edge, Shift to extend), Tab moves right,
  Page Up and Page Down page.
- Type to replace a cell, press Return or double-click to edit it; Return,
  Tab or Shift-Tab saves and moves on, Esc cancels. Delete clears the
  selection.
- Copy, Cut and Paste work with Numbers and Excel (tab-separated text).
  Pasting one value into a selection fills it; pasting below the last row
  adds rows.
- Insert and delete rows (⌥⌘↑, ⌥⌘↓, ⌘⌫) and columns (⌥⌘←, ⌥⌘→, ⌥⌘⌫), move
  and rename columns; right-click a cell or heading for these and for
  sorting. Everything can be undone.
- Search rows from the toolbar (⌘F); sort by any columns and filter by rules
  in the inspector's View tab.
- The status bar shows the size of the sheet, how many rows are shown, and
  the count, sum and average of the selection.
- Sorting only changes the view, unless Settings ▸ General ▸ "Sorting
  rearranges the rows in the file" is on: then it puts the rows in a new
  order that is saved (undoable; rows keep their exact text).
- Saving is lossless: rows you haven't edited are written back byte for
  byte, and the file keeps its encoding, delimiter and line endings. Change
  them under Sheet ▸ Text Encoding, Delimiter and Line Endings. Sheet ▸
  First Row Is Header decides whether the first row holds titles.

**元気CSV data sheets** (File ▸ Convert to 元気CSV…, or the ✨ toolbar button)

- Conversion proposes a database-friendly name for every column
  (`Customer ID` → `customer_id`) and keeps the old titles as labels.
- The inspector's Column tab (⌥⌘1) sets each column's name, label, type,
  NOT NULL, number format, categories, what collection cells show, and
  conditional formatting (colour scales, duplicates in red, empty cells in
  grey).
- Types: Any, Text, Number, Date, Datetime (with time zone), Local datetime,
  Categorical (choose from a menu), List and Set (of text, numbers, dates or
  datetimes) and Case Notes (dated notes), edited in a popover.
- Categories can each have a colour, shown as a tag in the cell, in the
  menu and on cluster headings ("Colour All" picks pastels). Renaming a
  category renames it in the cells too. A Categorical column can use another
  Categorical column's list ("Same as …") instead of its own.
- A value that doesn't fit its column is refused when you type or paste it.
  Values already in the file that don't fit get a red corner; ⌘' goes to the
  next one.
- The View tab (⌥⌘2) groups rows by a Categorical column (View ▸ Cluster By),
  and saves the sort, filter and clustering as the sheet's default view.
- The Queries tab (⌥⌘3) saves and runs SQL `SELECT` queries on the table
  `sheet`; results open in a window, from which they can be copied or
  exported as CSV.

Try [`../sample/customers.csv`](../sample/), a 元気CSV data sheet with every
column type (and one date that doesn't fit, to show the flag), and
[`../sample/plain-example.csv`](../sample/) to try converting.

**Settings** (元気CSV ▸ Settings…, ⌘,)

- General: whether sorting rearranges the rows in the file (off by
  default), and whether 元気CSV column headings show the column name, the
  label, or both on two lines (the default).
- Fonts: for each data type, the app-wide sans-serif, serif or monospace
  font (numbers, dates and times are monospace by default; the rest
  sans-serif), and which font each of the three is (or the system's: SF Pro,
  New York, SF Mono). Settings apply to every open sheet at once.

## Requirements

- macOS 14 Sonoma or later.
- Xcode 16 or later (free from the Mac App Store); Xcode 26 or later for the
  Liquid Glass look. Full Xcode is needed, not just the Command Line Tools:
  from Xcode 27, SwiftUI's `@State` is a macro whose compiler plugin ships only
  with Xcode.
- No paid Apple Developer account, and no other dependencies (SQLite comes
  with macOS).

## Build and run

From this folder (`mac/`):

```sh
scripts/build-app.sh            # build "build/元気CSV.app" (release)
scripts/build-app.sh --install  # …and copy it to ~/Applications
```

The script uses the newest Xcode installed even when `xcode-select` points
at the Command Line Tools, and records the SDK it built with in the binary,
which is what turns on Liquid Glass. To run or test from the command line,
point the tools at Xcode the same way:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                      # the core's unit tests
swift run                       # build and launch (debug, classic look)
```

The core's tests also run on Linux (`swift test`), apart from SQL.

## Not yet

Find and replace, frozen row numbers when scrolling sideways, a progress bar
while opening very large files, and rewriting a column's values when its type
changes (for example `14/03/2025` → `2025-03-14`) are planned. See
[docs/MAINTENANCE.md](docs/MAINTENANCE.md).
