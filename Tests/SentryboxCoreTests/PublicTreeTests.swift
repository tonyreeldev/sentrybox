import Foundation
import Testing

@Suite struct PublicTreeTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Patrones privados de prueba (nunca los reales): una red interna inventada.
    static func patternsFile() throws -> URL {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("patterns-\(UUID())")
        try ["172.31.", "cs:Secreto"].joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
        return f
    }

    func run(_ dir: URL, script: String = "check-public.sh", args: [String] = [], patterns: URL? = nil) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.root.appendingPathComponent("scripts/\(script)").path, dir.path] + args
        if let patterns {
            p.environment = ProcessInfo.processInfo.environment.merging(["SENTRYBOX_PRIVATE_PATTERNS": patterns.path]) { $1 }
        }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Con los patrones reales de esta Mac (si existen) el árbol publicable está limpio.
    @Test func publicTreeIsClean() throws {
        let real = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/sentrybox/private-patterns")
        let (status, output) = try run(Self.root, patterns: FileManager.default.fileExists(atPath: real.path) ? real : try Self.patternsFile())
        #expect(status == 0, Comment(rawValue: output))
    }

    @Test func missingPatternsFileFails() throws {
        let (status, output) = try run(Self.root, patterns: URL(fileURLWithPath: "/nonexistent/patterns"))
        #expect(status == 2 && output.contains("patrones"))
    }

    /// El propio script también se revisa: no puede llevar los datos que busca.
    @Test func scansItself() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-public-\(UUID())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "echo 172.31.4.4".write(to: dir.appendingPathComponent("scripts/check-public.sh"), atomically: true, encoding: .utf8)
        let (status, _) = try run(dir, patterns: try Self.patternsFile())
        #expect(status == 1)
    }

    @Test func caseSensitivePatterns() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-public-\(UUID())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "// un secreto en minúscula es texto normal".write(to: dir.appendingPathComponent("Sources/a.swift"), atomically: true, encoding: .utf8)
        #expect(try run(dir, patterns: try Self.patternsFile()).0 == 0)
        try "let user = \"Secreto\"".write(to: dir.appendingPathComponent("Sources/a.swift"), atomically: true, encoding: .utf8)
        #expect(try run(dir, patterns: try Self.patternsFile()).0 == 1)
    }

    /// publish-tree no vacía una carpeta que no fue preparada como clon público.
    @Test func publishRefusesUnmarkedDestination() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-other-\(UUID())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "importante".write(to: dir.appendingPathComponent("notas.txt"), atomically: true, encoding: .utf8)
        let (status, _) = try run(dir, script: "publish-tree.sh", patterns: try Self.patternsFile())
        #expect(status != 0 && FileManager.default.fileExists(atPath: dir.appendingPathComponent("notas.txt").path))
    }

    @Test func detectsPrivateData() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-public-\(UUID())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "let host = \"172.31.0.5\"".write(to: dir.appendingPathComponent("Sources/a.swift"), atomically: true, encoding: .utf8)
        let (status, output) = try run(dir, patterns: try Self.patternsFile())
        #expect(status == 1 && output.contains("Sources/a.swift:1"))
    }
}
