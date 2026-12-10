import Foundation
import Testing
@testable import SentryboxCore

@Suite struct ReviewFixesTests {
    let dir = URL(fileURLWithPath: "/tmp/sb-x")
    func value(_ args: [String], _ key: String) -> String? {
        args.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    /// %C cambia con -J: la terminal, el monitor y -O check deben usar la MISMA ruta, calculada por SentryBox.
    @Test func controlPathIsSameWithProxyJump() throws {
        let s = Server(name: "b", group: "", host: "10.0.0.9", os: .linux,
                       ssh: SSHAccess(port: 22, user: "u", auth: .agent, proxyJump: "j@bastion"))
        let term = try #require(SSHCommand.options(for: s, askpassPath: "/a", controlDir: dir)).args
        let mon = try #require(SSHCommand.monitorArguments(for: s, controlDir: dir, remoteCommand: "x"))
        let exit = SSHCommand.exitArguments(for: s, controlDir: dir)
        let path = try #require(value(term, "ControlPath"))
        #expect(!path.contains("%"))
        #expect(value(mon, "ControlPath") == path && value(exit, "ControlPath") == path)
        #expect(SSHCommand.controlPathFits(dir))
    }

    @Test func masterDetectsDeadLink() throws {
        let s = Server(name: "b", group: "", host: "h", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
        let args = try #require(SSHCommand.options(for: s, askpassPath: "/a", controlDir: dir)).args
        #expect(value(args, "ServerAliveInterval") == "10" && value(args, "ServerAliveCountMax") == "3")
    }

    /// Un nieto que hereda la salida no debe dejar colgado al lector más allá del plazo.
    @Test func runnerReturnsEvenIfGrandchildHoldsPipe() throws {
        let t0 = ContinuousClock.now
        _ = try ProcessRunner.runSync("/bin/sh", ["-c", "(sleep 20) & sleep 20"], timeout: .seconds(1))
        #expect(ContinuousClock.now - t0 < .seconds(6))
    }

    static let base = """
    cpu=1
    mem_total_kb=100
    mem_available_kb=50

    """

    @Test func dedupesDisksByMount() throws {
        let out = Self.base + "disk=1000\t400\t500\t/\ndisk=1000\t400\t500\t/\n"
        #expect(try LinuxMonitor.parse(out, now: Date()).disks.count == 1)
    }

    /// ext4 reserva ~5 %: el porcentaje y lo libre salen de Available, como df.
    @Test func diskUsesAvailableLikeDf() throws {
        let d = try #require(try LinuxMonitor.parse(Self.base + "disk=1000\t950\t0\t/data\n", now: Date()).disks.first)
        #expect(d.percent == 100 && d.free == 0)
    }

    @Test func scriptSkipsLoopDevicesAndProbesDfOnce() {
        #expect(LinuxMonitor.script.contains(#"$1!~/^\/dev\/loop/"#))
        #expect(!LinuxMonitor.script.contains("|| $T df -kP"))
    }
}

@Suite struct KeychainMessageTests {
    /// En la app salía «Error de SentryboxCore.KeychainError 1», sin la causa: debe decir el motivo y el código.
    @Test func keychainErrorIsReadable() {
        let e: Error = KeychainError(status: -25244)
        #expect(e.localizedDescription.contains("-25244"))
        #expect(e.localizedDescription.hasPrefix("Llavero:"))
        #expect(!e.localizedDescription.contains("SentryboxCore"))
    }
}
