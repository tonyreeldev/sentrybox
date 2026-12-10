import Foundation

/// Guardado de un archivo remoto con respaldos rotativos (spec 6.3.1).
public enum RemoteSave {
    public static let backupCount = 5

    public enum Outcome: Equatable, Sendable {
        case saved(backup: String?)
        case conflict(current: Data)
        case deletedOnServer
        case cannotBackup
    }

    /// `p.bak`, `p.bak.1` … `p.bak.4`.
    public static func backupNames(for path: String) -> [String] {
        [path + ".bak"] + (1..<backupCount).map { "\(path).bak.\($0)" }
    }

    /// Archivos nuevos: privados si suelen guardar secretos.
    public static func newFileMode(name: String) -> Int {
        let n = name.lowercased()
        return n.hasPrefix(".env") || n.hasSuffix(".key") || n.hasSuffix(".pem") ? 0o600 : 0o644
    }

    /// `original` = bytes que se abrieron (nil para un archivo nuevo).
    public static func save(_ new: Data, to path: String, original: Data?, files: RemoteFiles,
                            force: Bool = false, skipBackup: Bool = false) async throws -> Outcome {
        // 1. Estado actual en el servidor.
        guard let entry = try await files.stat(path) else {
            if original != nil && !force { return .deletedOnServer }
            try await files.upload(new, to: path)
            try await files.chmod(path, mode: newFileMode(name: RemotePath.name(path)))
            return .saved(backup: nil)
        }
        let current = try await files.download(path)
        // 2. ¿Lo cambió alguien desde que se abrió?
        if current != original && !force { return .conflict(current: current) }
        var backup: String?
        if !skipBackup {
            let names = backupNames(for: path)
            do {
                // 3. Rotar: se pierde el más antiguo.
                if try await files.stat(names[backupCount - 1]) != nil { try await files.remove(names[backupCount - 1]) }
                for i in stride(from: backupCount - 2, through: 0, by: -1) where try await files.stat(names[i]) != nil {
                    try await files.rename(names[i], to: names[i + 1])
                }
                // 4. Respaldo con los permisos exactos del original.
                try await files.upload(current, to: names[0])
            } catch RemoteFilesError.permissionDenied {
                return .cannotBackup
            }
            do {
                // Un enlace simbólico se lista con su propio modo (lrwxrwxrwx): el de su destino no se conoce,
                // así que el respaldo queda privado.
                try await files.chmod(names[0], mode: entry.isSymlink ? 0o600 : Permissions.octal(entry.permissions))
            } catch {
                try? await files.remove(names[0])
                throw error
            }
            backup = RemotePath.name(names[0])
        }
        // 5. Sobrescribir conserva dueño y permisos.
        try await files.upload(new, to: path)
        return .saved(backup: backup)
    }

    /// Respaldos existentes, del más reciente (.bak) al más antiguo.
    public static func backups(of path: String, files: RemoteFiles) async throws -> [RemoteEntry] {
        let names = backupNames(for: path).map(RemotePath.name)
        let entries = try await files.list(RemotePath.parent(path))
        return names.compactMap { n in entries.first { $0.name == n } }
    }
}
