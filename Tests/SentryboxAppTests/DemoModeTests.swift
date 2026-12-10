import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite(.serialized) struct DemoModeTests {
    @Test func demoUsesTempStore() throws {
        let model = AppModel.demo()
        #expect(model.store.fileURL != ServerStore.defaultURL)
        #expect(model.store.fileURL.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        #expect(model.servers.count == 8 && Set(model.servers.map(\.group)) == ["Producción", "Pruebas", "Oficina"])
        #expect(model.servers.contains { $0.vnc != nil } && model.servers.contains { $0.rdp != nil })
        #expect(model.servers.contains { $0.os == .windows && $0.ssh != nil })
        #expect(model.hasWatched && model.isDemo)
    }

    /// Solo direcciones reservadas para documentación: «Conectar» en la demo no llega a ninguna máquina real.
    @Test func demoUsesOnlyDocumentationAddresses() {
        #expect(AppModel.demo().servers.allSatisfy { $0.host.hasPrefix("192.0.2.") || $0.host.hasPrefix("198.51.100.") })
    }

    @Test func demoNeverTouchesKeychain() {
        let model = AppModel.demo()
        #expect(model.secrets.store is DemoSecretStore)
    }

    @Test func demoHasHistoryAlertsAndHealth() {
        let model = AppModel.demo()
        let ssh = model.servers.filter { $0.ssh != nil }
        #expect(ssh.allSatisfy { (model.monitor.history[$0.id]?.samples.count ?? 0) >= 20 })
        #expect(model.alerts.active.values.contains { $0[.disk] != nil })
        #expect(model.menuLevel == .critical)
        #expect(model.health.count == 8 && model.health.values.filter { !$0.reachable }.count == 1)
    }

    @Test func demoReaderProducesSamples() async throws {
        let r = DemoReader()
        let linux = Server(name: "web-01", group: "", host: "192.0.2.10", os: .linux,
                           ssh: SSHAccess(port: 22, user: "deploy", auth: .agent))
        let a = try await r.read(linux), b = try await r.read(linux)
        #expect((0...100).contains(a.cpuPercent) && a.memTotal > 0 && !a.disks.isEmpty && a.processes.count >= 5)
        #expect(a.system.contains("Ubuntu") && a != b)
    }
}
