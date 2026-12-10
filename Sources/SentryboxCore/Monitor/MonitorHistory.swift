import Foundation

/// Últimos 10 minutos de muestras de un servidor (en memoria).
public struct MonitorHistory: Equatable, Sendable {
    public static let capacity = 120
    public private(set) var samples: [MonitorSample] = []

    public init() {}

    public mutating func append(_ s: MonitorSample) {
        samples.append(s)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }

    public var latest: MonitorSample? { samples.last }

    /// Las `n` más recientes, de la más antigua a la más nueva.
    public func recent(_ n: Int) -> [MonitorSample] { Array(samples.suffix(n)) }
}

public enum MetricLevel: Equatable, Sendable {
    case normal, warning, critical

    /// > 75 % aviso, > 90 % crítico.
    public static func of(_ percent: Double) -> MetricLevel {
        percent > 90 ? .critical : (percent > 75 ? .warning : .normal)
    }
}
