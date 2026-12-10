import Foundation
import Network
import Testing
@testable import SentryboxVNC

/// Solo con SENTRYBOX_LIVE_VNC=<host> (p. ej. 192.0.2.34). Nunca usa contraseñas: se detiene al pedirlas.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_VNC"] != nil))
struct LiveVNCTests {
    var host: String { ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_VNC"] ?? "" }

    @Test func handshakeTightVNC() async throws {
        // 1. El servidor ofrece un tipo de la fase 1 y el cliente elige Tight (16) o la contraseña clásica (2).
        let io = ConnectionIO(NWConnection(host: NWEndpoint.Host(host), port: 5900, using: .tcp))
        try await io.waitReady()
        let reply = try RFBVersion.clientReply(toServer: String(decoding: try await io.read(12), as: UTF8.self))
        try await io.write(Data(reply.utf8))
        let count = Int(try await io.read(1)[0])
        try #require(count > 0)
        let offered = [UInt8](try await io.read(count))
        io.close()
        let chosen = SecurityType.choose(offered: offered, supported: Array(RFBClient.defaultHandlers.keys))
        #expect(chosen == 16 || chosen == 2, "ofrecidos: \(offered)")

        // 2. Sin contraseña, el cliente se detiene pidiéndola (sin gastar un intento).
        try await Task.sleep(for: .milliseconds(300))
        let client = RFBClient(host: host, port: 5900, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let events = await collect(client) { if case .needsCredentials = $0 { true } else { isDisconnect($0) } }
        #expect(events.last == .needsCredentials(userRequired: false), "eventos: \(events)")
        await client.stop()
    }
}

/// Solo con SENTRYBOX_LIVE_RA2=<host> (Servidor 30: 192.0.2.30). Sin contraseñas: llegar a «pide credenciales»
/// prueba que RSA, la derivación de claves, AES-EAX y el hash cuadran con el RealVNC real. Correr una sola vez.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_RA2"] != nil))
struct LiveRA2Tests {
    /// Acepta la clave sin guardarla (solo para esta prueba).
    struct AcceptOnce: VNCHostKeyVerifier {
        func check(host: String, port: Int, fingerprint: String) -> HostKeyCheck { .trusted }
    }

    @Test func ra2HandshakeServer30() async throws {
        let host = ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_RA2"] ?? ""
        let client = RFBClient(host: host, port: 5900, credentials: VNCCredentials(), quality: .automatic, verifier: AcceptOnce())
        await client.start()
        let events = await collect(client) { if case .needsCredentials = $0 { true } else { isDisconnect($0) } }
        print("RA2 en vivo:", events)
        #expect({ if case .needsCredentials = events.last { true } else { false } }(), "eventos: \(events)")
        await client.stop()
    }
}
