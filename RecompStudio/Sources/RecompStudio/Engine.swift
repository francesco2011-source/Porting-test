import Foundation

/// The Python engine (Tools/*.py): feasibility analysis and the per-project `rs` tool, shared with Claude Code.
enum Engine {
    static var toolsDir: URL { Paths.workspace.appendingPathComponent("tools") }
    static var analyzeScript: URL { toolsDir.appendingPathComponent("rs_analyze.py") }
    static var rsScript: URL { toolsDir.appendingPathComponent("rs.py") }

    /// The scripts shipped with the app: Contents/Resources/tools, or Tools/ next to the sources when run with `swift run`.
    static var bundled: URL? {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("tools"), Paths.exists(r.appendingPathComponent("rs.py").path) { return r }
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools")
        return Paths.exists(src.appendingPathComponent("rs.py").path) ? src : nil
    }

    /// Copy the bundled scripts into the workspace, so projects (and Claude Code) find them at a stable path.
    static func sync() {
        guard let src = bundled else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: toolsDir, withIntermediateDirectories: true)
        for f in (try? fm.contentsOfDirectory(atPath: src.path)) ?? [] where f.hasSuffix(".py") {
            let s = src.appendingPathComponent(f), d = toolsDir.appendingPathComponent(f)
            if fm.contentsEqual(atPath: s.path, andPath: d.path) { continue }
            try? fm.removeItem(at: d)
            try? fm.copyItem(at: s, to: d)
        }
        // install scripts (install/*.sh), run by the Configurazione page, and the framework patches they apply
        for sub in ["install", "install/fwpatches"] {
            let si = src.appendingPathComponent(sub), di = toolsDir.appendingPathComponent(sub)
            try? fm.createDirectory(at: di, withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(atPath: si.path)) ?? [] where f.hasSuffix(".sh") || f.hasSuffix(".patch") {
                let s = si.appendingPathComponent(f), d = di.appendingPathComponent(f)
                if fm.contentsEqual(atPath: s.path, andPath: d.path) { continue }
                try? fm.removeItem(at: d)
                try? fm.copyItem(at: s, to: d)
            }
        }
    }

    /// The command that runs one of the install scripts (install/<name>.sh).
    static func installCommand(_ name: String) -> String {
        "RS_WORKSPACE=\(sh(Paths.workspace)) /bin/zsh \(sh(toolsDir.appendingPathComponent("install/\(name).sh")))"
    }

    static var python: String { Paths.exists(Paths.venvPython.path) ? Paths.venvPython.path : "/usr/bin/python3" }

    static func analyzeCommand(_ path: String, binary: String? = nil, deep: Bool, json: URL, md: URL) -> String {
        var c = "\(sh(python)) \(sh(analyzeScript)) \(sh(path)) --framework \(sh(Paths.framework)) --json \(sh(json)) --md \(sh(md))"
        c += " --extract-to \(sh(Paths.workspace.appendingPathComponent("Installer")))"   // setup programs are opened there
        if let binary { c += " --binary \(sh(binary))" }
        if deep { c += " --deep" }
        return c
    }

    /// The `./rs` wrapper written into each project.
    static func wrapper() -> String {
        """
        #!/bin/zsh
        # Recomp Studio: ./rs build | run | test | errors | history | analyze | package | status (from this Sorgente folder)
        PY=\(sh(Paths.venvPython))
        [[ -x "$PY" ]] || PY=python3
        exec "$PY" \(sh(rsScript)) "$@"

        """
    }
}

// MARK: - What the engine writes (decoded from JSON)

struct Analysis: Codable {
    struct Candidate: Codable, Hashable { var path: String; var kind: String; var score: Int; var reason: String }
    struct Factor: Codable, Hashable { var severity: String; var title: String; var detail: String; var impact: Double }
    struct Section: Codable, Hashable { var name: String; var size: Int; var entropy: Double; var code: Bool }
    struct Stats: Codable { var sizeMb: Double?; var functions: Int?; var sections: [Section]? }
    struct DLL: Codable, Hashable { var name: String; var count: Int; var missing: Int; var system: Bool; var bundled: Bool }
    struct Imports: Codable {
        var total: Int; var implemented: Int; var coverage: Double; var knownRuntimeFunctions: Int
        var dlls: [DLL]; var missing: [String]; var delayLoaded: [String]
    }
    struct Deep: Codable { var functionsScanned: Int; var functionsTotal: Int; var instructions: Int; var partial: Bool; var avx: Int; var sse42String: Int; var x87: Int }

    var input: String
    var binary: String?
    var candidates: [Candidate]
    var kind: String
    var kindLabel: String?
    var gameFolder: String?
    var engine: String?
    var graphics: [String]?
    var stats: Stats?
    var imports: Imports?
    var factors: [Factor]
    var score: Int
    var verdict: String
    var verdictDetail: String
    var textLo: String?
    var textHi: String?
    var entryPoints: [String]?
    var deep: Deep?

    static func load(_ url: URL) -> Analysis? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        return try? dec.decode(Analysis.self, from: d)
    }
}

struct ErrorReport: Codable {
    struct Item: Codable, Hashable, Identifiable {
        var severity: String; var category: String; var title: String; var detail: String; var hint: String
        var `where`: String; var raw: [String]; var count: Int; var key: String
        var id: String { key }
    }
    var status: Int
    var time: String
    var note: String
    var errors: [Item]

    static func load(_ url: URL) -> ErrorReport? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ErrorReport.self, from: d)
    }
}

struct RunResult: Codable, Identifiable {
    var time: String
    var seconds: Double
    var status: Int?
    var timedOut: Bool
    var crashed: Bool
    var frameCaptured: Bool
    var outcome: String
    var errors: Int
    var blockers: Int
    var missing: Int
    var fixed: Int?
    var new: Int?
    var id: String { time }
    var good: Bool { !crashed && blockers == 0 }
}

/// The engine's files in a game folder.
struct ProjectState {
    let project: Project
    var root: URL { project.folder }
    var analysis: Analysis? { Analysis.load(root.appendingPathComponent("Report/analisi.json")) }
    var buildErrors: ErrorReport? { ErrorReport.load(root.appendingPathComponent("Errori/build.json")) }
    var testErrors: ErrorReport? { ErrorReport.load(root.appendingPathComponent("Errori/test.json")) }
    var history: [RunResult] {
        let runs = root.appendingPathComponent("Log/test")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: runs.path)) ?? []).sorted()
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        return names.compactMap { n in
            guard let d = try? Data(contentsOf: runs.appendingPathComponent(n).appendingPathComponent("result.json")) else { return nil }
            return try? dec.decode(RunResult.self, from: d)
        }
    }
    /// The errors that matter now: the build's if it failed, else the last test's.
    var currentErrors: (title: String, report: ErrorReport)? {
        if let b = buildErrors, b.status != 0 { return ("Build", b) }
        if let t = testErrors { return ("Ultima prova", t) }
        if let b = buildErrors { return ("Build", b) }
        return nil
    }
}
