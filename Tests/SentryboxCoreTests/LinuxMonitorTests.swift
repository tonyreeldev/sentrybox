import Foundation
import Testing
@testable import SentryboxCore

@Suite struct LinuxMonitorTests {
    static let ubuntu = """
    os=Ubuntu 24.04.1 LTS
    kernel=6.8.0-45-generic
    uptime=1234567.89
    load=0.52 0.41 0.30
    cores=4
    cpu=12.5
    mem_total_kb=8048000
    mem_available_kb=3100000
    swap_total_kb=2097148
    swap_free_kb=1900000
    disk=50620216\t46100000\t4520216\t/
    disk=515010816\t206004326\t309006490\t/data
    proc=4211\t38.0\t1153434\tnode
    proc=812\t12.0\t614400\tpostgres
    proc=1\t4.0\t12000\tsystemd
    proc=900\t3.5\t50000\tdockerd
    proc=901\t2.0\t40000\tcontainerd
    proc=1200\t1.0\t30000\tsshd
    proc=1300\t0.5\t20000\tcron
    proc=1400\t0.5\t10000\tredis-server
    proc=1500\t0.0\t9000\tbash
    proc=1600\t0.0\t8000\ttop
    procsource=top

    """
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesUbuntuSample() throws {
        let s = try LinuxMonitor.parse(Self.ubuntu, now: now)
        #expect(s.date == now)
        #expect(s.cpuPercent == 12.5 && s.cores == 4)
        #expect(s.memTotal == 8048000 * 1024 && s.memUsed == (8048000 - 3100000) * 1024)
        #expect(abs((s.swapPercent ?? 0) - 9.4) < 0.1)
        #expect(s.load == [0.52, 0.41, 0.30])
        #expect(s.uptime == 1234567.89)
        #expect(s.system == "Ubuntu 24.04.1 LTS (6.8.0-45-generic)")
        #expect(s.disks.map(\.name) == ["/", "/data"])
        #expect(s.processes.count == 10 && s.processes[0] == ProcessUsage(pid: 4211, name: "node", cpuPercent: 38, memory: 1153434 * 1024))
        #expect(!s.processesApproximate)
        #expect(abs(s.memPercent - 61.48) < 0.1)
    }

    @Test func diskMountWithSpaces() throws {
        let out = Self.ubuntu.replacingOccurrences(of: "disk=515010816\t206004326\t309006490\t/data", with: "disk=100\t50\t50\t/mnt/mi disco")
        let d = try #require(try LinuxMonitor.parse(out, now: now).disks.last)
        #expect(d.name == "/mnt/mi disco" && d.total == 100 * 1024 && d.used == 50 * 1024 && d.percent == 50)
    }

    @Test func fullestDiskPicksHighestPercent() throws {
        #expect(try LinuxMonitor.parse(Self.ubuntu, now: now).fullestDisk?.name == "/")
    }

    @Test func noSwapGivesNil() throws {
        let out = Self.ubuntu.replacingOccurrences(of: "swap_total_kb=2097148", with: "swap_total_kb=0")
            .replacingOccurrences(of: "swap_free_kb=1900000", with: "swap_free_kb=0")
        #expect(try LinuxMonitor.parse(out, now: now).swapPercent == nil)
    }

    @Test func psFallbackIsApproximate() throws {
        let out = Self.ubuntu.replacingOccurrences(of: "procsource=top", with: "procsource=ps")
        #expect(try LinuxMonitor.parse(out, now: now).processesApproximate)
    }

    @Test func linuxScriptForcesCLocale() {
        #expect(LinuxMonitor.script.hasPrefix("LC_ALL=C"))
        #expect(!LinuxMonitor.script.contains("bash"))
    }

    @Test func parsesCommaDecimalsDefensively() throws {
        let out = Self.ubuntu.replacingOccurrences(of: "cpu=12.5", with: "cpu=12,5")
        #expect(try LinuxMonitor.parse(out, now: now).cpuPercent == 12.5)
    }

    @Test func emptyOrTruncatedIsBadOutput() {
        #expect(throws: MonitorError.self) { try LinuxMonitor.parse("", now: now) }
        let cut = Self.ubuntu.replacingOccurrences(of: "mem_total_kb=8048000\n", with: "")
        #expect(throws: MonitorError.self) { try LinuxMonitor.parse(cut, now: now) }
    }

    /// El script corre en el sh de esta Mac no tiene /proc; aquí solo se comprueba que es sh válido.
    @Test func scriptIsValidShell() throws {
        let r = try ProcessRunner.runSync("/bin/sh", ["-n", "-c", LinuxMonitor.script])
        #expect(r.status == 0, "\(r.stderr)")
    }
}
