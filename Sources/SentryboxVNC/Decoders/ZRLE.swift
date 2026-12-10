import Foundation

/// ZRLE (RFC 6143 §7.7.6): mosaicos de 64×64 dentro de un flujo zlib que dura toda la conexión.
public final class ZRLEDecoder: @unchecked Sendable {
    private let zlib = ZlibStream()
    static let maxCompressed = 64 << 20

    public init() {}

    public func decode(_ r: inout RFBReader, rect: RFBRect, into fb: Framebuffer) throws {
        try fb.check(rect)
        let length = Int(try r.u32())
        guard length <= Self.maxCompressed else { throw RFBError.invalid("rectángulo ZRLE demasiado grande") }
        let compressed = try r.bytes(length)
        let tiles = ((rect.w + 63) / 64) * ((rect.h + 63) / 64)
        let data = try zlib.inflate(compressed, limit: rect.w * rect.h * 4 + tiles * (1 + 128 * 3) + 1024)
        var t = RFBReader(data)
        var ty = rect.y
        while ty < rect.y + rect.h {
            let th = min(64, rect.y + rect.h - ty)
            var tx = rect.x
            while tx < rect.x + rect.w {
                let tw = min(64, rect.x + rect.w - tx)
                try decodeTile(&t, RFBRect(x: tx, y: ty, w: tw, h: th), fb)
                tx += 64
            }
            ty += 64
        }
    }

    private func decodeTile(_ t: inout RFBReader, _ tile: RFBRect, _ fb: Framebuffer) throws {
        let sub = try t.u8()
        let count = tile.w * tile.h
        switch sub {
        case 0:
            var px = [UInt32](); px.reserveCapacity(count)
            for _ in 0..<count { px.append(try readPixel24(&t)) }
            try fb.set(tile, pixels: px)
        case 1:
            try fb.fill(tile, color: try readPixel24(&t))
        case 2...16:
            let palette = try (0..<Int(sub)).map { _ in try readPixel24(&t) }
            let bits = sub == 2 ? 1 : sub <= 4 ? 2 : 4
            var px = [UInt32](); px.reserveCapacity(count)
            for _ in 0..<tile.h {
                var byte: UInt8 = 0, left = 0
                for _ in 0..<tile.w {
                    if left == 0 { byte = try t.u8(); left = 8 }
                    left -= bits
                    let index = Int((byte >> UInt8(left)) & UInt8((1 << bits) - 1))
                    guard index < palette.count else { throw RFBError.invalid("índice de paleta ZRLE inválido") }
                    px.append(palette[index])
                }
            }
            try fb.set(tile, pixels: px)
        case 128:
            var px = [UInt32](); px.reserveCapacity(count)
            while px.count < count {
                let color = try readPixel24(&t)
                let run = try runLength(&t)
                guard px.count + run <= count else { throw RFBError.invalid("tramo ZRLE demasiado largo") }
                px.append(contentsOf: repeatElement(color, count: run))
            }
            try fb.set(tile, pixels: px)
        case 130...255:
            let palette = try (0..<Int(sub - 128)).map { _ in try readPixel24(&t) }
            var px = [UInt32](); px.reserveCapacity(count)
            while px.count < count {
                let b = try t.u8()
                let index = Int(b & 0x7F)
                guard index < palette.count else { throw RFBError.invalid("índice de paleta ZRLE inválido") }
                let run = b & 0x80 != 0 ? try runLength(&t) : 1
                guard px.count + run <= count else { throw RFBError.invalid("tramo ZRLE demasiado largo") }
                px.append(contentsOf: repeatElement(palette[index], count: run))
            }
            try fb.set(tile, pixels: px)
        default:
            throw RFBError.invalid("subcodificación ZRLE desconocida \(sub)")
        }
    }

    private func runLength(_ t: inout RFBReader) throws -> Int {
        var total = 1
        while true {
            let b = try t.u8()
            total += Int(b)
            guard total <= 64 * 64 + 255 else { throw RFBError.invalid("tramo ZRLE demasiado largo") }
            if b != 255 { return total }
        }
    }
}
