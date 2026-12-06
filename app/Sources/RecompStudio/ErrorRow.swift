import SwiftUI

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
