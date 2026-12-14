import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

/// Botón de la fila: ver el monitor sin abrir terminal (conexión de fondo, lectura cada 5 s).
@MainActor @Suite(.serialized) struct QuickMonitorTests {
    let a = Server(name: "a", group: "", host: "10.0.0.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 3_000_000 + s) }

    @Test func peekOpensMasterAndReadsEvery5s() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        var ensured = 0
        m.ensureMaster = { _ in ensured += 1 }
        m.setPeek(a.id, true)
        for s in [0.0, 2, 5.1] { await m.tick(servers: [a], live: [], now: t(s)); await m.drain() }
        let reads = await r.count(a.id)
        #expect(reads == 2 && ensured == 2 && m.state[a.id] == .live)
    }

    @Test func peekOffClosesMasterAndGoesOffline() async {
        let m = MonitorCenter(reader: FakeReader())
        var closed: [UUID] = []
        m.closeMaster = { closed.append($0.id) }
        m.setPeek(a.id, true)
        await m.tick(servers: [a], live: [], now: t(0)); await m.drain()
        m.setPeek(a.id, false)
        await m.tick(servers: [a], live: [], now: t(1)); await m.drain()
        #expect(closed == [a.id] && m.state[a.id] == .offline && !m.peeking.contains(a.id))
    }

    @Test func peekOffOnWatchedServerKeepsMasterAndSlowsDown() async {
        var w = a; w.watch = true
        let r = FakeReader(), m = MonitorCenter(reader: r)
        var closed: [UUID] = []
        m.closeMaster = { closed.append($0.id) }
        m.setPeek(w.id, true)
        await m.tick(servers: [w], live: [], now: t(0)); await m.drain()
        m.setPeek(w.id, false)
        for s in [5.1, 30] { await m.tick(servers: [w], live: [], now: t(s)); await m.drain() }
        let reads = await r.count(w.id)
        #expect(closed.isEmpty && reads == 1)
    }

    @Test func failedPeekTurnsItselfOff() async {
        let m = MonitorCenter(reader: FakeReader())
        m.ensureMaster = { _ in throw MonitorError.noConnection }
        m.setPeek(a.id, true)
        await m.tick(servers: [a], live: [], now: t(0)); await m.drain()
        #expect(m.state[a.id] == .offline && !m.peeking.contains(a.id))
    }

    @Test func deletedServerDropsPeek() async {
        let m = MonitorCenter(reader: FakeReader())
        m.setPeek(a.id, true)
        await m.tick(servers: [], live: [], now: t(0)); await m.drain()
        #expect(!m.peeking.contains(a.id))
    }

    @Test func stopClearsPeeks() async {
        let m = MonitorCenter(reader: FakeReader())
        var closed: [UUID] = []
        m.closeMaster = { closed.append($0.id) }
        m.setPeek(a.id, true)
        await m.tick(servers: [a], live: [], now: t(0)); await m.drain()
        m.stop()
        #expect(closed == [a.id] && m.peeking.isEmpty)
    }

    @Test func buttonVisibility() {
        #expect(!QuickMonitorButton.isVisible(peeking: false, live: false, rowHovered: false))
        #expect(QuickMonitorButton.isVisible(peeking: false, live: false, rowHovered: true))
        #expect(QuickMonitorButton.isVisible(peeking: true, live: false, rowHovered: false))
        #expect(!QuickMonitorButton.isVisible(peeking: true, live: true, rowHovered: true))
    }

    // MARK: AppModel

    func model(hostKey: HostKeyStatus) throws -> (AppModel, FakeConnector, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([a])
        let fake = FakeConnector()
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: fake,
                             monitorReader: FakeReader(), hostKeyCheck: { _, _ in hostKey })
        return (model, fake, { try? FileManager.default.removeItem(at: dir) })
    }

    @Test func toggleWithKnownKeyPeeksWithoutTab() async throws {
        let (model, _, cleanup) = try model(hostKey: .known); defer { cleanup() }
        await model.toggleQuickMonitor(a)
        #expect(model.monitor.peeking == [a.id] && model.tabs.isEmpty)
        await model.toggleQuickMonitor(a)
        #expect(model.monitor.peeking.isEmpty)
    }

    @Test func toggleWithUnknownKeyAsksAndThenPeeks() async throws {
        let (model, _, cleanup) = try model(hostKey: .unknown(type: "ed25519", fingerprint: "SHA256:x", keyLine: ""))
        defer { cleanup() }
        await model.toggleQuickMonitor(a)
        #expect(model.hostKeyPrompt?.then == .monitor && model.monitor.peeking.isEmpty)
    }

    @Test func toggleUnreachableShowsAlert() async throws {
        let (model, _, cleanup) = try model(hostKey: .unreachable); defer { cleanup() }
        await model.toggleQuickMonitor(a)
        #expect(model.alertMessage != nil && model.monitor.peeking.isEmpty)
    }

    @Test func closingFilesTabKeepsPeekMaster() async throws {
        let (model, fake, cleanup) = try model(hostKey: .known); defer { cleanup() }
        await model.toggleQuickMonitor(a)
        let tab = TerminalTabItem(id: UUID(), kind: .files(serverID: a.id), title: "a")
        model.tabs.append(tab)
        model.closeTab(tab.id)
        #expect(fake.closed.isEmpty)
    }
}
