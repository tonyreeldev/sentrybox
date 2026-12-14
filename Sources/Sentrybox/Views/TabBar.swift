import SentryboxCore
import SwiftUI

struct TabBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    HomePill()
                    ForEach(model.tabs) { tab in
                        TabPill(tab: tab)
                    }
                }
            }
            Spacer(minLength: 8)
            Button {
                model.newLocalTab()
            } label: {
                Label("Nueva terminal", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Nueva terminal local (⌘T)")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.outlineVariant).frame(height: 1) }
    }
}

/// «Inicio» con forma de pestaña, siempre antes de las pestañas; resaltado cuando se está en Inicio.
private struct HomePill: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let selected = model.isHome
        Button { model.goHome() } label: {
            HStack(spacing: 6) {
                Image(systemName: "house").foregroundStyle(Theme.primary)
                Text("Inicio").font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Theme.radius.default)
                .fill(selected ? Theme.surfaceContainerHigh : (hovering ? Theme.surfaceContainer : .clear)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.default)
                .stroke(selected ? Theme.outline : Theme.outlineVariant))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("h", modifiers: [.command, .shift])
        .help("Inicio: resumen de servidores, avisos y sesiones (⇧⌘H)")
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
    }
}

private struct TabPill: View {
    let tab: TerminalTabItem
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedTabID == tab.id
        let ended = model.endedTabIDs.contains(tab.id)
        HStack(spacing: 6) {
            Image(systemName: tab.icon)
                .foregroundStyle(tab.kind == .local ? Theme.primary : Theme.secondary)
            Text(tab.title).font(Theme.font(.labelLg)).lineLimit(1)
                .foregroundStyle(ended ? Theme.onSurfaceVariant : Theme.onSurface)
            if tab.kind == .local {
                Badge(text: "LOCAL", color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
            } else {
                Badge(text: tab.badge)
            }
            if model.isTabDirty(tab.id) {
                Circle().fill(Theme.primary).frame(width: 7, height: 7).help("Hay cambios sin guardar")
            }
            Button { model.requestCloseTab(tab.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.onSurfaceVariant)
            .opacity(hovering || selected ? 1 : 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.radius.default)
            .fill(selected ? Theme.surfaceContainerHigh : (hovering ? Theme.surfaceContainer : .clear)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.default)
            .stroke(selected ? Theme.outline : Theme.outlineVariant))
        .contentShape(Rectangle())
        .onTapGesture { model.selectedTabID = tab.id }
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
    }
}

extension TerminalTabItem {
    var icon: String {
        switch kind {
        case .local: "apple.terminal"
        case .ssh: "server.rack"
        case .vnc: "display"
        case .files: "folder"
        }
    }

    var badge: String {
        if case .vnc = kind { return "VNC" }
        if case .files = kind { return "SFTP" }
        return "SSH"
    }
}
