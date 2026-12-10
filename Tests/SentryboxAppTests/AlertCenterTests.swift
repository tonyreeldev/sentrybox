import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor final class FakeNotifier: Notifier {
    var permitted: Bool?
    var grant = true
    var requests = 0
    var posts: [(id: String, title: String, body: String, serverID: UUID)] = []
    init(permitted: Bool? = true) { self.permitted = permitted }
    func requestPermission() async -> Bool { requests += 1; permitted = grant; return grant }
    var systemSetting: Bool?
    func refresh() async { if let systemSetting { permitted = systemSetting } }
    func post(id: String, title: String, body: String, serverID: UUID) { posts.append((id, title, body, serverID)) }
}

@MainActor @Suite(.serialized) struct AlertCenterTests {
    let watched = Server(name: "web", group: "", host: "192.0.2.1", os: .linux,
                         ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
    let unwatched = Server(name: "otro", group: "", host: "192.0.2.2", os: .linux,
                           ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 7_000_000 + s) }
    func disk(_ p: Double) -> AlertObservation {
        let total: Int64 = 100 * 1_073_741_824
        return .sample(MonitorSample(date: Date(), cpuPercent: 5, cores: 2, memTotal: 100, memUsed: 10, swapPercent: nil,
                                     disks: [DiskUsage(name: "/", total: total, used: Int64(Double(total) * p / 100))],
                                     load: nil, uptime: 1, system: "Linux", processes: [], processesApproximate: false))
    }

    @Test func notifiesOnStartAndResolve() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        c.handle(watched, disk(95), now: t(0))
        #expect(n.posts.map(\.body) == ["Disco / al 95 % (5 GB libres)"] && n.posts.first?.title == "web")
        #expect(c.active[watched.id]?[.disk] != nil && c.worst == .critical)
        c.handle(watched, disk(95), now: t(60))
        c.handle(watched, disk(50), now: t(120))
        #expect(n.posts.map(\.body) == ["Disco / al 95 % (5 GB libres)", "Disco / de nuevo al 50 %"])
        #expect(c.active[watched.id] == nil && c.worst == nil)
    }

    @Test func ignoresUnwatched() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        c.handle(unwatched, disk(99), now: t(0))
        #expect(n.posts.isEmpty && c.active.isEmpty)
    }

    @Test func silencedKeepsMenuButNoPost() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        c.silenced = true
        c.handle(watched, disk(99), now: t(0))
        #expect(n.posts.isEmpty && c.active[watched.id]?[.disk] != nil)
    }

    @Test func unwatchDropsAlertsSilently() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        c.handle(watched, disk(99), now: t(0))
        c.prune(watched: [])
        #expect(c.active.isEmpty && n.posts.count == 1)
        // Si vuelve a vigilarse, empieza de cero (notifica de nuevo al cruzar el umbral).
        c.handle(watched, disk(99), now: t(60))
        #expect(c.active[watched.id]?[.disk] != nil)
    }

    @Test func deniedPermissionKeepsMenuAlerts() {
        let n = FakeNotifier(permitted: false), c = AlertCenter(notifier: n)
        c.handle(watched, disk(99), now: t(0))
        #expect(c.active[watched.id]?[.disk] != nil && c.notificationsDisabled && n.posts.isEmpty)
    }

    @Test func refreshPicksUpSystemSettingsChange() async {
        let n = FakeNotifier(permitted: false), c = AlertCenter(notifier: n)
        #expect(c.notificationsDisabled)
        n.systemSetting = true
        await c.refreshPermission()
        #expect(!c.notificationsDisabled)
    }

    @Test func alertRowsHaveUniqueIDs() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        let other = Server(name: "db", group: "", host: "192.0.2.3", os: .linux,
                           ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
        c.handle(watched, disk(95), now: t(0))
        c.handle(other, disk(95), now: t(0))
        let rows = c.rows(for: [watched, other])
        #expect(rows.count == 2 && Set(rows.map(\.id)).count == 2)
    }

    @Test func failedReadDoesNotNotify() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        for s in stride(from: 0.0, through: 600, by: 60) { c.handle(watched, nil, now: t(s)) }
        #expect(n.posts.isEmpty && c.active.isEmpty)
    }

    @Test func unreachableNotifiesAfterThreeMinutes() {
        let n = FakeNotifier(), c = AlertCenter(notifier: n)
        for s in [0.0, 60, 120, 180] { c.handle(watched, .unreachable, now: t(s)) }
        #expect(n.posts.count == 1 && n.posts[0].body.hasPrefix("No responde desde las "))
    }

    @Test func permissionAskedOnFirstWatch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let n = FakeNotifier(permitted: nil)
        let model = AppModel(store: ServerStore(fileURL: dir.appendingPathComponent("servers.json")),
                             secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(), notifier: n)
        try model.saveServer(unwatched, sshPassword: nil, vncPassword: nil)
        await model.requestNotificationPermissionIfNeeded()
        #expect(n.requests == 0)
        var w = unwatched; w.watch = true
        try model.saveServer(w, sshPassword: nil, vncPassword: nil)
        await model.requestNotificationPermissionIfNeeded()
        try model.saveServer(w, sshPassword: nil, vncPassword: nil)
        await model.requestNotificationPermissionIfNeeded()
        #expect(n.requests == 1)
    }
}

@MainActor @Suite(.serialized) struct AlertModelTests {
    func model(_ n: FakeNotifier) throws -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return AppModel(store: ServerStore(fileURL: dir.appendingPathComponent("servers.json")),
                        secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(), notifier: n)
    }
    func full() -> AlertObservation {
        .sample(MonitorSample(date: Date(), cpuPercent: 5, cores: 2, memTotal: 100, memUsed: 10, swapPercent: nil,
                              disks: [DiskUsage(name: "/", total: 100, used: 99)], load: nil, uptime: 1, system: "Linux",
                              processes: [], processesApproximate: false))
    }

    /// Una lectura que empezó antes de quitar «Vigilar» no crea avisos al terminar.
    @Test func staleResultAfterUnwatchIsIgnored() throws {
        let n = FakeNotifier(), m = try model(n)
        let s = Server(name: "w", group: "", host: "192.0.2.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
        try m.saveServer(s, sshPassword: nil, vncPassword: nil)
        var off = s; off.watch = false
        try m.saveServer(off, sshPassword: nil, vncPassword: nil)
        m.monitor.onResult(s, full(), Date())
        #expect(m.alerts.active.isEmpty && n.posts.isEmpty && m.menuLevel == nil)
    }

    /// Mientras haya vigilados, macOS no duerme la app (App Nap estiraría las lecturas).
    @Test func keepsAwakeWhileWatching() throws {
        let m = try model(FakeNotifier())
        #expect(!m.keepsAwake)
        let s = Server(name: "w", group: "", host: "192.0.2.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent), watch: true)
        try m.saveServer(s, sshPassword: nil, vncPassword: nil)
        #expect(m.keepsAwake)
        try m.deleteServer(s.id)
        #expect(!m.keepsAwake)
    }
}

@MainActor @Suite(.serialized) struct MonitorResultTests {
    let a = Server(name: "a", group: "", host: "192.0.2.1", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))

    func results(_ error: MonitorError?) async -> [String] {
        let r = FakeReader(), m = MonitorCenter(reader: r)
        await r.setError(error, for: a.id)
        var got: [String] = []
        m.onResult = { _, o, _ in
            switch o { case .sample?: got.append("sample"); case .unreachable?: got.append("unreachable"); case nil: got.append("nil") }
        }
        await m.tick(servers: [a], live: [a.id], now: Date())
        await m.drain()
        return got
    }

    @Test func monitorReportsResults() async {
        #expect(await results(nil) == ["sample"])
        #expect(await results(.noConnection) == ["unreachable"])
        #expect(await results(.timedOut) == ["unreachable"])
        #expect(await results(.failed("x")) == ["nil"])
        #expect(await results(.badOutput("x")) == ["nil"])
    }
}
