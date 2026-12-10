import Foundation
import Testing
@testable import SentryboxVNC

func isDisconnect(_ e: VNCEvent) -> Bool { if case .disconnected = e { true } else { false } }

@Suite(.serialized) struct RFBClientTests {
    @Test func connectsWithVNCAuth() async throws {
        let challenge = Data((0..<16).map { UInt8($0) })
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 2]))
            guard try await io.read(1) == Data([2]) else { return }
            try await io.write(challenge)
            let answer = try await io.read(16)
            guard answer == VNCAuth.response(challenge: challenge, password: "secreta") else { try await io.failure("Authentication failed"); return }
            try await io.u32(0)
            _ = try await io.read(1)   // ClientInit
            try await io.serverInit(width: 64, height: 32)
            try await io.drainClientSetup()
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "secreta"), quality: .automatic)
        await client.start()
        let events = await collect(client) { if case .connected = $0 { true } else { isDisconnect($0) } }
        guard case .connected(let initMsg, let security) = events.last else { Issue.record("eventos: \(events)"); return }
        #expect(security == 2 && initMsg.width == 64 && client.framebuffer.width == 64)
        await client.stop()
    }

    func failingAuth(reason: String) async throws -> VNCEvent? {
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 2]))
            _ = try await io.read(1)
            try await io.write(Data(repeating: 7, count: 16))
            _ = try await io.read(16)
            try await io.failure(reason)
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "mala"), quality: .automatic)
        await client.start()
        return await collect(client, until: isDisconnect).last
    }

    @Test func wrongPasswordReportsAuthFailed() async throws {
        let e = try await failingAuth(reason: "Authentication failed")
        guard case .disconnected(let reason) = e else { Issue.record("\(String(describing: e))"); return }
        #expect(reason == .authFailed("Authentication failed"))
        #expect(reason.message == "Contraseña VNC incorrecta")
    }

    @Test func tooManyAttemptsMessage() async throws {
        let e = try await failingAuth(reason: "Too many authentication failures")
        guard case .disconnected(let reason) = e else { Issue.record("\(String(describing: e))"); return }
        #expect(reason.message == "Demasiados intentos: el servidor bloqueó temporalmente las conexiones")
    }

    @Test func ra2OnlyIsUnsupported() async throws {
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([3, 13, 133, 192]))
            _ = try? await io.read(1)
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let last = await collect(client, until: isDisconnect).last
        #expect(last == .disconnected(.unsupportedSecurity([13, 133, 192])))
        if case .disconnected(let r) = last {
            #expect(r.message == "El servidor solo acepta un cifrado que SentryBox todavía no soporta (tipos 13, 133, 192)")
        }
    }

    @Test func missingPasswordAsksCredentials() async throws {
        let sentAfterHello = SentFlag()
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([1, 2]))
            if (try? await io.read(1)) != nil { await sentAfterHello.set() }
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let events = await collect(client) { if case .needsCredentials = $0 { true } else { isDisconnect($0) } }
        #expect(events.contains(.needsCredentials(userRequired: false)))
        await client.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await sentAfterHello.value == false)   // no gastó un intento
    }

    @Test func rawUpdateAndResize() async throws {
        let server = try await connectedServer { io in
            try await io.write(Data([0, 0, 0, 1]) + rect(0, 0, 1, 1, 0) + Data([9, 8, 7, 0]))
            _ = try await io.read(10)
            try await io.write(Data([0, 0, 0, 1]) + rect(0, 0, 800, 600, Encoding.desktopSize))
            _ = try await io.read(10)
            try await io.write(Data([0, 0, 0, 1]) + rect(799, 599, 1, 1, 0) + Data([1, 2, 3, 0]))
            _ = try await io.read(10)
            try await io.write(Data([2]))   // campana: marca el final
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let events = await collect(client) { $0 == .bell || isDisconnect($0) }
        #expect(events.contains(.updated(RFBRect(x: 0, y: 0, w: 1, h: 1))))
        #expect(events.contains(.resized(width: 800, height: 600)))
        #expect(client.framebuffer.width == 800)
        #expect(client.framebuffer.pixel(x: 799, y: 599) == 0x030201)
        #expect(events.last == .bell)
        await client.stop()
    }

    @Test func garbageMessageDisconnectsInvalidData() async throws {
        let server = try await connectedServer { io in try await io.write(Data([0x77])) }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let last = await collect(client, until: isDisconnect).last
        #expect(last == .disconnected(.invalidData))
        if case .disconnected(let r) = last { #expect(r.message == "Se perdió la conexión: datos inválidos del servidor") }
    }

    @Test func outOfBoundsRectDisconnects() async throws {
        let server = try await connectedServer { io in
            try await io.write(Data([0, 0, 0, 1]) + rect(3, 3, 5, 5, 0) + Data(repeating: 0, count: 100))
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        #expect(await collect(client, until: isDisconnect).last == .disconnected(.invalidData))
    }

    @Test func serverCutTextLatin1() async throws {
        let server = try await connectedServer { io in
            try await io.write(Data([3, 0, 0, 0, 0, 0, 0, 6]) + Data([0x6D, 0x61, 0xF1, 0x61, 0x6E, 0x61]))
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let events = await collect(client) { if case .clipboard = $0 { true } else { isDisconnect($0) } }
        #expect(events.last == .clipboard("mañana"))
        await client.stop()
    }

    @Test func serverClosingIsReported() async throws {
        let server = try await connectedServer { io in
            try await Task.sleep(for: .milliseconds(300))
            io.close()
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        let last = await collect(client, until: isDisconnect).last
        #expect(last == .disconnected(.closedByServer) || { if case .disconnected(.network) = last { true } else { false } }())
    }
}

actor SentFlag {
    var value = false
    func set() { value = true }
}

@Suite(.serialized) struct ReviewFixTests {
    /// C-1: con seguridad Tight, ServerInit lleva una sección de capacidades que hay que saltar.
    @Test func tightSecurityFullSession() async throws {
        let challenge = Data(repeating: 3, count: 16)
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([2, 16, 2]))
            guard try await io.read(1) == Data([16]) else { return }
            try await io.u32(1)                                                         // 1 túnel
            var cap = RFBWriter(); cap.i32(0); cap.bytes(Data("TGHTNOTUNNEL".utf8))
            try await io.write(cap.data)
            _ = try await io.read(4)                                                    // elige túnel 0
            try await io.u32(1)                                                         // 1 autenticación
            var auth = RFBWriter(); auth.i32(2); auth.bytes(Data("STDVVNCAUTH_".utf8))
            try await io.write(auth.data)
            _ = try await io.read(4)                                                    // elige 2
            try await io.write(challenge)
            _ = try await io.read(16)
            try await io.u32(0)
            _ = try await io.read(1)
            try await io.serverInit(width: 4, height: 4)
            var caps = RFBWriter(); caps.u16(1); caps.u16(1); caps.u16(1); caps.u16(0)  // 1+1+1 capacidades
            caps.bytes(Data(repeating: 0x41, count: 3 * 16))
            try await io.write(caps.data)
            try await io.drainClientSetup()
            var w = RFBWriter(); w.u8(0); w.u8(0); w.u16(1)
            w.u16(0); w.u16(0); w.u16(1); w.u16(1); w.i32(0)
            w.bytes(Data([7, 8, 9, 0]))
            try await io.write(w.data)
            _ = try await io.read(10)
            try await io.write(Data([2]))
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(password: "x"), quality: .automatic)
        await client.start()
        let events = await collect(client) { $0 == .bell || isDisconnect($0) }
        #expect(events.last == .bell, "eventos: \(events)")
        #expect(client.framebuffer.pixel(x: 0, y: 0) == 0x090807)
        await client.stop()
    }

    /// I-4: si el portapapeles se mandó en Latin-1 antes de los caps, al llegar los caps se reenvía ampliado.
    @Test func clipboardResentExtendedAfterCaps() async throws {
        let got = TextBox()
        let server = try await connectedServer { io in
            // 1.º el cliente manda el portapapeles en Latin-1 (aún sin caps)
            var h = RFBReader(try await io.read(8))
            _ = try h.u8(); try h.skip(3)
            _ = try await io.read(Int(try h.i32()))
            // 2.º el servidor anuncia el ampliado con «provide»
            var w = RFBWriter(); w.u32(0x1100_0001); w.u32(1 << 20)
            try await io.write(ClientMessage.extendedCutText(w.data).replacingFirstByte(with: 3))
            // 3.º leer mensajes del cliente hasta un provide
            for _ in 0..<3 {
                var m = RFBReader(try await io.read(8))
                _ = try m.u8(); try m.skip(3)
                let len = try m.i32()
                let payload = try await io.read(Int(len.magnitude))
                if len < 0, case .provide(let t) = try ClipboardCodec.parseExtended(payload, inflater: ZlibStream()) {
                    await got.set(t); return
                }
            }
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        _ = await collect(client) { if case .connected = $0 { true } else { isDisconnect($0) } }
        await client.sendClipboard("precio 5 €")
        for _ in 0..<100 where await got.value == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await got.value == "precio 5 €")
        await client.stop()
    }
}

extension ReviewFixTests {
    func rejectWith(_ reason: String) async throws -> VNCEvent? {
        let server = try await FakeRFBServer { io in
            _ = try await io.serverHello()
            try await io.write(Data([0]))   // lista vacía + motivo
            var w = RFBWriter(); w.u32(UInt32(reason.utf8.count)); w.bytes(Data(reason.utf8))
            try await io.write(w.data)
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        return await collect(client, until: isDisconnect).last
    }

    /// I-6: un rechazo antes de autenticar no es «contraseña incorrecta».
    @Test func rejectionIsNotWrongPassword() async throws {
        guard case .disconnected(let r) = try await rejectWith("Server is not accepting connections") else { Issue.record("sin desconexión"); return }
        #expect(r == .rejected("Server is not accepting connections"))
        #expect(r.message == "El servidor rechazó la conexión: Server is not accepting connections")
        guard case .disconnected(let t) = try await rejectWith("Too many authentication failures") else { Issue.record("sin desconexión"); return }
        #expect(t.message == "Demasiados intentos: el servidor bloqueó temporalmente las conexiones")
    }
}

actor TextBox {
    var value: String?
    func set(_ v: String) { value = v }
}
