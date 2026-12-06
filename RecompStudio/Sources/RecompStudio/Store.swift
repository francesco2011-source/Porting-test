import Foundation
import AppKit

enum SidebarItem: Hashable { case setup, steam, project(String) }

@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selection: SidebarItem? {
        didSet { if case .project(let id)? = selection { UserDefaults.standard.set(id, forKey: "currentGame") } }
    }
    @Published var error: String?
    @Published var showNewGame = false
    @Published var tab: ProjectTab = .build

    /// The new-game sheet: the dropped game's analysis, before a project is made.
    @Published var draft: Analysis?
    @Published var analyzing = false
    private var draftDir: URL?

    var current: Project? { if case .project(let id)? = selection { return project(id) }; return nil }
    func project(_ id: String) -> Project? { projects.first { $0.id == id } }

    func reload() {
        Paths.ensureWorkspace()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { Project.load($0) }.sorted { $0.createdAt > $1.createdAt }
        if selection == nil {
            if let id = UserDefaults.standard.string(forKey: "currentGame"), project(id) != nil { selection = .project(id) }
            else { selection = projects.first.map { .project($0.id) } ?? .setup }
        }
        if case .project(let id)? = selection, project(id) == nil { selection = .setup }
    }

    func update(_ p: Project) {
        do {
            try p.save()
            if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
        } catch { self.error = "Salvataggio non riuscito: \(error.localizedDescription)" }
    }

    /// Step 1 of a new game: analyse what was dropped and show the report.
    func analyze(_ url: URL, runner: Runner) async {
        draft = nil
        analyzing = true
        defer { analyzing = false }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("recompstudio-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let json = work.appendingPathComponent("analisi.json"), md = work.appendingPathComponent("fattibilita.md")
        Engine.sync()
        let st = await runner.run(Engine.analyzeCommand(url.path, deep: false, json: json, md: md), title: "Analisi del gioco")
        guard st == 0, let a = Analysis.load(json) else { error = "Analisi non riuscita."; return }
        draft = a
        draftDir = work
    }

    /// Whether the analysed game can become a project.
    var draftSupported: Bool {
        if Snapshot.active { return draft != nil }   // screenshots: the sample game's file is not on the CI machine
        guard let a = draft, a.kind == "win64" || a.kind == "mac32", let b = a.binary else { return false }
        return BinaryInspector.inspect(URL(fileURLWithPath: b)).supported
    }

    /// Step 2: make the game folder from the analysed game (the engine does it: `rs.py new`, as CI and Claude Code would).
    func createFromDraft(runner: Runner) async {
        guard let a = draft, let b = a.binary, draftSupported else { return }
        Engine.sync()
        runner.lastProject = nil
        var cmd = "\(sh(Engine.python)) \(sh(Engine.rsScript)) new \(sh(b)) --workspace \(sh(Paths.workspace))"
        if let d = draftDir { cmd += " --analysis \(sh(d))" }
        let st = await runner.run(cmd, title: "Creazione del progetto")
        guard st == 0, let folder = runner.lastProject else { error = "Creazione del progetto non riuscita (vedi Dettagli)."; return }
        reload()
        let id = URL(fileURLWithPath: folder).lastPathComponent
        if project(id) != nil { selection = .project(id) }
        draft = nil
        showNewGame = false
    }

    func writeWrapper(_ p: Project) {
        Engine.sync()
        let rs = p.sourceDir.appendingPathComponent("rs")
        let want = Engine.wrapper()
        if (try? String(contentsOf: rs, encoding: .utf8)) != want {
            try? want.write(to: rs, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rs.path)
        }
    }

    /// Save the settings, then let the engine rewrite the Makefile and the managed block of game.c (`./rs regen`).
    func regenerate(_ p: Project) {
        update(p)
        writeWrapper(p)
        let r = Runner.capture("cd \(sh(p.sourceDir)) && ./rs regen")
        if r.status != 0 { error = r.output.isEmpty ? "Aggiornamento non riuscito." : r.output }
    }

    func delete(_ p: Project) {
        NSWorkspace.shared.recycle([p.folder]) { _, _ in
            Task { @MainActor in
                if self.current?.id == p.id { self.selection = .setup }
                self.reload()
            }
        }
    }

    private func msg(_ s: String) -> NSError { NSError(domain: "RecompStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
