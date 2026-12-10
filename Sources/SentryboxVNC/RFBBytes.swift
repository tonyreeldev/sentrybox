import Foundation

public enum RFBError: Error, Equatable, Sendable {
    case truncated
    case invalid(String)
    case unsupportedSecurity([UInt8])
    case authFailed(String)
    case rejected(String)
    case needsCredentials(userRequired: Bool)
    /// La clave RSA del servidor no está confirmada (o cambió): hay que preguntar al usuario.
    case hostKey(fingerprint: String, display: String, changed: Bool)
    /// Servidor con huella RA2 guardada que ya no ofrece RA2.
    case downgrade
    case closed
}

/// Lector big-endian sobre Data. Lanza `.truncated` si faltan bytes.
public struct RFBReader: Sendable {
    private let data: Data
    private var offset: Int

    public init(_ data: Data) {
        self.data = Data(data)   // índices desde 0
        self.offset = 0
    }

    public var remaining: Int { data.count - offset }

    public mutating func bytes(_ n: Int) throws -> Data {
        guard n >= 0, n <= remaining else { throw RFBError.truncated }
        defer { offset += n }
        return data.subdata(in: offset..<(offset + n))
    }

    public mutating func u8() throws -> UInt8 {
        guard remaining >= 1 else { throw RFBError.truncated }
        defer { offset += 1 }
        return data[offset]
    }

    public mutating func u16() throws -> UInt16 {
        let b = try bytes(2)
        return UInt16(b[b.startIndex]) << 8 | UInt16(b[b.startIndex + 1])
    }

    public mutating func u32() throws -> UInt32 {
        let b = try bytes(4)
        return b.reduce(0) { $0 << 8 | UInt32($1) }
    }

    public mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }

    public mutating func skip(_ n: Int) throws { _ = try bytes(n) }
}

/// Escritor big-endian.
public struct RFBWriter: Sendable {
    public private(set) var data = Data()
    public init() {}
    public mutating func u8(_ v: UInt8) { data.append(v) }
    public mutating func u16(_ v: UInt16) { data.append(UInt8(v >> 8)); data.append(UInt8(v & 0xFF)) }
    public mutating func u32(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { data.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
    public mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    public mutating func bytes(_ d: Data) { data.append(d) }
    public mutating func padding(_ n: Int) { data.append(contentsOf: [UInt8](repeating: 0, count: n)) }
}
