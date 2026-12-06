import SwiftUI

/// The build and run logs, turned into readable errors by the engine (rs.py).
struct ErrorsTab: View {
    @EnvironmentObject var runner: Runner
    let project: Project
    let refresh: Int
    @State private var source = 0
    @State private var showInfo = false
    @State private var filter = ""

    var body: some View {
        let st = ProjectState(project: project)
        let report = source == 0 ? st.buildErrors : st.runErrors
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("", selection: $source) {
                    Text("Build").tag(0)
                    Text("Ultimo test").tag(1)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                TextField("Cerca", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Toggle("Mostra info", isOn: $showInfo).toggleStyle(.checkbox)
                Spacer()
                Button("ERRORS.md") { NSWorkspace.shared.open(project.folder.appendingPathComponent(".recomp/ERRORS.md")) }
                Button("Log grezzo") {
                    let f = source == 0 ? project.folder.appendingPathComponent(".recomp/build.log")
                                        : (st.history.last.map { project.folder.appendingPathComponent(".recomp/runs/\($0.time)/run.log") } ?? project.logFile)
                    NSWorkspace.shared.open(f)
                }
            }
            if let report {
                if !report.note.isEmpty { Text(report.note).font(.callout).foregroundStyle(.secondary) }
                let items = report.errors.filter { (showInfo || $0.severity != "info") && (filter.isEmpty || ($0.title + $0.category + $0.where).localizedCaseInsensitiveContains(filter)) }
                if items.isEmpty {
                    ContentUnavailableView(source == 0 ? "Nessun errore di build" : "Nessun errore nell'ultimo test", systemImage: "checkmark.circle")
                } else {
                    counts(report)
                    List(items) { e in ErrorRow(e: e) }
                        .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            } else {
                ContentUnavailableView(source == 0 ? "Nessuna build ancora" : "Nessun test ancora", systemImage: "doc.text",
                                       description: Text(source == 0 ? "Compila dalla scheda Build." : "Avvia un test dalla scheda Fix & test."))
            }
        }
        .padding(24)
        .onAppear { if st.buildErrors?.status == 0, st.runErrors != nil { source = 1 } }
    }

    private func counts(_ r: ErrorReport) -> some View {
        HStack(spacing: 8) {
            ForEach(["blocker", "error", "warning"], id: \.self) { s in
                let n = r.errors.filter { $0.severity == s }.count
                if n > 0 {
                    Text("\(n) \(["blocker": "bloccanti", "error": "errori", "warning": "avvisi"][s] ?? s)").font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((s == "warning" ? Color.orange : Color.red).opacity(0.15), in: Capsule())
                }
            }
        }
    }
}

struct ErrorRow: View {
    let e: ErrorReport.Item
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(e.category.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
                Text(e.title).font(.callout.monospaced()).textSelection(.enabled).lineLimit(open ? nil : 1)
                Spacer()
                if e.count > 1 { Text("×\(e.count)").font(.caption).foregroundStyle(.secondary) }
                Button { open.toggle() } label: { Image(systemName: open ? "chevron.up" : "chevron.down") }.buttonStyle(.plain)
            }
            if open {
                if !e.where.isEmpty { Text("Dove: \(e.where)").font(.caption.monospaced()).textSelection(.enabled) }
                if !e.detail.isEmpty { Text(e.detail).font(.caption).textSelection(.enabled) }
                if !e.hint.isEmpty {
                    Label(e.hint, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !e.raw.isEmpty {
                    Text(e.raw.joined(separator: "\n")).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }
                Button("Copia") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(([e.title, e.where, e.hint] + e.raw).filter { !$0.isEmpty }.joined(separator: "\n"), forType: .string)
                }.controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { open.toggle() }
    }

    private var icon: String {
        ["blocker": "xmark.octagon.fill", "error": "xmark.circle.fill", "warning": "exclamationmark.triangle.fill"][e.severity] ?? "info.circle"
    }
    private var color: Color { ["blocker": Color.red, "error": .red, "warning": .orange][e.severity] ?? .blue }
}
