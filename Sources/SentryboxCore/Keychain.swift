import Foundation
import Security

public enum SecretKind: String, Sendable {
    case ssh, vnc
}

public struct KeychainError: LocalizedError, Equatable, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
        "Llavero: \((SecCopyErrorMessageString(status, nil) as String?) ?? "error desconocido") (código \(status))"
    }
    public var errorDescription: String? { description }
}

/// Contraseñas en el Llavero de inicio de sesión (elementos genéricos).
public struct Keychain: Sendable {
    public let service: String
    /// Apps que pueden leer el secreto sin diálogo (la app y el ayudante askpass).
    public let trustedAppPaths: [String]

    public init(service: String = Sentrybox.bundleID, trustedAppPaths: [String] = []) {
        self.service = service
        self.trustedAppPaths = trustedAppPaths
    }

    public static func account(_ id: UUID, _ kind: SecretKind) -> String {
        "\(id.uuidString)-\(kind.rawValue)"
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func set(_ secret: String, for account: String) throws {
        // Primero se actualiza el contenido: conserva los permisos y no hace falta poder BORRAR el elemento
        // (con una firma sin equipo, macOS ata el elemento al binario que lo creó y otra compilación
        // puede leerlo con permiso pero no borrarlo).
        let update = SecItemUpdate(baseQuery(account) as CFDictionary,
                                   [kSecValueData as String: Data(secret.utf8)] as CFDictionary)
        if update == errSecSuccess { return }
        if update != errSecItemNotFound {
            // Último recurso: borrar y crear (como antes). Si tampoco se puede, se informa el primer error.
            do { try delete(account) } catch { throw KeychainError(status: update) }
        }
        var query = baseQuery(account)
        query[kSecValueData as String] = Data(secret.utf8)
        query[kSecAttrLabel as String] = "Sentrybox (\(account))"
        if let access = makeAccess(label: "Sentrybox (\(account))") {
            query[kSecAttrAccess as String] = access
        }
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func get(_ account: String) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError(status: status)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Cuentas guardadas con este servicio. Solo atributos: no lee secretos, no muestra avisos.
    public func accounts() throws -> [String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw KeychainError(status: status) }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    /// ACL con las apps de confianza. API heredada (deprecada) pero vigente en macOS 15;
    /// es la única forma de compartir un elemento entre dos ejecutables sin cuenta de desarrollador.
    private func makeAccess(label: String) -> SecAccess? {
        guard !trustedAppPaths.isEmpty else { return nil }
        var apps: [SecTrustedApplication] = []
        for path in trustedAppPaths {
            var app: SecTrustedApplication?
            if SecTrustedApplicationCreateFromPath(path, &app) == errSecSuccess, let app {
                apps.append(app)
            }
        }
        var access: SecAccess?
        guard SecAccessCreate(label as CFString, apps as CFArray, &access) == errSecSuccess else { return nil }
        return access
    }
}
