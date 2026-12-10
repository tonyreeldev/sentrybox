import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

/// Explorador contra SFTP real y local (/usr/libexec/sftp-server).
@MainActor @Suite(.serialized) struct FilesSessionTests {
    let base: URL
    let root: URL
    let downloads: URL
    let fm = FileManager.default

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        root = base.appendingPathComponent("remoto")
        downloads = base.appendingPathComponent("Descargas")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    }

    func session() -> FilesSession {
        FilesSession(files: SFTPTransport(launch: SFTPCommand.local(), tempRoot: base.appendingPathComponent("cache")),
                     serverName: "app", downloads: downloads)
    }
    func write(_ name: String, _ s: String) throws {
        let u = root.appendingPathComponent(name)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(s.utf8).write(to: u)
    }
    func cleanup() {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("cerrada").path)
        try? fm.removeItem(at: base)
    }
    func entry(_ s: FilesSession, _ name: String) -> RemoteEntry? { s.entries.first { $0.name == name } }

    @Test func navigationHistory() async throws {
        defer { cleanup() }
        try write("sub/a.txt", "1")
        let s = session()
        await s.go(to: root.path)
        #expect(!s.canGoBack)
        await s.open(try #require(entry(s, "sub")))
        #expect(s.path == root.appendingPathComponent("sub").path && s.canGoBack)
        await s.back()
        #expect(s.path == root.path && s.canGoForward)
        await s.forward()
        #expect(s.path.hasSuffix("/sub"))
    }

    @Test func listingShowsHiddenAndFoldersFirst() async throws {
        defer { cleanup() }
        try write(".env", "A=1"); try write("a.txt", "x"); try write("b/x", "1")
        let s = session()
        await s.go(to: root.path)
        #expect(s.entries.map(\.name) == ["b", ".env", "a.txt"])
    }

    @Test func unreadableFolderKeepsCurrentFolder() async throws {
        defer { cleanup() }
        try write("a.txt", "x")
        try fm.createDirectory(at: root.appendingPathComponent("cerrada"), withIntermediateDirectories: false)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.appendingPathComponent("cerrada").path)
        let s = session()
        await s.go(to: root.path)
        let before = s.entries
        await s.go(to: root.appendingPathComponent("cerrada").path)
        #expect(s.path == root.path && s.entries == before)
        #expect(s.error?.hasPrefix("No tienes permiso") == true)
    }

    @Test func symlinkToFolderOpensAndBrokenOneReports() async throws {
        defer { cleanup() }
        try write("real/a.txt", "1")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("enlace").path, withDestinationPath: "real")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("roto").path, withDestinationPath: "no-existe")
        let s = session()
        await s.go(to: root.path)
        await s.open(try #require(entry(s, "enlace")))
        #expect(s.path.hasSuffix("/enlace") && s.entries.map(\.name) == ["a.txt"])
        await s.back()
        await s.open(try #require(entry(s, "roto")))
        #expect(s.path == root.path)
        #expect(s.error != nil)
    }

    @Test func downloadAvoidsOverwriting() async throws {
        defer { cleanup() }
        try write("a.txt", "hola")
        let s = session()
        await s.go(to: root.path)
        let first = try await s.download(try #require(entry(s, "a.txt")))
        let second = try await s.download(try #require(entry(s, "a.txt")))
        #expect(first.lastPathComponent == "a.txt" && second.lastPathComponent == "a (2).txt")
        #expect(try String(contentsOf: second, encoding: .utf8) == "hola")
        #expect(FilesSession.uniqueDownloadURL(for: "x", in: downloads).lastPathComponent == "x")
    }

    @Test func uploadAsksBeforeReplacing() async throws {
        defer { cleanup() }
        try write("a.txt", "viejo")
        let local = base.appendingPathComponent("local/a.txt")
        try fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nuevo".utf8).write(to: local)
        let s = session()
        await s.go(to: root.path)
        var asked: [String] = []
        await s.upload(urls: [local]) { name in asked.append(name); return .skip }
        #expect(asked == ["a.txt"])
        #expect(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8) == "viejo")
        await s.upload(urls: [local]) { _ in .replace }
        #expect(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8) == "nuevo")
    }

    @Test func textFileOpensEditor() async throws {
        defer { cleanup() }
        try write("docker-compose.yml", "services:\n"); try Data([0x89, 0x50, 0x4E, 0x47, 0, 1]).write(to: root.appendingPathComponent("foto.png"))
        let s = session()
        await s.go(to: root.path)
        await s.open(try #require(entry(s, "docker-compose.yml")))
        #expect(s.editing?.path.hasSuffix("/docker-compose.yml") == true)
        s.editing = nil
        await s.open(try #require(entry(s, "foto.png")))
        #expect(s.editing == nil)
        #expect(fm.fileExists(atPath: downloads.appendingPathComponent("foto.png").path))
    }

    @Test func newFileGetsPrivateModeForEnv() async throws {
        defer { cleanup() }
        let s = session()
        await s.go(to: root.path)
        await s.newFile(named: ".env.test")
        let mode = try fm.attributesOfItem(atPath: root.appendingPathComponent(".env.test").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(s.editing?.path.hasSuffix("/.env.test") == true)
    }

    @Test func renameDeleteAndNewFolder() async throws {
        defer { cleanup() }
        try write("a.txt", "1"); try write("d/x", "1")
        let s = session()
        await s.go(to: root.path)
        await s.rename(try #require(entry(s, "a.txt")), to: "b.txt")
        #expect(entry(s, "b.txt") != nil && entry(s, "a.txt") == nil)
        await s.delete(try #require(entry(s, "d")))
        #expect(entry(s, "d") == nil)
        await s.newFolder(named: "nueva")
        #expect(entry(s, "nueva")?.isDirectory == true)
    }

    @Test func sortBySize() async throws {
        defer { cleanup() }
        try write("grande", String(repeating: "x", count: 100)); try write("chico", "x")
        let s = session()
        await s.go(to: root.path)
        s.sort(by: .size)
        #expect(s.entries.map(\.name) == ["chico", "grande"])
        s.sort(by: .size)
        #expect(s.entries.map(\.name) == ["grande", "chico"])
    }
}

extension FilesSessionTests {
    /// 5. Una subida de varios archivos va a la carpeta donde empezó, aunque se navegue durante ella.
    @Test func uploadStaysInStartingFolder() async throws {
        defer { cleanup() }
        try write("a.txt", "viejo"); try write("otra/x", "1")
        let local = base.appendingPathComponent("local")
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try Data("nuevo".utf8).write(to: local.appendingPathComponent("a.txt"))
        try Data("2".utf8).write(to: local.appendingPathComponent("b.txt"))
        let s = session()
        await s.go(to: root.path)
        await s.upload(urls: [local.appendingPathComponent("a.txt"), local.appendingPathComponent("b.txt")]) { _ in
            await s.go(to: root.appendingPathComponent("otra").path)
            return .replace
        }
        #expect(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8) == "nuevo")
        #expect(fm.fileExists(atPath: root.appendingPathComponent("b.txt").path))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("otra/b.txt").path))
    }
}
