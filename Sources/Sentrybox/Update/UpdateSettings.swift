import SentryboxCore
import SwiftUI

/// Sección «Actualizaciones» de Ajustes.
struct UpdateSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var updater = model.updater
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(text: "Actualizaciones")
            Toggle("Descargar las versiones nuevas e instalarlas al cerrar", isOn: $updater.enabled)
                .toggleStyle(.switch).tint(Theme.primary).disabled(!updater.isAvailable)
            HStack(spacing: 8) {
                Text(Self.statusText(updater.state, current: updater.currentVersion))
                    .font(Theme.font(.bodySm)).foregroundStyle(Self.statusColor(updater.state))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if case .ready = updater.state {
                    Button("Reiniciar y actualizar") { updater.restartAndInstall(model: model) }
                        .buttonStyle(PrimaryButtonStyle())
                } else if updater.isAvailable {
                    Button("Buscar ahora") { Task { await model.checkForUpdatesManually() } }
                        .buttonStyle(SecondaryButtonStyle()).disabled(updater.state == .checking)
                }
            }
            Text("SentryBox busca al abrir y cada 24 h en github.com/tonyreeldev/sentrybox. Solo instala versiones firmadas con el mismo certificado que esta.")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
        }
    }

    static func statusText(_ state: Updater.State, current: AppVersion?) -> String {
        let v = current?.description ?? "?"
        return switch state {
        case .unavailable(let why): why
        case .idle: "Versión \(v)."
        case .checking: "Buscando…"
        case .upToDate(let d): "Versión \(v): es la última (revisado a las \(d.formatted(date: .omitted, time: .shortened)))."
        case .downloading(let n): "Descargando la versión \(n)…"
        case .ready(let r, _): "La versión \(r.version) está lista: se instala al cerrar SentryBox."
        case .failed(let why): "No se pudo actualizar: \(why)."
        }
    }

    static func statusColor(_ state: Updater.State) -> Color {
        switch state {
        case .ready: Theme.success
        case .failed: Theme.error
        default: Theme.onSurfaceVariant
        }
    }
}
