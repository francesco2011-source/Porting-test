import Foundation

/// Where Recomp Studio keeps the framework, the Python environment and the game projects.
enum Paths {
    static let fm = FileManager.default

    static var workspace: URL {
        if let s = UserDefaults.standard.string(forKey: "workspace"), !s.isEmpty {
            return URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
        }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("RecompStudio")
    }
    static var framework: URL { workspace.appendingPathComponent("Recomp-Framework") }
    static var venv: URL { workspace.appendingPathComponent("venv") }
    static var venvPython: URL { venv.appendingPathComponent("bin/python3") }
    static var projects: URL { workspace.appendingPathComponent("Projects") }
    static var logs: URL { fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs") }

    static var frameworkReady: Bool { fm.fileExists(atPath: framework.appendingPathComponent("recomp.mk").path) }
    static var pythonForTools: String { fm.isExecutableFile(atPath: venvPython.path) ? venvPython.path : "python3" }

    static func ensureWorkspace() {
        try? fm.createDirectory(at: projects, withIntermediateDirectories: true)
    }

    static func exists(_ path: String) -> Bool { fm.fileExists(atPath: path) }
}

/// Quote a string for zsh.
func sh(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
func sh(_ u: URL) -> String { sh(u.path) }

/// A folder-friendly identifier from a display name ("Half Life 2" -> "HalfLife2").
func identifier(from name: String) -> String {
    let parts = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    let joined = parts.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    return joined.isEmpty ? "MyGame" : joined
}
