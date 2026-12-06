import SwiftUI

/// A game project, organised as the pipeline: report → build → errors → Claude Code → fix & test.
struct ProjectView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    let project: Project
    @State private var tab: Tab = .build
    @State private var refresh = 0     // bumps after each command, to re-read the files on disk

    enum Tab: String, CaseIterable, Identifiable {
        case report = "Report", build = "Build", errors = "Errori", claude = "Claude Code", test = "Fix & test", settings = "Impostazioni", symbols = "Simboli"
        var id: String { rawValue }
    }

    private var tabs: [Tab] { Tab.allCases.filter { $0 != .symbols || project.target == .mac32 } }

    var body: some View {
        let state = ProjectState(project: project)
        let _ = refresh
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 10)
            PipelineBar(state: state, tab: $tab).padding(.horizontal, 24).padding(.bottom, 10)
            Picker("", selection: $tab) {
                ForEach(tabs) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 24).padding(.bottom, 10)
            Divider()
            Group {
                switch tab {
                case .report: ReportTab(project: project, refresh: refresh)
                case .build: BuildTab(project: project, refresh: $refresh, tab: $tab)
                case .errors: ErrorsTab(project: project, refresh: refresh)
                case .claude: ClaudeTab(project: project, refresh: refresh)
                case .test: TestTab(project: project, refresh: refresh)
                case .settings: SettingsTab(project: project)
                case .symbols: SymbolsTab(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: runner.isRunning) { _, running in if !running { refresh += 1 } }
        .onAppear {
            store.ensureEngine(project)
            if !project.isBuilt && state.analysis != nil && !project.isTranslated { tab = .report }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: project.target.icon).font(.system(size: 28)).foregroundStyle(Color.accentColor)
                .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.title.bold())
                Text("\(project.target.label) · \(project.folder.path)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if project.isBuilt {
                Button { NSWorkspace.shared.open(project.builtApp) } label: { Label("Gioca", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
            }
            Button { NSWorkspace.shared.open(project.folder) } label: { Label("Cartella", systemImage: "folder") }
            Button { openInEditor() } label: { Label("Codice", systemImage: "chevron.left.forwardslash.chevron.right") }
                .help("Apre la cartella del progetto in VS Code, Cursor, Zed o Xcode")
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

/// Where the project stands in the pipeline; each step opens its tab.
struct PipelineBar: View {
    let state: ProjectState
    @Binding var tab: ProjectView.Tab

    struct Step { let name: String; let detail: String; let status: Status; let tab: ProjectView.Tab }
    enum Status { case done, failed, todo, warn }

    private var steps: [Step] {
        let a = state.analysis
        let b = state.buildErrors
        let r = state.runErrors
        let h = state.history
        let p = state.project
        let buildStatus: Status = b.map { $0.status == 0 ? .done : .failed } ?? (p.isBuilt ? .done : .todo)
        let blockers = (b?.errors ?? []).filter { ["blocker", "error"].contains($0.severity) }.count
                     + (r?.errors ?? []).filter { ["blocker", "error"].contains($0.severity) }.count
        let warnings = (r?.errors ?? []).filter { $0.severity == "warning" }.count
        let errStatus: Status = (b == nil && r == nil) ? .todo : blockers > 0 ? .failed : warnings > 0 ? .warn : .done
        let last = h.last
        return [
            Step(name: "Analisi", detail: a.map { "\($0.verdict) · \($0.score)" } ?? "da fare", status: a == nil ? .todo : .done, tab: .report),
            Step(name: "Progetto", detail: "generato", status: .done, tab: .settings),
            Step(name: "Build ARM64", detail: buildStatus == .failed ? "non riuscita" : (p.isBuilt ? "app pronta" : "da fare"), status: buildStatus, tab: .build),
            Step(name: "Errori", detail: errStatus == .todo ? "nessun log" : "\(blockers) bloccanti · \(warnings) avvisi", status: errStatus, tab: .errors),
            Step(name: "Claude Code", detail: state.hasHandoff ? "pacchetto pronto" : "da preparare", status: state.hasHandoff ? .done : .todo, tab: .claude),
            Step(name: "Fix & test", detail: last.map { $0.good ? "ultimo test ok" : "ultimo test: problemi" } ?? "nessun test",
                 status: last.map { $0.good ? .done : .failed } ?? .todo, tab: .test),
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                Button { tab = s.tab } label: {
                    HStack(spacing: 6) {
                        Image(systemName: icon(s.status)).foregroundStyle(color(s.status))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(s.name).font(.caption.bold()).foregroundStyle(tab == s.tab ? Color.accentColor : .primary)
                            Text(s.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tab == s.tab ? Color.accentColor.opacity(0.12) : .clear))
                }
                .buttonStyle(.plain)
                if i < steps.count - 1 {
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func icon(_ s: Status) -> String {
        switch s { case .done: return "checkmark.circle.fill"; case .failed: return "xmark.circle.fill"; case .warn: return "exclamationmark.circle.fill"; case .todo: return "circle.dashed" }
    }
    private func color(_ s: Status) -> Color {
        switch s { case .done: return .green; case .failed: return .red; case .warn: return .orange; case .todo: return .secondary }
    }
}

// MARK: - Report

struct ReportTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let refresh: Int
    @State private var deep = false

    var body: some View {
        let a = ProjectState(project: project).analysis
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Report di fattibilità").font(.title2.bold())
                    Spacer()
                    Toggle("Approfondita", isOn: $deep).toggleStyle(.checkbox)
                    Button(a == nil ? "Analizza" : "Rianalizza") {
                        Task { await runner.run("./rs analyze\(deep ? " --deep" : "")", in: project.folder, title: "Analisi") }
                    }.disabled(runner.isRunning)
                    Button("REPORT.md") { NSWorkspace.shared.open(project.folder.appendingPathComponent(".recomp/REPORT.md")) }
                        .disabled(a == nil)
                }
                if let a { ReportView(analysis: a) }
                else { ContentUnavailableView("Nessuna analisi", systemImage: "doc.text.magnifyingglass", description: Text("Premi Analizza.")) }
            }.padding(24)
        }
    }
}

// MARK: - Build

struct BuildTab: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    let project: Project
    @Binding var refresh: Int
    @Binding var tab: ProjectView.Tab
    @State private var running: String?

    private var py: String { "PYTHON=\(sh(Paths.pythonForTools))" }
    private var needsDriver: Bool { project.target == .win64 && !project.openGL }

    var body: some View {
        let _ = refresh
        let state = ProjectState(project: project)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { buildAll() } label: { Label(project.isBuilt ? "Ricompila" : "Compila tutto", systemImage: "hammer.fill").padding(.horizontal, 6) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(runner.isRunning)
                    Button { run("test", "./rs test") } label: { Label("Compila e prova", systemImage: "play.circle") }
                        .controlSize(.large).disabled(runner.isRunning)
                    Spacer()
                    Button("Pulisci build") { Task { await runner.run("make clean && rm -rf gen", in: project.folder, title: "Pulizia") } }
                        .disabled(runner.isRunning)
                        .help("Elimina build/ e gen/ (anche il driver Vulkan del progetto)")
                }
                if project.target == .mac32 {
                    Label("Prima di compilare, collega in game32.c gli hook del motore (scheda Simboli e Report per trovarli). Oppure lascia che lo faccia Claude Code.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if needsDriver { driverCard }
                card(id: "build", n: needsDriver ? 2 : 1, title: "Traduzione e compilazione ARM64", icon: "cpu",
                     detail: "Traduce l'eseguibile in C (solo se serve), compila codice tradotto e runtime per arm64 e crea \(project.appName).app firmata. Gli errori vengono resi leggibili nella scheda Errori.",
                     command: "./rs build", done: project.isBuilt, failed: state.buildErrors.map { $0.status != 0 } ?? false)
                if let b = state.buildErrors { buildSummary(b) }
                if project.target == .win64 {
                    card(id: "fuzz", n: needsDriver ? 3 : 2, title: "Verifica delle istruzioni", icon: "checkmark.shield",
                         detail: "Facoltativo: confronta il codice tradotto con l'originale eseguito sotto Rosetta.", command: "make fuzz \(py)",
                         done: false, failed: false, optional: true)
                }
            }.padding(24)
        }
    }

    private var driverCard: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 14) {
                stepIcon(id: "kk", done: project.hasDriver, failed: false, icon: "shippingbox")
                VStack(alignment: .leading, spacing: 3) {
                    Text("1. Driver Vulkan (KosmicKrisp)").font(.headline)
                    Text("Scarica Mesa e compila il driver Vulkan per Metal: una volta sola, 20–60 minuti.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    if let other = store.projectWithDriver(except: project.id), !project.hasDriver {
                        Button("Copia da \(other.name)") { copyDriver(from: other) }.disabled(runner.isRunning)
                    }
                    Button(project.hasDriver ? "Ricompila" : "Compila") { run("kk", "make kosmickrisp \(py)") }.disabled(runner.isRunning)
                }
            }.padding(6)
        }
    }

    private func card(id: String, n: Int, title: String, icon: String, detail: String, command: String, done: Bool, failed: Bool, optional: Bool = false) -> some View {
        GroupBox {
            HStack(alignment: .top, spacing: 14) {
                stepIcon(id: id, done: done, failed: failed, icon: icon)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(n). \(title)").font(.headline)
                        if optional { Text("facoltativo").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(command).font(.caption.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                }
                Spacer()
                Button(done ? "Ripeti" : "Esegui") { run(id, command) }.disabled(runner.isRunning)
            }.padding(6)
        }
    }

    private func buildSummary(_ b: ErrorReport) -> some View {
        let errs = b.errors.filter { $0.severity == "error" || $0.severity == "blocker" }
        let warns = b.errors.filter { $0.severity == "warning" }
        return GroupBox {
            HStack(spacing: 12) {
                Image(systemName: b.status == 0 ? "checkmark.seal.fill" : "xmark.octagon.fill").font(.title).foregroundStyle(b.status == 0 ? .green : .red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.status == 0 ? "Ultima build riuscita" : "Ultima build non riuscita").font(.headline)
                    Text("\(errs.count) errori · \(warns.count) avvisi").foregroundStyle(.secondary)
                    if let first = errs.first { Text(first.title).font(.caption.monospaced()).lineLimit(1) }
                }
                Spacer()
                Button("Vedi errori") { tab = .errors }
                if b.status != 0 { Button("Chiedi a Claude Code") { tab = .claude }.buttonStyle(.borderedProminent) }
            }.padding(6)
        }
    }

    private func stepIcon(id: String, done: Bool, failed: Bool, icon: String) -> some View {
        let c: Color = failed ? .red : done ? .green : .accentColor
        return ZStack {
            Circle().fill(c.opacity(0.18)).frame(width: 36, height: 36)
            if running == id && runner.isRunning { ProgressView().controlSize(.small) }
            else { Image(systemName: failed ? "xmark" : done ? "checkmark" : icon).foregroundStyle(c) }
        }
    }

    private func run(_ id: String, _ cmd: String) {
        running = id
        Task { await runner.run(cmd, in: project.folder, title: cmd); refresh += 1; running = nil }
    }

    private func copyDriver(from other: Project) {
        let src = other.buildDir.appendingPathComponent("kosmickrisp"), dst = project.buildDir.appendingPathComponent("kosmickrisp")
        run("kk", "mkdir -p \(sh(project.buildDir)) && rm -rf \(sh(dst)) && ditto \(sh(src)) \(sh(dst))")
    }

    private func buildAll() {
        var steps: [Runner.Step] = []
        if needsDriver && !project.hasDriver {
            if let other = store.projectWithDriver(except: project.id) {
                let src = other.buildDir.appendingPathComponent("kosmickrisp"), dst = project.buildDir.appendingPathComponent("kosmickrisp")
                steps.append(.init(title: "Driver Vulkan (copia da \(other.name))", command: "mkdir -p \(sh(project.buildDir)) && ditto \(sh(src)) \(sh(dst))", dir: project.folder))
            } else {
                steps.append(.init(title: "Driver Vulkan", command: "make kosmickrisp \(py)", dir: project.folder))
            }
        }
        steps.append(.init(title: "Build ARM64", command: "./rs build", dir: project.folder))
        running = "build"
        Task {
            let ok = await runner.runSteps(steps)
            refresh += 1; running = nil
            if !ok { tab = .errors }
        }
    }
}
