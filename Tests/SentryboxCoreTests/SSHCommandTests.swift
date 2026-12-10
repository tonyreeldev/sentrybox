import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SSHCommandTests {
    let cm = URL(fileURLWithPath: "/Users/usuario/Library/Caches/Sentrybox/cm")
    let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    func server(_ auth: SSHAuth, port: Int = 22, jump: String? = nil, host: String = "192.0.2.5") -> Server {
        Server(id: id, name: "app", group: "", host: host, os: .linux,
               ssh: SSHAccess(port: port, user: "root", auth: auth, proxyJump: jump))
    }

    var common: [String] { common(port: 22) }
    func common(port: Int) -> [String] {
        ["-o", "ControlMaster=auto",
         "-o", "ControlPath=\(SSHCommand.controlPath(for: server(.agent, port: port), controlDir: cm))",
         "-o", "ControlPersist=60",
         "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3",
         "-o", "StrictHostKeyChecking=yes"]
    }

    @Test func passwordLaunch() throws {
        let launch = try #require(SSHCommand.launch(for: server(.password), askpassPath: "/x/askpass", controlDir: cm))
        #expect(launch.executable == "/usr/bin/ssh")
        #expect(launch.arguments == common + ["-p", "22", "root@192.0.2.5"])
        #expect(launch.environment["SSH_ASKPASS"] == "/x/askpass")
        #expect(launch.environment["SSH_ASKPASS_REQUIRE"] == "force")
        #expect(launch.environment["SENTRYBOX_SECRET"] == "11111111-2222-3333-4444-555555555555-ssh")
        #expect(launch.environment["TERM"] == "xterm-256color")
        #expect(!launch.environment.values.contains("contraseña-secreta"))
    }

    @Test func keyLaunch() throws {
        let launch = try #require(SSHCommand.launch(for: server(.key(path: "~/.ssh/id_ed25519"), port: 2222),
                                                    askpassPath: "/x/askpass", controlDir: cm))
        #expect(launch.arguments == common(port: 2222) + ["-p", "2222", "-i", "~/.ssh/id_ed25519", "-o", "IdentitiesOnly=yes", "root@192.0.2.5"])
        #expect(launch.environment["SSH_ASKPASS"] == nil)
        #expect(launch.environment["SENTRYBOX_SECRET"] == nil)
    }

    @Test func agentWithJump() throws {
        let launch = try #require(SSHCommand.launch(for: server(.agent, jump: "bastion"), askpassPath: "/x", controlDir: cm))
        #expect(launch.arguments == Array(common.dropLast()) + ["StrictHostKeyChecking=ask", "-p", "22", "-J", "bastion", "root@192.0.2.5"])
    }

    @Test func ipv6Destination() throws {
        let launch = try #require(SSHCommand.launch(for: server(.agent, host: "fe80::1"), askpassPath: "/x", controlDir: cm))
        #expect(launch.arguments.last == "root@fe80::1")
    }

    @Test func noSSHGivesNil() {
        let s = Server(name: "w", group: "", host: "h", os: .windows, vnc: VNCAccess(hasPassword: false))
        #expect(SSHCommand.launch(for: s, askpassPath: "/x", controlDir: cm) == nil)
    }

    @Test func controlPathLength() {
        #expect(SSHCommand.controlPathFits(cm))
        #expect(!SSHCommand.controlPathFits(URL(fileURLWithPath: "/" + String(repeating: "a", count: 80))))
    }

    @Test func askpassPolicy() {
        #expect(AskpassPolicy.shouldAnswer(prompt: "root@192.0.2.5's password: "))
        #expect(AskpassPolicy.shouldAnswer(prompt: "Contraseña: "))
        #expect(AskpassPolicy.shouldAnswer(prompt: "Password:"))
        #expect(!AskpassPolicy.shouldAnswer(prompt: "Are you sure you want to continue connecting (yes/no/[fingerprint])? "))
        #expect(!AskpassPolicy.shouldAnswer(prompt: "Enter passphrase for key '/x': "))
        #expect(!AskpassPolicy.shouldAnswer(prompt: "root@jump's password: then other"))
    }
}
