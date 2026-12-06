import SwiftUI
import AppKit

@main
struct RecompStudioApp: App {
    @StateObject private var store = Store()
    @StateObject private var runner = Runner()
    @StateObject private var tools = ToolsModel()
    @AppStorage("appearance") private var appearance = Appearance.dark.rawValue

    var body: some Scene {
        Window("Recomp Studio", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(runner)
                .environmentObject(tools)
                .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
                .onAppear {
                    Appearance.apply(appearance)
                    Engine.sync()
                    store.reload()
                    if Snapshot.active { Snapshot.run(store: store, runner: runner, tools: tools) }
                    else { Task { await tools.check() } }
                }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(after: .sidebar) {
                Picker("Aspetto", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: appearance) { _, v in Appearance.apply(v) }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}

/// Scuro (default), chiaro, or as the system.
enum Appearance: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String { ["dark": "Scuro", "light": "Chiaro", "system": "Come il sistema"][rawValue]! }
    var scheme: ColorScheme? { self == .dark ? .dark : self == .light ? .light : nil }

    /// Also for sheets, menus and alerts, which preferredColorScheme does not always reach.
    @MainActor static func apply(_ raw: String) {
        if let forced = ProcessInfo.processInfo.environment["RS_APPEARANCE"], forced != raw {
            UserDefaults.standard.set(forced, forKey: "appearance"); return apply(forced)
        }
        switch Appearance(rawValue: raw) ?? .dark {
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .system: NSApp.appearance = nil
        }
    }
}
