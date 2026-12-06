import SwiftUI

/// What the framework needs on this Mac, checked and installed from the app.
@MainActor
final class ToolsModel: ObservableObject {
    @Published var results: [String: (ok: Bool, info: String)] = [:]
    @Published var checked = false
    @Published var checking = false
    @Published var installing = false
    let reqs = Requirements.all()
    var needsVulkan = true

    func needed(vulkan: Bool) -> [Requirement] {
        reqs.filter { $0.need == .always || ($0.need == .vulkan && vulkan) }
    }
    func missing(vulkan: Bool) -> [Requirement] { needed(vulkan: vulkan).filter { results[$0.id]?.ok == false } }
    func ready(vulkan: Bool) -> Bool { checked && missing(vulkan: vulkan).isEmpty }

    var state: Check {
        if installing { return .busy("Installazione…") }
        if !checked { return .busy("Controllo…") }
        let m = missing(vulkan: needsVulkan)
        if m.isEmpty { return .ok("Tutto pronto") }
        return .bad("Da installare: " + m.map(\.title).joined(separator: ", "))
    }

    func check() async {
        checking = true
        let list = reqs
        let out = await Task.detached { () -> [String: (ok: Bool, info: String)] in
            var d: [String: (ok: Bool, info: String)] = [:]
            for r in list { d[r.id] = r.check() }
            return d
        }.value
        results = out
        checked = true
        checking = false
    }

    func install(_ runner: Runner, vulkan: Bool, only: Requirement? = nil) async {
        let list = only.map { [$0] } ?? missing(vulkan: vulkan)
        let steps = list.compactMap { r in r.install.map { Runner.Step(title: r.title, command: $0) } }
        guard !steps.isEmpty else { return }
        installing = true
        await runner.runSteps(steps)
        installing = false
        await check()
    }
}

struct ToolsCard: View {
    @EnvironmentObject var runner: Runner
    @ObservedObject var model: ToolsModel
    let needsVulkan: Bool
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
            DisclosureGroup("Dettagli", isExpanded: $showDetails) { details }
                .font(.callout)
        }
        .onAppear { model.needsVulkan = needsVulkan }
        .onChange(of: needsVulkan) { _, v in model.needsVulkan = v }
    }

    @ViewBuilder private var summary: some View {
        let missing = model.missing(vulkan: needsVulkan)
        let unsupported = missing.contains { $0.install == nil }
        if model.installing {
            ProgressBlock(note: "macOS può chiedere la password del Mac per alcune installazioni.")
        } else if model.checked && !missing.isEmpty {
            HStack {
                Text(unsupported ? "Questo Mac non è supportato: serve un Mac con Apple Silicon."
                                 : "Recomp Studio li installa per te. Ci vuole qualche minuto; macOS può chiedere la password.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Installa") { Task { await model.install(runner, vulkan: needsVulkan) } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(runner.isRunning || unsupported)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.reqs) { r in
                ToolRow(req: r, result: model.results[r.id]) {
                    Task { await model.install(runner, vulkan: needsVulkan, only: r) }
                }
            }
            HStack {
                Button("Ricontrolla") { Task { await model.check() } }.controlSize(.small).disabled(model.checking)
                Button("Aggiorna il framework") {
                    Task { await runner.run("git -C \(sh(Paths.framework)) pull --ff-only", title: "Aggiornamento del framework") }
                }.controlSize(.small).disabled(!Paths.frameworkReady || runner.isRunning)
            }.padding(.top, 4)
        }.padding(.top, 4)
    }
}

struct ToolRow: View {
    @EnvironmentObject var runner: Runner
    let req: Requirement
    let result: (ok: Bool, info: String)?
    let onInstall: () -> Void

    private var icon: String {
        guard let r = result else { return "circle.dotted" }
        if r.ok { return "checkmark.circle.fill" }
        return req.need == .optional ? "circle" : "xmark.circle.fill"
    }
    private var color: Color {
        guard let r = result else { return .secondary }
        if r.ok { return .green }
        return req.need == .optional ? .secondary : .orange
    }
    private var tag: String {
        switch req.need { case .vulkan: return "giochi Vulkan"; case .optional: return "facoltativo"; case .always: return "" }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(req.title).font(.callout)
                    if !tag.isEmpty { Text(tag).font(.caption2).foregroundStyle(.secondary) }
                }
                Text(result?.info ?? req.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if result?.ok == false && req.install != nil {
                Button("Installa", action: onInstall).controlSize(.small).disabled(runner.isRunning)
            }
        }
    }
}

/// Recomp Studio › Impostazioni: where everything is kept.
struct SettingsView: View {
    @AppStorage("workspace") private var workspace = ""
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("Cartella di lavoro") {
                HStack {
                    TextField("Predefinita: ~/RecompStudio", text: $workspace)
                    Button("Scegli…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                        if panel.runModal() == .OK, let u = panel.url { workspace = u.path }
                    }
                }
                Text("Contiene il framework, l'ambiente Python e la cartella Giochi. Evita percorsi con spazi.")
                    .font(.caption).foregroundStyle(.secondary)
                if workspace.contains(" ") || Paths.workspace.path.contains(" ") {
                    Label("Il percorso contiene spazi: la compilazione non funzionerebbe.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: workspace) { _, _ in Engine.sync(); store.reload() }
    }
}
