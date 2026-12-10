import Foundation
import Testing
@testable import SentryboxCore

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sbx-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func linuxServer(name: String = "app-prod", group: String = "Oficina") -> Server {
    Server(id: UUID(), name: name, group: group, host: "192.0.2.5", os: .linux,
           ssh: SSHAccess(port: 22, user: "root", auth: .password, proxyJump: nil),
           vnc: nil, rdp: nil, watch: true)
}

private func windowsVNC(name: String = "VM1D226C6", group: String = "Clientes") -> Server {
    Server(id: UUID(), name: name, group: group, host: "192.0.2.20", os: .windows,
           ssh: nil, vnc: VNCAccess(port: 5900, hasPassword: true), rdp: nil, watch: false)
}

@Suite struct ServerStoreTests {
    @Test func roundTrip() throws {
        let file = tempDir().appendingPathComponent("servers.json")
        let store = ServerStore(fileURL: file)
        let servers = [linuxServer(), windowsVNC()]
        try store.save(servers)
        #expect(try store.load() == servers)
    }

    @Test func missingFileIsEmpty() throws {
        let store = ServerStore(fileURL: tempDir().appendingPathComponent("nope/servers.json"))
        #expect(try store.load() == [])
    }

    @Test func corruptFileIsSetAside() throws {
        let dir = tempDir()
        let file = dir.appendingPathComponent("servers.json")
        try "{no es json".write(to: file, atomically: true, encoding: .utf8)
        let store = ServerStore(fileURL: file)
        #expect(try store.load() == [])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let corrupt = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("servers.json.corrupt-") }
        #expect(corrupt.count == 1)
        let content = try String(contentsOf: dir.appendingPathComponent(corrupt[0]), encoding: .utf8)
        #expect(content == "{no es json")
    }

    @Test func groupedOrder() {
        let servers = [
            linuxServer(name: "srv10", group: "Oficina"),
            linuxServer(name: "srv9", group: "Oficina"),
            windowsVNC(name: "a", group: "Clientes"),
            windowsVNC(name: "b", group: ""),
        ]
        let grouped = ServerStore.grouped(servers)
        #expect(grouped.map(\.group) == ["Clientes", "Oficina", "Sin grupo"])
        #expect(grouped[1].servers.map(\.name) == ["srv9", "srv10"])
    }

    @Test func primaryPort() {
        var rdpOnly = windowsVNC()
        rdpOnly.vnc = nil
        rdpOnly.rdp = RDPAccess(port: 3389, user: nil, width: nil, height: nil, shareDrives: false)
        #expect(rdpOnly.primaryPort == 3389)
        var both = windowsVNC()
        both.ssh = SSHAccess(port: 2222, user: "admin", auth: .agent, proxyJump: nil)
        #expect(both.primaryPort == 2222)
    }
}
