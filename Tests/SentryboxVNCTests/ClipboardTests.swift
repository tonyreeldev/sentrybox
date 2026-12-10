import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct ClipboardTests {
    @Test func latin1RoundTripSpanish() {
        let s = "Año número ñ"
        #expect(ClipboardCodec.fromLatin1(ClipboardCodec.latin1(s)) == s)
        #expect(ClipboardCodec.fromLatin1(ClipboardCodec.latin1("emoji 😀")) == "emoji ?")
    }

    @Test func extendedProvideRoundTrip() throws {
        let payload = try ClipboardCodec.extendedProvide("señal ✓")
        #expect(try ClipboardCodec.parseExtended(payload, inflater: ZlibStream()) == .provide("señal ✓"))
    }

    @Test func extendedCapsParses() throws {
        #expect(try ClipboardCodec.parseExtended(ClipboardCodec.extendedCaps(), inflater: ZlibStream())
                == .caps(textMax: ClipboardCodec.textMax))
    }

    @Test func clipboardNoLoop() {
        let sync = ClipboardSync()
        sync.received(remote: "x")
        #expect(sync.shouldSend(local: "x") == false)
        #expect(sync.shouldSend(local: "y") == true)
        #expect(sync.shouldSend(local: "y") == false)   // ya enviado
    }

    @Test(.serialized) func notifyTriggersRequest() async throws {
        let flags = FlagBox()
        let server = try await connectedServer { io in
            var w = RFBWriter(); w.u32(0x0800_0001)
            try await io.write(ClientMessage.extendedCutText(w.data).replacingFirstByte(with: 3))
            let head = try await io.read(8)
            guard head[0] == 6 else { return }
            var r = RFBReader(try await io.read(4))
            await flags.set(try r.u32())
        }
        defer { server.stop() }
        let client = RFBClient(host: "127.0.0.1", port: server.port, credentials: VNCCredentials(), quality: .automatic)
        await client.start()
        for _ in 0..<50 where await flags.value == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await flags.value == 0x0200_0001)
        await client.stop()
    }
}

extension Data {
    /// ServerCutText tiene la misma forma que ClientCutText, con tipo 3.
    func replacingFirstByte(with b: UInt8) -> Data { var d = self; d[d.startIndex] = b; return d }
}

actor FlagBox {
    var value: UInt32?
    func set(_ v: UInt32) { value = v }
}
