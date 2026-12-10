import AppKit
import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite(.serialized) struct MenuBarTests {
    @Test func hidesDockWithWatched() {
        #expect(AppLifecycle.policyAfterLastWindowClosed(hasWatched: true) == .accessory)
    }

    /// Al mostrarse la ventana (reabrir desde el Finder, Spotlight…) siempre vuelve el Dock y el menú.
    @Test func windowShownRestoresDock() {
        #expect(AppLifecycle.policyWhenWindowShown == .regular)
    }

    @Test func keepsDockWithoutWatched() {
        #expect(AppLifecycle.policyAfterLastWindowClosed(hasWatched: false) == .regular)
        #expect(AppLifecycle.shouldTerminateAfterLastWindowClosed == false)
    }

    @Test func loginLaunchWithoutWatchedShowsWindow() {
        #expect(AppLifecycle.showsWindowOnLaunch(launchedAtLogin: true, hasWatched: false))
    }

    @Test func loginLaunchWithWatchedHidesWindow() {
        #expect(!AppLifecycle.showsWindowOnLaunch(launchedAtLogin: true, hasWatched: true))
        #expect(AppLifecycle.showsWindowOnLaunch(launchedAtLogin: false, hasWatched: true))
    }

    @Test func iconLevels() {
        #expect(MenuBarIcon.symbol(worst: nil).color == nil)
        #expect(MenuBarIcon.symbol(worst: .normal).color == nil)
        #expect(MenuBarIcon.symbol(worst: .warning).color == Theme.warning)
        #expect(MenuBarIcon.symbol(worst: .critical).color == Theme.error)
        let names = Set([nil, MetricLevel.warning, .critical].map { MenuBarIcon.symbol(worst: $0).name })
        #expect(names.count == 3)
    }

    @Test func menuLevelAndHasWatched() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AppModel(store: ServerStore(fileURL: dir.appendingPathComponent("servers.json")),
                             secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(),
                             notifier: FakeNotifier())
        #expect(!model.hasWatched && model.menuLevel == nil)
        let s = Server(name: "w", group: "", host: "192.0.2.1", os: .linux,
                       ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
        try model.saveServer(s, sshPassword: nil, vncPassword: nil)
        #expect(model.hasWatched && model.watchedServers.map(\.id) == [s.id])
        #expect(model.menuLevel == nil)
    }
}
