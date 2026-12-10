import SwiftUI
import Testing
@testable import Sentrybox
@testable import SentryboxCore

@MainActor @Suite struct MonitorStyleTests {
    @Test func metricColors() {
        #expect(MonitorStyle.color(.cpu, percent: 50, stale: false) == Theme.monitorCPU)
        #expect(MonitorStyle.color(.ram, percent: 50, stale: false) == Theme.monitorRAM)
        #expect(MonitorStyle.color(.disk, percent: 75, stale: false) == Theme.monitorDisk)
        #expect(MonitorStyle.color(.cpu, percent: 80, stale: false) == Theme.warning)
        #expect(MonitorStyle.color(.disk, percent: 95, stale: false) == Theme.error)
        #expect(MonitorStyle.color(.cpu, percent: 95, stale: true) == Theme.onSurfaceVariant)
        #expect(MonitorStyle.color(.ram, percent: nil, stale: false) == Theme.onSurfaceVariant)
    }

    @Test func dotStates() {
        #expect(MonitorStyle.dot(state: .live, status: .offline) == .pulsing)
        #expect(MonitorStyle.dot(state: .offline, status: .online(latencyMs: 3)) == .steady)
        #expect(MonitorStyle.dot(state: .idle, status: .online(latencyMs: nil)) == .steady)
        #expect(MonitorStyle.dot(state: .offline, status: .offline) == .off)
        #expect(MonitorStyle.dot(state: .error("x"), status: .checking) == .off)
    }

    @Test func tooltipText() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(MonitorStyle.tooltip(state: .idle, latest: nil, updated: nil, now: now) == "—")
        let s = MonitorSample(date: now, cpuPercent: 34, cores: 2, memTotal: 8 << 30, memUsed: 4 << 30, swapPercent: nil,
                              disks: [], load: nil, uptime: 300, system: "Linux", processes: [], processesApproximate: false)
        #expect(MonitorStyle.tooltip(state: .live, latest: s, updated: now, now: now) == MonitorFormat.summary(s))
        #expect(MonitorStyle.tooltip(state: .offline, latest: s, updated: Date(timeIntervalSince1970: 760), now: now)
                == "sin conexión · último dato hace 4 min\n" + MonitorFormat.summary(s))
        #expect(MonitorStyle.tooltip(state: .error("falta cpu"), latest: nil, updated: nil, now: now) == "No se pudo leer el monitor: falta cpu")
    }
}
