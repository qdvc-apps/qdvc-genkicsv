# 元気CSV for macOS: Maintenance Guide

The rule that matters most: **the files are the contract.** What the app
reads and writes is specified in [../../docs/FILE_FORMAT.md](../../docs/FILE_FORMAT.md)
and checked by the core's unit tests. A change to how a value, a record or
the sidecar is written is a format change: update FILE_FORMAT.md and the
tests with it, and remember the GTK 4 edition will read the same files.

## 1. Layout

```
Package.swift                  SwiftPM manifest (no Xcode project)
Sources/GenkiCore/             the model: Foundation only (+ SQLite on macOS)
  CSV.swift                    RFC 4180 reading and lossless writing, dialect detection
  JSONLite.swift               a small exact JSON reader/writer for collection cells
  Values.swift                 numbers, ISO 8601 dates and datetimes, sort keys
  Sidecar.swift                column types and settings, the sidecar's JSON
  ColumnNames.swift            name rules, slugifying, spreadsheet letters
  Sheet.swift                  the open sheet and every edit it supports
  Validation.swift             checking stored values, normalising typed input
  Display.swift                cell text, collection summaries, colour scales, column analysis
  SheetLayout.swift            filter, sort and cluster → the grid's lines
  SQL.swift                    queries on an in-memory SQLite copy
Sources/GenkiCSV/              the AppKit + SwiftUI app
  App.swift                    entry point, document controller, menu bar
  CSVDocument.swift            NSDocument: reads and writes the CSV and its sidecar
  SheetModel.swift             one open sheet: view state, caches, undoable edits
  SheetWindowController.swift  window, toolbar, file-level commands, query results window
  Grid/                        the grid: cell views, heading cell and the controller
  Inspector/                   SwiftUI: inspector tabs, categories, convert sheet, collection editors
  Settings/                    app-wide settings (user defaults) and the Settings window
Tests/GenkiCoreTests/          unit tests for the core
Resources/                     Info.plist and the app icon (from ../tools/make_icon.py)
scripts/build-app.sh           builds and ad-hoc signs "元気CSV.app"
```

`GenkiCore` has no AppKit or SwiftUI imports and builds on Linux, where
`SQL.swift` compiles to nothing (`#if canImport(SQLite3)`). The app target
is declared on macOS only. There are no package dependencies.

Executable, module and file names are ASCII (`GenkiCSV`); only the bundle
(`元気CSV.app`) and what the user sees use 元気.

### 1.0 Toolchain

As in the other QDVC Mac apps (copied from qdvc-progress-mac; keep the blocks
in step): build with full Xcode, because from Xcode 27 SwiftUI's `@State` is
a macro whose plugin ships only with Xcode; `scripts/build-app.sh` picks the
newest Xcode when `xcode-select` points at the Command Line Tools, and
rewrites the SDK version recorded in the binary with `vtool` so the app gets
Liquid Glass. Swift 5 language mode (tools version 5.10).

### 1.1 App icon

Generated, not drawn by hand: `python3 ../tools/make_icon.py` writes
`Resources/AppIcon.svg` and `Resources/AppIcon.icns` (and the GNOME icons in
`../design/icon/`). See `../design/icon/README.md`.

The 16 and 32 px renditions are written in the classic formats (`is32`/`s8mk`,
`il32`/`l8mk`: run-length-encoded RGB plus an alpha mask); larger sizes are
PNG. Don't put PNG under `icp4`/`icp5`: Apple defines those codes as PNG,
JPEG 2000 *or* raw RGB, and Finder's list view reads the PNG bytes as raw
RGB, which shows as a garbled 16 px icon (found and fixed in
[qdvc-articulate](https://github.com/qdvc-apps/qdvc-articulate/commit/6d20951f8fd74b15815335fab082ff754e0e7534)).
Finder caches icons: `scripts/build-app.sh --install` touches the installed
app so Finder picks up a new one; if an old one lingers, run
`killall Finder Dock`.

## 2. How it fits together

### 2.1 Why AppKit documents

Each file is an `NSDocument` (`CSVDocument`), not a SwiftUI `DocumentGroup`
document: saving a 元気CSV data sheet writes two files, and only NSDocument
tells the document where it is saving (`writeSafely(to:ofType:for:)`), so the
sidecar can be written beside the CSV, including on Save As. Saving a plain
CSV file removes a sidecar left at the destination, which would otherwise be
applied to it next time.

`CSVDocument` is exposed to Objective-C as `CSVDocument` (`@objc(...)`), which
is the name in Info.plist's `NSDocumentClass`. Autosave in place is off:
files are written when the user saves, as in other CSV editors.

The app has no nib or storyboard. `AppDelegate.main()` creates the document
controller (`GenkiDocumentController`, which opens a sheet's CSV file when
its `.genki` file is chosen) and builds the menu bar (`MainMenu`).

### 2.2 How a change flows

Everything that changes a sheet goes through `SheetModel`, which owns the
`Sheet` (from GenkiCore), registers the inverse with the document's undo
manager (which also marks the document edited), and tells its observers what
changed: `.structure` (columns or settings: the grid rebuilds its columns),
`.rows` (rows or the view: reload) or `.cells` (values: redraw what's on
screen). The inspector watches the model through `ObservableObject`.

Column analysis (flags, duplicates, colour-scale range) is computed per
column on first use and dropped when the column changes.

Sort, filter and clustering are applied when they change, not after every
edit, so a row you edit doesn't jump away (or vanish from a filter) while
you work on it.

### 2.3 Settings

`AppSettings.shared` holds the app-wide settings in the user defaults (keys
`sortingRearrangesRows`, `headerStyle`, `fontRole.<type>`,
`fontFamily.<role>`) and posts `AppSettings.didChange` whenever one changes;
each grid rebuilds its columns then. Sorting goes through
`SheetModel.sort(_:)`, which either sets the view's sort or, when the setting
is on, permutes the rows (`Sheet.permuteRows`, undoable). A saved default
view's sort always applies as a view.

### 2.4 Categories

`Sheet.storedSpec(_:)` is a column's settings as saved; `Sheet.spec(_:)` is
what's in effect, with an inherited list of categories (`categoriesFrom`)
resolved. Everything that draws, validates, sorts or clusters uses `spec`;
the inspector edits `storedSpec`, so an inherited list is never copied into
a column's own settings.

### 2.5 The grid

An `NSTableView` (view-based) with AppKit's row selection turned off. The
controller keeps a cell cursor and an anchor (the selection is the rectangle
between them), handles the mouse and keyboard itself (`GridTableView` passes
them on), draws selection by updating the cells on screen, and edits a cell
by making its label editable and first responder. Group headers when
clustering are the table's group rows.

## 3. Cursed Knowledge applied

From [qdvc-cursed-knowledge](https://github.com/qdvc-apps/qdvc-cursed-knowledge):

- SwiftUI views get the model as a parameter, never from `@Environment`
  (crashes in separately hosted views: inspectors, popovers, toolbars).
- Bindings into the model ignore writes of unchanged values, and
  `SheetModel.updateSpec` and `setView` do nothing when nothing changed
  (write-back update loops).
- `import Combine` wherever `ObservableObject` or `@Published` appears.
- No core type names that clash with SwiftUI or AppKit (`Grid`, `GridRow`,
  `Table`, `Column`…).
- `MainActor.assumeIsolated` inside undo handlers (as in qdvc-progress-mac).
- Exported CSV is UTF-8 with a byte-order mark, for Excel and Numbers.
- The CSV parser follows RFC 4180, not typical samples.
- No `.offset` layout for hit areas, no SwiftUI `Menu` with `.fixedSize()`
  on long items, and no `DatePicker` for datetimes (it can't show seconds
  on macOS).

## 4. Tests

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
```

The core's tests cover RFC 4180 edge cases and byte-identical round trips
(including BOM, CRLF, Windows-1252 and unnecessary quotes), slugs and name
rules, numbers and ISO 8601 parsing (with time zones and DST), JSON,
validation and input normalisation, collections and case notes, the
sidecar's shape and stability, column matching and orphans, filtering,
sorting and clustering, and SQL (read-only, single statement, UTC
datetimes). The app layer has no automated tests; check it by hand with the
files in `../sample/`.

## 5. Roadmap

- Find and replace (regular expressions), and a replace across a column.
- Rewriting a column's values when its type changes (`14/03/2025` →
  `2025-03-14`), with a preview.
- Opening very large files in the background with a progress bar.
- Row numbers that stay put when scrolling sideways.
- A date picker for Date and Datetime cells.
- The GTK 4 edition, sharing FILE_FORMAT.md, the icon and the sample files.
