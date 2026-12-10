import Foundation
import Testing
@testable import SentryboxCore

@Suite struct ServerStatusTests {
    @Test func statusFromHealth() {
        #expect(ServerStatus(health: nil, sessionOpen: false) == .checking)
        #expect(ServerStatus(health: ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 12), sessionOpen: false)
                == .online(latencyMs: 12))
        #expect(ServerStatus(health: ServerHealth(reachable: false, sshPortOpen: false), sessionOpen: false) == .offline)
        // Una sesión SSH abierta cuenta como en línea aunque la última prueba fallara.
        #expect(ServerStatus(health: ServerHealth(reachable: false, sshPortOpen: false), sessionOpen: true) == .online(latencyMs: nil))
    }

    @Test func labels() {
        #expect(ServerStatus.checking.label == "Comprobando…")
        #expect(ServerStatus.online(latencyMs: 12).label == "En línea · 12 ms")
        #expect(ServerStatus.online(latencyMs: nil).label == "En línea")
        #expect(ServerStatus.offline.label == "Sin respuesta")
        #expect(ServerStatus.online(latencyMs: 3).isOnline && !ServerStatus.offline.isOnline && !ServerStatus.checking.isOnline)
    }

    @Test func healthCheckMeasuresLatencyOnlyWhenReachable() async {
        let server = Server(name: "x", group: "", host: "h", os: .linux, ssh: SSHAccess(user: "u", auth: .agent))
        let up = await HealthCheck.check(server, probe: { _, _ in try? await Task.sleep(for: .milliseconds(20)); return true })
        #expect(up.reachable && (up.latencyMs ?? 0) >= 15)
        let down = await HealthCheck.check(server, probe: { _, _ in false })
        #expect(!down.reachable && down.latencyMs == nil)
    }
}
