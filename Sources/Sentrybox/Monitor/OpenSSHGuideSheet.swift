import AppKit
import SwiftUI
import SentryboxCore

/// Cómo activar OpenSSH en un Windows para tener terminal, archivos y monitor.
struct OpenSSHGuideSheet: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false
    @State private var result: Bool?
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Activar SSH en \(server.name)").font(Theme.font(.headlineSm))
            Text("Abre PowerShell como administrador en el servidor y pega las órdenes según su versión de Windows.")
                .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    block(title: "Windows Server 2019 o posterior, Windows 10 y 11", script: OpenSSHGuide.modernScript)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Windows Server 2016 y anteriores").font(Theme.font(.titleMd))
                        HStack(spacing: 4) {
                            Text("1. Descarga e instala el MSI de").font(Theme.font(.bodySm))
                            Link("Win32-OpenSSH (GitHub de Microsoft)", destination: OpenSSHGuide.legacyURL).font(Theme.font(.bodySm))
                        }
                        Text("2. Luego pega:").font(Theme.font(.bodySm))
                    }
                    block(title: nil, script: OpenSSHGuide.legacyScript)
                    Label("Si estás en su pantalla remota (VNC) de SentryBox, copia aquí y usa «Enviar portapapeles como texto escrito» del visor para pegarlo.",
                          systemImage: "lightbulb")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            if let result {
                Text(result ? "El puerto 22 ya responde. Configura SSH para usar terminal, archivos y monitor."
                            : "El puerto 22 sigue cerrado. Revisa que el servicio sshd esté iniciado y el firewall.")
                    .font(Theme.font(.bodySm)).foregroundStyle(result ? Theme.success : Theme.warning)
            }
            HStack {
                Button("Cerrar") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Spacer()
                if result == true {
                    Button("Configurar SSH") { dismiss(); model.editingServer = server }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button(checking ? "Comprobando…" : "Comprobar de nuevo") { Task { await check() } }
                        .buttonStyle(PrimaryButtonStyle()).disabled(checking)
                }
            }
        }
        .padding(24)
        .frame(width: 640, height: 560)
    }

    private func block(title: String?, script: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(Theme.font(.titleMd)) }
            ZStack(alignment: .topTrailing) {
                Text(script).font(Theme.font(.monoSm)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).padding(.trailing, 70)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.terminalSurface))
                Button(copied == script ? "Copiado" : "Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(script, forType: .string)
                    copied = script
                }
                .buttonStyle(SecondaryButtonStyle()).padding(8)
            }
        }
    }

    private func check() async {
        checking = true
        result = await PortProbe.isOpen(host: server.host, port: 22)
        checking = false
        if result == true { await model.refreshHealth(of: server) }
    }
}
