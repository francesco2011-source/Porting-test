import SwiftUI

@main
struct RecompStudioApp: App {
    @StateObject private var store = Store()
    @StateObject private var runner = Runner()
    @StateObject private var tools = ToolsModel()

    var body: some Scene {
        Window("Recomp Studio", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(runner)
                .environmentObject(tools)
                .onAppear {
                    Engine.sync()
                    store.reload()
                    if Snapshot.active { Snapshot.run(store: store, runner: runner, tools: tools) }
                    else { Task { await tools.check() } }
                }
        }
        .defaultSize(width: 1100, height: 760)

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}
