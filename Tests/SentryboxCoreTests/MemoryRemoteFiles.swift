import Foundation
@testable import SentryboxCore

/// Servidor en memoria: archivos con su modo, registro de llamadas y fallos inyectables.
final class MemoryRemoteFiles: RemoteFiles, @unchecked Sendable {
    private let lock = NSLock()
    private var _files: [String: (data: Data, mode: Int)] = [:]
    private var _calls: [String] = []
    var failUpload: Set<String> = []
    var failChmod: Set<String> = []

    var calls: [String] { lock.withLock { _calls } }
    func file(_ p: String) -> (data: Data, mode: Int)? { lock.withLock { _files[p] } }
    func put(_ p: String, _ s: String, mode: Int = 0o644) { lock.withLock { _files[p] = (Data(s.utf8), mode) } }
    func text(_ p: String) -> String? { file(p).map { String(decoding: $0.data, as: UTF8.self) } }

    private func log(_ s: String) { lock.withLock { _calls.append(s) } }

    func home() async throws -> String { "/home/u" }
    func list(_ dir: String) async throws -> [RemoteEntry] {
        lock.withLock {
            _files.filter { RemotePath.parent($0.key) == dir }.map {
                RemoteEntry(name: RemotePath.name($0.key), isDirectory: false, isSymlink: false, size: Int64($0.value.data.count),
                            permissions: Permissions.string(mode: $0.value.mode, kind: "-"), modified: Date())
            }
        }
    }
    func stat(_ path: String) async throws -> RemoteEntry? {
        try await list(RemotePath.parent(path)).first { $0.name == RemotePath.name(path) }
    }
    func download(_ path: String) async throws -> Data {
        log("download \(path)")
        guard let f = file(path) else { throw RemoteFilesError.notFound(path) }
        return f.data
    }
    func download(_ path: String, to local: URL) async throws { try await download(path).write(to: local) }
    func upload(_ data: Data, to path: String) async throws {
        log("upload \(path)")
        if failUpload.contains(path) { throw RemoteFilesError.permissionDenied(path) }
        lock.withLock { _files[path] = (data, _files[path]?.mode ?? 0o644) }
    }
    func upload(file local: URL, to path: String) async throws { try await upload(Data(contentsOf: local), to: path) }
    func rename(_ from: String, to: String) async throws {
        log("rename \(from) \(to)")
        try lock.withLock {
            guard let f = _files.removeValue(forKey: from) else { throw RemoteFilesError.notFound(from) }
            _files[to] = f
        }
    }
    func remove(_ path: String) async throws {
        log("remove \(path)")
        try lock.withLock { guard _files.removeValue(forKey: path) != nil else { throw RemoteFilesError.notFound(path) } }
    }
    func removeRecursively(_ path: String) async throws { try await remove(path) }
    func makeDirectory(_ path: String) async throws {}
    func chmod(_ path: String, mode: Int) async throws {
        log("chmod \(path) \(String(mode, radix: 8))")
        if failChmod.contains(path) { throw RemoteFilesError.permissionDenied(path) }
        try lock.withLock {
            guard let f = _files[path] else { throw RemoteFilesError.notFound(path) }
            _files[path] = (f.data, mode)
        }
    }
    func isDirectory(_ path: String) async throws -> Bool { false }
}
