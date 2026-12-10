import CryptoKit
import Foundation
import Testing
@testable import SentryboxVNC

/// Canal cuyo write se suspende un tiempo variable antes de llegar al «cable» (como NWConnection).
final class SlowIO: RFBStreamIO, @unchecked Sendable {
    let mem = MemoryIO()
    func read(_ n: Int) async throws -> Data { try await mem.read(n) }
    func write(_ d: Data) async throws {
        try await Task.sleep(for: .microseconds(Int.random(in: 0...3000)))
        try await mem.write(d)
    }
}

@Suite struct RA2ReviewFixTests {
    /// #1: dos escritores a la vez no pueden intercalar mensajes ni invertir el orden de los nonces.
    @Test func concurrentWritesStayWholeAndOrdered() async throws {
        let io = SlowIO()
        let a = Data(repeating: 1, count: 16), b = Data(repeating: 2, count: 16)
        let writer = EAXStreamIO(raw: io, readKey: b, writeKey: a)
        let big = Data(repeating: 0xAA, count: 20_000)
        let smalls = (0..<20).map { Data(repeating: UInt8($0), count: 10) }
        await withTaskGroup(of: Void.self) { g in
            g.addTask { try? await writer.write(big) }
            for s in smalls { g.addTask { try? await writer.write(s) } }
        }
        let reader = EAXStreamIO(raw: io.mem, readKey: a, writeKey: b)
        let all = try await reader.read(20_000 + 200)   // falla con «alterado» si los nonces llegan desordenados
        let start = all.firstIndex(of: 0xAA)!
        #expect(all[start..<(start + 20_000)].allSatisfy { $0 == 0xAA }, "el mensaje grande llegó partido")
    }

    /// #2: la firma visible es la de RealVNC: 8 primeros bytes del SHA-1 de la clave, separados por «-».
    @Test func displayFingerprintMatchesRealVNCSignature() throws {
        let key = try RA2KeyPair.generate(bits: 2048).publicKey
        let expected = Insecure.SHA1.hash(data: key.encoded).prefix(8).map { String(format: "%02x", $0) }.joined(separator: "-")
        #expect(key.displayFingerprint == expected)
    }

    /// #4: AES-EAX con un rendimiento usable (1 MB en menos de medio segundo, incluso sin optimizar).
    @Test func eaxIsFastEnough() throws {
        let key = Data(repeating: 7, count: 32)
        let data = Data(repeating: 3, count: 1 << 20)
        let t0 = ContinuousClock.now
        let sealed = EAX.seal(key: key, nonce: Data(count: 16), ad: Data([0, 1]), plaintext: data)
        #expect(try EAX.open(key: key, nonce: Data(count: 16), ad: Data([0, 1]), sealed: sealed) == data)
        #expect(ContinuousClock.now - t0 < .milliseconds(500))
    }
}

extension RA2SessionTests {
    /// #3: con huella guardada, un servidor que ya no ofrece RA2 no recibe nada (ni la respuesta DES).
    @Test func knownHostDowngradeIsRefused() async throws {
        let gotMore = Box<Bool>()
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 2]))
            if (try? await io.read(1)) != nil { await gotMore.set(true) }
        }
        defer { server.stop() }
        let c = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "x"),
                          quality: .automatic, verifier: AnyPortVerifier())
        await c.start()
        let last = await collect(c, until: isDisconnect).last
        #expect(last == .disconnected(.downgrade), "evento: \(String(describing: last))")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await gotMore.value == nil)
    }
}
