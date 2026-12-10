import Foundation

public protocol MonitorReading: Sendable {
    func read(_ server: Server) async throws -> MonitorSample
}

/// Lee el monitor por la conexión maestra que ya abrió la terminal, Archivos o «Vigilar».
public struct MonitorReader: MonitorReading {
    let controlDir: URL
    let timeout: Duration

    public init(controlDir: URL = SSHCommand.controlDir, timeout: Duration = .seconds(10)) {
        self.controlDir = controlDir
        self.timeout = timeout
    }

    public static func remoteCommand(for server: Server) -> String {
        server.os == .windows ? WindowsMonitor.remoteCommand : LinuxMonitor.script
    }

    public func read(_ server: Server) async throws -> MonitorSample {
        guard let args = SSHCommand.monitorArguments(for: server, controlDir: controlDir,
                                                      remoteCommand: Self.remoteCommand(for: server)) else {
            throw MonitorError.noConnection
        }
        let start = ContinuousClock.now
        let r = try await ProcessRunner.run("/usr/bin/ssh", args, timeout: timeout)
        if ContinuousClock.now - start >= timeout { throw MonitorError.timedOut }
        guard r.status == 0 else { throw Self.error(from: r.stderr, status: r.status) }
        return server.os == .windows ? try WindowsMonitor.parse(r.stdout, now: Date())
                                     : try LinuxMonitor.parse(r.stdout, now: Date())
    }

    public static let sessionRefusedMessage =
        "el servidor no acepta más sesiones por esta conexión (límite MaxSessions). Cierra sus pestañas y vuelve a conectar."

    public static func error(from stderr: String, status: Int32) -> MonitorError {
        let s = stderr.lowercased()
        if s.contains("session open refused") { return .failed(sessionRefusedMessage) }
        let noConnection = ["control socket connect", "no such file or directory", "permission denied (",
                            "host key verification failed", "connection refused", "connection closed",
                            "kex_exchange_identification", "broken pipe", "connection reset", "timed out",
                            "proxycommand", "could not resolve"]
        if status == 255, noConnection.contains(where: s.contains) { return .noConnection }
        if s.contains("control socket connect") { return .noConnection }
        let last = stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? "código \(status)"
        return .failed(last.trimmingCharacters(in: .whitespaces))
    }
}
