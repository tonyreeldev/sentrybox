import SentryboxCore
import SwiftUI

struct ServerDetail: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var showSSHGuide = false

    var body: some View {
        let health = model.health[server.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: server.os == .windows ? "pc" : "server.rack")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.secondaryContainer))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(server.name).font(Theme.font(.headlineMd)).foregroundStyle(Theme.onSurface)
                                OSBadge(os: server.os)
                                if !server.group.isEmpty {
                                    Badge(text: server.group, color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
                                }
                            }
                            Text(server.addressLine).font(Theme.font(.monoMd)).foregroundStyle(Theme.onSurfaceVariant)
                        }
                        Spacer()
                        Button("Editar") { model.editingServer = server }.buttonStyle(SecondaryButtonStyle())
                    }

                    HStack(spacing: 8) {
                        StatusDot(status: model.status(server))
                        Text(statusText(health)).font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                    }

                    Rectangle().fill(Theme.outlineVariant).frame(height: 1)

                    HStack(spacing: 10) {
                        if server.ssh != nil {
                            Button { Task { await model.openSSH(server) } } label: {
                                Label("Conectar", systemImage: "terminal")
                            }.buttonStyle(PrimaryButtonStyle())
                            Button { Task { await model.openFiles(server) } } label: {
                                Label("Archivos", systemImage: "folder")
                            }.buttonStyle(SecondaryButtonStyle())
                        }
                        if server.vnc != nil {
                            Button { model.openVNC(server) } label: {
                                Label("Pantalla remota", systemImage: "display")
                            }.buttonStyle(server.ssh == nil ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
                        }
                        if server.rdp != nil {
                            Button { model.openRDP(server) } label: {
                                Label("Escritorio remoto", systemImage: "pc")
                            }.buttonStyle(server.ssh == nil && server.vnc == nil ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
                        }
                        if server.ssh == nil, health?.sshPortOpen == true {
                            Button { model.editingServer = server } label: {
                                Label("Configurar SSH", systemImage: "plus.circle")
                            }.buttonStyle(SecondaryButtonStyle())
                        }
                    }

                    if !server.accessLines.isEmpty {
                        Rectangle().fill(Theme.outlineVariant).frame(height: 1)
                        // Identidad por servidor: al cambiar de servidor las contraseñas vuelven a ocultarse.
                        AccessList(server: server).id(server.id)
                    }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLowest))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))

                if server.ssh != nil {
                    MonitorPanel(server: server)
                }
                if server.ssh == nil, server.os == .windows, health?.sshPortOpen != true {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.path.ecg").foregroundStyle(Theme.onSurfaceVariant)
                        Text("Monitor no disponible: este servidor no tiene SSH.")
                            .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                        Button("Cómo activarlo") { showSSHGuide = true }.buttonStyle(.link).font(Theme.font(.bodySm))
                    }
                }

                if server.ssh == nil, health?.sshPortOpen == true {
                    Text("Este servidor responde en el puerto 22: si configuras SSH tendrás terminal, archivos y monitor.")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .sheet(isPresented: $showSSHGuide) { OpenSSHGuideSheet(server: server).environment(model) }
    }

    private func statusText(_ health: ServerHealth?) -> String {
        if model.openSSHServerIDs.contains(server.id) { return "Sesión SSH abierta" }
        guard let health else { return "Comprobando…" }
        guard let port = server.primaryPort else { return health.reachable ? "Responde" : "Sin respuesta" }
        guard health.reachable else { return "Sin respuesta en el puerto \(port)" }
        return "En línea · responde en el puerto \(port)" + (health.latencyMs.map { " en \($0) ms" } ?? "")
    }
}

/// «Accesos»: un acceso por línea; las que tienen contraseña guardada llevan un ojo para verla.
struct AccessList: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var shown: [SecretKind: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ACCESOS").font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
            ForEach(server.accessLines, id: \.text) { line in
                HStack(spacing: 8) {
                    Text(line.text).font(Theme.font(.monoMd)).foregroundStyle(Theme.onSurface).textSelection(.enabled)
                    if let kind = line.secret {
                        let isShown = shown[kind] != nil
                        Button { toggle(kind) } label: {
                            Image(systemName: isShown ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(isShown ? Theme.primary : Theme.onSurfaceVariant)
                        .help(isShown ? "Ocultar la contraseña" : "Mostrar la contraseña")
                        .accessibilityLabel(isShown ? "Ocultar la contraseña" : "Mostrar la contraseña")
                        if let secret = shown[kind] {
                            Text(secret).font(Theme.font(.monoMd)).foregroundStyle(Theme.primary).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ kind: SecretKind) {
        if shown[kind] != nil { shown[kind] = nil; return }
        shown[kind] = Self.revealText(try? model.secrets.get(Keychain.account(server.id, kind)))
    }

    /// Lo que se muestra al pulsar el ojo.
    static func revealText(_ secret: String??) -> String {
        if case .some(.some(let value)) = secret, !value.isEmpty { return value }
        return "(no hay contraseña guardada)"
    }
}

struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
