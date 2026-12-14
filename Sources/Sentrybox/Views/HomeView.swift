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

    /// Panel «En línea» (cuando no hay vigilados): los que responden; primero los que tienen el monitor en vivo.
    static func active(_ servers: [Server], status: (Server) -> ServerStatus, hasMonitor: (Server) -> Bool) -> [Server] {
        servers.filter { status($0).isOnline }
            .sorted {
                let (m0, m1) = (hasMonitor($0), hasMonitor($1))
                if m0 != m1 { return m0 }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    static func latency(_ status: ServerStatus) -> String? {
        if case .online(let ms?) = status { return "\(ms) ms" }
        return nil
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

/// Inicio: lo que se ve sin servidor ni pestaña elegidos. Cifras, lo que necesita atención y la flota en línea.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: FleetFilter = .all
    private let sort: FleetSort = .priority

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            content(now: context.date)
        }
        // El monitor de Inicio: se enciende al verse y se apaga al salir (los encendidos a mano se quedan).
        .onAppear { model.homeAppeared() }
        .onDisappear { model.homeDisappeared() }
        // Servidores que pasan a responder mientras Inicio está a la vista.
        .onChange(of: model.servers.filter { model.status($0).isOnline }.map(\.id)) {
            if model.homeVisible { Task { await model.startHomeMonitor() } }
        }
    }

    /// Muestra fresca del monitor (solo si está en vivo).
    private func freshSample(_ server: Server) -> MonitorSample? {
        model.monitor.state[server.id] == .live ? model.monitor.history[server.id]?.latest : nil
    }

    private func latency(_ server: Server) -> Int? {
        if case .online(let ms) = model.status(server) { return ms }
        return nil
    }

    private func issues(_ server: Server) -> [FleetIssue] {
        Fleet.issues(sample: freshSample(server), latencyMs: latency(server))
    }

    private func content(now: Date) -> some View {
        let servers = model.servers
        let online = servers.filter { model.status($0).isOnline }
        let offline = HomeSummary.attention(servers, status: model.status)
        let withIssues = online.filter { !issues($0).isEmpty }
        let critical = withIssues.filter { Fleet.level(issues($0)) == .critical }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let alerts = model.alerts.rows(for: model.watchedServers)
        let fleet = Fleet.entries(servers.filter { $0.ssh != nil }, status: model.status, sample: freshSample,
                                  filter: filter, sort: sort)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header(now: now, alertCount: offline.count + critical.count, proxy: proxy)
                    if servers.isEmpty {
                        firstUse
                    } else {
                        kpis(total: servers.count, online: online.count, offline: offline.count, critical: critical.count, proxy: proxy)
                        if !alerts.isEmpty {
                            section("AVISOS ACTIVOS") {
                                ForEach(alerts) { row in
                                    HomeRowButton(title: row.server.name, detail: AlertText.menuLine(row.alert, now: now),
                                                  symbol: "exclamationmark.triangle", warning: true) { model.reveal(serverID: row.server.id) }
                                }
                            }
                        }
                        if !offline.isEmpty || !critical.isEmpty {
                            attention(offline: offline, critical: critical, now: now).id("atencion")
                        }
                        if online.contains(where: { $0.ssh != nil }) {
                            fleetSection(fleet, online: online.filter { $0.ssh != nil },
                                         alertCount: withIssues.filter { $0.ssh != nil }.count)
                        }
                        if !model.tabs.isEmpty {
                            section("SESIONES ABIERTAS") {
                                ForEach(model.tabs) { tab in
                                    HomeRowButton(title: tab.title, detail: HomeSummary.sessionDetail(tab),
                                                  symbol: tab.icon, warning: false) { model.selectedTabID = tab.id }
                                }
                            }
                        }
                        Text("Un clic en una tarjeta muestra el servidor; doble clic abre su conexión (SSH, VNC o RDP). El botón «Inicio» de la barra de pestañas (⇧⌘H) siempre vuelve aquí.")
                            .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 24)
                .frame(maxWidth: 1440, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Encabezado

    private func header(now: Date, alertCount: Int, proxy: ScrollViewProxy) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                withAnimation(Theme.surfaceEnter) { proxy.scrollTo("atencion", anchor: .top) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bell.badge").foregroundStyle(alertCount > 0 ? Theme.error : Theme.onSurfaceVariant)
                    Text("Alertas").font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface)
                    if alertCount > 0 {
                        Text("\(alertCount)").font(Theme.font(.monoSm)).monospacedDigit()
                            .foregroundStyle(Theme.onErrorContainer)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(Theme.errorContainer))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
            }
            .buttonStyle(.plain).disabled(alertCount == 0)
            .help(alertCount > 0 ? "Ir a «Necesitan atención»" : "Sin alertas")
            Spacer()
            if case .ready(let release, _) = model.updater.state {
                Button { model.updater.restartAndInstall(model: model) } label: {
                    Label("SentryBox \(release.version) lista", systemImage: "arrow.down.circle.fill")
                        .font(Theme.font(.labelMd)).foregroundStyle(Theme.onSuccessContainer)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Theme.successContainer))
                }
                .buttonStyle(.plain)
                .help("Se instala al cerrar SentryBox. Pulsa para reiniciar y actualizar ahora.")
            }
            if let last = model.lastHealthCheck {
                Button { Task { await model.refreshHealth() } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.success)
                        Text("Actualizado \(Fleet.ago(last, now: now))").monospacedDigit()
                    }
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
                .buttonStyle(.plain).help("Comprobar de nuevo todos los servidores")
            }
            Button { model.showSwitcher = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Ir a servidor")
                    Badge(text: "⌘K", color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
                }
            }.buttonStyle(SecondaryButtonStyle()).help("Buscar un servidor y saltar a él")
            Button { model.newLocalTab() } label: {
                Label("Nueva terminal", systemImage: "apple.terminal")
            }.buttonStyle(PrimaryButtonStyle()).help("Nueva terminal local (⌘T)")
        }
    }

    private var firstUse: some View {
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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius.lg).fill(Theme.surfaceContainerLow))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.lg).stroke(Theme.outlineVariant))
    }

    // MARK: Cifras

    private func kpis(total: Int, online: Int, offline: Int, critical: Int, proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 16) {
            KPICard(label: "SERVIDORES", icon: "server.rack", value: total, valueColor: Theme.onSurface,
                    detail: total == 1 ? "registrado" : "registrados", tone: .plain) { setFilter(.all) }
            KPICard(label: "EN LÍNEA", icon: "checkmark.circle", value: online, valueColor: Theme.success,
                    detail: Fleet.operational(online: online, total: total), tone: .plain, iconColor: Theme.success) { setFilter(.all) }
            KPICard(label: "SIN RESPUESTA", icon: "exclamationmark.circle", value: offline,
                    valueColor: offline > 0 ? Theme.error : Theme.onSurface,
                    detail: offline > 0 ? "Requiere revisión" : "Todos responden", tone: offline > 0 ? .danger : .plain,
                    iconColor: offline > 0 ? Theme.error : Theme.onSurfaceVariant) {
                withAnimation(Theme.surfaceEnter) { proxy.scrollTo("atencion", anchor: .top) }
            }
            KPICard(label: "CRÍTICOS", icon: "exclamationmark.triangle", value: critical,
                    valueColor: critical > 0 ? Theme.warning : Theme.onSurface,
                    detail: "Uso > 90 % o ≥ \(Fleet.criticalMs) ms", tone: critical > 0 ? .warning : .plain,
                    iconColor: critical > 0 ? Theme.warning : Theme.onSurfaceVariant) {
                withAnimation(Theme.surfaceEnter) { proxy.scrollTo("atencion", anchor: .top) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setFilter(_ f: FleetFilter) {
        withAnimation(Theme.stateChange) { filter = f }
    }

    // MARK: Necesitan atención

    private func attention(offline: [Server], critical: [Server], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                sectionTitle("NECESITAN ATENCIÓN")
                let parts = [offline.isEmpty ? nil : "\(offline.count) sin respuesta",
                             critical.isEmpty ? nil : "\(critical.count) \(critical.count == 1 ? "crítico" : "críticos")"].compactMap { $0 }
                Badge(text: parts.joined(separator: " · "), color: Theme.onErrorContainer, fill: Theme.errorContainer)
            }
            ForEach(offline) { OfflineCard(server: $0, lastSeen: model.lastSeen[$0.id], now: now) }
            if !critical.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                    ForEach(critical) { server in
                        IssueChip(server: server, issues: issues(server))
                    }
                }
            }
        }
    }

    // MARK: En línea

    private func fleetSection(_ fleet: [Server], online: [Server], alertCount: Int) -> some View {
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                sectionTitle("EN LÍNEA").padding(.trailing, 4)
                FilterChip(text: "Todos (\(online.count))", on: filter == .all) { setFilter(.all) }
                FilterChip(text: "Con alertas (\(alertCount))", on: filter == .alerts) { setFilter(.alerts) }
                FilterChip(text: "Windows", on: filter == .windows) { setFilter(.windows) }
                FilterChip(text: "Linux", on: filter == .linux) { setFilter(.linux) }
                Spacer(minLength: 8)
                Button { model.toggleHomeMonitorPause() } label: {
                    Label(model.homeMonitorPaused ? "Reanudar monitoreo" : "Pausar monitoreo",
                          systemImage: model.homeMonitorPaused ? "play.circle" : "pause.circle")
                }
                .buttonStyle(SecondaryButtonStyle())
                .help(model.homeMonitorPaused
                      ? "Vuelve a leer CPU, RAM y disco de los servidores SSH en línea mientras Inicio está a la vista"
                      : "Cierra las conexiones de fondo que abrió Inicio (los monitores encendidos a mano siguen)")
            }
            if !model.homeSkipped.isEmpty && !model.homeMonitorPaused {
                Text("\(model.homeSkipped.count) sin monitor: confirma su huella abriendo la terminal una vez.")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
            }
            if fleet.isEmpty {
                Text("Ningún servidor en línea con este filtro.").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(fleet) { server in
                        FleetCard(server: server, sample: freshSample(server), latency: latency(server), issues: issues(server))
                    }
                }
            }
        }
    }

    // MARK: Piezas

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(Theme.font(.labelSm)).tracking(0.5).foregroundStyle(Theme.onSurfaceVariant)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(title)
            content()
        }
    }
}

private enum Tone { case plain, danger, warning }

/// Cifra de arriba (se puede pulsar para filtrar).
private struct KPICard: View {
    let label: String
    let icon: String
    let value: Int
    let valueColor: Color
    let detail: String
    let tone: Tone
    var iconColor: Color = Theme.onSurfaceVariant
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let (fill, stroke, labelColor): (Color, Color, Color) = switch tone {
        case .plain: (hovering ? Theme.surfaceContainer : Theme.surfaceContainerLow, Theme.outlineVariant, Theme.onSurfaceVariant)
        case .danger: (Theme.errorContainer.opacity(hovering ? 1 : 0.8), Theme.error.opacity(0.7), Theme.onErrorContainer)
        case .warning: (Theme.warningContainer.opacity(hovering ? 1 : 0.8), Theme.warning.opacity(0.7), Theme.onWarningContainer)
        }
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(label).font(Theme.font(.labelSm)).tracking(0.5).foregroundStyle(labelColor)
                    Spacer()
                    Image(systemName: icon).font(.system(size: 14)).foregroundStyle(iconColor)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(value)").font(.custom("Outfit", size: 34).weight(.semibold)).monospacedDigit().foregroundStyle(valueColor)
                    Spacer(minLength: 6)
                    Text(detail).font(Theme.font(.bodySm)).foregroundStyle(labelColor).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.radius.lg).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.lg).stroke(stroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .accessibilityElement(children: .combine)
    }
}

/// Servidor que no responde: tarjeta roja con «Reintentar» y «Ver servidor».
private struct OfflineCard: View {
    let server: Server
    let lastSeen: Date?
    let now: Date
    @Environment(AppModel.self) private var model
    @State private var retrying = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "icloud.slash").font(.system(size: 17)).foregroundStyle(Theme.error)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceDim))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(server.name).font(Theme.font(.titleMd)).foregroundStyle(Theme.onSurface)
                    Badge(text: "Sin respuesta", color: Theme.onError, fill: Theme.error)
                }
                Text([server.host, server.os == .windows ? "Windows" : "Linux",
                      lastSeen.map { "Sin señal desde las \($0.formatted(date: .omitted, time: .shortened)) (\(Fleet.ago($0, now: now)))" }
                        ?? "Sin señal desde que abriste la app"]
                        .joined(separator: " · "))
                    .font(Theme.font(.monoSm)).foregroundStyle(Theme.onErrorContainer).monospacedDigit()
            }
            Spacer()
            Button {
                retrying = true
                Task { await model.refreshHealth(of: server); retrying = false }
            } label: {
                Label(retrying ? "Comprobando…" : "Reintentar", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle()).disabled(retrying)
            Button { model.reveal(serverID: server.id) } label: {
                Label("Ver servidor", systemImage: "arrow.right")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Theme.radius.lg).fill(Theme.errorContainer.opacity(0.8)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.lg).stroke(Theme.error.opacity(0.7)))
    }
}

/// Servidor en línea con uso o latencia altos (franja compacta).
private struct IssueChip: View {
    let server: Server
    let issues: [FleetIssue]
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let critical = Fleet.level(issues) == .critical
        Button { model.reveal(serverID: server.id) } label: {
            HStack(spacing: 8) {
                Circle().fill(critical ? Theme.error : Theme.warning).frame(width: 8, height: 8)
                Text(server.name).font(Theme.font(.titleMd)).foregroundStyle(Theme.onSurface).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(issues.map(\.text).joined(separator: " · "))
                    .font(Theme.font(.monoSm)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(critical ? Theme.onErrorContainer : Theme.onWarningContainer)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.sm)
                        .fill(critical ? Theme.errorContainer : Theme.warningContainer))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: Theme.radius.md)
                .fill(hovering ? Theme.surfaceContainer : Theme.surfaceContainerLow))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Ficha de filtro de «En línea».
private struct FilterChip: View {
    let text: String
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text).font(Theme.font(.labelLg)).monospacedDigit()
                .foregroundStyle(on ? Theme.onSurface : (hovering ? Theme.onSurface : Theme.onSurfaceVariant))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Theme.radius.md)
                    .fill(on ? Theme.primary.opacity(0.16) : (hovering ? Theme.surfaceContainerHigh : Theme.surfaceContainer)))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(on ? Theme.primary : Theme.outlineVariant))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .accessibilityAddTraits(on ? .isSelected : [])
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

/// Tarjeta de un servidor en línea: estado, sistema, latencia, encendido y barras de CPU, RAM y disco.
private struct FleetCard: View {
    let server: Server
    let sample: MonitorSample?
    let latency: Int?
    let issues: [FleetIssue]
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let level = Fleet.level(issues)
        let dot: Color = switch level {
        case .critical: Theme.error
        case .warning: Theme.warning
        case .normal: Theme.success
        }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Circle().fill(dot).frame(width: 10, height: 10)
                    Text(server.name).font(Theme.font(.titleMd)).foregroundStyle(Theme.onSurface)
                        .lineLimit(1).truncationMode(.tail)
                    if server.ssh != nil { QuickMonitorButton(server: server, rowHovered: hovering, showWhenOn: false) }
                    Spacer(minLength: 4)
                    actions
                }
                HStack(spacing: 4) {
                    Text(server.os == .windows ? "Windows" : "Linux")
                    if let latency {
                        Text("·")
                        Text("\(latency) ms").foregroundStyle(latency >= Fleet.slowMs ? Theme.warning : Theme.onSurfaceVariant)
                            .fontWeight(latency >= Fleet.slowMs ? .semibold : .regular)
                    }
                    if let uptime = sample?.uptime { Text("·"); Text("encendido \(MonitorFormat.uptime(uptime))") }
                }
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant).monospacedDigit().lineLimit(1)
            }
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            if server.ssh != nil {
                gauges
            } else {
                HStack(spacing: 6) {
                    Text(server.addressLine).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("sin SSH").font(Theme.font(.bodySm)).foregroundStyle(Theme.outline)
                }
                .frame(minHeight: 34)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.radius.lg)
            .fill(hovering ? Theme.surfaceContainer : Theme.surfaceContainerLow))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.lg)
            .stroke(hovering ? Theme.outline : Theme.outlineVariant))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        // Gestos normales (no simultáneos): así los botones de la tarjeta no abren además el servidor.
        .onTapGesture(count: 2) { Task { await model.openDefault(server) } }
        .onTapGesture { model.reveal(serverID: server.id) }
        .help(server.ssh != nil
              ? MonitorStyle.tooltip(state: model.monitor.state[server.id] ?? .idle, latest: sample,
                                     updated: model.monitor.lastUpdate[server.id])
              : model.status(server).label)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 4) {
            if server.ssh != nil {
                iconButton("folder", "Abrir archivos") { Task { await model.openFiles(server) } }
                iconButton("terminal", "Abrir terminal") { Task { await model.openSSH(server) } }
            } else {
                if server.vnc != nil { iconButton("display", "Pantalla remota (VNC)") { model.openVNC(server) } }
                if server.rdp != nil { iconButton("pc", "Escritorio remoto (RDP)") { model.openRDP(server) } }
            }
        }
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        CardIconButton(symbol: symbol, action: action).help(help).accessibilityLabel("\(help) de \(server.name)")
    }

    /// Los indicadores de la lista anterior, en grande: CPU con su gráfico de los últimos ~2 min, RAM en barra
    /// vertical y el disco más lleno en anillo. Cada métrica con su color; ámbar > 75 %, rojo > 90 %.
    private var gauges: some View {
        let stale = sample == nil
        let history = model.monitor.history[server.id]
        let disk = sample?.fullestDisk
        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                Sparkline(values: stale ? [] : (history?.recent(24).map(\.cpuPercent) ?? []),
                          color: MonitorStyle.color(.cpu, percent: sample?.cpuPercent, stale: stale), width: nil, height: 30)
                value("CPU", sample?.cpuPercent, .cpu, stale)
            }
            .frame(maxWidth: .infinity)
            gaugeDivider
            HStack(spacing: 8) {
                VerticalBar(fraction: (sample?.memPercent ?? 0) / 100,
                            color: MonitorStyle.color(.ram, percent: sample?.memPercent, stale: stale), width: 10, height: 30)
                value("RAM", sample?.memPercent, .ram, stale)
            }
            gaugeDivider
            HStack(spacing: 8) {
                Ring(fraction: (disk?.percent ?? 0) / 100,
                     color: MonitorStyle.color(.disk, percent: disk?.percent, stale: stale), size: 30, lineWidth: 4)
                value("DISCO", disk?.percent, .disk, stale)
            }
            .help(disk.map { "Disco más lleno: \($0.name)" } ?? "")
        }
    }

    private var gaugeDivider: some View {
        Rectangle().fill(Theme.outlineVariant).frame(width: 1, height: 28)
    }

    private func value(_ label: String, _ v: Double?, _ kind: MetricKind, _ stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(.labelSm)).tracking(0.4).foregroundStyle(Theme.onSurfaceVariant)
            Text(v.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(Theme.font(.monoMd)).fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(MonitorStyle.color(kind, percent: v, stale: stale))
        }
        .fixedSize()
    }
}

private struct CardIconButton: View {
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundStyle(hovering ? Theme.onSurface : Theme.onSurfaceVariant)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: Theme.radius.md)
                    .fill(hovering ? Theme.surfaceContainerHigh : Theme.surfaceContainer))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
