import SwiftUI

struct SetupView: View {
    @EnvironmentObject var runner: Runner
    @EnvironmentObject var store: Store
    @State private var reqs = Requirements.all()
    @State private var results: [String: (ok: Bool, info: String)] = [:]
    @State private var checking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                GroupBox {
                    VStack(spacing: 0) {
                        ForEach(Array(reqs.enumerated()), id: \.element.id) { i, r in
                            row(r)
                            if i < reqs.count - 1 { Divider() }
                        }
                    }
                }
                frameworkBox
                howItWorks
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .task { await recheck() }
    }

    private var missingAutomatic: [Requirement] {
        reqs.filter { r in
            guard results[r.id]?.ok == false, r.level != .optional else { return false }
            if case .inApp = r.fix { return r.id != "macos" && r.id != "clt" }
            return false
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Configurazione").font(.largeTitle.bold())
                Text("Recomp Studio prepara tutto ciò che serve a Recomp-Framework per trasformare un gioco Windows x86-64 o Mac Intel 32-bit in un'app nativa per Apple Silicon.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Button { Task { await recheck() } } label: {
                    if checking { ProgressView().controlSize(.small) } else { Label("Ricontrolla", systemImage: "arrow.clockwise") }
                }
                .disabled(checking)
                Button {
                    Task {
                        let steps = missingAutomatic.compactMap { r -> Runner.Step? in
                            if case .inApp(let c) = r.fix { return .init(title: r.title, command: c) }
                            return nil
                        }
                        await runner.runSteps(steps)
                        await recheck()
                    }
                } label: { Label("Installa tutto (\(missingAutomatic.count))", systemImage: "square.and.arrow.down") }
                .buttonStyle(.borderedProminent)
                .disabled(missingAutomatic.isEmpty || runner.isRunning)
                .help("Esegue le installazioni automatiche mancanti in ordine. Homebrew, Rosetta e il Vulkan SDK vanno installati con i loro pulsanti.")
            }
        }
    }

    private func row(_ r: Requirement) -> some View {
        let res = results[r.id]
        return HStack(alignment: .center, spacing: 12) {
            Group {
                if let res {
                    Image(systemName: res.ok ? "checkmark.circle.fill" : (r.level == .required ? "xmark.circle.fill" : "exclamationmark.circle.fill"))
                        .foregroundStyle(res.ok ? .green : (r.level == .required ? .red : .orange))
                } else { ProgressView().controlSize(.small) }
            }
            .font(.title2).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(r.title).font(.headline)
                    if r.level == .optional { Text("facoltativo").font(.caption).foregroundStyle(.secondary) }
                    if r.level == .recommended { Text("consigliato").font(.caption).foregroundStyle(.secondary) }
                }
                Text(r.detail).font(.callout).foregroundStyle(.secondary)
                if let info = res?.info, !info.isEmpty { Text(info).font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            Spacer()
            if res?.ok == false { fixButton(r) }
        }
        .padding(.vertical, 8).padding(.horizontal, 4)
    }

    @ViewBuilder private func fixButton(_ r: Requirement) -> some View {
        switch r.fix {
        case .inApp(let cmd):
            Button(r.fixLabel) { Task { await runner.run(cmd, title: r.title); await recheck() } }
                .disabled(runner.isRunning)
        case .terminal(let cmd):
            Button(r.fixLabel + " nel Terminale") { Runner.openInTerminal(cmd) }
                .help("Richiede la password di amministratore: si apre il Terminale.")
        case .url(let u):
            Button(r.fixLabel) { if let url = URL(string: u) { NSWorkspace.shared.open(url) } }
        case .none:
            EmptyView()
        }
    }

    private var frameworkBox: some View {
        GroupBox("Recomp-Framework") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Paths.framework.path).font(.callout.monospaced()).textSelection(.enabled)
                    Text("Cartella di lavoro: \(Paths.workspace.path) (modificabile in Impostazioni)").font(.caption).foregroundStyle(.secondary)
                    if Paths.workspace.path.contains(" ") {
                        Label("Il percorso contiene spazi: make non li gestisce. Scegli un'altra cartella nelle Impostazioni.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button("Aggiorna") {
                    Task { await runner.run("git -C \(sh(Paths.framework)) pull --ff-only", title: "Aggiornamento framework"); await recheck() }
                }.disabled(!Paths.frameworkReady || runner.isRunning)
                Button("Apri") { NSWorkspace.shared.open(Paths.framework) }.disabled(!Paths.frameworkReady)
                Button("README") {
                    if let u = URL(string: "https://github.com/NightSightProductions/Recomp-Framework#readme") { NSWorkspace.shared.open(u) }
                }
            }.padding(6)
        }
    }

    private var howItWorks: some View {
        GroupBox("Come funziona") {
            VStack(alignment: .leading, spacing: 8) {
                step(1, "Completa la configurazione qui sopra (una volta sola).")
                step(2, "«Nuovo gioco…»: trascina l'.exe, l'app Mac o la cartella del gioco. L'analisi automatica produce un report di fattibilità.")
                step(3, "«Genera progetto», poi nella scheda Build «Compila tutto»: traduzione in C e compilazione arm64.")
                step(4, "La scheda Errori spiega in italiano cosa non va, sia nella build sia all'avvio del gioco.")
                step(5, "La scheda Claude Code prepara un pacchetto con tutto il contesto e avvia Claude Code, che corregge, ricompila e ritesta da solo.")
                step(6, "In Fix & test vedi lo storico dei test, cosa è migliorato e i file modificati; puoi ritestare quando vuoi.")
                Text("I dati del gioco restano nella tua copia: l'app generata li trova da sola all'avvio. I giochi Mac 32-bit richiedono di collegare gli hook del motore in game32.c (Claude Code può aiutare).")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ n: Int, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.bold()).frame(width: 18, height: 18).background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(s)
        }
    }

    private func recheck() async {
        checking = true
        reqs = Requirements.all()
        let list = reqs
        let out = await Task.detached { () -> [String: (ok: Bool, info: String)] in
            var d: [String: (ok: Bool, info: String)] = [:]
            for r in list { d[r.id] = r.check() }
            return d
        }.value
        results = out
        checking = false
    }
}

struct SettingsView: View {
    @AppStorage("workspace") private var workspace = ""
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("Cartella di lavoro") {
                HStack {
                    TextField("Predefinita: ~/RecompStudio", text: $workspace)
                    Button("Scegli…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.canCreateDirectories = true
                        if panel.runModal() == .OK, let u = panel.url { workspace = u.path; store.reload() }
                    }
                }
                Text("Contiene Recomp-Framework, l'ambiente Python e i progetti. Evita percorsi con spazi.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: workspace) { _, _ in store.reload() }
    }
}
