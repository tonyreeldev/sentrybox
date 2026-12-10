import Foundation

/// Lectura del monitor en Linux: un script `sh` de solo lectura que imprime `clave=valor` por línea.
public enum LinuxMonitor {
    public static let script = #"""
LC_ALL=C; export LC_ALL
T=""; command -v timeout >/dev/null 2>&1 && T="timeout 3"
echo "os=$( . /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")"
echo "kernel=$(uname -r)"
echo "uptime=$(cut -d' ' -f1 /proc/uptime)"
echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
echo "cores=$(grep -c ^processor /proc/cpuinfo)"
a=$(head -n 1 /proc/stat); sleep 0.5; b=$(head -n 1 /proc/stat)
printf '%s\n%s\n' "$a" "$b" | awk 'NR==1{for(i=2;i<=NF;i++)t1+=$i; i1=$5+$6} NR==2{for(i=2;i<=NF;i++)t2+=$i; i2=$5+$6} END{d=t2-t1; if(d>0) printf "cpu=%.1f\n",(1-(i2-i1)/d)*100; else print "cpu=0"}'
awk '/^MemTotal:/{print "mem_total_kb="$2} /^MemAvailable:/{print "mem_available_kb="$2} /^SwapTotal:/{print "swap_total_kb="$2} /^SwapFree:/{print "swap_free_kb="$2}' /proc/meminfo
X=""; df -kP -x tmpfs / >/dev/null 2>&1 && X="-x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs"
$T df -kP $X 2>/dev/null | awk 'NR>1 && $1!~/^(tmpfs|devtmpfs|overlay|udev|none|shm|squashfs|efivarfs)$/ && $1!~/^\/dev\/loop/ {m=$6; for(i=7;i<=NF;i++) m=m" "$i; printf "disk=%s\t%s\t%s\t%s\n",$2,$3,$4,m}'
P=""
if command -v top >/dev/null 2>&1; then
P=$($T top -b -n 2 -d 0.5 -o %CPU -w 512 2>/dev/null | awk '/^ *PID /{f++; next} f==2 && NF>=12 && n<10 {r=$6; k=1; if(r~/m$/)k=1024; if(r~/g$/)k=1048576; if(r~/t$/)k=1073741824; sub(/[kmgt]$/,"",r); c=$12; for(i=13;i<=NF;i++) c=c" "$i; printf "proc=%s\t%s\t%d\t%s\n",$1,$9,r*k,c; n++}')
fi
if [ -n "$P" ]; then echo "$P"; echo "procsource=top"
else ps -eo pid=,pcpu=,rss=,comm= --sort=-pcpu 2>/dev/null | head -n 10 | awk '{c=$4; for(i=5;i<=NF;i++) c=c" "$i; printf "proc=%s\t%s\t%s\t%s\n",$1,$2,$3,c}'; echo "procsource=ps"
fi
"""#

    public static func parse(_ output: String, now: Date) throws -> MonitorSample {
        var values: [String: Substring] = [:]
        var disks: [DiskUsage] = []
        var procs: [ProcessUsage] = []
        for line in output.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]), value = line[line.index(after: eq)...]
            switch key {
            case "disk":
                // total, usado, disponible, montaje. Como df: % = usado / (usado + disponible) (descuenta lo reservado).
                let f = value.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
                guard f.count == 4, monitorNumber(f[0]) != nil, let u = monitorNumber(f[1]), let a = monitorNumber(f[2]),
                      !disks.contains(where: { $0.name == String(f[3]) }) else { continue }
                disks.append(DiskUsage(name: String(f[3]), total: Int64(u + a) * 1024, used: Int64(u) * 1024))
            case "proc":
                let f = value.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
                guard f.count == 4, let pid = Int(f[0].trimmingCharacters(in: .whitespaces)),
                      let cpu = monitorNumber(f[1]), let rss = monitorNumber(f[2]) else { continue }
                procs.append(ProcessUsage(pid: pid, name: String(f[3]), cpuPercent: cpu, memory: Int64(rss) * 1024))
            default:
                values[key] = value
            }
        }
        func num(_ k: String) throws -> Double {
            guard let v = values[k], let d = monitorNumber(v) else { throw MonitorError.badOutput("falta \(k)") }
            return d
        }
        let total = Int64(try num("mem_total_kb")) * 1024
        let available = Int64(try num("mem_available_kb")) * 1024
        let swapTotal = (try? num("swap_total_kb")) ?? 0
        let swapFree = (try? num("swap_free_kb")) ?? 0
        let load = values["load"].map { $0.split(separator: " ").compactMap(monitorNumber) }
        let os = values["os"].map(String.init) ?? "Linux"
        let kernel = values["kernel"].map(String.init) ?? ""
        return MonitorSample(
            date: now, cpuPercent: min(100, max(0, try num("cpu"))), cores: Int((try? num("cores")) ?? 0),
            memTotal: total, memUsed: max(0, total - available),
            swapPercent: swapTotal > 0 ? (swapTotal - swapFree) / swapTotal * 100 : nil,
            disks: disks, load: load?.count == 3 ? load : nil, uptime: (try? num("uptime")) ?? 0,
            system: kernel.isEmpty ? os : "\(os) (\(kernel))",
            processes: Array(procs.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10)),
            processesApproximate: values["procsource"] == "ps")
    }
}
