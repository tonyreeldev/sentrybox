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
