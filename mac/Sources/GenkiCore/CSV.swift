import Foundation

// CSV reading and writing, following RFC 4180 (https://www.rfc-editor.org/rfc/rfc4180).
//
// Rules from the RFC decide structure: records end at a line break outside
// quotes; a field that starts with a double quote is quoted, and inside it
// two double quotes stand for one, and delimiters and line breaks are data.
// Tolerance is added only where the RFC is silent, and never changes how a
// valid file is read:
//   - LF and CR line breaks are accepted as well as CRLF (the first one found
//     is used when writing new records);
//   - the delimiter may be a semicolon, tab or pipe instead of a comma;
//   - text after a closing quote, before the next delimiter, is kept as data;
//   - a double quote inside an unquoted field is kept as data;
//   - records may have different numbers of fields, and are written back so.
//
// Saving is lossless: every record remembers where its text lies in the bytes
// it was read from, and a record that hasn't been changed is written back
// byte for byte. Only edited records are re-encoded.

/// Everything needed to write a CSV file back the way it was read.
public struct CSVDialect: Equatable {
    public enum Encoding: String, CaseIterable {
        case utf8, utf16LittleEndian, utf16BigEndian, windows1252

        public var displayName: String {
            switch self {
            case .utf8: return "UTF-8"
            case .utf16LittleEndian: return "UTF-16 (little-endian)"
            case .utf16BigEndian: return "UTF-16 (big-endian)"
            case .windows1252: return "Western (Windows-1252)"
            }
        }
    }

    public enum LineEnding: String, CaseIterable {
        case lf, crlf, cr

        public var bytes: [UInt8] {
            switch self {
            case .lf: return [10]
            case .crlf: return [13, 10]
            case .cr: return [13]
            }
        }

        public var displayName: String {
            switch self {
            case .lf: return "LF (macOS and Linux)"
            case .crlf: return "CRLF (Windows)"
            case .cr: return "CR (classic Mac OS)"
            }
        }
    }

    /// The delimiters the app recognises, with their names, in menu order.
    public static let delimiters: [(byte: UInt8, name: String)] = [
        (44, "Comma"), (59, "Semicolon"), (9, "Tab"), (124, "Pipe"),
    ]

    public var encoding: Encoding
    /// Whether the file starts with a byte-order mark (always written for UTF-16).
    public var byteOrderMark: Bool
    public var delimiter: UInt8
    public var lineEnding: LineEnding
    /// Every field in the file was quoted, so new fields are quoted too.
    public var quoteAllFields: Bool
    /// Whether the last record ends with a line break.
    public var trailingLineEnding: Bool

    public init(encoding: Encoding = .utf8, byteOrderMark: Bool = false, delimiter: UInt8 = 44,
                lineEnding: LineEnding = .lf, quoteAllFields: Bool = false, trailingLineEnding: Bool = true) {
        self.encoding = encoding
        self.byteOrderMark = byteOrderMark
        self.delimiter = delimiter
        self.lineEnding = lineEnding
        self.quoteAllFields = quoteAllFields
        self.trailingLineEnding = trailingLineEnding
    }

    public var delimiterName: String {
        CSVDialect.delimiters.first { $0.byte == delimiter }?.name ?? "U+\(String(delimiter, radix: 16, uppercase: true))"
    }
}

/// One record (line) of a CSV file.
public struct CSVRecord: Equatable {
    public var fields: [String]
    /// Where this record's text lies in the UTF-8 text it was read from
    /// (without its line break), for as long as it is unchanged. Cleared by
    /// any edit; such records are encoded afresh when saved.
    public var source: Range<Int>?

    public init(_ fields: [String], source: Range<Int>? = nil) {
        self.fields = fields
        self.source = source
    }
}

public enum CSVError: Error, LocalizedError, Equatable {
    case unterminatedQuote(line: Int)
    case cannotEncode(CSVDialect.Encoding)

    public var errorDescription: String? {
        switch self {
        case .unterminatedQuote(let line):
            return "The file has a quoted field that starts on line \(line) and never ends."
        case .cannotEncode(let encoding):
            return "Some of the text can't be saved in \(encoding.displayName)."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .unterminatedQuote:
            return "Check that line in a text editor: a double quote may be missing."
        case .cannotEncode:
            return "Choose Sheet ▸ Text Encoding ▸ UTF-8, which can save any text, and save again."
        }
    }
}

/// A CSV file as read: its dialect, its records, and its text as UTF-8.
public struct CSVFile {
    public var dialect: CSVDialect
    public var records: [CSVRecord]
    /// The file's text as UTF-8 (without any byte-order mark); records'
    /// `source` ranges point into it.
    public var text: [UInt8]
}

public enum CSV {
    static let quote: UInt8 = 34
    static let cr: UInt8 = 13
    static let lf: UInt8 = 10
    public static let tab: UInt8 = 9
    public static let comma: UInt8 = 44

    // MARK: Reading

    /// Reads a CSV file, detecting its encoding, delimiter and line endings.
    /// `preferredDelimiter` skips delimiter detection (for example, tab for a
    /// `.tsv` file).
    public static func read(_ data: Data, preferredDelimiter: UInt8? = nil) throws -> CSVFile {
        let (encoding, bom, text) = decode(data)
        let delimiter = preferredDelimiter ?? detectDelimiter(text)
        let parsed = try parse(text, delimiter: delimiter)
        let dialect = CSVDialect(encoding: encoding, byteOrderMark: bom, delimiter: delimiter,
                                 lineEnding: parsed.lineEnding ?? .lf,
                                 quoteAllFields: parsed.quoteAll,
                                 trailingLineEnding: parsed.trailingLineEnding || parsed.records.isEmpty)
        return CSVFile(dialect: dialect, records: parsed.records, text: text)
    }

    /// Works out the encoding from the byte-order mark, or by whether the
    /// bytes are valid UTF-8, falling back to Windows-1252. Returns the text
    /// as UTF-8.
    static func decode(_ data: Data) -> (CSVDialect.Encoding, Bool, [UInt8]) {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            let rest = Array(bytes[3...])
            if String(bytes: rest, encoding: .utf8) != nil { return (.utf8, true, rest) }
            return (.utf8, true, Array(String(decoding: rest, as: UTF8.self).utf8))
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            let s = String(data: Data(bytes[2...]), encoding: .utf16LittleEndian) ?? ""
            return (.utf16LittleEndian, true, Array(s.utf8))
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            let s = String(data: Data(bytes[2...]), encoding: .utf16BigEndian) ?? ""
            return (.utf16BigEndian, true, Array(s.utf8))
        }
        if String(bytes: bytes, encoding: .utf8) != nil { return (.utf8, false, bytes) }
        let s = String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return (.windows1252, false, Array(s.utf8))
    }

    /// Picks the candidate delimiter that splits the first lines most
    /// consistently (the same number of times on the most lines), counting
    /// only outside quotes. Ties go to the comma.
    static func detectDelimiter(_ text: [UInt8]) -> UInt8 {
        let limit = min(text.count, 65_536)
        var best = comma
        var bestScore = 0
        for candidate in CSVDialect.delimiters.map({ $0.byte }) {
            var counts: [Int] = []
            var count = 0
            var inQuotes = false
            var i = 0
            while i < limit && counts.count < 50 {
                let c = text[i]
                if c == quote {
                    inQuotes.toggle()
                } else if !inQuotes {
                    if c == candidate {
                        count += 1
                    } else if c == lf || c == cr {
                        if c == cr && i + 1 < limit && text[i + 1] == lf { i += 1 }
                        counts.append(count)
                        count = 0
                    }
                }
                i += 1
            }
            if count > 0 { counts.append(count) }
            var frequency: [Int: Int] = [:]
            for n in counts where n > 0 { frequency[n, default: 0] += 1 }
            guard let top = frequency.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { continue }
            let score = top.value * 1000 + min(top.key, 999)
            if score > bestScore {
                bestScore = score
                best = candidate
            }
        }
        return best
    }

    struct Parsed {
        var records: [CSVRecord]
        var quoteAll: Bool
        var lineEnding: CSVDialect.LineEnding?
        var trailingLineEnding: Bool
    }

    /// Splits UTF-8 text into records and fields (see the rules at the top of
    /// this file).
    static func parse(_ b: [UInt8], delimiter d: UInt8) throws -> Parsed {
        var records: [CSVRecord] = []
        var lineEnding: CSVDialect.LineEnding?
        var anyQuoted = false
        var anyUnquoted = false
        var trailing = false
        let n = b.count
        guard n > 0 else { return Parsed(records: [], quoteAll: false, lineEnding: nil, trailingLineEnding: false) }

        var i = 0
        var line = 1
        var fields: [String] = []
        var recordStart = 0
        while true {
            if i < n && b[i] == quote {
                anyQuoted = true
                let startLine = line
                var bytes: [UInt8] = []
                i += 1
                var closed = false
                while i < n {
                    let c = b[i]
                    if c == quote {
                        if i + 1 < n && b[i + 1] == quote {
                            bytes.append(quote)
                            i += 2
                            continue
                        }
                        i += 1
                        closed = true
                        break
                    }
                    if c == lf || (c == cr && !(i + 1 < n && b[i + 1] == lf)) { line += 1 }
                    bytes.append(c)
                    i += 1
                }
                if !closed { throw CSVError.unterminatedQuote(line: startLine) }
                // Tolerance: anything between the closing quote and the next
                // delimiter or line break is kept as data.
                while i < n && b[i] != d && b[i] != cr && b[i] != lf {
                    bytes.append(b[i])
                    i += 1
                }
                fields.append(String(decoding: bytes, as: UTF8.self))
            } else {
                anyUnquoted = true
                let start = i
                while i < n && b[i] != d && b[i] != cr && b[i] != lf { i += 1 }
                fields.append(String(decoding: b[start..<i], as: UTF8.self))
            }

            if i < n && b[i] == d {
                i += 1
                continue
            }

            // End of the record.
            let end = i
            var terminator: CSVDialect.LineEnding?
            if i < n {
                if b[i] == cr {
                    if i + 1 < n && b[i + 1] == lf {
                        terminator = .crlf
                        i += 2
                    } else {
                        terminator = .cr
                        i += 1
                    }
                } else {
                    terminator = .lf
                    i += 1
                }
                line += 1
            }
            if lineEnding == nil { lineEnding = terminator }
            records.append(CSVRecord(fields, source: recordStart..<end))
            fields = []
            recordStart = i
            if i >= n {
                trailing = terminator != nil
                break
            }
        }
        return Parsed(records: records, quoteAll: anyQuoted && !anyUnquoted, lineEnding: lineEnding,
                      trailingLineEnding: trailing)
    }

    // MARK: Writing

    /// Writes records in a dialect. Records whose `source` is set are copied
    /// from `text` unchanged; the others are encoded.
    public static func write(_ records: [CSVRecord], text: [UInt8], dialect: CSVDialect) throws -> Data {
        var out: [UInt8] = []
        out.reserveCapacity(text.count + 1024)
        let eol = dialect.lineEnding.bytes
        for (k, record) in records.enumerated() {
            if let range = record.source, range.upperBound <= text.count {
                out.append(contentsOf: text[range])
            } else {
                encode(record.fields, into: &out, dialect: dialect)
            }
            if k < records.count - 1 || dialect.trailingLineEnding {
                out.append(contentsOf: eol)
            }
        }
        return try encodeText(out, dialect: dialect)
    }

    /// One record as text, quoting fields only where needed (or every field,
    /// if the file quotes every field).
    public static func encode(_ fields: [String], into out: inout [UInt8], dialect: CSVDialect) {
        for (k, field) in fields.enumerated() {
            if k > 0 { out.append(dialect.delimiter) }
            let utf8 = Array(field.utf8)
            let needsQuotes = dialect.quoteAllFields
                || utf8.contains { $0 == dialect.delimiter || $0 == quote || $0 == cr || $0 == lf }
            if needsQuotes {
                out.append(quote)
                for byte in utf8 {
                    if byte == quote { out.append(quote) }
                    out.append(byte)
                }
                out.append(quote)
            } else {
                out.append(contentsOf: utf8)
            }
        }
    }

    /// Rows of fields as text with no byte-order mark: tab-separated for the
    /// pasteboard, for example.
    public static func string(_ rows: [[String]], delimiter: UInt8) -> String {
        var out: [UInt8] = []
        let dialect = CSVDialect(delimiter: delimiter)
        for (k, row) in rows.enumerated() {
            if k > 0 { out.append(lf) }
            encode(row, into: &out, dialect: dialect)
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func encodeText(_ utf8: [UInt8], dialect: CSVDialect) throws -> Data {
        switch dialect.encoding {
        case .utf8:
            let bom: [UInt8] = dialect.byteOrderMark ? [0xEF, 0xBB, 0xBF] : []
            return Data(bom + utf8)
        case .utf16LittleEndian, .utf16BigEndian:
            let little = dialect.encoding == .utf16LittleEndian
            let target: String.Encoding = little ? .utf16LittleEndian : .utf16BigEndian
            guard let body = String(decoding: utf8, as: UTF8.self).data(using: target) else {
                throw CSVError.cannotEncode(dialect.encoding)
            }
            let bom: [UInt8] = little ? [0xFF, 0xFE] : [0xFE, 0xFF]
            return Data(bom) + body
        case .windows1252:
            guard let body = String(decoding: utf8, as: UTF8.self)
                .data(using: .windowsCP1252, allowLossyConversion: false) else {
                throw CSVError.cannotEncode(.windows1252)
            }
            return body
        }
    }
}
