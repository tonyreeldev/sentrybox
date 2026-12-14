import Foundation
import SentryboxCore

enum MonitorState: Equatable {
    /// Nunca se consultó (sin conexión abierta).
    case idle
    case live
    /// Se perdió o se cerró la conexión: se muestra el último dato en gris.
    case offline
    case error(String)
}

enum MonitorWatchError: Error {
    case hostKeyUnconfirmed
}

/// Programa las lecturas del monitor: cada 5 s los servidores con conexión abierta o con el monitor encendido
/// desde la fila, y cada 60 s los vigilados.
/// Nunca dos lecturas a la vez por servidor; un servidor lento no frena a los demás.
@MainActor @Observable
final class MonitorCenter {
    private(set) var history: [UUID: MonitorHistory] = [:]
    private(set) var state: [UUID: MonitorState] = [:]
    private(set) var lastUpdate: [UUID: Date] = [:]
    /// Servidores con el monitor encendido desde el botón de la fila: conexión de fondo sin terminal, lectura cada 5 s.
    /// No se guarda: al cerrar la app se apaga.
    private(set) var peeking: Set<UUID> = []

    func setPeek(_ id: UUID, _ on: Bool) {
        if on { peeking.insert(id) } else { peeking.remove(id) }
    }

    /// Abre la maestra de un servidor vigilado (sin terminal). La pone AppModel.
    @ObservationIgnored var ensureMaster: @MainActor (Server) async throws -> Void = { _ in }
    /// Cierra la maestra que abrió «Vigilar» cuando ya no hace falta.
    @ObservationIgnored var closeMaster: @MainActor (Server) -> Void = { _ in }

    /// Sistema según el saludo SSH, y cómo corregir el guardado si no coincide (los pone AppModel).
    @ObservationIgnored var detectOS: @MainActor (Server) async -> ServerOS? = { _ in nil }
    @ObservationIgnored var fixOS: @MainActor (Server, ServerOS) -> Void = { _, _ in }
    @ObservationIgnored private var osChecked: Set<UUID> = []
    /// Resultado de cada lectura para las alertas: muestra, «no responde» o nil (error que no es de conexión).
    @ObservationIgnored var onResult: @MainActor (Server, AlertObservation?, Date) -> Void = { _, _, _ in }

    @ObservationIgnored private let reader: MonitorReading
    @ObservationIgnored private let liveInterval: TimeInterval
    @ObservationIgnored private let watchInterval: TimeInterval
    @ObservationIgnored private var lastAttempt: [UUID: Date] = [:]
    @ObservationIgnored private var running: [UUID: Task<Void, Never>] = [:]
    /// Maestras que abrió «Vigilar», con el servidor tal como era al abrirla (para cerrarla aunque luego se edite o borre).
    @ObservationIgnored private var watchMasters: [UUID: Server] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(reader: MonitorReading = MonitorReader(), liveInterval: Duration = .seconds(5), watchInterval: Duration = .seconds(60)) {
        self.reader = reader
        self.liveInterval = Self.seconds(liveInterval)
        self.watchInterval = Self.seconds(watchInterval)
    }

    static func seconds(_ d: Duration) -> TimeInterval {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    func tick(servers: [Server], live: Set<UUID>, now: Date) async {
        // Maestras de «Vigilar» que sobran: servidor borrado, sin SSH, con otra dirección, o ya sin vigilar ni conexión.
        let byID = Dictionary(servers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Monitor de la fila de un servidor borrado o sin SSH: se apaga.
        peeking = peeking.filter { byID[$0]?.ssh != nil }
        for (id, opened) in watchMasters {
            let current = byID[id]
            let changed = current?.host != opened.host || current?.ssh?.port != opened.ssh?.port || current?.ssh?.user != opened.ssh?.user
            if changed || (current?.watch == false && !live.contains(id) && !peeking.contains(id)) {
                watchMasters[id] = nil
                closeMaster(opened)
            }
        }
        for server in servers where server.ssh != nil {
            let id = server.id, isLive = live.contains(id), isPeek = peeking.contains(id)
            if !isLive, !isPeek, !server.watch {
                if state[id] == .live { state[id] = .offline }
                continue
            }
            guard running[id] == nil else { continue }
            let interval = isLive || isPeek ? liveInterval : watchInterval
            if let last = lastAttempt[id], now.timeIntervalSince(last) < interval - 0.05 { continue }
            lastAttempt[id] = now
            let needsMaster = !isLive
            running[id] = Task { [weak self] in
                await self?.poll(server, ensuringMaster: needsMaster, now: now)
                self?.running[id] = nil
            }
        }
    }

    private func poll(_ server: Server, ensuringMaster: Bool, now: Date) async {
        let id = server.id
        var server = server
        // Antes de la primera lectura: el sistema según el saludo SSH (un Windows guardado como Linux recibiría
        // el script de sh, que se queda colgado en PowerShell y agota las sesiones del servidor).
        if osChecked.insert(id).inserted, let os = await detectOS(server), os != server.os {
            fixOS(server, os)
            server.os = os
        }
        if ensuringMaster {
            do {
                try await ensureMaster(server)
                watchMasters[id] = server
            } catch MonitorWatchError.hostKeyUnconfirmed {
                peeking.remove(id)
                state[id] = .error("Confirma la huella abriendo una terminal")
                onResult(server, nil, now)
                return
            } catch {
                // Sin conexión: el monitor de la fila se apaga (no reintenta cada 5 s); «Vigilar» sí sigue.
                peeking.remove(id)
                state[id] = .offline
                onResult(server, .unreachable, now)
                return
            }
        }
        do {
            let sample = try await reader.read(server)
            history[id, default: MonitorHistory()].append(sample)
            lastUpdate[id] = now
            state[id] = .live
            onResult(server, .sample(sample), now)
        } catch let e as MonitorError {
            switch e {
            case .noConnection, .timedOut:
                state[id] = .offline
                onResult(server, .unreachable, now)
            case .failed(let m), .badOutput(let m):
                state[id] = .error(m)
                onResult(server, nil, now)
            }
        } catch {
            state[id] = .error(error.localizedDescription)
            onResult(server, nil, now)
        }
    }

    /// Historia inicial (modo demostración).
    func seed(_ id: UUID, samples: [MonitorSample], at now: Date) {
        var h = MonitorHistory()
        samples.forEach { h.append($0) }
        history[id] = h
        lastUpdate[id] = now
        lastAttempt[id] = now
        state[id] = .live
    }

    /// Espera las lecturas en curso (pruebas).
    func drain() async {
        while let task = running.values.first { await task.value }
    }

    func settle(_ id: UUID) async { await running[id]?.value }

    func start(model: AppModel) {
        guard loop == nil else { return }
        loop = Task { [weak self, weak model] in
            while !Task.isCancelled {
                guard let self, let model else { return }
                await self.tick(servers: model.servers, live: model.liveServerIDs, now: Date())
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Al salir de la app: cierra las maestras de «Vigilar» y del monitor de la fila (usan ControlPersist=yes y quedarían abiertas).
    func stop() {
        loop?.cancel()
        loop = nil
        for opened in watchMasters.values { closeMaster(opened) }
        watchMasters.removeAll()
        peeking.removeAll()
    }
}
