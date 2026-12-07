import Foundation
import AppKit

/// Runs shell commands one at a time and streams their output into the console.
@MainActor
final class Runner: ObservableObject {
    struct Line: Identifiable {
        let id: Int
        let text: String
        let kind: Kind
        enum Kind { case out, cmd, ok, err }
    }

    @Published private(set) var lines: [Line] = []
    @Published private(set) var isRunning = false
    @Published private(set) var title = ""
    @Published var lastExit: Int32? = nil
    /// From the engine's "@@progress <fraction> <text>" lines: 0…1, or negative while a step has no count.
    @Published private(set) var progress: Double = -1
    @Published private(set) var stage = ""
    @Published private(set) var startedAt: Date?
    /// From the engine's "@@project <folder>" line (rs.py new).
    @Published var lastProject: String?

    /// Seconds left, from the progress so far (nil until there is enough to go on).
    func remaining(at now: Date) -> TimeInterval? {
        guard let s = startedAt, progress > 0.04, progress < 1 else { return nil }
        let el = now.timeIntervalSince(s)
        return el * (1 - progress) / progress
    }

    private var nextID = 0
    private var process: Process?
    private var cancelled = false
    private let buffer = LineBuffer()
    private var flushTimer: Timer?
    private let maxLines = 30_000

    var text: String { lines.map(\.text).joined(separator: "\n") }

    func clear() { lines.removeAll() }

    /// Screenshot mode only: show a build in progress without running one.
    func demo(_ d: (title: String, stage: String, progress: Double)?) {
        guard let d else { if process == nil { isRunning = false; progress = -1; stage = ""; startedAt = nil }; return }
        isRunning = true; title = d.title; stage = d.stage; progress = d.progress
        startedAt = Date().addingTimeInterval(-372)
        for l in ["[gen] functions: 18342", "[gen] code_0041.c … code_0062.c", "cc -O2 -c gen/code_0410.c", "cc -O2 -c gen/code_0411.c", "cc -O2 -c gen/code_0412.c"] { append(l) }
    }

    func append(_ s: String, _ kind: Line.Kind = .out) {
        for l in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if l.hasPrefix("@@project ") { lastProject = String(l.dropFirst("@@project ".count)); continue }
            if l.hasPrefix("@@progress ") {
                let parts = l.dropFirst("@@progress ".count).split(separator: " ", maxSplits: 1)
                if let f = parts.first.flatMap({ Double($0) }) { progress = f }
                if parts.count > 1 { stage = String(parts[1]) }
                continue
            }
            lines.append(Line(id: nextID, text: String(l), kind: kind)); nextID += 1
        }
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
    }

    /// The environment every command gets: Homebrew on PATH, the project's Python.
    static func baseEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", Paths.venv.appendingPathComponent("bin").path]
        env["PATH"] = (extra + [(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")]).joined(separator: ":")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["TERM"] = "dumb"
        env["CLICOLOR"] = "0"
        return env
    }

    /// Run one command (zsh -c). Returns the exit status (-1 if it could not start, -2 if stopped).
    @discardableResult
    func run(_ command: String, in dir: URL? = nil, env: [String: String] = [:], title: String? = nil) async -> Int32 {
        guard !isRunning else { append("Un altro comando è già in esecuzione.", .err); return -1 }
        isRunning = true
        cancelled = false
        self.title = title ?? command
        progress = -1; stage = self.title; startedAt = Date()
        defer { isRunning = false; self.title = ""; startedAt = nil }
        return await launch(command, dir: dir, env: env)
    }

    /// Run several commands in order; stops at the first failure, or with `keepGoing` runs all of them, skipping only
    /// a step whose `deps` (ids of earlier steps) failed. Returns the ids of the steps that failed or were skipped.
    struct Step {
        let title: String; let command: String; var dir: URL? = nil; var env: [String: String] = [:]
        var id = ""; var deps: [String] = []
    }
    @discardableResult
    func runSteps(_ steps: [Step], keepGoing: Bool = false, onStep: ((Int, Int32?) -> Void)? = nil) async -> [String] {
        guard !isRunning else { append("Un altro comando è già in esecuzione.", .err); return steps.map(\.id) }
        isRunning = true
        cancelled = false
        defer { isRunning = false; title = "" }
        startedAt = Date()
        defer { startedAt = nil }
        var failed: [String] = []
        for (i, s) in steps.enumerated() {
            title = s.title
            stage = s.title
            progress = Double(i) / Double(max(steps.count, 1))
            if cancelled { failed.append(s.id); continue }
            if let d = s.deps.first(where: { failed.contains($0) }), let dt = steps.first(where: { $0.id == d })?.title {
                append("⏭ \(s.title): saltato, serve prima «\(dt)»", .err)
                failed.append(s.id); continue
            }
            onStep?(i, nil)
            append("▶︎ \(s.title)", .ok)
            let status = await launch(s.command, dir: s.dir, env: s.env)
            onStep?(i, status)
            if status != 0 {
                failed.append(s.id)
                append("✗ \(s.title): non riuscito (codice \(status))", .err)
                if !keepGoing { return failed }
            }
        }
        if keepGoing && steps.count > 1 {
            let bad = steps.filter { failed.contains($0.id) }.map(\.title)
            append(bad.isEmpty ? "✓ Installazione completata" : "Installazione: non riusciti \(bad.joined(separator: ", "))", bad.isEmpty ? .ok : .err)
        }
        return failed
    }

    private func launch(_ command: String, dir: URL?, env: [String: String]) async -> Int32 {
        append("$ " + command, .cmd)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", command]
        if let dir { p.currentDirectoryURL = dir }
        var e = Runner.baseEnvironment()
        for (k, v) in env { e[k] = v }
        p.environment = e
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let buf = buffer
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { buf.add(d) }
        }
        startFlushing()
        let status: Int32 = await withCheckedContinuation { cont in
            p.terminationHandler = { proc in cont.resume(returning: proc.terminationStatus) }
            do { try p.run(); self.process = p }
            catch {
                p.terminationHandler = nil
                buf.add(Data("Impossibile avviare: \(error.localizedDescription)\n".utf8))
                cont.resume(returning: -1)
            }
        }
        // drain what is left in the pipe
        pipe.fileHandleForReading.readabilityHandler = nil
        let rest = (try? pipe.fileHandleForReading.readToEnd()) ?? nil
        if let rest, !rest.isEmpty { buffer.add(rest) }
        flush()
        stopFlushing()
        process = nil
        let result: Int32 = cancelled ? -2 : status
        lastExit = result
        if result == 0 { append("✓ Completato", .ok) }
        else if result == -2 { append("■ Interrotto", .err) }
        else { append("✗ Terminato con codice \(result)", .err) }
        return result
    }

    func stop() {
        guard let p = process, p.isRunning else { return }
        cancelled = true
        Runner.killTree(p.processIdentifier)
    }

    /// SIGTERM a process and all of its descendants (make → clang …).
    nonisolated static func killTree(_ pid: Int32) {
        let pg = Process()
        pg.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pg.arguments = ["-P", String(pid)]
        let out = Pipe()
        pg.standardOutput = out
        try? pg.run()
        pg.waitUntilExit()
        let children = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for c in children.split(separator: "\n").compactMap({ Int32($0) }) { killTree(c) }
        kill(pid, SIGTERM)
    }

    private func startFlushing() {
        flushTimer?.invalidate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.flush() }
        }
    }
    private func stopFlushing() { flushTimer?.invalidate(); flushTimer = nil }

    private func flush() {
        let s = buffer.take()
        guard !s.isEmpty else { return }
        var t = s
        if t.hasSuffix("\n") { t.removeLast() }
        append(t, .out)
    }

    // MARK: - Things that need a real terminal (sudo, interactive installers)

    /// Open Terminal.app with a script (for installers that ask for a password).
    static func openInTerminal(_ script: String, name: String = "recompstudio") {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(6)).command")
        let body = "#!/bin/zsh\n\(script)\necho\necho 'Fatto. Puoi chiudere questa finestra e premere \"Ricontrolla\" in Recomp Studio.'\n"
        try? body.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    /// Run a command synchronously and capture its output (for quick checks).
    nonisolated static func capture(_ command: String) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", command]
        p.environment = baseEnvironmentNonisolated()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    nonisolated static func baseEnvironmentNonisolated() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
        env["PATH"] = (extra + [(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")]).joined(separator: ":")
        return env
    }
}

/// Thread-safe byte buffer filled by the pipe's reader, emptied by the main thread.
final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func add(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    func take() -> String {
        lock.lock(); defer { lock.unlock() }
        // keep an incomplete UTF-8 tail for next time
        guard !data.isEmpty else { return "" }
        if let s = String(data: data, encoding: .utf8) { data.removeAll(); return s }
        var cut = data.count
        while cut > 0, cut > data.count - 4 {
            cut -= 1
            if let s = String(data: data.prefix(cut), encoding: .utf8) { data.removeFirst(cut); return s }
        }
        let s = String(decoding: data, as: UTF8.self); data.removeAll(); return s
    }
}
