import CryptoKit
import Foundation

public struct SSHLaunch: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let environment: [String: String]
}

/// Construye la invocación de /usr/bin/ssh para un servidor.
public enum SSHCommand {
    /// Límite de macOS para la ruta de un socket Unix (sun_path, incluido el NUL final).
    static let socketPathLimit = 104

    /// Carpeta corta (en /tmp) para que la ruta del socket quepa con cualquier nombre de usuario.
    public static var controlDir: URL {
        URL(fileURLWithPath: "/tmp/sentrybox-\(getuid())")
    }

    /// Crea la carpeta de sockets con permisos 0700 y comprueba que es nuestra (está en /tmp).
    public static func prepareControlDir(_ dir: URL = controlDir) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: dir.path)
        guard (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(), attrs[.type] as? FileAttributeType == .typeDirectory
        else { throw CocoaError(.fileWriteNoPermission) }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }

    /// Socket de la conexión compartida: SHA-1 de usuario@host:puerto (40 caracteres). No se usa `%C`
    /// porque cambia con ProxyJump/ProxyCommand y el monitor (que anula el proxy) no encontraría la maestra.
    public static func controlPath(for server: Server, controlDir: URL = controlDir) -> String {
        let key = "\(server.ssh?.user ?? "")@\(Server.normalizeHost(server.host).lowercased()):\(server.ssh?.port ?? 22)"
        let hex = Insecure.SHA1.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(controlDir.path)/\(hex)"
    }

    /// El nombre son 40 caracteres y ssh crea antes un socket temporal "<ruta>.<16 caracteres>".
    public static func controlPathFits(_ dir: URL) -> Bool {
        dir.path.utf8.count + 1 + 40 + 17 < socketPathLimit
    }

    /// Opciones comunes de ssh y sftp (conexión compartida, huella, autenticación, bastión).
    /// `portFlag` es "-p" para ssh y "-P" para sftp; el destino lo añade quien llama.
    public static func options(for server: Server, askpassPath: String, controlDir: URL = controlDir,
                               controlPersist: String = "60", askHostKey: Bool = false,
                               portFlag: String = "-p") -> (args: [String], env: [String: String])? {
        guard let ssh = server.ssh else { return nil }
        let jump = (ssh.proxyJump ?? "").isEmpty ? nil : ssh.proxyJump
        var args: [String] = controlPathFits(controlDir)
            ? ["-o", "ControlMaster=auto", "-o", "ControlPath=\(controlPath(for: server, controlDir: controlDir))",
               "-o", "ControlPersist=\(controlPersist)"]
            : ["-o", "ControlMaster=no"]
        // Con el enlace caído, la maestra muere en ~30 s (y con ella las lecturas del monitor que esperan).
        args += ["-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3"]
        // Sin escaneo previo (bastión o alias de ~/.ssh/config), ssh pregunta la huella en la terminal.
        args += ["-o", "StrictHostKeyChecking=\(jump != nil || askHostKey ? "ask" : "yes")",
                 portFlag, String(ssh.port)]
        var env = ["TERM": "xterm-256color"]
        switch ssh.auth {
        case .key(let path):
            args += ["-i", path, "-o", "IdentitiesOnly=yes"]
        case .password:
            env["SSH_ASKPASS"] = askpassPath
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["SENTRYBOX_SECRET"] = Keychain.account(server.id, .ssh)
            // Con bastión hay dos logins: la contraseña solo va al destino (es una identidad, no un secreto).
            if jump != nil { env["SENTRYBOX_EXPECT"] = "\(ssh.user)@\(server.host)" }
        case .agent:
            break
        }
        if let jump { args += ["-J", jump] }
        return (args, env)
    }

    /// Orden para el monitor: SOLO por una conexión maestra ya abierta. Si no la hay, `ProxyCommand=/usr/bin/false`
    /// hace que falle al instante en vez de conectar por su cuenta (con llave entraría sin preguntar).
    public static func monitorArguments(for server: Server, controlDir: URL = controlDir, remoteCommand: String) -> [String]? {
        guard let ssh = server.ssh, controlPathFits(controlDir), let dest = destination(server) else { return nil }
        return ["-o", "ControlMaster=no", "-o", "ControlPath=\(controlPath(for: server, controlDir: controlDir))",
                "-o", "ProxyCommand=/usr/bin/false", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
                "-p", String(ssh.port), dest, remoteCommand]
    }

    static func destination(_ server: Server) -> String? {
        server.ssh.map { "\($0.user)@\(server.host)" }
    }

    public static func launch(for server: Server, askpassPath: String, controlDir: URL = controlDir,
                              askHostKey: Bool = false) -> SSHLaunch? {
        guard let o = options(for: server, askpassPath: askpassPath, controlDir: controlDir, askHostKey: askHostKey),
              let dest = destination(server) else { return nil }
        return SSHLaunch(executable: "/usr/bin/ssh", arguments: o.args + [dest], environment: o.env)
    }

    /// Conexión maestra en segundo plano (pestaña Archivos sin terminal abierta): autentica y se queda abierta.
    public static func masterArguments(for server: Server, askpassPath: String, controlDir: URL = controlDir) -> SSHLaunch? {
        guard let o = options(for: server, askpassPath: askpassPath, controlDir: controlDir, controlPersist: "yes"),
              let dest = destination(server) else { return nil }
        return SSHLaunch(executable: "/usr/bin/ssh", arguments: ["-M", "-N", "-f"] + o.args + [dest], environment: o.env)
    }

    /// `ssh -O <command>` (exit o check) sobre la conexión maestra del servidor.
    public static func exitArguments(for server: Server, controlDir: URL = controlDir, command: String = "exit") -> [String] {
        guard let ssh = server.ssh else { return [] }
        return ["-o", "ControlPath=\(controlPath(for: server, controlDir: controlDir))", "-p", String(ssh.port), "-O", command, "\(ssh.user)@\(server.host)"]
    }
}

/// Qué preguntas de ssh responde el ayudante: solo la contraseña de login.
public enum AskpassPolicy {
    public static func shouldAnswer(prompt: String, expect: String? = nil) -> Bool {
        let p = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.hasSuffix("password:") || p.hasSuffix("contraseña:") else { return false }
        guard let expect, !expect.isEmpty else { return true }
        return p.hasPrefix(expect.lowercased() + "'s ") || p.hasPrefix("(" + expect.lowercased() + ") ")
    }
}
