import Foundation
import Testing
@testable import SentryboxCore

@Suite struct OpenSSHGuideTests {
    @Test func modernScriptHasAllSteps() {
        let s = OpenSSHGuide.modernScript
        for step in ["Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0", "Start-Service sshd",
                     "Set-Service -Name sshd -StartupType Automatic", "New-NetFirewallRule -Name sshd"] {
            #expect(s.contains(step), "\(step)")
        }
        #expect(s.contains("-LocalPort 22"))
    }

    @Test func firewallRuleOnlyIfMissing() throws {
        for s in [OpenSSHGuide.modernScript, OpenSSHGuide.legacyScript] {
            let check = try #require(s.range(of: "Get-NetFirewallRule -Name sshd"))
            let create = try #require(s.range(of: "New-NetFirewallRule"))
            #expect(check.lowerBound < create.lowerBound)
        }
    }

    @Test func legacyPointsToOfficialRelease() {
        #expect(OpenSSHGuide.legacyURL.absoluteString == "https://github.com/PowerShell/Win32-OpenSSH/releases/latest")
        #expect(OpenSSHGuide.legacyScript.contains("Start-Service sshd"))
        #expect(!OpenSSHGuide.legacyScript.contains("Add-WindowsCapability"))
    }

    /// Se pega en una consola: sin tabuladores (autocompletan) y en pocas líneas.
    @Test func scriptsArePasteFriendly() {
        for s in [OpenSSHGuide.modernScript, OpenSSHGuide.legacyScript] { #expect(!s.contains("\t")) }
    }
}
