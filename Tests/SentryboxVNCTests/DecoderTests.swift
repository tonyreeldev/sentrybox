import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct DecoderTests {
    @Test func rawFillsPixels() throws {
        let fb = Framebuffer(width: 4, height: 4)
        var r = RFBReader(Data([1, 2, 3, 0, 4, 5, 6, 0]))
        try RawDecoder.decode(&r, rect: RFBRect(x: 0, y: 0, w: 2, h: 1), into: fb)
        #expect(fb.pixel(x: 0, y: 0) == 0x0003_0201)
        #expect(fb.pixel(x: 1, y: 0) == 0x0006_0504)
        #expect(r.remaining == 0)
    }

    @Test func copyRectMovesBlock() throws {
        let fb = Framebuffer(width: 4, height: 4)
        try fb.fill(RFBRect(x: 0, y: 0, w: 2, h: 2), color: 0xAABBCC)
        var r = RFBReader(Data([0, 0, 0, 0]))   // origen (0,0)
        try CopyRectDecoder.decode(&r, rect: RFBRect(x: 2, y: 2, w: 2, h: 2), into: fb)
        #expect(fb.pixel(x: 3, y: 3) == 0xAABBCC)
        #expect(fb.pixel(x: 2, y: 0) == 0)
    }

    @Test func outOfBoundsRectThrows() {
        let fb = Framebuffer(width: 1280, height: 800)
        #expect(throws: RFBError.self) { try fb.fill(RFBRect(x: 1270, y: 0, w: 20, h: 1), color: 1) }
        var r = RFBReader(Data([0, 0, 0, 0]))
        #expect(throws: RFBError.self) {
            try CopyRectDecoder.decode(&r, rect: RFBRect(x: 0, y: 0, w: 10, h: 10), into: Framebuffer(width: 5, height: 5))
        }
    }

    @Test func zrleSolidTile() throws {
        let fb = Framebuffer(width: 64, height: 64)
        let tile = Data([1, 0x33, 0x22, 0x11])   // sólido, CPIXEL B G R → 0x112233
        var r = RFBReader(zrlePayload(TestDeflater().compress(tile)))
        try ZRLEDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 64, h: 64), into: fb)
        for (x, y) in [(0, 0), (63, 0), (0, 63), (63, 63)] { #expect(fb.pixel(x: x, y: y) == 0x112233) }
    }

    @Test func zrlePaletteRLETile() throws {
        let fb = Framebuffer(width: 4, height: 1)
        // RLE con paleta de 2: índice 0 con tramo de 3 (0x80|0, longitud-1=2), índice 1 suelto.
        let tile = Data([130, 0xFF, 0, 0, 0, 0xFF, 0, 0x80, 2, 1])
        var r = RFBReader(zrlePayload(TestDeflater().compress(tile)))
        try ZRLEDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 4, h: 1), into: fb)
        #expect((0..<3).allSatisfy { fb.pixel(x: $0, y: 0) == 0x0000FF })
        #expect(fb.pixel(x: 3, y: 0) == 0x00FF00)
    }

    @Test func zrlePackedPaletteAndPlainRLE() throws {
        let fb = Framebuffer(width: 3, height: 2)
        // Paleta de 2 (1 bit por píxel, filas rellenas a byte): fila 0 = 0,1,0 → 0b01000000; fila 1 = 1,1,1 → 0b11100000.
        let packed = Data([2, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0b0100_0000, 0b1110_0000])
        let deflater = TestDeflater()
        let decoder = ZRLEDecoder()
        var r = RFBReader(zrlePayload(deflater.compress(packed)))
        try decoder.decode(&r, rect: RFBRect(x: 0, y: 0, w: 3, h: 2), into: fb)
        #expect(fb.pixel(x: 1, y: 0) == 0xFFFFFF && fb.pixel(x: 0, y: 0) == 0 && fb.pixel(x: 2, y: 1) == 0xFFFFFF)
        // RLE simple: un color con tramo de 6 (longitud-1 = 5), en el mismo flujo zlib.
        var r2 = RFBReader(zrlePayload(deflater.compress(Data([128, 0x01, 0x02, 0x03, 5]))))
        try decoder.decode(&r2, rect: RFBRect(x: 0, y: 0, w: 3, h: 2), into: fb)
        #expect(fb.pixel(x: 2, y: 1) == 0x030201)
    }

    @Test func zrleStreamPersistsAcrossRects() throws {
        let fb = Framebuffer(width: 2, height: 1)
        let deflater = TestDeflater(), decoder = ZRLEDecoder()
        var r1 = RFBReader(zrlePayload(deflater.compress(Data([1, 1, 0, 0]))))
        try decoder.decode(&r1, rect: RFBRect(x: 0, y: 0, w: 1, h: 1), into: fb)
        var r2 = RFBReader(zrlePayload(deflater.compress(Data([1, 2, 0, 0]))))
        try decoder.decode(&r2, rect: RFBRect(x: 1, y: 0, w: 1, h: 1), into: fb)
        #expect(fb.pixel(x: 0, y: 0) == 1 && fb.pixel(x: 1, y: 0) == 2)
    }

    @Test func corruptZlibThrows() {
        let fb = Framebuffer(width: 64, height: 64)
        var r = RFBReader(zrlePayload(Data([0x12, 0x34, 0x56, 0x78, 0x9A])))
        #expect(throws: RFBError.self) { try ZRLEDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 64, h: 64), into: fb) }
    }

    @Test func zrleTruncatedTileThrows() {
        let fb = Framebuffer(width: 64, height: 64)
        var r = RFBReader(zrlePayload(TestDeflater().compress(Data([0, 1, 2]))))   // raw sin suficientes píxeles
        #expect(throws: RFBError.self) { try ZRLEDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 64, h: 64), into: fb) }
    }

    @Test func resizeClears() {
        let fb = Framebuffer(width: 2, height: 2)
        fb.resize(width: 800, height: 600)
        #expect(fb.width == 800 && fb.height == 600 && fb.pixel(x: 799, y: 599) == 0)
    }
}
