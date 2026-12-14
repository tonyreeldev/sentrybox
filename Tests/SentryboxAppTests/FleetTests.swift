import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

@MainActor @Suite struct FleetTests {
    func sample(cpu: Double = 10, ram: Double = 50, disk: Double = 40) -> MonitorSample {
        MonitorSample(date: Date(), cpuPercent: cpu, cores: 2, memTotal: 100, memUsed: Int64(ram), swapPercent: nil,
                      disks: [DiskUsage(name: "C:", total: 100, used: Int64(disk))], load: nil, uptime: 60,
                      system: "x", processes: [], processesApproximate: false)
    }
    func server(_ name: String, _ os: ServerOS = .windows) -> Server {
        Server(name: name, group: "", host: name, os: os, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    }

    @Test func issuesInDisplayOrder() {
        let list = Fleet.issues(sample: sample(cpu: 80, ram: 82, disk: 94), latencyMs: 133)
        #expect(list.map(\.text) == ["133 ms", "DISCO 94%", "RAM 82%", "CPU 80%"])
        #expect(Fleet.level(list) == .critical)
        #expect(Fleet.issues(sample: sample(), latencyMs: 24).isEmpty)
        #expect(Fleet.issues(sample: nil, latencyMs: nil).isEmpty)
    }

    @Test func entriesSkipOfflineAndFilter() {
        let a = server("a"), b = server("b", .linux), c = server("c")
        let samples = [a.id: sample(disk: 95)]
        let status: (Server) -> ServerStatus = { $0.id == c.id ? .offline : .online(latencyMs: 20) }
        let all = Fleet.entries([a, b, c], status: status, sample: { samples[$0.id] }, filter: .all, sort: .name)
        #expect(all.map(\.name) == ["a", "b"])
        #expect(Fleet.entries([a, b, c], status: status, sample: { samples[$0.id] }, filter: .alerts, sort: .name).map(\.name) == ["a"])
        #expect(Fleet.entries([a, b, c], status: status, sample: { samples[$0.id] }, filter: .linux, sort: .name).map(\.name) == ["b"])
        #expect(Fleet.entries([a, b, c], status: status, sample: { samples[$0.id] }, filter: .windows, sort: .name).map(\.name) == ["a"])
    }

    @Test func prioritySortsCriticalThenWarningThenUsageThenNoData() {
        let crit = server("crit"), warn = server("warn"), busy = server("busy"), calm = server("calm"), none = server("none")
        let samples = [crit.id: sample(disk: 95), warn.id: sample(ram: 80), busy.id: sample(cpu: 60), calm.id: sample(cpu: 5, ram: 10, disk: 10)]
        let list = Fleet.entries([none, calm, busy, warn, crit], status: { _ in .online(latencyMs: 20) },
                                 sample: { samples[$0.id] }, filter: .all, sort: .priority)
        #expect(list.map(\.name) == ["crit", "warn", "busy", "calm", "none"])
    }

    @Test func latencySortHighestFirst() {
        let a = server("a"), b = server("b"), c = server("c")
        let ms = [a.id: 20, b.id: 133]
        let list = Fleet.entries([a, b, c], status: { .online(latencyMs: ms[$0.id]) }, sample: { _ in nil },
                                 filter: .all, sort: .latency)
        #expect(list.map(\.name) == ["b", "a", "c"])
    }

    @Test func operationalAndAgo() {
        #expect(Fleet.operational(online: 23, total: 24) == "95,8 % operativo")
        #expect(Fleet.operational(online: 4, total: 4) == "100 % operativo")
        let now = Date()
        #expect(Fleet.ago(now.addingTimeInterval(-12), now: now) == "hace 12 s")
        #expect(Fleet.ago(now.addingTimeInterval(-14 * 60), now: now) == "hace 14 min")
    }
}

@MainActor @Suite struct SidebarBadgeTests {
    @Test func badgeRules() {
        #expect(SidebarBadge.of(status: .offline, issues: [], monitorFailed: false) == SidebarBadge(text: "Sin señal", tone: .danger))
        #expect(SidebarBadge.of(status: .online(latencyMs: 24), issues: [], monitorFailed: false) == SidebarBadge(text: "24 ms", tone: .neutral))
        #expect(SidebarBadge.of(status: .online(latencyMs: 24), issues: [], monitorFailed: true) == SidebarBadge(text: "Sin monitor", tone: .muted))
        let issues = [FleetIssue(text: "RAM 82%", level: .warning), FleetIssue(text: "DISCO 94%", level: .critical)]
        #expect(SidebarBadge.of(status: .online(latencyMs: 24), issues: issues, monitorFailed: false) == SidebarBadge(text: "Disco 94%", tone: .danger))
        #expect(SidebarBadge.of(status: .online(latencyMs: 133), issues: [FleetIssue(text: "133 ms", level: .critical)],
                                monitorFailed: false) == SidebarBadge(text: "133 ms", tone: .danger))
    }

    @Test func latencyLevels() {
        #expect(Fleet.issues(sample: nil, latencyMs: 105) == [FleetIssue(text: "105 ms", level: .warning)])
        #expect(Fleet.issues(sample: nil, latencyMs: 133) == [FleetIssue(text: "133 ms", level: .critical)])
    }
}

/// Monitor automático de Inicio y grupo «Sin conexión» de la lista.
@MainActor @Suite(.serialized) struct HomeMonitorTests {
    func ssh(_ name: String) -> Server {
        Server(name: name, group: "G", host: "10.0.0.\(name.count)", os: .linux, ssh: SSHAccess(port: 22, user: "u", auth: .agent))
    }

    func model(_ servers: [Server], known: Set<String>) throws -> (AppModel, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-hm-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save(servers)
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(),
                             monitorReader: FakeReader(), hostKeyCheck: { host, _ in known.contains(host) ? .known : .unknown(type: "x", fingerprint: "y", keyLine: "") })
        return (model, { try? FileManager.default.removeItem(at: dir) })
    }

    @Test func homeStartsOnlyOnlineKnownAndStopsOnLeave() async throws {
        let a = ssh("a"), bb = ssh("bb"), ccc = ssh("ccc")
        let (model, cleanup) = try model([a, bb, ccc], known: [a.host, ccc.host]); defer { cleanup() }
        model.health = [a.id: ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 5),
                        bb.id: ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 5),
                        ccc.id: ServerHealth(reachable: false, sshPortOpen: false)]
        model.homeVisible = true
        await model.startHomeMonitor()
        #expect(model.monitor.peeking == [a.id] && model.homeSkipped == [bb.id])
        model.homeDisappeared()
        #expect(model.monitor.peeking.isEmpty)
    }

    @Test func manualPeekSurvivesLeavingHome() async throws {
        let a = ssh("a"), bb = ssh("bb")
        let (model, cleanup) = try model([a, bb], known: [a.host, bb.host]); defer { cleanup() }
        model.health = [bb.id: ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 5)]
        await model.toggleQuickMonitor(a)          // a mano (aunque no esté comprobado aún)
        model.homeVisible = true
        await model.startHomeMonitor()
        #expect(model.monitor.peeking == [a.id, bb.id])
        model.homeDisappeared()
        #expect(model.monitor.peeking == [a.id])
    }

    @Test func pauseStopsAndResumeRestarts() async throws {
        let a = ssh("a")
        let (model, cleanup) = try model([a], known: [a.host]); defer { cleanup() }
        model.health = [a.id: ServerHealth(reachable: true, sshPortOpen: true, latencyMs: 5)]
        model.homeVisible = true
        await model.startHomeMonitor()
        model.toggleHomeMonitorPause()
        #expect(model.homeMonitorPaused && model.monitor.peeking.isEmpty)
        await model.startHomeMonitor()
        #expect(model.monitor.peeking.isEmpty)    // pausado: no enciende
        model.homeMonitorPaused = false
        await model.startHomeMonitor()
        #expect(model.monitor.peeking == [a.id])
    }

    @Test func offlineServersGoToPriorityGroup() throws {
        let a = ssh("a"), bb = ssh("bb")
        let (model, cleanup) = try model([a, bb], known: []); defer { cleanup() }
        model.health = [a.id: ServerHealth(reachable: false, sshPortOpen: false),
                        bb.id: ServerHealth(reachable: true, sshPortOpen: true)]
        let groups = model.sidebarGroups
        #expect(groups.map(\.name) == [SidebarGroup.offlineName, "G"])
        #expect(groups[0].priority && groups[0].servers.map(\.name) == ["a"] && groups[1].servers.map(\.name) == ["bb"])
        model.statusFilter = .online
        #expect(model.sidebarGroups.map(\.name) == ["G"])
    }
}
