import Foundation
import AppKit

@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = []
    @Published var currentID: String? {
        didSet { UserDefaults.standard.set(currentID, forKey: "currentGame") }
    }
    @Published var error: String?
    /// A dropped game that cannot be ported (shown with its report, no project made).
    @Published var rejected: Analysis?
    @Published var analyzing = false

    var current: Project? { projects.first { $0.id == currentID } }

    init() { currentID = UserDefaults.standard.string(forKey: "currentGame") }

    func reload() {
        Paths.ensureWorkspace()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { Project.load($0) }.sorted { $0.createdAt > $1.createdAt }
        if current == nil { currentID = projects.first?.id }
    }

    func update(_ p: Project) {
        do {
            try p.save()
            if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
        } catch { self.error = "Salvataggio non riuscito: \(error.localizedDescription)" }
    }

    /// Drop → analysis → project (when the game can be ported).
    func addGame(_ url: URL, runner: Runner) async {
        guard Paths.frameworkReady else { error = "Prima installa gli strumenti (riquadro 2)."; return }
        rejected = nil
        analyzing = true
        defer { analyzing = false }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("recompstudio-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let json = work.appendingPathComponent("analisi.json"), md = work.appendingPathComponent("fattibilita.md")
        Engine.sync()
        let st = await runner.run(Engine.analyzeCommand(url.path, deep: false, json: json, md: md), title: "Analisi del gioco")
        guard st == 0, let a = Analysis.load(json) else { error = "Analisi non riuscita (vedi Dettagli)."; return }
        guard a.kind == "win64" || a.kind == "mac32", let b = a.binary else { rejected = a; return }
        let bu = URL(fileURLWithPath: b)
        let kind = BinaryInspector.inspect(bu)
        guard kind.supported else { rejected = a; return }
        var p = Project()
        p.derive(from: bu, kind: kind)
        let g = (a.graphics ?? []).joined(separator: " ")
        if p.target == .win64 && g.contains("OpenGL") && !g.contains("Vulkan") { p.openGL = true }
        if let existing = projects.first(where: { $0.appName == p.appName }) {
            // the same game again: refresh its report
            let rep = existing.folder.appendingPathComponent("Report")
            try? FileManager.default.createDirectory(at: rep, withIntermediateDirectories: true)
            for f in ["analisi.json", "fattibilita.md"] {
                try? FileManager.default.removeItem(at: rep.appendingPathComponent(f))
                try? FileManager.default.copyItem(at: work.appendingPathComponent(f), to: rep.appendingPathComponent(f))
            }
            currentID = existing.id
            return
        }
        do { try create(p, analysisDir: work) } catch { self.error = error.localizedDescription }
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
        currentID = p.id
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
                if self.currentID == p.id { self.currentID = nil }
                self.reload()
            }
        }
    }

    private func msg(_ s: String) -> NSError { NSError(domain: "RecompStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
