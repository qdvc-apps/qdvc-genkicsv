# 元気CSV file format

Version 1. This is the contract between every edition of the app (macOS now,
GTK 4 later) and anything else that reads or writes 元気CSV data sheets. The
macOS core module (`mac/Sources/GenkiCore`) implements it, and its unit
tests check it. Any change here is a format change: update the tests with it.

A 元気CSV data sheet is two files side by side:

| File | Contents |
| --- | --- |
| `my-data.csv` | The data: an ordinary CSV file. |
| `my-data.csv.genki` | The sidecar: JSON describing the columns, the default view and the saved queries. Never cell values. |

The sidecar's name is the CSV file's full name plus `.genki`. A CSV file
without a sidecar is a plain CSV file. Deleting the sidecar turns a sheet back
into a plain CSV file and loses nothing but the extras. See
[`sample/`](../sample/) for an example of each.

## 1. The CSV file

Read according to [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180), with
tolerance only where it is silent:

- Encodings: UTF-8 with or without a byte-order mark, UTF-16 with a
  byte-order mark, or else Windows-1252.
- Delimiters: comma, semicolon, tab or pipe, detected from the first lines
  (the one that splits the most lines the same number of times), or tab for
  `.tsv` files.
- Line breaks: CRLF, LF or CR. New records use the first kind found.
- A field that starts with `"` is quoted; inside it `""` is a quote, and
  delimiters and line breaks are data. Text after the closing quote, before
  the next delimiter, is kept as data. A quote inside an unquoted field is
  data. A quoted field that never ends is an error.
- Records may have different numbers of fields; they are written back so.

Writing is lossless: a record that hasn't been edited is written back
byte for byte, and the file keeps its encoding, byte-order mark, delimiter,
line endings, and whether its last line ends with a line break. An edited
record is encoded afresh: fields are quoted only when they contain the
delimiter, a quote or a line break (or always, if every field in the file was
quoted). Changing the delimiter re-encodes every record.

In a 元気CSV data sheet the first record is the header, and its fields are the
column names.

## 2. Column names

A column name matches `^[a-z_][a-z0-9_]*$`, has at most 63 characters
(PostgreSQL's limit), is unique in the sheet and is not an
[SQLite keyword](https://www.sqlite.org/lang_keywords.html).

When a CSV file is converted, titles that are already valid names are kept;
the others are slugified, and the original title becomes the column's label:
letters without accents (ß → ss, æ → ae, ø → o), lower case, anything else
replaced by single underscores, trimmed; `c_` in front of a leading digit; `_`
after an SQL keyword; `column_N` (N counting from 1) if nothing is left, as
for a title in kanji only; `_2`, `_3`… to make names unique. The app shows
every proposed name for editing before converting.

## 3. Values

An empty field is null. For collection types, `[]` is null too.

| Type (`type`) | Stored as |
| --- | --- |
| `any` | Anything. |
| `text` | Anything. |
| `number` | Optional `-`, digits, optionally `.` and digits: `-1234.5`. No thousands separators, exponent or `+`. Leading zeros are allowed and kept. |
| `date` | ISO 8601 calendar date `YYYY-MM-DD`. |
| `datetime` | ISO 8601 date and time with a UTC offset. Written as `YYYY-MM-DDTHH:MM:SS±HH:MM` (UTC as `+00:00`); read also with `Z`, `±HHMM`, `±HH`, a space instead of `T`, no seconds, or fractional seconds. |
| `localDatetime` | The same with no offset: wall-clock time, `YYYY-MM-DDTHH:MM:SS`. |
| `categorical` | The category's text, which must be one of the column's `categories`. |
| `list` | A JSON array of entries of kind `of`. |
| `set` | As `list`, with no entry twice; written sorted (numbers and dates in order, text case-insensitively). |
| `caseNotes` | A JSON array of objects `{"id": UUID, "at": datetime, "text": string}`, written in time order with members in that order. |

Collections are compact JSON (no spaces). Entries of kind `number` are JSON
numbers; `text`, `date`, `datetime` and `localDatetime` entries are JSON
strings in the forms above. Only quotes, backslashes and control characters
are escaped; other characters, including `/` and non-Latin text, are written
as themselves. UUIDs are written in lower case.

The app refuses to store a value that doesn't fit its column, or an empty
value in a NOT NULL column. A value that is already in the file and doesn't
fit (from conversion, or from editing the CSV elsewhere) is kept as it is and
flagged.

## 4. The sidecar

UTF-8 JSON, written with two-space indentation, keys in alphabetical order
and a final line break, so it is stable from save to save. Settings at their
default values are left out. Unknown keys are ignored when reading (and not
kept when the app saves).

```json
{
  "columns" : [
    {
      "highlightDuplicates" : true,
      "label" : "Customer ID",
      "name" : "customer_id",
      "notNull" : true,
      "type" : "number"
    }
  ],
  "genkicsv" : 1,
  "queries" : [
    {
      "name" : "Spend by region",
      "sql" : "SELECT sales_region, SUM(spend) FROM sheet GROUP BY 1"
    }
  ],
  "view" : {
    "cluster" : "sales_region",
    "sort" : [ { "ascending" : true, "column" : "full_name" } ]
  }
}
```

### Top level

| Key | Value |
| --- | --- |
| `genkicsv` | The format version, `1`. Required. An app refuses a sidecar with a higher version. |
| `columns` | Column settings, in the CSV's column order. |
| `view` | The default view: applied when the sheet is opened. |
| `queries` | Saved SQL queries, in order. Left out when there are none. |

### Columns

Columns are matched to the CSV's header by `name`, not by position. When the
app renames a column, it also updates `categoriesFrom` and the default view's
rules that name it. When it deletes a column whose categories others use,
those columns get their own copy of the list first. A CSV
column with no settings is `any`. Settings for a name no longer in the CSV
(renamed or deleted in another app) are kept and written back after the
others, so nothing is lost.

| Key | Value | Default |
| --- | --- | --- |
| `name` | The column's name, as in the header. Required. | |
| `label` | Human-readable label shown in the grid's header. | none |
| `type` | One of the types in section 3. | `any` |
| `of` | For `list` and `set`: `text`, `number`, `date`, `datetime` or `localDatetime`. | `text` |
| `notNull` | `true` if the column may not be empty. | `false` |
| `categories` | For `categorical`: the categories, in order (always written for this type, unless `categoriesFrom` is set). | `[]` |
| `categoriesFrom` | For `categorical`: the name of another `categorical` column whose categories (and their colours) this column uses instead of its own. It may itself use another column's; a loop, or a name that isn't a `categorical` column, gives the column no categories. | none |
| `categoryColours` | For `categorical`: an object from category to colour, `"#RRGGBB"` (sRGB), e.g. `{"Copenhagen": "#BDEBD3"}`. Categories without an entry have no colour. | `{}` |
| `format` | For `number`: `{"decimals": n, "thousandsSeparator": true}`, either part optional; decimals to show, rounding for display only. | as stored |
| `display` | For collections (always written): `{"mode": "min" \| "max" \| "preview" \| "count", "count": n}`; `count` only for `preview`: how many entries to show. | `preview`, 3 |
| `colourScale` | `greenYellowRed` or `redYellowGreen`: colours from the lowest value to the highest. | none |
| `highlightDuplicates` | `true` to highlight values that appear more than once, in red. | `false` |
| `highlightEmpty` | `true` to highlight empty cells in grey. | `false` |
| `width` | The column's width in the grid, in points. | app's choice |

For collections, MIN and MAX mean the smallest and largest entry (for case
notes, the earliest and latest note); colour scales and sorting follow what
the cell shows.

### View

| Key | Value |
| --- | --- |
| `sort` | `[{"column": name, "ascending": bool}]`, most significant first. Empty values sort last either way. |
| `filter` | `[{"column": name, "op": operator, "value": text}]`; a row is shown if it matches every rule. Operators: `equals`, `notEquals`, `contains`, `notContains`, `beginsWith`, `endsWith`, `lessThan`, `atMost`, `greaterThan`, `atLeast`, `isEmpty`, `isNotEmpty`. Comparisons follow the column's type; text comparisons ignore case and accents. |
| `cluster` | The name of a `categorical` column to group rows by: groups in category order, then other values, then empty. |

Rules naming a column that no longer exists are ignored.

### Queries

| Key | Value |
| --- | --- |
| `name` | The query's name. |
| `sql` | One SQLite `SELECT` statement. |

Queries run on a copy of the sheet in SQLite, as the table **`sheet`**, so a
saved query keeps working when the file is renamed. Number columns are
numbers; `date` and `localDatetime` values are ISO 8601 text (which sorts
correctly); `datetime` values are converted to UTC (`…Z`), because text with
different offsets doesn't sort in time order; collections are JSON text, for
`json_each()`; null values are `NULL`; values that don't fit their column go in
as text. Only statements that read are allowed.
