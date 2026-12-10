import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SFTPCommandTests {
    let cm = URL(fileURLWithPath: "/tmp/sentrybox-501")
    let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    func server(_ auth: SSHAuth, port: Int = 22, jump: String? = nil) -> Server {
        Server(id: id, name: "app", group: "", host: "192.0.2.5", os: .linux,
               ssh: SSHAccess(port: port, user: "deployer", auth: auth, proxyJump: jump))
    }

    @Test func sftpUsesSameOptionsAsSSH() {
        let l = SFTPCommand.launch(for: server(.key(path: "/k"), port: 2222), askpassPath: "/a", controlDir: cm)!
        #expect(l.executable == "/usr/bin/sftp")
        #expect(l.arguments.contains("-P") && l.arguments[l.arguments.firstIndex(of: "-P")! + 1] == "2222")
        #expect(!l.arguments.contains("-p"))
        #expect(l.arguments.suffix(3) == ["-b", "-", "deployer@192.0.2.5"])
        #expect(l.arguments.contains("IdentitiesOnly=yes") && l.arguments.contains("StrictHostKeyChecking=yes"))
        #expect(l.arguments.contains("ControlPath=\(SSHCommand.controlPath(for: server(.agent, port: 2222), controlDir: cm))"))
    }

    @Test func sftpPasswordUsesAskpassNotArguments() {
        let l = SFTPCommand.launch(for: server(.password), askpassPath: "/a", controlDir: cm)!
        #expect(l.environment["SSH_ASKPASS"] == "/a")
        #expect(l.environment["SSH_ASKPASS_REQUIRE"] == "force")
        #expect(l.environment["SENTRYBOX_SECRET"] == Keychain.account(id, .ssh))
        #expect(!l.arguments.joined(separator: " ").lowercased().contains("password"))
    }

    @Test func sftpWithJumpHost() {
        let l = SFTPCommand.launch(for: server(.agent, jump: "bastion"), askpassPath: "/a", controlDir: cm)!
        let j = l.arguments.firstIndex(of: "-J")!
        #expect(l.arguments[j + 1] == "bastion")
        #expect(j < l.arguments.firstIndex(of: "deployer@192.0.2.5")!)
    }

    @Test func masterKeepsConnectionOpen() {
        let m = SSHCommand.masterArguments(for: server(.key(path: "/k")), askpassPath: "/a", controlDir: cm)!
        #expect(m.executable == "/usr/bin/ssh")
        #expect(m.arguments.contains("-M") && m.arguments.contains("-N") && m.arguments.contains("-f"))
        #expect(m.arguments.contains("ControlPersist=yes") && !m.arguments.contains("ControlPersist=60"))
        #expect(m.arguments.last == "deployer@192.0.2.5")
    }

    @Test func exitAndCheckShareControlPath() {
        let e = SSHCommand.exitArguments(for: server(.key(path: "/k")), controlDir: cm)
        #expect(e.suffix(3) == ["-O", "exit", "deployer@192.0.2.5"])
        #expect(e.contains("ControlPath=\(SSHCommand.controlPath(for: server(.agent), controlDir: cm))"))
        #expect(SSHCommand.exitArguments(for: server(.key(path: "/k")), controlDir: cm, command: "check").contains("check"))
    }

    @Test func localLaunchForTests() {
        let l = SFTPCommand.local()
        #expect(l.arguments == ["-D", "/usr/libexec/sftp-server", "-b", "-"])
    }
}
