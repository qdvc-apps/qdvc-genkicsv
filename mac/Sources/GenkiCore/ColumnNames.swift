import Foundation

/// Database-friendly column titles: what they may be, and how other titles
/// are turned into them.
public enum ColumnNames {
    /// PostgreSQL's identifier limit, so names work in any common database.
    public static let maxLength = 63

    /// SQLite's keywords (https://www.sqlite.org/lang_keywords.html), which
    /// would need quoting in every query.
    public static let reserved: Set<String> = [
        "abort", "action", "add", "after", "all", "alter", "always", "analyze", "and", "as", "asc",
        "attach", "autoincrement", "before", "begin", "between", "by", "cascade", "case", "cast", "check",
        "collate", "column", "commit", "conflict", "constraint", "create", "cross", "current",
        "current_date", "current_time", "current_timestamp", "database", "default", "deferrable",
        "deferred", "delete", "desc", "detach", "distinct", "do", "drop", "each", "else", "end", "escape",
        "except", "exclude", "exclusive", "exists", "explain", "fail", "filter", "first", "following",
        "for", "foreign", "from", "full", "generated", "glob", "group", "groups", "having", "if", "ignore",
        "immediate", "in", "index", "indexed", "initially", "inner", "insert", "instead", "intersect",
        "into", "is", "isnull", "join", "key", "last", "left", "like", "limit", "match", "materialized",
        "natural", "no", "not", "nothing", "notnull", "null", "nulls", "of", "offset", "on", "or", "order",
        "others", "outer", "over", "partition", "plan", "pragma", "preceding", "primary", "query", "raise",
        "range", "recursive", "references", "regexp", "reindex", "release", "rename", "replace",
        "restrict", "returning", "right", "rollback", "row", "rows", "savepoint", "select", "set", "table",
        "temp", "temporary", "then", "ties", "to", "transaction", "trigger", "unbounded", "union",
        "unique", "update", "using", "vacuum", "values", "view", "virtual", "when", "where", "window",
        "with", "without",
    ]

    /// Letters that don't decompose into a base letter plus an accent.
    static let transliterations: [Character: String] = [
        "ß": "ss", "æ": "ae", "ø": "o", "œ": "oe", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i",
    ]

    /// Why a name isn't allowed, or nil if it is. `others` are the sheet's
    /// other column names.
    public static func problem(with name: String, others: [String] = []) -> String? {
        if name.isEmpty { return "A column name can't be empty." }
        if name.count > maxLength { return "A column name can have at most \(maxLength) characters." }
        let u = Array(name.utf8)
        let first = u[0]
        guard (first >= 0x61 && first <= 0x7A) || first == 0x5F else {
            return "A column name must start with a lower-case letter (a–z) or an underscore."
        }
        guard u.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x5F }) else {
            return "A column name can only use lower-case letters (a–z), digits and underscores, like customer_id."
        }
        if reserved.contains(name) { return "\"\(name)\" is an SQL keyword; try \"\(name)_\"." }
        if others.contains(name) { return "Another column is already called \"\(name)\"." }
        return nil
    }

    public static func isValid(_ name: String) -> Bool { problem(with: name) == nil }

    /// A title as a column name: accents dropped, lower case, anything else
    /// replaced by underscores; may be empty (for example for a title in
    /// kanji only).
    public static func slugify(_ title: String) -> String {
        var source = ""
        for ch in title.lowercased() { source += transliterations[ch] ?? String(ch) }
        let folded = source.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive],
                                    locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var pendingUnderscore = false
        for scalar in folded.unicodeScalars {
            let v = scalar.value
            let isAlnum = (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39)
            let isUpper = v >= 0x41 && v <= 0x5A
            if isAlnum || isUpper {
                if pendingUnderscore && !out.isEmpty { out += "_" }
                pendingUnderscore = false
                out.unicodeScalars.append(isUpper ? Unicode.Scalar(v + 32)! : scalar)
            } else if v == 0x5F {
                pendingUnderscore = true
            } else if !scalar.properties.isAlphabetic || scalar.isASCII {
                // Spaces, punctuation and symbols separate words. Letters
                // from other scripts are dropped without a separator, so
                // "顧客ID" becomes "id".
                pendingUnderscore = true
            }
        }
        if let first = out.unicodeScalars.first, first.value >= 0x30 && first.value <= 0x39 { out = "c_" + out }
        if out.count > maxLength {
            out = String(out.prefix(maxLength))
            while out.hasSuffix("_") { out.removeLast() }
        }
        if reserved.contains(out) { out += "_" }
        return out
    }

    /// Names for a sheet's columns, given their current titles: a title
    /// that is already a valid, unused name is kept; others are slugified,
    /// falling back to `column_N` (N counting from 1), and made unique with
    /// `_2`, `_3`….
    public static func propose(for titles: [String]) -> [String] {
        var used = Set<String>()
        var names: [String] = []
        // Keep valid titles first, so a later duplicate gets the suffix.
        var keep = Array(repeating: false, count: titles.count)
        for (k, t) in titles.enumerated() where isValid(t) && !used.contains(t) {
            keep[k] = true
            used.insert(t)
        }
        for (k, t) in titles.enumerated() {
            if keep[k] {
                names.append(t)
                continue
            }
            var base = slugify(t)
            if base.isEmpty { base = "column_\(k + 1)" }
            var candidate = base
            var n = 2
            while used.contains(candidate) {
                let suffix = "_\(n)"
                candidate = String(base.prefix(maxLength - suffix.count)) + suffix
                n += 1
            }
            used.insert(candidate)
            names.append(candidate)
        }
        return names
    }

    /// Spreadsheet-style column letters: A … Z, AA, AB, ….
    public static func letters(_ index: Int) -> String {
        var n = index + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(Character(Unicode.Scalar(UInt8(65 + r)))) + s
            n = (n - 1) / 26
        }
        return s
    }
}
