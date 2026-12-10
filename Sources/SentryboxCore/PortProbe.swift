import Foundation
import Network

public enum ProbeResult: Equatable, Sendable {
    case open
    case refused
    case timeout
    case unreachable(String)
}

public enum PortProbe {
    /// true si se puede abrir una conexión TCP antes del plazo.
    public static func isOpen(host: String, port: Int, timeout: Duration = .seconds(3)) async -> Bool {
        await probe(host: host, port: port, timeout: timeout) == .open
    }

    public static func probe(host: String, port: Int, timeout: Duration = .seconds(3)) async -> ProbeResult {
        await connect(host: host, port: port, timeout: timeout, readBanner: false).0
    }

    /// Conecta y, si se pide, lee lo primero que envía el servidor (saludo SSH o VNC).
    public static func connect(host: String, port: Int, timeout: Duration = .seconds(3),
                               readBanner: Bool) async -> (ProbeResult, Data) {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            return (.unreachable("puerto inválido"), Data())
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "sentrybox.probe")
        return await withCheckedContinuation { (cont: CheckedContinuation<(ProbeResult, Data), Never>) in
            let once = Once(cont)
            once.onFinish = { connection.cancel() }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard readBanner else { once.finish((.open, Data())); return }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 256) { data, _, _, _ in
                        once.finish((.open, data ?? Data()))
                    }
                case .waiting(let error), .failed(let error):
                    once.finish((result(for: error), Data()))
                case .cancelled: once.finish((.timeout, Data()))
                default: break
                }
            }
            connection.start(queue: queue)
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            queue.asyncAfter(deadline: .now() + seconds) { once.finish((.timeout, Data())) }
            if readBanner {
                // Si conectó pero el servidor no dice nada, se devuelve abierto sin saludo.
                queue.asyncAfter(deadline: .now() + seconds + 2) { once.finish((.open, Data())) }
            }
        }
    }

    private static func result(for error: NWError) -> ProbeResult {
        if case .posix(let code) = error {
            switch code {
            case .ECONNREFUSED: return .refused
            case .ETIMEDOUT: return .timeout
            default: return .unreachable(String(cString: strerror(code.rawValue)))
            }
        }
        return .unreachable(error.localizedDescription)
    }

    private final class Once<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<Value, Never>?
        var onFinish: (() -> Void)?
        init(_ cont: CheckedContinuation<Value, Never>) { self.cont = cont }
        func finish(_ value: Value) {
            lock.lock()
            let c = cont
            cont = nil
            lock.unlock()
            guard let c else { return }
            onFinish?()
            c.resume(returning: value)
        }
    }
}

public struct ServerHealth: Equatable, Sendable {
    public var reachable: Bool
    public var sshPortOpen: Bool
    /// Tiempo en abrir la conexión TCP al puerto principal (solo si respondió).
    public var latencyMs: Int?

    public init(reachable: Bool, sshPortOpen: Bool, latencyMs: Int? = nil) {
        self.reachable = reachable
        self.sshPortOpen = sshPortOpen
        self.latencyMs = latencyMs
    }
}

/// Lo que se muestra de cada servidor en la lista y en su detalle.
public enum ServerStatus: Equatable, Sendable {
    case checking
    case online(latencyMs: Int?)
    case offline

    public init(health: ServerHealth?, sessionOpen: Bool) {
        if sessionOpen, health?.reachable != true { self = .online(latencyMs: nil); return }
        guard let health else { self = .checking; return }
        self = health.reachable ? .online(latencyMs: health.latencyMs) : .offline
    }

    public var isOnline: Bool { if case .online = self { true } else { false } }

    public var label: String {
        switch self {
        case .checking: "Comprobando…"
        case .online(let ms?): "En línea · \(ms) ms"
        case .online(nil): "En línea"
        case .offline: "Sin respuesta"
        }
    }
}

public enum HealthCheck {
    public typealias Probe = @Sendable (String, Int) async -> Bool

    /// reachable = responde el puerto principal; sshPortOpen = responde SSH (el configurado, o 22 si no hay).
    public static func check(_ server: Server,
                             probe: Probe = { await PortProbe.isOpen(host: $0, port: $1) }) async -> ServerHealth {
        let primary = server.primaryPort ?? 22
        let clock = ContinuousClock()
        let start = clock.now
        let reachable = await probe(server.host, primary)
        let elapsed = clock.now - start
        let latency = reachable ? Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) : nil
        let sshPort = server.ssh?.port ?? 22
        let sshOpen = sshPort == primary ? reachable : await probe(server.host, sshPort)
        return ServerHealth(reachable: reachable, sshPortOpen: sshOpen, latencyMs: latency)
    }
}
