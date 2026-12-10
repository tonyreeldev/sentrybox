import Foundation
import SentryboxCore

/// Envoltorio que, ante una conexión perdida, reabre la maestra una vez y repite la operación.
final class ReconnectingFiles: RemoteFiles, @unchecked Sendable {
    let inner: RemoteFiles
    let reconnect: @MainActor () async throws -> Void

    init(_ inner: RemoteFiles, reconnect: @escaping @MainActor () async throws -> Void) {
        self.inner = inner
        self.reconnect = reconnect
    }

    private func retrying<T>(_ op: () async throws -> T) async throws -> T {
        do {
            return try await op()
        } catch RemoteFilesError.connectionLost {
            try await reconnect()
            return try await op()
        }
    }

    func home() async throws -> String { try await retrying { try await inner.home() } }
    func list(_ dir: String) async throws -> [RemoteEntry] { try await retrying { try await inner.list(dir) } }
    func stat(_ path: String) async throws -> RemoteEntry? { try await retrying { try await inner.stat(path) } }
    func download(_ path: String) async throws -> Data { try await retrying { try await inner.download(path) } }
    func download(_ path: String, to local: URL) async throws { try await retrying { try await inner.download(path, to: local) } }
    func upload(_ data: Data, to path: String) async throws { try await retrying { try await inner.upload(data, to: path) } }
    func upload(file local: URL, to path: String) async throws { try await retrying { try await inner.upload(file: local, to: path) } }
    func rename(_ from: String, to: String) async throws { try await retrying { try await inner.rename(from, to: to) } }
    func remove(_ path: String) async throws { try await retrying { try await inner.remove(path) } }
    func removeRecursively(_ path: String) async throws { try await retrying { try await inner.removeRecursively(path) } }
    func makeDirectory(_ path: String) async throws { try await retrying { try await inner.makeDirectory(path) } }
    func chmod(_ path: String, mode: Int) async throws { try await retrying { try await inner.chmod(path, mode: mode) } }
    func isDirectory(_ path: String) async throws -> Bool { try await retrying { try await inner.isDirectory(path) } }
}
