import SwiftUI
import UniformTypeIdentifiers

struct NewProjectSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var picked: URL?
    @State private var kind: BinaryKind?
    @State private var project = Project()
    @State private var error: String?
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Nuovo gioco").font(.title.bold())
            if !Paths.frameworkReady {
                Label("Recomp-Framework non è ancora scaricato: completa prima la Configurazione.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            dropZone
            if let kind, picked != nil {
                Label(kind.label, systemImage: kind.supported ? "checkmark.seal.fill" : "xmark.octagon.fill")
                    .foregroundStyle(kind.supported ? .green : .red)
                if kind == .win32 {
                    Text("I giochi Windows a 32 bit usano il target sperimentale win32 del framework, che va configurato a mano (vedi win32/win32.mk). Cerca la versione a 64 bit del gioco, se esiste.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if kind.supported { details }
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Crea progetto") { create() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!(kind?.supported ?? false) || !Paths.frameworkReady || project.appName.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 620)
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: picked == nil ? "square.and.arrow.down.on.square" : "doc.fill").font(.system(size: 34)).foregroundStyle(.secondary)
            if let picked {
                Text(picked.lastPathComponent).font(.headline)
                Text(picked.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else {
                Text("Trascina qui l'eseguibile del gioco").font(.headline)
                Text("Il file .exe (Windows 64-bit) oppure l'app Mac Intel 32-bit").font(.caption).foregroundStyle(.secondary)
            }
            Button(picked == nil ? "Scegli file…" : "Cambia file…") { choose() }
        }
        .frame(maxWidth: .infinity).padding(20)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
            .foregroundStyle(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let pr = providers.first else { return false }
            _ = pr.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in self.use(url) } }
            }
            return true
        }
    }

    private var details: some View {
        Form {
            TextField("Nome del gioco", text: $project.name)
                .onChange(of: project.name) { _, _ in project.rederiveNames() }
            LabeledContent("Cartella progetto", value: project.appName)
            LabeledContent("Identificativo app", value: project.bundleID)
            if project.target == .win64 {
                LabeledContent("Cartella del gioco", value: project.gameFolder)
                if project.steamAppID != 0 { LabeledContent("Steam App ID", value: String(project.steamAppID)) }
                Toggle("Il gioco usa OpenGL (non Vulkan)", isOn: $project.openGL)
                    .help("I giochi OpenGL non hanno bisogno del driver Vulkan: si salta il passaggio più lungo.")
            } else {
                LabeledContent("Sezione __text", value: "0x\(project.textLo) – 0x\(project.textHi)")
                LabeledContent("Dominio preferenze", value: project.prefsDomain)
            }
        }
        .formStyle(.grouped)
        .frame(height: project.target == .win64 ? 260 : 220)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Scegli il file .exe del gioco o la sua app Mac"
        if panel.runModal() == .OK, let u = panel.url { use(u) }
    }

    private func use(_ url: URL) {
        error = nil
        var exe = url.resolvingSymlinksInPath()
        if exe.pathExtension == "app" {
            guard let e = GameDiscovery.executable(ofApp: exe) else { error = "Eseguibile non trovato dentro l'app."; return }
            exe = e
        }
        picked = exe
        let k = BinaryInspector.inspect(exe)
        kind = k
        var p = Project()
        if k.supported { p.derive(from: exe, kind: k) }
        project = p
    }

    private func create() {
        do { try store.create(project); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
