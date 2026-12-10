import SentryboxCore
import SwiftUI

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var collapsed: Set<String> = []

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Servidores").font(Theme.font(.headlineSm)).foregroundStyle(Theme.onSurface)
                Spacer()
                Badge(text: "\(model.onlineCount(model.servers))/\(model.servers.count) en línea",
                      color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
                Button { Task { await model.refreshHealth() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(model.isRefreshingHealth ? 360 : 0))
                        .animation(model.isRefreshingHealth ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                                   value: model.isRefreshingHealth)
                }
                .buttonStyle(.borderless).foregroundStyle(Theme.onSurfaceVariant)
                .help(model.lastHealthCheck.map { "Actualizar estado (última: \($0.formatted(date: .omitted, time: .standard)))" } ?? "Actualizar estado")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.onSurfaceVariant)
                TextField("Buscar alias o IP…", text: $model.search).textFieldStyle(.plain)
                    .font(Theme.font(.bodyMd))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Theme.radius.default).fill(Theme.surfaceContainerLow))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.default).stroke(Theme.outlineVariant))
            ProtocolChips()
            Picker("Estado", selection: $model.statusFilter) {
                ForEach(StatusFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(model.filteredGroups, id: \.group) { group in
                        groupHeader(group.group, count: group.servers.count, online: model.onlineCount(group.servers))
                        if !collapsed.contains(group.group) {
                            ForEach(group.servers) { server in
                                ServerRow(server: server)
                            }
                        }
                    }
                    if model.servers.isEmpty {
                        emptyState
                    }
                }
            }
        }
        .padding(16)
        .background(Theme.surfaceContainerLow)
    }

    private func groupHeader(_ name: String, count: Int, online: Int) -> some View {
        Button {
            withAnimation(Theme.stateChange) {
                if collapsed.contains(name) { collapsed.remove(name) } else { collapsed.insert(name) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed.contains(name) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                Text(name.uppercased()).font(Theme.font(.labelSm))
                Text("\(online)/\(count)").font(Theme.font(.labelSm))
                    .foregroundStyle(online > 0 ? Theme.success : Theme.outline)
                Spacer()
            }
            .foregroundStyle(Theme.onSurfaceVariant)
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

struct ServerRow: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedServerID == server.id && model.selectedTabID == nil
        Group {
            if server.ssh != nil {
                MonitorRowContent(server: server)
            } else {
                card
            }
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius.md)
            .fill(selected ? Theme.surfaceContainerHigh : (hovering ? Theme.surfaceContainer : Theme.surfaceContainerLowest)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md)
            .stroke(selected ? Theme.primary : (hovering ? Theme.outline : Theme.outlineVariant)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .onTapGesture(count: 2) {
            if server.ssh != nil { Task { await model.openSSH(server) } }
            else if server.vnc != nil { model.openVNC(server) }
            else if server.rdp != nil { model.openRDP(server) }
        }
        .simultaneousGesture(TapGesture().onEnded {
            model.selectedServerID = server.id
            model.selectedTabID = nil
        })
        .contextMenu {
            if server.ssh != nil {
                Button("Conectar") { Task { await model.openSSH(server) } }
                Button("Abrir archivos") { Task { await model.openFiles(server) } }
            }
            if server.vnc != nil { Button("Pantalla remota") { model.openVNC(server) } }
            if server.rdp != nil { Button("Escritorio remoto") { model.openRDP(server) } }
            Divider()
            Button("Editar…") { model.editingServer = server }
            Button("Eliminar", role: .destructive) { try? model.deleteServer(server.id) }
        }
    }

    /// Tarjeta de los servidores sin SSH (sin monitor).
    private var card: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                StatusDot(status: model.status(server))
                Text(server.name).font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface).lineLimit(1)
                Spacer()
                OSBadge(os: server.os)
            }
            Text(server.addressLine).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(1).truncationMode(.middle)
            HStack {
                let status = model.status(server)
                Text(status.label).font(Theme.font(.labelSm))
                    .foregroundStyle(status == .checking ? Theme.onSurfaceVariant : status.color)
                Spacer()
                HStack(spacing: 6) {
                    Text("sin SSH").font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
                    ConnectionIcons(server: server)
                }
            }
        }
        .padding(12)
    }
}
