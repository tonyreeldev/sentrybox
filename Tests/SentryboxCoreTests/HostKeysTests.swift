import Foundation
import Testing
@testable import SentryboxCore

@Suite struct HostKeysTests {
    let ed = "10.0.0.5 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEDkey"
    let rsa = "10.0.0.5 ssh-rsa AAAAB3NzaC1yc2EAAAADAQABRSAkey"
    let fp: (String) -> String? = { line in
        line.contains("ssh-ed25519") ? "SHA256:ED" : (line.contains("ssh-rsa") ? "SHA256:RSA" : nil)
    }

    @Test func hostPattern() {
        #expect(HostKeys.hostPattern(host: "10.0.0.5", port: 22) == "10.0.0.5")
        #expect(HostKeys.hostPattern(host: "fe80::1", port: 2222) == "[fe80::1]:2222")
    }

    @Test func emptyScanIsUnreachable() {
        #expect(HostKeys.evaluate(scanOutput: "", knownFingerprints: [:], fingerprintOf: fp) == .unreachable)
        #expect(HostKeys.evaluate(scanOutput: "# 10.0.0.5:22 SSH-2.0\n", knownFingerprints: [:], fingerprintOf: fp) == .unreachable)
    }

    @Test func unknownPrefersEd25519() {
        let status = HostKeys.evaluate(scanOutput: "\(rsa)\n\(ed)\n", knownFingerprints: [:], fingerprintOf: fp)
        #expect(status == .unknown(type: "ssh-ed25519", fingerprint: "SHA256:ED", keyLine: ed))
    }

    @Test func knownWhenMatches() {
        let status = HostKeys.evaluate(scanOutput: ed, knownFingerprints: ["ssh-ed25519": "SHA256:ED"], fingerprintOf: fp)
        #expect(status == .known)
    }

    @Test func changedWhenDifferent() {
        let status = HostKeys.evaluate(scanOutput: ed, knownFingerprints: ["ssh-ed25519": "SHA256:OLD"], fingerprintOf: fp)
        #expect(status == .changed(type: "ssh-ed25519", expected: "SHA256:OLD", received: "SHA256:ED", keyLine: ed))
    }

    @Test func changedWhenOnlyOtherTypeKnown() {
        // El servidor ya no ofrece la clave RSA conocida: no se confía en la nueva sin preguntar.
        let status = HostKeys.evaluate(scanOutput: ed, knownFingerprints: ["ssh-rsa": "SHA256:RSA"], fingerprintOf: fp)
        #expect(status == .changed(type: "ssh-ed25519", expected: "SHA256:RSA", received: "SHA256:ED", keyLine: ed))
    }

    @Test func trustAppendsAndReplaces() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kh-\(UUID().uuidString)")
        let file = dir.appendingPathComponent("known_hosts")
        let realKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        let otherKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA7dXrH2V0kwMtHHyhuGgMqlrKe0kA4GQ5LTOrFgM2fF"
        try await HostKeys.trust(keyLine: "x \(realKey)", host: "10.0.0.5", port: 2222, knownHosts: file, replacing: false)
        var text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == "[10.0.0.5]:2222 \(realKey)\n")
        let perms = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        try await HostKeys.trust(keyLine: "x \(otherKey)", host: "10.0.0.5", port: 2222, knownHosts: file, replacing: true)
        text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.split(separator: "\n").filter { $0.hasPrefix("[10.0.0.5]:2222 ") }.count == 1)
        #expect(text.contains(otherKey))
    }
}

@Suite struct HostKeysRealToolsTests {
    @Test func fingerprintOfRealKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = dir.appendingPathComponent("k").path
        _ = try ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key])
        let pub = try String(contentsOfFile: key + ".pub", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = pub.split(separator: " ")
        let line = "10.0.0.5 \(parts[0]) \(parts[1])"
        let expected = try ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-l", "-f", key + ".pub"]).stdout
            .split(separator: " ")[1]
        #expect(HostKeys.fingerprint(ofKeyLine: line) == String(expected))
    }

    @Test func replacingKeepsUserBackupFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("known_hosts")
        try "otro.host ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n"
            .write(to: file, atomically: true, encoding: .utf8)
        try await HostKeys.trust(keyLine: "x ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA7dXrH2V0kwMtHHyhuGgMqlrKe0kA4GQ5LTOrFgM2fF",
                                 host: "10.0.0.5", port: 22, knownHosts: file, replacing: true)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("otro.host "))
        #expect(text.contains("10.0.0.5 ssh-ed25519"))
    }
}
