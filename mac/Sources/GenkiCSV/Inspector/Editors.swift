import GenkiCore
import SwiftUI

// MARK: - Convert to 元気CSV

/// The sheet shown before converting: every column's proposed name, editable.
struct ConvertView: View {
    let titles: [String]
    let fileName: String
    let hasHeader: Bool
    let onConvert: ([String]) -> Void
    let onCancel: () -> Void
    @State private var names: [String]

    init(titles: [String], names: [String], fileName: String, hasHeader: Bool,
         onConvert: @escaping ([String]) -> Void, onCancel: @escaping () -> Void) {
        self.titles = titles
        self.fileName = fileName
        self.hasHeader = hasHeader
        self.onConvert = onConvert
        self.onCancel = onCancel
        _names = State(initialValue: names)
    }

    private var problems: [String?] {
        names.indices.map { k in
            ColumnNames.problem(with: names[k], others: names.enumerated().filter { $0.offset != k }.map(\.element))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Convert to a 元気CSV data sheet").font(.title2.bold())
            Text(hasHeader
                 ? "Each column needs a database-friendly name: lower-case letters, digits and underscores, like customer_id. The header row will use these names, and the current titles become the columns' labels."
                 : "This file has no header row, so one will be added with these names: lower-case letters, digits and underscores, like customer_id.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Types, labels and the other settings are saved in “\(fileName).genki” beside the file. The data stays an ordinary CSV file.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(names.indices, id: \.self) { k in
                        HStack(spacing: 8) {
                            Text(titles[k].isEmpty ? "(untitled)" : titles[k])
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: 190, alignment: .leading)
                                .foregroundStyle(titles[k].isEmpty ? .secondary : .primary)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            TextField("name", text: $names[k])
                                .font(.body.monospaced())
                                .textFieldStyle(.roundedBorder)
                            Image(systemName: problems[k] == nil ? "checkmark.circle" : "exclamationmark.triangle.fill")
                                .foregroundStyle(problems[k] == nil ? Color.green : Color.red)
                                .help(problems[k] ?? "OK")
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 120, maxHeight: 340)

            if let first = problems.compactMap({ $0 }).first {
                Text(first).font(.callout).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("Convert") { onConvert(names) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problems.contains { $0 != nil })
            }
        }
        .padding(20)
        .frame(width: 580)
    }
}

// MARK: - Lists and sets

private struct CollectionEntry: Identifiable {
    let id = UUID()
    var text: String
}

/// Edits the entries of a List or Set cell.
struct CollectionEditor: View {
    let title: String
    let kind: ScalarKind
    let isSet: Bool
    /// Stores the entries; returns why they were refused, or nil.
    let onSave: ([String]) -> String?
    let onCancel: () -> Void
    @State private var entries: [CollectionEntry]
    @State private var problem: String?

    init(title: String, kind: ScalarKind, isSet: Bool, entries: [String],
         onSave: @escaping ([String]) -> String?, onCancel: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.isSet = isSet
        self.onSave = onSave
        self.onCancel = onCancel
        _entries = State(initialValue: entries.map { CollectionEntry(text: $0) })
    }

    private var placeholder: String {
        switch kind {
        case .text: return "Text"
        case .number: return "1234.5"
        case .date: return "2026-12-01"
        case .datetime: return "2026-12-01 09:30"
        case .localDatetime: return "2026-12-01 09:30"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text("\(isSet ? "Set" : "List") of \(kind.displayName.lowercased())\(isSet ? ": no repeats, kept sorted" : "")")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach($entries) { $entry in
                        HStack(spacing: 6) {
                            TextField(placeholder, text: $entry.text)
                                .textFieldStyle(.roundedBorder)
                            if !isSet {
                                Button { move(entry.id, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .buttonStyle(.borderless)
                                    .disabled(entries.first?.id == entry.id)
                                Button { move(entry.id, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .buttonStyle(.borderless)
                                    .disabled(entries.last?.id == entry.id)
                            }
                            Button { entries.removeAll { $0.id == entry.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .frame(minHeight: 80, maxHeight: 260)
            Button { entries.append(CollectionEntry(text: "")) } label: { Label("Add Entry", systemImage: "plus") }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save") { problem = onSave(entries.map(\.text)) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let k = entries.firstIndex(where: { $0.id == id }) else { return }
        let target = k + offset
        guard entries.indices.contains(target) else { return }
        entries.swapAt(k, target)
    }
}

// MARK: - Case notes

/// Edits a Case Notes cell: dated notes, oldest first.
struct CaseNotesEditor: View {
    let title: String
    let onSave: ([CaseNote]) -> String?
    let onCancel: () -> Void
    @State private var notes: [CaseNote]
    @State private var problem: String?

    init(title: String, notes: [CaseNote], onSave: @escaping ([CaseNote]) -> String?, onCancel: @escaping () -> Void) {
        self.title = title
        self.onSave = onSave
        self.onCancel = onCancel
        _notes = State(initialValue: notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text("Case notes, oldest first. Times without an offset are in your time zone.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach($notes) { $note in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                TextField("Date and time", text: $note.at)
                                    .font(.callout.monospaced())
                                    .textFieldStyle(.roundedBorder)
                                Button { notes.removeAll { $0.id == note.id } } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .help("Delete this note")
                            }
                            TextEditor(text: $note.text)
                                .font(.body)
                                .frame(minHeight: 54)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
                        }
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 380)
            Button {
                let now = Values.normaliseDateTime("now", zoned: true, now: Date(), timeZone: .current) ?? ""
                notes.append(CaseNote(at: now, text: ""))
            } label: { Label("Add Note", systemImage: "plus") }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Text("Blank notes are dropped.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save") { problem = onSave(notes) }
            }
        }
        .padding(14)
        .frame(width: 420)
    }
}
