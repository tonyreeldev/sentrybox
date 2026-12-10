// RA2 (RSA-AES de RealVNC): reimplementación en Swift estudiando TigerVNC
// (common/rdr/AESInStream.cxx y AESOutStream.cxx, GPL-2.0-or-later). No contiene código de TigerVNC.
import CommonCrypto
import CryptoKit
import Foundation

/// AES por bloque (ECB, un bloque de 16 bytes cada vez).
struct AESBlock {
    let key: [UInt8]

    init(key: Data) { self.key = [UInt8](key) }

    func encrypt(_ block: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        _ = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                    key, key.count, nil, block, 16, &out, 16, &moved)
        return out
    }

    /// AES-CBC con IV cero sobre bloques completos; devuelve el último bloque cifrado (núcleo de CMAC).
    func cbcLastBlock(_ m: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: m.count)
        var moved = 0
        let iv = [UInt8](repeating: 0, count: 16)
        _ = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv,
                    m, m.count, &out, out.count, &moved)
        return Array(out[(m.count - 16)...])
    }
}

/// AES-EAX (Bellare, Rogaway y Wagner): CTR para cifrar y OMAC (CMAC) para autenticar. Etiqueta de 16 bytes.
public enum EAX {
    public static func seal(key: Data, nonce: Data, ad: Data, plaintext: Data) -> Data {
        let aes = AESBlock(key: key)
        let n = omac(aes, tweak: 0, [UInt8](nonce))
        let h = omac(aes, tweak: 1, [UInt8](ad))
        let c = ctr(aes, counter: n, [UInt8](plaintext))
        let cmac = omac(aes, tweak: 2, c)
        let tag = (0..<16).map { n[$0] ^ h[$0] ^ cmac[$0] }
        return Data(c + tag)
    }

    public static func open(key: Data, nonce: Data, ad: Data, sealed: Data) throws -> Data {
        guard sealed.count >= 16 else { throw RFBError.invalid("mensaje cifrado incompleto") }
        let bytes = [UInt8](sealed)
        let c = Array(bytes[0..<(bytes.count - 16)]), tag = Array(bytes[(bytes.count - 16)...])
        let aes = AESBlock(key: key)
        let n = omac(aes, tweak: 0, [UInt8](nonce))
        let h = omac(aes, tweak: 1, [UInt8](ad))
        let cmac = omac(aes, tweak: 2, c)
        var diff: UInt8 = 0
        for i in 0..<16 { diff |= tag[i] ^ n[i] ^ h[i] ^ cmac[i] }
        guard diff == 0 else { throw RFBError.invalid("mensaje cifrado alterado") }
        return Data(ctr(aes, counter: n, c))
    }

    /// OMAC^t(M) = CMAC(K, [t]₁₆ ‖ M).
    static func omac(_ aes: AESBlock, tweak: UInt8, _ m: [UInt8]) -> [UInt8] {
        cmac(aes, [UInt8](repeating: 0, count: 15) + [tweak] + m)
    }

    static func cmac(_ aes: AESBlock, _ m: [UInt8]) -> [UInt8] {
        let k1 = double(aes.encrypt([UInt8](repeating: 0, count: 16))), k2 = double(k1)
        let blocks = max(1, (m.count + 15) / 16)
        var last = Array(m[((blocks - 1) * 16)...])
        if last.count == 16 {
            last = (0..<16).map { last[$0] ^ k1[$0] }
        } else {
            last.append(0x80)
            last += [UInt8](repeating: 0, count: 16 - last.count)
            last = (0..<16).map { last[$0] ^ k2[$0] }
        }
        // Los bloques completos previos, de una vez: CBC con IV cero; el último bloque cifrado es el estado.
        var x = [UInt8](repeating: 0, count: 16)
        if blocks > 1 { x = aes.cbcLastBlock(Array(m[0..<((blocks - 1) * 16)])) }
        return aes.encrypt((0..<16).map { x[$0] ^ last[$0] })
    }

    /// Multiplicación por x en GF(2¹²⁸) (subclaves de CMAC).
    static func double(_ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { out[i] = (b[i] << 1) | (i < 15 ? b[i + 1] >> 7 : 0) }
        if b[0] & 0x80 != 0 { out[15] ^= 0x87 }
        return out
    }

    /// CTR con contador big-endian de 128 bits.
    static func ctr(_ aes: AESBlock, counter start: [UInt8], _ m: [UInt8]) -> [UInt8] {
        guard !m.isEmpty else { return [] }
        var ref: CCCryptorRef?
        guard CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                                      CCPadding(ccNoPadding), start, aes.key, aes.key.count, nil, 0, 0,
                                      CCModeOptions(kCCModeOptionCTR_BE), &ref) == kCCSuccess, let ref else {
            fatalError("AES-CTR no disponible")
        }
        defer { CCCryptorRelease(ref) }
        var out = [UInt8](repeating: 0, count: m.count)
        var moved = 0
        _ = CCCryptorUpdate(ref, m, m.count, &out, out.count, &moved)
        return out
    }
}

/// Nonce de RA2: entero de 128 bits little-endian que empieza en cero y sube uno por mensaje.
public struct NonceCounter: Sendable {
    public private(set) var bytes: Data

    public init(bytes: Data = Data(count: 16)) { self.bytes = bytes }

    public mutating func next() -> Data {
        let current = bytes
        var b = [UInt8](bytes)
        for i in 0..<16 { b[i] &+= 1; if b[i] != 0 { break } }
        bytes = Data(b)
        return current
    }
}

public enum RA2Keys {
    /// Clave para leer (servidor → cliente) y para escribir (cliente → servidor).
    public static func derive(clientRandom: Data, serverRandom: Data, keyBits: Int) -> (read: Data, write: Data) {
        if keyBits == 128 {
            return (Data(Insecure.SHA1.hash(data: clientRandom + serverRandom)).prefix(16),
                    Data(Insecure.SHA1.hash(data: serverRandom + clientRandom)).prefix(16))
        }
        return (Data(SHA256.hash(data: clientRandom + serverRandom)), Data(SHA256.hash(data: serverRandom + clientRandom)))
    }
}
