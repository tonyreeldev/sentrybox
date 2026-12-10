import Foundation
import SentryboxCore

/// Conexión de la pestaña Archivos: la maestra de ControlMaster (que la terminal ya comparte) y el transporte sftp.
@MainActor protocol FilesConnector: AnyObject {
    /// Abre la conexión maestra en segundo plano si no hay una (sin terminal, o venció ControlPersist).
    func ensureMaster(for server: Server) async throws
    /// ¿Hay una maestra viva? (`ssh -O check`, local, sin red).
    func hasMaster(for server: Server) async -> Bool
    /// La cierra (sin esperar). Solo se llama cuando no quedan terminales ni pestañas de Archivos del servidor.
    func closeMaster(for server: Server)
    func files(for server: Server) -> RemoteFiles
}

@MainActor final class SystemFilesConnector: FilesConnector {
    func hasMaster(for server: Server) async -> Bool {
        guard server.ssh != nil else { return false }
        let r = try? await ProcessRunner.run("/usr/bin/ssh", SSHCommand.exitArguments(for: server, command: "check"),
                                             timeout: .seconds(5))
        return r?.status == 0
    }

    func ensureMaster(for server: Server) async throws {
        try? SSHCommand.prepareControlDir()
        let check = try await ProcessRunner.run("/usr/bin/ssh", SSHCommand.exitArguments(for: server, command: "check"),
                                                timeout: .seconds(5))
        if check.status == 0 { return }
        guard let launch = SSHCommand.masterArguments(for: server, askpassPath: AppModel.askpassPath) else {
            throw RemoteFilesError.other("el servidor no tiene SSH")
        }
        try await Self.runMaster(launch)
    }

    /// `ssh -f` deja un proceso hijo con las salidas heredadas: no se leen tuberías (nunca llegarían a EOF);
    /// stderr va a un archivo temporal para poder explicar el error.
    nonisolated static func runMaster(_ launch: SSHLaunch) async throws {
        let errURL = SFTPTransport.defaultTempRoot.appendingPathComponent("master-\(UUID().uuidString).log")
        try FileManager.default.createDirectory(at: errURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: errURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: errURL) }
        let errHandle = try FileHandle(forWritingTo: errURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments
        process.environment = ProcessInfo.processInfo.environment.merging(launch.environment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errHandle
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { process.terminationHandler = nil; continuation.resume(throwing: error) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if process.isRunning { process.terminate() } }
        }
        try? errHandle.close()
        guard status == 0 else {
            let detail = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            throw SFTPTransport.error(from: detail, subject: "")
        }
    }

    func closeMaster(for server: Server) {
        let args = SSHCommand.exitArguments(for: server)
        Task.detached { _ = try? await ProcessRunner.run("/usr/bin/ssh", args, timeout: .seconds(5)) }
    }

    func files(for server: Server) -> RemoteFiles {
        let launch = SFTPCommand.launch(for: server, askpassPath: AppModel.askpassPath)
            ?? SFTPLaunch(executable: "/usr/bin/false", arguments: [], environment: [:])
        // Si la maestra se perdió (se cerró la terminal y venció ControlPersist, o hubo un corte),
        // la operación la reabre una vez y reintenta.
        return ReconnectingFiles(SFTPTransport(launch: launch)) { [weak self] in try await self?.ensureMaster(for: server) }
    }
}
