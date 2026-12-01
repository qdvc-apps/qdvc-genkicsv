import Foundation

/// The kinds of single value a column, or a collection's entries, can hold.
public enum ScalarKind: String, CaseIterable, Codable {
    case text, number, date, datetime, localDatetime

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .number: return "Number"
        case .date: return "Date"
        case .datetime: return "Datetime"
        case .localDatetime: return "Local datetime"
        }
    }
}

/// A value's position in sort order. Numbers (and dates, as numbers) sort
/// before text, and empty values sort last.
public enum CellKey: Equatable {
    case number(Double)
    case text(String)
    case empty

    private var rank: Int {
        switch self {
        case .number: return 0
        case .text: return 1
        case .empty: return 2
        }
    }

    /// Orders two keys; text compares case-insensitively, with digit runs
    /// compared as numbers ("item 2" before "item 10").
    public static func compare(_ a: CellKey, _ b: CellKey) -> ComparisonResult {
        switch (a, b) {
        case (.number(let x), .number(let y)):
            return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
        case (.text(let x), .text(let y)):
            let r = x.compare(y, options: [.caseInsensitive, .numeric])
            if r != .orderedSame { return r }
            return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
        default:
            return a.rank < b.rank ? .orderedAscending : (a.rank > b.rank ? .orderedDescending : .orderedSame)
        }
    }
}

/// A date and time read from ISO 8601 text.
public struct ParsedDateTime: Equatable {
    /// Days since 1970-01-01.
    public var days: Int
    /// Seconds since midnight, including any fraction.
    public var secondsOfDay: Double
    /// The UTC offset in seconds, or nil for a local (wall-clock) time.
    public var offset: Int?

    /// Seconds since 1970-01-01T00:00:00Z (for a local time, as if it were UTC).
    public var instant: Double { Double(days) * 86_400 + secondsOfDay - Double(offset ?? 0) }
}

public enum Values {
    // MARK: Numbers

    /// A number as stored in the CSV: an optional minus sign, digits, and
    /// optionally a point and more digits (`-1234.5`). No thousands
    /// separators, exponents or leading plus.
    public static func isCanonicalNumber(_ s: String) -> Bool {
        let u = Array(s.utf8)
        var i = 0
        if i < u.count && u[i] == 0x2D { i += 1 }
        let intStart = i
        while i < u.count && u[i] >= 0x30 && u[i] <= 0x39 { i += 1 }
        guard i > intStart else { return false }
        if i == u.count { return true }
        guard u[i] == 0x2E else { return false }
        i += 1
        let fracStart = i
        while i < u.count && u[i] >= 0x30 && u[i] <= 0x39 { i += 1 }
        return i > fracStart && i == u.count
    }

    public static func number(_ s: String) -> Double? {
        isCanonicalNumber(s) ? Double(s) : nil
    }

    /// Reads a number as typed and returns it as stored, or nil. Accepts
    /// surrounding spaces, a leading plus, comma thousands separators in
    /// groups of three (`1,234.5`), `.5` and `5.`.
    public static func normaliseNumber(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespaces)
        var negative = false
        if s.hasPrefix("+") {
            s.removeFirst()
        } else if s.hasPrefix("-") {
            negative = true
            s.removeFirst()
        }
        if s.contains(",") {
            let parts = s.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2 else { return nil }
            let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
            guard groups.count > 1, (1...3).contains(groups[0].count),
                  groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            s = groups.joined() + (parts.count == 2 ? "." + parts[1] : "")
        }
        if s.hasPrefix(".") { s = "0" + s }
        if s.hasSuffix(".") { s.removeLast() }
        let result = (negative ? "-" : "") + s
        guard isCanonicalNumber(result) else { return nil }
        return result == "-0" ? "0" : result
    }

    /// A Double as stored text: integral values without a point.
    public static func numberText(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return String(d)
    }

    // MARK: Calendar arithmetic (proleptic Gregorian, after Howard Hinnant's
    // "chrono-Compatible Low-Level Date Algorithms")

    public static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public static func civilFromDays(_ z0: Int) -> (year: Int, month: Int, day: Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? yoe + era * 400 + 1 : yoe + era * 400, m, d)
    }

    public static func isValidDate(_ y: Int, _ m: Int, _ d: Int) -> Bool {
        guard (1...12).contains(m), d >= 1 else { return false }
        let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return d <= lengths[m - 1]
    }

    // MARK: Dates and times

    /// Reads `width` digits at `i`, advancing it.
    private static func digits(_ u: [UInt8], _ i: inout Int, _ width: Int) -> Int? {
        guard i + width <= u.count else { return nil }
        var v = 0
        for k in i..<(i + width) {
            let c = u[k]
            guard c >= 0x30 && c <= 0x39 else { return nil }
            v = v * 10 + Int(c - 0x30)
        }
        i += width
        return v
    }

    /// Reads `YYYY-MM-DD` at `i`; returns days since 1970-01-01.
    private static func datePart(_ u: [UInt8], _ i: inout Int) -> Int? {
        guard let y = digits(u, &i, 4), i < u.count, u[i] == 0x2D else { return nil }
        i += 1
        guard let m = digits(u, &i, 2), i < u.count, u[i] == 0x2D else { return nil }
        i += 1
        guard let d = digits(u, &i, 2), isValidDate(y, m, d) else { return nil }
        return daysFromCivil(y, m, d)
    }

    /// An ISO 8601 calendar date, `YYYY-MM-DD`; returns days since 1970-01-01.
    public static func date(_ s: String) -> Int? {
        let u = Array(s.utf8)
        var i = 0
        guard let days = datePart(u, &i), i == u.count else { return nil }
        return days
    }

    /// An ISO 8601 date and time in extended format: `YYYY-MM-DD`, then `T`
    /// (or a space), `HH:MM`, optionally `:SS` and a fraction, then optionally
    /// `Z` or an offset (`+01:00`, `+0100` or `+01`).
    public static func dateTime(_ s: String) -> ParsedDateTime? {
        let u = Array(s.utf8)
        var i = 0
        guard let days = datePart(u, &i), i < u.count,
              u[i] == 0x54 || u[i] == 0x74 || u[i] == 0x20 else { return nil }
        i += 1
        guard let h = digits(u, &i, 2), h <= 23, i < u.count, u[i] == 0x3A else { return nil }
        i += 1
        guard let mi = digits(u, &i, 2), mi <= 59 else { return nil }
        var seconds = Double(h * 3600 + mi * 60)
        if i < u.count && u[i] == 0x3A {
            i += 1
            guard let sec = digits(u, &i, 2), sec <= 59 else { return nil }
            seconds += Double(sec)
            if i < u.count && (u[i] == 0x2E || u[i] == 0x2C) {
                i += 1
                var scale = 0.1
                let start = i
                while i < u.count && u[i] >= 0x30 && u[i] <= 0x39 {
                    seconds += Double(u[i] - 0x30) * scale
                    scale /= 10
                    i += 1
                }
                guard i > start else { return nil }
            }
        }
        var offset: Int?
        if i < u.count {
            if u[i] == 0x5A || u[i] == 0x7A {
                offset = 0
                i += 1
            } else if u[i] == 0x2B || u[i] == 0x2D {
                let sign = u[i] == 0x2D ? -1 : 1
                i += 1
                guard let oh = digits(u, &i, 2), oh <= 23 else { return nil }
                var om = 0
                if i < u.count && u[i] == 0x3A {
                    i += 1
                    guard let m = digits(u, &i, 2), m <= 59 else { return nil }
                    om = m
                } else if i + 2 <= u.count {
                    guard let m = digits(u, &i, 2), m <= 59 else { return nil }
                    om = m
                }
                offset = sign * (oh * 3600 + om * 60)
            } else {
                return nil
            }
        }
        guard i == u.count else { return nil }
        return ParsedDateTime(days: days, secondsOfDay: seconds, offset: offset)
    }

    /// A datetime with a UTC offset (the Datetime type).
    public static func isDatetime(_ s: String) -> Bool { dateTime(s)?.offset != nil }

    /// A datetime with no time zone (the Local datetime type).
    public static func isLocalDatetime(_ s: String) -> Bool {
        guard let p = dateTime(s) else { return false }
        return p.offset == nil
    }

    public static func dateText(days: Int) -> String {
        let (y, m, d) = civilFromDays(days)
        return pad(y, 4) + "-" + pad(m, 2) + "-" + pad(d, 2)
    }

    /// `YYYY-MM-DDTHH:MM:SS` plus `±HH:MM` when an offset is given (UTC as
    /// `+00:00`), or plus `Z` when `zulu` is set. Fractions of a second are
    /// dropped.
    public static func dateTimeText(days: Int, secondsOfDay: Int, offset: Int?, zulu: Bool = false) -> String {
        let h = secondsOfDay / 3600, mi = (secondsOfDay % 3600) / 60, s = secondsOfDay % 60
        var out = dateText(days: days) + "T" + pad(h, 2) + ":" + pad(mi, 2) + ":" + pad(s, 2)
        if zulu {
            out += "Z"
        } else if let offset {
            let sign = offset < 0 ? "-" : "+"
            let a = abs(offset)
            out += sign + pad(a / 3600, 2) + ":" + pad((a % 3600) / 60, 2)
        }
        return out
    }

    /// A Datetime value as UTC (`…Z`): how it goes into SQL, where text with
    /// different offsets wouldn't sort in time order.
    public static func utcText(_ s: String) -> String? {
        guard let p = dateTime(s), p.offset != nil else { return nil }
        let instant = Int(p.instant.rounded(.down))
        let days = Int((Double(instant) / 86_400).rounded(.down))
        return dateTimeText(days: days, secondsOfDay: instant - days * 86_400, offset: nil, zulu: true)
    }

    private static func pad(_ v: Int, _ width: Int) -> String {
        let s = String(abs(v))
        return (v < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - s.count)) + s
    }

    // MARK: Reading typed input

    /// A date as typed: `YYYY-MM-DD` (month and day may have one digit), or
    /// `today`.
    public static func normaliseDate(_ input: String, now: Date, timeZone: TimeZone) -> String? {
        let s = input.trimmingCharacters(in: .whitespaces)
        if s.lowercased() == "today" { return dateText(days: localDays(now, timeZone)) }
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, (1...2).contains(parts[1].count), (1...2).contains(parts[2].count),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              isValidDate(y, m, d) else { return nil }
        return dateText(days: daysFromCivil(y, m, d))
    }

    /// A datetime as typed, written in canonical form. For the Datetime type
    /// (`zoned`), a value typed without an offset is taken as local time in
    /// `timeZone` and given that offset; a date alone means midnight; `now`
    /// and `today` work. For the Local datetime type, a value with an offset
    /// is refused.
    public static func normaliseDateTime(_ input: String, zoned: Bool, now: Date, timeZone: TimeZone) -> String? {
        let s = input.trimmingCharacters(in: .whitespaces)
        var days: Int
        var seconds: Int
        var offset: Int?
        switch s.lowercased() {
        case "now":
            let local = now.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: now))
            days = Int((local / 86_400).rounded(.down))
            seconds = Int(local.rounded(.down)) - days * 86_400
        case "today":
            days = localDays(now, timeZone)
            seconds = 0
        default:
            if let dateOnly = normaliseDate(s, now: now, timeZone: timeZone), let d = date(dateOnly) {
                days = d
                seconds = 0
            } else if let p = dateTime(s) {
                days = p.days
                seconds = Int(p.secondsOfDay.rounded(.down))
                offset = p.offset
            } else {
                return nil
            }
        }
        if !zoned {
            return offset == nil ? dateTimeText(days: days, secondsOfDay: seconds, offset: nil) : nil
        }
        if offset == nil {
            let local = Double(days * 86_400 + seconds)
            var guess = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: local))
            guess = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: local - Double(guess)))
            offset = guess
        }
        return dateTimeText(days: days, secondsOfDay: seconds, offset: offset)
    }

    static func localDays(_ now: Date, _ timeZone: TimeZone) -> Int {
        let local = now.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: now))
        return Int((local / 86_400).rounded(.down))
    }

    // MARK: Sort keys

    /// A single value's sort key for a kind; values that don't fit the kind
    /// sort as text, after the ones that do.
    public static func key(_ raw: String, kind: ScalarKind) -> CellKey {
        if raw.isEmpty { return .empty }
        switch kind {
        case .text:
            return .text(raw)
        case .number:
            return number(raw).map { CellKey.number($0) } ?? .text(raw)
        case .date:
            return date(raw).map { CellKey.number(Double($0) * 86_400) } ?? .text(raw)
        case .datetime, .localDatetime:
            return dateTime(raw).map { CellKey.number($0.instant) } ?? .text(raw)
        }
    }
}
