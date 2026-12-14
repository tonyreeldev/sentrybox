import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

/// Actualizador con apps falsas en una carpeta temporal: canal y descarga por file://, sin red.
@MainActor @Suite(.serialized) struct UpdaterTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sb-updater-\(UUID())")

    func makeApp(at dir: URL, version: String, id: String = "dev.tonyreel.sentrybox") throws -> URL {
        let app = dir.appendingPathComponent("SentryBox.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version,
                                    "CFBundleExecutable": "Sentrybox", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    /// Publica una «release» local: zip con la app y JSON como el de GitHub. Devuelve la URL del canal.
    func publish(version: String, appVersion: String? = nil, id: String = "dev.tonyreel.sentrybox") throws -> URL {
        let pub = root.appendingPathComponent("release-\(UUID())")
        let app = try makeApp(at: pub, version: appVersion ?? version, id: id)
        let zip = pub.appendingPathComponent("SentryBox.zip")
        let r = try ProcessRunner.runSync("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path], timeout: .seconds(20))
        #expect(r.status == 0)
        let json = """
        {"tag_name":"v\(version)","draft":false,"prerelease":false,"body":"x","html_url":"https://x",
         "assets":[{"name":"SentryBox.zip","browser_download_url":"\(zip.absoluteString)"}]}
        """
        let feed = pub.appendingPathComponent("latest.json")
        try json.write(to: feed, atomically: true, encoding: .utf8)
        return feed
    }

    func updater(feed: URL, signatureOK: Bool = true) throws -> Updater {
        let installed = try makeApp(at: root.appendingPathComponent("Applications"), version: "1.0.3")
        let u = Updater(bundle: Bundle(url: installed)!, defaults: UserDefaults(suiteName: "sb-upd-\(UUID())")!,
                        feedURL: feed, stagingRoot: root.appendingPathComponent("staging"), requireAppBundle: false)
        u.verifySignature = { _ in signatureOK }
        return u
    }

    @Test func downloadsVerifiesAndInstallsOnQuit() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u = try updater(feed: try publish(version: "1.0.4"))
        await u.check()
        guard case .ready(let release, let staged) = u.state else { Issue.record("estado: \(u.state)"); return }
        #expect(release.version == AppVersion("1.0.4")!)
        #expect(Bundle(url: staged)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.0.4")
        var launched: URL?
        u.launchInstaller = { launched = $0 }
        #expect(u.installOnQuit())
        let script = try String(contentsOf: try #require(launched), encoding: .utf8)
        #expect(script.contains(staged.path) && script.contains(u.bundleURL.path))
    }

    @Test func sameVersionIsUpToDateAndNothingInstalls() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u = try updater(feed: try publish(version: "1.0.3"))
        await u.check()
        if case .upToDate = u.state {} else { Issue.record("estado: \(u.state)") }
        var launched = false
        u.launchInstaller = { _ in launched = true }
        #expect(!u.installOnQuit() && !launched)
    }

    @Test func rejectsForeignSignature() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u = try updater(feed: try publish(version: "1.0.4"), signatureOK: false)
        await u.check()
        #expect(u.state == .failed(Updater.UpdateError.signature.localizedDescription))
        #expect(!FileManager.default.fileExists(atPath: u.stagingRoot.appendingPathComponent("1.0.4").path))
    }

    @Test func rejectsWrongVersionOrOtherApp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u1 = try updater(feed: try publish(version: "1.0.4", appVersion: "1.0.2"))
        await u1.check()
        #expect(u1.state == .failed(Updater.UpdateError.wrongApp.localizedDescription))
        let u2 = try updater(feed: try publish(version: "1.0.4", id: "otra.app"))
        await u2.check()
        #expect(u2.state == .failed(Updater.UpdateError.wrongApp.localizedDescription))
    }

    @Test func enabledIsStoredAndDefaultsOn() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u = try updater(feed: root.appendingPathComponent("nada.json"))
        #expect(u.enabled)
        u.enabled = false
        #expect(!u.enabled)
    }

    @Test func missingFeedFails() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let u = try updater(feed: root.appendingPathComponent("nada.json"))
        await u.check()
        if case .failed = u.state {} else { Issue.record("estado: \(u.state)") }
    }
}
