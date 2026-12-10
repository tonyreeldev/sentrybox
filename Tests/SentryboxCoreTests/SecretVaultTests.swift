import Foundation
import Testing
@testable import SentryboxCore

/// Llavero en memoria que cuenta las lecturas (cada lectura real puede mostrar un aviso de macOS).
final class MemoryStore: SecretStore, @unchecked Sendable {
    var items: [String: String] = [:]
    var reads = 0
    func get(_ account: String) throws -> String? { reads += 1; return items[account] }
    func set(_ secret: String, for account: String) throws { items[account] = secret }
    func delete(_ account: String) throws { items[account] = nil }
    func accounts() throws -> [String] { Array(items.keys) }
}

@Suite struct SecretVaultTests {
    @Test func roundTripInOneItem() throws {
        let store = MemoryStore()
        let vault = SecretVault(store: store)
        try vault.set("uno", for: "a-vnc")
        try vault.set("dos ñ", for: "b-ssh")
        #expect(Set(store.items.keys) == [SecretVault.vaultAccount])
        let reopened = SecretVault(store: store)
        #expect(try reopened.get("a-vnc") == "uno")
        #expect(try reopened.get("b-ssh") == "dos ñ")
        #expect(try reopened.get("c-vnc") == nil)
    }

    @Test func readsTheKeychainOnlyOnce() throws {
        let store = MemoryStore()
        try SecretVault(store: store).set("x", for: "a-vnc")
        store.reads = 0
        let vault = SecretVault(store: store)
        try vault.load()
        _ = try vault.get("a-vnc"); _ = try vault.get("b-vnc"); try vault.set("y", for: "c-vnc")
        #expect(store.reads == 1)
    }

    @Test func migratesOldItemsAndDeletesThem() throws {
        let store = MemoryStore()
        store.items = ["a-vnc": "uno", "b-ssh": "dos"]
        let vault = SecretVault(store: store)
        try vault.load()
        #expect(Set(store.items.keys) == [SecretVault.vaultAccount])
        #expect(try SecretVault(store: store).get("a-vnc") == "uno")
        #expect(try SecretVault(store: store).get("b-ssh") == "dos")
    }

    @Test func deleteRemovesOnlyThatSecret() throws {
        let store = MemoryStore()
        let vault = SecretVault(store: store)
        try vault.set("uno", for: "a-vnc")
        try vault.set("dos", for: "b-vnc")
        try vault.delete("a-vnc")
        let reopened = SecretVault(store: store)
        #expect(try reopened.get("a-vnc") == nil)
        #expect(try reopened.get("b-vnc") == "dos")
    }
}

extension KeychainTests {
    @Test func accountsListsWithoutReadingSecrets() throws {
        let account = "test-\(UUID().uuidString)"
        defer { try? keychain.delete(account) }
        try keychain.set("s", for: account)
        #expect(try keychain.accounts().contains(account))
    }
}
