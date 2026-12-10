import Foundation

/// Píxel de 4 bytes en el formato bgra32 (little-endian).
@inline(__always) func readPixel32(_ r: inout RFBReader) throws -> UInt32 {
    let b = try r.bytes(4)
    let s = b.startIndex
    return UInt32(b[s]) | UInt32(b[s + 1]) << 8 | UInt32(b[s + 2]) << 16
}

/// CPIXEL/TPIXEL de 3 bytes (B, G, R).
@inline(__always) func readPixel24(_ r: inout RFBReader) throws -> UInt32 {
    let b = try r.bytes(3)
    let s = b.startIndex
    return UInt32(b[s]) | UInt32(b[s + 1]) << 8 | UInt32(b[s + 2]) << 16
}

public enum RawDecoder {
    public static func decode(_ r: inout RFBReader, rect: RFBRect, into fb: Framebuffer) throws {
        try fb.check(rect)
        var px = [UInt32]()
        px.reserveCapacity(rect.w * rect.h)
        for _ in 0..<(rect.w * rect.h) { px.append(try readPixel32(&r)) }
        try fb.set(rect, pixels: px)
    }
}

public enum CopyRectDecoder {
    public static func decode(_ r: inout RFBReader, rect: RFBRect, into fb: Framebuffer) throws {
        let sx = Int(try r.u16()), sy = Int(try r.u16())
        try fb.copy(from: (sx, sy), to: rect)
    }
}
