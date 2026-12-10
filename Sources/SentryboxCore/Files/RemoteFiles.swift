import Foundation

public enum RemoteFilesError: Error, Equatable, Sendable {
    case permissionDenied(String)
    case notFound(String)
    case connectionLost
    case noSFTP
    case invalidName(String)
    case other(String)

    /// Textos de la spec 6.7. `action` en infinitivo: «abrir», «guardar», «borrar»…
    public func message(action: String, name: String, server: String) -> String {
        switch self {
        case .permissionDenied: "No tienes permiso para \(action) «\(name)»"
        case .notFound: "«\(name)» ya no existe en el servidor"
        case .connectionLost: "Se perdió la conexión con \(server)"
        case .noSFTP: "Este servidor no ofrece SFTP"
        case .invalidName: "El nombre «\(name)» no es válido"
        case .other(let detail): "No se pudo \(action) «\(name)»: \(detail)"
        }
    }
}

/// Operaciones sobre los archivos de un servidor. Rutas absolutas.
public protocol RemoteFiles: Sendable {
    func home() async throws -> String
    func list(_ dir: String) async throws -> [RemoteEntry]
    /// nil si no existe.
    func stat(_ path: String) async throws -> RemoteEntry?
    func download(_ path: String) async throws -> Data
    func download(_ path: String, to local: URL) async throws
    func upload(_ data: Data, to path: String) async throws
    /// Archivo o carpeta (recursivo).
    func upload(file local: URL, to path: String) async throws
    func rename(_ from: String, to: String) async throws
    func remove(_ path: String) async throws
    func removeRecursively(_ path: String) async throws
    func makeDirectory(_ path: String) async throws
    func chmod(_ path: String, mode: Int) async throws
    /// ¿Se puede entrar? (carpetas y enlaces a carpetas).
    func isDirectory(_ path: String) async throws -> Bool
}

public enum RemotePath {
    public static func parent(_ path: String) -> String {
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    public static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    public static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }
}
