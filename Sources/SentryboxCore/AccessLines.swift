import Foundation

/// Una línea de «Accesos» del detalle; `secret` dice qué contraseña guardada se puede ver con el ojo.
public struct AccessLine: Equatable, Sendable {
    public let text: String
    public let secret: SecretKind?

    public init(text: String, secret: SecretKind? = nil) {
        self.text = text
        self.secret = secret
    }
}

extension Server {
    /// Un acceso por línea (SSH, VNC, RDP), como en la versión de Windows.
    public var accessLines: [AccessLine] {
        var lines: [AccessLine] = []
        if let ssh {
            let auth: String
            switch ssh.auth {
            case .password: auth = "contraseña"
            case .key(let path): auth = "clave \((path as NSString).lastPathComponent)"
            case .agent: auth = "agente SSH"
            }
            let jump = ssh.proxyJump.map { "  ·  vía \($0)" } ?? ""
            lines.append(AccessLine(text: "SSH  \(ssh.user)@\(host):\(ssh.port)  ·  \(auth)\(jump)",
                                    secret: ssh.auth == .password ? .ssh : nil))
        }
        if let vnc {
            lines.append(AccessLine(text: "VNC  \(host):\(vnc.port)" + (vnc.hasPassword ? "  ·  con contraseña" : ""),
                                    secret: vnc.hasPassword ? .vnc : nil))
        }
        if let rdp {
            var text = "RDP  \(rdp.user.map { "\($0)@" } ?? "")\(host):\(rdp.port)"
            if let w = rdp.width, let h = rdp.height { text += "  ·  \(w)×\(h)" }
            if rdp.shareDrives { text += "  ·  comparte unidades" }
            lines.append(AccessLine(text: text))
        }
        return lines
    }
}

public enum ServerGroups {
    /// Los grupos que ya existen: sin vacíos, sin repetir (sin distinguir mayúsculas), en orden alfabético.
    public static func names(_ servers: [Server]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for server in servers {
            let name = server.group.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            names.append(name)
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
