import CoreGraphics
import Foundation
import ImageIO

/// Tight (codificación 7): fill, JPEG y basic con filtros copy, palette y gradient; 4 flujos zlib.
public final class TightDecoder: @unchecked Sendable {
    private let streams = (0..<4).map { _ in ZlibStream() }
    static let maxCompressed = 64 << 20

    public init() {}

    /// TPIXEL de Tight: 3 bytes en orden R, G, B.
    @inline(__always) static func tpixel(_ r: inout RFBReader) throws -> UInt32 {
        let b = try r.bytes(3)
        let s = b.startIndex
        return UInt32(b[s]) << 16 | UInt32(b[s + 1]) << 8 | UInt32(b[s + 2])
    }

    static func compactLength(_ r: inout RFBReader) throws -> Int {
        let b0 = Int(try r.u8())
        var n = b0 & 0x7F
        if b0 & 0x80 != 0 {
            let b1 = Int(try r.u8())
            n |= (b1 & 0x7F) << 7
            if b1 & 0x80 != 0 { n |= Int(try r.u8()) << 14 }
        }
        return n
    }

    public func decode(_ r: inout RFBReader, rect: RFBRect, into fb: Framebuffer) throws {
        try fb.check(rect)
        let control = try r.u8()
        for i in 0..<4 where control & (1 << i) != 0 { streams[i].reset() }
        switch control >> 4 {
        case 0x8:
            try fb.fill(rect, color: try Self.tpixel(&r))
        case 0x9:
            let jpeg = try r.bytes(try Self.compactLength(&r))
            try fb.set(rect, pixels: try Self.decodeJPEG(jpeg, width: rect.w, height: rect.h))
        case let kind where kind & 0x8 == 0:
            try decodeBasic(&r, control: control, rect: rect, fb: fb)
        default:
            throw RFBError.invalid("compresión Tight no soportada")
        }
    }

    private func decodeBasic(_ r: inout RFBReader, control: UInt8, rect: RFBRect, fb: Framebuffer) throws {
        let stream = streams[Int((control >> 4) & 0x3)]
        let filter = control & 0x40 != 0 ? try r.u8() : 0
        let count = rect.w * rect.h
        var palette: [UInt32] = []
        let size: Int
        switch filter {
        case 0, 2: size = count * 3
        case 1:
            palette = try (0...Int(try r.u8())).map { _ in try Self.tpixel(&r) }
            size = palette.count == 2 ? ((rect.w + 7) / 8) * rect.h : count
        default: throw RFBError.invalid("filtro Tight desconocido")
        }
        let data: Data
        if size < 12 {
            data = try r.bytes(size)
        } else {
            let length = try Self.compactLength(&r)
            guard length <= Self.maxCompressed else { throw RFBError.invalid("rectángulo Tight demasiado grande") }
            data = try stream.inflate(try r.bytes(length), limit: size)
        }
        guard data.count == size else { throw RFBError.invalid("datos Tight incompletos") }
        let bytes = [UInt8](data)
        var px = [UInt32](repeating: 0, count: count)
        switch filter {
        case 0:
            for i in 0..<count { px[i] = UInt32(bytes[i * 3]) << 16 | UInt32(bytes[i * 3 + 1]) << 8 | UInt32(bytes[i * 3 + 2]) }
        case 1 where palette.count == 2:
            let rowBytes = (rect.w + 7) / 8
            for y in 0..<rect.h {
                for x in 0..<rect.w {
                    let bit = (bytes[y * rowBytes + x / 8] >> UInt8(7 - x % 8)) & 1
                    px[y * rect.w + x] = palette[Int(bit)]
                }
            }
        case 1:
            for i in 0..<count {
                let index = Int(bytes[i])
                guard index < palette.count else { throw RFBError.invalid("índice de paleta Tight inválido") }
                px[i] = palette[index]
            }
        default:   // gradiente
            var prev = [Int](repeating: 0, count: rect.w * 3), cur = prev
            for y in 0..<rect.h {
                for x in 0..<rect.w {
                    for c in 0..<3 {
                        let left = x > 0 ? cur[(x - 1) * 3 + c] : 0
                        let up = prev[x * 3 + c]
                        let upLeft = x > 0 ? prev[(x - 1) * 3 + c] : 0
                        let predicted = min(255, max(0, left + up - upLeft))
                        cur[x * 3 + c] = (predicted + Int(bytes[(y * rect.w + x) * 3 + c])) & 0xFF
                    }
                    px[y * rect.w + x] = UInt32(cur[x * 3]) << 16 | UInt32(cur[x * 3 + 1]) << 8 | UInt32(cur[x * 3 + 2])
                }
                swap(&prev, &cur)
            }
        }
        try fb.set(rect, pixels: px)
    }

    static func decodeJPEG(_ data: Data, width: Int, height: Int) throws -> [UInt32] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RFBError.invalid("JPEG inválido")
        }
        guard image.width == width, image.height == height else { throw RFBError.invalid("JPEG de tamaño distinto al rectángulo") }
        var px = [UInt32](repeating: 0, count: width * height)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { throw RFBError.invalid("JPEG no se pudo dibujar") }
        return px.map { $0 & 0x00FF_FFFF }
    }
}
