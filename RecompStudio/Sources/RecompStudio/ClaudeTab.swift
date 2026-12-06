import SwiftUI

/// Hand-off to Claude Code: CLAUDE.md + task + permissions, then launch it in Terminal on the project.
struct ClaudeTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let refresh: Int
    @State private var claudePath: String?
    @State private var claudeVersion = ""
    @State private var checked = false
    @State private var task = ""
    @AppStorage("claudeAcceptEdits") private var acceptEdits = true

    private var taskURL: URL { project.folder.appendingPathComponent(".recomp/TASK.md") }
    private var command: String {
        "cd \(sh(project.folder)) && claude --add-dir \(sh(Paths.framework))\(acceptEdits ? " --permission-mode acceptEdits" : "") \"$(cat .recomp/TASK.md)\""
    }

    var body: some View {
        let st = ProjectState(project: project)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Claude Code").font(.title2.bold())
                    Text("Recomp Studio prepara un pacchetto con tutto il contesto (report, errori leggibili, regole, comandi) e avvia Claude Code sulla cartella del progetto con accesso al framework. Claude corregge, ricompila e ritesta da solo con ./rs test, e tiene traccia del lavoro in .recomp/NOTES.md.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                installBox
                GroupBox("1 · Pacchetto") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(st.hasHandoff ? "Pronto. Viene aggiornato a ogni avvio con gli ultimi errori." : "Non ancora preparato.")
                            Spacer()
                            Button(st.hasHandoff ? "Aggiorna" : "Prepara") { Task { await runner.run("./rs handoff", in: project.folder, title: "Pacchetto Claude Code"); loadTask() } }
                                .disabled(runner.isRunning)
                        }
                        ForEach(files.indices, id: \.self) { i in
                            let name = files[i].0, desc = files[i].1
                            HStack {
                                Image(systemName: Paths.exists(project.folder.appendingPathComponent(name).path) ? "doc.text.fill" : "doc")
                                    .foregroundStyle(.secondary)
                                Text(name).font(.callout.monospaced())
                                Text(desc).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Apri") { NSWorkspace.shared.open(project.folder.appendingPathComponent(name)) }
                                    .controlSize(.small).disabled(!Paths.exists(project.folder.appendingPathComponent(name).path))
                            }
                        }
                    }.padding(6)
                }
                GroupBox("2 · Obiettivo per Claude") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextEditor(text: $task).font(.system(size: 12, design: .monospaced)).frame(minHeight: 150)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        HStack {
                            Text("Puoi riscriverlo: ad esempio «sistema l'audio» o «migliora le prestazioni».").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Salva") { try? task.write(to: taskURL, atomically: true, encoding: .utf8) }.disabled(task.isEmpty)
                        }
                    }.padding(6)
                }
                GroupBox("3 · Avvio") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Accetta automaticamente le modifiche ai file (permission mode acceptEdits)", isOn: $acceptEdits)
                        Text(command).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button { launch() } label: { Label("Avvia Claude Code nel Terminale", systemImage: "sparkles") }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(runner.isRunning || claudePath == nil)
                            Button("Copia comando") { copy(command) }
                            Button("Copia obiettivo") { copy(task) }
                            Spacer()
                        }
                        Text("Quando Claude ha finito, guarda la scheda Fix & test: storico dei test e file modificati (nel progetto e nel framework, entrambi sotto git).")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(6)
                }
            }.padding(24)
        }
        .task { await check(); loadTask() }
        .onChange(of: refresh) { _, _ in loadTask() }
    }

    private var files: [(String, String)] {
        [("CLAUDE.md", "contesto, comandi, dove correggere, regole"),
         (".recomp/TASK.md", "obiettivo della sessione"),
         (".recomp/REPORT.md", "report di fattibilità"),
         (".recomp/ERRORS.md", "errori leggibili di build e test"),
         (".recomp/NOTES.md", "diario di lavoro di Claude"),
         (".claude/settings.json", "permessi: ./rs e make consentiti, file del gioco protetti")]
    }

    @ViewBuilder private var installBox: some View {
        if checked && claudePath == nil {
            GroupBox {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading) {
                        Text("Claude Code non è installato").font(.headline)
                        Text("Serve un account Claude (Pro, Max, Team o Enterprise) o una chiave API.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Installa nel Terminale") { Runner.openInTerminal("curl -fsSL https://claude.ai/install.sh | bash") }
                    Button("Ricontrolla") { Task { await check() } }
                }.padding(6)
            }
        } else if let claudePath {
            Label("Claude Code \(claudeVersion) · \(claudePath)", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        }
    }

    private func check() async {
        let r = await Task.detached { () -> (String?, String) in
            let w = Runner.capture("zsh -lic 'command -v claude' 2>/dev/null || ls ~/.local/bin/claude /opt/homebrew/bin/claude 2>/dev/null | head -1")
            let path = w.output.split(separator: "\n").last.map(String.init)
            guard let p = path, !p.isEmpty, FileManager.default.isExecutableFile(atPath: p) else { return (nil, "") }
            return (p, Runner.capture("\(sh(p)) --version").output)
        }.value
        claudePath = r.0; claudeVersion = r.1; checked = true
    }

    private func loadTask() { task = (try? String(contentsOf: taskURL, encoding: .utf8)) ?? "" }

    private func launch() {
        if !task.isEmpty { try? task.write(to: taskURL, atomically: true, encoding: .utf8) }
        let keep = task
        Task {
            // refresh CLAUDE.md and the errors, keep the user's goal
            await runner.run("./rs handoff", in: project.folder, title: "Pacchetto Claude Code")
            if !keep.isEmpty { try? keep.write(to: taskURL, atomically: true, encoding: .utf8) }
            let bin = (claudePath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }) ?? ""
            Runner.openInTerminal("export PATH=\(sh(bin)):\"$HOME/.local/bin:/opt/homebrew/bin:$PATH\"\n\(command)", name: "claude-\(project.appName)")
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
