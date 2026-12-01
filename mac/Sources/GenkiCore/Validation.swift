import Foundation

/// One entry in a Case Notes cell.
public struct CaseNote: Equatable, Identifiable {
    /// A UUID, lower case.
    public var id: String
    /// A Datetime (with UTC offset).
    public var at: String
    public var text: String

    public init(id: String = UUID().uuidString.lowercased(), at: String, text: String) {
        self.id = id
        self.at = at
        self.text = text
    }
}

public struct CellInputError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Validation {
    /// Whether a stored value counts as empty: no text, or an empty collection.
    public static func isEmpty(_ raw: String, type: ColumnType) -> Bool {
        if raw.isEmpty { return true }
        return type.isCollection && raw.trimmingCharacters(in: .whitespaces) == "[]"
    }

    // MARK: Checking stored values

    /// Why a stored value doesn't fit its column, or nil if it does.
    public static func issue(_ raw: String, spec: ColumnSpec) -> String? {
        if isEmpty(raw, type: spec.type) {
            return spec.notNull ? "This column is NOT NULL, so it can't be empty." : nil
        }
        switch spec.type {
        case .any, .text:
            return nil
        case .number:
            return Values.isCanonicalNumber(raw) ? nil : "Not a number as stored (like 1234.5)."
        case .date:
            return Values.date(raw) != nil ? nil : "Not a date (YYYY-MM-DD)."
        case .datetime:
            return Values.isDatetime(raw) ? nil : "Not a datetime with a UTC offset (like 2026-12-01T09:30:00+01:00)."
        case .localDatetime:
            return Values.isLocalDatetime(raw) ? nil : "Not a local datetime (like 2026-12-01T09:30:00)."
        case .categorical:
            return spec.categories.contains(raw) ? nil : "Not one of this column's categories."
        case .list(let kind):
            switch elements(raw, kind: kind) {
            case .success: return nil
            case .failure(let e): return e.message
            }
        case .set(let kind):
            switch elements(raw, kind: kind) {
            case .success(let items):
                return Set(items).count == items.count ? nil : "A set can't hold the same entry twice."
            case .failure(let e):
                return e.message
            }
        case .caseNotes:
            switch caseNotes(raw) {
            case .success(let notes):
                return Set(notes.map(\.id)).count == notes.count ? nil : "Two case notes have the same ID."
            case .failure(let e):
                return e.message
            }
        }
    }

    // MARK: Typed input

    /// A value as typed into a cell, in the form it's stored, or why it
    /// can't be stored. Text and Any are stored exactly as typed.
    public static func normalise(_ input: String, spec: ColumnSpec?, now: Date = Date(),
                                 timeZone: TimeZone = .current) -> Result<String, CellInputError> {
        guard let spec else { return .success(input) }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = spec.type
        let freeText = type == .any || type == .text
        let empty = freeText ? input.isEmpty : isEmpty(trimmed, type: type)
        if empty {
            return spec.notNull ? .failure(CellInputError("This column is NOT NULL, so it can't be empty."))
                                : .success("")
        }
        switch type {
        case .any, .text:
            return .success(input)
        case .number:
            guard let n = Values.normaliseNumber(trimmed) else {
                return .failure(CellInputError("“\(trimmed)” isn't a number. Type digits with an optional point, like 1234.5."))
            }
            return .success(n)
        case .date:
            guard let d = Values.normaliseDate(trimmed, now: now, timeZone: timeZone) else {
                return .failure(CellInputError("“\(trimmed)” isn't a date. Type it as YYYY-MM-DD, or “today”."))
            }
            return .success(d)
        case .datetime, .localDatetime:
            let zoned = type == .datetime
            guard let d = Values.normaliseDateTime(trimmed, zoned: zoned, now: now, timeZone: timeZone) else {
                return .failure(CellInputError(zoned
                    ? "“\(trimmed)” isn't a datetime. Type it as YYYY-MM-DD HH:MM (your time zone is used), with an offset like +01:00, or “now”."
                    : "“\(trimmed)” isn't a local datetime. Type it as YYYY-MM-DD HH:MM, without a time zone, or “now”."))
            }
            return .success(d)
        case .categorical:
            guard spec.categories.contains(trimmed) else {
                return .failure(CellInputError("“\(trimmed)” isn't one of this column's categories."))
            }
            return .success(trimmed)
        case .list(let kind), .set(let kind):
            switch elements(trimmed, kind: kind) {
            case .failure(let e):
                return .failure(e)
            case .success(let items):
                if case .set = type {
                    guard Set(items).count == items.count else {
                        return .failure(CellInputError("A set can't hold the same entry twice."))
                    }
                    return .success(encodeCollection(sortedForSet(items, kind: kind), kind: kind))
                }
                return .success(encodeCollection(items, kind: kind))
            }
        case .caseNotes:
            switch caseNotes(trimmed) {
            case .failure(let e): return .failure(e)
            case .success(let notes): return .success(encodeCaseNotes(notes))
            }
        }
    }

    // MARK: Collections

    /// The entries of a List or Set cell, each in its stored form.
    public static func elements(_ raw: String, kind: ScalarKind) -> Result<[String], CellInputError> {
        if raw.isEmpty { return .success([]) }
        guard case .array(let items)? = JSONLite.parse(raw) else {
            return .failure(CellInputError("Not a list: expected JSON like [\"Eggs\",\"Bacon\"]."))
        }
        var out: [String] = []
        out.reserveCapacity(items.count)
        for (k, item) in items.enumerated() {
            guard let text = element(item, kind: kind) else {
                return .failure(CellInputError("Entry \(k + 1) isn't a \(kind.displayName.lowercased())."))
            }
            out.append(text)
        }
        return .success(out)
    }

    static func element(_ value: JSONValue, kind: ScalarKind) -> String? {
        switch (kind, value) {
        case (.text, .string(let s)): return s
        case (.number, .number(let n)):
            if Values.isCanonicalNumber(n) { return n }
            return Double(n).map(Values.numberText)
        case (.date, .string(let s)): return Values.date(s) != nil ? s : nil
        case (.datetime, .string(let s)): return Values.isDatetime(s) ? s : nil
        case (.localDatetime, .string(let s)): return Values.isLocalDatetime(s) ? s : nil
        default: return nil
        }
    }

    /// A List or Set cell's JSON: numbers as JSON numbers, everything else as
    /// strings; empty for no entries.
    public static func encodeCollection(_ items: [String], kind: ScalarKind) -> String {
        if items.isEmpty { return "" }
        let values: [JSONValue] = items.map { kind == .number ? .number($0) : .string($0) }
        return JSONLite.encode(.array(values))
    }

    /// A set's entries in their stored order: sorted, so saves diff cleanly.
    public static func sortedForSet(_ items: [String], kind: ScalarKind) -> [String] {
        items.sorted { CellKey.compare(Values.key($0, kind: kind), Values.key($1, kind: kind)) == .orderedAscending }
    }

    /// A List or Set cell from entries as typed in the collection editor:
    /// each entry normalised for its kind (blank entries dropped), sets
    /// checked for duplicates and sorted.
    public static func collectionCell(_ inputs: [String], kind: ScalarKind, isSet: Bool, now: Date = Date(),
                                      timeZone: TimeZone = .current) -> Result<String, CellInputError> {
        var items: [String] = []
        for (k, input) in inputs.enumerated() {
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let value: String?
            switch kind {
            case .text: value = input
            case .number: value = Values.normaliseNumber(input)
            case .date: value = Values.normaliseDate(input, now: now, timeZone: timeZone)
            case .datetime: value = Values.normaliseDateTime(input, zoned: true, now: now, timeZone: timeZone)
            case .localDatetime: value = Values.normaliseDateTime(input, zoned: false, now: now, timeZone: timeZone)
            }
            guard let value else {
                return .failure(CellInputError("Entry \(k + 1), “\(input)”, isn't a \(kind.displayName.lowercased())."))
            }
            items.append(value)
        }
        if isSet {
            guard Set(items).count == items.count else {
                return .failure(CellInputError("A set can't hold the same entry twice."))
            }
            items = sortedForSet(items, kind: kind)
        }
        return .success(encodeCollection(items, kind: kind))
    }

    /// A Case Notes cell from notes as edited: each note's date and time
    /// normalised as a Datetime, blank notes dropped.
    public static func caseNotesCell(_ notes: [CaseNote], now: Date = Date(),
                                     timeZone: TimeZone = .current) -> Result<String, CellInputError> {
        var out: [CaseNote] = []
        for (k, note) in notes.enumerated() {
            if note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard let at = Values.normaliseDateTime(note.at, zoned: true, now: now, timeZone: timeZone) else {
                return .failure(CellInputError("Note \(k + 1): “\(note.at)” isn't a date and time."))
            }
            out.append(CaseNote(id: note.id, at: at, text: note.text))
        }
        return .success(encodeCaseNotes(out))
    }

    // MARK: Case notes

    public static func caseNotes(_ raw: String) -> Result<[CaseNote], CellInputError> {
        if raw.isEmpty { return .success([]) }
        guard case .array(let items)? = JSONLite.parse(raw) else {
            return .failure(CellInputError("Not case notes: expected JSON like [{\"id\":…,\"at\":…,\"text\":…}]."))
        }
        var notes: [CaseNote] = []
        for (k, item) in items.enumerated() {
            guard case .string(let id)? = item["id"], UUID(uuidString: id) != nil else {
                return .failure(CellInputError("Case note \(k + 1) has no valid ID."))
            }
            guard case .string(let at)? = item["at"], Values.isDatetime(at) else {
                return .failure(CellInputError("Case note \(k + 1) has no valid date and time."))
            }
            guard case .string(let text)? = item["text"] else {
                return .failure(CellInputError("Case note \(k + 1) has no text."))
            }
            notes.append(CaseNote(id: id, at: at, text: text))
        }
        return .success(notes)
    }

    /// Case notes as stored: in time order, members in the order id, at, text.
    public static func encodeCaseNotes(_ notes: [CaseNote]) -> String {
        if notes.isEmpty { return "" }
        let ordered = notes.enumerated().sorted { a, b in
            let x = Values.dateTime(a.element.at)?.instant ?? 0
            let y = Values.dateTime(b.element.at)?.instant ?? 0
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        let values: [JSONValue] = ordered.map {
            .object([JSONMember("id", .string($0.id)), JSONMember("at", .string($0.at)),
                     JSONMember("text", .string($0.text))])
        }
        return JSONLite.encode(.array(values))
    }
}
