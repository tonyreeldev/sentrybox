import AppKit
import SentryboxCore
import SwiftUI

enum MenuBarIcon {
    static func symbol(worst: MetricLevel?) -> (name: String, color: Color?) {
        switch worst {
        case .critical: ("exclamationmark.octagon.fill", Theme.error)
        case .warning: ("exclamationmark.triangle.fill", Theme.warning)
        default: ("server.rack", nil)
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let s = MenuBarIcon.symbol(worst: model.menuLevel)
        Group {
            if let color = s.color {
                Image(systemName: s.name).symbolRenderingMode(.palette).foregroundStyle(color)
            } else {
                Image(systemName: s.name)
            }
        }
        .onAppear {
            model.installReveal(openWindow)
            model.startBackground()
        }
    }
}

extension AppModel {
    /// Vigilar no depende de la ventana: si la app arranca solo en la barra, el monitor empieza aquí
    /// (la primera vez espera a la bienvenida, que abre la ventana).
    func startBackground() {
        guard isDemo || !AppModel.shouldShowWelcome() else { return }
        unlockSecrets()
        monitor.start(model: self)
        // Servidores vigilados de antes de las alertas: el permiso se pide una vez al arrancar.
        Task { await requestNotificationPermissionIfNeeded() }
    }

    /// «Abrir SentryBox» y el clic en una notificación: vuelve el Dock y la ventana principal.
    func installReveal(_ openWindow: OpenWindowAction) {
        onReveal = {
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate()
        }
    }
}

/// Menú de la barra: estado de los servidores vigilados y sus avisos.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var loginItem = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var alerts = model.alerts
        VStack(alignment: .leading, spacing: 8) {
            Text("SentryBox").font(Theme.font(.titleMd))
            ForEach(model.watchedServers) { server in row(server) }
            let active = model.alerts.rows(for: model.watchedServers)
            if !active.isEmpty {
                Divider()
                Text("Avisos activos").font(Theme.font(.labelMd)).foregroundStyle(Theme.onSurfaceVariant)
                ForEach(active) { row in
                    Text("\(row.server.name) · \(AlertText.menuLine(row.alert, now: Date()))")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.error)
                }
            }
            if model.alerts.notificationsDisabled {
                Text("Notificaciones desactivadas en Ajustes del Sistema")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
            }
            Divider()
            Button("Abrir SentryBox") { model.onReveal() }
            Toggle("Silenciar avisos", isOn: $alerts.silenced)
            Toggle("Abrir al iniciar sesión", isOn: Binding(get: { loginItem }, set: { on in
                do { try LoginItem.set(on); loginItem = LoginItem.isEnabled; loginError = nil }
                catch { loginError = error.localizedDescription; loginItem = LoginItem.isEnabled }
            }))
            if let loginError { Text(loginError).font(Theme.font(.bodySm)).foregroundStyle(Theme.error) }
            Divider()
            Button("Salir de SentryBox") { NSApp.terminate(nil) }
        }
        .padding(12)
        .frame(width: 340)
        .onAppear { loginItem = LoginItem.isEnabled; model.installReveal(openWindow) }
        .task { await model.alerts.refreshPermission() }
    }

    @ViewBuilder private func row(_ server: Server) -> some View {
        let state = model.monitor.state[server.id] ?? .idle
        let sample = model.monitor.history[server.id]?.latest
        let alert = !(model.alerts.active[server.id] ?? [:]).isEmpty
        HStack(spacing: 8) {
            Circle().fill(alert ? Theme.error : (state == .live ? Theme.success : Theme.outline)).frame(width: 8, height: 8)
            Text(server.name).font(Theme.font(.bodyMd)).lineLimit(1)
            Spacer()
            Group {
                if let a = model.alerts.active[server.id]?[.unreachable] {
                    Text(AlertText.menuLine(a, now: Date()))
                } else if case .error(let m) = state {
                    Text(m).lineLimit(1)
                } else if let s = sample {
                    Text("CPU \(MonitorFormat.percent(s.cpuPercent))  RAM \(MonitorFormat.percent(s.memPercent))"
                         + (s.fullestDisk.map { "  Disco \(MonitorFormat.percent($0.percent))" } ?? ""))
                } else {
                    Text("esperando datos…")
                }
            }
            .font(Theme.monitorFont(10, weight: .medium, mono: true)).foregroundStyle(Theme.onSurfaceVariant)
        }
    }
}
