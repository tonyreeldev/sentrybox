import Foundation
import Testing
@testable import SentryboxCore

@Suite struct ConnectionTestTests {
    @Test func probeDescriptions() {
        #expect(ConnectionTest.describe(.open, port: 22, service: "SSH") == .init(.ok, "SSH: el puerto 22 responde."))
        #expect(ConnectionTest.describe(.refused, port: 22, service: "SSH")
                == .init(.failure, "SSH: nada escucha en el puerto 22 (conexión rechazada)."))
        #expect(ConnectionTest.describe(.timeout, port: 5900, service: "VNC")
                == .init(.failure, "VNC: sin respuesta en el puerto 5900 (firewall, equipo apagado o IP equivocada)."))
        #expect(ConnectionTest.describe(.unreachable("Network is unreachable"), port: 3389, service: "RDP")
                == .init(.failure, "RDP: no hay ruta al servidor (Network is unreachable)."))
    }

    @Test func bannerChecks() {
        #expect(ConnectionTest.describeBanner(Data("SSH-2.0-OpenSSH_9.6p1 Ubuntu\r\n".utf8), expect: .ssh)
                == .init(.ok, "Es un servidor SSH (OpenSSH_9.6p1 Ubuntu)."))
        #expect(ConnectionTest.describeBanner(Data("HTTP/1.1 400 Bad Request".utf8), expect: .ssh)
                == .init(.failure, "En ese puerto responde algo que no es SSH."))
        #expect(ConnectionTest.describeBanner(Data(), expect: .ssh)
                == .init(.failure, "El puerto respondió pero no envió el saludo SSH; puede no ser un servidor SSH."))
        #expect(ConnectionTest.describeBanner(Data("RFB 005.000\n".utf8), expect: .vnc)
                == .init(.ok, "Es un servidor VNC (RealVNC)."))
        #expect(ConnectionTest.describeBanner(Data("RFB 003.008\n".utf8), expect: .vnc)
                == .init(.ok, "Es un servidor VNC (RFB 3.8)."))
        #expect(ConnectionTest.describeBanner(Data("SSH-2.0-x".utf8), expect: .vnc)
                == .init(.failure, "En ese puerto responde algo que no es VNC."))
    }

    @Test func sshErrors() {
        #expect(ConnectionTest.describeSSH(status: 0, stderr: "") == .init(.ok, "Inicio de sesión correcto."))
        #expect(ConnectionTest.describeSSH(status: 255, stderr: "root@192.0.2.5: Permission denied (publickey,password).")
                == .init(.failure, "El servidor rechazó el usuario o la clave (Permission denied)."))
        #expect(ConnectionTest.describeSSH(status: 255, stderr: "Host key verification failed.")
                == .init(.failure, "La clave del servidor no coincide con la guardada."))
        #expect(ConnectionTest.describeSSH(status: 255, stderr: "Received disconnect: Too many authentication failures")
                == .init(.failure, "Demasiados intentos: el agente ofrece muchas claves. Elige una clave concreta."))
        #expect(ConnectionTest.describeSSH(status: 255, stderr: "kex_exchange_identification: read: Connection reset by peer")
                == .init(.failure, "El servidor cortó la conexión al empezar (¿fail2ban o límite de conexiones?)."))
        #expect(ConnectionTest.describeSSH(status: 255, stderr: "algo raro\n")
                == .init(.failure, "ssh falló: algo raro"))
    }

    @Test func nameResolution() async {
        #expect(await ConnectionTest.resolves("localhost"))
        #expect(await ConnectionTest.resolves("10.1.2.3"))
        #expect(!(await ConnectionTest.resolves("no-existe-\(UUID().uuidString.prefix(8)).invalid")))
    }

    @Test func passphraseDetection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain"), locked = dir.appendingPathComponent("locked")
        _ = try ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", plain.path])
        _ = try ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "frase-secreta", "-f", locked.path])
        #expect(!SSHKeyFile.needsPassphrase(plain))
        #expect(SSHKeyFile.needsPassphrase(locked))
    }

    @Test func liveProbeRefusedVsOpen() async throws {
        // Un puerto local cerrado se rechaza al instante (no espera el plazo).
        let start = ContinuousClock.now
        #expect(await PortProbe.probe(host: "127.0.0.1", port: 1) == .refused)
        #expect(ContinuousClock.now - start < .seconds(2))
    }
}

@Suite struct QuickSwitcherTests {
    let servers = [
        Server(name: "app-prod", group: "Oficina", host: "192.0.2.5", os: .linux),
        Server(name: "PROVEEDOR", group: "Clientes", host: "198.51.100.66", os: .windows),
        Server(name: "Servidor 30", group: "", host: "192.0.2.30", os: .windows),
    ]

    @Test func emptyQueryKeepsAll() {
        #expect(QuickSwitcher.rank(servers, query: "").map(\.name) == ["app-prod", "PROVEEDOR", "Servidor 30"])
    }

    @Test func prefixBeatsSubsequenceAndMatchesHostAndGroup() {
        #expect(QuickSwitcher.rank(servers, query: "app").map(\.name) == ["app-prod"])
        #expect(QuickSwitcher.rank(servers, query: "pro").map(\.name).first == "PROVEEDOR")
        #expect(QuickSwitcher.rank(servers, query: "192.0.2.30").map(\.name) == ["Servidor 30"])
        #expect(QuickSwitcher.rank(servers, query: "clientes").map(\.name) == ["PROVEEDOR"])
        #expect(QuickSwitcher.rank(servers, query: "s30").map(\.name) == ["Servidor 30"])   // subsecuencia
        #expect(QuickSwitcher.rank(servers, query: "zzz").isEmpty)
    }
}
