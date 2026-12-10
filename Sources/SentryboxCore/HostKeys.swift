import Foundation

public enum HostKeyStatus: Equatable, Sendable {
    case known
    case unknown(type: String, fingerprint: String, keyLine: String)
    case changed(type: String, expected: String, received: String, keyLine: String)
    case unreachable
}

/// Verificación de la clave del servidor antes de conectar (ssh corre luego con StrictHostKeyChecking=yes).
public enum HostKeys {
    static let preferredTypes = ["ssh-ed25519", "ecdsa-sha2-nistp256", "ssh-rsa"]

    public static var defaultKnownHosts: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/known_hosts")
    }

    public static func hostPattern(host: String, port: Int) -> String {
        port == 22 ? host : "[\(host)]:\(port)"
    }

    /// Decide el estado a partir de la salida de ssh-keyscan y las huellas ya conocidas (tipo → huella).
    public static func evaluate(scanOutput: String, knownFingerprints: [String: String],
                                fingerprintOf: (String) -> String?) -> HostKeyStatus {
        var scanned: [String: String] = [:]   // tipo → línea
        for raw in scanOutput.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(separator: " ")
            guard parts.count >= 3 else { continue }
            scanned[String(parts[1])] = line
        }
        guard !scanned.isEmpty else { return .unreachable }

        // Comparar primero con los tipos que ya conocemos.
        for type in scanned.keys.sorted() where knownFingerprints[type] != nil {
            let line = scanned[type]!
            let received = fingerprintOf(line) ?? ""
            if received == knownFingerprints[type] { return .known }
        }
        let type = preferredTypes.first { scanned[$0] != nil } ?? scanned.keys.sorted()[0]
        let line = scanned[type]!
        let received = fingerprintOf(line) ?? ""
        if let expected = knownFingerprints[type] ?? knownFingerprints.sorted(by: { $0.key < $1.key }).first?.value {
            return .changed(type: type, expected: expected, received: received, keyLine: line)
        }
        return .unknown(type: type, fingerprint: received, keyLine: line)
    }

    /// Con bastión no se puede escanear la clave desde aquí: ssh la pregunta en la terminal.
    public static func canPrecheck(_ server: Server) -> Bool {
        (server.ssh?.proxyJump ?? "").isEmpty
    }

    /// true si `host` es un alias de ~/.ssh/config que apunta a otro nombre (ssh -G lo resuelve).
    public static func isSSHConfigAlias(_ host: String) async -> Bool {
        guard let out = try? await ProcessRunner.run("/usr/bin/ssh", ["-G", "--", host], timeout: .seconds(3)),
              out.status == 0 else { return false }
        let resolved = out.stdout.split(separator: "\n").first { $0.hasPrefix("hostname ") }?.dropFirst("hostname ".count)
        return resolved.map { String($0).lowercased() != host.lowercased() } ?? false
    }

    public static func check(host: String, port: Int, knownHosts: URL = defaultKnownHosts) async -> HostKeyStatus {
        guard let scan = try? await ProcessRunner.run("/usr/bin/ssh-keyscan",
                                                      ["-T", "5", "-p", String(port), host],
                                                      timeout: .seconds(8)) else { return .unreachable }
        var known: [String: String] = [:]
        if FileManager.default.fileExists(atPath: knownHosts.path),
           let found = try? await ProcessRunner.run("/usr/bin/ssh-keygen",
                                                    ["-F", hostPattern(host: host, port: port), "-f", knownHosts.path]) {
            for raw in found.stdout.split(separator: "\n") where !raw.hasPrefix("#") {
                let parts = raw.split(separator: " ")
                guard parts.count >= 3, let fp = fingerprint(ofKeyLine: String(raw)) else { continue }
                known[String(parts[1])] = fp
            }
        }
        return evaluate(scanOutput: scan.stdout, knownFingerprints: known, fingerprintOf: fingerprint(ofKeyLine:))
    }

    /// Huella SHA256 de una línea "host tipo clave".
    public static func fingerprint(ofKeyLine line: String) -> String? {
        guard let result = try? ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-l", "-f", "-"], stdin: line + "\n"),
              result.status == 0 else { return nil }
        return result.stdout.split(separator: " ").first { $0.hasPrefix("SHA256:") }.map(String.init)
    }

    /// Guarda la clave en known_hosts con el patrón correcto. `replacing` borra antes las del host.
    public static func trust(keyLine: String, host: String, port: Int,
                             knownHosts: URL = defaultKnownHosts, replacing: Bool) async throws {
        let fm = FileManager.default
        let dir = knownHosts.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        if !fm.fileExists(atPath: knownHosts.path) {
            fm.createFile(atPath: knownHosts.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let pattern = hostPattern(host: host, port: port)
        let parts = keyLine.split(separator: " ")
        guard parts.count >= 3 else { return }
        if replacing {
            // No se usa `ssh-keygen -R`: reescribe known_hosts.old, que es el respaldo del usuario.
            // ssh-keygen -F da los números de línea del host (también con nombres cifrados); se quitan
            // esas líneas trabajando con bytes, sin tocar nada más del archivo.
            let found = try await ProcessRunner.run("/usr/bin/ssh-keygen", ["-F", pattern, "-f", knownHosts.path])
            let lineNumbers = Set(found.stdout.split(separator: "\n").compactMap { line -> Int? in
                guard line.hasPrefix("# Host "), let n = line.split(separator: " ").last else { return nil }
                return Int(n)
            })
            if !lineNumbers.isEmpty {
                let data = try Data(contentsOf: knownHosts)
                var kept = Data()
                for (index, line) in data.split(separator: 0x0A, omittingEmptySubsequences: false).enumerated()
                where !lineNumbers.contains(index + 1) {
                    if !kept.isEmpty { kept.append(0x0A) }
                    kept.append(contentsOf: line)
                }
                try kept.write(to: knownHosts, options: .atomic)
            }
        }
        // Añadir al final sin reescribir lo que ya hay (aunque tenga bytes que no son UTF-8).
        let handle = try FileHandle(forUpdating: knownHosts)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var entry = Data("\(pattern) \(parts[1]) \(parts[2])\n".utf8)
        if size > 0 {
            try handle.seek(toOffset: size - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { entry.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: entry)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: knownHosts.path)
    }
}
