import SwiftUI

enum ProjectTab: String, CaseIterable, Identifiable {
    case build = "Compila", errors = "Errori", claude = "Claude Code", report = "Report", settings = "Impostazioni"
    var id: String { rawValue }
}

/// A game: header, where it stands, and one tab per job.
struct ProjectView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    let project: Project
    @State private var refresh = 0     // bumps after each command, to re-read the files on disk

    var body: some View {
        let _ = refresh
        let state = ProjectState(project: project)
        VStack(alignment: .leading, spacing: 0) {
            header(state).padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
            PipelineBar(state: state, tab: $store.tab).padding(.horizontal, 24).padding(.bottom, 12)
            Picker("", selection: $store.tab) {
                ForEach(ProjectTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 24).padding(.bottom, 12)
            Divider()
            Group {
                switch store.tab {
                case .build: BuildTab(project: project, state: state)
                case .errors: ErrorsTab(project: project, state: state)
                case .claude: ClaudeTab(project: project, state: state)
                case .report: ReportTab(project: project, state: state)
                case .settings: SettingsTab(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: runner.isRunning) { _, running in if !running { refresh += 1 } }
        .onAppear { store.writeWrapper(project) }
    }

    private func header(_ st: ProjectState) -> some View {
        let errs = st.currentErrors?.report.errors.filter { $0.severity != "warning" }.count ?? 0
        return HStack(alignment: .center, spacing: 14) {
            Image(systemName: project.target.icon).font(.system(size: 26)).foregroundStyle(Color.accentColor)
                .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)))
            VStack(alignment: .leading, spacing: 5) {
                Text(project.name).font(.title.bold())
                HStack(spacing: 6) {
                    StatusBadge(ok: true, text: project.target.label)
                    if let a = st.analysis { StatusBadge(ok: a.score >= 55, text: "\(a.verdict) · \(a.score)/100", bad: a.score < 35) }
                    StatusBadge(ok: project.isBuilt, text: project.isBuilt ? "App pronta" : "Da compilare")
                    if st.currentErrors != nil { StatusBadge(ok: errs == 0, text: errs == 0 ? "Nessun errore" : errs == 1 ? "1 problema" : "\(errs) problemi", bad: errs > 0) }
                }
            }
            Spacer()
            if project.isBuilt {
                Button { NSWorkspace.shared.open(project.builtApp) } label: { Label("Gioca", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            Button { NSWorkspace.shared.open(project.folder) } label: { Label("Cartella", systemImage: "folder") }
                .controlSize(.large)
            Menu {
                Button("Ricompila da zero") { Task { await runner.run("./rs build --clean", in: project.sourceDir, title: "Ricompilazione") } }
                Button("Analisi approfondita") { Task { await runner.run("./rs analyze --deep", in: project.sourceDir, title: "Analisi") } }
                Button("Avvia da Steam (NSR)…") { store.selection = .steam }
                Divider()
                Button("Sposta nel Cestino", role: .destructive) { store.delete(project) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).frame(width: 36).disabled(runner.isRunning)
        }
    }
}

/// Where the game stands; each step opens its tab.
struct PipelineBar: View {
    let state: ProjectState
    @Binding var tab: ProjectTab

    struct Step { let name: String; let detail: String; let status: Status; let tab: ProjectTab }
    enum Status { case done, failed, todo, warn }

    private var steps: [Step] {
        let a = state.analysis, b = state.buildErrors, t = state.testErrors, p = state.project
        let last = state.history.last
        let build: Status = b.map { $0.status == 0 ? .done : .failed } ?? (p.isBuilt ? .done : .todo)
        let serious = (state.currentErrors?.report.errors ?? []).filter { $0.severity != "warning" }.count
        let errs: Status = state.currentErrors == nil ? .todo : serious > 0 ? .warn : .done
        return [
            Step(name: "Analisi", detail: a.map { "\($0.verdict) · \($0.score)" } ?? "da fare", status: a == nil ? .todo : .done, tab: .report),
            Step(name: "Build ARM64", detail: build == .failed ? "non riuscita" : p.isBuilt ? "app pronta" : "da fare", status: build, tab: .build),
            Step(name: "Errori", detail: errs == .todo ? "nessun log" : "\(serious) da sistemare", status: errs, tab: .errors),
            Step(name: "Claude Code", detail: "pacchetto pronto", status: .done, tab: .claude),
            Step(name: "Prova", detail: last.map { $0.good ? "ultima ok" : (t != nil ? "problemi" : "fatta") } ?? "da fare",
                 status: last.map { $0.good ? .done : .failed } ?? .todo, tab: .build),
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                Button { tab = s.tab } label: {
                    HStack(spacing: 6) {
                        Image(systemName: icon(s.status)).foregroundStyle(color(s.status))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(s.name).font(.caption.bold())
                            Text(s.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < steps.count - 1 {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
    }

    private func icon(_ s: Status) -> String {
        switch s { case .done: return "checkmark.circle.fill"; case .failed: return "xmark.circle.fill"; case .warn: return "exclamationmark.circle.fill"; case .todo: return "circle.dashed" }
    }
    private func color(_ s: Status) -> Color {
        switch s { case .done: return .green; case .failed: return .red; case .warn: return .orange; case .todo: return .secondary }
    }
}

// MARK: - Compila

struct BuildTab: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @EnvironmentObject var tools: ToolsModel
    let project: Project
    let state: ProjectState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if tools.checked && !tools.missing(vulkan: project.needsVulkan).isEmpty && !runner.isRunning {
                    HStack {
                        Label("Mancano alcuni strumenti per compilare.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Spacer()
                        Button("Vai alla Configurazione") { store.selection = .setup }
                    }
                    .padding(10).background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                Card(title: "Compilazione ARM64", symbol: "hammer") { buildCard }
                if project.isBuilt { Card(title: "Gioco pronto", symbol: "gamecontroller") { readyCard } }
                if !state.history.isEmpty { Card(title: "Prove", symbol: "clock.arrow.circlepath") { historyCard } }
            }.padding(24)
        }
    }

    private var stages: [(String, Bool)] {
        var s: [(String, Bool)] = []
        if project.needsVulkan { s.append(("Driver Vulkan (solo la prima volta)", project.hasDriver)) }
        s.append(("Traduzione del codice x86 in C", project.isTranslated))
        s.append(("Compilazione per Apple Silicon", project.isBuilt))
        s.append(("App nella cartella del gioco", project.isBuilt))
        return s
    }

    @ViewBuilder private var buildCard: some View {
        if runner.isRunning {
            ProgressBlock(note: "Puoi continuare a usare il Mac; Recomp Studio ti avvisa quando ha finito.")
            LogDisclosure()
        } else {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(stages, id: \.0) { s in
                        Label { Text(s.0).font(.callout) } icon: {
                            Image(systemName: s.1 ? "checkmark.circle.fill" : "circle").foregroundStyle(s.1 ? .green : .secondary)
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button { build() } label: { Label(project.isBuilt ? "Ricompila" : "Compila tutto", systemImage: "hammer.fill").padding(.horizontal, 8) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    if let b = state.buildErrors {
                        Text(b.status == 0 ? "Ultima build riuscita · \(prettyTime(b.time))" : "Ultima build non riuscita · \(prettyTime(b.time))")
                            .font(.caption).foregroundStyle(b.status == 0 ? Color.secondary : Color.red)
                    }
                }
            }
            if let b = state.buildErrors, b.status != 0 {
                HStack {
                    Counts(items: b.errors)
                    Text("spiegati nella scheda Errori").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Vedi errori") { store.tab = .errors }.controlSize(.small)
                }
            }
            if runner.lastExit != nil && !runner.lines.isEmpty { LogDisclosure() }
        }
    }

    @ViewBuilder private var readyCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "app.fill").font(.system(size: 30)).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(project.appName).app").font(.headline)
                Text(project.folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
        }
        HStack {
            Button { NSWorkspace.shared.open(project.builtApp) } label: { Label("Gioca", systemImage: "play.fill") }
            Button { NSWorkspace.shared.activateFileViewerSelecting([project.builtApp]) } label: { Label("Mostra nel Finder", systemImage: "folder") }
            Spacer()
            Button { test() } label: { Label("Prova e raccogli i bug", systemImage: "ladybug") }
                .help("Avvia il gioco per 45 secondi, poi spiega cosa è andato storto e aggiorna il pacchetto per Claude Code")
        }.disabled(runner.isRunning)
    }

    @ViewBuilder private var historyCard: some View {
        ForEach(state.history.suffix(6).reversed()) { r in
            HStack {
                Image(systemName: r.good ? "checkmark.circle.fill" : r.crashed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.good ? .green : r.crashed ? .red : .orange)
                Text(prettyTime(r.time)).font(.callout.monospacedDigit()).frame(width: 90, alignment: .leading)
                Text(r.outcome).font(.callout)
                Spacer()
                if let f = r.fixed, f > 0 { Text(f == 1 ? "1 risolto" : "\(f) risolti").font(.caption).foregroundStyle(.green) }
                if let n = r.new, n > 0 { Text(n == 1 ? "1 nuovo" : "\(n) nuovi").font(.caption).foregroundStyle(.orange) }
                Text(String(format: "%.0f s", r.seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func build() { Task { await runner.run("./rs build", in: project.sourceDir, title: "Ricompilazione") } }
    private func test() { Task { await runner.run("./rs run --seconds 45", in: project.sourceDir, title: "Prova del gioco"); store.tab = .errors } }
}

// MARK: - Errori

struct ErrorsTab: View {
    @EnvironmentObject var store: Store
    let project: Project
    let state: ProjectState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let cur = state.currentErrors {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cur.title == "Build" ? "Errori della build" : "Errori dell'ultima prova").font(.title2.bold())
                            Text(cur.report.note.isEmpty ? prettyTime(cur.report.time) : cur.report.note).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Counts(items: cur.report.errors)
                    }
                    if cur.report.errors.isEmpty {
                        Label("Nessun problema trovato.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Card(title: "Da sistemare", symbol: "exclamationmark.triangle") {
                            ForEach(cur.report.errors) { e in
                                ErrorRow(e: e)
                                if e.id != cur.report.errors.last?.id { Divider() }
                            }
                        }
                    }
                    HStack {
                        Label("Gli stessi errori sono già nel pacchetto per Claude Code.", systemImage: "sparkles").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Apri ERRORI.md") { NSWorkspace.shared.open(project.folder.appendingPathComponent("Errori/ERRORI.md")) }
                        Button("Chiedi a Claude Code") { store.tab = .claude }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView("Ancora nessun errore", systemImage: "checkmark.circle",
                                           description: Text("Compila o prova il gioco: qui vedrai i problemi spiegati in italiano."))
                        .padding(.top, 60)
                }
            }.padding(24)
        }
    }
}

// MARK: - Claude Code

struct ClaudeTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let state: ProjectState
    @State private var copied = false

    static let request = "Leggi Claude/ATTIVITA.md e inizia."

    private var task: String {
        let s = (try? String(contentsOf: project.folder.appendingPathComponent("Claude/ATTIVITA.md"), encoding: .utf8)) ?? ""
        return s.split(separator: "\n", omittingEmptySubsequences: false).prefix(14).joined(separator: "\n")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pacchetto per Claude Code").font(.title2.bold())
                    Text("La cartella del gioco contiene già tutto ciò che serve a Claude per capire i bug, correggerli e ottimizzare: istruzioni, errori spiegati, log e storico delle prove.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 16) {
                    Card(title: "Come usarlo", symbol: "list.number") {
                        StepLine(n: 1, text: "Apri Claude Code Desktop.")
                        StepLine(n: 2, text: "Scegli la cartella «\(project.appName)» come progetto.")
                        StepLine(n: 3, text: "Incolla la richiesta e invia.")
                        StepLine(n: 4, text: "Quando Claude ha finito, torna qui: Compila e Prova.")
                        HStack {
                            Text("«\(Self.request)»").font(.callout.italic()).textSelection(.enabled)
                            Spacer()
                            Button { copy() } label: { Label(copied ? "Copiata" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc") }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(8).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        HStack {
                            Button { openClaude() } label: { Label("Apri Claude", systemImage: "sparkles") }
                            Button { NSWorkspace.shared.activateFileViewerSelecting([project.folder]) } label: { Label("Mostra cartella", systemImage: "folder") }
                        }
                    }
                    Card(title: "Cartella del gioco", symbol: "folder") { FolderTree(project: project) }
                        .frame(width: 320)
                }
                if !task.isEmpty {
                    Card(title: "Cosa chiederà a Claude (Claude/ATTIVITA.md)", symbol: "checklist") {
                        Text(task).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack {
                            Text("Si aggiorna da solo dopo ogni build e prova.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Aggiorna ora") { Task { await runner.run("./rs package", in: project.sourceDir, title: "Pacchetto per Claude Code") } }
                                .controlSize(.small).disabled(runner.isRunning)
                        }
                    }
                }
            }.padding(24)
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.request, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    private func openClaude() {
        let ws = NSWorkspace.shared
        if let app = ws.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
            ws.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else if let u = URL(string: "https://claude.ai/download") { ws.open(u) }
    }
}

// MARK: - Report

struct ReportTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let state: ProjectState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Report di fattibilità").font(.title2.bold())
                    Spacer()
                    Button("Rianalizza") { Task { await runner.run("./rs analyze", in: project.sourceDir, title: "Analisi") } }
                        .disabled(runner.isRunning)
                    Button("Apri fattibilita.md") { NSWorkspace.shared.open(project.folder.appendingPathComponent("Report/fattibilita.md")) }
                        .disabled(state.analysis == nil)
                }
                if let a = state.analysis { ReportView(analysis: a) }
                else { ContentUnavailableView("Nessuna analisi", systemImage: "doc.text.magnifyingglass", description: Text("Premi Rianalizza.")) }
            }.padding(24)
        }
    }
}
