import Foundation
import SentryboxCore

/// Modo demostración (`SENTRYBOX_DEMO=1`): servidores ficticios en una carpeta temporal y un monitor simulado.
/// No lee ni escribe la lista real ni el Llavero, y no se conecta a nada. Sirve para las capturas del README.
extension AppModel {
    static var demoRequested: Bool { ProcessInfo.processInfo.environment["SENTRYBOX_DEMO"] == "1" }

    static func demo(now: Date = Date()) -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ServerStore(fileURL: dir.appendingPathComponent("servers.json"))
        let servers = DemoData.servers
        try? store.save(servers)
        let model = AppModel(store: store, secrets: SecretVault(store: DemoSecretStore()), filesConnector: DemoConnector(),
                             monitorReader: DemoReader(), notifier: DemoNotifier(), hostKeyCheck: { _, _ in .known })
        model.isDemo = true
        model.monitor.detectOS = { _ in nil }
        model.osDetector = { _, _ in nil }
        model.demoLive = Set(servers.filter { DemoData.live.contains($0.name) }.map(\.id))
        for server in servers {
            model.health[server.id] = ServerHealth(reachable: server.name != DemoData.offline,
                                                   sshPortOpen: server.ssh != nil && server.name != DemoData.offline,
                                                   latencyMs: server.name == DemoData.offline ? nil : 3 + abs(server.name.hashValue % 30))
            guard server.ssh != nil else { continue }
            // Diez minutos de historia (una muestra cada 5 s) para que las gráficas tengan forma.
            let samples = (0..<120).map { i in DemoReader.sample(for: server, at: now.addingTimeInterval(Double(i - 119) * 5)) }
            model.monitor.seed(server.id, samples: samples, at: now)
            if server.watch {
                for s in samples.suffix(2) { model.alerts.handle(server, .sample(s), now: s.date) }
            }
        }
        let pick = ProcessInfo.processInfo.environment["SENTRYBOX_DEMO_SELECT"] ?? "web-01"
        model.selectedServerID = servers.first { $0.name == pick }?.id
        return model
    }
}

enum DemoData {
    static let live: Set<String> = ["web-01", "api-02"]
    static let offline = "recepción"

    static var servers: [Server] {
        let deploy = SSHAccess(user: "deploy", auth: .agent)
        return [
            Server(name: "web-01", group: "Producción", host: "192.0.2.10", os: .linux, ssh: deploy, watch: true),
            Server(name: "db-01", group: "Producción", host: "192.0.2.11", os: .linux, ssh: deploy, watch: true),
            Server(name: "erp-win", group: "Producción", host: "192.0.2.20", os: .windows,
                   ssh: SSHAccess(user: "admin", auth: .agent), rdp: RDPAccess(user: "admin"), watch: true),
            Server(name: "api-02", group: "Producción", host: "192.0.2.12", os: .linux, ssh: deploy),
            Server(name: "staging", group: "Pruebas", host: "198.51.100.5", os: .linux, ssh: deploy),
            Server(name: "qa-windows", group: "Pruebas", host: "198.51.100.8", os: .windows,
                   vnc: VNCAccess(hasPassword: true), rdp: RDPAccess(user: "qa")),
            Server(name: "nas", group: "Oficina", host: "192.0.2.30", os: .linux, ssh: SSHAccess(user: "admin", auth: .agent)),
            Server(name: "recepción", group: "Oficina", host: "192.0.2.31", os: .windows, vnc: VNCAccess(hasPassword: true)),
        ]
    }
}

/// Lecturas simuladas: cada servidor tiene su carga típica con algo de variación.
actor DemoReader: MonitorReading {
    func read(_ server: Server) async throws -> MonitorSample { Self.sample(for: server, at: Date()) }

    static func sample(for server: Server, at date: Date) -> MonitorSample {
        let t = date.timeIntervalSince1970
        let seed = Double(server.name.unicodeScalars.reduce(0) { $0 + Int($1.value) })
        func wave(_ base: Double, _ amp: Double, _ period: Double) -> Double {
            min(99, max(1, base + amp * sin(t / period + seed) + Double.random(in: -amp / 3...amp / 3)))
        }
        let gb: Int64 = 1_073_741_824
        let windows = server.os == .windows
        let (cpu, ram, disk): (Double, Double, Double) = switch server.name {
        case "web-01": (wave(38, 14, 40), wave(62, 4, 90), 93)
        case "db-01": (wave(55, 20, 25), wave(81, 3, 120), 71)
        case "erp-win": (wave(24, 10, 35), wave(68, 5, 100), 58)
        case "api-02": (wave(17, 8, 30), wave(44, 3, 80), 39)
        default: (wave(8, 4, 50), wave(30, 2, 100), 47)
        }
        let memTotal = (windows ? 32 : 16) * gb
        let diskTotal = (windows ? 500 : 200) * gb
        var disks = [DiskUsage(name: windows ? "C:" : "/", total: diskTotal, used: Int64(Double(diskTotal) * disk / 100))]
        if server.name == "db-01" { disks.append(DiskUsage(name: "/var/lib/postgresql", total: 1000 * gb, used: 412 * gb)) }
        let names = windows ? ["sqlservr", "w3wp", "MsMpEng", "svchost", "explorer", "powershell", "lsass"]
                            : ["node", "postgres", "nginx", "dockerd", "systemd", "sshd", "cron"]
        let processes = names.enumerated().map { i, n in
            ProcessUsage(pid: 400 + i * 137, name: n, cpuPercent: max(0, cpu / Double(i + 2) + Double.random(in: 0...1)),
                         memory: Int64(Double(memTotal) * ram / 100 / Double(i + 3)))
        }.sorted { $0.cpuPercent > $1.cpuPercent }
        return MonitorSample(date: date, cpuPercent: cpu, cores: windows ? 8 : 4, memTotal: memTotal,
                             memUsed: Int64(Double(memTotal) * ram / 100), swapPercent: windows ? nil : 2,
                             disks: disks, load: windows ? nil : [cpu / 25, cpu / 28, cpu / 30],
                             uptime: 86_400 * 37 + seed * 600,
                             system: windows ? "Microsoft Windows Server 2022 Standard" : "Ubuntu 24.04.1 LTS",
                             processes: processes, processesApproximate: false)
    }
}

/// Secretos en memoria: el modo demostración nunca toca el Llavero.
final class DemoSecretStore: SecretStore, @unchecked Sendable {
    private var items: [String: String] = [:]
    private let lock = NSLock()
    func get(_ account: String) throws -> String? { lock.withLock { items[account] } }
    func set(_ secret: String, for account: String) throws { lock.withLock { items[account] = secret } }
    func delete(_ account: String) throws { lock.withLock { items[account] = nil } }
    func accounts() throws -> [String] { lock.withLock { Array(items.keys) } }
}

/// Sin notificaciones reales en la demostración.
@MainActor final class DemoNotifier: Notifier {
    var permitted: Bool? = true
    func requestPermission() async -> Bool { true }
    func refresh() async {}
    func post(id: String, title: String, body: String, serverID: UUID) {}
}

/// Conexiones simuladas: la «maestra» siempre está y Archivos no está disponible.
@MainActor final class DemoConnector: FilesConnector {
    func ensureMaster(for server: Server) async throws {}
    func hasMaster(for server: Server) async -> Bool { true }
    func closeMaster(for server: Server) {}
    func files(for server: Server) -> RemoteFiles { DemoNoFiles() }
}

struct DemoNoFiles: RemoteFiles {
    func home() async throws -> String { throw RemoteFilesError.noSFTP }
    func list(_ dir: String) async throws -> [RemoteEntry] { throw RemoteFilesError.noSFTP }
    func stat(_ path: String) async throws -> RemoteEntry? { throw RemoteFilesError.noSFTP }
    func download(_ path: String) async throws -> Data { throw RemoteFilesError.noSFTP }
    func download(_ path: String, to local: URL) async throws { throw RemoteFilesError.noSFTP }
    func upload(_ data: Data, to path: String) async throws { throw RemoteFilesError.noSFTP }
    func upload(file local: URL, to path: String) async throws { throw RemoteFilesError.noSFTP }
    func rename(_ from: String, to: String) async throws { throw RemoteFilesError.noSFTP }
    func remove(_ path: String) async throws { throw RemoteFilesError.noSFTP }
    func removeRecursively(_ path: String) async throws { throw RemoteFilesError.noSFTP }
    func makeDirectory(_ path: String) async throws { throw RemoteFilesError.noSFTP }
    func chmod(_ path: String, mode: Int) async throws { throw RemoteFilesError.noSFTP }
    func isDirectory(_ path: String) async throws -> Bool { throw RemoteFilesError.noSFTP }
}
