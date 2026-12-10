import AppKit
import SentryboxCore
import SentryboxVNC
import SwiftUI

/// Pestaña de pantalla remota (spec 6.3).
struct VNCTab: View {
    let tab: TerminalTabItem
    /// true cuando se muestra en su propia ventana.
    var inOwnWindow = false
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    private var serverID: UUID? {
        if case .vnc(let id) = tab.kind { return id }
        return nil
    }

    var body: some View {
        if let serverID, let server = model.server(serverID) {
            content(model.vncSessions.session(for: tab, serverID: serverID, model: model), server: server)
        } else {
            Text("El servidor ya no existe.").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
        }
    }

    @ViewBuilder
    private func content(_ session: VNCSession, server: Server) -> some View {
        @Bindable var session = session
        VStack(spacing: 0) {
            toolbar(session, server: server)
            ZStack {
                if session.detached && !inOwnWindow {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.on.rectangle").font(.system(size: 30)).foregroundStyle(Theme.outline)
                        Text("Abierta en una ventana propia").font(Theme.font(.headlineSm))
                        Button("Traer aquí") {
                            dismissWindow(id: "vnc", value: tab.id)
                            session.detached = false
                        }.buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    VNCHost(session: session, inOwnWindow: inOwnWindow)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                }
                if session.state == .connecting {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Conectando con \(server.host)…").font(Theme.font(.bodyMd))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerHigh))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if case .ended(let message) = session.state {
                endedBar(session, server: server, message: message)
            }
        }
        .padding(inOwnWindow ? 8 : 16)
        .sheet(isPresented: hostKeyShown(session)) {
            if case .confirmHostKey(_, let display, let changed) = session.state {
                VNCHostKeySheet(serverName: server.name, address: "\(server.host):\(server.vnc?.port ?? 5900)",
                                fingerprint: display, changed: changed,
                                onTrust: { session.trustHostKey() }, onCancel: { session.rejectHostKey() })
            }
        }
        .sheet(isPresented: credentialsShown(session)) {
            if case .needsCredentials(let userRequired) = session.state {
                VNCCredentialsSheet(serverName: server.name, userRequired: userRequired, initialUser: server.vnc?.user ?? "",
                                    onConnect: { password, user, save in
                                        if save { model.saveVNCPassword(server.id, password, user: user) }
                                        session.connect(password: password, user: user)
                                    },
                                    onCancel: { session.state = .ended("Conexión cancelada") })
            }
        }
    }

    private func hostKeyShown(_ session: VNCSession) -> Binding<Bool> {
        Binding(get: { if case .confirmHostKey = session.state { true } else { false } },
                set: { shown in if !shown, case .confirmHostKey = session.state { session.rejectHostKey() } })
    }

    private func credentialsShown(_ session: VNCSession) -> Binding<Bool> {
        Binding(get: { if case .needsCredentials = session.state { true } else { false } },
                set: { shown in
                    if !shown, case .needsCredentials = session.state { session.state = .ended("Conexión cancelada") }
                })
    }

    // MARK: Barra

    private func toolbar(_ session: VNCSession, server: Server) -> some View {
        @Bindable var session = session
        return HStack(spacing: 10) {
            StatusDot(status: model.status(server))
            Text(server.name).font(Theme.font(.labelLg))
            Text(server.host).font(Theme.font(.bodySm).monospaced()).foregroundStyle(Theme.onSurfaceVariant)
            if !session.desktopName.isEmpty {
                Text(session.desktopName).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant).lineLimit(1)
            }
            if session.state == .connected {
                Label(session.encrypted ? "cifrado" : "sin cifrar", systemImage: session.encrypted ? "lock.fill" : "lock.open")
                    .font(Theme.font(.bodySm))
                    .foregroundStyle(session.encrypted ? Theme.success : Theme.warning)
                    .help(session.encrypted ? "La sesión va cifrada" : "La pantalla viaja sin cifrar: úsalo en la red local o por VPN")
            }
            if let ms = model.health[server.id]?.latencyMs {
                Text("\(ms) ms").font(Theme.font(.bodySm).monospaced()).foregroundStyle(Theme.onSurfaceVariant)
            }
            Spacer()
            Menu("Ajustar") {
                Picker("Escala", selection: $session.scale) {
                    Text("Ajustar a la ventana").tag(VNCScale.fit)
                    Text("Tamaño real (1:1)").tag(VNCScale.actual)
                }
                Picker("Calidad", selection: $session.quality) {
                    Text("Automática").tag(QualityMode.automatic)
                    Text("Máxima").tag(QualityMode.best)
                    Text("Rápida").tag(QualityMode.fast)
                }
            }
            .fixedSize()
            Button("⌃⌥⌦") { session.sendCtrlAltDel() }
                .help("Enviar Ctrl+Alt+Supr")
                .disabled(session.state != .connected)
            Menu {
                Button("Enviar portapapeles como texto escrito") { session.typeClipboard() }
            } label: {
                Image(systemName: "doc.on.clipboard")
            }
            .fixedSize()
            .disabled(session.state != .connected)
            .help("Portapapeles")
            Button { session.view.window?.toggleFullScreen(nil) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .help("Pantalla completa")
            if !inOwnWindow && !session.detached {
                Button {
                    session.detached = true
                    openWindow(id: "vnc", value: tab.id)
                } label: { Image(systemName: "rectangle.on.rectangle") }
                .help("Abrir en ventana propia")
            }
        }
        .buttonStyle(.borderless)
        .padding(.bottom, 10)
    }

    // MARK: Fin de sesión

    private func endedBar(_ session: VNCSession, server: Server, message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle").foregroundStyle(Theme.onSurfaceVariant)
            Text("Sesión terminada: \(message)").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(2)
            Spacer()
            Button("Cerrar pestaña") { model.closeTab(tab.id) }.buttonStyle(SecondaryButtonStyle())
            if session.unsupportedSecurity, let viewer = externalViewer {
                Button("Abrir con \(viewer.displayName)") { model.openVNCExternally(server, viewer: viewer) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if session.wrongPassword {
                Button("Escribir contraseña") { session.state = .needsCredentials(userRequired: server.vnc?.user != nil) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button("Reconectar") { model.reconnect(tab.id) }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(.top, 10)
    }

    /// Visor externo instalado que habla el cifrado de RealVNC.
    private var externalViewer: VNCViewer? {
        let installed = Set(VNCViewer.allCases.filter { AppModel.appURL($0) != nil })
        guard let viewer = VNCDetect.suggestedViewer(for: .realVNC, installed: installed), installed.contains(viewer) else { return nil }
        return viewer
    }
}

/// Monta la VNCView de la sesión (la misma vista se mueve entre la pestaña y la ventana propia).
struct VNCHost: NSViewRepresentable {
    let session: VNCSession
    var inOwnWindow = false

    /// Una NSView solo puede estar en un sitio: la pestaña si está acoplada, la ventana propia si no.
    static func holdsView(inOwnWindow: Bool, detached: Bool) -> Bool { inOwnWindow == detached }

    func makeNSView(context: Context) -> VNCContainer {
        let container = VNCContainer()
        attach(container)
        return container
    }

    func updateNSView(_ container: VNCContainer, context: Context) {
        attach(container)
    }

    private func attach(_ container: VNCContainer) {
        // La pestaña no recupera la vista mientras está en su ventana propia (ni al revés).
        guard Self.holdsView(inOwnWindow: inOwnWindow, detached: session.detached) else { return }
        session.view.fit = session.scale == .fit
        container.show(session.view)
        container.needsLayout = true
        let view = session.view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }
}

/// Ventana propia de una pestaña VNC.
struct VNCWindowView: View {
    let tabID: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let tabID, let tab = model.tabs.first(where: { $0.id == tabID }) {
                VNCTab(tab: tab, inOwnWindow: true)
                    .onDisappear { model.vncSessions.existing(tabID)?.detached = false }
            } else {
                Text("La pestaña ya se cerró.").foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(Theme.surface)
    }
}
