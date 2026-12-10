import Foundation

public enum Sentrybox {
    public static let bundleID = "dev.tonyreel.sentrybox"
}

public enum ServerOS: String, Codable, CaseIterable, Sendable {
    case linux, windows
}

public enum SSHAuth: Codable, Equatable, Sendable {
    case password
    case key(path: String)
    case agent
}

public struct SSHAccess: Codable, Equatable, Sendable {
    public var port: Int
    public var user: String
    public var auth: SSHAuth
    public var proxyJump: String?

    public init(port: Int = 22, user: String, auth: SSHAuth, proxyJump: String? = nil) {
        self.port = port
        self.user = user
        self.auth = auth
        self.proxyJump = proxyJump
    }
}

public struct VNCAccess: Codable, Equatable, Sendable {
    public var port: Int
    public var hasPassword: Bool
    /// Visor para este servidor; nil = el predeterminado de Ajustes.
    public var viewer: VNCViewer?
    /// Usuario VNC (lo piden RealVNC con cuentas del sistema y otros); nil = sin usuario.
    public var user: String?

    public init(port: Int = 5900, hasPassword: Bool, viewer: VNCViewer? = nil, user: String? = nil) {
        self.port = port
        self.hasPassword = hasPassword
        self.viewer = viewer
        self.user = user
    }
}

public struct RDPAccess: Codable, Equatable, Sendable {
    public var port: Int
    public var user: String?
    public var width: Int?
    public var height: Int?
    public var shareDrives: Bool

    public init(port: Int = 3389, user: String? = nil, width: Int? = nil, height: Int? = nil, shareDrives: Bool = false) {
        self.port = port
        self.user = user
        self.width = width
        self.height = height
        self.shareDrives = shareDrives
    }
}

public struct Server: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var group: String
    public var host: String
    public var os: ServerOS
    public var ssh: SSHAccess?
    public var vnc: VNCAccess?
    public var rdp: RDPAccess?
    /// "Vigilar": monitoreo en segundo plano (etapa 3). En la etapa 1 solo se guarda.
    public var watch: Bool

    public init(id: UUID = UUID(), name: String, group: String, host: String, os: ServerOS,
                ssh: SSHAccess? = nil, vnc: VNCAccess? = nil, rdp: RDPAccess? = nil, watch: Bool = false) {
        self.id = id
        self.name = name
        self.group = group
        self.host = host
        self.os = os
        self.ssh = ssh
        self.vnc = vnc
        self.rdp = rdp
        self.watch = watch
    }

    /// Puerto que indica si el servidor está vivo: SSH, si no VNC, si no RDP.
    public var primaryPort: Int? { ssh?.port ?? vnc?.port ?? rdp?.port }
}

extension Server {
    /// Quita espacios y corchetes de un IPv6 escrito como "[fe80::1]".
    public static func normalizeHost(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        return h
    }

    /// Nombre de host, IPv4 o IPv6 (con zona opcional). No puede empezar por "-" (ssh lo tomaría como opción).
    public static func isValidHost(_ host: String) -> Bool {
        if host.contains(":") {
            return host.wholeMatch(of: /[0-9A-Fa-f:.]+(%[A-Za-z0-9]+)?/) != nil
        }
        return host.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._-]*/) != nil
    }
}
