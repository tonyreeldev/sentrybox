import Foundation

public enum KeyFileStatus: Equatable, Sendable {
    case ok
    case missing
    case publicKey
    case notAKey
    case tooOpen(permissions: Int)
}

/// Revisa un archivo de clave privada antes de usarlo con ssh.
public enum SSHKeyFile {
    public static func expand(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    public static func abbreviate(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    public static func check(_ url: URL) -> KeyFileStatus {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .missing }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 64)) ?? Data(), as: UTF8.self)
        if head.hasPrefix("ssh-") || head.hasPrefix("ecdsa-") || head.hasPrefix("sk-") { return .publicKey }
        guard head.hasPrefix("-----BEGIN "), head.contains("PRIVATE KEY-----") else { return .notAKey }
        let perms = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0
        // ssh exige que ni el grupo ni otros puedan leerla.
        if perms & 0o077 != 0 { return .tooOpen(permissions: perms) }
        return .ok
    }

    public static func fixPermissions(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// true si la clave está protegida con frase (ssh-keygen no la abre con frase vacía).
    public static func needsPassphrase(_ url: URL) -> Bool {
        guard let out = try? ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-y", "-P", "", "-f", url.path],
                                                   timeout: .seconds(5)) else { return false }
        return out.status != 0 && out.stderr.lowercased().contains("passphrase")
    }
}
