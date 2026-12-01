import AppKit
import GenkiCore
import SwiftUI
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
    static let convert = NSToolbarItem.Identifier("convert")
    static let search = NSToolbarItem.Identifier("search")
}

/// Holds a reference weakly, for closures created before what they refer to.
private final class WeakBox<T: AnyObject> {
    weak var value: T?
}

/// A sheet's window: the grid, with the inspector beside it, and the
/// commands that act on the whole file.
@MainActor
final class SheetWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation, NSSearchFieldDelegate {
    let model: SheetModel
    let grid: GridViewController
    private let split = NSSplitViewController()
    private var inspectorItem: NSSplitViewItem?
    private var observer: UUID?
    private weak var convertItem: NSToolbarItem?

    init(model: SheetModel) {
        self.model = model
        self.grid = GridViewController(model: model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 640, height: 360)
        window.tabbingIdentifier = "GenkiCSVSheet"
        super.init(window: window)

        let actions = InspectorActions(
            convert: { [weak self] in self?.convertToGenki(nil) },
            runQuery: { [weak self] name, sql in self?.runQuery(name: name, sql: sql) },
            reveal: { [weak self] row, column in self?.grid.reveal(row: row, column: column) })
        let inspector = NSHostingController(rootView: InspectorView(model: model, actions: actions))
        let gridItem = NSSplitViewItem(viewController: grid)
        let inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 270
        inspectorItem.maximumThickness = 480
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = !model.isGenki
        self.inspectorItem = inspectorItem
        split.addSplitViewItem(gridItem)
        split.addSplitViewItem(inspectorItem)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1180, height: 720))
        window.center()

        let toolbar = NSToolbar(identifier: "GenkiCSVSheet")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        observer = model.observe { [weak self] _ in self?.updateChrome() }
        updateChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func windowDidLoad() {
        super.windowDidLoad()
        window?.makeFirstResponder(grid.table)
    }

    /// The window's subtitle and the toolbar's Convert button.
    private func updateChrome() {
        let d = model.sheet.dialect
        let kind = model.isGenki ? "元気CSV data sheet" : "CSV"
        let encoding = d.encoding.displayName + (d.encoding == .utf8 && d.byteOrderMark ? " with BOM" : "")
        window?.subtitle = "\(kind) · \(encoding) · \(d.delimiterName)"
        convertItem?.isEnabled = !model.isGenki
        grid.updateStatus()
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.convert, .flexibleSpace, .search, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .convert:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Convert to 元気CSV"
            item.paletteLabel = item.label
            item.toolTip = "Give this file's columns names, types and settings (File ▸ Convert to 元気CSV…)"
            item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: item.label)
            item.isBordered = true
            item.target = self
            item.action = #selector(convertToGenki(_:))
            item.autovalidates = false
            item.isEnabled = !model.isGenki
            convertItem = item
            return item
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.searchField.placeholderString = "Search rows"
            item.searchField.delegate = self
            item.searchField.target = self
            item.searchField.action = #selector(searchChanged(_:))
            return item
        default:
            return nil
        }
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        var v = model.view
        v.search = sender.stringValue
        model.setView(v)
    }

    @objc func focusSearch(_ sender: Any?) {
        guard let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == .search }) as? NSSearchToolbarItem else { return }
        item.beginSearchInteraction()
    }

    // MARK: Inspector

    @objc func showInspector(_ sender: Any?) {
        inspectorItem?.animator().isCollapsed = false
    }

    @objc func showColumnInspector(_ sender: Any?) { show(.column) }
    @objc func showViewInspector(_ sender: Any?) { show(.view) }
    @objc func showQueries(_ sender: Any?) { show(.queries) }

    private func show(_ tab: InspectorTab) {
        model.inspectorTab = tab
        showInspector(nil)
    }

    // MARK: Converting

    @objc func convertToGenki(_ sender: Any?) {
        guard !model.isGenki else { return }
        let titles = model.sheet.titles
        let hasHeader = model.sheet.header != nil
        let proposals = ColumnNames.propose(for: hasHeader ? titles : titles.map { _ in "" })
        let fileName = (document as? NSDocument)?.fileURL?.lastPathComponent
            ?? (document as? NSDocument)?.displayName ?? "the file"
        let box = WeakBox<NSViewController>()
        let view = ConvertView(
            titles: hasHeader ? titles : titles.map { "Column \($0)" }, names: proposals,
            fileName: fileName, hasHeader: hasHeader,
            onConvert: { [weak self] names in
                if let sheet = box.value { self?.split.dismiss(sheet) }
                self?.model.convertToGenki(names: names)
                self?.show(.column)
            },
            onCancel: { [weak self] in
                if let sheet = box.value { self?.split.dismiss(sheet) }
            })
        let host = NSHostingController(rootView: view)
        box.value = host
        split.presentAsSheet(host)
    }

    @objc func convertToPlain(_ sender: Any?) {
        guard model.isGenki, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Convert to a plain CSV file?"
        alert.informativeText = "Column types, labels, formatting, the default view and saved queries will be removed, and the .genki file beside the CSV file deleted when you save. The data and column names stay as they are. You can undo this."
        alert.addButton(withTitle: "Convert")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.model.convertToPlain() }
        }
    }

    // MARK: File format

    @objc func toggleHeaderRow(_ sender: Any?) {
        model.setFirstRowIsHeader(model.sheet.header == nil)
    }

    /// Tags: 0 UTF-8, 1 UTF-8 with BOM, 2 UTF-16 LE, 3 UTF-16 BE, 4 Windows-1252.
    @objc func setEncoding(_ sender: NSMenuItem) {
        var d = model.sheet.dialect
        switch sender.tag {
        case 1: (d.encoding, d.byteOrderMark) = (.utf8, true)
        case 2: (d.encoding, d.byteOrderMark) = (.utf16LittleEndian, true)
        case 3: (d.encoding, d.byteOrderMark) = (.utf16BigEndian, true)
        case 4: (d.encoding, d.byteOrderMark) = (.windows1252, false)
        default: (d.encoding, d.byteOrderMark) = (.utf8, false)
        }
        model.setDialect(d, action: "Change Text Encoding")
    }

    @objc func setDelimiter(_ sender: NSMenuItem) {
        var d = model.sheet.dialect
        d.delimiter = UInt8(sender.tag)
        model.setDialect(d, action: "Change Delimiter")
    }

    /// Tags: 0 LF, 1 CRLF, 2 CR.
    @objc func setLineEnding(_ sender: NSMenuItem) {
        var d = model.sheet.dialect
        d.lineEnding = [CSVDialect.LineEnding.lf, .crlf, .cr][max(0, min(2, sender.tag))]
        model.setDialect(d, action: "Change Line Endings")
    }

    private func encodingTag(_ d: CSVDialect) -> Int {
        switch d.encoding {
        case .utf8: return d.byteOrderMark ? 1 : 0
        case .utf16LittleEndian: return 2
        case .utf16BigEndian: return 3
        case .windows1252: return 4
        }
    }

    // MARK: Views

    @objc func clearSort(_ sender: Any?) { model.setSort([]) }

    @objc func clearFilter(_ sender: Any?) {
        var v = model.view
        v.filter = []
        v.search = ""
        model.setView(v)
        if let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == .search }) as? NSSearchToolbarItem {
            item.searchField.stringValue = ""
        }
    }

    /// The menu item's tag is the column, or -1 for no clustering.
    @objc func clusterBy(_ sender: NSMenuItem) {
        var v = model.view
        v.cluster = sender.tag < 0 ? nil : sender.tag
        v.collapsed = []
        model.setView(v)
    }

    @objc func expandAllGroups(_ sender: Any?) { model.setAllGroups(collapsed: false) }
    @objc func collapseAllGroups(_ sender: Any?) { model.setAllGroups(collapsed: true) }
    @objc func saveViewAsDefault(_ sender: Any?) { model.saveViewAsDefault() }
    @objc func revertToDefaultView(_ sender: Any?) { model.revertToDefaultView() }

    /// Fills the View ▸ Cluster By menu for this sheet.
    func fillClusterMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let none = NSMenuItem(title: "None", action: #selector(clusterBy(_:)), keyEquivalent: "")
        none.tag = -1
        none.state = model.view.cluster == nil ? .on : .off
        menu.addItem(none)
        let columns = (0..<model.columnCount).filter { model.spec($0)?.type == .categorical }
        if !columns.isEmpty { menu.addItem(.separator()) }
        for c in columns {
            let item = NSMenuItem(title: model.heading(c), action: #selector(clusterBy(_:)), keyEquivalent: "")
            item.tag = c
            item.state = model.view.cluster == c ? .on : .off
            menu.addItem(item)
        }
        if columns.isEmpty {
            let hint = NSMenuItem(title: model.isGenki ? "No Categorical Columns" : "Needs a 元気CSV Data Sheet",
                                  action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
    }

    // MARK: Queries

    func runQuery(name: String, sql: String) {
        do {
            let result = try model.runQuery(sql)
            let title = "\(name) — \((document as? NSDocument)?.displayName ?? "Sheet")"
            let controller = QueryResultsWindowController(title: title, result: result)
            model.resultWindows.append(controller)
            _ = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: controller.window,
                                                   queue: .main) { [weak self, weak controller] _ in
                MainActor.assumeIsolated {
                    self?.model.resultWindows.removeAll { $0 === controller }
                }
            }
            controller.showWindow(nil)
        } catch {
            guard let window else { return }
            let alert = NSAlert()
            alert.messageText = "The query didn't run."
            alert.informativeText = error.localizedDescription
            alert.beginSheetModal(for: window)
        }
    }

    // MARK: Menu validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let d = model.sheet.dialect
        switch item.action {
        case #selector(convertToGenki(_:)):
            return !model.isGenki
        case #selector(convertToPlain(_:)):
            return model.isGenki
        case #selector(toggleHeaderRow(_:)):
            item.state = model.sheet.header != nil ? .on : .off
            return !model.isGenki
        case #selector(setEncoding(_:)):
            item.state = item.tag == encodingTag(d) ? .on : .off
            return true
        case #selector(setDelimiter(_:)):
            item.state = item.tag == Int(d.delimiter) ? .on : .off
            return true
        case #selector(setLineEnding(_:)):
            item.state = [CSVDialect.LineEnding.lf, .crlf, .cr].firstIndex(of: d.lineEnding) == item.tag ? .on : .off
            return true
        case #selector(clearSort(_:)):
            return !model.view.sort.isEmpty
        case #selector(clearFilter(_:)):
            return !model.view.filter.isEmpty || !model.view.search.isEmpty
        case #selector(clusterBy(_:)):
            return item.tag < 0 || model.isGenki
        case #selector(expandAllGroups(_:)), #selector(collapseAllGroups(_:)):
            return model.view.cluster != nil
        case #selector(saveViewAsDefault(_:)), #selector(revertToDefaultView(_:)), #selector(showQueries(_:)):
            return model.isGenki
        default:
            return true
        }
    }
}

/// A query's results, read-only, with Copy and Export.
@MainActor
final class QueryResultsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    let result: QueryResult
    private let table = NSTableView()

    init(title: String, result: QueryResult) {
        self.result = result
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 440),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        super.init(window: window)

        for (k, name) in result.columns.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(k)"))
            column.title = name
            column.width = 140
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsMultipleSelection = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        let count = NSTextField(labelWithString: result.rows.count == 1 ? "1 row" : "\(result.rows.count) rows")
        count.textColor = .secondaryLabelColor
        let copy = NSButton(title: "Copy All", target: self, action: #selector(copyAll(_:)))
        let export = NSButton(title: "Export CSV…", target: self, action: #selector(exportCSV(_:)))
        let bar = NSStackView(views: [count, NSView(), copy, export])
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

        let content = NSView()
        for v in [scroll, bar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func numberOfRows(in tableView: NSTableView) -> Int { result.rows.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let id = tableColumn?.identifier.rawValue, let k = Int(id), k < result.rows[row].count else { return nil }
        return result.rows[row][k]
    }

    @objc private func copyAll(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(CSV.string([result.columns] + result.rows, delimiter: CSV.tab), forType: .string)
    }

    /// Exports as UTF-8 with a byte-order mark, so Excel and Numbers read
    /// accented text correctly (see Cursed Knowledge: "CSV for spreadsheets
    /// needs a byte-order mark").
    @objc private func exportCSV(_ sender: Any?) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Query results.csv"
        panel.beginSheetModal(for: window) { [result] response in
            guard response == .OK, let url = panel.url else { return }
            let records = ([result.columns] + result.rows).map { CSVRecord($0) }
            do {
                let data = try CSV.write(records, text: [], dialect: CSVDialect(byteOrderMark: true))
                try data.write(to: url, options: .atomic)
            } catch {
                _ = NSAlert(error: error).runModal()
            }
        }
    }
}
