import SwiftUI

/// Fix, rebuild, test: run the loop by hand, see the history and what changed.
struct TestTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let refresh: Int
    @AppStorage("testSeconds") private var seconds = 45
    @AppStorage("testOptions") private var stored = ""
    @State private var projectChanges = ""
    @State private var frameworkChanges = ""

    struct Option: Identifiable { let id: String; let label: String; let env: String }

    private var options: [Option] {
        switch project.target {
        case .win64:
            var o = [Option(id: "fps", label: "FPS nel log", env: "RT_FPS=1"),
                     Option(id: "strict", label: "Fermati alla prima funzione mancante", env: "RT_STRICT=1"),
                     Option(id: "watchdog", label: "Watchdog thread (blocchi)", env: "RT_WATCHDOG=10"),
                     Option(id: "offline", label: "Steam offline", env: "\(project.envPrefix)_STEAM_OFFLINE=1"),
                     Option(id: "native", label: "Senza sostituzioni native", env: "RT_NATIVE_OFF=all")]
            if project.openGL { o.append(Option(id: "glcheck", label: "Errori OpenGL", env: "RT_GL_CHECK=1")) }
            return o
        case .mac32:
            return [Option(id: "hud", label: "Overlay prestazioni", env: "RT32_HUD=1"),
                    Option(id: "strict", label: "Fermati alla prima funzione mancante", env: "RT32_STRICT=1"),
                    Option(id: "files", label: "Traccia file", env: "RT32_TRACE_FILES=1"),
                    Option(id: "gl", label: "Traccia OpenGL", env: "RT32_TRACE_GL=1")]
        }
    }
    private var selected: Set<String> { Set(stored.split(separator: ",").map(String.init)) }
    private var envArgs: String { options.filter { selected.contains($0.id) }.map { sh($0.env) }.joined(separator: " ") }

    var body: some View {
        let history = ProjectState(project: project).history
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button { run("./rs test --seconds \(seconds) \(envArgs)") } label: {
                        Label("Ricompila e testa", systemImage: "arrow.triangle.2.circlepath").padding(.horizontal, 6)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(runner.isRunning)
                    Button("Solo test") { run("./rs run --seconds \(seconds) \(envArgs)") }.controlSize(.large)
                        .disabled(runner.isRunning || !project.isBuilt)
                    Stepper("Durata: \(seconds) s", value: $seconds, in: 10...600, step: 15).frame(width: 170)
                    Spacer()
                    Button("Gioca") { NSWorkspace.shared.open(project.builtApp) }.disabled(!project.isBuilt)
                    Button("Avvia con console") { run("./rs run --seconds 7200 \(envArgs)") }.disabled(runner.isRunning || !project.isBuilt)
                        .help("Il gioco resta aperto finché non lo chiudi (o premi Interrompi); l'output va in console e negli errori")
                }
                Text("Il test avvia il gioco per la durata scelta, cattura il frame 300 se il gioco arriva a disegnare, raccoglie log ed errori e li confronta con il test precedente. È lo stesso comando che usa Claude Code (./rs test).")
                    .font(.caption).foregroundStyle(.secondary)
                GroupBox("Opzioni di diagnostica") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), alignment: .leading)], alignment: .leading) {
                        ForEach(options) { o in
                            Toggle(isOn: Binding(get: { selected.contains(o.id) }, set: { on in
                                var s = selected
                                if on { s.insert(o.id) } else { s.remove(o.id) }
                                stored = s.sorted().joined(separator: ",")
                            })) { Text(o.label).help(o.env) }.toggleStyle(.checkbox)
                        }
                    }.padding(6)
                }
                GroupBox("Storico dei test") {
                    if history.isEmpty {
                        Text("Nessun test ancora.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(history.reversed()) { r in
                                HStack(spacing: 10) {
                                    Image(systemName: r.good ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(r.good ? .green : .red)
                                    Text(prettyTime(r.time)).font(.caption.monospacedDigit()).frame(width: 110, alignment: .leading)
                                    Text(r.outcome).lineLimit(1)
                                    Spacer()
                                    if r.frameCaptured { Label("frame", systemImage: "photo").font(.caption).foregroundStyle(.green) }
                                    Text("\(r.blockers) bloccanti · \(r.missing) mancanti").font(.caption).foregroundStyle(.secondary)
                                    if let f = r.fixed, let n = r.new {
                                        Text("+\(f) risolti").font(.caption).foregroundStyle(.green)
                                        Text("\(n) nuovi").font(.caption).foregroundStyle(n > 0 ? .orange : .secondary)
                                    }
                                    Button { NSWorkspace.shared.open(project.folder.appendingPathComponent(".recomp/runs/\(r.time)")) } label: { Image(systemName: "folder") }
                                        .buttonStyle(.plain).help("Log e frame di questo test")
                                }
                                .padding(.vertical, 5).padding(.horizontal, 6)
                                Divider()
                            }
                        }
                    }
                }
                GroupBox("Modifiche") {
                    VStack(alignment: .leading, spacing: 10) {
                        changes(title: "Progetto", text: projectChanges, dir: project.folder)
                        Divider()
                        changes(title: "Recomp-Framework (runtime e traduttore)", text: frameworkChanges, dir: Paths.framework)
                    }.padding(6)
                }
            }.padding(24)
        }
        .task(id: refresh) { await loadChanges() }
    }

    private func changes(title: String, text: String, dir: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Diff") { Task { await runner.run("git --no-pager diff --stat && git --no-pager diff | head -800", in: dir, title: "Diff \(title)") } }
                    .controlSize(.small).disabled(text.isEmpty || runner.isRunning)
                Button("Checkpoint") {
                    Task { await runner.run("git add -A && git -c user.name='Recomp Studio' -c user.email='recompstudio@localhost' commit -qm \(sh("Checkpoint \(Date().formatted(date: .numeric, time: .shortened))")) && git log --oneline -1", in: dir, title: "Checkpoint") }
                }
                .controlSize(.small).disabled(text.isEmpty || runner.isRunning)
                .help("Salva lo stato attuale con git, per poter tornare indietro")
            }
            Text(text.isEmpty ? "Nessuna modifica." : text).font(.caption.monospaced()).foregroundStyle(text.isEmpty ? .secondary : .primary)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadChanges() async {
        let p = project.folder, f = Paths.framework
        let r = await Task.detached { () -> (String, String) in
            (Runner.capture("git -C \(sh(p)) status --short 2>/dev/null | head -40").output,
             Runner.capture("git -C \(sh(f)) status --short 2>/dev/null | head -40").output)
        }.value
        projectChanges = r.0; frameworkChanges = r.1
    }

    private func run(_ cmd: String) { Task { await runner.run(cmd, in: project.folder, title: cmd) } }

    private func prettyTime(_ t: String) -> String {
        // 20261206-091503 → 06/12 09:15:03
        let c = Array(t)
        guard c.count >= 15 else { return t }
        return "\(String(c[6...7]))/\(String(c[4...5])) \(String(c[9...10])):\(String(c[11...12])):\(String(c[13...14]))"
    }
}
