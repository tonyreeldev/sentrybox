import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SSHKeyFileTests {
    private func write(_ text: String, perms: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("key-\(UUID().uuidString)")
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: url.path)
        return url
    }

    @Test func validPrivateKey() throws {
        let url = try write("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----\n", perms: 0o600)
        #expect(SSHKeyFile.check(url) == .ok)
    }

    @Test func pemRSAKeyIsValid() throws {
        let url = try write("-----BEGIN RSA PRIVATE KEY-----\nabc\n", perms: 0o400)
        #expect(SSHKeyFile.check(url) == .ok)
    }

    @Test func tooOpen() throws {
        let url = try write("-----BEGIN OPENSSH PRIVATE KEY-----\n", perms: 0o644)
        #expect(SSHKeyFile.check(url) == .tooOpen(permissions: 0o644))
    }

    @Test func publicKeyIsNotPrivate() throws {
        let url = try write("ssh-ed25519 AAAAC3Nz usuario@mac\n", perms: 0o644)
        #expect(SSHKeyFile.check(url) == .publicKey)
    }

    @Test func otherFileIsNotAKey() throws {
        let url = try write("hola", perms: 0o600)
        #expect(SSHKeyFile.check(url) == .notAKey)
    }

    @Test func missingFile() {
        #expect(SSHKeyFile.check(URL(fileURLWithPath: "/no/existe")) == .missing)
    }

    @Test func fixPermissions() throws {
        let url = try write("-----BEGIN OPENSSH PRIVATE KEY-----\n", perms: 0o644)
        try SSHKeyFile.fixPermissions(url)
        #expect(SSHKeyFile.check(url) == .ok)
    }

    @Test func tildePathExpands() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(SSHKeyFile.expand("~/.ssh/id_ed25519").path == home + "/.ssh/id_ed25519")
        #expect(SSHKeyFile.abbreviate(URL(fileURLWithPath: home + "/.ssh/id_rsa")) == "~/.ssh/id_rsa")
    }
}
