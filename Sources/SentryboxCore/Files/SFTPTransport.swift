import Foundation

/// RemoteFiles sobre /usr/bin/sftp: un proceso por operación (rápido gracias a ControlMaster),
/// órdenes por stdin en modo lote; el lote se corta al primer error (estado ≠ 0).
public final class SFTPTransport: RemoteFiles, @unchecked Sendable {
    public static var defaultTempRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Sentrybox")
    }

    let launch: SFTPLaunch
    let tempRoot: URL

    public init(launch: SFTPLaunch, tempRoot: URL = SFTPTransport.defaultTempRoot) {
        self.launch = launch
        self.tempRoot = tempRoot
    }

    // MARK: Escape

    /// sftp aplica comodines aun entre comillas; con barra invertida fuera de comillas no.
    /// Se escapa todo ASCII que no sea alfanumérico ni seguro; lo no ASCII (ñ, tildes) va tal cual.
    public static func escape(_ path: String) -> String {
        let safe = Set("/._-,:@+=%".unicodeScalars)
        var out = String.UnicodeScalarView()
        // Por escalares: Swift junta CR+LF en un solo carácter y lo dejaría pasar sin escapar.
        for u in path.unicodeScalars {
            if u.isASCII, !(CharacterSet.alphanumerics.contains(u) || safe.contains(u)) { out.append("\\") }
            out.append(u)
        }
        return String(out)
    }

    static func checked(_ path: String) throws -> String {
        // Ningún carácter de control: un salto de línea partiría el lote en dos órdenes.
        guard !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw RemoteFilesError.invalidName(path)
        }
        return escape(path)
    }

    // MARK: Ejecución

    /// `ls` sin ruta no corta el lote al fallar (estado 0): su error solo sale por stderr.
    @discardableResult
    func run(_ commands: [String], subject: String, timeout: Duration = .seconds(60)) async throws -> String {
        let r = try await ProcessRunner.run(launch.executable, launch.arguments,
                                            stdin: commands.joined(separator: "\n") + "\n",
                                            timeout: timeout, environment: launch.environment)
        guard r.status == 0, !r.stderr.contains("remote readdir") else { throw Self.error(from: r.stderr, subject: subject) }
        return r.stdout
    }

    public static func error(from stderr: String, subject: String) -> RemoteFilesError {
        let s = stderr.lowercased()
        // «user@host: Permission denied (publickey,password)» es la autenticación de ssh (la maestra se perdió
        // y sftp -b no puede pedir contraseña), no un permiso del archivo.
        if s.contains("permission denied (") || s.contains("host key verification failed") { return .connectionLost }
        if s.contains("permission denied") { return .permissionDenied(subject) }
        if s.contains("not found") || s.contains("no such file") { return .notFound(subject) }
        if s.contains("subsystem request failed") { return .noSFTP }
        if s.isEmpty || s.contains("connection closed") || s.contains("broken pipe") || s.contains("connection refused")
            || s.contains("timed out") || s.contains("could not resolve") || s.contains("connection reset") {
            return .connectionLost
        }
        let last = stderr.split(separator: "\n").last.map(String.init) ?? stderr
        return .other(last.trimmingCharacters(in: .whitespaces))
    }

    /// Carpeta temporal privada (0700) para una operación; se borra al terminar.
    func withTemp<T>(_ body: (URL) async throws -> T) async throws -> T {
        let dir = tempRoot.appendingPathComponent("sftp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    // MARK: RemoteFiles

    public func home() async throws -> String {
        let out = try await run(["pwd"], subject: "~")
        guard let line = out.split(separator: "\n").first(where: { $0.hasPrefix("Remote working directory: ") }) else {
            throw RemoteFilesError.other("sin carpeta de inicio")
        }
        return String(line.dropFirst("Remote working directory: ".count))
    }

    public func list(_ dir: String) async throws -> [RemoteEntry] {
        SFTPListing.parse(try await run(["cd \(try Self.checked(dir))", "ls -la"], subject: dir))
    }

    public func stat(_ path: String) async throws -> RemoteEntry? {
        let name = RemotePath.name(path)
        do {
            return try await list(RemotePath.parent(path)).first { $0.name == name }
        } catch RemoteFilesError.notFound {
            return nil
        }
    }

    public func download(_ path: String) async throws -> Data {
        try await withTemp { dir in
            let local = dir.appendingPathComponent("f")
            try await download(path, to: local)
            return try Data(contentsOf: local)
        }
    }

    public func download(_ path: String, to local: URL) async throws {
        try await run(["get \(try Self.checked(path)) \(try Self.checked(local.path))"], subject: path, timeout: .seconds(600))
    }

    public func upload(_ data: Data, to path: String) async throws {
        try await withTemp { dir in
            let local = dir.appendingPathComponent("f")
            // Nace 0600: sftp put crea el archivo remoto con el modo del local, y así un .bak o un
            // archivo nuevo nunca queda abierto aunque falle el chmod que lo sigue.
            guard FileManager.default.createFile(atPath: local.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw RemoteFilesError.other("no se pudo preparar el archivo temporal")
            }
            try await run(["put \(try Self.checked(local.path)) \(try Self.checked(path))"], subject: path, timeout: .seconds(600))
        }
    }

    public func upload(file local: URL, to path: String) async throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: local.path, isDirectory: &isDir) else {
            throw RemoteFilesError.notFound(local.path)
        }
        guard isDir.boolValue else {
            try await run(["put \(try Self.checked(local.path)) \(try Self.checked(path))"], subject: path, timeout: .seconds(600))
            return
        }
        if !(try await isDirectory(path)) { try await makeDirectory(path) }
        for child in try FileManager.default.contentsOfDirectory(atPath: local.path) {
            try await upload(file: local.appendingPathComponent(child), to: RemotePath.join(path, child))
        }
    }

    public func rename(_ from: String, to: String) async throws {
        try await run(["rename \(try Self.checked(from)) \(try Self.checked(to))"], subject: from)
    }

    public func remove(_ path: String) async throws {
        try await run(["rm \(try Self.checked(path))"], subject: path)
    }

    public func removeRecursively(_ path: String) async throws {
        for entry in try await list(path) {
            let child = RemotePath.join(path, entry.name)
            if entry.isDirectory { try await removeRecursively(child) } else { try await remove(child) }
        }
        try await run(["rmdir \(try Self.checked(path))"], subject: path)
    }

    public func makeDirectory(_ path: String) async throws {
        try await run(["mkdir \(try Self.checked(path))"], subject: path)
    }

    public func chmod(_ path: String, mode: Int) async throws {
        try await run(["chmod \(String(mode, radix: 8)) \(try Self.checked(path))"], subject: path)
    }

    public func isDirectory(_ path: String) async throws -> Bool {
        do {
            try await run(["cd \(try Self.checked(path))"], subject: path)
            return true
        } catch RemoteFilesError.connectionLost {
            throw RemoteFilesError.connectionLost
        } catch {
            return false
        }
    }
}
