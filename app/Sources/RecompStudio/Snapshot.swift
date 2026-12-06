import AppKit

/// Screenshot mode for the README and CI: RS_SNAPSHOT=<dir> RS_SCREENS=setup,newgame,build,…
/// For each screen the app shows it, writes <dir>/<screen>.ready with the window frame
/// (x y w h, top-left origin) and waits for <dir>/<screen>.done before the next one.
@MainActor
enum Snapshot {
    static let dir = ProcessInfo.processInfo.environment["RS_SNAPSHOT"]
    static var active: Bool { dir != nil }
    static let screens = (ProcessInfo.processInfo.environment["RS_SCREENS"] ?? "setup,newgame,build,building,errors,claude,report")
        .split(separator: ",").map(String.init)
    static var screen = screens.first ?? "setup"

    static func run(store: Store, runner: Runner, tools: ToolsModel) {
        guard let dir else { return }
        Task { @MainActor in
            for s in screens {
                screen = s
                await tools.check()
                show(s, store: store, runner: runner)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.contentView != nil }) else { continue }
                if let vis = NSScreen.main?.visibleFrame {
                    let size = NSSize(width: min(1100, vis.width - 20), height: min(760, vis.height - 20))
                    w.setFrame(NSRect(x: vis.midX - size.width / 2, y: vis.midY - size.height / 2, width: size.width, height: size.height), display: true)
                }
                NSApp.activate(ignoringOtherApps: true)
                w.makeKeyAndOrderFront(nil)
                try? await Task.sleep(nanoseconds: 700_000_000)
                let f = w.frame, h = NSScreen.screens.first?.frame.height ?? f.maxY
                let ready = URL(fileURLWithPath: dir).appendingPathComponent("\(s).ready")
                try? "\(Int(f.minX)) \(Int(h - f.maxY)) \(Int(f.width)) \(Int(f.height))\n".write(to: ready, atomically: true, encoding: .utf8)
                let done = URL(fileURLWithPath: dir).appendingPathComponent("\(s).done")
                for _ in 0..<120 where !FileManager.default.fileExists(atPath: done.path) {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            NSApp.terminate(nil)
        }
    }

    private static func show(_ s: String, store: Store, runner: Runner) {
        store.showNewGame = false
        runner.demo(nil)
        let game = store.projects.first.map { SidebarItem.project($0.id) } ?? .setup
        switch s {
        case "setup": store.selection = .setup
        case "newgame":
            store.selection = game
            if let p = store.projects.first { store.draft = Analysis.load(p.folder.appendingPathComponent("Report/analisi.json")) }
            store.showNewGame = true
        case "building":
            store.selection = game; store.tab = .build
            runner.demo((title: "Ricompilazione", stage: "Compilazione del codice tradotto · 412/1180 file", progress: 0.47))
        case "errors": store.selection = game; store.tab = .errors
        case "claude": store.selection = game; store.tab = .claude
        case "report": store.selection = game; store.tab = .report
        case "settings": store.selection = game; store.tab = .settings
        default: store.selection = game; store.tab = .build
        }
    }
}
