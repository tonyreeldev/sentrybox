import SentryboxCore
import SwiftUI

struct HostKeySheet: View {
    let prompt: HostKeyPrompt
    @Environment(AppModel.self) private var model

    var body: some View {
        let port = prompt.server.ssh?.port ?? 22
        let target = "\(prompt.server.name) (\(prompt.server.host):\(port))"
        VStack(alignment: .leading, spacing: 0) {
            switch prompt.status {
            case .changed(let type, let expected, let received, _):
                header(icon: "exclamationmark.shield", title: "La clave del servidor ha cambiado",
                       subtitle: "\(target) presentó una huella distinta a la guardada en known_hosts.", danger: true)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Esto ocurre si el servidor fue reinstalado o si alguien está interceptando la conexión. Verifica la huella con el administrador antes de continuar.")
                        .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurface)
                    VStack(alignment: .leading, spacing: 10) {
                        fingerprint("Huella esperada", expected, danger: false)
                        fingerprint("Huella recibida ahora (\(label(type)))", received, danger: true)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                }
                .padding(22)
                footer(note: "Conexión detenida por seguridad", cancel: "Cancelar conexión",
                       accept: "Actualizar clave y conectar", danger: true)
            case .unknown(let type, let fp, _):
                header(icon: "checkmark.shield", title: "Primera conexión a este servidor",
                       subtitle: "\(target) todavía no está en known_hosts.", danger: false)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Compara la huella con la del servidor antes de confiar en ella. Se guardará en ~/.ssh/known_hosts.")
                        .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurface)
                    fingerprint("Huella recibida (\(label(type)))", fp, danger: false)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                }
                .padding(22)
                footer(note: "", cancel: "Cancelar", accept: "Confiar y guardar clave", danger: false)
            default:
                EmptyView()
            }
        }
        .frame(width: 640)
        .background(Theme.surfaceContainerLowest)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.lg)
            .stroke(isChanged ? Theme.error : Theme.outlineVariant))
    }

    private var isChanged: Bool {
        if case .changed = prompt.status { return true }
        return false
    }

    private func label(_ type: String) -> String {
        switch type {
        case "ssh-ed25519": "ED25519"
        case "ssh-rsa": "RSA"
        default: type.hasPrefix("ecdsa") ? "ECDSA" : type
        }
    }

    private func header(icon: String, title: String, subtitle: String, danger: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 20))
                .foregroundStyle(danger ? Theme.onErrorContainer : Theme.primary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.font(.headlineSm))
                    .foregroundStyle(danger ? Theme.onErrorContainer : Theme.onSurface)
                Text(subtitle).font(Theme.font(.bodySm))
                    .foregroundStyle(danger ? Theme.onErrorContainer : Theme.onSurfaceVariant)
            }
            Spacer()
        }
        .padding(22)
        .background(danger ? Theme.errorContainer : Theme.surfaceContainerLow)
    }

    private func fingerprint(_ title: String, _ value: String, danger: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.font(.labelMd)).foregroundStyle(danger ? Theme.error : Theme.onSurfaceVariant)
            Text(value.isEmpty ? "(no disponible)" : value)
                .font(Theme.font(.monoSm)).textSelection(.enabled)
                .foregroundStyle(danger ? Theme.error : Theme.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: Theme.radius.default)
                    .fill(danger ? Theme.errorContainer : Theme.surfaceDim))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.default)
                    .stroke(danger ? Theme.error : Theme.outlineVariant))
        }
    }

    private func footer(note: String, cancel: String, accept: String, danger: Bool) -> some View {
        HStack(spacing: 10) {
            Text(note).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            Spacer()
            Button(cancel) { model.hostKeyPrompt = nil }
                .buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
            Button(accept) { Task { await model.acceptHostKey(prompt) } }
                .buttonStyle(PrimaryButtonStyle(destructive: danger))
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .overlay(alignment: .top) { Rectangle().fill(Theme.outlineVariant).frame(height: 1) }
    }
}
