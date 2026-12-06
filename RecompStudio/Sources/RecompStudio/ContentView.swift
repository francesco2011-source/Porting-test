import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @State private var showConsole = true

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            VSplitView {
                detail
                    .frame(minHeight: 320, maxHeight: .infinity)
                if showConsole {
                    ConsoleView()
                        .frame(minHeight: 120, idealHeight: 230, maxHeight: .infinity)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if runner.isRunning {
                    ProgressView().controlSize(.small)
                    Text(runner.title).lineLimit(1).frame(maxWidth: 260).foregroundStyle(.secondary)
                    Button { runner.stop() } label: { Label("Interrompi", systemImage: "stop.fill") }
                        .help("Interrompi il comando in corso")
                }
                Button { showConsole.toggle() } label: { Label("Console", systemImage: "terminal") }
                    .help(showConsole ? "Nascondi la console" : "Mostra la console")
            }
        }
        .sheet(isPresented: $store.showNewProject) { NewProjectSheet() }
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
            else { ContentUnavailableView("Nessun progetto", systemImage: "questionmark.folder") }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List(selection: $store.selection) {
            Section("Recomp Studio") {
                Label("Configurazione", systemImage: "wrench.and.screwdriver").tag(SidebarItem.setup)
                Label("Steam (NSR)", systemImage: "gamecontroller").tag(SidebarItem.steam)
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
                Button { store.showNewProject = true } label: { Label("Nuovo gioco…", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
        }
        .listStyle(.sidebar)
    }
}

struct ConsoleView: View {
    @EnvironmentObject var runner: Runner
    @State private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "terminal").foregroundStyle(.secondary)
                Text("Console").font(.headline)
                if let e = runner.lastExit, !runner.isRunning {
                    Text(e == 0 ? "ok" : "codice \(e)")
                        .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                        .background((e == 0 ? Color.green : Color.red).opacity(0.18), in: Capsule())
                }
                Spacer()
                Toggle("Segui", isOn: $follow).toggleStyle(.checkbox).controlSize(.small)
                Button("Copia") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(runner.text, forType: .string)
                }.controlSize(.small)
                Button("Pulisci") { runner.clear() }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.bar)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(runner.lines) { l in
                            Text(l.text.isEmpty ? " " : l.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(color(l.kind))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(l.id)
                        }
                    }
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: runner.lines.last?.id) { _, id in
                    if follow, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private func color(_ k: Runner.Line.Kind) -> Color {
        switch k {
        case .out: return .primary
        case .cmd: return .blue
        case .ok: return .green
        case .err: return .red
        }
    }
}

/// A coloured status dot with a label.
struct StatusBadge: View {
    let ok: Bool
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            Text(text).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}
