import Foundation

public struct SortSpec: Equatable {
    public var column: Int
    public var ascending: Bool

    public init(column: Int, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }
}

public struct FilterSpec: Equatable {
    public var column: Int
    public var op: FilterOperator
    public var value: String

    public init(column: Int, op: FilterOperator = .contains, value: String = "") {
        self.column = column
        self.op = op
        self.value = value
    }
}

/// How the sheet is being viewed right now: the session's sort, filter,
/// clustering, search and folded groups. (The default view saved in the
/// sidecar is a `ViewSettings`.)
public struct ViewState: Equatable {
    public var sort: [SortSpec] = []
    public var filter: [FilterSpec] = []
    /// The Categorical column rows are grouped by.
    public var cluster: Int?
    public var search = ""
    /// Group keys whose rows are hidden.
    public var collapsed: Set<String> = []

    public init() {}

    /// Rows appear in file order, all of them, ungrouped.
    public var showsAllRowsInOrder: Bool { sort.isEmpty && filter.isEmpty && cluster == nil && search.isEmpty }

    /// A saved default view, resolved against the sheet's columns; rules for
    /// columns that no longer exist are dropped.
    public init(settings: ViewSettings, sheet: Sheet) {
        sort = settings.sort.compactMap { rule in
            sheet.columnIndex(named: rule.column).map { SortSpec(column: $0, ascending: rule.ascending) }
        }
        filter = settings.filter.compactMap { rule in
            sheet.columnIndex(named: rule.column).map { FilterSpec(column: $0, op: rule.op, value: rule.value) }
        }
        cluster = settings.cluster.flatMap { sheet.columnIndex(named: $0) }
    }

    /// This view as a default view to save.
    public func settings(for sheet: Sheet) -> ViewSettings {
        ViewSettings(
            sort: sort.filter { $0.column < sheet.columnCount }
                .map { SortRule(column: sheet.title($0.column), ascending: $0.ascending) },
            filter: filter.filter { $0.column < sheet.columnCount }
                .map { FilterRule(column: sheet.title($0.column), op: $0.op, value: $0.value) },
            cluster: cluster.flatMap { $0 < sheet.columnCount ? sheet.title($0) : nil })
    }
}

public struct GroupHeader: Equatable {
    /// The value the group's rows share ("" for empty).
    public var key: String
    public var title: String
    public var count: Int
    public var collapsed: Bool
}

/// One line of the grid: a group header or a row of the sheet.
public enum DisplayItem: Equatable {
    case group(GroupHeader)
    case row(Int)

    public var row: Int? {
        if case .row(let r) = self { return r }
        return nil
    }
}

public enum SheetLayout {
    /// The grid's lines for a view: the rows that pass the filter and the
    /// search, sorted, and grouped under headers when clustering.
    public static func items(_ sheet: Sheet, _ view: ViewState) -> [DisplayItem] {
        var rows = Array(0..<sheet.rowCount)
        let filters = view.filter.filter { $0.column < sheet.columnCount }
        let needle = view.search
        if !filters.isEmpty || !needle.isEmpty {
            let specs = filters.map { sheet.spec($0.column) }
            rows = rows.filter { r in
                for (k, f) in filters.enumerated()
                where !matches(sheet.value(r, f.column), spec: specs[k], op: f.op, value: f.value) {
                    return false
                }
                if needle.isEmpty { return true }
                return sheet.rows[r].fields.contains {
                    $0.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
        }

        rows = sorted(rows, in: sheet, by: view.sort)

        guard let c = view.cluster, c < sheet.columnCount else { return rows.map { DisplayItem.row($0) } }
        let spec = sheet.spec(c)
        var buckets: [String: [Int]] = [:]
        for r in rows { buckets[sheet.value(r, c), default: []].append(r) }
        var order: [String] = []
        for category in spec?.categories ?? [] where buckets[category] != nil { order.append(category) }
        let known = Set(order)
        let others = buckets.keys.filter { !$0.isEmpty && !known.contains($0) }
            .sorted { CellKey.compare(.text($0), .text($1)) == .orderedAscending }
        order += others
        if buckets[""] != nil { order.append("") }

        var items: [DisplayItem] = []
        items.reserveCapacity(rows.count + order.count)
        for key in order {
            let members = buckets[key] ?? []
            let collapsed = view.collapsed.contains(key)
            items.append(.group(GroupHeader(key: key, title: key.isEmpty ? "(empty)" : key,
                                            count: members.count, collapsed: collapsed)))
            if !collapsed { items += members.map { DisplayItem.row($0) } }
        }
        return items
    }

    /// Rows (indices into the sheet) in sort order: most significant rule
    /// first, empty values last whichever the direction, ties in file order.
    public static func sorted(_ rows: [Int], in sheet: Sheet, by sort: [SortSpec]) -> [Int] {
        let sorts = sort.filter { $0.column < sheet.columnCount }
        guard !sorts.isEmpty else { return rows }
        var keys: [[CellKey]] = []
        for s in sorts {
            let spec = sheet.spec(s.column)
            var column = Array(repeating: CellKey.empty, count: sheet.rowCount)
            for r in rows { column[r] = sortKey(sheet.value(r, s.column), spec: spec) }
            keys.append(column)
        }
        return rows.sorted { a, b in
            for (k, s) in sorts.enumerated() {
                let ka = keys[k][a], kb = keys[k][b]
                if ka == .empty || kb == .empty {
                    if ka == kb { continue }
                    return kb == .empty
                }
                let r = CellKey.compare(ka, kb)
                if r == .orderedSame { continue }
                return (r == .orderedAscending) == s.ascending
            }
            return a < b
        }
    }

    /// A value's sort key in its column. Plain CSV columns (and Any) sort
    /// numbers as numbers; Categorical columns sort by category order.
    public static func sortKey(_ raw: String, spec: ColumnSpec?) -> CellKey {
        if raw.isEmpty { return .empty }
        guard let spec else { return Values.number(raw).map { CellKey.number($0) } ?? .text(raw) }
        switch spec.type {
        case .any:
            return Values.number(raw).map { CellKey.number($0) } ?? .text(raw)
        case .text, .number, .date, .datetime, .localDatetime:
            return Values.key(raw, kind: spec.type.scalarKind ?? .text)
        case .categorical:
            if let index = spec.categories.firstIndex(of: raw) { return .number(Double(index)) }
            return .text(raw)
        case .list, .set, .caseNotes:
            if Validation.isEmpty(raw, type: spec.type) { return .empty }
            if spec.displayMode == .preview { return .text(Display.text(raw, spec: spec)) }
            return Display.scaleKey(raw, spec: spec).map { CellKey.number($0) } ?? .text(raw)
        }
    }

    /// Whether a value passes a filter rule. Comparisons follow the column's
    /// type (numbers as numbers, dates in time order); text comparisons
    /// ignore case.
    public static func matches(_ raw: String, spec: ColumnSpec?, op: FilterOperator, value: String) -> Bool {
        let empty = Validation.isEmpty(raw, type: spec?.type ?? .any)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        switch op {
        case .isEmpty: return empty
        case .isNotEmpty: return !empty
        case .contains: return value.isEmpty || raw.range(of: value, options: options) != nil
        case .notContains: return value.isEmpty || raw.range(of: value, options: options) == nil
        case .beginsWith: return raw.range(of: value, options: options.union(.anchored)) != nil
        case .endsWith: return raw.range(of: value, options: options.union([.anchored, .backwards])) != nil
        case .equals, .notEquals, .lessThan, .atMost, .greaterThan, .atLeast:
            if value.isEmpty && (op == .equals || op == .notEquals) { return (op == .equals) == empty }
            if empty { return op == .notEquals }
            let result = compare(raw, value, spec: spec)
            switch op {
            case .equals: return result == .orderedSame
            case .notEquals: return result != .orderedSame
            case .lessThan: return result == .orderedAscending
            case .atMost: return result != .orderedDescending
            case .greaterThan: return result == .orderedDescending
            default: return result != .orderedAscending
            }
        }
    }

    /// Compares a stored value with a typed filter value, by the column's
    /// type when both fit it, else as text.
    static func compare(_ raw: String, _ typed: String, spec: ColumnSpec?) -> ComparisonResult {
        var stored = sortKey(raw, spec: spec)
        var wanted: CellKey = .text(typed)
        if let spec, let kind = spec.type.scalarKind, kind != .text {
            let input = Validation.normalise(typed, spec: spec)
            if case .success(let canonical) = input { wanted = Values.key(canonical, kind: kind) }
        } else if spec?.type == .categorical {
            wanted = sortKey(typed, spec: spec)
        } else if spec == nil || spec?.type == .any {
            wanted = sortKey(typed, spec: spec)
        }
        if case .number = stored, case .text = wanted { stored = .text(raw) }
        if case .text = stored, case .number = wanted { wanted = .text(typed) }
        if case .text(let a) = stored, case .text(let b) = wanted {
            return a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
        }
        return CellKey.compare(stored, wanted)
    }
}
