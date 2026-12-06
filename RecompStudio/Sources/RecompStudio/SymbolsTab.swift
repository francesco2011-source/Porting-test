import SwiftUI

// MARK: - Symbols (mac32)

struct SymbolsTab: View {
    let project: Project
    @State private var symbols: [String] = []
    @State private var filter = ""
    @State private var loading = false

    private var shown: [String] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        let list = f.isEmpty ? symbols : symbols.filter { $0.localizedCaseInsensitiveContains(f) }
        return Array(list.prefix(3000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Le funzioni dell'eseguibile originale. Cerca i punti d'ingresso del motore (es. «Init», «Frame», «Update», «Main») da chiamare negli hook di game32.c con guest_func(\"_Nome\").")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Filtra (es. Engine, Init, Frame, Render)", text: $filter).textFieldStyle(.roundedBorder)
                Text("\(shown.count) / \(symbols.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            List(shown, id: \.self) { s in
                Text(s).font(.body.monospaced()).textSelection(.enabled)
                    .contextMenu {
                        if let name = s.split(separator: " ").last {
                            Button("Copia guest_func(\"\(name)\")") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("guest_func(\"\(name)\")", forType: .string)
                            }
                        }
                    }
            }
        }
        .padding(24)
        .task { await load() }
    }

    private func load() async {
        guard symbols.isEmpty else { return }
        loading = true
        let bin = project.folder.appendingPathComponent("orig.bin").path
        let out = await Task.detached { Runner.capture("nm -n -arch i386 \(sh(bin)) 2>/dev/null | grep -E ' [Tt] '").output }.value
        symbols = out.split(separator: "\n").map(String.init)
        loading = false
    }
}
