import Foundation

public struct DiagnosisLine: Equatable, Sendable {
    public enum Level: Equatable, Sendable { case ok, warning, failure }
    public let level: Level
    public let text: String
    public init(_ level: Level, _ text: String) {
        self.level = level
        self.text = text
    }
}

/// «Probar conexión»: dice qué falla y por qué, antes de guardar el servidor.
/// Nunca envía contraseñas: con contraseña solo se comprueba hasta el saludo SSH.
public enum ConnectionTest {
    public enum Service: Sendable { case ssh, vnc }

    public static func run(host rawHost: String, ssh: SSHAccess?, vncPort: Int?, rdpPort: Int?,
                           knownHosts: URL = HostKeys.defaultKnownHosts) async -> [DiagnosisLine] {
        let host = Server.normalizeHost(rawHost)
        guard !host.isEmpty else { return [.init(.failure, "Escribe el host o la IP.")] }
        guard Server.isValidHost(host) else { return [.init(.failure, "«\(host)» no es un host válido.")] }
        var lines: [DiagnosisLine] = []
        let jump = (ssh?.proxyJump ?? "").isEmpty ? nil : ssh?.proxyJump

        if jump == nil || vncPort != nil || rdpPort != nil {
            guard await resolves(host) else {
                return [.init(.failure, "No se encuentra el nombre «\(host)» (DNS). Usa la IP o revisa el nombre.")]
            }
        }

        if let ssh {
            lines += await testSSH(host: host, ssh: ssh, jump: jump, knownHosts: knownHosts)
        }
        if let vncPort {
            let (result, banner) = await PortProbe.connect(host: host, port: vncPort, readBanner: true)
            lines.append(describe(result, port: vncPort, service: "VNC"))
            if result == .open { lines.append(describeBanner(banner, expect: .vnc)) }
        }
        if let rdpPort {
            lines.append(describe(await PortProbe.probe(host: host, port: rdpPort), port: rdpPort, service: "RDP"))
        }
        if lines.isEmpty { lines.append(.init(.warning, "Activa algún acceso (SSH, VNC o RDP) para probarlo.")) }
        return lines
    }

    private static func testSSH(host: String, ssh: SSHAccess, jump: String?, knownHosts: URL) async -> [DiagnosisLine] {
        var lines: [DiagnosisLine] = []
        if let jump {
            lines.append(.init(.warning, "Con bastión (\(jump)) el servidor no se ve desde aquí: se prueba el inicio de sesión a través del bastión."))
        } else {
            let (result, banner) = await PortProbe.connect(host: host, port: ssh.port, readBanner: true)
            lines.append(describe(result, port: ssh.port, service: "SSH"))
            guard result == .open else { return lines }
            let bannerLine = describeBanner(banner, expect: .ssh)
            lines.append(bannerLine)
            guard bannerLine.level == .ok else { return lines }
        }

        var keyArgs: [String] = []
        switch ssh.auth {
        case .password:
            lines.append(.init(.warning, "Con contraseña, el inicio de sesión se comprueba al conectar (la prueba no envía contraseñas)."))
            return lines
        case .agent:
            break
        case .key(let path):
            let url = SSHKeyFile.expand(path)
            switch SSHKeyFile.check(url) {
            case .ok: break
            case .missing: return lines + [.init(.failure, "No se encuentra la clave \(path).")]
            case .publicKey: return lines + [.init(.failure, "La clave elegida es la pública (.pub).")]
            case .notAKey: return lines + [.init(.failure, "El archivo de clave no es una clave privada SSH.")]
            case .tooOpen: return lines + [.init(.failure, "La clave tiene permisos demasiado abiertos; ssh la rechazará.")]
            }
            if SSHKeyFile.needsPassphrase(url) {
                return lines + [.init(.warning, "La clave tiene frase: ssh te la pedirá en la terminal (o cárgala antes con ssh-add).")]
            }
            keyArgs = ["-i", url.path, "-o", "IdentitiesOnly=yes"]
        }

        var hostKeyArgs: [String] = []
        var tempDir: URL?
        defer { if let tempDir { try? FileManager.default.removeItem(at: tempDir) } }
        if jump == nil {
            switch await HostKeys.check(host: host, port: ssh.port, knownHosts: knownHosts) {
            case .known: hostKeyArgs = ["-o", "UserKnownHostsFile=\(knownHosts.path)"]
            case .changed:
                return lines + [.init(.failure, "La clave del servidor CAMBIÓ respecto a la guardada. No se prueba el inicio de sesión.")]
            case .unreachable:
                return lines + [.init(.failure, "No se pudo leer la clave del servidor (ssh-keyscan).")]
            case .unknown(_, let fingerprint, let keyLine):
                // Se confía solo durante la prueba, con un known_hosts temporal; al conectar se pedirá confirmar.
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sbx-test-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                tempDir = dir
                let file = dir.appendingPathComponent("known_hosts")
                let parts = keyLine.split(separator: " ")
                if parts.count >= 3 {
                    try? "\(HostKeys.hostPattern(host: host, port: ssh.port)) \(parts[1]) \(parts[2])\n"
                        .write(to: file, atomically: true, encoding: .utf8)
                }
                hostKeyArgs = ["-o", "UserKnownHostsFile=\(file.path)"]
                lines.append(.init(.warning, "Primera conexión: la huella \(fingerprint) se confirmará al conectar."))
            }
        } else {
            hostKeyArgs = ["-o", "StrictHostKeyChecking=accept-new", "-o", "UserKnownHostsFile=/dev/null"]
        }

        var args = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "-o", "ControlMaster=no", "-o", "ControlPath=none"]
        if jump == nil { args += ["-o", "StrictHostKeyChecking=yes"] }
        args += hostKeyArgs + keyArgs + ["-p", String(ssh.port)]
        if let jump { args += ["-J", jump] }
        args += ["--", "\(ssh.user)@\(host)", "exit"]
        guard let out = try? await ProcessRunner.run("/usr/bin/ssh", args, timeout: .seconds(15)) else {
            return lines + [.init(.failure, "La prueba de inicio de sesión no terminó a tiempo.")]
        }
        lines.append(describeSSH(status: out.status, stderr: out.stderr))
        return lines
    }

    // MARK: Interpretación

    public static func describe(_ result: ProbeResult, port: Int, service: String) -> DiagnosisLine {
        switch result {
        case .open: .init(.ok, "\(service): el puerto \(port) responde.")
        case .refused: .init(.failure, "\(service): nada escucha en el puerto \(port) (conexión rechazada).")
        case .timeout: .init(.failure, "\(service): sin respuesta en el puerto \(port) (firewall, equipo apagado o IP equivocada).")
        case .unreachable(let why): .init(.failure, "\(service): no hay ruta al servidor (\(why)).")
        }
    }

    public static func describeBanner(_ data: Data, expect: Service) -> DiagnosisLine {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch expect {
        case .ssh:
            guard !text.isEmpty else {
                return .init(.failure, "El puerto respondió pero no envió el saludo SSH; puede no ser un servidor SSH.")
            }
            guard text.hasPrefix("SSH-") else { return .init(.failure, "En ese puerto responde algo que no es SSH.") }
            let software = text.split(separator: "-", maxSplits: 2).dropFirst(2).first.map(String.init) ?? text
            return .init(.ok, "Es un servidor SSH (\(software)).")
        case .vnc:
            guard !text.isEmpty else { return .init(.failure, "El puerto respondió pero no envió el saludo VNC.") }
            guard let m = text.firstMatch(of: /^RFB (\d{3})\.(\d{3})/), let major = Int(m.1), let minor = Int(m.2) else {
                return .init(.failure, "En ese puerto responde algo que no es VNC.")
            }
            return .init(.ok, major >= 4 ? "Es un servidor VNC (RealVNC)." : "Es un servidor VNC (RFB \(major).\(minor)).")
        }
    }

    public static func describeSSH(status: Int32, stderr: String) -> DiagnosisLine {
        if status == 0 { return .init(.ok, "Inicio de sesión correcto.") }
        let e = stderr.lowercased()
        if e.contains("permission denied") { return .init(.failure, "El servidor rechazó el usuario o la clave (Permission denied).") }
        if e.contains("host key verification failed") { return .init(.failure, "La clave del servidor no coincide con la guardada.") }
        if e.contains("too many authentication failures") {
            return .init(.failure, "Demasiados intentos: el agente ofrece muchas claves. Elige una clave concreta.")
        }
        if e.contains("connection reset") || e.contains("kex_exchange_identification") {
            return .init(.failure, "El servidor cortó la conexión al empezar (¿fail2ban o límite de conexiones?).")
        }
        if e.contains("could not resolve hostname") { return .init(.failure, "No se encuentra el nombre del servidor (o del bastión).") }
        if e.contains("connection timed out") { return .init(.failure, "Sin respuesta al conectar (o del bastión).") }
        if e.contains("connection refused") { return .init(.failure, "Conexión rechazada (o en el bastión).") }
        let last = stderr.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return .init(.failure, "ssh falló: \(last.trimmingCharacters(in: .whitespaces))")
    }

    /// true si el nombre se resuelve (las IP literales siempre).
    public static func resolves(_ host: String) async -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host.split(separator: "%").first.map(String.init) ?? host, &v6) == 1 {
            return true
        }
        return await Task.detached {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            let status = getaddrinfo(host, nil, &hints, &result)
            if let result { freeaddrinfo(result) }
            return status == 0
        }.value
    }
}

/// Filtro de ⌘K: primero los que empiezan por el texto, luego los que lo contienen
/// (nombre, host, grupo) y al final los que lo tienen como subsecuencia del nombre.
public enum QuickSwitcher {
    public static func rank(_ servers: [Server], query: String) -> [Server] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return servers }
        let scored = servers.enumerated().compactMap { index, server -> (Int, Int, Server)? in
            let name = server.name.lowercased()
            let score: Int? = if name.hasPrefix(q) { 0 }
                else if name.contains(q) { 1 }
                else if server.host.lowercased().contains(q) { 2 }
                else if server.group.lowercased().contains(q) { 3 }
                else if isSubsequence(q, of: name) { 4 }
                else { nil }
            return score.map { ($0, index, server) }
        }
        return scored.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var it = haystack.makeIterator()
        return needle.allSatisfy { c in
            while let h = it.next() { if h == c { return true } }
            return false
        }
    }
}
