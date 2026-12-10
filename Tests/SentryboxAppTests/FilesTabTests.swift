import Foundation
import SentryboxCore
import Testing
@testable import Sentrybox

@MainActor final class FakeConnector: FilesConnector {
    var ensured: [UUID] = []
    var closed: [UUID] = []
    var failEnsure = false
    var masterAlive = false
    func hasMaster(for server: Server) async -> Bool { masterAlive }
    func ensureMaster(for server: Server) async throws {
        if failEnsure { throw RemoteFilesError.connectionLost }
        ensured.append(server.id)
    }
    func closeMaster(for server: Server) { closed.append(server.id) }
    func files(for server: Server) -> RemoteFiles { SFTPTransport(launch: SFTPCommand.local()) }
}

@MainActor @Suite(.serialized) struct FilesTabTests {
    func setup(hostKey: HostKeyStatus = .known) throws -> (AppModel, FakeConnector, Server, Server, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let linux = Server(name: "app", group: "", host: "127.0.0.1", os: .linux,
                           ssh: SSHAccess(port: 22, user: "deployer", auth: .key(path: "/k")))
        let win = Server(name: "Servidor 30", group: "", host: "127.0.0.2", os: .windows, vnc: VNCAccess(port: 5900, hasPassword: false))
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        try store.save([linux, win])
        let fake = FakeConnector()
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: fake,
                             hostKeyCheck: { _, _ in hostKey })
        return (model, fake, linux, win, { try? FileManager.default.removeItem(at: dir) })
    }

    @Test func openFilesAddsTabWithTitle() async throws {
        let (model, fake, linux, _, done) = try setup(); defer { done() }
        await model.openFiles(linux)
        #expect(model.tabs.count == 1)
        #expect(model.tabs[0].kind == .files(serverID: linux.id))
        #expect(model.tabs[0].title == "Archivos — app")
        #expect(model.selectedTabID == model.tabs[0].id)
        #expect(fake.ensured == [linux.id])
    }

    @Test func serversWithoutSSHHaveNoFiles() async throws {
        let (model, fake, _, win, done) = try setup(); defer { done() }
        await model.openFiles(win)
        #expect(model.tabs.isEmpty && fake.ensured.isEmpty)
    }

    @Test func closingLastFilesTabClosesMaster() async throws {
        let (model, fake, linux, _, done) = try setup(); defer { done() }
        await model.openFiles(linux)
        await model.openFiles(linux)
        model.closeTab(model.tabs[0].id)
        #expect(fake.closed.isEmpty)
        model.closeTab(model.tabs[0].id)
        #expect(fake.closed == [linux.id])
    }

    @Test func openTerminalKeepsMasterOpen() async throws {
        let (model, fake, linux, _, done) = try setup(); defer { done() }
        await model.openFiles(linux)
        model.tabs.append(TerminalTabItem(id: UUID(), kind: .ssh(serverID: linux.id), title: "app"))
        model.closeTab(model.tabs[0].id)
        #expect(fake.closed.isEmpty)
    }

    @Test func unknownHostKeyAsksForTerminal() async throws {
        let (model, fake, linux, _, done) = try setup(hostKey: .unknown(type: "ED25519", fingerprint: "x", keyLine: "y")); defer { done() }
        await model.openFiles(linux)
        #expect(model.tabs.isEmpty && fake.ensured.isEmpty)
        #expect(model.filesNeedsTerminal == linux.id)
    }

    @Test func connectionFailureShowsAlert() async throws {
        let (model, fake, linux, _, done) = try setup(); defer { done() }
        fake.failEnsure = true
        await model.openFiles(linux)
        #expect(model.tabs.isEmpty)
        #expect(model.alertMessage?.hasPrefix("No se pudo conectar con app") == true)
    }

    @Test func closingTabWithUnsavedEditorAsks() async throws {
        let (model, _, linux, _, done) = try setup(); defer { done() }
        await model.openFiles(linux)
        let tab = model.tabs[0]
        let files = model.filesSessions.session(for: tab, server: linux, model: model)
        let editor = EditorSession(path: "/x/.env", files: MemoryFilesStub())
        files.editor = editor
        #expect(!model.isTabDirty(tab.id))
        editor.text = "cambio"
        #expect(model.isTabDirty(tab.id))
        model.requestCloseTab(tab.id)
        #expect(model.tabs.count == 1 && model.pendingCloseTabID == tab.id)
        model.closeTab(tab.id)
        #expect(model.tabs.isEmpty)
    }

    @Test func closingCleanTabCloses() async throws {
        let (model, _, linux, _, done) = try setup(); defer { done() }
        await model.openFiles(linux)
        model.requestCloseTab(model.tabs[0].id)
        #expect(model.tabs.isEmpty && model.pendingCloseTabID == nil)
    }
}

/// Transporte que no hace nada (solo para crear un editor sin abrirlo).
final class MemoryFilesStub: RemoteFiles, @unchecked Sendable {
    func home() async throws -> String { "/" }
    func list(_ dir: String) async throws -> [RemoteEntry] { [] }
    func stat(_ path: String) async throws -> RemoteEntry? { nil }
    func download(_ path: String) async throws -> Data { Data() }
    func download(_ path: String, to local: URL) async throws {}
    func upload(_ data: Data, to path: String) async throws {}
    func upload(file local: URL, to path: String) async throws {}
    func rename(_ from: String, to: String) async throws {}
    func remove(_ path: String) async throws {}
    func removeRecursively(_ path: String) async throws {}
    func makeDirectory(_ path: String) async throws {}
    func chmod(_ path: String, mode: Int) async throws {}
    func isDirectory(_ path: String) async throws -> Bool { false }
}

/// 4. Si la maestra se perdió, la operación reabre la conexión una vez y reintenta.
@MainActor @Suite struct ReconnectingFilesTests {
    final class Flaky: RemoteFiles, @unchecked Sendable {
        var fails = 1
        var calls = 0
        func home() async throws -> String {
            calls += 1
            if fails > 0 { fails -= 1; throw RemoteFilesError.connectionLost }
            return "/home/u"
        }
        func list(_ dir: String) async throws -> [RemoteEntry] { [] }
        func stat(_ path: String) async throws -> RemoteEntry? { nil }
        func download(_ path: String) async throws -> Data { Data() }
        func download(_ path: String, to local: URL) async throws {}
        func upload(_ data: Data, to path: String) async throws {}
        func upload(file local: URL, to path: String) async throws {}
        func rename(_ from: String, to: String) async throws {}
        func remove(_ path: String) async throws {}
        func removeRecursively(_ path: String) async throws {}
        func makeDirectory(_ path: String) async throws {}
        func chmod(_ path: String, mode: Int) async throws {}
        func isDirectory(_ path: String) async throws -> Bool { false }
    }

    @Test func reconnectsOnceAndRetries() async throws {
        let inner = Flaky()
        var reconnects = 0
        let f = ReconnectingFiles(inner) { @MainActor in reconnects += 1 }
        #expect(try await f.home() == "/home/u")
        #expect(reconnects == 1 && inner.calls == 2)
        inner.fails = 2
        await #expect(throws: RemoteFilesError.connectionLost) { try await f.home() }
        #expect(reconnects == 2)
    }

    /// 6. Salir de la app con un archivo sin guardar pregunta antes.
    @Test func quittingWithUnsavedEditorAsks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("q-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let linux = Server(name: "app", group: "", host: "127.0.0.1", os: .linux,
                           ssh: SSHAccess(port: 22, user: "u", auth: .key(path: "/k")))
        let store = ServerStore(fileURL: dir.appendingPathComponent("s.json"))
        try store.save([linux])
        let model = AppModel(store: store, secrets: SecretVault(store: AppMemoryStore()), filesConnector: FakeConnector(),
                             hostKeyCheck: { _, _ in .known })
        #expect(model.shouldTerminate())
        await model.openFiles(linux)
        let tab = model.tabs[0]
        let editor = EditorSession(path: "/x", files: MemoryFilesStub())
        model.filesSessions.session(for: tab, server: linux, model: model).editor = editor
        editor.text = "cambio"
        #expect(!model.shouldTerminate())
        #expect(model.pendingCloseTabID == tab.id)
    }
}
