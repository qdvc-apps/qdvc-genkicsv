import AppKit
import GenkiCore

/// One cell of the grid: its text, an optional background (colour scale,
/// duplicate or empty highlight), selection, the cursor's outline, a red
/// corner when the value doesn't fit its column, and its own grid lines.
final class GridCellView: NSView {
    let label = NSTextField(labelWithString: "")
    var fill: NSColor? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isCursor = false { didSet { if isCursor != oldValue { needsDisplay = true } } }
    /// Why the value doesn't fit, shown as a tooltip and a red corner.
    var flag: String? {
        didSet {
            toolTip = flag
            needsDisplay = true
        }
    }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = GridCellView.font
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.cell?.isScrollable = false
        label.cell?.wraps = false
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.isSelectable = false
        label.focusRingType = .none
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let height = ceil(GridCellView.font.ascender - GridCellView.font.descender + GridCellView.font.leading) + 2
        label.frame = NSRect(x: 4, y: floor((bounds.height - height) / 2), width: max(0, bounds.width - 9), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            bounds.fill()
        }
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            bounds.fill()
        }
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        NSRect(x: 0, y: isFlipped ? bounds.maxY - 1 : 0, width: bounds.width, height: 1).fill()
        if flag != nil {
            let top = isFlipped ? bounds.minY : bounds.maxY
            let dy: CGFloat = isFlipped ? 7 : -7
            let corner = NSBezierPath()
            corner.move(to: NSPoint(x: bounds.maxX - 8, y: top))
            corner.line(to: NSPoint(x: bounds.maxX - 1, y: top))
            corner.line(to: NSPoint(x: bounds.maxX - 1, y: top + dy))
            corner.close()
            NSColor.systemRed.setFill()
            corner.fill()
        }
        if isCursor {
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1).offsetBy(dx: -0.5, dy: isFlipped ? -0.5 : 0.5))
            outline.lineWidth = 2
            outline.stroke()
        }
    }

    /// Back to showing a value, after editing.
    func endEditingAppearance() {
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.delegate = nil
    }
}

/// The header line of a group of rows when clustering: click to fold.
final class GroupHeaderView: NSView {
    let label = NSTextField(labelWithString: "")
    let count = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = NSFont.boldSystemFont(ofSize: 12)
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        for field in [label, count] {
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ group: GroupHeader, column: String) {
        label.stringValue = (group.collapsed ? "▸  " : "▾  ") + column + " = " + group.title
        count.stringValue = group.count == 1 ? "1 row" : "\(group.count) rows"
    }
}

/// The grid's table: passes mouse and keyboard handling to the controller,
/// which keeps a spreadsheet-style cell selection instead of AppKit's row
/// selection.
final class GridTableView: NSTableView {
    weak var grid: GridViewController?

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        grid?.handleMouseDown(event)
    }

    override func mouseDragged(with event: NSEvent) {
        grid?.handleMouseDragged(event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        grid?.contextMenu(for: event)
    }

    override func keyDown(with event: NSEvent) {
        if grid?.handleKeyDown(event) != true { super.keyDown(with: event) }
    }

    override func selectAll(_ sender: Any?) {
        grid?.selectAllCells()
    }
}
