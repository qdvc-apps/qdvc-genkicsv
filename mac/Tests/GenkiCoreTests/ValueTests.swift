import XCTest
@testable import GenkiCore

final class ValueTests: XCTestCase {
    let utc = TimeZone(secondsFromGMT: 0)!
    let copenhagen = TimeZone(identifier: "Europe/Copenhagen")!
    // 2026-12-01T09:30:00Z
    let now = Date(timeIntervalSince1970: 1_796_117_400)

    func testCanonicalNumbers() {
        for ok in ["0", "-1", "007", "1234.5", "-0.25"] { XCTAssertTrue(Values.isCanonicalNumber(ok), ok) }
        for bad in ["", "-", "1.", ".5", "+1", "1,234", "1e3", " 1", "1 "] {
            XCTAssertFalse(Values.isCanonicalNumber(bad), bad)
        }
    }

    func testNumberInput() {
        XCTAssertEqual(Values.normaliseNumber(" +1,234.50 "), "1234.50")
        XCTAssertEqual(Values.normaliseNumber(".5"), "0.5")
        XCTAssertEqual(Values.normaliseNumber("5."), "5")
        XCTAssertEqual(Values.normaliseNumber("-0"), "0")
        XCTAssertNil(Values.normaliseNumber("1,23"))
        XCTAssertNil(Values.normaliseNumber("12,345,67"))
        XCTAssertNil(Values.normaliseNumber("abc"))
    }

    func testCalendarArithmetic() {
        XCTAssertEqual(Values.daysFromCivil(1970, 1, 1), 0)
        XCTAssertEqual(Values.daysFromCivil(2000, 3, 1), 11_017)
        for days in [-800_000, -1, 0, 59, 10_957, 20_788, 2_000_000] {
            let (y, m, d) = Values.civilFromDays(days)
            XCTAssertEqual(Values.daysFromCivil(y, m, d), days)
        }
        XCTAssertTrue(Values.isValidDate(2024, 2, 29))
        XCTAssertFalse(Values.isValidDate(2026, 2, 29))
        XCTAssertFalse(Values.isValidDate(1900, 2, 29))
        XCTAssertTrue(Values.isValidDate(2000, 2, 29))
    }

    func testDates() {
        XCTAssertEqual(Values.date("2026-12-01"), Values.daysFromCivil(2026, 12, 1))
        XCTAssertNil(Values.date("2026-13-01"))
        XCTAssertNil(Values.date("2026-12-1"))
        XCTAssertNil(Values.date("01/12/2026"))
        XCTAssertEqual(Values.normaliseDate("2026-1-5", now: now, timeZone: utc), "2026-01-05")
        XCTAssertEqual(Values.normaliseDate("today", now: now, timeZone: utc), "2026-12-01")
    }

    func testDatetimes() {
        XCTAssertTrue(Values.isDatetime("2026-12-01T09:30:00+01:00"))
        XCTAssertTrue(Values.isDatetime("2026-12-01T09:30Z"))
        XCTAssertTrue(Values.isDatetime("2026-12-01 09:30:00.250-0500"))
        XCTAssertFalse(Values.isDatetime("2026-12-01T09:30:00"))
        XCTAssertTrue(Values.isLocalDatetime("2026-12-01T09:30:00"))
        XCTAssertFalse(Values.isLocalDatetime("2026-12-01T09:30:00Z"))
        XCTAssertFalse(Values.isLocalDatetime("2026-12-01T24:00:00"))
        XCTAssertEqual(Values.utcText("2026-12-01T09:30:00+01:00"), "2026-12-01T08:30:00Z")
        XCTAssertEqual(Values.utcText("2026-01-01T00:30:00+02:00"), "2025-12-31T22:30:00Z")
    }

    func testDatetimeInput() {
        XCTAssertEqual(Values.normaliseDateTime("2026-12-01 09:30", zoned: true, now: now, timeZone: copenhagen),
                       "2026-12-01T09:30:00+01:00")
        XCTAssertEqual(Values.normaliseDateTime("2026-07-01 09:30", zoned: true, now: now, timeZone: copenhagen),
                       "2026-07-01T09:30:00+02:00")
        XCTAssertEqual(Values.normaliseDateTime("2026-12-01T09:30:00Z", zoned: true, now: now, timeZone: copenhagen),
                       "2026-12-01T09:30:00+00:00")
        XCTAssertEqual(Values.normaliseDateTime("now", zoned: true, now: now, timeZone: copenhagen),
                       "2026-12-01T10:30:00+01:00")
        XCTAssertEqual(Values.normaliseDateTime("2026-12-01", zoned: false, now: now, timeZone: utc),
                       "2026-12-01T00:00:00")
        XCTAssertNil(Values.normaliseDateTime("2026-12-01T09:30+01:00", zoned: false, now: now, timeZone: utc))
    }

    func testDatetimeSortsByInstant() {
        let a = Values.key("2026-12-01T09:30:00+01:00", kind: .datetime)  // 08:30Z
        let b = Values.key("2026-12-01T09:00:00+00:00", kind: .datetime)  // 09:00Z
        XCTAssertEqual(CellKey.compare(a, b), .orderedAscending)
    }

    func testTextSortIsNaturalAndCaseInsensitive() {
        XCTAssertEqual(CellKey.compare(.text("item 2"), .text("Item 10")), .orderedAscending)
        XCTAssertEqual(CellKey.compare(.number(5), .text("a")), .orderedAscending)
        XCTAssertEqual(CellKey.compare(.text("z"), .empty), .orderedAscending)
    }

    func testJSONLite() {
        XCTAssertEqual(JSONLite.parse(#" [ "a\"b", 1.50, -2e3, true, null, {"k": []} ] "#),
                       .array([.string("a\"b"), .number("1.50"), .number("-2e3"), .bool(true), .null,
                               .object([JSONMember("k", .array([]))])]))
        XCTAssertEqual(JSONLite.parse(#""😀""#), .string("😀"))
        XCTAssertNil(JSONLite.parse("[1,]"))
        XCTAssertNil(JSONLite.parse("[01]"))
        XCTAssertNil(JSONLite.parse("\"a\nb\""))
        XCTAssertEqual(JSONLite.quote("a/b\n\u{01}元気"), #""a/b\n\u0001元気""#)
    }
}
