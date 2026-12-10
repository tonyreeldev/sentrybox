import Foundation

/// Sistema del servidor según el saludo de su servidor SSH (sin iniciar sesión):
/// «SSH-2.0-OpenSSH_for_Windows_…» → Windows; cualquier otro OpenSSH → Linux/Unix.
public enum SSHBanner {
    public static func os(fromScan text: String) -> ServerOS? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("#") && line.contains("SSH-") {
            return line.lowercased().contains("windows") ? .windows : .linux
        }
        return nil
    }

    public static func detect(host: String, port: Int) async -> ServerOS? {
        guard let r = try? await ProcessRunner.run("/usr/bin/ssh-keyscan", ["-T", "3", "-t", "ed25519", "-p", String(port), host],
                                                   timeout: .seconds(5)) else { return nil }
        return os(fromScan: r.stderr + "\n" + r.stdout)
    }
}
