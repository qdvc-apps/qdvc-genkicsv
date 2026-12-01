import AppKit
import Combine
import SwiftUI

/// The Settings window (⌘,). The settings object is passed in, not read
/// from the environment.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        TabView {
            GeneralSettings(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }
            FontSettings(settings: settings)
                .tabItem { Label("Fonts", systemImage: "textformat") }
        }
        .frame(width: 520)
        .padding(.top, 4)
    }
}

struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Sorting rearranges the rows in the file", isOn: binding(\.sortingRearrangesRows))
                Text(settings.sortingRearrangesRows
                     ? "Sorting puts the rows in a new order, which is saved with the CSV file (and can be undone). Rows you haven't edited keep their exact text."
                     : "Sorting only changes how the sheet is shown; the CSV file keeps its row order. A 元気CSV sheet can save the sort as part of its default view.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Sorting")
            }
            Section {
                Picker("Headings show", selection: binding(\.headerStyle)) {
                    ForEach(HeaderStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text("For 元気CSV data sheets; a plain CSV file's headings are its header row.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Column headings")
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 300)
    }

    /// Writes only real changes (no write-back loops).
    private func binding<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: keyPath] },
                set: { value in if settings[keyPath: keyPath] != value { settings[keyPath: keyPath] = value } })
    }
}

struct FontSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ForEach(TypeChoice.allCases) { type in
                    Picker(type.settingsTitle, selection: roleBinding(type)) {
                        ForEach(FontRole.allCases) { Text($0.title).tag($0) }
                    }
                }
                HStack {
                    Spacer()
                    Button("Restore Defaults") { settings.resetRoles() }
                }
            } header: {
                Text("Data types")
            } footer: {
                Text("Plain CSV files use the Any font for every column.").font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(FontRole.allCases) { role in
                    VStack(alignment: .leading, spacing: 4) {
                        Picker(role.title, selection: familyBinding(role)) {
                            Text(role.defaultName).tag("")
                            Divider()
                            ForEach(role == .monospace ? AppSettings.monospaceFamilies : AppSettings.allFamilies,
                                    id: \.self) { Text($0).tag($0) }
                        }
                        Text("Café 1,234.50 · 2026-12-01 · 元気")
                            .font(Font(settings.font(for: role, size: 13) as CTFont))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Spacer()
                    Button("Reset to Default Fonts") { settings.resetFonts() }
                        .disabled(settings.families.isEmpty)
                }
            } header: {
                Text("Fonts")
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 560)
    }

    private func roleBinding(_ type: TypeChoice) -> Binding<FontRole> {
        Binding(get: { settings.roles[type] ?? AppSettings.defaultRole(type) },
                set: { role in if settings.roles[type] != role { settings.roles[type] = role } })
    }

    private func familyBinding(_ role: FontRole) -> Binding<String> {
        Binding(get: { settings.families[role] ?? "" },
                set: { family in
                    let value: String? = family.isEmpty ? nil : family
                    if settings.families[role] != value { settings.families[role] = value }
                })
    }
}

extension TypeChoice {
    /// The type's name in the Settings window.
    var settingsTitle: String {
        switch self {
        case .datetime: return "Datetime"
        case .localDatetime: return "Local datetime"
        case .list: return "List"
        case .set: return "Set"
        default: return title
        }
    }
}

/// The Settings window: one, shared by every sheet.
@MainActor
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let host = NSHostingController(rootView: SettingsView(settings: AppSettings.shared))
        let window = NSWindow(contentViewController: host)
        window.title = "元気CSV Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
