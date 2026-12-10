import SentryboxCore
import SwiftUI

/// Respaldos del archivo (.bak … .bak.4): restaurar al editor o comparar.
struct BackupsPanel: View {
    let editor: EditorSession
    let isWindows: Bool
    var onCompare: (RemoteEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Respaldos").font(Theme.font(.labelLg))
            if editor.backups.isEmpty {
                Text("Todavía no hay respaldos. Se crea uno cada vez que guardas (se guardan los 5 últimos).")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(editor.backups) { b in
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.name).font(Theme.font(.monoSm))
                    Text("\(FileListFormat.modified(b.modified)) · \(FileListFormat.size(b))")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    HStack {
                        Button("Restaurar") { Task { await editor.restore(b) } }
                            .help("Pone este contenido en el editor; no se guarda hasta que pulses Guardar")
                        Button("Comparar") { onCompare(b) }
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surfaceContainer))
            }
            if isWindows {
                Text("En Windows, los permisos del respaldo los decide la carpeta.")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .frame(width: 240)
        .background(Theme.surfaceContainerLow)
    }
}
