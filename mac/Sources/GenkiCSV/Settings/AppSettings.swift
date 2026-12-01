import AppKit
import Combine
import GenkiCore

/// The three app-wide fonts every data type is shown in.
enum FontRole: String, CaseIterable, Identifiable {
    case sans, serif, monospace
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sans: return "Sans-serif"
        case .serif: return "Serif"
        case .monospace: return "Monospace"
        }
    }

    /// What the default font is called, for the settings window.
    var defaultName: String {
        switch self {
        case .sans: return "System (SF Pro)"
        case .serif: return "System Serif (New York)"
        case .monospace: return "System Monospace (SF Mono)"
        }
    }
}

/// What a 元気CSV data sheet's column headings show.
enum HeaderStyle: String, CaseIterable, Identifiable {
    case name, label, both
    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Column name (customer_id)"
        case .label: return "Label (Customer ID)"
        case .both: return "Both"
        }
    }
}

/// App-wide settings (Settings window, ⌘,), kept in the user defaults.
/// Changes are announced with `AppSettings.didChange`, which open grids
/// follow.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let didChange = Notification.Name("GenkiCSVAppSettingsDidChange")
    static let cellFontSize: CGFloat = 12

    private let defaults = UserDefaults.standard

    /// When on, sorting rearranges the rows in the file (saved with it);
    /// when off (the default), sorting only changes how the sheet is shown.
    @Published var sortingRearrangesRows: Bool {
        didSet { store(sortingRearrangesRows, "sortingRearrangesRows") }
    }

    /// What 元気CSV column headings show. Default: both.
    @Published var headerStyle: HeaderStyle {
        didSet { store(headerStyle.rawValue, "headerStyle") }
    }

    /// The font role for each data type (plain CSV columns count as Any).
    @Published var roles: [TypeChoice: FontRole] {
        didSet {
            for (type, role) in roles { defaults.set(role.rawValue, forKey: "fontRole." + type.rawValue) }
            changed()
        }
    }

    /// The font family for each role; nil for the system default.
    @Published var families: [FontRole: String] {
        didSet {
            for role in FontRole.allCases { defaults.set(families[role], forKey: "fontFamily." + role.rawValue) }
            fonts.removeAll()
            changed()
        }
    }

    private var fonts: [String: NSFont] = [:]

    /// Numbers, dates and times line up best in monospace; everything else is sans-serif.
    static func defaultRole(_ type: TypeChoice) -> FontRole {
        switch type {
        case .number, .date, .datetime, .localDatetime: return .monospace
        default: return .sans
        }
    }

    private init() {
        sortingRearrangesRows = defaults.bool(forKey: "sortingRearrangesRows")
        headerStyle = defaults.string(forKey: "headerStyle").flatMap(HeaderStyle.init(rawValue:)) ?? .both
        var roles: [TypeChoice: FontRole] = [:]
        for type in TypeChoice.allCases {
            roles[type] = defaults.string(forKey: "fontRole." + type.rawValue).flatMap(FontRole.init(rawValue:))
                ?? AppSettings.defaultRole(type)
        }
        self.roles = roles
        var families: [FontRole: String] = [:]
        for role in FontRole.allCases {
            if let family = defaults.string(forKey: "fontFamily." + role.rawValue), !family.isEmpty {
                families[role] = family
            }
        }
        self.families = families
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: AppSettings.didChange, object: self)
    }

    // MARK: Fonts

    func role(for type: ColumnType?) -> FontRole {
        roles[TypeChoice(type ?? .any)] ?? AppSettings.defaultRole(TypeChoice(type ?? .any))
    }

    /// The font cells of this type are drawn in.
    func cellFont(for type: ColumnType?) -> NSFont { font(for: role(for: type), size: AppSettings.cellFontSize) }

    /// A role's font at a size: the chosen family, or the system default.
    func font(for role: FontRole, size: CGFloat) -> NSFont {
        let key = "\(role.rawValue)|\(size)"
        if let cached = fonts[key] { return cached }
        let font = families[role].flatMap {
            NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: size)
        } ?? AppSettings.systemFont(role, size: size)
        fonts[key] = font
        return font
    }

    static func systemFont(_ role: FontRole, size: CGFloat) -> NSFont {
        switch role {
        case .sans:
            return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        case .serif:
            let base = NSFont.systemFont(ofSize: size)
            if let descriptor = base.fontDescriptor.withDesign(.serif), let serif = NSFont(descriptor: descriptor, size: size) {
                return serif
            }
            return NSFont(name: "Times New Roman", size: size) ?? base
        case .monospace:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    func resetFonts() {
        families = [:]
    }

    func resetRoles() {
        var roles: [TypeChoice: FontRole] = [:]
        for type in TypeChoice.allCases { roles[type] = AppSettings.defaultRole(type) }
        self.roles = roles
    }

    // MARK: Font lists for the settings window

    /// Every installed font family.
    static let allFamilies: [String] = NSFontManager.shared.availableFontFamilies.sorted {
        $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
    }

    /// Families whose regular face is fixed-pitch.
    static let monospaceFamilies: [String] = allFamilies.filter { family in
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12)?.isFixedPitch ?? false
    }
}
