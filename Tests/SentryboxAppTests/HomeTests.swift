import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

@MainActor @Suite struct HomeTests {
    private func date(_ hour: Int) -> Date {
        var c = DateComponents(year: 2026, month: 12, day: 14, hour: hour)
        c.timeZone = TimeZone(identifier: "America/Guayaquil")
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    private var guayaquil: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Guayaquil")!
        return cal
    }

    @Test func greetingFollowsTheHour() {
        #expect(HomeSummary.greeting(for: date(5), calendar: guayaquil) == "Buenas noches")
        #expect(HomeSummary.greeting(for: date(9), calendar: guayaquil) == "Buenos días")
        #expect(HomeSummary.greeting(for: date(15), calendar: guayaquil) == "Buenas tardes")
        #expect(HomeSummary.greeting(for: date(21), calendar: guayaquil) == "Buenas noches")
    }

    @Test func todayIsSpanishAndCapitalized() {
        #expect(HomeSummary.today(date(9), timeZone: TimeZone(identifier: "America/Guayaquil")!) == "Lunes, 14 de diciembre")
    }

    @Test func attentionListsOnlyOfflineServersByName() {
        let a = Server(name: "zeta", group: "", host: "h1", os: .linux)
        let b = Server(name: "Alfa", group: "", host: "h2", os: .linux)
        let c = Server(name: "beta", group: "", host: "h3", os: .linux)
        let offline: Set<UUID> = [a.id, b.id]
        let list = HomeSummary.attention([a, b, c]) { offline.contains($0.id) ? .offline : .online(latencyMs: 3) }
        #expect(list.map(\.name) == ["Alfa", "zeta"])
    }

    @Test func activeListsOnlineServersWithMonitorFirst() {
        let a = Server(name: "zeta", group: "", host: "h1", os: .linux)
        let b = Server(name: "Alfa", group: "", host: "h2", os: .linux)
        let c = Server(name: "beta", group: "", host: "h3", os: .linux)
        let d = Server(name: "caído", group: "", host: "h4", os: .linux)
        let e = Server(name: "gamma", group: "", host: "h5", os: .linux)
        let list = HomeSummary.active([a, b, c, d, e],
                                      status: { $0.id == d.id ? .offline : ($0.id == e.id ? .checking : .online(latencyMs: 3)) },
                                      hasMonitor: { $0.id == a.id })
        #expect(list.map(\.name) == ["zeta", "Alfa", "beta"])
    }

    @Test func latencyText() {
        #expect(HomeSummary.latency(.online(latencyMs: 12)) == "12 ms")
        #expect(HomeSummary.latency(.online(latencyMs: nil)) == nil)
        #expect(HomeSummary.latency(.offline) == nil)
    }

    @Test func goHomeClearsSelectionButKeepsTabs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-home-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = Server(name: "s", group: "", host: "127.0.0.1", os: .linux)
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([server])
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()))
        #expect(model.isHome)
        model.selectedServerID = server.id
        #expect(!model.isHome)
        model.newLocalTab()
        let tabs = model.tabs.count
        model.goHome()
        #expect(model.isHome)
        #expect(model.tabs.count == tabs)
    }
}
