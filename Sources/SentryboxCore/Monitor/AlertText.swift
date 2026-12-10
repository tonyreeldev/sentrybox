import Foundation

/// Textos de las notificaciones y del menú de avisos.
public enum AlertText {
    public static func title(server: String) -> String { server }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func minutes(_ since: Date, _ now: Date) -> Int { max(1, Int(now.timeIntervalSince(since) / 60)) }

    public static func body(_ e: AlertEvent, now: Date) -> String {
        switch e {
        case .started(.disk, let a): "Disco \(a.detail)"
        case .started(.cpu, let a): "CPU por encima del 90 % desde hace \(minutes(a.since, now)) min"
        case .started(.ram, let a): "RAM al \(a.detail)"
        case .started(.unreachable, let a): "No responde desde las \(clock(a.since))"
        case .resolved(.disk, let d): "Disco \(d.replacingOccurrences(of: " al ", with: " de nuevo al "))"
        case .resolved(.cpu, let d): "CPU de nuevo al \(d)"
        case .resolved(.ram, let d): "RAM de nuevo al \(d)"
        case .resolved(.unreachable, _): "Vuelve a responder"
        }
    }

    public static func menuLine(_ a: ActiveAlert, now: Date) -> String {
        switch a.kind {
        case .disk: "disco \(a.detail)"
        case .cpu: "CPU al \(a.detail) desde hace \(minutes(a.since, now)) min"
        case .ram: "RAM al \(a.detail)"
        case .unreachable: "no responde desde las \(clock(a.since))"
        }
    }
}
