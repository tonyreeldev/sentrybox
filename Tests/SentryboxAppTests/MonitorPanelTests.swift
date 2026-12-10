import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite struct MonitorPanelTests {
    let procs = [ProcessUsage(pid: 1, name: "a", cpuPercent: 5, memory: 900),
                 ProcessUsage(pid: 2, name: "b", cpuPercent: 40, memory: 100),
                 ProcessUsage(pid: 3, name: "c", cpuPercent: 12, memory: 5000)]

    @Test func processSort() {
        #expect(MonitorPanel.sorted(procs, by: .cpu).map(\.pid) == [2, 3, 1])
        #expect(MonitorPanel.sorted(procs, by: .ram).map(\.pid) == [3, 1, 2])
    }
}
