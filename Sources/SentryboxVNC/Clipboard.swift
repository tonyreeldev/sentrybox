import Foundation
import zlib

public enum ExtendedClipboardMessage: Equatable, Sendable {
    case caps(textMax: Int)
    case provide(String)
    case request
    case notify
    case peek
}

/// Portapapeles de RFB: el clásico (Latin-1) y el ampliado (UTF-8 comprimido, seudo-codificación 0xC0A1E5CE).
public enum ClipboardCodec {
    public static let capsFlag: UInt32 = 0x0100_0000
    public static let requestFlag: UInt32 = 0x0200_0000
    public static let peekFlag: UInt32 = 0x0400_0000
    public static let notifyFlag: UInt32 = 0x0800_0000
    public static let provideFlag: UInt32 = 0x1000_0000
    public static let textFormat: UInt32 = 0x1
    /// Tamaño máximo de texto que aceptamos (10 MB).
    public static let textMax = 10 << 20

    public static func latin1(_ s: String) -> Data {
        Data(s.unicodeScalars.map { $0.value <= 0xFF ? UInt8($0.value) : UInt8(ascii: "?") })
    }

    public static func fromLatin1(_ d: Data) -> String { String(data: d, encoding: .isoLatin1) ?? "" }

    /// Nuestras capacidades: texto, y las acciones request, peek, notify y provide.
    public static func extendedCaps() -> Data {
        var w = RFBWriter()
        w.u32(capsFlag | requestFlag | peekFlag | notifyFlag | provideFlag | textFormat)
        w.u32(UInt32(textMax))
        return w.data
    }

    public static func flagsOnly(_ flags: UInt32) -> Data {
        var w = RFBWriter(); w.u32(flags); return w.data
    }

    /// Provide: flags + flujo zlib con (longitud u32, texto UTF-8 terminado en NUL, saltos CRLF).
    public static func extendedProvide(_ s: String) throws -> Data {
        var text = Data(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").utf8)
        text.append(0)
        var inner = RFBWriter()
        inner.u32(UInt32(text.count))
        inner.bytes(text)
        var w = RFBWriter()
        w.u32(provideFlag | textFormat)
        w.bytes(try deflate(inner.data))
        return w.data
    }

    public static func parseExtended(_ payload: Data, inflater: ZlibStream) throws -> ExtendedClipboardMessage {
        var r = RFBReader(payload)
        let flags = try r.u32()
        if flags & capsFlag != 0 {
            return .caps(textMax: flags & textFormat != 0 ? Int(try r.u32()) : 0)
        }
        if flags & requestFlag != 0 { return .request }
        if flags & peekFlag != 0 { return .peek }
        if flags & notifyFlag != 0 { return .notify }
        if flags & provideFlag != 0 {
            guard flags & textFormat != 0 else { return .provide("") }
            // Cada «provide» es un flujo zlib completo e independiente.
            inflater.reset()
            var d = RFBReader(try inflater.inflate(try r.bytes(r.remaining), limit: textMax + 1024))
            let size = Int(try d.u32())
            guard size <= textMax else { throw RFBError.invalid("portapapeles demasiado grande") }
            var text = try d.bytes(size)
            if text.last == 0 { text.removeLast() }
            return .provide(String(decoding: text, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n"))
        }
        throw RFBError.invalid("mensaje de portapapeles ampliado desconocido")
    }

    static func deflate(_ input: Data) throws -> Data {
        var stream = z_stream()
        guard deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw RFBError.invalid("zlib no se pudo iniciar")
        }
        defer { deflateEnd(&stream) }
        var src = [UInt8](input)
        var out = [UInt8](repeating: 0, count: Int(deflateBound(&stream, uLong(src.count))) + 64)
        let produced: Int = src.withUnsafeMutableBufferPointer { i in
            out.withUnsafeMutableBufferPointer { o in
                stream.next_in = i.baseAddress
                stream.avail_in = uInt(i.count)
                stream.next_out = o.baseAddress
                stream.avail_out = uInt(o.count)
                zlib.deflate(&stream, Z_FINISH)
                return o.count - Int(stream.avail_out)
            }
        }
        return Data(out.prefix(produced))
    }
}

/// Evita el bucle del portapapeles: lo que llegó del servidor no se le reenvía, ni lo ya enviado.
public final class ClipboardSync: @unchecked Sendable {
    private let lock = NSLock()
    private var last: String?

    public init() {}

    public func received(remote: String) {
        lock.lock(); defer { lock.unlock() }
        last = remote
    }

    public func shouldSend(local: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard local != last else { return false }
        last = local
        return true
    }
}
