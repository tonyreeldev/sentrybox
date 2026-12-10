import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

/// Puerta que el lector falso espera hasta que la prueba la abre.
actor Gate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() { open = true; waiters.forEach { $0.resume() }; waiters = [] }
}

actor FakeReader: MonitorReading {
    var calls: [UUID] = []
    var oses: [ServerOS] = []
    var errors: [UUID: MonitorError] = [:]
    var gates: [UUID: Gate] = [:]
    func setError(_ e: MonitorError?, for id: UUID) { errors[id] = e }
    func setGate(_ g: Gate, for id: UUID) { gates[id] = g }
    func read(_ server: Server) async throws -> MonitorSample {
        calls.append(server.id)
        oses.append(server.os)
        if let g = gates[server.id] { await g.wait() }
        if let e = errors[server.id] { throw e }
        return MonitorSample(date: Date(), cpuPercent: 10, cores: 2, memTotal: 100, memUsed: 50, swapPercent: nil,
                             disks: [], load: nil, uptime: 60, system: "Linux", processes: [], processesApproximate: false)
    }
    func count(_ id: UUID) -> Int { calls.filter { $0 == id }.count }
}

@MainActor @Suite(.serialized) struct MonitorCenterTests {
    let a = Server(name: "a", group: "", host: "10.0.0.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    let b = Server(name: "b", group: "", host: "10.0.0.2", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    let c = Server(name: "c", group: "", host: "10.0.0.3", os: .windows, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + s) }

    @Test func pollsOnlyLiveServers() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await m.tick(servers: [a, b, c], live: [a.id], now: t(0)); await m.drain()
        #expect(await r.calls == [a.id])
        #expect(m.state[a.id] == .live && m.state[b.id, default: .idle] == .idle && m.state[c.id, default: .idle] == .idle)
        #expect(m.history[a.id]?.latest != nil && m.lastUpdate[a.id] == t(0))
    }

    @Test func respectsIntervals() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        for s in [0, 2, 5.1] { await m.tick(servers: [a], live: [a.id], now: t(s)); await m.drain() }
        #expect(await r.count(a.id) == 2)
    }

    @Test func noOverlapPerServer() async {
        let r = FakeReader(), m = MonitorCenter(reader: r, liveInterval: .seconds(1)), g = Gate()
        await r.setGate(g, for: a.id)
        for s in 0..<8 { await m.tick(servers: [a], live: [a.id], now: t(Double(s))) }
        await Task.yield()
        #expect(await r.count(a.id) == 1)
        await g.release(); await m.drain()
    }

    @Test func slowServerDoesNotBlockOthers() async {
        let r = FakeReader(), m = MonitorCenter(reader: r), g = Gate()
        await r.setGate(g, for: a.id)
        await m.tick(servers: [a, b], live: [a.id, b.id], now: t(0))
        await m.settle(b.id)
        #expect(m.state[b.id] == .live && m.state[a.id, default: .idle] != .live)
        await g.release(); await m.drain()
    }

    @Test func timeoutMarksOfflineKeepingLastSample() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await m.tick(servers: [a], live: [a.id], now: t(0)); await m.drain()
        await r.setError(.timedOut, for: a.id)
        await m.tick(servers: [a], live: [a.id], now: t(5)); await m.drain()
        #expect(m.state[a.id] == .offline && m.history[a.id]?.latest != nil && m.lastUpdate[a.id] == t(0))
    }

    @Test func noConnectionIsOffline() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await r.setError(.noConnection, for: a.id)
        await m.tick(servers: [a], live: [a.id], now: t(0)); await m.drain()
        #expect(m.state[a.id] == .offline)
    }

    @Test func badOutputIsError() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await r.setError(.badOutput("falta cpu"), for: a.id)
        await m.tick(servers: [a], live: [a.id], now: t(0)); await m.drain()
        #expect(m.state[a.id] == .error("falta cpu"))
    }

    @Test func closedTerminalTurnsLiveIntoOffline() async {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await m.tick(servers: [a], live: [a.id], now: t(0)); await m.drain()
        await m.tick(servers: [a], live: [], now: t(1)); await m.drain()
        #expect(m.state[a.id] == .offline)
    }

    @Test func watchedServerEnsuresMasterEvery60s() async {
        var w = a; w.watch = true
        let r = FakeReader(), m = MonitorCenter(reader: r)
        var ensured = 0
        m.ensureMaster = { _ in ensured += 1 }
        for s in [0.0, 5, 30, 60] { await m.tick(servers: [w], live: [], now: t(s)); await m.drain() }
        let reads = await r.count(w.id)
        #expect(ensured == 2 && reads == 2 && m.state[w.id] == .live)
    }

    @Test func watchWithUnconfirmedHostKeyAsksForTerminal() async {
        var w = a; w.watch = true
        let r = FakeReader(), m = MonitorCenter(reader: r)
        var ensured = 0
        m.ensureMaster = { _ in ensured += 1; throw MonitorWatchError.hostKeyUnconfirmed }
        for s in [0.0, 5, 30] { await m.tick(servers: [w], live: [], now: t(s)); await m.drain() }
        let reads = await r.count(w.id)
        #expect(ensured == 1 && reads == 0)
        #expect(m.state[w.id] == .error("Confirma la huella abriendo una terminal"))
    }

    @Test func unwatchClosesItsMaster() async {
        var w = a; w.watch = true
        let r = FakeReader(), m = MonitorCenter(reader: r)
        var closed: [UUID] = []
        m.closeMaster = { closed.append($0.id) }
        await m.tick(servers: [w], live: [], now: t(0)); await m.drain()
        w.watch = false
        await m.tick(servers: [w], live: [w.id], now: t(1)); await m.drain()
        #expect(closed.isEmpty)   // sigue viva por la terminal
        await m.tick(servers: [w], live: [], now: t(2)); await m.drain()
        #expect(closed == [w.id])
    }

    @Test func closingTabKeepsWatchedMaster() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var w = a; w.watch = true
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([w])
        let fake = FakeConnector()
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: fake)
        let tab = TerminalTabItem(id: UUID(), kind: .files(serverID: w.id), title: "a")
        model.tabs.append(tab)
        #expect(model.liveServerIDs == [w.id])
        model.closeTab(tab.id)
        #expect(fake.closed.isEmpty)
    }
}

@MainActor @Suite(.serialized) struct MonitorMasterLifecycleTests {
    func watched(_ host: String = "10.0.0.1") -> Server {
        Server(name: "w", group: "", host: host, os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
    }
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 2_000_000 + s) }

    @Test func deletedWatchedServerClosesMaster() async {
        let w = watched(), m = MonitorCenter(reader: FakeReader())
        var closed: [String] = []
        m.closeMaster = { closed.append($0.host) }
        await m.tick(servers: [w], live: [], now: t(0)); await m.drain()
        await m.tick(servers: [], live: [], now: t(1)); await m.drain()
        #expect(closed == ["10.0.0.1"])
    }

    @Test func editedWatchedServerClosesOldMaster() async {
        let w = watched(), m = MonitorCenter(reader: FakeReader())
        var closed: [String] = []
        m.closeMaster = { closed.append($0.host) }
        await m.tick(servers: [w], live: [], now: t(0)); await m.drain()
        var edited = w; edited.host = "10.0.0.99"
        await m.tick(servers: [edited], live: [], now: t(1)); await m.drain()
        #expect(closed == ["10.0.0.1"])
    }

    @Test func stopClosesWatchMastersEvenIfDeleted() async {
        let w = watched(), m = MonitorCenter(reader: FakeReader())
        var closed: [String] = []
        m.closeMaster = { closed.append($0.host) }
        await m.tick(servers: [w], live: [], now: t(0)); await m.drain()
        m.stop()
        #expect(closed == ["10.0.0.1"])
    }

    /// «Vigilar» no hace ssh-keyscan cada minuto si su maestra sigue viva.
    @Test func aliveWatchMasterSkipsHostKeyScan() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        let fake = FakeConnector(); fake.masterAlive = true
        let scans = Counter()
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: fake,
                             hostKeyCheck: { _, _ in await scans.bump(); return .known })
        try await model.monitor.ensureMaster(watched())
        #expect(await scans.value == 0 && fake.ensured.isEmpty)
    }
}

actor Counter {
    var value = 0
    func bump() { value += 1 }
}

@MainActor @Suite(.serialized) struct LiveFindingsAppTests {
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 3_000_000 + s) }

    /// Un Windows guardado como Linux: se corrige por el saludo SSH ANTES de la primera lectura
    /// (mandarle el script de Linux deja sesiones colgadas en Windows hasta agotar MaxSessions).
    @Test func monitorFixesWrongOSBeforeFirstRead() async {
        let s = Server(name: "servidor26", group: "", host: "192.0.2.26", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
        let r = FakeReader()
        let m = MonitorCenter(reader: r)
        var fixed: [(UUID, ServerOS)] = []
        var detections = 0
        m.detectOS = { _ in detections += 1; return .windows }
        m.fixOS = { fixed.append(($0.id, $1)) }
        await m.tick(servers: [s], live: [s.id], now: t(0)); await m.drain()
        #expect(fixed.count == 1 && fixed.first?.1 == .windows)
        #expect(await r.oses == [.windows])
        await m.tick(servers: [s], live: [s.id], now: t(5)); await m.drain()
        #expect(fixed.count == 1 && detections == 1)   // una vez por sesión de la app
    }

    @Test func statusFilter() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let up = Server(name: "up", group: "", host: "10.0.0.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
        let down = Server(name: "down", group: "", host: "10.0.0.2", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([up, down])
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector())
        model.health[up.id] = ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 2)
        model.health[down.id] = ServerHealth(reachable: false, sshPortOpen: false)
        model.statusFilter = .online
        #expect(model.filteredGroups.flatMap(\.servers).map(\.name) == ["up"])
        model.statusFilter = .offline
        #expect(model.filteredGroups.flatMap(\.servers).map(\.name) == ["down"])
        model.statusFilter = .all
        #expect(model.filteredGroups.flatMap(\.servers).count == 2)
    }
}
