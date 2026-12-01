import Foundation

// The sidecar file: `my-data.csv.genki`, JSON, documented in
// docs/FILE_FORMAT.md. It describes the columns, the default view and the
// saved queries; it never holds cell values.

public enum ColumnType: Equatable, Hashable {
    case any, text, number, date, datetime, localDatetime, categorical
    case list(ScalarKind)
    case set(ScalarKind)
    case caseNotes

    /// The kind of value in a single-value column.
    public var scalarKind: ScalarKind? {
        switch self {
        case .text: return .text
        case .number: return .number
        case .date: return .date
        case .datetime: return .datetime
        case .localDatetime: return .localDatetime
        default: return nil
        }
    }

    /// The kind of entry in a List or Set column.
    public var elementKind: ScalarKind? {
        switch self {
        case .list(let k), .set(let k): return k
        default: return nil
        }
    }

    public var isCollection: Bool {
        switch self {
        case .list, .set, .caseNotes: return true
        default: return false
        }
    }

    /// Whether values have a natural order a colour scale can follow.
    public var supportsColourScale: Bool {
        switch self {
        case .number, .date, .datetime, .localDatetime: return true
        case .list(let k), .set(let k): return k != .text
        case .caseNotes: return true
        default: return false
        }
    }

    public var displayName: String {
        switch self {
        case .any: return "Any"
        case .categorical: return "Categorical"
        case .list(let k): return "List of \(k.displayName)"
        case .set(let k): return "Set of \(k.displayName)"
        case .caseNotes: return "Case Notes"
        default: return scalarKind?.displayName ?? "Any"
        }
    }

    /// The `type` value in the sidecar.
    var code: String {
        switch self {
        case .any: return "any"
        case .text: return "text"
        case .number: return "number"
        case .date: return "date"
        case .datetime: return "datetime"
        case .localDatetime: return "localDatetime"
        case .categorical: return "categorical"
        case .list: return "list"
        case .set: return "set"
        case .caseNotes: return "caseNotes"
        }
    }

    init?(code: String, of element: ScalarKind?) {
        switch code {
        case "any": self = .any
        case "text": self = .text
        case "number": self = .number
        case "date": self = .date
        case "datetime": self = .datetime
        case "localDatetime": self = .localDatetime
        case "categorical": self = .categorical
        case "list": self = .list(element ?? .text)
        case "set": self = .set(element ?? .text)
        case "caseNotes": self = .caseNotes
        default: return nil
        }
    }
}

public enum CollectionDisplayMode: String, Codable, CaseIterable {
    case min, max, preview, count

    public var displayName: String {
        switch self {
        case .min: return "Minimum"
        case .max: return "Maximum"
        case .preview: return "Preview"
        case .count: return "Count"
        }
    }
}

public enum ColourScale: String, Codable, CaseIterable {
    case greenYellowRed, redYellowGreen

    public var displayName: String {
        switch self {
        case .greenYellowRed: return "Green – Yellow – Red"
        case .redYellowGreen: return "Red – Yellow – Green"
        }
    }
}

/// Everything the sidecar says about one column.
public struct ColumnSpec: Equatable {
    /// The database-friendly title, as in the CSV's header row.
    public var name: String
    /// The human-readable label, or empty.
    public var label: String = ""
    public var type: ColumnType = .any
    public var notNull = false
    /// Categorical columns: the categories, in order.
    public var categories: [String] = []
    /// Categorical columns: take the categories (and their colours) from
    /// another Categorical column, by name, instead of `categories`.
    public var categoriesFrom: String?
    /// Categorical columns: category → colour, as `#RRGGBB`.
    public var categoryColours: [String: String] = [:]
    /// Number columns: decimal places to show (nil: as stored).
    public var decimals: Int?
    /// Number columns: show thousands separators.
    public var thousandsSeparator = false
    /// Collection columns: what a cell shows.
    public var displayMode: CollectionDisplayMode = .preview
    /// Collection columns in preview mode: how many entries to show.
    public var displayCount = 3
    public var colourScale: ColourScale?
    public var highlightDuplicates = false
    public var highlightEmpty = false
    /// The column's width in the grid, in points.
    public var width: Double?

    public init(name: String, label: String = "") {
        self.name = name
        self.label = label
    }

    /// What the grid's header shows.
    public var title: String { label.isEmpty ? name : label }
}

extension ColumnSpec: Codable {
    enum CodingKeys: String, CodingKey {
        case name, label, type, of, notNull, categories, categoriesFrom, categoryColours, format, display, colourScale
        case highlightDuplicates, highlightEmpty, width
    }

    struct FormatSetting: Codable {
        var decimals: Int?
        var thousandsSeparator: Bool?
    }

    struct DisplaySetting: Codable {
        var mode: CollectionDisplayMode
        var count: Int?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        let code = try c.decodeIfPresent(String.self, forKey: .type) ?? "any"
        let element = try c.decodeIfPresent(ScalarKind.self, forKey: .of)
        guard let t = ColumnType(code: code, of: element) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: c,
                                                   debugDescription: "Unknown column type \"\(code)\"")
        }
        type = t
        notNull = try c.decodeIfPresent(Bool.self, forKey: .notNull) ?? false
        categories = try c.decodeIfPresent([String].self, forKey: .categories) ?? []
        categoriesFrom = try c.decodeIfPresent(String.self, forKey: .categoriesFrom)
        categoryColours = try c.decodeIfPresent([String: String].self, forKey: .categoryColours) ?? [:]
        if let format = try c.decodeIfPresent(FormatSetting.self, forKey: .format) {
            decimals = format.decimals
            thousandsSeparator = format.thousandsSeparator ?? false
        }
        if let display = try c.decodeIfPresent(DisplaySetting.self, forKey: .display) {
            displayMode = display.mode
            displayCount = display.count ?? 3
        }
        colourScale = try c.decodeIfPresent(ColourScale.self, forKey: .colourScale)
        highlightDuplicates = try c.decodeIfPresent(Bool.self, forKey: .highlightDuplicates) ?? false
        highlightEmpty = try c.decodeIfPresent(Bool.self, forKey: .highlightEmpty) ?? false
        width = try c.decodeIfPresent(Double.self, forKey: .width)
    }

    /// Writes only what differs from the defaults, so sidecars stay small
    /// and diff cleanly.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        if !label.isEmpty { try c.encode(label, forKey: .label) }
        try c.encode(type.code, forKey: .type)
        if let k = type.elementKind { try c.encode(k, forKey: .of) }
        if notNull { try c.encode(true, forKey: .notNull) }
        if (type == .categorical && categoriesFrom == nil) || !categories.isEmpty {
            try c.encode(categories, forKey: .categories)
        }
        try c.encodeIfPresent(categoriesFrom, forKey: .categoriesFrom)
        if !categoryColours.isEmpty { try c.encode(categoryColours, forKey: .categoryColours) }
        if decimals != nil || thousandsSeparator {
            try c.encode(FormatSetting(decimals: decimals, thousandsSeparator: thousandsSeparator ? true : nil),
                         forKey: .format)
        }
        if type.isCollection {
            try c.encode(DisplaySetting(mode: displayMode, count: displayMode == .preview ? displayCount : nil),
                         forKey: .display)
        }
        try c.encodeIfPresent(colourScale, forKey: .colourScale)
        if highlightDuplicates { try c.encode(true, forKey: .highlightDuplicates) }
        if highlightEmpty { try c.encode(true, forKey: .highlightEmpty) }
        if let width { try c.encode((width * 10).rounded() / 10, forKey: .width) }
    }
}

public struct SortRule: Codable, Equatable {
    public var column: String
    public var ascending: Bool

    public init(column: String, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }
}

public enum FilterOperator: String, Codable, CaseIterable {
    case equals, notEquals, contains, notContains, beginsWith, endsWith
    case lessThan, atMost, greaterThan, atLeast, isEmpty, isNotEmpty

    public var displayName: String {
        switch self {
        case .equals: return "is"
        case .notEquals: return "is not"
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .beginsWith: return "begins with"
        case .endsWith: return "ends with"
        case .lessThan: return "is less than"
        case .atMost: return "is at most"
        case .greaterThan: return "is greater than"
        case .atLeast: return "is at least"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "is not empty"
        }
    }

    public var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }
}

public struct FilterRule: Codable, Equatable {
    public var column: String
    public var op: FilterOperator
    public var value: String

    public init(column: String, op: FilterOperator, value: String) {
        self.column = column
        self.op = op
        self.value = value
    }
}

/// The default view: applied when the sheet is opened.
public struct ViewSettings: Codable, Equatable {
    public var sort: [SortRule] = []
    public var filter: [FilterRule] = []
    public var cluster: String?

    public init(sort: [SortRule] = [], filter: [FilterRule] = [], cluster: String? = nil) {
        self.sort = sort
        self.filter = filter
        self.cluster = cluster
    }

    enum CodingKeys: String, CodingKey { case sort, filter, cluster }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sort = try c.decodeIfPresent([SortRule].self, forKey: .sort) ?? []
        filter = try c.decodeIfPresent([FilterRule].self, forKey: .filter) ?? []
        cluster = try c.decodeIfPresent(String.self, forKey: .cluster)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !sort.isEmpty { try c.encode(sort, forKey: .sort) }
        if !filter.isEmpty { try c.encode(filter, forKey: .filter) }
        try c.encodeIfPresent(cluster, forKey: .cluster)
    }
}

public struct SavedQuery: Codable, Equatable, Identifiable {
    /// Identifies the query while the app runs; not saved.
    public var id = UUID()
    public var name: String
    public var sql: String

    public init(name: String, sql: String) {
        self.name = name
        self.sql = sql
    }

    enum CodingKeys: String, CodingKey { case name, sql }
}

public enum SidecarError: Error, LocalizedError {
    case newerVersion(Int)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .newerVersion(let v):
            return "This 元気CSV sheet was saved by a newer version of the app (format \(v))."
        case .unreadable(let why):
            return "The 元気CSV sidecar file can't be read: \(why)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .newerVersion: return "Update 元気CSV to open it."
        case .unreadable: return "Fix or remove the .genki file next to the CSV file, then open it again."
        }
    }
}

/// The sidecar file's contents.
public struct Sidecar: Codable, Equatable {
    public static let currentVersion = 1

    public var genkicsv = Sidecar.currentVersion
    public var columns: [ColumnSpec]
    public var view = ViewSettings()
    public var queries: [SavedQuery] = []

    public init(columns: [ColumnSpec], view: ViewSettings = ViewSettings(), queries: [SavedQuery] = []) {
        self.columns = columns
        self.view = view
        self.queries = queries
    }

    enum CodingKeys: String, CodingKey { case genkicsv, columns, view, queries }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genkicsv = try c.decode(Int.self, forKey: .genkicsv)
        columns = try c.decodeIfPresent([ColumnSpec].self, forKey: .columns) ?? []
        view = try c.decodeIfPresent(ViewSettings.self, forKey: .view) ?? ViewSettings()
        queries = try c.decodeIfPresent([SavedQuery].self, forKey: .queries) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(genkicsv, forKey: .genkicsv)
        try c.encode(columns, forKey: .columns)
        try c.encode(view, forKey: .view)
        if !queries.isEmpty { try c.encode(queries, forKey: .queries) }
    }

    public static func decode(_ data: Data) throws -> Sidecar {
        let sidecar: Sidecar
        do {
            sidecar = try JSONDecoder().decode(Sidecar.self, from: data)
        } catch let error as DecodingError {
            throw SidecarError.unreadable(Sidecar.describe(error))
        }
        if sidecar.genkicsv > currentVersion { throw SidecarError.newerVersion(sidecar.genkicsv) }
        return sidecar
    }

    /// Pretty-printed JSON with keys in alphabetical order and a final line
    /// break, so the file is stable from save to save.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(10)
        return data
    }

    static func describe(_ error: DecodingError) -> String {
        switch error {
        case .dataCorrupted(let ctx): return ctx.debugDescription
        case .keyNotFound(let key, _): return "\"\(key.stringValue)\" is missing."
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "unexpected value at \(path.isEmpty ? "the top level" : path)."
        @unknown default: return "\(error)"
        }
    }
}
