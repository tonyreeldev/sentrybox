import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SSHFileImportTests {
    let tabby = """
    version: 8
    profiles:
      - id: ssh:custom:app-prod:deployer
        name: App Prod (deployer)
        type: ssh
        options:
          host: 192.0.2.5
          user: deployer
          port: 22
          privateKeys:
            - >-
              /keys/deployer_openssh
          keepaliveInterval: 5000
          algorithms:
            hmac:
              - hmac-sha1
      - id: serial:x
        name: Puerto serie
        type: serial
        options:
          port: /dev/tty.usb
      - name: Web
        type: ssh
        options:
          host: web.example.com
          port: 2222
    """

    let note = """
    # Sesión SSH creada en Tabby
    ## Perfil creado
    - **Nombre:** App Prod (deployer)
    - **Host:** 192.0.2.5 *(corregido; `app-prod` no resolvía en DNS local)*
    - **Puerto:** 22
    - **Usuario:** deployer
    - **Llave privada:** `/keys/deployer_openssh`
    """

    @Test func tabbyProfilesOnlySSH() {
        #expect(SSHFileImport.tabbyProfiles(tabby) == [
            ImportedHost(alias: "App Prod (deployer)", hostName: "192.0.2.5", user: "deployer", port: 22,
                         identityFile: "/keys/deployer_openssh", proxyJump: nil),
            ImportedHost(alias: "Web", hostName: "web.example.com", user: nil, port: 2222, identityFile: nil, proxyJump: nil),
        ])
    }

    @Test func tabbyFileURLKeys() {
        let yaml = "profiles:\n  - name: A\n    type: ssh\n    options:\n      host: 1.2.3.4\n      privateKeys:\n        - file:///keys/a\n"
        #expect(SSHFileImport.tabbyProfiles(yaml).first?.identityFile == "/keys/a")
    }

    @Test func labeledNoteGivesHostUserPortAndKey() {
        #expect(SSHFileImport.labeledText(note) == [
            ImportedHost(alias: "App Prod (deployer)", hostName: "192.0.2.5", user: "deployer", port: 22,
                         identityFile: "/keys/deployer_openssh", proxyJump: nil),
        ])
    }

    @Test func plainTextFallsBackToFirstIP() {
        #expect(SSHFileImport.labeledText("conéctate con ssh root@10.0.0.9 -p 2200")
                == [ImportedHost(alias: "10.0.0.9", hostName: "10.0.0.9", user: "root", port: 2200, identityFile: nil, proxyJump: nil)])
        #expect(SSHFileImport.labeledText("el servidor nuevo es 192.168.1.20")
                .map(\.hostName) == ["192.168.1.20"])
        #expect(SSHFileImport.labeledText("nada útil aquí").isEmpty)
    }

    @Test func commentSplitsUserAndHost() {
        #expect(SSHFileImport.parseComment("deployer@app-prod") == ("deployer", "app-prod"))
        #expect(SSHFileImport.parseComment("laptop-casa") == (nil, nil))
        #expect(SSHFileImport.parseComment("") == (nil, nil))
    }

    @Test func kindDetection() {
        #expect(SSHFileImport.kind(of: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc") == .privateKey)
        #expect(SSHFileImport.kind(of: "ssh-ed25519 AAAA x@y") == .publicKey)
        #expect(SSHFileImport.kind(of: "PuTTY-User-Key-File-3: ssh-ed25519\nComment: a@b") == .puttyKey)
        #expect(SSHFileImport.kind(of: tabby) == .tabby)
        #expect(SSHFileImport.kind(of: "Host app\n  HostName 192.0.2.5") == .sshConfig)
        #expect(SSHFileImport.kind(of: note) == .text)
    }

    // Clave sin frase de paso: el comentario da usuario y nombre; el perfil de Tabby que usa esa clave da la IP.
    @Test func keyFileUsesProfileThatReferencesIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = dir.appendingPathComponent("deployer_openssh")
        _ = try ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "deployer@app-prod", "-f", key.path])
        try FileManager.default.removeItem(at: dir.appendingPathComponent("deployer_openssh.pub"))  // forzar leer el comentario de la privada
        let tabbyFile = dir.appendingPathComponent("config.yaml")
        try tabby.replacingOccurrences(of: "/keys/deployer_openssh", with: key.path).write(to: tabbyFile, atomically: true, encoding: .utf8)
        let sources = ProfileSources(sshConfig: dir.appendingPathComponent("no-config"), tabby: tabbyFile)

        let hosts = SSHFileImport.load(url: key, sources: sources)
        #expect(hosts == [ImportedHost(alias: "App Prod (deployer)", hostName: "192.0.2.5", user: "deployer", port: 22,
                                       identityFile: SSHKeyFile.abbreviate(key), proxyJump: nil)])

        // Sin perfil que la use: queda lo que dice el comentario.
        let bare = SSHFileImport.load(url: key, sources: ProfileSources(sshConfig: tabbyFile.appendingPathExtension("x"),
                                                                       tabby: tabbyFile.appendingPathExtension("x")))
        #expect(bare == [ImportedHost(alias: "app-prod", hostName: "app-prod", user: "deployer", port: 22,
                                      identityFile: SSHKeyFile.abbreviate(key), proxyJump: nil)])

        // Elegir la .pub equivale a elegir la privada.
        _ = try ProcessRunner.runSync("/bin/sh", ["-c", "/usr/bin/ssh-keygen -y -f '\(key.path)' > '\(key.path).pub'"])
        #expect(SSHFileImport.load(url: URL(fileURLWithPath: key.path + ".pub"), sources: sources) == hosts)
    }

    // La .ppk solo dice "deployer@app-prod": se completa con el perfil del mismo usuario cuyo nombre coincide.
    @Test func puttyCommentMatchesProfileByUserAndName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ppk = dir.appendingPathComponent("deployer.ppk")
        try "PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none\nComment: deployer@app-prod\n".write(to: ppk, atomically: true, encoding: .utf8)
        let tabbyFile = dir.appendingPathComponent("config.yaml")
        try tabby.write(to: tabbyFile, atomically: true, encoding: .utf8)
        let sources = ProfileSources(sshConfig: dir.appendingPathComponent("no"), tabby: tabbyFile)
        #expect(SSHFileImport.load(url: ppk, sources: sources).map(\.hostName) == ["192.0.2.5"])
    }
}
