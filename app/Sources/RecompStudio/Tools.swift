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
        if Snapshot.active && Snapshot.screen != "setup" {
            for r in reqs { results[r.id] = (true, r.detail) }
            checked = true; return
        }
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

    /// What each step needs first: a step whose prerequisite failed is skipped, the others still run.
    static let deps: [String: [String]] = [
        "brew": ["clt"], "framework": ["clt"], "venv": ["python"],
        "kktools": ["brew"], "extractors": ["brew"], "openssl": ["brew"],
    ]

    /// The last installation's full output, for the user to send to Claude when something does not install.
    static var logURL: URL { Paths.workspace.appendingPathComponent("Log/installazione.log") }

    func install(_ runner: Runner, vulkan: Bool, only: Requirement? = nil) async {
        let list = only.map { [$0] } ?? missing(vulkan: vulkan)
        let ids = Set(list.map(\.id))
        let steps = list.compactMap { r in
            r.install.map { Runner.Step(title: r.title, command: $0, id: r.id, deps: (Self.deps[r.id] ?? []).filter { ids.contains($0) }) }
        }
        guard !steps.isEmpty else { return }
        installing = true
        let first = runner.lines.count
        let failed = await runner.runSteps(steps, keepGoing: true)
        installing = false
        await check()
        writeLog(runner.lines.dropFirst(first).map(\.text), failed: failed)
    }

    private func writeLog(_ lines: [String], failed: [String]) {
        let sys = Runner.capture("sw_vers -productVersion; sysctl -n machdep.cpu.brand_string; sysctl -n hw.model").output
        let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        var t = ["# Recomp Studio \(app) · installazione del \(Date().formatted(date: .abbreviated, time: .shortened))",
                 "Mac: " + sys.replacingOccurrences(of: "\n", with: " · "),
                 "Non riusciti: " + (failed.isEmpty ? "nessuno" : failed.joined(separator: ", ")),
                 "", "## Stato dopo l'installazione"]
        for r in reqs { if let v = results[r.id] { t.append("- \(v.ok ? "ok" : "MANCA") \(r.title): \(v.info)") } }
        t += ["", "## Output", ""] + lines
        try? FileManager.default.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? t.joined(separator: "\n").write(to: Self.logURL, atomically: true, encoding: .utf8)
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
    @AppStorage("appearance") private var appearance = Appearance.dark.rawValue
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("Aspetto") {
                Picker("Tema", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, v in Appearance.apply(v) }
            }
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
