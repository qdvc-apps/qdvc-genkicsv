import Foundation

// A small JSON reader and writer (RFC 8259) for the JSON stored in collection
// cells. Foundation's JSONSerialization is not used for these because it
// loses a number's text (1.50 comes back as 1.5), treats true and 1 alike on
// some platforms, and escapes slashes; collection cells need exact,
// deterministic output so that saved files diff cleanly.

public struct JSONMember: Equatable {
    public var key: String
    public var value: JSONValue

    public init(_ key: String, _ value: JSONValue) {
        self.key = key
        self.value = value
    }
}

public indirect enum JSONValue: Equatable {
    case string(String)
    /// A number, kept as its text.
    case number(String)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([JSONMember])

    public subscript(key: String) -> JSONValue? {
        guard case .object(let members) = self else { return nil }
        return members.first { $0.key == key }?.value
    }
}

public enum JSONLite {
    /// Parses one JSON value, allowing whitespace around it and nothing else.
    public static func parse(_ text: String) -> JSONValue? {
        var parser = Parser(bytes: Array(text.utf8))
        parser.skipWhitespace()
        guard let value = parser.value() else { return nil }
        parser.skipWhitespace()
        return parser.i == parser.bytes.count ? value : nil
    }

    /// Compact JSON with no spaces; object members in the order given.
    public static func encode(_ value: JSONValue) -> String {
        switch value {
        case .string(let s): return quote(s)
        case .number(let n): return n
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let items): return "[" + items.map(encode).joined(separator: ",") + "]"
        case .object(let members):
            return "{" + members.map { quote($0.key) + ":" + encode($0.value) }.joined(separator: ",") + "}"
        }
    }

    /// A JSON string literal. Escapes only what JSON requires (quotes,
    /// backslashes and control characters); other characters are written
    /// as themselves, so non-English text stays readable in the CSV.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    struct Parser {
        var bytes: [UInt8]
        var i = 0

        var peek: UInt8? { i < bytes.count ? bytes[i] : nil }

        mutating func skipWhitespace() {
            while let c = peek, c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D { i += 1 }
        }

        mutating func literal(_ word: String) -> Bool {
            let w = Array(word.utf8)
            guard i + w.count <= bytes.count, Array(bytes[i..<(i + w.count)]) == w else { return false }
            i += w.count
            return true
        }

        mutating func value() -> JSONValue? {
            guard let c = peek else { return nil }
            switch c {
            case 0x22: return string().map { JSONValue.string($0) }
            case 0x5B: return array()
            case 0x7B: return object()
            case 0x74: return literal("true") ? .bool(true) : nil
            case 0x66: return literal("false") ? .bool(false) : nil
            case 0x6E: return literal("null") ? .null : nil
            default: return number()
            }
        }

        mutating func array() -> JSONValue? {
            i += 1  // [
            var items: [JSONValue] = []
            skipWhitespace()
            if peek == 0x5D {
                i += 1
                return .array(items)
            }
            while true {
                skipWhitespace()
                guard let v = value() else { return nil }
                items.append(v)
                skipWhitespace()
                guard let c = peek else { return nil }
                i += 1
                if c == 0x5D { return .array(items) }
                if c != 0x2C { return nil }
            }
        }

        mutating func object() -> JSONValue? {
            i += 1  // {
            var members: [JSONMember] = []
            skipWhitespace()
            if peek == 0x7D {
                i += 1
                return .object(members)
            }
            while true {
                skipWhitespace()
                guard peek == 0x22, let key = string() else { return nil }
                skipWhitespace()
                guard peek == 0x3A else { return nil }
                i += 1
                skipWhitespace()
                guard let v = value() else { return nil }
                members.append(JSONMember(key, v))
                skipWhitespace()
                guard let c = peek else { return nil }
                i += 1
                if c == 0x7D { return .object(members) }
                if c != 0x2C { return nil }
            }
        }

        mutating func number() -> JSONValue? {
            let start = i
            if peek == 0x2D { i += 1 }
            guard let first = peek, first >= 0x30 && first <= 0x39 else { return nil }
            if first == 0x30 {
                i += 1
            } else {
                while let c = peek, c >= 0x30 && c <= 0x39 { i += 1 }
            }
            if peek == 0x2E {
                i += 1
                guard let c = peek, c >= 0x30 && c <= 0x39 else { return nil }
                while let c = peek, c >= 0x30 && c <= 0x39 { i += 1 }
            }
            if peek == 0x65 || peek == 0x45 {
                i += 1
                if peek == 0x2B || peek == 0x2D { i += 1 }
                guard let c = peek, c >= 0x30 && c <= 0x39 else { return nil }
                while let c = peek, c >= 0x30 && c <= 0x39 { i += 1 }
            }
            return .number(String(decoding: bytes[start..<i], as: UTF8.self))
        }

        mutating func hex4() -> UInt32? {
            guard i + 4 <= bytes.count else { return nil }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let c = bytes[i]
                i += 1
                v <<= 4
                switch c {
                case 0x30...0x39: v |= UInt32(c - 0x30)
                case 0x41...0x46: v |= UInt32(c - 0x41 + 10)
                case 0x61...0x66: v |= UInt32(c - 0x61 + 10)
                default: return nil
                }
            }
            return v
        }

        mutating func string() -> String? {
            i += 1  // opening quote
            var out: [UInt8] = []
            while i < bytes.count {
                let c = bytes[i]
                i += 1
                switch c {
                case 0x22:
                    return String(decoding: out, as: UTF8.self)
                case 0x5C:
                    guard i < bytes.count else { return nil }
                    let e = bytes[i]
                    i += 1
                    switch e {
                    case 0x22: out.append(0x22)
                    case 0x5C: out.append(0x5C)
                    case 0x2F: out.append(0x2F)
                    case 0x62: out.append(0x08)
                    case 0x66: out.append(0x0C)
                    case 0x6E: out.append(0x0A)
                    case 0x72: out.append(0x0D)
                    case 0x74: out.append(0x09)
                    case 0x75:
                        guard var code = hex4() else { return nil }
                        if code >= 0xD800 && code <= 0xDBFF {
                            guard i + 1 < bytes.count, bytes[i] == 0x5C, bytes[i + 1] == 0x75 else { return nil }
                            i += 2
                            guard let low = hex4(), low >= 0xDC00 && low <= 0xDFFF else { return nil }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        } else if code >= 0xDC00 && code <= 0xDFFF {
                            return nil
                        }
                        guard let scalar = Unicode.Scalar(code) else { return nil }
                        out.append(contentsOf: Array(String(Character(scalar)).utf8))
                    default:
                        return nil
                    }
                default:
                    if c < 0x20 { return nil }
                    out.append(c)
                }
            }
            return nil
        }
    }
}
