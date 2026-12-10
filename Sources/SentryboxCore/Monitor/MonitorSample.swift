import Foundation

public struct DiskUsage: Equatable, Sendable {
    public var name: String
    /// Bytes.
    public var total: Int64
    public var used: Int64

    public init(name: String, total: Int64, used: Int64) {
        self.name = name
        self.total = total
        self.used = used
    }

    public var percent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
    public var free: Int64 { max(0, total - used) }
}

public struct ProcessUsage: Equatable, Sendable {
    public var pid: Int
    public var name: String
    public var cpuPercent: Double
    /// Bytes.
    public var memory: Int64

    public init(pid: Int, name: String, cpuPercent: Double, memory: Int64) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memory = memory
    }
}

/// Una lectura del monitor de un servidor.
public struct MonitorSample: Equatable, Sendable {
    public var date: Date
    public var cpuPercent: Double
    public var cores: Int
    /// Bytes.
    public var memTotal: Int64
    public var memUsed: Int64
    public var swapPercent: Double?
    public var disks: [DiskUsage]
    /// 1, 5 y 15 min (solo Linux).
    public var load: [Double]?
    public var uptime: TimeInterval
    public var system: String
    public var processes: [ProcessUsage]
    /// CPU de procesos promediado desde que arrancaron (sin `top`).
    public var processesApproximate: Bool

    public init(date: Date, cpuPercent: Double, cores: Int, memTotal: Int64, memUsed: Int64, swapPercent: Double?,
                disks: [DiskUsage], load: [Double]?, uptime: TimeInterval, system: String,
                processes: [ProcessUsage], processesApproximate: Bool) {
        self.date = date
        self.cpuPercent = cpuPercent
        self.cores = cores
        self.memTotal = memTotal
        self.memUsed = memUsed
        self.swapPercent = swapPercent
        self.disks = disks
        self.load = load
        self.uptime = uptime
        self.system = system
        self.processes = processes
        self.processesApproximate = processesApproximate
    }

    public var memPercent: Double { memTotal > 0 ? Double(memUsed) / Double(memTotal) * 100 : 0 }
    public var fullestDisk: DiskUsage? { disks.max { $0.percent < $1.percent } }
}

public enum MonitorError: Error, Equatable, Sendable {
    /// No hay conexión abierta con el servidor (o se perdió).
    case noConnection
    case timedOut
    case failed(String)
    case badOutput(String)
}

/// Número que acepta coma decimal por si el servidor no respetó LC_ALL=C.
func monitorNumber(_ s: Substring) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}
