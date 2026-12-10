import SentryboxCore
import SwiftUI

/// ⌘K: buscar un servidor y saltar a él (⏎) o conectarse (⌘⏎).
struct QuickSwitcherView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    private var results: [Server] { QuickSwitcher.rank(model.servers, query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.onSurfaceVariant)
                TextField("Ir a servidor: nombre, IP o grupo…", text: $query)
                    .textFieldStyle(.plain).font(Theme.font(.titleMd))
                    .focused($focused)
                    .onSubmit { go(connect: false) }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onChange(of: query) { index = 0 }
            }
            .padding(16)
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { i, server in
                            row(server, selected: i == index)
                                .id(server.id)
                                .onTapGesture { index = i; go(connect: false) }
                        }
                        if results.isEmpty {
                            Text(model.servers.isEmpty ? "Todavía no hay servidores." : "Ningún servidor coincide.")
                                .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                                .frame(maxWidth: .infinity).padding(20)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: index) { if results.indices.contains(index) { proxy.scrollTo(results[index].id) } }
            }
            .frame(height: 300)

            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            HStack(spacing: 14) {
                hint("↑↓", "elegir"); hint("⏎", "ir"); hint("⌘⏎", "conectar"); hint("esc", "cerrar")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            // Atajos sin botón visible.
            Button("") { go(connect: true) }.keyboardShortcut(.return, modifiers: .command).hidden().frame(height: 0)
            Button("") { dismiss() }.keyboardShortcut(.cancelAction).hidden().frame(height: 0)
        }
        .frame(width: 560)
        .background(Theme.surfaceContainerLowest)
        .onAppear { focused = true }
    }

    private func row(_ server: Server, selected: Bool) -> some View {
        HStack(spacing: 10) {
            StatusDot(status: model.status(server))
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface)
                Text(server.addressLine).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurfaceVariant).lineLimit(1)
            }
            Spacer()
            if !server.group.isEmpty {
                Badge(text: server.group, color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
            }
            OSBadge(os: server.os)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(selected ? Theme.surfaceContainerHigh : .clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(selected ? Theme.primary : .clear))
        .contentShape(Rectangle())
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(Theme.font(.labelSm)).padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(Theme.surfaceContainerHigh))
            Text(text).font(Theme.font(.labelSm))
        }
        .foregroundStyle(Theme.onSurfaceVariant)
    }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        index = (index + delta + results.count) % results.count
    }

    /// Ir: si ya hay una pestaña SSH abierta de ese servidor, se muestra; si no, su ficha.
    /// Conectar: SSH, o VNC, o RDP, según lo que tenga.
    private func go(connect: Bool) {
        guard results.indices.contains(index) else { return }
        let server = results[index]
        dismiss()
        if connect {
            if server.ssh != nil { Task { await model.openSSH(server) } }
            else if server.vnc != nil { model.openVNC(server) }
            else if server.rdp != nil { model.openRDP(server) }
            return
        }
        if let tab = model.tabs.first(where: { $0.kind == .ssh(serverID: server.id) }) {
            model.selectedTabID = tab.id
        } else {
            model.selectedServerID = server.id
            model.selectedTabID = nil
        }
    }
}
