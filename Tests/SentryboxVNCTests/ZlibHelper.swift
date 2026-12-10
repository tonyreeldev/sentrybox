import Foundation
import zlib

/// Compresor zlib persistente para las pruebas (como el del servidor VNC: Z_SYNC_FLUSH entre rectángulos).
final class TestDeflater {
    private var stream = z_stream()
    init() { deflateInit_(&stream, 6, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) }
    deinit { deflateEnd(&stream) }

    func compress(_ input: Data) -> Data {
        var input = [UInt8](input)
        var out = [UInt8](repeating: 0, count: input.count + 1024)
        let produced: Int = input.withUnsafeMutableBufferPointer { inp in
            out.withUnsafeMutableBufferPointer { o in
                stream.next_in = inp.baseAddress
                stream.avail_in = uInt(inp.count)
                stream.next_out = o.baseAddress
                stream.avail_out = uInt(o.count)
                deflate(&stream, Z_SYNC_FLUSH)
                return o.count - Int(stream.avail_out)
            }
        }
        return Data(out.prefix(produced))
    }
}

/// ZRLE: longitud u32 + datos comprimidos.
func zrlePayload(_ compressed: Data) -> Data {
    var w = RFBWriterForTests()
    w.u32(UInt32(compressed.count))
    return w.data + compressed
}

struct RFBWriterForTests {
    var data = Data()
    mutating func u32(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { data.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
}
