import Foundation
import Testing
@testable import SentryboxCore

/// Solo con SENTRYBOX_LIVE_SFTP=<id o nombre del servidor en servers.json>. Solo lectura: lista la carpeta de inicio.
/// Con autenticación por clave (no hay askpass en las pruebas: si pidiera contraseña, falla).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_SFTP"] != nil))
struct LiveSFTPTests {
    @Test func liveListHomeReadOnly() async throws {
        let wanted = ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_SFTP"] ?? ""
        let servers = try ServerStore(fileURL: ServerStore.defaultURL).load()
        let server = try #require(servers.first { $0.id.uuidString == wanted || $0.name == wanted })
        try SSHCommand.prepareControlDir()
        let launch = try #require(SFTPCommand.launch(for: server, askpassPath: "/usr/bin/false"))
        let t = SFTPTransport(launch: launch)
        let home = try await t.home()
        #expect(!home.isEmpty)
        let entries = try await t.list(home)
        print("[live] \(server.name): \(home) · \(entries.count) elementos")
    }
}
