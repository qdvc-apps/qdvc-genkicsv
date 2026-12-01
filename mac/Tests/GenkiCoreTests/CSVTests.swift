import XCTest
@testable import GenkiCore

final class CSVTests: XCTestCase {
    private func read(_ s: String, delimiter: UInt8? = nil) throws -> CSVFile {
        try CSV.read(Data(s.utf8), preferredDelimiter: delimiter)
    }

    private func roundTrip(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let f = try CSV.read(data)
        let out = try CSV.write(f.records, text: f.text, dialect: f.dialect)
        XCTAssertEqual(out, data, "not byte-identical", file: file, line: line)
    }

    func testRFC4180QuotedFields() throws {
        let f = try read("a,b,c\n\"x, y\",\"say \"\"hi\"\"\",\"two\nlines\"\n")
        XCTAssertEqual(f.records.map(\.fields), [["a", "b", "c"], ["x, y", "say \"hi\"", "two\nlines"]])
        XCTAssertEqual(f.dialect.lineEnding, .lf)
        XCTAssertTrue(f.dialect.trailingLineEnding)
    }

    func testEmptyFieldsAndBlankLines() throws {
        let f = try read("a,,c\n\n,\n")
        XCTAssertEqual(f.records.map(\.fields), [["a", "", "c"], [""], ["", ""]])
    }

    func testNoTrailingNewlineAndCRLF() throws {
        let f = try read("a,b\r\n1,2")
        XCTAssertEqual(f.records.map(\.fields), [["a", "b"], ["1", "2"]])
        XCTAssertEqual(f.dialect.lineEnding, .crlf)
        XCTAssertFalse(f.dialect.trailingLineEnding)
    }

    func testUnterminatedQuoteIsAnError() {
        XCTAssertThrowsError(try read("a,b\n1,\"oops\n2,3\n")) { error in
            XCTAssertEqual(error as? CSVError, .unterminatedQuote(line: 2))
        }
    }

    func testToleranceOnlyWhereRFCIsSilent() throws {
        // Text after a closing quote, and a quote inside an unquoted field, are data.
        let f = try read("\"ab\"cd,e\"f\n")
        XCTAssertEqual(f.records.map(\.fields), [["abcd", "e\"f"]])
    }

    func testDelimiterDetection() throws {
        XCTAssertEqual(try read("a;b;c\n1;2,5;3\n4;5;6\n").dialect.delimiter, 59)
        XCTAssertEqual(try read("a\tb\n1\t2\n").dialect.delimiter, 9)
        XCTAssertEqual(try read("a,b\n1,2\n").dialect.delimiter, 44)
        XCTAssertEqual(try read("\"x;y\",b\n\"1;2\",3\n").dialect.delimiter, 44)
    }

    func testByteIdenticalRoundTrips() throws {
        try roundTrip(Data("id,name\r\n007,\"Smith, J\"\r\n1.50,  spaced  \r\n".utf8))
        try roundTrip(Data("a;b\n\"q\";x\n\"\";\n".utf8))  // unnecessary quotes survive
        try roundTrip(Data("no newline at end".utf8))
        try roundTrip(Data([0xEF, 0xBB, 0xBF] + Array("名前,値\n元気,1\n".utf8)))
        try roundTrip(Data([0x63, 0x61, 0x66, 0xE9, 0x2C, 0x31, 0x0A]))  // "café,1" in Windows-1252
    }

    func testEncodingDetection() throws {
        XCTAssertEqual(try CSV.read(Data([0xEF, 0xBB, 0xBF, 0x61])).dialect.byteOrderMark, true)
        let latin = try CSV.read(Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))
        XCTAssertEqual(latin.dialect.encoding, .windows1252)
        XCTAssertEqual(latin.records[0].fields, ["café"])
        let utf16 = try CSV.read(Data([0xFF, 0xFE]) + "a,b\n".data(using: .utf16LittleEndian)!)
        XCTAssertEqual(utf16.dialect.encoding, .utf16LittleEndian)
        XCTAssertEqual(utf16.records[0].fields, ["a", "b"])
    }

    func testEditedRecordsAreEncodedOthersCopied() throws {
        var sheet = try Sheet.load(csv: Data("a,b\n\"x\",1\n\"y\",2\n".utf8), sidecar: nil)
        sheet.setValue("needs, quotes", row: 1, column: 0)
        let out = String(decoding: try sheet.csvData(), as: UTF8.self)
        XCTAssertEqual(out, "a,b\n\"x\",1\n\"needs, quotes\",2\n")
    }

    func testQuoteAllFilesStayQuoted() throws {
        var sheet = try Sheet.load(csv: Data("\"a\",\"b\"\n\"1\",\"2\"\n".utf8), sidecar: nil)
        XCTAssertTrue(sheet.dialect.quoteAllFields)
        sheet.setValue("3", row: 0, column: 1)
        XCTAssertEqual(String(decoding: try sheet.csvData(), as: UTF8.self), "\"a\",\"b\"\n\"1\",\"3\"\n")
    }

    func testWindows1252RefusesUnencodableText() throws {
        var sheet = try Sheet.load(csv: Data([0x63, 0x61, 0x66, 0xE9, 0x0A]), sidecar: nil)
        sheet.setTitle("元気", column: 0)
        XCTAssertThrowsError(try sheet.csvData()) { error in
            XCTAssertEqual(error as? CSVError, .cannotEncode(.windows1252))
        }
    }

    func testChangingDelimiterReencodesEverything() throws {
        var sheet = try Sheet.load(csv: Data("a,b\n1,2\n".utf8), sidecar: nil)
        var d = sheet.dialect
        d.delimiter = 9
        sheet.setDialect(d)
        XCTAssertEqual(String(decoding: try sheet.csvData(), as: UTF8.self), "a\tb\n1\t2\n")
    }

    func testPasteboardText() {
        XCTAssertEqual(CSV.string([["a", "b\tc"], ["1", ""]], delimiter: 9), "a\t\"b\tc\"\n1\t")
    }
}
