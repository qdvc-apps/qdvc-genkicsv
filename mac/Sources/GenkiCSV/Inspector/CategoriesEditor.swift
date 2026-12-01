import AppKit
import Combine
import GenkiCore
import SwiftUI

/// The inspector's Categories section for a Categorical column: its own list
/// of categories (with colours), or the list of another Categorical column.
struct CategoriesSection: View {
    @ObservedObject var model: SheetModel
    let column: Int
    /// The column's stored settings.
    let spec: ColumnSpec
    @State private var newCategory = ""
    @State private var problem: String?

    /// Other Categorical columns this one could take its categories from.
    private var sources: [Int] {
        (0..<model.columnCount).filter { $0 != column && model.storedSpec($0)?.type == .categorical }
    }

    var body: some View {
        Section("Categories") {
            Picker("Categories", selection: sourceBinding) {
                Text("Its own list").tag("")
                ForEach(sources, id: \.self) { c in
                    Text("Same as “\(model.heading(c))”").tag(model.sheet.title(c))
                }
                if let from = spec.categoriesFrom, model.sheet.columnIndex(named: from) == nil {
                    Text("Same as “\(from)” (missing)").tag(from)
                }
            }
            if spec.categoriesFrom != nil {
                inheritedList
            } else {
                ownList
            }
        }
    }

    // MARK: Inherited

    @ViewBuilder private var inheritedList: some View {
        let source = model.sheet.categorySource(column)
        if let reason = source.problem {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if let owner = source.owner, let ownerSpec = model.storedSpec(owner) {
            ForEach(ownerSpec.categories, id: \.self) { name in
                HStack(spacing: 8) {
                    CategorySwatch(hex: ownerSpec.categoryColours[name])
                    Text(name)
                }
            }
            HStack {
                Text("Edit these in “\(model.heading(owner))”.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Go to Column") { model.selectedColumn = owner }
            }
        }
    }

    // MARK: Own list

    @ViewBuilder private var ownList: some View {
        ForEach(Array(spec.categories.enumerated()), id: \.element) { k, name in
            CategoryRow(model: model, owner: column, name: name, index: k, count: spec.categories.count,
                        colour: spec.categoryColours[name], onProblem: { problem = $0 })
        }
        HStack {
            TextField("New category", text: $newCategory).onSubmit(add)
            Button("Add", action: add)
                .disabled(newCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let problem {
            Text(problem).font(.caption).foregroundStyle(.red)
        }
        HStack {
            Button("Colour All") { model.colourAllCategories(owner: column) }
                .disabled(spec.categories.allSatisfy { spec.categoryColours[$0] != nil })
                .help("Give every category without a colour one of the app's pastels")
            Button("Add Values from Cells") { addValuesFromCells() }
                .disabled(missingValues.isEmpty)
                .help("Add the values in this column's cells that aren't categories yet")
        }
        let users = model.sheet.categoryDependents(of: column)
        if !users.isEmpty {
            Text("Also used by " + users.map { "“\(model.heading($0))”" }.joined(separator: ", ") + ".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var sourceBinding: Binding<String> {
        Binding(
            get: { spec.categoriesFrom ?? "" },
            set: { value in
                guard var updated = model.storedSpec(column) else { return }
                let from: String? = value.isEmpty ? nil : value
                guard updated.categoriesFrom != from else { return }
                updated.categoriesFrom = from
                model.updateSpec(column, updated, action: from == nil ? "Use Own Categories" : "Share Categories")
            })
    }

    /// Values in this column (and the columns sharing its list) that aren't categories.
    private var missingValues: [String] {
        let known = Set(spec.categories)
        var seen = Set<String>()
        var out: [String] = []
        for c in [column] + model.sheet.categoryDependents(of: column) {
            for value in model.distinctValues(c) where !known.contains(value) && seen.insert(value).inserted {
                out.append(value)
            }
        }
        return out
    }

    private func add() {
        let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if spec.categories.contains(name) {
            problem = "There's already a category called “\(name)”."
            return
        }
        problem = nil
        model.addCategory(name, column: column)
        newCategory = ""
    }

    private func addValuesFromCells() {
        guard var updated = model.storedSpec(column) else { return }
        updated.categories += missingValues
        model.updateSpec(column, updated, action: "Add Categories")
    }
}

/// One category in a column's own list.
struct CategoryRow: View {
    @ObservedObject var model: SheetModel
    let owner: Int
    let name: String
    let index: Int
    let count: Int
    let colour: String?
    let onProblem: (String?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            ColorPicker("Colour", selection: colourBinding, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 38)
                .help("The category's colour")
            if colour != nil {
                Button { setColour(nil) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .help("No colour")
            }
            TextField("Category", text: $text)
                .focused($focused)
                .onSubmit(rename)
            Button { move(by: -1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless)
                .disabled(index == 0)
            Button { move(by: 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless)
                .disabled(index == count - 1)
            Button { delete() } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove this category (cells with it will be flagged)")
        }
        .onAppear { text = name }
        .onChange(of: name) { _, new in text = new }
        .onChange(of: focused) { was, _ in if was { rename() } }
    }

    private var colourBinding: Binding<Color> {
        Binding(
            get: {
                guard let rgb = colour.flatMap({ RGB(hexString: $0) }) else { return Color(nsColor: .clear) }
                return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
            },
            set: { new in
                guard let srgb = NSColor(new).usingColorSpace(.sRGB) else { return }
                setColour(RGB(Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent)).hexString)
            })
    }

    private func setColour(_ hex: String?) {
        guard var spec = model.storedSpec(owner), spec.categoryColours[name] != hex else { return }
        spec.categoryColours[name] = hex
        model.updateSpec(owner, spec, action: "Category Colour")
    }

    private func rename() {
        let problem = model.renameCategory(name, to: text, owner: owner)
        onProblem(problem)
        if problem != nil { text = name }
    }

    private func move(by offset: Int) {
        guard var spec = model.storedSpec(owner), let k = spec.categories.firstIndex(of: name),
              spec.categories.indices.contains(k + offset) else { return }
        spec.categories.swapAt(k, k + offset)
        model.updateSpec(owner, spec, action: "Move Category")
    }

    private func delete() {
        guard var spec = model.storedSpec(owner) else { return }
        spec.categories.removeAll { $0 == name }
        spec.categoryColours[name] = nil
        model.updateSpec(owner, spec, action: "Remove Category")
    }
}

/// A small round colour swatch (empty outline for no colour).
struct CategorySwatch: View {
    let hex: String?

    var body: some View {
        if let rgb = hex.flatMap({ RGB(hexString: $0) }) {
            Circle()
                .fill(Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1))
                .overlay(Circle().stroke(Color(nsColor: .separatorColor)))
                .frame(width: 12, height: 12)
        } else {
            Circle().stroke(Color(nsColor: .separatorColor)).frame(width: 12, height: 12)
        }
    }
}
