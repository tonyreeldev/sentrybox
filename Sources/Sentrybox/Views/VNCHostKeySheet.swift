import SwiftUI

/// Huella de un servidor RealVNC (RA2): primera conexión o clave cambiada. Mismo estilo que HostKeySheet de SSH.
struct VNCHostKeySheet: View {
    let serverName: String
    let address: String
    let fingerprint: String
    let changed: Bool
    let onTrust: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: changed ? "exclamationmark.shield" : "checkmark.shield")
                    .font(.system(size: 26)).foregroundStyle(changed ? Theme.error : Theme.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(changed ? "La clave del servidor cambió" : "Primera conexión con \(serverName)")
                        .font(Theme.font(.headlineSm))
                    Text(address).font(Theme.font(.bodySm).monospaced()).foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            Text(changed
                 ? "La clave del servidor cambió. Si no reinstalaste el servidor, podría ser un ataque. Verifica la huella con quien lo administra antes de continuar."
                 : "Compara la firma con la que muestra RealVNC Server (Información del servidor) antes de confiar en ella. Se guardará para las próximas conexiones.")
                .font(Theme.font(.bodyMd))
                .foregroundStyle(changed ? Theme.onErrorContainer : Theme.onSurface)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(text: "Firma (como la muestra RealVNC)")
                Text(fingerprint).font(Theme.font(.bodySm).monospaced()).textSelection(.enabled)
                    .foregroundStyle(changed ? Theme.error : Theme.onSurface)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
            HStack {
                Spacer()
                Button("Cancelar", action: onCancel).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(changed ? "Reemplazar la huella y conectar" : "Confiar y conectar", action: onTrust)
                    .buttonStyle(PrimaryButtonStyle(destructive: changed))
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Theme.surface)
    }
}
