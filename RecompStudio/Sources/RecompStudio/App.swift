import SwiftUI

@main
struct RecompStudioApp: App {
    @StateObject private var store = Store()
    @StateObject private var runner = Runner()

    var body: some Scene {
        Window("Recomp Studio", id: "main") {
            MainView()
                .environmentObject(store)
                .environmentObject(runner)
                .onAppear { Engine.sync(); store.reload() }
        }
        .defaultSize(width: 760, height: 820)

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}
