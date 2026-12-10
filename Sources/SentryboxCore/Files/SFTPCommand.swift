import Foundation

/// Invocación de /usr/bin/sftp en modo lote (órdenes por stdin).
public struct SFTPLaunch: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let environment: [String: String]

    public init(executable: String, arguments: [String], environment: [String: String]) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }
}

public enum SFTPCommand {
    /// Mismas opciones que la terminal (`SSHCommand.options`), con el puerto en `-P`.
    /// `-b -` activa BatchMode: funciona sobre la conexión maestra o con clave/agente.
    public static func launch(for server: Server, askpassPath: String,
                              controlDir: URL = SSHCommand.controlDir) -> SFTPLaunch? {
        guard let o = SSHCommand.options(for: server, askpassPath: askpassPath, controlDir: controlDir, portFlag: "-P"),
              let dest = SSHCommand.destination(server) else { return nil }
        return SFTPLaunch(executable: "/usr/bin/sftp", arguments: o.args + ["-b", "-", dest], environment: o.env)
    }

    /// Servidor SFTP local, sin ssh ni red (pruebas).
    public static func local(serverPath: String = "/usr/libexec/sftp-server") -> SFTPLaunch {
        SFTPLaunch(executable: "/usr/bin/sftp", arguments: ["-D", serverPath, "-b", "-"], environment: [:])
    }
}
