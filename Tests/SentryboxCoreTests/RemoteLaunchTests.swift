import Foundation
import Testing
@testable import SentryboxCore

@Suite struct RemoteLaunchTests {
    @Test func vncWithoutPassword() {
        #expect(RemoteLaunch.vncURL(host: "192.0.2.20", port: 5900, password: nil)?.absoluteString == "vnc://192.0.2.20:5900")
    }

    @Test func vncPasswordEncoded() throws {
        let url = try #require(RemoteLaunch.vncURL(host: "192.0.2.20", port: 5900, password: "p@s s/ñ"))
        #expect(url.absoluteString.contains(":p%40s%20s%2F%C3%B1@"))
        #expect(url.password(percentEncoded: false) == "p@s s/ñ")
        #expect(url.host() == "192.0.2.20")
    }

    @Test func vncIPv6() {
        #expect(RemoteLaunch.vncURL(host: "fe80::1", port: 5900, password: nil)?.absoluteString == "vnc://[fe80::1]:5900")
    }

    @Test func rdpWithSize() {
        let text = RemoteLaunch.rdpFileContents(host: "192.0.2.30",
                                                rdp: RDPAccess(port: 3389, user: "Administrator", width: 1920, height: 1080, shareDrives: true))
        #expect(text == "full address:s:192.0.2.30:3389\r\nusername:s:Administrator\r\nscreen mode id:i:1\r\ndesktopwidth:i:1920\r\ndesktopheight:i:1080\r\ndrivestoredirect:s:*\r\n")
    }

    @Test func rdpFullScreen() {
        let text = RemoteLaunch.rdpFileContents(host: "h", rdp: RDPAccess(port: 3390))
        #expect(text == "full address:s:h:3390\r\nscreen mode id:i:2\r\n")
    }

    @Test func rdpFileNames() {
        #expect(RemoteLaunch.rdpFileName(serverName: "Oficina / Producción: 1") == "Oficina - Producción- 1.rdp")
        #expect(RemoteLaunch.rdpFileName(serverName: "  ") == "servidor.rdp")
    }

    @Test func viewers() {
        #expect(VNCViewer.screenSharing.bundleIDs == ["com.apple.ScreenSharing"])
        #expect(VNCViewer.realVNC.bundleIDs == ["com.realvnc.rvncconnect", "com.realvnc.vncviewer"])
        #expect(VNCViewer.realVNC.brewCask == "realvnc-connect-viewer")
        #expect(VNCViewer.tigerVNC.bundleIDs == ["com.tigervnc.tigervnc"])
        #expect(VNCViewer.tigerVNC.brewCask == "tigervnc")
        #expect(VNCViewer.screenSharing.brewCask == nil)
        #expect(VNCViewer.screens.bundleIDs == ["com.edovia.screens.5"])
        #expect(VNCViewer.screens.opensURL)
        #expect(VNCViewer.screenSharing.opensURL)
        #expect(!VNCViewer.realVNC.opensURL)
        #expect(!VNCViewer.tigerVNC.opensURL)
    }

    @Test func tigerShowsSystemCursor() {
        #expect(RemoteLaunch.viewerArguments(.tigerVNC, host: "192.0.2.30", port: 5900)
                == ["-AlwaysCursor=1", "-CursorType=System", "192.0.2.30::5900"])
    }

    @Test func realVNCOnlyGetsAddress() {
        #expect(RemoteLaunch.viewerArguments(.realVNC, host: "192.0.2.30", port: 5900) == ["192.0.2.30::5900"])
    }

    @Test func viewerArgument() {
        #expect(RemoteLaunch.viewerArgument(host: "192.0.2.30", port: 5900) == "192.0.2.30::5900")
        #expect(RemoteLaunch.viewerArgument(host: "fe80::1", port: 5901) == "[fe80::1]::5901")
    }
}

@Suite struct VNCViewerChoiceTests {
    @Test func perServerViewerOverridesDefault() {
        let access = VNCAccess(port: 5900, hasPassword: true, viewer: .realVNC)
        #expect(RemoteLaunch.viewer(for: access, default: .screenSharing) == .realVNC)
    }

    @Test func missingViewerUsesDefault() {
        let access = VNCAccess(port: 5900, hasPassword: false)
        #expect(RemoteLaunch.viewer(for: access, default: .realVNC) == .realVNC)
    }

    @Test func oldJSONWithoutViewerStillDecodes() throws {
        let json = #"{"port":5900,"hasPassword":true}"#
        let access = try JSONDecoder().decode(VNCAccess.self, from: Data(json.utf8))
        #expect(access.viewer == nil)
        #expect(access.port == 5900)
    }
}
