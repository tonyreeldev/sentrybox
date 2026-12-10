import Foundation
import Testing
@testable import SentryboxCore

@Suite struct VNCDetectTests {
    @Test func realVNCByVersion5() {
        #expect(VNCDetect.flavor(versionLine: "RFB 005.000\n", securityTypes: [13, 133, 5, 129, 192]) == .realVNC)
    }

    @Test func realVNCBySecurityTypes() {
        // RealVNC en modo 3.8 ofrece RA2 (5/6) o RA2ne (13).
        #expect(VNCDetect.flavor(versionLine: "RFB 003.008\n", securityTypes: [6, 2]) == .realVNC)
    }

    @Test func tightVNCIsStandard() {
        #expect(VNCDetect.flavor(versionLine: "RFB 003.008\n", securityTypes: [16, 2]) == .standard)
        #expect(VNCDetect.flavor(versionLine: "RFB 003.008\n", securityTypes: [2]) == .standard)
    }

    @Test func garbageIsUnknown() {
        #expect(VNCDetect.flavor(versionLine: "HTTP/1.1 400", securityTypes: []) == .unknown)
    }

    @Test func realVNCPrefersTigerThenScreens() {
        #expect(VNCDetect.suggestedViewer(for: .realVNC, installed: [.tigerVNC, .screens, .realVNC]) == .tigerVNC)
        #expect(VNCDetect.suggestedViewer(for: .realVNC, installed: [.screens, .realVNC]) == .screens)
        #expect(VNCDetect.suggestedViewer(for: .realVNC, installed: [.realVNC]) == .realVNC)
    }

    @Test func realVNCWithNothingInstalledSuggestsTiger() {
        #expect(VNCDetect.suggestedViewer(for: .realVNC, installed: []) == .tigerVNC)
    }

    @Test func standardKeepsDefault() {
        #expect(VNCDetect.suggestedViewer(for: .standard, installed: [.tigerVNC]) == nil)
        #expect(VNCDetect.suggestedViewer(for: .unknown, installed: [.tigerVNC]) == nil)
    }
}

/// Prueba contra un servidor real solo si se define SENTRYBOX_LIVE_VNC=host:puerto.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_VNC"] != nil))
func liveDetect() async {
    let parts = ProcessInfo.processInfo.environment["SENTRYBOX_LIVE_VNC"]!.split(separator: ":")
    let flavor = await VNCDetect.detect(host: String(parts[0]), port: Int(parts[1])!)
    #expect(flavor == .realVNC)
}
