import SwiftUI
import UniformTypeIdentifiers

/// One window, five numbered steps: game → tools → recompile → result → package for Claude Code.
struct MainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @StateObject private var tools = ToolsModel()
    @State private var refresh = 0
    @State private var showLog = false
    @State private var showReport = false
    @State private var showErrors = true
    @State private var showOptions = false
    @State private var showSteam = false
    @State private var confirmDelete = false
    @State private var action: Action?

    enum Action { case analyze, build, test, tools }

    var body: some View {
        let _ = refresh
        let p = store.current
        let st = p.map { ProjectState(project: $0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(p)
                Card(number: 1, title: "Il tuo gioco", state: gameState(p, st)) { gameCard(p, st) }
                    .disabled(runner.isRunning)
                Card(number: 2, title: "Strumenti", state: tools.state) { ToolsCard(model: tools, needsVulkan: p?.needsVulkan ?? true) }
                if let p, let st {
                    Card(number: 3, title: "Ricompilazione", state: buildState(p, st)) { buildCard(p) }
                    Card(number: 4, title: "Risultato", state: resultState(p, st)) { resultCard(p, st) }
                    Card(number: 5, title: "Pacchetto per Claude Code", state: .ok("Pronto in \(p.folder.path)")) { claudeCard(p, st) }
                }
                if runner.isRunning || !runner.lines.isEmpty { activity }
            }
            .padding(26)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 640, minHeight: 600)
        .onChange(of: runner.isRunning) { _, r in if !r { refresh += 1; action = nil } }
        .task { await tools.check() }
        .sheet(isPresented: $showOptions) {
            if let p { OptionsSheet(project: p) }
        }
        .sheet(isPresented: $showSteam) { SteamSheet() }
        .alert("Attenzione", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
        .confirmationDialog("Spostare \(p?.name ?? "") nel Cestino?", isPresented: $confirmDelete) {
            Button("Sposta nel Cestino", role: .destructive) { if let p { store.delete(p) } }
        } message: { Text("Si elimina la cartella con app, log e sorgente. La tua copia del gioco non viene toccata.") }
    }

    // MARK: header

    private func header(_ p: Project?) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recomp Studio").font(.system(size: 26, weight: .bold))
                Text("Ricompila i tuoi giochi per i Mac con Apple Silicon, dalla tua copia del gioco.").foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(store.projects) { g in
                    Button { store.currentID = g.id } label: {
                        if g.id == p?.id { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                    }
                }
                if !store.projects.isEmpty { Divider() }
                Button("Aggiungi un gioco…") { chooseGame() }
                if let p {
                    Divider()
                    Button("Opzioni del gioco…") { showOptions = true }
                    Button("Analisi approfondita") { runTool(p, "./rs analyze --deep", .analyze) }
                    Button("Ricompila da zero") { runTool(p, "./rs build --clean", .build) }
                    Button("Avvia con Steam (NSR)…") { showSteam = true }
                    Divider()
                    Button("Elimina questo gioco…", role: .destructive) { confirmDelete = true }
                }
            } label: {
                Label(p?.name ?? "Giochi", systemImage: "gamecontroller")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(runner.isRunning)
        }
    }

    // MARK: 1 · game

    private func gameState(_ p: Project?, _ st: ProjectState?) -> Check {
        if store.analyzing { return .busy("Analisi del gioco…") }
        if let r = store.rejected { return .bad("\(r.verdict): \(URL(fileURLWithPath: r.binary ?? r.input).lastPathComponent)") }
        guard let p else { return .none }
        if let a = st?.analysis { return .ok("\(URL(fileURLWithPath: p.sourcePath).lastPathComponent) · \(a.kindLabel ?? p.target.label) · \(a.verdict) (\(a.score)/100)") }
        return .ok(URL(fileURLWithPath: p.sourcePath).lastPathComponent)
    }

    @ViewBuilder private func gameCard(_ p: Project?, _ st: ProjectState?) -> some View {
        if let r = store.rejected {
            ReportView(analysis: r)
            Button("Prova un altro gioco") { store.rejected = nil }
        }
        if p == nil || store.rejected != nil {
            DropZone(text: "Trascina qui la cartella del gioco, il suo .exe o l'app Mac", symbol: "folder.badge.plus") { url in
                Task { await store.addGame(url, runner: runner) }
            }
            Text("Giochi Windows a 64 bit (Vulkan od OpenGL) e giochi Mac Intel a 32 bit.").font(.caption).foregroundStyle(.secondary)
        } else if let st, let a = st.analysis {
            HStack(spacing: 8) {
                VerdictPill(analysis: a)
                ForEach(([a.engine].compactMap { $0 } + (a.graphics ?? [])).prefix(3), id: \.self) { Tag(text: $0) }
                if let imp = a.imports, imp.total > 0 { Tag(text: "\(Int(imp.coverage))% funzioni Windows già pronte") }
            }
            DisclosureGroup("Report di fattibilità", isExpanded: $showReport) {
                ReportView(analysis: a).padding(.top, 6)
            }
            .font(.callout)
        }
    }

    private func chooseGame() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.treatsFilePackagesAsDirectories = false
        panel.message = "Scegli la cartella del gioco, il suo .exe o l'app Mac"
        if panel.runModal() == .OK, let u = panel.url { Task { await store.addGame(u, runner: runner) } }
    }

    // MARK: 3 · recompile

    private func buildState(_ p: Project, _ st: ProjectState) -> Check {
        if action == .build && runner.isRunning { return .busy(runner.stage) }
        if let b = st.buildErrors { return b.status == 0 ? .ok("Ultima build riuscita (\(pretty(b.time)))") : .bad("L'ultima build non è riuscita") }
        return .none
    }

    @ViewBuilder private func buildCard(_ p: Project) -> some View {
        if action == .build && runner.isRunning {
            ProgressBlock(note: p.needsVulkan && !p.hasDriver
                          ? "La prima volta si compila anche il driver Vulkan: può servire fino a un'ora. Il Mac può scaldarsi."
                          : "Il Mac può scaldarsi e fare rumore: è normale.")
        } else {
            if p.target == .win64 {
                Toggle("Il gioco usa OpenGL (non serve il driver Vulkan)", isOn: Binding(get: { p.openGL }, set: { v in
                    var q = p; q.openGL = v; store.regenerate(q)
                }))
                .font(.callout)
            }
            if p.target == .mac32 {
                Label("I giochi Mac 32-bit hanno bisogno degli hook del motore in game32.c: chiedilo a Claude Code (riquadro 5).", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Text(p.isBuilt ? "L'app viene ricreata nella cartella del gioco." : "Traduzione del codice, compilazione ARM64 e creazione dell'app.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(p.isBuilt ? "Ricompila" : "Ricompila \(p.name)") { runTool(p, "./rs build", .build) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(runner.isRunning || !tools.ready(vulkan: p.needsVulkan))
            }
            if !tools.ready(vulkan: p.needsVulkan) && tools.checked {
                Text("Prima installa gli strumenti mancanti (riquadro 2).").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    // MARK: 4 · result

    private func resultState(_ p: Project, _ st: ProjectState) -> Check {
        if action == .test && runner.isRunning { return .busy(runner.stage) }
        if let last = st.history.last {
            return last.good ? .ok("Ultima prova: \(last.outcome)") : .bad("Ultima prova: \(last.outcome)")
        }
        if p.isBuilt { return .ok("\(p.appName).app è pronta") }
        if let b = st.buildErrors, b.status != 0 { return .bad("Nessuna app: la build si è fermata") }
        return .none
    }

    @ViewBuilder private func resultCard(_ p: Project, _ st: ProjectState) -> some View {
        if action == .test && runner.isRunning {
            ProgressBlock(note: "Il gioco si apre per qualche secondo: Recomp Studio ne raccoglie log, crash e funzioni mancanti.")
        } else {
            if p.isBuilt {
                HStack {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.title2)
                    VStack(alignment: .leading) {
                        Text("\(p.name) è pronto").font(.headline)
                        Text(p.builtApp.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.builtApp]) }
                    Button("Gioca") { NSWorkspace.shared.open(p.builtApp) }
                }
                HStack {
                    Text("«Prova e raccogli i bug» avvia il gioco per 45 secondi e registra tutto quello che non va.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Prova e raccogli i bug") { runTool(p, "./rs run --seconds 45", .test) }
                        .disabled(runner.isRunning)
                }
            }
            if let cur = st.currentErrors {
                let items = cur.report.errors.filter { $0.severity != "info" }
                if !cur.report.note.isEmpty { Text(cur.report.note).font(.callout).foregroundStyle(.secondary) }
                if items.isEmpty {
                    Label("Nessun problema trovato in: \(cur.title.lowercased())", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green)
                } else {
                    DisclosureGroup(isExpanded: $showErrors) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(items.prefix(40)) { e in ErrorRow(e: e); Divider() }
                            if items.count > 40 { Text("…e altri \(items.count - 40) in Errori/ERRORI.md").font(.caption).foregroundStyle(.secondary) }
                        }.padding(.top, 4)
                    } label: {
                        HStack(spacing: 6) {
                            Text("Problemi (\(cur.title.lowercased()))").font(.callout)
                            Counts(items: items)
                        }
                    }
                }
            }
        }
    }

    // MARK: 5 · Claude Code

    @ViewBuilder private func claudeCard(_ p: Project, _ st: ProjectState) -> some View {
        Text("Tutto ciò che serve a Claude Code per sistemare i bug e ottimizzare il gioco è nella cartella del gioco, aggiornato dopo ogni build e ogni prova.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        FolderTree(project: p)
        VStack(alignment: .leading, spacing: 4) {
            StepLine(n: 1, text: "Apri Claude Code (app desktop) e scegli la cartella «\(p.appName)» come cartella di lavoro.")
            StepLine(n: 2, text: "Scrivi: «\(prompt)»")
            StepLine(n: 3, text: "Claude corregge, ricompila e prova da solo. Quando ha finito, torna qui: trovi l'esito nel riquadro 4.")
        }
        HStack {
            Button("Apri la cartella") { NSWorkspace.shared.open(p.folder) }
            Button("Copia la richiesta") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(prompt, forType: .string)
            }
            if let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
                Button("Apri Claude") { NSWorkspace.shared.openApplication(at: claude, configuration: NSWorkspace.OpenConfiguration()) }
            }
            Spacer()
        }
    }

    private let prompt = "Leggi Claude/ATTIVITA.md e inizia."

    // MARK: activity log

    private var activity: some View {
        DisclosureGroup("Dettagli", isExpanded: $showLog) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(runner.lines.suffix(400)) { l in
                            Text(l.text.isEmpty ? " " : l.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(l.kind == .err ? Color.red : l.kind == .ok ? Color.green : l.kind == .cmd ? Color.secondary : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading).id(l.id)
                        }
                    }.textSelection(.enabled)
                }
                .frame(height: 180)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: runner.lines.last?.id) { _, id in if let id { proxy.scrollTo(id, anchor: .bottom) } }
            }
            HStack {
                Spacer()
                Button("Copia") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(runner.text, forType: .string)
                }.controlSize(.small)
            }
        }
        .font(.caption)
    }

    // MARK: helpers

    private func runTool(_ p: Project, _ cmd: String, _ a: Action) {
        store.writeWrapper(p)
        action = a
        if a == .test { showErrors = true }
        Task { await runner.run(cmd, in: p.sourceDir, title: a == .test ? "Prova del gioco" : a == .build ? "Ricompilazione" : "Analisi") }
    }

    private func pretty(_ t: String) -> String {
        let c = Array(t)
        guard c.count >= 15 else { return t }
        return "\(String(c[6...7]))/\(String(c[4...5])) \(String(c[9...10])):\(String(c[11...12]))"
    }
}

// MARK: - Pieces

/// The state shown under a card's title.
enum Check: Equatable {
    case none, busy(String), ok(String), bad(String)
}

/// A numbered step with its state and its controls.
struct Card<Content: View>: View {
    let number: Int
    let title: String
    let state: Check
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(color.opacity(0.18)).frame(width: 30, height: 30)
                if case .ok = state {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                } else if case .bad = state {
                    Image(systemName: "exclamationmark").font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                } else {
                    Text("\(number)").font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                switch state {
                case .none: EmptyView()
                case .busy(let s): HStack(spacing: 6) { ProgressView().controlSize(.small); Text(s).font(.callout) }
                case .ok(let s): Text(s).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                case .bad(let s): Text(s).font(.callout).foregroundStyle(.orange)
                }
                content
            }
            Spacer(minLength: 0)
        }
    }

    private var color: Color {
        switch state {
        case .ok: return .green
        case .bad: return .orange
        default: return .accentColor
        }
    }
}

/// Takes a dropped file or folder, or one chosen with the button.
struct DropZone: View {
    let text: String
    let symbol: String
    let onURL: (URL) -> Void
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Scegli…") { choose() }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5)))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard let pr = providers.first else { return false }
            _ = pr.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { onURL(url) } }
            }
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { onURL(url) }
    }
}

/// Progress bar with the current step, percentage and time left.
struct ProgressBlock: View {
    @EnvironmentObject var runner: Runner
    let note: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(runner.stage).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer()
                    if runner.progress >= 0 { Text("\(Int(runner.progress * 100))%").font(.callout.monospacedDigit()) }
                    Button("Interrompi") { runner.stop() }.controlSize(.small)
                }
                if runner.progress >= 0 { ProgressView(value: min(1, runner.progress)) } else { ProgressView().progressViewStyle(.linear) }
                HStack {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let s = runner.startedAt {
                        Text(timeText(ctx.date.timeIntervalSince(s), runner.remaining(at: ctx.date))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func timeText(_ elapsed: TimeInterval, _ left: TimeInterval?) -> String {
        func f(_ t: TimeInterval) -> String { t >= 3600 ? String(format: "%d h %02d min", Int(t) / 3600, Int(t) % 3600 / 60) : String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
        if let left { return "\(f(elapsed)) · circa \(f(left)) alla fine" }
        return f(elapsed)
    }
}

/// The game folder's layout, with what each part is for.
struct FolderTree: View {
    let project: Project
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row("folder.fill", project.appName, "", bold: true)
            row("app.fill", "\(project.appName).app", "il gioco", indent: true, present: project.isBuilt)
            row("doc.text.fill", "CLAUDE.md", "istruzioni per Claude Code", indent: true)
            row("checklist", "Claude/", "attività, note e storico delle prove", indent: true)
            row("exclamationmark.triangle.fill", "Errori/", "problemi spiegati", indent: true)
            row("text.alignleft", "Log/", "log di build e prove", indent: true)
            row("chart.bar.doc.horizontal", "Report/", "fattibilità", indent: true)
            row("chevron.left.forwardslash.chevron.right", "Sorgente/", "il progetto da correggere", indent: true)
            row("shippingbox", "Framework/", "traduttore e runtime", indent: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ icon: String, _ name: String, _ desc: String, indent: Bool = false, bold: Bool = false, present: Bool = true) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(present ? Color.accentColor : .secondary)
            Text(name).font(.callout.monospaced().weight(bold ? .semibold : .regular)).foregroundStyle(present ? .primary : .secondary)
            if !desc.isEmpty { Text(desc).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.leading, indent ? 18 : 0)
    }
}

struct StepLine: View {
    let n: Int
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.bold()).frame(width: 18, height: 18).background(Circle().fill(Color.accentColor.opacity(0.18)))
            Text(text).font(.callout).textSelection(.enabled)
        }
    }
}

struct Tag: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).padding(.horizontal, 7).padding(.vertical, 2).background(Color.secondary.opacity(0.14), in: Capsule())
    }
}

struct VerdictPill: View {
    let analysis: Analysis
    var body: some View {
        Text("\(analysis.verdict) · \(analysis.score)/100").font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(verdictColor(analysis.verdict).opacity(0.2), in: Capsule())
            .foregroundStyle(verdictColor(analysis.verdict))
    }
}

func verdictColor(_ v: String) -> Color {
    switch v {
    case "Facile": return .green
    case "Media": return .yellow
    case "Difficile": return .orange
    default: return .red
    }
}

struct Counts: View {
    let items: [ErrorReport.Item]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(["blocker", "error", "warning"], id: \.self) { s in
                let n = items.filter { $0.severity == s }.count
                if n > 0 {
                    Text("\(n) \(["blocker": "bloccanti", "error": "errori", "warning": "avvisi"][s] ?? s)")
                        .font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background((s == "warning" ? Color.orange : Color.red).opacity(0.15), in: Capsule())
                }
            }
        }
    }
}

/// The game's settings (the RtGame / Rt32Game fields), for when something needs changing by hand.
struct OptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let project: Project
    var body: some View {
        VStack(spacing: 0) {
            SettingsTab(project: project)
            Divider()
            HStack { Spacer(); Button("Fine") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 620, height: 640)
    }
}

struct SteamSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            SteamView()
            Divider()
            HStack { Spacer(); Button("Fine") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 640, height: 600)
    }
}
