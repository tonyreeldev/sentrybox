import SentryboxCore
import SwiftUI

/// Diferencias unificadas, solo lectura.
struct DiffView: View {
    let title: String
    let lines: [LineDiff.Line]
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(Theme.font(.titleMd))
                Spacer()
                Text(summary).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                Button("Cerrar", action: onClose).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            if lines.allSatisfy({ if case .same = $0 { true } else { false } }) {
                Text("No hay diferencias").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(Theme.terminalSurface)
    }

    private var summary: String {
        var a = 0, r = 0
        for l in lines { if case .added = l { a += 1 } else if case .removed = l { r += 1 } }
        return "+\(a)  −\(r)"
    }

    private func row(_ line: LineDiff.Line) -> some View {
        let (prefix, text, fill): (String, String, Color) = switch line {
        case .same(let t): (" ", t, .clear)
        case .added(let t): ("+", t, Theme.secondary.opacity(0.16))
        case .removed(let t): ("-", t, Theme.fileArchive.opacity(0.16))
        }
        return HStack(spacing: 8) {
            Text(prefix).foregroundStyle(Theme.onSurfaceVariant).frame(width: 10)
            Text(text.isEmpty ? " " : text).foregroundStyle(Theme.onTerminalSurface).fixedSize()
            Spacer(minLength: 0)
        }
        .font(CodeFont.swiftUI)
        .padding(.horizontal, 10)
        .padding(.vertical, 1)
        .background(fill)
    }
}
