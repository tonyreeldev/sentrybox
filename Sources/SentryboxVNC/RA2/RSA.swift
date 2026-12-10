// RA2 (RSA-AES de RealVNC): reimplementación en Swift estudiando TigerVNC
// (common/rfb/CSecurityRSAAES.cxx, GPL-2.0-or-later). No contiene código de TigerVNC.
import CryptoKit
import Foundation
import Security

/// Clave pública RSA tal como viaja en RA2: u32 bits, módulo y exponente, ambos de (bits+7)/8 bytes.
public struct RA2PublicKey: Equatable, Sendable {
    public let bits: Int
    public let n: Data
    public let e: Data

    public static let minBits = 1024
    public static let maxBits = 8192

    public init(bits: Int, n: Data, e: Data) {
        self.bits = bits
        self.n = n
        self.e = e
    }

    var size: Int { (bits + 7) / 8 }

    public static func read(_ io: RFBStreamIO) async throws -> RA2PublicKey {
        var r = RFBReader(try await io.read(4))
        let bits = Int(try r.u32())
        guard (minBits...maxBits).contains(bits) else { throw RFBError.invalid("clave RSA del servidor de \(bits) bits") }
        let size = (bits + 7) / 8
        let n = try await io.read(size), e = try await io.read(size)
        return RA2PublicKey(bits: bits, n: n, e: e)
    }

    public var encoded: Data {
        var w = RFBWriter()
        w.u32(UInt32(bits))
        w.bytes(n)
        w.bytes(e)
        return w.data
    }

    /// SHA-256 de la clave codificada, en hex (lo que se guarda en vnc_known_hosts).
    public var fingerprint: String { SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined() }

    /// Para mostrar: la «firma» que enseñan RealVNC Server y Viewer (8 primeros bytes del SHA-1 de la
    /// clave, separados por «-»), así el usuario puede compararla. Lo guardado sigue siendo el SHA-256.
    public var displayFingerprint: String {
        Insecure.SHA1.hash(data: encoded).prefix(8).map { String(format: "%02x", $0) }.joined(separator: "-")
    }

    /// PKCS#1 v1.5 (como rsa_encrypt de nettle en TigerVNC).
    public func encrypt(_ d: Data) throws -> Data {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                         kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(DER.rsaPublicKey(n: n, e: e) as CFData, attributes as CFDictionary, &error) else {
            throw RFBError.invalid("clave RSA del servidor inválida")
        }
        guard let out = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, d as CFData, &error) as Data? else {
            throw RFBError.invalid("no se pudo cifrar con la clave del servidor")
        }
        return out
    }
}

/// Par de claves efímero del cliente (no se guarda en el Llavero).
public final class RA2KeyPair: @unchecked Sendable {
    public let publicKey: RA2PublicKey
    private let privateKey: SecKey

    private init(publicKey: RA2PublicKey, privateKey: SecKey) {
        self.publicKey = publicKey
        self.privateKey = privateKey
    }

    public static func generate(bits: Int) throws -> RA2KeyPair {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                         kSecAttrKeySizeInBits as String: bits]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let pub = SecKeyCopyPublicKey(privateKey),
              let der = SecKeyCopyExternalRepresentation(pub, &error) as Data?,
              let (n, e) = DER.parseRSAPublicKey(der) else {
            throw RFBError.invalid("no se pudo generar la clave RSA")
        }
        let size = (bits + 7) / 8
        guard n.count <= size, e.count <= size else { throw RFBError.invalid("clave RSA generada incoherente") }
        let pad = { (d: Data) in Data(count: size - d.count) + d }
        return RA2KeyPair(publicKey: RA2PublicKey(bits: bits, n: pad(n), e: pad(e)), privateKey: privateKey)
    }

    public func decrypt(_ d: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let out = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, d as CFData, &error) as Data? else {
            throw RFBError.invalid("no se pudo descifrar el dato del servidor")
        }
        return out
    }
}

/// Lo mínimo de DER para RSAPublicKey ::= SEQUENCE { INTEGER n, INTEGER e }.
enum DER {
    static func length(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var bytes = [UInt8]()
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func integer(_ d: Data) -> Data {
        var v = [UInt8](d.drop { $0 == 0 })
        if v.isEmpty { v = [0] }
        if v[0] & 0x80 != 0 { v.insert(0, at: 0) }
        return Data([0x02]) + length(v.count) + Data(v)
    }

    static func rsaPublicKey(n: Data, e: Data) -> Data {
        let body = integer(n) + integer(e)
        return Data([0x30]) + length(body.count) + body
    }

    /// Devuelve n y e sin ceros a la izquierda; nil si no es un RSAPublicKey.
    static func parseRSAPublicKey(_ der: Data) -> (Data, Data)? {
        var bytes = [UInt8](der)[...]
        func element(_ tag: UInt8) -> ArraySlice<UInt8>? {
            guard bytes.count >= 2, bytes.first == tag else { return nil }
            bytes = bytes.dropFirst()
            var len = Int(bytes.removeFirst())
            if len & 0x80 != 0 {
                let count = len & 0x7F
                guard count <= 4, bytes.count >= count else { return nil }
                len = bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
                bytes = bytes.dropFirst(count)
            }
            guard bytes.count >= len else { return nil }
            defer { bytes = bytes.dropFirst(len) }
            return bytes.prefix(len)
        }
        guard let seq = element(0x30) else { return nil }
        bytes = seq
        guard let n = element(0x02), let e = element(0x02) else { return nil }
        return (Data(n.drop { $0 == 0 }), Data(e.drop { $0 == 0 }))
    }
}
