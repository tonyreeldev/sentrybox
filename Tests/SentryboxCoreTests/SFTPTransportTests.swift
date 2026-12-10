import Foundation
import Testing
@testable import SentryboxCore

/// SFTP real contra /usr/libexec/sftp-server (sin red).
@Suite(.serialized) struct SFTPTransportTests {
    let root: URL
    let temp: URL
    let t: SFTPTransport
    let fm = FileManager.default

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sftp-tests-\(UUID().uuidString)")
        root = base.appendingPathComponent("remoto")
        temp = base.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        t = SFTPTransport(launch: SFTPCommand.local(), tempRoot: temp)
    }

    func p(_ name: String) -> String { root.appendingPathComponent(name).path }
    func write(_ name: String, _ s: String) throws { try Data(s.utf8).write(to: root.appendingPathComponent(name)) }
    func cleanup() { try? fm.removeItem(at: root.deletingLastPathComponent()) }

    @Test func listsAndStats() async throws {
        defer { cleanup() }
        try write("a.txt", "abc")
        try fm.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: false)
        let names = Set(try await t.list(root.path).map(\.name))
        #expect(names == ["a.txt", "sub"])
        #expect(try await t.stat(p("a.txt"))?.size == 3)
        #expect(try await t.stat(p("nope")) == nil)
        #expect(try await t.isDirectory(p("sub")))
        #expect(!(try await t.isDirectory(p("a.txt"))))
        #expect(!(try await t.home()).isEmpty)
    }

    @Test func uploadDownloadRoundTrip() async throws {
        defer { cleanup() }
        let data = Data("línea\r\notra ñ".utf8) + Data([0, 255, 10])
        try await t.upload(data, to: p("x.bin"))
        #expect(try await t.download(p("x.bin")) == data)
        let local = root.deletingLastPathComponent().appendingPathComponent("bajado.bin")
        try await t.download(p("x.bin"), to: local)
        #expect(try Data(contentsOf: local) == data)
    }

    @Test func renameRemoveMkdirChmod() async throws {
        defer { cleanup() }
        try write("a.txt", "1")
        try await t.rename(p("a.txt"), to: p("b.txt"))
        #expect(!fm.fileExists(atPath: p("a.txt")) && fm.fileExists(atPath: p("b.txt")))
        try await t.chmod(p("b.txt"), mode: 0o600)
        #expect((try fm.attributesOfItem(atPath: p("b.txt"))[.posixPermissions] as? Int) == 0o600)
        try await t.makeDirectory(p("nueva"))
        #expect(try await t.isDirectory(p("nueva")))
        try await t.remove(p("b.txt"))
        #expect(!fm.fileExists(atPath: p("b.txt")))
    }

    @Test func removeRecursivelyDeletesTree() async throws {
        defer { cleanup() }
        try fm.createDirectory(at: root.appendingPathComponent("d/e"), withIntermediateDirectories: true)
        try write("d/x", "1"); try write("d/e/y", "2")
        try await t.removeRecursively(p("d"))
        #expect(!fm.fileExists(atPath: p("d")))
    }

    @Test func uploadsLocalFolder() async throws {
        defer { cleanup() }
        let local = root.deletingLastPathComponent().appendingPathComponent("local/carpeta")
        try fm.createDirectory(at: local.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: local.appendingPathComponent("sub/a.txt"))
        try await t.upload(file: local, to: p("carpeta"))
        #expect(try String(contentsOfFile: p("carpeta/sub/a.txt"), encoding: .utf8) == "1")
    }

    @Test func transportHandlesHostileNames() async throws {
        defer { cleanup() }
        for name in ["a \"b\".txt", "back\\slash", "-raro", "con espacio ñ", "est*rella", "[c]", "it's"] {
            try await t.upload(Data(name.utf8), to: p(name))
            #expect(try await t.list(root.path).contains { $0.name == name }, "\(name)")
            #expect(try await t.download(p(name)) == Data(name.utf8), "\(name)")
            try await t.rename(p(name), to: p(name + "2"))
            try await t.remove(p(name + "2"))
            #expect(!fm.fileExists(atPath: p(name + "2")), "\(name)")
        }
        // Un comodín no alcanza a otros archivos.
        try write("estXrella", "w")
        #expect(try await t.stat(p("est*rella")) == nil)
        await #expect(throws: RemoteFilesError.self) { try await t.download(p("est*rella")) }
    }

    @Test func missingFileIsNotFound() async throws {
        defer { cleanup() }
        await #expect(throws: RemoteFilesError.notFound(p("nope"))) { try await t.download(p("nope")) }
    }

    @Test func unreadableIsPermissionDenied() async throws {
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p("cerrada")); cleanup() }
        try fm.createDirectory(at: root.appendingPathComponent("cerrada"), withIntermediateDirectories: false)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: p("cerrada"))
        await #expect(throws: RemoteFilesError.permissionDenied(p("cerrada"))) { try await t.list(p("cerrada")) }
    }

    @Test func tempFilesAreCleaned() async throws {
        defer { cleanup() }
        try await t.upload(Data("a".utf8), to: p("a"))
        _ = try await t.download(p("a"))
        let left = (try? fm.contentsOfDirectory(atPath: temp.path)) ?? []
        #expect(left.filter { $0.hasPrefix("sftp-") }.isEmpty)
    }

    @Test func newlineInNameIsRejected() async throws {
        defer { cleanup() }
        await #expect(throws: RemoteFilesError.self) { try await t.upload(Data(), to: p("a\nb")) }
    }

    @Test func escaping() {
        #expect(SFTPTransport.escape("/a b/c\"d\\e*f") == "/a\\ b/c\\\"d\\\\e\\*f")
        #expect(SFTPTransport.escape("/ñandú/x-y_z.txt") == "/ñandú/x-y_z.txt")
    }
}
