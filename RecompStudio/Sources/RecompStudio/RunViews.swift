import SwiftUI

// MARK: - Run

struct RunTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    @AppStorage("runOptions") private var stored = ""
    @State private var opts: Set<String> = []
    @State private var customEnv = ""
    @State private var gameArgs = ""

    struct Option: Identifiable { let id: String; let label: String; let env: String }

    private var options: [Option] {
        let pre = project.envPrefix
        switch project.target {
        case .win64:
            var o = [
                Option(id: "fps", label: "Mostra FPS nel log", env: "RT_FPS=1"),
                Option(id: "strict", label: "Fermati alla prima funzione Windows mancante", env: "RT_STRICT=1"),
                Option(id: "watchdog", label: "Watchdog: stato dei thread ogni 10 s (blocchi)", env: "RT_WATCHDOG=10"),
                Option(id: "offline", label: "Forza Steam offline", env: "\(pre)_STEAM_OFFLINE=1"),
                Option(id: "native", label: "Disattiva le sostituzioni native (RT_NATIVE_OFF)", env: "RT_NATIVE_OFF=all"),
            ]
            if project.openGL { o.append(Option(id: "glcheck", label: "Controlla errori OpenGL", env: "RT_GL_CHECK=1")) }
            return o
        case .mac32:
            return [
                Option(id: "hud", label: "Overlay prestazioni (F12)", env: "RT32_HUD=1"),
                Option(id: "strict", label: "Fermati alla prima funzione mancante", env: "RT32_STRICT=1"),
                Option(id: "files", label: "Traccia accessi ai file", env: "RT32_TRACE_FILES=1"),
                Option(id: "gl", label: "Traccia chiamate OpenGL", env: "RT32_TRACE_GL=1"),
                Option(id: "pace", label: "Frame pacing dal display (VRR)", env: "RT32_PACE=display"),
            ]
        }
    }

    private var binary: URL {
        project.target == .win64 ? project.builtApp.appendingPathComponent("Contents/MacOS/\(project.appName)")
                                 : project.buildDir.appendingPathComponent(project.appName)
    }

    var body: some View {
        Form {
            Section("Avvio") {
                LabeledContent("Cartella del gioco") {
                    Text(project.target == .win64 ? project.gameFolder : project.macResources).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                }
                HStack {
                    Button { launch() } label: { Label("Avvia con console", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(runner.isRunning || !Paths.exists(binary.path))
                    Button("Apri come app") { NSWorkspace.shared.open(project.builtApp) }
                        .disabled(!project.isBuilt)
                    Spacer()
                    if !Paths.exists(binary.path) { Text("Compila prima il gioco").foregroundStyle(.secondary) }
                }
                Text("«Avvia con console» mostra qui sotto tutto ciò che il gioco scrive; per fermarlo usa Interrompi nella barra.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Diagnostica all'avvio") {
                ForEach(options) { o in
                    Toggle(isOn: Binding(get: { opts.contains(o.id) }, set: { on in
                        if on { opts.insert(o.id) } else { opts.remove(o.id) }
                        stored = opts.sorted().joined(separator: ",")
                    })) {
                        VStack(alignment: .leading) {
                            Text(o.label)
                            Text(o.env).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Avanzate") {
                TextField("Variabili extra (NOME=valore, separate da spazi)", text: $customEnv)
                TextField("Argomenti per il gioco", text: $gameArgs)
            }
        }
        .formStyle(.grouped)
        .onAppear { opts = Set(stored.split(separator: ",").map(String.init)) }
    }

    private func launch() {
        var env: [String: String] = [:]
        for o in options where opts.contains(o.id) {
            let kv = o.env.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { env[kv[0]] = kv[1] }
        }
        for item in customEnv.split(separator: " ") {
            let kv = item.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { env[kv[0]] = kv[1] }
        }
        let cmd: String
        switch project.target {
        case .win64:
            env["\(project.envPrefix)_GAME_DIR"] = project.gameFolder
            let exe = URL(fileURLWithPath: project.gameFolder).appendingPathComponent(project.exe)
            cmd = "\(sh(binary)) \(sh(exe)) \(sh(project.gameFolder)) \(gameArgs)"
        case .mac32:
            cmd = "\(sh(binary)) orig.bin \(sh(project.macResources)) \(gameArgs)"
        }
        Task { await runner.run(cmd, in: project.folder, env: env, title: "\(project.name) in esecuzione") }
    }
}

// MARK: - Diagnostics

struct DiagnosticsTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    @State private var missing: [(name: String, count: Int)] = []
    @State private var objc: [(name: String, count: Int)] = []
    @State private var scanned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Funzioni mancanti").font(.headline)
                    Text("Cercate nella console e in \(project.logFile.path)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Analizza") { scan() }
                Button("Apri log") { NSWorkspace.shared.open(project.logFile) }
                    .disabled(!Paths.exists(project.logFile.path))
                Button("Copia elenco") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString((missing + objc).map { "\($0.name)\t\($0.count)" }.joined(separator: "\n"), forType: .string)
                }.disabled(missing.isEmpty && objc.isEmpty)
            }
            if !scanned {
                ContentUnavailableView("Avvia il gioco, poi premi Analizza", systemImage: "stethoscope",
                                       description: Text("Le chiamate a funzioni del sistema originale non ancora implementate nel runtime vengono raccolte qui."))
            } else if missing.isEmpty && objc.isEmpty {
                ContentUnavailableView("Nessuna funzione mancante trovata", systemImage: "checkmark.circle")
            } else {
                List {
                    if !missing.isEmpty {
                        Section("Import non implementati (\(missing.count))") {
                            ForEach(missing, id: \.name) { m in row(m) }
                        }
                    }
                    if !objc.isEmpty {
                        Section("Metodi Cocoa non implementati (\(objc.count))") {
                            ForEach(objc, id: \.name) { m in row(m) }
                        }
                    }
                }
                Text(project.target == .win64
                     ? "Ogni funzione va implementata nel runtime (Recomp-Framework/runtime). Spesso basta per far avanzare il gioco: condividi l'elenco con la community del framework."
                     : "Implementale in mac32/runtime oppure sostituisci la funzione del motore con un H_<nome> in hle.txt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .onAppear { if !scanned { scan() } }
    }

    private func row(_ m: (name: String, count: Int)) -> some View {
        HStack {
            Text(m.name).font(.body.monospaced()).textSelection(.enabled)
            Spacer()
            Text("×\(m.count)").foregroundStyle(.secondary)
        }
    }

    private func scan() {
        var text = runner.text
        if let log = try? String(contentsOf: project.logFile, encoding: .utf8) { text += "\n" + log }
        var imp: [String: Int] = [:], oc: [String: Int] = [:]
        let reImport = try! NSRegularExpression(pattern: "unimplemented import (\\S+)")
        let reObjc = try! NSRegularExpression(pattern: "\\[objc\\] unimplemented ([+-]\\[[^\\]]+\\])")
        let ns = text as NSString
        for m in reImport.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            imp[ns.substring(with: m.range(at: 1)), default: 0] += 1
        }
        for m in reObjc.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            oc[ns.substring(with: m.range(at: 1)), default: 0] += 1
        }
        missing = imp.map { ($0.key, $0.value) }.sorted { $0.count > $1.count }
        objc = oc.map { ($0.key, $0.value) }.sorted { $0.count > $1.count }
        scanned = true
    }
}

// MARK: - Symbols (mac32)

struct SymbolsTab: View {
    let project: Project
    @State private var symbols: [String] = []
    @State private var filter = ""
    @State private var loading = false

    private var shown: [String] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        let list = f.isEmpty ? symbols : symbols.filter { $0.localizedCaseInsensitiveContains(f) }
        return Array(list.prefix(3000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Le funzioni dell'eseguibile originale. Cerca i punti d'ingresso del motore (es. «Init», «Frame», «Update», «Main») da chiamare negli hook di game32.c con guest_func(\"_Nome\").")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Filtra (es. Engine, Init, Frame, Render)", text: $filter).textFieldStyle(.roundedBorder)
                Text("\(shown.count) / \(symbols.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            List(shown, id: \.self) { s in
                Text(s).font(.body.monospaced()).textSelection(.enabled)
                    .contextMenu {
                        if let name = s.split(separator: " ").last {
                            Button("Copia guest_func(\"\(name)\")") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("guest_func(\"\(name)\")", forType: .string)
                            }
                        }
                    }
            }
        }
        .padding(24)
        .task { await load() }
    }

    private func load() async {
        guard symbols.isEmpty else { return }
        loading = true
        let bin = project.folder.appendingPathComponent("orig.bin").path
        let out = await Task.detached { Runner.capture("nm -n -arch i386 \(sh(bin)) 2>/dev/null | grep -E ' [Tt] '").output }.value
        symbols = out.split(separator: "\n").map(String.init)
        loading = false
    }
}
