import AppKit
import GenkiCore
import SwiftUI

/// The grid: an NSTableView with a spreadsheet's cell selection, editing,
/// copy and paste, plus the status bar under it.
///
/// Coordinates: a *line* is a line of the grid (a row or a group header, as
/// in `SheetModel.items`); a *row* is a row of the sheet; a *column* is a
/// column of the sheet (the table's column index minus one, after the row
/// numbers).
@MainActor
final class GridViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSTextFieldDelegate, NSMenuDelegate, NSMenuItemValidation {
    struct Point: Equatable {
        var line: Int
        var column: Int
    }

    let model: SheetModel
    let table = GridTableView()
    private let scrollView = NSScrollView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var observer: UUID?
    private var settingsObserver: NSObjectProtocol?
    private let headerMenu = NSMenu()

    private var anchor: Point?
    private var cursor: Point?
    private var editing: (point: Point, row: Int)?
    private weak var editingCell: GridCellView?
    private var popover: NSPopover?
    private var rebuilding = false

    private static let cellID = NSUserInterfaceItemIdentifier("cell")
    private static let groupID = NSUserInterfaceItemIdentifier("group")
    private static let numberColumnID = NSUserInterfaceItemIdentifier("#")

    init(model: SheetModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Building

    override func loadView() {
        let container = NSView()

        table.grid = self
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.gridStyleMask = []
        table.selectionHighlightStyle = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAlternatingRowBackgroundColors = false
        table.floatsGroupRows = true
        table.focusRingType = .none
        headerMenu.delegate = self
        table.headerView?.menu = headerMenu

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let divider = NSBox()
        divider.boxType = .separator
        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        for v in [scrollView, divider, statusLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            divider.topAnchor.constraint(equalTo: scrollView.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            statusLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5),
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 360),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        observer = model.observe { [weak self] change in self?.modelChanged(change) }
        settingsObserver = NotificationCenter.default.addObserver(forName: AppSettings.didChange, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildColumns() }
        }
        rebuildColumns()
        if !model.items.isEmpty && model.columnCount > 0 {
            let start = Point(line: firstRowLine(from: 0, step: 1) ?? 0, column: 0)
            anchor = start
            cursor = start
        }
        updateStatus()
    }

    private func rebuildColumns() {
        rebuilding = true
        defer { rebuilding = false }
        let settings = AppSettings.shared
        let twoLines = model.isGenki && settings.headerStyle == .both
        let headerHeight: CGFloat = twoLines ? 38 : 28
        if table.headerView?.frame.height != headerHeight {
            let header = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: table.bounds.width, height: headerHeight))
            header.menu = headerMenu
            table.headerView = header
            scrollView.tile()
        }
        while let last = table.tableColumns.last { table.removeTableColumn(last) }
        let numbers = NSTableColumn(identifier: Self.numberColumnID)
        numbers.title = ""
        numbers.width = max(40, CGFloat(String(model.sheet.rowCount).count) * 8 + 18)
        numbers.minWidth = 32
        numbers.resizingMask = []
        table.addTableColumn(numbers)
        for c in 0..<model.columnCount {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(c)"))
            let heading = GridHeaderCell(textCell: "")
            column.headerCell = heading
            if let spec = model.storedSpec(c) {
                switch settings.headerStyle {
                case .name: column.title = spec.name
                case .label: column.title = spec.title
                case .both:
                    column.title = spec.title
                    heading.subtitle = spec.label.isEmpty ? nil : spec.name
                }
            } else {
                column.title = model.sheet.title(c)
            }
            if let spec = model.spec(c) {
                column.headerToolTip = spec.name + " · " + spec.type.displayName + (spec.notNull ? " · NOT NULL" : "")
            }
            column.width = CGFloat(model.spec(c)?.width ?? 140)
            column.minWidth = 36
            column.maxWidth = 4000
            column.resizingMask = .userResizingMask
            table.addTableColumn(column)
        }
        updateSortIndicators()
        table.reloadData()
    }

    private func updateSortIndicators() {
        for (k, column) in table.tableColumns.enumerated() where k > 0 {
            let sort = model.view.sort.first { $0.column == k - 1 }
            let image: NSImage? = sort.flatMap {
                NSImage(named: $0.ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator")
            }
            table.setIndicatorImage(image, in: column)
        }
    }

    private func modelChanged(_ change: SheetChange) {
        switch change {
        case .structure:
            rebuildColumns()
        case .rows:
            updateSortIndicators()
            table.reloadData()
        case .cells:
            let visible = table.rows(in: table.visibleRect)
            if visible.length > 0 {
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                                 columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
            }
        }
        clampSelection()
        updateStatus()
    }

    // MARK: Data source and delegate

    func numberOfRows(in tableView: NSTableView) -> Int { model.items.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .group = model.items[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .group = model.items[row] { return 26 }
        return 22
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row line: Int) -> NSView? {
        switch model.items[line] {
        case .group(let group):
            let view = tableView.makeView(withIdentifier: Self.groupID, owner: nil) as? GroupHeaderView
                ?? GroupHeaderView(identifier: Self.groupID)
            let clusterSpec = model.view.cluster.flatMap { model.spec($0) }
            view.configure(group, column: model.view.cluster.map { model.heading($0) } ?? "",
                           colour: clusterSpec.flatMap { Display.categoryColour(group.key, spec: $0) }.map { Self.colour($0) })
            return view
        case .row(let row):
            guard let tableColumn else { return nil }
            let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? GridCellView
                ?? GridCellView(identifier: Self.cellID)
            let column = dataColumn(tableColumn)
            configure(cell, line: line, row: row, column: column)
            return cell
        }
    }

    private func dataColumn(_ tableColumn: NSTableColumn) -> Int {
        let id = tableColumn.identifier.rawValue
        return id.hasPrefix("c") ? Int(id.dropFirst()) ?? -1 : -1
    }

    private func configure(_ cell: GridCellView, line: Int, row: Int, column: Int) {
        cell.endEditingAppearance()
        cell.chip = nil
        if column < 0 {
            cell.setFont(AppSettings.systemFont(.sans, size: AppSettings.cellFontSize))
            cell.label.stringValue = String(row + 1)
            cell.label.alignment = .right
            cell.label.textColor = .secondaryLabelColor
            cell.fill = NSColor.windowBackgroundColor.withAlphaComponent(0.6)
            cell.flag = nil
            cell.isCursor = false
            cell.isSelected = selection.map { $0.lines.contains(line) } ?? false
            return
        }
        let raw = model.sheet.value(row, column)
        let spec = model.spec(column)
        cell.setFont(AppSettings.shared.cellFont(for: spec?.type))
        cell.label.stringValue = Display.text(raw, spec: spec)
        cell.label.alignment = spec?.type == .number ? .right : .left
        cell.label.textColor = .labelColor
        var fill: NSColor?
        var flag: String?
        if let spec {
            let analysis = model.analysis(column)
            if let rgb = Display.scaleColour(raw, spec: spec, analysis: analysis) {
                fill = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.65)
            }
            if spec.highlightEmpty && Validation.isEmpty(raw, type: spec.type) {
                fill = NSColor.systemGray.withAlphaComponent(0.22)
            }
            if spec.highlightDuplicates && analysis.duplicates.contains(raw) {
                fill = NSColor.systemRed.withAlphaComponent(0.28)
            }
            flag = analysis.issues[row]
            cell.chip = Display.categoryColour(raw, spec: spec).map { Self.colour($0).withAlphaComponent(0.8) }
        }
        cell.fill = fill
        cell.flag = flag
        cell.isSelected = isSelected(line: line, column: column)
        cell.isCursor = cursor == Point(line: line, column: column)
    }

    static func colour(_ rgb: RGB) -> NSColor {
        NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        let column = dataColumn(tableColumn)
        if column >= 0 { selectColumns(column...column) }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        guard !rebuilding, let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
        let c = dataColumn(column)
        if c >= 0 { model.setWidth(Double(column.width), column: c) }
    }

    // MARK: Selection

    private var selection: (lines: ClosedRange<Int>, columns: ClosedRange<Int>)? {
        guard let a = anchor, let c = cursor else { return nil }
        return (min(a.line, c.line)...max(a.line, c.line), min(a.column, c.column)...max(a.column, c.column))
    }

    private func isSelected(line: Int, column: Int) -> Bool {
        guard let s = selection else { return false }
        return s.lines.contains(line) && s.columns.contains(column)
    }

    /// The sheet rows in the selection (group headers skipped).
    var selectedRows: [Int] {
        guard let s = selection else { return [] }
        return s.lines.compactMap { $0 < model.items.count ? model.items[$0].row : nil }
    }

    var selectedColumns: ClosedRange<Int>? { selection?.columns }

    private func firstRowLine(from line: Int, step: Int) -> Int? {
        var l = line
        while l >= 0 && l < model.items.count {
            if model.items[l].row != nil { return l }
            l += step
        }
        return nil
    }

    private func clampSelection() {
        guard !model.items.isEmpty, model.columnCount > 0 else {
            anchor = nil
            cursor = nil
            return
        }
        func clamp(_ p: Point?) -> Point? {
            guard let p else { return nil }
            return Point(line: min(p.line, model.items.count - 1), column: min(p.column, model.columnCount - 1))
        }
        anchor = clamp(anchor)
        cursor = clamp(cursor)
        refreshSelection()
    }

    private func moveCursor(to point: Point, extend: Bool, scroll: Bool = true) {
        guard !model.items.isEmpty, model.columnCount > 0 else { return }
        let p = Point(line: min(max(point.line, 0), model.items.count - 1),
                      column: min(max(point.column, 0), model.columnCount - 1))
        cursor = p
        if !extend || anchor == nil { anchor = p }
        if model.selectedColumn != p.column { model.selectedColumn = p.column }
        if scroll {
            table.scrollRowToVisible(p.line)
            table.scrollColumnToVisible(p.column + 1)
        }
        refreshSelection()
        updateStatus()
    }

    private func selectColumns(_ columns: ClosedRange<Int>) {
        guard !model.items.isEmpty else { return }
        anchor = Point(line: model.items.count - 1, column: columns.upperBound)
        cursor = Point(line: 0, column: columns.lowerBound)
        if model.selectedColumn != columns.lowerBound { model.selectedColumn = columns.lowerBound }
        refreshSelection()
        updateStatus()
    }

    func selectAllCells() {
        guard !model.items.isEmpty, model.columnCount > 0 else { return }
        anchor = Point(line: model.items.count - 1, column: model.columnCount - 1)
        cursor = Point(line: 0, column: 0)
        refreshSelection()
        updateStatus()
    }

    /// Puts the cursor on a sheet cell, if its row is shown.
    func reveal(row: Int, column: Int) {
        if let line = model.items.firstIndex(where: { $0.row == row }) {
            moveCursor(to: Point(line: line, column: column), extend: false)
        }
    }

    /// Updates selection drawing in the cells on screen (no reload).
    private func refreshSelection() {
        let rows = table.rows(in: table.visibleRect)
        guard rows.length > 0 else { return }
        for line in rows.location..<(rows.location + rows.length) {
            for k in 0..<table.numberOfColumns {
                guard let cell = table.view(atColumn: k, row: line, makeIfNecessary: false) as? GridCellView else { continue }
                if k == 0 {
                    cell.isSelected = selection.map { $0.lines.contains(line) } ?? false
                } else {
                    cell.isSelected = isSelected(line: line, column: k - 1)
                    cell.isCursor = cursor == Point(line: line, column: k - 1)
                }
            }
        }
    }

    // MARK: Mouse

    func handleMouseDown(_ event: NSEvent) {
        let p = table.convert(event.locationInWindow, from: nil)
        let line = table.row(at: p), k = table.column(at: p)
        guard line >= 0, line < model.items.count else { return }
        if case .group(let group) = model.items[line] {
            model.toggleGroup(group.key)
            return
        }
        let extend = event.modifierFlags.contains(.shift)
        if k == 0 {
            // Row numbers select whole rows.
            let from = extend ? (anchor?.line ?? line) : line
            anchor = Point(line: from, column: 0)
            cursor = Point(line: line, column: max(0, model.columnCount - 1))
            refreshSelection()
            updateStatus()
            return
        }
        guard k > 0 else { return }
        moveCursor(to: Point(line: line, column: k - 1), extend: extend, scroll: false)
        if event.clickCount == 2 && !extend { beginEditing() }
    }

    func handleMouseDragged(_ event: NSEvent) {
        let p = table.convert(event.locationInWindow, from: nil)
        let line = table.row(at: p), k = table.column(at: p)
        if line >= 0, line < model.items.count, k > 0, model.items[line].row != nil {
            moveCursor(to: Point(line: line, column: k - 1), extend: true, scroll: false)
        }
        table.autoscroll(with: event)
    }

    // MARK: Keyboard

    /// Handles a key; returns false to let the table have it.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        let shift = flags.contains(.shift), command = flags.contains(.command)
        guard cursor != nil else {
            if let line = firstRowLine(from: 0, step: 1), model.columnCount > 0 {
                moveCursor(to: Point(line: line, column: 0), extend: false)
                return true
            }
            return false
        }
        switch event.keyCode {
        case 123: move(dx: -1, dy: 0, extend: shift, toEdge: command); return true      // ←
        case 124: move(dx: 1, dy: 0, extend: shift, toEdge: command); return true       // →
        case 125: move(dx: 0, dy: 1, extend: shift, toEdge: command); return true       // ↓
        case 126: move(dx: 0, dy: -1, extend: shift, toEdge: command); return true      // ↑
        case 115: move(dx: 0, dy: -1, extend: shift, toEdge: true); return true         // Home
        case 119: move(dx: 0, dy: 1, extend: shift, toEdge: true); return true          // End
        case 116, 121:                                                                   // Page Up/Down
            let page = max(1, Int(scrollView.contentView.bounds.height / 22) - 1)
            move(dx: 0, dy: event.keyCode == 116 ? -page : page, extend: shift)
            return true
        case 48: move(dx: shift ? -1 : 1, dy: 0, extend: false); return true            // Tab
        case 36, 76:                                                                     // Return, Enter
            if command { return false }
            beginEditing()
            return true
        case 51, 117:                                                                    // Delete
            if command { return false }
            clearSelectedCells(action: "Clear")
            return true
        case 53:                                                                         // Esc
            anchor = cursor
            refreshSelection()
            updateStatus()
            return true
        default:
            break
        }
        if command || flags.contains(.control) { return false }
        if let typed = event.characters, !typed.isEmpty,
           typed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && ($0.value < 0xF700 || $0.value > 0xF8FF) }) {
            beginEditing(initial: typed)
            return true
        }
        return false
    }

    private func move(dx: Int, dy: Int, extend: Bool, toEdge: Bool = false) {
        guard let cur = cursor else { return }
        var column = cur.column
        var line = cur.line
        if dx != 0 { column = toEdge ? (dx < 0 ? 0 : model.columnCount - 1) : column + dx }
        if dy != 0 {
            let step = dy < 0 ? -1 : 1
            let target = toEdge ? (dy < 0 ? 0 : model.items.count - 1) : line + dy
            let clamped = min(max(target, 0), model.items.count - 1)
            line = firstRowLine(from: clamped, step: step) ?? firstRowLine(from: clamped, step: -step) ?? line
        }
        moveCursor(to: Point(line: line, column: column), extend: extend)
    }

    // MARK: Editing

    /// Starts editing the cursor's cell: typed values in place; categories
    /// from a menu; collections in an editor.
    func beginEditing(initial: String? = nil, asText: Bool = false) {
        guard editing == nil, let cur = cursor, cur.line < model.items.count,
              let row = model.items[cur.line].row, cur.column < model.columnCount else { return }
        if !asText, let type = model.spec(cur.column)?.type {
            if type == .categorical {
                showCategoryMenu(cur, row: row)
                return
            }
            if type.isCollection {
                showCollectionEditor(cur, row: row)
                return
            }
        }
        table.scrollRowToVisible(cur.line)
        table.scrollColumnToVisible(cur.column + 1)
        guard let cell = table.view(atColumn: cur.column + 1, row: cur.line, makeIfNecessary: true) as? GridCellView else {
            return
        }
        let field = cell.label
        field.stringValue = initial ?? model.sheet.value(row, cur.column)
        field.isEditable = true
        field.isSelectable = true
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.delegate = self
        editing = (cur, row)
        editingCell = cell
        view.window?.makeFirstResponder(field)
        if initial != nil, let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancelEditing()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            finishEditing(dx: 0, dy: 1)
            return true
        case #selector(NSResponder.insertTab(_:)):
            finishEditing(dx: 1, dy: 0)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            finishEditing(dx: -1, dy: 0)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if editing != nil { finishEditing(dx: 0, dy: 0) }
    }

    private func stopFieldEditing(_ cell: GridCellView?) {
        if let cell, cell.label.currentEditor() != nil { view.window?.makeFirstResponder(table) }
        cell?.endEditingAppearance()
    }

    private func finishEditing(dx: Int, dy: Int) {
        guard let e = editing else { return }
        let cell = editingCell
        let text = cell?.label.stringValue ?? ""
        editing = nil
        editingCell = nil
        stopFieldEditing(cell)
        if let problem = model.commit(text, row: e.row, column: e.point.column) {
            reloadLine(e.point.line)
            refuse(problem, at: e.point, retry: text)
            return
        }
        if dx != 0 || dy != 0 { move(dx: dx, dy: dy, extend: false) }
    }

    private func cancelEditing() {
        guard let e = editing else { return }
        let cell = editingCell
        editing = nil
        editingCell = nil
        cell?.label.abortEditing()
        stopFieldEditing(cell)
        reloadLine(e.point.line)
    }

    private func reloadLine(_ line: Int) {
        guard line < table.numberOfRows else { return }
        table.reloadData(forRowIndexes: IndexSet(integer: line), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    /// Explains why a value was refused, and offers to edit it again.
    private func refuse(_ problem: String, at point: Point, retry: String?) {
        NSSound.beep()
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "That value doesn't fit this column."
        alert.informativeText = problem
        if retry != nil {
            alert.addButton(withTitle: "Edit Again")
            alert.addButton(withTitle: "Discard")
        }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, let retry, response == .alertFirstButtonReturn else { return }
            self.moveCursor(to: point, extend: false)
            self.beginEditing(initial: retry, asText: true)
        }
    }

    private func tell(_ message: String, _ detail: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }

    // MARK: Categories

    private struct CategoryChoice {
        var cell: CellRef
        var value: String
    }

    private func showCategoryMenu(_ point: Point, row: Int) {
        guard let spec = model.spec(point.column) else { return }
        let current = model.sheet.value(row, point.column)
        let menu = NSMenu()
        let ref = CellRef(row: row, column: point.column)
        for category in spec.categories {
            let item = NSMenuItem(title: category, action: #selector(chooseCategory(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = CategoryChoice(cell: ref, value: category)
            item.state = category == current ? .on : .off
            if let rgb = Display.categoryColour(category, spec: spec) { item.image = swatchImage(Self.colour(rgb)) }
            menu.addItem(item)
        }
        if !spec.categories.isEmpty { menu.addItem(.separator()) }
        if !spec.notNull {
            let none = NSMenuItem(title: "No Value", action: #selector(chooseCategory(_:)), keyEquivalent: "")
            none.target = self
            none.representedObject = CategoryChoice(cell: ref, value: "")
            none.state = current.isEmpty ? .on : .off
            menu.addItem(none)
        }
        let add = NSMenuItem(title: "New Category…", action: #selector(newCategory(_:)), keyEquivalent: "")
        add.target = self
        add.representedObject = ref
        menu.addItem(add)
        let rect = table.frameOfCell(atColumn: point.column + 1, row: point.line)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY), in: table)
    }

    @objc private func chooseCategory(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? CategoryChoice else { return }
        if let problem = model.commit(choice.value, row: choice.cell.row, column: choice.cell.column) {
            tell("That value doesn't fit this column.", problem)
        }
    }

    @objc private func newCategory(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? CellRef, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "New category"
        alert.informativeText = "Add a category to “\(model.heading(ref.column))” and use it for this cell."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            self.model.addCategory(value, column: ref.column)
            if let problem = self.model.commit(value, row: ref.row, column: ref.column) {
                self.tell("That value doesn't fit this column.", problem)
            }
        }
    }

    // MARK: Collections

    private func showCollectionEditor(_ point: Point, row: Int) {
        guard let spec = model.spec(point.column) else { return }
        let raw = model.sheet.value(row, point.column)
        let ref = CellRef(row: row, column: point.column)
        let title = model.heading(point.column)
        let host: NSViewController
        switch spec.type {
        case .caseNotes:
            guard case .success(let notes) = Validation.caseNotes(raw) else {
                beginEditing(asText: true)  // not readable as case notes: edit the raw text
                return
            }
            host = NSHostingController(rootView: CaseNotesEditor(
                title: title, notes: notes,
                onSave: { [weak self] notes in self?.saveCollection(Validation.caseNotesCell(notes), ref) },
                onCancel: { [weak self] in self?.closePopover() }))
        case .list(let kind), .set(let kind):
            guard case .success(let entries) = Validation.elements(raw, kind: kind) else {
                beginEditing(asText: true)
                return
            }
            let isSet = spec.type == .set(kind)
            host = NSHostingController(rootView: CollectionEditor(
                title: title, kind: kind, isSet: isSet, entries: entries,
                onSave: { [weak self] entries in
                    self?.saveCollection(Validation.collectionCell(entries, kind: kind, isSet: isSet), ref)
                },
                onCancel: { [weak self] in self?.closePopover() }))
        default:
            return
        }
        let pop = NSPopover()
        pop.contentViewController = host
        pop.behavior = .semitransient
        pop.show(relativeTo: table.frameOfCell(atColumn: point.column + 1, row: point.line), of: table, preferredEdge: .maxY)
        popover = pop
    }

    /// Stores an edited collection; returns why it was refused (shown in the
    /// editor), or nil, closing the editor.
    private func saveCollection(_ result: Result<String, CellInputError>, _ ref: CellRef) -> String? {
        switch result {
        case .failure(let error):
            return error.message
        case .success(let raw):
            if let problem = model.commit(raw, row: ref.row, column: ref.column) { return problem }
            closePopover()
            return nil
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        view.window?.makeFirstResponder(table)
    }

    // MARK: Copy and paste

    @objc func copy(_ sender: Any?) {
        guard let s = selection else { return }
        var rows: [[String]] = []
        for line in s.lines {
            guard line < model.items.count, let row = model.items[line].row else { continue }
            rows.append(s.columns.map { model.sheet.value(row, $0) })
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(CSV.string(rows, delimiter: CSV.tab), forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        clearSelectedCells(action: "Cut")
    }

    @objc func delete(_ sender: Any?) {
        clearSelectedCells(action: "Clear")
    }

    private func clearSelectedCells(action: String) {
        guard let s = selection else { return }
        var values: [CellRef: String] = [:]
        for row in selectedRows {
            for column in s.columns where !model.sheet.value(row, column).isEmpty {
                values[CellRef(row: row, column: column)] = ""
            }
        }
        if let column = values.keys.map(\.column).first(where: { model.spec($0)?.notNull == true }) {
            tell("Nothing was cleared.", "“\(model.heading(column))” is NOT NULL, so its cells can't be empty.")
            return
        }
        model.setCells(values, action: action)
    }

    /// Pastes tab-separated text (from this app, Numbers or Excel) at the
    /// cursor, or one value into every selected cell. Nothing is pasted if
    /// any value doesn't fit its column.
    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), let s = selection else { return }
        var block: [[String]]
        if text.contains("\t") || text.contains("\n") || text.contains("\r") {
            block = (try? CSV.read(Data(text.utf8), preferredDelimiter: CSV.tab))?.records.map(\.fields) ?? [[text]]
            if block.isEmpty { block = [[""]] }
        } else {
            block = [[text]]
        }

        var targets: [CellRef: String] = [:]
        var newRows = 0
        if block.count == 1 && block[0].count == 1 && (s.lines.count > 1 || s.columns.count > 1) {
            for row in selectedRows {
                for column in s.columns { targets[CellRef(row: row, column: column)] = block[0][0] }
            }
        } else {
            let width = block.map(\.count).max() ?? 0
            if model.isGenki && s.columns.lowerBound + width > model.columnCount {
                tell("Nothing was pasted.", "The pasted cells are \(width) columns wide, which runs past the last column. Insert columns first, or paste further left.")
                return
            }
            var line = s.lines.lowerBound
            var nextNewRow = model.sheet.rowCount
            for record in block {
                var row: Int?
                while line < model.items.count && row == nil {
                    row = model.items[line].row
                    line += 1
                }
                if row == nil {
                    guard model.view.showsAllRowsInOrder else {
                        tell("Nothing was pasted.", "The pasted rows run past the last row shown. Clear the filter, sort and clustering to add rows by pasting.")
                        return
                    }
                    row = nextNewRow
                    nextNewRow += 1
                    newRows += 1
                }
                for (k, value) in record.enumerated() {
                    targets[CellRef(row: row!, column: s.columns.lowerBound + k)] = value
                }
            }
        }

        var normalised: [CellRef: String] = [:]
        let ordered = targets.keys.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        for ref in ordered {
            switch Validation.normalise(targets[ref]!, spec: model.spec(ref.column)) {
            case .success(let value):
                normalised[ref] = value
            case .failure(let error):
                tell("Nothing was pasted.",
                     "Row \(ref.row + 1), “\(model.heading(ref.column))”: \(error.message)")
                return
            }
        }
        if newRows > 0 { model.appendRows(newRows) }
        model.setCells(normalised, action: "Paste")
    }

    // MARK: Rows and columns

    @objc func insertRowAbove(_ sender: Any?) {
        let at = selectedRows.min() ?? 0
        model.insertRows(at: at)
        reveal(row: at, column: cursor?.column ?? 0)
    }

    @objc func insertRowBelow(_ sender: Any?) {
        let at = (selectedRows.max() ?? model.sheet.rowCount - 1) + 1
        model.insertRows(at: at)
        reveal(row: at, column: cursor?.column ?? 0)
    }

    @objc func deleteRows(_ sender: Any?) {
        let rows = selectedRows
        guard !rows.isEmpty else { return }
        model.removeRows(rows, action: rows.count == 1 ? "Delete Row" : "Delete Rows")
        anchor = cursor
        clampSelection()
    }

    @objc func insertColumnLeft(_ sender: Any?) {
        let at = selectedColumns?.lowerBound ?? 0
        model.insertColumn(at: at)
        if let cur = cursor { moveCursor(to: Point(line: cur.line, column: at), extend: false) }
    }

    @objc func insertColumnRight(_ sender: Any?) {
        let at = (selectedColumns?.upperBound ?? model.columnCount - 1) + 1
        model.insertColumn(at: at)
        if let cur = cursor { moveCursor(to: Point(line: cur.line, column: at), extend: false) }
    }

    @objc func deleteColumns(_ sender: Any?) {
        guard let columns = selectedColumns else { return }
        for c in columns.reversed() { model.removeColumn(at: c, action: columns.count == 1 ? "Delete Column" : "Delete Columns") }
        anchor = cursor
        clampSelection()
    }

    @objc func moveColumnLeft(_ sender: Any?) {
        guard let cur = cursor, cur.column > 0 else { return }
        model.moveColumn(from: cur.column, to: cur.column - 1)
        moveCursor(to: Point(line: cur.line, column: cur.column - 1), extend: false)
    }

    @objc func moveColumnRight(_ sender: Any?) {
        guard let cur = cursor, cur.column < model.columnCount - 1 else { return }
        model.moveColumn(from: cur.column, to: cur.column + 1)
        moveCursor(to: Point(line: cur.line, column: cur.column + 1), extend: false)
    }

    @objc func renameColumn(_ sender: Any?) {
        guard let column = cursor?.column, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Rename column"
        alert.informativeText = model.isGenki
            ? "A 元気CSV column name uses lower-case letters, digits and underscores, like customer_id. Its label can be anything (in the inspector)."
            : "The column's title in the header row."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = model.sheet.title(column)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            if let problem = self.model.renameColumn(column, to: field.stringValue) {
                self.tell("The column wasn't renamed.", problem)
            }
        }
    }

    @objc func sortAscending(_ sender: Any?) { sortByCursorColumn(ascending: true) }
    @objc func sortDescending(_ sender: Any?) { sortByCursorColumn(ascending: false) }

    private func sortByCursorColumn(ascending: Bool) {
        guard let column = cursor?.column else { return }
        model.sort([SortSpec(column: column, ascending: ascending)])
    }

    @objc func goToNextProblem(_ sender: Any?) {
        let after = cursor.map { (line: $0.line, column: $0.column) }
        if let next = model.nextIssue(after: after) {
            moveCursor(to: Point(line: next.line, column: next.column), extend: false)
        } else {
            NSSound.beep()
        }
    }

    // MARK: Menus

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasCell = cursor != nil && editing == nil
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)):
            return hasCell
        case #selector(paste(_:)):
            return hasCell && NSPasteboard.general.string(forType: .string) != nil
        case #selector(deleteRows(_:)):
            return !selectedRows.isEmpty
        case #selector(deleteColumns(_:)), #selector(sortAscending(_:)), #selector(sortDescending(_:)):
            return hasCell
        case #selector(moveColumnLeft(_:)):
            return (cursor?.column ?? 0) > 0
        case #selector(moveColumnRight(_:)):
            return cursor.map { $0.column < model.columnCount - 1 } ?? false
        case #selector(renameColumn(_:)):
            return hasCell && (model.isGenki || model.sheet.header != nil)
        case #selector(goToNextProblem(_:)):
            return model.isGenki
        default:
            return true
        }
    }

    /// The menu for a right-click on a cell.
    func contextMenu(for event: NSEvent) -> NSMenu? {
        let p = table.convert(event.locationInWindow, from: nil)
        let line = table.row(at: p), k = table.column(at: p)
        if line >= 0, line < model.items.count, k > 0, model.items[line].row != nil,
           !isSelected(line: line, column: k - 1) {
            moveCursor(to: Point(line: line, column: k - 1), extend: false, scroll: false)
        }
        return makeMenu([
            ("Cut", #selector(cut(_:))), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))),
            ("Clear", #selector(delete(_:))), nil,
            ("Insert Row Above", #selector(insertRowAbove(_:))), ("Insert Row Below", #selector(insertRowBelow(_:))),
            (selectedRows.count > 1 ? "Delete Rows" : "Delete Row", #selector(deleteRows(_:))), nil,
            ("Insert Column Left", #selector(insertColumnLeft(_:))), ("Insert Column Right", #selector(insertColumnRight(_:))),
            ("Delete Column", #selector(deleteColumns(_:))),
        ], into: NSMenu())
    }

    /// Adds items (nil for a separator), targeting this controller.
    @discardableResult
    private func makeMenu(_ entries: [(String, Selector)?], into menu: NSMenu) -> NSMenu {
        for entry in entries {
            guard let entry else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: entry.0, action: entry.1, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    /// The column header's menu: right-clicking a heading selects its column first.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let column = table.clickedColumn >= 1 ? table.clickedColumn - 1 : (cursor?.column ?? -1)
        guard column >= 0, column < model.columnCount else { return }
        if selectedColumns.map({ !$0.contains(column) }) ?? true { selectColumns(column...column) }
        if cursor?.column != column, let line = cursor?.line { cursor = Point(line: line, column: column) }
        makeMenu([
            ("Sort Ascending", #selector(sortAscending(_:))), ("Sort Descending", #selector(sortDescending(_:))), nil,
            ("Insert Column Left", #selector(insertColumnLeft(_:))), ("Insert Column Right", #selector(insertColumnRight(_:))),
            ("Move Column Left", #selector(moveColumnLeft(_:))), ("Move Column Right", #selector(moveColumnRight(_:))),
            ("Rename Column…", #selector(renameColumn(_:))), ("Delete Column", #selector(deleteColumns(_:))),
        ], into: menu)
        if model.isGenki {
            menu.addItem(.separator())
            let settings = NSMenuItem(title: "Column Settings…", action: #selector(showColumnSettings(_:)), keyEquivalent: "")
            settings.target = self
            settings.representedObject = column
            menu.addItem(settings)
            if model.spec(column)?.type == .categorical {
                let cluster = NSMenuItem(title: "Cluster by This Column", action: #selector(clusterByColumn(_:)), keyEquivalent: "")
                cluster.target = self
                cluster.representedObject = column
                menu.addItem(cluster)
            }
        }
    }

    @objc private func showColumnSettings(_ sender: NSMenuItem) {
        if let column = sender.representedObject as? Int { model.selectedColumn = column }
        model.inspectorTab = .column
        _ = NSApp.sendAction(#selector(SheetWindowController.showInspector(_:)), to: nil, from: self)
    }

    @objc private func clusterByColumn(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? Int else { return }
        var v = model.view
        v.cluster = column
        v.collapsed = []
        model.setView(v)
    }

    // MARK: Status bar

    func updateStatus() {
        var parts: [String] = []
        let rows = model.sheet.rowCount, columns = model.columnCount
        parts.append("\(rows) \(rows == 1 ? "row" : "rows") × \(columns) \(columns == 1 ? "column" : "columns")")
        if !model.view.showsAllRowsInOrder {
            let shown = model.items.reduce(0) { $0 + ($1.row == nil ? 0 : 1) }
            if shown != rows { parts.append("\(shown) shown") }
        }
        if model.isGenki {
            let n = model.issueCount
            if n > 0 { parts.append("⚠︎ \(n) \(n == 1 ? "value doesn't" : "values don't") fit (⌘')") }
        }
        if let s = selection, s.lines.count * s.columns.count > 1, s.lines.count * s.columns.count <= 500_000 {
            var values: [String] = []
            for row in selectedRows { for column in s.columns { values.append(model.sheet.value(row, column)) } }
            let stats = Display.stats(values)
            parts.append("Count \(stats.count)")
            if stats.numbers > 0 {
                parts.append("Sum \(Self.format(stats.sum))")
                parts.append("Average \(Self.format(stats.sum / Double(stats.numbers)))")
            }
        }
        statusLabel.stringValue = parts.joined(separator: "    ")
    }

    private static let statsFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 6
        return f
    }()

    private static func format(_ x: Double) -> String {
        statsFormatter.string(from: NSNumber(value: x)) ?? String(x)
    }
}
