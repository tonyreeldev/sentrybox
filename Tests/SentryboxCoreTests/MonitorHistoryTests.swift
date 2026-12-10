import Foundation
import Testing
@testable import SentryboxCore

@Suite struct MonitorHistoryTests {
    func sample(_ i: Int, cpu: Double = 34) -> MonitorSample {
        MonitorSample(date: Date(timeIntervalSince1970: Double(i)), cpuPercent: cpu, cores: 4,
                      memTotal: 8 * 1_073_741_824, memUsed: Int64(4.6 * 1_073_741_824), swapPercent: nil,
                      disks: [DiskUsage(name: "/", total: Int64(37.5 * 1_073_741_824), used: Int64(25.5 * 1_073_741_824))],
                      load: nil, uptime: 14 * 86400 + 6 * 3600 + 120, system: "Linux", processes: [], processesApproximate: false)
    }

    @Test func historyKeepsLast120() {
        var h = MonitorHistory()
        for i in 0..<130 { h.append(sample(i)) }
        #expect(h.samples.count == 120)
        #expect(h.samples.first?.date == Date(timeIntervalSince1970: 10))
        #expect(h.latest?.date == Date(timeIntervalSince1970: 129))
    }

    @Test func recentReturnsNewestLast() {
        var h = MonitorHistory()
        for i in 0..<5 { h.append(sample(i)) }
        #expect(h.recent(2).map(\.date) == [Date(timeIntervalSince1970: 3), Date(timeIntervalSince1970: 4)])
        #expect(h.recent(10).count == 5)
        #expect(MonitorHistory().latest == nil)
    }

    @Test func levels() {
        #expect(MetricLevel.of(75) == .normal)
        #expect(MetricLevel.of(75.1) == .warning)
        #expect(MetricLevel.of(90) == .warning)
        #expect(MetricLevel.of(90.1) == .critical)
    }

    @Test func uptimeText() {
        #expect(MonitorFormat.uptime(14 * 86400 + 6 * 3600 + 120) == "14d 6h")
        #expect(MonitorFormat.uptime(5 * 3600 + 12 * 60 + 5) == "5h 12m")
        #expect(MonitorFormat.uptime(200) == "3m")
        #expect(MonitorFormat.uptime(20) == "0m")
    }

    @Test func summaryText() {
        #expect(MonitorFormat.summary(sample(0)) == "CPU 34 % · RAM 57 % (4,6/8 GB) · Disco / 68 % (12 GB libres) · encendido 14 d 6 h")
    }

    @Test func ageText() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(MonitorFormat.age(Date(timeIntervalSince1970: 997), now: now) == "hace 3 s")
        #expect(MonitorFormat.age(Date(timeIntervalSince1970: 760), now: now) == "hace 4 min")
        #expect(MonitorFormat.age(Date(timeIntervalSince1970: 1000 - 7300), now: now) == "hace 2 h")
    }

    @Test func bytesText() {
        #expect(MonitorFormat.bytes(12 * 1_073_741_824) == "12 GB")
        #expect(MonitorFormat.bytes(4_939_212_390) == "4,6 GB")
        #expect(MonitorFormat.bytes(600 * 1_048_576) == "600 MB")
    }
}
