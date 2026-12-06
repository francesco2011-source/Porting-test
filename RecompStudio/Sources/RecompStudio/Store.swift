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

    /// Step 2: make the game folder from the analysed game.
    func createFromDraft() {
        guard let a = draft, let b = a.binary, draftSupported else { return }
        let bu = URL(fileURLWithPath: b)
        var p = Project()
        p.derive(from: bu, kind: BinaryInspector.inspect(bu))
        let g = (a.graphics ?? []).joined(separator: " ")
        if p.target == .win64 && g.contains("OpenGL") && !g.contains("Vulkan") { p.openGL = true }
        if let existing = project(p.appName) {
            // the same game again: refresh its report
            let rep = existing.folder.appendingPathComponent("Report")
            try? FileManager.default.createDirectory(at: rep, withIntermediateDirectories: true)
            for f in ["analisi.json", "fattibilita.md"] {
                try? FileManager.default.removeItem(at: rep.appendingPathComponent(f))
                if let d = draftDir { try? FileManager.default.copyItem(at: d.appendingPathComponent(f), to: rep.appendingPathComponent(f)) }
            }
            selection = .project(existing.id)
        } else {
            do { try create(p, analysisDir: draftDir) } catch { self.error = error.localizedDescription; return }
        }
        draft = nil
        showNewGame = false
    }

    /// Create the game folder: Sorgente/ with Makefile, source and ./rs; Report/; the Claude package; git.
    func create(_ p: Project, analysisDir: URL?) throws {
        let fm = FileManager.default
        let src = p.sourceDir
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        do {
            try Generator.makefile(p).write(to: src.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
            try Generator.newSource(p).write(to: src.appendingPathComponent(p.sourceFile), atomically: true, encoding: .utf8)
            let tmpl = p.target == .win64 ? Paths.framework.appendingPathComponent("template")
                                          : Paths.framework.appendingPathComponent("mac32/template")
            for f in (p.target == .win64 ? ["native.txt", "patches.txt"] : ["hle.txt"]) {
                let s = tmpl.appendingPathComponent(f), d = src.appendingPathComponent(f)
                if fm.fileExists(atPath: s.path) { try fm.copyItem(at: s, to: d) } else { try "".write(to: d, atomically: true, encoding: .utf8) }
            }
            if p.target == .win64 {
                try fm.createSymbolicLink(atPath: src.appendingPathComponent("orig.exe").path, withDestinationPath: p.sourcePath)
            } else {
                let dst = src.appendingPathComponent("orig.bin").path
                if case .mac32(_, _, true) = BinaryInspector.inspect(URL(fileURLWithPath: p.sourcePath)) {
                    let r = Runner.capture("lipo -thin i386 \(sh(p.sourcePath)) -output \(sh(dst))")
                    if r.status != 0 { throw msg("Estrazione della parte i386 non riuscita: \(r.output)") }
                } else {
                    try fm.createSymbolicLink(atPath: dst, withDestinationPath: p.sourcePath)
                }
            }
            writeWrapper(p)
            if let analysisDir {
                let rep = p.folder.appendingPathComponent("Report")
                try fm.createDirectory(at: rep, withIntermediateDirectories: true)
                for f in ["analisi.json", "fattibilita.md"] where fm.fileExists(atPath: analysisDir.appendingPathComponent(f).path) {
                    try? fm.copyItem(at: analysisDir.appendingPathComponent(f), to: rep.appendingPathComponent(f))
                }
            }
            try "Sorgente/build/\nSorgente/gen/\nSorgente/external/\nSorgente/pgo/\nSorgente/orig.exe\nSorgente/orig.bin\n*.app\nLog/\nFramework\n"
                .write(to: p.folder.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
            try p.save()
            _ = Runner.capture("cd \(sh(src)) && ./rs package")
            _ = Runner.capture("cd \(sh(p.folder)) && git init -q && git add -A && git -c user.name='Recomp Studio' -c user.email='recompstudio@localhost' commit -qm 'Gioco aggiunto con Recomp Studio'")
        } catch {
            try? fm.removeItem(at: p.folder)
            throw error
        }
        reload()
        selection = .project(p.id)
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

    /// Rewrite the Makefile and the managed block of game.c / game32.c from the settings.
    func regenerate(_ p: Project) {
        do {
            try Generator.makefile(p).write(to: p.sourceDir.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
            let src = p.sourceDir.appendingPathComponent(p.sourceFile)
            if let old = try? String(contentsOf: src, encoding: .utf8) {
                let new = Generator.updateSource(old, p)
                if new == old && !old.contains(Generator.begin) {
                    self.error = "\(p.sourceFile) non contiene più il blocco di Recomp Studio: le impostazioni vanno cambiate a mano."
                } else { try new.write(to: src, atomically: true, encoding: .utf8) }
            } else {
                try Generator.newSource(p).write(to: src, atomically: true, encoding: .utf8)
            }
            update(p)
        } catch { self.error = error.localizedDescription }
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
