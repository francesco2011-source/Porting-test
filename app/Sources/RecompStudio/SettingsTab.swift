import SwiftUI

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
                Section("Avvio") {
                    TextField("Argomenti sempre passati al gioco", text: Binding(get: { p.extraArgs ?? "" }, set: { p.extraArgs = $0.isEmpty ? nil : $0 }))
                }
                if let mods = p.modules, !mods.isEmpty {
                    Section("DLL del gioco tradotte con l'exe") {
                        ForEach(mods, id: \.name) { m in
                            LabeledContent(m.dll) { Text("0x\(m.rebase)").font(.caption.monospaced()).foregroundStyle(.secondary) }
                        }
                    }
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
