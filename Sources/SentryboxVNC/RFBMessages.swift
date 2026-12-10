import Foundation

public struct PixelFormat: Equatable, Sendable {
    public var bitsPerPixel: UInt8
    public var depth: UInt8
    public var bigEndian: Bool
    public var trueColor: Bool
    public var redMax: UInt16, greenMax: UInt16, blueMax: UInt16
    public var redShift: UInt8, greenShift: UInt8, blueShift: UInt8

    /// 32 bits, little-endian: en memoria B, G, R, X.
    public static let bgra32 = PixelFormat(bitsPerPixel: 32, depth: 24, bigEndian: false, trueColor: true,
                                           redMax: 255, greenMax: 255, blueMax: 255,
                                           redShift: 16, greenShift: 8, blueShift: 0)

    static func parse(_ r: inout RFBReader) throws -> PixelFormat {
        let f = PixelFormat(bitsPerPixel: try r.u8(), depth: try r.u8(), bigEndian: try r.u8() != 0,
                            trueColor: try r.u8() != 0, redMax: try r.u16(), greenMax: try r.u16(),
                            blueMax: try r.u16(), redShift: try r.u8(), greenShift: try r.u8(), blueShift: try r.u8())
        try r.skip(3)
        return f
    }

    func write(_ w: inout RFBWriter) {
        w.u8(bitsPerPixel); w.u8(depth); w.u8(bigEndian ? 1 : 0); w.u8(trueColor ? 1 : 0)
        w.u16(redMax); w.u16(greenMax); w.u16(blueMax)
        w.u8(redShift); w.u8(greenShift); w.u8(blueShift)
        w.padding(3)
    }
}

public struct ServerInit: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var format: PixelFormat
    public var name: String

    public init(width: Int, height: Int, format: PixelFormat, name: String) {
        self.width = width; self.height = height; self.format = format; self.name = name
    }

    static let maxNameLength = 4096

    public static func parse(_ r: inout RFBReader) throws -> ServerInit {
        let width = Int(try r.u16()), height = Int(try r.u16())
        let format = try PixelFormat.parse(&r)
        let length = Int(try r.u32())
        guard length <= maxNameLength else { throw RFBError.invalid("nombre del escritorio demasiado largo") }
        let name = try r.bytes(length)
        return ServerInit(width: width, height: height, format: format,
                          name: String(data: name, encoding: .utf8) ?? String(decoding: name, as: UTF8.self))
    }
}

/// Mensajes del cliente al servidor (RFC 6143, sección 7.5).
public enum ClientMessage {
    public static func setPixelFormat(_ f: PixelFormat) -> Data {
        var w = RFBWriter()
        w.u8(0); w.padding(3); f.write(&w)
        return w.data
    }

    public static func setEncodings(_ e: [Int32]) -> Data {
        var w = RFBWriter()
        w.u8(2); w.padding(1); w.u16(UInt16(e.count))
        e.forEach { w.i32($0) }
        return w.data
    }

    public static func updateRequest(incremental: Bool, x: Int, y: Int, w width: Int, h height: Int) -> Data {
        var w = RFBWriter()
        w.u8(3); w.u8(incremental ? 1 : 0)
        w.u16(UInt16(clamping: x)); w.u16(UInt16(clamping: y)); w.u16(UInt16(clamping: width)); w.u16(UInt16(clamping: height))
        return w.data
    }

    public static func key(down: Bool, keysym: UInt32) -> Data {
        var w = RFBWriter()
        w.u8(4); w.u8(down ? 1 : 0); w.padding(2); w.u32(keysym)
        return w.data
    }

    public static func pointer(buttons: UInt8, x: Int, y: Int) -> Data {
        var w = RFBWriter()
        w.u8(5); w.u8(buttons); w.u16(UInt16(clamping: x)); w.u16(UInt16(clamping: y))
        return w.data
    }

    public static func cutText(latin1: Data) -> Data {
        var w = RFBWriter()
        w.u8(6); w.padding(3); w.u32(UInt32(latin1.count)); w.bytes(latin1)
        return w.data
    }

    /// Portapapeles ampliado: longitud negativa seguida del contenido.
    public static func extendedCutText(_ payload: Data) -> Data {
        var w = RFBWriter()
        w.u8(6); w.padding(3); w.i32(-Int32(payload.count)); w.bytes(payload)
        return w.data
    }
}

public enum Encoding {
    public static let raw: Int32 = 0
    public static let copyRect: Int32 = 1
    public static let tight: Int32 = 7
    public static let zrle: Int32 = 16
    public static let cursor: Int32 = -239
    public static let desktopSize: Int32 = -223
    public static let lastRect: Int32 = -224
    public static let extendedClipboard = Int32(bitPattern: 0xC0A1_E5CE)
    public static func jpegQuality(_ q: Int) -> Int32 { -32 + Int32(q) }
    public static func compressLevel(_ l: Int) -> Int32 { -256 + Int32(l) }
}
