import Foundation
import SentryboxCore

/// Filtros de la sección «En línea» de Inicio.
enum FleetFilter: Hashable {
    case all, alerts, windows, linux
}

/// Orden de las tarjetas de «En línea».
enum FleetSort: String, CaseIterable, Identifiable {
    case priority, name, latency
    var id: String { rawValue }
    var label: String {
        switch self {
        case .priority: "Prioridad / uso"
        case .name: "Nombre A–Z"
        case .latency: "Mayor latencia"
        }
    }
}

/// Algo que revisar en un servidor que sí responde: uso alto o latencia alta.
struct FleetIssue: Equatable {
    let text: String
    let level: MetricLevel
}

/// Cálculos del panel de Inicio (separados de la vista para probarlos).
enum Fleet {
    /// Latencia a partir de la cual se avisa, y a partir de la cual es crítica.
    static let slowMs = 100
    static let criticalMs = 120

    /// Avisos en el orden en que se muestran: latencia, disco, RAM, CPU.
    static func issues(sample: MonitorSample?, latencyMs: Int?) -> [FleetIssue] {
        var list: [FleetIssue] = []
        if let ms = latencyMs, ms >= slowMs {
            list.append(FleetIssue(text: "\(ms) ms", level: ms >= criticalMs ? .critical : .warning))
        }
        guard let s = sample else { return list }
        let metrics: [(String, Double?)] = [("DISCO", s.fullestDisk?.percent), ("RAM", Optional(s.memPercent)), ("CPU", s.cpuPercent)]
        for (label, value) in metrics {
            guard let value else { continue }
            let level = MetricLevel.of(value)
            if level != .normal { list.append(FleetIssue(text: "\(label) \(Int(value.rounded()))%", level: level)) }
        }
        return list
    }

    /// El aviso más grave (normal si no hay ninguno).
    static func level(_ issues: [FleetIssue]) -> MetricLevel {
        if issues.contains(where: { $0.level == .critical }) { return .critical }
        if issues.contains(where: { $0.level == .warning }) { return .warning }
        return .normal
    }

    static func matches(_ server: Server, _ filter: FleetFilter, issues: [FleetIssue]) -> Bool {
        switch filter {
        case .all: true
        case .alerts: !issues.isEmpty
        case .windows: server.os == .windows
        case .linux: server.os == .linux
        }
    }

    /// Mayor uso de CPU, RAM o disco (para ordenar por prioridad).
    static func peakUsage(_ sample: MonitorSample?) -> Double {
        guard let s = sample else { return -1 }
        return [s.cpuPercent, s.memPercent, s.fullestDisk?.percent ?? 0].max() ?? 0
    }

    /// Servidores en línea, filtrados y ordenados.
    static func entries(_ servers: [Server], status: (Server) -> ServerStatus, sample: (Server) -> MonitorSample?,
                        filter: FleetFilter, sort: FleetSort) -> [Server] {
        struct Row { let server: Server; let issues: [FleetIssue]; let latency: Int?; let sample: MonitorSample? }
        let rows = servers.compactMap { server -> Row? in
            let st = status(server)
            guard st.isOnline else { return nil }
            let latency: Int? = if case .online(let ms) = st { ms } else { nil }
            let s = sample(server)
            return Row(server: server, issues: issues(sample: s, latencyMs: latency), latency: latency, sample: s)
        }.filter { matches($0.server, filter, issues: $0.issues) }
        let byName: (Row, Row) -> Bool = { $0.server.name.localizedCaseInsensitiveCompare($1.server.name) == .orderedAscending }
        func rank(_ r: Row) -> Int {
            switch level(r.issues) {
            case .critical: 0
            case .warning: 1
            case .normal: r.sample == nil ? 3 : 2
            }
        }
        let sorted: [Row] = switch sort {
        case .name: rows.sorted(by: byName)
        case .latency: rows.sorted { a, b in
            if a.latency != b.latency { return (a.latency ?? -1) > (b.latency ?? -1) }
            return byName(a, b)
        }
        case .priority: rows.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if peakUsage(a.sample) != peakUsage(b.sample) { return peakUsage(a.sample) > peakUsage(b.sample) }
            return byName(a, b)
        }
        }
        return sorted.map(\.server)
    }

    /// «95,8 % operativo».
    static func operational(online: Int, total: Int) -> String {
        guard total > 0 else { return "—" }
        let pct = Double(online) / Double(total) * 100
        return pct.formatted(.number.precision(.fractionLength(pct == pct.rounded() ? 0 : 1)).locale(Locale(identifier: "es_ES")))
            + " % operativo"
    }

    /// «hace 12 s», «hace 14 min», «hace 3 h».
    static func ago(_ date: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "hace \(s) s" }
        if s < 3600 { return "hace \(s / 60) min" }
        return "hace \(s / 3600) h"
    }
}

/// Etiqueta de la derecha en la lista lateral.
struct SidebarBadge: Equatable {
    enum Tone: Equatable { case danger, warning, neutral, muted }
    let text: String
    let tone: Tone

    /// Sin respuesta → «Sin señal»; con avisos → el más grave («Disco 94%», «133 ms»); SSH cuyo monitor falló →
    /// «Sin monitor»; si no, la latencia; mientras se comprueba, «…».
    static func of(status: ServerStatus, issues: [FleetIssue], monitorFailed: Bool) -> SidebarBadge {
        switch status {
        case .offline: return SidebarBadge(text: "Sin señal", tone: .danger)
        case .checking: return SidebarBadge(text: "…", tone: .muted)
        case .online(let ms):
            if let worst = issues.first(where: { $0.level == .critical }) ?? issues.first {
                return SidebarBadge(text: worst.text.capitalizedFirstWord, tone: worst.level == .critical ? .danger : .warning)
            }
            if monitorFailed { return SidebarBadge(text: "Sin monitor", tone: .muted) }
            return SidebarBadge(text: ms.map { "\($0) ms" } ?? "En línea", tone: .neutral)
        }
    }
}

private extension String {
    /// «DISCO 94%» → «Disco 94%».
    var capitalizedFirstWord: String {
        guard let space = firstIndex(of: " ") else { return self }
        let word = self[..<space]
        guard word.allSatisfy(\.isUppercase) else { return self }
        return word.prefix(1) + word.dropFirst().lowercased() + self[space...]
    }
}
