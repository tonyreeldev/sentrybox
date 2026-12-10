import CryptoKit
import Foundation
import Testing
@testable import SentryboxVNC

/// Lado servidor de RA2 para las pruebas (el cliente real va contra él).
struct RA2Server {
    var keyBits = 256
    var serverBits = 2048
    let pair: RA2KeyPair

    init(keyBits: Int = 256) throws {
        self.keyBits = keyBits
        pair = try RA2KeyPair.generate(bits: 2048)
    }

    func hash(_ d: Data) -> Data {
        keyBits == 128 ? Data(Insecure.SHA1.hash(data: d)) : Data(SHA256.hash(data: d))
    }

    /// Hasta el subtipo (incluido). Devuelve el canal cifrado del servidor y los bytes que escribió el cliente.
    func handshake(_ io: ConnectionIO, type: UInt8, subtype: UInt8) async throws -> EAXStreamIO {
        _ = try await io.serverHello()
        try await io.write(Data([1, type]))
        _ = try await io.read(1)
        try await io.write(pair.publicKey.encoded)
        let clientKey = try await RA2PublicKey.read(io)
        let serverRandom = Data((0..<(keyBits / 8)).map { _ in UInt8.random(in: 0...255) })
        let sealedServer = try clientKey.encrypt(serverRandom)
        var w = RFBWriter(); w.u16(UInt16(sealedServer.count)); w.bytes(sealedServer)
        try await io.write(w.data)
        var lr = RFBReader(try await io.read(2))
        let clientRandom = try pair.decrypt(try await io.read(Int(try lr.u16())))
        let k = RA2Keys.derive(clientRandom: clientRandom, serverRandom: serverRandom, keyBits: keyBits)
        let enc = EAXStreamIO(raw: io, readKey: k.write, writeKey: k.read)
        try await enc.write(hash(pair.publicKey.encoded + clientKey.encoded))
        let got = try await enc.read(keyBits == 128 ? 20 : 32)
        guard got == hash(clientKey.encoded + pair.publicKey.encoded) else { throw RFBError.invalid("hash del cliente") }
        try await enc.write(Data([subtype]))
        return enc
    }

    static func readCredentials(_ enc: RFBStreamIO) async throws -> (user: String, password: String) {
        let ul = Int(try await enc.read(1)[0])
        let user = String(decoding: try await enc.read(ul), as: UTF8.self)
        let pl = Int(try await enc.read(1)[0])
        return (user, String(decoding: try await enc.read(pl), as: UTF8.self))
    }
}

actor Box<T: Sendable> {
    var value: T?
    func set(_ v: T) { value = v }
}

func rawRect(_ x: Int, _ y: Int, _ px: [UInt8]) -> Data {
    var w = RFBWriter(); w.u8(0); w.u8(0); w.u16(1)
    w.u16(UInt16(x)); w.u16(UInt16(y)); w.u16(1); w.u16(1); w.i32(0); w.bytes(Data(px))
    return w.data
}

@Suite(.serialized) struct RA2SessionTests {
    func client(_ port: Int, user: String? = nil, password: String? = "x") -> RFBClient {
        RFBClient(host: "127.0.0.1", port: port, credentials: VNCCredentials(user: user, password: password), quality: .automatic)
    }

    @Test func ra2FullSession() async throws {
        let ra2 = try RA2Server()
        let password = Box<String>()
        let server = try await FakeRFBServer { io in
            let enc = try await ra2.handshake(io, type: 129, subtype: 2)
            await password.set(try await RA2Server.readCredentials(enc).password)
            try await enc.u32(0)
            _ = try await enc.read(1)
            try await enc.serverInit(width: 4, height: 4)
            try await enc.drainClientSetup()
            try await enc.write(rawRect(0, 0, [7, 8, 9, 0]))
            _ = try await enc.read(10)
            try await enc.write(Data([2]))
        }
        defer { server.stop() }
        let c = client(server.port)
        await c.start()
        let events = await collect(c) { $0 == .bell || isDisconnect($0) }
        #expect(events.last == .bell, "eventos: \(events)")
        #expect(events.contains { if case .connected(_, 129) = $0 { true } else { false } })
        #expect(c.framebuffer.pixel(x: 0, y: 0) == 0x090807)
        #expect(await password.value == "x")
        await c.stop()
    }

    @Test func ra2CorruptMacDisconnects() async throws {
        let ra2 = try RA2Server(keyBits: 128)
        let server = try await FakeRFBServer { io in
            _ = try await ra2.handshake(io, type: 5, subtype: 2)
            // Un mensaje con el MAC roto en lugar de lo que sigue.
            var frame = RFBWriter(); frame.u16(4); frame.bytes(Data([1, 2, 3, 4])); frame.bytes(Data(count: 16))
            try await io.write(frame.data)
            _ = try? await io.read(1)
        }
        defer { server.stop() }
        let c = client(server.port)
        await c.start()
        #expect(await collect(c, until: isDisconnect).last == .disconnected(.invalidData))
    }

    @Test func ra2RejectsBadKeyLength() async throws {
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 5]))
            _ = try await io.read(1)
            var w = RFBWriter(); w.u32(512); w.bytes(Data(count: 128))
            try await io.write(w.data)
            _ = try? await io.read(1)
        }
        defer { server.stop() }
        let c = client(server.port)
        await c.start()
        #expect(await collect(c, until: isDisconnect).last == .disconnected(.invalidData))
    }

    @Test func ra2UserPassAsksUser() async throws {
        let ra2 = try RA2Server()
        let gotCredentials = Box<Bool>()
        let server = try await FakeRFBServer { io in
            let enc = try await ra2.handshake(io, type: 129, subtype: 1)
            if (try? await enc.read(1)) != nil { await gotCredentials.set(true) }
        }
        defer { server.stop() }
        let c = client(server.port, user: nil, password: "x")
        await c.start()
        let events = await collect(c) { if case .needsCredentials = $0 { true } else { isDisconnect($0) } }
        #expect(events.last == .needsCredentials(userRequired: true), "eventos: \(events)")
        await c.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await gotCredentials.value == nil)
    }

    @Test func ra2neLeavesChannelPlain() async throws {
        let ra2 = try RA2Server(keyBits: 128)
        let server = try await FakeRFBServer { io in
            let enc = try await ra2.handshake(io, type: 6, subtype: 2)
            _ = try await RA2Server.readCredentials(enc)
            try await io.u32(0)
            _ = try await io.read(1)
            try await io.serverInit(width: 4, height: 4)
            try await io.drainClientSetup()
            try await io.write(Data([2]))
        }
        defer { server.stop() }
        let c = client(server.port)
        await c.start()
        let events = await collect(c) { $0 == .bell || isDisconnect($0) }
        #expect(events.last == .bell, "eventos: \(events)")
        #expect(events.contains { if case .connected(_, 6) = $0 { true } else { false } })
        await c.stop()
    }

    @Test func eaxStreamSplitsLargeWrites() async throws {
        let mem = MemoryIO()
        let a = Data(repeating: 1, count: 16), b = Data(repeating: 2, count: 16)
        let writer = EAXStreamIO(raw: mem, readKey: b, writeKey: a)
        let reader = EAXStreamIO(raw: mem, readKey: a, writeKey: b)
        let payload = Data((0..<20_000).map { UInt8($0 % 251) })
        try await writer.write(payload)
        // Los mensajes salen juntos en una escritura; se recorren por su encabezado de longitud.
        let wire = mem.writes.reduce(Data(), +)
        var lengths = [Int](), i = 0
        while i < wire.count {
            let len = Int(wire[i]) << 8 | Int(wire[i + 1])
            lengths.append(len); i += 2 + len + 16
        }
        #expect(lengths == [8192, 8192, 3616])
        #expect(try await reader.read(20_000) == payload)
    }
}
