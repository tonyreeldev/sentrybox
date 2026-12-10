import Foundation
import Testing
@testable import SentryboxCore

/// Solo con SENTRYBOX_LIVE_MONITOR=<id o nombre en servers.json> y una terminal abierta a ese servidor en la app
/// (usa su conexión maestra). Solo lectura.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_MONITOR"] != nil))
struct LiveMonitorTests {
    @Test func liveReadOnly() async throws {
        let wanted = ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_MONITOR"] ?? ""
        let server = try #require(try ServerStore(fileURL: ServerStore.defaultURL).load()
            .first { $0.id.uuidString == wanted || $0.name == wanted })
        let s = try await MonitorReader().read(server)
        #expect((0...100).contains(s.cpuPercent) && s.memTotal > 0 && !s.disks.isEmpty)
        print("[live] \(server.name): \(s.system) · CPU \(s.cpuPercent) % · RAM \(Int(s.memPercent)) % · \(s.disks.count) discos · \(s.processes.count) procesos · top=\(!s.processesApproximate)")
    }
}
