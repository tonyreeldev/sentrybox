import Foundation
import Testing
@testable import SentryboxCore

@Suite struct RemoteSaveTests {
    let env = "/home/u/app/.env"
    func d(_ s: String) -> Data { Data(s.utf8) }

    @Test func backupNames() {
        #expect(RemoteSave.backupNames(for: "/a/.env") == ["/a/.env.bak", "/a/.env.bak.1", "/a/.env.bak.2", "/a/.env.bak.3", "/a/.env.bak.4"])
    }

    @Test func firstSaveCreatesBakWithSamePermissions() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1", mode: 0o600)
        let r = try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m)
        #expect(r == .saved(backup: ".env.bak"))
        #expect(m.text(env) == "v2" && m.file(env)?.mode == 0o600)
        #expect(m.text(env + ".bak") == "v1" && m.file(env + ".bak")?.mode == 0o600)
    }

    @Test func rotatesFiveBackupsDroppingOldest() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1", mode: 0o600)
        for i in 2...7 { _ = try await RemoteSave.save(d("v\(i)"), to: env, original: d("v\(i - 1)"), files: m) }
        #expect(m.text(env) == "v7")
        #expect(m.text(env + ".bak") == "v6")
        #expect(m.text(env + ".bak.1") == "v5")
        #expect(m.text(env + ".bak.2") == "v4")
        #expect(m.text(env + ".bak.3") == "v3")
        #expect(m.text(env + ".bak.4") == "v2")
        #expect(m.file(env + ".bak.5") == nil)
    }

    @Test func conflictWhenChangedOnServer() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "otro")
        let r = try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m)
        #expect(r == .conflict(current: d("otro")))
        #expect(!m.calls.contains { $0.hasPrefix("rename") || $0.hasPrefix("upload") || $0.hasPrefix("chmod") })
    }

    @Test func forceOverwritesAfterConflict() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "otro")
        let r = try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m, force: true)
        #expect(r == .saved(backup: ".env.bak"))
        #expect(m.text(env + ".bak") == "otro" && m.text(env) == "v2")
    }

    @Test func deletedOnServer() async throws {
        let m = MemoryRemoteFiles()
        #expect(try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m) == .deletedOnServer)
        #expect(try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m, force: true) == .saved(backup: nil))
        #expect(m.text(env) == "v2" && m.file(env)?.mode == 0o600)
    }

    @Test func chmodFailureRemovesBakAndAborts() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1", mode: 0o600); m.failChmod = [env + ".bak"]
        await #expect(throws: RemoteFilesError.self) { try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m) }
        #expect(m.file(env + ".bak") == nil)
        #expect(m.text(env) == "v1")
    }

    @Test func cannotBackupAsksUser() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1"); m.failUpload = [env + ".bak"]
        #expect(try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m) == .cannotBackup)
        #expect(m.text(env) == "v1")
        #expect(try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m, skipBackup: true) == .saved(backup: nil))
        #expect(m.text(env) == "v2")
    }

    @Test func uploadFailureKeepsBackupAndDirtyState() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1", mode: 0o600); m.failUpload = [env]
        await #expect(throws: RemoteFilesError.self) { try await RemoteSave.save(d("v2"), to: env, original: d("v1"), files: m) }
        #expect(m.text(env + ".bak") == "v1")
    }

    @Test func newFileModes() async throws {
        #expect(RemoteSave.newFileMode(name: ".env.local") == 0o600)
        #expect(RemoteSave.newFileMode(name: "id.pem") == 0o600)
        #expect(RemoteSave.newFileMode(name: "server.KEY") == 0o600)
        #expect(RemoteSave.newFileMode(name: "docker-compose.yml") == 0o644)
        let m = MemoryRemoteFiles()
        #expect(try await RemoteSave.save(d("A=1"), to: "/h/.env.test", original: nil, files: m) == .saved(backup: nil))
        #expect(m.file("/h/.env.test")?.mode == 0o600)
    }

    @Test func backupsListedInOrder() async throws {
        let m = MemoryRemoteFiles(); m.put(env, "v1")
        for i in 2...4 { _ = try await RemoteSave.save(d("v\(i)"), to: env, original: d("v\(i - 1)"), files: m) }
        m.put("/home/u/app/otro.bak", "x")
        #expect(try await RemoteSave.backups(of: env, files: m).map(\.name) == [".env.bak", ".env.bak.1", ".env.bak.2"])
    }

    @Test func saveAgainstRealSFTP() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let f = base.appendingPathComponent(".env")
        try d("A=1\n").write(to: f)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
        let t = SFTPTransport(launch: SFTPCommand.local(), tempRoot: base.appendingPathComponent("cache"))
        _ = try await RemoteSave.save(d("A=2\n"), to: f.path, original: d("A=1\n"), files: t)
        _ = try await RemoteSave.save(d("A=3\n"), to: f.path, original: d("A=2\n"), files: t)
        let attrs = { (p: String) in try FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as? Int }
        #expect(try String(contentsOf: f, encoding: .utf8) == "A=3\n")
        #expect(try attrs(f.path) == 0o600)
        #expect(try String(contentsOfFile: f.path + ".bak", encoding: .utf8) == "A=2\n")
        #expect(try attrs(f.path + ".bak") == 0o600)
        #expect(try String(contentsOfFile: f.path + ".bak.1", encoding: .utf8) == "A=1\n")
    }
}
