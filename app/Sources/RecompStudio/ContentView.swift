import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @AppStorage("appearance") private var appearance = Appearance.dark.rawValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            detail.frame(minWidth: 640, minHeight: 520)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if runner.isRunning {
                    ProgressView().controlSize(.small)
                    Text(runner.title).lineLimit(1).foregroundStyle(.secondary)
                }
                Button {
                    appearance = scheme == .dark ? Appearance.light.rawValue : Appearance.dark.rawValue
                    Appearance.apply(appearance)
                } label: { Label("Aspetto", systemImage: scheme == .dark ? "sun.max" : "moon") }
                    .help(scheme == .dark ? "Passa al tema chiaro" : "Passa al tema scuro")
                Button { store.draft = nil; store.showNewGame = true } label: { Label("Aggiungi gioco", systemImage: "plus") }
                    .help("Aggiungi un gioco")
            }
        }
        .sheet(isPresented: $store.showNewGame) { NewGameSheet() }
        .alert("Attenzione", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }

    @ViewBuilder private var detail: some View {
        switch store.selection {
        case .setup?, nil: SetupView()
        case .steam?: SteamView()
        case .project(let id)?:
            if let p = store.project(id) { ProjectView(project: p).id(id) }
            else { SetupView() }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var tools: ToolsModel

    var body: some View {
        List(selection: $store.selection) {
            Section("Recomp Studio") {
                HStack {
                    Label("Configurazione", systemImage: "wrench.and.screwdriver")
                    Spacer()
                    if tools.checked {
                        Image(systemName: tools.missing(vulkan: true).isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(tools.missing(vulkan: true).isEmpty ? .green : .orange).imageScale(.small)
                    }
                }.tag(SidebarItem.setup)
            }
            Section("Giochi") {
                ForEach(store.projects) { p in
                    HStack {
                        Label(p.name, systemImage: p.target.icon)
                        Spacer()
                        if p.isBuilt { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).imageScale(.small) }
                    }
                    .tag(SidebarItem.project(p.id))
                    .contextMenu {
                        Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.folder]) }
                        Divider()
                        Button("Sposta nel Cestino", role: .destructive) { store.delete(p) }
                    }
                }
                Button { store.draft = nil; store.showNewGame = true } label: { Label("Aggiungi gioco…", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
        }
        .listStyle(.sidebar)
    }
}
