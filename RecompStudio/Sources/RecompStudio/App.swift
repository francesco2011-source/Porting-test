import SwiftUI

@main
struct RecompStudioApp: App {
    @StateObject private var store = Store()
    @StateObject private var runner = Runner()

    var body: some Scene {
        WindowGroup("Recomp Studio") {
            ContentView()
                .environmentObject(store)
                .environmentObject(runner)
                .frame(minWidth: 1000, minHeight: 680)
                .onAppear { Engine.sync(); store.reload() }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuovo progetto…") { store.showNewProject = true }
                    .keyboardShortcut("n")
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}
