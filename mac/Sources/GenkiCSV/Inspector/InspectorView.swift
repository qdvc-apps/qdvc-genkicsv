import Combine
import GenkiCore
import SwiftUI

/// What the inspector asks the window to do.
struct InspectorActions {
    var convert: () -> Void
    var runQuery: (_ name: String, _ sql: String) -> Void
    var reveal: (_ row: Int, _ column: Int) -> Void
}

/// The inspector beside the grid: column settings, the view, and saved
/// queries. The model is passed in, not read from the environment (hosted
/// AppKit views don't reliably inherit it).
struct InspectorView: View {
    @ObservedObject var model: SheetModel
    let actions: InspectorActions

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.inspectorTab) {
                ForEach(InspectorTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            switch model.inspectorTab {
            case .column: ColumnInspector(model: model, actions: actions)
            case .view: ViewInspector(model: model, settings: AppSettings.shared)
            case .queries: QueryInspector(model: model, actions: actions)
            }
        }
        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Shown where a feature needs a 元気CSV data sheet.
struct ConvertPrompt: View {
    let message: String
    let convert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plain CSV file").font(.headline)
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Convert to 元気CSV…", action: convert)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Column

struct ColumnInspector: View {
    @ObservedObject var model: SheetModel
    let actions: InspectorActions

    var body: some View {
        if let column = model.selectedColumn, column < model.columnCount {
            if model.isGenki, let spec = model.storedSpec(column) {
                ColumnForm(model: model, column: column, spec: spec, actions: actions).id(column)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    PlainColumnForm(model: model, column: column).id(column)
                    ConvertPrompt(message: "Convert this file to a 元気CSV data sheet to give its columns types, labels, NOT NULL rules and conditional formatting, and to save views and SQL queries. The data stays an ordinary CSV file; the extras go in a small file beside it.",
                                  convert: actions.convert)
                    Spacer()
                }
            }
        } else {
            Text("Select a column.").foregroundStyle(.secondary).padding(16)
            Spacer()
        }
    }
}

/// A plain CSV file's column: just its title.
struct PlainColumnForm: View {
    @ObservedObject var model: SheetModel
    let column: Int
    @State private var title = ""
    @State private var problem: String?

    var body: some View {
        Form {
            Section("Column \(ColumnNames.letters(column))") {
                if model.sheet.header != nil {
                    TextField("Title", text: $title).onSubmit(commit)
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                } else {
                    Text("This file has no header row (Sheet ▸ First Row Is Header).").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(height: 110)
        .onAppear { title = model.sheet.title(column) }
        .onChange(of: model.revision) { _, _ in title = model.sheet.title(column) }
    }

    private func commit() { problem = model.renameColumn(column, to: title) }
}

/// The type choices, with List and Set standing for any entry kind.
enum TypeChoice: String, CaseIterable, Identifiable {
    case any, text, number, date, datetime, localDatetime, categorical, list, set, caseNotes
    var id: String { rawValue }

    init(_ type: ColumnType) {
        switch type {
        case .any: self = .any
        case .text: self = .text
        case .number: self = .number
        case .date: self = .date
        case .datetime: self = .datetime
        case .localDatetime: self = .localDatetime
        case .categorical: self = .categorical
        case .list: self = .list
        case .set: self = .set
        case .caseNotes: self = .caseNotes
        }
    }

    func type(element: ScalarKind) -> ColumnType {
        switch self {
        case .any: return .any
        case .text: return .text
        case .number: return .number
        case .date: return .date
        case .datetime: return .datetime
        case .localDatetime: return .localDatetime
        case .categorical: return .categorical
        case .list: return .list(element)
        case .set: return .set(element)
        case .caseNotes: return .caseNotes
        }
    }

    var title: String {
        switch self {
        case .any: return "Any"
        case .text: return "Text"
        case .number: return "Number"
        case .date: return "Date"
        case .datetime: return "Datetime (with time zone)"
        case .localDatetime: return "Local datetime (no time zone)"
        case .categorical: return "Categorical"
        case .list: return "List"
        case .set: return "Set"
        case .caseNotes: return "Case Notes"
        }
    }
}

struct ColumnForm: View {
    @ObservedObject var model: SheetModel
    let column: Int
    let spec: ColumnSpec
    let actions: InspectorActions

    private enum Field: Hashable { case name, label }
    @FocusState private var focus: Field?
    @State private var name = ""
    @State private var label = ""
    @State private var nameProblem: String?

    var body: some View {
        Form {
            Section("Column") {
                TextField("Name", text: $name)
                    .font(.body.monospaced())
                    .focused($focus, equals: .name)
                    .onSubmit(commitName)
                if let nameProblem {
                    Text(nameProblem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                TextField("Label", text: $label)
                    .focused($focus, equals: .label)
                    .onSubmit(commitLabel)
            }

            Section("Type") {
                Picker("Type", selection: typeChoice) {
                    ForEach(TypeChoice.allCases) { Text($0.title).tag($0) }
                }
                if let kind = spec.type.elementKind {
                    Picker("Entries", selection: elementKind(current: kind)) {
                        ForEach(ScalarKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                Toggle("NOT NULL (can't be empty)", isOn: bind(\.notNull))
                typeHint
            }

            if spec.type == .number {
                Section("Number format") {
                    Picker("Decimal places", selection: decimals) {
                        Text("As stored").tag(-1)
                        ForEach(0...8, id: \.self) { Text("\($0)").tag($0) }
                    }
                    Toggle("Thousands separators", isOn: bind(\.thousandsSeparator))
                }
            }

            if spec.type == .categorical {
                CategoriesSection(model: model, column: column, spec: spec)
            }

            if spec.type.isCollection {
                Section("Cells show") {
                    Picker("Show", selection: bind(\.displayMode)) {
                        ForEach(CollectionDisplayMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    if spec.displayMode == .preview {
                        Stepper("First \(spec.displayCount) \(spec.type == .caseNotes ? "notes" : "entries")",
                                value: bind(\.displayCount), in: 1...20)
                    }
                }
            }

            Section("Conditional formatting") {
                if spec.type.supportsColourScale {
                    Picker("Colour scale", selection: bind(\.colourScale)) {
                        Text("None").tag(ColourScale?.none)
                        ForEach(ColourScale.allCases, id: \.self) { Text($0.displayName).tag(ColourScale?.some($0)) }
                    }
                }
                Toggle("Highlight duplicates in red", isOn: bind(\.highlightDuplicates))
                Toggle("Highlight empty cells in grey", isOn: bind(\.highlightEmpty))
            }

            let issues = model.analysis(column).issues
            if !issues.isEmpty {
                Section {
                    HStack {
                        Label("\(issues.count) \(issues.count == 1 ? "value doesn't" : "values don't") fit this column",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Button("Show") {
                            if let row = issues.keys.min() { actions.reveal(row, column) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onChange(of: spec) { _, _ in load() }
        .onChange(of: focus) { old, _ in
            if old == .name { commitName() }
            if old == .label { commitLabel() }
        }
    }

    @ViewBuilder private var typeHint: some View {
        let hint: String? = {
            switch spec.type {
            case .number: return "Stored like 1234.5. You can type 1,234.5."
            case .date: return "Stored like 2026-12-01. You can type “today”."
            case .datetime: return "Stored like 2026-12-01T09:30:00+01:00. Type a local time and your time zone is added, or “now”."
            case .localDatetime: return "Stored like 2026-12-01T09:30:00, with no time zone."
            case .categorical: return "Cells are chosen from the categories below."
            case .list, .set: return "Stored as JSON. Double-click a cell to edit its entries."
            case .caseNotes: return "Dated notes, stored as JSON. Double-click a cell to add one."
            default: return nil
            }
        }()
        if let hint { Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: Bindings that write only real changes

    /// The stored settings (not the effective ones: an inherited list of
    /// categories must not be copied into this column's own settings).
    private var current: ColumnSpec { model.storedSpec(column) ?? spec }

    private func bind<T: Equatable>(_ keyPath: WritableKeyPath<ColumnSpec, T>) -> Binding<T> {
        Binding(
            get: { current[keyPath: keyPath] },
            set: { value in
                var updated = current
                guard updated[keyPath: keyPath] != value else { return }
                updated[keyPath: keyPath] = value
                model.updateSpec(column, updated)
            })
    }

    private var typeChoice: Binding<TypeChoice> {
        Binding(
            get: { TypeChoice(current.type) },
            set: { choice in
                var updated = current
                let type = choice.type(element: current.type.elementKind ?? .text)
                guard type != updated.type else { return }
                updated.type = type
                model.updateSpec(column, updated, action: "Change Column Type")
            })
    }

    private func elementKind(current kind: ScalarKind) -> Binding<ScalarKind> {
        Binding(
            get: { current.type.elementKind ?? kind },
            set: { newKind in
                var updated = current
                switch updated.type {
                case .list: updated.type = .list(newKind)
                case .set: updated.type = .set(newKind)
                default: return
                }
                guard updated != current else { return }
                model.updateSpec(column, updated, action: "Change Column Type")
            })
    }

    private var decimals: Binding<Int> {
        Binding(
            get: { current.decimals ?? -1 },
            set: { value in
                var updated = current
                updated.decimals = value < 0 ? nil : value
                guard updated != current else { return }
                model.updateSpec(column, updated)
            })
    }

    // MARK: Text fields

    private func load() {
        name = spec.name
        label = spec.label
        nameProblem = nil
    }

    private func commitName() {
        nameProblem = model.renameColumn(column, to: name)
    }

    private func commitLabel() {
        var updated = current
        guard updated.label != label else { return }
        updated.label = label
        model.updateSpec(column, updated, action: "Change Label")
    }

}

// MARK: - View

struct ViewInspector: View {
    @ObservedObject var model: SheetModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Sort") {
                if settings.sortingRearrangesRows {
                    Text("Sorting rearranges the rows in the file, and is saved with it (Settings ▸ General).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.columnCount > 0 {
                        Menu("Sort Rows By") {
                            ForEach(0..<model.columnCount, id: \.self) { c in
                                Menu(model.heading(c)) {
                                    Button("Ascending") { model.sortRows(by: [SortSpec(column: c, ascending: true)]) }
                                    Button("Descending") { model.sortRows(by: [SortSpec(column: c, ascending: false)]) }
                                }
                            }
                        }
                    }
                }
                if model.view.sort.isEmpty {
                    if !settings.sortingRearrangesRows {
                        Text("In file order. Right-click a column heading to sort.").foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(Array(model.view.sort.enumerated()), id: \.offset) { k, sort in
                        HStack {
                            Text(model.heading(sort.column))
                            Spacer()
                            Button(sort.ascending ? "Ascending" : "Descending") {
                                var v = model.view
                                v.sort[k].ascending.toggle()
                                model.setView(v)
                            }
                            .buttonStyle(.borderless)
                            Button { removeSort(k) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if model.columnCount > 0 && !settings.sortingRearrangesRows {
                    Menu("Then Sort By") {
                        ForEach(0..<model.columnCount, id: \.self) { c in
                            Button(model.heading(c)) {
                                var v = model.view
                                v.sort.removeAll { $0.column == c }
                                v.sort.append(SortSpec(column: c, ascending: true))
                                model.setView(v)
                            }
                        }
                    }
                }
            }

            Section("Filter") {
                ForEach(Array(model.view.filter.indices), id: \.self) { k in
                    FilterRow(model: model, index: k)
                }
                HStack {
                    Button("Add Rule") {
                        var v = model.view
                        v.filter.append(FilterSpec(column: model.selectedColumn ?? 0))
                        model.setView(v)
                    }
                    .disabled(model.columnCount == 0)
                    Spacer()
                    if !model.view.filter.isEmpty {
                        Text("Rows must match every rule.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if model.isGenki {
                Section("Cluster") {
                    Picker("Group rows by", selection: clusterBinding) {
                        Text("None").tag(-1)
                        ForEach(categoricalColumns, id: \.self) { Text(model.heading($0)).tag($0) }
                    }
                    if categoricalColumns.isEmpty {
                        Text("Clustering needs a Categorical column.").font(.caption).foregroundStyle(.secondary)
                    }
                    if model.view.cluster != nil {
                        HStack {
                            Button("Expand All") { model.setAllGroups(collapsed: false) }
                            Button("Collapse All") { model.setAllGroups(collapsed: true) }
                        }
                    }
                }
                Section("Default view") {
                    Text("The sort, filter and clustering this sheet opens with.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Save as Default") { model.saveViewAsDefault() }
                        Button("Revert to Default") { model.revertToDefaultView() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var categoricalColumns: [Int] {
        (0..<model.columnCount).filter { model.spec($0)?.type == .categorical }
    }

    private var clusterBinding: Binding<Int> {
        Binding(
            get: { model.view.cluster ?? -1 },
            set: { value in
                var v = model.view
                v.cluster = value < 0 ? nil : value
                v.collapsed = []
                model.setView(v)
            })
    }

    private func removeSort(_ k: Int) {
        var v = model.view
        guard k < v.sort.count else { return }
        v.sort.remove(at: k)
        model.setView(v)
    }
}

struct FilterRow: View {
    @ObservedObject var model: SheetModel
    let index: Int

    var body: some View {
        if index < model.view.filter.count {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("Column", selection: binding(\.column)) {
                        ForEach(0..<model.columnCount, id: \.self) { Text(model.heading($0)).tag($0) }
                    }
                    .labelsHidden()
                    Button {
                        var v = model.view
                        v.filter.remove(at: index)
                        model.setView(v)
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                }
                HStack {
                    Picker("Operator", selection: binding(\.op)) {
                        ForEach(FilterOperator.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if model.view.filter[index].op.needsValue {
                        TextField("Value", text: binding(\.value))
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func binding<T: Equatable>(_ keyPath: WritableKeyPath<FilterSpec, T>) -> Binding<T> {
        Binding(
            get: { model.view.filter[min(index, model.view.filter.count - 1)][keyPath: keyPath] },
            set: { value in
                var v = model.view
                guard index < v.filter.count, v.filter[index][keyPath: keyPath] != value else { return }
                v.filter[index][keyPath: keyPath] = value
                model.setView(v)
            })
    }
}

// MARK: - Queries

struct QueryInspector: View {
    @ObservedObject var model: SheetModel
    let actions: InspectorActions

    @State private var selection: SavedQuery.ID?
    @State private var name = ""
    @State private var sql = "SELECT *\nFROM sheet\nLIMIT 100"

    var body: some View {
        if !model.isGenki {
            ConvertPrompt(message: "SQL queries run on 元気CSV data sheets, whose columns have database-friendly names and types.",
                          convert: actions.convert)
            Spacer()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                List(model.queries, selection: $selection) { query in
                    Text(query.name).tag(query.id)
                }
                .frame(minHeight: 90, maxHeight: 140)
                .onChange(of: selection) { _, id in
                    if let query = model.queries.first(where: { $0.id == id }) {
                        name = query.name
                        sql = query.sql
                    }
                }

                TextField("Name", text: $name)
                TextEditor(text: $sql)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 140)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))

                HStack {
                    Button("Run") { actions.runQuery(name.isEmpty ? "Query" : name, sql) }
                        .keyboardShortcut(.return, modifiers: .command)
                    Spacer()
                    Button("New") {
                        selection = nil
                        name = ""
                        sql = "SELECT *\nFROM sheet\nLIMIT 100"
                    }
                    Button(selection == nil ? "Save" : "Update") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Delete") {
                        if let selection { model.deleteQuery(selection) }
                        selection = nil
                    }
                    .disabled(selection == nil)
                }

                Text("The sheet is the table **sheet**. Columns: \(columnList)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
        }
    }

    private var columnList: String {
        (0..<model.columnCount).compactMap { c in
            model.spec(c).map { "\($0.name) (\($0.type.displayName.lowercased()))" }
        }.joined(separator: ", ") + "."
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let selection, var query = model.queries.first(where: { $0.id == selection }) {
            query.name = trimmed
            query.sql = sql
            model.saveQuery(query)
        } else {
            let query = SavedQuery(name: trimmed, sql: sql)
            model.saveQuery(query)
            selection = query.id
        }
    }
}
