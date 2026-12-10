import Foundation
import SwiftUI
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite(.serialized) struct ProtocolFilterTests {
    @Test func filtersByConnectionType() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ssh = Server(name: "ssh", group: "", host: "10.0.0.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
        let vnc = Server(name: "vnc", group: "", host: "10.0.0.2", os: .windows, vnc: VNCAccess(port: 5900, hasPassword: false))
        let both = Server(name: "both", group: "", host: "10.0.0.3", os: .windows,
                          ssh: SSHAccess(port: 22, user: "u", auth: .agent), rdp: RDPAccess(port: 3389))
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([ssh, vnc, both])
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector())
        func names() -> Set<String> { Set(model.filteredGroups.flatMap(\.servers).map(\.name)) }
        model.protocolFilter = .ssh; #expect(names() == ["ssh", "both"])
        model.protocolFilter = .vnc; #expect(names() == ["vnc"])
        model.protocolFilter = .rdp; #expect(names() == ["both"])
        model.protocolFilter = .all; #expect(names().count == 3)
        #expect(model.count(.ssh) == 2 && model.count(.vnc) == 1 && model.count(.rdp) == 1 && model.count(.all) == 3)
    }

    @Test func eachTypeHasItsOwnColor() {
        let colors = [ConnectionKind.ssh.color, ConnectionKind.vnc.color, ConnectionKind.rdp.color]
        #expect(Set(colors.map { "\($0)" }).count == 3)
        for c in colors {
            for other in [Theme.monitorCPU, Theme.monitorRAM, Theme.monitorDisk, Theme.warning, Theme.error, Theme.success] {
                #expect(c != other)
            }
        }
    }
}
