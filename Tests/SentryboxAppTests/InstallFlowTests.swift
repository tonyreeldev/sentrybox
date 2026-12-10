import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

@MainActor @Suite(.serialized) struct InstallFlowTests {
    func model(appInstalled: @escaping () -> Bool) throws -> (AppModel, Server, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inst-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let win = Server(name: "Caja", group: "", host: "10.0.0.9", os: .windows, rdp: RDPAccess(port: 3389))
        let store = ServerStore(fileURL: dir.appendingPathComponent("s.json"))
        try store.save([win])
        let m = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()),
                         windowsAppURL: { appInstalled() ? URL(fileURLWithPath: "/Applications/Windows App.app") : nil })
        return (m, win, { try? FileManager.default.removeItem(at: dir) })
    }

    @Test func missingAppAsksAndRemembersServer() throws {
        let (m, win, done) = try model { false }; defer { done() }
        m.openRDP(win)
        #expect(m.installPrompt?.appName == "Windows App")
        #expect(m.installPrompt?.thenOpenRDP == win.id)
    }

    @Test func opensRDPWhenInstallFinishes() async throws {
        var installed = false
        var opened: [URL] = []
        let (m, win, done) = try model { installed }; defer { done() }
        m.openRDPFile = { file, _ in opened.append(file) }
        m.openRDP(win)
        let prompt = try #require(m.installPrompt)
        m.install(prompt, pollInterval: .milliseconds(20))
        #expect(m.tabs.count == 1)                      // pestaña de terminal con la instalación
        try await Task.sleep(for: .milliseconds(80))
        #expect(opened.isEmpty)
        installed = true
        try await Task.sleep(for: .milliseconds(150))
        #expect(opened.count == 1 && opened[0].pathExtension == "rdp")
        try await Task.sleep(for: .milliseconds(100))
        #expect(opened.count == 1)                      // solo una vez
    }

    @Test func welcomeOnlyTheFirstTime() {
        let d = UserDefaults(suiteName: "welcome-\(UUID())")!
        #expect(AppModel.shouldShowWelcome(d))
        AppModel.markWelcomeShown(d)
        #expect(!AppModel.shouldShowWelcome(d))
    }
}

@Suite struct WelcomeTests {
    @Test func coffeeLink() {
        #expect(WelcomeView.coffeeURL.absoluteString == "https://ko-fi.com/tonyreel")
        #expect(WelcomeView.supportColor != Theme.onSurfaceVariant)   // resaltado, no gris
    }
}
