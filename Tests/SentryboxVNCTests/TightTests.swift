import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SentryboxVNC

@Suite struct TightTests {
    @Test func tightFill() throws {
        let fb = Framebuffer(width: 10, height: 10)
        var r = RFBReader(Data([0x80, 0x33, 0x22, 0x11]))   // TPIXEL R G B
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 10, h: 10), into: fb)
        #expect(fb.pixel(x: 5, y: 5) == 0x0033_2211)
    }

    @Test func tightCompactLength() throws {
        var a = RFBReader(Data([0x7F])); #expect(try TightDecoder.compactLength(&a) == 127)
        var b = RFBReader(Data([0x80, 0x01])); #expect(try TightDecoder.compactLength(&b) == 128)
        var c = RFBReader(Data([0xFF, 0xFF, 0x03])); #expect(try TightDecoder.compactLength(&c) == 65535)
    }

    func jpeg8x8Red() -> Data {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    func compact(_ n: Int) -> Data {
        var d = Data([UInt8(n & 0x7F) | (n > 0x7F ? 0x80 : 0)])
        if n > 0x7F { d.append(UInt8((n >> 7) & 0x7F) | (n > 0x3FFF ? 0x80 : 0)) }
        if n > 0x3FFF { d.append(UInt8(n >> 14)) }
        return d
    }

    @Test func tightJPEG() throws {
        let fb = Framebuffer(width: 8, height: 8)
        let jpeg = jpeg8x8Red()
        var r = RFBReader(Data([0x90]) + compact(jpeg.count) + jpeg)
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 8, h: 8), into: fb)
        // El JPEG de ImageIO devuelve el rojo puro como (255, 39, 0): con pérdida; lo que importa es el orden de canales.
        let p = fb.pixel(x: 4, y: 4)
        #expect((p >> 16) & 0xFF > 0xF0 && (p >> 8) & 0xFF < 0x40 && p & 0xFF < 0x20)
    }

    @Test func tightJPEGWrongSizeThrows() {
        let fb = Framebuffer(width: 16, height: 16)
        let jpeg = jpeg8x8Red()
        var r = RFBReader(Data([0x90]) + compact(jpeg.count) + jpeg)
        #expect(throws: RFBError.self) { try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 16, h: 16), into: fb) }
    }

    @Test func tightPalette2Bit() throws {
        let fb = Framebuffer(width: 3, height: 2)
        // basic + filtro (0x40), flujo 0; paleta (1) de 2 colores (n-1 = 1): negro, blanco; 1 bit por píxel: 2 bytes < 12 → sin comprimir.
        var r = RFBReader(Data([0x40, 1, 1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0b0100_0000, 0b1110_0000]))
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 3, h: 2), into: fb)
        #expect(fb.pixel(x: 0, y: 0) == 0 && fb.pixel(x: 1, y: 0) == 0xFFFFFF && fb.pixel(x: 2, y: 1) == 0xFFFFFF)
    }

    @Test func tightBasicUncompressedUnder12Bytes() throws {
        let fb = Framebuffer(width: 2, height: 1)
        var r = RFBReader(Data([0x00, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60]))   // copy, 6 bytes sin zlib
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 2, h: 1), into: fb)
        #expect(fb.pixel(x: 0, y: 0) == 0x102030 && fb.pixel(x: 1, y: 0) == 0x405060)
    }

    @Test func tightBasicCompressed() throws {
        let fb = Framebuffer(width: 4, height: 1)
        let raw = Data((0..<12).map { UInt8($0 * 10) })   // 4 TPIXEL = 12 bytes → comprimido
        let z = TestDeflater().compress(raw)
        var r = RFBReader(Data([0x00]) + compact(z.count) + z)
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 4, h: 1), into: fb)
        #expect(fb.pixel(x: 3, y: 0) == 0x5A646E)   // 90, 100, 110
    }

    @Test func tightGradientFilter() throws {
        let fb = Framebuffer(width: 2, height: 2)
        // Filtro gradiente (2). Predicción por canal = izq + arriba − arriba-izq (recortada 0…255); valor = pred + dato.
        // Píxeles deseados (un solo canal R para leerlo fácil): [10, 30 / 20, 45] → datos: 10, 20, 10, 5.
        let data = Data([10, 0, 0, 20, 0, 0, 10, 0, 0, 5, 0, 0])
        let z = TestDeflater().compress(data)
        var r = RFBReader(Data([0x40, 2]) + compact(z.count) + z)
        try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 2, h: 2), into: fb)
        #expect([fb.pixel(x: 0, y: 0), fb.pixel(x: 1, y: 0), fb.pixel(x: 0, y: 1), fb.pixel(x: 1, y: 1)].map { $0 >> 16 }
                == [10, 30, 20, 45])
    }

    @Test func tightUnknownCompressionThrows() {
        let fb = Framebuffer(width: 2, height: 2)
        var r = RFBReader(Data([0xA0, 0, 0, 0]))
        #expect(throws: RFBError.self) { try TightDecoder().decode(&r, rect: RFBRect(x: 0, y: 0, w: 2, h: 2), into: fb) }
    }

    @Test func cursorPseudo() throws {
        var bytes = Data(repeating: 0xFF, count: 2 * 2 * 4)
        bytes.append(contentsOf: [0b1100_0000, 0b1100_0000])
        var r = RFBReader(bytes)
        let update = try PseudoDecoder.decode(encoding: Encoding.cursor, rect: RFBRect(x: 1, y: 0, w: 2, h: 2), &r)
        #expect(update == .cursor(width: 2, height: 2, hotX: 1, hotY: 0,
                                  bgra: Data(repeating: 0xFF, count: 16), mask: Data([0b1100_0000, 0b1100_0000])))
    }

    @Test func desktopSizePseudo() throws {
        var r = RFBReader(Data())
        #expect(try PseudoDecoder.decode(encoding: Encoding.desktopSize, rect: RFBRect(x: 0, y: 0, w: 1920, h: 1080), &r)
                == .desktopSize(width: 1920, height: 1080))
        #expect(try PseudoDecoder.decode(encoding: Encoding.lastRect, rect: RFBRect(x: 0, y: 0, w: 0, h: 0), &r) == .lastRect)
    }
}
