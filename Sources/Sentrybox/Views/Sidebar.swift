import SentryboxCore
import SwiftUI

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var collapsed: Set<String> = []

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Servidores").font(Theme.font(.headlineSm)).foregroundStyle(Theme.onSurface)
                Spacer()
                Text("\(model.onlineCount(model.servers))/\(model.servers.count)")
                    .font(Theme.font(.monoSm)).monospacedDigit().foregroundStyle(Theme.onSurfaceVariant)
                    .help("En línea / registrados")
                Button { Task { await model.refreshHealth() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(model.isRefreshingHealth ? 360 : 0))
                        .animation(model.isRefreshingHealth ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                                   value: model.isRefreshingHealth)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).foregroundStyle(Theme.onSurfaceVariant)
                .help(model.lastHealthCheck.map { "Actualizar estado (última: \($0.formatted(date: .omitted, time: .standard)))" } ?? "Actualizar estado")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)

            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.onSurfaceVariant)
                        TextField("Buscar alias o IP…", text: $model.search).textFieldStyle(.plain)
                            .font(Theme.font(.bodySm))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainer))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                    ProtocolMenu()
                }
                Picker("Estado", selection: $model.statusFilter) {
                    ForEach(StatusFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            .padding(12)
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.sidebarGroups) { group in
                        groupHeader(group)
                        if !collapsed.contains(group.id) {
                            ForEach(group.servers) { server in
                                ServerRow(server: server)
                            }
                        }
                    }
                    if model.servers.isEmpty {
                        emptyState
                    }
                }
                .padding(8)
            }
        }
        .background(Theme.surfaceContainerLow)
    }

    private func groupHeader(_ group: SidebarGroup) -> some View {
        let online = model.onlineCount(group.servers)
        let count = group.priority ? "\(group.servers.count)" : "\(online)/\(group.servers.count)"
        return Button {
            withAnimation(Theme.stateChange) {
                if collapsed.contains(group.id) { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed.contains(group.id) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                Text(group.name.uppercased()).font(Theme.font(.labelSm)).tracking(0.4).lineLimit(1)
                Spacer()
                Text(count).font(Theme.font(.monoSm)).monospacedDigit()
            }
            .foregroundStyle(group.priority ? Theme.onErrorContainer : Theme.onSurfaceVariant)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.radius.sm)
                .fill(group.priority ? Theme.errorContainer : Theme.surfaceContainer))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Todavía no hay servidores.").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
            Menu { NewServerMenuItems() } label: { Label("Nuevo servidor", systemImage: "plus") }
                .menuStyle(.button).fixedSize()
        }
        .padding(.top, 8)
    }
}

/// Filtro de protocolo en un menú compacto («Proto: Todos», «SSH (24)»…).
struct ProtocolMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("Protocolo", selection: $model.protocolFilter) {
            ForEach(ProtocolFilter.allCases, id: \.self) { f in
                Text(f.kind == nil ? "Proto: Todos" : "\(f.label) (\(model.count(f)))").tag(f)
            }
        }
        .labelsHidden().pickerStyle(.menu).fixedSize()
        .help("Filtrar por tipo de conexión")
    }
}

/// Fila compacta: punto de estado, nombre y una etiqueta (latencia, aviso más grave o «Sin señal»).
/// Al pasar el ratón la etiqueta deja sitio al monitor (〰) y a «Conectar».
struct ServerRow: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedServerID == server.id && model.selectedTabID == nil
        let status = model.status(server)
        let state = model.monitor.state[server.id] ?? .idle
        let sample = state == .live ? model.monitor.history[server.id]?.latest : nil
        let latency: Int? = if case .online(let ms) = status { ms } else { nil }
        let failed: Bool = if case .error = state { true } else { false }
        let badge = SidebarBadge.of(status: status, issues: Fleet.issues(sample: sample, latencyMs: latency),
                                    monitorFailed: server.ssh != nil && failed)
        let peeking = model.monitor.peeking.contains(server.id)
        let manualPeek = peeking && !model.homePeeks.contains(server.id)
        HStack(spacing: 8) {
            Circle().fill(Self.dotColor(badge, status: status)).frame(width: 8, height: 8)
            Text(server.name).font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurface)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if hovering {
                if server.ssh != nil { QuickMonitorButton(server: server, rowHovered: true) }
                Button { Task { await model.openDefault(server) } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal").font(.system(size: 10, weight: .semibold))
                        Text("Conectar").font(Theme.font(.labelSm))
                    }
                    .foregroundStyle(Theme.onSurface)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(Theme.surfaceContainerHigh))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius.sm).stroke(Theme.outlineVariant))
                }
                .buttonStyle(.plain)
                .help(server.ssh != nil ? "Abrir terminal SSH" : (server.vnc != nil ? "Abrir pantalla remota" : "Abrir escritorio remoto"))
            } else {
                if manualPeek {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.terminalSuccess).help("Monitor encendido")
                }
                badgeView(badge)
            }
        }
        .frame(minHeight: 22)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md)
            .fill(selected ? Theme.surfaceContainerHigh : (hovering ? Theme.surfaceContainer : .clear)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(selected ? Theme.primary : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .onTapGesture(count: 2) { Task { await model.openDefault(server) } }
        .simultaneousGesture(TapGesture().onEnded {
            model.selectedServerID = server.id
            model.selectedTabID = nil
        })
        .help(server.ssh != nil
              ? MonitorStyle.tooltip(state: state, latest: model.monitor.history[server.id]?.latest,
                                     updated: model.monitor.lastUpdate[server.id])
              : "\(server.addressLine) · \(status.label)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(server.name): \(badge.text)")
        .accessibilityAction(named: "Conectar") { Task { await model.openDefault(server) } }
        .accessibilityAction(named: peeking ? "Dejar de ver el monitor" : "Ver el monitor") {
            Task { await model.toggleQuickMonitor(server) }
        }
        .contextMenu {
            if server.ssh != nil {
                Button("Conectar") { Task { await model.openSSH(server) } }
                Button("Abrir archivos") { Task { await model.openFiles(server) } }
                Button(peeking ? "Dejar de ver el monitor" : "Ver el monitor") { Task { await model.toggleQuickMonitor(server) } }
            }
            if server.vnc != nil { Button("Pantalla remota") { model.openVNC(server) } }
            if server.rdp != nil { Button("Escritorio remoto") { model.openRDP(server) } }
            Divider()
            Button("Editar…") { model.editingServer = server }
            Button("Eliminar", role: .destructive) { try? model.deleteServer(server.id) }
        }
    }

    static func dotColor(_ badge: SidebarBadge, status: ServerStatus) -> Color {
        switch badge.tone {
        case .danger: Theme.error
        case .warning: Theme.warning
        case .muted: Theme.outline
        case .neutral: Theme.success
        }
    }

    @ViewBuilder private func badgeView(_ badge: SidebarBadge) -> some View {
        let text = Text(badge.text).font(Theme.font(.monoSm)).monospacedDigit().lineLimit(1)
        switch badge.tone {
        case .danger:
            text.foregroundStyle(Theme.onErrorContainer).padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(Theme.errorContainer))
        case .warning:
            text.foregroundStyle(Theme.onWarningContainer).padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(Theme.warningContainer))
        case .muted: text.foregroundStyle(Theme.outline)
        case .neutral: text.foregroundStyle(Theme.onSurfaceVariant)
        }
    }
}
