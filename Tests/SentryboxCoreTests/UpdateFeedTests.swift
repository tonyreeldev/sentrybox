import Foundation
import Testing
@testable import SentryboxCore

@Suite struct UpdateFeedTests {
    @Test func versionsCompareNumerically() {
        #expect(AppVersion("v1.0.10")! > AppVersion("1.0.9")!)
        #expect(AppVersion("1.1")! > AppVersion("1.0.9")!)
        #expect(AppVersion("1.0")! == AppVersion("1.0.0")!)
        #expect(AppVersion("1.0.3")!.description == "1.0.3")
        #expect(AppVersion("abc") == nil && AppVersion("1..2") == nil && AppVersion("") == nil && AppVersion("1.-2") == nil)
    }

    func json(tag: String = "v1.0.4", draft: Bool = false, pre: Bool = false, asset: String = "SentryBox.zip",
              url: String = "https://github.com/tonyreeldev/sentrybox/releases/download/v1.0.4/SentryBox.zip") -> Data {
        """
        {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(pre),"body":"Novedades","html_url":"https://github.com/x",
         "assets":[{"name":"otro.txt","browser_download_url":"https://x/otro.txt"},
                   {"name":"\(asset)","browser_download_url":"\(url)"}]}
        """.data(using: .utf8)!
    }

    @Test func parsesLatestRelease() throws {
        let r = try #require(UpdateFeed.parse(json()))
        #expect(r.version == AppVersion("1.0.4")! && r.assetURL.lastPathComponent == "SentryBox.zip" && r.notes == "Novedades")
        #expect(UpdateFeed.isNewer(r, than: AppVersion("1.0.3")!))
        #expect(!UpdateFeed.isNewer(r, than: AppVersion("1.0.4")!))
        #expect(!UpdateFeed.isNewer(r, than: AppVersion("1.1")!))
    }

    @Test func rejectsDraftsPrereleasesBadTagsMissingZipAndPlainHTTP() {
        #expect(UpdateFeed.parse(json(draft: true)) == nil)
        #expect(UpdateFeed.parse(json(pre: true)) == nil)
        #expect(UpdateFeed.parse(json(tag: "ultima")) == nil)
        #expect(UpdateFeed.parse(json(asset: "Otra.zip")) == nil)
        #expect(UpdateFeed.parse(json(url: "http://x/SentryBox.zip")) == nil)
        #expect(UpdateFeed.parse(Data("no es json".utf8)) == nil)
    }

    /// El script de verdad: reemplaza la app de una carpeta temporal cuando el proceso termina.
    @Test func installScriptSwapsBundleAfterProcessExits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-upd-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("Apps/Mi App.app"), staged = dir.appendingPathComponent("staged/Mi App.app")
        for (url, text) in [(target, "vieja"), (staged, "nueva")] {
            try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try text.write(to: url.appendingPathComponent("Contents/version"), atomically: true, encoding: .utf8)
        }
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["1"]
        try sleeper.run()
        let script = dir.appendingPathComponent("instalar.sh")
        try UpdateInstallScript.make(pid: sleeper.processIdentifier, staged: staged.path, target: target.path, relaunch: false)
            .write(to: script, atomically: true, encoding: .utf8)
        let r = try ProcessRunner.runSync("/bin/bash", [script.path], timeout: .seconds(20))
        #expect(r.status == 0)
        #expect(try String(contentsOf: target.appendingPathComponent("Contents/version"), encoding: .utf8) == "nueva")
        #expect(!FileManager.default.fileExists(atPath: target.path + ".anterior"))
        #expect(!FileManager.default.fileExists(atPath: staged.path))
        #expect(!FileManager.default.fileExists(atPath: script.path))
    }
}
