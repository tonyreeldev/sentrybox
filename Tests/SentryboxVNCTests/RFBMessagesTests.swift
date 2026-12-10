import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct RFBMessagesTests {
    @Test func keyEventBytes() {
        #expect(ClientMessage.key(down: true, keysym: 0xFFE3) == Data([4, 1, 0, 0, 0, 0, 0xFF, 0xE3]))
    }

    @Test func pointerBytes() {
        #expect(ClientMessage.pointer(buttons: 1, x: 300, y: 2) == Data([5, 1, 0x01, 0x2C, 0x00, 0x02]))
    }

    @Test func updateRequestBytes() {
        #expect(ClientMessage.updateRequest(incremental: true, x: 0, y: 0, w: 1920, h: 1080)
                == Data([3, 1, 0, 0, 0, 0, 0x07, 0x80, 0x04, 0x38]))
    }

    @Test func setEncodingsBytes() {
        #expect(ClientMessage.setEncodings([16, -239]) == Data([2, 0, 0, 2, 0, 0, 0, 16, 0xFF, 0xFF, 0xFF, 0x11]))
    }

    @Test func setPixelFormatBytes() {
        #expect(ClientMessage.setPixelFormat(.bgra32)
                == Data([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]))
    }

    @Test func cutTextBytes() {
        #expect(ClientMessage.cutText(latin1: Data([0x61, 0xF1])) == Data([6, 0, 0, 0, 0, 0, 0, 2, 0x61, 0xF1]))
    }

    func serverInitBytes(nameLength: UInt32, name: Data) -> Data {
        var w = RFBWriter()
        w.u16(1280); w.u16(800)
        w.bytes(Data([32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]))
        w.u32(nameLength); w.bytes(name)
        return w.data
    }

    @Test func serverInitParses() throws {
        var r = RFBReader(serverInitBytes(nameLength: 6, name: Data("WIN-34".utf8)))
        #expect(try ServerInit.parse(&r) == ServerInit(width: 1280, height: 800, format: .bgra32, name: "WIN-34"))
        #expect(r.remaining == 0)
    }

    @Test func serverInitRejectsHugeName() {
        var r = RFBReader(serverInitBytes(nameLength: 0x7FFF_FFFF, name: Data()))
        #expect(throws: RFBError.self) { try ServerInit.parse(&r) }
    }

    @Test func readerThrowsTruncated() {
        var r = RFBReader(Data([1]))
        #expect(throws: RFBError.truncated) { try r.u16() }
    }

    @Test func encodingHelpers() {
        #expect(Encoding.jpegQuality(9) == -23)
        #expect(Encoding.compressLevel(1) == -255)
        #expect(Encoding.extendedClipboard == Int32(bitPattern: 0xC0A1E5CE))
    }
}
