import Foundation

public enum HostKeyCheck: Equatable, Sendable {
    case trusted, unknown, changed
}

public protocol VNCHostKeyVerifier: Sendable {
    func check(host: String, port: Int, fingerprint: String) -> HostKeyCheck
}

extension VNCHostKeyVerifier {
    /// ¿Hay una huella guardada para host:puerto? (entonces el servidor debe seguir usando RA2).
    func knows(host: String, port: Int) -> Bool {
        check(host: host, port: port, fingerprint: "") != .unknown
    }
}

/// Huellas de servidores RealVNC confirmadas por el usuario: «host:puerto huella-sha256-hex», una por línea.
public final class VNCKnownHosts: VNCHostKeyVerifier, @unchecked Sendable {
    public static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Sentrybox/vnc_known_hosts")

    let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) { self.fileURL = fileURL }

    static func key(_ host: String, _ port: Int) -> String { "\(host):\(port)" }

    private func lines() -> [String] {
        ((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    public func check(host: String, port: Int, fingerprint: String) -> HostKeyCheck {
        lock.withLock {
            let prefix = Self.key(host, port) + " "
            guard let line = lines().first(where: { $0.hasPrefix(prefix) }) else { return .unknown }
            return line.dropFirst(prefix.count) == fingerprint ? .trusted : .changed
        }
    }

    /// Guarda (o reemplaza) la huella de host:puerto. Las demás líneas se conservan tal cual.
    public func trust(host: String, port: Int, fingerprint: String) throws {
        try lock.withLock {
            let prefix = Self.key(host, port) + " "
            let kept = lines().filter { !$0.hasPrefix(prefix) }
            let text = (kept + [prefix + fingerprint]).joined(separator: "\n") + "\n"
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            try Data(text.utf8).write(to: fileURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }
}
