import Foundation

/// A colour, 0…1 per channel, independent of any UI framework.
public struct RGB: Equatable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    /// `#RRGGBB` (or `RRGGBB`), as category colours are stored.
    public init?(hexString: String) {
        var s = Substring(hexString.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("#") { s = s.dropFirst() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let value = UInt32(s, radix: 16) else { return nil }
        self.init(hex: value)
    }

    /// `#RRGGBB`, upper case.
    public var hexString: String {
        func byte(_ x: Double) -> String {
            let v = Int((min(1, max(0, x)) * 255).rounded())
            let h = String(v, radix: 16, uppercase: true)
            return h.count == 1 ? "0" + h : h
        }
        return "#" + byte(r) + byte(g) + byte(b)
    }

    func mixed(with other: RGB, _ t: Double) -> RGB {
        if t <= 0 { return self }
        if t >= 1 { return other }
        return RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }
}

/// What a column's values add up to, for drawing: which cells to flag, which
/// values are duplicated, and the extent of the colour scale.
public struct ColumnAnalysis {
    /// Row index → why the value doesn't fit the column.
    public var issues: [Int: String] = [:]
    /// Values that appear more than once (when the column highlights duplicates).
    public var duplicates: Set<String> = []
    /// The lowest and highest scale keys (when the column has a colour scale).
    public var range: ClosedRange<Double>?

    public init() {}

    public static func analyse(_ sheet: Sheet, column: Int) -> ColumnAnalysis {
        var result = ColumnAnalysis()
        guard let spec = sheet.spec(column) else { return result }
        var counts: [String: Int] = [:]
        var lo = Double.infinity
        var hi = -Double.infinity
        for r in 0..<sheet.rowCount {
            let raw = sheet.value(r, column)
            if let issue = Validation.issue(raw, spec: spec) { result.issues[r] = issue }
            if Validation.isEmpty(raw, type: spec.type) { continue }
            if spec.highlightDuplicates { counts[raw, default: 0] += 1 }
            if spec.colourScale != nil, let k = Display.scaleKey(raw, spec: spec) {
                lo = min(lo, k)
                hi = max(hi, k)
            }
        }
        if spec.highlightDuplicates { result.duplicates = Set(counts.filter { $0.value > 1 }.keys) }
        if lo <= hi { result.range = lo...hi }
        return result
    }
}

public enum Display {
    // MARK: Text

    /// A stored value as the grid shows it, on one line.
    public static func text(_ raw: String, spec: ColumnSpec?) -> String {
        guard let spec, !raw.isEmpty else { return singleLine(raw) }
        switch spec.type {
        case .number:
            return formatNumber(raw, decimals: spec.decimals, thousands: spec.thousandsSeparator) ?? raw
        case .list(let kind), .set(let kind):
            guard case .success(let items) = Validation.elements(raw, kind: kind) else { return singleLine(raw) }
            return summary(items, kind: kind, spec: spec)
        case .caseNotes:
            guard case .success(let notes) = Validation.caseNotes(raw) else { return singleLine(raw) }
            return summary(notes, spec: spec)
        default:
            return singleLine(raw)
        }
    }

    static func singleLine(_ s: String) -> String {
        guard s.contains(where: { $0 == "\n" || $0 == "\r" }) else { return s }
        return s.replacingOccurrences(of: "\r\n", with: " ⏎ ")
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .replacingOccurrences(of: "\r", with: " ⏎ ")
    }

    static func summary(_ items: [String], kind: ScalarKind, spec: ColumnSpec) -> String {
        if items.isEmpty { return "" }
        let ordered = items.sorted {
            CellKey.compare(Values.key($0, kind: kind), Values.key($1, kind: kind)) == .orderedAscending
        }
        let show: (String) -> String = { kind == .number
            ? (formatNumber($0, decimals: spec.decimals, thousands: spec.thousandsSeparator) ?? $0) : singleLine($0) }
        switch spec.displayMode {
        case .min: return show(ordered.first!)
        case .max: return show(ordered.last!)
        case .count: return items.count == 1 ? "1 item" : "\(items.count) items"
        case .preview:
            let n = max(1, spec.displayCount)
            let head = items.prefix(n).map(show).joined(separator: ", ")
            return items.count > n ? head + ", …" : head
        }
    }

    static func summary(_ notes: [CaseNote], spec: ColumnSpec) -> String {
        if notes.isEmpty { return "" }
        let byTime = notes.sorted {
            (Values.dateTime($0.at)?.instant ?? 0) < (Values.dateTime($1.at)?.instant ?? 0)
        }
        func line(_ note: CaseNote) -> String {
            let when = String(note.at.prefix(16)).replacingOccurrences(of: "T", with: " ")
            return when + " · " + singleLine(note.text)
        }
        switch spec.displayMode {
        case .min: return line(byTime.first!)
        case .max: return line(byTime.last!)
        case .count: return notes.count == 1 ? "1 note" : "\(notes.count) notes"
        case .preview:
            let n = max(1, spec.displayCount)
            let head = notes.prefix(n).map { singleLine($0.text) }.joined(separator: " · ")
            return notes.count > n ? head + " · …" : head
        }
    }

    // MARK: Numbers

    private static var formatters: [String: NumberFormatter] = [:]

    /// A stored number for display, with the column's decimal places and
    /// thousands separators, in the user's locale; nil if it isn't a number.
    public static func formatNumber(_ raw: String, decimals: Int?, thousands: Bool) -> String? {
        if decimals == nil && !thousands { return Values.isCanonicalNumber(raw) ? raw : nil }
        guard let value = Values.number(raw) else { return nil }
        var places = 0
        if let decimals {
            places = decimals
        } else if let dot = raw.firstIndex(of: ".") {
            places = raw.distance(from: dot, to: raw.endIndex) - 1
        }
        let key = "\(places)|\(thousands)"
        let formatter: NumberFormatter
        if let cached = formatters[key] {
            formatter = cached
        } else {
            formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = places
            formatter.maximumFractionDigits = places
            formatter.usesGroupingSeparator = thousands
            formatters[key] = formatter
        }
        return formatter.string(from: NSNumber(value: value))
    }

    // MARK: Category colours

    /// Colours offered for categories: pastels, as in the app icon.
    public static let categoryPalette = ["#BDEBD3", "#FFD2B3", "#D8CBF6", "#BEDDFB", "#FFEC9E", "#F9C6D7",
                                         "#C9E7E3", "#E8D9C5", "#D5E8B5", "#E0E0E6"]

    /// A Categorical value's colour, if its category has one.
    public static func categoryColour(_ raw: String, spec: ColumnSpec) -> RGB? {
        guard spec.type == .categorical, let hex = spec.categoryColours[raw] else { return nil }
        return RGB(hexString: hex)
    }

    // MARK: Colour scales

    static let green = RGB(hex: 0x8FD19E)
    static let yellow = RGB(hex: 0xFFE58A)
    static let red = RGB(hex: 0xF4A09A)

    /// The number a colour scale places a value by, or nil if it has none.
    public static func scaleKey(_ raw: String, spec: ColumnSpec) -> Double? {
        func number(_ key: CellKey) -> Double? {
            if case .number(let x) = key { return x }
            return nil
        }
        switch spec.type {
        case .number, .date, .datetime, .localDatetime:
            return spec.type.scalarKind.flatMap { number(Values.key(raw, kind: $0)) }
        case .list(let kind), .set(let kind):
            guard case .success(let items) = Validation.elements(raw, kind: kind), !items.isEmpty else { return nil }
            if spec.displayMode == .count { return Double(items.count) }
            let keys = items.compactMap { number(Values.key($0, kind: kind)) }
            switch spec.displayMode {
            case .min: return keys.min()
            case .max: return keys.max()
            default: return keys.first
            }
        case .caseNotes:
            guard case .success(let notes) = Validation.caseNotes(raw), !notes.isEmpty else { return nil }
            if spec.displayMode == .count { return Double(notes.count) }
            let times = notes.compactMap { Values.dateTime($0.at)?.instant }
            return spec.displayMode == .min ? times.min() : times.max()
        default:
            return nil
        }
    }

    /// The colour for a value at position `t` (0 = lowest, 1 = highest).
    public static func colour(_ t: Double, scale: ColourScale) -> RGB {
        let x = min(1, max(0, t))
        let (low, high) = scale == .greenYellowRed ? (green, red) : (red, green)
        return x < 0.5 ? low.mixed(with: yellow, x * 2) : yellow.mixed(with: high, (x - 0.5) * 2)
    }

    /// The scale colour for a value in a column, or nil.
    public static func scaleColour(_ raw: String, spec: ColumnSpec, analysis: ColumnAnalysis) -> RGB? {
        guard let scale = spec.colourScale, let range = analysis.range,
              let k = scaleKey(raw, spec: spec) else { return nil }
        let t = range.upperBound > range.lowerBound ? (k - range.lowerBound) / (range.upperBound - range.lowerBound) : 0.5
        return colour(t, scale: scale)
    }

    // MARK: Selection statistics

    /// Count of non-empty values, and the count and sum of those that are
    /// numbers, for the status bar.
    public static func stats(_ values: [String]) -> (count: Int, numbers: Int, sum: Double) {
        var count = 0, numbers = 0
        var sum = 0.0
        for v in values where !v.isEmpty {
            count += 1
            if let n = Values.number(v) ?? Values.normaliseNumber(v).flatMap(Values.number) {
                numbers += 1
                sum += n
            }
        }
        return (count, numbers, sum)
    }
}
