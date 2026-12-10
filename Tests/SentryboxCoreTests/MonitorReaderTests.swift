import Foundation
import Testing
@testable import SentryboxCore

@Suite struct MonitorReaderTests {
    func server(_ os: ServerOS = .linux, host: String = "10.0.0.5", port: Int = 22, auth: SSHAuth = .password) -> Server {
        Server(name: "s", group: "", host: host, os: os, ssh: SSHAccess(port: port, user: "u", auth: auth))
    }

    @Test func monitorArgsNeverOpenConnection() throws {
        let dir = URL(fileURLWithPath: "/tmp/sb-test")
        let args = try #require(SSHCommand.monitorArguments(for: server(auth: .key(path: "/k")), controlDir: dir, remoteCommand: "echo hi"))
        #expect(args.contains("ControlMaster=no") && args.contains("BatchMode=yes") && args.contains("ConnectTimeout=5"))
        #expect(args.contains("ControlPath=\(SSHCommand.controlPath(for: server(auth: .key(path: "/k")), controlDir: dir))"))
        #expect(!args.contains("-i") && !args.contains("ControlMaster=auto"))
        #expect(args.contains("ProxyCommand=/usr/bin/false"))
        #expect(!args.joined(separator: " ").contains("ASKPASS"))
        #expect(args.suffix(2) == ["u@10.0.0.5", "echo hi"])
        #expect(SSHCommand.monitorArguments(for: Server(name: "w", group: "", host: "h", os: .windows), remoteCommand: "x") == nil)
    }

    @Test func picksScriptByOS() {
        #expect(MonitorReader.remoteCommand(for: server(.linux)) == LinuxMonitor.script)
        #expect(MonitorReader.remoteCommand(for: server(.windows)) == WindowsMonitor.remoteCommand)
    }

    @Test func noMasterIsNoConnection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sbm-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = ContinuousClock.now
        await #expect(throws: MonitorError.noConnection) {
            try await MonitorReader(controlDir: dir).read(server(host: "127.0.0.1", port: 1))
        }
        #expect(ContinuousClock.now - t0 < .seconds(6))
    }

    @Test func errorMapping() {
        for s in ["Control socket connect(/tmp/x/abc): No such file or directory",
                  "u@h: Permission denied (publickey,password).",
                  "Host key verification failed.",
                  "ssh: connect to host 127.0.0.1 port 1: Connection refused"] {
            #expect(MonitorReader.error(from: s, status: 255) == .noConnection, "\(s)")
        }
        #expect(MonitorReader.error(from: "sh: 1: top: not found\nalgo falló", status: 1) == .failed("algo falló"))
        // Conexión viva pero el servidor no acepta más sesiones: no es «sin conexión», se explica.
        let refused = MonitorReader.error(from: "mux_client_request_session: session request failed: Session open refused by peer\nConnection closed by UNKNOWN port 65535", status: 255)
        #expect(refused == .failed(MonitorReader.sessionRefusedMessage))
    }
}
