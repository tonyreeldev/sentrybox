import Foundation

/// Lectura del monitor en Windows: PowerShell 4+ (WS2012 R2) codificado en base64, salida JSON de un nivel por lista.
public enum WindowsMonitor {
    public static let script = #"""
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$o=Get-WmiObject Win32_OperatingSystem
$c=[int](Get-WmiObject Win32_Processor | Measure-Object NumberOfLogicalProcessors -Sum).Sum
if($c -lt 1){$c=1}
$q="Name='_Total'"
$a=Get-WmiObject Win32_PerfRawData_PerfOS_Processor -Filter $q
$t1=@{}; Get-Process -ErrorAction SilentlyContinue | ForEach-Object { if($_.TotalProcessorTime){$t1[$_.Id]=$_.TotalProcessorTime.TotalMilliseconds} }
Start-Sleep -Milliseconds 500
$b=Get-WmiObject Win32_PerfRawData_PerfOS_Processor -Filter $q
$dt=[double]($b.Timestamp_Sys100NS-$a.Timestamp_Sys100NS)
$cpu=0; if($dt -gt 0){$cpu=[math]::Round((1-[double]($b.PercentProcessorTime-$a.PercentProcessorTime)/$dt)*100,1)}
if($cpu -lt 0){$cpu=0}; if($cpu -gt 100){$cpu=100}
$ms=$dt/10000; if($ms -le 0){$ms=500}
$p=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 0 } | ForEach-Object { $d=0; if($_.TotalProcessorTime -and $t1.ContainsKey($_.Id)){$d=$_.TotalProcessorTime.TotalMilliseconds-$t1[$_.Id]}; New-Object PSObject -Property @{pid=$_.Id;name=$_.ProcessName;cpu=[math]::Round($d/($ms*$c)*100,1);mem=[int64]$_.WorkingSet64} } | Sort-Object cpu,mem -Descending | Select-Object -First 10)
$up=[int64]((Get-Date)-$o.ConvertToDateTime($o.LastBootUpTime)).TotalSeconds
$dk=@(Get-WmiObject Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object { New-Object PSObject -Property @{name=$_.DeviceID;total=[int64]$_.Size;free=[int64]$_.FreeSpace} })
New-Object PSObject -Property @{os=([string]$o.Caption).Trim();cores=$c;cpu=$cpu;memTotalKB=[int64]$o.TotalVisibleMemorySize;memFreeKB=[int64]$o.FreePhysicalMemory;uptimeSec=$up;disks=$dk;procs=$p} | ConvertTo-Json -Compress
"""#

    /// Funciona con cmd o PowerShell como shell por defecto del OpenSSH de Windows.
    public static var remoteCommand: String {
        var utf16 = Data()
        for unit in script.utf16 { utf16.append(UInt8(unit & 0xFF)); utf16.append(UInt8(unit >> 8)) }
        return "powershell -NoProfile -NonInteractive -EncodedCommand " + utf16.base64EncodedString()
    }

    /// Lista JSON que PowerShell puede dar como arreglo, objeto suelto o `{"value":[…]}`.
    static func list(_ any: Any?) -> [[String: Any]] {
        if let a = any as? [[String: Any]] { return a }
        if let d = any as? [String: Any] {
            if let v = d["value"] as? [[String: Any]] { return v }
            return [d]
        }
        return []
    }

    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return monitorNumber(Substring(s)) }
        return nil
    }

    public static func parse(_ output: String, now: Date) throws -> MonitorSample {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
              let data = String(output[start...end]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MonitorError.badOutput("la salida de PowerShell no es JSON")
        }
        func req(_ k: String) throws -> Double {
            guard let v = number(json[k]) else { throw MonitorError.badOutput("falta \(k)") }
            return v
        }
        let total = Int64(try req("memTotalKB")) * 1024
        let free = Int64(try req("memFreeKB")) * 1024
        let disks = list(json["disks"]).compactMap { d -> DiskUsage? in
            guard let name = d["name"] as? String, let t = number(d["total"]), let f = number(d["free"]), t > 0 else { return nil }
            return DiskUsage(name: name, total: Int64(t), used: Int64(t - f))
        }
        let procs = list(json["procs"]).compactMap { p -> ProcessUsage? in
            guard let pid = number(p["pid"]), let name = p["name"] as? String else { return nil }
            return ProcessUsage(pid: Int(pid), name: name, cpuPercent: number(p["cpu"]) ?? 0, memory: Int64(number(p["mem"]) ?? 0))
        }
        return MonitorSample(
            date: now, cpuPercent: min(100, max(0, try req("cpu"))), cores: Int(number(json["cores"]) ?? 0),
            memTotal: total, memUsed: max(0, total - free), swapPercent: nil, disks: disks, load: nil,
            uptime: number(json["uptimeSec"]) ?? 0, system: (json["os"] as? String) ?? "Windows",
            processes: Array(procs.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10)), processesApproximate: false)
    }
}
