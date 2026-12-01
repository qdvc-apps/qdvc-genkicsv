import AppKit
import GenkiCore

/// The app's entry point. An AppKit app (rather than SwiftUI's `App`)
/// because documents are NSDocuments; see CSVDocument.
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // The first document controller created becomes the shared one.
        _ = GenkiDocumentController()
        app.mainMenu = MainMenu.build()
        _ = app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.showWindow(sender)
        SettingsWindowController.shared.window?.makeKeyAndOrderFront(sender)
    }

    /// Files opened from the Finder or the Dock. A `.genki` sidecar opens
    /// the CSV file it belongs to.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            NSDocumentController.shared.openDocument(withContentsOf: GenkiDocumentController.csvURL(for: url),
                                                     display: true) { _, _, error in
                if let error { _ = NSApp.presentError(error) }
            }
        }
    }
}

/// Opens a sheet's CSV file when its `.genki` sidecar is chosen.
final class GenkiDocumentController: NSDocumentController {
    static func csvURL(for url: URL) -> URL {
        url.pathExtension.lowercased() == "genki" ? url.deletingPathExtension() : url
    }

    override func urlsFromRunningOpenPanel() -> [URL]? {
        super.urlsFromRunningOpenPanel()?.map { Self.csvURL(for: $0) }
    }
}

/// The menu bar, built in code (there's no nib). Items without a target go
/// to the first responder: the grid, then the window controller, then the
/// document.
@MainActor
enum MainMenu {
    private static let clusterMenuDelegate = ClusterMenuDelegate()

    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(sheetMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: "Help")
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        return item
    }

    private static func arrow(_ key: Int) -> String { String(Character(Unicode.Scalar(UInt32(key))!)) }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "元気CSV")
        menu.addItem(item("About 元気CSV", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = item("Services", nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(servicesItem)
        menu.addItem(.separator())
        menu.addItem(item("Hide 元気CSV", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit 元気CSV", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("New", #selector(NSDocumentController.newDocument(_:)), "n"))
        menu.addItem(item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"))
        // AppKit fills a submenu that contains a Clear Menu item with recent documents.
        let recent = NSMenu(title: "Open Recent")
        recent.addItem(item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:))))
        let recentItem = item("Open Recent", nil)
        recentItem.submenu = recent
        menu.addItem(recentItem)
        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(item("Save…", #selector(NSDocument.save(_:)), "s"))
        menu.addItem(item("Save As…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]))
        menu.addItem(item("Revert to Saved", #selector(NSDocument.revertToSaved(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Convert to 元気CSV…", #selector(SheetWindowController.convertToGenki(_:))))
        menu.addItem(item("Convert to Plain CSV…", #selector(SheetWindowController.convertToPlain(_:))))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Clear", #selector(NSText.delete(_:))))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())
        menu.addItem(item("Find…", #selector(SheetWindowController.focusSearch(_:)), "f"))
        menu.addItem(item("Go to Next Value That Doesn't Fit", #selector(GridViewController.goToNextProblem(_:)), "'"))
        return menu
    }

    private static func sheetMenu() -> NSMenu {
        let menu = NSMenu(title: "Sheet")
        menu.addItem(item("Insert Row Above", #selector(GridViewController.insertRowAbove(_:)),
                          arrow(NSUpArrowFunctionKey), [.command, .option]))
        menu.addItem(item("Insert Row Below", #selector(GridViewController.insertRowBelow(_:)),
                          arrow(NSDownArrowFunctionKey), [.command, .option]))
        menu.addItem(item("Delete Rows", #selector(GridViewController.deleteRows(_:)), "\u{8}"))
        menu.addItem(.separator())
        menu.addItem(item("Insert Column Left", #selector(GridViewController.insertColumnLeft(_:)),
                          arrow(NSLeftArrowFunctionKey), [.command, .option]))
        menu.addItem(item("Insert Column Right", #selector(GridViewController.insertColumnRight(_:)),
                          arrow(NSRightArrowFunctionKey), [.command, .option]))
        menu.addItem(item("Delete Columns", #selector(GridViewController.deleteColumns(_:)), "\u{8}", [.command, .option]))
        menu.addItem(item("Move Column Left", #selector(GridViewController.moveColumnLeft(_:))))
        menu.addItem(item("Move Column Right", #selector(GridViewController.moveColumnRight(_:))))
        menu.addItem(item("Rename Column…", #selector(GridViewController.renameColumn(_:))))
        menu.addItem(.separator())
        menu.addItem(item("First Row Is Header", #selector(SheetWindowController.toggleHeaderRow(_:))))

        let encoding = NSMenu(title: "Text Encoding")
        for (k, title) in ["UTF-8", "UTF-8 with BOM (for Excel)", "UTF-16 (little-endian)", "UTF-16 (big-endian)",
                           "Western (Windows-1252)"].enumerated() {
            encoding.addItem(item(title, #selector(SheetWindowController.setEncoding(_:)), tag: k))
        }
        let delimiter = NSMenu(title: "Delimiter")
        for d in CSVDialect.delimiters {
            delimiter.addItem(item(d.name, #selector(SheetWindowController.setDelimiter(_:)), tag: Int(d.byte)))
        }
        let lineEndings = NSMenu(title: "Line Endings")
        for (k, ending) in [CSVDialect.LineEnding.lf, .crlf, .cr].enumerated() {
            lineEndings.addItem(item(ending.displayName, #selector(SheetWindowController.setLineEnding(_:)), tag: k))
        }
        for sub in [encoding, delimiter, lineEndings] {
            let holder = item(sub.title, nil)
            holder.submenu = sub
            menu.addItem(holder)
        }
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Show Inspector", #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]))
        menu.addItem(item("Column Settings", #selector(SheetWindowController.showColumnInspector(_:)), "1", [.command, .option]))
        menu.addItem(item("View Settings", #selector(SheetWindowController.showViewInspector(_:)), "2", [.command, .option]))
        menu.addItem(item("Queries", #selector(SheetWindowController.showQueries(_:)), "3", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Sort Ascending", #selector(GridViewController.sortAscending(_:))))
        menu.addItem(item("Sort Descending", #selector(GridViewController.sortDescending(_:))))
        menu.addItem(item("Clear Sort", #selector(SheetWindowController.clearSort(_:))))
        menu.addItem(item("Clear Filter and Search", #selector(SheetWindowController.clearFilter(_:))))
        menu.addItem(.separator())
        let cluster = NSMenu(title: "Cluster By")
        cluster.delegate = clusterMenuDelegate
        let clusterItem = item("Cluster By", nil)
        clusterItem.submenu = cluster
        menu.addItem(clusterItem)
        menu.addItem(item("Expand All Groups", #selector(SheetWindowController.expandAllGroups(_:))))
        menu.addItem(item("Collapse All Groups", #selector(SheetWindowController.collapseAllGroups(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Save View as Default", #selector(SheetWindowController.saveViewAsDefault(_:))))
        menu.addItem(item("Revert to Default View", #selector(SheetWindowController.revertToDefaultView(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }
}

/// Fills View ▸ Cluster By from the front sheet when the menu opens.
@MainActor
final class ClusterMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let controller = NSApp.mainWindow?.windowController as? SheetWindowController {
            controller.fillClusterMenu(menu)
        } else {
            menu.removeAllItems()
            let none = NSMenuItem(title: "No Sheet Open", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
    }
}
