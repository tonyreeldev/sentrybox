import Charts
import SwiftUI
import SentryboxCore

enum ProcessSort: String, CaseIterable { case cpu = "CPU", ram = "RAM" }

/// Panel completo del monitor en la tarjeta del servidor: 10 minutos de CPU y RAM, discos y procesos.
struct MonitorPanel: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var sort: ProcessSort = .cpu

    static func sorted(_ p: [ProcessUsage], by sort: ProcessSort) -> [ProcessUsage] {
        switch sort {
        case .cpu: p.sorted { ($0.cpuPercent, $0.memory) > ($1.cpuPercent, $1.memory) }
        case .ram: p.sorted { ($0.memory, $0.cpuPercent) > ($1.memory, $1.cpuPercent) }
        }
    }

    var body: some View {
        let state = model.monitor.state[server.id] ?? .idle
        let history = model.monitor.history[server.id] ?? MonitorHistory()
        let stale = state != .live
        VStack(alignment: .leading, spacing: 16) {
            header(state)
            if case .error(let m) = state {
                Label("No se pudo leer el monitor: \(m)", systemImage: "exclamationmark.triangle")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
            }
            if let latest = history.latest {
                content(latest, history: history, stale: stale)
                    .saturation(stale ? 0 : 1).opacity(stale ? 0.6 : 1)
            } else {
                Text("El monitor lee CPU, RAM, discos y procesos por la conexión abierta con el servidor (terminal o Archivos). No abre conexiones por su cuenta.")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            }
            if stale, !model.liveServerIDs.contains(server.id) {
                Button { Task { await model.openSSH(server) } } label: {
                    Label("Conectar para ver el monitor", systemImage: "waveform.path.ecg")
                }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLowest))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
    }

    private func header(_ state: MonitorState) -> some View {
        HStack(spacing: 8) {
            PulseDot(state: MonitorStyle.dot(state: state, status: model.status(server)))
            Text("Monitor").font(Theme.font(.titleMd)).foregroundStyle(Theme.onSurface)
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(statusLine(state, now: ctx.date)).font(Theme.font(.labelMd)).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
    }

    private func statusLine(_ state: MonitorState, now: Date) -> String {
        let updated = model.monitor.lastUpdate[server.id].map { "actualizado \(MonitorFormat.age($0, now: now))" }
        switch state {
        case .live: return updated ?? ""
        case .idle: return server.watch ? "vigilado · esperando la primera lectura" : "sin conexión"
        case .offline: return ["sin conexión", updated].compactMap { $0 }.joined(separator: " · ")
        case .error: return updated ?? ""
        }
    }

    @ViewBuilder
    private func content(_ s: MonitorSample, history: MonitorHistory, stale: Bool) -> some View {
        HStack(alignment: .top, spacing: 16) {
            chartCard(title: "CPU", value: s.cpuPercent, kind: .cpu, stale: stale,
                      detail: s.load.map { l in "carga " + l.map { String(format: "%.2f", $0) }.joined(separator: " · ") + " · \(s.cores) núcleos" }
                          ?? "\(s.cores) núcleos",
                      points: history.samples.map { ($0.date, $0.cpuPercent) })
            chartCard(title: "RAM", value: s.memPercent, kind: .ram, stale: stale,
                      detail: "\(MonitorFormat.bytes(s.memUsed)) de \(MonitorFormat.bytes(s.memTotal))"
                          + (s.swapPercent.map { " · swap \(MonitorFormat.percent($0))" } ?? ""),
                      points: history.samples.map { ($0.date, $0.memPercent) })
        }
        disks(s.disks, stale: stale)
        processes(s)
        Text("Encendido \(MonitorFormat.uptime(s.uptime)) · \(s.system)")
            .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant).textSelection(.enabled)
    }

    private func chartCard(title: String, value: Double, kind: MetricKind, stale: Bool, detail: String,
                           points: [(Date, Double)]) -> some View {
        let color = MonitorStyle.color(kind, percent: value, stale: stale)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.font(.labelSm)).foregroundStyle(Theme.terminalMuted)
                Spacer()
                Text(MonitorFormat.percent(value)).font(Theme.font(.monoMd)).foregroundStyle(color)
            }
            Chart {
                ForEach(points.indices, id: \.self) { i in
                    AreaMark(x: .value("Hora", points[i].0), y: .value(title, points[i].1))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.4), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Hora", points[i].0), y: .value(title, points[i].1))
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine().foregroundStyle(Theme.outlineVariant); AxisValueLabel() } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: .dateTime.hour().minute()) } }
            .frame(height: 110)
            Text(detail).font(Theme.font(.labelMd)).foregroundStyle(Theme.onSurfaceVariant)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
    }

    private func disks(_ disks: [DiskUsage], stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DISCOS").font(Theme.font(.labelSm)).foregroundStyle(Theme.terminalMuted)
            ForEach(disks, id: \.name) { d in
                let color = MonitorStyle.color(.disk, percent: d.percent, stale: stale)
                HStack(spacing: 10) {
                    Text(d.name).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurface)
                        .lineLimit(1).truncationMode(.middle).frame(width: 140, alignment: .leading)
                    ProgressView(value: min(1, d.percent / 100)).tint(color)
                    Text(MonitorFormat.percent(d.percent)).font(Theme.font(.monoSm)).foregroundStyle(color)
                        .frame(width: 44, alignment: .trailing)
                    Text("\(MonitorFormat.bytes(d.free)) libres de \(MonitorFormat.bytes(d.total))")
                        .font(Theme.font(.labelMd)).foregroundStyle(Theme.onSurfaceVariant).frame(width: 170, alignment: .trailing)
                }
            }
        }
    }

    private func processes(_ s: MonitorSample) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PROCESOS").font(Theme.font(.labelSm)).foregroundStyle(Theme.terminalMuted)
                if s.processesApproximate {
                    Text("CPU promedio (sin top)").font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer()
                Picker("Ordenar por", selection: $sort) {
                    ForEach(ProcessSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 120)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("Proceso"); Text("PID"); Text("CPU").gridColumnAlignment(.trailing); Text("Memoria").gridColumnAlignment(.trailing)
                }
                .font(Theme.font(.labelSm)).foregroundStyle(Theme.onSurfaceVariant)
                ForEach(Self.sorted(s.processes, by: sort), id: \.pid) { p in
                    GridRow {
                        Text(p.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(p.pid)).foregroundStyle(Theme.onSurfaceVariant)
                        Text(String(format: "%.1f %%", p.cpuPercent).replacingOccurrences(of: ".", with: ","))
                        Text(MonitorFormat.bytes(p.memory))
                    }
                    .font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurface)
                }
            }
            .textSelection(.enabled)
        }
    }
}
