import Foundation
import Testing
@testable import SentryboxCore

@Suite(.serialized) struct KeychainTests {
    let keychain = Keychain(service: "dev.tonyreel.sentrybox.tests")

    private func fresh() -> String { "test-\(UUID().uuidString)" }

    @Test func setGet() throws {
        let account = fresh()
        defer { try? keychain.delete(account) }
        try keychain.set("p@ss:w/ord ñ", for: account)
        #expect(try keychain.get(account) == "p@ss:w/ord ñ")
    }

    @Test func replace() throws {
        let account = fresh()
        defer { try? keychain.delete(account) }
        try keychain.set("uno", for: account)
        try keychain.set("dos", for: account)
        #expect(try keychain.get(account) == "dos")
    }

    @Test func missingIsNil() throws {
        #expect(try keychain.get(fresh()) == nil)
    }

    @Test func deleteMissingIsOk() throws {
        try keychain.delete(fresh())
    }

    @Test func accountFormat() {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        #expect(Keychain.account(id, .ssh) == "11111111-2222-3333-4444-555555555555-ssh")
        #expect(Keychain.account(id, .vnc) == "11111111-2222-3333-4444-555555555555-vnc")
    }
}
