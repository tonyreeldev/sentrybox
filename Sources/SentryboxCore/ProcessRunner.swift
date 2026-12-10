import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
}

public enum ProcessRunner {
    /// Ejecuta un programa y devuelve su salida. Al vencer el plazo, termina el proceso.
    public static func run(_ exe: String, _ args: [String], stdin: String? = nil,
                           timeout: Duration = .seconds(10),
                           environment: [String: String] = [:]) async throws -> ProcessResult {
        // runSync bloquea (espera al proceso): se ejecuta fuera del grupo de hilos de Swift Concurrency
        // para no agotarlo cuando hay muchas operaciones a la vez (p. ej. varias órdenes sftp).
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runSync(exe, args, stdin: stdin, timeout: timeout, environment: environment) })
            }
        }
    }

    /// `environment` se añade al entorno heredado (p. ej. SSH_ASKPASS para sftp).
    public static func runSync(_ exe: String, _ args: [String], stdin: String? = nil,
                               timeout: Duration = .seconds(10),
                               environment: [String: String] = [:]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let input = Pipe()
        process.standardInput = input
        try process.run()
        if let stdin { input.fileHandleForWriting.write(Data(stdin.utf8)) }
        try? input.fileHandleForWriting.close()

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        // Leer en paralelo para no bloquear si la salida llena el búfer.
        nonisolated(unsafe) var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter(); DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        if process.isRunning, finished.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
        }
        process.waitUntilExit()
        // Un hijo que heredó la salida (p. ej. la maestra de ssh con el enlace caído) puede dejarla abierta:
        // no se espera más allá del plazo; las lecturas pendientes terminan solas cuando se cierre.
        if group.wait(timeout: .now() + max(2, seconds)) == .timedOut {
            return ProcessResult(status: process.terminationStatus, stdout: "", stderr: "")
        }
        return ProcessResult(status: process.terminationStatus,
                             stdout: String(decoding: outData, as: UTF8.self),
                             stderr: String(decoding: errData, as: UTF8.self))
    }
}
