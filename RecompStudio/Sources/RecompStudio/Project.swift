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

    /// Fill names from the display name and the picked executable.
    mutating func derive(from exeURL: URL, kind: BinaryKind) {
        let disc = GameDiscovery.discover(exeURL)
        sourcePath = exeURL.path
        let base = exeURL.deletingPathExtension().lastPathComponent
        switch kind {
        case .mac32(let lo, let hi, _):
            target = .mac32
            textLo = String(lo, radix: 16); textHi = String(hi, radix: 16)
            exeName = exeURL.lastPathComponent
            appBundle = disc.appBundle?.path ?? ""
            gameFolder = disc.appBundle?.deletingLastPathComponent().path ?? exeURL.deletingLastPathComponent().path
            prefsDomain = disc.bundleID ?? "com.example.\(identifier(from: base))"
            iconPath = disc.iconPath ?? ""
            if let n = disc.bundleName { name = n } else { name = base }
        default:
            target = .win64
            exe = exeURL.lastPathComponent
            gameFolder = exeURL.deletingLastPathComponent().path   // the runtime looks for <game folder>/<exe>
            name = disc.steamFolder ?? base
        }
        steamFolder = disc.steamFolder ?? ""
        steamAppID = disc.steamAppID ?? 0
        rederiveNames()
    }

    mutating func rederiveNames() {
        appName = identifier(from: name)
        let lower = appName.lowercased()
        bundleID = "com.recompstudio.\(lower)"
        dataName = "\(lower)-recomp"
        logName = "\(appName)-recomp"
        envPrefix = String(appName.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(12))
        if steamFolder.isEmpty && target == .win64 { steamFolder = URL(fileURLWithPath: gameFolder).lastPathComponent }
        winDir = "C:\\Games\\\(steamFolder.isEmpty ? appName : steamFolder)"
        relaunchPrefix = String((exe as NSString).deletingPathExtension.prefix(while: { $0.isLetter || $0.isNumber }))
        if target == .mac32 && prefsDomain.isEmpty { prefsDomain = "com.example.\(appName)" }
    }
}

// MARK: - Files written into a project

enum Generator {
    static let begin = "// >>> Recomp Studio: settings (regenerated by the app; edit them there)"
    static let end   = "// <<< Recomp Studio"

    static func cstr(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    static func cstrOrNull(_ s: String) -> String { s.isEmpty ? "NULL" : cstr(s) }

    static func makefile(_ p: Project) -> String {
        let fw = Paths.framework.path
        switch p.target {
        case .win64:
            return """
            # Generated by Recomp Studio. Targets: make kosmickrisp (once), make gen, make app, make fuzz
            FW          = \(fw)
            GAME_EXE    = orig.exe
            APP_NAME    = \(p.appName)
            APP_DISPLAY = \(p.name)
            BUNDLE_ID   = \(p.bundleID)
            GAME_SRC    = game.c
            NATIVE      = native.txt
            PATCHES     = patches.txt
            \(p.openGL ? "APP_FLAGS   = --no-vulkan\n" : "")include $(FW)/recomp.mk

            """
        case .mac32:
            return """
            # Generated by Recomp Studio. Targets: make gen, make app, make bundle
            FW          = \(fw)
            GAME_BIN    = orig.bin
            TEXT_LO     = \(p.textLo)
            TEXT_HI     = \(p.textHi)
            HLE         = hle.txt
            APP_NAME    = \(p.appName)
            BUNDLE_NAME = \(p.appName)
            BUNDLE_ID   = \(p.bundleID)
            GAME_SRC    = game32.c
            \(p.iconPath.isEmpty ? "" : "GAME_ICON   = \(p.iconPath)\n")include $(FW)/mac32/mac32.mk

            """
        }
    }

    static func settingsBlock(_ p: Project) -> String {
        switch p.target {
        case .win64:
            var flags = ""
            if p.windowsEnv { flags += "    .windows_env = 1,\n" }
            if p.win32Cursors { flags += "    .win32_cursors = 1,\n" }
            if p.rawMouseHID { flags += "    .raw_mouse_hid = 1,\n" }
            if p.virtualCursor { flags += "    .virtual_cursor = 1,\n" }
            if p.steamOfflineLoggedOff { flags += "    .steam_offline_logged_off = 1,\n" }
            if p.offlineNoHttp { flags += "    .offline_no_http = 1,\n" }
            if p.steamRemoteStorage { flags += "    .steam_remote_storage = 1,\n" }
            return """
            \(begin)
            const RtGame rt_game = {
                .name = \(cstr(p.name)),
                .exe = \(cstr(p.exe)),
                .win_dir = \(cstr(p.winDir)),
                .data_name = \(cstr(p.dataName)),
                .log_name = \(cstr(p.logName)),
                .env_prefix = \(cstr(p.envPrefix)),
                .steam_folder = \(cstr(p.steamFolder.isEmpty ? p.appName : p.steamFolder)),
                .steam_app_id = \(p.steamAppID),
                .relaunch_prefix = \(cstrOrNull(p.relaunchPrefix)),
                .extra_args = NULL,
                .cloud_save_dir = NULL,
                .cloud_prefix = NULL,
                .computer_name = \(cstr(p.computerName)),
                .pick_folder_msg = NULL,
            \(flags)};
            \(end)
            """
        case .mac32:
            var flags = ""
            if p.metalfx { flags += "    .metalfx = 1,\n" }
            if p.glFastBuffers { flags += "    .gl_fast_buffers = 1,\n" }
            return """
            \(begin)
            const Rt32Game rt32_game = {
                .name = \(cstr(p.name)),
                .app_bundle = \(cstr(URL(fileURLWithPath: p.appBundle.isEmpty ? "\(p.appName).app" : p.appBundle).lastPathComponent)),
                .exe_name = \(cstr(p.exeName)),
                .steam_folder = \(cstr(p.steamFolder.isEmpty ? p.appName : p.steamFolder)),
                .prefs_domain = \(cstr(p.prefsDomain)),
                .support_dir = \(cstr(p.dataName)),
                .log_name = \(cstr(p.logName)),
                .width = \(p.width), .height = \(p.height),
            \(flags)};
            \(end)
            """
        }
    }

    static func newSource(_ p: Project) -> String {
        switch p.target {
        case .win64:
            return """
            // Game settings for Recomp-Framework (see runtime/game.h). The block below is managed by Recomp Studio;
            // add game-specific native code after it.
            #include "game.h"

            \(settingsBlock(p))

            """
        case .mac32:
            return """
            // A 32-bit Mac game on Recomp-Framework (mac32): settings and the hooks the host calls (runtime/game32.h).
            // The hooks usually call the engine's own C entry points (the ones the original app's Cocoa code called),
            // found by name with guest_func("_Symbol") and called with guest_call(c, addr, nargs, args).
            // Tip: the "Simboli" tab in Recomp Studio lists the functions of the executable.
            #include "game32.h"
            #include "tables.h"

            \(settingsBlock(p))

            static uint32_t call0(CPU *c, const char *sym) { return guest_call(c, guest_func(sym), 0, NULL); }

            // TODO: replace _Engine_Start / _Engine_Frame with the engine's real entry points.
            int game32_start(CPU *c) { return (call0(c, "_Engine_Start") & 0xFF) != 0; }
            void game32_window_size(CPU *c, float *w, float *h) { *w = \(p.width); *h = \(p.height); }
            int game32_windowed(CPU *c) { return 1; }
            void game32_frame(CPU *c) { call0(c, "_Engine_Frame"); }
            int game32_quit_requested(CPU *c) { return 0; }
            void game32_mouse_move(CPU *c, float x, float y) {}
            void game32_mouse_button(CPU *c, int button, int down, int clicks) {}
            void game32_wheel(CPU *c, int delta) {}
            void game32_key(CPU *c, int down, uint32_t ch, uint32_t mods) {}
            void game32_modifier(CPU *c, int which, int down) {}

            // Engine functions replaced natively are listed in hle.txt and defined here as H_<name>(CPU *c).

            """
        }
    }

    /// Replace only the managed block of an existing source file (keeps the user's own code).
    static func updateSource(_ existing: String, _ p: Project) -> String {
        guard let r1 = existing.range(of: begin), let r2 = existing.range(of: end, range: r1.upperBound..<existing.endIndex) else {
            return existing
        }
        return existing.replacingCharacters(in: r1.lowerBound..<r2.upperBound, with: settingsBlock(p))
    }
}
