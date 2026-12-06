import SwiftUI

struct ProjectView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    let project: Project
    @State private var tab = 0
    @State private var refresh = 0     // bumps status after commands

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 10)
            Picker("", selection: $tab) {
                Text("Compila").tag(0)
                Text("Impostazioni").tag(1)
                Text("Avvio").tag(2)
                Text("Diagnostica").tag(3)
                if project.target == .mac32 { Text("Simboli").tag(4) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 24).padding(.bottom, 10)
            Divider()
            Group {
                switch tab {
                case 0: BuildTab(project: project, refresh: $refresh)
                case 1: SettingsTab(project: project)
                case 2: RunTab(project: project)
                case 3: DiagnosticsTab(project: project)
                default: SymbolsTab(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: runner.isRunning) { _, running in if !running { refresh += 1 } }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: project.target.icon).font(.system(size: 30)).foregroundStyle(Color.accentColor)
                .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)))
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.title.bold())
                HStack(spacing: 6) {
                    Text(project.target.label).font(.caption).foregroundStyle(.secondary)
                    let _ = refresh
                    if project.target == .win64 && !project.openGL { StatusBadge(ok: project.hasDriver, text: "Driver Vulkan") }
                    StatusBadge(ok: project.isTranslated, text: "Tradotto")
                    StatusBadge(ok: project.isBuilt, text: "App pronta")
                }
            }
            Spacer()
            Button { NSWorkspace.shared.open(project.folder) } label: { Label("Cartella", systemImage: "folder") }
            Button { openInEditor() } label: { Label("Codice", systemImage: "chevron.left.forwardslash.chevron.right") }
                .help("Apre la cartella del progetto in VS Code, se installato, altrimenti in Xcode")
        }
    }

    private func openInEditor() {
        let ws = NSWorkspace.shared
        for id in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.apple.dt.Xcode"] {
            if let app = ws.urlForApplication(withBundleIdentifier: id) {
                ws.open([project.folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
        ws.open(project.folder.appendingPathComponent(project.sourceFile))
    }
}

// MARK: - Build

struct BuildTab: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    let project: Project
    @Binding var refresh: Int
    @State private var state: [String: StepState] = [:]
    @State private var withFuzz = false

    enum StepState { case running, ok, failed }

    struct BuildStep: Identifiable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let command: String
        var optional = false
        var done: Bool
    }

    private var jobs: Int { max(2, ProcessInfo.processInfo.activeProcessorCount) }
    private var py: String { "PYTHON=\(sh(Paths.pythonForTools))" }

    private var steps: [BuildStep] {
        let _ = refresh
        switch project.target {
        case .win64:
            var s: [BuildStep] = []
            if !project.openGL {
                s.append(.init(id: "kk", title: "Driver Vulkan (KosmicKrisp)",
                               detail: "Scarica Mesa e compila il driver Vulkan per Metal. Si fa una volta: può richiedere 20–60 minuti.",
                               icon: "cpu", command: "make kosmickrisp \(py)", done: project.hasDriver))
            }
            s.append(.init(id: "gen", title: "Traduzione x86-64 → C",
                           detail: "Legge l'eseguibile e scrive una funzione C per ogni funzione del gioco (cartella gen/).",
                           icon: "text.badge.checkmark", command: "make gen \(py)", done: project.isTranslated))
            s.append(.init(id: "app", title: "Compilazione arm64 e app",
                           detail: "Compila il codice tradotto e il runtime, poi crea \(project.appName).app firmata.",
                           icon: "hammer", command: "make -j\(jobs) app \(py)", done: project.isBuilt))
            s.append(.init(id: "fuzz", title: "Verifica delle istruzioni",
                           detail: "Confronta il codice tradotto con quello originale eseguito sotto Rosetta. Facoltativo.",
                           icon: "checkmark.shield", command: "make fuzz \(py)", optional: true, done: false))
            return s
        case .mac32:
            return [
                .init(id: "gen", title: "Traduzione i386 → C",
                      detail: "Traduce la sezione __text (0x\(project.textLo)–0x\(project.textHi)) in C (cartella gen/).",
                      icon: "text.badge.checkmark", command: "make gen \(py)", done: project.isTranslated),
                .init(id: "app", title: "Compilazione arm64",
                      detail: "Compila il codice tradotto, il runtime e game32.c in build/\(project.appName).",
                      icon: "hammer", command: "make -j\(jobs) app \(py)",
                      done: Paths.exists(project.buildDir.appendingPathComponent(project.appName).path)),
                .init(id: "bundle", title: "Pacchetto .app",
                      detail: "Crea \(project.appName).app con l'icona del gioco e la firma ad hoc.",
                      icon: "shippingbox", command: "make bundle \(py)", done: project.isBuilt),
            ]
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { runAll() } label: { Label("Esegui tutto", systemImage: "play.fill").padding(.horizontal, 6) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(runner.isRunning)
                    if project.target == .win64 {
                        Toggle("Includi verifica istruzioni", isOn: $withFuzz).toggleStyle(.checkbox)
                    }
                    Spacer()
                    Button("Pulisci build") { Task { await runner.run("make clean", in: project.folder, title: "Pulizia") } }
                        .disabled(runner.isRunning)
                        .help("Elimina la cartella build/ (anche il driver Vulkan del progetto)")
                }
                if project.target == .mac32 {
                    Label("Prima di compilare, collega in game32.c gli hook del motore del gioco (scheda Simboli per trovarli). Senza, l'app partirà ma non farà nulla.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in stepCard(i + 1, s) }
                if project.isBuilt { readyCard }
            }
            .padding(24)
        }
    }

    private func stepCard(_ n: Int, _ s: BuildStep) -> some View {
        GroupBox {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle().fill(color(for: s).opacity(0.18)).frame(width: 36, height: 36)
                    if state[s.id] == .running { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol(for: s)).foregroundStyle(color(for: s)) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(n). \(s.title)").font(.headline)
                        if s.optional { Text("facoltativo").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(s.detail).font(.callout).foregroundStyle(.secondary)
                    Text(s.command).font(.caption.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button(s.done ? "Ripeti" : "Esegui") { run([s]) }.disabled(runner.isRunning)
                    if s.id == "kk", !s.done, let other = store.projectWithDriver(except: project.id) {
                        Button("Copia da \(other.name)") {
                            let src = other.buildDir.appendingPathComponent("kosmickrisp"), dst = project.buildDir.appendingPathComponent("kosmickrisp")
                            Task { await runner.run("mkdir -p \(sh(project.buildDir)) && rm -rf \(sh(dst)) && ditto \(sh(src)) \(sh(dst))", title: "Copia driver Vulkan") }
                        }
                        .disabled(runner.isRunning)
                        .help("Riusa il driver già compilato per un altro gioco: evita la compilazione lunga")
                    }
                }
            }.padding(6)
        }
    }

    private var readyCard: some View {
        GroupBox {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                VStack(alignment: .leading) {
                    Text("\(project.appName).app è pronta").font(.headline)
                    Text(project.builtApp.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button("Mostra") { NSWorkspace.shared.activateFileViewerSelecting([project.builtApp]) }
                Button("Copia in Applicazioni") {
                    let dst = "/Applications/\(project.builtApp.lastPathComponent)"
                    Task { await runner.run("rm -rf \(sh(dst)) && ditto \(sh(project.builtApp)) \(sh(dst)) && echo 'Copiata in \(dst)'", title: "Copia in Applicazioni") }
                }.disabled(runner.isRunning)
                Button("Apri") { NSWorkspace.shared.open(project.builtApp) }.buttonStyle(.borderedProminent)
            }.padding(6)
        }
    }

    private func symbol(for s: BuildStep) -> String {
        switch state[s.id] {
        case .failed?: return "xmark"
        case .ok?: return "checkmark"
        default: return s.done ? "checkmark" : s.icon
        }
    }
    private func color(for s: BuildStep) -> Color {
        switch state[s.id] {
        case .failed?: return .red
        case .ok?: return .green
        default: return s.done ? .green : .accentColor
        }
    }

    private func runAll() {
        var list: [BuildStep] = []
        for s in steps {
            if s.id == "kk" && s.done { continue }
            if s.id == "fuzz" && !withFuzz { continue }
            list.append(s)
        }
        // the Vulkan driver of another project saves a long build
        if let kk = list.first(where: { $0.id == "kk" }), let other = store.projectWithDriver(except: project.id) {
            let src = other.buildDir.appendingPathComponent("kosmickrisp"), dst = project.buildDir.appendingPathComponent("kosmickrisp")
            list[list.firstIndex(where: { $0.id == kk.id })!] = BuildStep(id: "kk", title: "Driver Vulkan (copiato da \(other.name))", detail: "", icon: "cpu",
                command: "mkdir -p \(sh(project.buildDir)) && ditto \(sh(src)) \(sh(dst))", done: false)
        }
        run(list)
    }

    private func run(_ list: [BuildStep]) {
        for s in list { state[s.id] = nil }
        let rsteps = list.map { Runner.Step(title: $0.title, command: $0.command, dir: project.folder) }
        Task {
            await runner.runSteps(rsteps) { i, status in
                let id = list[i].id
                if let status { state[id] = status == 0 ? .ok : .failed } else { state[id] = .running }
            }
            refresh += 1
        }
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @EnvironmentObject var store: Store
    @State private var p: Project
    @State private var saved = false

    init(project: Project) { _p = State(initialValue: project) }

    var body: some View {
        Form {
            Section("Generale") {
                TextField("Nome mostrato", text: $p.name)
                LabeledContent("Nome app (APP_NAME)", value: p.appName)
                TextField("Bundle ID", text: $p.bundleID)
                LabeledContent("Eseguibile originale") { Text(p.sourcePath).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
                HStack {
                    TextField("Cartella del gioco", text: $p.gameFolder)
                    Button("Scegli…") { if let u = pickFolder() { p.gameFolder = u.path } }
                }
            }
            if p.target == .win64 {
                Section("Gioco Windows (RtGame)") {
                    TextField("Eseguibile (.exe)", text: $p.exe)
                    TextField("Cartella Windows simulata", text: $p.winDir)
                    TextField("Cartella dati (Application Support)", text: $p.dataName)
                    TextField("Nome log (~/Library/Logs)", text: $p.logName)
                    TextField("Prefisso variabili d'ambiente", text: $p.envPrefix)
                    TextField("Prefisso rilancio (relaunch_prefix)", text: $p.relaunchPrefix)
                    TextField("Nome computer", text: $p.computerName)
                }
                Section("Steam") {
                    TextField("Cartella in steamapps/common", text: $p.steamFolder)
                    TextField("Steam App ID (0 = niente Steam)", value: $p.steamAppID, format: .number.grouping(.never))
                    Toggle("Steam offline: risulta disconnesso", isOn: $p.steamOfflineLoggedOff)
                    Toggle("Steam offline: nessuna richiesta web (WinHTTP)", isOn: $p.offlineNoHttp)
                    Toggle("Salvataggi via ISteamRemoteStorage", isOn: $p.steamRemoteStorage)
                }
                Section("Grafica e input") {
                    Toggle("Il gioco usa OpenGL (nessun driver Vulkan nell'app)", isOn: $p.openGL)
                    Toggle("Ambiente Windows (LOCALAPPDATA, APPDATA, TEMP…)", isOn: $p.windowsEnv)
                    Toggle("Cursori Windows (SetCursor, WM_SETCURSOR)", isOn: $p.win32Cursors)
                    Toggle("Mouse grezzo HID (senza accelerazione)", isOn: $p.rawMouseHID)
                    Toggle("Cursore virtuale (giochi che ricentrano il mouse)", isOn: $p.virtualCursor)
                }
            } else {
                Section("Gioco Mac 32-bit (Rt32Game)") {
                    TextField("App originale", text: $p.appBundle)
                    TextField("Nome eseguibile", text: $p.exeName)
                    TextField("Dominio preferenze", text: $p.prefsDomain)
                    TextField("Cartella supporto", text: $p.dataName)
                    TextField("Nome log", text: $p.logName)
                    TextField("Cartella Steam", text: $p.steamFolder)
                    HStack {
                        TextField("Larghezza", value: $p.width, format: .number.grouping(.never))
                        TextField("Altezza", value: $p.height, format: .number.grouping(.never))
                    }
                    HStack {
                        TextField("TEXT_LO (hex)", text: $p.textLo)
                        TextField("TEXT_HI (hex)", text: $p.textHi)
                    }
                    TextField("Icona (.icns)", text: $p.iconPath)
                    Toggle("MetalFX (upscaling, F9)", isOn: $p.metalfx)
                    Toggle("Buffer GL veloci", isOn: $p.glFastBuffers)
                }
            }
            Section {
                HStack {
                    Text("Salvando si riscrivono il Makefile e il blocco delle impostazioni in \(p.sourceFile); il resto del codice resta com'è. Poi ricompila l'app.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if saved { Label("Salvato", systemImage: "checkmark").foregroundStyle(.green) }
                    Button("Salva") {
                        store.regenerate(p)
                        saved = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { saved = false }
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
