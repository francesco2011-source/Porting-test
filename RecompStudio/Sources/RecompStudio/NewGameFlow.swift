import SwiftUI
import UniformTypeIdentifiers

/// Drop an .exe or a game folder → automatic analysis → feasibility report → project generation.
struct NewProjectSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var runner: Runner
    @Environment(\.dismiss) private var dismiss

    enum Stage { case drop, analyzing, report }
    @State private var stage: Stage = .drop
    @State private var input: URL?
    @State private var analysis: Analysis?
    @State private var deep = false
    @State private var project = Project()
    @State private var error: String?
    @State private var dropTargeted = false
    @State private var workDir = FileManager.default.temporaryDirectory.appendingPathComponent("recompstudio-\(UUID().uuidString.prefix(8))")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Nuovo gioco").font(.title.bold())
                Spacer()
                FlowSteps(current: stage == .drop ? 0 : stage == .analyzing ? 1 : 2)
            }
            if !Paths.frameworkReady {
                Label("Recomp-Framework non è ancora scaricato: completa prima la Configurazione.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            switch stage {
            case .drop: dropZone
            case .analyzing:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Analisi di \(input?.lastPathComponent ?? "")…").font(.headline)
                    Text("Formato, motore, grafica, protezioni, DLL e funzioni Windows già coperte dal runtime.").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 300)
            case .report:
                if let analysis { reportStage(analysis) }
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                if stage == .report {
                    Button("Indietro") { stage = .drop; analysis = nil }
                }
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                if stage == .report {
                    Button("Genera progetto") { create() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canCreate)
                }
            }
        }
        .padding(24)
        .frame(width: 820, height: stage == .report ? 760 : 520)
    }

    private var canCreate: Bool {
        guard let a = analysis, Paths.frameworkReady, !project.appName.isEmpty else { return false }
        return a.kind == "win64" || a.kind == "mac32"
    }

    // MARK: drop

    private var dropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 46)).foregroundStyle(.secondary)
            Text("Trascina qui il gioco").font(.title2.bold())
            Text("Il file .exe, l'app Mac oppure l'intera cartella del gioco: l'eseguibile giusto viene trovato da solo.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Scegli file o cartella…") { choose() }.buttonStyle(.borderedProminent)
                Toggle("Analisi approfondita delle istruzioni (più lenta)", isOn: $deep).toggleStyle(.checkbox)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(30)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7]))
            .foregroundStyle(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let pr = providers.first else { return false }
            _ = pr.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in self.analyze(url) } }
            }
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Scegli l'eseguibile del gioco, la sua app o la sua cartella"
        if panel.runModal() == .OK, let u = panel.url { analyze(u) }
    }

    // MARK: analysis

    private func analyze(_ url: URL, binary: String? = nil) {
        error = nil
        input = url
        stage = .analyzing
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let json = workDir.appendingPathComponent("analysis.json"), md = workDir.appendingPathComponent("REPORT.md")
        try? FileManager.default.removeItem(at: json)
        Engine.sync()
        let cmd = Engine.analyzeCommand(url.path, binary: binary, deep: deep, json: json, md: md)
        Task {
            let st = await runner.run(cmd, title: "Analisi del gioco")
            guard st == 0, let a = Analysis.load(json) else {
                error = "Analisi non riuscita: vedi la console."
                stage = .drop
                return
            }
            analysis = a
            var p = Project()
            if let b = a.binary {
                let bu = URL(fileURLWithPath: b)
                let k = BinaryInspector.inspect(bu)
                if k.supported { p.derive(from: bu, kind: k) }
            }
            project = p
            stage = .report
        }
    }

    @ViewBuilder private func reportStage(_ a: Analysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if a.candidates.count > 1, let bin = a.binary {
                    HStack {
                        Text("Eseguibile:")
                        Picker("", selection: Binding(get: { bin }, set: { new in if new != bin, let i = input { analyze(i, binary: new) } })) {
                            ForEach(a.candidates, id: \.path) { c in
                                Text("\(URL(fileURLWithPath: c.path).lastPathComponent)  ·  \(c.kind)").tag(c.path)
                            }
                        }.labelsHidden()
                    }
                }
                ReportView(analysis: a)
                if canCreate {
                    GroupBox("Progetto") {
                        Form {
                            TextField("Nome del gioco", text: $project.name)
                                .onChange(of: project.name) { _, _ in project.rederiveNames() }
                            LabeledContent("Cartella", value: project.folder.path)
                            if project.target == .win64 {
                                Toggle("Il gioco usa OpenGL (non serve il driver Vulkan)", isOn: $project.openGL)
                            }
                        }.formStyle(.columns).padding(6)
                    }
                    .onAppear {
                        let g = (a.graphics ?? []).joined(separator: " ")
                        if g.contains("OpenGL") && !g.contains("Vulkan") { project.openGL = true }
                    }
                }
            }
        }
    }

    private func create() {
        do { try store.create(project, analysisDir: workDir); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

/// The three steps of the new-game flow.
struct FlowSteps: View {
    let current: Int
    private let names = ["Gioco", "Analisi", "Report"]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { i in
                HStack(spacing: 4) {
                    Image(systemName: i < current ? "checkmark.circle.fill" : (i == current ? "\(i + 1).circle.fill" : "\(i + 1).circle"))
                        .foregroundStyle(i <= current ? Color.accentColor : .secondary)
                    Text(names[i]).font(.caption).foregroundStyle(i == current ? .primary : .secondary)
                }
                if i < names.count - 1 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
            }
        }
    }
}

/// The feasibility report: verdict, factors, imports.
struct ReportView: View {
    let analysis: Analysis
    @State private var showMissing = false

    private var color: Color {
        switch analysis.verdict {
        case "Facile": return .green
        case "Media": return .yellow
        case "Difficile": return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    Circle().stroke(color.opacity(0.2), lineWidth: 10)
                    Circle().trim(from: 0, to: CGFloat(analysis.score) / 100).stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(analysis.score)").font(.title.bold()).monospacedDigit()
                        Text("/100").font(.caption2).foregroundStyle(.secondary)
                    }
                }.frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(analysis.verdict).font(.title2.bold()).foregroundStyle(color)
                    Text(analysis.verdictDetail).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        tag(analysis.kindLabel ?? analysis.kind)
                        if let e = analysis.engine { tag(e) }
                        ForEach(analysis.graphics ?? [], id: \.self) { tag($0) }
                        if let mb = analysis.stats?.sizeMb { tag(String(format: "%.0f MB", mb)) }
                        if let f = analysis.stats?.functions, f > 0 { tag("\(f) funzioni") }
                    }
                }
            }
            if let b = analysis.binary {
                Text(b).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
            GroupBox("Fattori") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sortedFactors, id: \.self) { f in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: icon(f.severity)).foregroundStyle(sevColor(f.severity)).frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.title).font(.headline)
                                Text(f.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if f.impact > 0 { Text("−\(Int(f.impact.rounded()))").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        }
                    }
                }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let imp = analysis.imports, imp.total > 0 {
                GroupBox("Funzioni importate") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            ProgressView(value: imp.coverage, total: 100).tint(imp.coverage > 95 ? .green : imp.coverage > 80 ? .yellow : .orange)
                            Text("\(imp.implemented)/\(imp.total) (\(Int(imp.coverage))%)").monospacedDigit()
                        }
                        ForEach(imp.dlls, id: \.self) { d in
                            HStack {
                                Text(d.name).font(.callout.monospaced())
                                Text(d.system ? "sistema" : (d.bundled ? "del gioco" : "esterna")).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(d.missing == 0 ? "\(d.count) ✓" : "\(d.count - d.missing)/\(d.count)").font(.callout.monospacedDigit())
                                    .foregroundStyle(d.missing == 0 ? .green : .orange)
                            }
                        }
                        if !imp.missing.isEmpty {
                            DisclosureGroup("Funzioni mancanti (\(imp.missing.count))", isExpanded: $showMissing) {
                                Text(imp.missing.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.padding(6)
                }
            }
            if let eps = analysis.entryPoints, !eps.isEmpty {
                GroupBox("Possibili punti d'ingresso del motore") {
                    Text(eps.joined(separator: "  ·  ")).font(.caption.monospaced()).textSelection(.enabled).padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var sortedFactors: [Analysis.Factor] {
        let order = ["block": 0, "hard": 1, "warn": 2, "info": 3, "ok": 4]
        return analysis.factors.sorted { (order[$0.severity] ?? 9) < (order[$1.severity] ?? 9) }
    }
    private func tag(_ s: String) -> some View {
        Text(s).font(.caption).padding(.horizontal, 7).padding(.vertical, 2).background(Color.secondary.opacity(0.14), in: Capsule())
    }
    private func icon(_ s: String) -> String {
        ["ok": "checkmark.circle.fill", "info": "info.circle.fill", "warn": "exclamationmark.triangle.fill",
         "hard": "exclamationmark.octagon.fill", "block": "xmark.octagon.fill"][s] ?? "circle"
    }
    private func sevColor(_ s: String) -> Color {
        ["ok": Color.green, "info": .blue, "warn": .yellow, "hard": .orange, "block": .red][s] ?? .secondary
    }
}
