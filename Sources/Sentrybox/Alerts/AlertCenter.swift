import Foundation
import SentryboxCore

/// Avisos de los servidores con «Vigilar»: alimenta el menú de la barra y envía las notificaciones.
@MainActor @Observable
final class AlertCenter {
    var silenced = false
    private(set) var active: [UUID: [AlertKind: ActiveAlert]] = [:]
    @ObservationIgnored private var engines: [UUID: AlertEngine] = [:]
    @ObservationIgnored let notifier: Notifier

    init(notifier: Notifier) { self.notifier = notifier }

    /// El usuario negó las notificaciones: los avisos solo se ven en el menú.
    var notificationsDisabled: Bool { notifier.permitted == false }

    /// Lo peor que hay: crítico si hay algún aviso activo.
    var worst: MetricLevel? { active.values.contains { !$0.isEmpty } ? .critical : nil }

    func handle(_ server: Server, _ o: AlertObservation?, now: Date) {
        guard server.watch, server.ssh != nil, let o else { return }
        var engine = engines[server.id] ?? AlertEngine()
        let events = engine.observe(o, now: now)
        // Sin permiso (nil o negado) se intenta igual: macOS descarta la notificación si está negada.
        for e in events where engine.notifiable(e, now: now) && !silenced && notifier.permitted != false {
            let kind: AlertKind = switch e { case .started(let k, _), .resolved(let k, _): k }
            notifier.post(id: "\(server.id.uuidString)-\(kind.rawValue)", title: AlertText.title(server: server.name),
                          body: AlertText.body(e, now: now), serverID: server.id)
        }
        engines[server.id] = engine
        let current = engine.active
        if active[server.id] != (current.isEmpty ? nil : current) { active[server.id] = current.isEmpty ? nil : current }
    }

    func refreshPermission() async { await notifier.refresh() }

    struct Row: Identifiable {
        let server: Server
        let alert: ActiveAlert
        var id: String { "\(server.id.uuidString)-\(alert.kind.rawValue)" }
    }

    /// Avisos activos de esos servidores, en orden, con un id único por servidor y tipo.
    func rows(for servers: [Server]) -> [Row] {
        servers.flatMap { s in
            (active[s.id] ?? [:]).values.sorted { $0.kind.rawValue < $1.kind.rawValue }.map { Row(server: s, alert: $0) }
        }
    }

    /// Quita, sin notificar, los avisos de servidores que ya no se vigilan (o se borraron).
    func prune(watched: Set<UUID>) {
        for id in Set(engines.keys).union(active.keys) where !watched.contains(id) {
            engines[id] = nil
            active[id] = nil
        }
    }
}
