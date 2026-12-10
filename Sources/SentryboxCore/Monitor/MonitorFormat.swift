import Foundation

/// Textos del monitor (unidades binarias, como `free -h`, `df -h` y Windows).
public enum MonitorFormat {
    public static func uptime(_ t: TimeInterval) -> String {
        let total = Int(t)
        let d = total / 86400, h = total % 86400 / 3600, m = total % 3600 / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    /// Igual que `uptime` pero con espacios («14 d 6 h») para frases.
    static func uptimeLong(_ t: TimeInterval) -> String {
        uptime(t).replacingOccurrences(of: "d", with: " d").replacingOccurrences(of: "h", with: " h")
            .replacingOccurrences(of: "m", with: " min")
    }

    static func decimal(_ v: Double) -> String {
        if v >= 10 { return String(Int(v.rounded())) }
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r).replacingOccurrences(of: ".", with: ",")
    }

    public static func bytes(_ b: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(b), i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return "\(decimal(v)) \(units[i])"
    }

    static func gigabytes(_ b: Int64) -> String { decimal(Double(b) / 1_073_741_824) }

    public static func percent(_ p: Double) -> String { "\(Int(p.rounded())) %" }

    public static func summary(_ s: MonitorSample) -> String {
        var parts = ["CPU \(percent(s.cpuPercent))",
                     "RAM \(percent(s.memPercent)) (\(gigabytes(s.memUsed))/\(gigabytes(s.memTotal)) GB)"]
        if let d = s.fullestDisk { parts.append("Disco \(d.name) \(percent(d.percent)) (\(bytes(d.free)) libres)") }
        parts.append("encendido \(uptimeLong(s.uptime))")
        return parts.joined(separator: " · ")
    }

    public static func age(_ since: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(since)))
        if s < 60 { return "hace \(s) s" }
        if s < 3600 { return "hace \(s / 60) min" }
        return "hace \(s / 3600) h"
    }
}
