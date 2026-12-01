import Foundation

/// What a 元気CSV data sheet adds to a CSV file, as held while the sheet is
/// open. `columns` lines up with the CSV's columns; `orphans` are column
/// settings the sidecar has for columns no longer in the CSV (renamed or
/// removed in another app), kept so nothing is lost.
public struct GenkiState: Equatable {
    public var columns: [ColumnSpec]
    public var orphans: [ColumnSpec]
    public var view: ViewSettings
    public var queries: [SavedQuery]

    public init(columns: [ColumnSpec], orphans: [ColumnSpec] = [], view: ViewSettings = ViewSettings(),
                queries: [SavedQuery] = []) {
        self.columns = columns
        self.orphans = orphans
        self.view = view
        self.queries = queries
    }

    public var sidecar: Sidecar { Sidecar(columns: columns + orphans, view: view, queries: queries) }
}

/// A column taken out of a sheet, with everything needed to put it back.
public struct RemovedColumn: Equatable {
    public var title: String?
    /// Each row's value, or nil where the row was too short to have one.
    public var values: [String?]
    public var spec: ColumnSpec?
}

/// An open CSV file, or 元気CSV data sheet: the model every edit goes through.
public struct Sheet {
    public var dialect: CSVDialect
    /// The header record, or nil when the first row isn't treated as one.
    public var header: CSVRecord?
    public var rows: [CSVRecord]
    /// The file's text as read (UTF-8); unchanged records are copied from it
    /// when saving.
    public var text: [UInt8]
    /// The number of columns: the longest record's field count.
    public var columnCount: Int
    /// Set for a 元気CSV data sheet, nil for a plain CSV file.
    public var genki: GenkiState?

    public init(file: CSVFile, firstRowIsHeader: Bool = true) {
        dialect = file.dialect
        text = file.text
        var records = file.records
        if firstRowIsHeader && !records.isEmpty {
            header = records.removeFirst()
        }
        rows = records
        columnCount = max(header?.fields.count ?? 0, records.reduce(0) { max($0, $1.fields.count) })
    }

    /// A new, empty sheet.
    public static func untitled(columns: Int = 3, rows: Int = 5) -> Sheet {
        var sheet = Sheet(file: CSVFile(dialect: CSVDialect(), records: [], text: []))
        sheet.header = CSVRecord((0..<columns).map { "column_\($0 + 1)" })
        sheet.rows = Array(repeating: CSVRecord(Array(repeating: "", count: columns)), count: rows)
        sheet.columnCount = columns
        return sheet
    }

    /// Reads a CSV file and, if there is one, its sidecar.
    public static func load(csv: Data, sidecar: Data?, preferredDelimiter: UInt8? = nil) throws -> Sheet {
        var sheet = Sheet(file: try CSV.read(csv, preferredDelimiter: preferredDelimiter))
        if let sidecar { sheet.attach(try Sidecar.decode(sidecar)) }
        return sheet
    }

    /// Lines the sidecar's column settings up with the CSV's columns, by name.
    public mutating func attach(_ sidecar: Sidecar) {
        if header == nil {
            header = CSVRecord(sidecar.columns.map(\.name))
            columnCount = max(columnCount, sidecar.columns.count)
        }
        var byName: [String: ColumnSpec] = [:]
        var order: [String] = []
        for spec in sidecar.columns where byName[spec.name] == nil {
            byName[spec.name] = spec
            order.append(spec.name)
        }
        let columns = (0..<columnCount).map { c -> ColumnSpec in
            let name = title(c)
            return byName.removeValue(forKey: name) ?? ColumnSpec(name: name)
        }
        let orphans = order.compactMap { byName[$0] }
        genki = GenkiState(columns: columns, orphans: orphans, view: sidecar.view, queries: sidecar.queries)
    }

    // MARK: Reading

    public var isGenki: Bool { genki != nil }
    public var rowCount: Int { rows.count }

    /// The column's title: its header field, or a spreadsheet letter.
    public func title(_ column: Int) -> String {
        if let header {
            return column < header.fields.count ? header.fields[column] : ""
        }
        return ColumnNames.letters(column)
    }

    public var titles: [String] { (0..<columnCount).map(title) }

    public func value(_ row: Int, _ column: Int) -> String {
        let fields = rows[row].fields
        return column < fields.count ? fields[column] : ""
    }

    /// A column's settings as stored in the sidecar (what the inspector edits).
    public func storedSpec(_ column: Int) -> ColumnSpec? {
        guard let genki, column >= 0, column < genki.columns.count else { return nil }
        return genki.columns[column]
    }

    /// A column's settings in effect: for a Categorical column that takes
    /// its categories from another column, that column's categories and
    /// colours (none, if the source can't be found).
    public func spec(_ column: Int) -> ColumnSpec? {
        guard var spec = storedSpec(column) else { return nil }
        if spec.type == .categorical && spec.categoriesFrom != nil {
            if let owner = categorySource(column).owner, let source = storedSpec(owner) {
                spec.categories = source.categories
                spec.categoryColours = source.categoryColours
            } else {
                spec.categories = []
                spec.categoryColours = [:]
            }
        }
        return spec
    }

    /// The column whose own list of categories a Categorical column uses:
    /// itself, or the end of its `categoriesFrom` chain; or why there is none.
    public func categorySource(_ column: Int) -> (owner: Int?, problem: String?) {
        var visited: Set<Int> = [column]
        var current = column
        while let from = storedSpec(current)?.categoriesFrom {
            guard let next = columnIndex(named: from) else {
                return (nil, "“\(from)” isn't a column of this sheet.")
            }
            guard storedSpec(next)?.type == .categorical else {
                return (nil, "“\(from)” isn't a Categorical column.")
            }
            guard visited.insert(next).inserted else {
                return (nil, "These columns take their categories from each other in a loop.")
            }
            current = next
        }
        return (current, nil)
    }

    /// Categorical columns that take their categories from `column`, directly or not.
    public func categoryDependents(of column: Int) -> [Int] {
        guard genki != nil else { return [] }
        return (0..<columnCount).filter { c in
            c != column && storedSpec(c)?.categoriesFrom != nil && categorySource(c).owner == column
        }
    }

    public func columnIndex(named name: String) -> Int? {
        (0..<columnCount).first { title($0) == name }
    }

    // MARK: Cells

    /// Sets a cell; returns the old value.
    @discardableResult
    public mutating func setValue(_ value: String, row: Int, column: Int) -> String {
        let old = self.value(row, column)
        guard old != value else { return old }
        if column >= rows[row].fields.count {
            rows[row].fields.append(contentsOf: Array(repeating: "", count: column + 1 - rows[row].fields.count))
        }
        rows[row].fields[column] = value
        rows[row].source = nil
        if column >= columnCount { growColumns(to: column + 1) }
        return old
    }

    /// Renames a column in the header (and in its settings); returns the old title.
    @discardableResult
    public mutating func setTitle(_ title: String, column: Int) -> String {
        let old = self.title(column)
        if header == nil { header = CSVRecord(titles) }
        if column >= header!.fields.count {
            header!.fields.append(contentsOf: Array(repeating: "", count: column + 1 - header!.fields.count))
        }
        header!.fields[column] = title
        header!.source = nil
        if genki != nil && column < genki!.columns.count {
            genki!.columns[column].name = title
            renameReferences(from: old, to: title)
        }
        return old
    }

    /// Settings that name a column follow it when it's renamed: other
    /// columns' `categoriesFrom`, and the default view's rules.
    private mutating func renameReferences(from old: String, to new: String) {
        guard old != new, genki != nil else { return }
        for k in genki!.columns.indices where genki!.columns[k].categoriesFrom == old {
            genki!.columns[k].categoriesFrom = new
        }
        for k in genki!.view.sort.indices where genki!.view.sort[k].column == old {
            genki!.view.sort[k].column = new
        }
        for k in genki!.view.filter.indices where genki!.view.filter[k].column == old {
            genki!.view.filter[k].column = new
        }
        if genki!.view.cluster == old { genki!.view.cluster = new }
    }

    // MARK: Rows

    /// Inserts records so that they end up at `indices` (ascending, in the
    /// resulting order).
    public mutating func insertRows(_ records: [CSVRecord], at indices: [Int]) {
        for (record, index) in zip(records, indices) {
            rows.insert(record, at: index)
            if record.fields.count > columnCount { growColumns(to: record.fields.count) }
        }
    }

    /// Removes rows (indices ascending); returns them in the same order.
    public mutating func removeRows(at indices: [Int]) -> [CSVRecord] {
        let removed = indices.map { rows[$0] }
        for index in indices.reversed() { rows.remove(at: index) }
        return removed
    }

    /// Puts the rows in a new order: row `i` becomes the old row `order[i]`.
    /// Rows keep their original text, so the file is reordered line for line.
    public mutating func permuteRows(_ order: [Int]) {
        precondition(order.count == rows.count, "a permutation of every row")
        let old = rows
        rows = order.map { old[$0] }
    }

    public func emptyRecord() -> CSVRecord {
        CSVRecord(Array(repeating: "", count: columnCount))
    }

    // MARK: Columns

    private mutating func growColumns(to count: Int) {
        guard count > columnCount else { return }
        let added = count - columnCount
        columnCount = count
        if genki != nil {
            let start = genki!.columns.count
            for k in 0..<added {
                let name = "column_\(start + k + 1)"
                genki!.columns.append(ColumnSpec(name: name))
                if header != nil && header!.fields.count < start + k + 1 {
                    header!.fields.append(name)
                    header!.source = nil
                }
            }
        }
    }

    /// Inserts a column at `column`.
    public mutating func insertColumn(_ removed: RemovedColumn, at column: Int) {
        func insert(into record: inout CSVRecord, _ value: String?) {
            if column <= record.fields.count {
                record.fields.insert(value ?? "", at: column)
                record.source = nil
            } else if let value, !value.isEmpty {
                record.fields.append(contentsOf: Array(repeating: "", count: column - record.fields.count))
                record.fields.append(value)
                record.source = nil
            }
        }
        if header != nil { insert(into: &header!, removed.title ?? "") }
        for r in rows.indices {
            insert(into: &rows[r], r < removed.values.count ? removed.values[r] : nil)
        }
        columnCount += 1
        if genki != nil {
            genki!.columns.insert(removed.spec ?? ColumnSpec(name: removed.title ?? ""), at: column)
        }
    }

    /// A new, empty column, as a RemovedColumn to insert.
    public func newColumn(title: String) -> RemovedColumn {
        RemovedColumn(title: title, values: Array(repeating: nil, count: rows.count),
                      spec: genki == nil ? nil : ColumnSpec(name: title))
    }

    public mutating func removeColumn(at column: Int) -> RemovedColumn {
        func remove(from record: inout CSVRecord) -> String? {
            guard column < record.fields.count else { return nil }
            record.source = nil
            return record.fields.remove(at: column)
        }
        var title: String?
        if header != nil { title = remove(from: &header!) }
        var values: [String?] = []
        values.reserveCapacity(rows.count)
        for r in rows.indices { values.append(remove(from: &rows[r])) }
        columnCount = max(0, columnCount - 1)
        var spec: ColumnSpec?
        if genki != nil && column < genki!.columns.count { spec = genki!.columns.remove(at: column) }
        return RemovedColumn(title: title, values: values, spec: spec)
    }

    public mutating func moveColumn(from source: Int, to destination: Int) {
        guard source != destination else { return }
        let removed = removeColumn(at: source)
        insertColumn(removed, at: destination)
    }

    // MARK: Header and dialect

    /// Treats the first row as the header, or as data. (Plain CSV files only:
    /// a 元気CSV data sheet always has a header.)
    public mutating func setFirstRowIsHeader(_ on: Bool) {
        guard genki == nil else { return }
        if on, header == nil, !rows.isEmpty {
            header = rows.removeFirst()
        } else if !on, let h = header {
            rows.insert(h, at: 0)
            header = nil
        }
    }

    /// Changes how the file is written. A new delimiter or quoting style
    /// means every record has to be encoded afresh.
    public mutating func setDialect(_ new: CSVDialect) {
        if new.delimiter != dialect.delimiter || new.quoteAllFields != dialect.quoteAllFields {
            header?.source = nil
            for r in rows.indices { rows[r].source = nil }
        }
        dialect = new
    }

    // MARK: 元気CSV

    /// Turns the sheet into a 元気CSV data sheet: `names` become the column
    /// titles, and titles that change are kept as labels.
    public mutating func convertToGenki(names: [String]) {
        let oldTitles = header == nil ? nil : titles
        var specs: [ColumnSpec] = []
        for c in 0..<columnCount {
            let name = c < names.count ? names[c] : "column_\(c + 1)"
            var spec = ColumnSpec(name: name)
            if let old = oldTitles?[c], old != name { spec.label = old }
            specs.append(spec)
        }
        if header == nil {
            header = CSVRecord(specs.map(\.name))
        } else {
            for (c, spec) in specs.enumerated() where title(c) != spec.name {
                if c >= header!.fields.count {
                    header!.fields.append(contentsOf: Array(repeating: "", count: c + 1 - header!.fields.count))
                }
                header!.fields[c] = spec.name
                header!.source = nil
            }
        }
        genki = GenkiState(columns: specs)
    }

    // MARK: Saving

    public func csvData() throws -> Data {
        var records: [CSVRecord] = []
        records.reserveCapacity(rows.count + 1)
        if let header { records.append(header) }
        records.append(contentsOf: rows)
        return try CSV.write(records, text: text, dialect: dialect)
    }

    /// The sidecar file's contents, or nil for a plain CSV file.
    public func sidecarData() throws -> Data? {
        guard let genki else { return nil }
        return try genki.sidecar.encoded()
    }
}
