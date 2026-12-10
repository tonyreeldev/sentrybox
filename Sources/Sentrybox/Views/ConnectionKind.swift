import SwiftUI
import SentryboxCore

/// Tipo de conexión: cada uno con su color e ícono en toda la app.
enum ConnectionKind: CaseIterable {
    case ssh, vnc, rdp

    var label: String {
        switch self {
        case .ssh: "SSH"
        case .vnc: "VNC"
        case .rdp: "RDP"
        }
    }

    var icon: String {
        switch self {
        case .ssh: "terminal"
        case .vnc: "display"
        case .rdp: "pc"
        }
    }

    var color: Color {
        switch self {
        case .ssh: Theme.connSSH
        case .vnc: Theme.connVNC
        case .rdp: Theme.connRDP
        }
    }

    func matches(_ server: Server) -> Bool {
        switch self {
        case .ssh: server.ssh != nil
        case .vnc: server.vnc != nil
        case .rdp: server.rdp != nil
        }
    }

    static func of(_ server: Server) -> [ConnectionKind] { allCases.filter { $0.matches(server) } }
}

enum ProtocolFilter: Hashable, CaseIterable {
    case all, ssh, vnc, rdp

    var kind: ConnectionKind? {
        switch self {
        case .all: nil
        case .ssh: .ssh
        case .vnc: .vnc
        case .rdp: .rdp
        }
    }

    var label: String { kind?.label ?? "Todos" }

    func matches(_ server: Server) -> Bool { kind?.matches(server) ?? true }
}

/// Íconos de los tipos de conexión del servidor, cada uno con su color.
struct ConnectionIcons: View {
    let server: Server
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: 5) {
            ForEach(ConnectionKind.of(server), id: \.self) { kind in
                Image(systemName: kind.icon).font(.system(size: size, weight: .semibold)).foregroundStyle(kind.color)
                    .help(kind.label)
            }
        }
    }
}

/// Fichas «Todos · SSH · VNC · RDP» con su cantidad.
struct ProtocolChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ProtocolFilter.allCases, id: \.self) { f in
                let on = model.protocolFilter == f
                let color = f.kind?.color ?? Theme.onSurface
                Button { model.protocolFilter = f } label: {
                    HStack(spacing: 4) {
                        if let kind = f.kind { Image(systemName: kind.icon).font(.system(size: 10, weight: .semibold)) }
                        Text(f.label).font(Theme.font(.labelSm))
                        Text("\(model.count(f))").font(Theme.monitorFont(10, weight: .medium, mono: true)).opacity(0.75)
                    }
                    .foregroundStyle(on ? color : Theme.onSurfaceVariant)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(on ? color.opacity(0.16) : Theme.surfaceContainerLow))
                    .overlay(Capsule().stroke(on ? color.opacity(0.6) : Theme.outlineVariant))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}
