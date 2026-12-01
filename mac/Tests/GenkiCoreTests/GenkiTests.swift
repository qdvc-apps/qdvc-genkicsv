import XCTest
@testable import GenkiCore

final class GenkiTests: XCTestCase {
    let customers = """
    Customer ID,Sales region,Full name,Favourite order
    1,Copenhagen,Alice Bob,"[""Herbal tea""]"
    2,Stockholm,Astrid Lundberg,"[""Lemonade blast""]"
    3,Copenhagen,John Smith,"[""Flat white"",""Croissant""]"
    4,Stockholm,Henrik Eriksen,
    5,Copenhagen,Sean O'Hara,"[""Earl grey cookies 100g""]"

    """

    func converted() throws -> Sheet {
        var sheet = try Sheet.load(csv: Data(customers.utf8), sidecar: nil)
        sheet.convertToGenki(names: ColumnNames.propose(for: sheet.titles))
        return sheet
    }

    // MARK: Names

    func testSlugify() {
        XCTAssertEqual(ColumnNames.slugify("Customer ID"), "customer_id")
        XCTAssertEqual(ColumnNames.slugify("Café au lait"), "cafe_au_lait")
        XCTAssertEqual(ColumnNames.slugify("Straße / Ørsted"), "strasse_orsted")
        XCTAssertEqual(ColumnNames.slugify("顧客ID"), "id")
        XCTAssertEqual(ColumnNames.slugify("氏名"), "")
        XCTAssertEqual(ColumnNames.slugify("2024 Sales (€)"), "c_2024_sales")
        XCTAssertEqual(ColumnNames.slugify("Order"), "order_")
        XCTAssertEqual(ColumnNames.slugify("  __Already_snake__ "), "already_snake")
    }

    func testProposedNamesAreValidAndUnique() {
        let names = ColumnNames.propose(for: ["id", "ID", "氏名", "Name", "name", "select"])
        XCTAssertEqual(names, ["id", "id_2", "column_3", "name_2", "name", "select_"])
        XCTAssertTrue(names.allSatisfy(ColumnNames.isValid))
    }

    func testNameProblems() {
        XCTAssertNil(ColumnNames.problem(with: "customer_id"))
        XCTAssertNotNil(ColumnNames.problem(with: "Customer ID"))
        XCTAssertNotNil(ColumnNames.problem(with: "1st"))
        XCTAssertNotNil(ColumnNames.problem(with: "where"))
        XCTAssertNotNil(ColumnNames.problem(with: "a", others: ["a"]))
        XCTAssertNotNil(ColumnNames.problem(with: String(repeating: "a", count: 64)))
        XCTAssertEqual(ColumnNames.letters(0), "A")
        XCTAssertEqual(ColumnNames.letters(27), "AB")
    }

    // MARK: Conversion and sidecar

    func testConversionRewritesHeaderAndKeepsLabels() throws {
        let sheet = try converted()
        XCTAssertEqual(sheet.titles, ["customer_id", "sales_region", "full_name", "favourite_order"])
        XCTAssertEqual(sheet.genki?.columns.map(\.label), ["Customer ID", "Sales region", "Full name", "Favourite order"])
        let csv = String(decoding: try sheet.csvData(), as: UTF8.self)
        XCTAssertTrue(csv.hasPrefix("customer_id,sales_region,full_name,favourite_order\n1,Copenhagen,"))
        XCTAssertTrue(csv.hasSuffix(String(customers.split(separator: "\n").last!) + "\n"))
    }

    func testSidecarRoundTripAndShape() throws {
        var sheet = try converted()
        sheet.genki!.columns[0].type = .number
        sheet.genki!.columns[0].notNull = true
        sheet.genki!.columns[1].type = .categorical
        sheet.genki!.columns[1].categories = ["Copenhagen", "Stockholm"]
        sheet.genki!.columns[3].type = .list(.text)
        sheet.genki!.view = ViewSettings(sort: [SortRule(column: "full_name", ascending: true)], cluster: "sales_region")
        sheet.genki!.queries = [SavedQuery(name: "Stockholm", sql: "SELECT * FROM sheet WHERE sales_region = 'Stockholm'")]
        let data = try XCTUnwrap(try sheet.sidecarData())
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"genkicsv\" : 1"))
        XCTAssertTrue(json.contains("\"of\" : \"text\""))
        XCTAssertFalse(json.contains("highlightEmpty"), "defaults are left out")
        XCTAssertTrue(json.hasSuffix("}\n"))

        let reloaded = try Sheet.load(csv: try sheet.csvData(), sidecar: data)
        XCTAssertEqual(reloaded.genki?.columns.map(\.type), [.number, .categorical, .any, .list(.text)])
        XCTAssertEqual(reloaded.genki?.view, sheet.genki?.view)
        XCTAssertEqual(reloaded.genki?.queries.map(\.sql), sheet.genki?.queries.map(\.sql))
        XCTAssertEqual(try reloaded.sidecarData(), data, "stable from save to save")
    }

    func testSidecarColumnsMatchedByNameAndOrphansKept() throws {
        let sidecar = Sidecar(columns: [ColumnSpec(name: "b", label: "Bee"), ColumnSpec(name: "gone", label: "Old"),
                                        ColumnSpec(name: "a", label: "Ay")])
        let sheet = try Sheet.load(csv: Data("a,b,c\n1,2,3\n".utf8), sidecar: try sidecar.encoded())
        XCTAssertEqual(sheet.genki?.columns.map(\.label), ["Ay", "Bee", ""])
        XCTAssertEqual(sheet.genki?.orphans.map(\.name), ["gone"])
        XCTAssertEqual(try Sidecar.decode(try sheet.sidecarData()!).columns.map(\.name), ["a", "b", "c", "gone"])
    }

    func testNewerSidecarIsRefused() {
        XCTAssertThrowsError(try Sidecar.decode(Data(#"{"genkicsv": 99, "columns": []}"#.utf8)))
        XCTAssertThrowsError(try Sidecar.decode(Data(#"{"genkicsv": 1, "columns": [{"name": "a", "type": "blob"}]}"#.utf8)))
    }

    // MARK: Validation

    func testIssuesFlagExistingValues() {
        var spec = ColumnSpec(name: "n")
        spec.type = .number
        XCTAssertNil(Validation.issue("12.5", spec: spec))
        XCTAssertNotNil(Validation.issue("1,234", spec: spec))
        XCTAssertNil(Validation.issue("", spec: spec))
        spec.notNull = true
        XCTAssertNotNil(Validation.issue("", spec: spec))
        spec.type = .set(.number)
        XCTAssertNil(Validation.issue("[1,2]", spec: spec))
        XCTAssertNotNil(Validation.issue("[1,1]", spec: spec))
        XCTAssertNotNil(Validation.issue("[]", spec: spec), "an empty set is empty, so NOT NULL applies")
        spec.type = .categorical
        spec.categories = ["x"]
        XCTAssertNotNil(Validation.issue("y", spec: spec))
    }

    func testInputIsNormalisedOrRefused() {
        var spec = ColumnSpec(name: "n")
        spec.type = .number
        XCTAssertEqual(try Validation.normalise("1,234", spec: spec).get(), "1234")
        XCTAssertThrowsError(try Validation.normalise("abc", spec: spec).get())
        spec.type = .set(.text)
        XCTAssertEqual(try Validation.normalise(#"["b","a"]"#, spec: spec).get(), #"["a","b"]"#)
        XCTAssertThrowsError(try Validation.normalise(#"["a","a"]"#, spec: spec).get())
        spec.type = .list(.number)
        XCTAssertEqual(try Validation.normalise("[3, 1.50]", spec: spec).get(), "[3,1.50]")
        XCTAssertEqual(try Validation.normalise("[]", spec: spec).get(), "")
        spec.type = .text
        spec.notNull = true
        XCTAssertEqual(try Validation.normalise("  spaced  ", spec: spec).get(), "  spaced  ")
        XCTAssertThrowsError(try Validation.normalise("", spec: spec).get())
    }

    func testCaseNotes() throws {
        let a = CaseNote(id: "0f8fad5b-d9cb-469f-a165-70867728950e", at: "2026-12-01T10:00:00+01:00", text: "Second")
        let b = CaseNote(id: "7c9e6679-7425-40de-944b-e07fc1f90ae7", at: "2026-12-01T08:00:00+00:00", text: "First\n“quoted”")
        let raw = Validation.encodeCaseNotes([a, b])
        XCTAssertTrue(raw.hasPrefix(#"[{"id":"7c9e6679"#), "stored in time order")
        XCTAssertEqual(try Validation.caseNotes(raw).get(), [b, a])
        var spec = ColumnSpec(name: "notes")
        spec.type = .caseNotes
        XCTAssertNil(Validation.issue(raw, spec: spec))
        spec.displayMode = .max
        XCTAssertEqual(Display.text(raw, spec: spec), "2026-12-01 10:00 · Second")
        spec.displayMode = .count
        XCTAssertEqual(Display.text(raw, spec: spec), "2 notes")
    }

    func testEditorsBuildCells() {
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(try Validation.collectionCell(["Toast", " ", "Eggs"], kind: .text, isSet: true).get(),
                       #"["Eggs","Toast"]"#)
        XCTAssertEqual(try Validation.collectionCell(["1,000", "2"], kind: .number, isSet: false).get(), "[1000,2]")
        XCTAssertThrowsError(try Validation.collectionCell(["x"], kind: .number, isSet: false).get())
        XCTAssertEqual(try Validation.collectionCell([], kind: .date, isSet: false).get(), "")
        let note = CaseNote(id: "0f8fad5b-d9cb-469f-a165-70867728950e", at: "2026-12-01 09:30", text: "Called")
        XCTAssertEqual(try Validation.caseNotesCell([note, CaseNote(at: "", text: "  ")], timeZone: utc).get(),
                       #"[{"id":"0f8fad5b-d9cb-469f-a165-70867728950e","at":"2026-12-01T09:30:00+00:00","text":"Called"}]"#)
    }

    func testCollectionDisplayModes() {
        var spec = ColumnSpec(name: "orders")
        spec.type = .list(.text)
        let raw = #"["Eggs","Bacon","Toast","Beans"]"#
        XCTAssertEqual(Display.text(raw, spec: spec), "Eggs, Bacon, Toast, …")
        spec.displayMode = .min
        XCTAssertEqual(Display.text(raw, spec: spec), "Bacon")
        spec.displayMode = .max
        XCTAssertEqual(Display.text(raw, spec: spec), "Toast")
        spec.type = .list(.number)
        spec.displayMode = .max
        XCTAssertEqual(Display.text("[2,10,9]", spec: spec), "10")
    }

    func testAnalysisFindsDuplicatesAndRange() throws {
        var sheet = try converted()
        sheet.genki!.columns[1].highlightDuplicates = true
        sheet.genki!.columns[0].type = .number
        sheet.genki!.columns[0].colourScale = .greenYellowRed
        XCTAssertEqual(ColumnAnalysis.analyse(sheet, column: 1).duplicates, ["Copenhagen", "Stockholm"])
        let a = ColumnAnalysis.analyse(sheet, column: 0)
        XCTAssertEqual(a.range, 1...5)
        XCTAssertEqual(Display.scaleColour("1", spec: sheet.genki!.columns[0], analysis: a), Display.green)
        XCTAssertEqual(Display.scaleColour("5", spec: sheet.genki!.columns[0], analysis: a), Display.red)
    }

    // MARK: Layout

    func testClusteringFollowsCategoryOrder() throws {
        var sheet = try converted()
        sheet.genki!.columns[1].type = .categorical
        sheet.genki!.columns[1].categories = ["Stockholm", "Copenhagen"]
        sheet.setValue("", row: 3, column: 1)
        var view = ViewState()
        view.cluster = 1
        view.sort = [SortSpec(column: 2, ascending: true)]
        let items = SheetLayout.items(sheet, view)
        let groups = items.compactMap { item -> String? in
            if case .group(let g) = item { return "\(g.title) \(g.count)" }
            return nil
        }
        XCTAssertEqual(groups, ["Stockholm 1", "Copenhagen 3", "(empty) 1"])
        XCTAssertEqual(items.compactMap(\.row), [1, 0, 2, 4, 3])

        view.collapsed = ["Copenhagen"]
        XCTAssertEqual(SheetLayout.items(sheet, view).compactMap(\.row), [1, 3])
    }

    func testFiltersAreTyped() throws {
        var sheet = try converted()
        sheet.genki!.columns[0].type = .number
        var view = ViewState()
        view.filter = [FilterSpec(column: 0, op: .atLeast, value: "3")]
        XCTAssertEqual(SheetLayout.items(sheet, view).compactMap(\.row), [2, 3, 4])
        view.filter = [FilterSpec(column: 3, op: .isEmpty, value: "")]
        XCTAssertEqual(SheetLayout.items(sheet, view).compactMap(\.row), [3])
        view.filter = []
        view.search = "ERIKSEN"
        XCTAssertEqual(SheetLayout.items(sheet, view).compactMap(\.row), [3])
    }

    func testSortPutsEmptiesLastBothWays() throws {
        var sheet = try converted()
        sheet.setValue("", row: 0, column: 0)
        var view = ViewState()
        view.sort = [SortSpec(column: 0, ascending: false)]
        XCTAssertEqual(SheetLayout.items(sheet, view).compactMap(\.row), [4, 3, 2, 1, 0])
    }

    func testViewSettingsByName() throws {
        let sheet = try converted()
        var view = ViewState()
        view.sort = [SortSpec(column: 2, ascending: false)]
        view.cluster = 1
        let settings = view.settings(for: sheet)
        XCTAssertEqual(settings.sort, [SortRule(column: "full_name", ascending: false)])
        XCTAssertEqual(ViewState(settings: settings, sheet: sheet).cluster, 1)
    }

    // MARK: Categories

    /// customers, plus a `home_region` column that inherits sales_region's categories.
    func withHomeRegion() throws -> Sheet {
        var sheet = try converted()
        sheet.genki!.columns[1].type = .categorical
        sheet.genki!.columns[1].categories = ["Copenhagen", "Stockholm"]
        sheet.genki!.columns[1].categoryColours = ["Copenhagen": "#BDEBD3"]
        sheet.insertColumn(sheet.newColumn(title: "home_region"), at: 4)
        sheet.genki!.columns[4].type = .categorical
        sheet.genki!.columns[4].categoriesFrom = "sales_region"
        sheet.setValue("Oslo", row: 0, column: 4)
        sheet.setValue("Stockholm", row: 1, column: 4)
        return sheet
    }

    func testInheritedCategories() throws {
        var sheet = try withHomeRegion()
        XCTAssertEqual(sheet.spec(4)?.categories, ["Copenhagen", "Stockholm"])
        XCTAssertEqual(sheet.spec(4)?.categoryColours, ["Copenhagen": "#BDEBD3"])
        XCTAssertEqual(sheet.storedSpec(4)?.categories, [], "the stored settings don't copy the list")
        XCTAssertEqual(sheet.categorySource(4).owner, 1)
        XCTAssertEqual(sheet.categoryDependents(of: 1), [4])
        let issues = ColumnAnalysis.analyse(sheet, column: 4).issues
        XCTAssertEqual(Set(issues.keys), [0], "Oslo isn't a category of sales_region")

        // A chain resolves to its end; a loop or a missing source gives no categories.
        sheet.insertColumn(sheet.newColumn(title: "billing_region"), at: 5)
        sheet.genki!.columns[5].type = .categorical
        sheet.genki!.columns[5].categoriesFrom = "home_region"
        XCTAssertEqual(sheet.categorySource(5).owner, 1)
        XCTAssertEqual(sheet.spec(5)?.categories, ["Copenhagen", "Stockholm"])
        sheet.genki!.columns[1].categoriesFrom = "billing_region"
        XCTAssertNil(sheet.categorySource(4).owner)
        XCTAssertNotNil(sheet.categorySource(4).problem)
        XCTAssertEqual(sheet.spec(4)?.categories, [])
        sheet.genki!.columns[1].categoriesFrom = "nowhere"
        XCTAssertEqual(sheet.categorySource(1).problem, "“nowhere” isn't a column of this sheet.")
    }

    func testRenamingAColumnUpdatesReferences() throws {
        var sheet = try withHomeRegion()
        sheet.genki!.view = ViewSettings(sort: [SortRule(column: "sales_region", ascending: true)],
                                         filter: [FilterRule(column: "sales_region", op: .equals, value: "Oslo")],
                                         cluster: "sales_region")
        sheet.setTitle("region", column: 1)
        XCTAssertEqual(sheet.storedSpec(4)?.categoriesFrom, "region")
        XCTAssertEqual(sheet.genki?.view.sort.first?.column, "region")
        XCTAssertEqual(sheet.genki?.view.filter.first?.column, "region")
        XCTAssertEqual(sheet.genki?.view.cluster, "region")
        XCTAssertEqual(sheet.spec(4)?.categories, ["Copenhagen", "Stockholm"])
    }

    func testCategorySettingsRoundTrip() throws {
        let sheet = try withHomeRegion()
        let data = try XCTUnwrap(try sheet.sidecarData())
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"categoriesFrom\" : \"sales_region\""))
        XCTAssertTrue(json.contains("\"Copenhagen\" : \"#BDEBD3\""))
        let reloaded = try Sheet.load(csv: try sheet.csvData(), sidecar: data)
        XCTAssertEqual(reloaded.storedSpec(4)?.categoriesFrom, "sales_region")
        XCTAssertEqual(reloaded.spec(4)?.categoryColours, ["Copenhagen": "#BDEBD3"])
        XCTAssertEqual(try reloaded.sidecarData(), data)
    }

    func testHexColours() {
        XCTAssertEqual(RGB(hexString: "#BDEBD3")?.hexString, "#BDEBD3")
        XCTAssertEqual(RGB(hexString: "ff0000"), RGB(1, 0, 0))
        XCTAssertNil(RGB(hexString: "#12345"))
        XCTAssertNil(RGB(hexString: "#GG0000"))
        XCTAssertTrue(Display.categoryPalette.allSatisfy { RGB(hexString: $0) != nil })
        var spec = ColumnSpec(name: "c")
        spec.type = .categorical
        spec.categoryColours = ["a": "#FF0000"]
        XCTAssertEqual(Display.categoryColour("a", spec: spec), RGB(1, 0, 0))
        XCTAssertNil(Display.categoryColour("b", spec: spec))
    }

    // MARK: Sorting rows in the file

    func testPermutingRowsKeepsTheirText() throws {
        var sheet = try converted()
        let order = SheetLayout.sorted(Array(0..<sheet.rowCount), in: sheet, by: [SortSpec(column: 2, ascending: true)])
        XCTAssertEqual(order, [0, 1, 3, 2, 4])
        sheet.permuteRows(order)
        let lines = String(decoding: try sheet.csvData(), as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(lines.dropFirst().map { String($0.split(separator: ",")[2]) },
                       ["Alice Bob", "Astrid Lundberg", "Henrik Eriksen", "John Smith", "Sean O'Hara"])
        XCTAssertTrue(lines.contains(#"3,Copenhagen,John Smith,"[""Flat white"",""Croissant""]""#),
                      "unedited rows are written back exactly")
    }

    // MARK: Column edits

    func testColumnRemoveAndRestore() throws {
        var sheet = try converted()
        let before = try sheet.csvData()
        let removed = sheet.removeColumn(at: 1)
        XCTAssertEqual(sheet.titles, ["customer_id", "full_name", "favourite_order"])
        XCTAssertEqual(sheet.genki?.columns.count, 3)
        sheet.insertColumn(removed, at: 1)
        XCTAssertEqual(try sheet.csvData(), before)
        XCTAssertEqual(sheet.genki?.columns[1].label, "Sales region")
    }

    // MARK: SQL

    #if canImport(SQLite3)
    func testSQL() throws {
        var sheet = try converted()
        sheet.genki!.columns[0].type = .number
        let r = try SQL.run("SELECT full_name FROM sheet WHERE customer_id >= 4 ORDER BY customer_id;", on: sheet)
        XCTAssertEqual(r.columns, ["full_name"])
        XCTAssertEqual(r.rows, [["Henrik Eriksen"], ["Sean O'Hara"]])
        let counts = try SQL.run("SELECT sales_region, COUNT(*) AS n FROM sheet GROUP BY 1 ORDER BY 1", on: sheet)
        XCTAssertEqual(counts.rows, [["Copenhagen", "3"], ["Stockholm", "2"]])
        let json = try SQL.run("SELECT COUNT(*) FROM sheet, json_each(sheet.favourite_order)", on: sheet)
        XCTAssertEqual(json.rows, [["5"]])
    }

    func testSQLIsReadOnlyAndSingleStatement() throws {
        let sheet = try converted()
        XCTAssertThrowsError(try SQL.run("DELETE FROM sheet", on: sheet))
        XCTAssertThrowsError(try SQL.run("SELECT 1; SELECT 2", on: sheet))
        XCTAssertThrowsError(try SQL.run("SELEC nonsense", on: sheet))
        XCTAssertEqual(try SQL.run("SELECT 1;  ", on: sheet).rows, [["1"]])
    }

    func testSQLDatetimesAreUTC() throws {
        var sheet = try Sheet.load(csv: Data("at\n2026-12-01T09:30:00+01:00\n2026-12-01T09:00:00+00:00\n".utf8), sidecar: nil)
        sheet.convertToGenki(names: ["at"])
        sheet.genki!.columns[0].type = .datetime
        XCTAssertEqual(try SQL.run("SELECT at FROM sheet ORDER BY at", on: sheet).rows,
                       [["2026-12-01T08:30:00Z"], ["2026-12-01T09:00:00Z"]])
    }
    #endif
}
