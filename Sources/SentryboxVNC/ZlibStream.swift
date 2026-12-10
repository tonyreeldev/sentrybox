import Foundation
import zlib

/// Flujo zlib persistente: ZRLE y Tight mantienen el diccionario entre rectángulos.
public final class ZlibStream: @unchecked Sendable {
    private var stream = z_stream()
    private var ready = false

    public init() {}
    deinit { if ready { inflateEnd(&stream) } }

    public func reset() {
        if ready { inflateEnd(&stream) }
        ready = false
    }

    /// Descomprime toda la entrada. `limit` corta flujos que crecen sin control (bombas de descompresión).
    public func inflate(_ input: Data, limit: Int) throws -> Data {
        if !ready {
            guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw RFBError.invalid("zlib no se pudo iniciar")
            }
            ready = true
        }
        var src = [UInt8](input)
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        try src.withUnsafeMutableBufferPointer { inp in
            stream.next_in = inp.baseAddress
            stream.avail_in = uInt(inp.count)
            repeat {
                let produced: Int = try chunk.withUnsafeMutableBufferPointer { o in
                    stream.next_out = o.baseAddress
                    stream.avail_out = uInt(o.count)
                    let status = zlib.inflate(&stream, Z_SYNC_FLUSH)
                    guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else {
                        throw RFBError.invalid("datos comprimidos inválidos")
                    }
                    return o.count - Int(stream.avail_out)
                }
                out.append(contentsOf: chunk.prefix(produced))
                guard out.count <= limit else { throw RFBError.invalid("datos comprimidos demasiado grandes") }
                if produced == 0 { break }
            } while stream.avail_in > 0 || stream.avail_out == 0
        }
        return out
    }
}
