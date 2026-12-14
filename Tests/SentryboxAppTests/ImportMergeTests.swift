import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite(.serialized) struct ImportMergeTests {
    @Test func importAddSSHKeepsVNCAndOS() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s30 = Server(name: "Servidor 30", group: "Oficina", host: "192.0.2.30", os: .windows,
                         vnc: VNCAccess(port: 5900, hasPassword: true))
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([s30])
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector())
        let h = ImportedHost(alias: "app-ejemplo", hostName: "192.0.2.30", user: "admin", port: 22,
                             identityFile: "~/.ssh/trabajo_ed25519", proxyJump: nil)
        let n = ImportedHost(alias: "app", hostName: "192.0.2.5", user: "deployer", port: 22, identityFile: nil, proxyJump: nil)
        try model.importHosts(ImportPlan.make([h, n], existing: model.servers), group: "Nuevos")
        #expect(model.servers.count == 2)
        let merged = try #require(model.servers.first { $0.id == s30.id })
        #expect(merged.vnc == s30.vnc && merged.os == .windows && merged.group == "Oficina" && merged.name == "Servidor 30")
        #expect(merged.ssh?.user == "admin" && merged.ssh?.auth == .key(path: "~/.ssh/trabajo_ed25519"))
        #expect(model.servers.last?.name == "app" && model.servers.last?.os == .linux && model.servers.last?.group == "Nuevos")
        #expect(try store.load().count == 2)
    }
}
