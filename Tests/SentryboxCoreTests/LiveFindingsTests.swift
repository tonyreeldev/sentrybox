import Foundation
import Testing
@testable import SentryboxCore

@Suite struct LiveFindingsTests {
    /// En servidor26 la consulta tardó 13 s: Win32_PerfFormattedData_PerfProc_Process es lenta y su primera lectura da 0.
    @Test func windowsScriptAvoidsSlowPerfQueries() {
        #expect(!WindowsMonitor.script.contains("PerfFormattedData"))
        #expect(WindowsMonitor.script.contains("Get-Process"))
        #expect(WindowsMonitor.script.contains("$ProgressPreference='SilentlyContinue'"))
    }

    @Test func bannerTellsWindowsFromLinux() {
        #expect(SSHBanner.os(fromScan: "# 192.0.2.26:22 SSH-2.0-OpenSSH_for_Windows_10.4 Win32-OpenSSH-GitHub\n") == .windows)
        #expect(SSHBanner.os(fromScan: "# 192.0.2.5:22 SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20\n") == .linux)
        #expect(SSHBanner.os(fromScan: "") == nil)
    }

    @Test func importPlanCarriesOS() {
        let h = ImportedHost(alias: "servidor26", hostName: "192.0.2.26", user: "admin", port: 22, identityFile: nil, proxyJump: nil)
        var item = ImportPlan.make([h], existing: [])[0]
        #expect(item.os == .linux)
        item.os = .windows
        #expect(item.os == .windows)
    }
}
