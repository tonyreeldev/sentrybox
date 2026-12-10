import SwiftUI
import SentryboxCore

enum MetricKind { case cpu, ram, disk }

enum DotState: Equatable { case pulsing, steady, off }

enum MonitorStyle {
    /// Color propio de la métrica; ámbar > 75 %, rojo > 90 %; gris si el dato es viejo o no hay.
    static func color(_ kind: MetricKind, percent: Double?, stale: Bool) -> Color {
        guard let percent, !stale else { return Theme.onSurfaceVariant }
        switch MetricLevel.of(percent) {
        case .critical: return Theme.error
        case .warning: return Theme.warning
        case .normal:
            switch kind {
            case .cpu: return Theme.monitorCPU
            case .ram: return Theme.monitorRAM
            case .disk: return Theme.monitorDisk
            }
        }
    }

    /// Late con conexión viva; verde fijo si el puerto responde; gris si no.
    static func dot(state: MonitorState, status: ServerStatus) -> DotState {
        if state == .live { return .pulsing }
        return status.isOnline ? .steady : .off
    }

    static func tooltip(state: MonitorState, latest: MonitorSample?, updated: Date?, now: Date = Date()) -> String {
        if case .error(let m) = state { return "No se pudo leer el monitor: \(m)" }
        guard let latest else { return "—" }
        if state == .live { return MonitorFormat.summary(latest) }
        let age = updated.map { MonitorFormat.age($0, now: now) } ?? ""
        return "sin conexión · último dato \(age)\n" + MonitorFormat.summary(latest)
    }
}
