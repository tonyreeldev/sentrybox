import Foundation
import Testing
@testable import SentryboxCore

@Suite struct AccessLinesTests {
    @Test func linesShowEachAccessAndWhichSecretCanBeRevealed() {
        let server = Server(name: "s", group: "", host: "10.0.0.1", os: .windows,
                            ssh: SSHAccess(port: 22, user: "admin", auth: .password, proxyJump: "bastion"),
                            vnc: VNCAccess(port: 5900, hasPassword: true),
                            rdp: RDPAccess(port: 3389, user: "ana", width: 1280, height: 800, shareDrives: true))
        #expect(server.accessLines == [
            AccessLine(text: "SSH  admin@10.0.0.1:22  ·  contraseña  ·  vía bastion", secret: .ssh),
            AccessLine(text: "VNC  10.0.0.1:5900  ·  con contraseña", secret: .vnc),
            AccessLine(text: "RDP  ana@10.0.0.1:3389  ·  1280×800  ·  comparte unidades"),
        ])
    }

    @Test func keysAndVNCWithoutPasswordHaveNoEye() {
        let server = Server(name: "s", group: "", host: "h", os: .linux,
                            ssh: SSHAccess(user: "root", auth: .key(path: "/Users/x/.ssh/id_ed25519")),
                            vnc: VNCAccess(hasPassword: false))
        #expect(server.accessLines.map(\.secret) == [nil, nil])
        #expect(server.accessLines[0].text == "SSH  root@h:22  ·  clave id_ed25519")
    }

    @Test func groupNamesAreTrimmedUniqueAndSorted() {
        let servers = ["Oficina", " oficina ", "", "bodega", "Ática", "Oficina"].map {
            Server(name: "s", group: $0, host: "h", os: .linux)
        }
        #expect(ServerGroups.names(servers) == ["Ática", "bodega", "Oficina"])
    }
}
