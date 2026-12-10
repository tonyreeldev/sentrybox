import Testing
@testable import SentryboxCore

@Suite struct FileKindTests {
    @Test func classifies() {
        let cases: [(String, Bool, FileKind)] = [
            (".env", false, .config), (".env.production", false, .config), ("docker-compose.prod.yml", false, .config),
            ("Dockerfile", false, .config), ("nginx.conf", false, .config), ("deploy.sh", false, .code),
            ("data.JSON", false, .data), ("README", false, .document), ("app.log", false, .document),
            ("backup.tar.gz", false, .archive), ("logo.svg", false, .image), (".env.bak", false, .backup),
            ("docker-compose.yml.bak.3", false, .backup), ("data", true, .folder), ("sin_extension", false, .other),
        ]
        for (name, dir, kind) in cases { #expect(FileKind.of(name: name, isDirectory: dir) == kind, "\(name)") }
    }

    @Test func languages() {
        #expect(SyntaxLanguage.detect(fileName: "docker-compose.yml") == .yaml)
        #expect(SyntaxLanguage.detect(fileName: ".env") == .dotenv)
        #expect(SyntaxLanguage.detect(fileName: ".env.local") == .dotenv)
        #expect(SyntaxLanguage.detect(fileName: "Dockerfile") == .dockerfile)
        #expect(SyntaxLanguage.detect(fileName: "nginx.conf") == .ini)
        #expect(SyntaxLanguage.detect(fileName: "app.ts") == .javascript)
        #expect(SyntaxLanguage.detect(fileName: "index.html") == .xml)
        #expect(SyntaxLanguage.detect(fileName: "run.ps1") == .powershell)
        #expect(SyntaxLanguage.detect(fileName: "notas") == .plain)
        #expect(SyntaxLanguage.detect(fileName: "x.yml.bak") == .plain)
    }
}
