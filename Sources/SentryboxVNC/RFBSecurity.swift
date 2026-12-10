import CommonCrypto
import Foundation

/// Canal de bytes de la conexión (lo implementa el cliente y el servidor falso de las pruebas).
public protocol RFBStreamIO: Sendable {
    func read(_ n: Int) async throws -> Data
    func write(_ d: Data) async throws
}

public struct VNCCredentials: Sendable, Equatable {
    public var user: String?
    public var password: String?
    public init(user: String? = nil, password: String? = nil) {
        self.user = user
        self.password = password
    }
}

/// Un tipo de seguridad: negocia y autentica sobre la conexión.
/// Devuelve el canal por el que sigue la sesión (RA2: cifrado) o nil para seguir en claro.
public protocol SecurityHandler: Sendable {
    func authenticate(over io: RFBStreamIO, credentials: VNCCredentials) async throws -> RFBStreamIO?
}

public enum RFBVersion {
    /// Versión con la que responde el cliente. RealVNC (005.x) acepta 3.8.
    public static func clientReply(toServer line: String) throws -> String {
        guard let m = line.firstMatch(of: /^RFB (\d{3})\.(\d{3})/), let major = Int(m.1), let minor = Int(m.2) else {
            throw RFBError.invalid("el servidor no habla VNC (RFB)")
        }
        if major > 3 || minor >= 8 { return "RFB 003.008\n" }
        if minor == 7 { return "RFB 003.007\n" }
        return "RFB 003.003\n"
    }
}

public enum SecurityType: UInt8, Sendable {
    case none = 1, vncAuth = 2, ra2 = 5, ra2ne = 6, tight = 16, ra2_256 = 129

    /// Preferencia: RA2 > Tight > contraseña clásica > sin seguridad (spec 6.6).
    static let preference: [UInt8] = [129, 5, 130, 6, 16, 2, 1]

    public static func choose(offered: [UInt8], supported: [UInt8]) -> UInt8? {
        preference.first { offered.contains($0) && supported.contains($0) }
    }
}

public enum VNCAuth {
    /// Respuesta al reto de 16 bytes: DES-ECB con la contraseña (8 bytes, Latin-1, bits de cada byte invertidos).
    public static func response(challenge: Data, password: String) -> Data {
        var key = [UInt8](repeating: 0, count: 8)
        let bytes = Array((password.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()).prefix(8))
        for (i, b) in bytes.enumerated() { key[i] = reverseBits(b) }
        var out = Data(count: challenge.count)
        var moved = 0
        let outCount = out.count
        out.withUnsafeMutableBytes { o in
            challenge.withUnsafeBytes { c in
                _ = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                            key, 8, nil, c.baseAddress, challenge.count, o.baseAddress, outCount, &moved)
            }
        }
        return out
    }

    static func reverseBits(_ b: UInt8) -> UInt8 {
        var v = b, r: UInt8 = 0
        for _ in 0..<8 { r = (r << 1) | (v & 1); v >>= 1 }
        return r
    }
}

public struct TightCap: Equatable, Sendable {
    public var code: Int32
    public var vendor: String
    public var name: String
    public init(code: Int32, vendor: String, name: String) {
        self.code = code; self.vendor = vendor; self.name = name
    }

    static func parseList(_ count: Int, io: RFBStreamIO) async throws -> [TightCap] {
        guard count <= 64 else { throw RFBError.invalid("demasiadas capacidades Tight") }
        var caps: [TightCap] = []
        for _ in 0..<count {
            var r = RFBReader(try await io.read(16))
            caps.append(TightCap(code: try r.i32(), vendor: String(decoding: try r.bytes(4), as: UTF8.self),
                                 name: String(decoding: try r.bytes(8), as: UTF8.self)))
        }
        return caps
    }
}

public enum TightSecurity {
    /// Nunca se usa túnel: se elige «sin túnel» (código 0) si el servidor lo ofrece.
    public static func pickTunnel(caps: [TightCap]) -> Int32? {
        caps.first { $0.code == 0 }.map(\.code)
    }

    /// Contraseña clásica (2) o sin autenticación (1).
    public static func pickAuth(caps: [TightCap]) -> Int32? {
        caps.first { $0.code == 2 }?.code ?? caps.first { $0.code == 1 }?.code
    }
}

// MARK: Manejadores

struct NoneSecurity: SecurityHandler {
    func authenticate(over io: RFBStreamIO, credentials: VNCCredentials) async throws -> RFBStreamIO? { nil }
}

struct VncAuthSecurity: SecurityHandler {
    @discardableResult
    func authenticate(over io: RFBStreamIO, credentials: VNCCredentials) async throws -> RFBStreamIO? {
        guard let password = credentials.password, !password.isEmpty else {
            throw RFBError.needsCredentials(userRequired: false)
        }
        let challenge = try await io.read(16)
        try await io.write(VNCAuth.response(challenge: challenge, password: password))
        return nil
    }
}

struct TightSecurityHandler: SecurityHandler {
    func authenticate(over io: RFBStreamIO, credentials: VNCCredentials) async throws -> RFBStreamIO? {
        var r = RFBReader(try await io.read(4))
        let tunnels = try await TightCap.parseList(Int(try r.u32()), io: io)
        if !tunnels.isEmpty {
            guard let t = TightSecurity.pickTunnel(caps: tunnels) else {
                throw RFBError.invalid("el servidor Tight exige un túnel no soportado")
            }
            var w = RFBWriter(); w.i32(t); try await io.write(w.data)
        }
        var a = RFBReader(try await io.read(4))
        let auths = try await TightCap.parseList(Int(try a.u32()), io: io)
        guard !auths.isEmpty else { return nil }   // sin autenticación
        guard let code = TightSecurity.pickAuth(caps: auths) else {
            throw RFBError.unsupportedSecurity([SecurityType.tight.rawValue])
        }
        // Con contraseña clásica, pedirla antes de elegir para no gastar un intento.
        if code == 2, (credentials.password ?? "").isEmpty { throw RFBError.needsCredentials(userRequired: false) }
        var w = RFBWriter(); w.i32(code); try await io.write(w.data)
        if code == 2 { try await VncAuthSecurity().authenticate(over: io, credentials: credentials) }
        return nil
    }
}
