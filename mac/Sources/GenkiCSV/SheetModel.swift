import AppKit
import Combine
import GenkiCore

/// A cell, by its row in the sheet (not its line in the grid) and column.
struct CellRef: Hashable {
    var row: Int
    var column: Int
}

/// What changed, so the grid redraws only what it must.
enum SheetChange {
    /// Columns, header or column settings: rebuild the grid's columns.
    case structure
    /// Rows added or removed, or the view changed: reload the grid.
    case rows
    /// Values changed in place.
    case cells([CellRef])
}

enum InspectorTab: String, CaseIterable {
    case column = "Column"
    case view = "View"
    case queries = "Queries"
}

/// One open sheet: the data, the session's view of it, and every edit, each
/// registered with the document's undo manager. Everything that changes the
/// sheet goes through here. (Kept in one file because Swift's `private(set)`
/// doesn't reach extensions in other files.)
@MainActor
final class SheetModel: ObservableObject {
    private(set) var sheet: Sheet
    /// The grid's lines: rows, and group headers when clustering.
    private(set) var items: [DisplayItem] = []
    @Published private(set) var view = ViewState()
    /// The column the inspector shows.
    @Published var selectedColumn: Int?
    @Published var inspectorTab: InspectorTab = .column
    /// Bumped on every change, so SwiftUI views reading the sheet refresh.
    @Published private(set) var revision = 0

    weak var undoManager: UndoManager?
    /// Query result windows, kept open while the sheet is.
    var resultWindows: [NSWindowController] = []

    private var analyses: [Int: ColumnAnalysis] = [:]
    private var observers: [UUID: (SheetChange) -> Void] = [:]

    init(sheet: Sheet, undoManager: UndoManager?) {
        self.sheet = sheet
        self.undoManager = undoManager
        if let genki = sheet.genki { view = ViewState(settings: genki.view, sheet: sheet) }
        items = SheetLayout.items(sheet, view)
        if sheet.columnCount > 0 { selectedColumn = 0 }
    }

    // MARK: Observing

    func observe(_ handler: @escaping (SheetChange) -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        return id
    }

    func unobserve(_ id: UUID) { observers[id] = nil }

    private func notify(_ change: SheetChange) {
        revision += 1
        for handler in observers.values { handler(change) }
    }

    private func structureChanged() {
        analyses.removeAll()
        if let c = selectedColumn, c >= sheet.columnCount { selectedColumn = sheet.columnCount > 0 ? sheet.columnCount - 1 : nil }
        items = SheetLayout.items(sheet, view)
        notify(.structure)
    }

    private func rowsChanged() {
        analyses.removeAll()
        items = SheetLayout.items(sheet, view)
        notify(.rows)
    }

    // MARK: Reading

    var isGenki: Bool { sheet.genki != nil }
    var columnCount: Int { sheet.columnCount }
    var queries: [SavedQuery] { sheet.genki?.queries ?? [] }

    /// A column's settings in effect (inherited categories resolved).
    func spec(_ column: Int) -> ColumnSpec? { sheet.spec(column) }

    /// A column's settings as stored: what the inspector edits.
    func storedSpec(_ column: Int) -> ColumnSpec? { sheet.storedSpec(column) }

    /// What the grid's header shows for a column.
    func heading(_ column: Int) -> String { spec(column)?.title ?? sheet.title(column) }

    func analysis(_ column: Int) -> ColumnAnalysis {
        if let cached = analyses[column] { return cached }
        let result = ColumnAnalysis.analyse(sheet, column: column)
        analyses[column] = result
        return result
    }

    func issue(row: Int, column: Int) -> String? {
        isGenki ? analysis(column).issues[row] : nil
    }

    /// How many values don't fit their column, in the whole sheet.
    var issueCount: Int {
        guard isGenki else { return 0 }
        return (0..<sheet.columnCount).reduce(0) { $0 + analysis($1).issues.count }
    }

    /// The first flagged cell after `after` (in grid order), wrapping round.
    func nextIssue(after: (line: Int, column: Int)?) -> (line: Int, column: Int)? {
        guard isGenki, !items.isEmpty, sheet.columnCount > 0 else { return nil }
        let total = items.count * sheet.columnCount
        var position = after.map { $0.line * sheet.columnCount + $0.column } ?? -1
        for _ in 0..<total {
            position = (position + 1) % total
            let line = position / sheet.columnCount, column = position % sheet.columnCount
            if let row = items[line].row, analysis(column).issues[row] != nil { return (line, column) }
        }
        return nil
    }

    // MARK: Undo

    private func registerUndo(_ action: String, _ body: @escaping (SheetModel) -> Void) {
        guard let undoManager else { return }
        // The handler isn't main-actor isolated in the SDK, though undo runs on
        // the main thread (the same pattern as qdvc-progress-mac).
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { body(target) }
        }
        undoManager.setActionName(action)
    }

    // MARK: Cells

    /// Stores what was typed into a cell, normalised for its column; returns
    /// why it was refused, or nil.
    func commit(_ input: String, row: Int, column: Int) -> String? {
        switch Validation.normalise(input, spec: spec(column)) {
        case .failure(let error):
            return error.message
        case .success(let value):
            // Unchanged: nothing to undo, and the document stays clean.
            if value == sheet.value(row, column) { return nil }
            setCells([CellRef(row: row, column: column): value], action: "Typing")
            return nil
        }
    }

    /// Sets several cells as one undoable change.
    func setCells(_ values: [CellRef: String], action: String) {
        guard !values.isEmpty else { return }
        let columnsBefore = sheet.columnCount
        var old: [CellRef: String] = [:]
        for (ref, value) in values { old[ref] = sheet.setValue(value, row: ref.row, column: ref.column) }
        registerUndo(action) { $0.setCells(old, action: action) }
        if sheet.columnCount != columnsBefore {
            structureChanged()
            return
        }
        for column in Set(values.keys.map(\.column)) { analyses[column] = nil }
        notify(.cells(Array(values.keys)))
    }

    // MARK: Rows

    func insertRows(at index: Int, count: Int = 1) {
        let records = Array(repeating: sheet.emptyRecord(), count: count)
        restoreRows(records, at: Array(index..<(index + count)), action: count == 1 ? "Insert Row" : "Insert Rows")
    }

    func appendRows(_ count: Int) { insertRows(at: sheet.rowCount, count: count) }

    func removeRows(_ indices: [Int], action: String = "Delete Rows") {
        let sorted = Array(Set(indices)).sorted()
        guard !sorted.isEmpty else { return }
        let removed = sheet.removeRows(at: sorted)
        registerUndo(action) { $0.restoreRows(removed, at: sorted, action: action) }
        rowsChanged()
    }

    private func restoreRows(_ records: [CSVRecord], at indices: [Int], action: String) {
        sheet.insertRows(records, at: indices)
        registerUndo(action) { $0.removeRows(indices, action: action) }
        rowsChanged()
    }

    // MARK: Columns

    /// A column title not yet used: `column_N`.
    private func newColumnTitle() -> String {
        let used = Set(sheet.titles)
        var n = sheet.columnCount + 1
        while used.contains("column_\(n)") { n += 1 }
        return "column_\(n)"
    }

    func insertColumn(at column: Int) {
        insertColumn(sheet.newColumn(title: newColumnTitle()), at: column, action: "Insert Column")
    }

    private func insertColumn(_ removed: RemovedColumn, at column: Int, action: String) {
        sheet.insertColumn(removed, at: column)
        remapViewColumns { $0 >= column ? $0 + 1 : $0 }
        registerUndo(action) { $0.removeColumn(at: column, action: action) }
        selectedColumn = column
        structureChanged()
    }

    func removeColumn(at column: Int, action: String = "Delete Column") {
        guard column < sheet.columnCount else { return }
        // Columns that take their categories from this one get their own
        // copy first (undone together with the deletion).
        let name = sheet.title(column)
        let direct = (0..<sheet.columnCount).filter { $0 != column && sheet.storedSpec($0)?.categoriesFrom == name }
        for dependent in direct {
            if var spec = sheet.storedSpec(dependent), let effective = sheet.spec(dependent) {
                spec.categories = effective.categories
                spec.categoryColours = effective.categoryColours
                spec.categoriesFrom = nil
                updateSpec(dependent, spec, action: action)
            }
        }
        let removed = sheet.removeColumn(at: column)
        remapViewColumns { $0 == column ? nil : ($0 > column ? $0 - 1 : $0) }
        registerUndo(action) { $0.insertColumn(removed, at: column, action: action) }
        structureChanged()
    }

    func moveColumn(from source: Int, to destination: Int) {
        guard source != destination, source < sheet.columnCount, destination < sheet.columnCount else { return }
        sheet.moveColumn(from: source, to: destination)
        remapViewColumns { c in
            if c == source { return destination }
            if source < destination, c > source, c <= destination { return c - 1 }
            if source > destination, c >= destination, c < source { return c + 1 }
            return c
        }
        registerUndo("Move Column") { $0.moveColumn(from: destination, to: source) }
        selectedColumn = destination
        structureChanged()
    }

    /// Renames a column; returns why the name was refused, or nil.
    func renameColumn(_ column: Int, to name: String) -> String? {
        let old = sheet.title(column)
        guard name != old else { return nil }
        if isGenki {
            let others = sheet.titles.enumerated().filter { $0.offset != column }.map(\.element)
            if let problem = ColumnNames.problem(with: name, others: others) { return problem }
        } else if sheet.header == nil {
            return "This file has no header row. Choose Sheet ▸ First Row Is Header to name its columns."
        }
        sheet.setTitle(name, column: column)
        registerUndo("Rename Column") { _ = $0.renameColumn(column, to: old) }
        structureChanged()
        return nil
    }

    private func remapViewColumns(_ map: (Int) -> Int?) {
        var v = view
        v.sort = v.sort.compactMap { s in map(s.column).map { SortSpec(column: $0, ascending: s.ascending) } }
        v.filter = v.filter.compactMap { f in map(f.column).map { FilterSpec(column: $0, op: f.op, value: f.value) } }
        v.cluster = v.cluster.flatMap(map)
        view = v
        if let c = selectedColumn { selectedColumn = map(c) }
    }

    // MARK: Column settings (元気CSV)

    /// Changes a column's settings. Writing the same settings back does
    /// nothing, so controls that echo their value can't start an update loop.
    func updateSpec(_ column: Int, _ new: ColumnSpec, action: String = "Change Column") {
        guard var genki = sheet.genki, column < genki.columns.count, genki.columns[column] != new else { return }
        var spec = new
        spec.name = genki.columns[column].name
        if spec.type == .categorical, genki.columns[column].type != .categorical, spec.categories.isEmpty,
           spec.categoriesFrom == nil {
            spec.categories = distinctValues(column)
        }
        genki.columns[column] = spec
        setGenki(genki, action: action)
    }

    /// The column that owns the list of categories `column` uses (itself,
    /// or the column it inherits them from).
    func categoryOwner(_ column: Int) -> Int? { sheet.categorySource(column).owner }

    /// Adds a category (at the end) to the list a Categorical column uses,
    /// which may be another column's.
    func addCategory(_ category: String, column: Int) {
        guard let owner = categoryOwner(column), var spec = storedSpec(owner),
              !spec.categories.contains(category) else { return }
        spec.categories.append(category)
        updateSpec(owner, spec, action: "Add Category")
    }

    /// Renames a category in its owner's list, and in the cells of every
    /// column that uses that list; returns why not, or nil.
    func renameCategory(_ old: String, to new: String, owner: Int) -> String? {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != old else { return nil }
        guard var spec = storedSpec(owner), let k = spec.categories.firstIndex(of: old) else { return nil }
        if name.isEmpty { return "A category needs a name." }
        if spec.categories.contains(name) { return "There's already a category called “\(name)”." }
        spec.categories[k] = name
        if let colour = spec.categoryColours.removeValue(forKey: old) { spec.categoryColours[name] = colour }
        updateSpec(owner, spec, action: "Rename Category")
        var cells: [CellRef: String] = [:]
        for column in [owner] + sheet.categoryDependents(of: owner) {
            for row in 0..<sheet.rowCount where sheet.value(row, column) == old {
                cells[CellRef(row: row, column: column)] = name
            }
        }
        setCells(cells, action: "Rename Category")
        return nil
    }

    /// Gives the categories without a colour one from the palette.
    func colourAllCategories(owner: Int) {
        guard var spec = storedSpec(owner) else { return }
        var used = Set(spec.categoryColours.values)
        var palette = Display.categoryPalette.filter { !used.contains($0) }
        for category in spec.categories where spec.categoryColours[category] == nil {
            if palette.isEmpty { palette = Display.categoryPalette }
            let colour = palette.removeFirst()
            spec.categoryColours[category] = colour
            used.insert(colour)
        }
        updateSpec(owner, spec, action: "Colour Categories")
    }

    /// The column's distinct non-empty values, in sort order.
    func distinctValues(_ column: Int) -> [String] {
        var seen = Set<String>()
        for r in 0..<sheet.rowCount {
            let v = sheet.value(r, column)
            if !v.isEmpty { seen.insert(v) }
        }
        return seen.sorted { CellKey.compare(.text($0), .text($1)) == .orderedAscending }
    }

    private func setGenki(_ genki: GenkiState?, action: String) {
        let old = sheet.genki
        sheet.genki = genki
        registerUndo(action) { $0.setGenki(old, action: action) }
        structureChanged()
    }

    /// Remembers a column's width (saved with the sheet; not undoable).
    func setWidth(_ width: Double, column: Int) {
        guard sheet.genki != nil, column < sheet.genki!.columns.count else { return }
        sheet.genki!.columns[column].width = width
    }

    // MARK: Converting

    func convertToGenki(names: [String]) {
        let header = sheet.header, genki = sheet.genki
        sheet.convertToGenki(names: names)
        registerUndo("Convert to 元気CSV") { $0.restore(header: header, genki: genki, action: "Convert to 元気CSV") }
        structureChanged()
    }

    /// Turns the sheet back into a plain CSV file; the sidecar is deleted
    /// when it's saved. Column names stay in the header row.
    func convertToPlain() {
        restore(header: sheet.header, genki: nil, action: "Convert to Plain CSV")
    }

    private func restore(header: CSVRecord?, genki: GenkiState?, action: String) {
        let oldHeader = sheet.header, oldGenki = sheet.genki
        sheet.header = header
        sheet.genki = genki
        registerUndo(action) { $0.restore(header: oldHeader, genki: oldGenki, action: action) }
        structureChanged()
    }

    // MARK: File format

    func setFirstRowIsHeader(_ on: Bool) {
        guard !isGenki, (sheet.header != nil) != on else { return }
        sheet.setFirstRowIsHeader(on)
        registerUndo(on ? "Use First Row as Header" : "Use First Row as Data") { $0.setFirstRowIsHeader(!on) }
        structureChanged()
    }

    func setDialect(_ dialect: CSVDialect, action: String) {
        let old = sheet.dialect
        guard dialect != old else { return }
        sheet.setDialect(dialect)
        registerUndo(action) { $0.setDialect(old, action: action) }
        notify(.rows)
    }

    // MARK: Views

    /// Changes the session's view; does nothing if it's unchanged.
    func setView(_ new: ViewState) {
        guard new != view else { return }
        view = new
        items = SheetLayout.items(sheet, view)
        notify(.rows)
    }

    /// Sorts the way Settings says: by rearranging the rows in the file, or
    /// (the default) only in the view.
    func sort(_ sort: [SortSpec]) {
        if AppSettings.shared.sortingRearrangesRows {
            sortRows(by: sort)
        } else {
            setSort(sort)
        }
    }

    /// Rearranges the rows in the file into sort order (undoable). Rows keep
    /// their exact text, so the saved file only changes in its line order.
    func sortRows(by sort: [SortSpec]) {
        let order = SheetLayout.sorted(Array(0..<sheet.rowCount), in: sheet, by: sort)
        guard order != Array(0..<sheet.rowCount) else { return }
        permuteRows(order, action: "Sort Rows")
    }

    private func permuteRows(_ order: [Int], action: String) {
        sheet.permuteRows(order)
        var inverse = Array(repeating: 0, count: order.count)
        for (k, old) in order.enumerated() { inverse[old] = k }
        registerUndo(action) { $0.permuteRows(inverse, action: action) }
        rowsChanged()
    }

    func setSort(_ sort: [SortSpec]) {
        var v = view
        v.sort = sort
        setView(v)
    }

    func toggleGroup(_ key: String) {
        var v = view
        if v.collapsed.contains(key) { v.collapsed.remove(key) } else { v.collapsed.insert(key) }
        setView(v)
    }

    func setAllGroups(collapsed: Bool) {
        var v = view
        v.collapsed = collapsed ? Set(items.compactMap { item -> String? in
            if case .group(let g) = item { return g.key }
            return nil
        }) : []
        setView(v)
    }

    func saveViewAsDefault() {
        guard var genki = sheet.genki else { return }
        genki.view = view.settings(for: sheet)
        setGenki(genki, action: "Save View as Default")
    }

    func revertToDefaultView() {
        guard let genki = sheet.genki else { return }
        var v = ViewState(settings: genki.view, sheet: sheet)
        v.search = view.search
        setView(v)
    }

    var hasDefaultView: Bool { sheet.genki.map { $0.view != ViewSettings() } ?? false }

    // MARK: Queries

    func saveQuery(_ query: SavedQuery) {
        guard var genki = sheet.genki else { return }
        if let k = genki.queries.firstIndex(where: { $0.id == query.id }) {
            guard genki.queries[k] != query else { return }
            genki.queries[k] = query
        } else {
            genki.queries.append(query)
        }
        setGenki(genki, action: "Save Query")
    }

    func deleteQuery(_ id: SavedQuery.ID) {
        guard var genki = sheet.genki else { return }
        genki.queries.removeAll { $0.id == id }
        setGenki(genki, action: "Delete Query")
    }

    func runQuery(_ sql: String) throws -> QueryResult {
        try SQL.run(sql, on: sheet)
    }

    // MARK: Reverting

    /// Replaces everything with the sheet as read from disk (Revert to Saved).
    func replaceSheet(_ new: Sheet) {
        sheet = new
        view = new.genki.map { ViewState(settings: $0.view, sheet: new) } ?? ViewState()
        structureChanged()
    }
}
