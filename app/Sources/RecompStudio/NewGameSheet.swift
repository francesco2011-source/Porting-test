import SwiftUI
import UniformTypeIdentifiers

/// Drop → analysis → report → project.
struct NewGameSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @EnvironmentObject var tools: ToolsModel
    @Environment(\.dismiss) private var dismiss

    private var step: Int { store.draft != nil ? 3 : store.analyzing ? 2 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nuovo gioco").font(.title2.bold())
                FlowHeader(steps: ["Scegli il gioco", "Analisi", "Report", "Progetto"], current: step)
            }
            .padding(20)
            Divider()
            Group {
                if let a = store.draft {
                    ScrollView { ReportView(analysis: a).padding(20) }
                } else if store.analyzing {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Analisi del gioco…").font(.headline)
                        Text("Leggo l'eseguibile, le funzioni che usa e quante ne sa già fare il framework.")
                            .font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 14) {
                        BigDropZone { url in Task { await store.analyze(url, runner: runner) } }
                        if tools.checked && !tools.missing(vulkan: false).isEmpty {
                            Label("Prima completa la Configurazione: mancano alcuni strumenti.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).font(.callout)
                        }
                    }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer.padding(16)
        }
        .frame(width: 700, height: 600)
    }

    @ViewBuilder private var footer: some View {
        HStack {
            Button("Annulla") { store.draft = nil; dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            if runner.isRunning && store.draft != nil {
                ProgressView().controlSize(.small)
                Text(runner.stage.isEmpty ? "Creazione del progetto…" : runner.stage).foregroundStyle(.secondary)
            } else if store.draft != nil {
                Button("Cambia gioco") { store.draft = nil }
                if store.draftSupported {
                    Button { Task { await store.createFromDraft(runner: runner) } } label: { Label("Genera progetto", systemImage: "hammer") }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Text("Questo eseguibile non è supportato dal framework.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Numbered steps along the top of the sheet.
struct FlowHeader: View {
    let steps: [String]
    let current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                let n = i + 1
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(n < current ? Color.green : n == current ? Color.accentColor : Color.secondary.opacity(0.2))
                        if n < current { Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white) }
                        else { Text("\(n)").font(.caption.bold()).foregroundStyle(n == current ? .white : .secondary) }
                    }.frame(width: 20, height: 20)
                    Text(s).font(.callout.weight(n == current ? .semibold : .regular)).foregroundStyle(n > current ? .secondary : .primary)
                }
                if n < steps.count { Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1).frame(maxWidth: .infinity) }
            }
        }
    }
}

struct BigDropZone: View {
    let onURL: (URL) -> Void
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.app").font(.system(size: 44, weight: .light)).foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("Trascina qui l'.exe o la cartella del gioco").font(.title3.weight(.medium))
            Text("Windows x86-64 (.exe) · Mac Intel 32-bit (.app)").font(.callout).foregroundStyle(.secondary)
            Button("Scegli…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = true
                if panel.runModal() == .OK, let url = panel.url { onURL(url) }
            }.controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(targeted ? Color.accentColor.opacity(0.06) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard let pr = providers.first else { return false }
            _ = pr.loadObject(ofClass: URL.self) { url, _ in if let url { DispatchQueue.main.async { onURL(url) } } }
            return true
        }
    }
}
