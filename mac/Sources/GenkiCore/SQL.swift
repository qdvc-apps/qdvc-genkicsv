import Foundation

/// The result of a saved query.
public struct QueryResult: Equatable {
    public var columns: [String]
    public var rows: [[String]]

    public init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
    }
}

public struct SQLError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

#if canImport(SQLite3)
import SQLite3

/// Runs SELECT queries on a 元気CSV data sheet, using the SQLite built into
/// macOS on an in-memory copy of the sheet. The sheet is always the table
/// `sheet`. Number columns are numbers; Date and Local datetime values stay
/// ISO 8601 text, which sorts correctly; Datetime values are converted to
/// UTC (`…Z`) because text with different offsets doesn't sort in time
/// order; collections are JSON text, for `json_each()`. Empty values are
/// NULL. Values that don't fit their column go in as they are.
public enum SQL {
    // SQLite's "copy this string now" destructor, which Swift can't name.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public static func run(_ query: String, on sheet: Sheet) throws -> QueryResult {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(":memory:", &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let db = handle else {
            sqlite3_close(handle)
            throw SQLError("Couldn't start SQLite.")
        }
        defer { sqlite3_close(db) }

        try load(sheet, into: db)
        try exec(db, "PRAGMA query_only = 1")

        var statement: OpaquePointer?
        var trailing = ""
        let status = query.withCString { sql -> Int32 in
            var tail: UnsafePointer<CChar>?
            let rc = sqlite3_prepare_v2(db, sql, -1, &statement, &tail)
            if let tail { trailing = String(cString: tail) }
            return rc
        }
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK else { throw SQLError(String(cString: sqlite3_errmsg(db))) }
        guard let stmt = statement else { throw SQLError("There's no query to run.") }
        let rest = trailing.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ";")))
        guard rest.isEmpty else { throw SQLError("Run one statement at a time.") }
        guard sqlite3_stmt_readonly(stmt) != 0 else {
            throw SQLError("Only queries that read the sheet (SELECT) can run here.")
        }

        let count = Int(sqlite3_column_count(stmt))
        let columns = (0..<count).map { String(cString: sqlite3_column_name(stmt, Int32($0))) }
        var rows: [[String]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw SQLError(String(cString: sqlite3_errmsg(db))) }
            var row: [String] = []
            row.reserveCapacity(count)
            for k in 0..<Int32(count) {
                switch sqlite3_column_type(stmt, k) {
                case SQLITE_NULL:
                    row.append("")
                case SQLITE_INTEGER:
                    row.append(String(sqlite3_column_int64(stmt, k)))
                case SQLITE_FLOAT:
                    row.append(Values.numberText(sqlite3_column_double(stmt, k)))
                default:
                    if let text = sqlite3_column_text(stmt, k) {
                        row.append(String(cString: text))
                    } else {
                        row.append("")
                    }
                }
            }
            rows.append(row)
        }
        return QueryResult(columns: columns, rows: rows)
    }

    static func exec(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw SQLError(String(cString: sqlite3_errmsg(db)))
        }
    }

    static func load(_ sheet: Sheet, into db: OpaquePointer) throws {
        let specs = (0..<sheet.columnCount).map { sheet.spec($0) ?? ColumnSpec(name: sheet.title($0)) }
        let declarations = specs.map { "\"\($0.name.replacingOccurrences(of: "\"", with: "\"\""))\" "
            + ($0.type == .number ? "NUMERIC" : "TEXT") }
        guard !declarations.isEmpty else { throw SQLError("The sheet has no columns.") }
        try exec(db, "CREATE TABLE sheet (" + declarations.joined(separator: ", ") + ")")
        try exec(db, "BEGIN")
        let placeholders = Array(repeating: "?", count: specs.count).joined(separator: ", ")
        var insert: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO sheet VALUES (\(placeholders))", -1, &insert, nil) == SQLITE_OK,
              let stmt = insert else {
            throw SQLError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        for r in 0..<sheet.rowCount {
            for (c, spec) in specs.enumerated() {
                let raw = sheet.value(r, c)
                let index = Int32(c + 1)
                if Validation.isEmpty(raw, type: spec.type) {
                    sqlite3_bind_null(stmt, index)
                } else if spec.type == .number, let n = Values.number(raw) {
                    if n == n.rounded(), abs(n) < 9e15, !raw.contains(".") {
                        sqlite3_bind_int64(stmt, index, Int64(n))
                    } else {
                        sqlite3_bind_double(stmt, index, n)
                    }
                } else if spec.type == .datetime, let utc = Values.utcText(raw) {
                    sqlite3_bind_text(stmt, index, utc, -1, transient)
                } else {
                    sqlite3_bind_text(stmt, index, raw, -1, transient)
                }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw SQLError(String(cString: sqlite3_errmsg(db))) }
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        try exec(db, "COMMIT")
    }
}
#endif
