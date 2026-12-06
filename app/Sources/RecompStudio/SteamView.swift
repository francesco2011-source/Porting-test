import SwiftUI
import UniformTypeIdentifiers

/// NightSight Recomp (NSR): start recompiled apps from the game's own Steam entry (needs NotProton).
struct SteamView: View {
    @EnvironmentObject var runner: Runner
    @EnvironmentObject var store: Store
    @State private var appID = ""
    @State private var appPath = ""
    @State private var passPaths = true
    @State private var exePattern = ""
    @State private var forceExe = ""
    @State private var selected: String = ""

    private var nsr: String { "\(sh(Paths.pythonForTools)) \(sh(Paths.framework.appendingPathComponent("tools/nsr.py")))" }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Steam (NightSight Recomp)").font(.title2.bold())
                    Text("Con NotProton installato, NSR permette di avviare l'app ricompilata dal pulsante Gioca di Steam, con overlay, tempo di gioco e salvataggi nel cloud. Dopo averlo aggiunto, in Steam scegli: Proprietà › Compatibilità › Forza l'uso di uno strumento › NightSight Recomp.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Link("NotProton su GitHub", destination: URL(string: "https://github.com/NotProtonNot/NotProton")!)
                        Spacer()
                        Button("Installa NSR") { Task { await runner.run("\(nsr) install", title: "Installazione NSR") } }
                        Button("Elenca giochi") { Task { await runner.run("\(nsr) list", title: "Giochi NSR") } }
                        Button("Log") { NSWorkspace.shared.open(Paths.logs.appendingPathComponent("nsr_proton.log")) }
                    }
                    .disabled(!Paths.frameworkReady || runner.isRunning)
                }
            }
            Section("Aggiungi un gioco") {
                Picker("Progetto", selection: $selected) {
                    Text("—").tag("")
                    ForEach(store.projects.filter { $0.target == .win64 }) { p in Text(p.name).tag(p.id) }
                }
                .onChange(of: selected) { _, id in
                    guard let p = store.projects.first(where: { $0.id == id }) else { return }
                    appID = p.steamAppID == 0 ? "" : String(p.steamAppID)
                    appPath = Paths.exists("/Applications/\(p.appName).app") ? "/Applications/\(p.appName).app" : p.builtApp.path
                    exePattern = p.exe
                }
                TextField("Steam App ID", text: $appID)
                HStack {
                    TextField("App (.app)", text: $appPath)
                    Button("Scegli…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.application]
                        panel.directoryURL = URL(fileURLWithPath: "/Applications")
                        if panel.runModal() == .OK, let u = panel.url { appPath = u.path }
                    }
                }
                Toggle("Passa eseguibile e cartella del gioco all'app (--pass-paths)", isOn: $passPaths)
                TextField("Eseguibile che Steam avvia (--exe, es. game*.exe)", text: $exePattern)
                TextField("Forza un eseguibile (--force-exe, facoltativo)", text: $forceExe)
                HStack {
                    Text("Le app in /Applications sono più comode per Steam: usa «Copia in Applicazioni» nel progetto.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Aggiungi a NSR") { add() }
                        .buttonStyle(.borderedProminent)
                        .disabled(UInt32(appID) == nil || appPath.isEmpty || runner.isRunning || !Paths.frameworkReady)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        var cmd = "\(nsr) add --appid \(appID) --app \(sh(appPath))"
        if passPaths { cmd += " --pass-paths" }
        if !exePattern.isEmpty { cmd += " --exe \(sh(exePattern))" }
        if !forceExe.isEmpty { cmd += " --force-exe \(sh(forceExe))" }
        Task { await runner.run(cmd, title: "Aggiunta a NSR") }
    }
}
