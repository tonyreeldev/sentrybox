import AppKit
import Foundation
import SentryboxCore
import SentryboxVNC
import Testing
@testable import Sentrybox

@MainActor @Suite(.serialized) struct VNCSessionTests {
    func setup() throws -> (AppModel, VNCSession, URL, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let server = Server(name: "rvnc", group: "", host: "127.0.0.1", os: .windows, vnc: VNCAccess(port: 1, hasPassword: false))
        try ServerStore(fileURL: dir.appendingPathComponent("servers.json")).save([server])
        let model = AppModel(store: ServerStore(fileURL: dir.appendingPathComponent("servers.json")))
        let known = dir.appendingPathComponent("vnc_known_hosts")
        let session = VNCSession(tabID: UUID(), serverID: server.id, model: model, knownHostsURL: known)
        return (model, session, known, { session.stop(); try? FileManager.default.removeItem(at: dir) })
    }

    @Test func hostKeyEventAsksConfirmation() throws {
        let (_, session, _, done) = try setup(); defer { done() }
        session.handle(.hostKey(fingerprint: "ab", display: "a:b", changed: false))
        #expect(session.state == .confirmHostKey(fingerprint: "ab", display: "a:b", changed: false))
    }

    @Test func trustStoresFingerprintAndReconnects() throws {
        let (model, session, known, done) = try setup(); defer { done() }
        session.handle(.hostKey(fingerprint: "ab", display: "a:b", changed: false))
        withExtendedLifetime(model) { session.trustHostKey() }
        #expect(try String(contentsOf: known, encoding: .utf8) == "127.0.0.1:1 ab\n")
        #expect(session.state == .connecting)
    }

    @Test func ra2ShowsClosedLock() throws {
        let (_, session, _, done) = try setup(); defer { done() }
        let initMsg = ServerInit(width: 4, height: 4, format: .bgra32, name: "Servidor 30")
        session.handle(.connected(initMsg, security: 129))
        #expect(session.encrypted)
        session.handle(.connected(initMsg, security: 16))
        #expect(!session.encrypted)
    }
}
