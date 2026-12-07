import SwiftUI
import AppKit

/// What the framework needs on this Mac, installed from here (no Terminal).
struct SetupView: View {
    @EnvironmentObject var runner: Runner
    @EnvironmentObject var store: Store
    @EnvironmentObject var tools: ToolsModel

    private var missing: [Requirement] { tools.missing(vulkan: true) }
    private var unsupported: Bool { missing.contains { $0.install == nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Configurazione").font(.largeTitle.bold())
                    Text("Recomp Studio prepara tutto ciò che serve per trasformare un gioco Windows x86-64 o Mac Intel 32-bit in un'app nativa per Apple Silicon.")
                        .foregroundStyle(.secondary)
                }
                Card(title: "Strumenti", symbol: "shippingbox") {
                    status
                    Divider()
                    VStack(spacing: 8) {
                        ForEach(tools.reqs) { r in
                            ToolRow(req: r, result: tools.results[r.id]) {
                                Task { await tools.install(runner, vulkan: true, only: r) }
                            }
                        }
                    }
                    HStack {
                        Button("Ricontrolla") { Task { await tools.check() } }.controlSize(.small).disabled(tools.checking || runner.isRunning)
                        Button("Aggiorna il framework") {
                            Task { await runner.run(Engine.installCommand("framework"), title: "Aggiornamento del framework") }
                        }.controlSize(.small).disabled(!Paths.frameworkReady || runner.isRunning)
                        Spacer()
                        Text(Paths.workspace.path).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Card(title: "Come funziona", symbol: "list.number") {
                    StepLine(n: 1, text: "Trascina l'.exe o la cartella del gioco: Recomp Studio lo analizza e ti dice quanto è difficile.")
                    StepLine(n: 2, text: "Genera il progetto e premi Compila: la barra mostra a che punto è.")
                    StepLine(n: 3, text: "Gli errori della build e delle prove vengono spiegati in italiano.")
                    StepLine(n: 4, text: "Apri la cartella del gioco in Claude Code Desktop: trova già istruzioni, log ed errori.")
                    StepLine(n: 5, text: "Dopo le correzioni, ricompila e prova: lo storico mostra cosa è migliorato.")
                    HStack {
                        Spacer()
                        Button { store.draft = nil; store.showNewGame = true } label: { Label("Aggiungi un gioco", systemImage: "plus") }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
    }

    /// After an installation where something is still missing: the output, and the log to send to Claude.
    @ViewBuilder private var installLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Qualcosa non si è installato. Copia il log e incollalo a Claude: dice esattamente cosa è andato storto.",
                  systemImage: "exclamationmark.bubble").font(.callout).foregroundStyle(.orange)
            HStack {
                Button("Copia il log per Claude") {
                    let t = (try? String(contentsOf: ToolsModel.logURL, encoding: .utf8)) ?? ""
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(t, forType: .string)
                }.controlSize(.small)
                Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([ToolsModel.logURL]) }.controlSize(.small)
            }
            LogDisclosure()
        }
    }

    @ViewBuilder private var status: some View {
        if tools.installing {
            ProgressBlock(note: "macOS può chiedere la password del Mac per alcune installazioni.")
            LogDisclosure()
        } else if !tools.checked {
            HStack { ProgressView().controlSize(.small); Text("Controllo…").foregroundStyle(.secondary) }
        } else if missing.isEmpty {
            Label("Tutto pronto: puoi aggiungere un gioco.", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.title3)
        } else {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mancano \(missing.count) strumenti").font(.title3.bold())
                    Text(unsupported ? "Serve un Mac con Apple Silicon."
                                     : "Recomp Studio li installa per te, uno dopo l'altro. macOS può chiedere la password.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await tools.install(runner, vulkan: true) } } label: { Label("Installa tutto", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(runner.isRunning || unsupported)
            }
            if Paths.exists(ToolsModel.logURL.path) { installLog }
        }
    }
}
