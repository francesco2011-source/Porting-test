import SwiftUI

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
                        if let mb = analysis.stats?.sizeMb { tag(mb < 1 ? "< 1 MB" : String(format: "%.0f MB", mb)) }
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
