import Foundation
import Testing
@testable import Sentrybox
@testable import SentryboxCore

actor CallLog { var calls: [String] = []; func add(_ s: String) { calls.append(s) } }

@MainActor @Suite(.serialized) struct FormOSDetectionTests {
    func model(_ log: CallLog, answer: ServerOS?) throws -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let m = AppModel(store: ServerStore(fileURL: dir.appendingPathComponent("servers.json")),
                         secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(), notifier: FakeNotifier())
        m.osDetector = { host, port in await log.add("\(host):\(port)"); return answer }
        return m
    }

    @Test func detectsWindowsFromBanner() async throws {
        let log = CallLog(), m = try model(log, answer: .windows)
        #expect(await m.detectSystem(host: " 192.0.2.7 ", port: 2222, proxyJump: nil) == .windows)
        #expect(await log.calls == ["192.0.2.7:2222"])
    }

    @Test func skipsEmptyHostAndBastion() async throws {
        let log = CallLog(), m = try model(log, answer: .windows)
        #expect(await m.detectSystem(host: "  ", port: 22, proxyJump: nil) == nil)
        #expect(await m.detectSystem(host: "192.0.2.7", port: 22, proxyJump: "bastion") == nil)
        #expect(await log.calls.isEmpty)
    }

    @Test func manualChoiceWins() {
        #expect(ServerForm.resolvedOS(detected: .windows, current: .linux, userChose: false) == .windows)
        #expect(ServerForm.resolvedOS(detected: .windows, current: .linux, userChose: true) == .linux)
        #expect(ServerForm.resolvedOS(detected: nil, current: .linux, userChose: false) == .linux)
    }
}
