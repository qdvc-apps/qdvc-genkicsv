import AppKit
import GenkiCore

/// One cell of the grid: its text, an optional background (colour scale,
/// duplicate or empty highlight), a category's colour as a tag behind the
/// text, selection, the cursor's outline, a red corner when the value
/// doesn't fit its column, and its own grid lines.
final class GridCellView: NSView {
    let label = NSTextField(labelWithString: "")
    var fill: NSColor? { didSet { needsDisplay = true } }
    /// A category's colour, drawn as a rounded tag.
    var chip: NSColor? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isCursor = false { didSet { if isCursor != oldValue { needsDisplay = true } } }
    /// Why the value doesn't fit, shown as a tooltip and a red corner.
    var flag: String? {
        didSet {
            toolTip = flag
            needsDisplay = true
        }
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = AppSettings.systemFont(.sans, size: AppSettings.cellFontSize)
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

    /// Sets the text's font, laying the label out again if it changed.
    func setFont(_ font: NSFont) {
        guard label.font != font else { return }
        label.font = font
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let font = label.font ?? NSFont.systemFont(ofSize: AppSettings.cellFontSize)
        let height = ceil(font.ascender - font.descender + font.leading) + 2
        let inset: CGFloat = chip == nil ? 4 : 9
        label.frame = NSRect(x: inset, y: floor((bounds.height - height) / 2),
                             width: max(0, bounds.width - inset - 5), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            bounds.fill()
        }
        if let chip {
            chip.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3).offsetBy(dx: -0.5, dy: 0), xRadius: 5, yRadius: 5).fill()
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
    /// The category's colour, as a dot before its name.
    let swatch = NSView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = NSFont.boldSystemFont(ofSize: 12)
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 5
        for view in [label, count, swatch] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            swatch.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            swatch.centerYAnchor.constraint(equalTo: centerYAnchor),
            swatch.widthAnchor.constraint(equalToConstant: 10),
            swatch.heightAnchor.constraint(equalToConstant: 10),
            label.leadingAnchor.constraint(equalTo: swatch.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ group: GroupHeader, column: String, colour: NSColor?) {
        swatch.layer?.backgroundColor = (colour ?? .clear).cgColor
        swatch.layer?.borderWidth = colour == nil ? 0 : 0.5
        swatch.layer?.borderColor = NSColor.separatorColor.cgColor
        label.stringValue = (group.collapsed ? "▸  " : "▾  ") + column + " = " + group.title
        count.stringValue = group.count == 1 ? "1 row" : "\(group.count) rows"
    }
}

/// A column heading on two lines: the label above, the column name below
/// (Settings ▸ Column headings ▸ Both). With no subtitle it draws as usual.
final class GridHeaderCell: NSTableHeaderCell {
    var subtitle: String?

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let subtitle, !subtitle.isEmpty else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let area = cellFrame.insetBy(dx: 5, dy: 3)
        let width = max(0, area.width - 12)  // room for the sort indicator
        // Lines top to bottom, whichever way the header view's y axis runs.
        let flipped = controlView.isFlipped
        let top = NSRect(x: area.minX, y: flipped ? area.minY : area.maxY - 15, width: width, height: 15)
        let bottom = NSRect(x: area.minX, y: flipped ? area.minY + 16 : area.maxY - 30, width: width, height: 14)
        (stringValue as NSString).draw(in: top, withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.headerTextColor,
            .paragraphStyle: paragraph,
        ])
        (subtitle as NSString).draw(in: bottom, withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
    }
}

/// A swatch image for a colour, for menus.
func swatchImage(_ colour: NSColor) -> NSImage {
    NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
        colour.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke()
        return true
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
