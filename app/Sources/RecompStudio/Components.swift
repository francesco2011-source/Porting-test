import SwiftUI
import UniformTypeIdentifiers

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


/// A coloured status dot with a label.
struct StatusBadge: View {
    let ok: Bool
    let text: String
    var bad = false
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(bad ? Color.red : ok ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            Text(text).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

/// The run log, folded away under a progress bar or a result.
struct LogDisclosure: View {
    @EnvironmentObject var runner: Runner
    @State private var open = false
    var body: some View {
        DisclosureGroup("Dettagli", isExpanded: $open) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(runner.lines.suffix(400)) { l in
                            Text(l.text.isEmpty ? " " : l.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(l.kind == .err ? Color.red : l.kind == .ok ? Color.green : l.kind == .cmd ? Color.secondary : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading).id(l.id)
                        }
                    }.textSelection(.enabled).padding(6)
                }
                .frame(height: 170)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: runner.lines.last?.id) { _, id in if let id { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
        .font(.caption)
    }
}

enum Check: Equatable { case none, busy(String), ok(String), bad(String) }

/// "2026-12-06T09:39:47" or "20261206-093947" → "6/12 09:39".
func prettyTime(_ t: String) -> String {
    let d = t.filter(\.isNumber)
    guard d.count >= 12 else { return t }
    let c = Array(d)
    let day = Int(String(c[6...7])) ?? 0, mon = Int(String(c[4...5])) ?? 0
    return "\(day)/\(mon) \(String(c[8...9])):\(String(c[10...11]))"
}

/// A titled card: the building block of every page.
struct Card<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(title, systemImage: symbol).font(.headline)
        }
    }
}
