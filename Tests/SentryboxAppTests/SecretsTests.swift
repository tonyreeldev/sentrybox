import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

final class AppMemoryStore: SecretStore, @unchecked Sendable {
    var items: [String: String] = [:]
    func get(_ account: String) throws -> String? { items[account] }
    func set(_ secret: String, for account: String) throws { items[account] = secret }
    func delete(_ account: String) throws { items[account] = nil }
    func accounts() throws -> [String] { Array(items.keys) }
}

@MainActor @Suite struct SecretsTests {
    @Test func savedVNCPasswordGoesToTheSingleItem() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = Server(name: "s", group: "", host: "127.0.0.1", os: .windows, vnc: VNCAccess(port: 1, hasPassword: false))
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([server])
        let keychain = AppMemoryStore()
        let model = AppModel(store: store, secrets: SecretVault(store: keychain))
        model.saveVNCPassword(server.id, "clave")
        #expect(Set(keychain.items.keys) == [SecretVault.vaultAccount])
        #expect(try model.secrets.get(Keychain.account(server.id, .vnc)) == "clave")
    }
}
