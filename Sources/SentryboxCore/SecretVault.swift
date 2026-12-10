import Foundation

/// Lo mínimo de un llavero: el Llavero real o uno en memoria en las pruebas.
public protocol SecretStore: Sendable {
    func get(_ account: String) throws -> String?
    func set(_ secret: String, for account: String) throws
    func delete(_ account: String) throws
    /// Las cuentas guardadas (sin leer los secretos: no muestra avisos).
    func accounts() throws -> [String]
}

extension Keychain: SecretStore {}

/// Todas las contraseñas de Sentrybox en UNA entrada del Llavero, leída una vez por ejecución.
/// macOS pide permiso por entrada y por versión de la app: con una sola entrada, un único
/// «Permitir siempre» al abrir la app cubre todos los servidores.
public final class SecretVault: @unchecked Sendable {
    public static let vaultAccount = "sentrybox-vault"

    public let store: SecretStore
    private let lock = NSLock()
    private var secrets: [String: String]?

    public init(store: SecretStore) { self.store = store }

    /// Lee la entrada única (y mueve a ella las entradas por servidor de versiones anteriores).
    public func load() throws {
        try lock.withLock { _ = try loaded() }
    }

    public func get(_ account: String) throws -> String? {
        try lock.withLock { try loaded()[account] }
    }

    public func set(_ secret: String, for account: String) throws {
        try lock.withLock {
            var all = try loaded()
            all[account] = secret
            try save(all)
        }
    }

    public func delete(_ account: String) throws {
        try lock.withLock {
            var all = try loaded()
            guard all.removeValue(forKey: account) != nil else { return }
            try save(all)
        }
    }

    /// Con el candado tomado.
    private func loaded() throws -> [String: String] {
        if let secrets { return secrets }
        var all: [String: String] = [:]
        if let json = try store.get(Self.vaultAccount) {
            all = (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))) ?? [:]
        }
        // Entradas antiguas (una por servidor): se copian y se borran. Si el usuario deniega una, se queda.
        let legacy = ((try? store.accounts()) ?? []).filter { $0 != Self.vaultAccount }
        var moved: [String] = []
        for account in legacy {
            if let secret = try? store.get(account) {
                if all[account] == nil { all[account] = secret }
                moved.append(account)
            }
        }
        if !moved.isEmpty {
            try save(all)
            for account in moved { try? store.delete(account) }
        }
        secrets = all
        return all
    }

    private func save(_ all: [String: String]) throws {
        let json = String(decoding: try JSONEncoder().encode(all), as: UTF8.self)
        try store.set(json, for: Self.vaultAccount)
        secrets = all
    }
}
