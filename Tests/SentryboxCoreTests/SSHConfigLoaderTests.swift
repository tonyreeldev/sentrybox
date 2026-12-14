import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SSHConfigLoaderTests {
    func tempSSHDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("sbssh-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("conf.d"), withIntermediateDirectories: true)
        return d
    }
    func write(_ text: String, _ url: URL) throws { try text.write(to: url, atomically: true, encoding: .utf8) }

    @Test func followsRelativeInclude() throws {
        let d = try tempSSHDir(); defer { try? FileManager.default.removeItem(at: d) }
        try write("Include trabajo_config\nHost propio\n  HostName 1.1.1.1\n", d.appendingPathComponent("config"))
        try write("Host servidor26\n  HostName 192.0.2.26\n  User admin\n", d.appendingPathComponent("trabajo_config"))
        let hosts = SSHConfigLoader.load(d.appendingPathComponent("config"))
        #expect(Set(hosts.map(\.alias)) == ["propio", "servidor26"])
        #expect(hosts.first { $0.alias == "servidor26" }?.user == "admin")
    }

    @Test func includeWithWildcard() throws {
        let d = try tempSSHDir(); defer { try? FileManager.default.removeItem(at: d) }
        try write("Include conf.d/*\n", d.appendingPathComponent("config"))
        try write("Host a\n  HostName 1.1.1.1\n", d.appendingPathComponent("conf.d/uno"))
        try write("Host b\n  HostName 2.2.2.2\n", d.appendingPathComponent("conf.d/dos"))
        #expect(Set(SSHConfigLoader.load(d.appendingPathComponent("config")).map(\.alias)) == ["a", "b"])
    }

    @Test func includeCycleStops() throws {
        let d = try tempSSHDir(); defer { try? FileManager.default.removeItem(at: d) }
        try write("Include otro\nHost a\n  HostName 1.1.1.1\n", d.appendingPathComponent("config"))
        try write("Include config\nHost b\n  HostName 2.2.2.2\n", d.appendingPathComponent("otro"))
        #expect(SSHConfigLoader.load(d.appendingPathComponent("config")).map(\.alias).sorted() == ["a", "b"])
    }

    @Test func mergesAliasesOfSameHost() throws {
        let d = try tempSSHDir(); defer { try? FileManager.default.removeItem(at: d) }
        try write("Host app-ejemplo servidor30\n  HostName 192.0.2.30\n  User admin\n", d.appendingPathComponent("config"))
        #expect(SSHConfigLoader.load(d.appendingPathComponent("config")).map(\.alias) == ["app-ejemplo"])
    }

    @Test func missingFileGivesNothing() {
        #expect(SSHConfigLoader.load(URL(fileURLWithPath: "/no/existe/config")).isEmpty)
    }

    // MARK: Plan

    let h30 = ImportedHost(alias: "app-ejemplo", hostName: "192.0.2.30", user: "admin", port: 22,
                           identityFile: "~/.ssh/trabajo_ed25519", proxyJump: nil)

    @Test func planAddsSSHToExistingByAddress() {
        let s30 = Server(name: "Servidor 30", group: "Oficina", host: "192.0.2.30", os: .windows, vnc: VNCAccess(port: 5900, hasPassword: true))
        #expect(ImportPlan.make([h30], existing: [s30]) == [ImportPlanItem(host: h30, action: .addSSH(to: s30.id))])
    }

    @Test func planMatchesByNameToo() {
        let s = Server(name: "app-ejemplo", group: "", host: "app-ejemplo.local", os: .windows, rdp: RDPAccess(port: 3389))
        #expect(ImportPlan.make([h30], existing: [s]).first?.action == .addSSH(to: s.id))
    }

    @Test func planSkipsServerThatAlreadyHasSSH() {
        let s = Server(name: "x", group: "", host: "192.0.2.30", os: .windows, ssh: SSHAccess(port: 22, user: "a", auth: .agent))
        #expect(ImportPlan.make([h30], existing: [s]).isEmpty)
    }

    @Test func planNewForUnknown() {
        #expect(ImportPlan.make([h30], existing: []) == [ImportPlanItem(host: h30, action: .new)])
    }
}
