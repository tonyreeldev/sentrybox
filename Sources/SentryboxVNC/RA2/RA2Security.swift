// RA2 (RSA-AES de RealVNC): reimplementación en Swift estudiando TigerVNC
// (common/rfb/CSecurityRSAAES.cxx, GPL-2.0-or-later). No contiene código de TigerVNC.
import CryptoKit
import Foundation
import Security

/// Canal cifrado de RA2: cada mensaje es u16 longitud (dato asociado) + cifrado AES-EAX + MAC de 16 bytes.
/// El nonce es un contador por sentido. Cada write se cifra entero bajo el candado y se encola detrás del
/// anterior: dos escritores a la vez (lectura y entrada) no intercalan mensajes ni invierten los nonces.
public final class EAXStreamIO: RFBStreamIO, @unchecked Sendable {
    static let maxMessage = 8192

    private let raw: RFBStreamIO
    private let readKey: Data
    private let writeKey: Data
    private let lock = NSLock()
    private var readNonce = NonceCounter()
    private var writeNonce = NonceCounter()
    private var buffer = Data()
    private var tail: Task<Void, Error>?

    public init(raw: RFBStreamIO, readKey: Data, writeKey: Data) {
        self.raw = raw
        self.readKey = readKey
        self.writeKey = writeKey
    }

    public func read(_ n: Int) async throws -> Data {
        while buffered < n {
            let head = try await raw.read(2)
            let length = Int(head[head.startIndex]) << 8 | Int(head[head.startIndex + 1])
            let sealed = try await raw.read(length + 16)
            try append(sealed, ad: head)
        }
        return take(n)
    }

    public func write(_ d: Data) async throws {
        let raw = self.raw
        let task: Task<Void, Error> = lock.withLock {
            var frames = Data()
            var offset = d.startIndex
            repeat {
                let end = min(offset + Self.maxMessage, d.endIndex)
                frames.append(sealLocked(d[offset..<end]))
                offset = end
            } while offset < d.endIndex
            let previous = tail
            let task = Task {
                _ = try? await previous?.value
                try await raw.write(frames)
            }
            tail = task
            return task
        }
        try await task.value
    }

    private var buffered: Int { lock.withLock { buffer.count } }

    private func append(_ sealed: Data, ad: Data) throws {
        try lock.withLock {
            buffer.append(try EAX.open(key: readKey, nonce: readNonce.next(), ad: ad, sealed: sealed))
        }
    }

    private func take(_ n: Int) -> Data {
        lock.withLock {
            let out = Data(buffer.prefix(n))
            buffer = Data(buffer.dropFirst(n))
            return out
        }
    }

    /// Llamar con el candado tomado.
    private func sealLocked(_ chunk: Data) -> Data {
        let ad = Data([UInt8(chunk.count >> 8), UInt8(chunk.count & 0xFF)])
        return ad + EAX.seal(key: writeKey, nonce: writeNonce.next(), ad: ad, plaintext: Data(chunk))
    }
}

/// Seguridad RA2 de RealVNC: tipos 5 (AES-128), 129 (AES-256) y sus variantes «ne» 6 y 130,
/// que solo cifran la autenticación.
public struct RA2SecurityHandler: SecurityHandler {
    let keyBits: Int
    let allEncrypted: Bool
    let verifier: VNCHostKeyVerifier?
    let host: String
    let port: Int

    /// Sin verificador se acepta cualquier clave (solo en pruebas); la app siempre pasa VNCKnownHosts.
    public init(keyBits: Int, allEncrypted: Bool, verifier: VNCHostKeyVerifier? = nil, host: String = "", port: Int = 0) {
        self.keyBits = keyBits
        self.allEncrypted = allEncrypted
        self.verifier = verifier
        self.host = host
        self.port = port
    }

    func hash(_ d: Data) -> Data {
        keyBits == 128 ? Data(Insecure.SHA1.hash(data: d)) : Data(SHA256.hash(data: d))
    }

    public func authenticate(over io: RFBStreamIO, credentials: VNCCredentials) async throws -> RFBStreamIO? {
        let serverKey = try await RA2PublicKey.read(io)
        // Antes de enviar nada más: la clave tiene que estar confirmada.
        if let verifier {
            let check = verifier.check(host: host, port: port, fingerprint: serverKey.fingerprint)
            if check != .trusted {
                throw RFBError.hostKey(fingerprint: serverKey.fingerprint, display: serverKey.displayFingerprint,
                                       changed: check == .changed)
            }
        }
        // El cliente usa una clave del mismo tamaño que la del servidor (como TigerVNC).
        let pair = try (try? RA2KeyPair.generate(bits: serverKey.bits)) ?? RA2KeyPair.generate(bits: 2048)
        try await io.write(pair.publicKey.encoded)

        var clientRandom = Data(count: keyBits / 8)
        let status = clientRandom.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, keyBits / 8, $0.baseAddress!) }
        guard status == errSecSuccess else { throw RFBError.invalid("sin datos aleatorios") }
        let sealed = try serverKey.encrypt(clientRandom)
        var w = RFBWriter(); w.u16(UInt16(sealed.count)); w.bytes(sealed)
        try await io.write(w.data)

        var lr = RFBReader(try await io.read(2))
        let length = Int(try lr.u16())
        guard length == pair.publicKey.size else { throw RFBError.invalid("dato aleatorio del servidor de tamaño incorrecto") }
        let serverRandom = try pair.decrypt(try await io.read(length))
        guard serverRandom.count == keyBits / 8 else { throw RFBError.invalid("dato aleatorio del servidor de tamaño incorrecto") }

        let keys = RA2Keys.derive(clientRandom: clientRandom, serverRandom: serverRandom, keyBits: keyBits)
        let enc = EAXStreamIO(raw: io, readKey: keys.read, writeKey: keys.write)
        try await enc.write(hash(pair.publicKey.encoded + serverKey.encoded))
        let expected = hash(serverKey.encoded + pair.publicKey.encoded)
        guard try await enc.read(expected.count) == expected else { throw RFBError.invalid("el servidor no confirmó las claves") }

        let subtype = try await enc.read(1)[0]
        guard subtype == 1 || subtype == 2 else { throw RFBError.invalid("subtipo RA2 desconocido \(subtype)") }
        let user = subtype == 1 ? (credentials.user ?? "") : ""
        let password = credentials.password ?? ""
        // Sin todo lo necesario no se envía nada: se piden las credenciales.
        if password.isEmpty || (subtype == 1 && user.isEmpty) {
            throw RFBError.needsCredentials(userRequired: subtype == 1)
        }
        let u = Data(user.utf8), p = Data(password.utf8)
        guard u.count <= 255, p.count <= 255 else { throw RFBError.invalid("usuario o contraseña demasiado largos") }
        try await enc.write(Data([UInt8(u.count)]) + u + Data([UInt8(p.count)]) + p)
        return allEncrypted ? enc : nil
    }
}
