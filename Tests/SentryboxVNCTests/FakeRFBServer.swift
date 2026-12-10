import Foundation
import Network
@testable import SentryboxVNC

/// Servidor VNC de mentira en 127.0.0.1: acepta una conexión y ejecuta un guion con ella.
final class FakeRFBServer: @unchecked Sendable {
    private let listener: NWListener
    let port: Int

    init(script: @escaping @Sendable (ConnectionIO) async throws -> Void) async throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = AsyncStream<Int>.makeStream()
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.continuation.yield(0) }
        }
        listener.newConnectionHandler = { conn in
            let io = ConnectionIO(conn)
            conn.start(queue: .global())
            Task {
                try? await io.waitReady()
                try? await script(io)
            }
        }
        listener.start(queue: .global())
        for await _ in ready.stream { break }
        port = Int(listener.port!.rawValue)
    }

    func stop() { listener.cancel() }
}

extension RFBStreamIO {
    /// Envía la versión 3.8 y lee la respuesta del cliente.
    func serverHello() async throws -> String {
        try await write(Data("RFB 003.008\n".utf8))
        return String(decoding: try await read(12), as: UTF8.self)
    }

    func u32(_ v: UInt32) async throws { var w = RFBWriter(); w.u32(v); try await write(w.data) }

    func serverInit(width: Int, height: Int, name: String = "Fake") async throws {
        var w = RFBWriter()
        w.u16(UInt16(width)); w.u16(UInt16(height))
        w.bytes(ClientMessage.setPixelFormat(.bgra32).dropFirst(4))   // los 16 bytes del formato
        w.u32(UInt32(name.utf8.count)); w.bytes(Data(name.utf8))
        try await write(w.data)
    }

    func failure(_ reason: String) async throws {
        var w = RFBWriter(); w.u32(1); w.u32(UInt32(reason.utf8.count)); w.bytes(Data(reason.utf8))
        try await write(w.data)
    }

    /// Lee y descarta lo que el cliente manda tras ServerInit (SetPixelFormat, SetEncodings, petición).
    func drainClientSetup() async throws {
        _ = try await read(20)                        // SetPixelFormat
        var h = RFBReader(try await read(4))          // SetEncodings: tipo, relleno, cantidad
        _ = try h.u8(); _ = try h.u8()
        _ = try await read(Int(try h.u16()) * 4)
        _ = try await read(10)                        // FramebufferUpdateRequest
    }
}

/// Recoge eventos del cliente hasta que se cumple la condición (o hasta 5 s).
func collect(_ client: RFBClient, until done: @escaping @Sendable (VNCEvent) -> Bool) async -> [VNCEvent] {
    await withTaskGroup(of: [VNCEvent].self) { group in
        group.addTask {
            var seen: [VNCEvent] = []
            for await e in client.events {
                seen.append(e)
                if done(e) { break }
            }
            return seen
        }
        group.addTask { try? await Task.sleep(for: .seconds(5)); return [] }
        let first = await group.next() ?? []
        group.cancelAll()
        return first
    }
}

func connectedServer(_ after: @escaping @Sendable (ConnectionIO) async throws -> Void) async throws -> FakeRFBServer {
    try await FakeRFBServer { io in
        _ = try await io.serverHello()
        try await io.write(Data([1, 1]))           // sin seguridad
        _ = try await io.read(1)
        try await io.u32(0)
        _ = try await io.read(1)
        try await io.serverInit(width: 4, height: 4)
        try await io.drainClientSetup()
        try await after(io)
    }
}

func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ enc: Int32) -> Data {
    var wr = RFBWriter(); wr.u16(UInt16(x)); wr.u16(UInt16(y)); wr.u16(UInt16(w)); wr.u16(UInt16(h)); wr.i32(enc)
    return wr.data
}

