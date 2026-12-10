import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct VNCKnownHostsTests {
    @Test func knownHostsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vnc_known_hosts-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = VNCKnownHosts(fileURL: url)
        #expect(store.check(host: "192.0.2.30", port: 5900, fingerprint: "aa") == .unknown)
        try store.trust(host: "192.0.2.30", port: 5900, fingerprint: "aa")
        try store.trust(host: "otro", port: 5901, fingerprint: "cc")
        #expect(store.check(host: "192.0.2.30", port: 5900, fingerprint: "aa") == .trusted)
        #expect(store.check(host: "192.0.2.30", port: 5900, fingerprint: "bb") == .changed)
        #expect(store.check(host: "192.0.2.30", port: 5901, fingerprint: "aa") == .unknown)
        try store.trust(host: "192.0.2.30", port: 5900, fingerprint: "bb")
        #expect(store.check(host: "192.0.2.30", port: 5900, fingerprint: "bb") == .trusted)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("192.0.2.30:5900 ") }.count == 1)
        #expect(lines.contains("otro:5901 cc"))
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
    }
}

struct MemVerifier: VNCHostKeyVerifier {
    var known: [String: String] = [:]
    func check(host: String, port: Int, fingerprint: String) -> HostKeyCheck {
        guard let f = known["\(host):\(port)"] else { return .unknown }
        return f == fingerprint ? .trusted : .changed
    }
}

extension RA2SessionTests {
    func hostKeyEvent(_ verifier: some VNCHostKeyVerifier) async throws -> (VNCEvent?, Bool) {
        let ra2 = try RA2Server()
        let gotMore = Box<Bool>()
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 129]))
            _ = try await io.read(1)
            try await io.write(ra2.pair.publicKey.encoded)
            if (try? await io.read(1)) != nil { await gotMore.set(true) }
        }
        defer { server.stop() }
        let c = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "x"),
                          quality: .automatic, verifier: verifier)
        await c.start()
        let events = await collect(c) { if case .hostKey = $0 { true } else { isDisconnect($0) } }
        await c.stop()
        try await Task.sleep(for: .milliseconds(200))
        return (events.last, await gotMore.value ?? false)
    }

    @Test func ra2UnknownKeyStopsBeforeClientKey() async throws {
        let (event, gotMore) = try await hostKeyEvent(MemVerifier())
        guard case .hostKey(let fp, let display, false) = event else { Issue.record("evento: \(String(describing: event))"); return }
        #expect(fp.count == 64 && display.split(separator: "-").count == 8)
        #expect(!gotMore)
    }

    @Test func ra2ChangedKeyReported() async throws {
        let (event, gotMore) = try await hostKeyEvent(AnyPortVerifier())
        guard case .hostKey(_, _, true) = event else { Issue.record("evento: \(String(describing: event))"); return }
        #expect(!gotMore)
    }

    @Test func ra2TrustedKeyConnects() async throws {
        let ra2 = try RA2Server()
        let server = try await FakeRFBServer { io in
            let enc = try await ra2.handshake(io, type: 129, subtype: 2)
            _ = try await RA2Server.readCredentials(enc)
            try await enc.u32(0)
            _ = try await enc.read(1)
            try await enc.serverInit(width: 4, height: 4)
            try await enc.drainClientSetup()
            try await enc.write(Data([2]))
        }
        defer { server.stop() }
        let verifier = MemVerifier(known: ["127.0.0.1:\(server.port)": ra2.pair.publicKey.fingerprint])
        let c = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "x"),
                          quality: .automatic, verifier: verifier)
        await c.start()
        let events = await collect(c) { $0 == .bell || isDisconnect($0) }
        #expect(events.last == .bell, "eventos: \(events)")
        await c.stop()
    }
}

struct AnyPortVerifier: VNCHostKeyVerifier {
    func check(host: String, port: Int, fingerprint: String) -> HostKeyCheck { .changed }
}
