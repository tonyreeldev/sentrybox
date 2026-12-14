import SentryboxCore
import SwiftUI

/// Textos y cifras de Inicio (separados de la vista para probarlos).
enum HomeSummary {
    static func greeting(for date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case ..<6: "Buenas noches"
        case ..<12: "Buenos días"
        case ..<20: "Buenas tardes"
        default: "Buenas noches"
        }
    }

    /// «Lunes, 14 de diciembre».
    static func today(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.timeZone = timeZone
        f.dateFormat = "EEEE, d 'de' MMMM"
        let text = f.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Servidores que no responden, por nombre.
    static func attention(_ servers: [Server], status: (Server) -> ServerStatus) -> [Server] {
        servers.filter { status($0) == .offline }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func sessionDetail(_ tab: TerminalTabItem) -> String {
        switch tab.kind {
        case .local: "Terminal local"
        case .ssh: "Terminal SSH"
        case .vnc: "Pantalla remota (VNC)"
        case .files: "Archivos (SFTP)"
        }
    }
}

/// Inicio: lo que se ve sin servidor ni pestaña elegidos.
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let servers = model.servers
        let online = model.onlineCount(servers)
        let attention = HomeSummary.attention(servers, status: model.status)
        let alerts = model.alerts.rows(for: model.watchedServers)
        let watched = model.watchedServers.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(now: now)

                if servers.isEmpty {
                    firstUse
                } else {
                    HStack(spacing: 10) {
                        figure("SERVIDORES", servers.count, Theme.onSurface)
                        figure("EN LÍNEA", online, Theme.success)
                        figure("SIN RESPUESTA", attention.count, attention.isEmpty ? Theme.onSurface : Theme.error)
                        figure("VIGILADOS", watched.count, Theme.primary)
                    }

                    if alerts.isEmpty && attention.isEmpty {
                        card {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.shield").font(.system(size: 18)).foregroundStyle(Theme.success)
                                Text("Todo en orden: ningún aviso y todos los servidores comprobados responden.")
                                    .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurface)
                            }
                        }
                    }

                    if !alerts.isEmpty {
                        section("AVISOS ACTIVOS") {
                            ForEach(alerts) { row in
                                HomeRowButton(title: row.server.name, detail: AlertText.menuLine(row.alert, now: now),
                                              symbol: "exclamationmark.triangle", warning: true) { model.reveal(serverID: row.server.id) }
                            }
                        }
                    }
                    if !attention.isEmpty {
                        section("NECESITAN ATENCIÓN") {
                            ForEach(attention) { server in
                                HomeRowButton(title: server.name, detail: "No responde · \(server.host)",
                                              symbol: "bolt.horizontal.circle", warning: true) { model.reveal(serverID: server.id) }
                            }
                        }
                    }
                    if !watched.isEmpty {
                        section("VIGILADOS") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10, alignment: .top)], spacing: 10) {
                                ForEach(watched) { WatchedCard(server: $0) }
                            }
                        }
                    }
                    if !model.tabs.isEmpty {
                        section("SESIONES ABIERTAS") {
                            ForEach(model.tabs) { tab in
                                HomeRowButton(title: tab.title, detail: HomeSummary.sessionDetail(tab),
                                              symbol: tab.icon, warning: false) { model.selectedTabID = tab.id }
                            }
                        }
                    }
                    Text("Doble clic en una tarjeta de vigilado abre su terminal SSH. El botón «Inicio» de la barra de pestañas (⇧⌘H) siempre vuelve aquí.")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(now: Date) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HomeSummary.greeting(for: now)).font(Theme.font(.headlineLg))
                    .foregroundStyle(Theme.onSurface)
                Text(HomeSummary.today(now)).font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
            }
            Spacer()
            Button { model.showSwitcher = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Ir a servidor")
                    Badge(text: "⌘K", color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
                }
            }.buttonStyle(SecondaryButtonStyle()).help("Buscar un servidor y saltar a él")
            Button { model.newLocalTab() } label: {
                Label("Terminal local", systemImage: "apple.terminal")
            }.buttonStyle(SecondaryButtonStyle()).help("Nueva terminal local (⌘T)")
        }
    }

    private var firstUse: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "server.rack").font(.system(size: 36)).foregroundStyle(Theme.primary)
                Text("Agrega tu primer servidor").font(Theme.font(.headlineSm)).foregroundStyle(Theme.onSurface)
                Text("Trae los que ya usas desde ~/.ssh/config, Tabby, una clave o una nota, o créalo a mano: Linux por SSH, Windows por VNC o por Escritorio remoto.")
                    .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { model.showImport = true } label: {
                        Label("Importar servidores SSH", systemImage: "square.and.arrow.down")
                    }.buttonStyle(PrimaryButtonStyle())
                    Button("Linux (SSH)") { model.creatingServer = .linuxSSH }.buttonStyle(SecondaryButtonStyle())
                    Button("Windows (VNC)") { model.creatingServer = .windowsVNC }.buttonStyle(SecondaryButtonStyle())
                    Button("Windows (RDP)") { model.creatingServer = .windowsRDP }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private func figure(_ label: String, _ value: Int, _ color: Color) -> some View {
        card {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
                Text("\(value)").font(Theme.font(.headlineLg)).monospacedDigit()
                    .foregroundStyle(color)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
            content()
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLowest))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
    }
}

/// Fila de Inicio que lleva a un servidor o a una pestaña.
private struct HomeRowButton: View {
    let title: String
    let detail: String
    let symbol: String
    let warning: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15))
                    .foregroundStyle(warning ? Theme.error : Theme.primary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface)
                    Text(detail).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer()
                Image(systemName: "arrow.right").foregroundStyle(Theme.onSurfaceVariant)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: Theme.radius.md)
                .fill(hovering ? Theme.surfaceContainerHigh : Theme.surfaceContainer))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.md)
                .stroke(hovering ? Theme.primary : Theme.outlineVariant))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
    }
}

/// Tarjeta de un servidor vigilado con CPU, RAM y disco en vivo.
private struct WatchedCard: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let state = model.monitor.state[server.id] ?? .idle
        let latest = model.monitor.history[server.id]?.latest
        let stale = state != .live
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusDot(status: model.status(server))
                Text(server.name).font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface).lineLimit(1)
                Text(server.os == .windows ? "Windows" : "Linux").font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            }
            HStack(spacing: 0) {
                metric("CPU", latest?.cpuPercent, .cpu, stale)
                metric("RAM", latest?.memPercent, .ram, stale)
                metric("DISCO", latest?.fullestDisk?.percent, .disk, stale)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md)
            .fill(hovering ? Theme.surfaceContainerHigh : Theme.surfaceContainer))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md)
            .stroke(hovering ? Theme.primary : Theme.outlineVariant))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .onTapGesture(count: 2) { Task { await model.openSSH(server) } }
        .simultaneousGesture(TapGesture().onEnded { model.reveal(serverID: server.id) })
        .help(MonitorStyle.tooltip(state: state, latest: latest, updated: model.monitor.lastUpdate[server.id]))
    }

    private func metric(_ label: String, _ value: Double?, _ kind: MetricKind, _ stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
            Text(value.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(Theme.font(.monoMd)).monospacedDigit()
                .foregroundStyle(MonitorStyle.color(kind, percent: value, stale: stale))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
