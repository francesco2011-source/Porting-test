import Foundation

enum Target: String, Codable, CaseIterable, Identifiable {
    case win64, mac32
    var id: String { rawValue }
    var label: String { self == .win64 ? "Windows x86-64" : "Mac Intel 32-bit" }
    var icon: String { self == .win64 ? "pc" : "desktopcomputer" }
}

/// Everything Recomp Studio knows about a game project; saved as .recompstudio.json in the project folder.
struct Project: Codable, Identifiable, Hashable {
    var target: Target = .win64
    var name = "My Game"                 // display name
    var appName = "MyGame"               // APP_NAME: the executable / folder name
    var bundleID = "com.example.mygame-recomp"
    var sourcePath = ""                  // the user's original executable
    var gameFolder = ""                  // the folder with the game's data

    // Windows x86-64 (RtGame)
    var exe = ""
    var winDir = "C:\\Games\\MyGame"
    var dataName = "mygame-recomp"
    var logName = "MyGame-recomp"
    var envPrefix = "MYGAME"
    var steamFolder = ""
    var steamAppID: UInt32 = 0
    var relaunchPrefix = ""
    var openGL = false
    var windowsEnv = false
    var win32Cursors = false
    var rawMouseHID = false
    var virtualCursor = false
    var steamOfflineLoggedOff = false
    var offlineNoHttp = false
    var steamRemoteStorage = false
    var computerName = "MAC"

    // Mac 32-bit (Rt32Game)
    var appBundle = ""
    var exeName = ""
    var prefsDomain = ""
    var width = 1024
    var height = 768
    var textLo = "1000"
    var textHi = "2000"
    var iconPath = ""
    var metalfx = false
    var glFastBuffers = false

    var createdAt = Date()
    /// The game's own DLLs, translated with it (written by the engine, rs_project.py).
    var modules: [Module]? = nil
    var extraArgs: String? = nil

    struct Module: Codable, Hashable {
        var name: String; var dll: String; var file: String; var dir: String
        var lib: String?; var rebase: String; var size: Int?; var opts: String?; var cflags: String?
    }

    var id: String { appName }
    /// The game's organised folder: <App>.app, CLAUDE.md, Report/, Errori/, Log/, Claude/, Sorgente/, Framework.
    var folder: URL { Paths.projects.appendingPathComponent(appName) }
    var sourceDir: URL { folder.appendingPathComponent("Sorgente") }
    var buildDir: URL { sourceDir.appendingPathComponent("build") }
    var logFile: URL { Paths.logs.appendingPathComponent(logName + ".log") }
    var builtApp: URL { folder.appendingPathComponent("\(appName).app") }
    var sourceFile: String { target == .win64 ? "game.c" : "game32.c" }
    var needsVulkan: Bool { target == .win64 && !openGL }
    var hasDriver: Bool { Paths.exists(buildDir.appendingPathComponent("kosmickrisp/libvulkan_kosmickrisp.dylib").path) }
    var isTranslated: Bool { Paths.exists(sourceDir.appendingPathComponent("gen/tables.c").path) }
    var isBuilt: Bool { Paths.exists(builtApp.path) }
    var macResources: String {
        appBundle.isEmpty ? gameFolder : URL(fileURLWithPath: appBundle).appendingPathComponent("Contents/Resources").path
    }

    static let metaFile = ".recompstudio.json"

    func save() throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(self).write(to: sourceDir.appendingPathComponent(Project.metaFile))
    }

    /// Load from a game folder (its Sorgente/ holds the settings).
    static func load(_ folder: URL) -> Project? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("Sorgente").appendingPathComponent(metaFile)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(Project.self, from: d)
    }

}

