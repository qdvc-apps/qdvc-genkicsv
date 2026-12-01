import AppKit
import GenkiCore

/// A CSV file, with its sidecar (`<file>.genki`) when it's a 元気CSV data sheet.
///
/// AppKit's NSDocument rather than SwiftUI's DocumentGroup: saving has to
/// write a second file beside the first, and only NSDocument tells the
/// document where it is being saved (`writeSafely(to:ofType:for:)`).
///
/// The Objective-C name is fixed with @objc so that Info.plist's
/// NSDocumentClass ("CSVDocument") finds the class without the module prefix.
@objc(CSVDocument)
final class CSVDocument: NSDocument {
    static let tsvType = "public.tab-separated-values-text"

    /// The sheet as read, until the window is made and the model takes it over.
    private var loaded: Sheet?
    private var _model: SheetModel?

    static func sidecarURL(for url: URL) -> URL { url.appendingPathExtension("genki") }

    override init() {
        super.init()
        loaded = Sheet.untitled()
    }

    /// Changes are saved when the user saves, as in other CSV editors, rather
    /// than continuously: rewriting someone's data file unasked would surprise.
    override class var autosavesInPlace: Bool { false }

    /// Save As keeps the file's format; there's no format pop-up to change it.
    override var shouldRunSavePanelWithAccessoryView: Bool { false }

    @MainActor
    var model: SheetModel {
        if let existing = _model { return existing }
        let created = SheetModel(sheet: loaded ?? Sheet.untitled(), undoManager: undoManager)
        _model = created
        loaded = nil
        return created
    }

    override func makeWindowControllers() {
        MainActor.assumeIsolated {
            addWindowController(SheetWindowController(model: model))
        }
    }

    // MARK: Reading

    override func read(from url: URL, ofType typeName: String) throws {
        if url.pathExtension.lowercased() == "genki" {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnsupportedSchemeError, userInfo: [
                NSLocalizedDescriptionKey: "This is the settings file of a 元気CSV data sheet.",
                NSLocalizedRecoverySuggestionErrorKey: "Open “\(url.deletingPathExtension().lastPathComponent)” instead.",
            ])
        }
        let csv = try Data(contentsOf: url)
        let sidecarURL = Self.sidecarURL(for: url)
        let sidecar = FileManager.default.fileExists(atPath: sidecarURL.path) ? try Data(contentsOf: sidecarURL) : nil
        let tab = typeName == Self.tsvType || url.pathExtension.lowercased() == "tsv"
        let sheet = try Sheet.load(csv: csv, sidecar: sidecar, preferredDelimiter: tab ? CSV.tab : nil)
        if let existing = _model {
            // Revert to Saved.
            MainActor.assumeIsolated { existing.replaceSheet(sheet) }
        } else {
            loaded = sheet
        }
    }

    // MARK: Writing

    override func data(ofType typeName: String) throws -> Data {
        try MainActor.assumeIsolated { try model.sheet.csvData() }
    }

    /// Writes the CSV file, then the sidecar beside it (or, for a plain CSV
    /// file, removes a sidecar left there, which would otherwise be applied
    /// to this file next time it's opened).
    override func writeSafely(to url: URL, ofType typeName: String,
                              for saveOperation: NSDocument.SaveOperationType) throws {
        try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
        let sidecarURL = Self.sidecarURL(for: url)
        let sidecar = try MainActor.assumeIsolated { try model.sheet.sidecarData() }
        if let sidecar {
            try sidecar.write(to: sidecarURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: sidecarURL.path) {
            try FileManager.default.removeItem(at: sidecarURL)
        }
    }
}
