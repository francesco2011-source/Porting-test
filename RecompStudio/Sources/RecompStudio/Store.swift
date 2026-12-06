import Foundation
import AppKit

enum SidebarItem: Hashable {
    case setup
    case steam
    case project(String)
}

@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selection: SidebarItem? = .setup
    @Published var showNewProject = false
    @Published var error: String?

    func reload() {
        Paths.ensureWorkspace()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { Project.load($0) }.sorted { $0.createdAt > $1.createdAt }
        if case .project(let id)? = selection, !projects.contains(where: { $0.id == id }) { selection = .setup }
    }

    func project(_ id: String) -> Project? { projects.first { $0.id == id } }

    func update(_ p: Project) {
        do {
            try p.save()
            if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
        } catch { self.error = "Salvataggio non riuscito: \(error.localizedDescription)" }
    }

    /// Create the project folder: Makefile, source, link to the game's executable.
    func create(_ p: Project) throws {
        let fm = FileManager.default
        guard Paths.frameworkReady else { throw msg("Prima scarica Recomp-Framework (sezione Configurazione).") }
        guard !fm.fileExists(atPath: p.folder.path) else { throw msg("Esiste già un progetto chiamato \(p.appName).") }
        try fm.createDirectory(at: p.folder, withIntermediateDirectories: true)
        do {
            try Generator.makefile(p).write(to: p.folder.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
            try Generator.newSource(p).write(to: p.folder.appendingPathComponent(p.sourceFile), atomically: true, encoding: .utf8)
            let tmpl = p.target == .win64 ? Paths.framework.appendingPathComponent("template")
                                          : Paths.framework.appendingPathComponent("mac32/template")
            for f in (p.target == .win64 ? ["native.txt", "patches.txt"] : ["hle.txt"]) {
                let src = tmpl.appendingPathComponent(f), dst = p.folder.appendingPathComponent(f)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: dst) }
                else { try "".write(to: dst, atomically: true, encoding: .utf8) }
            }
            if p.target == .win64 {
                try fm.createSymbolicLink(atPath: p.folder.appendingPathComponent("orig.exe").path, withDestinationPath: p.sourcePath)
            } else {
                let dst = p.folder.appendingPathComponent("orig.bin").path
                if case .mac32(_, _, true) = BinaryInspector.inspect(URL(fileURLWithPath: p.sourcePath)) {
                    let r = Runner.capture("lipo -thin i386 \(sh(p.sourcePath)) -output \(sh(dst))")
                    if r.status != 0 { throw msg("Estrazione della parte i386 non riuscita: \(r.output)") }
                } else {
                    try fm.createSymbolicLink(atPath: dst, withDestinationPath: p.sourcePath)
                }
            }
            try "build/\ngen/\nexternal/\npgo/\n".write(to: p.folder.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
            try p.save()
        } catch {
            try? fm.removeItem(at: p.folder)
            throw error
        }
        reload()
        selection = .project(p.id)
    }

    /// Rewrite Makefile and the managed block of game.c / game32.c from the settings.
    func regenerate(_ p: Project) {
        do {
            try Generator.makefile(p).write(to: p.folder.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
            let src = p.folder.appendingPathComponent(p.sourceFile)
            if let old = try? String(contentsOf: src, encoding: .utf8) {
                let new = Generator.updateSource(old, p)
                if new == old && !old.contains(Generator.begin) {
                    self.error = "\(p.sourceFile) non contiene il blocco gestito da Recomp Studio: modificalo a mano."
                } else { try new.write(to: src, atomically: true, encoding: .utf8) }
            } else {
                try Generator.newSource(p).write(to: src, atomically: true, encoding: .utf8)
            }
            update(p)
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ p: Project) {
        NSWorkspace.shared.recycle([p.folder]) { _, _ in
            Task { @MainActor in self.reload() }
        }
    }

    /// Another project that already has the Vulkan driver built (it takes a long time to build).
    func projectWithDriver(except id: String) -> Project? {
        projects.first { $0.id != id && $0.hasDriver }
    }

    private func msg(_ s: String) -> NSError { NSError(domain: "RecompStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
