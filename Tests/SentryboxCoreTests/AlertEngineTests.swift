import Foundation
import Testing
@testable import SentryboxCore

@Suite struct AlertEngineTests {
    let gb: Int64 = 1_073_741_824
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 5_000_000 + s) }
    func sample(cpu: Double = 10, ram: Double = 10, disk: Double = 10, mount: String = "/data") -> AlertObservation {
        let total = 100 * gb
        return .sample(MonitorSample(date: Date(), cpuPercent: cpu, cores: 4, memTotal: 100, memUsed: Int64(ram),
                                     swapPercent: nil,
                                     disks: [DiskUsage(name: mount, total: total, used: Int64(Double(total) * disk / 100))],
                                     load: nil, uptime: 60, system: "Linux", processes: [], processesApproximate: false))
    }
    func kinds(_ e: [AlertEvent]) -> [String] {
        e.map { switch $0 { case .started(let k, _): "+\(k.rawValue)"; case .resolved(let k, _): "-\(k.rawValue)" } }
    }

    @Test func diskStartsAbove90EndsAt85() {
        var e = AlertEngine()
        #expect(kinds(e.observe(sample(disk: 91), now: t(0))) == ["+disk"])
        #expect(e.active[.disk]?.detail == "/data al 91 % (9 GB libres)")
        #expect(kinds(e.observe(sample(disk: 88), now: t(60))) == [])
        let r = e.observe(sample(disk: 85), now: t(120))
        #expect(r == [.resolved(.disk, detail: "/data al 85 %")] && e.active[.disk] == nil)
    }

    @Test func cpuNeedsFiveMinutes() {
        var e = AlertEngine()
        for s in stride(from: 0.0, through: 240, by: 60) { #expect(e.observe(sample(cpu: 95), now: t(s)).isEmpty) }
        #expect(kinds(e.observe(sample(cpu: 95), now: t(300))) == ["+cpu"])
        #expect(e.active[.cpu]?.since == t(0) && e.active[.cpu]?.detail == "95 %")
    }

    @Test func singleSpikeDoesNotAlert() {
        var e = AlertEngine()
        var all: [AlertEvent] = []
        for (i, v) in [10.0, 99, 10, 99, 10, 99, 10].enumerated() { all += e.observe(sample(cpu: v), now: t(Double(i) * 60)) }
        #expect(all.isEmpty)
    }

    @Test func cpuResolvesAt80() {
        var e = AlertEngine()
        for s in stride(from: 0.0, through: 300, by: 60) { _ = e.observe(sample(cpu: 95), now: t(s)) }
        #expect(e.observe(sample(cpu: 85), now: t(360)).isEmpty)
        #expect(e.observe(sample(cpu: 80), now: t(420)) == [.resolved(.cpu, detail: "80 %")])
    }

    @Test func ramSameAsCpu() {
        var e = AlertEngine()
        for s in stride(from: 0.0, through: 240, by: 60) { #expect(e.observe(sample(ram: 93), now: t(s)).isEmpty) }
        #expect(kinds(e.observe(sample(ram: 93), now: t(300))) == ["+ram"])
        #expect(kinds(e.observe(sample(ram: 70), now: t(360))) == ["-ram"])
    }

    @Test func unreachableAfterThreeMinutes() {
        var e = AlertEngine()
        for s in [0.0, 60, 120] { #expect(e.observe(.unreachable, now: t(s)).isEmpty) }
        #expect(kinds(e.observe(.unreachable, now: t(180))) == ["+unreachable"])
        #expect(e.active[.unreachable]?.since == t(0))
        #expect(kinds(e.observe(sample(), now: t(240))) == ["-unreachable"])
    }

    @Test func sleepGapDoesNotFakeSustained() {
        var e = AlertEngine()
        #expect(e.observe(sample(cpu: 95), now: t(0)).isEmpty)
        #expect(e.observe(sample(cpu: 95), now: t(7200)).isEmpty)
    }

    @Test func sleepGapDoesNotFakeUnreachable() {
        var e = AlertEngine()
        #expect(e.observe(.unreachable, now: t(0)).isEmpty)
        #expect(e.observe(.unreachable, now: t(7200)).isEmpty)
    }

    @Test func flappingIsRateLimited() {
        var e = AlertEngine()
        var notified = 0
        for i in 0..<20 {
            for ev in e.observe(sample(disk: i % 2 == 0 ? 91 : 84), now: t(Double(i) * 60)) where e.notifiable(ev, now: t(Double(i) * 60)) {
                notified += 1
            }
        }
        #expect(notified == 2)
    }

    @Test func notifiesAgainAfterThirtyMinutes() {
        var e = AlertEngine()
        var notified = 0
        for (s, d) in [(0.0, 91.0), (60, 84), (2000, 91)] {
            for ev in e.observe(sample(disk: d), now: t(s)) where e.notifiable(ev, now: t(s)) { notified += 1 }
        }
        #expect(notified == 3)
    }

    @Test func oneEventPerEpisode() {
        var e = AlertEngine()
        var all: [AlertEvent] = []
        for i in 0..<10 { all += e.observe(sample(disk: 95), now: t(Double(i) * 60)) }
        #expect(kinds(all) == ["+disk"])
    }
}
