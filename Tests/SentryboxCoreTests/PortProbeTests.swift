import Foundation
import Network
import Testing
@testable import SentryboxCore

actor PortLog {
    var ports: [Int] = []
    func add(_ p: Int) { ports.append(p) }
}

@Suite struct PortProbeTests {
    private func startListener() async throws -> NWListener {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()); $0.cancel() }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            nonisolated(unsafe) var resumed = false
            listener.stateUpdateHandler = { state in
                if case .ready = state, !resumed { resumed = true; cont.resume() }
            }
            listener.start(queue: .global())
        }
        return listener
    }

    @Test func openAndClosedPort() async throws {
        let listener = try await startListener()
        let port = Int(listener.port!.rawValue)
        #expect(await PortProbe.isOpen(host: "127.0.0.1", port: port))
        listener.cancel()
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        #expect(await PortProbe.isOpen(host: "127.0.0.1", port: port) == false)
        #expect(ContinuousClock.now - start < .seconds(4))
    }

    @Test func windowsVNCWithSSHPortOpen() async {
        let s = Server(name: "w", group: "", host: "h", os: .windows, vnc: VNCAccess(hasPassword: false))
        let health = await HealthCheck.check(s) { _, port in port == 5900 || port == 22 }
        #expect(health.reachable && health.sshPortOpen)
    }

    @Test func allClosed() async {
        let s = Server(name: "w", group: "", host: "h", os: .windows, vnc: VNCAccess(hasPassword: false))
        let health = await HealthCheck.check(s) { _, _ in false }
        #expect(!health.reachable && !health.sshPortOpen)
    }

    @Test func sshServerDoesNotProbe22() async {
        let s = Server(name: "l", group: "", host: "h", os: .linux,
                       ssh: SSHAccess(port: 2222, user: "u", auth: .agent))
        let log = PortLog()
        let health = await HealthCheck.check(s) { _, port in await log.add(port); return true }
        #expect(health.reachable && health.sshPortOpen)
        #expect(await log.ports == [2222])
    }
}
