import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

/// Transporte real que falla al subir rutas concretas.
final class FailingUpload: RemoteFiles, @unchecked Sendable {
    let inner: RemoteFiles
    let failing: Set<String>
    init(_ inner: RemoteFiles, failing: Set<String>) { self.inner = inner; self.failing = failing }
    func home() async throws -> String { try await inner.home() }
    func list(_ dir: String) async throws -> [RemoteEntry] { try await inner.list(dir) }
    func stat(_ path: String) async throws -> RemoteEntry? { try await inner.stat(path) }
    func download(_ path: String) async throws -> Data { try await inner.download(path) }
    func download(_ path: String, to local: URL) async throws { try await inner.download(path, to: local) }
    func upload(_ data: Data, to path: String) async throws {
        if failing.contains(path) { throw RemoteFilesError.permissionDenied(path) }
        try await inner.upload(data, to: path)
    }
    func upload(file local: URL, to path: String) async throws { try await inner.upload(file: local, to: path) }
    func rename(_ from: String, to: String) async throws { try await inner.rename(from, to: to) }
    func remove(_ path: String) async throws { try await inner.remove(path) }
    func removeRecursively(_ path: String) async throws { try await inner.removeRecursively(path) }
    func makeDirectory(_ path: String) async throws { try await inner.makeDirectory(path) }
    func chmod(_ path: String, mode: Int) async throws { try await inner.chmod(path, mode: mode) }
    func isDirectory(_ path: String) async throws -> Bool { try await inner.isDirectory(path) }
}

@MainActor @Suite(.serialized) struct EditorSessionTests {
    let base: URL
    let fm = FileManager.default
    var env: URL { base.appendingPathComponent("remoto/.env") }

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("remoto"), withIntermediateDirectories: true)
    }
    func cleanup() { try? fm.removeItem(at: base) }
    var transport: RemoteFiles { SFTPTransport(launch: SFTPCommand.local(), tempRoot: base.appendingPathComponent("cache")) }
    func put(_ url: URL, _ s: String, mode: Int = 0o600) throws {
        try Data(s.utf8).write(to: url)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
    func read(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }
    func mode(_ path: String) throws -> Int? { try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int }

    @Test func loadsAndSavesWithBackup() async throws {
        defer { cleanup() }
        try put(env, "A=1\n")
        let e = EditorSession(path: env.path, files: transport)
        await e.load()
        #expect(e.state == .editing && e.text == "A=1\n" && !e.isDirty)
        e.text = "A=2\n"
        #expect(e.isDirty)
        await e.save()
        #expect(try read(env.path) == "A=2\n")
        #expect(try read(env.path + ".bak") == "A=1\n" && mode(env.path + ".bak") == 0o600)
        #expect(!e.isDirty)
        #expect(e.lastMessage == "Guardado · respaldo en .env.bak")
        #expect(e.backups.count == 1)
    }

    @Test func conflictKeepsTypedText() async throws {
        defer { cleanup() }
        try put(env, "A=1\n")
        let e = EditorSession(path: env.path, files: transport)
        await e.load()
        try put(env, "A=9\n")
        e.text = "A=2\n"
        await e.save()
        #expect(e.conflict == Data("A=9\n".utf8))
        #expect(e.text == "A=2\n" && e.isDirty)
        #expect(try read(env.path) == "A=9\n")
        #expect(e.diffWithServer().contains(.added("A=2")))
        await e.save(force: true)
        #expect(try read(env.path) == "A=2\n" && read(env.path + ".bak") == "A=9\n")
        #expect(e.conflict == nil && !e.isDirty)
    }

    @Test func saveFailureKeepsEditorDirty() async throws {
        defer { cleanup() }
        try put(env, "A=1\n")
        let e = EditorSession(path: env.path, files: FailingUpload(transport, failing: [env.path]))
        await e.load()
        e.text = "A=2\n"
        await e.save()
        #expect(e.isDirty && e.text == "A=2\n")
        #expect(e.lastMessage != nil)
        #expect(try read(env.path) == "A=1\n")
    }

    @Test func cannotBackupAsks() async throws {
        defer { cleanup() }
        try put(env, "A=1\n")
        let e = EditorSession(path: env.path, files: FailingUpload(transport, failing: [env.path + ".bak"]))
        await e.load()
        e.text = "A=2\n"
        await e.save()
        #expect(e.cannotBackup && e.isDirty)
        await e.save(skipBackup: true)
        #expect(!e.cannotBackup && !e.isDirty && e.lastMessage == "Guardado")
    }

    @Test func restoreLoadsBackupAsUnsaved() async throws {
        defer { cleanup() }
        try put(env, "v1\n")
        let e = EditorSession(path: env.path, files: transport)
        await e.load()
        e.text = "v2\n"; await e.save()
        e.text = "v3\n"; await e.save()
        let older = try #require(e.backups.first { $0.name == ".env.bak.1" })
        let d = await e.diff(with: older)
        #expect(d.contains(.removed("v1")) && d.contains(.added("v3")))
        await e.restore(older)
        #expect(e.text == "v1\n" && e.isDirty)
        #expect(try read(env.path) == "v3\n")
    }

    @Test func binaryIsNotEditable() async throws {
        defer { cleanup() }
        let f = base.appendingPathComponent("remoto/datos.bin")
        try Data([0x41, 0, 0x42]).write(to: f)
        let e = EditorSession(path: f.path, files: transport)
        await e.load()
        #expect(e.state == .notEditable("Este archivo no se puede editar aquí (binario o mayor de 5 MB). ¿Descargarlo?"))
    }

    @Test func crlfFilePreserved() async throws {
        defer { cleanup() }
        let f = base.appendingPathComponent("remoto/win.ini")
        try put(f, "[a]\r\nx=1\r\ny=2\r\n", mode: 0o644)
        let e = EditorSession(path: f.path, files: transport)
        await e.load()
        e.text = e.text.replacingOccurrences(of: "x=1", with: "x=5")
        await e.save()
        #expect(try read(f.path) == "[a]\r\nx=5\r\ny=2\r\n")
    }

    @Test func statusLineShowsFormat() async throws {
        defer { cleanup() }
        try put(env, "A=1\nB=2\n")
        let e = EditorSession(path: env.path, files: transport)
        await e.load()
        for s in ["dotenv", "LF", "UTF-8", "-rw-------"] { #expect(e.statusLine.contains(s), "\(s)") }
        e.text = "A=1\nB=3\n"
        #expect(e.changesLine == "1 línea modificada")
    }
}
