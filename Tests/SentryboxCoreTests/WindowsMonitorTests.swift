import Foundation
import Testing
@testable import SentryboxCore

@Suite struct WindowsMonitorTests {
    static let ws2019 = #"{"os":"Microsoft Windows Server 2019 Standard","cores":4,"cpu":12,"memTotalKB":16776692,"memFreeKB":6291456,"uptimeSec":1036800,"disks":[{"name":"C:","total":214748364800,"free":53687091200},{"name":"D:","total":536870912000,"free":429496729600}],"procs":[{"pid":2200,"name":"sqlservr","cpu":8.5,"mem":4294967296},{"pid":3100,"name":"w3wp","cpu":2,"mem":524288000}]}"#
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesWindowsSample() throws {
        let s = try WindowsMonitor.parse(Self.ws2019, now: now)
        #expect(s.cores == 4 && s.cpuPercent == 12)
        #expect(s.memTotal == 16776692 * 1024 && s.memUsed == (16776692 - 6291456) * 1024)
        #expect(s.disks == [DiskUsage(name: "C:", total: 214748364800, used: 214748364800 - 53687091200),
                            DiskUsage(name: "D:", total: 536870912000, used: 536870912000 - 429496729600)])
        #expect(s.uptime == 1036800 && s.system == "Microsoft Windows Server 2019 Standard")
        #expect(s.load == nil && s.swapPercent == nil)
        #expect(s.processes.first == ProcessUsage(pid: 2200, name: "sqlservr", cpuPercent: 8.5, memory: 4294967296))
        #expect(!s.processesApproximate)
    }

    @Test func singleDiskObjectNotArray() throws {
        let one = #"{"os":"Windows Server 2012 R2","cores":2,"cpu":5,"memTotalKB":4194304,"memFreeKB":1048576,"uptimeSec":60,"disks":{"name":"C:","total":100,"free":40},"procs":{"pid":4,"name":"System","cpu":1,"mem":1024}}"#
        let s = try WindowsMonitor.parse(one, now: now)
        #expect(s.disks.count == 1 && s.disks[0].used == 60)
        #expect(s.processes.count == 1 && s.processes[0].name == "System")
    }

    @Test func encodedCommandIsUTF16Base64AndShort() throws {
        let cmd = WindowsMonitor.remoteCommand
        #expect(cmd.hasPrefix("powershell -NoProfile -NonInteractive -EncodedCommand "))
        let b64 = String(cmd.split(separator: " ").last!)
        let data = try #require(Data(base64Encoded: b64))
        #expect(String(data: data, encoding: .utf16LittleEndian) == WindowsMonitor.script)
        #expect(cmd.count < 8191)
    }

    @Test func scriptAvoidsPS5Only() {
        for bad in ["-Depth", "Get-ComputerInfo", "-AsHashtable"] { #expect(!WindowsMonitor.script.contains(bad), "\(bad)") }
    }

    @Test func garbageIsBadOutput() {
        #expect(throws: MonitorError.self) { try WindowsMonitor.parse("#< CLIXML", now: now) }
        #expect(throws: MonitorError.self) { try WindowsMonitor.parse(#"{"os":"x","cpu":1}"#, now: now) }
    }

    /// PowerShell a veces antepone avisos o líneas en blanco: se toma el JSON.
    @Test func ignoresNoiseAroundJSON() throws {
        #expect(try WindowsMonitor.parse("\r\n" + Self.ws2019 + "\r\n", now: now).cores == 4)
    }

    /// Salida de ejemplo con la forma de un Windows Server 2019 real (PowerShell 5.1).
    static let sampleWS2019 = #"{"procs":[{"mem":185950208,"pid":3408,"name":"MsMpEng","cpu":33.7},{"mem":84070400,"pid":12240,"name":"powershell","cpu":2.9},{"mem":223715328,"pid":4108,"name":"MsMpEng","cpu":2.5},{"mem":12283904,"pid":5344,"name":"svchost","cpu":0.2},{"mem":4346290176,"pid":1344,"name":"sqlservr","cpu":0},{"mem":237109248,"pid":8152,"name":"BackupService","cpu":0},{"mem":168906752,"pid":7944,"name":"BackupTray","cpu":0},{"mem":144887808,"pid":5488,"name":"SearchUI","cpu":0},{"mem":106242048,"pid":5272,"name":"explorer","cpu":0},{"mem":94711808,"pid":108,"name":"Registry","cpu":0}],"memTotalKB":12582452,"cpu":38.6,"disks":[{"name":"C:","free":61114986496,"total":912101732352},{"name":"E:","free":2954189430784,"total":4000769372160}],"cores":6,"os":"Microsoft Windows Server 2019 Standard","memFreeKB":5056292,"uptimeSec":988577}"#

    @Test func parsesSampleWS2019() throws {
        let s = try WindowsMonitor.parse(Self.sampleWS2019, now: now)
        #expect(s.system == "Microsoft Windows Server 2019 Standard" && s.cores == 6)
        #expect((0...100).contains(s.cpuPercent) && s.memTotal > 0 && s.disks.map(\.name) == ["C:", "E:"])
        #expect(s.processes.count == 10 && s.processes[0].cpuPercent >= s.processes[1].cpuPercent)
    }
}
