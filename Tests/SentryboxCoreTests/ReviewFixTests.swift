import Foundation
import Testing
@testable import SentryboxCore

/// Hallazgos de la revisión final de la etapa 2.
@Suite struct ReviewFixTests {
    let fm = FileManager.default
    func tmp() throws -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("fix-\(UUID().uuidString)")
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    func mode(_ p: String) throws -> Int? { try fm.attributesOfItem(atPath: p)[.posixPermissions] as? Int }

    /// 1. Un .env que es enlace simbólico no deja un .bak 0777.
    @Test func symlinkedFileBackupIsNotWorldReadable() async throws {
        let base = try tmp(); defer { try? fm.removeItem(at: base) }
        let target = base.appendingPathComponent("shared.env")
        try Data("S=1\n".utf8).write(to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let link = base.appendingPathComponent(".env")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "shared.env")
        let t = SFTPTransport(launch: SFTPCommand.local(), tempRoot: base.appendingPathComponent("cache"))
        _ = try await RemoteSave.save(Data("S=2\n".utf8), to: link.path, original: Data("S=1\n".utf8), files: t)
        #expect(try mode(link.path + ".bak") == 0o600)
    }

    /// 2. Lo que se sube nace cerrado (0600); un archivo existente conserva su modo.
    @Test func uploadedFilesStartPrivate() async throws {
        let base = try tmp(); defer { try? fm.removeItem(at: base) }
        let t = SFTPTransport(launch: SFTPCommand.local(), tempRoot: base.appendingPathComponent("cache"))
        let p = base.appendingPathComponent("nuevo.bak").path
        try await t.upload(Data("x".utf8), to: p)
        #expect(try mode(p) == 0o600)
        let pub = base.appendingPathComponent("pub.yml")
        try Data("a".utf8).write(to: pub)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: pub.path)
        try await t.upload(Data("b".utf8), to: pub.path)
        #expect(try mode(pub.path) == 0o644)
    }

    /// 3. Ningún carácter de control (tampoco CR+LF, que Swift trata como un solo carácter) pasa al lote.
    @Test func controlCharactersAreRejected() throws {
        for bad in ["x\r\nbye", "x\nbye", "x\rbye", "x\u{0}y", "x\u{7F}", "x\ty"] {
            #expect(throws: RemoteFilesError.self) { try SFTPTransport.checked("/p/" + bad) }
        }
        #expect(try SFTPTransport.checked("/p/año ñ.txt") == "/p/año\\ ñ.txt")
    }

    @Test func listingWithCarriageReturnNameKeepsOtherEntries() {
        let out = "-rw-r--r--    1 u  g  5 Dec  1 10:00 raro\r\n-rw-r--r--    1 u  g  5 Dec  1 10:00 b.txt\n"
        let names = SFTPListing.parse(out, now: Date()).map(\.name)
        #expect(names.contains("b.txt"))
        #expect(names.count == 2)
    }

    /// 4. Un fallo de autenticación (la maestra venció y sftp -b no puede pedir contraseña) es conexión perdida.
    @Test func authFailureIsConnectionLost() {
        #expect(SFTPTransport.error(from: "deployer@192.0.2.5: Permission denied (publickey,password).\r\nConnection closed",
                                    subject: "x") == .connectionLost)
        #expect(SFTPTransport.error(from: "remote open(\"/root/x\"): Permission denied", subject: "x") == .permissionDenied("x"))
    }

    /// 7. Contar líneas cambiadas en archivos grandes no hace un LCS enorme.
    @Test func changedLinesStaysFastOnLargeEdits() {
        let old = (0..<5000).map { "l\($0)" }
        var new = old
        new[0] = "cambio"; new[4999] = "otro"
        let t0 = ContinuousClock.now
        for _ in 0..<5 {
            #expect(LineDiff.changedLines(old.joined(separator: "\n"), new.joined(separator: "\n")) == 2)
        }
        #expect(ContinuousClock.now - t0 < .milliseconds(500))
    }
}
