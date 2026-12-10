import Testing
@testable import SentryboxCore

@Suite struct ImportedHostAccessTests {
    @Test func keyUserPortAndJumpCarryOver() {
        let host = ImportedHost(alias: "bastion", hostName: "bastion.example.com", user: "ops", port: 2222,
                                identityFile: "~/.ssh/id_ed25519", proxyJump: "salto")
        #expect(host.sshAccess(defaultUser: "tony")
                == SSHAccess(port: 2222, user: "ops", auth: .key(path: "~/.ssh/id_ed25519"), proxyJump: "salto"))
    }

    @Test func noIdentityMeansAgentAndNoUserMeansLocalUser() {
        let host = ImportedHost(alias: "app", hostName: "192.0.2.5", user: nil, port: 22, identityFile: nil, proxyJump: nil)
        #expect(host.sshAccess(defaultUser: "tony") == SSHAccess(port: 22, user: "tony", auth: .agent, proxyJump: nil))
    }
}
