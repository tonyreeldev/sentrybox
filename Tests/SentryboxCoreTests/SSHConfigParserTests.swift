import Testing
@testable import SentryboxCore

@Suite struct SSHConfigParserTests {
    let sample = """
    # comentario
    Host *
        ServerAliveInterval 30

    Host app app-prod
        HOSTNAME 192.0.2.5
        User root

    Host bastion
        HostName bastion.example.com
        Port 2222
        IdentityFile ~/.ssh/id_ed25519
        ProxyJump salto

    Match host x
        User nadie

    Include ~/.ssh/otros
    """

    @Test func parsesHosts() {
        let hosts = SSHConfigParser.parse(sample)
        #expect(hosts == [
            ImportedHost(alias: "app", hostName: "192.0.2.5", user: "root", port: 22, identityFile: nil, proxyJump: nil),
            ImportedHost(alias: "app-prod", hostName: "192.0.2.5", user: "root", port: 22, identityFile: nil, proxyJump: nil),
            ImportedHost(alias: "bastion", hostName: "bastion.example.com", user: nil, port: 2222,
                         identityFile: "~/.ssh/id_ed25519", proxyJump: "salto"),
        ])
    }

    @Test func matchBlockIgnored() {
        #expect(!SSHConfigParser.parse(sample).contains { $0.user == "nadie" })
    }

    @Test func hostNameDefaultsToAlias() {
        let hosts = SSHConfigParser.parse("Host solo\n  User x\n")
        #expect(hosts.first?.hostName == "solo")
        #expect(hosts.first?.port == 22)
    }

    @Test func equalsSeparator() {
        let hosts = SSHConfigParser.parse("Host a\n  HostName=1.2.3.4\n  Port = 2200\n")
        #expect(hosts.first?.hostName == "1.2.3.4")
        #expect(hosts.first?.port == 2200)
    }
}
