import Foundation

public enum AlertKind: String, CaseIterable, Sendable {
    case disk, cpu, ram, unreachable
}

public struct ActiveAlert: Equatable, Sendable {
    public var kind: AlertKind
    /// Desde cuándo se cumple la condición (para CPU/RAM y «no responde», el inicio del episodio).
    public var since: Date
    /// «/data al 94 % (12 GB libres)», «95 %»; vacío en «no responde».
    public var detail: String
}

public enum AlertEvent: Equatable, Sendable {
    case started(AlertKind, ActiveAlert)
    case resolved(AlertKind, detail: String)
}

public enum AlertObservation: Sendable {
    case sample(MonitorSample)
    /// Sin conexión, tiempo agotado o la conexión de «Vigilar» no abre.
    case unreachable
}

/// Decide cuándo empieza y cuándo termina cada aviso de un servidor, a partir de sus lecturas en el tiempo.
public struct AlertEngine: Sendable {
    public static let diskStart = 90.0, diskEnd = 85.0
    public static let loadStart = 90.0, loadEnd = 80.0
    public static let sustained: TimeInterval = 300
    public static let unreachableAfter: TimeInterval = 180
    public static let renotify: TimeInterval = 1800
    /// Más de esto entre dos observaciones es un hueco (Mac dormida): reinicia lo «sostenido».
    public static let maxGap: TimeInterval = 150

    public private(set) var active: [AlertKind: ActiveAlert] = [:]
    private var highSince: [AlertKind: Date] = [:]
    private var lastObservation: Date?
    private var lastNotifiedStart: [AlertKind: Date] = [:]
    private var episodeNotified: [AlertKind: Bool] = [:]

    public init() {}

    public mutating func observe(_ o: AlertObservation, now: Date) -> [AlertEvent] {
        let gap = lastObservation.map { now.timeIntervalSince($0) > Self.maxGap } ?? false
        lastObservation = now
        if gap { highSince = [:] }
        var events: [AlertEvent] = []
        switch o {
        case .unreachable:
            sustain(.unreachable, high: true, now: now, after: Self.unreachableAfter, detail: "", events: &events)
        case .sample(let s):
            highSince[.unreachable] = nil
            if active[.unreachable] != nil { events.append(resolve(.unreachable, detail: "")) }
            disk(s, now: now, events: &events)
            load(.cpu, s.cpuPercent, now: now, events: &events)
            load(.ram, s.memPercent, now: now, events: &events)
        }
        return events
    }

    /// ¿Se notifica este evento? Un aviso que vuelve a empezar antes de 30 min no notifica (ni su resolución).
    public mutating func notifiable(_ e: AlertEvent, now: Date) -> Bool {
        switch e {
        case .started(let kind, _):
            let ok = lastNotifiedStart[kind].map { now.timeIntervalSince($0) >= Self.renotify } ?? true
            if ok { lastNotifiedStart[kind] = now }
            episodeNotified[kind] = ok
            return ok
        case .resolved(let kind, _):
            defer { episodeNotified[kind] = nil }
            return episodeNotified[kind] ?? false
        }
    }

    private mutating func disk(_ s: MonitorSample, now: Date, events: inout [AlertEvent]) {
        guard let full = s.fullestDisk else { return }
        if active[.disk] == nil, full.percent > Self.diskStart {
            let a = ActiveAlert(kind: .disk, since: now,
                                detail: "\(full.name) al \(MonitorFormat.percent(full.percent)) (\(MonitorFormat.bytes(full.free)) libres)")
            active[.disk] = a
            events.append(.started(.disk, a))
        } else if active[.disk] != nil, full.percent <= Self.diskEnd {
            events.append(resolve(.disk, detail: "\(full.name) al \(MonitorFormat.percent(full.percent))"))
        }
    }

    private mutating func load(_ kind: AlertKind, _ value: Double, now: Date, events: inout [AlertEvent]) {
        if active[kind] != nil {
            if value <= Self.loadEnd { events.append(resolve(kind, detail: MonitorFormat.percent(value))) }
            return
        }
        sustain(kind, high: value > Self.loadStart, now: now, after: Self.sustained,
                detail: MonitorFormat.percent(value), events: &events)
    }

    private mutating func sustain(_ kind: AlertKind, high: Bool, now: Date, after: TimeInterval, detail: String,
                                  events: inout [AlertEvent]) {
        guard high else { highSince[kind] = nil; return }
        let since = highSince[kind] ?? now
        highSince[kind] = since
        guard active[kind] == nil, now.timeIntervalSince(since) >= after else { return }
        let a = ActiveAlert(kind: kind, since: since, detail: detail)
        active[kind] = a
        events.append(.started(kind, a))
    }

    private mutating func resolve(_ kind: AlertKind, detail: String) -> AlertEvent {
        active[kind] = nil
        highSince[kind] = nil
        return .resolved(kind, detail: detail)
    }
}
